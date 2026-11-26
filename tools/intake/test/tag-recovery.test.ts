// Recovery of an interrupted library tag write (tag plan step 9, Recovery;
// src/libwrite.ts recoverDir). Each crash state is made by the real write
// killed at a step (libWriteHooks.crash: the failure skips every cleanup, as
// a killed process would): the temp dir only; pending with every new file in
// place and no journal line; pending half swapped; pending with nothing
// swapped; pending with its journal line; done with its temp dir left. Each
// recovers to the right outcome under `tag-apply --recover`; every non-dry
// form recovers first; `tags` and dry runs report `recovery_pending`, take no
// lock and change nothing; uchg is set back from the temp dir's list; a dir
// moved by hand while owed recovery is recovered before it is hashed (its
// record found through the album the temp dir names: the undo store is per
// album).
//
// Fake FLAC files and a fake tag_io (libwrite-helpers.ts). Synthetic names,
// temp dirs, no network.

import { afterAll, afterEach, beforeAll, describe, expect, test } from "bun:test";
import { existsSync, readFileSync, renameSync, statSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { cmdTagApply, type TagApplyData, type TagApplyOpts } from "../src/commands-tagapply.ts";
import { cmdTags, type TagsRelease } from "../src/commands-tags.ts";
import { readJournal } from "../src/journal.ts";
import { libWriteHooks, type LibWriteStep } from "../src/libwrite.ts";
import { readLockHolder } from "../src/lock.ts";
import type { TagIoClient } from "../src/tagio.ts";
import {
  clearUchgTree, fakeTags, fileTagIo, hasUchg, OLD_MTIME_S, placeRelease, setUchg, snapshot, tempDirsIn, undoFiles, undoRoot, type Placed,
} from "./libwrite-helpers.ts";
import { closeWorld, NO_DISCOGS, openWorld, type World } from "./tagapply-helpers.ts";

const OPTS: TagApplyOpts = {
  json: true, dryRun: false, force: false, filters: {}, choices: null, allBetter: false, fields: null, clear: false, rememberArtist: false,
  undo: null, recover: false, mb: null, discogs: null, releaseDir: null,
};

let w: World;
beforeAll(() => {
  w = openWorld("tagrecover");
});
afterEach(() => {
  libWriteHooks.at = undefined;
  libWriteHooks.crash = undefined;
});
afterAll(() => {
  clearUchgTree(w.tmp);
  closeWorld(w);
});

const undoIds = (): string[] => [...undoFiles(w.journalPath).keys()].sort();
const undoRecord = (id: string) => JSON.parse(readFileSync(undoFiles(w.journalPath).get(id)!, "utf8"));
const journal = () => readJournal(w.journalPath);
const cache = () => join(w.tmp, "cache");

async function apply(args: string[], opts: Partial<TagApplyOpts>, tagIo: TagIoClient = fileTagIo()) {
  const r = await cmdTagApply(args, { ...OPTS, ...opts }, { cacheDir: cache(), ...NO_DISCOGS, shim: null, tagIo });
  return { ...r, reply: r.data as TagApplyData };
}

async function tags(args: string[], tagIo: TagIoClient = fileTagIo()) {
  const r = await cmdTags(args, { ...OPTS, offline: true, refresh: false }, { tagIo, shim: null, ...NO_DISCOGS, cacheDir: cache() });
  return { ...r, rows: (r.data ?? []) as TagsRelease[] };
}

function choicesFile(content: unknown): string {
  const p = join(w.tmp, `choices-${++w.seq}.json`);
  writeFileSync(p, JSON.stringify(content));
  return p;
}

const F1 = "01 First.flac";
const F2 = "02 Second.flac";
const TAGS = {
  [F1]: { TITLE: ["Frist"], ARTIST: ["Example Artist"] },
  [F2]: { TITLE: ["Secnod"], ARTIST: ["Example Artist"] },
};
const NEW: Record<string, Record<string, string[]>> = { [F1]: { ...TAGS[F1], TITLE: ["First"] }, [F2]: { ...TAGS[F2], TITLE: ["Second"] } };
const choices = () =>
  choicesFile({
    changes: [
      { path: F1, field: "TITLE", source: "user", value: ["First"], expect: ["Frist"] },
      { path: F2, field: "TITLE", source: "user", value: ["Second"], expect: ["Secnod"] },
    ],
  });

interface Crashed {
  rel: Placed;
  /** The release dir before the write. */
  before: Record<string, string>;
  /** The write's undo id (null when it died before the write-ahead). */
  undoId: string | null;
  lines: number;
}

/** A placed release whose write was killed at `step` (on `path`, or the first time it runs when null). */
async function crashAt(step: LibWriteStep, path: string | null, setup?: (rel: Placed) => void): Promise<Crashed> {
  const rel = placeRelease(w, TAGS);
  setup?.(rel);
  const before = snapshot(rel.dir);
  const lines = journal().length;
  const ids = undoIds();
  libWriteHooks.crash = true;
  libWriteHooks.at = (s, p) => {
    if (s === step && (path === null || p === path)) throw new Error(`crash at ${step}`);
  };
  await expect(apply([rel.id], { choices: choices() })).rejects.toThrow(`crash at ${step}`);
  libWriteHooks.crash = undefined;
  libWriteHooks.at = undefined;
  const added = undoIds().filter((id) => !ids.includes(id));
  expect(added.length).toBeLessThanOrEqual(1);
  if (added[0]) expect(undoFiles(w.journalPath).get(added[0])).toBe(join(undoRoot(w.journalPath), rel.id, `${added[0]}.json`));
  expect(tempDirsIn(rel.dir)).toHaveLength(1);
  return { rel, before, undoId: added[0] ?? null, lines };
}

/** Everything a recovery could change: the release dir (temp dir included), the journal, the undo store. */
function world(rel: Placed) {
  return {
    dir: snapshot(rel.dir),
    journal: readFileSync(w.journalPath, "utf8"),
    undo: Object.fromEntries([...undoFiles(w.journalPath)].map(([id, p]) => [id, readFileSync(p, "utf8")])),
  };
}

// ---------------------------------------------------------------- crash states

describe("crash states, recovered by tag-apply --recover", () => {
  test("the temp dir only (killed while copying): tags and dry runs report recovery_pending, take no lock, change nothing; --recover rolls back", async () => {
    const c = await crashAt("copy", F2);
    expect(c.undoId).toBeNull();
    const frozen = world(c.rel);
    const holders: (string | null)[] = [];
    const watch = fileTagIo({ onRead: () => holders.push(readLockHolder(c.rel.id)?.command ?? null) });

    const t = await tags([c.rel.id], watch);
    expect(t.errors).toEqual([]);
    expect(t.rows[0]!.issues).toContain("recovery_pending");
    const dry = await apply([c.rel.id], { choices: choices(), dryRun: true }, watch);
    expect(dry.errors).toEqual([]);
    expect(dry.reply).toMatchObject({ mode: "written", recovered: null, undo_id: null, issues: ["recovery_pending"] });
    const dryRecover = await apply([c.rel.id], { recover: true, dryRun: true }, watch);
    expect(dryRecover.reply).toMatchObject({ mode: "recovered", recovered: null, issues: ["recovery_pending"] });
    expect(world(c.rel)).toEqual(frozen);
    expect(holders.length).toBeGreaterThan(0);
    expect(holders.every((h) => h === null)).toBe(true);

    const r = await apply([c.rel.id], { recover: true });
    expect(r.errors).toEqual([]);
    expect(r.reply).toEqual({
      id: c.rel.id, root_path: c.rel.root, release_dir: c.rel.dir, mode: "recovered", recovered: "rolled_back", applied: [], skipped: [],
      target_path: null, replaced_spelling: null, replaced_spellings: [], undo_id: null, issues: [],
    });
    expect(snapshot(c.rel.dir)).toEqual(c.before);
    expect(journal()).toHaveLength(c.lines);
    expect((await tags([c.rel.id])).rows[0]!.issues).not.toContain("recovery_pending");
    // Nothing owed any more.
    expect((await apply([c.rel.id], { recover: true })).reply.recovered).toBeNull();
  });

  test("pending, every new file in place, no journal line (killed before the journal line): finished", async () => {
    const c = await crashAt("commit_journal", null);
    expect(undoRecord(c.undoId!).state).toBe("pending");
    expect(journal()).toHaveLength(c.lines);
    const r = await apply([c.rel.id], { recover: true });
    expect(r.errors).toEqual([]);
    expect(r.reply).toMatchObject({ mode: "recovered", recovered: "finished" });
    for (const p of [F1, F2]) {
      expect(fakeTags(join(c.rel.dir, p))).toEqual(NEW[p]!);
      expect(statSync(join(c.rel.dir, p)).mtimeMs).toBe(OLD_MTIME_S * 1000);
    }
    expect(tempDirsIn(c.rel.dir)).toEqual([]);
    expect(journal().slice(c.lines)).toEqual([expect.objectContaining({
      event: "retagged", sidecar_id: c.rel.id, undo_id: c.undoId, target_path: c.rel.dir, tag_changes: 2, audio_hashes: Object.values(c.rel.keys),
    })]);
    expect(undoRecord(c.undoId!).state).toBe("done");
  });

  test("pending, half swapped (killed between the two renames of a file): rolled back, originals byte-identical", async () => {
    const c = await crashAt("swap_place", F2);
    expect(existsSync(join(c.rel.dir, F2))).toBe(false); // renamed aside
    // tags cannot read a release with a file missing, and says why.
    const t = await tags([c.rel.id]);
    expect(t.errors).toEqual([{ code: "E_NOT_FOUND", msg: expect.stringContaining("tag-apply --recover"), path: join(c.rel.dir, F2) }]);
    const r = await apply([c.rel.id], { recover: true });
    expect(r.errors).toEqual([]);
    expect(r.reply.recovered).toBe("rolled_back");
    expect(snapshot(c.rel.dir)).toEqual(c.before);
    expect(undoRecord(c.undoId!).state).toBe("rolled_back");
    expect(journal()).toHaveLength(c.lines);
  });

  test("pending, nothing swapped (killed right after the write-ahead): rolled back", async () => {
    const c = await crashAt("swap_check", F1);
    expect(undoRecord(c.undoId!).state).toBe("pending");
    const r = await apply([c.rel.id], { recover: true });
    expect(r.reply.recovered).toBe("rolled_back");
    expect(snapshot(c.rel.dir)).toEqual(c.before);
    expect(undoRecord(c.undoId!).state).toBe("rolled_back");
  });

  test("pending with its journal line (killed before the record was set done): finished, no second line", async () => {
    const c = await crashAt("commit_record", null);
    expect(journal().slice(c.lines).map((x) => x.undo_id)).toEqual([c.undoId!]);
    const r = await apply([c.rel.id], { recover: true });
    expect(r.reply.recovered).toBe("finished");
    expect(journal().slice(c.lines).map((x) => x.undo_id)).toEqual([c.undoId!]);
    expect(undoRecord(c.undoId!).state).toBe("done");
    expect(tempDirsIn(c.rel.dir)).toEqual([]);
    expect(fakeTags(join(c.rel.dir, F1))).toEqual(NEW[F1]!);
  });

  test("done, its temp dir left (killed while deleting it): finished", async () => {
    const c = await crashAt("commit_cleanup", null);
    expect(undoRecord(c.undoId!).state).toBe("done");
    const r = await apply([c.rel.id], { recover: true });
    expect(r.reply.recovered).toBe("finished");
    expect(tempDirsIn(c.rel.dir)).toEqual([]);
    expect(fakeTags(join(c.rel.dir, F2))).toEqual(NEW[F2]!);
    expect(journal().slice(c.lines)).toHaveLength(1);
  });

  test("a failure after the journal line (not a crash): E_VERIFY asking for --recover, the write in place; --recover finishes it", async () => {
    const rel = placeRelease(w, TAGS);
    libWriteHooks.at = (s) => {
      if (s === "commit_record") throw new Error("undo store unwritable");
    };
    const r = await apply([rel.id], { choices: choices() });
    expect(r.errors).toEqual([{ code: "E_VERIFY", msg: expect.stringContaining("run tag-apply --recover to finish"), path: rel.dir }]);
    expect(fakeTags(join(rel.dir, F1))).toEqual(NEW[F1]!);
    libWriteHooks.at = undefined;
    const t = await tags([rel.id]);
    expect(t.rows[0]!.issues).toContain("recovery_pending");
    const fixed = await apply([rel.id], { recover: true });
    expect(fixed.reply.recovered).toBe("finished");
    expect(tempDirsIn(rel.dir)).toEqual([]);
    expect(journal().filter((x) => x.sidecar_id === rel.id && x.event === "retagged")).toHaveLength(1);
  });
});

// ---------------------------------------------------------------- every form recovers first

describe("every non-dry form recovers first", () => {
  test("--choices, --all-better, --clear and --release-dir: the half-swapped write is rolled back before the form runs", async () => {
    // --choices: rolled back, then the new choices written.
    let c = await crashAt("swap_place", F2);
    const next = choicesFile({ changes: [{ path: F2, field: "TITLE", source: "user", value: ["Second (Again)"], expect: ["Secnod"] }] });
    const r = await apply([c.rel.id], { choices: next });
    expect(r.errors).toEqual([]);
    expect(r.reply).toMatchObject({ mode: "written", recovered: "rolled_back", undo_id: expect.stringMatching(/^u_/) });
    expect(fakeTags(join(c.rel.dir, F1))).toEqual(TAGS[F1]);
    expect(fakeTags(join(c.rel.dir, F2)).TITLE).toEqual(["Second (Again)"]);
    expect(tempDirsIn(c.rel.dir)).toEqual([]);

    // --all-better: rolled back; then nothing better (no sources) is E_TAG_CONFLICT.
    c = await crashAt("swap_place", F2);
    const ab = await apply([c.rel.id], { allBetter: true });
    expect(ab.errors[0]!.code).toBe("E_TAG_CONFLICT");
    expect(snapshot(c.rel.dir)).toEqual(c.before);

    // --clear: rolled back; then refused (stored choices exist only before placement).
    c = await crashAt("swap_place", F2);
    const cl = await apply([c.rel.id], { clear: true });
    expect(cl.errors).toEqual([{ code: "E_BAD_STATUS", msg: expect.stringContaining("only before placement"), path: c.rel.dir }]);
    expect(snapshot(c.rel.dir)).toEqual(c.before);

    // --release-dir (by path): rolled back.
    c = await crashAt("swap_place", F2);
    const rd = await apply([], { releaseDir: c.rel.dir, recover: true });
    expect(rd.errors).toEqual([]);
    expect(rd.reply).toMatchObject({ id: c.rel.id, mode: "recovered", recovered: "rolled_back" });
    expect(snapshot(c.rel.dir)).toEqual(c.before);
  });

  test("a dir moved by hand while half swapped: --release-dir recovers it before hashing, then finds it by hashes", async () => {
    const c = await crashAt("swap_place", F2);
    const moved = join(dirname(c.rel.dir), `Example Artist [2004] Example Album (moved) ${++w.seq}`);
    renameSync(c.rel.dir, moved);
    const dry = await apply([], { releaseDir: moved, recover: true, dryRun: true });
    expect(dry.errors).toEqual([{ code: "E_NOT_FOUND", msg: expect.stringContaining("tag-apply --recover"), path: moved }]);
    const r = await apply([], { releaseDir: moved, recover: true });
    expect(r.errors).toEqual([]);
    expect(r.reply).toMatchObject({ id: c.rel.id, release_dir: moved, mode: "recovered", recovered: "rolled_back" });
    expect(snapshot(moved)).toEqual(c.before);
    expect(undoRecord(c.undoId!).state).toBe("rolled_back");
  });

  test("a dir moved by hand with every new file in place: the temp dir names the album, so its record is found and the write finished", async () => {
    const c = await crashAt("commit_journal", null);
    const tmp = join(c.rel.dir, tempDirsIn(c.rel.dir)[0]!);
    expect(JSON.parse(readFileSync(join(tmp, "readonly.json"), "utf8")).sidecar_id).toBe(c.rel.id);
    const moved = join(dirname(c.rel.dir), `Example Artist [2004] Example Album (moved) ${++w.seq}`);
    renameSync(c.rel.dir, moved);
    const r = await apply([], { releaseDir: moved, recover: true });
    expect(r.errors).toEqual([]);
    expect(r.reply).toMatchObject({ id: c.rel.id, release_dir: moved, mode: "recovered", recovered: "finished" });
    for (const p of [F1, F2]) expect(fakeTags(join(moved, p))).toEqual(NEW[p]!);
    expect(undoRecord(c.undoId!).state).toBe("done");
    expect(journal().slice(c.lines)).toEqual([expect.objectContaining({ event: "retagged", sidecar_id: c.rel.id, undo_id: c.undoId, target_path: moved })]);
    expect(tempDirsIn(moved)).toEqual([]);
  });
});

// ---------------------------------------------------------------- uchg

describe("uchg across a crash", () => {
  test("rolled back: the original whose flag was cleared and the release dir get it back (from readonly.json)", async () => {
    const c = await crashAt("swap_aside", F2, (rel) => {
      setUchg(join(rel.dir, F2), true);
      setUchg(rel.dir, true);
    });
    try {
      expect(hasUchg(join(c.rel.dir, F2))).toBe(false); // cleared by the write that died
      expect(hasUchg(c.rel.dir)).toBe(false);
      const r = await apply([c.rel.id], { recover: true });
      expect(r.reply.recovered).toBe("rolled_back");
      expect(snapshot(c.rel.dir)).toEqual(c.before);
      expect(hasUchg(c.rel.dir)).toBe(true);
    } finally {
      clearUchgTree(c.rel.dir);
    }
  });

  test("finished: the last new file, placed but not settled, gets its original's mtime and flag", async () => {
    const c = await crashAt("swap_times", F2, (rel) => setUchg(join(rel.dir, F2), true));
    try {
      const f2 = join(c.rel.dir, F2);
      expect(fakeTags(f2)).toEqual(NEW[F2]!);
      expect(hasUchg(f2)).toBe(false);
      const r = await apply([c.rel.id], { recover: true });
      expect(r.reply.recovered).toBe("finished");
      expect(statSync(f2).mtimeMs).toBe(OLD_MTIME_S * 1000);
      expect(hasUchg(f2)).toBe(true);
      expect(hasUchg(join(c.rel.dir, F1))).toBe(false);
      expect(journal().slice(c.lines).map((x) => x.event)).toEqual(["retagged"]);
    } finally {
      clearUchgTree(c.rel.dir);
    }
  });
});
