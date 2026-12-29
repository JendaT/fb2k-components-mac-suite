// P3 commands: propose, approve, reject, execute, gc (doc 03 execute protocol
// + status lifecycle). Execute copies and verifies; it never moves or deletes
// income files — deletion is gc's job, after journal re-verification.

import {
  chmodSync, closeSync, constants, copyFileSync, existsSync, fsyncSync, lstatSync, mkdirSync, openSync,
  readFileSync, readSync, readdirSync, realpathSync, renameSync, rmdirSync, rmSync, statSync,
} from "node:fs";
import { basename, dirname, isAbsolute, join, resolve } from "node:path";
import { noTargetReason } from "./assign.ts";
import { audioHashAs, flacFrames } from "./audioHash.ts";
import { finish, type CommandResult, type CommonOpts } from "./commands.ts";
import {
  assignRoots, diskLibraryProbe, identifyRoots, lockRoot, refreshTarget, rootsFromRefs, shimNotice, targetInput,
  writeSidecarWithEvent, type P2Deps, type RootRef,
} from "./commands-p2.ts";
import { availableIncome, loadAssignConfig, loadP3Config, RulesError, rulesDir } from "./config.ts";
import { clearImmutableTree, immutablePaths, setImmutable } from "./fflags.ts";
import { CLI_VERSION, type JsonError, type Status, type StructureSlot, type TagChoices, type TierDef } from "./types.ts";
import { appendJournal, findPlacedRecord, findRecord, nextSeq, sameTarget } from "./journal.ts";
import type { LockHandle } from "./lock.ts";
import { buildProviders } from "./providers.ts";
import { writeProvenance, type ProvenanceTags } from "./provenance.ts";
import { pythonInterpreter } from "./python.ts";
import { loadGenreMap, loadLabelMap, loadStyleMap, recordPlacement, updateGenreMap } from "./rules.ts";
import { readSidecar } from "./sidecar.ts";
import { expandChanges } from "./tagchoices.ts";
import { subprocessTagIo, TagIoError, type TagIoClient, type TagReadFile, type TagValues } from "./tagio.ts";
import { targetTierProblem, type MountFs } from "./tierroot.ts";
import { newUndoId, undoFiles, undoRecordExists, writeUndoRecord, type UndoFile } from "./undo.ts";
import {
  GC_STAGE_PREFIX, IO_CONCURRENCY, isJunkFile, isoLocal, isSidecarName, isVariousArtists, mapLimit, sha1Hex, walkDirs,
} from "./util.ts";

function fail(code: string, msg: string, path: string | null = null): CommandResult<null> {
  return { data: null, errors: [{ code, msg, path }], exitCode: 2 };
}

/**
 * A placement target is only honored if it lands under a configured tier root.
 * Engine-built targets already do (assign.buildTargetPath), but execute/gc also
 * act on `target_path` re-read from a sidecar — an untrusted value that must not
 * be allowed to write/delete outside the library. If no tiers are configured the
 * check cannot be enforced, so it is skipped (unconfigured setups are unchanged).
 */
function targetUnderTierRoot(target: string, tiers: Record<string, TierDef>): boolean {
  const roots = Object.values(tiers);
  if (roots.length === 0) return true;
  if (!isAbsolute(target)) return false;
  const t = resolve(target);
  return roots.some((def) => {
    const root = resolve(def.root);
    return t === root || t.startsWith(root + "/");
  });
}

/** All sidecars across the configured income folders. */
function allRoots(errors: JsonError[]): RootRef[] {
  const out: RootRef[] = [];
  for (const inc of availableIncome()) {
    for (const e of walkDirs(inc.path)) {
      let names: string[];
      try {
        names = readdirSync(e.path).filter(isSidecarName).sort();
      } catch {
        continue;
      }
      for (const n of names) {
        const sc = readSidecar(join(e.path, n));
        if (sc) out.push({ dir: e.path, sidecarPath: join(e.path, n), sidecar: sc });
        else errors.push({ code: "E_PARSE", msg: "unreadable sidecar", path: join(e.path, n) });
      }
    }
  }
  return out;
}

/** Row shapes for the P3 command payloads (doc 03 `--json` data). */
export interface ProposeRow {
  id: string;
  root_path: string;
  status?: "proposed";
  target_path?: string;
  /** The proposal's structure_slot (doc 02 layout), alongside target_path. */
  structure_slot?: StructureSlot | null;
  confidence?: number;
  /** Proposal's restructure_candidates (existing releases now due an artist folder); only when non-empty. */
  restructure_candidates?: string[];
  skipped?: "needs_review";
}

export interface ApproveRow {
  id: string;
  root_path: string;
  status: "approved";
}

export interface RejectRow {
  id: string;
  root_path: string;
  status: "rejected";
  dry_run?: true;
}

export interface ExecuteRow {
  id: string;
  root_path: string;
  target_path?: string;
  journal_seq?: number;
  files?: number;
  artifacts?: number;
  skipped_shadows?: number;
  issues?: string[];
  dry_run?: true;
  resumed?: "completed" | "reverted_to_approved";
}

export interface GcRow {
  id: string;
  root_path: string;
  action?: "delete" | "relocate_dj";
  dj_dest?: string | null;
  files?: number;
  skipped?: "too_young";
  dry_run?: true;
  issues?: string[]; // on a delete/relocate row: `cleared_readonly_flag: <n> file(s)`, `kept_local: <path> (...)`
  /** `--dry-run` (doc 03 v1.3, amendment 004 item 16): every file gc would dispose of now, in sidecar order. */
  paths?: GcPath[];
}

/**
 * One file of a `gc --dry-run` row: `path` absolute; `kind` `audio`, `shadow`
 * (a quality_shadow file) or `artifact` (a whole-dir root's other files);
 * `to` the absolute dj destination when `--relocate-dj` moves it, else null
 * (renamed into `<root dir>/.intake-gc-<id>/` and deleted).
 */
export interface GcPath {
  path: string;
  kind: "audio" | "shadow" | "artifact";
  to: string | null;
}

// ---- propose ------------------------------------------------------------------

export interface ProposeOpts extends CommonOpts {
  allResolved: boolean;
}

/**
 * Human-mode notices for a propose run: a genre map assign could not update
 * (`mapErrors`, each text once), the beets shim failures (shimNotice),
 * and in auto mode the resolved roots skipped for review. `reviewSkipped`
 * counts both kinds: roots flagged before the run (never picked up) and roots
 * whose identify/assign raised the flag during it (`skipped` rows). Only clean
 * resolved roots are auto-eligible (doc 01 "Thresholds"), so these wait for an
 * explicit `propose <id>`.
 */
function proposeNotices(shimErrors: string[], reviewSkipped: number, mapErrors: string[] = []): string[] | undefined {
  const notices: string[] = [...new Set(mapErrors)];
  const shim = shimNotice(shimErrors);
  if (shim) notices.push(shim);
  if (reviewSkipped > 0) notices.push(`skipped ${reviewSkipped} resolved root(s) that need review; propose them by id`);
  return notices.length > 0 ? notices : undefined;
}

