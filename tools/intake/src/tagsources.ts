// Sources of the tag comparison (tag plan, "Sources and which release"):
// MusicBrainz through the beets shim's release mode, Discogs through the
// client of src/discogs.ts, and the canonical artist spelling list. Each
// source gives candidate values for the album fields and, for the files its
// alignment pairs with a track, for the track fields. Read-only towards the
// release: only the MusicBrainz and Discogs caches are written.
//
// MusicBrainz (mbSource):
// - Which release: `--mb <id>`; else `identification.release_id` when
//   `identification.source` is `mb`; else `--release search` (the best
//   MusicBrainz candidate of a normal search).
// - Search mode: the best candidate is the MusicBrainz release only at a
//   distance at or below MB_SEARCH_MAX_DISTANCE (also for a cached result:
//   the check runs after the cache read). Above it (or with no distance) it
//   is a weak match, often another artist's album of the same title: no
//   release (`release_id` null, no values, alignment "none"), the issue
//   `mb_weak_match`, and the weak hit listed first among the alternatives
//   with its distance, so the dialog can switch to it with `--mb`. A hit at
//   or below it is the release, with all its values; `search: true` and its
//   distance tell apply-all whether to trust it (commands-tagapply: only at
//   `assign.shim_accept_distance` or below). A release by id (`--mb`, the
//   identification's) was chosen by someone: never cut off, `search:
//   false`.
// - Alternatives: search mode, the shim's (up to 3, labelled; a weak match
//   puts its hit first). An id: the identification's own release when it is
//   not the one shown (a `--mb` switch), then its stored MusicBrainz
//   candidates, labels null where they have none; up to 3, no extra
//   lookups.
// - Cache (beets has none of its own, and --offline must work):
//   <cache dir>/mb/release/<key>.json, key = sha1 of the release asked for
//   ("search" or the lower-case MBID) and the sorted audio_hash keys of the
//   release's files. TTL 30 days (MB_CACHE_TTL_MS); written through a temp
//   file and a rename. The entry keeps each file's path and key, so a hit
//   for a dir whose files were renamed is mapped to the current paths by
//   key. Modes: normal (read, else the shim, then write); refresh (no read,
//   still write); offline (read only; a miss is no MusicBrainz column and
//   the issue `mb_offline_miss`). Errors are never cached.
// - Issues: the shim not starting (`shim_unavailable`) or beets missing,
//   `beets_unavailable`; `mb_release_not_found` (beets 2.4+ swallows
//   network failures, so there it means "not found or unreachable"; an
//   older beets gives `beets_error: MusicBrainz not reachable`); `shim_timeout`; any
//   other shim error as the shim or the CLI names it.
// - Values: album artist credit, album, date, label, catno and the release
//   MBID; per matched file title, artist credit, track and disc number and
//   the recording MBID (MUSICBRAINZ_TRACKID). Alignment: beets' mapping
//   (align.ts alignMb).
//
// Discogs (discogsSource):
// - Which release: `--discogs <id>`; else `identification.release_id` when
//   `identification.source` is `discogs`; else the best search hit for
//   album artist + album (the caller's DiscogsQuery: the identification,
//   else the sidecar's cluster, else the current tags). The hits are taken
//   in search order; those whose catno or year disagrees with the query's
//   (where both are known) are skipped; so is a hit whose artist and title
//   do not both match the query's artist and album (sameArtistTitle:
//   identify's normKey comparison, on the hit's artist as the search gives
//   it and as cleaned of Discogs' ` (n)` and `*`; two Various Artists
//   spellings match): another artist's album of the same title is not this
//   release. The others are fetched (one release fetch per hit, through the
//   cache, at most MAX_DISCOGS_FETCHES) until one has as many tracks as the
//   release has files. A release by id (`--discogs`, the identification's)
//   is never checked this way.
// - Alternatives: search mode, up to 3 other hits, labelled from the search
//   result plus the fetched release's track count (no extra requests). An
//   id: as for MusicBrainz, from the identification.
// - No hit passing the checks (or an id Discogs does not have, or nothing
//   to search by): no release, issue `discogs_release_not_found`, or
//   `discogs_weak_match` when a hit was set aside for its artist or title;
//   a search still lists its hits as alternatives, so the dialog can switch
//   with `--discogs`.
// - Issues: no token `discogs_token_missing`, a refused token file
//   `discogs_token_file_mode`, a failed request `discogs_unreachable`, an
//   offline cache miss `discogs_offline_miss`.
// - Values: run 1's cleanup (creditName: anv wins, ` (n)` and `*` dropped;
//   cleanLabel, cleanCatno: placeholders are never values). DATE is
//   `released` without a 00 month or day, else the year. Per aligned file
//   (align.ts alignDiscogs) title, the track's artists (else the
//   release's), track and disc number.
//
// Canonical (canonicalize): the spelling list, for ARTIST and ALBUMARTIST
// only: each entry of a value with a canonical spelling (rules.ts
// canonicalSpelling, by fold key) is replaced by it.

