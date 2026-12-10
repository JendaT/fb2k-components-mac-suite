// `intake tag-apply` before placement (src/commands-tagapply.ts,
// src/tagchoices.ts): the stored `tag_choices`, the reply's rows, the checks
// (bad_path, unknown_field, not_writable, bad_expect, conflict), the album
// expect cases, exit codes, statuses, the lock and the dry run, --all-better,
// --remember-artist, the status summary and `stale` after identify --force.
// Logic cases use a fake tag_io (an object); the writer check runs the real
// launch of a missing interpreter; one CLI case runs the real tag_io under a
// mutagen Python (skipped when there is none). Synthetic names, temp dirs,
// no network: Discogs is a stub fetch, the shim a fake.

import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { cmdStatus } from "../src/commands.ts";
import { cmdIdentify } from "../src/commands-p2.ts";
import { cmdTagApply, REMEMBER_SPELLING_ONLY_WHEN_ASKED, type TagApplyData, type TagApplyDeps, type TagApplyOpts } from "../src/commands-tagapply.ts";
import { cmdTags, type TagsRelease } from "../src/commands-tags.ts";
import { appendJournal } from "../src/journal.ts";
import { lockDefaults, readLockHolder } from "../src/lock.ts";
import type { Providers } from "../src/providers.ts";
import { readSidecar, serializeSidecar } from "../src/sidecar.ts";
import { subprocessTagIo, TAG_IO_SCRIPT } from "../src/tagio.ts";
import type { Sidecar, TagChoices } from "../src/types.ts";
import { isolatedEnv } from "./helpers.ts";
import {
  closeWorld, discogsDeps, discogsRelease, fakeShim, fakeTagIo, findMutagenPython, ident, json, logicRoot, mbRelease, MBID, MBID_OTHER,
  NO_DISCOGS, openWorld, sidecar, writeRules, type FakeFile, type World,
} from "./tagapply-helpers.ts";

const CLI = join(import.meta.dir, "..", "src", "cli.ts");
const HOLDER = join(import.meta.dir, "fakes", "lock-holder.ts");
const PYTHON = findMutagenPython();

const OPTS: TagApplyOpts = {
  json: true, dryRun: false, force: false, filters: {}, choices: null, allBetter: false, fields: null, clear: false, rememberArtist: false,
  undo: null, recover: false, mb: null, discogs: null, releaseDir: null,
};

let w: World;
beforeAll(() => {
  w = openWorld("tagapply");
});
afterAll(() => closeWorld(w));

const P3 = ["01 A.flac", "02 B.flac", "03 C.flac"];
const keys = (paths: string[]) => Object.fromEntries(paths.map((p, i) => [p, `flacmd5:${w.seq}-${i}`]));
const doc = (sidecarPath: string): Sidecar => readSidecar(sidecarPath)!;

/** Write `content` as a choices file in the temp dir; returns its path. */
function choicesFile(content: unknown): string {
  const p = join(w.tmp, `choices-${++w.seq}.json`);
  writeFileSync(p, typeof content === "string" ? content : JSON.stringify(content));
  return p;
}

async function apply(args: string[], opts: Partial<TagApplyOpts>, deps: TagApplyDeps) {
  const r = await cmdTagApply(args, { ...OPTS, ...opts }, { cacheDir: join(w.tmp, `cache-${++w.seq}`), ...NO_DISCOGS, shim: null, ...deps });
  return { ...r, reply: r.data as TagApplyData };
}

/** Three files tagged as the dialog example: two album artists that disagree in case, one without. */
const TAGGED: Record<string, FakeFile> = {
  "01 A.flac": { fields: { TITLE: ["Dont Stop"], ARTIST: ["Example Artist"], ALBUMARTIST: ["Example Artist"], ALBUM: ["Example Album"] } },
  "02 B.flac": { fields: { TITLE: ["Second"], ARTIST: ["Example Artist"], ALBUMARTIST: ["EXAMPLE ARTIST"], ALBUM: ["Example Album"] } },
  "03 C.flac": { fields: { TITLE: ["Third"], ARTIST: ["Example Artist"], ALBUM: ["Example Album"] } },
};
const ALBUMARTIST_EXPECT = [
  { value: ["Example Artist"], paths: ["01 A.flac"] },
  { value: ["EXAMPLE ARTIST"], paths: ["02 B.flac"] },
  { value: [], paths: ["03 C.flac"] },
];

// ---------------------------------------------------------------- storing

