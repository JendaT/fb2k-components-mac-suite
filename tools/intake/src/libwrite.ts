// Library tag writes (tag plan step 9; "Where changes are applied": After
// placement; "Journal and undo"). `tag-apply` on a release in the library
// (src/commands-tagapply.ts) writes its tags in two phases through a temp dir
// inside the release dir, so a failure leaves either the old files or the new
// ones in place, never a half-written file. Every write is journaled and
// gets an undo record (src/undo.ts).
//
// The temp dir is `<release dir>/.intake-tmp-<undo_id>/` (skipped when a
// library dir is listed: address.ts TAG_TEMP_PREFIX): `new/` holds the
// written copies, `orig/` the originals renamed aside by the swap.
//
// Only the files that get at least one change (a value that differs from the
// file's current one) are copied, not every file of the release: copying
// every file would copy a whole album over SMB for one changed title.
//
// writeLibrary, under the album lock (the caller's):
// 1. Prepare: uchg (an SMB share's DOS read-only attribute, src/fflags.ts)
//    is cleared on the release dir and on the dirs of the files to change
//    (one stat spawn, one chflags spawn); the temp dir is made; each file is
//    stat'ed and copied to new/; uchg is cleared on the copies and u+w added
//    (as execute does); tag_io writes them, compare-and-set against expect
//    (a field whose copy no longer has the expected value is not written and
//    comes back in `conflicts`); the copies are read back, fsynced, and their
//    audio_hash checked against the file's key. Any failure: the temp dir is
//    deleted and the dir flags set back; nothing changed. E_TAG_WRITER, or
//    E_VERIFY for a hash mismatch.
// 2. Write-ahead: the undo record, state "pending", with before/after from
//    tag_io's reads of the original and of the copy (undo.ts undoFiles).
// 3. Swap, per file: its size and mtime are checked against phase 1's stat
//    (an edit in between, e.g. by foobar2000, aborts the write for every
//    file: E_TAG_CONFLICT); uchg is cleared on the original if it had it;
//    the original is renamed into orig/, then the copy into place; the new
//    file gets the original's mode, atime and mtime, then its uchg.
// 4. Commit: the journal line `retagged` (journalLine) is the commit point;
//    then the record is set "done", the temp dir is deleted and the dir
//    flags set back.
// A failure in phases 2-4 before the journal line renames everything back
// (each new file to new/, each original into place, their uchg back), sets
// the record "rolled_back" (if it was written), deletes the temp dir and sets
// the dir flags back: nothing changed. A rename back that fails leaves the
// temp dir and the record "pending", and the error says so. A failure after
// the journal line leaves the write in place (it is journaled), and the
// error says so. Recovering an interrupted write is the next step of the
// plan (`tag-apply --recover`). There is no in-place fallback: a rename the
// share refuses fails the write.
//
// libWriteHooks are test seams: `at` runs before each step (and may throw to
// inject a failure there), `crash` makes a thrown failure skip every cleanup,
// as a process killed at that point would.

import { chmodSync, copyFileSync, lstatSync, mkdirSync, renameSync, statSync, utimesSync, type Stats } from "node:fs";
import { dirname, join } from "node:path";
import type { Release } from "./address.ts";
import { fsyncFile, removeTemp, verifyTree } from "./commands-p3.ts";
import { clearImmutableTree, immutablePaths, setImmutable } from "./fflags.ts";
import { appendJournal, nextSeq } from "./journal.ts";
import type { FileChange } from "./tagchoices.ts";
import { TagIoError, type TagField, type TagIoClient, type TagReadFile, type TagValues } from "./tagio.ts";
import { CLI_VERSION, type JournalRecord, type JsonError } from "./types.ts";
import { newUndoId, tagChangeCount, undoFiles, writeUndoRecord, type UndoRecord } from "./undo.ts";
import { isoLocal } from "./util.ts";

export type LibWriteStep =
  | "copy"
  | "write"
  | "verify"
  | "write_ahead"
  | "swap_check"
  | "swap_clear"
  | "swap_aside"
  | "swap_place"
  | "swap_times"
  | "commit_journal"
  | "commit_record"
  | "commit_cleanup";

/** Test seams (see the header). */
export const libWriteHooks: { at?: (step: LibWriteStep, path: string | null) => void; crash?: boolean } = {};

/** A write's temp dir in `releaseDir`. */
export const tempDirOf = (releaseDir: string, undoId: string): string => join(releaseDir, `.intake-tmp-${undoId}`);

class WriteFailure extends Error {
  constructor(
    readonly code: string,
    message: string,
  ) {
    super(message);
  }
}

const isDir = (p: string): boolean => {
  try {
    return lstatSync(p).isDirectory();
  } catch {
    return false;
  }
};

const errText = (e: unknown): string => {
  const code = (e as NodeJS.ErrnoException)?.code;
  const msg = e instanceof Error ? e.message : String(e);
  return code && !msg.startsWith(code) ? `${code}: ${msg}` : msg;
};

