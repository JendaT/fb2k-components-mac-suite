// Sidecar schema v1 and resolver types, per docs/intake/intake-01-resolver-spec.md
// (status lifecycle and audio_hash per docs/intake/intake-03-contract-spec.md).

import type { TagField } from "./tagio.ts";

export const SCHEMA_VERSION = 1;
export const RESOLVER_VERSION = "0.2.0";
/** CLI semver (doc 03 Versioning): `intake version` and journal records. */
export const CLI_VERSION = "0.6.0";

export type Status =
  | "new"
  | "resolved"
  | "proposed"
  | "approved"
  | "placing"
  | "placed"
  | "gc_done"
  | "rejected";

/**
 * Doc 03 "Legal source statuses": nothing has reached the library yet. The
 * legal sources of `identify` and `assign`.
 */
export const PRE_LIBRARY_STATUSES: ReadonlySet<Status> = new Set<Status>(["new", "resolved", "proposed", "approved"]);

/**
 * Doc 03 "Legal source statuses": a rebuild (`resolve --force`, and `scan
 * --force`, which resolves the same way) is refused on these, since it would
 * drop the placement record and its journal link.
 */
export const NO_REBUILD_STATUSES: ReadonlySet<Status> = new Set<Status>(["placing", "placed", "gc_done"]);

export type Tier = "uhq" | "hq" | "reject";

export interface TagSnapshot {
  albumartist: string | null;
  artist: string | null;
  album: string | null;
  title: string | null;
  tracknumber: number | null;
  disc: number | null;
  date: string | null;
}

export interface FileRecord {
  path: string; // relative to the sidecar's directory
  audio_hash: string;
  codec: string;
  lossless: boolean;
  sample_rate: number | null;
  bit_depth: number | null;
  bitrate: number | null; // kbps, lossy only
  duration: number | null; // seconds
  tags: TagSnapshot;
  quality_shadow?: true;
}

export interface Signals {
  purity: number;
  seq: number;
  artifacts: number;
  name_parse: number;
  quality_homog: number;
}

export interface Cluster {
  albumartist: string | null;
  album: string | null;
  confidence: number;
  needs_review: boolean;
  signals: Signals;
}

export interface HistoryEvent {
  ts: string;
  event: string;
  by: string;
  reason?: string; // `rejected` entries only, when `intake reject --reason` was given
}

// ---- identification (doc 02, identify stage) ------------------------------

export interface IdentCandidate {
  source: "discogs" | "mb";
  release_id: string | null;
  artist: string | null;
  album: string | null;
  year: string | null;
  label: string | null;
  catno: string | null;
  distance: number | null;
  track_mapping: Record<string, string> | null;
}

/**
 * One file's MusicBrainz track in the beets shim's release mode (beets'
 * item -> track assignment). `file` is the file as passed (relative to the
 * root), `artist` the credit as printed, `track_id` the recording MBID
 * (MUSICBRAINZ_TRACKID), `length` in seconds.
 */
export interface MbReleaseTrack {
  file: string;
  title: string | null;
  artist: string | null;
  disc: number | null;
  track: number | null;
  length: number | null;
  track_id: string | null;
  release_track_id: string | null;
}

/** Another MusicBrainz candidate of a `--release search` run; null where beets lacks a value. */
export interface MbReleaseAlternative {
  release_id: string | null;
  distance: number | null;
  title: string | null;
  date: string | null;
  country: string | null;
  format: string | null;
  catno: string | null;
  track_count: number | null;
}

/**
 * A MusicBrainz release from the shim's release mode: album fields, the
 * tracks of the matched files, the files beets matched to no track, the
 * distance, and (search mode only, else empty) up to 3 alternatives.
 * Dates are YYYY[-MM[-DD]]; `artist` is the artist credit as printed.
 */
export interface MbRelease {
  release_id: string | null;
  artist: string | null;
  album: string | null;
  date: string | null;
  original_date: string | null;
  label: string | null;
  catno: string | null;
  country: string | null;
  media: string | null;
  albumdisambig: string | null;
  track_count: number | null;
  artist_id: string | null;
  tracks: MbReleaseTrack[];
  unmatched_files: string[];
  distance: number | null;
  alternatives: MbReleaseAlternative[];
}