export async function cmdPropose(args: string[], opts: ProposeOpts, deps: P2Deps = {}): Promise<CommandResult<ProposeRow[] | null>> {
  const errors: JsonError[] = [];
  let roots: RootRef[];
  let flaggedBefore = 0; // auto mode: resolved roots already needs_review, never picked up
  if (opts.allResolved) {
    // Auto mode: only clean resolved roots (never needs_review, never reject).
    const resolved = allRoots(errors).filter((r) => r.sidecar.status === "resolved");
    roots = resolved.filter((r) => !r.sidecar.cluster.needs_review);
    flaggedBefore = resolved.length - roots.length;
  } else {
    if (args.length === 0) return fail("E_BAD_ARGS", "usage: intake propose <root...>|--all-resolved");
    roots = rootsFromRefs(args, errors);
  }
  if (roots.length === 0) {
    const result: CommandResult<ProposeRow[] | null> =
      { data: errors.length ? null : [], errors, exitCode: errors.length ? 2 : 0 };
    const notices = proposeNotices([], flaggedBefore);
    if (notices) result.notices = notices;
    return result;
  }

  const data: ProposeRow[] = [];
  const shimErrors: string[] = [];
  const mapErrors: string[] = [];
  // One library probe for the run: its listings are shared by every root.
  const library = deps.library ?? diskLibraryProbe();
  const assignCfg = loadAssignConfig();
  const p2deps: P2Deps = {
    ...deps, library, providers: deps.providers ?? buildProviders({ shimTimeoutMs: assignCfg.shim_timeout_s * 1000 }),
  };
  const rdir = rulesDir();
  // The maps assign reads, read before any root is touched: a malformed one
  // fails the command (E_BAD_RULES) before identify writes a sidecar or an
  // earlier root is proposed. assignRoots reads them again for each root.
  if (rdir) {
    loadGenreMap(rdir);
    loadLabelMap(rdir);
    loadStyleMap(rdir);
  }
  for (const root of roots) {
    // The root's lock, held from before identify until the proposed write;
    // everything below reads the sidecar as it is under the lock.
    const lock = lockRoot(root, "propose", opts.dryRun, errors);
    if (!lock) continue;
    try {
      // Auto mode picked clean resolved roots from the early read; one that
      // another process moved on or flagged since is skipped silently.
      if (opts.allResolved && (root.sidecar.status !== "resolved" || root.sidecar.cluster.needs_review)) continue;
      if (root.sidecar.status !== "resolved") {
        errors.push({ code: "E_BAD_STATUS", msg: `cannot propose from status ${root.sidecar.status}`, path: root.dir });
        continue;
      }
      // A root of tier `reject` never gets a target: no online lookup for it.
      // An explicit `identify` still does one.
      if (root.sidecar.quality.tier_eligible === "reject") {
        errors.push({ code: "E_NO_TARGET", msg: `cannot propose: ${noTargetReason(targetInput(root), assignCfg)}`, path: root.dir });
        continue;
      }
      // propose = identify + assign + naming (doc 03); run whichever is missing.
      // Driven on this RootRef, so the results are visible even under --dry-run,
      // where nothing is written to read back. Sub-stage errors stay internal:
      // the outcome is reported as E_NO_TARGET below, as before.
      if (!root.sidecar.identification || !root.sidecar.proposal) {
        if (!root.sidecar.identification) shimErrors.push(...(await identifyRoots([root], opts, p2deps)).shimErrors);
        if (!root.sidecar.proposal && rdir) {
          const assigned = await assignRoots([root], { ...opts, collection: null, by: null }, rdir, p2deps, "propose");
          mapErrors.push(...assigned.errors.filter((e) => e.code === "E_INTERNAL").map((e) => e.msg));
        }
      }
      // The layout is read at propose time (doc 02), also for a proposal that an
      // earlier `assign` built: same collection, target from the library now.
      refreshTarget(root, library, assignCfg);
      const target = root.sidecar.proposal?.target_path;
      if (!target) {
        // The reason assign gives in its notice (no artist or album name, tier
        // reject, tier not configured, singles slot pending); a singles root
        // says so even without a proposal.
        const why = root.sidecar.proposal || root.sidecar.singles
          ? noTargetReason(targetInput(root), assignCfg) ?? "no target path"
          : "no assignment evidence";
        errors.push({ code: "E_NO_TARGET", msg: `cannot propose: ${why}`, path: root.dir });
        continue;
      }
      // A missing or unmounted tier root reads as an empty library, so the
      // layout above cannot be trusted: refuse this root, the others proceed.
      const tierProblem = targetTierProblem(target, assignCfg.tiers, deps.mountFs);
      if (tierProblem) {
        errors.push({ code: "E_NO_TARGET", msg: `cannot propose: ${tierProblem}`, path: root.dir });
        continue;
      }
      if (opts.allResolved && root.sidecar.cluster.needs_review) {
        // identify/assign may have raised the flag; auto mode skips those.
        data.push({ id: root.sidecar.id, root_path: root.dir, skipped: "needs_review" });
        continue;
      }
      root.sidecar.status = "proposed";
      writeSidecarWithEvent(root, "proposed", opts.dryRun);
      const row: ProposeRow = {
        id: root.sidecar.id, root_path: root.dir, status: "proposed",
        target_path: target, structure_slot: root.sidecar.proposal!.structure_slot,
        confidence: root.sidecar.proposal!.confidence,
      };
      const restructure = root.sidecar.proposal!.restructure_candidates;
      if (restructure && restructure.length > 0) row.restructure_candidates = restructure;
      data.push(row);
    } catch (e) {
      // A library read error stops the command (doc 02); the rows of the
      // roots already proposed are still reported.
      if (e instanceof RulesError) throw e;
      errors.push({ code: "E_INTERNAL", msg: `stopped: ${e instanceof Error ? e.message : String(e)}`, path: root.dir });
      break;
    } finally {
      lock.release();
    }
  }
  const result: CommandResult<ProposeRow[] | null> = finish(data, errors);
  const skippedRows = data.filter((r) => r.skipped === "needs_review").length;
  const notices = proposeNotices(shimErrors, flaggedBefore + skippedRows, mapErrors);
  if (notices) result.notices = notices;
  return result;
}

// ---- approve ------------------------------------------------------------------

export interface ApproveOpts extends CommonOpts {
  batch: string | null;
}

/**
 * Positional refs plus `--batch <file>` (one id or path per line; blank lines
 * and `#` comments skipped), or `{missing}` naming a batch file that is absent.
 */
function refsWithBatch(args: string[], batch: string | null): string[] | { missing: string } {
  const refs = [...args];
  if (batch) {
    if (!existsSync(batch)) return { missing: batch };
    refs.push(...readFileSync(batch, "utf8").split("\n").map((l) => l.trim()).filter((l) => l && !l.startsWith("#")));
  }
  return refs;
}

export function cmdApprove(args: string[], opts: ApproveOpts): CommandResult<ApproveRow[] | null> {
  const refs = refsWithBatch(args, opts.batch);
  if (!Array.isArray(refs)) return fail("E_NOT_FOUND", "batch file not found", refs.missing);
  if (refs.length === 0) return fail("E_BAD_ARGS", "usage: intake approve <root...>|--batch <file>");

  const errors: JsonError[] = [];
  const roots = rootsFromRefs(refs, errors);
  const data: ApproveRow[] = [];
  for (const root of roots) {
    const lock = lockRoot(root, "approve", opts.dryRun, errors);
    if (!lock) continue;
    try {
      if (root.sidecar.status !== "proposed") {
        errors.push({ code: "E_BAD_STATUS", msg: `cannot approve from status ${root.sidecar.status}`, path: root.dir });
        continue;
      }
      root.sidecar.status = "approved";
      // Doc 03: needs_review is sticky and approve is the one command that
      // clears it (a user approval is the review).
      root.sidecar.cluster.needs_review = false;
      writeSidecarWithEvent(root, "approved", opts.dryRun);
      data.push({ id: root.sidecar.id, root_path: root.dir, status: "approved" });
    } finally {
      lock.release();
    }
  }
  return finish(data, errors);
}

// ---- reject -------------------------------------------------------------------

export interface RejectOpts extends CommonOpts {
  batch: string | null;
  reason: string | null;
}