/** The dirs a write of `paths` changes: the release dir and each file's own dir. */
function dirsOf(dir: string, paths: readonly string[]): string[] {
  return [...new Set([dir, ...paths.map((p) => dirname(join(dir, p)))])];
}

/** The journal line of a write's record; `prev` the release's latest record, for audio_hashes. */
function journalLine(record: UndoRecord, prev: JournalRecord, dir: string, journalPath: string): JournalRecord {
  return {
    seq: nextSeq(journalPath), ts: isoLocal(), event: "retagged", sidecar_id: record.sidecar_id ?? prev.sidecar_id,
    audio_hashes: prev.audio_hashes, target_path: dir, cli_version: CLI_VERSION, undo_id: record.undo_id, tag_changes: tagChangeCount(record),
  };
}

// ---- the write ---------------------------------------------------------------------

export interface LibraryWrite {
  /** A library release (release_dir and record set). */
  release: Release;
  journalPath: string;
  /** Per-file changes, each with the value the file must still have (expect). */
  changes: readonly FileChange[];
  /** tag_io's read of the release's files, the one the changes were checked against. */
  before: ReadonlyMap<string, TagReadFile>;
  tagIo: TagIoClient;
}

export type LibraryWriteResult =
  | { ok: true; undo_id: string | null; conflicts: { path: string; field: TagField }[] }
  | { ok: false; error: JsonError };

/**
 * Write `w.changes` to the release's library files in two phases (see the
 * header). `undo_id` is null when no file's value changes (every change a
 * no-op or a conflict): then nothing was copied or journaled.
 */
