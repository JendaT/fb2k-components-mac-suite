// The sources of the tag comparison (src/tagsources.ts): which MusicBrainz
// and Discogs release is shown, their alternatives, issues and values, the
// MusicBrainz release-mode cache, and the canonical spelling list. A fake
// shim release mode (an object) and the real Discogs client on a stub fetch;
// synthetic releases only, no network, temp cache dirs.

import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { AlignFile } from "../src/align.ts";
import { discogsClient, type DiscogsFetch } from "../src/discogs.ts";
import type { ShimReleaseResult } from "../src/providers.ts";
import {
  canonicalize, discogsSource, MAX_DISCOGS_FETCHES, MB_CACHE_TTL_MS, MB_SEARCH_MAX_DISTANCE, mbCacheKey, mbIssue, mbSource, readMbCache,
  sameArtistTitle, storedAlternatives,
  type DiscogsInput, type MbCache, type MbInput,
} from "../src/tagsources.ts";
import type { IdentCandidate, Identification, MbRelease } from "../src/types.ts";

const MBID = "1b2c3d4e-5f60-4a7b-8c9d-0e1f2a3b4c5d";
const MBID_OTHER = "2c3d4e5f-6071-4b8c-9d0e-1f2a3b4c5d6e";
const FILES = [
  { path: "01 First.flac", audio_hash: "flacmd5:aaaa" },
  { path: "02 Second.flac", audio_hash: "flacmd5:bbbb" },
  { path: "03 Third.flac", audio_hash: "flacmd5:cccc" },
];

let tmp: string;
let n = 0;

beforeAll(() => {
  tmp = mkdtempSync(join(tmpdir(), "intake-tagsrc-"));
});

afterAll(() => {
  rmSync(tmp, { recursive: true, force: true });
});

const freshDir = (label: string) => {
  const d = join(tmp, `${label}-${++n}`);
  mkdirSync(d, { recursive: true });
  return d;
};

function ident(over: Partial<Identification> = {}): Identification {
  return {
    status: "shim", source: null, release_id: null, artist: "Example Artist", album: "Example Album", year: "2004", label: null,
    catno: null, styles: [], genres: [], distance: null, grammar: null, candidates: null, identified_at: "2026-11-26T00:00:00+01:00",
    ...over,
  };
}

function candidate(over: Partial<IdentCandidate>): IdentCandidate {
  return {
    source: "mb", release_id: null, artist: null, album: null, year: null, label: null, catno: null, distance: null, track_mapping: null,
    ...over,
  };
}

/** A synthetic MusicBrainz release matching the first two files. */
function mbRelease(id: string | null = MBID, over: Partial<MbRelease> = {}): MbRelease {
  return {
    release_id: id, artist: "Exämple Artist", album: "Example Album", date: "2004-05-06", original_date: null, label: "Example Records",
    catno: "EX-001", country: "XE", media: "CD", albumdisambig: null, track_count: 3, artist_id: null,
    tracks: [
      { file: FILES[0]!.path, title: "First", artist: "Exämple Artist", disc: 1, track: 1, length: 61, track_id: "r-1", release_track_id: "t-1" },
      { file: FILES[1]!.path, title: "Second", artist: "Exämple Artist feat. Guest", disc: 1, track: 2, length: 62, track_id: "r-2", release_track_id: "t-2" },
    ],
    unmatched_files: [FILES[2]!.path],
    distance: 0.04,
    alternatives: [],
    ...over,
  };
}

function fakeShim(answer: (which: string) => ShimReleaseResult) {
  const calls: { dir: string; files: string[]; which: string }[] = [];
  return {
    calls,
    async release(dir: string, files: string[], which: string): Promise<ShimReleaseResult> {
      calls.push({ dir, files, which });
      return answer(which);
    },
  };
}

function mbInput(over: Partial<MbInput> = {}): MbInput {
  return { baseDir: "/release", files: FILES, identification: null, mb: null, mode: "normal", ...over };
}

const cacheAt = (dir: string, now = () => 1_800_000_000_000): MbCache => ({ dir, now });

// ---- MusicBrainz: which release -------------------------------------------------------------

