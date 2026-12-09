// Status summary fields derived from a sidecar at `status` time (doc 03 v1.3,
// amendment 004 item 20): placement_blocker, quality.summary and
// review_signals. Read-only: nothing here writes, and a rules file that
// cannot be used only narrows what is derived (statusContext).

import { assignInputOf, noTargetCode, type NoTargetCode } from "./assign.ts";
import { isFlacFallbackIssue } from "./audioHash.ts";
import { DEFAULT_ASSIGN_CONFIG, DEFAULT_CONFIG, loadAssignConfig, loadConfig } from "./config.ts";
import { folderNameInput } from "./tagchoices.ts";
import type { AssignConfig, FileRecord, ResolverConfig, Sidecar, TierDef } from "./types.ts";
import { PRE_LIBRARY_STATUSES } from "./types.ts";

/** What the derivations read besides the sidecar: structure.yaml's values. */
export interface SummaryContext {
  /** Resolver thresholds: `low_confidence`. */
  thresholds: ResolverConfig["thresholds"];
  /** assign.needs_review limits: `assign_low_confidence`, `assign_low_margin`. */
  assignReview: AssignConfig["needs_review"];
  /** Configured tiers; null when unknown (no `tier_unconfigured` then). */
  tiers: Record<string, TierDef> | null;
}

/** The built-in defaults, tiers unknown: what summarize() uses without a context. */
export const DEFAULT_SUMMARY_CONTEXT: SummaryContext = {
  thresholds: DEFAULT_CONFIG.thresholds,
  assignReview: DEFAULT_ASSIGN_CONFIG.needs_review,
  tiers: null,
};

/**
 * The context for one `status` run, from structure.yaml. `status` must not
 * fail on that file (doc 03 v1.3: only a broken income.yaml fails it), so a
 * structure.yaml that cannot be used, whether it does not parse, holds a
 * value the CLI refuses or cannot be read at all (EACCES, EIO, a directory),
 * gives the defaults with the tiers unknown.
 */
export function statusContext(): SummaryContext {
  const ctx: SummaryContext = { ...DEFAULT_SUMMARY_CONTEXT };
  try {
    ctx.thresholds = loadConfig().thresholds;
  } catch {
    // the default thresholds
  }
  try {
    const assign = loadAssignConfig();
    ctx.assignReview = assign.needs_review;
    ctx.tiers = assign.tiers;
  } catch {
    // the default limits, tiers unknown
  }
  return ctx;
}

/** Doc 03 v1.3 `placement_blocker` values (an open vocabulary). */
export type PlacementBlocker = "no_collection" | NoTargetCode;

/**
 * Why a root that has not reached the library cannot be placed, or null when
 * nothing is known to stop it (doc 03 v1.3, amendment 004 item 20):
 * - `singles_slot`, `tier_reject`, `tier_unconfigured`: from the sidecar and
 *   the tiers alone, with or without a proposal (no collection choice
 *   changes them);
 * - `no_collection`: no proposal, and the last engine assignment found no
 *   evidence (`no_evidence` in the sidecar, doc 01);
 * - `naming_failed`: a proposal without a target whose folder name cannot be
 *   built (no artist or album, after the album tag choices).
 * A proposal without a target for which a target can be built now gives
 * null: `propose` rebuilds the target from the library.
 */
export function placementBlocker(sc: Sidecar, ctx: SummaryContext): PlacementBlocker | null {
  if (!PRE_LIBRARY_STATUSES.has(sc.status)) return null;
  const code = noTargetCode(folderNameInput(assignInputOf(sc), sc.tag_choices), ctx.tiers);
  if (code === "singles_slot" || code === "tier_reject" || code === "tier_unconfigured") return code;
  if (!sc.proposal) return sc.no_evidence ? "no_collection" : null;
  return sc.proposal.target_path ? null : code;
}

/** Distinct values in order, joined with an en dash when they span a range. */
function range(values: (number | null)[], fmt: (n: number) => string): string | null {
  const v = [...new Set(values.filter((x): x is number => x !== null))].sort((a, b) => a - b);
  if (v.length === 0) return null;
  return v.length === 1 ? fmt(v[0]!) : `${fmt(v[0]!)}–${fmt(v.at(-1)!)}`;
}

const khz = (hz: number): string => String(Math.round(hz / 100) / 10);

