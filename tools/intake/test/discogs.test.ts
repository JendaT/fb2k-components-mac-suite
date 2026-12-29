// The Discogs client (src/discogs.ts, tag plan step 1): name cleanup, the
// typed release detail, search's extra fields, the rate limiter shared
// through a state file, the on-disk cache (TTL per kind, negatives, modes,
// atomic writes) and the token (env, else a chmod-600 file). No network: a
// stub fetch, or a fake server on 127.0.0.1.

import { afterAll, afterEach, beforeAll, expect, test } from "bun:test";
import {
  chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync,
} from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import { cmdScan } from "../src/commands.ts";
import { cmdIdentify } from "../src/commands-p2.ts";
import {
  atomicWrite, cleanArtistName, cleanCatno, cleanLabel, creditName, DEFAULT_TOKEN_FILE, discogsClient,
  discogsTokenFile, httpDiscogs, loadDiscogsToken, type DiscogsClientOptions, type DiscogsCredit, type DiscogsFetch,
} from "../src/discogs.ts";
import { buildProviders, cachedSimilar } from "../src/providers.ts";
import { CLI_VERSION } from "../src/types.ts";
import { setupCorpus, type Corpus } from "./helpers.ts";

const TOKEN = "synthetic-token-0123456789abcdef";
const CHILD = join(import.meta.dir, "fakes", "discogs-child.ts");
const BASE = "http://127.0.0.1:9"; // never reached: every client here gets a stub fetch
let base: string;
let n = 0;
const children: Bun.Subprocess[] = [];

beforeAll(() => {
  base = mkdtempSync(join(tmpdir(), "intake-discogs-"));
});

afterEach(async () => {
  const killed = children.splice(0);
  for (const c of killed) c.kill("SIGKILL");
  await Promise.all(killed.map((c) => c.exited));
});

afterAll(() => {
  rmSync(base, { recursive: true, force: true });
});

const freshDir = () => {
  const d = join(base, `cache-${++n}`);
  mkdirSync(d, { recursive: true });
  return d;
};

function fakeClock(start = 1_800_000_000_000) {
  let t = start;
  return { now: () => t, sleep: async (ms: number) => void (t += ms), advance: (ms: number) => void (t += ms) };
}

interface Call { url: string; at: number; auth: string | null; ua: string | null }

/** A fetch stub answering with `handler`; `calls` records each request (time from `clock`). */
function stub(handler: (url: URL, i: number) => Response, clock: () => number = Date.now) {
  const calls: Call[] = [];
  const fetch: DiscogsFetch = async (url, init) => {
    const h = new Headers(init.headers);
    calls.push({ url, at: clock(), auth: h.get("Authorization"), ua: h.get("User-Agent") });
    return handler(new URL(url), calls.length);
  };
  return { fetch, calls };
}

const json = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", ...headers } });

const SEARCH_HIT = {
  results: [{
    id: 3579221, title: "Example Artist - Example Album", year: "2012", label: ["Example Records"], catno: "EX001",
    style: ["Downtempo"], genre: ["Electronic"], country: "Germany", format: ["CD", "Album"],
  }],
};

const RELEASE = {
  id: 1234567,
  title: "Example Album",
  artists: [{ name: "Example Artist (2)", anv: "", join: "&" }, { name: "Other Artist*", anv: "Other A.", join: "" }],
  year: 2004,
  released: "2004-05-10",
  country: "Germany",
  labels: [{ name: "Example Records", catno: "EX 001" }, { name: "Not On Label (Example Artist Self-released)", catno: "none" }],
  formats: [{ name: "CD", qty: "1", descriptions: ["Album", "Stereo"] }],
  tracklist: [
    { position: "", type_: "heading", title: "Part One", duration: "" },
    { position: "1", type_: "track", title: "First Track", duration: "4:01", artists: [{ name: "Guest (3)", anv: "", join: "" }] },
    {
      position: "2", type_: "index", title: "Suite", duration: "",
      sub_tracks: [
        { position: "2.a", type_: "track", title: "Movement A", duration: "2:00" },
        { position: "2.b", type_: "track", title: "Movement B", duration: "3:10" },
      ],
    },
  ],
  resource_url: "https://api.discogs.com/releases/1234567",
};