describe("MusicBrainz: which release", () => {
  test("mbid from an mb identification (lower-cased); search otherwise; --mb wins", async () => {
    const cases: [Partial<MbInput>, string][] = [
      [{ identification: ident({ source: "mb", release_id: MBID.toUpperCase() }) }, MBID],
      [{ identification: ident({ source: "discogs", release_id: "1234567" }) }, "search"],
      [{ identification: null }, "search"],
      [{ identification: ident({ source: "mb", release_id: null }) }, "search"],
      [{ identification: ident({ source: "mb", release_id: MBID }), mb: MBID_OTHER.toUpperCase() }, MBID_OTHER],
      [{ identification: null, mb: MBID_OTHER }, MBID_OTHER],
    ];
    for (const [input, which] of cases) {
      const shim = fakeShim(() => ({ release: mbRelease() }));
      const issues: string[] = [];
      const src = await mbSource(mbInput(input), shim, cacheAt(freshDir("mb")), issues);
      expect(issues).toEqual([]);
      expect(src).not.toBeNull();
      expect(shim.calls).toEqual([{ dir: "/release", files: FILES.map((f) => f.path), which }]);
    }
  });

  test("values: album fields; matched files' track fields; the unmatched file has none", async () => {
    const shim = fakeShim(() => ({ release: mbRelease() }));
    const src = (await mbSource(mbInput(), shim, cacheAt(freshDir("mb")), []))!;
    expect(src.release_id).toBe(MBID);
    expect(src.distance).toBe(0.04);
    expect(src.alignment).toBe("partial");
    expect(src.album).toEqual({
      ALBUM: ["Example Album"], ALBUMARTIST: ["Exämple Artist"], DATE: ["2004-05-06"], LABEL: ["Example Records"], CATALOGNUMBER: ["EX-001"],
      MUSICBRAINZ_ALBUMID: [MBID],
    });
    expect([...src.tracks.keys()]).toEqual([FILES[0]!.path, FILES[1]!.path]);
    expect(src.tracks.get(FILES[1]!.path)).toEqual({
      TITLE: ["Second"], ARTIST: ["Exämple Artist feat. Guest"], TRACKNUMBER: ["2"], DISCNUMBER: ["1"], MUSICBRAINZ_TRACKID: ["r-2"],
    });
  });
});

// ---- MusicBrainz: alternatives -----------------------------------------------------------------

describe("MusicBrainz: alternatives", () => {
  test("search mode: the shim's, labelled", async () => {
    const alt = { release_id: "mb-2", distance: 0.1, title: "Example Album", date: "2004", country: "XE", format: "CD", catno: "EX-2", track_count: 3 };
    const shim = fakeShim(() => ({ release: mbRelease("mb-1", { alternatives: [alt] }) }));
    const src = (await mbSource(mbInput(), shim, cacheAt(freshDir("mb")), []))!;
    expect(src.alternatives).toEqual([alt]);
  });

  test("mbid mode: the stored MB candidates, labels null where missing; a --mb switch lists the identified release first", async () => {
    const stored = ident({
      source: "mb", release_id: MBID, album: "Example Album", year: "2004", catno: "EX-001", distance: 0.05,
      candidates: [
        candidate({ release_id: "discogs-x", source: "discogs" }),
        candidate({ release_id: MBID_OTHER, album: "Example Album (Deluxe)", year: null, distance: 0.12 }),
        candidate({ release_id: MBID.toUpperCase(), album: "dupe of the identified one" }),
      ],
    });
    const plain = (await mbSource(mbInput({ identification: stored }), fakeShim(() => ({ release: mbRelease() })), cacheAt(freshDir("mb")), []))!;
    expect(plain.alternatives).toEqual([
      { release_id: MBID_OTHER, distance: 0.12, title: "Example Album (Deluxe)", date: null, country: null, format: null, catno: null, track_count: null },
    ]);
    const switched = (await mbSource(
      mbInput({ identification: stored, mb: MBID_OTHER }), fakeShim(() => ({ release: mbRelease(MBID_OTHER) })), cacheAt(freshDir("mb")), [],
    ))!;
    expect(switched.release_id).toBe(MBID_OTHER);
    expect(switched.alternatives).toEqual([
      { release_id: MBID, distance: 0.05, title: "Example Album", date: "2004", country: null, format: null, catno: "EX-001", track_count: null },
    ]);
  });

  test("storedAlternatives: at most 3, never the chosen one", () => {
    const many = ident({
      source: "discogs", release_id: "10",
      candidates: ["11", "12", "13", "14"].map((id) => candidate({ source: "discogs", release_id: id })),
    });
    expect(storedAlternatives(many, "discogs", "11").map((a) => a.release_id)).toEqual(["10", "12", "13"]);
    expect(storedAlternatives(null, "mb", MBID)).toEqual([]);
  });
});

