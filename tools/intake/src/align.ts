// Track alignment (tag plan, "Track alignment"): which Discogs or MusicBrainz
// track each of a release's files is, so the tag comparison can offer
// per-track candidates. Pure: no I/O. The caller passes the release's files
// with quality shadows already removed.
//
// Discogs (alignDiscogs):
// - The tracklist is flattened: `heading` rows are skipped, an `index`
//   row's `sub_tracks` count as tracks (the index row itself does not).
// - Each track gets a (disc, track) key from its position (discogsTracks,
//   parsePosition):
//   - `1`, `01`: track 1 (disc as below); `1-3`, `1.1`: disc 1, track 3 / 1;
//     `CD2-05` (also DVD, Disc, Disk; separator -, ., : or a space): disc 2,
//     track 5.
//   - Vinyl `A1`, `B2`, `A` (one side letter, optional number and sub-letter
//     such as `B2a`): the sides are numbered in tracklist order across the
//     whole release, all on disc 1: A1, A2, B1 -> tracks 1, 2, 3. Multi-LP
//     sides (C, D, ...) continue the count on disc 1 (C1 after B2 is track
//     5), not one disc per LP: files of a vinyl release (rips, or the
//     digital edition) are nearly always numbered 1..n without a disc split.
//     Files that do carry one disc per LP miss the positional match and are
//     aligned by title and duration instead, which still gives "full" when
//     every file and track pair up.
//   - A position without a disc number takes the disc of the track before
//     it (1 at the start). A sub-track's `3.1` or `3a` numbers it under its
//     index track, not a disc: it takes the disc of the index row (else the
//     track before) and no track number of its own.
//   - The numbers are used as they are when every track has one and no two
//     tracks share a key. Otherwise (vinyl sides, sub-tracks, unparsed or
//     repeated positions) each disc's tracks are numbered 1, 2, 3 in
//     tracklist order.
// - A file's (disc, track) is the resolver's rule (resolver.ts setPositions):
//   the tags, else the path; the disc encoded in the track number (101, 201)
//   is decoded when no file has a disc tag and the disc dirs agree. Disc:
//   the disc tag, else the nearest disc dir in the path (`cd2/`, util
//   discNumberFromDirName), else 1. Track: the track tag, else the leading
//   number of the file name, else none. A file without a track number has
//   no position and can only be matched by title.
// - Full alignment: as many files as tracks, and every file's (disc, track)
//   is exactly one track's.
// - Otherwise greedy matching: every (file, track) pair whose title
//   skeletons are similar enough (titleSimilarity >= MIN_TITLE_SIMILARITY),
//   and whose durations are within DURATION_TOLERANCE_S where both are
//   known, best first: higher similarity, then the smaller duration gap,
//   then a pair whose positions agree, then input order. A file's title is
//   its title tag, else its name without the track number and extension.
// - The result is "full" when every file and every track are paired,
//   "partial" when some are, "none" when nothing is. A count mismatch is
//   never "full". Unpaired files map to null.
//
// MusicBrainz (alignMb): beets' own item -> track mapping from the shim's
// release mode (`tracks` keyed by file, `unmatched_files`), in the same shape.

import { basename } from "node:path";
import type { DiscogsTrack } from "./discogs.ts";
import { skeleton } from "./fold.ts";
import { parseFilename } from "./tags.ts";
import type { MbRelease, MbReleaseTrack } from "./types.ts";
import { decodeDiscInTrack, discNumberFromDirName } from "./util.ts";

/** Greedy matching accepts a pair within this many seconds, where both durations are known. */
export const DURATION_TOLERANCE_S = 3;

/** Greedy matching accepts a pair whose titles are at least this similar (titleSimilarity). */
export const MIN_TITLE_SIMILARITY = 0.6;

export type AlignmentValue = "full" | "partial" | "none";

export interface TrackAlignment<T> {
  alignment: AlignmentValue;
  /** Each file's path -> its track, or null when it has none; in input order. */
  tracks: Map<string, T | null>;
}

/** What alignment reads from a file: a subset of FileRecord, so sidecar files pass as they are. */
export interface AlignFile {
  path: string;
  /** Seconds. */
  duration: number | null;
  tags: { tracknumber: number | null; disc: number | null; title: string | null };
}

/** A Discogs track with its alignment key. */
export interface AlignedDiscogsTrack {
  disc: number;
  track: number;
  /** The position as Discogs writes it. */
  position: string;
  title: string;
  /** Seconds, or null when Discogs gives none. */
  duration: number | null;
  /** The Discogs row: a track, or an index track's sub-track. */
  entry: DiscogsTrack;
}

/** A parsed Discogs position: a number (with the disc when the position names one) or a vinyl side. */
export type ParsedPosition = { kind: "number"; disc: number | null; track: number } | { kind: "side"; side: string };

const PLAIN_RE = /^0*(\d+)$/;
const DISC_TRACK_RE = /^0*(\d+)\s*([-.])\s*0*(\d+)$/;
const MEDIUM_RE = /^(?:cd|dvd|disc|disk)\s*0*(\d+)\s*[-.:\s]\s*0*(\d+)$/i;
const SIDE_RE = /^([A-Z])(?:\d+)?(?:[a-z]|\.\d+|\.[a-z])?$/;

