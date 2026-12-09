// Doc 03 v1.3 "A new root that grew" (amendment 004 item 18). `scan` keeps an
// existing sidecar, with one exception: a whole-dir root in status `new`
// whose audio files (by name) no longer match its `files[]`, and which has no
// identification and no proposal, is rebuilt as `resolve --force` would,
// keeping its id and history, and listed in `written`. A grown `new` root
// that already has an identification or a proposal is kept: scan sets
// `needs_review` and records `files_changed` (doc 01). `resolve` never does
// either. Fixture trees only; the thresholds are raised so the roots stay
// `new`.

import { afterEach, beforeEach, expect, spyOn, test } from "bun:test";
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import * as hashing from "../src/audioHash.ts";
import { cmdResolve, cmdScan } from "../src/commands.ts";
import { cmdAssign, cmdIdentify } from "../src/commands-p2.ts";
import { lockDefaults } from "../src/lock.ts";
import type { Providers } from "../src/providers.ts";
import { readSidecar } from "../src/sidecar.ts";
import type { Sidecar } from "../src/types.ts";
import { collectSidecars, FIXTURES } from "./helpers.ts";

const OPTS = { json: true, dryRun: false, force: false, filters: {}, all: false, collection: null, by: null };
const OFFLINE: { providers: Providers } = { providers: { discogs: null, similar: null, shim: null } };
const HOLDER = join(import.meta.dir, "fakes", "lock-holder.ts");
const POLLEN = join(FIXTURES, "income", "downloads", "Aes Dana [2012] Pollen (Ultimae Records; inre042)");
const SYNC24 = join(FIXTURES, "income", "downloads", "Sync24 [2024] Omnimotion Remixed");
const P1 = "01 - Iliona.flac";
const P2 = "02 - Signs.flac";
const P3 = "03 - Adonai.flac";

let dir: string;
let income: string;
let rules: string;
let release: string;
let prevRules: string | undefined;

const doc = (d: string = release): Sidecar => readSidecar(join(d, ".intake.json"))!;
const raw = (d: string = release): string => readFileSync(join(d, ".intake.json"), "utf8");
const add = (name: string, from = POLLEN, to = release) => cpSync(join(from, name), join(to, name));
const scan = (dryRun = false) => cmdScan(["inc"], { ...OPTS, dryRun });

/**
 * Rules with one income folder and resolver thresholds no fixture root
 * reaches, so every root stays `new`.
 */
function writeRules(thresholds = "{ resolved: 0.99, review: 0.98 }"): void {
  writeFileSync(join(rules, "income.yaml"), `income:\n  - name: inc\n    path: ${income}\n    source_type: manual\n`);
  writeFileSync(join(rules, "structure.yaml"), `resolver:\n  thresholds: ${thresholds}\n`);
}

beforeEach(async () => {
  dir = mkdtempSync(join(tmpdir(), "intake-grown-"));
  income = join(dir, "income");
  rules = join(dir, "rules");
  release = join(income, "Aes Dana [2012] Pollen");
  mkdirSync(release, { recursive: true });
  mkdirSync(rules, { recursive: true });
  writeRules();
  prevRules = process.env.INTAKE_RULES_DIR;
  process.env.INTAKE_RULES_DIR = rules;
  delete process.env.DISCOGS_TOKEN;
  delete process.env.LASTFM_API_KEY;
  add(P1);
  add(P2);
  const first = await scan();
  expect(first.errors).toEqual([]);
  expect(doc().status).toBe("new");
  expect(doc().files.map((f) => f.path)).toEqual([P1, P2]);
});

afterEach(() => {
  process.env.INTAKE_RULES_DIR = prevRules;
  rmSync(dir, { recursive: true, force: true });
});

test("grown, nothing decided: scan rebuilds it in place, keeps id and history, lists it in written", async () => {
  const before = doc();
  add(P3);
  const r = await scan();
  expect(r.errors).toEqual([]);
  expect(r.exitCode).toBe(0);
  const block = r.data![0]!;
  expect(block.kept).toEqual([]);
  expect(block.written.map((w) => [w.id, w.root_path, w.sidecar_path])).toEqual([
    [before.id, release, join(release, ".intake.json")],
  ]);
  const after = doc();
  expect(after.id).toBe(before.id);
  expect(after.files.map((f) => f.path)).toEqual([P1, P2, P3]);
  expect(after.history.map((h) => h.event)).toEqual([...before.history.map((h) => h.event), "re-resolved"]);
  expect(after.files_changed).toBeUndefined();

  // Nothing changed since: the next scan keeps it, byte for byte.
  const kept = raw();
  const again = await scan();
  expect(again.errors).toEqual([]);
  expect(again.data![0]!.written).toEqual([]);
  expect(again.data![0]!.kept).toEqual([release]);
  expect(raw()).toBe(kept);
});