// ---- MusicBrainz: search-mode distance --------------------------------------------------------------

describe("MusicBrainz: a search hit's distance", () => {
  const ALT = { release_id: MBID_OTHER, distance: 0.6, title: "Example Album", date: "1999", country: "XW", format: "Vinyl", catno: "OT-1", track_count: 9 };
  const ids = (src: { album: Record<string, unknown>; tracks: Map<string, Record<string, unknown>> }) => [
    src.album.MUSICBRAINZ_ALBUMID, ...[...src.tracks.values()].map((t) => t.MUSICBRAINZ_TRACKID),
  ];

  test("above MB_SEARCH_MAX_DISTANCE: no release, mb_weak_match, the hit first among the alternatives with its distance", async () => {
    expect(MB_SEARCH_MAX_DISTANCE).toBe(0.25);
    const shim = fakeShim(() => ({ release: mbRelease(MBID, { distance: 0.55, alternatives: [ALT] }) }));
    const issues: string[] = [];
    const src = (await mbSource(mbInput(), shim, cacheAt(freshDir("mb")), issues))!;
    expect(issues).toEqual(["mb_weak_match"]);
    expect(src).toEqual({
      release_id: null, distance: null, search: true, alignment: "none", album: {}, tracks: new Map(),
      alternatives: [
        { release_id: MBID, distance: 0.55, title: "Example Album", date: "2004-05-06", country: "XE", format: "CD", catno: "EX-001", track_count: 3 },
        ALT,
      ],
    });
  });

  test("no distance in search mode: weak (nothing says the hit is close)", async () => {
    const issues: string[] = [];
    const src = (await mbSource(mbInput(), fakeShim(() => ({ release: mbRelease(MBID, { distance: null }) })), cacheAt(freshDir("mb")), issues))!;
    expect(issues).toEqual(["mb_weak_match"]);
    expect(src.release_id).toBeNull();
    expect(src.alternatives.map((a) => [a.release_id, a.distance])).toEqual([[MBID, null]]);
  });

  test("at most 3 alternatives: the weak hit, then the shim's in order", async () => {
    const alts = [1, 2, 3].map((i) => ({ ...ALT, release_id: `mb-${i}`, distance: 0.5 + i / 10 }));
    const src = (await mbSource(mbInput(), fakeShim(() => ({ release: mbRelease(MBID, { distance: 0.4, alternatives: alts }) })), cacheAt(freshDir("mb")), []))!;
    expect(src.alternatives.map((a) => a.release_id)).toEqual([MBID, "mb-1", "mb-2"]);
  });

  test("at or below 0.25: the release with all its values (the ids too), marked search: true", async () => {
    for (const distance of [0.25, 0.2, 0.15, 0.1]) {
      const issues: string[] = [];
      const src = (await mbSource(mbInput(), fakeShim(() => ({ release: mbRelease(MBID, { distance }) })), cacheAt(freshDir("mb")), issues))!;
      expect(issues).toEqual([]);
      expect(src).toMatchObject({ release_id: MBID, distance, search: true, alignment: "partial" });
      expect(src.album).toMatchObject({ ALBUM: ["Example Album"], ALBUMARTIST: ["Exämple Artist"], DATE: ["2004-05-06"] });
      expect(src.tracks.get(FILES[0]!.path)).toMatchObject({ TITLE: ["First"], TRACKNUMBER: ["1"] });
      expect(ids(src)).toEqual([[MBID], ["r-1"], ["r-2"]]);
    }
  });

  test("a release by id (--mb, the identification's) is never cut off, whatever its distance", async () => {
    for (const input of [{ mb: MBID }, { identification: ident({ source: "mb", release_id: MBID }) }] as Partial<MbInput>[]) {
      const issues: string[] = [];
      const src = (await mbSource(mbInput(input), fakeShim(() => ({ release: mbRelease(MBID, { distance: 0.55 }) })), cacheAt(freshDir("mb")), issues))!;
      expect(issues).toEqual([]);
      expect(src).toMatchObject({ release_id: MBID, distance: 0.55, search: false });
      expect(ids(src)).toEqual([[MBID], ["r-1"], ["r-2"]]);
    }
  });

  test("a cached search result is checked too: weak from the cache; a close one is a search hit from the cache", async () => {
    const weakCache = cacheAt(freshDir("mbcache"));
    await mbSource(mbInput(), fakeShim(() => ({ release: mbRelease(MBID, { distance: 0.55 }) })), weakCache, []);
    expect(readMbCache(weakCache, "search", FILES)?.distance).toBe(0.55); // the shim's answer is cached as it came
    const issues: string[] = [];
    const offline = fakeShim(() => ({ error: "never called" }));
    const hit = (await mbSource(mbInput({ mode: "offline" }), offline, weakCache, issues))!;
    expect(offline.calls).toEqual([]);
    expect(issues).toEqual(["mb_weak_match"]);
    expect(hit).toMatchObject({ release_id: null, alignment: "none", album: {} });
    expect(hit.alternatives.map((a) => [a.release_id, a.distance])).toEqual([[MBID, 0.55]]);
    // Normal mode reads the same entry: weak again, no shim run.
    const normal = fakeShim(() => ({ release: mbRelease(MBID, { distance: 0.01 }) }));
    expect((await mbSource(mbInput(), normal, weakCache, []))!.release_id).toBeNull();
    expect(normal.calls).toEqual([]);

    const midCache = cacheAt(freshDir("mbcache"));
    await mbSource(mbInput(), fakeShim(() => ({ release: mbRelease(MBID, { distance: 0.2 }) })), midCache, []);
    const mid = (await mbSource(mbInput({ mode: "offline" }), null, midCache, []))!;
    expect(mid).toMatchObject({ release_id: MBID, distance: 0.2, search: true });
  });
});