function client(extra: Partial<DiscogsClientOptions> & { fetch: DiscogsFetch }, dir = freshDir()) {
  return discogsClient({ token: TOKEN, baseUrl: BASE, cacheDir: dir, ...extra });
}

/** Every file under `dir`, recursively, as text. */
function allFiles(dir: string): string[] {
  const out: string[] = [];
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    const p = join(dir, e.name);
    if (e.isDirectory()) out.push(...allFiles(p));
    else out.push(readFileSync(p, "utf8"));
  }
  return out;
}

// ---- name cleanup ---------------------------------------------------------------

test("name cleanup: (n) suffix, trailing *, anv wins, join strings, placeholders", () => {
  const c = (name: string, anv: string | null = null, join: string | null = null): DiscogsCredit => ({ name, anv, join });
  const cases: [string, string][] = [
    ["Example Artist (2)", "Example Artist"],
    ["Example Artist*", "Example Artist"],
    ["Example Artist (12)*", "Example Artist"],
    ["Example Artist* (3)", "Example Artist"],
    ["Example (Live) Band", "Example (Live) Band"],
    ["Example Band (UK)", "Example Band (UK)"],
    ["Example Artist(2)", "Example Artist(2)"],
    ["  Example Artist  ", "Example Artist"],
  ];
  for (const [input, want] of cases) expect([input, cleanArtistName(input)]).toEqual([input, want]);

  const credits: [DiscogsCredit[], string | null][] = [
    [[], null],
    [[c("Example Artist (2)")], "Example Artist"],
    [[c("Example Artist (2)", "Ex. Artist")], "Ex. Artist"],
    [[c("Example Artist", "", "&"), c("Other Artist*")], "Example Artist & Other Artist"],
    [[c("Example Artist", null, ","), c("Second Artist", null, "&"), c("Third Artist (4)")], "Example Artist, Second Artist & Third Artist"],
    [[c("Example Artist", null, "Feat."), c("Guest (2)", "The Guest")], "Example Artist Feat. The Guest"],
    [[c("Example Artist", null, " / "), c("Other Artist")], "Example Artist / Other Artist"],
    [[c("Example Artist", null, ""), c("Other Artist")], "Example Artist Other Artist"],
    [[c("Example Artist", null, "&")], "Example Artist"],
  ];
  for (const [input, want] of credits) expect([input, creditName(input)]).toEqual([input, want]);

  expect(cleanLabel("Example Records")).toBe("Example Records");
  expect(cleanLabel("Not On Label (Example Artist Self-released)")).toBeNull();
  expect(cleanLabel("Self-Released")).toBeNull();
  expect(cleanLabel("  ")).toBeNull();
  expect(cleanLabel(null)).toBeNull();
  expect(cleanCatno("EX 001")).toBe("EX 001");
  expect(cleanCatno("none")).toBeNull();
  expect(cleanCatno(" None ")).toBeNull();
  expect(cleanCatno("")).toBeNull();
  expect(cleanCatno(null)).toBeNull();
});

// ---- release detail and search --------------------------------------------------

test("release detail: /releases/{id} as a typed release", async () => {
  const s = stub(() => json(RELEASE));
  const r = await client({ fetch: s.fetch }).release("1234567");
  expect(s.calls.map((x) => new URL(x.url).pathname)).toEqual(["/releases/1234567"]);
  expect(r).toEqual({
    status: "ok",
    value: {
      id: 1234567,
      title: "Example Album",
      artists: [{ name: "Example Artist (2)", anv: null, join: "&" }, { name: "Other Artist*", anv: "Other A.", join: "" }],
      year: 2004,
      released: "2004-05-10",
      country: "Germany",
      labels: [
        { name: "Example Records", catno: "EX 001" },
        { name: "Not On Label (Example Artist Self-released)", catno: "none" },
      ],
      formats: [{ name: "CD", qty: "1", descriptions: ["Album", "Stereo"] }],
      tracklist: [
        { position: "", type: "heading", title: "Part One", duration: null, artists: [], sub_tracks: [] },
        {
          position: "1", type: "track", title: "First Track", duration: "4:01",
          artists: [{ name: "Guest (3)", anv: null, join: "" }], sub_tracks: [],
        },
        {
          position: "2", type: "index", title: "Suite", duration: null, artists: [],
          sub_tracks: [
            { position: "2.a", type: "track", title: "Movement A", duration: "2:00", artists: [], sub_tracks: [] },
            { position: "2.b", type: "track", title: "Movement B", duration: "3:10", artists: [], sub_tracks: [] },
          ],
        },
      ],
    },
  });
  if (r.status === "ok") expect(creditName(r.value!.artists)).toBe("Example Artist & Other A.");
});

