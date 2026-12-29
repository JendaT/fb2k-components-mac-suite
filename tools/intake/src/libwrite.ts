// Library tag writes (tag plan step 9; "Where changes are applied": After
// placement and Recovery; "Journal and undo"). `tag-apply` on a release in
// the library (src/commands-tagapply.ts) writes its tags in two phases
// through a temp dir inside the release dir, so a failure or a crash leaves
// either the old files or the new ones in place, never a half-written file.
// Every write is journaled and can be undone (src/undo.ts).
//
// The temp dir is `<release dir>/.intake-tmp-<undo_id>/` (address.ts
// TAG_TEMP_RE; skipped when a library dir is listed): `new/` holds the
// written copies, `orig/` the originals renamed aside by the swap, and
// `readonly.json` lists the files and dirs that carried uchg (an SMB share's
// DOS read-only attribute, src/fflags.ts) before the write cleared it, so a
// recovery after a crash can set it back. It also names the album
// (`sidecar_id`): the undo store is per album (src/undo.ts), and a recovery
// that starts from the temp dir alone (tag-apply --release-dir on a dir
// found by its hashes) finds the write's record through it. It is written
// before the record, so a write that has a record always has it.
//
// Only the files that get at least one change (a value that differs from the
// file's current one) are copied, not every file of the release: copying
// every file would copy a whole album over SMB for one changed title.
//
// writeLibrary, under the album lock (the caller's), for a release with a
// sidecar id (its undo record's dir; else E_NOT_FOUND, nothing done):
// 1. Prepare: uchg is cleared on the release dir and on the dirs of the files
//    to change (one stat spawn, one chflags spawn); the temp dir and
//    readonly.json are made; each file is stat'ed and copied to new/; uchg is
//    cleared on the copies and u+w added (as execute does); tag_io writes
//    them, compare-and-set against expect (a field whose copy no longer has
//    the expected value is not written and comes back in `conflicts`); the
//    copies are read back, fsynced, and their audio_hash checked against the
//    file's key. Any failure: the temp dir is deleted and the dir flags set
//    back; nothing changed. E_TAG_WRITER, or E_VERIFY for a hash mismatch.
// 2. Write-ahead: the undo record, state "pending", with before/after from
//    tag_io's reads of the original and of the copy (undo.ts undoFiles).
// 3. Swap, per file: its size and mtime are checked against phase 1's stat
//    (an edit in between, e.g. by foobar2000, aborts the write for every
//    file: E_TAG_CONFLICT, E_UNDO_CONFLICT for an undo); uchg is cleared on
//    the original if it had it; the original is renamed into orig/, then
//    the copy into place; the new file gets the original's mode, then its
//    atime and mtime copied from the original in orig/ (copyTimes, below),
//    then its uchg.
// 4. Commit: the journal line (journalLine: `retagged`, or `retag_undone`
//    for an undo) is the commit point; then the record is set "done" (and
//    an undone record gets `undone_at`), the temp dir is deleted and the dir
//    flags set back.
// A failure in phases 2-4 before the journal line renames everything back
// (each new file to new/, each original into place, their uchg back), sets
// the record "rolled_back" (if it was written), deletes the temp dir and sets
// the dir flags back: nothing changed. A rename back that fails leaves the
// temp dir and the record "pending" for recovery, and the error says so. A
// failure after the journal line leaves the write in place (it is
// journaled); the error asks for `tag-apply --recover`, which finishes it.
// There is no in-place fallback: a rename the share refuses fails the write.
//
// Times (copyTimes): a written file keeps its original's mtime to the
// nanosecond. They are copied from the original file with `touch -c -r`
// (one spawn per file), never through utimes() in float seconds, which near
// 1.8e9 s loses the sub-microsecond part: foobar2000 keeps file times in
// 100 ns units, so a drift of 100 ns can read as a changed file. When touch
// cannot run or exits non-zero, the times are set with utimesSync from the
// original's stat (microsecond precision) and the write goes on; only a
// failing utimesSync fails it, as before. The times are set before the
// file's uchg: touch fails on a uchg file.
//
// recoverDir, under the album lock, for every interrupted write in a release
// dir: its temp dirs, and the album's "pending" records (owedRecovery; only
// the album's dir of the undo store is listed). Per write:
// - record "done" (the commit was deleting the temp dir): the temp dir is
//   deleted. `finished`.
// - record "pending" and every new file in place, or the journal line
//   written and the temp dir gone: the write is finished: each new file
//   gets its original's mode and times (from the file in orig/, copyTimes)
//   and its uchg, unless it already has uchg (its last step); the journal
//   line is appended unless it is there; the record is set "done" (an
//   undone record gets `undone_at`); the temp dir is deleted. `finished`.
//   "Every new file in place" is decided from names alone, never by reading
//   tags or comparing bytes: the swap only renames, so for each file of the
//   record orig/<path> exists, new/<path> does not and <release>/<path>
//   does. A pending record's temp dir is never deleted before the record
//   leaves "pending", and orig/ only after the journal line.
// - anything else (no record, "rolled_back", or "pending" with a file not
//   swapped yet): rolled back from orig/: every file there is renamed back
//   into place (a new file in its way first goes to new/), the files
//   readonly.json lists get uchg back, a pending record is set
//   "rolled_back", and the temp dir is deleted. `rolled_back`.
// The dirs involved get their uchg cleared for the work and set back
// afterwards, with the dirs readonly.json lists. A rename back that fails
// leaves everything as it is, with an E_VERIFY naming the files.
//
// `tags` and `tag-apply --dry-run` take no lock and never recover, so a temp
// dir alone cannot tell them a running write from an interrupted one.
// recoveryIssue reads the album lock without taking it: `write_in_progress`
// while a live `tag-apply` holds it, else `recovery_pending`.
//
// libWriteHooks are test seams: `at` runs before each step (and may throw to
// inject a failure there), `crash` makes a thrown failure skip every cleanup,
// as a process killed at that point would, `touch` replaces /usr/bin/touch
// (a missing or failing one tests copyTimes' fallback).

