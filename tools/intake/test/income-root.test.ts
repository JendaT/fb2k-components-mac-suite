// Doc 03 v1.3 "Income folders" (amendment 004 item 19): `scan` and `resolve`
// never make an income folder itself a root and never write
// `<income folder>/.intake.json`. Loose audio files at an income folder's top
// level are not resolved; disc dirs right under it are not merged into it; an
// image file at its top level gets no stub. Fixture trees only.

import { afterEach, beforeEach, expect, test } from "bun:test";
import { cpSync, mkdirSync, mkdtempSync, readdirSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { cmdResolve, cmdScan, cmdStatus } from "../src/commands.ts";
import { collectSidecars, FIXTURES } from "./helpers.ts";

const OPTS = { json: true, dryRun: false, force: false, filters: {}, all: false };
const POLLEN = join(FIXTURES, "income", "downloads", "Aes Dana [2012] Pollen (Ultimae Records; inre042)");
const SYNC24 = join(FIXTURES, "income", "downloads", "Sync24 [2024] Omnimotion Remixed");
const LOOSE = join(FIXTURES, "income", "slsk", "loose");
const ISO = join(FIXTURES, "income", "downloads", "Ambient Collection (1997)", "Ambient Collection (1997).iso");

let dir: string;
let income: string;
let rules: string;
let prevRules: string | undefined;

/** A rules dir whose income.yaml lists one income folder at `path`. */
function writeRules(path: string): void {
  writeFileSync(join(rules, "income.yaml"), `income:\n  - name: inc\n    path: ${path}\n    source_type: manual\n`);
}

const sidecarsAtTop = (): string[] => readdirSync(income).filter((n) => n.startsWith(".intake."));

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "intake-income-root-"));
  income = join(dir, "income");
  rules = join(dir, "rules");
  mkdirSync(income, { recursive: true });
  mkdirSync(rules, { recursive: true });
  writeRules(income);
  prevRules = process.env.INTAKE_RULES_DIR;
  process.env.INTAKE_RULES_DIR = rules;
});

afterEach(() => {
  process.env.INTAKE_RULES_DIR = prevRules;
  rmSync(dir, { recursive: true, force: true });
});

/** Copy the audio of a fixture album (no cover) to `dest`. */
function copyAudio(from: string, dest: string): void {
  mkdirSync(dest, { recursive: true });
  for (const n of readdirSync(from)) if (/\.(flac|mp3|ogg|wav|aiff)$/.test(n)) cpSync(join(from, n), join(dest, n));
}

test("loose album files at the income top level are not resolved; a release dir beside them is", async () => {
  copyAudio(POLLEN, income); // one album's files, loose at the top
  copyAudio(SYNC24, join(income, "Sync24 [2024] Omnimotion Remixed"));
  const r = await cmdScan(["inc"], OPTS);
  expect(r.errors).toEqual([]);
  expect(r.exitCode).toBe(0);
  const block = r.data![0]!;
  expect(block.written.map((w) => w.root_path)).toEqual([join(income, "Sync24 [2024] Omnimotion Remixed")]);
  expect(block.kept).toEqual([]);
  expect(sidecarsAtTop()).toEqual([]);
  expect(cmdStatus([], OPTS).data!.map((s) => s.root_path)).toEqual([join(income, "Sync24 [2024] Omnimotion Remixed")]);
});

test("loose singles at the top level get no virtual sidecars either", async () => {
  copyAudio(LOOSE, income); // four unrelated tracks: would be singles roots in any other dir
  const r = await cmdScan(["inc"], OPTS);
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.written).toEqual([]);
  expect(sidecarsAtTop()).toEqual([]);
});

test("disc dirs right under the income folder are not merged into it", async () => {
  copyAudio(POLLEN, join(income, "CD1"));
  copyAudio(SYNC24, join(income, "CD2"));
  const r = await cmdScan(["inc"], OPTS);
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.written.map((w) => w.root_path).sort()).toEqual([join(income, "CD1"), join(income, "CD2")]);
  expect(sidecarsAtTop()).toEqual([]);
  // The same disc dirs one level down merge into their release dir as before.
  const release = join(income, "Some Album");
  copyAudio(POLLEN, join(release, "CD1"));
  copyAudio(POLLEN, join(release, "CD2"));
  const again = await cmdScan(["inc"], OPTS);
  expect(again.errors).toEqual([]);
  expect(again.data![0]!.written.map((w) => w.root_path)).toEqual([release]);
});

test("an image file at the top level gets no stub; in a dir of its own it does", async () => {
  cpSync(ISO, join(income, "Image (1999).iso"));
  const top = await cmdScan(["inc"], OPTS);
  expect(top.errors).toEqual([]);
  expect(top.data![0]!.written).toEqual([]);
  expect(sidecarsAtTop()).toEqual([]);

  mkdirSync(join(income, "Image Dir"));
  cpSync(ISO, join(income, "Image Dir", "Image (1999).iso"));
  const sub = await cmdScan(["inc"], OPTS);
  expect(sub.errors).toEqual([]);
  expect(sub.data![0]!.written.map((w) => [w.root_path, w.status, w.virtual])).toEqual([
    [join(income, "Image Dir"), "new", true],
  ]);
});

test("resolve on the income folder itself writes nothing at its top level", async () => {
  copyAudio(POLLEN, income);
  copyAudio(SYNC24, join(income, "Sync24 [2024] Omnimotion Remixed"));
  for (const dryRun of [true, false]) {
    const r = await cmdResolve([income], { ...OPTS, dryRun });
    expect(r.errors).toEqual([]);
    expect(r.data!.written.map((w) => w.root_path)).toEqual([join(income, "Sync24 [2024] Omnimotion Remixed")]);
  }
  expect(sidecarsAtTop()).toEqual([]);
});

test("the income folder is recognised by its real path (income.yaml names a symlink)", async () => {
  const link = join(dir, "income-link");
  symlinkSync(income, link);
  writeRules(link);
  copyAudio(POLLEN, income);
  // resolve given the real path, which income.yaml does not spell
  const r = await cmdResolve([income], OPTS);
  expect(r.errors).toEqual([]);
  expect(r.data!.written).toEqual([]);
  // scan walks the symlink path
  const s = await cmdScan(["inc"], OPTS);
  expect(s.errors).toEqual([]);
  expect(s.data![0]!.written).toEqual([]);
  expect(collectSidecars(income)).toEqual([]);
});