/**
 * Doc 03 "reject semantics": legal before anything reaches the library. A
 * placing/placed/gc_done release is (or may be) in the library, and withdrawing
 * it is un-specced; `rejected` itself is terminal.
 */
const REJECTABLE: ReadonlySet<Status> = new Set<Status>(["new", "resolved", "proposed", "approved"]);

/**
 * State change only: flips the sidecar to `rejected` and appends a history
 * entry carrying the reason. No tags, no audio, no journal, no deletion — the
 * local bytes stay put and are not gc-eligible (gc touches only `placed`).
 */
export function cmdReject(args: string[], opts: RejectOpts): CommandResult<RejectRow[] | null> {
  const refs = refsWithBatch(args, opts.batch);
  if (!Array.isArray(refs)) return fail("E_NOT_FOUND", "batch file not found", refs.missing);
  if (refs.length === 0) return fail("E_BAD_ARGS", 'usage: intake reject <root...>|--batch <file> [--reason "<text>"]');

  const errors: JsonError[] = [];
  const data: RejectRow[] = [];
  // The same root may be named twice (id and path, or a repeated batch line):
  // reject it once rather than append a second history entry or refuse it.
  const seen = new Set<string>();
  for (const root of rootsFromRefs(refs, errors)) {
    if (seen.has(root.sidecarPath)) continue;
    seen.add(root.sidecarPath);
    const lock = lockRoot(root, "reject", opts.dryRun, errors);
    if (!lock) continue;
    try {
      if (!REJECTABLE.has(root.sidecar.status)) {
        errors.push({ code: "E_BAD_STATUS", msg: `cannot reject from status ${root.sidecar.status}`, path: root.dir });
        continue;
      }
      root.sidecar.status = "rejected";
      writeSidecarWithEvent(root, "rejected", opts.dryRun, opts.reason ?? undefined);
      const row: RejectRow = { id: root.sidecar.id, root_path: root.dir, status: "rejected" };
      if (opts.dryRun) row.dry_run = true;
      data.push(row);
    } finally {
      lock.release();
    }
  }
  return finish(data, errors);
}

// ---- execute ------------------------------------------------------------------

export interface ExecuteOpts extends CommonOpts {
  approved: boolean;
  resume: boolean;
}

interface PlacePlan {
  audio: { from: string; to: string; hash: string }[]; // relative "to" inside release
  artifacts: { from: string; to: string }[];
  skippedShadows: number;
}

function planFiles(root: RootRef): PlacePlan {
  const plan: PlacePlan = { audio: [], artifacts: [], skippedShadows: 0 };
  for (const f of root.sidecar.files) {
    if (f.quality_shadow) {
      plan.skippedShadows++;
      continue;
    }
    plan.audio.push({ from: join(root.dir, f.path), to: f.path, hash: f.audio_hash });
  }
  if (!root.sidecar.virtual) {
    // Whole-dir roots bring their artifacts (covers, cues, logs, ...).
    const audioSet = new Set(root.sidecar.files.map((f) => f.path));
    const entries = walkDirs(root.dir);
    const nested = nestedRootDirs(root, entries.map((e) => e.path));
    for (const e of entries) {
      if (nested.some((d) => e.path === d || e.path.startsWith(d + "/"))) continue;
      const relBase = e.path === root.dir ? "" : e.path.slice(root.dir.length + 1) + "/";
      for (const n of e.otherFiles) {
        if (isJunkFile(n) || isSidecarName(n)) continue;
        const rel = relBase + n;
        if (!audioSet.has(rel)) plan.artifacts.push({ from: join(root.dir, rel), to: rel });
      }
    }
  }
  return plan;
}

/**
 * The subfolders of a whole-dir root that are roots of their own: they hold a
 * sidecar, and none of this root's files (a disc folder with a leftover
 * sidecar stays part of the album). What is in them belongs to that root.
 */
function nestedRootDirs(root: RootRef, dirs: string[]): string[] {
  const own = root.sidecar.files.map((f) => join(root.dir, f.path).normalize("NFC"));
  return dirs.filter((d) => {
    if (d === root.dir || !readdirSync(d).some(isSidecarName)) return false;
    const prefix = d.normalize("NFC") + "/";
    return !own.some((p) => p.startsWith(prefix));
  });
}

/**
 * Every file's hash must match the sidecar (doc 03 execute step 3, and gc's
 * pre-deletion re-verification). Hashing runs concurrently but the reported
 * failure is still the first one in file order, so messages stay deterministic;
 * a failing tree is hashed in full rather than short-circuiting, which costs
 * I/O only in the exceptional case. With `from` (the income original), the
 * audio frames are compared too (framesProblem).
 */
export async function verifyTree(base: string, audio: { from?: string; to: string; hash: string }[]): Promise<string | null> {
  const results = await mapLimit(audio, IO_CONCURRENCY, async (a) => {
    const p = join(base, a.to);
    if (!existsSync(p)) return `missing: ${a.to}`;
    const r = await audioHashAs(p, a.hash);
    if (r.hash === a.hash) {
      // An unset-MD5 FLAC was just decoded in full: its key covers the frames.
      if (!a.from || !a.hash.startsWith("flacmd5:") || r.issues.includes("flac_md5_unset")) return null;
      return framesProblem(a.from, p, a.to);
    }
    // An unset-MD5 FLAC keyed by its decoded audio cannot be re-checked
    // without the decoder; say so instead of reporting a corrupt copy.
    return r.issues.includes("flac_decoder_missing") ? `flac decoder missing: ${a.to}` : `hash mismatch: ${a.to}`;
  });
  return results.find((r) => r !== null) ?? null;
}

/**
 * Why the FLAC `copy` cannot stand in for its income original, or null. A
 * set STREAMINFO MD5 is read from the header, so a copy whose audio is cut
 * short has the right key: the length of the audio frames must match too.
 * That does not catch flipped bytes (a full decode would). An original that
 * is gone has nothing to compare, and nothing gc could delete.
 */
function framesProblem(original: string, copy: string, rel: string): string | null {
  if (!existsSync(original)) return null;
  const want = flacFrames(original);
  const have = flacFrames(copy);
  if (want === null) return `income original cannot be compared: ${rel} (its FLAC metadata is damaged)`;
  if (have !== null && have.length === want.length) return null;
  if (have !== null && have.streamInfo !== want.streamInfo)
    return `re-encoded in the library: ${rel} (same audio MD5, but other audio frames than the income original, so the copy cannot be checked)`;
  return `truncated or damaged: ${rel} (${have?.length ?? 0} bytes of audio frames, the income original has ${want.length})`;
}

export function fsyncFile(path: string): void {
  const fd = openSync(path, "r+");
  try {
    fsyncSync(fd);
  } finally {
    closeSync(fd);
  }
}

export interface ExecuteDeps {
  /** Filesystem facts for the tier root check; defaults to the real disk. */
  mountFs?: MountFs;
  /** The tag I/O helper that writes stored tag choices; default subprocessTagIo(). */
  tagIo?: TagIoClient;
}

/**
 * The stored tag choices' file paths, each file's tags as tag_io reads them
 * in `base` (by path). A TagIoError throws.
 */
async function readChoiceFiles(tagIo: TagIoClient, base: string, paths: string[]): Promise<Map<string, TagReadFile>> {
  return new Map((await tagIo.read(base, paths)).files.map((f) => [f.path, f]));
}

/**
 * Execute step 2, after provenance: write the root's stored tag choices
 * (tag plan step 8) to the copies in `base` through tag_io, one write job,
 * each file's fields checked against its own expect (album changes
 * expanded per file: tagchoices.ts expandChanges). A field whose value in
 * the copy (= the income file) no longer equals expect is skipped by
 * tag_io, and reported as the issue `tag_conflict:<path>:<field>`: the
 * user's newer edit wins. Any other failure throws: the helper not running
 * (TagIoError), a per-file error, a path that is not one of the placed
 * files. Returns the issues and the undo record's files (undo.ts
 * undoFiles: the copies read before and after the write).
 */