import { readFileSync } from "node:fs";
import { join } from "node:path";
import { alignDiscogs, alignMb, discogsTracks, type AlignedDiscogsTrack, type AlignFile, type AlignmentValue } from "./align.ts";
import {
  atomicWrite, cleanArtistName, cleanCatno, cleanLabel, creditName, type DiscogsClient, type DiscogsRelease, type DiscogsSearchResult,
  type CacheMode,
} from "./discogs.ts";
import type { ShimReleaseProvider } from "./providers.ts";
import { canonicalSpelling, type ArtistSpelling } from "./rules.ts";
import type { TagField } from "./tagio.ts";
import type { Identification, MbRelease } from "./types.ts";
import { isVariousArtists, normKey, sha1Hex } from "./util.ts";

const DAY_MS = 86_400_000;

/** How long a cached MusicBrainz release-mode result is used. */
export const MB_CACHE_TTL_MS = 30 * DAY_MS;

/** At most this many search hits are fetched to check their track count. */
export const MAX_DISCOGS_FETCHES = 3;

/** Alternatives listed per source. */
export const MAX_ALTERNATIVES = 3;

/**
 * Search mode: the best MusicBrainz candidate counts as the release only at
 * a distance at or below this (beets' default `medium_rec_thresh`; its
 * strong recommendation is 0.04). See the header.
 */
export const MB_SEARCH_MAX_DISTANCE = 0.25;

/** An alternative release a source offers; null where the source has no such label. */
export interface Alternative {
  release_id: string | null;
  distance: number | null;
  title: string | null;
  date: string | null;
  country: string | null;
  format: string | null;
  catno: string | null;
  track_count: number | null;
}

export type FieldValues = Partial<Record<TagField, string[]>>;

/** One source's release: its id, alternatives, alignment and candidate values. */
export interface SourceRelease {
  release_id: string | null;
  /** MusicBrainz only: beets' distance; null otherwise. */
  distance: number | null;
  /** The release came from a search, not from an id someone gave (`--mb`/`--discogs`, the identification's). */
  search: boolean;
  alternatives: Alternative[];
  alignment: AlignmentValue;
  album: FieldValues;
  /** Per file path; files the alignment did not pair are absent. */
  tracks: Map<string, FieldValues>;
}

export interface ReleaseFileRef {
  path: string;
  audio_hash: string;
}

const value = (s: string | null | undefined): string[] | undefined => (s != null && s.trim() !== "" ? [s] : undefined);
const numberValue = (n: number | null | undefined): string[] | undefined => (n != null && n > 0 ? [String(n)] : undefined);

// ---- alternatives from the identification ----------------------------------------------

/**
 * Alternatives for a release shown by id: the identification's own release
 * of `source` when it is not `chosen`, then its stored candidates of
 * `source`; up to MAX_ALTERNATIVES, labels null where they have none.
 */
export function storedAlternatives(ident: Identification | null, source: "mb" | "discogs", chosen: string): Alternative[] {
  const norm = (id: string) => (source === "mb" ? id.toLowerCase() : id.trim());
  const out: Alternative[] = [];
  const add = (c: { release_id: string | null; distance: number | null; album: string | null; year: string | null; catno: string | null }) => {
    if (!c.release_id || norm(c.release_id) === norm(chosen) || out.some((o) => norm(o.release_id!) === norm(c.release_id!))) return;
    out.push({
      release_id: c.release_id, distance: c.distance ?? null, title: c.album ?? null, date: c.year ?? null, country: null, format: null,
      catno: c.catno ?? null, track_count: null,
    });
  };
  if (ident?.source === source) add(ident);
  for (const c of ident?.candidates ?? []) if (c.source === source) add(c);
  return out.slice(0, MAX_ALTERNATIVES);
}

// ---- MusicBrainz -------------------------------------------------------------------------

interface MbCacheEntry {
  v: 1;
  key: string;
  ts: number;
  files: ReleaseFileRef[];
  release: MbRelease;
}

/** The cache key of a release-mode run: what was asked for and the release's audio_hash keys. */
export function mbCacheKey(which: string, files: readonly ReleaseFileRef[]): string {
  return sha1Hex(JSON.stringify(["mb-release", which, files.map((f) => f.audio_hash).sort()]));
}