import { chmodSync, copyFileSync, lstatSync, mkdirSync, readdirSync, readFileSync, renameSync, statSync, utimesSync, writeFileSync, type Stats } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { recordById, recordByPath, tagTempIds, type Release } from "./address.ts";
import { fsyncFile, removeTemp, verifyTree } from "./commands-p3.ts";
import { clearImmutableTree, immutablePaths, setImmutable } from "./fflags.ts";
import { appendJournal, nextSeq, readJournal } from "./journal.ts";
import { liveLockHolder } from "./lock.ts";
import type { FileChange } from "./tagchoices.ts";
import { TagIoError, type TagField, type TagIoClient, type TagReadFile, type TagValues } from "./tagio.ts";
import { CLI_VERSION, type JournalRecord, type JsonError } from "./types.ts";
import {
  isUndoAlbum, listUndoRecords, newUndoId, readUndoRecord, tagChangeCount, undoFiles, writeUndoRecord, type UndoRecord, type UndoState,
} from "./undo.ts";
import { isoLocal } from "./util.ts";

/** The uchg list inside a temp dir. */
const READONLY_FILE = "readonly.json";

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
export const libWriteHooks: { at?: (step: LibWriteStep, path: string | null) => void; crash?: boolean; touch?: string } = {};

const TOUCH = "/usr/bin/touch";

/**
 * Give `target` the atime and mtime of `ref` to the nanosecond: `touch -c
 * -r` (one spawn; -c never creates `target`). When touch cannot be started
 * or exits non-zero, utimesSync sets them from `fallback` (`ref`'s stat:
 * float seconds, microsecond precision); a utimesSync error is thrown. True
 * when touch set them. See the header (Times).
 */
export function copyTimes(ref: string, target: string, fallback: { atimeMs: number; mtimeMs: number }): boolean {
  try {
    const r = Bun.spawnSync([libWriteHooks.touch ?? TOUCH, "-c", "-r", resolve(ref), resolve(target)], { stdout: "ignore", stderr: "ignore" });
    if (r.exitCode === 0) return true;
  } catch {
    // touch missing or not runnable: the fallback below
  }
  utimesSync(target, fallback.atimeMs / 1000, fallback.mtimeMs / 1000);
  return false;
}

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

const present = (p: string): boolean => {
  try {
    lstatSync(p);
    return true;
  } catch {
    return false;
  }
};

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

/** The regular files under `dir`, relative to it, sorted (symlinks skipped; none when it does not exist). */
function filesUnder(dir: string): string[] {
  const out: string[] = [];
  const visit = (d: string, rel: string) => {
    let names: string[];
    try {
      names = readdirSync(d);
    } catch {
      return;
    }
    for (const n of names.sort()) {
      const p = join(d, n);
      const r = rel ? `${rel}/${n}` : n;
      let st: Stats;
      try {
        st = lstatSync(p);
      } catch {
        continue;
      }
      if (st.isDirectory()) visit(p, r);
      else if (st.isFile()) out.push(r);
    }
  };
  visit(dir, "");
  return out;
}

