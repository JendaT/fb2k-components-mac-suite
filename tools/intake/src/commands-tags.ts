// `intake tags` (tag plan step 7): a release's current tags next to what
// MusicBrainz, Discogs and the canonical spelling list have for it, field by
// field and track by track, each difference with a hint (src/hints.ts).
//
// Read-only: no lock, no sidecar or journal write, nothing written in the
// release or root dir. Only the MusicBrainz and Discogs caches are written.
// Not in doc 03 yet: dispatched only behind the developer switch
// INTAKE_DEV_COMMANDS (cli.ts) until amendment 004 adopts the shape.
//
// `intake tags (<id|root>... | --release-dir <abs>) [--offline] [--refresh]
//  [--mb <id>] [--discogs <id>] --json`
// - Addressing: src/address.ts. Sources: src/tagsources.ts.
// - `data` is one entry per release (the plan's "JSON contract"):
//   - `sources`: current (label `tidal` when any file has a Tidal marker),
//     mb and discogs when they gave a release (also with `release_id: null`
//     when a search found hits but none passed its checks: for mb a weak
//     match, issue `mb_weak_match`; for discogs `discogs_release_not_found`,
//     or `discogs_weak_match` when a hit's artist or title did not match;
//     so the alternatives can be shown),
//     canonical when the list gave a candidate. mb carries `search`
//     (additive, flagged for amendment 004): true when its release is a
//     search hit, false for `--mb` or the identification's; with
//     `distance`, it says whether apply-all takes its rows
//     (commands-tagapply);
//   - `alignment`: {mb, discogs}, "none" for an absent source;
//   - `album`: every ALBUM_FIELDS field, `current` the distinct values with
//     the files holding each (in file order);
//   - `tracks`: every file with every TRACK_FIELDS field; files a source
//     did not align get no candidates from it;
//   - `not_writable` and each track's `writable` (tagio.ts
//     notWritableReason); `choices`: the sidecar's stored tag choices
//     (tag-apply before placement), null without; `issues` per release;
//   - `undo`: a library release's undo records (its album's dir of the undo
//     store, by its sidecar id: undo.ts), newest first, {undo_id, ts,
//     tag_changes, state} (libwrite.ts undoSummaries); [] before placement;
//   - the issue `recovery_pending` when a library release has an
//     interrupted tag write (a temp dir in the release dir, or a pending
//     undo record of the album: libwrite.ts owedRecovery). `tags` never
//     recovers it: only tag-apply does, under the lock. `write_in_progress`
//     instead when the album's lock, read without taking it, has a live
//     `tag-apply` holder: the write is running, not interrupted
//     (libwrite.ts recoveryIssue).
// - Candidates (hints.ts judge, then withAgreement), in the order mb,
//   discogs, canonical. A candidate equal to the current value gives no
//   row. A track's candidate is judged with the file's ID3v2.3 flag (tag_io
//   id3_version); an album candidate is judged against each distinct
//   current value (separately for ID3v2.3 files and others) and the
//   judgements combined, so it is worse when it is worse for any file.
// - ID fields (MUSICBRAINZ_ALBUMID, MUSICBRAINZ_TRACKID, DISCOGS_RELEASE_ID)
//   get a candidate only for files where they are empty
//   (ID_FIELDS_FILL_ONLY, question 5).
// - DISCNUMBER on a single-disc release: a source's candidate that would
//   only fill an empty DISCNUMBER is not offered when, for that source,
//   every aligned track has disc 1 (or none) and no file sits in a disc
//   subdir (FILL_DISCNUMBER_SINGLE_DISC). A file that has a DISCNUMBER
//   still gets the source's value, judged as any other change.
// - Canonical: for ARTIST and ALBUMARTIST, the spelling list's form of the
//   current value; when the current value is empty, of the first source's
//   candidate. An album candidate needs every non-empty value to map to
//   the same spelling.
// - Errors per release (E_TAG_WRITER when tag_io cannot run, and the
//   addressing errors) go to `errors`; the other releases are still listed
//   (exit 1), as for every multi-root command.