async function writeChoices(
  tagIo: TagIoClient,
  base: string,
  choices: TagChoices,
  audio: readonly { to: string; hash: string }[],
): Promise<{ issues: string[]; undo: UndoFile[] }> {
  const changes = expandChanges(choices.changes);
  const keyOf = new Map(audio.map((a) => [a.to, a.hash]));
  const paths = [...new Set(changes.map((c) => c.path))];
  const stray = paths.find((p) => !keyOf.has(p));
  if (stray) throw new Error(`tag write failed: the tag choices name ${stray}, which is not placed`);
  const jobFiles = new Map<string, { path: string; set: TagValues; expect: TagValues }>();
  for (const c of changes) {
    const f = jobFiles.get(c.path) ?? { path: c.path, set: {}, expect: {} };
    f.set[c.field] = c.value;
    f.expect[c.field] = c.expect;
    jobFiles.set(c.path, f);
  }
  try {
    const before = await readChoiceFiles(tagIo, base, paths);
    const reply = await tagIo.write({ base_dir: base, files: [...jobFiles.values()] });
    const byPath = new Map(reply.files.map((f) => [f.path, f]));
    const issues: string[] = [];
    for (const path of paths) {
      const f = byPath.get(path);
      if (!f) throw new Error(`tag write failed: ${path} (not in the helper's reply)`);
      if (f.error) throw new Error(`tag write failed: ${path} (${f.error}${f.detail ? `: ${f.detail}` : ""})`);
      for (const field of Object.keys(f.conflict)) issues.push(`tag_conflict:${path}:${field}`);
    }
    const after = await readChoiceFiles(tagIo, base, paths);
    return { issues, undo: undoFiles(changes, before, after, keyOf) };
  } catch (e) {
    if (e instanceof TagIoError) throw new Error(`tag write failed: ${e.message}`);
    throw e;
  }
}

export async function cmdExecute(
  args: string[],
  opts: ExecuteOpts,
  deps: ExecuteDeps = {},
): Promise<CommandResult<ExecuteRow[] | null>> {
  const cfg = loadP3Config();
  if (!cfg.journal_path) return fail("E_NO_JOURNAL", "structure.yaml journal.path is not configured");
  const tiers = loadAssignConfig().tiers;
  const errors: JsonError[] = [];
  const wantStatus = opts.resume ? "placing" : "approved";
  let roots: RootRef[];
  const named = args.length > 0;
  if (named) {
    // Named roots are the whole work set, with or without --resume/--approved:
    // `execute <ids> --resume` must not touch other placing roots (resume
    // reverts an interrupted root, which would clobber an execute still
    // running elsewhere).
    roots = rootsFromRefs(args, errors);
  } else if (opts.approved || opts.resume) {
    roots = allRoots(errors).filter((r) => r.sidecar.status === wantStatus);
  } else {
    return fail("E_BAD_ARGS", "usage: intake execute <root...>|--approved [--resume]");
  }
  if (roots.length === 0) return { data: errors.length ? null : [], errors, exitCode: errors.length ? 2 : 0 };

  const batch = "b" + sha1Hex(isoLocal() + ":" + process.pid).slice(0, 10);
  const data: ExecuteRow[] = [];
  // A malformed genre map fails the command here, before anything is placed.
  // Each placement then updates the file as it is at that moment.
  const rdir = rulesDir();
  if (rdir) loadGenreMap(rdir);
  if (!deps.tagIo) pythonInterpreter(); // so does a config.toml that cannot be used

  for (const root of roots) {
    // The root's lock, held from before `placing` until its last write (the
    // `placed` or `execute_failed` flip, or resume's); the checks below read
    // the sidecar as it is under the lock. A dry run takes none.
    let lock: LockHandle | null = null;
    try {
      lock = lockRoot(root, "execute", opts.dryRun, errors);
      if (!lock) continue;
      // The all-roots forms picked roots by the early read; one another
      // process moved on since is skipped silently.
      if (!named && root.sidecar.status !== wantStatus) continue;
      const sc = root.sidecar;
      const target = sc.proposal?.target_path;

      if (opts.resume) {
        // Crash recovery only (doc 03): a named root that is not `placing` is
        // refused, never executed fresh under --resume.
        if (sc.status !== "placing") {
          errors.push({ code: "E_BAD_STATUS", msg: `cannot resume from status ${sc.status}`, path: root.dir });
          continue;
        }
        // An unmounted share would read as "copy missing" and revert a root
        // whose copy may be complete on the share: leave it `placing`.
        const resumeProblem = target ? targetTierProblem(target, tiers, deps.mountFs) : null;
        if (resumeProblem) {
          errors.push({ code: "E_NO_TARGET", msg: `cannot resume: ${resumeProblem}`, path: root.dir });
          continue;
        }
        const resumed = await resumeRoot(root, cfg.journal_path, opts, deps);
        if ("code" in resumed) errors.push(resumed);
        else data.push(resumed);
        continue;
      }
      if (sc.status !== "approved") {
        errors.push({ code: "E_BAD_STATUS", msg: `cannot execute from status ${sc.status}`, path: root.dir });
        continue;
      }
      if (!target) {
        errors.push({ code: "E_NO_TARGET", msg: "approved sidecar has no target_path", path: root.dir });
        continue;
      }
      if (!targetUnderTierRoot(target, tiers)) {
        errors.push({ code: "E_NO_TARGET", msg: "target_path is outside all configured tier roots", path: target });
        continue;
      }
      // Never write the library copy onto a missing tier root or a stale mount
      // point dir on the local disk (share not mounted).
      const tierProblem = targetTierProblem(target, tiers, deps.mountFs);
      if (tierProblem) {
        errors.push({ code: "E_NO_TARGET", msg: `cannot execute: ${tierProblem}`, path: root.dir });
        continue;
      }
      if (existsSync(target)) {
        errors.push({ code: "E_TARGET_EXISTS", msg: "target path already exists", path: target });
        continue;
      }
      const plan = planFiles(root);
      if (opts.dryRun) {
        data.push({
          id: sc.id, root_path: root.dir, target_path: target, dry_run: true,
          files: plan.audio.length, artifacts: plan.artifacts.length, skipped_shadows: plan.skippedShadows,
        });
        continue;
      }

      // Stored tag choices get their undo record's id now, with the
      // `placing` write, so --resume can finish a record the commit left owed.
      const choices = sc.tag_choices && sc.tag_choices.changes.length > 0 ? sc.tag_choices : null;
      if (choices) choices.undo_id = newUndoId();

      // 0. Mark transient state (crash-recovery anchor for --resume).
      sc.status = "placing";
      writeSidecarWithEvent(root, "placing", false);

      const tmp = join(dirname(target), `.intake-tmp-${sc.id}`);
      const issues: string[] = [];
      // The rename in step 4 is the commit point: after it the release IS in the
      // library, so a later failure must never be treated as "did not happen".
      let committed = false;
      try {
        // 1+2. Copy into a temp dir on the target volume, tag the copies, fsync.
        removeTemp(tmp);
        mkdirSync(tmp, { recursive: true });
        const tags: ProvenanceTags = {
          INTAKE_DATE: isoLocal().slice(0, 10),
          INTAKE_SOURCE: sc.source.source_type,
          INTAKE_BATCH: batch,
        };
        const copies = [...plan.audio, ...plan.artifacts].map((item) => ({ from: item.from, dest: join(tmp, item.to) }));
        for (const c of copies) {
          mkdirSync(dirname(c.dest), { recursive: true });
          copyFileSync(c.from, c.dest);
        }
        // copyFileSync clones a file over 128 KiB on APFS, flags included, so a
        // uchg original (an SMB share's read-only attribute) gives a uchg copy,
        // which cannot be chmodded or tagged. uchg off on the copies, one spawn
        // for the temp dir; the income original is never changed.
        clearImmutableTree(tmp);
        for (const c of copies) {
          // copyFileSync keeps the original's mode, and a 0444 copy cannot be
          // tagged (metaflac: "ERROR: writing FLAC file"). u+w on the copy
          // only; the income original is never changed.
          chmodSync(c.dest, (statSync(c.dest).mode & 0o7777) | 0o200);
        }
        for (const a of plan.audio) {
          const r = await writeProvenance(join(tmp, a.to), tags, a.hash);
          if (r.issue) {
            // A skipped write (no tags to an fsha1:-keyed FLAC, a format with
            // no writer) is an issue on a placed root. A failed one
            // (metaflac_missing, metaflac_failed, provenance_write_failed)
            // fails the root before the commit point: step 2 writes the tags.
            if (!r.issue.startsWith("provenance_tags_skipped:")) throw new Error(`tag write failed: ${a.to} (${r.issue})`);
            issues.push(r.issue);
          }
        }
        // Then the stored tag choices, on the same copies (provenance merges
        // into the file's one ID3v2 tag, so a second write is safe). A
        // conflict is an issue; a writer failure fails the root here, before
        // the commit point. The income originals are never written.
        let undo: UndoFile[] = [];
        if (choices) {
          const written = await writeChoices(deps.tagIo ?? subprocessTagIo(), tmp, choices, plan.audio);
          issues.push(...written.issues);
          undo = written.undo;
        }
        for (const a of plan.audio) fsyncFile(join(tmp, a.to));
        // 3. Verify hashes + count on the copies.
        const bad = await verifyTree(tmp, plan.audio);
        if (bad) throw new Error(`verify failed: ${bad}`);

        // 4. Atomic rename into place — the commit point.
        mkdirSync(dirname(target), { recursive: true });
        renameSync(tmp, target);
        committed = true;

        // 5. The undo record of the tag choices (none when nothing changed),
        // journal + genre-map counts + sidecar flip.
        const undoId = choices ? finishUndo(cfg.journal_path, sc.id, target, choices, undo) : null;
        const seq = nextSeq(cfg.journal_path);
        appendJournal(cfg.journal_path, {
          seq, ts: isoLocal(), event: "placed", sidecar_id: sc.id,
          audio_hashes: plan.audio.map((a) => a.hash), target_path: target, cli_version: CLI_VERSION,
          ...(undoId ? { undo_id: undoId } : {}),
        });
        const artist = sc.identification?.artist ?? sc.cluster.albumartist;
        // No count for a Various Artists credit (doc 02, amendment 003): it would
        // build the artist prior that assign ignores for VA, as assign's
        // feedback does not record one either.
        if (rdir && artist && !isVariousArtists(artist) && sc.proposal) {
          const { target_collection } = sc.proposal;
          try {
            updateGenreMap(rdir, "execute", (map) => recordPlacement(map, artist, target_collection));
          } catch (e) {
            // The release is in the library and journaled; only its count is missing.
            issues.push(`genre_map_not_updated: ${e instanceof Error ? e.message : String(e)}`);
          }
        }
        if (choices) choices.applied_at = isoLocal();
        sc.placed = { target_path: target, verified: true, journal_seq: seq };
        sc.status = "placed";
        writeSidecarWithEvent(root, "placed", false);
        data.push({
          id: sc.id, root_path: root.dir, target_path: target, journal_seq: seq,
          files: plan.audio.length, artifacts: plan.artifacts.length,
          skipped_shadows: plan.skippedShadows, issues,
        });
      } catch (e) {
        const msg = String(e instanceof Error ? e.message : e);
        if (committed) {
          // Past the commit point (journal append or the sidecar flip
          // failed). The release is in the library, so the target is left
          // alone and the sidecar stays `placing` — exactly the state
          // `execute --resume` is built to finish. Reverting to `approved` here
          // would strand a placed release behind E_TARGET_EXISTS forever.
          errors.push({
            code: "E_VERIFY",
            msg: `placed at ${target} but bookkeeping failed (${msg}); rerun with --resume`,
            path: root.dir,
          });
        } else {
          // Neither clean-up step may hide the error that caused it.
          let left = "";
          try {
            removeTemp(tmp);
          } catch (e2) {
            left += `; its temp copy ${tmp} could not be removed (${errCode(e2)})`;
          }
          if (choices) choices.undo_id = null;
          sc.status = "approved";
          try {
            writeSidecarWithEvent(root, "execute_failed", false);
          } catch (e2) {
            left += `; the sidecar could not be set back to approved (${errCode(e2)}): run execute --resume`;
          }
          errors.push({ code: "E_VERIFY", msg: msg + left, path: root.dir });
        }
      }
    } catch (e) {
      errors.push(rootError(root, e));
    } finally {
      lock?.release();
    }
  }
  return finish(data, errors);
}