test("release ids are validated as positive integers before they reach the URL", async () => {
  const s = stub(() => json(RELEASE));
  const c = client({ fetch: s.fetch });
  for (const bad of ["0", "-1", "12/../34", "abc", "1.5", "", " ", "99999999999999999999", -3, 0, 1.5]) {
    expect(await c.release(bad)).toEqual({ status: "ok", value: null });
  }
  expect(s.calls).toEqual([]);
});

test("search results also carry country and format; the other fields are as before", async () => {
  const s = stub(() => json(SEARCH_HIT));
  const results = await httpDiscogs(TOKEN, { fetch: s.fetch, baseUrl: BASE, cacheDir: freshDir() })
    .searchRelease({ artist: "Example Artist", album: "Example Album", catno: "EX001" });
  expect(results).toEqual([{
    release_id: "3579221", artist: "Example Artist", album: "Example Album", year: "2012", label: "Example Records",
    catno: "EX001", styles: ["Downtempo"], genres: ["Electronic"], country: "Germany", format: ["CD", "Album"],
  }]);
  const url = new URL(s.calls[0]!.url);
  expect(url.pathname).toBe("/database/search");
  expect(Object.fromEntries(url.searchParams)).toEqual({
    artist: "Example Artist", catno: "EX001", per_page: "5", release_title: "Example Album", type: "release",
  });
});

test("search sends composed (NFC) text: an SMB share's names come decomposed", async () => {
  const s = stub(() => json(SEARCH_HIT));
  const nfd = (t: string) => t.normalize("NFD");
  await httpDiscogs(TOKEN, { fetch: s.fetch, baseUrl: BASE, cacheDir: freshDir() })
    .searchRelease({ artist: nfd("El B\u00faho"), album: nfd("Gangnam Style (\uac15\ub0a8\uc2a4\ud0c0\uc77c)") });
  const params = new URL(s.calls[0]!.url).searchParams;
  expect(params.get("artist")).toBe("El B\u00faho");
  expect(params.get("release_title")).toBe("Gangnam Style (\uac15\ub0a8\uc2a4\ud0c0\uc77c)");
});

test("artist aliases and the similar-artist cache use composed (NFC) names too", async () => {
  const name = "El B\u00faho";
  const s = stub(() => json({ results: [] }));
  await httpDiscogs(TOKEN, { fetch: s.fetch, baseUrl: BASE, cacheDir: freshDir() }).artistAliases(name.normalize("NFD"));
  expect(new URL(s.calls[0]!.url).searchParams.get("q")).toBe(name);

  const asked: string[] = [];
  const similar = cachedSimilar(async (artist) => {
    asked.push(artist);
    return [{ name: "Example Artist", match: 1 }];
  }, freshDir());
  for (const form of ["NFD", "NFC"]) expect(await similar(name.normalize(form))).toHaveLength(1);
  expect(asked).toEqual([name]);
});

// ---- limiter --------------------------------------------------------------------

