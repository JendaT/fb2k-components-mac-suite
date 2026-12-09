// Execute writes the stored tag choices (tag plan step 8; commands-p3.ts
// writeChoices, src/undo.ts): provenance first, then the choices through
// tag_io, on the temp copies, before verify. Checked here: the copies carry
// provenance and the choices in one ID3v2 tag; the income originals are
// byte-identical; a conflicting field is skipped with an issue; a writer
// failure fails the root and leaves no library dir; the undo record is
// written and the `placed` record carries its undo_id; audio_hash verify
// still passes; an execute without choices writes neither; --resume after a
// death between the commit and the undo record rebuilds it.
//
// Real files made with ffmpeg in temp dirs; the choices stored through
// tag-apply. Cases that write tags need a Python with mutagen (INTAKE_PYTHON
// or the interpreter rule; skipped when there is none). Synthetic names only.

import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { audioHash } from "../src/audioHash.ts";
import { cmdExecute } from "../src/commands-p3.ts";
import { cmdTagApply, type TagApplyOpts } from "../src/commands-tagapply.ts";
import { readJournal } from "../src/journal.ts";
import { readSidecar, serializeSidecar } from "../src/sidecar.ts";
import { subprocessTagIo, TAG_IO_SCRIPT, type TagIoClient } from "../src/tagio.ts";
import { CLI_VERSION, type Sidecar } from "../src/types.ts";
import {
  closeWorld, findMutagenPython, NO_DISCOGS, nextId, openWorld, proposal, realTagIo, sidecar, writeRules, type World,
} from "./tagapply-helpers.ts";

const PYTHON = findMutagenPython();
const withMutagen = describe.skipIf(PYTHON === null);

const EXEC = { json: true, dryRun: false, force: false, filters: {}, approved: false, resume: false };
const APPLY: TagApplyOpts = {
  json: true, dryRun: false, force: false, filters: {}, choices: null, allBetter: false, fields: null, clear: false, rememberArtist: false,
  undo: null, recover: false, mb: null, discogs: null, releaseDir: null,
};
const FLAC = "01 First.flac";
const MP3 = "02 Second.mp3";
const MP3V4 = "03 Third.mp3";
const FILES = [FLAC, MP3, MP3V4];

let w: World;
beforeAll(() => {
  w = openWorld("execchoices");
});
afterAll(() => closeWorld(w));

async function ff(out: string, codec: string[], meta: Record<string, string>): Promise<void> {
  const args = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i", `sine=frequency=${400 + w.seq}:duration=0.3:sample_rate=44100`];
  for (const [k, v] of Object.entries(meta)) args.push("-metadata", `${k}=${v}`);
  const p = Bun.spawn([...args, ...codec, out], { stdout: "ignore", stderr: "pipe" });
  if ((await p.exited) !== 0) throw new Error(`ffmpeg: ${await new Response(p.stderr).text()}`);
}

interface Root {
  dir: string;
  id: string;
  sidecarPath: string;
  target: string;
}

/** An approved income root of real files (FLAC, ID3v2.3 MP3, ID3v2.4 MP3) with a proposal under the temp tier root. */
async function realRoot(): Promise<Root> {
  const n = ++w.seq;
  const dir = join(w.income, `Example Artist - Example Album ${n}`);
  mkdirSync(dir, { recursive: true });
  const meta = (title: string, track: string) => ({ title, track, artist: "Example Artist", album: "Example Album" });
  await ff(join(dir, FLAC), ["-c:a", "flac"], meta("First", "1"));
  await ff(join(dir, MP3), ["-c:a", "libmp3lame", "-b:a", "128k", "-id3v2_version", "3"], meta("Second", "2"));
  await ff(join(dir, MP3V4), ["-c:a", "libmp3lame", "-b:a", "128k", "-id3v2_version", "4"], meta("Third", "3"));
  const files = [];
  for (const p of FILES) files.push({ path: p, hash: (await audioHash(join(dir, p))).hash });
  const id = nextId(w);
  const target = join(w.tierRoot, "[Example]", "[Releases]", `Example Artist [2004] Example Album ${n}`);
  const sidecarPath = join(dir, ".intake.json");
  writeFileSync(sidecarPath, serializeSidecar(sidecar(id, files, { status: "approved", proposal: proposal(target) })));
  return { dir, id, sidecarPath, target };
}