interface ReadonlyInfo {
  /** Release-relative paths of the files that had uchg. */
  files: string[];
  /** Release-relative dirs that had uchg; "" is the release dir. */
  dirs: string[];
  /** The album the write's undo record belongs to (see the header); null when unknown. */
  sidecar_id: string | null;
}

function readReadonly(tmp: string): ReadonlyInfo {
  try {
    const doc = JSON.parse(readFileSync(join(tmp, READONLY_FILE), "utf8"));
    const strings = (x: unknown): string[] => (Array.isArray(x) ? x.filter((v): v is string => typeof v === "string") : []);
    return { files: strings(doc?.files), dirs: strings(doc?.dirs), sidecar_id: isUndoAlbum(doc?.sidecar_id) ? doc.sidecar_id : null };
  } catch {
    return { files: [], dirs: [], sidecar_id: null };
  }
}

/** The album a write's temp dir in `dir` names (readonly.json), or null. */
export function tempAlbum(dir: string, undoId: string): string | null {
  return readReadonly(tempDirOf(dir, undoId)).sidecar_id;
}

/** The dirs a write or a rollback of `paths` changes: the release dir and each file's own dir. */
function dirsOf(dir: string, paths: readonly string[]): string[] {
  return [...new Set([dir, ...paths.map((p) => dirname(join(dir, p)))])];
}

/** The journal line of a write's record (see the header); `prev` the release's latest record, for audio_hashes. */
function journalLine(record: UndoRecord, prev: JournalRecord, dir: string, journalPath: string): JournalRecord {
  const undo = record.undoes !== undefined;
  return {
    seq: nextSeq(journalPath), ts: isoLocal(), event: undo ? "retag_undone" : "retagged", sidecar_id: record.sidecar_id,
    audio_hashes: prev.audio_hashes, target_path: dir, cli_version: CLI_VERSION,
    undo_id: undo ? record.undoes : record.undo_id, ...(undo ? { redo_id: record.undo_id } : {}), tag_changes: tagChangeCount(record),
  };
}

/** Whether the journal has the line of `undoId`'s write (`retagged` by undo_id, `retag_undone` by redo_id). */
function journaled(journalPath: string, undoId: string): boolean {
  return readJournal(journalPath).some(
    (r) => (r.event === "retagged" && r.undo_id === undoId) || (r.event === "retag_undone" && r.redo_id === undoId),
  );
}

/** Set `undone_at` on the record `undoId` of album `sidecarId` (the undo's commit). */
function markUndone(journalPath: string, sidecarId: string, undoId: string): void {
  const rec = readUndoRecord(journalPath, sidecarId, undoId);
  if (rec) writeUndoRecord(journalPath, { ...rec, undone_at: isoLocal() });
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
  /** For an undo: the record it undoes (journal `retag_undone`, its `undone_at`). */
  undoes: UndoRecord | null;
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
  const album = w.release.id;
  if (!isUndoAlbum(album)) {
    const msg = "the release has no sidecar id (its journal record names none): a tag write needs one for its undo record";
    return { ok: false, error: { code: "E_NOT_FOUND", msg, path: dir } };
  }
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
    const info: ReadonlyInfo = { files: [...flaggedFiles], dirs: flaggedDirs.map((d) => relative(dir, d)), sidecar_id: album };
    writeFileSync(join(tmp, READONLY_FILE), JSON.stringify(info) + "\n");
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
    const bad = await verifyTree(newDir, files.map((f) => ({ from: join(dir, f.path), to: f.path, hash: f.audio_hash })));
    if (bad) throw new WriteFailure("E_VERIFY", `verify failed: ${bad}`);

    // -- 2. write-ahead --
    phase = "write_ahead";
    hook("write_ahead", null);
    record = {
      undo_id: undoId, sidecar_id: album, release_dir: dir, state: "pending", ts: isoLocal(), cli_version: CLI_VERSION,
      ...(w.undoes ? { undoes: w.undoes.undo_id } : {}), files,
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
        throw new WriteFailure(w.undoes ? "E_UNDO_CONFLICT" : "E_TAG_CONFLICT", `${p} changed while its tags were written (size or mtime; edited elsewhere?)`);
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
      copyTimes(join(origDir, p), live, st);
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
    if (w.undoes) markUndone(w.journalPath, album, w.undoes.undo_id);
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
          msg: `the tags were written and journaled (undo ${undoId}), but finishing failed (${why}); run tag-apply --recover to finish`,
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
          msg: `${why}; renaming back failed for ${stuck.map((p) => `"${p}"`).join(", ")}: the release is owed recovery, run tag-apply --recover`,
          path: dir,
        },
      };
    }
    let left = "";
    try {
      if (record) writeUndoRecord(w.journalPath, { ...record, state: "rolled_back" });
      removeTemp(tmp);
    } catch (e2) {
      // The record stays pending or the temp dir stays: the next tag-apply recovers it (rolled back: no file is swapped).
      left = ` (cleaning up failed: ${errText(e2)}; the next tag-apply finishes the rollback)`;
    }
    restoreDirs();
    return { ok: false, error: { code, msg: `${why}; nothing was changed${left}`, path: dir } };
  }
}

