// `intake tag-apply --undo <undo_id>` (tag plan step 9, "Journal and undo";
// src/commands-tagapply.ts, src/libwrite.ts): a round trip back to the
// original tags with mtime kept; `changed_since` for a field edited since;
// E_UNDO_CONFLICT when nothing applies; the wrong release, an unknown id, a
// malformed id and a record that is not done; undo of an execute-written
// record (hand-made, and through a real execute under mutagen); the undo's
// own record, so an undo can be undone; `retag_undone` journaled and
// `undone_at` set; a crash in an undo write; `tags`' undo list.
//
// Fake FLAC files and a fake tag_io (libwrite-helpers.ts), and a real tag_io
// case under a mutagen Python (skipped when there is none). Synthetic names,
// temp dirs, no network.

import { afterAll, afterEach, beforeAll, describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { audioHash } from "../src/audioHash.ts";
import { cmdExecute } from "../src/commands-p3.ts";
import { cmdTagApply, type TagApplyData, type TagApplyOpts } from "../src/commands-tagapply.ts";
import { cmdTags, type TagsRelease } from "../src/commands-tags.ts";
import { readJournal } from "../src/journal.ts";
import { libWriteHooks } from "../src/libwrite.ts";
import { readSidecar, serializeSidecar } from "../src/sidecar.ts";
import type { TagIoClient } from "../src/tagio.ts";
import { writeUndoRecord } from "../src/undo.ts";
import { editFakeTags, fakeTags, fileTagIo, OLD_MTIME_S, placeRelease, snapshot, tempDirsIn, type Placed } from "./libwrite-helpers.ts";
import { closeWorld, findMutagenPython, NO_DISCOGS, nextId, openWorld, proposal, realTagIo, sidecar, type World } from "./tagapply-helpers.ts";

const PYTHON = findMutagenPython();
const UNDO_ID = /^u_[0-9a-f]{12}$/;

const OPTS: TagApplyOpts = {
  json: true, dryRun: false, force: false, filters: {}, choices: null, allBetter: false, fields: null, clear: false, rememberArtist: false,
  undo: null, recover: false, mb: null, discogs: null, releaseDir: null,
};

let w: World;
beforeAll(() => {
  w = openWorld("tagundo");
});
afterEach(() => {
  libWriteHooks.at = undefined;
  libWriteHooks.crash = undefined;
});
afterAll(() => closeWorld(w));

const undoDir = () => join(dirname(w.journalPath), "intake-undo");
const undoRecord = (id: string) => JSON.parse(readFileSync(join(undoDir(), `${id}.json`), "utf8"));
const journal = () => readJournal(w.journalPath);
const cache = () => join(w.tmp, "cache");

async function apply(args: string[], opts: Partial<TagApplyOpts>, tagIo: TagIoClient = fileTagIo()) {
  const r = await cmdTagApply(args, { ...OPTS, ...opts }, { cacheDir: cache(), ...NO_DISCOGS, shim: null, tagIo });
  return { ...r, reply: r.data as TagApplyData };
}

function choicesFile(content: unknown): string {
  const p = join(w.tmp, `choices-${++w.seq}.json`);
  writeFileSync(p, JSON.stringify(content));
  return p;
}

const F1 = "01 First.flac";
const F2 = "02 Second.flac";
const TAGS: Record<string, Record<string, string[]>> = {
  [F1]: { TITLE: ["Frist"], ARTIST: ["Example Artist"], ALBUM: ["Example Album"] },
  [F2]: { TITLE: ["Secnod"], ARTIST: ["Example Artist"], ALBUM: ["Example Album"] },
};
/** TITLE on both files, and ALBUM for the album. */
const CHOICES = {
  changes: [
    { path: F1, field: "TITLE", source: "user", value: ["First"], expect: ["Frist"] },
    { path: F2, field: "TITLE", source: "discogs", value: ["Second"], expect: ["Secnod"] },
    { path: null, field: "ALBUM", source: "mb", value: ["Example Album (Deluxe)"], expect: [{ value: ["Example Album"], paths: [F1, F2] }] },
  ],
};

/** A placed release with CHOICES written; returns it and the write's undo id. */
async function written(): Promise<{ rel: Placed; undoId: string; before: Record<string, string> }> {
  const rel = placeRelease(w, TAGS);
  const before = snapshot(rel.dir);
  const r = await apply([rel.id], { choices: choicesFile(CHOICES) });
  expect(r.errors).toEqual([]);
  return { rel, undoId: r.reply.undo_id!, before };
}

describe("tag-apply --undo", () => {
  test("a round trip back to the original tags with mtime kept; retag_undone journaled; undone_at set; the undo's own record", async () => {
    const { rel, undoId, before } = await written();
    const lines = journal().length;
    const r = await apply([rel.id], { undo: undoId });
    expect(r.errors).toEqual([]);
    const redo = r.reply.undo_id!;
    expect(redo).toMatch(UNDO_ID);
    expect(redo).not.toBe(undoId);
    expect(r.reply).toEqual({
      id: rel.id, root_path: rel.root, release_dir: rel.dir, mode: "undone", recovered: null,
      applied: [
        { path: F1, field: "TITLE", scope: "track", before: ["First"], after: ["Frist"], source: "undo" },
        { path: F1, field: "ALBUM", scope: "album", before: ["Example Album (Deluxe)"], after: ["Example Album"], source: "undo" },
        { path: F2, field: "TITLE", scope: "track", before: ["Second"], after: ["Secnod"], source: "undo" },
        { path: F2, field: "ALBUM", scope: "album", before: ["Example Album (Deluxe)"], after: ["Example Album"], source: "undo" },
      ],
      skipped: [], target_path: null, replaced_spelling: null, replaced_spellings: [], undo_id: redo, issues: [],
    });
    for (const p of [F1, F2]) {
      expect(fakeTags(join(rel.dir, p))).toEqual(TAGS[p]!);
      expect(statSync(join(rel.dir, p)).mtimeMs).toBe(OLD_MTIME_S * 1000);
    }
    expect(snapshot(rel.dir)).toEqual(before); // the fake writer rewrites the same bytes: the round trip is exact
    expect(tempDirsIn(rel.dir)).toEqual([]);
    expect(journal().slice(lines)).toEqual([{
      seq: expect.any(Number), ts: expect.any(String), event: "retag_undone", sidecar_id: rel.id, audio_hashes: Object.values(rel.keys),
      target_path: rel.dir, cli_version: "0.3.0", undo_id: undoId, redo_id: redo, tag_changes: 4,
    }]);
    // The undone record is kept, with undone_at; the undo's own record undoes it.
    expect(undoRecord(undoId)).toMatchObject({ state: "done", undone_at: expect.stringMatching(/^\d{4}-\d{2}-\d{2}T/) });
    expect(undoRecord(redo)).toMatchObject({
      undo_id: redo, sidecar_id: rel.id, release_dir: rel.dir, state: "done", undoes: undoId,
      files: [
        { path: F1, before: { TITLE: ["First"], ALBUM: ["Example Album (Deluxe)"] }, after: { TITLE: ["Frist"], ALBUM: ["Example Album"] } },
        { path: F2, before: { TITLE: ["Second"], ALBUM: ["Example Album (Deluxe)"] }, after: { TITLE: ["Secnod"], ALBUM: ["Example Album"] } },
      ],
    });

    // tags lists both, newest first.
    const t = await cmdTags([rel.id], { ...OPTS, offline: true, refresh: false }, { tagIo: fileTagIo(), shim: null, ...NO_DISCOGS, cacheDir: cache() });
    expect((t.data as TagsRelease[])[0]!.undo).toEqual([
      { undo_id: redo, ts: expect.any(String), tag_changes: 4, state: "done" },
      { undo_id: undoId, ts: expect.any(String), tag_changes: 4, state: "done" },
    ]);

    // The undo can be undone: the write comes back.
    const again = await apply([rel.id], { undo: redo });
    expect(again.errors).toEqual([]);
    expect(fakeTags(join(rel.dir, F1))).toEqual({ ...TAGS[F1], TITLE: ["First"], ALBUM: ["Example Album (Deluxe)"] });
    expect(journal().at(-1)).toMatchObject({ event: "retag_undone", undo_id: redo, redo_id: again.reply.undo_id });
  });

  test("a field edited since is skipped changed_since; the rest is undone (exit 0)", async () => {
    const { rel, undoId } = await written();
    editFakeTags(join(rel.dir, F2), { ...fakeTags(join(rel.dir, F2)), TITLE: ["Second (Edited)"] });
    const r = await apply([rel.id], { undo: undoId });
    expect(r.errors).toEqual([]);
    expect(r.reply.skipped).toEqual([{ path: F2, field: "TITLE", scope: "track", reason: "changed_since" }]);
    expect(r.reply.applied.map((a) => [a.path, a.field])).toEqual([[F1, "TITLE"], [F1, "ALBUM"], [F2, "ALBUM"]]);
    expect(fakeTags(join(rel.dir, F2))).toEqual({ ...TAGS[F2], TITLE: ["Second (Edited)"] });
    expect(fakeTags(join(rel.dir, F1))).toEqual(TAGS[F1]!);
  });

  test("nothing applicable: E_UNDO_CONFLICT (exit 2, data null), the reasons in the message; nothing written", async () => {
    const { rel, undoId } = await written();
    for (const p of [F1, F2]) editFakeTags(join(rel.dir, p), { TITLE: ["Edited"], ALBUM: ["Edited"] });
    const before = snapshot(rel.dir);
    const lines = journal().length;
    const r = await apply([rel.id], { undo: undoId });
    expect(r.data).toBeNull();
    expect(r.exitCode).toBe(2);
    expect(r.errors).toEqual([{ code: "E_UNDO_CONFLICT", msg: expect.stringContaining(`${F1} TITLE: changed_since`), path: rel.dir }]);
    expect(snapshot(rel.dir)).toEqual(before);
    expect(journal()).toHaveLength(lines);
    expect(undoRecord(undoId).undone_at).toBeUndefined();
  });

  test("the wrong release: E_BAD_ARGS; an unknown id: E_NOT_FOUND; a malformed id: E_BAD_ARGS; a record not done: E_BAD_ARGS", async () => {
    const a = await written();
    const b = await written();
    const wrong = await apply([b.rel.id], { undo: a.undoId });
    expect(wrong.errors).toEqual([{ code: "E_BAD_ARGS", msg: expect.stringContaining("another release"), path: b.rel.dir }]);
    const wrongDir = await apply([], { releaseDir: b.rel.dir, undo: a.undoId });
    expect(wrongDir.errors[0]!.code).toBe("E_BAD_ARGS");
    const unknown = await apply([a.rel.id], { undo: "u_000000000000" });
    expect(unknown.errors).toEqual([{ code: "E_NOT_FOUND", msg: "no undo record u_000000000000", path: a.rel.dir }]);
    expect((await apply([a.rel.id], { undo: "../../etc" })).errors[0]).toMatchObject({ code: "E_BAD_ARGS", msg: expect.stringContaining("--undo takes") });
    writeUndoRecord(w.journalPath, { ...undoRecord(a.undoId), state: "rolled_back" });
    const notDone = await apply([a.rel.id], { undo: a.undoId });
    expect(notDone.errors).toEqual([{ code: "E_BAD_ARGS", msg: expect.stringContaining("is rolled_back"), path: a.rel.dir }]);
    // By --release-dir, the record's release_dir matches.
    writeUndoRecord(w.journalPath, { ...undoRecord(a.undoId), state: "done" });
    const byDir = await apply([], { releaseDir: a.rel.dir, undo: a.undoId });
    expect(byDir.errors).toEqual([]);
    expect(byDir.reply.mode).toBe("undone");
  });

  test("a dry run says what would be undone and writes nothing", async () => {
    const { rel, undoId } = await written();
    const before = snapshot(rel.dir);
    const lines = journal().length;
    const r = await apply([rel.id], { undo: undoId, dryRun: true });
    expect(r.errors).toEqual([]);
    expect(r.reply).toMatchObject({ mode: "undone", undo_id: null, applied: expect.arrayContaining([expect.objectContaining({ path: F1, field: "TITLE" })]) });
    expect(snapshot(rel.dir)).toEqual(before);
    expect(journal()).toHaveLength(lines);
  });

  test("an execute-written record (hand-made in execute's shape) is undone", async () => {
    const after = { [F1]: { ...TAGS[F1], TITLE: ["First (Chosen)"] }, [F2]: TAGS[F2]! };
    const rel = placeRelease(w, after);
    const undoId = "u_00000000e7ec";
    writeUndoRecord(w.journalPath, {
      undo_id: undoId, sidecar_id: rel.id, release_dir: rel.dir, state: "done", ts: "2026-11-26T00:00:00+01:00", cli_version: "0.3.0",
      files: [{ path: F1, audio_hash: rel.keys[F1]!, before: { TITLE: ["Frist"] }, after: { TITLE: ["First (Chosen)"] } }],
    });
    const r = await apply([rel.id], { undo: undoId });
    expect(r.errors).toEqual([]);
    expect(fakeTags(join(rel.dir, F1))).toEqual(TAGS[F1]!);
    expect(journal().at(-1)).toMatchObject({ event: "retag_undone", undo_id: undoId, sidecar_id: rel.id, tag_changes: 1 });
  });

  test("a file whose audio_hash key is not the record's: every field changed_since", async () => {
    const { rel, undoId } = await written();
    const rec = undoRecord(undoId);
    rec.files[0].audio_hash = "flacmd5:" + "0".repeat(31) + "1";
    writeUndoRecord(w.journalPath, rec);
    const r = await apply([rel.id], { undo: undoId });
    expect(r.errors).toEqual([]);
    expect(r.reply.skipped).toEqual([
      { path: F1, field: "TITLE", scope: "track", reason: "changed_since" },
      { path: F1, field: "ALBUM", scope: "album", reason: "changed_since" },
    ]);
  });

  test("a crash in an undo write: recovery journals retag_undone and sets undone_at", async () => {
    const { rel, undoId } = await written();
    libWriteHooks.crash = true;
    libWriteHooks.at = (s) => {
      if (s === "commit_journal") throw new Error("crash");
    };
    await expect(apply([rel.id], { undo: undoId })).rejects.toThrow("crash");
    libWriteHooks.crash = undefined;
    libWriteHooks.at = undefined;
    expect(undoRecord(undoId).undone_at).toBeUndefined();
    const r = await apply([rel.id], { recover: true });
    expect(r.reply.recovered).toBe("finished");
    const line = { ...journal().at(-1)! }; // a copy: toMatchObject with matchers writes into what it receives
    const redo = line.redo_id!;
    expect(redo).toMatch(UNDO_ID);
    expect(line).toMatchObject({ event: "retag_undone", undo_id: undoId, tag_changes: 4 });
    expect(undoRecord(redo)).toMatchObject({ state: "done", undoes: undoId });
    expect(undoRecord(undoId).undone_at).toEqual(expect.any(String));
    expect(fakeTags(join(rel.dir, F1))).toEqual(TAGS[F1]!);
  });

  test("--undo recovers an interrupted write first", async () => {
    const { rel, undoId } = await written();
    libWriteHooks.crash = true;
    libWriteHooks.at = (s, p) => {
      if (s === "swap_place" && p === F2) throw new Error("crash");
    };
    const more = choicesFile({ changes: [{ path: F1, field: "ARTIST", source: "user", value: ["Other"], expect: ["Example Artist"] }, { path: F2, field: "ARTIST", source: "user", value: ["Other"], expect: ["Example Artist"] }] });
    await expect(apply([rel.id], { choices: more })).rejects.toThrow("crash");
    libWriteHooks.crash = undefined;
    libWriteHooks.at = undefined;
    const r = await apply([rel.id], { undo: undoId });
    expect(r.errors).toEqual([]);
    expect(r.reply).toMatchObject({ mode: "undone", recovered: "rolled_back" });
    for (const p of [F1, F2]) expect(fakeTags(join(rel.dir, p))).toEqual(TAGS[p]!);
  });
});

// ---------------------------------------------------------------- real tag_io

describe.skipIf(PYTHON === null)("real tag_io", () => {
  test("undo of an execute-written record: the library files get the income tags back, mtime and audio_hash kept", async () => {
    const tagIo = realTagIo(PYTHON!);
    const n = ++w.seq;
    const dir = join(w.income, `Example Artist - Example Album ${n}`);
    mkdirSync(dir, { recursive: true });
    const files = { "01 First.flac": ["-c:a", "flac"], "02 Second.mp3": ["-c:a", "libmp3lame", "-b:a", "128k", "-id3v2_version", "3"] };
    const titles: Record<string, string> = { "01 First.flac": "First", "02 Second.mp3": "Second" };
    for (const [p, codec] of Object.entries(files)) {
      const ff = Bun.spawnSync([
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i", `sine=frequency=${500 + n}:duration=0.3:sample_rate=44100`,
        "-metadata", `title=${titles[p]}`, "-metadata", "artist=Example Artist", ...codec, join(dir, p),
      ]);
      expect(ff.exitCode).toBe(0);
    }
    const keyed = [];
    for (const p of Object.keys(files)) keyed.push({ path: p, hash: (await audioHash(join(dir, p))).hash });
    const id = nextId(w);
    const target = join(w.tierRoot, "[Example]", "[Releases]", `Example Artist [2004] Example Album ${n}`);
    const sidecarPath = join(dir, ".intake.json");
    writeFileSync(sidecarPath, serializeSidecar(sidecar(id, keyed, { status: "approved", proposal: proposal(target) })));
    const stored = await cmdTagApply([id], {
      ...OPTS,
      choices: choicesFile({
        changes: [
          { path: "01 First.flac", field: "TITLE", source: "user", value: ["First (Chosen)"], expect: ["First"] },
          { path: "02 Second.mp3", field: "TITLE", source: "user", value: ["Second (Chosen)"], expect: ["Second"] },
        ],
      }),
    }, { tagIo, shim: null, ...NO_DISCOGS });
    expect(stored.errors).toEqual([]);
    const placed = await cmdExecute([id], { json: true, dryRun: false, force: false, filters: {}, approved: false, resume: false }, { tagIo });
    expect(placed.errors).toEqual([]);
    const undoId = readSidecar(sidecarPath)!.tag_choices!.undo_id!;
    expect(undoId).toMatch(UNDO_ID);
    const mtimes = Object.fromEntries(Object.keys(files).map((p) => [p, statSync(join(target, p)).mtimeMs]));

    const r = await apply([id], { undo: undoId }, tagIo);
    expect(r.errors).toEqual([]);
    expect(r.reply).toMatchObject({ mode: "undone", release_dir: target });
    const reads = await tagIo.read(target, Object.keys(files));
    expect(reads.files.map((f) => f.fields!.TITLE.values)).toEqual([["First"], ["Second"]]);
    for (const k of keyed) {
      expect((await audioHash(join(target, k.path))).hash).toBe(k.hash);
      expect(statSync(join(target, k.path)).mtimeMs).toBe(mtimes[k.path]!);
    }
    expect(readJournal(w.journalPath).at(-1)).toMatchObject({ event: "retag_undone", sidecar_id: id, undo_id: undoId, target_path: target });
    expect(existsSync(join(target, `.intake-tmp-${r.reply.undo_id}`))).toBe(false);
  }, 60_000);
});