/** An unexpected failure (a read or write error) of one root of a batch: that root's error, the others go on. */
function rootError(root: RootRef, e: unknown): JsonError {
  return { code: "E_VERIFY", msg: e instanceof Error ? e.message : String(e), path: root.dir };
}

/**
 * Remove execute's temp dir. A copy that still carries uchg from its original
 * (a copy loop that failed, or a run that died, before the flags were cleared)
 * makes the removal fail with EPERM: then uchg is cleared on the temp dir's
 * tree and the removal runs again.
 */
export function removeTemp(tmp: string): void {
  try {
    rmSync(tmp, { recursive: true, force: true });
    return;
  } catch (e) {
    if (errCode(e) !== "EPERM") throw e;
  }
  clearImmutableTree(tmp);
  rmSync(tmp, { recursive: true, force: true });
}

/**
 * Write the undo record of the tag choices execute wrote (undo.ts), state
 * "done", and return its id; with no file changed (every field a conflict,
 * or values already equal) no record is written, `undo_id` is cleared and
 * null returned.
 */
function finishUndo(journalPath: string, sidecarId: string, target: string, choices: TagChoices, files: UndoFile[]): string | null {
  if (files.length === 0 || !choices.undo_id) {
    choices.undo_id = null;
    return null;
  }
  writeUndoRecord(journalPath, {
    undo_id: choices.undo_id, sidecar_id: sidecarId, release_dir: target, state: "done", ts: isoLocal(), cli_version: CLI_VERSION, files,
  });
  return choices.undo_id;
}

/**
 * Crash recovery: placing -> placed (target verifies) or back to approved.
 *
 * Tag choices (their `undo_id` set at the `placing` write): a root that
 * died after the commit but before its undo record was written gets the
 * record rebuilt here, before the journal record that names it. Its
 * `before` comes from the income originals (never written, and not yet
 * deleted: gc needs `placed`), its `after` from the library files, both
 * read through tag_io, for the fields the choices name; the files that
 * differ are the ones execute changed. When the helper cannot run, the root
 * stays `placing` with E_TAG_WRITER, so a later --resume can finish the
 * record. A dry run rebuilds nothing. A reverted root's `undo_id` is
 * cleared.
 */
