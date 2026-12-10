// Release-root resolver, passes 1-4 per docs/intake/intake-01-resolver-spec.md.
// Pure: computes sidecars, never writes or mutates files (writing is the
// caller's job so --dry-run stays trivial).

import { existsSync, readdirSync, realpathSync } from "node:fs";
import { basename, join, relative, resolve } from "node:path";
import { archiveNameCodePage } from "./archive.ts";
import { audioHash, isFlacFallbackIssue } from "./audioHash.ts";
import { albumFromTags, parseDirName } from "./naming.ts";
import { readSnapshot, parseFilename, type AudioSnapshot } from "./tags.ts";
import { readSidecar } from "./sidecar.ts";
import type {
  Cluster, FileRecord, ResolvedRoot, ResolverConfig, Sidecar, Signals, Status, Tier,
} from "./types.ts";
import { CLI_VERSION, NO_REBUILD_STATUSES, RESOLVER_VERSION, SCHEMA_VERSION } from "./types.ts";
import {
  DISC_DIR_RE, decodeDiscInTrack, discNumberFromDirName, ext, fileSetChange, IO_CONCURRENCY, isoLocal, isSidecarName,
  makeId, mapLimit, normAlbum, normKey, round2, sameList, VARIOUS_ARTISTS, walkDirs, type DirEntry,
} from "./util.ts";
import { codePageName, type CodePage } from "./zipnames.ts";

export interface ResolveContext {
  config: ResolverConfig;
  income: { name: string | null; source_type: string; root: string } | null;
  /**
   * Every configured income folder (absolute). None of them is ever a root
   * (doc 03 v1.3 "Income folders"): loose audio at an income folder's top
   * level is not resolved, disc dirs right under it are not merged into it,
   * and an image file at its top level gets no stub.
   */
  incomeRoots: readonly string[];
  /** `scan` (not `resolve`): a kept `new` root whose files changed is rebuilt or flagged (Resolver.grownRoot). */
  refreshGrown: boolean;
  /** income.yaml `archive_code_pages`, as scan used it: the code page choice is made again with it. */
  archiveCodePages: readonly CodePage[];
  force: boolean;
  now: () => Date;
}

/** quality.issues prefix: the archive's entry names were decoded with a code page picked by the tie order. */
const CODE_PAGE_GUESSED_ISSUE = "archive_name_code_page_guessed";

/** An existing sidecar a --force rebuild refused to replace (doc 03). */
export interface BlockedRoot {
  dir: string;
  sidecar_path: string;
  id: string;
  status: Status;
}

/**
 * A kept whole-dir `new` root whose audio files changed, for the caller to
 * record under the root's lock (sidecar.ts recordFilesChanged): `current` is
 * the root's audio paths as found now. The record is set, updated, or (when
 * the files match the sidecar again) cleared.
 */
export interface FilesChange {
  dir: string;
  sidecar_path: string;
  id: string;
  current: string[];
}

/** Resolver.grownRoot's decision for a kept candidate. */
interface GrownRoot {
  rebuild: boolean;
  change: FilesChange;
}

export interface ResolveResult {
  roots: ResolvedRoot[];
  kept: string[]; // dirs with pre-existing sidecars, trusted (no --force) or refused (blocked)
  blocked: BlockedRoot[]; // --force only: sidecars kept because their status forbids a rebuild
  filesChanged: FilesChange[]; // scan only: kept `new` roots whose files changed (or changed back)
}

/** Release position for the internal signals (completeness, shadows, VA check). */
interface Pos {
  disc: number;
  track: number | null;
}

interface CandFile {
  rel: string; // relative to the candidate dir
  abs: string;
  snap: AudioSnapshot;
  hash: string;
  hashIssues: string[];
  shadow: boolean;
  tagDisc: number | null; // disc tag as read (pass 2 fills snap.tags.disc from the disc dir)
  dirDisc: number | null; // disc number of the disc dir the file was merged from
  pos: Pos; // set by setPositions once the candidate's file set is final
}

interface Candidate {
  dir: string;
  files: CandFile[];
  artifactNames: string[]; // non-audio files at the root (and disc dirs)
  discs: { dir: string; disc: number }[] | null;
}

const UNTAGGED = "\u0000untagged";

