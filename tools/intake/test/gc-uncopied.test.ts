// gc deletes an artifact (cover, cue, booklet, ...) only when the library
// holds an identical copy at the same relative path. gc walks the income
// folder again, so a file that arrived after execute, or whose copy is gone
// or differs, was deleted without ever having been in the library. Such a
// file now stays, the row's `issues` names it, and `gc --dry-run` leaves it
// out of `paths`.

import { afterEach, beforeEach, expect, test } from "bun:test";
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { cmdGc } from "../src/commands-p3.ts";
import { DRY, makeAlbum, OPTS, place, setupBench, sidecarOf, type Bench } from "./place-helpers.ts";

let b: Bench;
beforeEach(() => {
  b = setupBench();
});
afterEach(() => {
  rmSync(b.dir, { recursive: true, force: true });
});

const kept = (rel: string) =>
  `kept_local: ${rel} (no identical copy in the library; gc does not visit this folder again, so move or delete it by hand)`;

test("a file added after execute stays; the copied ones go; the dry run lists exactly those", async () => {
  const dir = makeAlbum(b, "Artist A - Album A", "Artist A", "Album A");
  writeFileSync(join(dir, "cover.jpg"), "cover");
  await place(dir);
  writeFileSync(join(dir, "booklet.pdf"), "late booklet");

  const dry = await cmdGc([dir], DRY);
  expect(dry.errors).toEqual([]);
  const paths = dry.data![0]!.paths!.map((p) => p.path);
  expect(paths).toEqual([join(dir, "01 - Track 1.flac"), join(dir, "02 - Track 2.flac"), join(dir, "cover.jpg")]);

  const r = await cmdGc([dir], OPTS);
  expect(r.errors).toEqual([]);
  for (const p of paths) expect(existsSync(p)).toBe(false);
  expect(readFileSync(join(dir, "booklet.pdf"), "utf8")).toBe("late booklet");
  expect(r.data![0]!.issues).toEqual([kept("booklet.pdf")]);
  expect(sidecarOf(dir).status).toBe("gc_done");
});

test("a copy that is missing, truncated or has other bytes keeps the original, in a subfolder too", async () => {
  const dir = makeAlbum(b, "Artist A - Album B", "Artist A", "Album B");
  mkdirSync(join(dir, "Scans"));
  for (const n of ["back.jpg", "front.jpg", "inlay.jpg", "same.jpg"]) writeFileSync(join(dir, "Scans", n), "0123456789");
  const target = await place(dir);
  rmSync(join(target, "Scans", "back.jpg"));
  writeFileSync(join(target, "Scans", "front.jpg"), "01234");
  writeFileSync(join(target, "Scans", "inlay.jpg"), "0123456780");

  const r = await cmdGc([dir], OPTS);
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.issues).toEqual(["Scans/back.jpg", "Scans/front.jpg", "Scans/inlay.jpg"].map(kept));
  for (const n of ["back.jpg", "front.jpg", "inlay.jpg"]) expect(existsSync(join(dir, "Scans", n))).toBe(true);
  expect(existsSync(join(dir, "Scans", "same.jpg"))).toBe(false);
});

test("--relocate-dj deletes artifacts by the same rule", async () => {
  const dir = makeAlbum(b, "Artist A - Album C", "Artist A", "Album C");
  writeFileSync(join(dir, "cover.jpg"), "cover");
  await place(dir);
  writeFileSync(join(dir, "late.cue"), "late");
  const r = await cmdGc([dir], { ...OPTS, relocateDj: true });
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.action).toBe("relocate_dj");
  expect(r.data![0]!.issues).toEqual([kept("late.cue")]);
  expect(existsSync(join(dir, "late.cue"))).toBe(true);
  expect(existsSync(join(dir, "cover.jpg"))).toBe(false);
});
