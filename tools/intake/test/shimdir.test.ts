// The folder of the Python helper scripts (src/shimdir.ts): from source and
// in a compiled binary (a fake exe path in temp dirs; the real binary is
// test/compiled.test.ts), and what the CLI says when a script is missing.

import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { shimNotice } from "../src/commands-p2.ts";
import { SHIM_SCRIPT, subprocessShim } from "../src/providers.ts";
import { IS_COMPILED, requirementsHint, scriptMissing, shimDir } from "../src/shimdir.ts";
import { scriptMissingDetail, subprocessTagIo, TAG_IO_SCRIPT, TagIoError } from "../src/tagio.ts";

const SOURCE_DIR = join(import.meta.dir, "..", "shim");

let tmp: string;
let n = 0;

beforeAll(() => {
  tmp = mkdtempSync(join(tmpdir(), "intake-shimdir-"));
});

afterAll(() => {
  rmSync(tmp, { recursive: true, force: true });
});

/** A fresh folder with the given dirs in it. */
function tree(...dirs: string[]): string {
  const root = join(tmp, `t${n++}`);
  mkdirSync(root);
  for (const d of dirs) mkdirSync(join(root, d), { recursive: true });
  return root;
}

const compiledDir = (exePath: string, env: Record<string, string> = {}) => shimDir(env, { compiled: true, exePath });

describe("from source", () => {
  test("tools/intake/shim for both scripts; INTAKE_SHIM_DIR is not read", () => {
    expect(IS_COMPILED).toBe(false);
    expect(shimDir({})).toBe(SOURCE_DIR);
    expect(shimDir({ INTAKE_SHIM_DIR: "/elsewhere" })).toBe(SOURCE_DIR);
    expect(SHIM_SCRIPT).toBe(join(SOURCE_DIR, "beets_identify.py"));
    expect(TAG_IO_SCRIPT).toBe(join(SOURCE_DIR, "tag_io.py"));
    expect([existsSync(SHIM_SCRIPT), existsSync(TAG_IO_SCRIPT)]).toEqual([true, true]);
  });
});

describe("compiled", () => {
  const BUNDLE_SHIM = join("Contents", "Resources", "intake", "shim");
  const BUNDLE_EXE = join("Contents", "Helpers", "intake");

  test("a component bundle: Contents/Resources/intake/shim, also with a shim dir beside the binary", () => {
    const root = tree(BUNDLE_SHIM, join("Contents", "Helpers", "shim"));
    expect(compiledDir(join(root, BUNDLE_EXE))).toBe(join(root, BUNDLE_SHIM));
  });

  test("shim/ beside the binary", () => {
    const root = tree("shim");
    expect(compiledDir(join(root, "intake"))).toBe(join(root, "shim"));
  });

  test("a file in the dir's place does not count", () => {
    const root = tree(join("Contents", "Resources", "intake"), join("Contents", "Helpers", "shim"));
    writeFileSync(join(root, BUNDLE_SHIM), "");
    expect(compiledDir(join(root, BUNDLE_EXE))).toBe(join(root, "Contents", "Helpers", "shim"));
  });

  test("INTAKE_SHIM_DIR wins, also when it does not exist; empty is unset", () => {
    const root = tree(BUNDLE_SHIM, "own");
    const exe = join(root, BUNDLE_EXE);
    expect(compiledDir(exe, { INTAKE_SHIM_DIR: join(root, "own") })).toBe(join(root, "own"));
    expect(compiledDir(exe, { INTAKE_SHIM_DIR: join(root, "nowhere") })).toBe(join(root, "nowhere"));
    expect(compiledDir(exe, { INTAKE_SHIM_DIR: "" })).toBe(join(root, BUNDLE_SHIM));
  });

  test("none of them: the bundle's folder, for the error to name", () => {
    const root = tree(join("Contents", "Helpers"));
    expect(compiledDir(join(root, BUNDLE_EXE))).toBe(join(root, BUNDLE_SHIM));
  });
});

describe("a missing script", () => {
  // The interpreter would leave a file behind if it were started.
  function recorder(dir: string): string[] {
    const script = join(dir, "python.sh");
    writeFileSync(script, `touch '${join(dir, "started")}'\necho '{"candidates": []}'\n`);
    return ["/bin/sh", script];
  }

  test("beets shim: shim_unavailable from identify and release, nothing started", async () => {
    const dir = tree();
    const script = join(dir, "beets_identify.py");
    const shim = subprocessShim([...recorder(dir), script], 5000, script);
    expect(await shim.identify(dir, ["01.flac"])).toEqual({ error: "shim_unavailable" });
    expect(await shim.release(dir, ["01.flac"], "search")).toEqual({ error: "shim_unavailable" });
    expect(existsSync(join(dir, "started"))).toBe(false);
    // Checked per run: the same provider runs once the file is there.
    writeFileSync(script, "");
    expect(await shim.identify(dir, ["01.flac"])).toEqual({ candidates: [] });
    expect(existsSync(join(dir, "started"))).toBe(true);
  });

  test("tag_io: tag_io_unavailable from read and write, naming the file, nothing started", async () => {
    const dir = tree();
    const script = join(dir, "tag_io.py");
    const client = subprocessTagIo([...recorder(dir), script], 5000, script);
    for (const call of [() => client.read(dir, ["01.flac"]), () => client.write({ base_dir: dir, files: [] })]) {
      const e = await call().catch((x) => x);
      expect(e).toBeInstanceOf(TagIoError);
      expect([e.failure, e.detail]).toEqual(["tag_io_unavailable", `no helper script ${script}`]);
    }
    expect(existsSync(join(dir, "started"))).toBe(false);
  });

  test("a command that does not name the script (INTAKE_BEETS_SHIM) is not checked", async () => {
    const dir = tree();
    const script = join(dir, "beets_identify.py");
    expect(scriptMissing(["/x/python3", "/elsewhere/beets_identify.py"], script)).toBe(false);
    expect(await subprocessShim(recorder(dir), 5000, script).identify(dir, ["01.flac"])).toEqual({ candidates: [] });
  });

  test("a dir with the script's name counts as missing", () => {
    const dir = tree("tag_io.py");
    expect(scriptMissing(["python3", join(dir, "tag_io.py")], join(dir, "tag_io.py"))).toBe(true);
  });
});

describe("the hint of a compiled build", () => {
  test("the beets notice names the requirements, never INTAKE_BEETS_SHIM", () => {
    const notice = shimNotice(["shim_unavailable"], true);
    expect(notice).toBe(`beets shim failed for 1 root(s): shim_unavailable; ${requirementsHint()}`);
    expect(notice).toContain("brew install beets");
    expect(notice).not.toContain("INTAKE_BEETS_SHIM");
    // As from source, only for a shim that did not run.
    expect(shimNotice(["beets_error: x"], true)).toBe("beets shim failed for 1 root(s): beets_error: x");
  });

  test("tag_io's missing script: the same hint, with the folder", () => {
    const detail = scriptMissingDetail("/x/shim/tag_io.py", true);
    expect(detail).toBe(`no helper script /x/shim/tag_io.py; ${requirementsHint("/x/shim")}`);
    expect(detail).toEndWith("the helper scripts in /x/shim");
  });
});