describe("storing", () => {
  test("a choices file is stored: tag_choices shape, the reply's rows with scope, history; status and needs_review untouched", async () => {
    const { dir, id, sidecarPath } = logicRoot(w, keys(P3), { status: "proposed" });
    const file = choicesFile({
      releases: { mb: MBID, discogs: "42" },
      changes: [
        { path: "01 A.flac", field: "TITLE", source: "discogs", value: ["Don't Stop"], expect: ["Dont Stop"] },
        { path: null, field: "ALBUMARTIST", source: "mb", value: ["Example Artist"], expect: ALBUMARTIST_EXPECT },
        { path: "03 C.flac", field: "TITLE", source: "user", value: ["Third (Typed)"], expect: ["Third"] },
      ],
    });
    const before = doc(sidecarPath);
    const r = await apply([id], { choices: file }, { tagIo: fakeTagIo(TAGGED) });
    expect(r.errors).toEqual([]);
    expect(r.exitCode).toBe(0);
    expect(r.reply).toEqual({
      id, root_path: dir, release_dir: null, mode: "stored", recovered: null,
      applied: [
        { path: "01 A.flac", field: "TITLE", scope: "track", before: ["Dont Stop"], after: ["Don't Stop"], source: "discogs" },
        { path: "01 A.flac", field: "ALBUMARTIST", scope: "album", before: ["Example Artist"], after: ["Example Artist"], source: "mb" },
        { path: "02 B.flac", field: "ALBUMARTIST", scope: "album", before: ["EXAMPLE ARTIST"], after: ["Example Artist"], source: "mb" },
        { path: "03 C.flac", field: "ALBUMARTIST", scope: "album", before: [], after: ["Example Artist"], source: "mb" },
        { path: "03 C.flac", field: "TITLE", scope: "track", before: ["Third"], after: ["Third (Typed)"], source: "user" },
      ],
      skipped: [], target_path: null, replaced_spellings: [], undo_id: null, issues: [],
    });
    const after = doc(sidecarPath);
    expect(after.tag_choices).toEqual({
      made_at: expect.stringMatching(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2}$/),
      by: "user",
      releases: { mb: MBID, discogs: "42" },
      applied_at: null,
      changes: [
        { path: "01 A.flac", field: "TITLE", value: ["Don't Stop"], source: "discogs", expect: ["Dont Stop"] },
        { path: null, field: "ALBUMARTIST", value: ["Example Artist"], source: "mb", expect: ALBUMARTIST_EXPECT },
        { path: "03 C.flac", field: "TITLE", value: ["Third (Typed)"], source: "user", expect: ["Third"] },
      ],
    });
    expect(after.status).toBe("proposed");
    expect(after.cluster.needs_review).toBe(before.cluster.needs_review);
    expect(after.history.map((h) => h.event)).toEqual(["tag_choices_stored"]);
  });

  test("a second apply replaces the set; --clear removes it; --clear without choices writes nothing", async () => {
    const { id, sidecarPath } = logicRoot(w, keys(P3), { status: "resolved" });
    const tagIo = fakeTagIo(TAGGED);
    const first = choicesFile({ changes: [{ path: "01 A.flac", field: "TITLE", source: "discogs", value: ["Don't Stop"], expect: ["Dont Stop"] }] });
    const second = choicesFile({ changes: [{ path: "02 B.flac", field: "TITLE", source: "user", value: ["Second!"], expect: ["Second"] }] });
    expect((await apply([id], { choices: first }, { tagIo })).exitCode).toBe(0);
    expect((await apply([id], { choices: second }, { tagIo })).exitCode).toBe(0);
    expect(doc(sidecarPath).tag_choices!.changes).toEqual([
      { path: "02 B.flac", field: "TITLE", value: ["Second!"], source: "user", expect: ["Second"] },
    ]);
    expect(doc(sidecarPath).tag_choices!.releases).toEqual({ mb: null, discogs: null }); // left out of the file
    const cleared = await apply([id], { clear: true }, { tagIo });
    expect(cleared.exitCode).toBe(0);
    expect(cleared.reply).toMatchObject({ mode: "cleared", applied: [], skipped: [], target_path: null });
    expect(doc(sidecarPath).tag_choices).toBeUndefined();
    expect(doc(sidecarPath).history.map((h) => h.event)).toEqual(["tag_choices_stored", "tag_choices_stored", "tag_choices_cleared"]);
    const bytes = readFileSync(sidecarPath, "utf8");
    expect((await apply([id], { clear: true }, { tagIo })).reply.mode).toBe("cleared");
    expect(readFileSync(sidecarPath, "utf8")).toBe(bytes);
    // --clear never needs the writer.
    expect(tagIo.reads).toHaveLength(2);
  });

  test("bad_path, unknown_field (also a field at the wrong scope), not_writable: skipped; the rest stored, exit 0", async () => {
    const files = { "a.flac": "flacmd5:1", "b.m4a": "fsha1:2", "c.mp3": "mp3sha1:3", "d.flac": "flacmd5:4" };
    const { id, sidecarPath } = logicRoot(w, files);
    const tagIo = fakeTagIo({ "a.flac": { fields: { TITLE: ["A"] } }, "c.mp3": { refused: true }, "d.flac": { error: "unreadable" } });
    const file = choicesFile({
      changes: [
        { path: "a.flac", field: "TITLE", source: "user", value: ["A!"], expect: ["A"] },
        { path: "missing.flac", field: "TITLE", source: "user", value: ["X"], expect: [] },
        { path: "../a.flac", field: "TITLE", source: "user", value: ["X"], expect: [] },
        { path: "a.flac", field: "GENRE", source: "user", value: ["Ambient"], expect: [] },
        { path: "a.flac", field: "ALBUM", source: "user", value: ["X"], expect: [] },
        { path: null, field: "TITLE", source: "user", value: ["X"], expect: [] },
        { path: "b.m4a", field: "TITLE", source: "user", value: ["X"], expect: [] },
        { path: "c.mp3", field: "TITLE", source: "user", value: ["X"], expect: [] },
        { path: "d.flac", field: "TITLE", source: "user", value: ["X"], expect: [] },
      ],
    });
    const r = await apply([id], { choices: file }, { tagIo });
    expect(r.errors).toEqual([]);
    expect(r.exitCode).toBe(0);
    expect(r.reply.applied.map((a) => [a.path, a.field])).toEqual([["a.flac", "TITLE"]]);
    expect(r.reply.skipped).toEqual([
      { path: "missing.flac", field: "TITLE", scope: "track", reason: "bad_path" },
      { path: "../a.flac", field: "TITLE", scope: "track", reason: "bad_path" },
      { path: "a.flac", field: "GENRE", scope: "track", reason: "unknown_field" },
      { path: "a.flac", field: "ALBUM", scope: "track", reason: "unknown_field" },
      { path: null, field: "TITLE", scope: "album", reason: "unknown_field" },
      { path: "b.m4a", field: "TITLE", scope: "track", reason: "not_writable" },
      { path: "c.mp3", field: "TITLE", scope: "track", reason: "not_writable" },
      { path: "d.flac", field: "TITLE", scope: "track", reason: "not_writable" },
    ]);
    expect(doc(sidecarPath).tag_choices!.changes.map((c) => [c.path, c.field])).toEqual([["a.flac", "TITLE"]]);
  });

  test("an expect conflict at store time is skipped at once (NFC and track numbers compare equal)", async () => {
    const { id, sidecarPath } = logicRoot(w, keys(["a.flac", "b.flac"]));
    const tagIo = fakeTagIo({
      "a.flac": { fields: { TITLE: ["Edited Since"], TRACKNUMBER: ["01/12"] } },
      "b.flac": { fields: { TITLE: ["Café"] } }, // NFD
    });
    const file = choicesFile({
      changes: [
        { path: "a.flac", field: "TITLE", source: "mb", value: ["Original"], expect: ["Shown In The Dialog"] },
        { path: "a.flac", field: "TRACKNUMBER", source: "mb", value: ["2"], expect: ["1"] },
        { path: "b.flac", field: "TITLE", source: "mb", value: ["Café (Remix)"], expect: ["Café"] }, // NFC
      ],
    });
    const r = await apply([id], { choices: file }, { tagIo });
    expect(r.exitCode).toBe(0);
    expect(r.reply.skipped).toEqual([{ path: "a.flac", field: "TITLE", scope: "track", reason: "conflict" }]);
    expect(r.reply.applied.map((a) => [a.path, a.field])).toEqual([["a.flac", "TRACKNUMBER"], ["b.flac", "TITLE"]]);
    expect(doc(sidecarPath).tag_choices!.changes).toHaveLength(2);
  });

  test("E_TAG_CONFLICT (exit 2) when nothing applies: the skipped rows in the message, the stored set kept", async () => {
    const { id, sidecarPath } = logicRoot(w, keys(["a.flac"]));
    const tagIo = fakeTagIo({ "a.flac": { fields: { TITLE: ["Now"] } } });
    expect((await apply([id], { choices: choicesFile({ changes: [{ path: "a.flac", field: "TITLE", source: "user", value: ["Kept"], expect: ["Now"] }] }) }, { tagIo })).exitCode).toBe(0);
    const stored = doc(sidecarPath).tag_choices;
    const r = await apply([id], { choices: choicesFile({ changes: [
      { path: "a.flac", field: "TITLE", source: "user", value: ["X"], expect: ["Then"] },
      { path: "zzz.flac", field: "TITLE", source: "user", value: ["X"], expect: [] },
    ] }) }, { tagIo });
    expect(r.exitCode).toBe(2);
    expect(r.data).toBeNull(); // doc 03: exit 2 carries data null
    expect(r.errors).toEqual([{
      code: "E_TAG_CONFLICT", msg: "nothing to apply: 2 change(s) skipped (a.flac TITLE: conflict; zzz.flac TITLE: bad_path)", path: expect.any(String),
    }]);
    expect(doc(sidecarPath).tag_choices).toEqual(stored!);
  });

  test("E_NO_CHANGES (exit 2) when nothing applies and no skipped row is a conflict; one conflict row makes it E_TAG_CONFLICT", async () => {
    const { id, sidecarPath } = logicRoot(w, keys(["a.flac", "b.flac"]));
    const tagIo = fakeTagIo({ "a.flac": { fields: { TITLE: ["Now"] } }, "b.flac": { fields: { TITLE: ["Other"] } } });
    const before = readFileSync(sidecarPath, "utf8");
    const noConflict = [
      { path: "zzz.flac", field: "TITLE", source: "user", value: ["X"], expect: [] },
      { path: "a.flac", field: "COMMENT", source: "user", value: ["X"], expect: [] },
      { path: null, field: "ALBUM", source: "user", value: ["X"], expect: [{ value: [], paths: ["a.flac"] }] },
    ];
    const r = await apply([id], { choices: choicesFile({ changes: noConflict }) }, { tagIo });
    expect(r.exitCode).toBe(2);
    expect(r.data).toBeNull();
    expect(r.errors).toEqual([{
      code: "E_NO_CHANGES",
      msg: "nothing to apply: 3 change(s) skipped (zzz.flac TITLE: bad_path; a.flac COMMENT: unknown_field; album ALBUM: bad_expect)",
      path: expect.any(String),
    }]);
    expect(readFileSync(sidecarPath, "utf8")).toBe(before);
    // The same set with one conflict row: E_TAG_CONFLICT.
    const withConflict = [...noConflict, { path: "b.flac", field: "TITLE", source: "user", value: ["X"], expect: ["Then"] }];
    const c = await apply([id], { choices: choicesFile({ changes: withConflict }) }, { tagIo });
    expect(c.errors.map((e) => e.code)).toEqual(["E_TAG_CONFLICT"]);
    expect(readFileSync(sidecarPath, "utf8")).toBe(before);
  });

  test("E_TAG_WRITER when the interpreter cannot start: nothing stored", async () => {
    const { id, sidecarPath } = logicRoot(w, keys(["a.flac"]));
    const broken = subprocessTagIo([join(w.tmp, "no-such-python"), TAG_IO_SCRIPT]);
    const file = choicesFile({ changes: [{ path: "a.flac", field: "TITLE", source: "user", value: ["X"], expect: [] }] });
    const r = await apply([id], { choices: file }, { tagIo: broken });
    expect(r.exitCode).toBe(2);
    expect(r.errors).toEqual([{ code: "E_TAG_WRITER", msg: expect.stringContaining("tag_io_unavailable"), path: expect.any(String) }]);
    expect(doc(sidecarPath).tag_choices).toBeUndefined();
    expect(doc(sidecarPath).history).toEqual([]);
  });
});

// ---------------------------------------------------------------- album expect