function clusterKey(f: CandFile): string {
  const aa = normKey(f.snap.tags.albumartist);
  const al = normAlbum(f.snap.tags.album);
  const ar = normKey(f.snap.tags.artist);
  if (aa) return `${aa}|${al}`;
  if (al) return `*|${al}`;
  if (ar) return `${ar}|`;
  return UNTAGGED;
}

function majority<T>(values: (T | null)[]): T | null {
  const counts = new Map<T, number>();
  for (const v of values) if (v != null) counts.set(v, (counts.get(v) ?? 0) + 1);
  let best: T | null = null;
  let n = 0;
  for (const [v, c] of counts) if (c > n) { best = v; n = c; }
  return best;
}

function trackOf(f: CandFile): number | null {
  return f.snap.tags.tracknumber ?? parseFilename(basename(f.rel)).tracknumber;
}

/**
 * Positions over one candidate's file set. The disc encoded in the track
 * number (101.., 201..) is decoded when no file has a disc tag and every file
 * merged from a disc dir decodes to that dir's disc number. Otherwise the disc
 * is the disc tag, else the disc dir, else 1, and the track number is as read.
 * Internal only: the sidecar's files[].tags are not rewritten.
 */
function setPositions(files: CandFile[]): void {
  const decoded = files.some((f) => f.tagDisc != null) ? null : decodeDiscInTrack(files.map(trackOf));
  const agrees = decoded !== null && files.every((f, i) => f.dirDisc == null || f.dirDisc === decoded[i]!.disc);
  files.forEach((f, i) => {
    f.pos = agrees ? decoded[i]! : { disc: f.tagDisc ?? f.dirDisc ?? 1, track: trackOf(f) };
  });
}