import { join } from "node:path";
import type { AlignFile } from "./align.ts";
import { resolveReleases, type AddressDeps, type Release } from "./address.ts";
import { finish, type CommandResult, type CommonOpts } from "./commands.ts";
import { loadAssignConfig, loadP3Config, rulesDir } from "./config.ts";
import { discogsClient, loadDiscogsToken, type CacheMode, type DiscogsClientOptions, type TokenLookup } from "./discogs.ts";
import {
  candidateValue, combineJudgements, ID_FIELDS, judge, withAgreement, type CandidateSource, type Hint, type Judgement, type Reason,
} from "./hints.ts";
import { readJournal } from "./journal.ts";
import { journalSeqs, recoveryIssue, undoSummaries, type UndoSummary } from "./libwrite.ts";
import { shimCommand, subprocessShim, type ShimReleaseProvider } from "./providers.ts";
import { loadArtistSpelling, type ArtistSpelling } from "./rules.ts";
import {
  ALBUM_FIELDS, notWritableReason, subprocessTagIo, TagIoError, TRACK_FIELDS, type NotWritableReason, type TagField, type TagIoClient,
  type TagReadFile,
} from "./tagio.ts";
import {
  CANONICAL_FIELDS, canonicalize, discogsSource, mbSource, type Alternative, type DiscogsQuery, type FieldValues, type SourceRelease,
} from "./tagsources.ts";
import type { JsonError, Status, TagChoices } from "./types.ts";
import { listUndoRecords } from "./undo.ts";
import { cacheDir, discNumberFromDirName } from "./util.ts";

/**
 * Question 5, working default: the ID fields are offered only to fill a
 * file's empty value, never to change an existing id.
 */
export const ID_FIELDS_FILL_ONLY = true;

/**
 * Working default (the user may still flip it): false, so a single-disc
 * release gets no DISCNUMBER=1 fill. Both sources give disc 1 for every
 * single-disc release, and apply-all would stamp it on nearly every album.
 * compareRelease's `fillDiscnumberSingleDisc` option defaults to it.
 */
export const FILL_DISCNUMBER_SINGLE_DISC = false;

const MBID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const DISCOGS_ID_RE = /^[1-9]\d{0,15}$/;

const USAGE = "usage: intake tags (<id|root>... | --release-dir <abs>) [--offline] [--refresh] [--mb <id>] [--discogs <id>] --json";

export interface TagsOpts extends CommonOpts {
  offline: boolean;
  refresh: boolean;
  mb: string | null;
  discogs: string | null;
  releaseDir: string | null;
}

export interface TagsDeps extends AddressDeps {
  tagIo?: TagIoClient;
  /** The shim's release mode; default subprocessShim. null: beets unavailable. */
  shim?: ShimReleaseProvider | null;
  /** Default loadDiscogsToken(). */
  discogsToken?: TokenLookup;
  /** Client options besides the token and the mode (a stub fetch, the clock). */
  discogsClient?: Omit<DiscogsClientOptions, "token" | "mode">;
  /** The cache root (mb/, and discogs/ unless discogsClient.cacheDir says otherwise); default cacheDir(). */
  cacheDir?: string;
  /** Epoch ms, for the MusicBrainz cache; default Date.now. */
  now?: () => number;
}

// ---- output shapes ----------------------------------------------------------------

export interface TagsCandidate {
  source: CandidateSource;
  value: string[];
  hint: Hint;
  reasons: Reason[];
  agree: CandidateSource[];
}

export interface AlbumField {
  field: TagField;
  /** The alias most files read the field from; null when no file has it. */
  alias: string | null;
  current: { value: string[]; paths: string[] }[];
  candidates: TagsCandidate[];
}

export interface TrackField {
  field: TagField;
  alias: string | null;
  current: string[];
  candidates: TagsCandidate[];
}

export interface TrackRow {
  path: string;
  disc: number | null;
  track: number | null;
  writable: boolean;
  fields: TrackField[];
}

export type TagsSource =
  | { key: "current"; label: "tidal" | null }
  | { key: "mb"; release_id: string | null; distance: number | null; search: boolean; alternatives: Alternative[] }
  | { key: "discogs"; release_id: string | null; alternatives: Alternative[] }
  | { key: "canonical" };

