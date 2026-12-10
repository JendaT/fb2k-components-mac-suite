// Shared fixtures of the tag-apply and execute-with-choices tests: a temp
// income folder, tier root, journal and rules dir; sidecars written by hand;
// a fake tag_io (an object answering from a table), a fake shim release mode
// and a stub Discogs fetch. Synthetic names and temp dirs only.

import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { DiscogsFetch } from "../src/discogs.ts";
import type { ShimReleaseResult } from "../src/providers.ts";
import { pythonInterpreter } from "../src/python.ts";
import { serializeSidecar } from "../src/sidecar.ts";
import { subprocessTagIo, TAG_FIELDS, TAG_IO_SCRIPT, type TagField, type TagIoClient, type TagReadFile, type TagWriteJob } from "../src/tagio.ts";
import type { Identification, MbRelease, Proposal, Sidecar, Status, TagChoices } from "../src/types.ts";

export const MBID = "1b2c3d4e-5f60-4a7b-8c9d-0e1f2a3b4c5d";
export const MBID_OTHER = "2c3d4e5f-6071-4b8c-9d0e-1f2a3b4c5d6e";
export const TOKEN = "synthetic-token-0123456789abcdef";

// ---------------------------------------------------------------- interpreter

/** A Python that imports mutagen: INTAKE_PYTHON, else the interpreter rule without a config file; null when none. */
export function findMutagenPython(): string | null {
  const noConfig = join(tmpdir(), "intake-no-config.toml"); // never created
  for (const py of [process.env.INTAKE_PYTHON, pythonInterpreter({ PATH: process.env.PATH }, { configFile: noConfig })]) {
    if (!py) continue;
    try {
      if (Bun.spawnSync([py, "-I", "-c", "import mutagen"], { stdout: "ignore", stderr: "ignore" }).exitCode === 0) return py;
    } catch {
      // not runnable: try the next one
    }
  }
  return null;
}

export const realTagIo = (python: string): TagIoClient => subprocessTagIo([python, "-I", TAG_IO_SCRIPT]);

// ---------------------------------------------------------------- the temp world

export interface World {
  tmp: string;
  income: string;
  tierRoot: string;
  journalPath: string;
  rules: string;
  savedRulesDir: string | undefined;
  seq: number;
}

export function writeRules(w: World, dir: string, extra: string[] = []): void {
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "income.yaml"), `income:\n  - name: inbox\n    path: ${w.income}\n    source_type: web\n`);
  writeFileSync(
    join(dir, "structure.yaml"),
    [
      "tiers:",
      `  music.hq: { root: ${w.tierRoot}, gate: lossless-first, growth: primary }`,
      "naming:",
      '  release: "{artist} [{year}] {album} ({label}; {catno})"',
      '  release_no_label: "{artist} [{year}] {album}"',
      "journal:",
      `  path: ${w.journalPath}`,
      ...extra,
      "",
    ].join("\n"),
  );
}

/** A fresh temp world; sets INTAKE_RULES_DIR (closeWorld restores it). */
export function openWorld(label: string): World {
  const tmp = mkdtempSync(join(tmpdir(), `intake-${label}-`));
  const w: World = {
    tmp,
    income: join(tmp, "income", "inbox"),
    tierRoot: join(tmp, "library", "music.hq"),
    journalPath: join(tmp, "journal", "intake-journal.ndjson"),
    rules: join(tmp, "rules"),
    savedRulesDir: process.env.INTAKE_RULES_DIR,
    seq: 0,
  };
  mkdirSync(w.income, { recursive: true });
  mkdirSync(w.tierRoot, { recursive: true });
  writeRules(w, w.rules);
  process.env.INTAKE_RULES_DIR = w.rules;
  return w;
}

export function closeWorld(w: World): void {
  if (w.savedRulesDir === undefined) delete process.env.INTAKE_RULES_DIR;
  else process.env.INTAKE_RULES_DIR = w.savedRulesDir;
  rmSync(w.tmp, { recursive: true, force: true });
}