const doc = (r: Root): Sidecar => readSidecar(r.sidecarPath)!;
const bytesOf = (dir: string) => Object.fromEntries(FILES.map((p) => [p, readFileSync(join(dir, p)).toString("base64")]));

/** The choices of most cases: a track TITLE on the FLAC and the v2.3 MP3, an album ALBUMARTIST on every file. */
const CHOICES = {
  releases: { mb: null, discogs: null },
  changes: [
    { path: FLAC, field: "TITLE", source: "user", value: ["First (Chosen)"], expect: ["First"] },
    { path: MP3, field: "TITLE", source: "discogs", value: ["Second (Chosen)"], expect: ["Second"] },
    { path: null, field: "ALBUMARTIST", source: "mb", value: ["Example Artist"], expect: [{ value: [], paths: FILES }] },
  ],
};

async function storeChoices(r: Root, tagIo: TagIoClient, content: unknown = CHOICES): Promise<void> {
  const file = join(w.tmp, `choices-${++w.seq}.json`);
  writeFileSync(file, JSON.stringify(content));
  const res = await cmdTagApply([r.id], { ...APPLY, choices: file }, { tagIo, shim: null, ...NO_DISCOGS });
  expect(res.errors).toEqual([]);
}

function ffprobeTags(path: string): Record<string, string> {
  const r = Bun.spawnSync(["ffprobe", "-v", "error", "-show_entries", "format_tags", "-of", "json", path], { stdout: "pipe", stderr: "pipe" });
  if (r.exitCode !== 0) throw new Error(`ffprobe failed: ${r.stderr.toString()}`);
  return JSON.parse(r.stdout.toString()).format?.tags ?? {};
}

/** The bytes right after the head ID3v2 tag do not start a second one. */
function oneId3Tag(path: string): boolean {
  const b = readFileSync(path);
  if (b.subarray(0, 3).toString("latin1") !== "ID3") return false;
  const size = (b[6]! << 21) | (b[7]! << 14) | (b[8]! << 7) | b[9]!;
  const end = 10 + size + (b[5]! & 0x10 ? 10 : 0);
  return b.subarray(end, end + 3).toString("latin1") !== "ID3";
}

/** The undo store's root: one dir per album (src/undo.ts). */
const undoDir = (journalPath: string) => join(dirname(journalPath), "intake-undo");

