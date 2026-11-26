import { readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { acquireLock, LockBusyError, lockNameForDir } from "./lock.ts";
import { tagsSummary, type TagsSummary } from "./tagchoices.ts";
import { NO_REBUILD_STATUSES, type Proposal, type ResolvedRoot, type Sidecar, type Status } from "./types.ts";
import { isSafeRelPath, isSidecarName } from "./util.ts";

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

/**
 * Write a resolved root's sidecar. If one already exists (--force re-resolve),
 * its id and history are preserved and a re-resolved event is appended.
 */
export function writeRoot(root: ResolvedRoot): { path: string; updated: boolean } {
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
  writeFileSync(target, serializeSidecar(sidecar));
  return { path: target, updated: existing !== null };
}

export type LockedWriteOutcome =
  | { written: { path: string; updated: boolean } }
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
 *   --force it is kept (another run wrote it since). With --force a status
 *   that forbids a rebuild is refused (`blocked`), else it is rebuilt.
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
      if (fresh && !force) return { kept: true };
      if (fresh && NO_REBUILD_STATUSES.has(fresh.status)) return { blocked: fresh.status };
      return { written: writeRoot(root) };
    } finally {
      lock.release();
    }
  };
  try {
    const peek = readSidecar(target);
    if (peek) return force ? underIdLock(peek.id) : { kept: true };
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
}

export interface SidecarSummary {
  id: string;
  root_path: string;
  status: string;
  needs_review: boolean;
  cluster: { albumartist: string | null; album: string | null };
  proposal: ProposalSummary | null;
  placed: { verified: boolean; target_path: string } | null;
  /**
   * Additive (tag plan): the stored tag choices {chosen, stale, applied_at}.
   * Present only when the root has stored choices, which only the
   * developer-switched `tag-apply` writes, so `status` output is unchanged
   * until amendment 004 registers the tag commands.
   */
  tags?: TagsSummary;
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

/** Summary shape per docs/intake/intake-03-contract-spec.md (`status --json`). */
export function summarize(sidecar: Sidecar, dir: string): SidecarSummary {
  const p = sidecar.proposal;
  return {
    id: sidecar.id,
    root_path: dir,
    status: sidecar.status,
    needs_review: sidecar.cluster.needs_review,
    cluster: { albumartist: sidecar.cluster.albumartist, album: sidecar.cluster.album },
    proposal: p
      ? {
        target_collection: p.target_collection,
        confidence: p.confidence,
        ranked: rankedSummary(p),
        assigned_by: p.assigned_by,
        target_path: p.target_path ?? null,
      }
      : null,
    placed: sidecar.placed ? { verified: sidecar.placed.verified, target_path: sidecar.placed.target_path } : null,
    ...(sidecar.tag_choices ? { tags: tagsSummary(sidecar.tag_choices)! } : {}),
  };
}