// ---- MusicBrainz: issues --------------------------------------------------------------------------

describe("MusicBrainz: issues", () => {
  test.each([
    ["shim_unavailable", "beets_unavailable"],
    ["beets_unavailable", "beets_unavailable"],
    ["mb_release_not_found", "mb_release_not_found"],
    ["shim_timeout", "shim_timeout"],
    ["shim_bad_output", "shim_bad_output"],
  ])("shim error %s: issue %s, no column, nothing cached", async (error, issue) => {
    const dir = freshDir("mb");
    const issues: string[] = [];
    expect(await mbSource(mbInput(), fakeShim(() => ({ error })), cacheAt(dir), issues)).toBeNull();
    expect(issues).toEqual([issue]);
    expect(mbIssue(error)).toBe(issue);
    expect(readdirSync(dir)).toEqual([]);
  });

  test("no shim at all: beets_unavailable", async () => {
    const issues: string[] = [];
    expect(await mbSource(mbInput(), null, cacheAt(freshDir("mb")), issues)).toBeNull();
    expect(issues).toEqual(["beets_unavailable"]);
  });
});

// ---- MusicBrainz: cache -----------------------------------------------------------------------------

describe("MusicBrainz: cache", () => {
  test("--offline reads the cache (no shim run); a miss is mb_offline_miss; --refresh skips the read and rewrites", async () => {
    const dir = freshDir("mbcache");
    const cache = cacheAt(dir);
    const first = fakeShim(() => ({ release: mbRelease(MBID, { album: "From The First Run" }) }));
    await mbSource(mbInput(), first, cache, []);
    expect(readdirSync(dir)).toEqual([`${mbCacheKey("search", FILES)}.json`]);

    const offline = fakeShim(() => ({ error: "never called" }));
    const hit = (await mbSource(mbInput({ mode: "offline" }), offline, cache, []))!;
    expect(offline.calls).toEqual([]);
    expect(hit.album.ALBUM).toEqual(["From The First Run"]);
    // Another release asked for (an mbid), or other files: another key, a miss.
    const issues: string[] = [];
    expect(await mbSource(mbInput({ mode: "offline", mb: MBID }), offline, cache, issues)).toBeNull();
    expect(await mbSource(mbInput({ mode: "offline", files: FILES.slice(0, 2) }), offline, cache, issues)).toBeNull();
    expect(issues).toEqual(["mb_offline_miss", "mb_offline_miss"]);
    expect(offline.calls).toEqual([]);

    // Normal mode uses the cache too.
    const normal = fakeShim(() => ({ release: mbRelease(MBID, { album: "Not Asked" }) }));
    expect((await mbSource(mbInput(), normal, cache, []))!.album.ALBUM).toEqual(["From The First Run"]);
    expect(normal.calls).toEqual([]);

    const refresh = fakeShim(() => ({ release: mbRelease(MBID, { album: "Refreshed" }) }));
    expect((await mbSource(mbInput({ mode: "refresh" }), refresh, cache, []))!.album.ALBUM).toEqual(["Refreshed"]);
    expect(refresh.calls).toHaveLength(1);
    expect((await mbSource(mbInput({ mode: "offline" }), offline, cache, []))!.album.ALBUM).toEqual(["Refreshed"]);
  });

  test("an entry older than 30 days is a miss", async () => {
    const dir = freshDir("mbcache");
    let t = 1_800_000_000_000;
    const cache = cacheAt(dir, () => t);
    await mbSource(mbInput(), fakeShim(() => ({ release: mbRelease() })), cache, []);
    t += MB_CACHE_TTL_MS - 1;
    expect(readMbCache(cache, "search", FILES)).not.toBeNull();
    t += 1;
    expect(readMbCache(cache, "search", FILES)).toBeNull();
  });

  test("a hit for renamed files (a moved library dir) is mapped to the current paths by key", async () => {
    const cache = cacheAt(freshDir("mbcache"));
    await mbSource(mbInput(), fakeShim(() => ({ release: mbRelease() })), cache, []);
    const renamed = FILES.map((f, i) => ({ path: `cd1/${i + 1}. renamed.flac`, audio_hash: f.audio_hash })).reverse();
    const src = (await mbSource(mbInput({ files: renamed, mode: "offline" }), null, cache, []))!;
    expect([...src.tracks.keys()].sort()).toEqual(["cd1/1. renamed.flac", "cd1/2. renamed.flac"]);
    expect(src.tracks.get("cd1/2. renamed.flac")?.TITLE).toEqual(["Second"]);
  });
});

