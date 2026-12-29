// `execute --resume` after a crash: a dry run touches nothing, and a new
// placement is never linked to an older album's journal record.

import { afterEach, beforeEach, expect, test } from "bun:test";
import { existsSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { cmdExecute, cmdGc } from "../src/commands-p3.ts";
import { appendJournal, readJournal } from "../src/journal.ts";
import { writeSidecarFile } from "../src/sidecar.ts";
import { approve, DRY, makeAlbum, OPTS, place, setupBench, sidecarOf, type Bench } from "./place-helpers.ts";

let b: Bench;
beforeEach(() => {
  b = setupBench();
});
afterEach(() => {
  rmSync(b.dir, { recursive: true, force: true });
});

test("a dry-run resume leaves the temp copy; a real one removes it", async () => {
  const dir = makeAlbum(b, "Artist A - Album A", "Artist A", "Album A", 1);
  await approve(dir);
  const sc = sidecarOf(dir);
  sc.status = "placing";
  writeSidecarFile(join(dir, ".intake.json"), sc);
  const tmp = join(dirname(sc.proposal!.target_path!), `.intake-tmp-${sc.id}`);
  mkdirSync(tmp, { recursive: true });
  writeFileSync(join(tmp, "01 - Track 1.flac"), "being copied");

  const dry = await cmdExecute([dir], { ...DRY, resume: true });
  expect(dry.data!.map((r) => r.resumed)).toEqual(["reverted_to_approved"]);
  expect(existsSync(join(tmp, "01 - Track 1.flac"))).toBe(true);
  expect(sidecarOf(dir).status).toBe("placing");

  await cmdExecute([dir], { ...OPTS, resume: true });
  expect(existsSync(tmp)).toBe(false);
});

test("a journal record of the same id with another target is not this placement's", async () => {
  const dir = makeAlbum(b, "Artist A - Album B", "Artist A", "Album B", 1);
  // An album placed earlier from a folder of the same name: the same id.
  await approve(dir);
  const { id } = sidecarOf(dir);
  appendJournal(b.journal, {
    seq: 1, ts: "2026-01-01T00:00:00+00:00", event: "placed", sidecar_id: id, audio_hashes: [],
    target_path: join(b.library, "music.hq", "Another Album"), cli_version: "0.0.0",
  });
  expect((await cmdExecute([dir], OPTS)).errors).toEqual([]);
  // The state after a crash between the rename and the journal append.
  const sc = sidecarOf(dir);
  const target = sc.placed!.target_path;
  const first = readJournal(b.journal)[0]!;
  writeFileSync(b.journal, JSON.stringify(first) + "\n");
  sc.status = "placing";
  delete sc.placed;
  writeSidecarFile(join(dir, ".intake.json"), sc);

  const r = await cmdExecute([dir], { ...OPTS, resume: true });
  expect(r.errors).toEqual([]);
  expect(readJournal(b.journal).map((x) => [x.seq, x.target_path])).toEqual([[1, first.target_path], [2, target]]);
  expect(sidecarOf(dir).placed!.journal_seq).toBe(2);
  expect((await cmdGc([dir], OPTS)).errors).toEqual([]);
});

test("the record of this placement is reused, whatever the Unicode form of its path", async () => {
  const dir = makeAlbum(b, "Artist A - Albüm C", "Artist A", "Albüm C", 1);
  await place(dir);
  const sc = sidecarOf(dir);
  const [rec] = readJournal(b.journal);
  writeFileSync(b.journal, JSON.stringify({ ...rec!, target_path: rec!.target_path.normalize("NFD") }) + "\n");
  sc.status = "placing";
  delete sc.placed;
  writeSidecarFile(join(dir, ".intake.json"), sc);
  expect((await cmdExecute([dir], { ...OPTS, resume: true })).errors).toEqual([]);
  expect(readJournal(b.journal).length).toBe(1);
  expect((await cmdGc([dir], OPTS)).errors).toEqual([]);
});