export async function writeLibrary(w: LibraryWrite): Promise<LibraryWriteResult> {
  const dir = w.release.release_dir!;
  const keyOf = new Map(w.release.files.map((f) => [f.path, f.audio_hash]));
  const currentOf = (c: FileChange) => w.before.get(c.path)?.fields?.[c.field]?.values ?? [];
  const changes = w.changes.filter((c) => JSON.stringify(currentOf(c)) !== JSON.stringify(c.value));
  const paths = [...new Set(changes.map((c) => c.path))];
  if (paths.length === 0) return { ok: true, undo_id: null, conflicts: [] };

  const undoId = newUndoId();
  const tmp = tempDirOf(dir, undoId);
  const newDir = join(tmp, "new");
  const origDir = join(tmp, "orig");
  const dirs = dirsOf(dir, paths);
  const flagged = new Set(immutablePaths([...paths.map((p) => join(dir, p)), ...dirs]));
  const flaggedFiles = new Set(paths.filter((p) => flagged.has(join(dir, p))));
  const flaggedDirs = dirs.filter((d) => flagged.has(d));
  const restoreDirs = () => setImmutable(flaggedDirs.filter(isDir), true);
  const hook = (step: LibWriteStep, path: string | null) => libWriteHooks.at?.(step, path);

  type Phase = "prepare" | "write_ahead" | "swap" | "commit" | "committed";
  let phase: Phase = "prepare";
  const stats = new Map<string, Stats>();
  /** Swap progress, in order: the original renamed aside, then the copy placed (and its uchg set). */
  const swapped: { path: string; placed: boolean; flagSet: boolean }[] = [];
  /** Originals whose uchg this write cleared. */
  const cleared = new Set<string>();
  let record: UndoRecord | null = null;
  const conflicts: { path: string; field: TagField }[] = [];

  // A clear that fails shows as the mkdir's or a rename's EPERM below.
  setImmutable(flaggedDirs, false);
  try {
    // -- 1. prepare --
    mkdirSync(newDir, { recursive: true });
    for (const p of paths) {
      hook("copy", p);
      stats.set(p, statSync(join(dir, p)));
      mkdirSync(dirname(join(newDir, p)), { recursive: true });
      copyFileSync(join(dir, p), join(newDir, p));
    }
    // A clone keeps the original's uchg, and a 0444 copy cannot be tagged.
    clearImmutableTree(newDir);
    for (const p of paths) chmodSync(join(newDir, p), (statSync(join(newDir, p)).mode & 0o7777) | 0o200);
    hook("write", null);
    const job = new Map<string, { path: string; set: TagValues; expect: TagValues }>();
    for (const c of changes) {
      const f = job.get(c.path) ?? { path: c.path, set: {}, expect: {} };
      f.set[c.field] = c.value;
      f.expect[c.field] = c.expect;
      job.set(c.path, f);
    }
    const reply = await w.tagIo.write({ base_dir: newDir, files: [...job.values()] });
    const byPath = new Map(reply.files.map((f) => [f.path, f]));
    for (const p of paths) {
      const f = byPath.get(p);
      if (!f) throw new WriteFailure("E_TAG_WRITER", `tag write failed: ${p} (not in the helper's reply)`);
      if (f.error) throw new WriteFailure("E_TAG_WRITER", `tag write failed: ${p} (${f.error}${f.detail ? `: ${f.detail}` : ""})`);
      for (const field of Object.keys(f.conflict) as TagField[]) conflicts.push({ path: p, field });
    }
    const written = changes.filter((c) => !conflicts.some((x) => x.path === c.path && x.field === c.field));
    const after = new Map((await w.tagIo.read(newDir, paths)).files.map((f) => [f.path, f]));
    const files = undoFiles(written, w.before, after, keyOf);
    if (files.length === 0) {
      removeTemp(tmp);
      restoreDirs();
      return { ok: true, undo_id: null, conflicts };
    }
    for (const f of files) fsyncFile(join(newDir, f.path));
    hook("verify", null);
    const bad = await verifyTree(newDir, files.map((f) => ({ to: f.path, hash: f.audio_hash })));
    if (bad) throw new WriteFailure("E_VERIFY", `verify failed: ${bad}`);

    // -- 2. write-ahead --
    phase = "write_ahead";
    hook("write_ahead", null);
    record = {
      undo_id: undoId, sidecar_id: w.release.id, release_dir: dir, state: "pending", ts: isoLocal(), cli_version: CLI_VERSION, files,
    };
    writeUndoRecord(w.journalPath, record);

    // -- 3. swap --
    phase = "swap";
    for (const f of files) {
      const p = f.path;
      const live = join(dir, p);
      const st = stats.get(p)!;
      hook("swap_check", p);
      const now = statSync(live);
      if (now.size !== st.size || now.mtimeMs !== st.mtimeMs)
        throw new WriteFailure("E_TAG_CONFLICT", `${p} changed while its tags were written (size or mtime; edited elsewhere?)`);
      hook("swap_clear", p);
      if (flaggedFiles.has(p)) {
        cleared.add(p);
        if (!setImmutable([live], false)) throw new Error(`cannot clear the read-only flag (uchg) of ${p}`);
      }
      hook("swap_aside", p);
      mkdirSync(dirname(join(origDir, p)), { recursive: true });
      renameSync(live, join(origDir, p));
      const step = { path: p, placed: false, flagSet: false };
      swapped.push(step);
      hook("swap_place", p);
      renameSync(join(newDir, p), live);
      step.placed = true;
      hook("swap_times", p);
      chmodSync(live, st.mode & 0o7777);
      utimesSync(live, st.atimeMs / 1000, st.mtimeMs / 1000);
      if (flaggedFiles.has(p)) {
        if (!setImmutable([live], true)) throw new Error(`cannot set the read-only flag (uchg) of ${p} back`);
        step.flagSet = true;
      }
    }

    // -- 4. commit --
    phase = "commit";
    hook("commit_journal", null);
    appendJournal(w.journalPath, journalLine(record, w.release.record!, dir, w.journalPath));
    phase = "committed";
    hook("commit_record", null);
    writeUndoRecord(w.journalPath, { ...record, state: "done" });
    hook("commit_cleanup", null);
    removeTemp(tmp);
    restoreDirs();
    return { ok: true, undo_id: undoId, conflicts };
  } catch (e) {
    if (libWriteHooks.crash) throw e;
    const why = e instanceof WriteFailure ? e.message : e instanceof TagIoError ? `the tag I/O helper failed: ${e.message}` : errText(e);
    if (phase === "committed") {
      restoreDirs();
      return {
        ok: false,
        error: {
          code: "E_VERIFY",
          msg: `the tags were written and journaled (undo ${undoId}), but finishing failed (${why}); the temp dir ${tmp} is owed recovery`,
          path: dir,
        },
      };
    }
    const code = e instanceof WriteFailure ? e.code : e instanceof TagIoError || phase === "prepare" ? "E_TAG_WRITER" : "E_VERIFY";
    // Rename back, last first.
    const stuck: string[] = [];
    for (const s of [...swapped].reverse()) {
      const live = join(dir, s.path);
      try {
        if (s.placed) {
          if (s.flagSet) setImmutable([live], false);
          renameSync(live, join(newDir, s.path));
        }
        renameSync(join(origDir, s.path), live);
      } catch {
        stuck.push(s.path);
      }
    }
    setImmutable([...cleared].filter((p) => !stuck.includes(p)).map((p) => join(dir, p)), true);
    if (stuck.length > 0) {
      restoreDirs();
      return {
        ok: false,
        error: {
          code,
          msg: `${why}; renaming back failed for ${stuck.map((p) => `"${p}"`).join(", ")}: the release is owed recovery (the originals are in ${origDir})`,
          path: dir,
        },
      };
    }
    let left = "";
    try {
      if (record) writeUndoRecord(w.journalPath, { ...record, state: "rolled_back" });
      removeTemp(tmp);
    } catch (e2) {
      // The record stays pending or the temp dir stays; no file is swapped.
      left = ` (cleaning up failed: ${errText(e2)}; the temp dir ${tmp} is left)`;
    }
    restoreDirs();
    return { ok: false, error: { code, msg: `${why}; nothing was changed${left}`, path: dir } };
  }
}
