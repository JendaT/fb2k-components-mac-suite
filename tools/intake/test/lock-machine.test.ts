// Lock staleness by machine (src/lock.ts): a lock file records the machine's
// hardware UUID (IOPlatformUUID). When the lock and this process both have
// one, "this host" means the same machine id, whatever the hostname (a Mac's
// hostname changes: DHCP, a Bonjour conflict rename to "-2"). When either is
// null, the hostname decides. Break tokens follow the same rule. This
// process's machine id comes from lockHooks.machineId, never from ioreg.

import { afterAll, afterEach, beforeAll, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { hostname, tmpdir } from "node:os";
import { join } from "node:path";
import {
  acquireLock, LockBusyError, lockHooks, lockPath, parseIoregUuid, readLockHolder, type LockHolder,
} from "../src/lock.ts";
import { sha1Hex } from "../src/util.ts";

const ID = "itk_0a1b2c3d";
const MINE = "11111111-2222-3333-4444-555555555555";
const OTHER = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE";
let base: string;
let dir: string;
let n = 0;

beforeAll(() => {
  base = mkdtempSync(join(tmpdir(), "intake-lockm-"));
});

afterEach(() => {
  delete lockHooks.machineId;
});

afterAll(() => {
  rmSync(base, { recursive: true, force: true });
});

function freshDir(): string {
  dir = join(base, `locks-${++n}`);
  mkdirSync(dir, { recursive: true });
  return dir;
}

async function deadPid(): Promise<number> {
  const p = Bun.spawn(["/usr/bin/true"]);
  await p.exited;
  return p.pid;
}

/** Write a lock (or break token) file by hand; returns its exact content. */
function writeHolder(path: string, h: Partial<LockHolder>): string {
  const holder = {
    host: hostname(), pid: 1, start: null, command: "propose", ts: new Date().toISOString(), nonce: `n${++n}`, ...h,
  };
  const raw = JSON.stringify(holder) + "\n";
  writeFileSync(path, raw);
  return raw;
}

/** Whether this process takes the lock at once (stale) or finds it held. */
function takes(): boolean {
  try {
    acquireLock(ID, { command: "approve", dir, waitMs: 150 }).release();
    return true;
  } catch (e) {
    if (e instanceof LockBusyError) return false;
    throw e;
  }
}

test("the lock records this process's machine id next to the hostname", () => {
  freshDir();
  lockHooks.machineId = () => MINE;
  const lock = acquireLock(ID, { command: "propose", dir });
  const h = readLockHolder(ID, dir)!;
  expect(h.machine).toBe(MINE);
  expect(h.host).toBe(hostname());
  lock.release();
  lockHooks.machineId = () => null;
  const none = acquireLock(ID, { command: "propose", dir });
  expect(readLockHolder(ID, dir)!.machine).toBeNull();
  none.release();
});

test("same machine id, another hostname, dead pid: stale, taken over", async () => {
  freshDir();
  lockHooks.machineId = () => MINE;
  writeHolder(lockPath(ID, dir), { host: "MacBook-Pro.local", machine: MINE, pid: await deadPid() });
  expect(takes()).toBe(true);
});

test("another machine id, same hostname, dead pid: never taken over", async () => {
  freshDir();
  lockHooks.machineId = () => MINE;
  writeHolder(lockPath(ID, dir), { machine: OTHER, pid: await deadPid(), command: "execute" });
  let err: unknown;
  try {
    acquireLock(ID, { command: "approve", dir, waitMs: 200 }); // several polls
  } catch (e) {
    err = e;
  }
  expect(err).toBeInstanceOf(LockBusyError);
  expect((err as Error).message).toContain(`"execute" (pid`);
  expect(readLockHolder(ID, dir)?.machine).toBe(OTHER);
});

test("a machine id missing on either side: the hostname decides", async () => {
  const cases: [string, string | null, Partial<LockHolder>, boolean][] = [
    ["lock without an id, same hostname", MINE, { machine: null }, true],
    ["lock without an id, other hostname", MINE, { machine: null, host: "other-host.example" }, false],
    ["lock from before the field, same hostname", MINE, {}, true],
    ["lock from before the field, other hostname", MINE, { host: "other-host.example" }, false],
    ["this process without an id, same hostname", null, { machine: OTHER }, true],
    ["this process without an id, other hostname", null, { machine: MINE, host: "other-host.example" }, false],
    ["neither has an id, same hostname", null, { machine: null }, true],
  ];
  for (const [label, mine, lock, taken] of cases) {
    freshDir();
    lockHooks.machineId = () => mine;
    writeHolder(lockPath(ID, dir), { ...lock, pid: await deadPid() });
    expect([label, takes()]).toEqual([label, taken]);
  }
});

test("break tokens follow the same rule", async () => {
  lockHooks.machineId = () => MINE;
  // A stale lock whose break token was left by a breaker that died. The
  // token was written on this machine under its old hostname: stale too,
  // broken one level further, and the lock is taken over.
  freshDir();
  const raw = writeHolder(lockPath(ID, dir), { host: "MacBook-Pro.local", machine: MINE, pid: await deadPid() });
  const token = `${lockPath(ID, dir)}.break-${sha1Hex(raw).slice(0, 16)}`;
  writeHolder(token, { host: "MacBook-Pro.local", machine: MINE, pid: await deadPid() });
  expect(takes()).toBe(true);

  // The same token from another machine with this hostname is never broken.
  freshDir();
  const raw2 = writeHolder(lockPath(ID, dir), { machine: MINE, pid: await deadPid() });
  writeHolder(`${lockPath(ID, dir)}.break-${sha1Hex(raw2).slice(0, 16)}`, { machine: OTHER, pid: await deadPid() });
  expect(takes()).toBe(false);
  expect(readLockHolder(ID, dir)?.machine).toBe(MINE);
});

test("ioreg output: the IOPlatformUUID line, nothing else", () => {
  const out = [
    '+-o J314sAP  <class IOPlatformExpertDevice, id 0x100000202, registered, matched, active, busy 0 (0 ms), retain 39>',
    '  {',
    '    "IOPlatformSerialNumber" = "SYNTHETIC0"',
    `    "IOPlatformUUID" = "${MINE.toLowerCase()}"`,
    '    "model" = <"MacBookPro18,3">',
    '  }',
  ].join("\n");
  expect(parseIoregUuid(out)).toBe(MINE);
  expect(parseIoregUuid("")).toBeNull();
  expect(parseIoregUuid('"IOPlatformUUID" = "not-a-uuid"')).toBeNull();
  expect(parseIoregUuid('"IOPlatformSerialNumber" = "11111111-2222-3333-4444-555555555555"')).toBeNull();
});
