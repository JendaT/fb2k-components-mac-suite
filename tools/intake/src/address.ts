// Addressing for the tag commands (tag plan, "Addressing"): which release a
// call is about, the dir its files are in, and each file's path and
// audio_hash key. `intake tags` and `intake tag-apply` use it. Read-only:
// sidecars and the journal are read, never written, and no lock is taken
// here (tag-apply's prepareLibrary hook takes one, see AddressDeps).
//
// A call takes one of two forms, never both:
//
// 1. Sidecar refs (positional): sidecar ids or root dirs, resolved as every
//    command resolves them (commands-p2 rootsFromRefs).
//    - An id whose sidecar can't be found falls back to the journal: the
//      latest `placed`/`retagged`/`retag_undone` record (RECORD_EVENTS) with
//      that sidecar_id. Every album intake placed stays reachable by id.
//    - A root dir with no sidecar is E_NOT_FOUND, as for every command.
//    - Releases come back in ref order, the journal fallbacks after the
//      sidecar ones; a release named twice comes back once.
// 2. `--release-dir <abs>` (one per call), for a library folder. It never
//    looks at sidecars, so a folder can never select an income root.
//    - E_BAD_ARGS when the dir is relative, contains NUL, or is at or under
//      an income folder (real paths, NFC).
//    - The latest RECORD_EVENTS record whose target_path equals the dir
//      (both NFC). A library tag write journals the dir's current path, so
//      a dir found by hashes is found by path after its next write.
//    - Failing that, and only without --offline and only when the dir is
//      under a configured tier root: the dir's audio files are hashed
//      (audioHash; non-audio files, AppleDouble `._` files and a tag write's
//      `.intake-tmp-*` dir skipped) and the latest record whose
//      audio_hashes equal them (as a multiset) is taken. The files are then
//      the hashed ones, each at its current relative path.
//    - No match by path, for a dir outside every configured tier root:
//      E_NOT_FOUND (no hash lookup there, with or without --offline). Under
//      a tier root, the tier root is checked first (E_NO_TARGET when it
//      cannot be used) and the dir must be there (E_NOT_FOUND). Then, with
//      --offline: E_NOT_FOUND_OFFLINE (amendment 004, Q4): only the hash
//      lookup, which --offline skips, could still find it, so a consumer can
//      offer that lookup. No match by hashes either: E_NOT_FOUND. A library
//      release intake never placed has no record, so it is out of v1
//      (question 2, working default; noRecordError below is the one place
//      it is refused).
//
// Which files a release resolves to:
// - Before placement (a sidecar in any status but placing, placed and
//   gc_done): the root dir, and the sidecar's files[] without quality
//   shadows, with their recorded audio_hash keys.
// - After placement (a placed or gc_done sidecar, or a release found through
//   the journal): the record's target_path is the release dir, the files are
//   at their relative paths (execute keeps them). Keys come from the
//   sidecar's files[] when there is a sidecar, else from hashing the dir's
//   audio files (an id whose sidecar is gone, every --release-dir), which
//   --offline does not skip: it is not a lookup.
// - A sidecar in `placing` is E_BAD_STATUS: its files are neither settled in
//   the root dir nor in the library.
// - A library release whose tier root is missing or not mounted is
//   E_NO_TARGET (tierroot.ts targetTierProblem, as execute). A form that
//   needs the journal without journal.path configured gets execute's
//   E_NO_JOURNAL. A release dir or a file that is not there, and a release
//   without audio files (an iso stub's sidecar), are E_NOT_FOUND.
//
// Paths: `root_path` and `release_dir` are absolute; every file `path` is
// relative to `base_dir` (the root dir before placement, the release dir
// after), so a file has the same path before and after placement.
//
// An interrupted library tag write (src/libwrite.ts) can leave a file of the
// release renamed aside into the release dir's `.intake-tmp-<undo_id>/`
// until it is recovered. The E_NOT_FOUND for a missing file or an unknown
// dir then says so (recoveryHint).

