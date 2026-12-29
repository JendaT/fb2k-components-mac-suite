// What a person sees: one line per album with its target folder and a closing
// count, from propose to gc, and the target in `status`. `--json` is unchanged.

import { afterAll, beforeAll, expect, test } from "bun:test";
import { rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { COLLECTION, makeAlbum, setupBench, sidecarOf, type Bench } from "./place-helpers.ts";
import { childEnv, runCli } from "./setup-helpers.ts";

let b: Bench;
let id: string;
let dir: string;
let target: string;
const run = (...args: string[]) =>
  runCli(args, childEnv(b.dir, { PATH: process.env.PATH!, INTAKE_RULES_DIR: b.rules, INTAKE_BEETS_SHIM: "/nonexistent/shim" }));

beforeAll(() => {
  b = setupBench();
  dir = makeAlbum(b, "album", "Example Artist", "Example Album");
  run("resolve", dir);
  id = sidecarOf(dir).id;
  target = join(b.library, "music.hq", COLLECTION, "[Releases]", "Example Artist [2020] Example Album");
  writeFileSync(join(b.rules, "genre-map.yaml"), `artists:\n  Example Artist: { "${COLLECTION}": 3 }\n`);
});
afterAll(() => rmSync(b.dir, { recursive: true, force: true }));

test("one line per album, from identify to gc", () => {
  expect(run("identify", id).stdout).toBe(
    `${id}  unconfirmed [needs_review]  Example Artist — Example Album  (${dir})\n  issue: shim_unavailable\n1 album(s)\n`,
  );
  expect(run("status").stdout).not.toContain("->");
  expect(run("assign", id).stdout).toBe(`${id}  assigned 0.95 [needs_review]  ${COLLECTION}  (${dir}) -> ${target}\n1 album(s)\n`);
  expect(run("assign", id).stdout).toBe(`${id}  kept ${COLLECTION}  (${dir})\n1 album(s)\n`);
  expect(run("propose", id, "--dry-run").stdout).toBe(`${id}  proposed 0.95  (${dir}) -> ${target}\n1 album(s) (dry run: nothing written)\n`);
  run("propose", id);
  expect(run("status").stdout).toContain(`Example Artist — Example Album  (${dir}) -> ${target}\n1 sidecar(s)\n`);
  expect(run("approve", id).stdout).toBe(`${id}  approved  (${dir})\n1 album(s)\n`);
  expect(run("execute", id, "--dry-run").stdout).toStartWith(`${id}  would place 2 file(s)  (${dir}) -> ${target}\n`);
  expect(run("execute", "--approved").stdout).toBe(`${id}  placed 2 file(s)  (${dir}) -> ${target}\n1 album(s)\n`);
  expect(run("gc", id, "--age", "9").stdout).toBe(`${id}  skipped, too_young  (${dir})\n1 album(s)\n`);
  expect(run("gc", id, "--dry-run").stdout).toBe(
    `${id}  would delete 2 file(s)  (${dir})\n  audio: ${dir}/01 - Track 1.flac\n  audio: ${dir}/02 - Track 2.flac\n1 album(s) (dry run: nothing written)\n`,
  );
  expect(run("gc", id).stdout).toBe(`${id}  deleted the local files  (${dir})\n1 album(s)\n`);
});

test("nothing to do is a count of 0, an error goes to stderr only", () => {
  expect(run("execute", "--approved").stdout).toBe("0 album(s)\n");
  const r = run("approve", id);
  expect({ stdout: r.stdout, code: r.code }).toEqual({ stdout: "", code: 2 });
  expect(r.stderr).toStartWith("error E_BAD_STATUS: ");
});