describe("album expect", () => {
  test("disagreeing values fixed in one change, each file against its own entry", async () => {
    const { id, sidecarPath } = logicRoot(w, keys(P3));
    const file = choicesFile({ changes: [{ path: null, field: "ALBUMARTIST", source: "mb", value: ["Example Artist"], expect: ALBUMARTIST_EXPECT }] });
    const r = await apply([id], { choices: file }, { tagIo: fakeTagIo(TAGGED) });
    expect(r.exitCode).toBe(0);
    expect(r.reply.applied.map((a) => [a.path, a.scope, a.before])).toEqual([
      ["01 A.flac", "album", ["Example Artist"]], ["02 B.flac", "album", ["EXAMPLE ARTIST"]], ["03 C.flac", "album", []],
    ]);
    expect(doc(sidecarPath).tag_choices!.changes).toEqual([
      { path: null, field: "ALBUMARTIST", value: ["Example Artist"], source: "mb", expect: ALBUMARTIST_EXPECT },
    ]);
  });

  test("paths that do not cover every file exactly once: bad_expect (one row, path null); quality shadows are not files", async () => {
    const { id } = logicRoot(w, { ...keys(P3), "01 A.mp3": "mp3sha1:shadow" }, { shadows: ["01 A.mp3"] });
    const cases = [
      ALBUMARTIST_EXPECT.slice(0, 2), // a file missing
      [...ALBUMARTIST_EXPECT, { value: ["X"], paths: ["01 A.flac"] }], // a file twice
      [...ALBUMARTIST_EXPECT, { value: ["X"], paths: ["zzz.flac"] }], // a file that is not the release's
      [...ALBUMARTIST_EXPECT, { value: ["X"], paths: ["01 A.mp3"] }], // a quality shadow
    ];
    for (const expectList of cases) {
      const file = choicesFile({ changes: [
        { path: null, field: "ALBUMARTIST", source: "mb", value: ["Example Artist"], expect: expectList },
        { path: "02 B.flac", field: "TITLE", source: "user", value: ["Kept"], expect: ["Second"] },
      ] });
      const r = await apply([id], { choices: file }, { tagIo: fakeTagIo(TAGGED) });
      expect(r.exitCode).toBe(0);
      expect(r.reply.skipped).toEqual([{ path: null, field: "ALBUMARTIST", scope: "album", reason: "bad_expect" }]);
      expect(r.reply.applied.map((a) => [a.path, a.field])).toEqual([["02 B.flac", "TITLE"]]);
    }
  });

  test("one changed file: conflict for that file only; the others keep the change, the stored expect without it", async () => {
    const { id, sidecarPath } = logicRoot(w, keys(P3));
    const edited = { ...TAGGED, "02 B.flac": { fields: { ...TAGGED["02 B.flac"]!.fields, ALBUMARTIST: ["Edited In Foobar"] } } };
    const file = choicesFile({ changes: [{ path: null, field: "ALBUMARTIST", source: "mb", value: ["Example Artist"], expect: ALBUMARTIST_EXPECT }] });
    const r = await apply([id], { choices: file }, { tagIo: fakeTagIo(edited) });
    expect(r.exitCode).toBe(0);
    expect(r.reply.skipped).toEqual([{ path: "02 B.flac", field: "ALBUMARTIST", scope: "album", reason: "conflict" }]);
    expect(r.reply.applied.map((a) => a.path)).toEqual(["01 A.flac", "03 C.flac"]);
    expect(doc(sidecarPath).tag_choices!.changes).toEqual([{
      path: null, field: "ALBUMARTIST", value: ["Example Artist"], source: "mb",
      expect: [{ value: ["Example Artist"], paths: ["01 A.flac"] }, { value: [], paths: ["03 C.flac"] }],
    }]);
  });

  test("a not-writable file in an album change: not_writable for it, the others keep the change", async () => {
    const { id, sidecarPath } = logicRoot(w, { "a.flac": "flacmd5:a", "b.m4a": "fsha1:b" });
    const file = choicesFile({ changes: [{ path: null, field: "ALBUM", source: "user", value: ["New"], expect: [{ value: [], paths: ["a.flac", "b.m4a"] }] }] });
    const r = await apply([id], { choices: file }, { tagIo: fakeTagIo({}) });
    expect(r.reply.skipped).toEqual([{ path: "b.m4a", field: "ALBUM", scope: "album", reason: "not_writable" }]);
    expect(doc(sidecarPath).tag_choices!.changes[0]!.expect).toEqual([{ value: [], paths: ["a.flac"] }]);
  });
});

// ---------------------------------------------------------------- arguments, statuses, lock, dry run