async function resumeRoot(root: RootRef, journalPath: string, opts: CommonOpts, deps: ExecuteDeps): Promise<ExecuteRow | JsonError> {
  const sc = root.sidecar;
  const target = sc.proposal?.target_path ?? null;
  const plan = planFiles(root);
  const choices = sc.tag_choices?.undo_id ? sc.tag_choices : null;
  if (target && existsSync(target) && (await verifyTree(target, plan.audio)) === null) {
    let record = findPlacedRecord(journalPath, sc.id, target);
    if (choices && !opts.dryRun && !undoRecordExists(journalPath, sc.id, choices.undo_id!)) {
      let files: UndoFile[];
      try {
        const tagIo = deps.tagIo ?? subprocessTagIo();
        const changes = expandChanges(choices.changes);
        const paths = [...new Set(changes.map((c) => c.path))];
        const keyOf = new Map(plan.audio.map((a) => [a.to, a.hash]));
        files = undoFiles(changes, await readChoiceFiles(tagIo, root.dir, paths), await readChoiceFiles(tagIo, target, paths), keyOf);
      } catch (e) {
        const msg = e instanceof Error ? e.message : String(e);
        return {
          code: "E_TAG_WRITER", msg: `placed at ${target}, but the undo record of its tag choices cannot be rebuilt (${msg}); rerun with --resume`,
          path: root.dir,
        };
      }
      finishUndo(journalPath, sc.id, target, choices, files);
    }
    if (!record && !opts.dryRun) {
      const seq = nextSeq(journalPath);
      record = {
        seq, ts: isoLocal(), event: "placed", sidecar_id: sc.id,
        audio_hashes: plan.audio.map((a) => a.hash), target_path: target, cli_version: CLI_VERSION,
        ...(choices?.undo_id ? { undo_id: choices.undo_id } : {}),
      };
      appendJournal(journalPath, record);
    }
    if (choices) choices.applied_at = isoLocal();
    sc.placed = { target_path: target, verified: true, journal_seq: record?.seq ?? -1 };
    sc.status = "placed";
    writeSidecarWithEvent(root, "placed", opts.dryRun);
    return { id: sc.id, root_path: root.dir, resumed: "completed", target_path: target };
  }
  if (target && !opts.dryRun) removeTemp(join(dirname(target), `.intake-tmp-${sc.id}`));
  if (choices) choices.undo_id = null;
  sc.status = "approved";
  writeSidecarWithEvent(root, "execute_reverted", opts.dryRun);
  return { id: sc.id, root_path: root.dir, resumed: "reverted_to_approved" };
}

// ---- gc -----------------------------------------------------------------------

export interface GcOpts extends CommonOpts {
  all?: boolean; // --all: every placed root in every income folder
  age: number | null; // days
  relocateDj: boolean;
}

/** Whether something (a symlink included) is at `p`. */
function present(p: string): boolean {
  try {
    lstatSync(p);
    return true;
  } catch {
    return false;
  }
}

/** A path counts as inside `rootReal` (a realpath) when its own realpath is it or under it. */
function insideDir(p: string, rootReal: string): boolean {
  try {
    const real = realpathSync(p);
    return real === rootReal || real.startsWith(rootReal + "/");
  } catch {
    return false;
  }
}

/**
 * Delete a placed root's local files, or relocate them into `destDir` (the
 * dj zone; artifacts are still deleted), all of them or none.
 *
 * Every file is first renamed: an audio file to its dj destination when
 * relocating, everything else into the stage dir `.intake-gc-<id>/` inside
 * the root's dir, keeping its path relative to the root (flattening to
 * basename() collides across discs that number tracks independently). A
 * rename fails for every cause a deletion would (no write on the parent dir,
 * an immutable or append-only flag, ...), so when one fails the renames
 * already done are reversed and the dirs this run created are removed:
 * nothing of the root is deleted or moved, and the error names the file. A
 * dj destination that already exists fails the same way, as a rename would
 * replace it. Only after every rename succeeded are the staged files deleted;
 * that runs in a dir this run made, where those causes do not apply. If a
 * delete still fails (an I/O error), the files not yet deleted are renamed
 * back and the error says how many were deleted.
 *
 * A dir inside the root's dir without u+w (a read-only disc dir, e.g. from
 * an archive) gets u+w while gc works, and its mode back afterwards if it
 * still exists. Nothing outside the root's dir is chmodded.
 *
 * The user-immutable flag (uchg: an SMB share's DOS read-only attribute,
 * src/fflags.ts) is cleared first on the files gc renames and on the dirs
 * inside the root's dir that a rename or the cleanup goes through (the root's
 * dir, the files' dirs, a whole-dir root's disc dirs): one stat spawn reads
 * them all, one chflags spawn clears the flagged ones. When gc fails, every
 * one still there gets uchg back (after the modes), so the root is left as it
 * was; when it succeeds, the dirs still there do. The row's `issues` counts
 * the files cleared (`cleared_readonly_flag: <n> file(s)`). No other flag is
 * changed (uappnd, schg and sappnd still fail the rename), and nothing
 * outside the root's dir: a relocated file arrives in the dj zone unflagged.
 *
 * Then, for a whole-dir root, the now-empty disc dirs (junk files included)
 * go; that is cleanup after the files are gone and does not fail the root.
 * The archive and the `.unpacked` dir of an archive-sourced root are not
 * touched: only the root's own files are.
 */
interface GcMove {
  from: string;
  to: string;
  rel: string;
  relocated: boolean;
  kind: GcPath["kind"];
}

/**
 * The files gc disposes of, in order: the sidecar's files (shadows included:
 * all local copies go), then a whole-dir root's artifacts. A file already
 * missing is left out. Audio goes to `destDir` when relocating, everything
 * else into the stage dir. The `gc --dry-run` `paths` list is this list.
 *
 * An artifact is disposed of only when `target` (the library dir) holds an
 * identical file at the same path. Any other one (it arrived after execute,
 * or its copy is missing, short or changed) would be lost: it stays, and is
 * returned in `kept`.
 */
function gcMoves(root: RootRef, plan: PlacePlan, target: string, destDir: string | null): { moves: GcMove[]; kept: string[] } {
  const sc = root.sidecar;
  const stage = join(root.dir, `${GC_STAGE_PREFIX}${sc.id}`); // never walked (walkDirs)
  const moves: GcMove[] = [];
  const kept: string[] = [];
  for (const f of sc.files) {
    const from = join(root.dir, f.path);
    if (present(from)) {
      moves.push({
        from, to: join(destDir ?? stage, f.path), rel: f.path, relocated: destDir !== null,
        kind: f.quality_shadow ? "shadow" : "audio",
      });
    }
  }
  if (!sc.virtual) {
    // Whole-dir root: its artifacts were copied at execute.
    for (const a of plan.artifacts) {
      const from = join(root.dir, a.to);
      if (!present(from)) continue;
      if (sameContent(from, join(target, a.to))) {
        moves.push({ from, to: join(stage, a.to), rel: a.to, relocated: false, kind: "artifact" });
      } else {
        kept.push(a.to);
      }
    }
  }
  return { moves, kept };
}

/** Whether both paths are regular files with the same bytes; false when either cannot be read. */
function sameContent(a: string, b: string): boolean {
  const fds: number[] = [];
  try {
    const st = lstatSync(a);
    const other = lstatSync(b);
    if (!st.isFile() || !other.isFile() || st.size !== other.size) return false;
    fds.push(openSync(a, "r"), openSync(b, "r"));
    const [x, y] = [Buffer.alloc(1 << 20), Buffer.alloc(1 << 20)];
    for (let off = 0; off < st.size;) {
      const want = Math.min(x.length, st.size - off);
      if (!readFull(fds[0]!, x, want, off) || !readFull(fds[1]!, y, want, off)) return false;
      if (x.compare(y, 0, want, 0, want) !== 0) return false;
      off += want;
    }
    return true;
  } catch {
    return false;
  } finally {
    for (const fd of fds) closeSync(fd);
  }
}