test("a file removed also counts as changed (the names no longer match)", async () => {
  rmSync(join(release, P2));
  const r = await scan();
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.written.map((w) => w.root_path)).toEqual([release]);
  expect(doc().files.map((f) => f.path)).toEqual([P1]);
});

test("a rebuilt root can leave `new`: written carries its new status", async () => {
  writeRules("{ resolved: 0.80, review: 0.50 }"); // the defaults: the grown album resolves
  add(P3);
  const r = await scan();
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.written.map((w) => [w.root_path, w.status])).toEqual([[release, "resolved"]]);
  expect(doc().status).toBe("resolved");
});

test("a second disc dir arriving rebuilds a merged multi-disc root", async () => {
  const set = join(income, "Some Set");
  mkdirSync(join(set, "CD1"), { recursive: true });
  for (const n of [P1, P2]) add(n, POLLEN, join(set, "CD1"));
  expect((await scan()).errors).toEqual([]);
  expect(doc(set).discs).toEqual([{ dir: "CD1", disc: 1 }]);
  const id = doc(set).id;
  mkdirSync(join(set, "CD2"));
  for (const n of [P1, P2]) add(n, POLLEN, join(set, "CD2"));
  const r = await scan();
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.written.map((w) => [w.id, w.root_path])).toEqual([[id, set]]);
  expect(doc(set).discs).toEqual([{ dir: "CD1", disc: 1 }, { dir: "CD2", disc: 2 }]);
  expect(doc(set).files.map((f) => f.path)).toEqual([`CD1/${P1}`, `CD1/${P2}`, `CD2/${P1}`, `CD2/${P2}`]);
});

test("grown with an identification: kept, needs_review set, files_changed recorded", async () => {
  expect((await cmdIdentify([release], OPTS, OFFLINE)).errors).toEqual([]);
  const ident = doc().identification;
  expect(ident).not.toBeNull();
  add(P3);
  const r = await scan();
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.written).toEqual([]);
  expect(r.data![0]!.kept).toEqual([release]);
  const after = doc();
  expect(after.identification).toEqual(ident); // nothing decided is lost
  expect(after.files.map((f) => f.path)).toEqual([P1, P2]); // files[] as resolved
  expect(after.cluster.needs_review).toBe(true);
  expect(after.files_changed).toEqual({ at: expect.any(String), added: [P3], removed: [] });
  expect(after.history.at(-1)!.event).toBe("files_changed");

  // Unchanged since: no write.
  const flagged = raw();
  expect((await scan()).errors).toEqual([]);
  expect(raw()).toBe(flagged);

  // Changed again: the record follows the files.
  rmSync(join(release, P1));
  expect((await scan()).errors).toEqual([]);
  expect(doc().files_changed).toMatchObject({ added: [P3], removed: [P1] });
  expect(doc().history.filter((h) => h.event === "files_changed").length).toBe(2);

  // Back to the sidecar's files: the record goes, needs_review stays (sticky).
  add(P1);
  rmSync(join(release, P3));
  expect((await scan()).errors).toEqual([]);
  expect(doc().files_changed).toBeUndefined();
  expect(doc().cluster.needs_review).toBe(true);
});

test("grown with a user's proposal: kept with its proposal, flagged", async () => {
  expect((await cmdAssign([release], { ...OPTS, collection: "[Ambient]" }, OFFLINE)).errors).toEqual([]);
  const proposal = doc().proposal;
  expect(proposal!.assigned_by).toBe("user");
  add(P3);
  const r = await scan();
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.written).toEqual([]);
  expect(doc().proposal).toEqual(proposal);
  expect(doc().files_changed).toMatchObject({ added: [P3], removed: [] });
});

test("a grown root that would now split into virtual roots is kept and flagged, not rebuilt", async () => {
  // Two tracks of another album beside the first two: a rebuild would split
  // the dir into two virtual roots, so the id could not carry over.
  for (const n of ["01 - Omnimotion.flac", "02 - Dance of the Droids.flac"]) add(n, SYNC24);
  const before = raw();
  const r = await scan();
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.written).toEqual([]);
  expect(r.data![0]!.kept).toEqual([release]);
  expect(collectSidecars(income).map(([rel]) => rel)).toEqual(["Aes Dana [2012] Pollen/.intake.json"]);
  const after = doc();
  expect(after.files_changed).toMatchObject({ added: ["01 - Omnimotion.flac", "02 - Dance of the Droids.flac"], removed: [] });
  expect(JSON.parse(before).files).toEqual(after.files);
});