export interface TagsRelease {
  id: string | null;
  root_path: string | null;
  release_dir: string | null;
  status: Status | null;
  files_from: "income" | "library";
  sources: TagsSource[];
  alignment: { mb: SourceRelease["alignment"]; discogs: SourceRelease["alignment"] };
  album: AlbumField[];
  tracks: TrackRow[];
  not_writable: { path: string; reason: NotWritableReason }[];
  /** The sidecar's stored tag choices (tag-apply before placement), with `stale` when set; null without. */
  choices: TagChoices | null;
  undo: UndoSummary[];
  issues: string[];
}

// ---- helpers -------------------------------------------------------------------------

function fail(code: string, msg: string): CommandResult<null> {
  return { data: null, errors: [{ code, msg, path: null }], exitCode: 2 };
}

const nfcKey = (values: readonly string[]): string => JSON.stringify(values.map((v) => v.normalize("NFC")));

/** A TRACKNUMBER/DISCNUMBER value's number, or null. */
function numberOf(values: readonly string[]): number | null {
  const m = values[0]?.match(/^\s*(\d+)\s*(?:\/.*)?$/);
  return m ? Number(m[1]) : null;
}

/** The most common non-empty first value (ties: the first in file order), or null. */
function majority(values: readonly string[][]): string | null {
  const counts = new Map<string, number>();
  for (const v of values) {
    const s = v[0]?.trim();
    if (s) counts.set(s, (counts.get(s) ?? 0) + 1);
  }
  let best: string | null = null;
  let n = 0;
  for (const [s, c] of counts) if (c > n) [best, n] = [s, c];
  return best;
}

/** The candidate rows of one field: each source's value (placeholders dropped) judged by `judgeFn`. */
function candidateRows(
  field: TagField,
  values: readonly [CandidateSource, string[] | undefined][],
  judgeFn: (candidate: string[]) => Judgement | null,
): TagsCandidate[] {
  const rows: Omit<TagsCandidate, "agree">[] = [];
  for (const [source, raw] of values) {
    const value = raw ? candidateValue(field, raw) : null;
    if (!value) continue;
    const j = judgeFn(value);
    if (j) rows.push({ source, value, hint: j.hint, reasons: j.reasons });
  }
  return withAgreement(field, rows);
}

interface FileState {
  path: string;
  read: TagReadFile;
  values: (field: TagField) => string[];
  v23: boolean;
}

// ---- the command ----------------------------------------------------------------------

export async function cmdTags(args: string[], opts: TagsOpts, deps: TagsDeps = {}): Promise<CommandResult<TagsRelease[] | null>> {
  if (args.length === 0 && opts.releaseDir === null) return fail("E_BAD_ARGS", USAGE);
  if (opts.offline && opts.refresh) return fail("E_BAD_ARGS", "--offline and --refresh exclude each other");
  const bad = releaseIdProblem(opts);
  if (bad) return fail("E_BAD_ARGS", bad);
  const switching = opts.mb !== null || opts.discogs !== null;
  if (switching && args.length > 1) return fail("E_BAD_ARGS", "--mb and --discogs take exactly one release");

  // A malformed spelling list fails the command (RulesError: E_BAD_RULES).
  const compare = comparator(opts, deps);
  const errors: JsonError[] = [];
  const releases = await resolveReleases(args, { releaseDir: opts.releaseDir, offline: opts.offline }, errors, deps);
  if (switching && releases.length > 1) return fail("E_BAD_ARGS", "--mb and --discogs take exactly one release (this ref names several)");

  const rows: TagsRelease[] = [];
  let seqs: Map<string, number> | null = null;
  for (const release of releases) {
    const row = await compare(release, errors);
    if (!row) continue;
    if (release.files_from === "library") {
      // The album's dir of the undo store; the journal read once (journal.path is configured: the release was found through it).
      const journalPath = loadP3Config().journal_path!;
      seqs ??= journalSeqs(readJournal(journalPath));
      const records = listUndoRecords(journalPath, release.id);
      row.undo = undoSummaries(records, seqs);
      const issue = recoveryIssue(release.release_dir!, release.id ?? release.record?.sidecar_id ?? null, records);
      if (issue) row.issues.push(issue);
    }
    rows.push(row);
  }
  return finish(rows, errors);
}