/**
 * A Discogs position (see the header), or null when it is none of the forms:
 * the track then has no number of its own and is counted in tracklist order.
 */
export function parsePosition(position: string): ParsedPosition | null {
  const p = position.trim();
  let m = p.match(PLAIN_RE);
  if (m) return { kind: "number", disc: null, track: Number(m[1]) };
  m = p.match(DISC_TRACK_RE);
  if (m) return { kind: "number", disc: Number(m[1]), track: Number(m[3]) };
  m = p.match(MEDIUM_RE);
  if (m) return { kind: "number", disc: Number(m[1]), track: Number(m[2]) };
  m = p.match(SIDE_RE);
  if (m) return { kind: "side", side: m[1]! };
  return null;
}

/** A Discogs duration ("m:ss" or "h:mm:ss") in seconds, or null. */
export function parseDuration(d: string | null): number | null {
  const m = d?.trim().match(/^(?:(\d+):)?(\d+):(\d{1,2})$/);
  if (!m) return null;
  return Number(m[1] ?? 0) * 3600 + Number(m[2]) * 60 + Number(m[3]);
}

/** The tracklist's tracks with their (disc, track) keys (see the header), in tracklist order. */
export function discogsTracks(tracklist: readonly DiscogsTrack[]): AlignedDiscogsTrack[] {
  const items: { entry: DiscogsTrack; disc: number; track: number | null }[] = [];
  let prevDisc = 1;
  const add = (entry: DiscogsTrack, parsed: ParsedPosition | null): void => {
    const num = parsed?.kind === "number" ? parsed : null;
    if (num?.disc != null) prevDisc = num.disc;
    items.push({ entry, disc: prevDisc, track: num ? num.track : null });
  };
  for (const row of tracklist) {
    if (row.type === "heading") continue;
    if (row.type !== "index") {
      add(row, parsePosition(row.position));
      continue;
    }
    const own = parsePosition(row.position);
    if (own?.kind === "number" && own.disc != null) prevDisc = own.disc;
    for (const sub of row.sub_tracks) {
      if (sub.type === "heading") continue;
      const parsed = parsePosition(sub.position);
      // `3.1` under an index track numbers the sub-track, not disc 3.
      const dotted = parsed?.kind === "number" && parsed.disc !== null && DISC_TRACK_RE.exec(sub.position.trim())?.[2] === ".";
      add(sub, dotted ? null : parsed);
    }
  }
  const keys = new Set(items.map((x) => `${x.disc}:${x.track}`));
  const numbered = items.every((x) => x.track !== null) && keys.size === items.length;
  const counters = new Map<number, number>();
  return items.map((x) => {
    let track = x.track;
    if (!numbered) {
      track = (counters.get(x.disc) ?? 0) + 1;
      counters.set(x.disc, track);
    }
    return {
      disc: x.disc,
      track: track!,
      position: x.entry.position,
      title: x.entry.title,
      duration: parseDuration(x.entry.duration),
      entry: x.entry,
    };
  });
}

interface FilePos {
  disc: number;
  track: number | null;
  title: string;
  duration: number | null;
}

/** A file name's leading track number and its title part. */
function fromName(path: string): { track: number | null; title: string } {
  const name = basename(path);
  const parsed = parseFilename(name);
  if (parsed.tracknumber !== null) return { track: parsed.tracknumber, title: parsed.title ?? "" };
  const m = name.replace(/\.[^.]+$/, "").match(/^(\d{1,3})\s+(\S.*)$/);
  return m ? { track: Number(m[1]), title: m[2]! } : { track: null, title: parsed.title ?? "" };
}

/** The disc number of the nearest disc dir in a relative path, or null. */
function discFromPath(path: string): number | null {
  const dirs = path.split("/").slice(0, -1);
  for (let i = dirs.length - 1; i >= 0; i--) {
    const n = discNumberFromDirName(dirs[i]!);
    if (n !== null) return n;
  }
  return null;
}

/** Each file's (disc, track), title and duration (see the header). */
function filePositions(files: readonly AlignFile[]): FilePos[] {
  const names = files.map((f) => fromName(f.path));
  const dirDiscs = files.map((f) => discFromPath(f.path));
  const tracks = files.map((f, i) => f.tags.tracknumber ?? names[i]!.track);
  let decoded = files.some((f) => f.tags.disc != null) ? null : decodeDiscInTrack(tracks);
  if (decoded && !dirDiscs.every((d, i) => d === null || d === decoded![i]!.disc)) decoded = null;
  return files.map((f, i) => ({
    ...(decoded ? decoded[i]! : { disc: f.tags.disc ?? dirDiscs[i] ?? 1, track: tracks[i] ?? null }),
    title: f.tags.title?.trim() || names[i]!.title,
    duration: f.duration,
  }));
}

function bigrams(s: string): Map<string, number> {
  const out = new Map<string, number>();
  const chars = [...s];
  for (let i = 0; i + 1 < chars.length; i++) {
    const g = chars[i]! + chars[i + 1]!;
    out.set(g, (out.get(g) ?? 0) + 1);
  }
  return out;
}

