// The per-album lock primitive (src/lock.ts): one lock file per name under a
// local lock dir, holder facts for stale detection, race-safe takeover of a
// stale lock, a bounded wait, release on every exit path.

import { afterAll, afterEach, beforeAll, expect, test } from "bun:test";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { hostname, tmpdir } from "node:os";
import { join } from "node:path";
import {
  acquireLock, isLockName, LockBusyError, lockDefaults, lockNameForDir, lockPath, processStartTime, readLockHolder,
  withLock, type LockHolder,
} from "../src/lock.ts";

const HOLDER = join(import.meta.dir, "fakes", "lock-holder.ts");
const ID = "itk_0a1b2c3d";
let base: string;
let dir: string; // lock dir, fresh per test
let n = 0;
const children: Bun.Subprocess[] = [];

beforeAll(() => {
  base = mkdtempSync(join(tmpdir(), "intake-lock-"));
});

afterEach(() => {
  for (const c of children.splice(0)) c.kill("SIGKILL");
});

afterAll(() => {
  rmSync(base, { recursive: true, force: true });
});

function freshDir(): string {
  dir = join(base, `locks-${++n}`);
  mkdirSync(dir, { recursive: true });
  return dir;
}

function spawnHolder(args: string[]): Bun.Subprocess {
  const proc = Bun.spawn([process.execPath, "run", HOLDER, ...args], {
    env: { ...process.env }, stdout: "pipe", stderr: "pipe",
  });
  children.push(proc);
  return proc;
}

async function until(cond: () => boolean, ms = 10_000): Promise<void> {
  const end = Date.now() + ms;
  while (!cond()) {
    if (Date.now() > end) throw new Error("timed out waiting");
    await Bun.sleep(10);
  }
}

/** A holder process that has taken `name` and keeps it until killed. */
async function holdInChild(name: string, command: string): Promise<Bun.Subprocess> {
  const ready = join(base, `ready-${++n}`);
  const proc = spawnHolder(["hold", dir, name, command, ready]);
  await until(() => existsSync(ready));
  return proc;
}

/** A pid that existed and is gone now. */
async function deadPid(): Promise<number> {
  const p = Bun.spawn(["/usr/bin/true"]);
  await p.exited;
  return p.pid;
}

function writeLock(name: string, h: Partial<LockHolder>): void {
  const holder: LockHolder = {
    host: hostname(), pid: 1, start: null, command: "propose", ts: new Date().toISOString(), nonce: "feedfacefeedface", ...h,
  };
  writeFileSync(lockPath(name, dir), JSON.stringify(holder) + "\n");
}

test("names: sidecar ids, dir names and internal names only, never a path", () => {
  expect(isLockName(ID)).toBe(true);
  expect(isLockName("discogs-limiter")).toBe(true);
  expect(isLockName("genre-map")).toBe(true);
  expect(isLockName(lockNameForDir(base))).toBe(true);
  for (const bad of ["", "../itk_0a1b2c3d", "itk_0A1B2C3D", "itk_0a1b2c3d/x", "/tmp/x", "locks", "root_xyz"]) {
    expect(isLockName(bad)).toBe(false);
    expect(() => acquireLock(bad, { command: "test", dir: freshDir() })).toThrow(/invalid lock name/);
  }
});

test("a dir's lock name is its NFC real path's", () => {
  const nfd = join(base, "Café");
  mkdirSync(nfd, { recursive: true });
  expect(lockNameForDir(nfd)).toBe(lockNameForDir(join(base, "Café")));
  expect(lockNameForDir(join(base, "Café", "..", "Café"))).toBe(lockNameForDir(nfd));
});

test("the lock file records host, pid, start time and command; release removes it", () => {
  freshDir();
  const lock = acquireLock(ID, { command: "propose", dir });
  const h = readLockHolder(ID, dir)!;
  expect(h.host).toBe(hostname());
  expect(h.pid).toBe(process.pid);
  expect(h.start).toBe(processStartTime(process.pid));
  expect(h.start).toMatch(/\d{4}$/);
  expect(h.command).toBe("propose");
  lock.release();
  expect(existsSync(lockPath(ID, dir))).toBe(false);
  // Nothing else is left in the lock dir (temp files, break tokens).
  expect(readdirSync(dir)).toEqual([]);
});

test("a second process waits, then fails naming the holder's command, pid and host", async () => {
  freshDir();
  const holder = await holdInChild(ID, "propose");
  const t0 = Date.now();
  let err: unknown;
  try {
    acquireLock(ID, { command: "approve", dir, waitMs: 400 });
  } catch (e) {
    err = e;
  }
  expect(Date.now() - t0).toBeGreaterThanOrEqual(380);
  expect(err).toBeInstanceOf(LockBusyError);
  const busy = err as LockBusyError;
  expect(busy.holder?.pid).toBe(holder.pid);
  expect(busy.message).toBe(`${ID} is locked by "propose" (pid ${holder.pid} on ${hostname()})`);
});

test("the second writer gets the lock once the holder releases within the wait", async () => {
  freshDir();
  const ready = join(base, `ready-${++n}`);
  spawnHolder(["hold", dir, ID, "propose", ready, "300"]);
  await until(() => existsSync(ready));
  const lock = acquireLock(ID, { command: "approve", dir, waitMs: 5000 });
  expect(readLockHolder(ID, dir)?.command).toBe("approve");
  lock.release();
});

test("the default wait is 5 s", () => {
  expect(lockDefaults.waitMs).toBe(5000);
});

