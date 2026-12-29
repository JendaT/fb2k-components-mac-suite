// One root's file error (a read-only income folder, a file that cannot be
// read, a share that drops) is that root's error: execute and gc report it
// and go on, and the rows of the roots already done stay in the reply. A
// library read error still stops propose (doc 02), with the rows so far.

import { afterEach, beforeEach, expect, test } from "bun:test";
import { chmodSync, existsSync, rmSync } from "node:fs";
import { join } from "node:path";
import { cmdResolve } from "../src/commands.ts";
import { cmdAssign, diskLibraryProbe, type P2Deps } from "../src/commands-p2.ts";
import { cmdExecute, cmdGc, cmdPropose } from "../src/commands-p3.ts";
import { writeSidecarFile } from "../src/sidecar.ts";
import type { Sidecar } from "../src/types.ts";
import { makeTreeWritable } from "./helpers.ts";
import { approve, COLLECTION, makeAlbum, OFFLINE, OPTS, place, setupBench, sidecarOf, type Bench } from "./place-helpers.ts";

let b: Bench;
beforeEach(() => {
  b = setupBench();
});
afterEach(() => {
  makeTreeWritable(b.dir);
  rmSync(b.dir, { recursive: true, force: true });
});

const three = () => ["A", "B", "C"].map((x, i) => makeAlbum(b, `Artist ${x} - Album ${x}`, `Artist ${x}`, `Album ${x}`, 1, i * 10));

test("execute: a root whose sidecar cannot be written is reported, the others are placed", async () => {
  const dirs = three();
  for (const d of dirs) await approve(d);
  const bad = dirs[1]!;
  chmodSync(join(bad, ".intake.json"), 0o444);
  chmodSync(bad, 0o555);
  const r = await cmdExecute(dirs, OPTS);
  expect(r.exitCode).toBe(1);
  expect(r.data!.map((x) => x.root_path)).toEqual([dirs[0]!, dirs[2]!]);
  expect(r.errors.map((e) => [e.code, e.path])).toEqual([["E_VERIFY", bad]]);
  expect(sidecarOf(bad).status).toBe("approved");
});

test("execute: a clean-up that fails does not hide the first error or stop the batch", async () => {
  const dirs = three();
  for (const d of dirs) await approve(d);
  const bad = dirs[0]!;
  const path = join(bad, ".intake.json");
  const sc = sidecarOf(bad);
  sc.tag_choices = {
    made_at: "2026-01-01T00:00:00+00:00", by: "user", releases: { mb: null, discogs: null }, applied_at: null,
    changes: [{ path: "01 - Track 1.flac", field: "TITLE", value: ["New"], expect: ["Track 1"] }],
  } as Sidecar["tag_choices"];
  writeSidecarFile(path, sc);
  // Fails after `placing` was written, and the revert cannot be written.
  const fail = async (): Promise<never> => {
    chmodSync(path, 0o444);
    chmodSync(bad, 0o555);
    throw new Error("the first error");
  };
  const r = await cmdExecute(dirs, OPTS, { tagIo: { read: fail, write: fail } });
  expect(r.data!.map((x) => x.root_path)).toEqual([dirs[1]!, dirs[2]!]);
  expect(r.errors.map((e) => [e.code, e.path])).toEqual([["E_VERIFY", bad]]);
  expect(r.errors[0]!.msg).toContain("the first error");
  expect(r.errors[0]!.msg).toContain("--resume");
  expect(sidecarOf(bad).status).toBe("placing");
});

test("gc: a library file that cannot be read keeps that root, the others are deleted", async () => {
  const dirs = three();
  const targets: string[] = [];
  for (const d of dirs) targets.push(await place(d));
  chmodSync(join(targets[1]!, "01 - Track 1.flac"), 0o000);
  const r = await cmdGc(dirs, OPTS);
  expect(r.exitCode).toBe(1);
  expect(r.data!.map((x) => x.root_path)).toEqual([dirs[0]!, dirs[2]!]);
  expect(r.errors.map((e) => [e.code, e.path])).toEqual([["E_VERIFY", dirs[1]!]]);
  expect(existsSync(join(dirs[1]!, "01 - Track 1.flac"))).toBe(true);
  expect(sidecarOf(dirs[1]!).status).toBe("placed");
});

test("propose: a library read error stops the command, with the rows so far", async () => {
  const dirs = three();
  for (const d of dirs) {
    expect((await cmdResolve([d], OPTS)).errors).toEqual([]);
    expect((await cmdAssign([d], { ...OPTS, collection: COLLECTION }, OFFLINE)).errors).toEqual([]);
  }
  const disk = diskLibraryProbe();
  const library: P2Deps["library"] = (dir) => {
    if (sidecarOf(dirs[0]!).status === "proposed") throw new Error("share gone");
    return disk(dir);
  };
  const r = await cmdPropose(dirs, OPTS, { ...OFFLINE, library });
  expect(r.exitCode).toBe(1);
  expect(r.data!.map((x) => x.root_path)).toEqual([dirs[0]!]);
  expect(r.errors).toEqual([{ code: "E_INTERNAL", msg: "stopped: share gone", path: dirs[1]! }]);
  expect(sidecarOf(dirs[2]!).status).toBe("resolved");
});