import { existsSync, readdirSync, realpathSync, statSync } from "node:fs";
import { basename, dirname, isAbsolute, join, resolve } from "node:path";
import { audioHash, type HashResult } from "./audioHash.ts";
import { rootsFromRefs, type RootRef } from "./commands-p2.ts";
import { loadAssignConfig, loadIncome, loadP3Config } from "./config.ts";
import { readJournal } from "./journal.ts";
import { DISK_MOUNT_FS, targetTierProblem, tierOf, tierRootProblem, type MountFs } from "./tierroot.ts";
import type { IncomeFolder, JournalRecord, JsonError, Sidecar, Status, TierDef } from "./types.ts";
import { IO_CONCURRENCY, mapLimit, walkDirs } from "./util.ts";

/**
 * Journal events that place a release at a target_path: `retagged` and
 * `retag_undone` are library tag writes (tag plan step 9), journaled with the
 * release dir's path at the time.
 */
export const RECORD_EVENTS: ReadonlySet<string> = new Set(["placed", "retagged", "retag_undone"]);

/** Sidecar statuses whose release is in the library. */
const LIBRARY_STATUSES: ReadonlySet<Status> = new Set<Status>(["placed", "gc_done"]);

/** A tag write's temp dir inside a release dir (tag plan, "Where changes are applied"): never one of its files. */
export const TAG_TEMP_PREFIX = ".intake-tmp-";

/** A library tag write's temp dir name (src/libwrite.ts): the prefix and the write's undo_id. */
export const TAG_TEMP_RE = /^\.intake-tmp-(u_[0-9a-f]{12})$/;

export interface ReleaseFile {
  /** Relative to the release's base_dir. */
  path: string;
  audio_hash: string;
}

export interface Release {
  id: string | null;
  /** The sidecar's root dir; null when no sidecar was used. */
  root_path: string | null;
  /** The library dir; null before placement. */
  release_dir: string | null;
  status: Status | null;
  files_from: "income" | "library";
  /** The dir file paths are relative to: root_path before placement, release_dir after. */
  base_dir: string;
  /** Without quality shadows, in sidecar order (sorted by path when hashed). */
  files: ReleaseFile[];
  sidecar: Sidecar | null;
  sidecar_path: string | null;
  /** The journal record the release dir comes from; null before placement. */
  record: JournalRecord | null;
  found_by: "sidecar" | "journal_id" | "path" | "hashes";
}

export interface AddressOptions {
  /** `--release-dir`; null for sidecar refs. */
  releaseDir: string | null;
  /** `--offline`: no hash lookup. */
  offline: boolean;
}

export interface AddressDeps {
  /** Filesystem facts for the tier root check; default the real disk. */
  mountFs?: MountFs;
  /** Hashes one file; default audioHash. */
  hash?: (path: string) => Promise<HashResult>;
  /**
   * Called once a library release's dir is known to be readable (tier
   * mounted, dir there) and before its files are checked or hashed, with
   * the sidecar id when known. tag-apply takes the album lock there and
   * recovers an interrupted write, which may rename files back into place.
   * In the hash lookup it is called first with id null (before hashing) and
   * again with the record's sidecar_id once the record is found. false
   * drops the release; the hook has pushed the error.
   */
  prepareLibrary?: (dir: string, id: string | null, errors: JsonError[]) => Promise<boolean>;
}

const nfc = (s: string): string => s.normalize("NFC");

/**
 * The path's real path (NFC). For a path that does not exist (yet), the real
 * path of its nearest existing ancestor with the rest appended, so a missing
 * dir inside a symlinked or /private-mapped income folder still compares.
 */
function realOrResolved(p: string): string {
  let cur = resolve(p);
  const rest: string[] = [];
  for (;;) {
    try {
      return nfc(join(realpathSync.native(cur), ...rest));
    } catch {
      const parent = dirname(cur);
      if (parent === cur) return nfc(resolve(p));
      rest.unshift(basename(cur));
      cur = parent;
    }
  }
}

