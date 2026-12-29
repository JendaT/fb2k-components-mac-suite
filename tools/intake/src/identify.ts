// Identify stage (doc 02): establish what a release IS. Fast path first
// (folder-name grammar + tags, Discogs confirmation); beets shim as the hard
// path; graceful offline degradation to "unconfirmed"/"unidentified".

import { basename } from "node:path";
import { cleanCatno, type DiscogsSearchResult } from "./discogs.ts";
import { parseDirName } from "./naming.ts";
import type { DiscogsProvider, ShimProvider } from "./providers.ts";
import { catnoKey, sameArtistTitle, yearOf } from "./tagsources.ts";
import type { IdentCandidate, Identification, Sidecar } from "./types.ts";
import { isoLocal, normKey } from "./util.ts";

export interface IdentifyDeps {
  discogs: DiscogsProvider | null;
  /**
   * Why Discogs is off, when the user should hear about it (Providers
   * discogsIssue, e.g. `discogs_token_file_mode`): recorded where an
   * unreachable Discogs records `discogs_unreachable`.
   */
  discogsIssue?: string | null;
  shim: ShimProvider | null;
  acceptDistance: number; // shim distance acceptance threshold (doc 02: 0.15)
  now: () => Date;
}

export interface IdentifyOutcome {
  identification: Identification;
  needs_review: boolean;
  issues: string[]; // e.g. shim_unavailable; also on identification.issues when non-empty
  /** The beets shim's error when it ran and failed (it is in `issues` too), else null. */
  shim_error: string | null;
}

/**
 * The year most files' date tags start with. A value that starts with no
 * plausible year (`0`, `NaN`, `01-02-2008`) does not count, so the folder
 * name's year is used when no file has one.
 */
function majorityYear(sidecar: Sidecar): string | null {
  const counts = new Map<string, number>();
  for (const f of sidecar.files) {
    const y = String(f.tags.date ?? "").match(/^\s*((?:19|20)\d\d)/)?.[1];
    if (y === undefined) continue;
    counts.set(y, (counts.get(y) ?? 0) + 1);
  }
  let best: string | null = null;
  let n = 0;
  for (const [y, c] of counts) if (c > n) { best = y; n = c; }
  return best;
}

/**
 * A search result's artist as identify records it: without Discogs' ` (n)`
 * disambiguation suffixes and word-final `*` name-variation marks, in every
 * credit of a multi-artist name ("Aes Dana (2) & Asura*" -> "Aes Dana & Asura").
 */
export function searchArtistName(artist: string): string {
  return artist.replace(/\s+\(\d+\)/g, "").replace(/\*+(?=\s|$)/g, "").trim();
}

/**
 * The album as a second Discogs search tries it when the first finds
 * nothing: without trailing format, bit-depth and year words a folder name
 * leaves in it ("Pollen 2012 FLAC", "Pollen (Vinyl)"). null when
 * nothing comes off.
 */
export function searchAlbumRetry(album: string): string | null {
  const junk = /\s*(?:[([](?:vinyl|cd|lp|flac|mp3|wav|web|\d{2}\s*-?\s*bit|\d{4})[)\]]|\b(?:flac|mp3|wav|web|\d{2}\s*-?\s*bit)|\b(?:19|20)\d{2})\s*$/i;
  let s = album.trim();
  for (let prev = ""; prev !== s;) {
    prev = s;
    s = s.replace(junk, "").trim();
  }
  return s !== "" && s !== album.trim() ? s : null;
}

const formatRank = (format: string[] | undefined): number =>
  format?.includes("File") ? 0 : format?.includes("CD") ? 1 : 2;

const pressingKey = (r: DiscogsSearchResult): string => `${normKey(r.label)}|${catnoKey(r.catno) ?? ""}`;

/**
 * Doc 02 fast path step 3, "one confirmed match": the results naming the
 * root's artist and album (sameArtistTitle) are one release, often in several
 * pressings (vinyl, CD, download). The pick: the pressings with the folder's
 * catalogue number when one has it, then the earliest year, then a download
 * or CD before other formats, then Discogs' order. `disagree`: another
 * pressing the pick was chosen from has a different label or catalogue
 * number, so the pick needs a look (needs_review, the others as candidates).
 * null when no result names the artist and album.
 */
export function pickPressing(
  results: DiscogsSearchResult[],
  artist: string | null,
  album: string | null,
  catno: string | null,
): { hit: DiscogsSearchResult; others: DiscogsSearchResult[]; disagree: boolean } | null {
  const matches = results.filter((r) => sameArtistTitle(r, artist, album));
  if (matches.length === 0) return null;
  const want = catnoKey(catno);
  const withCatno = want ? matches.filter((r) => catnoKey(r.catno) === want) : [];
  const pool = withCatno.length > 0 ? withCatno : matches;
  const ranked = pool
    .map((r, i) => ({ r, i, year: yearOf(r.year) ?? "9999", format: formatRank(r.format) }))
    .sort((a, b) => a.year.localeCompare(b.year) || a.format - b.format || a.i - b.i);
  const hit = ranked[0]!.r;
  const disagree = pool.some((r) => pressingKey(r) !== pressingKey(hit));
  return { hit, others: pool.filter((r) => r !== hit), disagree };
}