/** "FLAC 16-bit/44.1 kHz" or "MP3 320 kbps" for files of one kind. */
function formatGroup(files: FileRecord[], lossless: boolean): string {
  const codecs = [...new Set(files.map((f) => f.codec.toUpperCase()))].join("+");
  if (lossless) {
    const depth = range(files.map((f) => f.bit_depth), String);
    const rate = range(files.map((f) => f.sample_rate), khz);
    const spec = [depth && `${depth}-bit`, rate && `${rate} kHz`].filter(Boolean).join("/");
    return spec ? `${codecs} ${spec}` : codecs;
  }
  const kbps = range(files.map((f) => f.bitrate), String);
  return kbps ? `${codecs} ${kbps} kbps` : codecs;
}

/**
 * `quality.summary`: one readable line, e.g. "FLAC 24-bit/96 kHz", "MP3 128
 * kbps, below the lossy tolerance", "FLAC 16-bit/44.1 kHz, 3 lower-quality
 * copies". Over the primary files; quality shadows are counted.
 */
export function qualitySummary(sc: Sidecar): string {
  const issues = sc.quality.issues;
  if (sc.files.length === 0) {
    return issues.includes("iso_needs_manual_unpack") ? "disc image, needs a manual unpack" : "no audio files";
  }
  const primary = sc.files.filter((f) => !f.quality_shadow);
  const parts: string[] = [];
  const lossless = primary.filter((f) => f.lossless);
  const lossy = primary.filter((f) => !f.lossless);
  if (lossless.length > 0) parts.push(formatGroup(lossless, true));
  if (lossy.length > 0) parts.push(formatGroup(lossy, false));
  let line = parts.length > 0 ? parts.join(" + ") : "no primary audio files";
  const shadows = sc.files.length - primary.length;
  if (shadows > 0) line += `, ${shadows} lower-quality ${shadows === 1 ? "copy" : "copies"}`;
  if (issues.includes("below_lossy_tolerance")) line += ", below the lossy tolerance";
  return line;
}

/** The quality.issues prefix of a guessed archive code page (resolver.ts). */
const CODE_PAGE_GUESSED = "archive_name_code_page_guessed";

/**
 * `review_signals`: why the root needs review now, derived from the sidecar
 * (doc 03 v1.3; the vocabulary is listed in doc 02). `[]` when `needs_review`
 * is false, and when it is set but none of its reasons holds any more (the
 * flag is sticky). In this order:
 * - `files_changed`: scan recorded that a `new` root's audio files changed;
 * - `low_confidence`: the cluster confidence is below the resolver's
 *   `resolved` threshold (not for singles or disc images);
 * - `tier_reject`: the quality tier is `reject` (not for disc images);
 * - `singles`: a singles root not yet identified;
 * - `iso_needs_manual_unpack`: a disc image intake does not unpack;
 * - `flac_decoder_missing`, `flac_decode_failed`: an unset-MD5 FLAC keyed by
 *   whole-file SHA1 (doc 01);
 * - `archive_name_code_page_guessed`: the archive's entry names were decoded
 *   with a code page picked by the tie order;
 * - `identification_unconfirmed`, `unidentified`: the identification's
 *   status;
 * - `assign_low_confidence`, `assign_low_margin`: an engine proposal below
 *   assign.needs_review's confidence or margin.
 */
export function reviewSignals(sc: Sidecar, ctx: SummaryContext): string[] {
  if (!sc.cluster.needs_review) return [];
  const out: string[] = [];
  const issues = sc.quality.issues;
  const image = sc.files.length === 0;
  if (sc.files_changed) out.push("files_changed");
  if (!image && !sc.singles && sc.cluster.confidence < ctx.thresholds.resolved) out.push("low_confidence");
  if (!image && sc.quality.tier_eligible === "reject") out.push("tier_reject");
  if (sc.singles && !sc.identification) out.push("singles");
  if (issues.includes("iso_needs_manual_unpack")) out.push("iso_needs_manual_unpack");
  for (const iss of issues) if (isFlacFallbackIssue(iss) && !out.includes(iss)) out.push(iss);
  if (issues.some((i) => i.startsWith(CODE_PAGE_GUESSED))) out.push(CODE_PAGE_GUESSED);
  const ident = sc.identification?.status;
  if (ident === "unconfirmed") out.push("identification_unconfirmed");
  if (ident === "unidentified") out.push("unidentified");
  const p = sc.proposal;
  if (p && p.assigned_by === "engine") {
    if (p.confidence < ctx.assignReview.confidence) out.push("assign_low_confidence");
    if (p.margin < ctx.assignReview.margin) out.push("assign_low_margin");
  }
  return out;
}