test("a grown root kept because it would split is not hashed, on this scan or the next", async () => {
  // The split is decided from tags alone, before any audio_hash is read: a
  // kept root is never re-read in full (doc 01), however often scan sees it.
  const others = ["01 - Omnimotion.flac", "02 - Dance of the Droids.flac"];
  for (const n of others) add(n, SYNC24);
  const hashed = spyOn(hashing, "audioHash");
  try {
    expect((await scan()).errors).toEqual([]);
    expect(doc().files_changed).toMatchObject({ added: others, removed: [] });
    const flagged = raw();
    const again = await scan();
    expect(again.errors).toEqual([]);
    expect(again.data![0]!.kept).toEqual([release]);
    expect(raw()).toBe(flagged);
    expect(hashed).not.toHaveBeenCalled();

    // A rebuild that stays one whole-dir root still hashes its files.
    for (const n of others) rmSync(join(release, n));
    add(P3);
    const rebuilt = await scan();
    expect(rebuilt.errors).toEqual([]);
    expect(rebuilt.data![0]!.written.map((w) => w.root_path)).toEqual([release]);
    expect(hashed).toHaveBeenCalledTimes(3);
  } finally {
    hashed.mockRestore();
  }
});

test("only status new: a grown resolved root is kept untouched", async () => {
  writeRules("{ resolved: 0.80, review: 0.50 }");
  const other = join(income, "Sync24 [2024] Omnimotion Remixed");
  mkdirSync(other);
  for (const n of ["01 - Omnimotion.flac", "02 - Dance of the Droids.flac"]) add(n, SYNC24, other);
  expect((await scan()).errors).toEqual([]);
  expect(doc(other).status).toBe("resolved");
  const before = raw(other);
  add("03 - Cargo.flac", SYNC24, other);
  const r = await scan();
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.written.map((w) => w.root_path)).not.toContain(other);
  expect(raw(other)).toBe(before);
});

test("resolve (without --force) never rebuilds or flags a grown new root", async () => {
  add(P3);
  const before = raw();
  const r = await cmdResolve([income], OPTS);
  expect(r.errors).toEqual([]);
  expect(r.data!.written).toEqual([]);
  expect(r.data!.kept).toEqual([release]);
  expect(raw()).toBe(before);
});

test("--dry-run lists the rebuild in written and writes nothing; a flag is not written either", async () => {
  add(P3);
  const before = raw();
  const r = await scan(true);
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.written.map((w) => [w.id, w.root_path])).toEqual([[doc().id, release]]);
  expect(raw()).toBe(before);

  expect((await cmdIdentify([release], OPTS, OFFLINE)).errors).toEqual([]);
  const identified = raw();
  const dry = await scan(true);
  expect(dry.errors).toEqual([]);
  expect(dry.data![0]!.kept).toEqual([release]);
  expect(raw()).toBe(identified);
});

test("a flag whose lock is busy is E_LOCKED for that root; the next scan records it", async () => {
  expect((await cmdIdentify([release], OPTS, OFFLINE)).errors).toEqual([]);
  add(P3);
  const before = raw();
  const ready = join(dir, "holder-ready");
  const locks = join(process.env.INTAKE_CACHE_DIR!, "locks");
  const holder = Bun.spawn([process.execPath, "run", HOLDER, "hold", locks, doc().id, "propose", ready], {
    env: { ...process.env }, stdin: "ignore", stdout: "pipe", stderr: "pipe",
  });
  const prevWait = lockDefaults.waitMs;
  lockDefaults.waitMs = 300;
  try {
    const end = Date.now() + 15_000;
    while (!existsSync(ready)) {
      if (Date.now() > end) throw new Error("holder did not start");
      await Bun.sleep(10);
    }
    const r = await scan();
    expect(r.errors.map((e) => [e.code, e.path])).toEqual([["E_LOCKED", release]]);
    expect(r.exitCode).toBe(1);
    expect(r.data![0]!.kept).toEqual([release]);
    expect(raw()).toBe(before);
  } finally {
    lockDefaults.waitMs = prevWait;
    holder.kill();
    await holder.exited;
  }
  expect((await scan()).errors).toEqual([]);
  expect(doc().files_changed).toMatchObject({ added: [P3] });
});
