import {
  chmodSync, closeSync, fsyncSync, lstatSync, openSync, readdirSync, readFileSync, renameSync, rmSync, writeFileSync,
} from "node:fs";
import { dirname, join } from "node:path";
import { acquireLock, LockBusyError, lockNameForDir } from "./lock.ts";
import type { FilesChange } from "./resolver.ts";
import { tagsSummary, type TagsSummary } from "./tagchoices.ts";
import {
  DEFAULT_SUMMARY_CONTEXT, placementBlocker, qualitySummary, reviewSignals, type PlacementBlocker, type SummaryContext,
} from "./summary.ts";
import {
  CLI_VERSION, NO_REBUILD_STATUSES, type Identification, type Proposal, type ResolvedRoot, type Sidecar, type Status,
  type StructureSlot, type Tier,
} from "./types.ts";
import { fileSetChange, isoLocal, isSafeRelPath, isSidecarName, sameList, SIDECAR_TEMP_PREFIX } from "./util.ts";

export function readSidecar(path: string): Sidecar | null {
  try {
    const doc = JSON.parse(readFileSync(path, "utf8"));
    if (typeof doc !== "object" || doc === null || doc.schema !== 1) return null;
    // Income is untrusted: a hand-crafted sidecar must not be able to steer
    // execute/gc at a path outside its own release root. Reject any file entry
    // whose relative path escapes (absolute or contains a `..` segment).
    if (Array.isArray(doc.files)) {
      for (const f of doc.files) {
        if (typeof f?.path !== "string" || !isSafeRelPath(f.path)) return null;
      }
    }
    return doc as Sidecar;
  } catch {
    return null;
  }
}

export function serializeSidecar(s: Sidecar): string {
  return JSON.stringify(s, null, 2) + "\n";
}

/** What a folder or file that must not be changed answers; the in-place write may still work. */
const NOT_WRITABLE = new Set(["EACCES", "EPERM", "EROFS"]);

/**
 * Write `sidecar` to `path` through a temp file in the same folder and a
 * rename, so a kill or a full disk leaves the old sidecar or the new one,
 * never part of it. The temp name is one that no walk takes for an artifact
 * or a sidecar (isJunkFile). An existing file keeps its mode. A folder that
 * takes no new file (read-only, uchg: gc's tombstone) and a symlinked
 * sidecar are written in place.
 */
export function writeSidecarFile(path: string, sidecar: Sidecar): void {
  const text = serializeSidecar(sidecar);
  let mode: number | null = null;
  try {
    const st = lstatSync(path);
    if (st.isSymbolicLink()) return writeFileSync(path, text);
    mode = st.mode & 0o7777;
  } catch {
    // a new sidecar: the default mode
  }
  const tmp = join(dirname(path), `${SIDECAR_TEMP_PREFIX}${process.pid}-${Math.random().toString(16).slice(2)}.json`);
  try {
    const fd = openSync(tmp, "wx");
    try {
      writeFileSync(fd, text);
      fsyncSync(fd);
    } finally {
      closeSync(fd); // a share may report a failed write only here
    }
    if (mode !== null) chmodSync(tmp, mode);
    renameSync(tmp, path);
  } catch (e) {
    try {
      rmSync(tmp, { force: true });
    } catch {
      // the write's own error matters more
    }
    if (!NOT_WRITABLE.has((e as NodeJS.ErrnoException).code ?? "")) throw e;
    writeFileSync(path, text);
  }
}

/**
 * Write a resolved root's sidecar. If one already exists (--force re-resolve),
 * its id and history are preserved and a re-resolved event is appended.
 */
export function writeRoot(root: ResolvedRoot): { path: string; updated: boolean; id: string } {
  let target = join(root.dir, root.sidecarName);
  let sidecar = root.sidecar;
  const existing = readSidecar(target);
  if (existing) {
    const ts = sidecar.resolved_at;
    sidecar = {
      ...sidecar,
      id: existing.id,
      history: [...existing.history, { ts, event: "re-resolved", by: sidecar.history[0]!.by }],
    };
    if (root.sidecarName !== ".intake.json") {
      // Virtual sidecar names embed the id; keep the existing file name.
      target = join(root.dir, `.intake.${existing.id}.json`);
    }
  }
  writeSidecarFile(target, sidecar);
  return { path: target, updated: existing !== null, id: sidecar.id };
}

export type LockedWriteOutcome =
  | { written: { path: string; updated: boolean; id: string } }
  /** Another run wrote a sidecar here after this one resolved the dir: left as it is. */
  | { kept: true }
  /** --force only: the sidecar is now in a status that forbids a rebuild (doc 03). */
  | { blocked: Status }
  | { locked: LockBusyError };