// ---- Discogs -------------------------------------------------------------------------------------------

const TOKEN = "synthetic-token-0123456789abcdef";
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

function release(id: number, tracks: number, over: Record<string, unknown> = {}) {
  return {
    id, title: "Example Album", year: 2004, released: "2004-05-00", country: "Germany",
    artists: [{ name: "Example Artist (2)", anv: "", join: "&" }, { name: "Other Artist*", anv: "Other A.", join: "" }],
    labels: [{ name: "Not On Label (Example Artist Self-released)", catno: "none" }, { name: "Example Records", catno: "EX 001" }],
    formats: [{ name: "CD", qty: "1", descriptions: ["Album"] }],
    tracklist: Array.from({ length: tracks }, (_, i) => ({
      position: `${i + 1}`, type_: "track", title: ["First", "Second", "Third", "Fourth", "Fifth"][i] ?? `Track ${i + 1}`, duration: "",
      ...(i === 1 ? { artists: [{ name: "Guest (3)", anv: "", join: "" }] } : {}),
    })),
    ...over,
  };
}

/** A stub Discogs: `routes` maps a path (and the search) to a response. */
function discogs(routes: Record<string, () => Response>, dir = freshDir("discogs"), mode: "normal" | "offline" | "refresh" = "normal") {
  const paths: string[] = [];
  const fetch: DiscogsFetch = async (url) => {
    const u = new URL(url);
    const key = u.pathname === "/database/search" ? "search" : u.pathname;
    paths.push(key);
    return (routes[key] ?? (() => json({ message: "not found" }, 404)))();
  };
  const client = discogsClient({ token: TOKEN, baseUrl: "http://127.0.0.1:9", fetch, cacheDir: dir, mode, minIntervalMs: 0, sleep: async () => {} });
  return { client, paths, dir };
}

const ALIGN_FILES: AlignFile[] = FILES.map((f, i) => ({ path: f.path, duration: null, tags: { tracknumber: i + 1, disc: null, title: null } }));

