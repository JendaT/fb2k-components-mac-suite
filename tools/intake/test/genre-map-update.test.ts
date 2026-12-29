// genre-map.yaml is updated, not overwritten: execute and assign reload it
// under a lock right before they write, so what another run recorded
// meanwhile stays, and the file is replaced by a rename. A map that broke
// mid-run cannot fail a release already in the library.

import { afterEach, beforeEach, expect, test } from "bun:test";
import { chmodSync, linkSync, mkdirSync, readFileSync, renameSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { cmdResolve } from "../src/commands.ts";
import { cmdAssign, cmdIdentify, diskLibraryProbe, type P2Deps } from "../src/commands-p2.ts";
import { cmdExecute, cmdPropose } from "../src/commands-p3.ts";
import { GENRE_MAP_LOCK, lockDefaults, lockHooks, lockPath } from "../src/lock.ts";
import { loadGenreMap, recordFeedback, updateGenreMap } from "../src/rules.ts";
import { DISK_MOUNT_FS } from "../src/tierroot.ts";
import { approve, COLLECTION, makeAlbum, OFFLINE, OPTS, setupBench, sidecarOf, type Bench } from "./place-helpers.ts";

let b: Bench;
let file: string;
beforeEach(() => {
  b = setupBench();
  file = join(b.rules, "genre-map.yaml");
});
afterEach(() => {
  rmSync(b.dir, { recursive: true, force: true });
});

/** Execute's disk facts; `then` runs at its first look, after it read the map. */
function meanwhile(then: () => void): typeof DISK_MOUNT_FS {
  let done = false;
  return {
    ...DISK_MOUNT_FS,
    realDir(p) {
      if (!done) then();
      done = true;
      return DISK_MOUNT_FS.realDir(p);
    },
  };
}

const otherRun = () => updateGenreMap(b.rules, "assign", (m) => recordFeedback(m, "Artist X", COLLECTION));

test("execute keeps the feedback another run recorded during it", async () => {
  const dir = makeAlbum(b, "Artist A - Album A", "Artist A", "Album A", 1);
  await approve(dir);
  expect((await cmdExecute([dir], OPTS, { mountFs: meanwhile(otherRun) })).errors).toEqual([]);
  const map = loadGenreMap(b.rules);
  expect(map.feedback["Artist X"]).toEqual({ [COLLECTION]: 1 });
  expect(map.artists["Artist A"]).toEqual({ [COLLECTION]: 1 });
});

test("assign keeps it too, and records each root's own", async () => {
  const dirs = ["A", "B"].map((x, i) => makeAlbum(b, `Artist ${x} - Album ${x}`, `Artist ${x}`, `Album ${x}`, 1, i * 10));
  for (const d of dirs) expect((await cmdResolve([d], OPTS)).errors).toEqual([]);
  const disk = diskLibraryProbe();
  let done = false;
  const library: P2Deps["library"] = (dir) => {
    if (!done) otherRun();
    done = true;
    return disk(dir);
  };
  expect((await cmdAssign(dirs, { ...OPTS, collection: COLLECTION }, { ...OFFLINE, library })).errors).toEqual([]);
  expect(Object.keys(loadGenreMap(b.rules).feedback).sort()).toEqual(["Artist A", "Artist B", "Artist X"]);
});

test("a map that broke during execute is a row issue; the release is placed", async () => {
  const dir = makeAlbum(b, "Artist A - Album B", "Artist A", "Album B", 1);
  await approve(dir);
  const r = await cmdExecute([dir], OPTS, { mountFs: meanwhile(() => writeFileSync(file, "artists: [broken\n")) });
  expect(r.errors).toEqual([]);
  expect(r.data![0]!.issues!.length).toBe(1);
  expect(r.data![0]!.issues![0]).toStartWith("genre_map_not_updated: ");
  expect(sidecarOf(dir).status).toBe("placed");
  expect(readFileSync(file, "utf8")).toBe("artists: [broken\n");
});

test("the file is replaced by a rename, keeps its mode, and a symlink stays one", () => {
  const link = join(b.dir, "old.yaml");
  linkSync(file, link);
  const before = readFileSync(link, "utf8");
  chmodSync(file, 0o640);
  otherRun();
  expect(readFileSync(link, "utf8")).toBe(before);
  expect(statSync(file).mode & 0o777).toBe(0o640);

  const real = join(b.dir, "real.yaml");
  renameSync(file, real);
  symlinkSync(real, file);
  otherRun();
  expect(readFileSync(real, "utf8")).toBe(readFileSync(file, "utf8"));
  expect(loadGenreMap(b.rules).feedback["Artist X"]).toEqual({ [COLLECTION]: 2 });
  rmSync(real); // the link's target held it
  expect(loadGenreMap(b.rules).feedback).toEqual({});
});

test("while another run holds the map, assign stores the proposal and reports the lost feedback", async () => {
  const dir = makeAlbum(b, "Artist A - Album C", "Artist A", "Album C", 1);
  expect((await cmdResolve([dir], OPTS)).errors).toEqual([]);
  const lock = lockPath(GENRE_MAP_LOCK);
  mkdirSync(dirname(lock), { recursive: true });
  writeFileSync(lock, JSON.stringify({
    host: "other-machine", machine: "00000000-0000-0000-0000-000000000000", pid: 1, start: null, command: "assign",
    ts: "2026-01-01T00:00:00Z", nonce: "n",
  }) + "\n");
  const waitMs = lockDefaults.waitMs;
  lockDefaults.waitMs = 50;
  lockHooks.machineId = () => "11111111-1111-1111-1111-111111111111";
  try {
    const r = await cmdAssign([dir], { ...OPTS, collection: COLLECTION }, OFFLINE);
    expect(r.exitCode).toBe(1);
    expect(r.data!.length).toBe(1);
    expect(r.errors.map((e) => [e.code, e.path])).toEqual([["E_INTERNAL", dir]]);
    expect(r.errors[0]!.msg).toStartWith("genre-map.yaml was not updated: ");
    expect(sidecarOf(dir).proposal!.target_collection).toBe(COLLECTION);
  } finally {
    rmSync(lock);
    lockDefaults.waitMs = waitMs;
    delete lockHooks.machineId;
  }
});

test("propose says when the genre map could not take what it learned, and still proposes", async () => {
  const dir = makeAlbum(b, "Artist Alias - Album P", "Artist Alias", "Album P", 1);
  expect((await cmdResolve([dir], OPTS)).errors).toEqual([]);
  expect((await cmdIdentify([dir], OPTS, OFFLINE)).errors).toEqual([]);
  updateGenreMap(b.rules, "assign", (m) => recordFeedback(m, "Artist P", COLLECTION));
  chmodSync(b.rules, 0o500); // no temp file, no rename
  chmodSync(file, 0o400);
  try {
    const discogs = { artistAliases: async () => ["Artist P"] };
    const providers = { ...OFFLINE.providers!, discogs: discogs as unknown as NonNullable<P2Deps["providers"]>["discogs"] };
    const r = await cmdPropose([dir], { ...OPTS, allResolved: false }, { ...OFFLINE, providers });
    expect(r.errors).toEqual([]);
    expect(r.notices?.join("\n")).toContain("genre-map.yaml was not updated");
  } finally {
    chmodSync(b.rules, 0o700);
    chmodSync(file, 0o600);
  }
});