test("limiter: 1 request/s across clients that share the state file", async () => {
  const clock = fakeClock();
  const dir = freshDir();
  const s = stub(() => json(SEARCH_HIT), clock.now);
  // Two clients on one cache dir: two processes' view of the shared state.
  const a = client({ fetch: s.fetch, now: clock.now, sleep: clock.sleep }, dir);
  const b = client({ fetch: s.fetch, now: clock.now, sleep: clock.sleep }, dir);
  await a.search({ album: "One" });
  await b.search({ album: "Two" });
  await a.search({ album: "Three" });
  await b.release(1);
  const t0 = s.calls[0]!.at;
  expect(s.calls.map((c) => c.at - t0)).toEqual([0, 1000, 2000, 3000]);
  const state = JSON.parse(readFileSync(join(dir, "discogs", "limiter.json"), "utf8"));
  expect(state.next_at).toBe(t0 + 4000);
});

test("limiter: Remaining below 5 slows down, and a healthy Remaining speeds up again", async () => {
  const clock = fakeClock();
  const remaining = ["10", "4", "1", "30", "30"];
  const s = stub((_u, i) => json(SEARCH_HIT, 200, { "X-Discogs-Ratelimit": "60", "X-Discogs-Ratelimit-Remaining": remaining[i - 1]! }), clock.now);
  const c = client({ fetch: s.fetch, now: clock.now, sleep: clock.sleep });
  for (let i = 0; i < 5; i++) await c.search({ album: `Album ${i}` });
  const gaps = s.calls.slice(1).map((x, i) => x.at - s.calls[i]!.at);
  // After Remaining 10: 1 s; after 4: 60 s / 5; after 1: 60 s / 2; after 30: 1 s again.
  expect(gaps).toEqual([1000, 12_000, 30_000, 1000]);
});

test("429: waits out Retry-After, then succeeds", async () => {
  const clock = fakeClock();
  const s = stub((_u, i) => (i === 1 ? json({ message: "slow down" }, 429, { "Retry-After": "7" }) : json(SEARCH_HIT)), clock.now);
  const r = await client({ fetch: s.fetch, now: clock.now, sleep: clock.sleep }).search({ album: "X" });
  expect(r.status).toBe("ok");
  expect(s.calls.map((c) => c.at - s.calls[0]!.at)).toEqual([0, 7000]);
});

test("429: waits up to 2 minutes in total, then degrades to unreachable (null)", async () => {
  for (const [headers, requests] of [[{ "Retry-After": "30" }, 5], [{}, 3]] as [Record<string, string>, number][]) {
    const clock = fakeClock();
    const s = stub(() => json({ message: "slow down" }, 429, headers), clock.now);
    const provider = httpDiscogs(TOKEN, { fetch: s.fetch, baseUrl: BASE, cacheDir: freshDir(), now: clock.now, sleep: clock.sleep });
    const t0 = clock.now();
    expect(await provider.searchRelease({ album: "X" })).toBeNull();
    expect(s.calls.length).toBe(requests);
    expect(clock.now() - t0).toBe(120_000);
  }
});

test("429: one client's 429 makes the other wait too (shared state)", async () => {
  const clock = fakeClock();
  const dir = freshDir();
  const s = stub((_u, i) => (i === 1 ? json({}, 429, { "Retry-After": "20" }) : json(SEARCH_HIT)), clock.now);
  const a = client({ fetch: s.fetch, now: clock.now, sleep: clock.sleep, maxBlockedWaitMs: 0 }, dir);
  const b = client({ fetch: s.fetch, now: clock.now, sleep: clock.sleep }, dir);
  expect((await a.search({ album: "A" })).status).toBe("unreachable"); // no budget to wait
  expect((await b.search({ album: "B" })).status).toBe("ok");
  expect(s.calls.map((c) => c.at - s.calls[0]!.at)).toEqual([0, 20_000]);
});

test("a damaged limiter state file never stalls a call", async () => {
  for (const content of ["{not json", JSON.stringify({ next_at: 1e18, blocked_until: "soon", remaining: -3, remaining_at: null })]) {
    const clock = fakeClock();
    const dir = freshDir();
    mkdirSync(join(dir, "discogs"), { recursive: true });
    writeFileSync(join(dir, "discogs", "limiter.json"), content);
    const s = stub(() => json(SEARCH_HIT), clock.now);
    const t0 = clock.now();
    expect((await client({ fetch: s.fetch, now: clock.now, sleep: clock.sleep }, dir).search({ album: "X" })).status).toBe("ok");
    expect(clock.now() - t0).toBeLessThanOrEqual(60_000);
  }
});