function discogsInput(over: Partial<DiscogsInput> = {}): DiscogsInput {
  return {
    files: ALIGN_FILES, identification: null, discogs: null,
    query: { artist: "Example Artist", album: "Example Album", catno: "EX-001", year: "2004" }, ...over,
  };
}

function hit(id: number, over: Record<string, unknown> = {}) {
  return {
    id, title: "Example Artist - Example Album", year: "2004", label: ["Example Records"], catno: "EX 001", style: [], genre: [],
    country: "Germany", format: ["CD", "Album"], ...over,
  };
}

describe("Discogs: which release", () => {
  test("the identification's release by id; --discogs wins; values cleaned", async () => {
    const d = discogs({ "/releases/1234567": () => json(release(1234567, 3)), "/releases/7654321": () => json(release(7654321, 3)) });
    const issues: string[] = [];
    const byIdent = (await discogsSource(
      discogsInput({ identification: ident({ source: "discogs", release_id: "1234567" }) }), d.client, null, issues,
    ))!;
    expect(issues).toEqual([]);
    expect(byIdent.release_id).toBe("1234567");
    expect(byIdent.alignment).toBe("full");
    expect(byIdent.album).toEqual({
      ALBUM: ["Example Album"], ALBUMARTIST: ["Example Artist & Other A."], DATE: ["2004-05"], LABEL: ["Example Records"],
      CATALOGNUMBER: ["EX 001"], DISCOGS_RELEASE_ID: ["1234567"],
    });
    expect(byIdent.tracks.get(FILES[0]!.path)).toEqual({ TITLE: ["First"], ARTIST: ["Example Artist & Other A."], TRACKNUMBER: ["1"], DISCNUMBER: ["1"] });
    expect(byIdent.tracks.get(FILES[1]!.path)?.ARTIST).toEqual(["Guest"]);
    const switched = (await discogsSource(
      discogsInput({ identification: ident({ source: "discogs", release_id: "1234567" }), discogs: "7654321" }), d.client, null, [],
    ))!;
    expect(switched.release_id).toBe("7654321");
    expect(switched.alternatives.map((a) => a.release_id)).toEqual(["1234567"]); // the identified release, to switch back
    expect(d.paths).toEqual(["/releases/1234567", "/releases/7654321"]);
  });

  test("search: catno and year checked before fetching, then the track count; alternatives labelled", async () => {
    const d = discogs({
      search: () => json({ results: [hit(1, { catno: "OTHER-9" }), hit(2, { year: "2011" }), hit(3), hit(4), hit(5, { country: undefined, format: [] })] }),
      "/releases/3": () => json(release(3, 5)), // wrong track count
      "/releases/4": () => json(release(4, 3)),
    });
    const issues: string[] = [];
    const src = (await discogsSource(discogsInput(), d.client, null, issues))!;
    expect(issues).toEqual([]);
    expect(src.release_id).toBe("4");
    expect(d.paths).toEqual(["search", "/releases/3", "/releases/4"]); // 1 and 2 never fetched
    expect(src.alternatives).toEqual([
      { release_id: "1", distance: null, title: "Example Album", date: "2004", country: "Germany", format: "CD", catno: "OTHER-9", track_count: null },
      { release_id: "2", distance: null, title: "Example Album", date: "2011", country: "Germany", format: "CD", catno: "EX 001", track_count: null },
      { release_id: "3", distance: null, title: "Example Album", date: "2004", country: "Germany", format: "CD", catno: "EX 001", track_count: 5 },
    ]);
  });

  test("search: no hit passes: discogs_release_not_found, no release, the hits as alternatives; fetches capped", async () => {
    const routes: Record<string, () => Response> = {
      search: () => json({ results: [1, 2, 3, 4, 5].map((id) => hit(id, { catno: null, year: null })) }),
    };
    for (const id of [1, 2, 3, 4, 5]) routes[`/releases/${id}`] = () => json(release(id, 7));
    const d = discogs(routes);
    const issues: string[] = [];
    const src = (await discogsSource(discogsInput(), d.client, null, issues))!;
    expect(issues).toEqual(["discogs_release_not_found"]);
    expect(src).toMatchObject({ release_id: null, alignment: "none", album: {} });
    expect(src.alternatives.map((a) => [a.release_id, a.track_count])).toEqual([["1", 7], ["2", 7], ["3", 7]]);
    expect(d.paths.filter((p) => p.startsWith("/releases/"))).toHaveLength(MAX_DISCOGS_FETCHES);
  });

  test("a vinyl tracklist aligns by side order", async () => {
    const vinyl = release(9, 0, {
      tracklist: [
        { position: "A1", type_: "track", title: "First", duration: "" },
        { position: "A2", type_: "track", title: "Second", duration: "" },
        { position: "B1", type_: "track", title: "Third", duration: "" },
      ],
    });
    const d = discogs({ "/releases/9": () => json(vinyl) });
    const src = (await discogsSource(discogsInput({ discogs: "9" }), d.client, null, []))!;
    expect(src.alignment).toBe("full");
    expect(src.tracks.get(FILES[2]!.path)).toMatchObject({ TITLE: ["Third"], TRACKNUMBER: ["3"] });
  });
});