describe("arguments and statuses", () => {
  test("forms, the library forms on an income release, malformed choices files", async () => {
    const { id } = logicRoot(w, keys(["a.flac"]));
    const tagIo = fakeTagIo({});
    const bad = async (opts: Partial<TagApplyOpts>, args = [id]) => {
      const r = await apply(args, opts, { tagIo });
      expect(r.exitCode).toBe(2);
      expect(r.errors).toHaveLength(1);
      return r.errors[0]!;
    };
    expect(await bad({})).toMatchObject({ code: "E_BAD_ARGS", msg: expect.stringContaining("usage: intake tag-apply") });
    expect(await bad({ clear: true, allBetter: true })).toMatchObject({ code: "E_BAD_ARGS", msg: expect.stringContaining("one of") });
    expect(await bad({ undo: "u_0123" })).toMatchObject({ code: "E_BAD_ARGS", msg: expect.stringContaining("--undo takes an undo id") });
    expect(await bad({ undo: "u_0123456789ab" })).toMatchObject({ code: "E_BAD_STATUS", msg: expect.stringContaining("cannot undo") });
    expect(await bad({ clear: true, releaseDir: "/abs/dir" })).toMatchObject({ code: "E_BAD_ARGS", msg: expect.stringContaining("no sidecar refs") });
    expect(await bad({ recover: true, rememberArtist: true })).toMatchObject({ code: "E_BAD_ARGS", msg: expect.stringContaining("--remember-artist") });
    // Nothing is owed before placement.
    const recovered = await apply([id], { recover: true }, { tagIo });
    expect(recovered.errors).toEqual([]);
    expect(recovered.reply).toMatchObject({ mode: "recovered", recovered: null, applied: [], undo_id: null });
    expect(await bad({ clear: true, fields: "TITLE" })).toMatchObject({ code: "E_BAD_ARGS", msg: expect.stringContaining("--all-better") });
    const anyChoices = choicesFile({ changes: [{ path: "a.flac", field: "TITLE", source: "user", value: ["X"], expect: [] }] });
    expect(await bad({ choices: anyChoices, filesFrom: "income" })).toMatchObject({ code: "E_BAD_ARGS", msg: expect.stringContaining("--files-from go with --all-better") });
    expect(await bad({ allBetter: true, filesFrom: "nas" })).toMatchObject({ code: "E_BAD_ARGS", msg: "--files-from takes income or library: nas" });
    expect(await bad({ clear: true, rememberArtist: true })).toMatchObject({ code: "E_BAD_ARGS" });
    expect(await bad({ allBetter: true, fields: "TITLE,GENRE" })).toMatchObject({ code: "E_BAD_ARGS", msg: expect.stringContaining("GENRE") });
    expect(await bad({ allBetter: true, mb: "nope" })).toMatchObject({ code: "E_BAD_ARGS", msg: expect.stringContaining("--mb") });
    expect(await bad({ clear: true }, [])).toMatchObject({ code: "E_BAD_ARGS", msg: expect.stringContaining("exactly one release") });
    expect(await bad({ choices: join(w.tmp, "no-such-choices.json") })).toMatchObject({ code: "E_NOT_FOUND" });
    for (const content of [
      "{not json",
      [],
      { changes: [] },
      { changes: "x" },
      { releases: "x", changes: [{ path: "a.flac", field: "TITLE", source: "user", value: ["X"], expect: [] }] },
      { changes: [{ path: "a.flac", field: "TITLE", source: "elsewhere", value: ["X"], expect: [] }] },
      { files_from: "nas", changes: [{ path: "a.flac", field: "TITLE", source: "user", value: ["X"], expect: [] }] },
      { files_from: 1, changes: [{ path: "a.flac", field: "TITLE", source: "user", value: ["X"], expect: [] }] },
      { changes: [{ path: "a.flac", field: "TITLE", source: "user", value: "X", expect: [] }] },
      { changes: [{ path: "a.flac", field: "TITLE", source: "user", value: ["X"], expect: [{ value: [], paths: [] }] }] },
      { changes: [{ path: null, field: "ALBUM", source: "user", value: ["X"], expect: ["X"] }] },
      { changes: [
        { path: "a.flac", field: "TITLE", source: "user", value: ["X"], expect: [] },
        { path: "a.flac", field: "TITLE", source: "user", value: ["Y"], expect: [] },
      ] },
    ]) expect(await bad({ choices: choicesFile(content) })).toMatchObject({ code: "E_BAD_ARGS", path: expect.stringContaining("choices-") });
    expect(tagIo.reads).toEqual([]);
  });

  test("statuses: new, placing and rejected refused; resolved, proposed and approved accepted; a placed release goes to the library form", async () => {
    const file = choicesFile({ changes: [{ path: "a.flac", field: "TITLE", source: "user", value: ["X"], expect: [] }] });
    for (const status of ["new", "placing", "rejected"] as const) {
      const { id, sidecarPath } = logicRoot(w, keys(["a.flac"]), { status });
      const r = await apply([id], { choices: file }, { tagIo: fakeTagIo({}) });
      expect(r.exitCode).toBe(2);
      expect(r.errors[0]!.code).toBe("E_BAD_STATUS");
      expect(doc(sidecarPath).tag_choices).toBeUndefined();
      expect((await apply([id], { clear: true }, { tagIo: fakeTagIo({}) })).errors[0]!.code).toBe("E_BAD_STATUS");
    }
    for (const status of ["resolved", "proposed", "approved"] as const) {
      const { id } = logicRoot(w, keys(["a.flac"]), { status });
      expect((await apply([id], { choices: file }, { tagIo: fakeTagIo({}) })).exitCode).toBe(0);
    }
    // Placed: the library form (test/tag-library.test.ts); a dry run here.
    const placed = logicRoot(w, { "a.flac": "flacmd5:placed" }, { status: "placed" });
    const library = join(w.tierRoot, "[Example]", "[Releases]", `Placed ${w.seq}`);
    mkdirSync(library, { recursive: true });
    writeFileSync(join(library, "a.flac"), "");
    appendJournal(w.journalPath, {
      seq: 9000 + w.seq, ts: "2026-11-26T00:00:00+01:00", event: "placed", sidecar_id: placed.id, audio_hashes: ["flacmd5:placed"],
      target_path: library, cli_version: "0.3.0",
    });
    const r = await apply([placed.id], { choices: file, dryRun: true }, { tagIo: fakeTagIo({}) });
    expect(r.errors).toEqual([]);
    expect(r.reply).toMatchObject({ id: placed.id, release_dir: library, mode: "written", undo_id: null, applied: [{ path: "a.flac", field: "TITLE" }] });
  });

  test("the album lock is taken (as tag-apply); a held lock is E_LOCKED; a dry run takes none and writes nothing", async () => {
    const { id, sidecarPath } = logicRoot(w, keys(["a.flac"]));
    const file = choicesFile({ changes: [{ path: "a.flac", field: "TITLE", source: "user", value: ["X"], expect: [] }] });
    const holders: (string | null)[] = [];
    const tagIo = fakeTagIo({}, () => holders.push(readLockHolder(id)?.command ?? null));
    const before = readFileSync(sidecarPath, "utf8");
    const dry = await apply([id], { choices: file, dryRun: true }, { tagIo });
    expect(dry.exitCode).toBe(0);
    expect(dry.reply).toMatchObject({ mode: "stored", applied: [{ path: "a.flac", field: "TITLE" }] });
    expect(readFileSync(sidecarPath, "utf8")).toBe(before);
    const dryClear = await apply([id], { clear: true, dryRun: true }, { tagIo });
    expect(dryClear.reply.mode).toBe("cleared");
    expect((await apply([id], { choices: file }, { tagIo })).exitCode).toBe(0);
    expect(holders).toEqual([null, "tag-apply"]);
    expect(readLockHolder(id)).toBeNull();

    // Another process holds the album: E_LOCKED; the dry run still answers.
    const locks = join(process.env.INTAKE_CACHE_DIR!, "locks");
    const ready = join(w.tmp, `ready-${++w.seq}`);
    const child = Bun.spawn([process.execPath, "run", HOLDER, "hold", locks, id, "execute", ready], {
      env: { ...process.env }, stdin: "ignore", stdout: "ignore", stderr: "ignore",
    });
    const saved = lockDefaults.waitMs;
    try {
      for (let i = 0; i < 1500 && !existsSync(ready); i++) await Bun.sleep(10);
      expect(existsSync(ready)).toBe(true);
      lockDefaults.waitMs = 200;
      const busy = await apply([id], { clear: true }, { tagIo });
      expect(busy.errors).toEqual([{ code: "E_LOCKED", msg: expect.stringContaining('"execute"'), path: expect.any(String) }]);
      expect(doc(sidecarPath).tag_choices).toBeDefined();
      expect((await apply([id], { clear: true, dryRun: true }, { tagIo })).exitCode).toBe(0);
    } finally {
      lockDefaults.waitMs = saved;
      child.kill();
      await child.exited;
    }
  }, 30_000);
});

// ---------------------------------------------------------------- stale comparisons

describe("stale comparisons: files_from and --files-from", () => {
  const change = { path: "a.flac", field: "TITLE", source: "user", value: ["X"], expect: [] };

  test("before placement: files_from income (or left out, or null) is stored; library is E_BAD_STATUS, nothing stored, no lookup", async () => {
    for (const filesFrom of ["income", null, undefined]) {
      const { id, sidecarPath } = logicRoot(w, keys(["a.flac"]), { status: "approved" });
      const r = await apply([id], { choices: choicesFile({ ...(filesFrom === undefined ? {} : { files_from: filesFrom }), changes: [change] }) }, { tagIo: fakeTagIo({}) });
      expect({ filesFrom, errors: r.errors }).toEqual({ filesFrom, errors: [] });
      expect(doc(sidecarPath).tag_choices?.changes).toHaveLength(1);
    }
    const { dir, id, sidecarPath } = logicRoot(w, keys(["a.flac"]), { status: "approved" });
    const before = readFileSync(sidecarPath, "utf8");
    const msg = "the comparison showed a library release, but this release is before placement; reopen the comparison";
    for (const dryRun of [false, true]) {
      const r = await apply([id], { choices: choicesFile({ files_from: "library", changes: [change] }), dryRun }, { tagIo: fakeTagIo({}) });
      expect(r.exitCode).toBe(2);
      expect(r.data).toBeNull();
      expect(r.errors).toEqual([{ code: "E_BAD_STATUS", msg, path: dir }]);
      // --all-better --files-from: refused before its lookups.
      const shim = fakeShim(() => ({ release: mbRelease(["a.flac"]) }));
      const ab = await apply([id], { allBetter: true, filesFrom: "library", dryRun }, { tagIo: fakeTagIo({}), shim });
      expect(ab.errors).toEqual([{ code: "E_BAD_STATUS", msg, path: dir }]);
      expect(shim.calls).toEqual([]);
    }
    expect(readFileSync(sidecarPath, "utf8")).toBe(before);
  });
});

// ---------------------------------------------------------------- --all-better