withMutagen("execute with choices (real tag_io)", () => {
  test("copies carry provenance and the choices in one ID3 tag; originals byte-identical; verify passes; undo record and undo_id", async () => {
    const tagIo = realTagIo(PYTHON!);
    const r = await realRoot();
    await storeChoices(r, tagIo);
    const originals = bytesOf(r.dir);
    const res = await cmdExecute([r.id], EXEC, { tagIo });
    expect(res.errors).toEqual([]);
    expect(res.data![0]).toMatchObject({ id: r.id, target_path: r.target, files: 3, issues: [] });

    // The income originals are untouched.
    expect(bytesOf(r.dir)).toEqual(originals);
    // The library copies: choices and provenance; audio_hash unchanged (execute's verify, and again here).
    const placed = new Map((await tagIo.read(r.target, FILES)).files.map((f) => [f.path, f]));
    const value = (p: string, field: "TITLE" | "ALBUMARTIST") => placed.get(p)!.fields![field].values;
    expect(FILES.map((p) => value(p, "TITLE"))).toEqual([["First (Chosen)"], ["Second (Chosen)"], ["Third"]]);
    expect(FILES.map((p) => value(p, "ALBUMARTIST"))).toEqual([["Example Artist"], ["Example Artist"], ["Example Artist"]]);
    for (const p of [MP3, MP3V4]) {
      expect(placed.get(p)!.refused).toBeNull(); // tag_io would refuse a stacked tag
      expect(oneId3Tag(join(r.target, p))).toBe(true);
      const probe = ffprobeTags(join(r.target, p));
      expect(probe.INTAKE_SOURCE).toBe("web");
      expect(probe.INTAKE_DATE).toMatch(/^\d{4}-\d{2}-\d{2}$/);
    }
    expect(placed.get(MP3)!.id3_version).toBe(3);
    expect(placed.get(MP3V4)!.id3_version).toBe(4);
    const flacTags = Bun.spawnSync(["metaflac", "--show-tag=INTAKE_SOURCE", "--show-tag=TITLE", join(r.target, FLAC)]).stdout.toString();
    expect(flacTags).toContain("INTAKE_SOURCE=web");
    expect(flacTags).toMatch(/^title=First \(Chosen\)$/im); // the key keeps the file's spelling (ffmpeg wrote `title`)
    const sc = doc(r);
    for (const f of sc.files) expect((await audioHash(join(r.target, f.path))).hash).toBe(f.audio_hash);

    // The undo record, and the placed record naming it.
    expect(sc.status).toBe("placed");
    expect(sc.tag_choices!.applied_at).toMatch(/^\d{4}-\d{2}-\d{2}T/);
    const undoId = sc.tag_choices!.undo_id!;
    expect(undoId).toMatch(/^u_[0-9a-f]{12}$/);
    const placedRecord = readJournal(w.journalPath).find((x) => x.sidecar_id === r.id && x.event === "placed")!;
    expect(placedRecord.undo_id).toBe(undoId);
    const record = JSON.parse(readFileSync(join(undoDir(w.journalPath), r.id, `${undoId}.json`), "utf8"));
    const hash = (p: string) => sc.files.find((f) => f.path === p)!.audio_hash;
    expect(record).toEqual({
      undo_id: undoId, sidecar_id: r.id, release_dir: r.target, state: "done", ts: expect.stringMatching(/^\d{4}-\d{2}-\d{2}T/), cli_version: CLI_VERSION,
      files: [
        { path: FLAC, audio_hash: hash(FLAC), before: { TITLE: ["First"], ALBUMARTIST: [] }, after: { TITLE: ["First (Chosen)"], ALBUMARTIST: ["Example Artist"] } },
        { path: MP3, audio_hash: hash(MP3), before: { TITLE: ["Second"], ALBUMARTIST: [] }, after: { TITLE: ["Second (Chosen)"], ALBUMARTIST: ["Example Artist"] } },
        { path: MP3V4, audio_hash: hash(MP3V4), before: { ALBUMARTIST: [] }, after: { ALBUMARTIST: ["Example Artist"] } },
      ],
    });
    expect(readdirSync(join(undoDir(w.journalPath), r.id))).toEqual([`${undoId}.json`]); // the album's dir: this record, no temp file
  }, 60_000);

  test("a field changed since it was chosen is skipped with the issue; the newer edit wins; the rest is written", async () => {
    const tagIo = realTagIo(PYTHON!);
    const r = await realRoot();
    await storeChoices(r, tagIo);
    // foobar2000 edits the FLAC's title after the choice (FLAC: the flacmd5 key is unchanged).
    expect(Bun.spawnSync(["metaflac", "--remove-tag=TITLE", "--set-tag=TITLE=Edited Later", join(r.dir, FLAC)]).exitCode).toBe(0);
    const res = await cmdExecute([r.id], EXEC, { tagIo });
    expect(res.errors).toEqual([]);
    expect(res.data![0]!.issues).toEqual([`tag_conflict:${FLAC}:TITLE`]);
    const placed = new Map((await tagIo.read(r.target, FILES)).files.map((f) => [f.path, f]));
    expect(placed.get(FLAC)!.fields!.TITLE.values).toEqual(["Edited Later"]);
    expect(placed.get(FLAC)!.fields!.ALBUMARTIST.values).toEqual(["Example Artist"]);
    expect(placed.get(MP3)!.fields!.TITLE.values).toEqual(["Second (Chosen)"]);
    const sc = doc(r);
    const record = JSON.parse(readFileSync(join(undoDir(w.journalPath), r.id, `${sc.tag_choices!.undo_id}.json`), "utf8"));
    expect(record.files[0]).toEqual({ path: FLAC, audio_hash: expect.any(String), before: { ALBUMARTIST: [] }, after: { ALBUMARTIST: ["Example Artist"] } });
  }, 60_000);

  test("an execute without choices writes no undo record and no undo_id", async () => {
    const r = await realRoot();
    const before = existsSync(undoDir(w.journalPath)) ? readdirSync(undoDir(w.journalPath)).length : 0;
    const res = await cmdExecute([r.id], EXEC, { tagIo: realTagIo(PYTHON!) });
    expect(res.errors).toEqual([]);
    expect(res.data![0]!.issues).toEqual([]);
    const placedRecord = readJournal(w.journalPath).find((x) => x.sidecar_id === r.id && x.event === "placed")!;
    expect("undo_id" in placedRecord).toBe(false);
    expect(doc(r).tag_choices).toBeUndefined();
    expect(existsSync(undoDir(w.journalPath)) ? readdirSync(undoDir(w.journalPath)).length : 0).toBe(before);
  }, 60_000);

  test("every chosen field in conflict: placed, the issues, no undo record, no undo_id", async () => {
    const tagIo = realTagIo(PYTHON!);
    const r = await realRoot();
    await storeChoices(r, tagIo, { changes: [{ path: FLAC, field: "TITLE", source: "user", value: ["X"], expect: ["First"] }] });
    expect(Bun.spawnSync(["metaflac", "--remove-tag=TITLE", "--set-tag=TITLE=Edited Later", join(r.dir, FLAC)]).exitCode).toBe(0);
    const res = await cmdExecute([r.id], EXEC, { tagIo });
    expect(res.errors).toEqual([]);
    expect(res.data![0]!.issues).toEqual([`tag_conflict:${FLAC}:TITLE`]);
    const sc = doc(r);
    expect(sc.tag_choices).toMatchObject({ undo_id: null, applied_at: expect.any(String) });
    expect("undo_id" in readJournal(w.journalPath).find((x) => x.sidecar_id === r.id && x.event === "placed")!).toBe(false);
  }, 60_000);
});

