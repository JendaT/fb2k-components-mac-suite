// External evidence providers (doc 02). All network access lives here, is
// keyed by env credentials, and degrades to null (unavailable) — the engine
// never requires it. Tests inject fakes; nothing in the test suite touches
// the network.

import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { CLI_VERSION, type IdentCandidate, type MbRelease } from "./types.ts";
import type { SimilarArtist } from "./assign.ts";
import { DEFAULT_ASSIGN_CONFIG } from "./config.ts";
import { httpDiscogs, loadDiscogsToken, type DiscogsSearchQuery, type DiscogsSearchResult } from "./discogs.ts";
import { runTool, type ToolRun } from "./proc.ts";
import { pythonInterpreter, readFirstLine, shebangPython, type InterpreterOptions } from "./python.ts";
import { scriptMissing, shimScript } from "./shimdir.ts";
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

/**
 * `{ release }`, or `{ error }`: the shim's own (`mb_release_not_found`,
 * `beets_unavailable`, `bad_mbid: <id>`, `beets_error: ...`) or the CLI's
 * (`shim_unavailable`, `shim_timeout`, `shim_bad_output`, `shim_exit_<n>`),
 * as for identify.
 */
export type ShimReleaseResult = { release: MbRelease } | { error: string };

export interface ShimReleaseProvider {
  /**
   * The shim's release mode: one MusicBrainz release with beets' item ->
   * track assignment for `files` (as for identify). `release` is a release
   * MBID, or "search" for the best MusicBrainz candidate of a normal search
   * plus up to 3 alternatives.
   */
  release(dir: string, files: string[], release: string): Promise<ShimReleaseResult>;
}

// ---- Discogs ---------------------------------------------------------------
// The client (rate limiter, cache, token file) lives in src/discogs.ts.

export { httpDiscogs, loadDiscogsToken };
export type { DiscogsSearchQuery, DiscogsSearchResult };

// ---- Last.fm similar artists, cached ---------------------------------------

const SIMILAR_TTL_MS = 90 * 24 * 3600 * 1000; // 90 days per doc 02

export { cacheDir };

/**
 * Wrap any similar-source with the on-disk cache (deterministic in tests).
 * The name is composed (NFC) for the key and the source: one read from an SMB
 * share comes decomposed.
 */
export function cachedSimilar(fetcher: SimilarProvider, dir: string = cacheDir()): SimilarProvider {
  return async (name) => {
    const artist = name.normalize("NFC");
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

export const SHIM_SCRIPT = shimScript("beets_identify.py");

export { readFirstLine, shebangPython };

/**
 * The shim command line. INTAKE_BEETS_SHIM (split on spaces) wins: it is a
 * full command, interpreter and script. Otherwise the shim runs under the
 * interpreter rule of src/python.ts (INTAKE_PYTHON, config.toml `python`,
 * `beet`'s shebang interpreter with `beet` looked up on PATH and in the
 * Homebrew dirs, `python3`), because beets is importable there and often not
 * under the first `python3` (Homebrew: beets on python@3.10, `python3` a
 * newer one). `env` and `opts` are parameters so tests use temp files only.
 */
export function shimCommand(
  env: Record<string, string | undefined> = process.env,
  opts: InterpreterOptions = {},
): string[] {
  const override = env.INTAKE_BEETS_SHIM;
  if (override) return override.split(" ").filter(Boolean);
  return [pythonInterpreter(env, opts), SHIM_SCRIPT];
}

/**
 * The beets shim as a provider (identify, and release for the MusicBrainz
 * release mode), one run per root under a time limit
 * (`timeoutMs`, structure.yaml `assign.shim_timeout_s`): the shim's network
 * lookups have no overall bound of their own (the shim tries a
 * failing MusicBrainz request 20 times). A run past the limit is killed with its process
 * group and gives `shim_timeout`; the root is then identified without it, as
 * after any shim error. See runTool for the process group and stop signals.
 * When `cmd` runs `script` and that file is missing, nothing is started:
 * `shim_unavailable`.
 */
export function subprocessShim(
  cmd: string[] = shimCommand(),
  timeoutMs: number = DEFAULT_ASSIGN_CONFIG.shim_timeout_s * 1000,
  script: string = SHIM_SCRIPT,
): ShimProvider & ShimReleaseProvider {
  const run = async (args: string[]) =>
    scriptMissing(cmd, script) ? { error: "shim_unavailable" } : runShim(cmd, args, timeoutMs);
  return {
    async identify(dir, files) {
      const r = await run([dir, ...files]);
      if ("error" in r) return r;
      const doc = r.doc as { candidates?: unknown } | null;
      if (Array.isArray(doc?.candidates)) return { candidates: doc.candidates as IdentCandidate[] };
      return { error: "shim_bad_output" };
    },
    async release(dir, files, release) {
      const r = await run(["--release", release, dir, ...files]);
      if ("error" in r) return r;
      const doc = r.doc as { release?: Partial<MbRelease> } | null;
      const rel = doc?.release;
      if (
        typeof rel === "object" && rel !== null &&
        Array.isArray(rel.tracks) && Array.isArray(rel.unmatched_files) && Array.isArray(rel.alternatives)
      )
        return { release: rel as MbRelease };
      return { error: "shim_bad_output" };
    },
  };
}

/**
 * One shim run (`args` then `--json`) under the time limit: its parsed JSON
 * document, or the error identify and release report. Files go as
 * arguments, not stdin: the shim gives beets no stdin.
 */
async function runShim(cmd: string[], args: string[], timeoutMs: number): Promise<{ doc: unknown } | { error: string }> {
  let run: ToolRun;
  try {
    run = await runTool([...cmd, ...args, "--json"], timeoutMs, {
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
    return { doc: JSON.parse(out) };
  } catch {
    return { error: "shim_bad_output" };
  }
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
