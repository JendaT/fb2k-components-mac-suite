// A corpus of generated albums for the placement and gc safety tests: a
// temp income folder, a temp library, and FLACs encoded from generated PCM
// with synthetic tags. No fixture album is used.

import { expect } from "bun:test";
import { mkdirSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { cmdResolve } from "../src/commands.ts";
import { cmdAssign } from "../src/commands-p2.ts";
import { cmdApprove, cmdExecute, cmdPropose } from "../src/commands-p3.ts";
import type { Providers } from "../src/providers.ts";
import { readSidecar } from "../src/sidecar.ts";
import type { Sidecar } from "../src/types.ts";
import { makeTierRoots } from "./helpers.ts";

export const OPTS = {
  json: true, dryRun: false, force: false, filters: {}, all: false,
  allResolved: false, batch: null, approved: false, resume: false,
  age: null, relocateDj: false, collection: null, by: null,
};
export const DRY = { ...OPTS, dryRun: true };
export const OFFLINE: { providers: Providers } = { providers: { discogs: null, similar: null, shim: null } };
export const COLLECTION = "[Collection A]";

export interface Bench {
  dir: string;
  income: string;
  library: string;
  rules: string;
  journal: string;
}

/** Fresh income, library and rules dirs under one temp dir; sets INTAKE_RULES_DIR. */
export function setupBench(): Bench {
  const dir = mkdtempSync(join(tmpdir(), "intake-place-"));
  const b: Bench = {
    dir, income: join(dir, "income"), library: join(dir, "library"), rules: join(dir, "rules"),
    journal: join(dir, "journal", "intake-journal.ndjson"),
  };
  mkdirSync(b.income);
  mkdirSync(b.rules);
  writeFileSync(join(b.rules, "income.yaml"), `income:\n  - { name: inbox, path: ${b.income}, source_type: web }\n`);
  writeFileSync(join(b.rules, "genre-map.yaml"), "artists: {}\nfeedback: {}\naliases: {}\nexceptions: []\n");
  writeFileSync(
    join(b.rules, "structure.yaml"),
    [
      "tiers:",
      `  music.uhq: { root: ${b.library}/music.uhq, gate: hires, growth: active }`,
      `  music.hq: { root: ${b.library}/music.hq, gate: lossless-first, growth: primary }`,
      "journal:",
      `  path: ${b.journal}`,
      "gc:",
      `  dj_zone: ${join(dir, "dj")}`,
      `  dj_collections: ["${COLLECTION}"]`,
      "",
    ].join("\n"),
  );
  process.env.INTAKE_RULES_DIR = b.rules;
  delete process.env.DISCOGS_TOKEN;
  delete process.env.LASTFM_API_KEY;
  makeTierRoots(b.rules);
  return b;
}

function run(argv: string[], stdin?: Uint8Array): void {
  const p = Bun.spawnSync(argv, { stdin: stdin ?? "ignore", stdout: "ignore", stderr: "pipe" });
  if (p.exitCode !== 0) throw new Error(`${argv[0]} failed: ${p.stderr.toString()}`);
}

/** One second of deterministic 16-bit stereo noise, so the frames are large. */
function pcm(seed: number): Uint8Array {
  const out = new Int16Array(44100 * 2);
  let x = (seed + 1) * 2654435761 >>> 0;
  for (let i = 0; i < out.length; i++) {
    x = (Math.imul(x, 1664525) + 1013904223) >>> 0;
    out[i] = (x >>> 18) - 8192;
  }
  return new Uint8Array(out.buffer);
}

export function writeFlac(path: string, seed: number, tags: Record<string, string>, level = 5): void {
  run([
    "flac", "-s", "-f", `-${level}`, "--force-raw-format", "--endian=little", "--sign=signed", "--channels=2", "--bps=16",
    "--sample-rate=44100", ...Object.entries(tags).map(([k, v]) => `--tag=${k}=${v}`), "-o", path, "-",
  ], pcm(seed));
}

/** An album dir `<income>/<sub>` with `tracks` FLACs in it. */
export function makeAlbum(b: Bench, sub: string, artist: string, album: string, tracks = 2, seed = 0): string {
  const dir = join(b.income, sub);
  mkdirSync(dir, { recursive: true });
  for (let i = 1; i <= tracks; i++) {
    writeFlac(join(dir, `0${i} - Track ${i}.flac`), seed + i, {
      ARTIST: artist, ALBUMARTIST: artist, ALBUM: album, DATE: "2020", TITLE: `Track ${i}`, TRACKNUMBER: String(i),
    });
  }
  return dir;
}

export const sidecarOf = (dir: string): Sidecar => readSidecar(join(dir, ".intake.json"))!;

/** Resolve, assign, propose and approve `dir`. */
export async function approve(dir: string): Promise<void> {
  expect((await cmdResolve([dir], OPTS)).errors).toEqual([]);
  expect((await cmdAssign([dir], { ...OPTS, collection: COLLECTION }, OFFLINE)).errors).toEqual([]);
  expect((await cmdPropose([dir], OPTS, OFFLINE)).errors).toEqual([]);
  expect(cmdApprove([dir], OPTS).errors).toEqual([]);
}

/** approve() and execute `dir`; returns the library dir. */
export async function place(dir: string): Promise<string> {
  await approve(dir);
  expect((await cmdExecute([dir], OPTS)).errors).toEqual([]);
  return sidecarOf(dir).placed!.target_path;
}