/** Read exactly `want` bytes at `off` (one read may return fewer); false at the end of the file. */
function readFull(fd: number, buf: Buffer, want: number, off: number): boolean {
  for (let got = 0; got < want;) {
    const n = readSync(fd, buf, got, want - got, off + got);
    if (n === 0) return false;
    got += n;
  }
  return true;
}

function disposeLocal(root: RootRef, moves: GcMove[], destDir: string | null): { error: JsonError } | { issues: string[] } {
  const sc = root.sidecar;
  const stage = join(root.dir, `${GC_STAGE_PREFIX}${sc.id}`); // never walked (walkDirs)

  let rootReal: string;
  try {
    rootReal = realpathSync(root.dir);
  } catch (e) {
    return { error: { code: "E_VERIFY", msg: `cannot read the root dir (${errCode(e)}); nothing of the root was changed`, path: root.dir } };
  }
  const isKind = (p: string, dir: boolean): boolean => {
    try {
      const st = lstatSync(p);
      return dir ? st.isDirectory() : st.isFile();
    } catch {
      return false;
    }
  };
  let flaggedFiles: string[] = [];
  let flaggedDirs: string[] = [];
  if (moves.length > 0) {
    const files = moves.map((m) => m.from).filter((p) => isKind(p, false) && insideDir(dirname(p), rootReal));
    const dirs = [...new Set([
      root.dir, ...moves.map((m) => dirname(m.from)), ...(sc.virtual ? [] : walkDirs(root.dir).map((e) => e.path)),
    ])].filter((d) => isKind(d, true) && insideDir(d, rootReal));
    const flagged = new Set(immutablePaths([...files, ...dirs]));
    flaggedFiles = files.filter((p) => flagged.has(p));
    flaggedDirs = dirs.filter((d) => flagged.has(d));
    // A clear that fails shows as the rename's EPERM below.
    setImmutable([...flaggedFiles, ...flaggedDirs], false);
  }
  const chmodded: { dir: string; mode: number }[] = [];
  const ensureWritable = (dir: string): void => {
    if (chmodded.some((c) => c.dir === dir) || !insideDir(dir, rootReal)) return;
    try {
      const st = lstatSync(dir);
      if (!st.isDirectory() || st.mode & 0o200) return;
      chmodSync(dir, (st.mode & 0o7777) | 0o200);
      chmodded.push({ dir, mode: st.mode & 0o7777 });
    } catch {
      // the rename below then fails and reports it
    }
  };
  const created: string[] = [];
  const mkdirTracked = (dir: string): void => {
    const missing: string[] = [];
    for (let d = dir; !present(d); d = dirname(d)) missing.push(d);
    if (missing.length === 0) return;
    mkdirSync(dir, { recursive: true });
    created.push(...missing.reverse());
  };
  const done: typeof moves = [];
  /** Rename back what is still staged or relocated; drop the dirs this run created. Returns the files left out. */
  const rollback = (): string[] => {
    const stuck: string[] = [];
    for (const m of [...done].reverse()) {
      try {
        renameSync(m.to, m.from);
      } catch {
        stuck.push(m.to);
      }
    }
    for (const d of [...created].reverse()) {
      try {
        rmdirSync(d);
      } catch {
        // not empty: something could not be renamed back
      }
    }
    return stuck;
  };
  const failure = (verb: string, m: { from: string; rel: string }, why: string, code = "E_VERIFY", deleted = 0) => {
    const stuck = rollback();
    const state = deleted === 0
      ? `nothing of the root was ${destDir ? "moved or deleted" : "deleted"}`
      : `${deleted} staged file(s) were already deleted, the rest renamed back`;
    const left = stuck.length > 0 ? `; renaming back failed for ${stuck.map((p) => `"${p}"`).join(", ")}` : "";
    return { error: { code, msg: `cannot ${verb} "${m.rel}" (${why}); ${state}${left}`, path: m.from } };
  };

  let disposed = false;
  try {
    if (moves.some((m) => !m.relocated)) ensureWritable(root.dir);
    for (const m of moves) ensureWritable(dirname(m.from));
    for (const m of moves) {
      const verb = m.relocated ? "relocate" : "delete";
      if (m.relocated && present(m.to)) return failure(verb, m, `"${m.to}" already exists`, "E_TARGET_EXISTS");
      try {
        mkdirTracked(dirname(m.to));
        renameSync(m.from, m.to);
      } catch (e) {
        return failure(verb, m, errCode(e));
      }
      done.push(m);
    }
    // Every file is staged or relocated: delete the staged ones.
    const staged = moves.filter((x) => !x.relocated);
    for (const [i, m] of staged.entries()) {
      try {
        rmSync(m.to);
      } catch (e) {
        const gone = new Set(staged.slice(0, i).map((x) => x.to));
        done.splice(0, done.length, ...done.filter((x) => !gone.has(x.to)));
        return failure("delete", m, errCode(e), "E_VERIFY", i);
      }
    }
    try {
      rmSync(stage, { recursive: true, force: true });
    } catch {
      // only empty stage dirs are left
    }
    if (!sc.virtual) {
      // Now-empty disc dirs (junk files included); the sidecar stays as a
      // gc_done tombstone in the root's dir.
      for (const e of walkDirs(root.dir)) {
        if (e.path === root.dir) continue;
        try {
          if (readdirSync(e.path).filter((n) => !isJunkFile(n)).length > 0) continue;
          ensureWritable(e.path);
          ensureWritable(dirname(e.path));
          rmSync(e.path, { recursive: true, force: true });
        } catch {
          // an empty dir left behind; the root's files are gone
        }
      }
    }
    disposed = true;
    const n = flaggedFiles.length;
    return { issues: n > 0 ? [`cleared_readonly_flag: ${n} file(s)`] : [] };
  } finally {
    for (const c of chmodded.reverse()) {
      try {
        if (present(c.dir)) chmodSync(c.dir, c.mode);
      } catch {
        // left owner-writable
      }
    }
    // After the modes: a uchg dir cannot be chmodded. The tombstone write
    // that follows a success is unaffected: in a dir that takes no new file
    // it rewrites the existing sidecar in place (writeSidecarFile), which
    // neither the root dir's mode nor its uchg blocks (the sidecar's own uchg
    // and mode: prepareGcBookkeeping).
    setImmutable((disposed ? flaggedDirs : [...flaggedFiles, ...flaggedDirs]).filter(present), true);
  }
}

const errCode = (e: unknown): string =>
  (e as NodeJS.ErrnoException)?.code ?? (e instanceof Error ? e.message : String(e));

/**
 * Check, before disposeLocal moves anything, that gc can write what follows
 * a disposal: the journal line and the gc_done tombstone, which rewrites the
 * sidecar (in place, in a read-only dir). Either failing after the files are gone would leave a
 * disposal with no journal line, or a journal and a sidecar that disagree.
 *
 * The sidecar is inside the root's dir, so gc's scope rules apply: a regular
 * file (lstat; a symlink is left alone) gets uchg cleared (an SMB share's DOS
 * read-only attribute, src/fflags.ts) and u+w added if it lacks them. Then it
 * must open read-write. The journal is outside the root: it is never
 * chmodded or unflagged, only opened for append (not created). Neither check
 * writes anything. On failure the sidecar's mode and flag are restored and
 * the root's error is returned: `E_VERIFY` for the sidecar, `E_NO_JOURNAL`
 * for the journal. On success `restore` does that; cmdGc calls it after the
 * tombstone write, or when the disposal fails.
 */