describe("Discogs: a search hit must match the album's artist and title", () => {
  test("a same-titled hit by another artist, or the artist's other album: weak, never fetched, discogs_weak_match, listed as alternatives", async () => {
    const d = discogs({
      search: () => json({ results: [hit(7, { title: "Other Artist - Example Album" }), hit(8, { title: "Example Artist - Another Album" })] }),
      "/releases/7": () => json(release(7, 3)),
      "/releases/8": () => json(release(8, 3)),
    });
    const issues: string[] = [];
    const src = (await discogsSource(discogsInput(), d.client, null, issues))!;
    expect(issues).toEqual(["discogs_weak_match"]);
    expect(src).toEqual({
      release_id: null, distance: null, search: true, alignment: "none", album: {}, tracks: new Map(),
      alternatives: [
        { release_id: "7", distance: null, title: "Example Album", date: "2004", country: "Germany", format: "CD", catno: "EX 001", track_count: null },
        { release_id: "8", distance: null, title: "Another Album", date: "2004", country: "Germany", format: "CD", catno: "EX 001", track_count: null },
      ],
    });
    expect(d.paths).toEqual(["search"]);
  });

  test("a weak hit is passed over for a matching one after it; that one is the release, the weak one an alternative", async () => {
    const d = discogs({
      search: () => json({ results: [hit(7, { title: "Other Artist - Example Album" }), hit(9, { title: "Example Artist (2) - Example Album" })] }),
      "/releases/9": () => json(release(9, 3)),
    });
    const issues: string[] = [];
    const src = (await discogsSource(discogsInput(), d.client, null, issues))!;
    expect(issues).toEqual([]);
    expect(src.release_id).toBe("9");
    expect(src.album.DISCOGS_RELEASE_ID).toEqual(["9"]);
    expect(src.alternatives.map((a) => a.release_id)).toEqual(["7"]);
    expect(d.paths).toEqual(["search", "/releases/9"]);
  });

  test("sameArtistTitle: normKey equal; the hit's artist as given or cleaned; Various Artists spellings; nothing to compare is no match", () => {
    const yes: [string, string, string, string][] = [
      ["Example Artist", "Example Album", "Example Artist", "Example Album"],
      ["Example Artist (2)", "Example Album", "Example Artist", "Example Album"],
      ["Other Artist*", "Example Album", "Other Artist", "Example Album"],
      ["Example Artist (2) & Other Artist*", "Example Album", "Example Artist & Other Artist", "Example Album"],
      ["EXÄMPLE  artist", "example album", "Example Artist", "Exämple Album"],
      ["*Starred Name", "Example Album", "*Starred Name", "Example Album"],
      ["Various", "Example Compilation", "Various Artists", "Example Compilation"],
    ];
    for (const [ha, ht, a, t] of yes) expect(sameArtistTitle({ artist: ha, album: ht }, a, t)).toBe(true);
    const no: [string | null, string | null, string | null, string | null][] = [
      ["Other Artist", "Example Album", "Example Artist", "Example Album"],
      ["Example Artist", "Example Album (Deluxe)", "Example Artist", "Example Album"],
      ["Example Artist", "Example Album", "Various Artists", "Example Album"],
      [null, "Example Album", "Example Artist", "Example Album"],
      ["Example Artist", "Example Album", null, "Example Album"],
    ];
    for (const [ha, ht, a, t] of no) expect(sameArtistTitle({ artist: ha, album: ht }, a, t)).toBe(false);
  });

  test("a release by id (--discogs, the identification's) is used whatever its artist and title", async () => {
    const other = release(5, 3, { title: "Their Album", artists: [{ name: "Other Artist", anv: "", join: "" }] });
    const d = discogs({ "/releases/5": () => json(other) });
    for (const input of [discogsInput({ discogs: "5" }), discogsInput({ identification: ident({ source: "discogs", release_id: "5" }) })]) {
      const issues: string[] = [];
      const src = (await discogsSource(input, d.client, null, issues))!;
      expect(issues).toEqual([]);
      expect(src).toMatchObject({ release_id: "5", search: false, album: { ALBUMARTIST: ["Other Artist"], ALBUM: ["Their Album"], DISCOGS_RELEASE_ID: ["5"] } });
    }
  });
});