/** `short` is `long` with words left out (in order). */
function isSubsequence(short: readonly string[], long: readonly string[]): boolean {
  let j = 0;
  for (const w of long) if (j < short.length && w === short[j]) j++;
  return j === short.length;
}

/**
 * How alike two titles are, 0..1, on their skeletons (fold.ts): 1 when the
 * skeletons are equal without spaces, 0.9 when one is the other with words
 * added (`Title` / `Title (Original Mix)`), else the Dice coefficient of
 * their letter bigrams. 0 when either is empty.
 */
export function titleSimilarity(a: string, b: string): number {
  const sa = skeleton(a);
  const sb = skeleton(b);
  const ca = sa.replace(/ /g, "");
  const cb = sb.replace(/ /g, "");
  if (ca === "" || cb === "") return 0;
  if (ca === cb) return 1;
  const wa = sa.split(" ");
  const wb = sb.split(" ");
  if (isSubsequence(wa, wb) || isSubsequence(wb, wa)) return 0.9;
  const ga = bigrams(ca);
  const gb = bigrams(cb);
  let common = 0;
  let total = 0;
  for (const n of ga.values()) total += n;
  for (const [g, n] of gb) {
    total += n;
    common += Math.min(n, ga.get(g) ?? 0);
  }
  return total === 0 ? 0 : (2 * common) / total;
}

function classify(paired: number, files: number, tracks: number): AlignmentValue {
  if (paired === 0) return "none";
  return paired === files && paired === tracks ? "full" : "partial";
}

/** Align a release's files with a Discogs tracklist (see the header). */
export function alignDiscogs(
  files: readonly AlignFile[],
  tracklist: readonly DiscogsTrack[],
): TrackAlignment<AlignedDiscogsTrack> {
  const tracks = discogsTracks(tracklist);
  const pos = filePositions(files);
  const pairing: (number | null)[] = files.map(() => null);

  // Positional: same count, every file's key is exactly one track's.
  let positional = files.length > 0 && files.length === tracks.length;
  if (positional) {
    const byKey = new Map(tracks.map((t, j) => [`${t.disc}:${t.track}`, j]));
    const used = new Set<number>();
    for (const [i, p] of pos.entries()) {
      const j = p.track === null ? undefined : byKey.get(`${p.disc}:${p.track}`);
      if (j === undefined || used.has(j)) {
        positional = false;
        break;
      }
      used.add(j);
      pairing[i] = j;
    }
  }

  if (!positional) {
    pairing.fill(null);
    const pairs: { i: number; j: number; sim: number; gap: number; samePos: boolean }[] = [];
    for (const [i, p] of pos.entries()) {
      for (const [j, t] of tracks.entries()) {
        const sim = titleSimilarity(p.title, t.title);
        if (sim < MIN_TITLE_SIMILARITY) continue;
        const gap = p.duration !== null && t.duration !== null ? Math.abs(p.duration - t.duration) : Infinity;
        if (gap !== Infinity && gap > DURATION_TOLERANCE_S) continue;
        pairs.push({ i, j, sim, gap, samePos: p.track !== null && p.disc === t.disc && p.track === t.track });
      }
    }
    pairs.sort((a, b) =>
      b.sim - a.sim ||
      (a.gap === b.gap ? 0 : a.gap < b.gap ? -1 : 1) ||
      Number(b.samePos) - Number(a.samePos) ||
      a.i - b.i ||
      a.j - b.j);
    const usedTracks = new Set<number>();
    for (const { i, j } of pairs) {
      if (pairing[i] !== null || usedTracks.has(j)) continue;
      pairing[i] = j;
      usedTracks.add(j);
    }
  }

  const out = new Map<string, AlignedDiscogsTrack | null>();
  let paired = 0;
  for (const [i, f] of files.entries()) {
    const j = pairing[i]!;
    out.set(f.path, j === null ? null : tracks[j]!);
    if (j !== null) paired++;
  }
  return { alignment: classify(paired, files.length, tracks.length), tracks: out };
}

/**
 * The shim's release mode as an alignment: each file in `tracks` -> its
 * track, each of `unmatched_files` -> null. `paths` (the files the caller
 * passed) sets the files and their order; by default the tracks' files, then
 * the unmatched ones. "full" when every file has a track and the release has
 * no other tracks (`track_count`, when known).
 */
export function alignMb(
  release: Pick<MbRelease, "tracks" | "unmatched_files" | "track_count">,
  paths?: readonly string[],
): TrackAlignment<MbReleaseTrack> {
  const byFile = new Map(release.tracks.map((t) => [t.file, t]));
  const keys = paths ?? [...release.tracks.map((t) => t.file), ...release.unmatched_files];
  const out = new Map<string, MbReleaseTrack | null>();
  let paired = 0;
  for (const p of keys) {
    const t = byFile.get(p) ?? null;
    out.set(p, t);
    if (t) paired++;
  }
  return { alignment: classify(paired, keys.length, release.track_count ?? paired), tracks: out };
}