/** Why `--mb`/`--discogs` are refused (E_BAD_ARGS), or null. */
export function releaseIdProblem(opts: { mb: string | null; discogs: string | null }): string | null {
  if (opts.mb !== null && !MBID_RE.test(opts.mb)) return `--mb takes a MusicBrainz release id (a UUID): ${opts.mb}`;
  if (opts.discogs !== null && !DISCOGS_ID_RE.test(opts.discogs)) return `--discogs takes a Discogs release id (a positive integer): ${opts.discogs}`;
  return null;
}

export interface ComparisonOptions {
  offline: boolean;
  refresh: boolean;
  mb: string | null;
  discogs: string | null;
}

/**
 * The comparison `tags` builds, as a function of one release (also
 * `tag-apply --all-better`'s input). Loads the spelling list now (a
 * malformed one throws RulesError: E_BAD_RULES); the shim, the Discogs
 * client and the caches are shared by every call. A release whose files
 * tag_io cannot read gives null, with E_TAG_WRITER pushed to `errors`.
 */
export function comparator(
  opts: ComparisonOptions,
  deps: TagsDeps,
): (release: Release, errors: JsonError[]) => Promise<TagsRelease | null> {
  const rdir = rulesDir();
  const spelling: ArtistSpelling = rdir ? loadArtistSpelling(rdir) : { canonical: [] };
  const mode: CacheMode = opts.offline ? "offline" : opts.refresh ? "refresh" : "normal";
  const root = deps.cacheDir ?? cacheDir();
  const tagIo = deps.tagIo ?? subprocessTagIo();
  let shim: ShimReleaseProvider | null | undefined = deps.shim;
  const getShim = () => (shim === undefined ? (shim = subprocessShim(shimCommand(), loadAssignConfig().shim_timeout_s * 1000)) : shim);
  const token = deps.discogsToken ?? loadDiscogsToken();
  const discogs = token.token !== null
    ? discogsClient({ ...deps.discogsClient, cacheDir: deps.discogsClient?.cacheDir ?? root, token: token.token, mode })
    : null;
  const tokenIssue = token.token === null ? token.issue : null;
  const mbCache = { dir: join(root, "mb", "release"), now: deps.now ?? Date.now };

  return async (release, errors) => {
    let reads: TagReadFile[];
    try {
      reads = (await tagIo.read(release.base_dir, release.files.map((f) => f.path))).files;
    } catch (e) {
      if (!(e instanceof TagIoError)) throw e;
      errors.push({ code: "E_TAG_WRITER", msg: `the tag I/O helper failed: ${e.message}`, path: release.base_dir });
      return null;
    }
    const issues: string[] = [];
    const files = fileStates(release, reads);
    const alignFiles = alignInput(release, files);
    const mb = await mbSource(
      { baseDir: release.base_dir, files: release.files, identification: release.sidecar?.identification ?? null, mb: opts.mb, mode },
      opts.offline ? null : getShim(),
      mbCache,
      issues,
    );
    const dg = await discogsSource(
      { files: alignFiles, identification: release.sidecar?.identification ?? null, discogs: opts.discogs, query: discogsQuery(release, files) },
      discogs,
      tokenIssue,
      issues,
    );
    return compareRelease(release, reads, mb, dg, spelling, issues);
  };
}

/** Each release file with what tag_io read (a file missing from the reply reads as unreadable). */
function fileStates(release: Release, reads: readonly TagReadFile[]): FileState[] {
  const byPath = new Map(reads.map((r) => [r.path, r]));
  return release.files.map((f) => {
    const read: TagReadFile = byPath.get(f.path) ?? {
      path: f.path, format: null, fields: null, refused: null, id3_version: null, tidal: false, error: "unreadable", detail: "not in the reply",
    };
    return { path: f.path, read, values: (field) => read.fields?.[field]?.values ?? [], v23: read.id3_version === 3 };
  });
}