describe("--all-better", () => {
  const P = ["01 A.flac", "02 B.flac"];

  test("better rows only; artist fields left out; ambiguous skipped; --mb/--discogs honoured; releases stored; by all-better", async () => {
    const { id, sidecarPath } = logicRoot(w, keys(P));
    const tagIo = fakeTagIo({
      // 01's title empty (both sources fill it, differently: ambiguous); 02's a different text (different).
      "01 A.flac": { fields: { ARTIST: ["example artist"], ALBUM: ["Example Album"], TRACKNUMBER: ["1"], TITLE: [] } },
      "02 B.flac": { fields: { ARTIST: ["example artist"], ALBUM: ["Example Album"], TRACKNUMBER: ["2"], TITLE: ["Something Else"] } },
    });
    // MB flattens the album's case (worse); its release id follows the one asked for.
    const shim = fakeShim((which) => ({
      release: mbRelease(P, { album: "EXAMPLE ALBUM", label: null, catno: null, date: null, release_id: which === "search" ? MBID : which }),
    }));
    const dg = discogsDeps({ "/releases/42": () => json(discogsRelease(42, ["Track One", "Track 2"])) }, join(w.tmp, `dg-${++w.seq}`));
    const r = await apply([id], { allBetter: true, discogs: "42" }, { tagIo, shim, ...dg });
    expect(r.errors).toEqual([]);
    expect(r.exitCode).toBe(0);
    expect(r.reply.skipped).toEqual([{ path: "01 A.flac", field: "TITLE", scope: "track", reason: "ambiguous" }]);
    const both = (field: string, value: string[], source: string) => P.map((p) => [p, field, "album", value, source]);
    expect(r.reply.applied.map((a) => [a.path, a.field, a.scope, a.after, a.source])).toEqual([
      ...both("DATE", ["2004"], "discogs"),
      ...both("LABEL", ["Example Records"], "discogs"),
      ...both("CATALOGNUMBER", ["EX-001"], "discogs"),
      ...both("MUSICBRAINZ_ALBUMID", [MBID], "mb"),
      ...both("DISCOGS_RELEASE_ID", ["42"], "discogs"),
      ["01 A.flac", "MUSICBRAINZ_TRACKID", "track", ["r-1"], "mb"],
      ["02 B.flac", "MUSICBRAINZ_TRACKID", "track", ["r-2"], "mb"],
    ]);
    const sc = doc(sidecarPath);
    expect(sc.tag_choices).toMatchObject({ by: "all-better", releases: { mb: MBID, discogs: "42" }, applied_at: null });
    // Every stored change's expect is the current value the comparison showed.
    for (const c of sc.tag_choices!.changes) expect(c.expect).toEqual(c.path === null ? [{ value: [], paths: P }] : []);
    expect(dg.paths).toEqual(["/releases/42"]);
    // --mb switches the MusicBrainz release, and it is the one stored.
    expect((await apply([id], { allBetter: true, mb: MBID_OTHER }, { tagIo, shim })).exitCode).toBe(0);
    expect(shim.calls).toEqual([MBID, MBID_OTHER]);
    expect(doc(sidecarPath).tag_choices!.releases).toEqual({ mb: MBID_OTHER, discogs: null });
  });

  test("--offline: the comparison reads the caches only; a cold cache takes nothing, a warm one the same rows", async () => {
    const { id, sidecarPath } = logicRoot(w, keys(P));
    const tagIo = fakeTagIo({
      "01 A.flac": { fields: { ARTIST: ["Example Artist"], ALBUM: ["Example Album"], TRACKNUMBER: ["1"], TITLE: [] } },
      "02 B.flac": { fields: { ARTIST: ["Example Artist"], ALBUM: ["Example Album"], TRACKNUMBER: ["2"], TITLE: [] } },
    });
    const shim = fakeShim((which) => ({ release: mbRelease(P, { label: null, catno: null, date: null, release_id: which === "search" ? MBID : which }) }));
    const cacheDir = join(w.tmp, `cache-${++w.seq}`); // one cache for the three calls
    const before = readFileSync(sidecarPath, "utf8");
    // Cold cache: no MusicBrainz request, nothing to take, nothing stored.
    const cold = await apply([id], { allBetter: true, offline: true }, { tagIo, shim, cacheDir });
    expect(shim.calls).toEqual([]);
    expect(cold.errors.map((e) => e.code)).toEqual(["E_NO_CHANGES"]);
    expect(readFileSync(sidecarPath, "utf8")).toBe(before);
    // An online dry run fills the cache (writes nothing else) ...
    const online = await apply([id], { allBetter: true, dryRun: true }, { tagIo, shim, cacheDir });
    expect(online.exitCode).toBe(0);
    expect(online.reply.applied.length).toBeGreaterThan(0);
    expect(shim.calls.length).toBe(1);
    expect(readFileSync(sidecarPath, "utf8")).toBe(before);
    // ... and offline then takes the same rows from it, with no request.
    const warm = await apply([id], { allBetter: true, offline: true }, { tagIo, shim, cacheDir });
    expect(warm.errors).toEqual([]);
    expect(shim.calls.length).toBe(1);
    expect(warm.reply.applied.map((a) => [a.path, a.field, a.after])).toEqual(online.reply.applied.map((a) => [a.path, a.field, a.after]));
  });

  test("artist fields with --fields (a case fix needs two sources); canonical without it; nothing better: E_NO_CHANGES", async () => {
    const { id, sidecarPath } = logicRoot(w, keys(P));
    const tagIo = fakeTagIo({
      "01 A.flac": { fields: { ARTIST: ["example artist"], TITLE: ["Track 1"], TRACKNUMBER: ["1"] } },
      "02 B.flac": { fields: { ARTIST: ["example artist"], TITLE: ["Track 2"], TRACKNUMBER: ["2"] } },
    });
    const shim = fakeShim(() => ({ release: mbRelease(P, { album: null, label: null, catno: null, date: null, release_id: null, artist: null }, [{ track_id: null }, { track_id: null }]) }));
    // MusicBrainz alone: `example artist` -> `Example Artist` is only fixes_case, neutral from one source (amendment 004 Q7 a).
    const alone = await apply([id], { allBetter: true, fields: "ARTIST" }, { tagIo, shim });
    expect(alone.errors).toEqual([{ code: "E_NO_CHANGES", msg: "nothing to apply: the comparison has no better rows", path: expect.any(String) }]);
    // Discogs gives the same spelling: better, taken.
    const dg = discogsDeps({ "/releases/42": () => json(discogsRelease(42, ["Track 1", "Track 2"])) }, join(w.tmp, `dg-${++w.seq}`));
    const r = await apply([id], { allBetter: true, fields: "ARTIST", discogs: "42" }, { tagIo, shim, ...dg });
    expect(r.exitCode).toBe(0);
    expect(r.reply.applied.map((a) => [a.path, a.field, a.before, a.after])).toEqual([
      ["01 A.flac", "ARTIST", ["example artist"], ["Example Artist"]],
      ["02 B.flac", "ARTIST", ["example artist"], ["Example Artist"]],
    ]);
    expect(doc(sidecarPath).tag_choices!.changes.map((c) => c.field)).toEqual(["ARTIST", "ARTIST"]);
    // Without --fields the artist rows are left out; only a canonical spelling is taken.
    const none = await apply([id], { allBetter: true }, { tagIo, shim });
    expect(none.exitCode).toBe(2);
    expect(none.errors).toEqual([{ code: "E_NO_CHANGES", msg: "nothing to apply: the comparison has no better rows", path: expect.any(String) }]);
    const spelling = join(w.tmp, `rules-canon-${++w.seq}`);
    writeRules(w, spelling);
    writeFileSync(join(spelling, "artist-spelling.yaml"), 'canonical: ["Exämple Ärtist"]\n');
    process.env.INTAKE_RULES_DIR = spelling;
    try {
      const canon = await apply([id], { allBetter: true }, { tagIo, shim });
      expect(canon.exitCode).toBe(0);
      expect(canon.reply.applied.map((a) => [a.field, a.after, a.source])).toEqual([
        ["ARTIST", ["Exämple Ärtist"], "canonical"], ["ARTIST", ["Exämple Ärtist"], "canonical"],
      ]);
    } finally {
      process.env.INTAKE_RULES_DIR = w.rules;
    }
  });
});