const discogsCandidate = (r: DiscogsSearchResult): IdentCandidate => ({
  source: "discogs" as const,
  release_id: r.release_id,
  artist: r.artist ? searchArtistName(r.artist) : null,
  album: r.album,
  year: r.year,
  label: r.label,
  catno: cleanCatno(r.catno),
  distance: null,
  track_mapping: null,
});

export async function identifyRoot(dir: string, sidecar: Sidecar, deps: IdentifyDeps): Promise<IdentifyOutcome> {
  const ts = isoLocal(deps.now());
  const issues: string[] = [];
  let shimError: string | null = null;
  // Every outcome records its issues on the identification itself, so the
  // sidecar shows which evidence sources failed.
  const done = (identification: Identification, needs_review: boolean): IdentifyOutcome => {
    if (issues.length > 0) identification.issues = [...issues];
    return { identification, needs_review, issues, shim_error: shimError };
  };
  const base: Identification = {
    status: "unidentified",
    source: null,
    release_id: null,
    artist: sidecar.cluster.albumartist,
    album: sidecar.cluster.album,
    year: majorityYear(sidecar),
    label: null,
    catno: null,
    styles: [],
    genres: [],
    distance: null,
    grammar: null,
    candidates: null,
    identified_at: ts,
  };

  // Fast path step 1+2 — folder grammar merged with tags (tags win for
  // artist/album, folder wins for year/label/catno when tags lack them).
  // Virtual roots have no meaningful dir name of their own.
  const parsed = sidecar.virtual ? null : parseDirName(basename(dir));
  if (parsed) {
    base.grammar = parsed.grammar;
    base.artist = base.artist ?? parsed.artist;
    base.album = base.album ?? parsed.album;
    base.year = base.year ?? parsed.year;
    base.label = parsed.label;
    base.catno = parsed.catno;
  }
  if (sidecar.files.length === 0) {
    // iso stubs and the like: nothing to identify until unpacked manually
    return done(base, true);
  }

  // Fast path step 3 — Discogs confirmation.
  if (deps.discogsIssue && base.artist && base.album) {
    issues.push(deps.discogsIssue);
  } else if (deps.discogs && base.artist && base.album) {
    let album = base.album;
    let results = await deps.discogs.searchRelease({ artist: base.artist, album, catno: base.catno ?? undefined });
    const retry = results !== null && results.length === 0 ? searchAlbumRetry(album) : null;
    if (retry !== null) {
      album = retry;
      results = await deps.discogs.searchRelease({ artist: base.artist, album, catno: base.catno ?? undefined });
    }
    if (results === null) {
      issues.push("discogs_unreachable");
    } else {
      const pick = pickPressing(results, base.artist, album, base.catno);
      // One result that names something else is still taken (as before).
      const hit = pick?.hit ?? (results.length === 1 ? results[0]! : null);
      if (hit) {
        const disagree = pick?.disagree ?? false;
        return done({
          ...base,
          status: "fast_path",
          source: "discogs",
          release_id: hit.release_id,
          artist: hit.artist ? searchArtistName(hit.artist) : base.artist,
          album: hit.album ?? base.album,
          year: hit.year ?? base.year,
          label: hit.label ?? base.label,
          catno: cleanCatno(hit.catno) ?? base.catno,
          styles: hit.styles,
          genres: hit.genres,
          ...(disagree ? { candidates: pick!.others.slice(0, 3).map(discogsCandidate) } : {}),
        }, disagree);
      }
      if (results.length > 1) {
        // Ambiguous confirmation: keep the top hits as candidates for review.
        base.candidates = results.slice(0, 3).map(discogsCandidate);
      }
    }
  }

  // Hard path — beets shim, when fast path failed or confirmation ambiguous.
  // The shim gets the root's own audio: a virtual root's dir holds other
  // roots' files too, and a multi-disc root's files sit in disc subdirs.
  // Quality shadows are another copy of a primary track, not more tracks.
  const audio = sidecar.files.filter((f) => !f.quality_shadow).map((f) => f.path);
  if (deps.shim && audio.length > 0) {
    const result = await deps.shim.identify(dir, audio);
    if ("error" in result) {
      shimError = result.error;
      issues.push(result.error);
    } else {
      const candidates = [...result.candidates].sort(
        (a, b) => (a.distance ?? 1) - (b.distance ?? 1),
      );
      const top = candidates[0];
      if (top && top.distance != null && top.distance <= deps.acceptDistance) {
        return done({
          ...base,
          status: "shim",
          source: top.source,
          release_id: top.release_id,
          artist: top.artist ?? base.artist,
          album: top.album ?? base.album,
          year: top.year ?? base.year,
          label: top.label ?? base.label,
          catno: top.catno ?? base.catno,
          distance: top.distance,
        }, false);
      }
      if (candidates.length > 0) {
        base.candidates = candidates.slice(0, 3) as IdentCandidate[];
      }
    }
  }

  // Degraded outcomes: parse+tags without external confirmation.
  const status = base.artist && base.album ? "unconfirmed" : "unidentified";
  return done({ ...base, status }, true);
}