export const nextId = (w: World) => `itk_${(0xc0000000 + ++w.seq).toString(16)}`;

export function ident(over: Partial<Identification> = {}): Identification {
  return {
    status: "shim", source: "mb", release_id: MBID, artist: "Example Artist", album: "Example Album", year: "2004", label: null,
    catno: null, styles: [], genres: [], distance: 0.02, grammar: null, candidates: null, identified_at: "2026-11-26T00:00:00+01:00",
    ...over,
  };
}

export interface SidecarOpts {
  status?: Status;
  identification?: Identification | null;
  proposal?: Proposal | null;
  tagChoices?: TagChoices;
  codec?: string;
  shadows?: string[];
}

export function sidecar(id: string, files: { path: string; hash: string }[], o: SidecarOpts = {}): Sidecar {
  const sc: Sidecar = {
    schema: 1, id, resolver_version: "0.2.0", resolved_at: "2026-11-26T00:00:00+01:00",
    source: { income_folder: "inbox", source_type: "web", archive: null },
    virtual: false,
    files: files.map((f) => ({
      path: f.path, audio_hash: f.hash, codec: o.codec ?? "flac", lossless: true, sample_rate: 44100, bit_depth: 16, bitrate: null, duration: null,
      tags: { albumartist: null, artist: null, album: null, title: null, tracknumber: null, disc: null, date: null },
      ...(o.shadows?.includes(f.path) ? { quality_shadow: true as const } : {}),
    })),
    discs: null,
    cluster: {
      albumartist: "Example Artist", album: "Example Album", confidence: 1, needs_review: false,
      signals: { purity: 1, seq: 1, artifacts: 1, name_parse: 1, quality_homog: 1 },
    },
    quality: { tier_eligible: "hq", issues: [] },
    identification: o.identification === undefined ? ident() : o.identification,
    proposal: o.proposal ?? null,
    status: o.status ?? "approved",
    history: [],
  };
  if (o.tagChoices) sc.tag_choices = o.tagChoices;
  return sc;
}

/** A proposal for collection `[Example]` with `target`. */
export function proposal(target: string | null): Proposal {
  return {
    engine_version: "0.2.0", ranked: [{ collection: "[Example]", score: 0.9, evidence: { artist_prior: 1, label_prior: 0, similar_vote: 0, style_hint: 0 } }],
    target_collection: "[Example]", confidence: 0.9, margin: 0.9, target_path: target, structure_slot: target ? "releases" : null,
    assigned_by: "engine", alternates_shown: false,
  };
}

/**
 * An income root whose files are empty placeholders (the fake tag_io reads
 * them; nothing hashes them): `files` maps each path to its audio_hash key.
 */
export function logicRoot(w: World, files: Record<string, string>, o: SidecarOpts = {}): { dir: string; id: string; sidecarPath: string } {
  const dir = join(w.income, `Logic ${++w.seq}`);
  for (const p of Object.keys(files)) {
    mkdirSync(join(dir, p, ".."), { recursive: true });
    writeFileSync(join(dir, p), "");
  }
  const id = nextId(w);
  const sc = sidecar(id, Object.entries(files).map(([path, hash]) => ({ path, hash })), o);
  const sidecarPath = join(dir, ".intake.json");
  writeFileSync(sidecarPath, serializeSidecar(sc));
  return { dir, id, sidecarPath };
}

// ---------------------------------------------------------------- fake tag_io

export interface FakeFile {
  fields?: Partial<Record<TagField, string[]>>;
  id3_version?: 2 | 3 | 4 | null;
  refused?: boolean;
  error?: "unsupported_format" | "unreadable";
}