/**
 * writeRoot under the root's per-album lock (src/lock.ts), for scan and
 * resolve; `command` is recorded in the lock. The resolver decided from an
 * earlier look at the dir, so the decision is checked again under the lock:
 *
 * - The sidecar exists: its id's lock is taken and it is re-read. Without
 *   --force it is kept (another run wrote it since), unless `root.grown`
 *   (scan's rebuild of a grown `new` root) and it is still one (stillGrown).
 *   With --force a status that forbids a rebuild is refused (`blocked`),
 *   else it is rebuilt.
 * - No sidecar yet: the root has no id to lock by, so the lock is named
 *   after the dir's NFC real path (lockNameForDir), and two concurrent scans
 *   cannot both create one. Under it, without --force, a sidecar now in the
 *   dir that this run did not write (`ours`: the paths it wrote, e.g. a
 *   sibling virtual root's) means another run resolved it: kept. A sidecar
 *   now at this root's own path is handled as above.
 */
export function writeRootLocked(
  root: ResolvedRoot,
  command: string,
  force: boolean,
  ours: ReadonlySet<string> = new Set(),
): LockedWriteOutcome {
  const target = join(root.dir, root.sidecarName);
  const underIdLock = (id: string): LockedWriteOutcome => {
    const lock = acquireLock(id, { command });
    try {
      const fresh = readSidecar(target);
      if (fresh && !force) return root.grown && stillGrown(fresh, root.sidecar) ? { written: writeRoot(root) } : { kept: true };
      if (fresh && NO_REBUILD_STATUSES.has(fresh.status)) return { blocked: fresh.status };
      return { written: writeRoot(root) };
    } finally {
      lock.release();
    }
  };
  try {
    const peek = readSidecar(target);
    if (peek) return force || root.grown ? underIdLock(peek.id) : { kept: true };
    const lock = acquireLock(lockNameForDir(root.dir), { command });
    try {
      if (!force && foreignSidecar(root.dir, ours)) return { kept: true };
      const now = readSidecar(target);
      if (now) return underIdLock(now.id);
      return { written: writeRoot(root) };
    } finally {
      lock.release();
    }
  } catch (e) {
    if (e instanceof LockBusyError) return { locked: e };
    throw e;
  }
}

const audioPaths = (s: Sidecar): string[] => s.files.map((f) => f.path).sort();

/**
 * The scan rebuild of a grown `new` root (doc 03 v1.3), re-checked under the
 * lock against the sidecar as it is now: still a whole-dir `new` root with no
 * identification and no proposal, whose audio paths still differ from the
 * rebuilt ones. Otherwise another run got there first: the sidecar is kept.
 */
function stillGrown(fresh: Sidecar, rebuilt: Sidecar): boolean {
  if (fresh.virtual || fresh.status !== "new" || fresh.identification || fresh.proposal) return false;
  const a = audioPaths(fresh);
  const b = audioPaths(rebuilt);
  return a.length !== b.length || a.some((p, i) => p !== b[i]);
}

/**
 * Record, under the root's lock, that a kept `new` whole-dir root's audio
 * files changed since its sidecar (doc 03 v1.3 "A new root that grew"): set
 * `needs_review` and `files_changed: {at, added, removed}`, and append a
 * `files_changed` history event. The change is computed again from the
 * sidecar as it is now and `change.current` (the root's audio paths found by
 * the scan). When it is unchanged, nothing is written; when the files match
 * the sidecar again, the record is removed (`needs_review` stays: sticky).
 * A sidecar that is gone, belongs to another root or is no longer `new` is
 * left alone. Returns whether the sidecar was written, or the busy lock.
 */
export function recordFilesChanged(
  change: FilesChange,
  command: string,
  now: () => Date = () => new Date(),
): { written: boolean } | { locked: LockBusyError } {
  let lock;
  try {
    lock = acquireLock(change.id, { command });
  } catch (e) {
    if (e instanceof LockBusyError) return { locked: e };
    throw e;
  }
  try {
    const sc = readSidecar(change.sidecar_path);
    if (!sc || sc.id !== change.id || sc.virtual || sc.status !== "new") return { written: false };
    const { added, removed } = fileSetChange(sc.files.map((f) => f.path), change.current);
    const rec = sc.files_changed;
    if (added.length === 0 && removed.length === 0) {
      if (!rec) return { written: false };
      delete sc.files_changed;
    } else {
      const same = rec && sameList(rec.added, added) && sameList(rec.removed, removed);
      if (same && sc.cluster.needs_review) return { written: false };
      const ts = isoLocal(now());
      sc.cluster.needs_review = true;
      if (!same) {
        sc.files_changed = { at: ts, added, removed };
        sc.history.push({ ts, event: "files_changed", by: `intake@${CLI_VERSION}` });
      }
    }
    writeSidecarFile(change.sidecar_path, sc);
    return { written: true };
  } finally {
    lock.release();
  }
}

