// `intake tag-apply` on a release in the library (tag plan step 9;
// src/libwrite.ts writeLibrary, src/commands-tagapply.ts): the two-phase
// write lands with mtime, flags and audio_hash kept; the journal's
// `retagged` record carries the current path; only files with a change are
// copied; an injected failure in each phase renames everything back; an edit
// between prepare and swap is caught; uchg on files, the release dir and a
// disc dir is handled and restored; the library form's checks; the album
// lock; --all-better comparing with no lock held (another writer takes the
// lock meanwhile, an edit made meanwhile is a conflict, a root placed
// meanwhile is E_BAD_STATUS); a stale comparison (files_from income on a
// placed release) is E_BAD_STATUS; addressing by --release-dir (by path,
// by hashes after a manual move) and by an id whose sidecar is gone.
//
// Logic cases use fake FLAC files (libwrite-helpers.ts: the audio_hash key is
// the STREAMINFO MD5, the tags a JSON block) and a fake tag_io that rewrites
// them. One case runs the real tag_io under a mutagen Python through the CLI
// (skipped when there is none). Synthetic names, temp dirs, no network.

import { afterAll, afterEach, beforeAll, describe, expect, test } from "bun:test";
import { copyFileSync, existsSync, mkdirSync, readFileSync, renameSync, rmSync, statSync, truncateSync, utimesSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { resolveReleases } from "../src/address.ts";
import { audioHash } from "../src/audioHash.ts";
import { cmdTagApply, type TagApplyData, type TagApplyDeps, type TagApplyOpts } from "../src/commands-tagapply.ts";
import { cmdTags, type TagsRelease } from "../src/commands-tags.ts";
import { appendJournal, nextSeq, readJournal } from "../src/journal.ts";
import { libWriteHooks, type LibWriteStep } from "../src/libwrite.ts";
import { lockDefaults, readLockHolder } from "../src/lock.ts";
import type { ShimReleaseResult } from "../src/providers.ts";
import { readSidecar, serializeSidecar } from "../src/sidecar.ts";
import type { TagIoClient } from "../src/tagio.ts";
import { CLI_VERSION, type JsonError, type Status } from "../src/types.ts";
import { isolatedEnv } from "./helpers.ts";
import {
  clearUchgTree, editFakeTags, fakeTags, fileTagIo, hasUchg, OLD_MTIME_S, placeRelease, setUchg, snapshot, tempDirsIn, undoFiles, undoRoot,
} from "./libwrite-helpers.ts";
import {
  closeWorld, findMutagenPython, MBID, mbRelease, NO_DISCOGS, nextId, openWorld, sidecar, writeRules, type World,
} from "./tagapply-helpers.ts";

const CLI = join(import.meta.dir, "..", "src", "cli.ts");
const HOLDER = join(import.meta.dir, "fakes", "lock-holder.ts");
const PYTHON = findMutagenPython();
const UNDO_ID = /^u_[0-9a-f]{12}$/;

const OPTS: TagApplyOpts = {
  json: true, dryRun: false, force: false, filters: {}, choices: null, allBetter: false, fields: null, clear: false, rememberArtist: false,
  undo: null, recover: false, mb: null, discogs: null, releaseDir: null,
};

let w: World;
beforeAll(() => {
  w = openWorld("taglib");
});
afterEach(() => {
  libWriteHooks.at = undefined;
  libWriteHooks.crash = undefined;
});
afterAll(() => {
  clearUchgTree(w.tmp);
  closeWorld(w);
});

/** Every record in the undo store, as `<sidecar id>/<undo id>` (one dir per album). */
const undoIds = (): string[] => [...undoFiles(w.journalPath).values()].map((p) => p.slice(undoRoot(w.journalPath).length + 1, -5)).sort();
/** The record `id` in album `album`'s dir. */
const undoRecord = (album: string, id: string) => JSON.parse(readFileSync(join(undoRoot(w.journalPath), album, `${id}.json`), "utf8"));
const journal = () => readJournal(w.journalPath);

async function apply(args: string[], opts: Partial<TagApplyOpts>, tagIo: TagIoClient = fileTagIo(), extra: Partial<TagApplyDeps> = {}) {
  const r = await cmdTagApply(args, { ...OPTS, ...opts }, { cacheDir: join(w.tmp, "cache"), ...NO_DISCOGS, shim: null, tagIo, ...extra });
  return { ...r, reply: r.data as TagApplyData };
}

function choicesFile(content: unknown): string {
  const p = join(w.tmp, `choices-${++w.seq}.json`);
  writeFileSync(p, JSON.stringify(content));
  return p;
}

const F1 = "01 First.flac";
const F2 = "02 Second.flac";
const F3 = "03 Third.flac";
const TAGS = {
  [F1]: { TITLE: ["Frist"], ARTIST: ["Example Artist"], ALBUMARTIST: ["Example Artist"], ALBUM: ["Example Album"], TRACKNUMBER: ["1"] },
  [F2]: { TITLE: ["Second"], ARTIST: ["Example Artist"], ALBUM: ["Example Album"], TRACKNUMBER: ["2"] },
  [F3]: { TITLE: ["Third"], ARTIST: ["Example Artist"], ALBUMARTIST: ["Example Artist"], ALBUM: ["Example Album"], TRACKNUMBER: ["3"] },
};
/** A track TITLE on F1, and ALBUMARTIST for the album: a fill on F2, already the value on F1 and F3. */
const CHOICES = {
  releases: { mb: null, discogs: null },
  changes: [
    { path: F1, field: "TITLE", source: "user", value: ["First"], expect: ["Frist"] },
    { path: null, field: "ALBUMARTIST", source: "mb", value: ["Example Artist"], expect: [{ value: ["Example Artist"], paths: [F1, F3] }, { value: [], paths: [F2] }] },
  ],
};

// ---------------------------------------------------------------- the write

describe("library write", () => {
  test("the write lands: tags written, mtime kept, audio_hash unchanged, only changed files copied, retagged record, undo record", async () => {
    const rel = placeRelease(w, TAGS);
    const before = snapshot(rel.dir);
    const sidecarBytes = readFileSync(rel.sidecarPath!, "utf8");
    const ino = (p: string) => statSync(join(rel.dir, p)).ino;
    const inodes = { [F1]: ino(F1), [F2]: ino(F2), [F3]: ino(F3) };
    const lines = journal().length;
    const tagIo = fileTagIo();
    const r = await apply([rel.id], { choices: choicesFile(CHOICES) }, tagIo);
    expect(r.errors).toEqual([]);
    expect(r.exitCode).toBe(0);
    const undoId = r.reply.undo_id!;
    expect(undoId).toMatch(UNDO_ID);
    expect(r.reply).toEqual({
      id: rel.id, root_path: rel.root, release_dir: rel.dir, mode: "written", recovered: null,
      applied: [
        { path: F1, field: "TITLE", scope: "track", before: ["Frist"], after: ["First"], source: "user" },
        { path: F1, field: "ALBUMARTIST", scope: "album", before: ["Example Artist"], after: ["Example Artist"], source: "mb" },
        { path: F3, field: "ALBUMARTIST", scope: "album", before: ["Example Artist"], after: ["Example Artist"], source: "mb" },
        { path: F2, field: "ALBUMARTIST", scope: "album", before: [], after: ["Example Artist"], source: "mb" },
      ],
      skipped: [], target_path: null, replaced_spellings: [], undo_id: undoId, issues: [],
    });

    // The tags; the untouched file is the same file; mtime and audio_hash kept.
    expect(fakeTags(join(rel.dir, F1))).toEqual({ ...TAGS[F1], TITLE: ["First"] });
    expect(fakeTags(join(rel.dir, F2))).toEqual({ ...TAGS[F2], ALBUMARTIST: ["Example Artist"] });
    const after = snapshot(rel.dir);
    expect(after[F3]).toBe(before[F3]!);
    expect(ino(F3)).toBe(inodes[F3]!);
    expect(ino(F1)).not.toBe(inodes[F1]!); // the written copy took its place
    for (const p of [F1, F2, F3]) {
      expect(statSync(join(rel.dir, p)).mtimeMs).toBe(OLD_MTIME_S * 1000);
      expect((await audioHash(join(rel.dir, p))).hash).toBe(rel.keys[p]!);
    }
    expect(tagIo.writes.map((j) => j.files.map((f) => f.path))).toEqual([[F1, F2]]);
    expect(tempDirsIn(rel.dir)).toEqual([]);
    expect(readFileSync(rel.sidecarPath!, "utf8")).toBe(sidecarBytes); // nothing stored in the sidecar

    // The journal: one retagged record with the release's hashes and current path.
    expect(journal().slice(lines)).toEqual([{
      seq: expect.any(Number), ts: expect.stringMatching(/^\d{4}-\d{2}-\d{2}T/), event: "retagged", sidecar_id: rel.id,
      audio_hashes: Object.values(rel.keys), target_path: rel.dir, cli_version: CLI_VERSION, undo_id: undoId, tag_changes: 2,
    }]);
    expect(undoRecord(rel.id, undoId)).toEqual({
      undo_id: undoId, sidecar_id: rel.id, release_dir: rel.dir, state: "done", ts: expect.any(String), cli_version: CLI_VERSION,
      files: [
        { path: F1, audio_hash: rel.keys[F1], before: { TITLE: ["Frist"] }, after: { TITLE: ["First"] } },
        { path: F2, audio_hash: rel.keys[F2], before: { ALBUMARTIST: [] }, after: { ALBUMARTIST: ["Example Artist"] } },
      ],
    });
  });

  test("a gc_done sidecar's release is written the same way", async () => {
    const rel = placeRelease(w, TAGS, { status: "gc_done" });
    const r = await apply([rel.id], { choices: choicesFile(CHOICES) });
    expect(r.errors).toEqual([]);
    expect(r.reply).toMatchObject({ mode: "written", release_dir: rel.dir, undo_id: expect.stringMatching(UNDO_ID) });
    expect(fakeTags(join(rel.dir, F1)).TITLE).toEqual(["First"]);
  });

  test("the checks run against the library files: bad_path, unknown_field, bad_expect, not_writable, conflict skipped; the rest written", async () => {
    const rel = placeRelease(w, TAGS, { keys: { [F3]: "fsha1:0123456789abcdef0123456789abcdef01234567" } });
    const r = await apply([rel.id], {
      choices: choicesFile({
        changes: [
          { path: "04 Missing.flac", field: "TITLE", source: "user", value: ["X"], expect: [] },
          { path: null, field: "GENRE", source: "user", value: ["X"], expect: [] },
          { path: null, field: "ALBUM", source: "user", value: ["X"], expect: [{ value: ["Example Album"], paths: [F1, F2] }] },
          { path: F3, field: "TITLE", source: "user", value: ["Third!"], expect: ["Third"] },
          { path: F2, field: "TITLE", source: "user", value: ["Second!"], expect: ["Not Second"] },
          { path: F1, field: "TITLE", source: "user", value: ["First"], expect: ["Frist"] },
        ],
      }),
    });
    expect(r.errors).toEqual([]);
    expect(r.reply.applied).toEqual([{ path: F1, field: "TITLE", scope: "track", before: ["Frist"], after: ["First"], source: "user" }]);
    expect(r.reply.skipped).toEqual([
      { path: "04 Missing.flac", field: "TITLE", scope: "track", reason: "bad_path" },
      { path: null, field: "GENRE", scope: "album", reason: "unknown_field" },
      { path: null, field: "ALBUM", scope: "album", reason: "bad_expect" },
      { path: F3, field: "TITLE", scope: "track", reason: "not_writable" },
      { path: F2, field: "TITLE", scope: "track", reason: "conflict" },
    ]);
    expect(fakeTags(join(rel.dir, F1)).TITLE).toEqual(["First"]);
    expect(fakeTags(join(rel.dir, F2)).TITLE).toEqual(["Second"]);
  });

  test("nothing applicable: E_TAG_CONFLICT (exit 2), the reasons in the message; nothing copied, written or journaled", async () => {
    const rel = placeRelease(w, TAGS);
    const before = snapshot(rel.dir);
    const lines = journal().length;
    const ids = undoIds();
    const r = await apply([rel.id], {
      choices: choicesFile({ changes: [{ path: F1, field: "TITLE", source: "user", value: ["First"], expect: ["Something Else"] }] }),
    });
    expect(r.data).toBeNull();
    expect(r.exitCode).toBe(2);
    expect(r.errors).toEqual([{ code: "E_TAG_CONFLICT", msg: expect.stringContaining(`${F1} TITLE: conflict`), path: rel.dir }]);
    expect(snapshot(rel.dir)).toEqual(before);
    expect(journal()).toHaveLength(lines);
    expect(undoIds()).toEqual(ids);
  });

  test("nothing applicable without a conflict (a not_writable file, an unknown field): E_NO_CHANGES; nothing copied, written or journaled", async () => {
    const rel = placeRelease(w, TAGS, { keys: { [F3]: "fsha1:0123456789abcdef0123456789abcdef01234567" } });
    const before = snapshot(rel.dir);
    const lines = journal().length;
    const ids = undoIds();
    const r = await apply([rel.id], {
      choices: choicesFile({ changes: [
        { path: F3, field: "TITLE", source: "user", value: ["Third!"], expect: ["Third"] },
        { path: null, field: "GENRE", source: "user", value: ["X"], expect: [] },
      ] }),
    });
    expect(r.data).toBeNull();
    expect(r.exitCode).toBe(2);
    expect(r.errors).toEqual([{
      code: "E_NO_CHANGES", msg: `nothing to apply: 2 change(s) skipped (${F3} TITLE: not_writable; album GENRE: unknown_field)`, path: rel.dir,
    }]);
    expect(snapshot(rel.dir)).toEqual(before);
    expect(journal()).toHaveLength(lines);
    expect(undoIds()).toEqual(ids);
  });

  test("values already in place: written mode, no copy, no undo record, no journal line", async () => {
    const rel = placeRelease(w, TAGS);
    const before = snapshot(rel.dir);
    const lines = journal().length;
    const tagIo = fileTagIo();
    const r = await apply([rel.id], {
      choices: choicesFile({ changes: [{ path: F2, field: "TITLE", source: "user", value: ["Second"], expect: ["Second"] }] }),
    }, tagIo);
    expect(r.errors).toEqual([]);
    expect(r.reply).toMatchObject({ mode: "written", undo_id: null, applied: [{ path: F2, field: "TITLE" }] });
    expect(tagIo.writes).toEqual([]);
    expect(snapshot(rel.dir)).toEqual(before);
    expect(journal()).toHaveLength(lines);
  });

  test("a field found changed at write time is skipped as conflict; the other files are written", async () => {
    const rel = placeRelease(w, TAGS);
    // An edit to F1 after the check read, before its copy: the copy holds it, so the write's expect fails.
    libWriteHooks.at = (step, path) => {
      if (step === "copy" && path === F1) editFakeTags(join(rel.dir, F1), { ...TAGS[F1], TITLE: ["Edited"] });
    };
    const r = await apply([rel.id], { choices: choicesFile(CHOICES) });
    expect(r.errors).toEqual([]);
    expect(r.reply.applied.map((a) => [a.path, a.field])).toEqual([[F1, "ALBUMARTIST"], [F3, "ALBUMARTIST"], [F2, "ALBUMARTIST"]]);
    expect(r.reply.skipped).toEqual([{ path: F1, field: "TITLE", scope: "track", reason: "conflict" }]);
    expect(fakeTags(join(rel.dir, F1)).TITLE).toEqual(["Edited"]); // the newer edit is kept
    expect(fakeTags(join(rel.dir, F2)).ALBUMARTIST).toEqual(["Example Artist"]);
    expect(undoRecord(rel.id, r.reply.undo_id!).files.map((f: { path: string }) => f.path)).toEqual([F2]);
  });

  test("every change found changed at write time: E_TAG_CONFLICT, nothing journaled, the edit kept", async () => {
    const rel = placeRelease(w, TAGS);
    libWriteHooks.at = (step, path) => {
      if (step === "copy" && path === F1) editFakeTags(join(rel.dir, F1), { ...TAGS[F1], TITLE: ["Edited"] });
    };
    const lines = journal().length;
    const ids = undoIds();
    const r = await apply([rel.id], {
      choices: choicesFile({ changes: [{ path: F1, field: "TITLE", source: "user", value: ["First"], expect: ["Frist"] }] }),
    });
    expect(r.data).toBeNull();
    expect(r.errors).toEqual([{ code: "E_TAG_CONFLICT", msg: `nothing to apply: ${F1} TITLE: conflict`, path: rel.dir }]);
    expect(fakeTags(join(rel.dir, F1)).TITLE).toEqual(["Edited"]);
    expect(journal()).toHaveLength(lines);
    expect(undoIds()).toEqual(ids);
  });
});

describe("--remember-artist on a library write", () => {
  test("the applied artist spelling is remembered after the write; a dry run saves nothing", async () => {
    const rules = join(w.tmp, `rules-remember-${++w.seq}`);
    writeRules(w, rules);
    const list = join(rules, "artist-spelling.yaml");
    writeFileSync(list, 'canonical: ["Apis"]\n');
    process.env.INTAKE_RULES_DIR = rules;
    try {
      const rel = placeRelease(w, { [F1]: { ARTIST: ["apis"] }, [F2]: { ARTIST: ["apis"] } });
      const file = choicesFile({
        changes: [
          { path: F1, field: "ARTIST", source: "user", value: ["Åpìs"], expect: ["apis"] },
          { path: F2, field: "ARTIST", source: "user", value: ["Åpìs"], expect: ["apis"] },
        ],
      });
      const dry = await apply([rel.id], { choices: file, rememberArtist: true, dryRun: true });
      expect(dry.reply).toMatchObject({ mode: "written", replaced_spellings: ["Apis"] });
      expect(readFileSync(list, "utf8")).toBe('canonical: ["Apis"]\n');
      const r = await apply([rel.id], { choices: file, rememberArtist: true });
      expect(r.errors).toEqual([]);
      expect(r.reply).toMatchObject({ mode: "written", replaced_spellings: ["Apis"] });
      expect(fakeTags(join(rel.dir, F1)).ARTIST).toEqual(["Åpìs"]);
      expect((Bun.YAML.parse(readFileSync(list, "utf8")) as { canonical: string[] }).canonical).toEqual(["Åpìs"]);
    } finally {
      process.env.INTAKE_RULES_DIR = w.rules;
    }
  });
});

// ---------------------------------------------------------------- failures

describe("an injected failure in each phase renames everything back", () => {
  // Per-file steps fail on F2, the second file changed, so F1 is already
  // copied (prepare) or fully swapped (swap) and must be put back.
  const CASES: [LibWriteStep, boolean, string, boolean][] = [
    // step, on F2 only, code, undo record written (then rolled_back)
    ["copy", true, "E_TAG_WRITER", false],
    ["write", false, "E_TAG_WRITER", false],
    ["verify", false, "E_TAG_WRITER", false],
    ["write_ahead", false, "E_VERIFY", false],
    ["swap_check", true, "E_VERIFY", true],
    ["swap_clear", true, "E_VERIFY", true],
    ["swap_aside", true, "E_VERIFY", true],
    ["swap_place", true, "E_VERIFY", true],
    ["swap_times", true, "E_VERIFY", true],
    ["commit_journal", false, "E_VERIFY", true],
  ];
  for (const [step, perFile, code, recorded] of CASES) {
    test(`${step}: ${code}, nothing changed${recorded ? ", undo record rolled_back" : ", no undo record"}`, async () => {
      const rel = placeRelease(w, TAGS);
      const before = snapshot(rel.dir);
      const lines = journal().length;
      const ids = undoIds();
      libWriteHooks.at = (s, path) => {
        if (s === step && (!perFile || path === F2)) throw new Error(`injected failure at ${step}`);
      };
      const r = await apply([rel.id], { choices: choicesFile(CHOICES) });
      expect(r.data).toBeNull();
      expect(r.errors).toEqual([{ code, msg: expect.stringMatching(new RegExp(`injected failure at ${step}; nothing was changed$`)), path: rel.dir }]);
      expect(snapshot(rel.dir)).toEqual(before); // bytes, mtime, modes; no temp dir
      expect(journal()).toHaveLength(lines);
      const added = undoIds().filter((n) => !ids.includes(n));
      expect(added.length).toBe(recorded ? 1 : 0);
      if (recorded) {
        const [album, id] = added[0]!.split("/");
        expect(album).toBe(rel.id);
        expect(undoRecord(album!, id!)).toMatchObject({ state: "rolled_back", sidecar_id: rel.id });
      }
    });
  }

  test("a copy whose audio_hash changed: E_VERIFY, nothing changed", async () => {
    const rel = placeRelease(w, TAGS);
    const before = snapshot(rel.dir);
    const r = await apply([rel.id], { choices: choicesFile(CHOICES) }, fileTagIo({ corrupt: true }));
    expect(r.errors).toEqual([{ code: "E_VERIFY", msg: expect.stringContaining(`verify failed: hash mismatch: ${F1}`), path: rel.dir }]);
    expect(snapshot(rel.dir)).toEqual(before);
  });

  test("a copy cut short by the write, its header intact: E_VERIFY, nothing changed", async () => {
    const rel = placeRelease(w, TAGS);
    const before = snapshot(rel.dir);
    const io = fileTagIo();
    const cut: TagIoClient = {
      ...io,
      read: (dir, paths) => io.read(dir, paths),
      async write(job) {
        const reply = await io.write(job);
        const p = join(job.base_dir, F1);
        truncateSync(p, statSync(p).size - 100);
        return reply;
      },
    };
    const r = await apply([rel.id], { choices: choicesFile(CHOICES) }, cut);
    expect(r.errors).toEqual([{ code: "E_VERIFY", msg: expect.stringContaining(`truncated or damaged: ${F1}`), path: rel.dir }]);
    expect(snapshot(rel.dir)).toEqual(before);
  });

  test("a per-file writer error: E_TAG_WRITER, nothing changed", async () => {
    const rel = placeRelease(w, TAGS);
    const before = snapshot(rel.dir);
    const r = await apply([rel.id], { choices: choicesFile(CHOICES) }, fileTagIo({ fileError: { [F2]: "write_failed" } }));
    expect(r.errors).toEqual([{ code: "E_TAG_WRITER", msg: expect.stringContaining(`tag write failed: ${F2} (write_failed)`), path: rel.dir }]);
    expect(snapshot(rel.dir)).toEqual(before);
  });

  test("an edit between prepare and swap (size, or mtime only) aborts every file: E_TAG_CONFLICT; the edit is kept", async () => {
    for (const edit of ["size", "mtime"] as const) {
      const rel = placeRelease(w, TAGS);
      const before = snapshot(rel.dir);
      const lines = journal().length;
      const f2 = join(rel.dir, F2);
      libWriteHooks.at = (step, path) => {
        if (step !== "swap_check" || path !== F2) return;
        if (edit === "size") editFakeTags(f2, { ...TAGS[F2], TITLE: ["Second (edited in foobar2000)"] });
        else utimesSync(f2, OLD_MTIME_S + 60, OLD_MTIME_S + 60);
      };
      const r = await apply([rel.id], { choices: choicesFile(CHOICES) });
      expect(r.errors).toEqual([{ code: "E_TAG_CONFLICT", msg: expect.stringContaining(`${F2} changed while its tags were written`), path: rel.dir }]);
      const now = snapshot(rel.dir);
      expect(now[F1]).toBe(before[F1]!); // swapped, then renamed back
      expect(now[F3]).toBe(before[F3]!);
      if (edit === "size") expect(fakeTags(f2).TITLE).toEqual(["Second (edited in foobar2000)"]);
      else expect(statSync(f2).mtimeMs).toBe((OLD_MTIME_S + 60) * 1000);
      expect(tempDirsIn(rel.dir)).toEqual([]);
      expect(journal()).toHaveLength(lines);
    }
  });
});

// ---------------------------------------------------------------- uchg

describe("uchg (an SMB share's DOS read-only attribute)", () => {
  test("on a file and on the release dir: cleared for the write, the new file and the dir get it back", async () => {
    const rel = placeRelease(w, TAGS);
    const f1 = join(rel.dir, F1);
    setUchg(f1, true);
    setUchg(rel.dir, true);
    try {
      const r = await apply([rel.id], { choices: choicesFile(CHOICES) });
      expect(r.errors).toEqual([]);
      expect(fakeTags(f1).TITLE).toEqual(["First"]);
      expect(hasUchg(f1)).toBe(true);
      expect(hasUchg(rel.dir)).toBe(true);
      expect(hasUchg(join(rel.dir, F2))).toBe(false);
      expect(statSync(f1).mtimeMs).toBe(OLD_MTIME_S * 1000);
      expect(tempDirsIn(rel.dir)).toEqual([]);
    } finally {
      clearUchgTree(rel.dir);
    }
  });

  test("a failure mid-swap restores every flag: files, release dir and disc dir as they were", async () => {
    const D1 = "CD1/01 First.flac";
    const D2 = "CD2/01 Second.flac";
    const rel = placeRelease(w, { [D1]: { TITLE: ["Frist"] }, [D2]: { TITLE: ["Secnod"] } });
    setUchg(join(rel.dir, D1), true);
    setUchg(join(rel.dir, "CD1"), true);
    setUchg(rel.dir, true);
    try {
      const before = snapshot(rel.dir);
      const choices = choicesFile({
        changes: [
          { path: D1, field: "TITLE", source: "user", value: ["First"], expect: ["Frist"] },
          { path: D2, field: "TITLE", source: "user", value: ["Second"], expect: ["Secnod"] },
        ],
      });
      libWriteHooks.at = (step, path) => {
        if (step === "swap_place" && path === D2) throw new Error("injected");
      };
      const failed = await apply([rel.id], { choices });
      expect(failed.errors).toEqual([{ code: "E_VERIFY", msg: expect.stringContaining("nothing was changed"), path: rel.dir }]);
      expect(snapshot(rel.dir)).toEqual(before);
      expect(hasUchg(rel.dir)).toBe(true);

      libWriteHooks.at = undefined;
      const r = await apply([rel.id], { choices });
      expect(r.errors).toEqual([]);
      expect([hasUchg(join(rel.dir, D1)), hasUchg(join(rel.dir, D2)), hasUchg(join(rel.dir, "CD1")), hasUchg(rel.dir)]).toEqual([true, false, true, true]);
      expect(fakeTags(join(rel.dir, D1)).TITLE).toEqual(["First"]);
      expect(fakeTags(join(rel.dir, D2)).TITLE).toEqual(["Second"]);
    } finally {
      clearUchgTree(rel.dir);
    }
  });
});

// ---------------------------------------------------------------- addressing and the lock

describe("addressing", () => {
  test("--release-dir by path; by hashes after a manual move, after which the retagged record finds it by path", async () => {
    const rel = placeRelease(w, TAGS);
    const byPath = await apply([], { releaseDir: rel.dir, choices: choicesFile(CHOICES) });
    expect(byPath.errors).toEqual([]);
    expect(byPath.reply).toMatchObject({ id: rel.id, root_path: null, release_dir: rel.dir, mode: "written" });

    const moved = join(dirname(rel.dir), `Example Artist [2004] Example Album (moved) ${++w.seq}`);
    renameSync(rel.dir, moved);
    const offline: JsonError[] = [];
    expect(await resolveReleases([], { releaseDir: moved, offline: true }, offline)).toEqual([]);
    expect(offline[0]!.code).toBe("E_NOT_FOUND_OFFLINE"); // under the tier root: only the hash lookup could find it

    const choices = choicesFile({ changes: [{ path: F2, field: "TITLE", source: "user", value: ["Second (Moved)"], expect: ["Second"] }] });
    const byHashes = await apply([], { releaseDir: moved, choices });
    expect(byHashes.errors).toEqual([]);
    expect(fakeTags(join(moved, F2)).TITLE).toEqual(["Second (Moved)"]);
    expect(journal().at(-1)).toMatchObject({ event: "retagged", sidecar_id: rel.id, target_path: moved, audio_hashes: Object.values(rel.keys) });
    const errors: JsonError[] = [];
    const found = await resolveReleases([], { releaseDir: moved, offline: true }, errors);
    expect(errors).toEqual([]);
    expect(found.map((x) => [x.found_by, x.release_dir])).toEqual([["path", moved]]);
  });

  test("an id whose sidecar is gone: found through the journal and written", async () => {
    const rel = placeRelease(w, TAGS, { sidecar: false });
    const r = await apply([rel.id], { choices: choicesFile(CHOICES) });
    expect(r.errors).toEqual([]);
    expect(r.reply).toMatchObject({ id: rel.id, root_path: null, release_dir: rel.dir, mode: "written" });
    expect(journal().at(-1)).toMatchObject({ event: "retagged", sidecar_id: rel.id, target_path: rel.dir });
  });

  test("an unmounted tier root: E_NO_TARGET, nothing read", async () => {
    const rel = placeRelease(w, TAGS);
    const tagIo = fileTagIo();
    const unmounted = { realDir: () => null, dev: () => null };
    const r = await apply([rel.id], { choices: choicesFile(CHOICES) }, tagIo, { mountFs: unmounted });
    expect(r.errors).toEqual([{ code: "E_NO_TARGET", msg: expect.stringContaining("cannot read the release"), path: rel.dir }]);
    expect(tagIo.reads).toEqual([]);
  });
});

describe("the album lock", () => {
  test("a library write holds the album's lock (by sidecar id; by the record's id without a sidecar); tags and a dry run take none", async () => {
    for (const sidecarKept of [true, false]) {
      const rel = placeRelease(w, TAGS, { sidecar: sidecarKept });
      const holders: (string | null)[] = [];
      const tagIo = fileTagIo({ onRead: () => holders.push(readLockHolder(rel.id)?.command ?? null) });
      const dry = await apply([rel.id], { choices: choicesFile(CHOICES), dryRun: true }, tagIo);
      expect(dry.reply).toMatchObject({ mode: "written", undo_id: null, applied: expect.any(Array) });
      const tags = await cmdTags([rel.id], { ...OPTS, offline: true, refresh: false }, { tagIo, shim: null, ...NO_DISCOGS, cacheDir: join(w.tmp, "cache") });
      expect(tags.errors).toEqual([]);
      expect(holders.every((h) => h === null)).toBe(true);
      const n = holders.length;
      const r = await apply([rel.id], { choices: choicesFile(CHOICES) }, tagIo);
      expect(r.errors).toEqual([]);
      expect(holders.length).toBeGreaterThan(n); // the check read and the copies' read-back
      expect([...new Set(holders.slice(n))]).toEqual(["tag-apply"]);
      expect(readLockHolder(rel.id)).toBeNull();
    }
  });

  test("a held lock: E_LOCKED, nothing written; the dry run and tags still answer", async () => {
    const rel = placeRelease(w, TAGS);
    const before = snapshot(rel.dir);
    const locks = join(process.env.INTAKE_CACHE_DIR!, "locks");
    const ready = join(w.tmp, `ready-${++w.seq}`);
    const child = Bun.spawn([process.execPath, "run", HOLDER, "hold", locks, rel.id, "execute", ready], {
      env: { ...process.env }, stdin: "ignore", stdout: "ignore", stderr: "ignore",
    });
    const saved = lockDefaults.waitMs;
    try {
      for (let i = 0; i < 1500 && !existsSync(ready); i++) await Bun.sleep(10);
      expect(existsSync(ready)).toBe(true);
      lockDefaults.waitMs = 200;
      for (const form of [{ choices: choicesFile(CHOICES) }, { releaseDir: rel.dir, choices: choicesFile(CHOICES) }]) {
        const args = "releaseDir" in form ? [] : [rel.id];
        const busy = await apply(args, form);
        expect(busy.errors).toEqual([{ code: "E_LOCKED", msg: expect.stringContaining('"execute"'), path: rel.dir }]);
      }
      expect(snapshot(rel.dir)).toEqual(before);
      expect((await apply([rel.id], { choices: choicesFile(CHOICES), dryRun: true })).exitCode).toBe(0);
      const tags = await cmdTags([rel.id], { ...OPTS, offline: true, refresh: false }, { tagIo: fileTagIo(), shim: null, ...NO_DISCOGS, cacheDir: join(w.tmp, "cache") });
      expect(tags.exitCode).toBe(0);
    } finally {
      lockDefaults.waitMs = saved;
      child.kill();
      await child.exited;
      // A killed holder leaves its (now stale) lock file: remove it, so no later test file sees a lock.
      if (readLockHolder(rel.id)?.pid === child.pid) rmSync(join(locks, `${rel.id}.lock`));
    }
  }, 30_000);
});

// ---------------------------------------------------------------- --all-better compares outside the lock

describe("--all-better: the comparison runs with no album lock held", () => {
  const PATHS = [F1, F2, F3];
  /** Tags without the MusicBrainz ids and LABEL: the identification's release (by id) fills them. */
  const BARE = Object.fromEntries(PATHS.map((p, i) => [p, { TITLE: [`Track ${i + 1}`], ARTIST: ["Example Artist"], ALBUM: ["Example Album"], TRACKNUMBER: [String(i + 1)] }]));
  const locks = () => join(process.env.INTAKE_CACHE_DIR!, "locks");
  /** A shim release mode that runs `meanwhile` before it answers: the slow source. */
  const slowShim = (meanwhile: () => Promise<void>) => ({
    calls: 0,
    async release(): Promise<ShimReleaseResult> {
      this.calls++;
      await meanwhile();
      return { release: mbRelease(PATHS, { date: null }) };
    },
  });
  /** Run lock-holder.ts in `mode` with `args`; its exit code, stdout and how long it took. */
  async function holder(mode: string, args: string[]): Promise<{ code: number; out: string; ms: number }> {
    const t0 = Date.now();
    const child = Bun.spawn([process.execPath, "run", HOLDER, mode, locks(), ...args], { env: { ...process.env }, stdin: "ignore", stdout: "pipe", stderr: "inherit" });
    const code = await child.exited;
    return { code, out: (await new Response(child.stdout).text()).trim(), ms: Date.now() - t0 };
  }

  test("another writer takes and releases the album lock while the comparison waits; the checks and the write hold it", async () => {
    const rel = placeRelease(w, BARE);
    const other: { code: number; out: string; ms: number }[] = [];
    const shim = slowShim(async () => {
      other.push(await holder("hold", [rel.id, "propose", join(w.tmp, `ready-${++w.seq}`), "50"]));
    });
    const holders: (string | null)[] = [];
    const tagIo = fileTagIo({ onRead: () => holders.push(readLockHolder(rel.id)?.command ?? null) });
    const r = await apply([rel.id], { allBetter: true }, tagIo, { shim });
    expect(other).toEqual([{ code: 0, out: "", ms: expect.any(Number) }]); // not busy
    expect(other[0]!.ms).toBeLessThan(lockDefaults.waitMs);
    expect(r.errors).toEqual([]);
    expect(r.reply).toMatchObject({ mode: "written", recovered: null, undo_id: expect.stringMatching(UNDO_ID), skipped: [] });
    expect(r.reply.applied.map((a) => [a.path, a.field])).toEqual([
      ...PATHS.map((p) => [p, "LABEL"]), ...PATHS.map((p) => [p, "CATALOGNUMBER"]), ...PATHS.map((p) => [p, "MUSICBRAINZ_ALBUMID"]),
      ...PATHS.map((p) => [p, "MUSICBRAINZ_TRACKID"]),
    ]);
    // The comparison's read had no lock; the check read and the copies' read-back had it.
    expect(holders[0]).toBeNull();
    expect(holders.length).toBeGreaterThan(1);
    expect([...new Set(holders.slice(1))]).toEqual(["tag-apply"]);
    expect(readLockHolder(rel.id)).toBeNull();
    expect(fakeTags(join(rel.dir, F2))).toMatchObject({ LABEL: ["Example Records"], MUSICBRAINZ_TRACKID: ["r-2"] });
  }, 30_000);

  test("a file another writer edits under the lock between the comparison and the write: conflict rows, the edit kept", async () => {
    const rel = placeRelease(w, BARE);
    const edits: { code: number; out: string; ms: number }[] = [];
    const shim = slowShim(async () => {
      edits.push(await holder("edit", [rel.id, join(rel.dir, F1), JSON.stringify({ ...BARE[F1], LABEL: ["Edited Label"] })]));
      edits.push(await holder("edit", [rel.id, join(rel.dir, F2), JSON.stringify({ ...BARE[F2], MUSICBRAINZ_TRACKID: ["edited-id"] })]));
    });
    const r = await apply([rel.id], { allBetter: true }, fileTagIo(), { shim });
    expect(edits.map((e) => [e.code, e.out])).toEqual([[0, ""], [0, ""]]);
    expect(r.errors).toEqual([]);
    expect(r.reply.skipped).toHaveLength(2);
    expect(r.reply.skipped).toEqual(expect.arrayContaining([
      { path: F1, field: "LABEL", scope: "album", reason: "conflict" },
      { path: F2, field: "MUSICBRAINZ_TRACKID", scope: "track", reason: "conflict" },
    ]));
    expect(fakeTags(join(rel.dir, F1)).LABEL).toEqual(["Edited Label"]);
    expect(fakeTags(join(rel.dir, F2)).MUSICBRAINZ_TRACKID).toEqual(["edited-id"]);
    expect(fakeTags(join(rel.dir, F2)).LABEL).toEqual(["Example Records"]);
    expect(fakeTags(join(rel.dir, F3))).toMatchObject({ LABEL: ["Example Records"], MUSICBRAINZ_TRACKID: ["r-3"] });
  }, 30_000);

  test("a root placed while it was compared is E_BAD_STATUS (nothing written or stored); one gone to placing too", async () => {
    /** A placed release turned back into an approved income root: its files copied into the root dir, the sidecar approved. */
    const approved = () => {
      const rel = placeRelease(w, BARE);
      for (const p of PATHS) copyFileSync(join(rel.dir, p), join(rel.root!, p));
      const setStatus = (status: Status) => {
        const sc = readSidecar(rel.sidecarPath!)!;
        sc.status = status;
        writeFileSync(rel.sidecarPath!, serializeSidecar(sc));
      };
      setStatus("approved");
      return { rel, setStatus };
    };
    /** The income root's audio files (the sidecar is the shim's to change). */
    const audio = (dir: string) => Object.fromEntries(Object.entries(snapshot(dir)).filter(([k]) => k !== ".intake.json"));
    // Amendment 004 Q10 a: a status change within one call is always E_BAD_STATUS, with or without --files-from.
    for (const filesFrom of [null, "income"]) {
      const { rel, setStatus } = approved();
      const income = audio(rel.root!);
      const library = snapshot(rel.dir);
      const lines = journal().length;
      const r = await apply([rel.id], { allBetter: true, filesFrom }, fileTagIo(), { shim: slowShim(async () => setStatus("placed")) });
      expect(r.data).toBeNull();
      expect(r.errors).toEqual([{
        code: "E_BAD_STATUS", msg: "placed meanwhile (status placed): the release is in the library now; reopen the comparison", path: rel.root,
      }]);
      expect(snapshot(rel.dir)).toEqual(library); // the library copy untouched
      expect(audio(rel.root!)).toEqual(income); // the income copies untouched, no tag_choices stored
      expect(readSidecar(rel.sidecarPath!)!.tag_choices).toBeUndefined();
      expect(journal()).toHaveLength(lines);
      expect(readLockHolder(rel.id)).toBeNull();
    }

    const gone = approved();
    const before = audio(gone.rel.root!);
    const placing = await apply([gone.rel.id], { allBetter: true }, fileTagIo(), { shim: slowShim(async () => gone.setStatus("placing")) });
    expect(placing.errors).toEqual([{ code: "E_BAD_STATUS", msg: "cannot apply tags from status placing", path: gone.rel.root }]);
    expect(audio(gone.rel.root!)).toEqual(before);
    expect(readSidecar(gone.rel.sidecarPath!)).toMatchObject({ status: "placing" });
    expect(readSidecar(gone.rel.sidecarPath!)!.tag_choices).toBeUndefined();
  }, 30_000);
});

// ---------------------------------------------------------------- stale comparisons

describe("a stale comparison: files_from income on a placed release", () => {
  const TITLE = { path: F1, field: "TITLE", source: "user", value: ["First"], expect: ["Frist"] };

  test("choices file or --files-from: E_BAD_STATUS, nothing written, no undo record or journal line; library is written", async () => {
    const rel = placeRelease(w, TAGS);
    const before = snapshot(rel.dir);
    const lines = journal().length;
    const ids = undoIds();
    const msg = "placed since the comparison: the release is in the library now; reopen the comparison";
    for (const dryRun of [false, true]) {
      const r = await apply([rel.id], { choices: choicesFile({ files_from: "income", changes: [TITLE] }), dryRun });
      expect(r.data).toBeNull();
      expect(r.errors).toEqual([{ code: "E_BAD_STATUS", msg, path: rel.root }]);
      const ab = await apply([rel.id], { allBetter: true, filesFrom: "income", dryRun });
      expect(ab.errors).toEqual([{ code: "E_BAD_STATUS", msg, path: rel.root }]);
      // By --release-dir (no sidecar used): the path is the release dir.
      const byDir = await apply([], { releaseDir: rel.dir, choices: choicesFile({ files_from: "income", changes: [TITLE] }), dryRun });
      expect(byDir.errors).toEqual([{ code: "E_BAD_STATUS", msg, path: rel.dir }]);
    }
    expect(snapshot(rel.dir)).toEqual(before);
    expect(journal()).toHaveLength(lines);
    expect(undoIds()).toEqual(ids);
    expect(readLockHolder(rel.id)).toBeNull();
    // What the window showed is what is there: written.
    const ok = await apply([rel.id], { choices: choicesFile({ files_from: "library", changes: [TITLE] }) });
    expect(ok.errors).toEqual([]);
    expect(ok.reply).toMatchObject({ mode: "written", undo_id: expect.stringMatching(UNDO_ID) });
    expect(fakeTags(join(rel.dir, F1)).TITLE).toEqual(["First"]);
  });
});

// ---------------------------------------------------------------- album ids

describe("album ids fill only", () => {
  const MIXED = {
    [F1]: { TITLE: ["Track 1"], TRACKNUMBER: ["1"] },
    [F2]: { TITLE: ["Track 2"], TRACKNUMBER: ["2"], MUSICBRAINZ_ALBUMID: ["id-old"] },
    [F3]: { TITLE: ["Track 3"], TRACKNUMBER: ["3"], MUSICBRAINZ_ALBUMID: ["id-old"] },
  };
  const pick = (source: string, value: string[]) => choicesFile({
    files_from: "library",
    changes: [{ path: null, field: "MUSICBRAINZ_ALBUMID", source, value, expect: [{ value: [], paths: [F1] }, { value: ["id-old"], paths: [F2, F3] }] }],
  });
  const ids = (dir: string) => [F1, F2, F3].map((p) => fakeTags(join(dir, p)).MUSICBRAINZ_ALBUMID ?? []);

  test("--choices and --all-better --mb: the empty file is filled (the dry run shows it), the others are not touched", async () => {
    const shim = { release: async (): Promise<ShimReleaseResult> => ({ release: mbRelease([F1, F2, F3]) }) };
    for (const form of [{ choices: pick("mb", [MBID]) }, { allBetter: true, fields: "MUSICBRAINZ_ALBUMID", mb: MBID }]) {
      const rel = placeRelease(w, MIXED);
      const before = snapshot(rel.dir);
      const applied = [{ path: F1, field: "MUSICBRAINZ_ALBUMID", scope: "album", before: [], after: [MBID], source: "mb" }] as TagApplyData["applied"];
      const dry = await apply([rel.id], { ...form, dryRun: true }, fileTagIo(), { shim });
      expect(dry.errors).toEqual([]);
      expect(dry.reply).toMatchObject({ mode: "written", applied, skipped: [], undo_id: null });
      expect(snapshot(rel.dir)).toEqual(before);
      const r = await apply([rel.id], form, fileTagIo(), { shim });
      expect(r.errors).toEqual([]);
      expect(r.reply).toMatchObject({ mode: "written", applied, skipped: [], undo_id: expect.stringMatching(UNDO_ID) });
      expect(ids(rel.dir)).toEqual([[MBID], ["id-old"], ["id-old"]]);
      const after = snapshot(rel.dir);
      for (const p of [F2, F3]) expect(after[p]).toBe(before[p]!);
    }
  });

  test("a typed id overwrites and a removal removes in every file; --undo brings the old ids back, over the new one and the empty field", async () => {
    for (const value of [["id-typed"], []]) {
      const rel = placeRelease(w, MIXED);
      const r = await apply([rel.id], { choices: pick("user", value) });
      expect(r.errors).toEqual([]);
      expect(r.reply.applied.map((a) => a.path)).toEqual([F1, F2, F3]);
      expect(ids(rel.dir)).toEqual([value, value, value]);
      for (const dryRun of [true, false]) {
        const undone = await apply([rel.id], { undo: r.reply.undo_id!, dryRun });
        expect(undone.errors).toEqual([]);
        expect(undone.reply.applied.filter((a) => a.path !== F1).map((a) => [a.path, a.before, a.after])).toEqual([[F2, value, ["id-old"]], [F3, value, ["id-old"]]]);
        expect(undone.reply.skipped).toEqual([]);
      }
      expect(ids(rel.dir)).toEqual([[], ["id-old"], ["id-old"]]);
    }
  });

  test("--undo of a fill empties the filled file only", async () => {
    const rel = placeRelease(w, MIXED);
    const before = snapshot(rel.dir);
    const r = await apply([rel.id], { choices: pick("mb", [MBID]) });
    const undone = await apply([rel.id], { undo: r.reply.undo_id! });
    expect(undone.errors).toEqual([]);
    expect(undone.reply.applied.map((a) => [a.path, a.before, a.after])).toEqual([[F1, [MBID], []]]);
    expect(snapshot(rel.dir)).toEqual(before);
  });
});

// ---------------------------------------------------------------- the CLI, real tag_io

describe.skipIf(PYTHON === null)("through the CLI (real tag_io)", () => {
  test("a placed FLAC and MP3 retagged by mutagen: tags written, mtime kept, audio_hash unchanged, retagged record", async () => {
    const n = ++w.seq;
    const dir = join(w.tierRoot, "[Example]", "[Releases]", `Example Artist [2004] Real Album ${n}`);
    mkdirSync(dir, { recursive: true });
    const files = { "01 Real.flac": ["-c:a", "flac"], "02 Real.mp3": ["-c:a", "libmp3lame", "-b:a", "128k", "-id3v2_version", "3"] };
    for (const [p, codec] of Object.entries(files)) {
      const ff = Bun.spawnSync([
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i", `sine=frequency=${300 + n}:duration=0.3:sample_rate=44100`,
        "-metadata", "title=Reel", "-metadata", "artist=Example Artist", ...codec, join(dir, p),
      ]);
      expect(ff.exitCode).toBe(0);
      utimesSync(join(dir, p), OLD_MTIME_S, OLD_MTIME_S);
    }
    const keys: Record<string, string> = {};
    for (const p of Object.keys(files)) keys[p] = (await audioHash(join(dir, p))).hash;
    const id = nextId(w);
    const root = join(w.income, `Real Placed ${n}`);
    mkdirSync(root, { recursive: true });
    writeFileSync(join(root, ".intake.json"), serializeSidecar(sidecar(id, Object.entries(keys).map(([path, hash]) => ({ path, hash })), { status: "placed" })));
    appendJournal(w.journalPath, {
      seq: nextSeq(w.journalPath), ts: "2026-11-26T00:00:00+01:00", event: "placed", sidecar_id: id, audio_hashes: Object.values(keys), target_path: dir,
      cli_version: "0.3.0",
    });
    const env = {
      PATH: process.env.PATH ?? "", HOME: process.env.HOME ?? "", INTAKE_RULES_DIR: w.rules, ...isolatedEnv(),
      INTAKE_PYTHON: PYTHON!,
    };
    const run = (args: string[]) => {
      const p = Bun.spawnSync([process.execPath, "run", CLI, ...args], { env, stdout: "pipe", stderr: "pipe" });
      return { code: p.exitCode, doc: JSON.parse(p.stdout.toString()) };
    };
    const choices = choicesFile({
      changes: [
        { path: "01 Real.flac", field: "TITLE", source: "user", value: ["Real"], expect: ["Reel"] },
        { path: "02 Real.mp3", field: "TITLE", source: "user", value: ["Real"], expect: ["Reel"] },
      ],
    });
    const r = run(["tag-apply", id, "--choices", choices, "--json"]);
    expect(r.doc.errors).toEqual([]);
    expect(r.code).toBe(0);
    expect(r.doc.data).toMatchObject({ mode: "written", release_dir: dir, undo_id: expect.stringMatching(UNDO_ID) });
    const tags = run(["tags", id, "--offline", "--json"]).doc.data[0] as TagsRelease;
    expect(tags.tracks.map((t) => t.fields.find((f) => f.field === "TITLE")!.current)).toEqual([["Real"], ["Real"]]);
    for (const p of Object.keys(files)) {
      expect(statSync(join(dir, p)).mtimeMs).toBe(OLD_MTIME_S * 1000);
      expect((await audioHash(join(dir, p))).hash).toBe(keys[p]!);
    }
    expect(readJournal(w.journalPath).at(-1)).toMatchObject({ event: "retagged", sidecar_id: id, target_path: dir, undo_id: r.doc.data.undo_id, tag_changes: 2 });
    expect(tempDirsIn(dir)).toEqual([]);
  }, 60_000);
});