test("two processes share the limiter (fake server on 127.0.0.1)", async () => {
  const arrivals: number[] = [];
  const server = Bun.serve({
    hostname: "127.0.0.1",
    port: 0,
    fetch() {
      arrivals.push(performance.now());
      return json(SEARCH_HIT, 200, { "X-Discogs-Ratelimit": "60", "X-Discogs-Ratelimit-Remaining": "55" });
    },
  });
  try {
    const dir = freshDir();
    const url = `http://127.0.0.1:${server.port}`;
    const run = (label: string) => {
      const p = Bun.spawn([process.execPath, "run", CHILD, "search", url, dir, TOKEN, label, "3", "250"], {
        env: { ...process.env }, stdout: "pipe", stderr: "pipe",
      });
      children.push(p);
      return p;
    };
    const [p1, p2] = [run("Example Artist One"), run("Example Artist Two")];
    expect(await Promise.all([p1.exited, p2.exited])).toEqual([0, 0]);
    for (const p of [p1, p2]) expect(JSON.parse(await new Response(p.stdout).text())).toEqual(["ok", "ok", "ok"]);
    expect(arrivals.length).toBe(6);
    const gaps = arrivals.slice(1).map((t, i) => t - arrivals[i]!);
    for (const g of gaps) expect(g).toBeGreaterThan(200); // 250 ms spacing, some jitter allowed
    for (const out of allFiles(dir)) expect(out).not.toContain(TOKEN);
  } finally {
    server.stop(true);
  }
}, 20_000);

// ---- cache ----------------------------------------------------------------------

test("cache TTL per kind: release 30 d, artist 90 d, search 7 d", async () => {
  const DAY = 86_400_000;
  const ARTIST_SEARCH = { results: [{ id: 42, title: "Example Artist" }] };
  const ARTIST = { id: 42, name: "Example Artist", aliases: [{ name: "Alias One" }], namevariations: ["Ex. Artist"] };
  const cases: [string, number, (c: ReturnType<typeof client>) => Promise<unknown>][] = [
    ["release", 30, (c) => c.release(1234567)],
    ["search", 7, (c) => c.search({ album: "Example Album" })],
  ];
  for (const [kind, days, call] of cases) {
    const clock = fakeClock();
    const s = stub(() => json(kind === "release" ? RELEASE : SEARCH_HIT), clock.now);
    const c = client({ fetch: s.fetch, now: clock.now, sleep: clock.sleep });
    await call(c);
    clock.advance(days * DAY - 1);
    await call(c);
    expect([kind, s.calls.length]).toEqual([kind, 1]);
    clock.advance(1);
    await call(c);
    expect([kind, s.calls.length]).toEqual([kind, 2]);
  }
  // Artist aliases: the artist search (7 d) and the artist record (90 d).
  const clock = fakeClock();
  const s = stub((u) => json(u.pathname === "/database/search" ? ARTIST_SEARCH : ARTIST), clock.now);
  const c = client({ fetch: s.fetch, now: clock.now, sleep: clock.sleep });
  expect(await c.artistAliases("Example Artist")).toEqual({ status: "ok", value: ["Alias One", "Ex. Artist"] });
  clock.advance(7 * DAY);
  await c.artistAliases("Example Artist");
  expect(s.calls.map((x) => new URL(x.url).pathname)).toEqual(["/database/search", "/artists/42", "/database/search"]);
  clock.advance(83 * DAY);
  await c.artistAliases("Example Artist");
  expect(s.calls.map((x) => new URL(x.url).pathname).slice(3)).toEqual(["/database/search", "/artists/42"]);
});

