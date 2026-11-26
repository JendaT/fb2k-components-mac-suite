// External evidence providers (doc 02). All network access lives here, is
// keyed by env credentials, and degrades to null (unavailable) — the engine
// never requires it. Tests inject fakes; nothing in the test suite touches
// the network.

import { closeSync, existsSync, mkdirSync, openSync, readFileSync, readSync, writeFileSync } from "node:fs";
import { basename, isAbsolute, join } from "node:path";
import { CLI_VERSION, type IdentCandidate } from "./types.ts";
import type { SimilarArtist } from "./assign.ts";
import { DEFAULT_ASSIGN_CONFIG } from "./config.ts";
import { httpDiscogs, loadDiscogsToken, type DiscogsSearchQuery, type DiscogsSearchResult } from "./discogs.ts";
import { runTool, type ToolRun } from "./proc.ts";
import { cacheDir, sha1Hex } from "./util.ts";

// The tool name and version only: no URL, no account handle, nothing that
// identifies the person running it reaches Last.fm (src/discogs.ts sends the
// same to Discogs).
const USER_AGENT = `jl-intake/${CLI_VERSION}`;

export interface DiscogsProvider {
  searchRelease(q: DiscogsSearchQuery): Promise<DiscogsSearchResult[] | null>;
  artistAliases(name: string): Promise<string[] | null>;
}

export type SimilarProvider = (artist: string) => Promise<SimilarArtist[] | null>;

export type ShimResult = { candidates: IdentCandidate[] } | { error: string };

export interface ShimProvider {
  /**
   * `files`: the root's audio files, relative to `dir` (the sidecar's
   * `files[].path`, quality shadows excluded). Disc subdirs come along this
   * way; the shim never lists `dir` itself.
   */
  identify(dir: string, files: string[]): Promise<ShimResult>;
}

// ---- Discogs ---------------------------------------------------------------
// The client (rate limiter, cache, token file) lives in src/discogs.ts.

export { httpDiscogs, loadDiscogsToken };
export type { DiscogsSearchQuery, DiscogsSearchResult };

// ---- Last.fm similar artists, cached ---------------------------------------

const SIMILAR_TTL_MS = 90 * 24 * 3600 * 1000; // 90 days per doc 02

export { cacheDir };

/** Wrap any similar-source with the on-disk cache (deterministic in tests). */
export function cachedSimilar(fetcher: SimilarProvider, dir: string = cacheDir()): SimilarProvider {
  return async (artist) => {
    const file = join(dir, "similar", sha1Hex(artist.toLowerCase()) + ".json");
    if (existsSync(file)) {
      try {
        const doc = JSON.parse(readFileSync(file, "utf8"));
        if (Date.now() - doc.ts < SIMILAR_TTL_MS) return doc.similar as SimilarArtist[];
      } catch {
        // fall through to refetch
      }
    }
    const similar = await fetcher(artist);
    if (similar) {
      mkdirSync(join(dir, "similar"), { recursive: true });
      writeFileSync(file, JSON.stringify({ ts: Date.now(), artist, similar }));
    }
    return similar;
  };
}

export function httpLastfm(apiKey: string): SimilarProvider {
  return async (artist) => {
    try {
      const params = new URLSearchParams({
        method: "artist.getsimilar",
        artist,
        api_key: apiKey,
        format: "json",
        limit: "20",
        autocorrect: "1",
      });
      const res = await fetch(`https://ws.audioscrobbler.com/2.0/?${params}`, {
        headers: { "User-Agent": USER_AGENT },
        signal: AbortSignal.timeout(10_000),
      });
      if (!res.ok) return null;
      const doc = (await res.json()) as { similarartists?: { artist?: { name: string; match: string }[] } };
      const list = doc.similarartists?.artist;
      if (!Array.isArray(list)) return null;
      return list.map((a) => ({ name: a.name, match: parseFloat(a.match) || 0 }));
    } catch {
      return null;
    }
  };
}

// ---- beets shim ------------------------------------------------------------

const SHIM_SCRIPT = join(import.meta.dir, "..", "shim", "beets_identify.py");
const PYTHON_NAME = /^python(\d+(\.\d+)?)?$/; // python, python3, python3.10
const SHEBANG_MAX = 512; // macOS reads at most this much of a #! line

/**
 * A file's first line, or null when it cannot be read or has no line break
 * within SHEBANG_MAX bytes (a binary, or a #! line too long to trust).
 */
export function readFirstLine(file: string): string | null {
  let fd: number | null = null;
  try {
    fd = openSync(file, "r");
    const buf = Buffer.alloc(SHEBANG_MAX);
    const n = readSync(fd, buf, 0, buf.length, 0);
    const nl = buf.subarray(0, n).indexOf(0x0a);
    if (nl < 0 && n === buf.length) return null;
    return buf.subarray(0, nl < 0 ? n : nl).toString("utf8").replace(/\r$/, "");
  } catch {
    return null;
  } finally {
    if (fd !== null) closeSync(fd);
  }
}

