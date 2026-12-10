// The per-album lock in the commands (tag plan step 0): every command that
// writes a sidecar takes the root's lock, re-reads the sidecar under it and
// releases after the root's last write. A root whose lock stays busy gets
// E_LOCKED (path: the root dir, message: the holder's command) and the batch
// goes on. status and every --dry-run take no lock. A second process plays
// the other writer (test/fakes/lock-holder.ts).

import { afterAll, afterEach, beforeAll, expect, test } from "bun:test";
import { cpSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { hostname } from "node:os";
import { join } from "node:path";
import { cmdIncome, cmdResolve, cmdScan, cmdStatus, cmdVersion } from "../src/commands.ts";
import { cmdAssign, cmdCollections, cmdIdentify } from "../src/commands-p2.ts";
import { cmdApprove, cmdExecute, cmdGc, cmdPropose, cmdReject } from "../src/commands-p3.ts";
import { lockDefaults, lockNameForDir, readLockHolder } from "../src/lock.ts";
import type { Providers } from "../src/providers.ts";
import { readSidecar } from "../src/sidecar.ts";
import type { JsonError, Sidecar } from "../src/types.ts";
import { makeTierRoots, setupCorpus, type Corpus } from "./helpers.ts";

const CLI = join(import.meta.dir, "..", "src", "cli.ts");
const HOLDER = join(import.meta.dir, "fakes", "lock-holder.ts");
const FAKE_SHIM = join(import.meta.dir, "fakes", "fake-shim.ts");
const OPTS = {
  json: true, dryRun: false, force: false, filters: {}, all: false,
  allResolved: false, batch: null, reason: null, approved: false, resume: false,
  age: null, relocateDj: false, collection: null, by: null,
};
const DRY = { ...OPTS, dryRun: true };
const OFFLINE: { providers: Providers } = { providers: { discogs: null, similar: null, shim: null } };

let corpus: Corpus;
let library: string;
let journalPath: string;
let n = 0;
const children: Bun.Subprocess[] = [];

const LOCKS = () => join(process.env.INTAKE_CACHE_DIR!, "locks");
const dirOf = (...seg: string[]) => join(corpus.income, ...seg);
const POLLEN = () => dirOf("downloads", "Aes Dana [2012] Pollen (Ultimae Records; inre042)");
const MOVEMENTS = () => dirOf("slsk", "Solar Fields", "Solar Fields - Movements (2009)");
const REFLECTIVE = () => dirOf("slsk", "Solar Fields", "Solar Fields [2001] Reflective Frequencies");
const LEAVING = () => dirOf("slsk", "Solar Fields", "Solar Fields [2005] Leaving Home");
const OTT = () => dirOf("todo", "Ott - Blumenkraft (2003)");
const BLUETECH = () => dirOf("todo", "Bluetech [2011] Cosmic Dubwise");
const KOAN = () => dirOf("todo", "Koan-Condemned-(MKL033)-WEB-2016-KOAN");
const NEWDIR = () => dirOf("todo", "Example Lock Artist - Example Lock Album (2020)");

const sidecarPath = (dir: string) => join(dir, ".intake.json");
const doc = (dir: string): Sidecar => readSidecar(sidecarPath(dir))!;
const raw = (dir: string) => readFileSync(sidecarPath(dir), "utf8");
const lockFiles = () => (existsSync(LOCKS()) ? readdirSync(LOCKS()).sort() : []);
const lockedErrors = (errors: JsonError[]) => errors.filter((e) => e.code === "E_LOCKED");

async function until(cond: () => boolean, ms = 15_000): Promise<void> {
  const end = Date.now() + ms;
  while (!cond()) {
    if (Date.now() > end) throw new Error("timed out waiting");
    await Bun.sleep(10);
  }
}

function spawn(argv: string[], env: Record<string, string | undefined> = {}): Bun.Subprocess<"ignore", "pipe", "pipe"> {
  const merged: Record<string, string> = {};
  for (const [k, v] of Object.entries({ ...process.env, INTAKE_RULES_DIR: corpus.rules, ...env })) {
    if (v !== undefined) merged[k] = v;
  }
  const proc = Bun.spawn(argv, { env: merged, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
  children.push(proc);
  return proc;
}

/** Another process holding `name` as `command` until killed. */
async function holdInChild(name: string, command: string): Promise<Bun.Subprocess> {
  const ready = join(corpus.dir, `ready-${++n}`);
  const proc = spawn([process.execPath, "run", HOLDER, "hold", LOCKS(), name, command, ready]);
  await until(() => existsSync(ready));
  return proc;
}

/** The E_LOCKED error a root gets while `pid` holds its lock as `command`. */
function lockedFor(dir: string, command: string, pid: number): JsonError {
  return {
    code: "E_LOCKED",
    msg: `root is busy: locked by "${command}" (pid ${pid} on ${hostname()}); try again later`,
    path: dir,
  };
}

beforeAll(async () => {
  corpus = setupCorpus();
  delete process.env.DISCOGS_TOKEN;
  delete process.env.LASTFM_API_KEY;
  library = join(corpus.dir, "library");
  journalPath = join(corpus.dir, "journal", "intake-journal.ndjson");
  writeFileSync(
    join(corpus.rules, "structure.yaml"),
    [
      "tiers:",
      `  music.uhq: { root: ${library}/music.uhq, gate: hires, growth: active }`,
      `  music.hq: { root: ${library}/music.hq, gate: lossless-first, growth: primary }`,
      "journal:",
      `  path: ${journalPath}`,
      "",
    ].join("\n"),
  );
  makeTierRoots(corpus.rules);
  expect((await cmdScan([], { ...OPTS, all: true })).errors).toEqual([]);
  // POLLEN placed (gc), MOVEMENTS approved (execute).
  for (const dir of [POLLEN(), MOVEMENTS()]) {
    expect((await cmdPropose([dir], OPTS, OFFLINE)).errors).toEqual([]);
    expect(cmdApprove([dir], OPTS).errors).toEqual([]);
  }
  expect((await cmdExecute([POLLEN()], OPTS)).errors).toEqual([]);
  expect(doc(POLLEN()).status).toBe("placed");
  expect(doc(MOVEMENTS()).status).toBe("approved");
  lockDefaults.waitMs = 400;
});

afterEach(async () => {
  // Killed holders leave their lock files (stale); remove those test leftovers.
  const killed = children.splice(0);
  for (const c of killed) c.kill("SIGKILL");
  await Promise.all(killed.map((c) => c.exited));
  const pids = new Set(killed.map((c) => c.pid));
  for (const f of lockFiles().filter((x) => x.endsWith(".lock"))) {
    const holder = readLockHolder(f.slice(0, -".lock".length));
    if (holder && pids.has(holder.pid)) rmSync(join(LOCKS(), f));
  }
  lockDefaults.waitMs = 400;
});

afterAll(() => {
  lockDefaults.waitMs = 5000;
  rmSync(corpus.dir, { recursive: true, force: true });
});

test("two writers on one album: the second waits, then E_LOCKED naming the holder; nothing changes", async () => {
  const id = doc(MOVEMENTS()).id;
  const holder = await holdInChild(id, "propose");
  const before = raw(MOVEMENTS());
  const t0 = Date.now();
  const result = await cmdExecute([MOVEMENTS()], OPTS);
  expect(Date.now() - t0).toBeGreaterThanOrEqual(380);
  expect(result.exitCode).toBe(2);
  expect(result.data).toBeNull();
  expect(result.errors).toEqual([lockedFor(MOVEMENTS(), "propose", holder.pid)]);
  expect(raw(MOVEMENTS())).toBe(before);
  expect(existsSync(doc(MOVEMENTS()).proposal!.target_path!)).toBe(false);

  // resolve --force on the same root: refused the same way, sidecar untouched.
  const resolved = await cmdResolve([MOVEMENTS()], { ...OPTS, force: true });
  expect(resolved.errors).toEqual([lockedFor(MOVEMENTS(), "propose", holder.pid)]);
  expect(raw(MOVEMENTS())).toBe(before);

  // gc on a placed root whose lock is busy.
  const pollenHolder = await holdInChild(doc(POLLEN()).id, "execute");
  const gc = await cmdGc([POLLEN()], OPTS);
  expect(gc.errors).toEqual([lockedFor(POLLEN(), "execute", pollenHolder.pid)]);
  expect(doc(POLLEN()).status).toBe("placed");
});

test("the CLI reports E_LOCKED in its envelope after the default 5 s wait, exit 2", async () => {
  const holder = await holdInChild(doc(MOVEMENTS()).id, "propose");
  const t0 = Date.now();
  const cli = spawn([process.execPath, "run", CLI, "reject", MOVEMENTS(), "--json"]);
  const code = await cli.exited;
  expect(Date.now() - t0).toBeGreaterThanOrEqual(4900);
  const env = JSON.parse(await new Response(cli.stdout).text());
  expect(code).toBe(2);
  expect(env).toEqual({ ok: false, data: null, errors: [lockedFor(MOVEMENTS(), "propose", holder.pid)] });
  expect(doc(MOVEMENTS()).status).toBe("approved");
}, 20_000);

test("a batch skips the locked root and does the others", async () => {
  const holder = await holdInChild(doc(OTT()).id, "assign");
  const result = await cmdIdentify([LEAVING(), OTT(), BLUETECH()], OPTS, OFFLINE);
  expect(result.exitCode).toBe(1);
  expect(result.errors).toEqual([lockedFor(OTT(), "assign", holder.pid)]);
  expect(result.data!.map((r) => r.root_path)).toEqual([LEAVING(), BLUETECH()]);
  expect(doc(LEAVING()).identification).not.toBeNull();
  expect(doc(BLUETECH()).identification).not.toBeNull();
  expect(doc(OTT()).identification).toBeNull();
});

test("status, version, income, collections and every --dry-run take no lock", async () => {
  await holdInChild(doc(POLLEN()).id, "execute");
  await holdInChild(doc(MOVEMENTS()).id, "propose");
  await holdInChild(lockNameForDir(OTT()), "scan");
  const locksBefore = lockFiles();
  lockDefaults.waitMs = 5000; // a lock attempt would show as a 5 s stall and E_LOCKED
  const t0 = Date.now();
  const results = [
    cmdStatus([], OPTS),
    cmdVersion(["status"], []),
    cmdIncome(),
    cmdCollections(),
    await cmdScan([], { ...DRY, all: true }),
    await cmdScan([], { ...DRY, all: true, force: true }),
    await cmdResolve([POLLEN()], { ...DRY, force: true }),
    await cmdResolve([MOVEMENTS()], { ...DRY, force: true }),
    await cmdIdentify([MOVEMENTS(), OTT()], { ...DRY, force: true }, OFFLINE),
    await cmdAssign([MOVEMENTS()], { ...DRY, force: true }, OFFLINE),
    await cmdAssign([MOVEMENTS()], { ...DRY, collection: "[Ambient]", by: "user" }, OFFLINE),
    await cmdPropose([MOVEMENTS(), OTT()], DRY, OFFLINE),
    cmdApprove([MOVEMENTS()], DRY),
    cmdReject([MOVEMENTS(), POLLEN()], DRY),
    await cmdExecute([MOVEMENTS()], DRY),
    await cmdExecute([], { ...DRY, approved: true }),
    await cmdGc([POLLEN()], DRY),
    await cmdGc([], { ...DRY, all: true }),
  ];
  expect(Date.now() - t0).toBeLessThan(4000);
  for (const r of results) expect(lockedErrors(r.errors)).toEqual([]);
  expect(lockFiles()).toEqual(locksBefore);
  expect(doc(MOVEMENTS()).status).toBe("approved");
  expect(doc(POLLEN()).status).toBe("placed");
});

test("lost update: a command that read the sidecar before another process wrote it keeps that write", async () => {
  // The other process holds the lock, then writes a history event 800 ms
  // later. reject has read the sidecar (rootsFromRefs) before that write; it
  // waits for the lock, re-reads, and its own write keeps the event.
  lockDefaults.waitMs = 5000;
  const ready = join(corpus.dir, `ready-${++n}`);
  const other = spawn([process.execPath, "run", HOLDER, "update", LOCKS(), doc(REFLECTIVE()).id, sidecarPath(REFLECTIVE()), ready, "800"]);
  await until(() => existsSync(ready));
  const result = cmdReject([REFLECTIVE()], { ...OPTS, reason: "lock test" });
  expect(await other.exited).toBe(0);
  expect(result.errors).toEqual([]);
  const after = doc(REFLECTIVE());
  expect(after.status).toBe("rejected");
  expect(after.history.map((h) => h.event).slice(-2)).toEqual(["concurrent_write", "rejected"]);
});

test("lost update between two CLI runs: propose (slow lookup) and reject; both updates survive or reject gets E_LOCKED", async () => {
  const id = doc(KOAN()).id;
  const propose = spawn([process.execPath, "run", CLI, "propose", KOAN(), "--json"], {
    INTAKE_BEETS_SHIM: `bun ${FAKE_SHIM}`, FAKE_SHIM_SLEEP_MS: "1500", FAKE_SHIM_MODE: undefined,
  });
  // propose has read the sidecar and holds the lock while the shim runs.
  await until(() => readLockHolder(id)?.command === "propose");
  const reject = spawn([process.execPath, "run", CLI, "reject", KOAN(), "--reason", "late", "--json"]);
  const [pCode, rCode] = await Promise.all([propose.exited, reject.exited]);
  const pEnv = JSON.parse(await new Response(propose.stdout).text());
  const rEnv = JSON.parse(await new Response(reject.stdout).text());
  expect(pEnv.errors).toEqual([]);
  expect(pCode).toBe(0);
  const events = doc(KOAN()).history.map((h) => h.event);
  if (rCode === 0) {
    expect(doc(KOAN()).status).toBe("rejected");
    expect(events.slice(-4)).toEqual(["identified", "assigned", "proposed", "rejected"]);
  } else {
    expect(rEnv.errors.map((e: JsonError) => e.code)).toEqual(["E_LOCKED"]);
    expect(doc(KOAN()).status).toBe("proposed");
  }
}, 20_000);

test("two scans of a new root: the one that waited keeps the other's sidecar instead of writing its own", async () => {
  mkdirSync(NEWDIR(), { recursive: true });
  for (const f of readdirSync(OTT()).filter((x) => x.endsWith(".flac"))) cpSync(join(OTT(), f), join(NEWDIR(), f));
  // The other scan's sidecar: any valid one, marked by its history.
  const theirs = {
    ...doc(OTT()), id: "itk_0000beef",
    history: [{ ts: "2026-01-01T00:00:00+00:00", event: "other_scan", by: "lock-holder" }],
  };
  const theirsFile = join(corpus.dir, "theirs.json");
  writeFileSync(theirsFile, JSON.stringify(theirs, null, 2) + "\n");

  // While another scan holds the new root's lock: E_LOCKED, nothing written.
  const holder = await holdInChild(lockNameForDir(NEWDIR()), "scan");
  const busy = await cmdResolve([NEWDIR()], OPTS);
  expect(busy.errors).toEqual([lockedFor(NEWDIR(), "scan", holder.pid)]);
  expect(existsSync(sidecarPath(NEWDIR()))).toBe(false);
  holder.kill("SIGKILL");
  await holder.exited;

  // The other scan writes its sidecar while this one waits for the lock.
  lockDefaults.waitMs = 5000;
  const ready = join(corpus.dir, `ready-${++n}`);
  const other = spawn([process.execPath, "run", HOLDER, "create", LOCKS(), NEWDIR(), ready, "800", theirsFile]);
  await until(() => existsSync(ready));
  const result = await cmdResolve([NEWDIR()], OPTS);
  expect(await other.exited).toBe(0);
  expect(result.errors).toEqual([]);
  expect(result.data!.written).toEqual([]);
  expect(result.data!.kept).toEqual([NEWDIR()]);
  expect(raw(NEWDIR())).toBe(readFileSync(theirsFile, "utf8"));
});

test("a SIGKILLed holder's lock is stale: the next command takes it over", async () => {
  const holder = await holdInChild(doc(BLUETECH()).id, "propose");
  holder.kill("SIGKILL");
  await holder.exited;
  expect(readLockHolder(doc(BLUETECH()).id)?.pid).toBe(holder.pid);
  const result = cmdReject([BLUETECH()], { ...OPTS, reason: "stale lock" });
  expect(result.errors).toEqual([]);
  expect(doc(BLUETECH()).status).toBe("rejected");
  expect(readLockHolder(doc(BLUETECH()).id)).toBeNull();
});

test("commands leave no lock behind", () => {
  expect(lockFiles().filter((f) => f.endsWith(".lock"))).toEqual([]);
});