describe("--all-better: a weak MusicBrainz search hit", () => {
  const P = ["01 A.flac", "02 B.flac"];
  /** Another artist's album of the same title, the search's best candidate at `distance`. */
  const theirs = (distance: number) => fakeShim(() => ({
    release: mbRelease(P, { release_id: MBID_OTHER, artist: "Other Artist", date: "1999", label: null, catno: null, distance }, [
      { title: "Their Song", artist: "Other Artist" }, { title: "Their Other Song", artist: "Other Artist" },
    ]),
  }));
  const ours = () => fakeTagIo(Object.fromEntries(P.map((p, i) => [p, {
    fields: { TITLE: [`Our Song ${i + 1}`], ARTIST: ["Example Artist"], ALBUMARTIST: ["Example Artist"], ALBUM: ["Example Album"], DATE: ["2004"], TRACKNUMBER: [String(i + 1)] },
  }])));
  const searchRoot = () => logicRoot(w, keys(P), { identification: ident({ source: null, release_id: null }) });
  const dg = () => discogsDeps({ "/releases/42": () => json(discogsRelease(42, ["Our Song 1", "Our Song 2"])) }, join(w.tmp, `dg-${++w.seq}`));

  test("above 0.25: nothing from MusicBrainz (no id fill); alone it is E_NO_CHANGES, nothing stored", async () => {
    const { id, sidecarPath } = searchRoot();
    const before = readFileSync(sidecarPath, "utf8");
    const r = await apply([id], { allBetter: true }, { tagIo: ours(), shim: theirs(0.55) });
    expect(r.errors).toEqual([{ code: "E_NO_CHANGES", msg: "nothing to apply: the comparison has no better rows", path: expect.any(String) }]);
    expect(readFileSync(sidecarPath, "utf8")).toBe(before);
    // With Discogs: only its rows are taken, and no MusicBrainz release is recorded.
    const withDiscogs = await apply([id], { allBetter: true, discogs: "42" }, { tagIo: ours(), shim: theirs(0.55), ...dg() });
    expect(withDiscogs.errors).toEqual([]);
    expect([...new Set(withDiscogs.reply.applied.map((a) => a.source))]).toEqual(["discogs"]);
    expect(doc(sidecarPath).tag_choices).toMatchObject({ by: "all-better", releases: { mb: null, discogs: "42" } });
  });

  /** As theirs, with a label and catno: text fills besides the id fills. */
  const labelled = (distance: number) => fakeShim(() => ({
    release: mbRelease(P, { release_id: MBID_OTHER, artist: "Other Artist", date: "1999", label: "Their Records", catno: "TR-1", distance }, [
      { title: "Their Song", artist: "Other Artist" }, { title: "Their Other Song", artist: "Other Artist" },
    ]),
  }));
  const MB_FILLS = ["LABEL", "CATALOGNUMBER", "MUSICBRAINZ_ALBUMID", "MUSICBRAINZ_TRACKID"];

  test("0.20 (above shim_accept_distance): tags shows its rows; --all-better takes none and lists them weak_match", async () => {
    const { id, sidecarPath } = searchRoot();
    const before = readFileSync(sidecarPath, "utf8");
    const shown = (await cmdTags([id], { json: true, dryRun: false, force: false, filters: {}, offline: false, refresh: false, mb: null, discogs: null, releaseDir: null }, {
      tagIo: ours(), shim: labelled(0.2), cacheDir: join(w.tmp, `cache-${++w.seq}`), ...NO_DISCOGS,
    })).data as TagsRelease[];
    const better = [...shown[0]!.album.flatMap((a) => a.candidates.filter((c) => c.hint === "better").map(() => a.field)),
      ...shown[0]!.tracks.flatMap((t) => t.fields.flatMap((f) => f.candidates.filter((c) => c.hint === "better").map(() => f.field)))];
    expect([...new Set<string>(better)].sort()).toEqual([...MB_FILLS].sort());
    expect(shown[0]!.sources.find((s) => s.key === "mb")).toMatchObject({ release_id: MBID_OTHER, distance: 0.2, search: true });

    // MusicBrainz alone: nothing to apply (E_NO_CHANGES: no conflict), every row it would have given listed weak_match.
    const alone = await apply([id], { allBetter: true }, { tagIo: ours(), shim: labelled(0.2) });
    expect(alone.exitCode).toBe(2);
    expect(alone.errors).toEqual([{
      code: "E_NO_CHANGES",
      msg: "nothing to apply: 5 change(s) skipped (album LABEL: weak_match; album CATALOGNUMBER: weak_match; album MUSICBRAINZ_ALBUMID: weak_match; " +
        "01 A.flac MUSICBRAINZ_TRACKID: weak_match; 02 B.flac MUSICBRAINZ_TRACKID: weak_match)",
      path: expect.any(String),
    }]);
    expect(readFileSync(sidecarPath, "utf8")).toBe(before);

    // With Discogs: its rows are taken (no longer ambiguous against MusicBrainz' label); the MB-only fields are weak_match.
    const withDiscogs = await apply([id], { allBetter: true, discogs: "42" }, { tagIo: ours(), shim: labelled(0.2), ...dg() });
    expect(withDiscogs.errors).toEqual([]);
    expect([...new Set(withDiscogs.reply.applied.map((a) => a.source))]).toEqual(["discogs"]);
    expect(withDiscogs.reply.applied.filter((a) => a.field === "LABEL").map((a) => a.after)).toEqual([["Example Records"], ["Example Records"]]);
    expect(withDiscogs.reply.skipped).toEqual([
      { path: null, field: "MUSICBRAINZ_ALBUMID", scope: "album", reason: "weak_match" },
      { path: "01 A.flac", field: "MUSICBRAINZ_TRACKID", scope: "track", reason: "weak_match" },
      { path: "02 B.flac", field: "MUSICBRAINZ_TRACKID", scope: "track", reason: "weak_match" },
    ]);
    expect(doc(sidecarPath).tag_choices).toMatchObject({ by: "all-better", releases: { mb: null, discogs: "42" } });
  });

  test("0.10 (at or below it): taken as before; so is a far release given by --mb; the bar is assign.shim_accept_distance", async () => {
    const { id, sidecarPath } = searchRoot();
    const taken = (r: { reply: TagApplyData }) => r.reply.applied.map((a) => [a.path, a.field, a.source]);
    const all = [
      ...P.map((p) => [p, "LABEL", "mb"]), ...P.map((p) => [p, "CATALOGNUMBER", "mb"]), ...P.map((p) => [p, "MUSICBRAINZ_ALBUMID", "mb"]),
      ["01 A.flac", "MUSICBRAINZ_TRACKID", "mb"], ["02 B.flac", "MUSICBRAINZ_TRACKID", "mb"],
    ];
    const close = await apply([id], { allBetter: true }, { tagIo: ours(), shim: labelled(0.1) });
    expect(close.errors).toEqual([]);
    expect(close.reply.skipped).toEqual([]);
    expect(taken(close)).toEqual(all);
    expect(doc(sidecarPath).tag_choices!.releases).toEqual({ mb: MBID_OTHER, discogs: null });
    const far = await apply([id], { allBetter: true, mb: MBID_OTHER }, { tagIo: ours(), shim: labelled(0.55) });
    expect(far.errors).toEqual([]);
    expect(taken(far)).toEqual(all);
    const raised = join(w.tmp, `rules-accept-${++w.seq}`);
    writeRules(w, raised, ["assign:", "  shim_accept_distance: 0.22"]);
    process.env.INTAKE_RULES_DIR = raised;
    try {
      expect(taken(await apply([id], { allBetter: true }, { tagIo: ours(), shim: labelled(0.2) }))).toEqual(all);
    } finally {
      process.env.INTAKE_RULES_DIR = w.rules;
    }
  });
});

