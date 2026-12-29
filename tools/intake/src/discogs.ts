// Discogs client (tag plan step 1): search, release detail and artist
// aliases over the Discogs API, behind a rate limiter shared by every intake
// process and an on-disk cache. providers.ts wraps it as the DiscogsProvider
// identify and assign use.
//
// Transport: the base URL, fetch and the clock/sleep are parameters, so tests
// run a local fake server or a stub fetch; no env var redirects requests.
//
// Rate limit (Discogs: 60 requests/min with a token, per source IP, over a
// moving 60 s window; X-Discogs-Ratelimit, -Used and -Remaining headers; 429
// when exceeded). The limiter's state is a small file under the cache dir,
// shared by every intake process (autoscan and a dialog can run at once). Its
// lock (src/lock.ts) is held only while the state is read and updated, never
// across a request or a wait. It starts at 1 request/s and slows down as
// Remaining drops below 5. A 429 blocks every process until Retry-After, or
// else the window, has passed; a call waits for that up to 2 minutes in
// total, then degrades to unreachable.
//
// Cache: <cacheDir()>/discogs/{release,search,artist}/<key>.json, the raw
// response. TTL: release 30 d, artist 90 d, search 7 d; a negative entry (a
// search with no results, a 404) 1 d. A failed request is never cached.
// Entries are written to a temp file and renamed, so a killed run leaves the
// old entry or none. Modes: normal; refresh (no read, still write); offline
// (read only: a miss is a miss, not unreachable).
//
// Token: DISCOGS_TOKEN, else the first line of ~/.config/intake/discogs_token
// (INTAKE_DISCOGS_TOKEN_FILE overrides the path). A token file that group or
// others can read is refused. The token goes in the Authorization header
// only: never in a URL, a cache file, a log, stdout or an error message.