/** Whether `dir` holds a sidecar whose path is not in `ours`. */
function foreignSidecar(dir: string, ours: ReadonlySet<string>): boolean {
  try {
    return readdirSync(dir).some((n) => isSidecarName(n) && !ours.has(join(dir, n)));
  } catch {
    return false;
  }
}

export interface RankedSummary {
  collection: string;
  confidence: number;
}

export interface ProposalSummary {
  target_collection: string;
  confidence: number;
  ranked: RankedSummary[];
  assigned_by: Proposal["assigned_by"];
  target_path: string | null; // planned placement; null when no target can be built
  /** Additive (amendment 004 item 20): as in the sidecar; null without a target, except `singles`. */
  structure_slot: StructureSlot | null;
  /** Additive (amendment 004 item 20): as in the sidecar. */
  margin: number;
}

/** Additive (amendment 004 item 20): the identification, in brief. */
export interface IdentificationSummary {
  status: Identification["status"];
  source: Identification["source"];
  artist: string | null;
  album: string | null;
  year: string | null;
  label: string | null;
  distance: number | null;
  issues: string[];
}

export interface SidecarSummary {
  id: string;
  root_path: string;
  status: string;
  needs_review: boolean;
  /** `confidence` is additive (amendment 004 item 20), as in the sidecar. */
  cluster: { albumartist: string | null; album: string | null; confidence: number };
  proposal: ProposalSummary | null;
  placed: { verified: boolean; target_path: string } | null;
  /**
   * Additive (amendment 004): the stored tag choices {chosen, stale,
   * applied_at}. Present only when the root has stored choices, which only
   * `tag-apply` writes.
   */
  tags?: TagsSummary;
  /** Additive (amendment 004 item 20): why the root cannot be placed; present only then (summary.ts). */
  placement_blocker?: PlacementBlocker;
  /** Additive (amendment 004 item 20): `summary` is one readable line (summary.ts qualitySummary). */
  quality: { tier_eligible: Tier; issues: string[]; summary: string };
  /** Additive (amendment 004 item 20). */
  identification: IdentificationSummary | null;
  /** Additive (amendment 004 item 20): why the root needs review now (summary.ts reviewSignals). */
  review_signals: string[];
}

/** Doc 03: `proposal.ranked` carries the engine's top 5 candidates. */
export const RANKED_LIMIT = 5;

/**
 * The assignment engine's candidate list, in stored order (best first), top
 * RANKED_LIMIT, `score` reported as `confidence`. A user-only proposal
 * (`intake assign --collection` with no prior engine run) stores a synthetic
 * one-entry list that is not engine output, so it reports `[]`. A user
 * override on top of an engine proposal keeps the engine's list untouched, so
 * `target_collection` may be absent from it (doc 03 allows that).
 */
function rankedSummary(p: Proposal): RankedSummary[] {
  if (p.engine_version === "user" || !Array.isArray(p.ranked)) return [];
  return p.ranked.slice(0, RANKED_LIMIT).map((r) => ({ collection: r.collection, confidence: r.score }));
}

/**
 * Summary shape per docs/intake/intake-03-contract-spec.md (`status --json`).
 * `ctx` holds the structure.yaml values the derived fields read
 * (summary.ts statusContext); without it the defaults, with the tiers
 * unknown.
 */
export function summarize(sidecar: Sidecar, dir: string, ctx: SummaryContext = DEFAULT_SUMMARY_CONTEXT): SidecarSummary {
  const p = sidecar.proposal;
  const ident = sidecar.identification;
  const blocker = placementBlocker(sidecar, ctx);
  return {
    id: sidecar.id,
    root_path: dir,
    status: sidecar.status,
    needs_review: sidecar.cluster.needs_review,
    cluster: {
      albumartist: sidecar.cluster.albumartist, album: sidecar.cluster.album, confidence: sidecar.cluster.confidence,
    },
    proposal: p
      ? {
        target_collection: p.target_collection,
        confidence: p.confidence,
        ranked: rankedSummary(p),
        assigned_by: p.assigned_by,
        target_path: p.target_path ?? null,
        structure_slot: p.structure_slot ?? null,
        margin: p.margin,
      }
      : null,
    placed: sidecar.placed ? { verified: sidecar.placed.verified, target_path: sidecar.placed.target_path } : null,
    ...(sidecar.tag_choices ? { tags: tagsSummary(sidecar.tag_choices)! } : {}),
    ...(blocker !== null ? { placement_blocker: blocker } : {}),
    quality: {
      tier_eligible: sidecar.quality.tier_eligible,
      issues: [...sidecar.quality.issues],
      summary: qualitySummary(sidecar),
    },
    identification: ident
      ? {
        status: ident.status,
        source: ident.source,
        artist: ident.artist,
        album: ident.album,
        year: ident.year,
        label: ident.label,
        distance: ident.distance,
        issues: [...(ident.issues ?? [])],
      }
      : null,
    review_signals: reviewSignals(sidecar, ctx),
  };
}