/** Lead credit: the album artist, else the artist, without a "feat." guest suffix. */
function creditOf(f: CandFile): string {
  const name = normKey(f.snap.tags.albumartist) || normKey(f.snap.tags.artist);
  return name.replace(/^(.+?)\s*[([]?\s*\b(?:feat\.?|ft\.?|featuring)\s.*$/, "$1").trim();
}

/**
 * One Various Artists release (doc 01): every file carries the same album
 * tag while the album-artist tags disagree; at least three lead credits, none
 * on half the files or more (an artist album with guests stays that artist's);
 * and no (disc, track) position claimed twice, except by copies of the same
 * track (quality shadows). The position check is what keeps two artists'
 * same-titled albums apart. Positions must be set.
 */
function isVaRelease(files: CandFile[]): boolean {
  if (files.length < 3) return false;
  const album = normAlbum(files[0]!.snap.tags.album);
  if (!album || files.some((f) => normAlbum(f.snap.tags.album) !== album)) return false;
  if (new Set(files.map((f) => normKey(f.snap.tags.albumartist)).filter(Boolean)).size < 2) return false;
  const credits = new Map<string, number>();
  for (const f of files) {
    const c = creditOf(f);
    if (!c) return false;
    credits.set(c, (credits.get(c) ?? 0) + 1);
  }
  if (credits.size < 3 || Math.max(...credits.values()) * 2 >= files.length) return false;
  const claimed = new Map<string, string>();
  for (const f of files) {
    if (f.pos.track == null) return false;
    const at = `${f.pos.disc}:${f.pos.track}`;
    const track = `${normKey(f.snap.tags.artist)}|${normKey(f.snap.tags.title)}`;
    const prev = claimed.get(at);
    if (prev !== undefined && prev !== track) return false;
    claimed.set(at, track);
  }
  return true;
}

/** Mark lossy duplicates of lossless tracks as quality shadows (same disc+track). */
function markShadows(files: CandFile[]): void {
  const groups = new Map<string, CandFile[]>();
  for (const f of files) {
    const t = f.pos.track;
    if (t == null) continue;
    const key = `${f.pos.disc}:${t}:${normKey(f.snap.tags.title ?? "")}`;
    const g = groups.get(key) ?? [];
    g.push(f);
    groups.set(key, g);
  }
  for (const g of groups.values()) {
    if (g.length < 2) continue;
    const rank = (f: CandFile) =>
      (f.snap.lossless ? 1_000_000 : 0) +
      (f.snap.bit_depth ?? 0) * 1000 +
      (f.snap.sample_rate ?? 0) / 1000 +
      (f.snap.bitrate ?? 0);
    const primary = g.reduce((a, b) => (rank(b) > rank(a) ? b : a));
    for (const f of g) if (f !== primary) f.shadow = true;
  }
}

/** One root pass 3 lays out for a candidate: a whole-dir root, or a virtual one. */
interface RootPlan {
  files: CandFile[];
  virtual: boolean;
  singles: boolean; // a virtual single-track root
  va: boolean; // a whole-dir root that is one Various Artists release
}

/**
 * Pass 3 for one candidate: the roots it becomes, in emit order. Decided from
 * the tag snapshots and positions alone (no audio_hash), so a caller can
 * see whether a dir would split before reading any file in full.
 * - a merged multi-disc set, or one VA release: one whole-dir root (never
 *   split; a VA release's per-track album artists would split it into
 *   singles);
 * - two or more tagged clusters of two files or more: one virtual root per
 *   cluster, the files left over as virtual singles;
 * - only singletons with two or more distinct tags: a loose-singles dir, one
 *   virtual single per file;
 * - otherwise one whole-dir root.
 */
function planRoots(c: Candidate): RootPlan[] {
  const whole = (va: boolean): RootPlan[] => [{ files: c.files, virtual: false, singles: false, va }];
  const single = (f: CandFile): RootPlan => ({ files: [f], virtual: true, singles: true, va: false });
  const va = isVaRelease(c.files);
  if (c.discs || va) return whole(va);

  const clusters = new Map<string, CandFile[]>();
  for (const f of c.files) {
    const k = clusterKey(f);
    const g = clusters.get(k) ?? [];
    g.push(f);
    clusters.set(k, g);
  }
  const taggedKeys = [...clusters.keys()].filter((k) => k !== UNTAGGED);
  const multi = taggedKeys.filter((k) => clusters.get(k)!.length >= 2);

  if (multi.length > 1) {
    const inMulti = new Set(multi.flatMap((k) => clusters.get(k)!));
    return [
      ...multi.sort().map((k): RootPlan => ({ files: clusters.get(k)!, virtual: true, singles: false, va: false })),
      ...c.files.filter((f) => !inMulti.has(f)).map(single),
    ];
  }
  if (multi.length === 0 && taggedKeys.length >= 2) return c.files.map(single);
  return whole(false);
}

const ART_RE = /^(cover|folder|front)\.(jpe?g|png|gif|webp)$/i;

function artifactScore(names: string[]): number {
  let score = 0;
  const exts = new Set(names.map(ext));
  if (names.some((n) => ART_RE.test(n))) score += 0.5;
  if (exts.has("cue")) score += 0.5;
  if (exts.has("log")) score += 0.25;
  if (exts.has("nfo")) score += 0.25;
  if (exts.has("m3u") || exts.has("m3u8")) score += 0.25;
  return Math.min(1, score);
}

function seqScore(files: CandFile[]): number {
  const byDisc = new Map<number, Set<number>>();
  const countByDisc = new Map<number, number>();
  for (const f of files) {
    const d = f.pos.disc;
    countByDisc.set(d, (countByDisc.get(d) ?? 0) + 1);
    const t = f.pos.track;
    if (t == null || t < 1) continue;
    const s = byDisc.get(d) ?? new Set<number>();
    s.add(t);
    byDisc.set(d, s);
  }
  if (countByDisc.size === 0) return 0;
  let total = 0;
  for (const [d, count] of countByDisc) {
    const tracks = byDisc.get(d) ?? new Set<number>();
    const n = Math.max(count, tracks.size === 0 ? 0 : [...tracks].reduce((m, t) => Math.max(m, t), -Infinity));
    const inRange = [...tracks].filter((t) => t >= 1 && t <= n).length;
    total += n === 0 ? 0 : inRange / n;
  }
  return total / countByDisc.size;
}

function qualityHomog(files: CandFile[]): number {
  if (files.length === 0) return 0;
  const profiles = files.map((f) => `${f.snap.codec}|${f.snap.sample_rate}|${f.snap.bit_depth}`);
  const top = majority(profiles);
  return profiles.filter((p) => p === top).length / files.length;
}

function tierOf(files: CandFile[], cfg: ResolverConfig): { tier: Tier; issues: string[] } {
  const issues: string[] = [];
  const primary = files.filter((f) => !f.shadow);
  if (primary.length === 0) return { tier: "reject", issues: ["no_audio_files"] };
  const isDsd = (f: CandFile) => f.snap.codec === "dsf" || f.snap.codec === "dff";
  const isHires = (f: CandFile) =>
    f.snap.lossless &&
    ((f.snap.bit_depth ?? 0) > cfg.hires.bit_depth_over || (f.snap.sample_rate ?? 0) > cfg.hires.sample_rate_over);
  if (primary.some((f) => isDsd(f) || isHires(f))) return { tier: "uhq", issues };
  if (primary.every((f) => f.snap.lossless)) return { tier: "hq", issues };
  const lossy = primary.filter((f) => !f.snap.lossless);
  if (lossy.every((f) => (f.snap.bitrate ?? 0) >= cfg.lossy_tolerance_kbps)) {
    issues.push("lossy");
    return { tier: "hq", issues };
  }
  issues.push("below_lossy_tolerance");
  return { tier: "reject", issues };
}

function toFileRecord(f: CandFile): FileRecord {
  const rec: FileRecord = {
    path: f.rel,
    audio_hash: f.hash,
    codec: f.snap.codec,
    lossless: f.snap.lossless,
    sample_rate: f.snap.sample_rate,
    bit_depth: f.snap.bit_depth,
    bitrate: f.snap.bitrate,
    duration: f.snap.duration,
    tags: f.snap.tags,
  };
  if (f.shadow) rec.quality_shadow = true;
  return rec;
}

/** A path's real path, or null when it cannot be resolved. */
function realOrNull(p: string): string | null {
  try {
    return realpathSync(p);
  } catch {
    return null;
  }
}

export class Resolver {
  /** The income folders, as given and as real paths (isIncomeRoot). */
  private readonly incomeRootSet: ReadonlySet<string>;

  constructor(private ctx: ResolveContext) {
    const set = new Set<string>();
    for (const p of ctx.incomeRoots) {
      set.add(resolve(p));
      const real = realOrNull(p);
      if (real !== null) set.add(real);
    }
    this.incomeRootSet = set;
  }

  /** Whether `dir` is a configured income folder (compared as given, then by real path). */
  private isIncomeRoot(dir: string): boolean {
    if (this.incomeRootSet.size === 0) return false;
    if (this.incomeRootSet.has(resolve(dir))) return true;
    const real = realOrNull(dir);
    return real !== null && this.incomeRootSet.has(real);
  }

  /** Archive path -> the guessed-code-page issue for its roots, or null. */
  private codePageIssues = new Map<string, string | null>();

  private relFromIncome(dir: string): string {
    const base = this.ctx.income?.root;
    return base ? relative(base, dir) || "." : basename(dir);
  }

  private archiveFor(dir: string): string | null {
    // Inside a <name>.unpacked dir? Reference the original archive, relative
    // to the sidecar's directory.
    const parts = dir.split("/");
    for (let i = parts.length - 1; i >= 0; i--) {
      const seg = parts[i]!;
      if (!seg.endsWith(".unpacked")) continue;
      const container = parts.slice(0, i).join("/");
      const stem = seg.slice(0, -".unpacked".length);
      for (const arcExt of ["zip", "7z", "rar"]) {
        const cand = join(container, `${stem}.${arcExt}`);
        if (existsSync(cand)) return relative(dir, cand);
      }
    }
    return null;
  }

  /**
   * `archive_name_code_page_guessed:cpN` for a root unpacked from an archive
   * whose entry names had no code page better than another: scan broke the
   * tie by order (zipnames.ts chooseCodePage). The choice is made again from
   * the archive with the same `archive_code_pages`, so it is the one scan
   * made; it is read once per archive. Null otherwise.
   */
  private codePageIssue(dir: string, archive: string | null): string | null {
    if (archive === null) return null;
    const abs = resolve(dir, archive);
    let issue = this.codePageIssues.get(abs);
    if (issue === undefined) {
      const choice = archiveNameCodePage(abs, this.ctx.archiveCodePages);
      issue = choice?.by === "order" ? `${CODE_PAGE_GUESSED_ISSUE}:${codePageName(choice.cp)}` : null;
      this.codePageIssues.set(abs, issue);
    }
    return issue;
  }

  private buildSidecar(opts: {
    dir: string;
    files: CandFile[];
    discs: { dir: string; disc: number }[] | null;
    virtual: boolean;
    singles: boolean;
    va?: boolean; // one Various Artists release (isVaRelease)
    artifactNames: string[];
    nameParseSource: string; // dir name used for the name_parse signal
    extraIssues?: string[];
  }): ResolvedRoot {
    const { config } = this.ctx;
    const primary = opts.files.filter((f) => !f.shadow);
    const tagged = primary.filter((f) => clusterKey(f) !== UNTAGGED);
    // A VA release clusters by album alone: its album-artist tags are per track.
    const keyOf = opts.va ? (f: CandFile) => normAlbum(f.snap.tags.album) : clusterKey;

    // Signals
    let signals: Signals;
    const parsed = parseDirName(opts.nameParseSource);
    if (opts.singles) {
      signals = {
        purity: tagged.length > 0 ? 1 : 0,
        seq: 1,
        artifacts: 0,
        name_parse: 0,
        quality_homog: 1,
      };
    } else {
      const keys = tagged.map(keyOf);
      const top = majority(keys);
      signals = {
        purity: primary.length === 0 ? 0 : keys.filter((k) => k === top).length / primary.length,
        seq: seqScore(primary),
        artifacts: opts.virtual ? 0 : artifactScore(opts.artifactNames),
        name_parse: opts.virtual ? 0 : (parsed?.score ?? 0),
        quality_homog: qualityHomog(primary),
      };
    }
    signals = {
      purity: round2(signals.purity),
      seq: round2(signals.seq),
      artifacts: round2(signals.artifacts),
      name_parse: round2(signals.name_parse),
      quality_homog: round2(signals.quality_homog),
    };
    const w = config.weights;
    const confidence = round2(
      signals.purity * w.purity +
        signals.seq * w.seq +
        signals.artifacts * w.artifacts +
        signals.name_parse * w.name_parse +
        signals.quality_homog * w.quality_homog,
    );

    // Cluster display values: tags first, dir-name parse as fallback. A VA
    // release is credited to Various Artists, not to one of its track artists.
    const albumartist =
      (opts.va ? VARIOUS_ARTISTS : null) ??
      majority(primary.map((f) => f.snap.tags.albumartist)) ??
      (new Set(primary.map((f) => normKey(f.snap.tags.artist)).filter(Boolean)).size === 1
        ? majority(primary.map((f) => f.snap.tags.artist))
        : null) ??
      parsed?.artist ??
      null;
    // A scene source token in the tag album ("Album WEB") is dropped only when
    // the dir-name parse confirms the album without it.
    const tagAlbum = majority(primary.map((f) => f.snap.tags.album));
    const album = (tagAlbum != null ? albumFromTags(tagAlbum, parsed) : null) ?? parsed?.album ?? null;

    const resolved = confidence >= config.thresholds.resolved;
    const review = !resolved && confidence >= config.thresholds.review;
    const { tier, issues } = tierOf(opts.files, config);
    for (const f of opts.files) for (const iss of f.hashIssues) if (!issues.includes(iss)) issues.push(iss);
    if (opts.files.some((f) => f.shadow)) {
      const codecs = [...new Set(opts.files.filter((f) => f.shadow).map((f) => f.snap.codec))].sort();
      issues.push(`quality_shadow_set:${codecs.join(",")}`);
    }
    for (const iss of opts.extraIssues ?? []) issues.push(iss);
    const archive = this.archiveFor(opts.dir);
    const codePageIssue = this.codePageIssue(opts.dir, archive);
    if (codePageIssue !== null) issues.push(codePageIssue);

    // An unset-MD5 FLAC that would not decode is keyed by the fsha1 fallback;
    // a decode failure often means a corrupt file, so it must be seen (doc 03).
    // File names decoded with a guessed code page may be garbled.
    const needsReview =
      review || tier === "reject" || opts.singles || confidence < config.thresholds.review ||
      issues.some(isFlacFallbackIssue) || codePageIssue !== null;
    const status = resolved || review ? "resolved" : "new";

    const cluster: Cluster = {
      albumartist,
      album: opts.singles ? null : album,
      confidence,
      needs_review: needsReview,
      signals,
    };

    const rel = this.relFromIncome(opts.dir);
    const idSeed = `${this.ctx.income?.name ?? ""}:${rel}:${opts.virtual ? opts.files.map((f) => f.rel).join(",") : ""}`;
    const id = makeId(idSeed);
    const ts = isoLocal(this.ctx.now());
    const sidecar: Sidecar = {
      schema: SCHEMA_VERSION,
      id,
      resolver_version: RESOLVER_VERSION,
      resolved_at: ts,
      source: {
        income_folder: this.ctx.income?.name ?? null,
        source_type: this.ctx.income?.source_type ?? "unknown",
        archive,
      },
      virtual: opts.virtual,
      files: opts.files.sort((a, b) => a.rel.localeCompare(b.rel)).map(toFileRecord),
      discs: opts.discs,
      cluster,
      quality: { tier_eligible: tier, issues },
      identification: null,
      proposal: null,
      status,
      history: [{ ts, event: status === "resolved" ? "resolved" : "discovered", by: `intake@${CLI_VERSION}` }],
    };
    if (opts.singles) sidecar.singles = true;
    return {
      dir: opts.dir,
      sidecarName: opts.virtual ? `.intake.${id}.json` : ".intake.json",
      sidecar,
    };
  }

  private hasSidecar(dir: string): boolean {
    try {
      return readdirSync(dir).some((n) => n === ".intake.json" || /^\.intake\.[a-z0-9_]+\.json$/i.test(n));
    } catch {
      return false;
    }
  }

  /**
   * The sidecars in `dir` whose status forbids a --force rebuild (doc 03 "Legal
   * source statuses": placing, placed, gc_done). An unreadable sidecar is not
   * one of them; --force replaces it as before.
   */
  private noRebuild(dir: string): BlockedRoot[] {
    let names: string[];
    try {
      names = readdirSync(dir).filter(isSidecarName).sort();
    } catch {
      return [];
    }
    const out: BlockedRoot[] = [];
    for (const n of names) {
      const sc = readSidecar(join(dir, n));
      if (sc && NO_REBUILD_STATUSES.has(sc.status)) out.push({ dir, sidecar_path: join(dir, n), id: sc.id, status: sc.status });
    }
    return out;
  }

  async resolveTree(target: string): Promise<ResolveResult> {
    const entries = walkDirs(target);
    const byPath = new Map(entries.map((e) => [e.path, e]));
    const roots: ResolvedRoot[] = [];
    const kept: string[] = [];
    const blocked: BlockedRoot[] = [];
    const filesChanged: FilesChange[] = [];

    // Whether a dir's existing sidecars stay as they are: always without
    // --force; with --force only when one of them may not be rebuilt. Such a
    // dir is kept whole, its other sidecars included: a rebuild of the rest
    // could re-cluster files the placed root owns.
    const keepDir = (dir: string): boolean => {
      if (!this.hasSidecar(dir)) return false;
      if (!this.ctx.force) return true;
      const refused = this.noRebuild(dir);
      for (const b of refused) {
        if (!blocked.some((x) => x.sidecar_path === b.sidecar_path)) blocked.push(b);
      }
      return refused.length > 0;
    };

    // Pass 1 — candidates: dirs directly containing audio. Snapshots (tag
    // headers) are needed here for the pass-2 merge decisions; audio_hash
    // (a full-file read) is deferred to emit time so a directory that already
    // has a sidecar — kept below without --force — is never re-hashed.
    // An income folder is never a candidate: loose audio at its top level is
    // not resolved (doc 03 v1.3 "Income folders").
    let candidates: Candidate[] = [];
    for (const e of entries) {
      if (e.audioFiles.length === 0 || this.isIncomeRoot(e.path)) continue;
      const files: CandFile[] = await mapLimit(e.audioFiles, IO_CONCURRENCY, async (name) => {
        const abs = join(e.path, name);
        const snap = await readSnapshot(abs);
        return {
          rel: name, abs, snap, hash: "", hashIssues: [], shadow: false,
          tagDisc: snap.tags.disc, dirDisc: null, pos: { disc: 1, track: null },
        };
      });
      candidates.push({ dir: e.path, files, artifactNames: [...e.otherFiles], discs: null });
    }

    // Pass 2 — merge disc-named sibling candidates into their parent.
    const byDir = new Map(candidates.map((c) => [c.dir, c]));
    const mergedAway = new Set<string>();
    const parents = new Map<string, Candidate[]>();
    for (const c of candidates) {
      const name = basename(c.dir);
      if (!DISC_DIR_RE.test(name)) continue;
      const parent = c.dir.slice(0, -(name.length + 1));
      if (!byPath.has(parent)) continue; // parent outside the walk
      if (this.isIncomeRoot(parent)) continue; // disc dirs right under an income folder stay roots of their own
      const list = parents.get(parent) ?? [];
      list.push(c);
      parents.set(parent, list);
    }
    for (const [parent, children] of parents) {
      children.sort((a, b) => a.dir.localeCompare(b.dir));
      const discs = children.map((c, i) => ({
        dir: basename(c.dir),
        disc: discNumberFromDirName(basename(c.dir)) ?? majority(c.files.map((f) => f.snap.tags.disc)) ?? i + 1,
      }));
      // The children's files as the merged root holds them: path under the
      // disc dir, disc tag filled from the dir when the file has none.
      const childFiles = children.map((c, i) => {
        const { dir, disc } = discs[i]!;
        return c.files.map((f): CandFile => ({
          ...f,
          rel: `${dir}/${f.rel}`,
          dirDisc: disc,
          snap: { ...f.snap, tags: { ...f.snap.tags, disc: f.snap.tags.disc ?? disc } },
        }));
      });
      const parentCand = byDir.get(parent);

      const clusters = children.map((c) => {
        const tagged = c.files.filter((f) => clusterKey(f) !== UNTAGGED);
        return tagged.length > 0 ? majority(tagged.map(clusterKey)) : null;
      });
      const allUntagged = clusters.every((k) => k === null);
      const oneCluster = !allUntagged && new Set(clusters.filter(Boolean)).size === 1 && !clusters.includes(null);
      const parentParses = parseDirName(basename(parent)) !== null;
      if (!(oneCluster || (allUntagged && parentParses))) {
        // Per-track album artists split the clusters; one VA release still merges.
        const all = [...(parentCand?.files ?? []), ...childFiles.flat()];
        setPositions(all);
        if (!isVaRelease(all)) continue;
      }

      const merged: Candidate = parentCand ?? {
        dir: parent,
        files: [],
        artifactNames: [...(byPath.get(parent)?.otherFiles ?? [])],
        discs: null,
      };
      merged.discs = discs;
      children.forEach((c, i) => {
        merged.files.push(...childFiles[i]!);
        merged.artifactNames.push(...c.artifactNames);
        mergedAway.add(c.dir);
      });
      if (!parentCand) candidates.push(merged);
    }
    candidates = candidates.filter((c) => !mergedAway.has(c.dir));
    for (const c of candidates) setPositions(c.files);

    // Passes 3 + 4 per candidate.
    for (const c of candidates) {
      let grown: GrownRoot | null = null;
      if (keepDir(c.dir)) {
        // scan only (doc 03 v1.3 "A new root that grew"): a whole-dir `new`
        // root whose audio files changed is rebuilt when nothing was decided
        // on it yet, else kept and flagged.
        grown = this.ctx.refreshGrown && !this.ctx.force ? this.grownRoot(c) : null;
        if (grown === null || !grown.rebuild) {
          kept.push(c.dir);
          if (grown !== null) filesChanged.push(grown.change);
          continue;
        }
      }
      const plan = planRoots(c);
      if (grown !== null && !(plan.length === 1 && !plan[0]!.virtual)) {
        // Rebuilt in place only as one whole-dir root, so its id and history
        // carry over; a tree that now splits into virtual roots is kept and
        // flagged instead. The plan needs no audio_hash, so a root kept here
        // is never read in full, however often scan sees it.
        kept.push(c.dir);
        filesChanged.push(grown.change);
        continue;
      }
      await this.emitCandidate(c, plan, roots);
      if (grown !== null) roots.at(-1)!.grown = true;
    }

    // Edge case: iso / bin+cue images are flagged, never unpacked. Not at an
    // income folder's top level: the stub's root would be the income folder.
    for (const e of entries) {
      if (this.isIncomeRoot(e.path)) continue;
      for (const name of e.otherFiles) {
        const x = ext(name);
        const isIso = x === "iso" || (x === "bin" && e.otherFiles.some((n) => ext(n) === "cue"));
        if (!isIso) continue;
        if (keepDir(e.path)) {
          if (!kept.includes(e.path)) kept.push(e.path);
          continue;
        }
        const root = this.buildIsoSidecar(e, name);
        roots.push(root);
      }
    }

    return { roots, kept, blocked, filesChanged };
  }

  /**
   * Doc 03 v1.3 "A new root that grew", for a candidate whose dir keeps its
   * sidecars. Applies only when that dir's one sidecar is a whole-dir
   * `.intake.json` in status `new`. Its audio files have changed when the
   * paths the resolver finds now (relative to the root: disc dirs and
   * quality shadows included) differ, as a set, from the sidecar's
   * `files[].path`. Then:
   * - no identification and no proposal: rebuild (`rebuild: true`);
   * - otherwise: keep it, and record the change (`change`), unless the
   *   sidecar already records this very change.
   * Unchanged files with a recorded change: the record is cleared (`change`
   * with nothing added or removed). Null when nothing is to be done.
   */
  private grownRoot(c: Candidate): GrownRoot | null {
    let names: string[];
    try {
      names = readdirSync(c.dir).filter(isSidecarName);
    } catch {
      return null;
    }
    if (names.length !== 1 || names[0] !== ".intake.json") return null;
    const sidecarPath = join(c.dir, ".intake.json");
    const sc = readSidecar(sidecarPath);
    if (!sc || sc.virtual || sc.status !== "new") return null;
    const current = c.files.map((f) => f.rel);
    const diff = fileSetChange(sc.files.map((f) => f.path), current);
    const change: FilesChange = { dir: c.dir, sidecar_path: sidecarPath, id: sc.id, current };
    if (diff.added.length === 0 && diff.removed.length === 0) {
      return sc.files_changed ? { rebuild: false, change } : null;
    }
    if (!sc.identification && !sc.proposal) return { rebuild: true, change };
    const rec = sc.files_changed;
    if (rec && sameList(rec.added, diff.added) && sameList(rec.removed, diff.removed) && sc.cluster.needs_review) return null;
    return { rebuild: false, change };
  }

  /** Pass 4 for one candidate: hash its files, then emit the roots `plan` lays out into `roots`. */
  private async emitCandidate(c: Candidate, plan: RootPlan[], roots: ResolvedRoot[]): Promise<void> {
    // Emit-time hashing: only candidates that actually produce a sidecar are
    // read in full (deferred from pass 1). Merged-parent candidates carry the
    // disc children's files, so this covers them too.
    const unhashed = c.files.filter((f) => !f.hash);
    const hashes = await mapLimit(unhashed, IO_CONCURRENCY, (f) => audioHash(f.abs));
    unhashed.forEach((f, i) => {
      f.hash = hashes[i]!.hash;
      f.hashIssues = hashes[i]!.issues;
    });
    markShadows(c.files);
    for (const p of plan) {
      roots.push(
        this.buildSidecar(
          p.virtual
            ? { dir: c.dir, files: p.files, discs: null, virtual: true, singles: p.singles, artifactNames: [], nameParseSource: "" }
            : { dir: c.dir, files: p.files, discs: c.discs, virtual: false, singles: false, va: p.va, artifactNames: c.artifactNames, nameParseSource: basename(c.dir) },
        ),
      );
    }
  }

  private buildIsoSidecar(e: DirEntry, name: string): ResolvedRoot {
    const parsed = parseDirName(name.replace(/\.[^.]+$/, ""));
    const ts = isoLocal(this.ctx.now());
    const rel = this.relFromIncome(join(e.path, name));
    const id = makeId(`${this.ctx.income?.name ?? ""}:${rel}:iso`);
    const sidecar: Sidecar = {
      schema: SCHEMA_VERSION,
      id,
      resolver_version: RESOLVER_VERSION,
      resolved_at: ts,
      source: {
        income_folder: this.ctx.income?.name ?? null,
        source_type: this.ctx.income?.source_type ?? "unknown",
        archive: name,
      },
      virtual: true,
      files: [],
      discs: null,
      cluster: {
        albumartist: parsed?.artist ?? null,
        album: parsed?.album ?? null,
        confidence: 0,
        needs_review: true,
        signals: { purity: 0, seq: 0, artifacts: 0, name_parse: parsed?.score ?? 0, quality_homog: 0 },
      },
      quality: { tier_eligible: "reject", issues: ["iso_needs_manual_unpack"] },
      identification: null,
      proposal: null,
      status: "new",
      history: [{ ts, event: "discovered", by: `intake@${CLI_VERSION}` }],
    };
    return { dir: e.path, sidecarName: `.intake.${id}.json`, sidecar };
  }
}
