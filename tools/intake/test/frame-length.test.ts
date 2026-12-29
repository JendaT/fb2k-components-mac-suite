// A FLAC's audio_hash is the MD5 in its header, so a copy with damaged or
// missing audio frames still has the right key. Execute, --resume and gc
// also compare the length of the audio frames with the income original's.
// A library file that was re-encoded (same audio, other frames) differs too:
// gc keeps the originals and says so with its own reason.

import { afterEach, beforeEach, expect, test } from "bun:test";
import { appendFileSync, existsSync, readFileSync, rmSync, statSync, truncateSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { flacFrames } from "../src/audioHash.ts";
import { cmdExecute, cmdGc, verifyTree } from "../src/commands-p3.ts";
import { serializeSidecar } from "../src/sidecar.ts";
import { DRY, makeAlbum, OPTS, place, setupBench, sidecarOf, writeFlac, type Bench } from "./place-helpers.ts";

const T1 = "01 - Track 1.flac";

let b: Bench;
beforeEach(() => {
  b = setupBench();
});
afterEach(() => {
  rmSync(b.dir, { recursive: true, force: true });
});

test("gc refuses a truncated library FLAC and deletes nothing", async () => {
  const dir = makeAlbum(b, "Artist A - Album A", "Artist A", "Album A");
  const target = await place(dir);
  truncateSync(join(target, T1), 20000);
  for (const opts of [DRY, OPTS]) {
    const r = await cmdGc([dir], opts);
    expect(r.data).toBeNull();
    expect(r.errors.map((e) => e.code)).toEqual(["E_VERIFY"]);
    expect(r.errors[0]!.msg).toContain(`truncated or damaged: ${T1}`);
  }
  expect(existsSync(join(dir, T1))).toBe(true);
  expect(sidecarOf(dir).status).toBe("placed");
});

test("gc refuses a re-encoded library FLAC with its own reason", async () => {
  const dir = makeAlbum(b, "Artist A - Album B", "Artist A", "Album B");
  const target = await place(dir);
  const before = readFileSync(join(target, T1));
  writeFlac(join(target, T1), 1, {}, 0); // makeAlbum's audio of track 1, at another level
  expect(readFileSync(join(target, T1)).equals(before)).toBe(false);
  const r = await cmdGc([dir], OPTS);
  expect(r.errors.map((e) => e.code)).toEqual(["E_VERIFY"]);
  expect(r.errors[0]!.msg).toContain(`re-encoded in the library: ${T1}`);
  expect(existsSync(join(dir, T1))).toBe(true);
});

test("tag edits and an ID3v1 tail on the library copy do not change the frame length", async () => {
  const dir = makeAlbum(b, "Artist A - Album C", "Artist A", "Album C");
  const target = await place(dir);
  const p = join(target, T1);
  // Larger than the padding, so metaflac rewrites the file.
  expect(Bun.spawnSync(["metaflac", `--set-tag=COMMENT=${"x".repeat(20000)}`, p]).exitCode).toBe(0);
  const tail = new Uint8Array(128);
  tail.set(new TextEncoder().encode("TAG"));
  appendFileSync(p, tail);
  expect(statSync(p).size).not.toBe(statSync(join(dir, T1)).size);
  expect(flacFrames(p)!.length).toBe(flacFrames(join(dir, T1))!.length);
  expect((await cmdGc([dir], OPTS)).errors).toEqual([]);
  expect(existsSync(join(dir, T1))).toBe(false);
});

test("--resume does not complete a truncated copy", async () => {
  const dir = makeAlbum(b, "Artist A - Album D", "Artist A", "Album D");
  const target = await place(dir);
  truncateSync(join(target, T1), 20000);
  const sc = sidecarOf(dir);
  sc.status = "placing";
  delete sc.placed;
  writeFileSync(join(dir, ".intake.json"), serializeSidecar(sc));
  const r = await cmdExecute([dir], { ...OPTS, resume: true });
  expect(r.data!.map((x) => x.resumed)).toEqual(["reverted_to_approved"]);
  expect(sidecarOf(dir).placed).toBeUndefined();
});

test("verifyTree: a leading ID3v2 is skipped; an original already gone has nothing to compare", async () => {
  const dir = makeAlbum(b, "Artist A - Album E", "Artist A", "Album E", 1);
  const p = join(dir, T1);
  const id3 = new Uint8Array(10 + 200);
  id3.set([0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 1, 72]); // "ID3", size 200 sync-safe
  const tagged = join(b.dir, T1);
  writeFileSync(tagged, Buffer.concat([id3, readFileSync(p)]));
  expect(flacFrames(tagged)).toEqual(flacFrames(p));
  const hash = "flacmd5:" + Bun.spawnSync(["metaflac", "--show-md5sum", p]).stdout.toString().trim();
  expect(await verifyTree(b.dir, [{ from: p, to: T1, hash }])).toBeNull();
  truncateSync(tagged, 20000);
  expect(await verifyTree(b.dir, [{ from: p, to: T1, hash }])).toContain("truncated or damaged");
  truncateSync(tagged, 260); // inside the metadata
  expect(await verifyTree(b.dir, [{ from: p, to: T1, hash }])).toContain("truncated or damaged");
  expect(await verifyTree(b.dir, [{ from: join(dir, "gone.flac"), to: T1, hash }])).toBeNull();
});