withMutagen("writer failures", () => {
  /** Real reads, and a write that reports `error` for the first file. */
  const failingWrite = (error: string): TagIoClient => {
    const real = realTagIo(PYTHON!);
    return {
      read: real.read,
      async write(job) {
        return { tag_io: 2, mutagen: "fake", files: job.files.map((f, i) => ({ path: f.path, written: [], conflict: {}, error: i === 0 ? error : null, detail: "synthetic" })) };
      },
    };
  };

  test.each<[string, () => TagIoClient]>([
    ["a per-file write error", () => failingWrite("write_failed")],
    ["the helper not starting", () => subprocessTagIo([join(w.tmp, "no-such-python"), TAG_IO_SCRIPT])],
  ])("%s fails the root before the commit point: approved again, no library dir, no undo record", async (_name, make) => {
    const r = await realRoot();
    await storeChoices(r, realTagIo(PYTHON!));
    const originals = bytesOf(r.dir);
    const undoBefore = existsSync(undoDir(w.journalPath)) ? readdirSync(undoDir(w.journalPath)).sort() : [];
    const res = await cmdExecute([r.id], EXEC, { tagIo: make() });
    expect(res.data).toBeNull();
    expect(res.errors).toEqual([{ code: "E_VERIFY", msg: expect.stringContaining("tag write failed"), path: r.dir }]);
    expect(existsSync(r.target)).toBe(false);
    expect(readdirSync(dirname(r.target)).filter((n) => n.startsWith(".intake-tmp-"))).toEqual([]);
    const sc = doc(r);
    expect(sc.status).toBe("approved");
    expect(sc.history.map((h) => h.event).slice(-2)).toEqual(["placing", "execute_failed"]);
    expect(sc.tag_choices).toMatchObject({ undo_id: null, applied_at: null });
    expect(bytesOf(r.dir)).toEqual(originals);
    expect(existsSync(undoDir(w.journalPath)) ? readdirSync(undoDir(w.journalPath)).sort() : []).toEqual(undoBefore);
    expect(readJournal(w.journalPath).some((x) => x.sidecar_id === r.id)).toBe(false);
  }, 60_000);
});