/** Why `--release-dir <dir>` is refused (E_BAD_ARGS), or null. */
export function releaseDirProblem(dir: string, income: readonly IncomeFolder[]): string | null {
  if (dir.includes("\u0000")) return "--release-dir contains a NUL byte";
  if (!isAbsolute(dir)) return `--release-dir must be an absolute path: ${dir}`;
  const real = realOrResolved(dir);
  for (const inc of income) {
    const root = realOrResolved(inc.path);
    if (real === root || real.startsWith(root + "/"))
      return `--release-dir is at or under income folder ${inc.name}: address an income release by its sidecar id or root dir`;
  }
  return null;
}

/** The last record in journal order matching `pred` among RECORD_EVENTS records. */
function latestRecord(records: readonly JournalRecord[], pred: (r: JournalRecord) => boolean): JournalRecord | null {
  let found: JournalRecord | null = null;
  for (const r of records) if (RECORD_EVENTS.has(r.event) && pred(r)) found = r;
  return found;
}

/** The latest RECORD_EVENTS record of sidecar `id`. */
export function recordById(records: readonly JournalRecord[], id: string): JournalRecord | null {
  return latestRecord(records, (r) => r.sidecar_id === id);
}

/** The latest RECORD_EVENTS record whose target_path is `dir` (both resolved, NFC). */
export function recordByPath(records: readonly JournalRecord[], dir: string): JournalRecord | null {
  const want = nfc(resolve(dir));
  return latestRecord(records, (r) => typeof r.target_path === "string" && nfc(resolve(r.target_path)) === want);
}

/** The latest RECORD_EVENTS record whose audio_hashes equal `hashes` as a multiset. */
export function recordByHashes(records: readonly JournalRecord[], hashes: readonly string[]): JournalRecord | null {
  const want = [...hashes].sort().join("\n");
  return latestRecord(records, (r) => Array.isArray(r.audio_hashes) && [...r.audio_hashes].sort().join("\n") === want);
}

/**
 * The audio files of a library dir, relative to it, sorted: walkDirs' audio
 * files (symlinks, AppleDouble `._` and junk skipped), outside any
 * `.intake-tmp-*` dir.
 */
export function libraryAudioFiles(dir: string): string[] {
  const out: string[] = [];
  for (const e of walkDirs(dir)) {
    const rel = e.path === dir ? "" : e.path.slice(dir.length + 1);
    if (rel.split("/").some((s) => s.startsWith(TAG_TEMP_PREFIX))) continue;
    for (const n of e.audioFiles) out.push(rel ? `${rel}/${n}` : n);
  }
  return out.sort();
}

const isDir = (p: string): boolean => {
  try {
    return statSync(p).isDirectory();
  } catch {
    return false;
  }
};

/** The undo ids of the library tag write temp dirs in `dir`, sorted (none when it cannot be listed). */
export function tagTempIds(dir: string): string[] {
  let names: string[];
  try {
    names = readdirSync(dir);
  } catch {
    return [];
  }
  const out: string[] = [];
  for (const n of names.sort()) {
    const m = n.match(TAG_TEMP_RE);
    if (m && isDir(join(dir, n))) out.push(m[1]!);
  }
  return out;
}

/** "; ..." naming an interrupted tag write in `dir`, or "" when there is none. */
function recoveryHint(dir: string): string {
  return tagTempIds(dir).length > 0 ? "; an interrupted tag write is owed recovery: run tag-apply --recover" : "";
}

/**
 * The E_NOT_FOUND for a library dir intake has no record of (question 2: out
 * of v1), or E_NOT_FOUND_OFFLINE when only the skipped hash lookup could
 * still find it.
 */
function noRecordError(dir: string, why: string, code: "E_NOT_FOUND" | "E_NOT_FOUND_OFFLINE" = "E_NOT_FOUND"): JsonError {
  return { code, msg: `no journal record for this release dir (${why})${recoveryHint(dir)}`, path: dir };
}

/**
 * Resolve the releases a tag command addresses (see the header). Errors go
 * to `errors`, one per failed ref; the releases found are returned.
 */
