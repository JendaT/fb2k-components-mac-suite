// Doc 03 v1.3 "Scan budget" (amendment 004 item 15): `scan` starts no new
// unpack once it has run for 10 minutes. The archives it did not start are
// listed in the block's `deferred` (`[]` when none), their roots are not
// resolved in this run, the scan exits normally, and the next scan continues
// with them. The budget and the clock are injected (cmdScan deps), so no test
// waits. Fixture corpus only.

import { afterEach, beforeEach, expect, test } from "bun:test";
import { copyFileSync, existsSync, mkdirSync, rmSync } from "node:fs";
import { join } from "node:path";
import { cmdScan, SCAN_UNPACK_BUDGET_MS } from "../src/commands.ts";
import { collectSidecars, setupCorpus, treeHash, type Corpus } from "./helpers.ts";

const OPTS = { json: true, dryRun: false, force: false, filters: {}, all: false };
const CBL = "Carbon Based Lifeforms - Derelicts (2017)";

let corpus: Corpus;
const zipOf = () => join(corpus.income, "downloads", `${CBL}.zip`);
const unpackedOf = (zip: string) => zip.slice(0, -".zip".length) + ".unpacked";

/** A clock that moves `stepMs` forward on every read, from 0. */
function steppingClock(stepMs: number): () => number {
  let t = -stepMs;
  return () => (t += stepMs);
}

beforeEach(() => {
  corpus = setupCorpus();
});

afterEach(() => {
  rmSync(corpus.dir, { recursive: true, force: true });
});

test("the budget is 10 minutes", () => {
  expect(SCAN_UNPACK_BUDGET_MS).toBe(10 * 60 * 1000);
});

test("budget used up: the archive is deferred, nothing unpacked, the rest resolved, exit 0", async () => {
  const before = treeHash(corpus.income);
  const r = await cmdScan(["downloads"], OPTS, { budgetMs: 0 });
  expect(r.errors).toEqual([]);
  expect(r.exitCode).toBe(0);
  const block = r.data![0]!;
  expect(block.archives).toEqual([]);
  expect(block.deferred).toEqual([zipOf()]);
  expect(existsSync(unpackedOf(zipOf()))).toBe(false);
  expect(existsSync(unpackedOf(zipOf()) + ".partial")).toBe(false);
  // The income's other roots are resolved as usual; none from the archive.
  expect(block.written.length).toBeGreaterThan(0);
  expect(block.written.some((w) => w.root_path.includes(".unpacked"))).toBe(false);
  expect(treeHash(corpus.income)).toBe(before);

  // The next scan, within its budget, continues with the deferred archive.
  const next = await cmdScan(["downloads"], OPTS);
  expect(next.errors).toEqual([]);
  expect(next.data![0]!.deferred).toEqual([]);
  expect(next.data![0]!.archives.map((a) => [a.archive, a.action])).toEqual([[zipOf(), "unpacked"]]);
  expect(next.data![0]!.written.map((w) => w.root_path)).toEqual([join(unpackedOf(zipOf()), CBL)]);
});

test("within the budget: deferred is [] and the archive is unpacked", async () => {
  const r = await cmdScan(["downloads"], OPTS);
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.deferred).toEqual([]);
  expect(r.data![0]!.archives.map((a) => a.action)).toEqual(["unpacked"]);
});

test("the budget runs out between two archives: the first is unpacked, the second deferred", async () => {
  const second = join(corpus.income, "downloads", "Second Copy.zip"); // sorts after the first
  copyFileSync(zipOf(), second);
  // Each clock read moves 6 min: start 0, first check 6 (< 10), second check 12 (>= 10).
  const r = await cmdScan(["downloads"], OPTS, { now: steppingClock(6 * 60 * 1000) });
  expect(r.errors).toEqual([]);
  expect(r.exitCode).toBe(0);
  const block = r.data![0]!;
  expect(block.archives.map((a) => [a.archive, a.action])).toEqual([[zipOf(), "unpacked"]]);
  expect(block.deferred).toEqual([second]);
  expect(existsSync(unpackedOf(second))).toBe(false);
});

test("an archive already unpacked is listed as before after the budget, never deferred", async () => {
  expect((await cmdScan(["downloads"], OPTS)).errors).toEqual([]);
  const r = await cmdScan(["downloads"], OPTS, { budgetMs: 0 });
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.archives.map((a) => [a.archive, a.action])).toEqual([[zipOf(), "already_unpacked"]]);
  expect(r.data![0]!.deferred).toEqual([]);
});

test("--all: the budget spans the run; each block lists its own deferred archives", async () => {
  const todoZip = join(corpus.income, "todo", "Later.zip");
  copyFileSync(zipOf(), todoZip);
  const r = await cmdScan([], { ...OPTS, all: true }, { budgetMs: 0 });
  expect(r.errors).toEqual([]);
  expect(r.data!.map((b) => [b.income, b.deferred])).toEqual([
    ["downloads", [zipOf()]],
    ["slsk", []],
    ["todo", [todoZip]],
  ]);
});

test("--dry-run applies the same budget and writes nothing", async () => {
  const r = await cmdScan(["downloads"], { ...OPTS, dryRun: true }, { budgetMs: 0 });
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.dry_run).toBe(true);
  expect(r.data![0]!.deferred).toEqual([zipOf()]);
  expect(collectSidecars(corpus.income)).toEqual([]);
});

test("an archive deferred in a nested dir is reported by its absolute path", async () => {
  const nested = join(corpus.income, "slsk", "deep", "er");
  mkdirSync(nested, { recursive: true });
  copyFileSync(zipOf(), join(nested, "x.zip"));
  const r = await cmdScan(["slsk"], OPTS, { budgetMs: 0 });
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.deferred).toEqual([join(nested, "x.zip")]);
});

test("scan --json: each block has the doc 03 v1.3 keys, deferred included", () => {
  const cli = join(import.meta.dir, "..", "src", "cli.ts");
  const proc = Bun.spawnSync([process.execPath, "run", cli, "scan", "--all", "--dry-run", "--json"], {
    env: { ...process.env, INTAKE_RULES_DIR: corpus.rules },
  });
  expect(proc.exitCode).toBe(0);
  const env = JSON.parse(proc.stdout.toString()) as { ok: boolean; data: Record<string, unknown>[] };
  expect(env.ok).toBe(true);
  for (const block of env.data) {
    expect(Object.keys(block).sort()).toEqual(["archives", "deferred", "dry_run", "income", "kept", "path", "written"]);
    expect(block.deferred).toEqual([]);
  }
});