function prepareGcBookkeeping(
  root: RootRef,
  journalPath: string,
  relocating: boolean,
): { error: JsonError } | { restore: () => void } {
  const path = root.sidecarPath;
  let flagged = false;
  let mode: number | null = null;
  const restore = (): void => {
    try {
      if (mode !== null) chmodSync(path, mode);
    } catch {
      // left owner-writable
    }
    // After the mode: a uchg file cannot be chmodded.
    if (flagged) setImmutable([path], true);
  };
  let isFile = false;
  try {
    isFile = lstatSync(path).isFile();
  } catch {
    // the open below reports it
  }
  if (isFile) {
    flagged = immutablePaths([path]).length > 0;
    // A clear that fails shows as the open's EPERM below.
    if (flagged) setImmutable([path], false);
    try {
      const m = lstatSync(path).mode & 0o7777;
      if (!(m & 0o200)) {
        chmodSync(path, m | 0o200);
        mode = m;
      }
    } catch {
      // the open below reports it
    }
  }
  const opens = (p: string, flags: number): string | null => {
    try {
      closeSync(openSync(p, flags));
      return null;
    } catch (e) {
      return errCode(e);
    }
  };
  const nothing = `nothing of the root was ${relocating ? "moved or deleted" : "deleted"}`;
  const sidecarWhy = opens(path, constants.O_RDWR);
  const journalWhy = sidecarWhy === null ? opens(journalPath, constants.O_WRONLY | constants.O_APPEND) : null;
  if (sidecarWhy === null && journalWhy === null) return { restore };
  restore();
  return sidecarWhy !== null
    ? { error: { code: "E_VERIFY", msg: `cannot write the sidecar (${sidecarWhy}); ${nothing}`, path } }
    : { error: { code: "E_NO_JOURNAL", msg: `cannot append to the journal (${journalWhy}); ${nothing}`, path: journalPath } };
}

export async function cmdGc(args: string[], opts: GcOpts): Promise<CommandResult<GcRow[] | null>> {
  // Doc 03 `gc` semantics: roots or --all; an empty ref list never means
  // every root. Named roots are the whole work set, with or without --all.
  if (args.length === 0 && !opts.all)
    return fail("E_BAD_ARGS", "usage: intake gc <root...>|--all [--age <days>] [--relocate-dj]");
  const cfg = loadP3Config();
  if (!cfg.journal_path) return fail("E_NO_JOURNAL", "structure.yaml journal.path is not configured");
  const tiers = loadAssignConfig().tiers;
  const errors: JsonError[] = [];
  let roots: RootRef[];
  const named = args.length > 0;
  if (named) {
    // Doc 03 legal source statuses: a named root that is not `placed`
    // (`rejected` included) is refused, not skipped.
    roots = [];
    for (const r of rootsFromRefs(args, errors)) {
      if (r.sidecar.status === "placed") roots.push(r);
      else errors.push({ code: "E_BAD_STATUS", msg: `cannot gc from status ${r.sidecar.status}`, path: r.dir });
    }
  } else {
    // --all selects `placed` roots and skips the rest silently.
    roots = allRoots(errors).filter((r) => r.sidecar.status === "placed");
  }
  const data: GcRow[] = [];

  for (const root of roots) {
    // The root's lock, held until the gc_done tombstone; the checks below
    // read the sidecar as it is under the lock. A dry run takes none.
    let lock: LockHandle | null = null;
    // Once the files are gone, an error must say so.
    let disposed = false;
    try {
      lock = lockRoot(root, "gc", opts.dryRun, errors);
      if (!lock) continue;
      // Picked as `placed` by the early read; another process may have moved
      // it on since: refused when named, skipped silently by --all.
      if (root.sidecar.status !== "placed") {
        if (named) errors.push({ code: "E_BAD_STATUS", msg: `cannot gc from status ${root.sidecar.status}`, path: root.dir });
        continue;
      }
      const sc = root.sidecar;
      const placed = sc.placed;
      if (!placed) {
        errors.push({ code: "E_BAD_STATUS", msg: "placed sidecar without placed info", path: root.dir });
        continue;
      }
      if (opts.age != null) {
        const ev = [...sc.history].reverse().find((h) => h.event === "placed");
        const ageDays = ev ? (Date.now() - new Date(ev.ts).getTime()) / 86_400_000 : 0;
        if (ageDays < opts.age) {
          data.push({ id: sc.id, root_path: root.dir, skipped: "too_young" });
          continue;
        }
      }
      if (!targetUnderTierRoot(placed.target_path, tiers)) {
        errors.push({ code: "E_VERIFY", msg: "placed target_path is outside all configured tier roots", path: placed.target_path });
        continue;
      }
      // Re-verify against the journal before touching anything (doc 03).
      const record = findRecord(cfg.journal_path, placed.journal_seq);
      if (!record || record.event !== "placed" || !sameTarget(record.target_path, placed.target_path)) {
        errors.push({ code: "E_NO_JOURNAL", msg: "journal record missing or mismatched", path: root.dir });
        continue;
      }
      const plan = planFiles(root);
      const bad = await verifyTree(placed.target_path, plan.audio);
      if (bad) {
        errors.push({ code: "E_VERIFY", msg: `target re-verification failed: ${bad}`, path: placed.target_path });
        continue;
      }

      const relocate =
        opts.relocateDj && cfg.gc.dj_zone !== null &&
        sc.proposal !== null && cfg.gc.dj_collections.includes(sc.proposal.target_collection);
      const localAudio = sc.files.map((f) => join(root.dir, f.path)); // shadows included: all local copies go
      // Absolute (doc 03 `paths[].to`): loadP3Config resolves dj_zone against the rules folder.
      const destDir = relocate ? resolve(cfg.gc.dj_zone!, basename(placed.target_path)) : null;
      const { moves, kept } = gcMoves(root, plan, placed.target_path, destDir);
      if (opts.dryRun) {
        data.push({
          id: sc.id, root_path: root.dir, dry_run: true,
          action: relocate ? "relocate_dj" : "delete", files: localAudio.length,
          paths: moves.map((m) => ({ path: m.from, kind: m.kind, to: m.relocated ? m.to : null })),
        });
        continue;
      }
      // The journal line and the tombstone must be writable before any file goes.
      const bookkeeping = prepareGcBookkeeping(root, cfg.journal_path, relocate);
      if ("error" in bookkeeping) {
        errors.push(bookkeeping.error);
        continue;
      }
      try {
        const disposal = disposeLocal(root, moves, destDir);
        if ("error" in disposal) {
          errors.push(disposal.error);
          continue;
        }
        disposed = true;
        const event = relocate ? "gc_relocated" : "gc_done";
        appendJournal(cfg.journal_path, {
          seq: nextSeq(cfg.journal_path), ts: isoLocal(), event, sidecar_id: sc.id,
          audio_hashes: plan.audio.map((a) => a.hash), target_path: placed.target_path, cli_version: CLI_VERSION,
        });
        sc.status = "gc_done";
        writeSidecarWithEvent(root, event, false);
        data.push({
          id: sc.id, root_path: root.dir, action: relocate ? "relocate_dj" : "delete", dj_dest: destDir,
          issues: [
            ...disposal.issues,
            ...kept.map((rel) =>
              `kept_local: ${rel} (no identical copy in the library; gc does not visit this folder again, so move or delete it by hand)`),
          ],
        });
      } finally {
        // The sidecar's flag and mode back: after the tombstone, or at once on failure.
        bookkeeping.restore();
      }
    } catch (e) {
      const err = rootError(root, e);
      errors.push(disposed
        ? { ...err, msg: `the local files are gone, but the journal line or the sidecar could not be written (${err.msg}); run gc again to finish` }
        : err);
    } finally {
      lock?.release();
    }
  }
  return finish(data, errors);
}