/** What alignment reads: the current tags, and the sidecar's durations where there is one. */
function alignInput(release: Release, files: readonly FileState[]): AlignFile[] {
  const durations = new Map((release.sidecar?.files ?? []).map((f) => [f.path, f.duration]));
  return files.map((f) => ({
    path: f.path,
    duration: durations.get(f.path) ?? null,
    tags: { tracknumber: numberOf(f.values("TRACKNUMBER")), disc: numberOf(f.values("DISCNUMBER")), title: f.values("TITLE")[0] ?? null },
  }));
}

/**
 * The Discogs search and its checks: the identification, else the sidecar's
 * cluster (artist and album), else the current tags' most common values.
 */
function discogsQuery(release: Release, files: readonly FileState[]): DiscogsQuery {
  const ident = release.sidecar?.identification ?? null;
  const cluster = release.sidecar?.cluster ?? null;
  const common = (field: TagField) => majority(files.map((f) => f.values(field)));
  return {
    artist: ident?.artist ?? cluster?.albumartist ?? common("ALBUMARTIST") ?? common("ARTIST"),
    album: ident?.album ?? cluster?.album ?? common("ALBUM"),
    catno: ident?.catno ?? common("CATALOGNUMBER"),
    year: ident?.year ?? common("DATE"),
  };
}

export interface CompareOptions {
  /** Offer a DISCNUMBER fill on a single-disc release; default FILL_DISCNUMBER_SINGLE_DISC. */
  fillDiscnumberSingleDisc?: boolean;
}

/** A file in a disc subdir (`cd2/`, `Disc 1/`: util discNumberFromDirName) anywhere in its relative path. */
const inDiscDir = (path: string): boolean => path.split("/").slice(0, -1).some((d) => discNumberFromDirName(d) !== null);

/**
 * The release has one disc as `src` sees it: every aligned track's
 * DISCNUMBER is 1 or absent, and no file sits in a disc subdir.
 */
function singleDisc(src: SourceRelease, paths: readonly string[]): boolean {
  if (paths.some(inDiscDir)) return false;
  for (const values of src.tracks.values()) {
    const disc = values.DISCNUMBER;
    if (disc !== undefined && numberOf(disc) !== 1) return false;
  }
  return true;
}

/**
 * One release's comparison (see the header) from what tag_io read and the
 * sources' releases (null when absent); `issues` becomes the entry's.
 */