/**
 * The Python interpreter a `#!` line names, or null when it names none:
 * `#!/abs/path/python3.10` gives that path, `#!/usr/bin/env [-S] python3`
 * gives the bare name (resolved on PATH at spawn). Interpreter flags after
 * the name are dropped.
 */
export function shebangPython(line: string | null): string | null {
  if (!line?.startsWith("#!")) return null;
  const words = line.slice(2).trim().split(/[ \t]+/);
  const first = words[0] ?? "";
  if (!isAbsolute(first)) return null;
  if (basename(first) === "env") {
    const name = words[words[1] === "-S" ? 2 : 1] ?? "";
    return PYTHON_NAME.test(name) ? name : null;
  }
  return PYTHON_NAME.test(basename(first)) ? first : null;
}

/**
 * The shim command line. INTAKE_BEETS_SHIM (split on spaces) wins. Otherwise
 * the shim runs under the interpreter of the `beet` found on PATH, read from
 * its shebang, because beets is importable there and often not under the
 * first `python3` (Homebrew: beets on python@3.10, `python3` a newer one).
 * No `beet`, an unreadable one, a binary or a non-Python shebang: `python3`.
 * `env` and `readLine` are parameters so tests can use a temp PATH with fake
 * `beet` scripts (Bun.which does not see later changes to process.env.PATH
 * unless the PATH is passed to it).
 */
export function shimCommand(
  env: Record<string, string | undefined> = process.env,
  readLine: (file: string) => string | null = readFirstLine,
): string[] {
  const override = env.INTAKE_BEETS_SHIM;
  if (override) return override.split(" ").filter(Boolean);
  const beet = env.PATH ? Bun.which("beet", { PATH: env.PATH }) : null;
  return [(beet ? shebangPython(readLine(beet)) : null) ?? "python3", SHIM_SCRIPT];
}

/**
 * The beets shim as a provider, one run per root under a time limit
 * (`timeoutMs`, structure.yaml `assign.shim_timeout_s`): the shim's network
 * lookups have no overall bound of their own (musicbrainzngs retries a
 * failing request 8 times). A run past the limit is killed with its process
 * group and gives `shim_timeout`; the root is then identified without it, as
 * after any shim error. See runTool for the process group and stop signals.
 */
export function subprocessShim(
  cmd: string[] = shimCommand(),
  timeoutMs: number = DEFAULT_ASSIGN_CONFIG.shim_timeout_s * 1000,
): ShimProvider {
  return {
    async identify(dir, files) {
      let run: ToolRun;
      try {
        // Files as arguments, not stdin: the shim gives beets no stdin.
        run = await runTool([...cmd, dir, ...files, "--json"], timeoutMs, {
          captureStdout: true,
          env: { ...process.env },
        });
      } catch {
        return { error: "shim_unavailable" };
      }
      if (run.timedOut) return { error: "shim_timeout" };
      const { code, stdout: out } = run;
      if (code !== 0) {
        try {
          const doc = JSON.parse(out);
          if (typeof doc?.error === "string") return { error: doc.error };
        } catch {
          // non-JSON failure output
        }
        return { error: `shim_exit_${code}` };
      }
      try {
        const doc = JSON.parse(out);
        if (Array.isArray(doc?.candidates)) return { candidates: doc.candidates as IdentCandidate[] };
        return { error: "shim_bad_output" };
      } catch {
        return { error: "shim_bad_output" };
      }
    },
  };
}

// ---- env-driven factory -----------------------------------------------------

export interface Providers {
  discogs: DiscogsProvider | null;
  /**
   * Why Discogs is off when the user should hear about it (a token file
   * group or others can read: `discogs_token_file_mode`), else null or
   * absent. identify reports it where it reports `discogs_unreachable`.
   */
  discogsIssue?: string | null;
  similar: SimilarProvider | null;
  shim: ShimProvider | null;
}

export interface ProviderOptions {
  /** Time limit on one beets shim run; default: `assign.shim_timeout_s`'s default. */
  shimTimeoutMs?: number;
}

export function buildProviders(opts: ProviderOptions = {}): Providers {
  // DISCOGS_TOKEN, else the token file (src/discogs.ts loadDiscogsToken).
  const discogs = loadDiscogsToken();
  const lastfmKey = process.env.LASTFM_API_KEY;
  return {
    discogs: discogs.token !== null ? httpDiscogs(discogs.token) : null,
    discogsIssue: discogs.token !== null ? null : discogs.issue,
    similar: lastfmKey ? cachedSimilar(httpLastfm(lastfmKey)) : null,
    shim: subprocessShim(shimCommand(), opts.shimTimeoutMs),
  };
}