export type IdentStatus = "fast_path" | "shim" | "unconfirmed" | "unidentified";

export interface Identification {
  status: IdentStatus;
  source: "discogs" | "mb" | null;
  release_id: string | null;
  artist: string | null;
  album: string | null;
  year: string | null;
  label: string | null;
  catno: string | null;
  styles: string[];
  genres: string[];
  distance: number | null;
  grammar: string | null; // which folder-name grammar matched (fast path)
  candidates: IdentCandidate[] | null; // top 3 when ambiguous
  identified_at: string;
  /**
   * Each evidence source that failed, e.g. `discogs_unreachable` or the beets
   * shim's error text (`beets_unavailable`, `shim_unavailable`), so an
   * `unconfirmed` status is not read as checked and not found. Present only
   * when non-empty.
   */
  issues?: string[];
}

// ---- proposal (doc 02, assign stage) ---------------------------------------

export interface RankedFolder {
  collection: string;
  score: number;
  evidence: {
    artist_prior: number;
    label_prior: number;
    similar_vote: number;
    style_hint: number;
  };
}

export type StructureSlot = "artist" | "releases" | "compilations" | "singles";

export interface Proposal {
  engine_version: string;
  ranked: RankedFolder[];
  target_collection: string;
  confidence: number;
  margin: number;
  target_path: string | null; // null when no target can be built (assign.noTargetReason)
  structure_slot: StructureSlot | null; // null when target_path is null, except "singles" (pending slot, doc 02)
  assigned_by: "engine" | "user";
  alternates_shown: boolean;
  /**
   * Doc 02 "Existing library folders": the artist's existing releases in
   * `[Releases]` or loose in the collection that this placement makes belong
   * in an artist folder, relative to the tier root. Present only when
   * non-empty; nothing is moved. Not part of the `status` summary.
   */
  restructure_candidates?: string[];
}

// ---- tag choices (tag plan step 8, "Where changes are applied": Before placement) ----

/** Where a chosen value came from: a source's candidate, or a value the user typed. */
export type TagChoiceSource = "mb" | "discogs" | "canonical" | "user";

/** One file's change: `expect` is the value the dialog showed for that file. */
export interface TrackTagChange {
  /** Relative to the root dir (the same path after placement). */
  path: string;
  field: TagField;
  value: string[];
  source: TagChoiceSource;
  expect: string[];
}

/**
 * An album-level change, kept album-level so the folder-name rule sees it.
 * `expect` is the album's current list as the dialog showed it, one entry
 * per distinct value with the files holding it. At store time the paths
 * covered every non-shadow file exactly once; the files skipped then
 * (conflict, not writable) and the files that keep their album ID are left
 * out, so the stored entries name exactly the files the change is written to.
 */
export interface AlbumTagChange {
  path: null;
  field: TagField;
  value: string[];
  source: TagChoiceSource;
  expect: { value: string[]; paths: string[] }[];
}

export type TagChange = TrackTagChange | AlbumTagChange;

/** A sidecar's stored tag choices (`intake tag-apply` before placement; written at execute). */
export interface TagChoices {
  made_at: string;
  /** "user": a choices file (the dialog); "all-better": `--all-better`. */
  by: "user" | "all-better";
  /** The releases the dialog showed (or the comparison used, for --all-better). */
  releases: { mb: string | null; discogs: string | null };
  /** When execute wrote the choices to the library copies; null until then. */
  applied_at: string | null;
  /** Set by an identify that changed the identification's release; the values are kept. */
  stale?: true;
  /**
   * Set at execute's `placing` write: the undo record the placement writes
   * for these choices (src/undo.ts), so `execute --resume` can finish it.
   * Null once placed when nothing was changed, or after a failed execute.
   */
  undo_id?: string | null;
  changes: TagChange[];
}