export function compareRelease(
  release: Release,
  reads: readonly TagReadFile[],
  mb: SourceRelease | null,
  dg: SourceRelease | null,
  spelling: ArtistSpelling,
  issues: string[],
  opts: CompareOptions = {},
): TagsRelease {
  const files = fileStates(release, reads);
  let canonicalUsed = false;
  const sourceValues = (field: TagField, pick: (s: SourceRelease) => FieldValues | undefined): [CandidateSource, string[] | undefined][] => [
    ["mb", mb ? pick(mb)?.[field] : undefined],
    ["discogs", dg ? pick(dg)?.[field] : undefined],
  ];
  const fillOnly = (field: TagField) => ID_FIELDS_FILL_ONLY && ID_FIELDS.has(field);
  const paths = files.map((f) => f.path);
  const fillDisc = opts.fillDiscnumberSingleDisc ?? FILL_DISCNUMBER_SINGLE_DISC;
  /** Sources whose DISCNUMBER fills are held back (see the header). */
  const noDiscFill = new Set<CandidateSource>();
  if (!fillDisc) {
    if (mb && singleDisc(mb, paths)) noDiscFill.add("mb");
    if (dg && singleDisc(dg, paths)) noDiscFill.add("discogs");
  }

  // -- album --
  const album: AlbumField[] = ALBUM_FIELDS.map((field) => {
    const groups = new Map<string, { value: string[]; paths: string[]; v23: Set<boolean> }>();
    const aliases = new Map<string, number>();
    for (const f of files) {
      const value = f.values(field);
      const key = nfcKey(value);
      const g = groups.get(key) ?? { value, paths: [], v23: new Set<boolean>() };
      g.paths.push(f.path);
      g.v23.add(f.v23);
      groups.set(key, g);
      const alias = f.read.fields?.[field]?.alias;
      if (alias) aliases.set(alias, (aliases.get(alias) ?? 0) + 1);
    }
    let alias: string | null = null;
    let most = 0;
    for (const [a, c] of aliases) if (c > most) [alias, most] = [a, c];
    const all = [...groups.values()];
    const judged = fillOnly(field) ? all.filter((g) => g.value.length === 0) : all;
    const judgeAlbum = (cand: string[]) =>
      combineJudgements(judged.flatMap((g) => [...g.v23].map((v23) => judge(field, g.value, cand, { id3v23: v23 }))));
    const values = sourceValues(field, (s) => s.album);
    if (CANONICAL_FIELDS.has(field)) {
      const canon = albumCanonical(spelling, all.map((g) => g.value), values);
      values.push(["canonical", canon ?? undefined]);
    }
    const candidates = candidateRows(field, values, judgeAlbum);
    if (candidates.some((c) => c.source === "canonical")) canonicalUsed = true;
    return { field, alias, current: all.map((g) => ({ value: g.value, paths: g.paths })), candidates };
  });

  // -- tracks --
  const notWritable: TagsRelease["not_writable"] = [];
  const tracks: TrackRow[] = files.map((f, i) => {
    const reason = notWritableReason(release.files[i]!.audio_hash, f.read);
    if (reason) notWritable.push({ path: f.path, reason });
    const fields: TrackField[] = TRACK_FIELDS.map((field) => {
      const current = f.values(field);
      let values = sourceValues(field, (s) => s.tracks.get(f.path));
      if (field === "DISCNUMBER" && current.every((v) => v.trim() === ""))
        values = values.map(([source, v]) => [source, noDiscFill.has(source) ? undefined : v]);
      if (CANONICAL_FIELDS.has(field)) {
        const base = current.length > 0 ? current : values.find(([, v]) => v && v.length > 0)?.[1];
        const canon = base ? canonicalize(spelling, base) : null;
        values.push(["canonical", canon?.matched ? canon.value : undefined]);
      }
      const judgeTrack = (cand: string[]) => (fillOnly(field) && current.length > 0 ? null : judge(field, current, cand, { id3v23: f.v23 }));
      const candidates = candidateRows(field, values, judgeTrack);
      if (candidates.some((c) => c.source === "canonical")) canonicalUsed = true;
      return { field, alias: f.read.fields?.[field]?.alias ?? null, current, candidates };
    });
    return {
      path: f.path, disc: numberOf(f.values("DISCNUMBER")), track: numberOf(f.values("TRACKNUMBER")), writable: reason === null, fields,
    };
  });

  const sources: TagsSource[] = [{ key: "current", label: files.some((f) => f.read.tidal) ? "tidal" : null }];
  if (mb) sources.push({ key: "mb", release_id: mb.release_id, distance: mb.distance, search: mb.search, alternatives: mb.alternatives });
  if (dg) sources.push({ key: "discogs", release_id: dg.release_id, alternatives: dg.alternatives });
  if (canonicalUsed) sources.push({ key: "canonical" });

  return {
    id: release.id,
    root_path: release.root_path,
    release_dir: release.release_dir,
    status: release.status,
    files_from: release.files_from,
    sources,
    alignment: { mb: mb?.alignment ?? "none", discogs: dg?.alignment ?? "none" },
    album,
    tracks,
    not_writable: notWritable,
    choices: release.sidecar?.tag_choices ?? null,
    undo: [],
    issues,
  };
}

/**
 * The album's canonical candidate: every non-empty current value mapped to
 * one spelling (at least one of them through the list); with no current
 * value, the first source candidate's spelling. Null when there is none.
 */
function albumCanonical(
  spelling: ArtistSpelling,
  current: readonly string[][],
  sources: readonly [CandidateSource, string[] | undefined][],
): string[] | null {
  const set = current.filter((v) => v.length > 0);
  if (set.length === 0) {
    const base = sources.find(([, v]) => v && v.length > 0)?.[1];
    const c = base ? canonicalize(spelling, base) : null;
    return c?.matched ? c.value : null;
  }
  const mapped = set.map((v) => canonicalize(spelling, v));
  if (!mapped.some((m) => m.matched)) return null;
  const distinct = new Set(mapped.map((m) => nfcKey(m.value)));
  return distinct.size === 1 ? mapped[0]!.value : null;
}