/** `entry.release` with its file paths mapped, by key, to the paths of `files`; null when one cannot be mapped. */
function remapRelease(entry: MbCacheEntry, files: readonly ReleaseFileRef[]): MbRelease | null {
  const free = new Map<string, string[]>();
  for (const f of files) free.set(f.audio_hash, [...(free.get(f.audio_hash) ?? []), f.path]);
  const map = new Map<string, string>();
  for (const f of entry.files) {
    const next = free.get(f.audio_hash)?.shift();
    if (next === undefined) return null;
    map.set(f.path, next);
  }
  const tracks = entry.release.tracks.map((t) => ({ ...t, file: map.get(t.file) ?? "" }));
  const unmatched = entry.release.unmatched_files.map((p) => map.get(p) ?? "");
  if (tracks.some((t) => t.file === "") || unmatched.includes("")) return null;
  return { ...entry.release, tracks, unmatched_files: unmatched };
}

export interface MbCache {
  dir: string;
  now: () => number;
}

export function readMbCache(cache: MbCache, which: string, files: readonly ReleaseFileRef[]): MbRelease | null {
  const key = mbCacheKey(which, files);
  try {
    const e = JSON.parse(readFileSync(join(cache.dir, `${key}.json`), "utf8")) as MbCacheEntry;
    if (e.v !== 1 || e.key !== key || typeof e.ts !== "number" || !Array.isArray(e.files) || typeof e.release !== "object") return null;
    const age = cache.now() - e.ts;
    if (age < 0 || age >= MB_CACHE_TTL_MS) return null;
    return remapRelease(e, files);
  } catch {
    return null; // absent or unreadable: a miss
  }
}

export function writeMbCache(cache: MbCache, which: string, files: readonly ReleaseFileRef[], release: MbRelease): void {
  const key = mbCacheKey(which, files);
  const entry: MbCacheEntry = { v: 1, key, ts: cache.now(), files: files.map((f) => ({ path: f.path, audio_hash: f.audio_hash })), release };
  try {
    atomicWrite(join(cache.dir, `${key}.json`), JSON.stringify(entry));
  } catch {
    // a cache that cannot be written only costs a later lookup
  }
}

/** A shim error as a tag-comparison issue (see the header). */
export function mbIssue(error: string): string {
  return error === "shim_unavailable" || error === "beets_unavailable" ? "beets_unavailable" : error;
}

export interface MbInput {
  baseDir: string;
  files: readonly ReleaseFileRef[];
  identification: Identification | null;
  /** `--mb`. */
  mb: string | null;
  mode: CacheMode;
}

/** A search-mode result as an alternative (a weak match's hit). */
function releaseAlternative(r: MbRelease): Alternative {
  return {
    release_id: r.release_id, distance: r.distance ?? null, title: r.album, date: r.date, country: r.country, format: r.media, catno: r.catno,
    track_count: r.track_count,
  };
}

/** The MusicBrainz release mode's values (see the header), or null with the reason in `issues`. */
export async function mbSource(
  input: MbInput,
  shim: ShimReleaseProvider | null,
  cache: MbCache,
  issues: string[],
): Promise<SourceRelease | null> {
  const ident = input.identification;
  const byId = input.mb ?? (ident?.source === "mb" && ident.release_id ? ident.release_id : null);
  const which = byId === null ? "search" : byId.toLowerCase();
  let release: MbRelease | null = input.mode === "refresh" ? null : readMbCache(cache, which, input.files);
  if (release === null) {
    if (input.mode === "offline") {
      issues.push("mb_offline_miss");
      return null;
    }
    if (!shim) {
      issues.push("beets_unavailable");
      return null;
    }
    const r = await shim.release(input.baseDir, input.files.map((f) => f.path), which);
    if ("error" in r) {
      issues.push(mbIssue(r.error));
      return null;
    }
    release = r.release;
    writeMbCache(cache, which, input.files, release);
  }
  // Search mode: a weak match is no release; its hit goes first among the alternatives.
  const distance = release.distance ?? null;
  if (byId === null && (distance === null || distance > MB_SEARCH_MAX_DISTANCE)) {
    issues.push("mb_weak_match");
    const hit = release.release_id !== null ? [releaseAlternative(release)] : [];
    const others = release.alternatives.filter((a) => a.release_id !== null && a.release_id !== release.release_id);
    return {
      release_id: null, distance: null, search: true, alternatives: [...hit, ...others].slice(0, MAX_ALTERNATIVES), alignment: "none", album: {},
      tracks: new Map(),
    };
  }
  const chosen = release.release_id ?? byId;
  const alignment = alignMb(release, input.files.map((f) => f.path));
  const tracks = new Map<string, FieldValues>();
  for (const [path, t] of alignment.tracks) {
    if (!t) continue;
    tracks.set(path, {
      TITLE: value(t.title), ARTIST: value(t.artist), TRACKNUMBER: numberValue(t.track), DISCNUMBER: numberValue(t.disc),
      MUSICBRAINZ_TRACKID: value(t.track_id),
    });
  }
  return {
    release_id: chosen,
    distance,
    search: byId === null,
    alternatives: byId === null
      ? release.alternatives.filter((a) => a.release_id !== chosen).slice(0, MAX_ALTERNATIVES)
      : storedAlternatives(ident, "mb", chosen ?? which),
    alignment: alignment.alignment,
    album: {
      ALBUM: value(release.album), ALBUMARTIST: value(release.artist), DATE: value(release.date), LABEL: value(release.label),
      CATALOGNUMBER: value(release.catno), MUSICBRAINZ_ALBUMID: value(release.release_id),
    },
    tracks,
  };
}