export interface Sidecar {
  schema: typeof SCHEMA_VERSION;
  id: string;
  resolver_version: string;
  resolved_at: string;
  source: {
    income_folder: string | null;
    source_type: string;
    archive: string | null;
  };
  virtual: boolean;
  singles?: true;
  files: FileRecord[];
  discs: { dir: string; disc: number }[] | null;
  cluster: Cluster;
  quality: { tier_eligible: Tier; issues: string[] };
  identification: Identification | null;
  proposal: Proposal | null;
  placed?: PlacedInfo;
  status: Status;
  history: HistoryEvent[];
  /** Additive (tag plan, doc 01 item): absent when there are none. */
  tag_choices?: TagChoices;
  /**
   * Additive (amendment 004 item 18, doc 01): set by `scan` on a kept `new`
   * whole-dir root whose audio files no longer match `files[]` and which has
   * an identification or a proposal. Absent otherwise; a rebuild drops it.
   */
  files_changed?: FilesChanged;
  /**
   * Additive (amendment 004 item 20, doc 01): the last engine assignment
   * (`assign`, or `propose` running it) found no assignment evidence for this
   * root, which has no proposal. Removed when a proposal is written; a
   * rebuild drops it. Behind the status summary's `placement_blocker:
   * "no_collection"`.
   */
  no_evidence?: NoEvidence;
}

/** The engine assignment that found no evidence: when, and which command ran it. */
export interface NoEvidence {
  at: string;
  by: "assign" | "propose";
}

/** The audio files a `new` root gained and lost since its sidecar (paths relative to the root). */
export interface FilesChanged {
  at: string;
  added: string[];
  removed: string[];
}


// ---- execute / gc (doc 03 protocol) -----------------------------------------

export interface PlacedInfo {
  target_path: string;
  verified: boolean;
  journal_seq: number;
}

export interface JournalRecord {
  seq: number;
  ts: string;
  event: string; // placed | gc_done | gc_relocated | retagged | retag_undone
  sidecar_id: string;
  audio_hashes: string[];
  target_path: string;
  cli_version: string;
  /**
   * Additive (src/undo.ts): on `placed` (an execute that wrote tag choices)
   * and `retagged` (a library tag write), the id of the undo record that
   * undoes the write; on `retag_undone`, the id of the record undone.
   */
  undo_id?: string;
  /** Additive, on `retag_undone`: the undo record of the undo's own write (undoing it re-applies the change). */
  redo_id?: string;
  /** Additive, on `retagged` and `retag_undone`: the number of field changes written (file, field pairs). */
  tag_changes?: number;
}

export interface P3Config {
  journal_path: string | null;
  gc: { dj_zone: string | null; dj_collections: string[] };
}

// A resolved root before sidecar serialization.
export interface ResolvedRoot {
  dir: string; // absolute path of the directory holding the sidecar
  sidecarName: string; // ".intake.json" or ".intake.<id>.json"
  sidecar: Sidecar;
  /** `scan`: rebuilds the existing sidecar of a grown `new` root (doc 03 v1.3), keeping its id and history. */
  grown?: true;
}

export interface IncomeFolder {
  name: string;
  path: string;
  source_type: string;
}

export interface ResolverConfig {
  weights: Signals;
  thresholds: { resolved: number; review: number };
  lossy_tolerance_kbps: number;
  hires: { bit_depth_over: number; sample_rate_over: number };
}

export interface TierDef {
  root: string;
  gate: string;
  growth: string;
}

export interface AssignConfig {
  weights: { artist: number; label: number; similar: number; style: number };
  short_circuit: { min_releases: number; confidence: number };
  needs_review: { confidence: number; margin: number };
  shim_accept_distance: number;
  /** Time limit on one beets shim run, in seconds (a finite number > 0). */
  shim_timeout_s: number;
  naming: {
    release: string; // template with {artist} {year} {album} {label} {catno}
    release_no_label: string;
  };
  tiers: Record<string, TierDef>; // "music.uhq" | "music.hq" | ...
}

export interface JsonError {
  code: string;
  msg: string;
  path: string | null;
}

/** `E_NO_RULES` (doc 03 "Error surfaces", amendment 005): which rules folder was looked at, and what is in it. */
export interface NoRulesError extends JsonError {
  code: "E_NO_RULES";
  /** `path`, the rules folder in use, is an existing directory. */
  path_exists: boolean;
  /** The rules files in it (config.ts rulesFilesIn). */
  found: string[];
}

export interface Envelope {
  ok: boolean;
  data: unknown;
  errors: JsonError[];
}