withMutagen("--resume after a death between the commit and the undo record", () => {
  test("the record is rebuilt from the income originals and the library files; the placed record carries its id", async () => {
    // A world of its own: the undo dir is blocked by a regular file.
    const journal = join(w.tmp, `journal-resume-${++w.seq}`, "intake-journal.ndjson");
    const rules = join(w.tmp, `rules-resume-${w.seq}`);
    writeRules({ ...w, journalPath: journal }, rules);
    process.env.INTAKE_RULES_DIR = rules;
    try {
      const tagIo = realTagIo(PYTHON!);
      const r = await realRoot();
      await storeChoices(r, tagIo);
      mkdirSync(dirname(journal), { recursive: true });
      const blocker = undoDir(journal);
      writeFileSync(blocker, "not a directory\n");
      const res = await cmdExecute([r.id], EXEC, { tagIo });
      expect(res.errors).toEqual([{ code: "E_VERIFY", msg: expect.stringContaining("rerun with --resume"), path: r.dir }]);
      expect(existsSync(r.target)).toBe(true);
      let sc = doc(r);
      expect(sc.status).toBe("placing");
      const undoId = sc.tag_choices!.undo_id!;
      expect(undoId).toMatch(/^u_[0-9a-f]{12}$/);
      expect(readJournal(journal)).toEqual([]);
      rmSync(blocker);

      // The helper missing at resume: stays placing, E_TAG_WRITER.
      const broken = await cmdExecute([r.id], { ...EXEC, resume: true }, { tagIo: subprocessTagIo([join(w.tmp, "no-such-python"), TAG_IO_SCRIPT]) });
      expect(broken.errors).toEqual([{ code: "E_TAG_WRITER", msg: expect.stringContaining("rerun with --resume"), path: r.dir }]);
      expect(doc(r).status).toBe("placing");
      expect(readJournal(journal)).toEqual([]);

      const resumed = await cmdExecute([r.id], { ...EXEC, resume: true }, { tagIo });
      expect(resumed.errors).toEqual([]);
      expect(resumed.data![0]).toMatchObject({ resumed: "completed", target_path: r.target });
      sc = doc(r);
      expect(sc.status).toBe("placed");
      expect(sc.tag_choices).toMatchObject({ undo_id: undoId, applied_at: expect.any(String) });
      const records = readJournal(journal).filter((x) => x.sidecar_id === r.id && x.event === "placed");
      expect(records).toHaveLength(1);
      expect(records[0]!.undo_id).toBe(undoId);
      const record = JSON.parse(readFileSync(join(blocker, r.id, `${undoId}.json`), "utf8"));
      expect(record).toMatchObject({ undo_id: undoId, sidecar_id: r.id, release_dir: r.target, state: "done" });
      expect(record.files.map((f: { path: string; before: unknown; after: unknown }) => [f.path, f.before, f.after])).toEqual([
        [FLAC, { TITLE: ["First"], ALBUMARTIST: [] }, { TITLE: ["First (Chosen)"], ALBUMARTIST: ["Example Artist"] }],
        [MP3, { TITLE: ["Second"], ALBUMARTIST: [] }, { TITLE: ["Second (Chosen)"], ALBUMARTIST: ["Example Artist"] }],
        [MP3V4, { ALBUMARTIST: [] }, { ALBUMARTIST: ["Example Artist"] }],
      ]);
    } finally {
      process.env.INTAKE_RULES_DIR = w.rules;
    }
  }, 60_000);
});

withMutagen("--resume after a death between the undo record and the journal record", () => {
  test("the record is kept as written; the placed record carries its id", async () => {
    // The journal path is a directory: the undo record (next to it) is written, the journal append fails.
    const journal = join(w.tmp, `journal-resume2-${++w.seq}`, "intake-journal.ndjson");
    const rules = join(w.tmp, `rules-resume2-${w.seq}`);
    writeRules({ ...w, journalPath: journal }, rules);
    process.env.INTAKE_RULES_DIR = rules;
    try {
      const tagIo = realTagIo(PYTHON!);
      const r = await realRoot();
      await storeChoices(r, tagIo);
      mkdirSync(journal, { recursive: true });
      const res = await cmdExecute([r.id], EXEC, { tagIo });
      expect(res.errors).toEqual([{ code: "E_VERIFY", msg: expect.stringContaining("rerun with --resume"), path: r.dir }]);
      const undoId = doc(r).tag_choices!.undo_id!;
      const recordPath = join(undoDir(journal), r.id, `${undoId}.json`);
      const written = readFileSync(recordPath, "utf8");
      expect(JSON.parse(written)).toMatchObject({ undo_id: undoId, state: "done" });
      rmSync(journal, { recursive: true });

      const resumed = await cmdExecute([r.id], { ...EXEC, resume: true }, { tagIo: subprocessTagIo([join(w.tmp, "no-such-python"), TAG_IO_SCRIPT]) });
      expect(resumed.errors).toEqual([]); // the record exists: no tag_io needed
      expect(readFileSync(recordPath, "utf8")).toBe(written);
      const records = readJournal(journal).filter((x) => x.sidecar_id === r.id && x.event === "placed");
      expect(records.map((x) => x.undo_id)).toEqual([undoId]);
      expect(doc(r)).toMatchObject({ status: "placed", tag_choices: { undo_id: undoId, applied_at: expect.any(String) } });
    } finally {
      process.env.INTAKE_RULES_DIR = w.rules;
    }
  }, 60_000);
});