describe("Discogs: issues", () => {
  test("no token: discogs_token_missing; a refused token file: discogs_token_file_mode", async () => {
    const issues: string[] = [];
    expect(await discogsSource(discogsInput(), null, null, issues)).toBeNull();
    expect(await discogsSource(discogsInput(), null, "discogs_token_file_mode", issues)).toBeNull();
    expect(issues).toEqual(["discogs_token_missing", "discogs_token_file_mode"]);
  });

  test("a failed request: discogs_unreachable (search, release by id, a hit's fetch)", async () => {
    const down = () => json({ message: "down" }, 503);
    for (const [routes, input] of [
      [{ search: down }, discogsInput()],
      [{ "/releases/5": down }, discogsInput({ discogs: "5" })],
      [{ search: () => json({ results: [hit(5)] }), "/releases/5": down }, discogsInput()],
    ] as const) {
      const issues: string[] = [];
      expect(await discogsSource(input, discogs(routes).client, null, issues)).toBeNull();
      expect(issues).toEqual(["discogs_unreachable"]);
    }
  });

  test("an offline cache miss: discogs_offline_miss; offline after a normal run: from the cache", async () => {
    const dir = freshDir("discogs");
    const routes = { search: () => json({ results: [hit(4)] }), "/releases/4": () => json(release(4, 3)) };
    const offline = discogs(routes, dir, "offline");
    const issues: string[] = [];
    expect(await discogsSource(discogsInput(), offline.client, null, issues)).toBeNull();
    expect(issues).toEqual(["discogs_offline_miss"]);
    expect(offline.paths).toEqual([]);
    await discogsSource(discogsInput(), discogs(routes, dir).client, null, []);
    const again = discogs(routes, dir, "offline");
    expect((await discogsSource(discogsInput(), again.client, null, []))!.release_id).toBe("4");
    expect(again.paths).toEqual([]);
  });

  test("an id Discogs does not have, or nothing to search by: discogs_release_not_found", async () => {
    const issues: string[] = [];
    expect(await discogsSource(discogsInput({ discogs: "404404" }), discogs({}).client, null, issues)).toBeNull();
    const d = discogs({});
    expect(await discogsSource(discogsInput({ query: { artist: null, album: "X", catno: null, year: null } }), d.client, null, issues)).toBeNull();
    expect(d.paths).toEqual([]);
    expect(issues).toEqual(["discogs_release_not_found", "discogs_release_not_found"]);
  });
});

// ---- canonical ---------------------------------------------------------------------------------------------

test("canonicalize: entries with a canonical spelling replaced, by fold key", () => {
  const list = { canonical: ["Åpìs", "Example Artist"] };
  expect(canonicalize(list, ["apis"])).toEqual({ value: ["Åpìs"], matched: true });
  expect(canonicalize(list, ["APIS", "Somebody Else"])).toEqual({ value: ["Åpìs", "Somebody Else"], matched: true });
  expect(canonicalize(list, ["Åpìs"])).toEqual({ value: ["Åpìs"], matched: true });
  expect(canonicalize(list, ["Somebody Else"])).toEqual({ value: ["Somebody Else"], matched: false });
  expect(canonicalize(list, [])).toEqual({ value: [], matched: false });
});