export function readOf(path: string, f: FakeFile): TagReadFile {
  if (f.error) return { path, format: null, fields: null, refused: null, id3_version: null, tidal: false, error: f.error, detail: null };
  const fields = Object.fromEntries(TAG_FIELDS.map((k) => {
    const values = f.fields?.[k] ?? [];
    return [k, { alias: values.length > 0 ? k : null, values, other_aliases: {} }];
  })) as TagReadFile["fields"];
  return {
    path, format: "flac", fields, id3_version: f.id3_version ?? null, tidal: false, error: null, detail: null,
    refused: f.refused ? { reason: "id3_unsupported", detail: "more than one ID3v2 tag at the head" } : null,
  };
}

export interface FakeTagIo extends TagIoClient {
  reads: { base: string; paths: string[] }[];
  writes: TagWriteJob[];
}

/** A tag_io that answers reads from `files` (an unlisted path reads as untagged); `onRead` runs on every read. */
export function fakeTagIo(files: Record<string, FakeFile>, onRead?: () => void): FakeTagIo {
  const reads: FakeTagIo["reads"] = [];
  const writes: TagWriteJob[] = [];
  return {
    reads,
    writes,
    async read(base, paths) {
      onRead?.();
      reads.push({ base, paths });
      return { tag_io: 2, mutagen: "fake", files: paths.map((p) => readOf(p, files[p] ?? {})) };
    },
    async write(job) {
      writes.push(job);
      throw new Error("the fake tag_io does not write");
    },
  };
}

// ---------------------------------------------------------------- sources

export function fakeShim(answer: (which: string) => ShimReleaseResult) {
  const calls: string[] = [];
  return {
    calls,
    async release(_dir: string, _files: string[], which: string): Promise<ShimReleaseResult> {
      calls.push(which);
      return answer(which);
    },
  };
}

/** A MusicBrainz release with one track per path (titles and numbers in order). */
export function mbRelease(paths: string[], over: Partial<MbRelease> = {}, tracks: Partial<MbRelease["tracks"][number]>[] = []): MbRelease {
  return {
    release_id: MBID, artist: "Example Artist", album: "Example Album", date: "2004-05-06", original_date: null, label: "Example Records",
    catno: "EX-001", country: "XE", media: "CD", albumdisambig: null, track_count: paths.length, artist_id: null,
    tracks: paths.map((file, i) => ({
      file, title: `Track ${i + 1}`, artist: "Example Artist", disc: 1, track: i + 1, length: null, track_id: `r-${i + 1}`,
      release_track_id: `t-${i + 1}`, ...tracks[i],
    })),
    unmatched_files: [], distance: 0.02, alternatives: [], ...over,
  };
}

export const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

/** Discogs on a stub fetch: `routes` by path ("search" for the search). */
export function discogsDeps(routes: Record<string, () => Response>, cacheDir: string) {
  const paths: string[] = [];
  const fetch: DiscogsFetch = async (url) => {
    const u = new URL(url);
    const key = u.pathname === "/database/search" ? "search" : u.pathname;
    paths.push(key);
    return (routes[key] ?? (() => json({ message: "not found" }, 404)))();
  };
  return {
    paths,
    discogsToken: { token: TOKEN, source: "env" as const },
    discogsClient: { baseUrl: "http://127.0.0.1:9", fetch, cacheDir, minIntervalMs: 0, sleep: async () => {} },
  };
}

export function discogsRelease(id: number, titles: string[], over: Record<string, unknown> = {}) {
  return {
    id, title: "Example Album", year: 2004, released: "2004", country: "Germany",
    artists: [{ name: "Example Artist (2)", anv: "", join: "" }],
    labels: [{ name: "Example Records", catno: "EX-001" }],
    formats: [{ name: "CD", qty: "1", descriptions: ["Album"] }],
    tracklist: titles.map((title, i) => ({ position: `${i + 1}`, type_: "track", title, duration: "" })),
    ...over,
  };
}

export const NO_DISCOGS = { discogsToken: { token: null, issue: null } } as const;
