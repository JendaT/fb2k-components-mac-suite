// unmountedVolume (src/volumes.ts; doc 03 "Paths under /Volumes"). A temp
// folder stands for /Volumes; the real one is never touched.

import { afterAll, beforeAll, expect, test } from "bun:test";
import { mkdirSync, symlinkSync } from "node:fs";
import { join } from "node:path";
import { DISK_VOLUMES, unmountedVolume } from "../src/volumes.ts";
import { setupWorld, type SetupWorld } from "./setup-helpers.ts";

let w: SetupWorld;
let share: string; // mounted
let leftover: string; // a local folder where a share should be
let gone: string; // does not exist

beforeAll(() => {
  w = setupWorld();
  share = join(w.volumesRoot, "share");
  leftover = join(w.volumesRoot, "leftover");
  gone = join(w.volumesRoot, "gone");
  mkdirSync(join(share, "music", "lib"), { recursive: true });
  mkdirSync(join(leftover, "music"), { recursive: true });
  w.mounted.add(share);
});
afterAll(() => w.remove());

const check = (path: string) => unmountedVolume(path, w.volumes);

test("the real seam is /Volumes, also spelled /System/Volumes/Data/Volumes", () => {
  expect(DISK_VOLUMES.root).toBe("/Volumes");
  expect(DISK_VOLUMES.aliases).toEqual(["/System/Volumes/Data/Volumes"]);
});

test("another spelling of the volumes root names the same volumes", () => {
  const alias = join(w.dir, "data-volumes");
  const volumes = { ...w.volumes, aliases: [alias] };
  expect(unmountedVolume(join(alias, "gone", "music"), volumes)).toBe(gone);
  expect(unmountedVolume(join(alias, "leftover"), volumes)).toBe(leftover);
  expect(unmountedVolume(join(alias, "share", "music"), volumes)).toBeNull();
  expect(unmountedVolume(join(alias, "gone"), w.volumes)).toBeNull(); // without the alias: a plain folder
});

test("a mounted volume and what is in it, existing or not", () => {
  expect(check(share)).toBeNull();
  expect(check(join(share, "music", "lib"))).toBeNull();
  expect(check(join(share, "not", "yet"))).toBeNull();
});

test("a leftover local folder and a missing one: the volume dir, however deep the path", () => {
  for (const volume of [leftover, gone]) {
    expect(check(volume)).toBe(volume);
    expect(check(join(volume, "music"))).toBe(volume);
    expect(check(join(volume, "music", "no", "such", "dir"))).toBe(volume);
  }
});

test("paths elsewhere, the volumes root itself and look-alikes", () => {
  expect(check(w.dir)).toBeNull();
  expect(check(w.volumesRoot)).toBeNull();
  expect(check(join(w.dir, "Volumes2", "gone"))).toBeNull();
  expect(check(join(w.dir, "home", "Volumes", "gone"))).toBeNull();
  expect(check(join(w.dir, "volumes", "gone"))).toBe(gone); // case-insensitive, as the boot volume is
  expect(check(join(w.volumesRoot, "..", "home"))).toBeNull();
});

test("a symlink into a volume is a path on that volume, dangling or not", () => {
  const link = (name: string, target: string) => {
    symlinkSync(target, join(w.dir, name));
    return join(w.dir, name);
  };
  expect(check(join(link("to-share", join(share, "music")), "x"))).toBeNull();
  expect(check(join(link("to-leftover", join(leftover, "music")), "x"))).toBe(leftover);
  expect(check(link("to-gone", join(gone, "music")))).toBe(gone);
  expect(check(join(link("relative", join("Volumes", "gone")), "a", "b"))).toBe(gone);
  expect(check(join(link("twice", "to-gone"), "a"))).toBe(gone);
  expect(check(link("loop", "loop"))).toBeNull();
  // Out of a mounted volume again, into one that is not.
  symlinkSync(join("..", "gone", "music"), join(share, "out"));
  expect(check(join(share, "out", "x"))).toBe(gone);
});

test("a symlink in /Volumes counts as the volume it leads to", () => {
  symlinkSync(share, join(w.volumesRoot, "alias"));
  symlinkSync(w.dir, join(w.volumesRoot, "local"));
  const dev = (p: string) => (p === join(w.volumesRoot, "alias") ? 2 : w.volumes.dev(p)); // a stat follows the link
  expect(unmountedVolume(join(w.volumesRoot, "alias", "music"), { root: w.volumesRoot, dev })).toBeNull();
  expect(check(join(w.volumesRoot, "local", "x"))).toBe(join(w.volumesRoot, "local"));
});
