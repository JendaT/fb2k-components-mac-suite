// A sidecar is replaced through a temp file and a rename, so a kill or a full
// disk leaves the old one or the new one, never an empty or half one. The
// tests hold a hard link to the old file: an in-place write changes what the
// link shows, a replacement does not. A folder that takes no new file (gc's
// tombstone in a read-only one) still gets the in-place write.

import { afterEach, beforeEach, expect, test } from "bun:test";
import { chmodSync, linkSync, readdirSync, readFileSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { cmdResolve, cmdScan } from "../src/commands.ts";
import { cmdExecute } from "../src/commands-p3.ts";
import { writeSidecarFile } from "../src/sidecar.ts";
import { isJunkFile, isSidecarName, walkDirs } from "../src/util.ts";
import { makeTreeWritable } from "./helpers.ts";
import { approve, makeAlbum, OPTS, setupBench, sidecarOf, writeFlac, type Bench } from "./place-helpers.ts";

let b: Bench;
beforeEach(() => {
  b = setupBench();
});
afterEach(() => {
  makeTreeWritable(b.dir);
  rmSync(b.dir, { recursive: true, force: true });
});

test("a status change, a forced resolve and scan's files_changed all replace the file", async () => {
  const dir = makeAlbum(b, "Artist A - Album A", "Artist A", "Album A");
  const path = join(dir, ".intake.json");
  expect((await cmdResolve([dir], OPTS)).errors).toEqual([]);
  let n = 0;
  const replaces = async (write: () => Promise<unknown>) => {
    const link = join(b.dir, `old-${n++}.json`);
    linkSync(path, link);
    const before = readFileSync(link, "utf8");
    await write();
    expect(readFileSync(path, "utf8")).not.toBe(before);
    expect(readFileSync(link, "utf8")).toBe(before);
  };
  chmodSync(path, 0o640);
  await replaces(() => cmdResolve([dir], { ...OPTS, force: true }));
  expect(statSync(path).mode & 0o777).toBe(0o640);

  // A grown `new` root with an identification: scan records files_changed.
  const sc = sidecarOf(dir);
  sc.status = "new";
  sc.identification = { status: "unconfirmed" } as never;
  writeSidecarFile(path, sc);
  writeFlac(join(dir, "03 - Track 3.flac"), 9, { ARTIST: "Artist A", ALBUM: "Album A", TRACKNUMBER: "3", TITLE: "Track 3" });
  await replaces(() => cmdScan([], { ...OPTS, all: true }));
  expect(sidecarOf(dir).files_changed?.added).toEqual(["03 - Track 3.flac"]);

  rmSync(path);
  await approve(dir);
  await replaces(() => cmdExecute([dir], OPTS));
  expect(sidecarOf(dir).status).toBe("placed");
  expect(readdirSync(dir).filter((x) => x.startsWith(".intake"))).toEqual([".intake.json"]);
});

test("a temp file left by a killed run is no sidecar and no artifact", () => {
  const dir = makeAlbum(b, "Artist A - Album B", "Artist A", "Album B", 1);
  const left = ".intake-tmp-123-abc.json";
  writeFileSync(join(dir, left), "{");
  expect(isSidecarName(left)).toBe(false);
  expect(isJunkFile(left)).toBe(true);
  expect(isJunkFile(".intake-tmp-itk_00000000")).toBe(false); // execute's temp dir
  expect(walkDirs(dir)[0]!.otherFiles).toEqual([]);
});

test("a read-only folder and a symlinked sidecar are written in place", async () => {
  const dir = makeAlbum(b, "Artist A - Album C", "Artist A", "Album C", 1);
  const path = join(dir, ".intake.json");
  expect((await cmdResolve([dir], OPTS)).errors).toEqual([]);
  const sc = sidecarOf(dir);
  chmodSync(dir, 0o555);
  sc.status = "rejected";
  writeSidecarFile(path, sc);
  expect(sidecarOf(dir).status).toBe("rejected");
  chmodSync(dir, 0o755);

  const real = join(b.dir, "elsewhere.json");
  writeFileSync(real, "{}");
  rmSync(path);
  symlinkSync(real, path);
  writeSidecarFile(path, sc);
  expect(JSON.parse(readFileSync(real, "utf8")).id).toBe(sc.id);
});