// ---- recovery ----------------------------------------------------------------------

/** The undo ids of every interrupted write in `dir`: its temp dirs and the album's pending records (`records`: undo.ts listUndoRecords). */
export function owedRecovery(dir: string, records: readonly UndoRecord[]): string[] {
  const ids = new Set(tagTempIds(dir));
  for (const r of records) if (r.state === "pending") ids.add(r.undo_id);
  return [...ids].sort();
}

export interface RecoveryResult {
  /** `rolled_back` when any write was rolled back, `finished` when every one was finished, null when none was owed. */
  recovered: "finished" | "rolled_back" | null;
  error: JsonError | null;
}

/**
 * Recover every interrupted write in `dir` (see the header): the album
 * `sidecarId`'s pending records (its dir of the undo store only; none for
 * null), and each temp dir, whose record is looked up in the album its
 * readonly.json names, else in `sidecarId`'s.
 */
export function recoverDir(dir: string, sidecarId: string | null, journalPath: string): RecoveryResult {
  let recovered: RecoveryResult["recovered"] = null;
  for (const id of owedRecovery(dir, listUndoRecords(journalPath, sidecarId))) {
    const r = recoverOne(dir, id, journalPath, tempAlbum(dir, id) ?? sidecarId);
    if ("error" in r) return { recovered, error: r.error };
    if (recovered !== "rolled_back") recovered = r.outcome;
  }
  return { recovered, error: null };
}

function recoverOne(dir: string, id: string, journalPath: string, album: string | null): { outcome: "finished" | "rolled_back" } | { error: JsonError } {
  const tmp = tempDirOf(dir, id);
  const origDir = join(tmp, "orig");
  const newDir = join(tmp, "new");
  const hasTmp = isDir(tmp);
  const rec = readUndoRecord(journalPath, album, id);
  const info = readReadonly(tmp);
  const named = [...new Set([...(rec?.files.map((f) => f.path) ?? []), ...filesUnder(origDir)])];
  const flaggedDirs = immutablePaths(dirsOf(dir, named).filter(isDir));
  setImmutable(flaggedDirs, false);
  try {
    const state: UndoState | null = rec?.state ?? null;
    if (state === "done") {
      if (hasTmp) removeTemp(tmp);
      return { outcome: "finished" };
    }
    if (rec && state === "pending") {
      const inPlace = hasTmp && rec.files.every((f) => present(join(origDir, f.path)) && !present(join(newDir, f.path)) && present(join(dir, f.path)));
      const isJournaled = journaled(journalPath, id);
      if (inPlace || (isJournaled && !hasTmp)) {
        if (inPlace) for (const f of rec.files) settleNewFile(dir, origDir, f.path, info.files.includes(f.path));
        if (!isJournaled) {
          const records = readJournal(journalPath);
          const prev = recordById(records, rec.sidecar_id) ?? recordByPath(records, rec.release_dir) ?? recordByPath(records, dir);
          if (!prev) return { error: { code: "E_NOT_FOUND", msg: `cannot finish tag write ${id}: no journal record of the release`, path: dir } };
          appendJournal(journalPath, journalLine(rec, prev, dir, journalPath));
        }
        writeUndoRecord(journalPath, { ...rec, state: "done" });
        if (rec.undoes) markUndone(journalPath, rec.sidecar_id, rec.undoes);
        if (hasTmp) removeTemp(tmp);
        return { outcome: "finished" };
      }
    }
    const stuck = rollBackFromOrig(dir, tmp, info.files);
    if (stuck.length > 0) {
      return {
        error: {
          code: "E_VERIFY",
          msg: `cannot roll back tag write ${id}: renaming back failed for ${stuck.map((p) => `"${p}"`).join(", ")} (the originals are in ${origDir})`,
          path: dir,
        },
      };
    }
    if (rec && state === "pending") writeUndoRecord(journalPath, { ...rec, state: "rolled_back" });
    if (hasTmp) removeTemp(tmp);
    return { outcome: "rolled_back" };
  } catch (e) {
    return { error: { code: "E_VERIFY", msg: `cannot recover tag write ${id}: ${errText(e)}`, path: dir } };
  } finally {
    const listed = info.dirs.map((r) => (r === "" ? dir : join(dir, r)));
    setImmutable([...new Set([...flaggedDirs, ...listed])].filter(isDir), true);
  }
}