import { mkdirSync, readFileSync, renameSync, statSync, unlinkSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { acquireLock, DISCOGS_LIMITER_LOCK } from "./lock.ts";
import type { DiscogsProvider } from "./providers.ts";
import { CLI_VERSION } from "./types.ts";
import { cacheDir, isNoLabel, sha1Hex } from "./util.ts";

export const DISCOGS_BASE_URL = "https://api.discogs.com";

// The tool name and version only: no URL, no account handle, nothing that
// identifies the person running it reaches Discogs.
const USER_AGENT = `jl-intake/${CLI_VERSION}`;

// ---- types --------------------------------------------------------------------

export interface DiscogsSearchQuery {
  artist?: string;
  album?: string;
  catno?: string;
}

export interface DiscogsSearchResult {
  release_id: string;
  artist: string | null;
  album: string | null;
  year: string | null;
  label: string | null;
  catno: string | null;
  styles: string[];
  genres: string[];
  /** The release's country as Discogs lists it, for labelled alternatives (tag plan); null when absent. */
  country?: string | null;
  /** Discogs' format list, e.g. ["CD", "Album"]. */
  format?: string[];
}

/** One artist credit as Discogs gives it: `name` may carry a ` (n)` suffix or a trailing `*`. */
export interface DiscogsCredit {
  name: string;
  /** The name as printed on this release (artist name variation), or null. */
  anv: string | null;
  /** The join string to the next credit (",", "&", "feat.", ...), or null. */
  join: string | null;
}

export interface DiscogsTrack {
  position: string;
  /** "track", "heading" or "index" (Discogs `type_`). */
  type: string;
  title: string;
  /** "m:ss" or null. */
  duration: string | null;
  artists: DiscogsCredit[];
  /** An index track's parts. */
  sub_tracks: DiscogsTrack[];
}

export interface DiscogsRelease {
  id: number;
  title: string;
  artists: DiscogsCredit[];
  /** null when Discogs gives none (0). */
  year: number | null;
  /** "YYYY", "YYYY-MM" or "YYYY-MM-DD", or null. */
  released: string | null;
  country: string | null;
  labels: { name: string; catno: string | null }[];
  formats: { name: string; qty: string | null; descriptions: string[] }[];
  tracklist: DiscogsTrack[];
}

/** A lookup's outcome: a value (from the cache or Discogs), a cache miss in offline mode, or Discogs unreachable. */
export type Lookup<T> = { status: "ok"; value: T } | { status: "miss" } | { status: "unreachable" };

export type CacheMode = "normal" | "refresh" | "offline";

export type DiscogsFetch = (url: string, init: RequestInit) => Promise<Response>;

export interface DiscogsClientOptions {
  token: string;
  baseUrl?: string;
  /** Default: the global fetch, looked up at call time. */
  fetch?: DiscogsFetch;
  /** Epoch ms. */
  now?: () => number;
  sleep?: (ms: number) => Promise<void>;
  /** Default: cacheDir(). Holds discogs/ (cache, limiter state) and locks/. */
  cacheDir?: string;
  mode?: CacheMode;
  /** The base spacing between requests, across all processes; default 1000 (1 request/s). */
  minIntervalMs?: number;
  /** How long one call waits out 429s in total before it degrades; default 120 000. */
  maxBlockedWaitMs?: number;
  /** Per request; default 10 000. */
  requestTimeoutMs?: number;
}

export interface DiscogsClient {
  search(q: DiscogsSearchQuery): Promise<Lookup<DiscogsSearchResult[]>>;
  /** `/releases/{id}`; value null when Discogs has no such release, or the id is not a positive integer. */
  release(id: string | number): Promise<Lookup<DiscogsRelease | null>>;
  /** Alias, group and name-variation names of the best artist match; value null when none matches. */
  artistAliases(name: string): Promise<Lookup<string[] | null>>;
}

// ---- name cleanup -----------------------------------------------------------------

/** A Discogs artist name without its ` (n)` disambiguation suffix and trailing `*`. */
export function cleanArtistName(name: string): string {
  let s = name.trim();
  for (let prev = ""; prev !== s;) {
    prev = s;
    s = s.replace(/\*+$/, "").replace(/\s+\(\d+\)$/, "").trim();
  }
  return s;
}

/**
 * A credit list as one name: each credit's `anv` (the name as printed on the
 * release) wins over its `name`, both cleaned (cleanArtistName), joined with
 * the credits' `join` strings: "," as ", ", any other as " <join> ", none as
 * a space. null for an empty list.
 */
export function creditName(credits: readonly DiscogsCredit[]): string | null {
  const parts = credits
    .map((c) => ({ name: cleanArtistName(c.anv?.trim() ? c.anv : c.name), join: (c.join ?? "").trim() }))
    .filter((p) => p.name !== "");
  if (parts.length === 0) return null;
  let out = parts[0]!.name;
  for (let i = 1; i < parts.length; i++) {
    const j = parts[i - 1]!.join;
    out += (j === "" ? " " : j === "," ? ", " : ` ${j} `) + parts[i]!.name;
  }
  return out.replace(/\s+/g, " ").trim();
}

/** A label name, or null for a no-label credit (isNoLabel: "Not On Label (...)", "Self-Released", ...). */
export function cleanLabel(name: string | null): string | null {
  const s = name?.trim() ?? "";
  return s === "" || isNoLabel(s) ? null : s;
}

/** A catalogue number, or null for Discogs' placeholder "none". */
export function cleanCatno(catno: string | null): string | null {
  const s = catno?.trim() ?? "";
  return s === "" || s.toLowerCase() === "none" ? null : s;
}

// ---- token ------------------------------------------------------------------------

export const DEFAULT_TOKEN_FILE = join(homedir(), ".config", "intake", "discogs_token");

/** The token file path: INTAKE_DISCOGS_TOKEN_FILE, else ~/.config/intake/discogs_token. */
export function discogsTokenFile(env: Record<string, string | undefined> = process.env): string {
  return env.INTAKE_DISCOGS_TOKEN_FILE || DEFAULT_TOKEN_FILE;
}

export type TokenLookup =
  | { token: string; source: "env" | "file" }
  /** No token: `issue` says why when the user should hear about it. */
  | { token: null; issue: "discogs_token_file_mode" | null };

/**
 * The Discogs token: DISCOGS_TOKEN if set, else the first line of the token
 * file, so a Finder-launched foobar2000 needs no wrapper. Empty or
 * whitespace-only counts as missing. A missing or unreadable file means no
 * Discogs and no issue. A file group or others can read is refused (no
 * Discogs, issue `discogs_token_file_mode`): `chmod 600` it.
 */
export function loadDiscogsToken(
  env: Record<string, string | undefined> = process.env,
  file: string = discogsTokenFile(env),
): TokenLookup {
  const fromEnv = env.DISCOGS_TOKEN?.trim();
  if (fromEnv) return { token: fromEnv, source: "env" };
  let mode: number;
  try {
    const st = statSync(file);
    if (!st.isFile()) return { token: null, issue: null };
    mode = st.mode;
  } catch {
    return { token: null, issue: null };
  }
  if (mode & 0o044) return { token: null, issue: "discogs_token_file_mode" };
  let first: string;
  try {
    first = (readFileSync(file, "utf8").split(/\r?\n/)[0] ?? "").trim();
  } catch {
    return { token: null, issue: null };
  }
  return first ? { token: first, source: "file" } : { token: null, issue: null };
}

// ---- cache --------------------------------------------------------------------------

type Kind = "release" | "search" | "artist";

const DAY_MS = 86_400_000;
const TTL_MS: Record<Kind, number> = { release: 30 * DAY_MS, artist: 90 * DAY_MS, search: 7 * DAY_MS };
const NEGATIVE_TTL_MS = DAY_MS;

interface CacheEntry {
  v: 1;
  kind: Kind;
  key: string;
  ts: number;
  negative: boolean;
  data: unknown;
}

/**
 * Write `text` to `file` through a temp file in the same dir and a rename, so
 * `file` holds the old content or the new, never part of it. `writeTemp` is
 * for tests (a write that dies midway).
 */
export function atomicWrite(
  file: string,
  text: string,
  writeTemp: (path: string, text: string) => void = (p, t) => writeFileSync(p, t, { mode: 0o600 }),
): void {
  mkdirSync(dirname(file), { recursive: true, mode: 0o700 });
  const tmp = `${file}.tmp-${process.pid}-${Math.random().toString(16).slice(2)}`;
  try {
    writeTemp(tmp, text);
    renameSync(tmp, file);
  } catch (e) {
    try {
      unlinkSync(tmp);
    } catch {
      // never created
    }
    throw e;
  }
}

// ---- limiter ----------------------------------------------------------------------------

const WINDOW_MS = 60_000;
const SLOW_BELOW = 5;

interface LimiterState {
  /** Epoch ms before which no request may start (pacing). */
  next_at: number;
  /** Epoch ms before which no request may start (after a 429). */
  blocked_until: number;
  /** X-Discogs-Ratelimit-Remaining of the latest response, and when it came. */
  remaining: number | null;
  remaining_at: number;
  limit: number | null;
}

function intHeader(h: Headers, name: string): number | null {
  const v = h.get(name);
  if (v === null || !/^\s*\d+\s*$/.test(v)) return null;
  return Number(v);
}

/** Retry-After in ms (seconds or an HTTP date), or null when absent or unreadable. */
function retryAfterMs(h: Headers, now: number): number | null {
  const v = h.get("retry-after")?.trim();
  if (!v) return null;
  if (/^\d+$/.test(v)) return Number(v) * 1000;
  const at = Date.parse(v);
  return Number.isNaN(at) ? null : Math.max(0, at - now);
}

// ---- client ------------------------------------------------------------------------------

type Fetched = { kind: "ok"; body: unknown } | { kind: "not_found" } | { kind: "failed" };

/** A positive integer id, or null: validated before it reaches a URL path. */
function positiveId(id: unknown): number | null {
  const n = typeof id === "number" ? id : typeof id === "string" && /^\d+$/.test(id.trim()) ? Number(id.trim()) : NaN;
  return Number.isSafeInteger(n) && n > 0 ? n : null;
}

const str = (v: unknown): string | null => (typeof v === "string" && v.trim() !== "" ? v : null);
const arr = (v: unknown): Record<string, unknown>[] =>
  Array.isArray(v) ? v.filter((x): x is Record<string, unknown> => typeof x === "object" && x !== null) : [];
const strings = (v: unknown): string[] => (Array.isArray(v) ? v.filter((x): x is string => typeof x === "string") : []);

function parseCredits(v: unknown): DiscogsCredit[] {
  return arr(v).map((a) => ({ name: str(a.name) ?? "", anv: str(a.anv), join: typeof a.join === "string" ? a.join : null }));
}

function parseTracks(v: unknown): DiscogsTrack[] {
  return arr(v).map((t) => ({
    position: typeof t.position === "string" ? t.position : "",
    type: str(t.type_) ?? "track",
    title: typeof t.title === "string" ? t.title : "",
    duration: str(t.duration),
    artists: parseCredits(t.artists),
    sub_tracks: parseTracks(t.sub_tracks),
  }));
}

/** A `/releases/{id}` response as a typed release, or null when it is not one. */
export function parseRelease(doc: unknown): DiscogsRelease | null {
  if (typeof doc !== "object" || doc === null) return null;
  const d = doc as Record<string, unknown>;
  const id = positiveId(d.id);
  if (id === null) return null;
  return {
    id,
    title: typeof d.title === "string" ? d.title : "",
    artists: parseCredits(d.artists),
    year: typeof d.year === "number" && Number.isInteger(d.year) && d.year > 0 ? d.year : null,
    released: str(d.released),
    country: str(d.country),
    labels: arr(d.labels).map((l) => ({ name: typeof l.name === "string" ? l.name : "", catno: str(l.catno) })),
    formats: arr(d.formats).map((f) => ({
      name: typeof f.name === "string" ? f.name : "", qty: str(f.qty), descriptions: strings(f.descriptions),
    })),
    tracklist: parseTracks(d.tracklist),
  };
}

/** A `/database/search` response's results, or null when it has no result list. */
export function parseSearch(doc: unknown): DiscogsSearchResult[] | null {
  const results = (doc as Record<string, unknown> | null)?.results;
  if (!Array.isArray(results)) return null;
  return results.map((r: Record<string, unknown>) => {
    const title = typeof r.title === "string" ? r.title : "";
    const dash = title.indexOf(" - ");
    return {
      release_id: String(r.id ?? ""),
      artist: dash > 0 ? title.slice(0, dash) : null,
      album: dash > 0 ? title.slice(dash + 3) : title || null,
      year: r.year != null ? String(r.year) : null,
      label: Array.isArray(r.label) && typeof r.label[0] === "string" ? r.label[0] : null,
      catno: typeof r.catno === "string" ? r.catno : null,
      styles: strings(r.style),
      genres: strings(r.genre),
      country: typeof r.country === "string" ? r.country : null,
      format: strings(r.format),
    };
  });
}

export function discogsClient(opts: DiscogsClientOptions): DiscogsClient {
  const token = opts.token;
  const base = (opts.baseUrl ?? DISCOGS_BASE_URL).replace(/\/+$/, "");
  const doFetch: DiscogsFetch = opts.fetch ?? ((url, init) => globalThis.fetch(url, init));
  const now = opts.now ?? Date.now;
  const sleep = opts.sleep ?? ((ms: number) => Bun.sleep(ms));
  const root = opts.cacheDir ?? cacheDir();
  const mode = opts.mode ?? "normal";
  const minInterval = opts.minIntervalMs ?? 1000;
  const maxBlocked = opts.maxBlockedWaitMs ?? 120_000;
  const timeoutMs = opts.requestTimeoutMs ?? 10_000;
  const stateFile = join(root, "discogs", "limiter.json");
  const lockDir = join(root, "locks");

  // -- limiter (state shared through stateFile, under the limiter lock) --

  const interval = (remaining: number | null): number =>
    remaining === null || remaining >= SLOW_BELOW
      ? minInterval
      : Math.max(minInterval, Math.round(WINDOW_MS / (remaining + 1)));

  const readState = (t: number): LimiterState => {
    let raw: Record<string, unknown> = {};
    try {
      const doc = JSON.parse(readFileSync(stateFile, "utf8"));
      if (typeof doc === "object" && doc !== null) raw = doc;
    } catch {
      // absent or unreadable: a fresh state
    }
    const time = (v: unknown) => (typeof v === "number" && Number.isFinite(v) ? v : 0);
    const count = (v: unknown) => (typeof v === "number" && Number.isInteger(v) && v >= 0 ? v : null);
    const nextAt = time(raw.next_at);
    const st: LimiterState = {
      // A slot further away than the longest interval comes from a damaged file: dropped.
      next_at: nextAt > t + WINDOW_MS ? 0 : nextAt,
      blocked_until: time(raw.blocked_until),
      remaining: count(raw.remaining),
      remaining_at: time(raw.remaining_at),
      limit: count(raw.limit),
    };
    // The window has moved on since Remaining was read (or its time is
    // damaged): it says nothing now.
    if (st.remaining_at > t || t - st.remaining_at > WINDOW_MS) st.remaining = null;
    return st;
  };
  const writeState = (st: LimiterState): void => atomicWrite(stateFile, JSON.stringify(st) + "\n");
  const underLimiterLock = <T>(fn: () => T): T => {
    const lock = acquireLock(DISCOGS_LIMITER_LOCK, { command: "discogs", dir: lockDir });
    try {
      return fn();
    } finally {
      lock.release();
    }
  };

  /** Take the next request slot (wait 0), or say how long to wait and whether a 429 is the reason. */
  const reserve = (): { wait: number; blocked: boolean } =>
    underLimiterLock(() => {
      const t = now();
      const st = readState(t);
      const blockedWait = Math.max(0, st.blocked_until - t);
      const paceWait = Math.max(0, st.next_at - t);
      if (blockedWait === 0 && paceWait === 0) {
        st.next_at = t + interval(st.remaining);
        writeState(st);
        return { wait: 0, blocked: false };
      }
      return blockedWait >= paceWait ? { wait: blockedWait, blocked: true } : { wait: paceWait, blocked: false };
    });

  /** Fold a response's rate-limit headers (and a 429) into the shared state. */
  const observe = (res: Response): void =>
    underLimiterLock(() => {
      const t = now();
      const st = readState(t);
      const remaining = intHeader(res.headers, "x-discogs-ratelimit-remaining");
      const limit = intHeader(res.headers, "x-discogs-ratelimit");
      if (limit !== null) st.limit = limit;
      if (res.status === 429) {
        // At least one base interval, so a Retry-After of 0 cannot make a retry loop.
        const wait = Math.max(minInterval, retryAfterMs(res.headers, t) ?? WINDOW_MS);
        st.blocked_until = Math.max(st.blocked_until, t + wait);
      } else if (remaining !== null) {
        st.remaining = remaining;
        st.remaining_at = t;
        // Below SLOW_BELOW: space the rest of the budget out. Above it, a
        // slow-down set from older headers ends: the next slot is at most one
        // base interval away (every earlier slot started before now).
        st.next_at = remaining < SLOW_BELOW
          ? Math.max(st.next_at, t + interval(remaining))
          : Math.min(st.next_at, t + minInterval);
      }
      writeState(st);
    });

  /**
   * One GET through the limiter. 429s are waited out up to maxBlocked in
   * total: every wait for a 429 block counts (this call's or another
   * process's), and after this call got a 429, every wait does.
   */
  const request = async (path: string): Promise<Fetched> => {
    let blockedWaited = 0;
    let got429 = false;
    for (;;) {
      try {
        for (;;) {
          const slot = reserve();
          if (slot.wait <= 0) break;
          if (slot.blocked || got429) {
            if (blockedWaited + slot.wait > maxBlocked) return { kind: "failed" };
            blockedWaited += slot.wait;
          }
          await sleep(slot.wait);
        }
      } catch {
        return { kind: "failed" }; // limiter state unusable (its lock stayed busy)
      }
      let res: Response;
      try {
        res = await doFetch(base + path, {
          headers: { "User-Agent": USER_AGENT, Authorization: `Discogs token=${token}` },
          signal: AbortSignal.timeout(timeoutMs),
        });
      } catch {
        return { kind: "failed" };
      }
      try {
        observe(res);
      } catch {
        // the state stays as it was; the response still counts
      }
      if (res.status === 429) {
        got429 = true;
        continue;
      }
      if (res.status === 404) return { kind: "not_found" };
      if (!res.ok) return { kind: "failed" };
      try {
        return { kind: "ok", body: await res.json() };
      } catch {
        return { kind: "failed" };
      }
    }
  };

  // -- cache --

  const cacheFile = (kind: Kind, key: string) => join(root, "discogs", kind, `${key}.json`);

  const readCache = (kind: Kind, key: string): CacheEntry | null => {
    try {
      const e = JSON.parse(readFileSync(cacheFile(kind, key), "utf8")) as CacheEntry;
      if (e.v !== 1 || e.kind !== kind || e.key !== key || typeof e.ts !== "number") return null;
      const age = now() - e.ts;
      return age >= 0 && age < (e.negative ? NEGATIVE_TTL_MS : TTL_MS[kind]) ? e : null;
    } catch {
      return null; // absent or unreadable: a miss
    }
  };

  const writeCache = (kind: Kind, key: string, negative: boolean, data: unknown): void => {
    const entry: CacheEntry = { v: 1, kind, key, ts: now(), negative, data: negative ? null : data };
    const text = JSON.stringify(entry);
    // The token never reaches a cache file, whatever a response carried.
    if (token.length >= 8 && text.includes(token)) return;
    try {
      atomicWrite(cacheFile(kind, key), text);
    } catch {
      // a cache that cannot be written only costs a later request
    }
  };

  /**
   * A cached or fetched response body; null for a real "nothing": a 404 on a
   * release or artist, or a body `isEmpty` calls empty. Both are cached as
   * negative entries; a failed request (network, 5xx, a 404 on a search, a
   * body `valid` refuses) is not cached.
   */
  const lookup = async (
    kind: Kind,
    key: string,
    path: string,
    valid: (body: unknown) => boolean,
    isEmpty: (body: unknown) => boolean,
  ): Promise<Lookup<unknown | null>> => {
    if (mode !== "refresh") {
      const hit = readCache(kind, key);
      if (hit) return { status: "ok", value: hit.negative ? null : hit.data };
      if (mode === "offline") return { status: "miss" };
    }
    const got = await request(path);
    if (got.kind === "failed") return { status: "unreachable" };
    if (got.kind === "not_found") {
      if (kind === "search") return { status: "unreachable" };
      writeCache(kind, key, true, null);
      return { status: "ok", value: null };
    }
    if (!valid(got.body)) return { status: "unreachable" };
    const empty = isEmpty(got.body);
    writeCache(kind, key, empty, got.body);
    return { status: "ok", value: empty ? null : got.body };
  };

  const hasResults = (b: unknown) => Array.isArray((b as Record<string, unknown> | null)?.results);
  const noResults = (b: unknown) => ((b as { results: unknown[] }).results ?? []).length === 0;
  // A release or artist record: an object with a positive id (anything else is a failed request).
  const isRecord = (b: unknown) => typeof b === "object" && b !== null && positiveId((b as Record<string, unknown>).id) !== null;

  const search = async (params: Record<string, string>): Promise<Lookup<unknown | null>> => {
    const qs = new URLSearchParams(Object.entries(params).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0)));
    return lookup("search", sha1Hex(qs.toString()), `/database/search?${qs}`, hasResults, noResults);
  };

  return {
    async search(q) {
      // Composed (NFC), as in artistAliases: names read from an SMB share
      // come decomposed, and Discogs finds nothing for decomposed Hangul.
      const params: Record<string, string> = { type: "release", per_page: "5" };
      if (q.artist) params.artist = q.artist.normalize("NFC");
      if (q.album) params.release_title = q.album.normalize("NFC");
      if (q.catno) params.catno = q.catno.normalize("NFC");
      const r = await search(params);
      if (r.status !== "ok") return r;
      return { status: "ok", value: r.value === null ? [] : parseSearch(r.value) ?? [] };
    },

    async release(id) {
      const n = positiveId(id);
      if (n === null) return { status: "ok", value: null };
      const r = await lookup("release", String(n), `/releases/${n}`, isRecord, () => false);
      if (r.status !== "ok") return r;
      return { status: "ok", value: r.value === null ? null : parseRelease(r.value) };
    },

    async artistAliases(name) {
      const s = await search({ type: "artist", q: name.normalize("NFC"), per_page: "1" });
      if (s.status !== "ok") return s;
      const first = arr((s.value as Record<string, unknown> | null)?.results)[0];
      // Discogs ids are positive integers; anything else never reaches the URL path.
      const artistId = positiveId(first?.id);
      if (artistId === null) return { status: "ok", value: null };
      const a = await lookup("artist", String(artistId), `/artists/${artistId}`, isRecord, () => false);
      if (a.status !== "ok") return a;
      if (a.value === null) return { status: "ok", value: null };
      const artist = a.value as Record<string, unknown>;
      const names: string[] = [];
      for (const k of ["aliases", "groups"]) for (const x of arr(artist[k])) if (typeof x.name === "string") names.push(x.name);
      names.push(...strings(artist.namevariations));
      return { status: "ok", value: names };
    },
  };
}

/**
 * The client as identify's and assign's DiscogsProvider: unreachable is null
 * (identify reports `discogs_unreachable`), an offline miss is no result.
 */
export function httpDiscogs(token: string, opts: Omit<DiscogsClientOptions, "token"> = {}): DiscogsProvider {
  const client = discogsClient({ ...opts, token });
  return {
    async searchRelease(q) {
      const r = await client.search(q);
      return r.status === "ok" ? r.value : r.status === "miss" ? [] : null;
    },
    async artistAliases(name) {
      const r = await client.artistAliases(name);
      return r.status === "ok" ? r.value : null;
    },
  };
}
