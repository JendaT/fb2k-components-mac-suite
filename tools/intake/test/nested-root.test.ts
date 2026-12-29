// A subfolder that is a root of its own (it holds a sidecar) keeps its files:
// executing the album around it copied its covers and cues into that album's
// library folder, and gc then deleted them from the nested, still waiting one.
// A disc folder of the album with an old sidecar in it is still the album's.

import { afterEach, beforeEach, expect, test } from "bun:test";
import { copyFileSync, existsSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { cmdResolve } from "../src/commands.ts";
import { cmdGc } from "../src/commands-p3.ts";
import { makeAlbum, OPTS, place, setupBench, sidecarOf, type Bench } from "./place-helpers.ts";

let b: Bench;
beforeEach(() => {
  b = setupBench();
});
afterEach(() => {
  rmSync(b.dir, { recursive: true, force: true });
});

test("the nested root's artifacts are neither copied nor deleted", async () => {
  const dir = makeAlbum(b, "Artist A - Album A", "Artist A", "Album A");
  mkdirSync(join(dir, "Scans"));
  writeFileSync(join(dir, "Scans", "front.jpg"), "front");
  const nested = makeAlbum(b, "Artist A - Album A/Bonus", "Artist B", "Album B", 2, 10);
  mkdirSync(join(nested, "Scans"));
  for (const n of ["second.cue", "Scans/back.jpg"]) writeFileSync(join(nested, n), n);
  expect((await cmdResolve([dir], OPTS)).errors).toEqual([]);
  expect(existsSync(join(nested, ".intake.json"))).toBe(true);

  const target = await place(dir);
  expect(existsSync(join(target, "Scans", "front.jpg"))).toBe(true);
  expect(existsSync(join(target, "Bonus"))).toBe(false);

  const r = await cmdGc([dir], OPTS);
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.issues).toEqual([]);
  expect(existsSync(join(dir, "Scans"))).toBe(false);
  for (const n of ["second.cue", "Scans/back.jpg"]) expect(existsSync(join(nested, n))).toBe(true);
});

test("a disc folder with a leftover sidecar still brings its scans and logs", async () => {
  const dir = join(b.income, "Artist A - Album C");
  makeAlbum(b, "Artist A - Album C/CD1", "Artist A", "Album C", 2, 20);
  makeAlbum(b, "Artist A - Album C/CD2", "Artist A", "Album C", 2, 30);
  writeFileSync(join(dir, "CD1", "rip.log"), "log");
  expect((await cmdResolve([dir], OPTS)).errors).toEqual([]);
  expect(sidecarOf(dir).files.map((f) => f.path)).toContain("CD1/01 - Track 1.flac");
  copyFileSync(join(dir, ".intake.json"), join(dir, "CD1", ".intake.json"));
  const target = await place(dir);
  expect(existsSync(join(target, "CD1", "rip.log"))).toBe(true);
});