export async function resolveReleases(
  refs: readonly string[],
  opts: AddressOptions,
  errors: JsonError[],
  deps: AddressDeps = {},
): Promise<Release[]> {
  const mountFs = deps.mountFs ?? DISK_MOUNT_FS;
  const hash = deps.hash ?? ((p: string) => audioHash(p));
  const prepare = async (dir: string, id: string | null): Promise<boolean> => !deps.prepareLibrary || deps.prepareLibrary(dir, id, errors);
  let tiers: Record<string, TierDef> | null = null;
  const tierDefs = () => (tiers ??= loadAssignConfig().tiers);
  let journal: { path: string | null; records: JournalRecord[] } | null = null;
  /** The journal's records, or null after pushing E_NO_JOURNAL (path: the ref's dir). */
  const records = (path: string | null): JournalRecord[] | null => {
    if (!journal) {
      const p = loadP3Config().journal_path;
      journal = { path: p, records: p ? readJournal(p) : [] };
    }
    if (journal.path) return journal.records;
    errors.push({ code: "E_NO_JOURNAL", msg: "structure.yaml journal.path is not configured", path });
    return null;
  };

  /** A library dir's problem (pushed to errors), or false when it can be read. */
  const libraryProblem = (dir: string): boolean => {
    const tier = targetTierProblem(dir, tierDefs(), mountFs);
    if (tier) {
      errors.push({ code: "E_NO_TARGET", msg: `cannot read the release: ${tier}`, path: dir });
      return true;
    }
    if (!isDir(dir)) {
      errors.push({ code: "E_NOT_FOUND", msg: "release dir not found (moved? address it with --release-dir)", path: dir });
      return true;
    }
    return false;
  };

  /** Hash the dir's audio files; null after pushing the error. */
  const hashDir = async (dir: string): Promise<ReleaseFile[] | null> => {
    const rels = libraryAudioFiles(dir);
    if (rels.length === 0) {
      errors.push({ code: "E_NOT_FOUND", msg: "no audio files in the release dir", path: dir });
      return null;
    }
    const hashes = await mapLimit(rels, IO_CONCURRENCY, async (rel) => (await hash(join(dir, rel))).hash);
    return rels.map((path, i) => ({ path, audio_hash: hashes[i]! }));
  };

  /** Every file is there; else push E_NOT_FOUND naming the first missing one. */
  const filesPresent = (base: string, files: readonly ReleaseFile[]): boolean => {
    const missing = files.find((f) => !existsSync(join(base, f.path)));
    if (missing) {
      errors.push({ code: "E_NOT_FOUND", msg: `release file missing: ${missing.path}${recoveryHint(base)}`, path: join(base, missing.path) });
    }
    return !missing;
  };

  if (opts.releaseDir !== null) {
    if (refs.length > 0) {
      errors.push({ code: "E_BAD_ARGS", msg: "--release-dir takes no sidecar refs: use one form or the other", path: null });
      return [];
    }
    const release = await byReleaseDir(opts.releaseDir);
    return release ? [release] : [];
  }

  const out: Release[] = [];
  const seen = new Set<string>();
  const missingIds: string[] = [];
  for (const root of rootsFromRefs([...refs], errors, missingIds)) {
    if (seen.has(root.sidecarPath)) continue;
    seen.add(root.sidecarPath);
    const release = await bySidecar(root);
    if (release) out.push(release);
  }
  for (const id of [...new Set(missingIds)]) {
    const release = await byJournalId(id);
    if (!release) continue;
    const key = `journal:${release.record!.seq}`;
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(release);
  }
  return out;

  async function bySidecar(root: RootRef): Promise<Release | null> {
    const sc = root.sidecar;
    if (sc.status === "placing") {
      errors.push({
        code: "E_BAD_STATUS", msg: "cannot read a release in status placing (an execute is running or was interrupted)", path: root.dir,
      });
      return null;
    }
    const files = sc.files.filter((f) => !f.quality_shadow).map((f) => ({ path: f.path, audio_hash: f.audio_hash }));
    if (files.length === 0) {
      errors.push({ code: "E_NOT_FOUND", msg: "the release has no audio files", path: root.dir });
      return null;
    }
    const base: Omit<Release, "release_dir" | "files_from" | "base_dir" | "record"> = {
      id: sc.id, root_path: root.dir, status: sc.status, files, sidecar: sc, sidecar_path: root.sidecarPath, found_by: "sidecar",
    };
    if (!LIBRARY_STATUSES.has(sc.status)) {
      if (!filesPresent(root.dir, files)) return null;
      return { ...base, release_dir: null, files_from: "income", base_dir: root.dir, record: null };
    }
    const recs = records(root.dir);
    if (!recs) return null;
    const record = recordById(recs, sc.id);
    if (!record) {
      errors.push({ code: "E_NOT_FOUND", msg: `no placed record in the journal for ${sc.id}`, path: root.dir });
      return null;
    }
    const dir = resolve(record.target_path);
    if (libraryProblem(dir) || !(await prepare(dir, sc.id)) || !filesPresent(dir, files)) return null;
    return { ...base, release_dir: dir, files_from: "library", base_dir: dir, record };
  }

  async function byJournalId(id: string): Promise<Release | null> {
    const recs = records(null);
    if (!recs) return null;
    const record = recordById(recs, id);
    if (!record) {
      errors.push({ code: "E_NOT_FOUND", msg: `no sidecar or journal record with id ${id}`, path: null });
      return null;
    }
    const dir = resolve(record.target_path);
    if (libraryProblem(dir) || !(await prepare(dir, id))) return null;
    const files = await hashDir(dir);
    if (!files) return null;
    return {
      id, root_path: null, release_dir: dir, status: null, files_from: "library", base_dir: dir, files,
      sidecar: null, sidecar_path: null, record, found_by: "journal_id",
    };
  }

  async function byReleaseDir(arg: string): Promise<Release | null> {
    const problem = releaseDirProblem(arg, loadIncome());
    if (problem) {
      errors.push({ code: "E_BAD_ARGS", msg: problem, path: null });
      return null;
    }
    const dir = resolve(arg);
    const recs = records(dir);
    if (!recs) return null;
    const release = (record: JournalRecord, files: ReleaseFile[], found_by: "path" | "hashes"): Release => ({
      id: record.sidecar_id ?? null, root_path: null, release_dir: dir, status: null, files_from: "library", base_dir: dir,
      files, sidecar: null, sidecar_path: null, record, found_by,
    });
    const byPath = recordByPath(recs, dir);
    if (byPath) {
      if (libraryProblem(dir) || !(await prepare(dir, byPath.sidecar_id ?? null))) return null;
      const files = await hashDir(dir);
      return files ? release(byPath, files, "path") : null;
    }
    // The tier root before the offline branch: E_NOT_FOUND_OFFLINE only where the hash lookup would run.
    const tier = tierOf(dir, tierDefs());
    if (!tier) {
      errors.push(noRecordError(dir, "none by path; no hash lookup outside the configured tier roots"));
      return null;
    }
    const tierProblem = tierRootProblem(tier.name, tier.root, mountFs);
    if (tierProblem) {
      errors.push({ code: "E_NO_TARGET", msg: `cannot read the release: ${tierProblem}`, path: dir });
      return null;
    }
    if (!isDir(dir)) {
      errors.push({ code: "E_NOT_FOUND", msg: "release dir not found", path: dir });
      return null;
    }
    if (opts.offline) {
      errors.push(noRecordError(dir, "none by path; the hash lookup was skipped (--offline)", "E_NOT_FOUND_OFFLINE"));
      return null;
    }
    // An interrupted write may have a file renamed aside: recover before hashing.
    if (!(await prepare(dir, null))) return null;
    const files = await hashDir(dir);
    if (!files) return null;
    const byHashes = recordByHashes(recs, files.map((f) => f.audio_hash));
    if (!byHashes) {
      errors.push(noRecordError(dir, "none by path or by the audio hashes of its files"));
      return null;
    }
    if (!(await prepare(dir, byHashes.sidecar_id ?? null))) return null;
    return release(byHashes, files, "hashes");
  }
}