test("negative entries (1 d) only for a real empty result, never for a failed request", async () => {
  const DAY = 86_400_000;
  // An empty search and a 404 release are cached as negatives for a day.
  const clock = fakeClock();
  const empty = stub((u) => (u.pathname.startsWith("/releases/") ? json({ message: "Release not found." }, 404) : json({ results: [] })), clock.now);
  const c = client({ fetch: empty.fetch, now: clock.now, sleep: clock.sleep });
  expect(await c.search({ album: "Nothing" })).toEqual({ status: "ok", value: [] });
  expect(await c.release(7)).toEqual({ status: "ok", value: null });
  expect(await c.search({ album: "Nothing" })).toEqual({ status: "ok", value: [] });
  expect(await c.release(7)).toEqual({ status: "ok", value: null });
  expect(empty.calls.length).toBe(2);
  clock.advance(DAY);
  await c.search({ album: "Nothing" });
  await c.release(7);
  expect(empty.calls.length).toBe(4);

  // A 404 on a search is a failure, not an empty result.
  const searchDir = freshDir();
  const s404 = stub(() => json({ message: "not found" }, 404));
  const c404 = client({ fetch: s404.fetch }, searchDir);
  expect(await c404.search({ album: "X" })).toEqual({ status: "unreachable" });
  expect(existsSync(join(searchDir, "discogs", "search"))).toBe(false);

  // Failures: 5xx, another 4xx, a thrown fetch, a body that is not JSON, a
  // search without results, a release without an id.
  const failures: (() => Response)[] = [
    () => json({ message: "oops" }, 500),
    () => json({ message: "gone" }, 410),
    () => {
      throw new Error("connection refused");
    },
    () => new Response("<html>", { status: 200 }),
    () => json({ message: "no results key" }),
  ];
  for (const fail of failures) {
    const dir = freshDir();
    const fclock = fakeClock();
    const s = stub(fail, fclock.now);
    const fc = client({ fetch: s.fetch, now: fclock.now, sleep: fclock.sleep }, dir);
    expect(await fc.search({ album: "X" })).toEqual({ status: "unreachable" });
    expect(await fc.release(9)).toEqual({ status: "unreachable" });
    expect(existsSync(join(dir, "discogs", "search")) && readdirSync(join(dir, "discogs", "search")).length).toBeFalsy();
    expect(existsSync(join(dir, "discogs", "release")) && readdirSync(join(dir, "discogs", "release")).length).toBeFalsy();
    await fc.search({ album: "X" });
    expect(s.calls.length).toBe(3); // the failure was not cached
  }
});

test("offline: cache only; a miss is a miss (no request), not unreachable", async () => {
  const dir = freshDir();
  const s = stub(() => json(SEARCH_HIT));
  const offline = client({ fetch: s.fetch, mode: "offline" }, dir);
  expect(await offline.search({ album: "Example Album" })).toEqual({ status: "miss" });
  expect(await offline.release(1234567)).toEqual({ status: "miss" });
  expect(await offline.artistAliases("Example Artist")).toEqual({ status: "miss" });
  expect(await httpDiscogs(TOKEN, { fetch: s.fetch, baseUrl: BASE, cacheDir: dir, mode: "offline" }).searchRelease({ album: "Example Album" }))
    .toEqual([]);
  expect(s.calls).toEqual([]);
  await client({ fetch: s.fetch }, dir).search({ album: "Example Album" }); // fills the cache
  expect((await offline.search({ album: "Example Album" })).status).toBe("ok");
  expect(s.calls.length).toBe(1);
});

test("refresh: skips the cache read, still writes", async () => {
  const clock = fakeClock();
  const dir = freshDir();
  let title = "Example Artist - First Title";
  const s = stub(() => json({ results: [{ id: 1, title }] }), clock.now);
  const normal = client({ fetch: s.fetch, now: clock.now, sleep: clock.sleep }, dir);
  const refresh = client({ fetch: s.fetch, now: clock.now, sleep: clock.sleep, mode: "refresh" }, dir);
  await normal.search({ album: "T" });
  title = "Example Artist - Second Title";
  const r = await refresh.search({ album: "T" });
  expect(s.calls.length).toBe(2);
  expect(r.status === "ok" && r.value[0]!.album).toBe("Second Title");
  const again = await normal.search({ album: "T" }); // served from the refreshed entry
  expect(s.calls.length).toBe(2);
  expect(again.status === "ok" && again.value[0]!.album).toBe("Second Title");
});

