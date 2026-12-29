// The real shim against a stub beets 1.6 with a stub MusicBrainz client
// (test/fakes/beets-1.6-mb): short pauses between the tries of a request
// MusicBrainz turns away, and an outage that is reported instead of "nothing
// found". No network, and the stub prints its sleeps instead of sleeping.

import { afterAll, beforeAll, expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const SHIM = join(import.meta.dir, "..", "shim", "beets_identify.py");
const STUB = join(import.meta.dir, "fakes", "beets-1.6-mb");
const MBID = "1b2c3d4e-5f60-4a7b-8c9d-0e1f2a3b4c5d";
const OUTAGE = { error: "beets_error: MusicBrainz not reachable" };

let dir: string;
beforeAll(() => {
  dir = mkdtempSync(join(tmpdir(), "intake-mb-"));
  writeFileSync(join(dir, "01 - Alpha.flac"), "");
});
afterAll(() => rmSync(dir, { recursive: true, force: true }));

/** `script`: what MusicBrainz answers (see the stub client). */
function run(script: string, release?: string) {
  const args = [...(release ? ["--release", release] : []), dir, "01 - Alpha.flac", "--json"];
  const p = Bun.spawnSync(["python3", "-S", SHIM, ...args], {
    env: { PATH: process.env.PATH ?? "", PYTHONDONTWRITEBYTECODE: "1", PYTHONPATH: STUB, STUB_MB: script },
    stdout: "pipe", stderr: "pipe",
  });
  const err = p.stderr.toString();
  return {
    code: p.exitCode,
    doc: JSON.parse(p.stdout.toString()),
    sleeps: [...err.matchAll(/^stub sleep (.*)$/gm)].map((m) => Number(m[1])),
    requests: err.match(/^stub request/gm)?.length ?? 0,
  };
}

test("a request turned away is tried again after a short, constant pause", () => {
  const r = run("bbbbb.b..");
  expect(r.code).toBe(0);
  expect(r.doc.candidates.map((c: { release_id: string }) => c.release_id)).toEqual(["id-1", "id-2"]);
  expect(r.sleeps).toEqual([1.2, 1.2, 1.2, 1.2, 1.2, 1.2]);
});

test("a slow spell longer than the client's own 8 tries is still ridden out", () => {
  expect(run("b".repeat(19) + ".").code).toBe(0);
});

test("an outage is an error, not an empty result, in both modes", () => {
  for (const release of [undefined, "search", MBID]) {
    const r = run("b", release);
    expect({ code: r.code, doc: r.doc, requests: r.requests }).toEqual({ code: 3, doc: OUTAGE, requests: 20 });
  }
});

test("no network: reported at once, without retries", () => {
  const r = run("n");
  expect(r).toEqual({ code: 3, doc: OUTAGE, sleeps: [], requests: 1 });
});

test("candidates found before the outage are kept", () => {
  const r = run("..n");
  expect(r.code).toBe(0);
  expect(r.doc.candidates).toHaveLength(1);
});