// ---- Discogs ---------------------------------------------------------------------------------

/** What the Discogs search and its checks go by: the identification, else the current tags. */
export interface DiscogsQuery {
  artist: string | null;
  album: string | null;
  catno: string | null;
  year: string | null;
}

export interface DiscogsInput {
  files: readonly AlignFile[];
  identification: Identification | null;
  /** `--discogs`. */
  discogs: string | null;
  query: DiscogsQuery;
}

/** A catalogue number for comparison: upper case, without spaces, dashes, dots and underscores. */
export const catnoKey = (s: string | null): string | null => {
  const c = cleanCatno(s);
  return c === null ? null : c.toUpperCase().replace(/[\s\-_.]/g, "");
};
export const yearOf = (s: string | null | undefined): string | null => s?.match(/^\s*(\d{4})/)?.[1] ?? null;

/**
 * The hit's artist and title match the query's artist and album: normKey
 * equal (identify's Discogs fast path comparison). The hit's artist counts
 * as the search gives it, without a trailing ` (n)`/`*` (cleanArtistName),
 * or without every ` (n)` and word-final `*` (a multi-artist credit); two
 * Various Artists spellings match ("Various" is Discogs' own). Nothing to
 * compare is no match.
 */
export function sameArtistTitle(hit: Pick<DiscogsSearchResult, "artist" | "album">, artist: string | null, album: string | null): boolean {
  if (!hit.artist || !hit.album || !artist || !album) return false;
  if (normKey(hit.album) !== normKey(album)) return false;
  if (isVariousArtists(hit.artist) && isVariousArtists(artist)) return true;
  const forms = [hit.artist, cleanArtistName(hit.artist), hit.artist.replace(/\s+\(\d+\)/g, "").replace(/\*+(?=\s|$)/g, "")];
  return forms.some((f) => normKey(f) === normKey(artist));
}

/** Discogs `released` without its 00 month/day, else the year; null when neither. */
function discogsDate(rel: DiscogsRelease): string | null {
  const r = rel.released?.trim().replace(/(-00)+$/, "") ?? "";
  if (/^\d{4}(-\d{2}){0,2}$/.test(r) && !r.startsWith("0000")) return r;
  return rel.year !== null ? String(rel.year) : null;
}

function discogsValues(rel: DiscogsRelease, files: readonly AlignFile[]): Omit<SourceRelease, "release_id" | "distance" | "search" | "alternatives"> {
  const label = rel.labels.map((l) => cleanLabel(l.name)).find((l) => l !== null) ?? null;
  const catno = rel.labels.map((l) => cleanCatno(l.catno)).find((c) => c !== null) ?? null;
  const releaseArtist = creditName(rel.artists);
  const aligned = alignDiscogs(files, rel.tracklist);
  const tracks = new Map<string, FieldValues>();
  for (const [path, t] of aligned.tracks) {
    if (!t) continue;
    tracks.set(path, trackValues(t, releaseArtist));
  }
  return {
    alignment: aligned.alignment,
    album: {
      ALBUM: value(rel.title), ALBUMARTIST: value(releaseArtist), DATE: value(discogsDate(rel)), LABEL: value(label),
      CATALOGNUMBER: value(catno), DISCOGS_RELEASE_ID: [String(rel.id)],
    },
    tracks,
  };
}

function trackValues(t: AlignedDiscogsTrack, releaseArtist: string | null): FieldValues {
  return {
    TITLE: value(t.title), ARTIST: value(creditName(t.entry.artists) ?? releaseArtist), TRACKNUMBER: numberValue(t.track),
    DISCNUMBER: numberValue(t.disc),
  };
}