test("a cache write that dies midway leaves the old entry", () => {
  const dir = freshDir();
  const file = join(dir, "discogs", "release", "1.json");
  atomicWrite(file, JSON.stringify({ old: true }));
  const dying = (path: string, text: string) => {
    writeFileSync(path, text.slice(0, text.length / 2));
    throw new Error("killed");
  };
  expect(() => atomicWrite(file, JSON.stringify({ old: false, pad: "y".repeat(10_000) }), dying)).toThrow("killed");
  expect(JSON.parse(readFileSync(file, "utf8"))).toEqual({ old: true });
  expect(readdirSync(join(dir, "discogs", "release"))).toEqual(["1.json"]);
});

test("a cache writer SIGKILLed mid-write leaves a whole entry or none", async () => {
  const BYTES = 1_000_000;
  for (let round = 0; round < 6; round++) {
    const file = join(freshDir(), "discogs", "release", "1.json");
    const p = Bun.spawn([process.execPath, "run", CHILD, "cachewrite", file, String(BYTES)], {
      env: { ...process.env }, stdout: "ignore", stderr: "pipe",
    });
    children.push(p);
    const end = Date.now() + 10_000;
    while (!existsSync(file) && Date.now() < end) await Bun.sleep(5);
    await Bun.sleep(15 + round * 23); // a write takes about 40 ms
    p.kill("SIGKILL");
    await p.exited;
    const doc = JSON.parse(readFileSync(file, "utf8"));
    expect(doc.pad.length).toBe(BYTES);
  }
}, 30_000);

test("identify's search and artist aliases go through the cache", async () => {
  const dir = freshDir();
  const s = stub((u) => json(u.pathname === "/database/search"
    ? (u.searchParams.get("type") === "artist" ? { results: [{ id: 42 }] } : SEARCH_HIT)
    : { id: 42, aliases: [{ name: "Alias One" }] }));
  const p = httpDiscogs(TOKEN, { fetch: s.fetch, baseUrl: BASE, cacheDir: dir });
  for (let i = 0; i < 2; i++) {
    expect((await p.searchRelease({ artist: "Example Artist", album: "Example Album" }))?.length).toBe(1);
    expect(await p.artistAliases("Example Artist")).toEqual(["Alias One"]);
  }
  expect(s.calls.length).toBe(3);
});

// ---- token --------------------------------------------------------------------------

test("the token goes in the Authorization header only: never in a URL, a cache file or a result", async () => {
  const dir = freshDir();
  const clock = fakeClock();
  const s = stub((u, i) => {
    if (u.pathname === "/releases/5") return json({ message: "oops" }, 500);
    if (u.pathname === "/releases/6") return json({}, 429);
    if (u.searchParams.get("release_title") === "Echo") return json({ results: [{ id: 1, title: `Example Artist - ${TOKEN}` }] });
    return i % 2 ? json(SEARCH_HIT) : json({ results: [] });
  }, clock.now);
  const c = client({ fetch: s.fetch, now: clock.now, sleep: clock.sleep }, dir);
  const outputs = [
    await c.search({ album: "A" }), await c.search({ album: "B" }), await c.release(1234567), await c.release(5),
    await c.release(6), await c.artistAliases("Example Artist"),
  ];
  for (const o of outputs) expect(JSON.stringify(o)).not.toContain(TOKEN);
  // A response that carried the token is returned but never cached.
  const echoed = await c.search({ album: "Echo" });
  expect(JSON.stringify(echoed)).toContain(TOKEN);
  await c.search({ album: "Echo" });
  expect(s.calls.filter((x) => new URL(x.url).searchParams.get("release_title") === "Echo").length).toBe(2);
  for (const call of s.calls) {
    expect(call.auth).toBe(`Discogs token=${TOKEN}`);
    expect(call.ua).toBe(`jl-intake/${CLI_VERSION}`);
    expect(call.url).not.toContain(TOKEN);
  }
  for (const text of allFiles(dir)) expect(text).not.toContain(TOKEN);
});