/**
 * A finished write's new file at `path`: its original's mode and times
 * (from orig/), then uchg when the original had it. A file that already
 * has uchg got all of that before the crash (uchg is the last step).
 */
function settleNewFile(dir: string, origDir: string, path: string, flagged: boolean): void {
  const live = join(dir, path);
  if (immutablePaths([live]).length > 0) return;
  const orig = join(origDir, path);
  const o = statSync(orig);
  chmodSync(live, o.mode & 0o7777);
  copyTimes(orig, live, o);
  if (flagged) setImmutable([live], true);
}

/**
 * Rename every file in the temp dir's orig/ back into place (a file in its
 * way, a new copy, goes to new/ first), then give the files `flagged` lists
 * their uchg back. Returns the files that could not be renamed back.
 */
function rollBackFromOrig(dir: string, tmp: string, flagged: readonly string[]): string[] {
  const origDir = join(tmp, "orig");
  const newDir = join(tmp, "new");
  const stuck: string[] = [];
  for (const rel of filesUnder(origDir)) {
    const live = join(dir, rel);
    try {
      if (present(live)) {
        if (immutablePaths([live]).length > 0) setImmutable([live], false);
        mkdirSync(dirname(join(newDir, rel)), { recursive: true });
        renameSync(live, join(newDir, rel));
      }
      renameSync(join(origDir, rel), live);
    } catch {
      stuck.push(rel);
    }
  }
  setImmutable(flagged.filter((rel) => !stuck.includes(rel) && present(join(dir, rel))).map((rel) => join(dir, rel)), true);
  return stuck;
}

// ---- what `tags` shows ----------------------------------------------------------------

/**
 * The issue `tags` and a `tag-apply --dry-run` report for library release
 * dir `dir`, which they read without the album lock: null when no write is
 * owed recovery (owedRecovery, `records` the album's); `write_in_progress`
 * when one is and the album's lock has a live holder whose command is
 * `tag-apply` (lock.ts liveLockHolder: read, never taken; another machine's
 * lock counts as live), so the temp dir is a write still running;
 * `recovery_pending` otherwise (no lock, a stale one, or one held by
 * another command: the write was interrupted). The album's lock name is
 * `sidecarId` (the release's sidecar id, or its journal record's), and the
 * album each temp dir's readonly.json names (the lock its write took).
 */
export function recoveryIssue(
  dir: string,
  sidecarId: string | null,
  records: readonly UndoRecord[],
): "write_in_progress" | "recovery_pending" | null {
  const owed = owedRecovery(dir, records);
  if (owed.length === 0) return null;
  const names = new Set([sidecarId, ...owed.map((id) => tempAlbum(dir, id))].filter(isUndoAlbum));
  for (const name of names) if (liveLockHolder(name)?.command === "tag-apply") return "write_in_progress";
  return "recovery_pending";
}

export interface UndoSummary {
  undo_id: string;
  ts: string;
  tag_changes: number;
  state: UndoState;
}

/** The journal seq of each undo record's write (`placed`/`retagged` by undo_id, `retag_undone` by redo_id). */
export function journalSeqs(journal: readonly JournalRecord[]): Map<string, number> {
  const out = new Map<string, number>();
  for (const r of journal) {
    const id = r.event === "retag_undone" ? r.redo_id : r.event === "placed" || r.event === "retagged" ? r.undo_id : undefined;
    if (id) out.set(id, r.seq);
  }
  return out;
}

/**
 * A library release's undo records (`records`: its album's, undo.ts
 * listUndoRecords), newest first: by `ts` (seconds), then by the journal seq
 * of the write (`seqs`; a record never journaled, pending or rolled back,
 * counts as newest), then by id.
 */
export function undoSummaries(records: readonly UndoRecord[], seqs: ReadonlyMap<string, number> = new Map()): UndoSummary[] {
  const seq = (id: string) => seqs.get(id) ?? Number.MAX_SAFE_INTEGER;
  return records
    .map((r) => ({ undo_id: r.undo_id, ts: r.ts, tag_changes: tagChangeCount(r), state: r.state }))
    .sort((a, b) => (a.ts !== b.ts ? (a.ts < b.ts ? 1 : -1) : seq(b.undo_id) - seq(a.undo_id) || (a.undo_id < b.undo_id ? 1 : -1)));
}