/** A search hit as an alternative: labels from the search result, the track count when the release was fetched. */
function hitAlternative(hit: DiscogsSearchResult, trackCount: number | null): Alternative {
  return {
    release_id: hit.release_id, distance: null, title: hit.album, date: hit.year, country: hit.country ?? null,
    format: hit.format?.[0] ?? null, catno: cleanCatno(hit.catno), track_count: trackCount,
  };
}

/** The issue for a lookup that did not give a value. */
const discogsIssue = (status: "miss" | "unreachable"): string => (status === "miss" ? "discogs_offline_miss" : "discogs_unreachable");

/**
 * The Discogs release's values (see the header), or null with the reason
 * in `issues`. `client` is null without a token; `tokenIssue` then says
 * why, when the user should hear it (`discogs_token_file_mode`).
 */
export async function discogsSource(
  input: DiscogsInput,
  client: DiscogsClient | null,
  tokenIssue: string | null,
  issues: string[],
): Promise<SourceRelease | null> {
  if (!client) {
    issues.push(tokenIssue ?? "discogs_token_missing");
    return null;
  }
  const ident = input.identification;
  const byId = input.discogs ?? (ident?.source === "discogs" && ident.release_id ? ident.release_id : null);
  if (byId !== null) {
    const r = await client.release(byId);
    if (r.status !== "ok") {
      issues.push(discogsIssue(r.status));
      return null;
    }
    if (r.value === null) {
      issues.push("discogs_release_not_found");
      return null;
    }
    return {
      release_id: String(r.value.id), distance: null, search: false, alternatives: storedAlternatives(ident, "discogs", String(r.value.id)),
      ...discogsValues(r.value, input.files),
    };
  }

  const q = input.query;
  if (!q.artist || !q.album) {
    issues.push("discogs_release_not_found");
    return null;
  }
  const s = await client.search({ artist: q.artist, album: q.album });
  if (s.status !== "ok") {
    issues.push(discogsIssue(s.status));
    return null;
  }
  const hits = s.value;
  const wantCatno = catnoKey(q.catno);
  const wantYear = yearOf(q.year);
  const trackCounts = new Map<string, number>();
  let chosen: { hit: DiscogsSearchResult; release: DiscogsRelease } | null = null;
  let fetches = 0;
  let weak = false;
  for (const hit of hits) {
    if (fetches >= MAX_DISCOGS_FETCHES) break;
    const hitCatno = catnoKey(hit.catno);
    const hitYear = yearOf(hit.year);
    if (wantCatno && hitCatno && hitCatno !== wantCatno) continue;
    if (wantYear && hitYear && hitYear !== wantYear) continue;
    if (!sameArtistTitle(hit, q.artist, q.album)) {
      weak = true; // not fetched: never this release
      continue;
    }
    fetches++;
    const r = await client.release(hit.release_id);
    if (r.status !== "ok") {
      issues.push(discogsIssue(r.status));
      return null;
    }
    if (r.value === null) continue;
    const count = discogsTracks(r.value.tracklist).length;
    trackCounts.set(hit.release_id, count);
    if (count === input.files.length) {
      chosen = { hit, release: r.value };
      break;
    }
  }
  const alternatives = hits
    .filter((h) => h !== chosen?.hit && h.release_id !== "")
    .slice(0, MAX_ALTERNATIVES)
    .map((h) => hitAlternative(h, trackCounts.get(h.release_id) ?? null));
  if (!chosen) {
    issues.push(weak ? "discogs_weak_match" : "discogs_release_not_found");
    if (alternatives.length === 0) return null;
    return { release_id: null, distance: null, search: true, alternatives, alignment: "none", album: {}, tracks: new Map() };
  }
  return { release_id: String(chosen.release.id), distance: null, search: true, alternatives, ...discogsValues(chosen.release, input.files) };
}

// ---- canonical ---------------------------------------------------------------------------------

/** Fields the spelling list gives candidates for. */
export const CANONICAL_FIELDS: ReadonlySet<TagField> = new Set<TagField>(["ARTIST", "ALBUMARTIST"]);

/**
 * `values` with each entry that has a canonical spelling replaced by it
 * (NFC), and whether any entry had one.
 */
export function canonicalize(list: ArtistSpelling, values: readonly string[]): { value: string[]; matched: boolean } {
  let matched = false;
  const value = values.map((v) => {
    const c = canonicalSpelling(list, v);
    if (c === null) return v;
    matched = true;
    return c;
  });
  return { value, matched };
}