test("token: DISCOGS_TOKEN wins, else the file's first line; group/other-readable files are refused", () => {
  const dir = freshDir();
  const file = join(dir, "discogs_token");
  writeFileSync(file, "file-token-abc\nsecond line\n");
  chmodSync(file, 0o600);
  expect(loadDiscogsToken({ DISCOGS_TOKEN: "env-token" }, file)).toEqual({ token: "env-token", source: "env" });
  expect(loadDiscogsToken({}, file)).toEqual({ token: "file-token-abc", source: "file" });
  expect(loadDiscogsToken({ DISCOGS_TOKEN: "  " }, file)).toEqual({ token: "file-token-abc", source: "file" });
  for (const mode of [0o644, 0o640, 0o604]) {
    chmodSync(file, mode);
    expect([mode, loadDiscogsToken({}, file)]).toEqual([mode, { token: null, issue: "discogs_token_file_mode" }]);
  }
  chmodSync(file, 0o400);
  expect(loadDiscogsToken({}, file)).toEqual({ token: "file-token-abc", source: "file" });
  // Missing, empty, whitespace-only: no Discogs, no issue.
  expect(loadDiscogsToken({}, join(dir, "absent"))).toEqual({ token: null, issue: null });
  for (const content of ["", "\n", "   \nsecond\n"]) {
    chmodSync(file, 0o600);
    writeFileSync(file, content);
    expect(loadDiscogsToken({}, file)).toEqual({ token: null, issue: null });
  }
  expect(statSync(file).mode & 0o777).toBe(0o600);
});

test("token file path: ~/.config/intake/discogs_token unless INTAKE_DISCOGS_TOKEN_FILE says otherwise", () => {
  expect(DEFAULT_TOKEN_FILE).toBe(join(homedir(), ".config", "intake", "discogs_token"));
  expect(discogsTokenFile({})).toBe(DEFAULT_TOKEN_FILE);
  expect(discogsTokenFile({ INTAKE_DISCOGS_TOKEN_FILE: "/tmp/x" })).toBe("/tmp/x");
});

// ---- token through buildProviders and identify --------------------------------

let corpus: Corpus;
const saved: Record<string, string | undefined> = {};

test("identify: a refused token file gives each identified root discogs_token_file_mode, like discogs_unreachable", async () => {
  corpus = setupCorpus();
  for (const k of ["DISCOGS_TOKEN", "INTAKE_DISCOGS_TOKEN_FILE", "INTAKE_BEETS_SHIM", "FAKE_SHIM_MODE"]) saved[k] = process.env[k];
  try {
    delete process.env.DISCOGS_TOKEN;
    delete process.env.FAKE_SHIM_MODE;
    process.env.INTAKE_BEETS_SHIM = `bun ${join(import.meta.dir, "fakes", "fake-shim.ts")}`;
    await cmdScan([], { json: true, dryRun: false, force: false, all: true, filters: {} });
    const file = join(corpus.dir, "discogs_token");
    writeFileSync(file, "file-token-abc\n");
    process.env.INTAKE_DISCOGS_TOKEN_FILE = file;

    chmodSync(file, 0o644);
    const refused = buildProviders();
    expect(refused.discogs).toBeNull();
    expect(refused.discogsIssue).toBe("discogs_token_file_mode");
    const pollen = join(corpus.income, "downloads", "Aes Dana [2012] Pollen (Ultimae Records; inre042)");
    const ott = join(corpus.income, "todo", "Ott - Blumenkraft (2003)");
    const result = await cmdIdentify([pollen, ott], { json: true, dryRun: false, force: false, filters: {} });
    expect(result.errors).toEqual([]);
    for (const row of result.data!) expect(row.issues).toEqual(["discogs_token_file_mode", "beets_unavailable"]);

    chmodSync(file, 0o600);
    const used = buildProviders();
    expect(used.discogs).not.toBeNull(); // not called: no network in tests
    expect(used.discogsIssue).toBeNull();

    rmSync(file);
    const none = buildProviders();
    expect(none.discogs).toBeNull();
    expect(none.discogsIssue).toBeNull();
  } finally {
    for (const [k, v] of Object.entries(saved)) {
      if (v === undefined) delete process.env[k];
      else process.env[k] = v;
    }
    rmSync(corpus.dir, { recursive: true, force: true });
  }
});
