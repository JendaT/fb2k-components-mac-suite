// A corrupt or password-protected archive is extracted once: its failure is
// remembered in the cache dir and reported again without running the tool,
// until the archive, the tool or the code page rules change. A failure that
// may pass (disk full, a timeout, an unknown error) is never remembered.
// The tools are stand-ins on PATH that count their runs, so scan runs in a
// child process (Bun.which reads PATH at process start).

import { afterEach, beforeEach, expect, test } from "bun:test";
import { chmodSync, existsSync, mkdirSync, readFileSync, renameSync, rmSync, statSync, utimesSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { setupBench, type Bench } from "./place-helpers.ts";
import { buildZip } from "./zipbuild.ts";

const CLI = join(import.meta.dir, "..", "src", "cli.ts");
let b: Bench;
let bin: string;
let zip: string;
beforeEach(() => {
  b = setupBench();
  bin = join(b.dir, "bin");
  mkdirSync(bin);
  zip = join(b.income, "Album A.zip");
  writeZip(zip);
});
afterEach(() => {
  rmSync(b.dir, { recursive: true, force: true });
});

const writeZip = (path: string) => writeFileSync(path, buildZip([{ name: "notes.txt", data: new Uint8Array(100) }]));

/** An `unzip` that counts its runs, prints `stderr` and exits `code`. */
function fakeUnzip(stderr: string, code: number, name = "unzip"): void {
  writeFileSync(join(bin, name), `#!/bin/sh\necho run >> "${b.dir}/runs"\necho "${stderr}" >&2\n${code < 0 ? "sleep 1; " : ""}exit ${Math.abs(code)}\n`);
  chmodSync(join(bin, name), 0o755);
}
const runs = () => (existsSync(join(b.dir, "runs")) ? readFileSync(join(b.dir, "runs"), "utf8").split("\n").length - 1 : 0);

function scan(...extra: string[]): { errors: { code: string; msg: string; path: string }[]; actions: string[] } {
  const p = Bun.spawnSync([process.execPath, "run", CLI, "scan", "--all", "--json", ...extra], {
    env: { ...process.env, INTAKE_RULES_DIR: b.rules, PATH: `${bin}:/usr/bin:/bin` },
  });
  const env = JSON.parse(p.stdout.toString()) as { data: { archives: { action: string }[] }[]; errors: [] };
  return { errors: env.errors, actions: env.data[0]!.archives.map((a) => a.action) };
}

test("a bad archive runs the tool once; the failure is reported on every scan", () => {
  fakeUnzip("notes.txt  bad CRC 93aaf669", 2);
  const first = scan();
  expect(first.errors.map((e) => [e.code, e.path])).toEqual([["E_ARCHIVE", zip]]);
  for (const extra of [[], ["--dry-run"], []]) {
    const again = scan(...extra);
    expect(again.actions).toEqual(["failed"]);
    expect(again.errors.map((e) => [e.code, e.path])).toEqual([["E_ARCHIVE", zip]]);
    expect(again.errors[0]!.msg).toStartWith(first.errors[0]!.msg);
  }
  expect(runs()).toBe(1);
});

test("unzip's silent wrong-password exit is remembered", () => {
  fakeUnzip("", 82);
  scan();
  expect(scan().actions).toEqual(["failed"]);
  expect(runs()).toBe(1);
});

test("a changed archive, even with its old size and mtime, is tried again", () => {
  fakeUnzip("bad CRC", 2);
  scan();
  const { atime, mtime } = statSync(zip);
  writeZip(`${zip}.new`);
  utimesSync(`${zip}.new`, atime, mtime);
  renameSync(`${zip}.new`, zip);
  scan();
  expect(runs()).toBe(2);
});

test("another tool, or other code page rules, try it again", () => {
  fakeUnzip("bad CRC", 2);
  scan();
  // An upgrade as Homebrew does it: the link points at another version's file.
  fakeUnzip("bad CRC", 2, "unzip-new");
  rmSync(join(bin, "unzip"));
  expect(Bun.spawnSync(["/bin/ln", "-s", join(bin, "unzip-new"), join(bin, "unzip")]).exitCode).toBe(0);
  scan();
  expect(runs()).toBe(2);
  const income = join(b.rules, "income.yaml");
  writeFileSync(income, readFileSync(income, "utf8") + "archive_code_pages: [cp852]\n");
  scan();
  expect(runs()).toBe(3);
  scan();
  expect(runs()).toBe(3);
});

test("a failure that may pass is tried on every scan", () => {
  let want = 0;
  for (const [msg, code] of [
    ["write error (disk full?): bad CRC", 50],
    ["No space left on device: CRC Failed", 2],
    ["Input/output error, archive is corrupt", 2],
    ["something else went wrong", 3],
    ["failed: Corrupt Password (Encrypted).flac", 2],
  ] as const) {
    fakeUnzip(msg, code);
    scan();
    scan();
    expect(runs()).toBe((want += 2));
  }
});