describe("album ids fill only", () => {
  const P2 = ["01 A.flac", "02 B.flac"];
  const ID_FIELDS = ["MUSICBRAINZ_ALBUMID", "DISCOGS_RELEASE_ID"] as const;
  /** 01 A without the album ids, 02 B and 03 C with two different ones each. */
  const MIXED: Record<string, FakeFile> = {
    "02 B.flac": { fields: { MUSICBRAINZ_ALBUMID: ["id-b"], DISCOGS_RELEASE_ID: ["id-b"] } },
    "03 C.flac": { fields: { MUSICBRAINZ_ALBUMID: ["id-c"], DISCOGS_RELEASE_ID: ["id-c"] } },
  };
  const MIXED_EXPECT = [
    { value: [], paths: ["01 A.flac"] },
    { value: ["id-b"], paths: ["02 B.flac"] },
    { value: ["id-c"], paths: ["03 C.flac"] },
  ];

  test("--choices: an id from mb, discogs or canonical fills the empty file only (the dry run shows it); the others keep theirs, no row, no conflict", async () => {
    for (const field of ID_FIELDS) {
      for (const source of ["mb", "discogs", "canonical"] as const) {
        const { id, sidecarPath } = logicRoot(w, keys(P3));
        const bytes = readFileSync(sidecarPath, "utf8");
        const file = choicesFile({ changes: [{ path: null, field, source, value: ["id-new"], expect: MIXED_EXPECT }] });
        const applied = [{ path: "01 A.flac", field, scope: "album" as const, before: [], after: ["id-new"], source }];
        const dry = await apply([id], { choices: file, dryRun: true }, { tagIo: fakeTagIo(MIXED) });
        expect(dry.errors).toEqual([]);
        expect(dry.reply).toMatchObject({ mode: "stored", applied, skipped: [] });
        expect(readFileSync(sidecarPath, "utf8")).toBe(bytes);
        const r = await apply([id], { choices: file }, { tagIo: fakeTagIo(MIXED) });
        expect(r.errors).toEqual([]);
        expect(r.exitCode).toBe(0);
        expect(r.reply).toMatchObject({ mode: "stored", applied, skipped: [] });
        expect(doc(sidecarPath).tag_choices!.changes).toEqual([
          { path: null, field, value: ["id-new"], source, expect: [{ value: [], paths: ["01 A.flac"] }] },
        ]);
      }
    }
  });

  test("--choices: a typed id overwrites, a removal removes, in every file", async () => {
    for (const field of ID_FIELDS) {
      for (const value of [["id-typed"], []]) {
        const { id, sidecarPath } = logicRoot(w, keys(P3));
        const change = { path: null, field, source: "user" as const, value, expect: MIXED_EXPECT };
        const file = choicesFile({ changes: [change] });
        const applied = MIXED_EXPECT.map((e) => ({ path: e.paths[0]!, field, scope: "album" as const, before: e.value, after: value, source: "user" as const }));
        for (const dryRun of [true, false]) {
          const r = await apply([id], { choices: file, dryRun }, { tagIo: fakeTagIo(MIXED) });
          expect(r.errors).toEqual([]);
          expect(r.reply).toMatchObject({ applied, skipped: [] });
        }
        expect(doc(sidecarPath).tag_choices!.changes).toEqual([change]);
      }
    }
  });

  test("--choices: other album fields and a track id are not held back", async () => {
    const { id } = logicRoot(w, keys(P2));
    const tagIo = fakeTagIo(Object.fromEntries(P2.map((p) => [p, { fields: { LABEL: ["Old Label"], MUSICBRAINZ_TRACKID: ["id-old"] } }])));
    const file = choicesFile({ changes: [
      { path: null, field: "LABEL", source: "discogs", value: ["New Label"], expect: [{ value: ["Old Label"], paths: P2 }] },
      { path: "01 A.flac", field: "MUSICBRAINZ_TRACKID", source: "mb", value: ["id-new"], expect: ["id-old"] },
    ] });
    const r = await apply([id], { choices: file }, { tagIo });
    expect(r.reply.applied.map((a) => [a.path, a.field])).toEqual([["01 A.flac", "LABEL"], ["02 B.flac", "LABEL"], ["01 A.flac", "MUSICBRAINZ_TRACKID"]]);
  });

  test("--choices: every file has an id: E_NO_CHANGES, the stored set kept", async () => {
    const { id, sidecarPath } = logicRoot(w, keys(["02 B.flac", "03 C.flac"]));
    const bytes = readFileSync(sidecarPath, "utf8");
    const file = choicesFile({ changes: [{ path: null, field: "DISCOGS_RELEASE_ID", source: "discogs", value: ["id-new"], expect: MIXED_EXPECT.slice(1) }] });
    const r = await apply([id], { choices: file }, { tagIo: fakeTagIo(MIXED) });
    expect(r.data).toBeNull();
    expect(r.exitCode).toBe(2);
    expect(r.errors).toEqual([{ code: "E_NO_CHANGES", msg: "nothing to apply: every file already has an album ID", path: expect.any(String) }]);
    expect(readFileSync(sidecarPath, "utf8")).toBe(bytes);
  });

  test("--choices: expect still covers every file; a file that gained or lost its id since is a conflict, one that has another id keeps it", async () => {
    const { id } = logicRoot(w, keys(P3));
    const pick = (expect: unknown) => choicesFile({ changes: [{ path: null, field: "MUSICBRAINZ_ALBUMID", source: "mb", value: ["id-new"], expect }] });
    const row = (path: string | null, reason: string) => ({ path, field: "MUSICBRAINZ_ALBUMID", scope: "album", reason });
    const narrow = await apply([id], { choices: pick(MIXED_EXPECT.slice(0, 1)) }, { tagIo: fakeTagIo(MIXED) });
    expect(narrow.errors).toEqual([{ code: "E_NO_CHANGES", msg: expect.stringContaining("album MUSICBRAINZ_ALBUMID: bad_expect"), path: expect.any(String) }]);
    const now = (ids: (string[] | null)[]) => fakeTagIo(Object.fromEntries(P3.map((p, i) => [p, { fields: { MUSICBRAINZ_ALBUMID: ids[i] ?? [] } }])));
    const other = await apply([id], { choices: pick(MIXED_EXPECT) }, { tagIo: now([null, ["id-b"], ["id-other"]]) });
    expect(other.reply.applied.map((a) => a.path)).toEqual(["01 A.flac"]);
    expect(other.reply.skipped).toEqual([]);
    const lost = await apply([id], { choices: pick(MIXED_EXPECT) }, { tagIo: now([null, null, ["id-c"]]) });
    expect(lost.reply.applied.map((a) => a.path)).toEqual(["01 A.flac"]);
    expect(lost.reply.skipped).toEqual([row("02 B.flac", "conflict")] as TagApplyData["skipped"]);
    const gained = await apply([id], { choices: pick(MIXED_EXPECT) }, { tagIo: now([["id-a"], ["id-b"], ["id-c"]]) });
    expect(gained.errors).toEqual([{ code: "E_TAG_CONFLICT", msg: expect.stringContaining("01 A.flac MUSICBRAINZ_ALBUMID: conflict"), path: expect.any(String) }]);
  });

  test("--all-better with --mb and --discogs: each id goes only to the file without it (the dry run shows it)", async () => {
    const { id, sidecarPath } = logicRoot(w, keys(P2));
    const tagIo = fakeTagIo({
      "01 A.flac": { fields: { MUSICBRAINZ_ALBUMID: ["id-a"], TITLE: ["Track 1"], TRACKNUMBER: ["1"] } },
      "02 B.flac": { fields: { DISCOGS_RELEASE_ID: ["id-b"], TITLE: ["Track 2"], TRACKNUMBER: ["2"] } },
    });
    const shim = fakeShim((which) => ({ release: mbRelease(P2, { release_id: which }) }));
    for (const dryRun of [true, false]) {
      const dg = discogsDeps({ "/releases/42": () => json(discogsRelease(42, ["Track 1", "Track 2"])) }, join(w.tmp, `dg-${++w.seq}`));
      const r = await apply([id], { allBetter: true, fields: ID_FIELDS.join(","), mb: MBID_OTHER, discogs: "42", dryRun }, { tagIo, shim, ...dg });
      expect(r.errors).toEqual([]);
      expect(r.reply.applied).toEqual([
        { path: "02 B.flac", field: "MUSICBRAINZ_ALBUMID", scope: "album", before: [], after: [MBID_OTHER], source: "mb" },
        { path: "01 A.flac", field: "DISCOGS_RELEASE_ID", scope: "album", before: [], after: ["42"], source: "discogs" },
      ]);
      expect(r.reply.skipped).toEqual([]);
      expect(doc(sidecarPath).tag_choices === undefined).toBe(dryRun);
    }
  });

  test("--all-better: an album id goes only to the files where it is empty; the others get no row", async () => {
    const { id, sidecarPath } = logicRoot(w, keys(P2));
    const tagIo = fakeTagIo({
      "01 A.flac": { fields: { MUSICBRAINZ_ALBUMID: ["old-release"], TITLE: ["Track 1"], TRACKNUMBER: ["1"], ALBUM: ["Example Album"] } },
      "02 B.flac": { fields: { TITLE: ["Track 2"], TRACKNUMBER: ["2"], ALBUM: ["Example Album"] } },
    });
    const shim = fakeShim(() => ({
      release: mbRelease(P2, { label: null, catno: null, date: null, artist: null }, [{ track_id: null }, { track_id: null }]),
    }));
    const r = await apply([id], { allBetter: true }, { tagIo, shim });
    expect(r.errors).toEqual([]);
    expect(r.reply.applied).toEqual([
      { path: "02 B.flac", field: "MUSICBRAINZ_ALBUMID", scope: "album", before: [], after: [MBID], source: "mb" },
    ]);
    expect(r.reply.skipped).toEqual([]);
    expect(doc(sidecarPath).tag_choices!.changes).toEqual([
      { path: null, field: "MUSICBRAINZ_ALBUMID", value: [MBID], source: "mb", expect: [{ value: [], paths: ["02 B.flac"] }] },
    ]);
  });

  test("--remember-artist without a rules dir: E_NO_RULES before anything is read", async () => {
    const { id } = logicRoot(w, keys(["a.flac"]));
    const tagIo = fakeTagIo({});
    const file = choicesFile({ changes: [{ path: "a.flac", field: "ARTIST", source: "user", value: ["X"], expect: [] }] });
    delete process.env.INTAKE_RULES_DIR;
    try {
      const r = await apply([id], { choices: file, rememberArtist: true }, { tagIo });
      expect(r.errors as unknown[]).toEqual([
        { code: "E_NO_RULES", msg: expect.stringContaining("spelling list"), path: null, path_exists: false, found: [] },
      ]);
      expect(tagIo.reads).toEqual([]);
    } finally {
      process.env.INTAKE_RULES_DIR = w.rules;
    }
  });
});

// ---------------------------------------------------------------- --remember-artist

