// Two scans at once never unpack one archive into the same partial dir: the
// check, the extraction and the rename run under a lock. While another scan
// holds it, the archive is deferred to the next scan and its partial dir is
// left alone.

import { afterEach, beforeEach, expect, test } from "bun:test";
import { existsSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { cmdScan } from "../src/commands.ts";
import { lockDefaults, lockHooks, lockPath } from "../src/lock.ts";
import { unpackLockName } from "../src/archive.ts";
import { OPTS, setupBench, type Bench } from "./place-helpers.ts";
import { buildZip } from "./zipbuild.ts";

let b: Bench;
let zip: string;
const waitMs = lockDefaults.waitMs;
beforeEach(() => {
  b = setupBench();
  zip = join(b.income, "Album A.zip");
  writeFileSync(zip, buildZip([{ name: "notes.txt", data: new Uint8Array(100) }]));
  lockDefaults.waitMs = 50;
});
afterEach(() => {
  lockDefaults.waitMs = waitMs;
  delete lockHooks.machineId;
  rmSync(b.dir, { recursive: true, force: true });
});

test("an archive another scan is unpacking is deferred, its partial dir untouched; then unpacked", async () => {
  // A lock of another machine is always live.
  const lock = lockPath(unpackLockName(zip));
  mkdirSync(dirname(lock), { recursive: true });
  writeFileSync(lock, JSON.stringify({
    host: "other-machine", machine: "00000000-0000-0000-0000-000000000000", pid: 1, start: null, command: "scan",
    ts: "2026-01-01T00:00:00Z", nonce: "n",
  }) + "\n");
  lockHooks.machineId = () => "11111111-1111-1111-1111-111111111111";
  const partial = join(b.income, "Album A.unpacked.partial");
  mkdirSync(partial);
  writeFileSync(join(partial, "half.txt"), "half");
  try {
    const r = await cmdScan([], { ...OPTS, all: true });
    expect(r.errors).toEqual([]);
    expect(r.data![0]!.archives).toEqual([]);
    expect(r.data![0]!.deferred).toEqual([zip]);
    expect(existsSync(join(partial, "half.txt"))).toBe(true);
    // A dry run takes no lock.
    expect((await cmdScan([], { ...OPTS, all: true, dryRun: true })).data![0]!.archives.map((a) => a.action)).toEqual(["unpacked"]);
  } finally {
    rmSync(lock);
  }
  const next = await cmdScan([], { ...OPTS, all: true });
  expect(next.errors).toEqual([]);
  expect(next.data![0]!.deferred).toEqual([]);
  expect(existsSync(join(b.income, "Album A.unpacked", "notes.txt"))).toBe(true);
  expect(existsSync(partial)).toBe(false);
  expect(existsSync(lock)).toBe(false);
});