test("a lock whose pid is gone is stale and taken over", async () => {
  freshDir();
  writeLock(ID, { pid: await deadPid(), start: "Mon Jan  1 00:00:00 2001" });
  const lock = acquireLock(ID, { command: "approve", dir, waitMs: 0 });
  expect(readLockHolder(ID, dir)?.pid).toBe(process.pid);
  lock.release();
});

test("a lock whose pid now has another start time (pid reused) is stale and taken over", async () => {
  freshDir();
  const other = spawnHolder(["hold", dir, "itk_99999999", "other", join(base, `ready-${++n}`)]);
  await until(() => processStartTime(other.pid) !== null);
  writeLock(ID, { pid: other.pid, start: "Mon Jan  1 00:00:00 2001" });
  const lock = acquireLock(ID, { command: "approve", dir, waitMs: 0 });
  expect(readLockHolder(ID, dir)?.pid).toBe(process.pid);
  lock.release();
});

test("control: the same live pid with its own start time is held", async () => {
  freshDir();
  const other = spawnHolder(["hold", dir, "itk_99999999", "other", join(base, `ready-${++n}`)]);
  await until(() => processStartTime(other.pid) !== null);
  writeLock(ID, { pid: other.pid, start: processStartTime(other.pid) });
  expect(() => acquireLock(ID, { command: "approve", dir, waitMs: 100 })).toThrow(LockBusyError);
  expect(readLockHolder(ID, dir)?.pid).toBe(other.pid);
});

test("another host's lock is never taken over, even with a dead pid", async () => {
  freshDir();
  writeLock(ID, { host: "other-host.example", pid: await deadPid(), command: "execute" });
  let err: unknown;
  try {
    acquireLock(ID, { command: "approve", dir, waitMs: 150 });
  } catch (e) {
    err = e;
  }
  expect(err).toBeInstanceOf(LockBusyError);
  expect((err as Error).message).toContain('"execute" (pid');
  expect((err as Error).message).toContain("on other-host.example)");
  expect(readLockHolder(ID, dir)?.host).toBe("other-host.example");
});

test("an empty or half-written lock file is held, not stale", () => {
  freshDir();
  for (const content of ["", '{"host":"', JSON.stringify({ host: hostname(), pid: 1 }) /* no newline */]) {
    writeFileSync(lockPath(ID, dir), content);
    let err: unknown;
    try {
      acquireLock(ID, { command: "approve", dir, waitMs: 100 });
    } catch (e) {
      err = e;
    }
    expect(err).toBeInstanceOf(LockBusyError);
    expect((err as LockBusyError).holder).toBeNull();
    expect(readFileSync(lockPath(ID, dir), "utf8")).toBe(content);
  }
});

test("concurrent takers of one stale lock: exactly one holds it, and its lock is never deleted", async () => {
  for (let round = 0; round < 3; round++) {
    freshDir();
    writeLock(ID, { pid: await deadPid() });
    const go = join(base, `go-${++n}`);
    const result = join(base, `result-${n}`);
    writeFileSync(result, "");
    const racers = Array.from({ length: 6 }, () => spawnHolder(["race", dir, ID, go, "1000", result]));
    await Bun.sleep(300); // all started and polling for the go file
    writeFileSync(go, "");
    await Promise.all(racers.map((r) => r.exited));
    const lines = readFileSync(result, "utf8").trim().split("\n").sort();
    const won = lines.filter((l) => l.startsWith("won "));
    expect(won.length).toBe(1);
    expect(lines.filter((l) => l.startsWith("busy ")).length).toBe(5);
    expect(lines.filter((l) => l.startsWith("lost ")).length).toBe(0);
    expect(lines).toContain(`intact ${won[0]!.slice(4)}`);
    expect(existsSync(lockPath(ID, dir))).toBe(false); // released by the winner
  }
});

test("a lock taken again by its holder is nested and released by the matching release", () => {
  freshDir();
  const outer = acquireLock(ID, { command: "propose", dir });
  const inner = acquireLock(ID, { command: "identify", dir, waitMs: 0 });
  expect(outer.reentrant).toBe(false);
  expect(inner.reentrant).toBe(true);
  inner.release();
  expect(readLockHolder(ID, dir)?.command).toBe("propose");
  outer.release();
  expect(existsSync(lockPath(ID, dir))).toBe(false);
});

test("withLock releases when the work throws", () => {
  freshDir();
  expect(() => withLock(ID, { command: "propose", dir }, () => {
    throw new Error("boom");
  })).toThrow("boom");
  expect(existsSync(lockPath(ID, dir))).toBe(false);
});

test("a SIGKILLed holder leaves a stale lock that the next writer takes over", async () => {
  freshDir();
  const holder = await holdInChild(ID, "execute");
  holder.kill("SIGKILL");
  await holder.exited;
  expect(readLockHolder(ID, dir)?.pid).toBe(holder.pid);
  const lock = acquireLock(ID, { command: "execute", dir, waitMs: 0 });
  expect(readLockHolder(ID, dir)?.pid).toBe(process.pid);
  lock.release();
});

test("a holder that ends normally without release() leaves no lock behind", async () => {
  freshDir();
  const code = "import { acquireLock } from " + JSON.stringify(join(import.meta.dir, "..", "src", "lock.ts")) +
    `; acquireLock(${JSON.stringify(ID)}, { command: "scan", dir: ${JSON.stringify(dir)} }); process.exit(0);`;
  const proc = Bun.spawn([process.execPath, "-e", code], { env: { ...process.env }, stderr: "pipe" });
  expect(await proc.exited).toBe(0);
  expect(existsSync(lockPath(ID, dir))).toBe(false);
});