describe("--remember-artist", () => {
  test("the spelling list updated, replaced_spellings reported; nothing saved on a dry run; several replaced; no singular field", async () => {
    expect(REMEMBER_SPELLING_ONLY_WHEN_ASKED).toBe(true);
    const rules = join(w.tmp, `rules-remember-${++w.seq}`);
    writeRules(w, rules);
    const list = join(rules, "artist-spelling.yaml");
    writeFileSync(list, 'canonical: ["Apis", "Other Name", "Keep Me"]\nnote: kept\n');
    process.env.INTAKE_RULES_DIR = rules;
    try {
      const { id } = logicRoot(w, keys(["a.flac", "b.flac"]));
      const tagIo = fakeTagIo({ "a.flac": { fields: { ARTIST: ["apis"] } }, "b.flac": { fields: { ARTIST: ["apis"] } } });
      const file = choicesFile({ changes: [
        { path: "a.flac", field: "ARTIST", source: "user", value: ["Åpìs"], expect: ["apis"] },
        { path: "b.flac", field: "ARTIST", source: "user", value: ["Åpìs"], expect: ["apis"] },
        { path: null, field: "ALBUMARTIST", source: "user", value: ["Åpìs", "New Artist"], expect: [{ value: [], paths: ["a.flac", "b.flac"] }] },
      ] });
      const original = readFileSync(list, "utf8");
      const dry = await apply([id], { choices: file, rememberArtist: true, dryRun: true }, { tagIo });
      expect(dry.reply).toMatchObject({ replaced_spellings: ["Apis"] });
      expect(dry.reply).not.toHaveProperty("replaced_spelling"); // dropped (amendment 004 Q8)
      expect(readFileSync(list, "utf8")).toBe(original);
      // Without the flag nothing is remembered.
      expect((await apply([id], { choices: file }, { tagIo })).reply.replaced_spellings).toEqual([]);
      expect(readFileSync(list, "utf8")).toBe(original);
      const r = await apply([id], { choices: file, rememberArtist: true }, { tagIo });
      expect(r.reply).toMatchObject({ replaced_spellings: ["Apis"] });
      const saved = Bun.YAML.parse(readFileSync(list, "utf8")) as { canonical: string[]; note: string };
      expect(saved).toEqual({ canonical: ["Åpìs", "Other Name", "Keep Me", "New Artist"], note: "kept" });
      // Two spellings replaced in one call: both, in order.
      const two = choicesFile({ changes: [
        { path: "a.flac", field: "ARTIST", source: "user", value: ["APIS"], expect: ["apis"] },
        { path: "b.flac", field: "ARTIST", source: "user", value: ["OTHER name"], expect: ["apis"] },
      ] });
      const both = await apply([id], { choices: two, rememberArtist: true }, { tagIo });
      expect(both.reply).toMatchObject({ replaced_spellings: ["Åpìs", "Other Name"] });
    } finally {
      process.env.INTAKE_RULES_DIR = w.rules;
    }
  });
});

// ---------------------------------------------------------------- status, tags, stale

describe("status summary, tags' choices, stale", () => {
  test("status --json summary field tags; tags lists the stored choices", async () => {
    const { id, sidecarPath } = logicRoot(w, keys(P3));
    const status = () => (cmdStatus([], { ...OPTS, filters: { id } }).data ?? [])[0]!;
    expect(status().tags).toBeUndefined();
    const file = choicesFile({ changes: [
      { path: "01 A.flac", field: "TITLE", source: "discogs", value: ["Don't Stop"], expect: ["Dont Stop"] },
      { path: null, field: "ALBUMARTIST", source: "mb", value: ["Example Artist"], expect: ALBUMARTIST_EXPECT },
    ] });
    expect((await apply([id], { choices: file }, { tagIo: fakeTagIo(TAGGED) })).exitCode).toBe(0);
    expect(status().tags).toEqual({ chosen: 2, stale: false, applied_at: null });
    const row = ((await cmdTags([id], { ...OPTS, offline: true, refresh: false, mb: null, discogs: null, releaseDir: null }, {
      tagIo: fakeTagIo(TAGGED), shim: null, ...NO_DISCOGS, cacheDir: join(w.tmp, `cache-${++w.seq}`),
    })).data as TagsRelease[])[0]!;
    expect(row.choices).toEqual(doc(sidecarPath).tag_choices!);
  });

  test("identify --force with another release keeps the values and sets stale; the same release does not", async () => {
    const choices: TagChoices = {
      made_at: "2026-11-26T00:00:00+01:00", by: "user", releases: { mb: MBID, discogs: null }, applied_at: null,
      changes: [{ path: "a.flac", field: "TITLE", value: ["X"], source: "mb", expect: [] }],
    };
    const shimWith = (releaseId: string): Providers => ({
      discogs: null, similar: null,
      shim: { identify: async () => ({ candidates: [{ source: "mb", release_id: releaseId, artist: "Example Artist", album: "Example Album", year: "2004", label: null, catno: null, distance: 0.01, track_mapping: null }] }) },
    } as unknown as Providers);
    const same = logicRoot(w, keys(["a.flac"]), { status: "resolved", identification: ident(), tagChoices: choices });
    expect((await cmdIdentify([same.id], { ...OPTS, force: true }, { providers: shimWith(MBID) })).errors).toEqual([]);
    expect(doc(same.sidecarPath).tag_choices).toEqual(choices);
    const other = logicRoot(w, keys(["a.flac"]), { status: "resolved", identification: ident(), tagChoices: choices });
    expect((await cmdIdentify([other.id], { ...OPTS, force: true }, { providers: shimWith(MBID_OTHER) })).errors).toEqual([]);
    const sc = doc(other.sidecarPath);
    expect(sc.identification!.release_id).toBe(MBID_OTHER);
    expect(sc.tag_choices).toEqual({ ...choices, stale: true });
    expect(cmdStatus([], { ...OPTS, filters: { id: other.id } }).data![0]!.tags).toEqual({ chosen: 1, stale: true, applied_at: null });
    // A new apply replaces the set: no longer stale.
    const file = choicesFile({ changes: [{ path: "a.flac", field: "TITLE", source: "user", value: ["Y"], expect: [] }] });
    expect((await apply([other.id], { choices: file }, { tagIo: fakeTagIo({}) })).exitCode).toBe(0);
    expect(doc(other.sidecarPath).tag_choices!.stale).toBeUndefined();
  });
});

// ---------------------------------------------------------------- the CLI, real tag_io

describe.skipIf(PYTHON === null)("through the CLI (real tag_io)", () => {
  test("tag-apply --choices stores; listed in version.commands with the switch; --choices needs an argument", async () => {
    const dir = join(w.income, `CLI Example ${++w.seq}`);
    mkdirSync(dir, { recursive: true });
    const flac = join(dir, "01 Example.flac");
    const ff = Bun.spawnSync([
      "ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "sine=frequency=440:duration=0.3:sample_rate=44100",
      "-metadata", "title=Example", "-c:a", "flac", flac,
    ]);
    expect(ff.exitCode).toBe(0);
    const { audioHash } = await import("../src/audioHash.ts");
    const id = `itk_${(0xd0000000 + w.seq).toString(16)}`;
    const sidecarPath = join(dir, ".intake.json");
    writeFileSync(sidecarPath, serializeSidecar(sidecar(id, [{ path: "01 Example.flac", hash: (await audioHash(flac)).hash }])));
    const before = readFileSync(flac);
    const env = {
      PATH: process.env.PATH ?? "", HOME: process.env.HOME ?? "", INTAKE_RULES_DIR: w.rules, ...isolatedEnv(),
      INTAKE_PYTHON: PYTHON!,
    };
    const run = (args: string[]) => {
      const p = Bun.spawnSync([process.execPath, "run", CLI, ...args], { env, stdout: "pipe", stderr: "pipe" });
      return { code: p.exitCode, doc: JSON.parse(p.stdout.toString()) };
    };
    const file = choicesFile({ changes: [{ path: "01 Example.flac", field: "TITLE", source: "user", value: ["Example (Typed)"], expect: ["Example"] }] });
    const r = run(["tag-apply", id, "--choices", file, "--json"]);
    expect(r.doc.errors).toEqual([]);
    expect(r.code).toBe(0);
    expect(r.doc.data).toMatchObject({ id, mode: "stored", applied: [{ path: "01 Example.flac", before: ["Example"], after: ["Example (Typed)"] }] });
    expect(doc(sidecarPath).tag_choices!.changes).toHaveLength(1);
    expect(readFileSync(flac).equals(before)).toBe(true); // income files are never written
    expect(run(["version", "--json"]).doc.data.commands).toEqual(expect.arrayContaining(["tags", "tag-apply"]));
    expect(run(["tag-apply", id, "--choices", "--json"]).doc.errors).toEqual([{ code: "E_BAD_ARGS", msg: "--choices needs an argument", path: null }]);
  }, 30_000);
});
