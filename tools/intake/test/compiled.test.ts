// The real compiled binary: scripts/compile.ts, scripts/smoke_compiled.sh,
// and its errors without the helper scripts. Off unless INTAKE_COMPILE_TEST=1
// (it writes a 63 MB program to the temp dir):
//   INTAKE_COMPILE_TEST=1 bun test test/compiled.test.ts

import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { cpSync, existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { FIXTURES, isolatedEnv } from "./helpers.ts";
import { CLI_VERSION } from "../src/types.ts";

const PKG = join(import.meta.dir, "..");
const SMOKE = join(PKG, "scripts", "smoke_compiled.sh");

describe.skipIf(process.env.INTAKE_COMPILE_TEST !== "1")("compiled CLI", () => {
  let tmp: string;
  let exe: string; // beside its shim/, as build_cli.sh leaves it

  beforeAll(() => {
    tmp = mkdtempSync(join(tmpdir(), "intake-compiled-"));
    exe = join(tmp, "cli", "intake");
    const r = Bun.spawnSync([process.execPath, "run", join(PKG, "scripts", "compile.ts"), exe], { cwd: tmp });
    if (r.exitCode !== 0) throw new Error(`compile failed: ${r.stderr}`);
    copyShim(join(tmp, "cli", "shim"));
  }, 120_000);

  afterAll(() => {
    rmSync(tmp, { recursive: true, force: true });
  });

  function copyShim(dir: string): void {
    mkdirSync(dir, { recursive: true });
    for (const name of ["beets_identify.py", "tag_io.py"]) cpSync(join(PKG, "shim", name), join(dir, name));
  }

  function smoke(program: string, shim: string): { code: number; out: string } {
    const r = Bun.spawnSync(["/bin/bash", SMOKE, program, shim]);
    return { code: r.exitCode, out: r.stdout.toString() + r.stderr.toString() };
  }

  function cli(args: string[], opts: { cwd?: string; env?: Record<string, string> } = {}) {
    const r = Bun.spawnSync([exe, ...args], {
      cwd: opts.cwd ?? tmp,
      env: { PATH: "/usr/bin:/bin:/usr/sbin:/sbin", HOME: tmp, ...isolatedEnv(), ...opts.env },
    });
    return { code: r.exitCode, stdout: r.stdout.toString(), stderr: r.stderr.toString() };
  }

  test("smoke: the binary beside shim/", () => {
    expect(smoke(exe, join(tmp, "cli", "shim"))).toEqual({ code: 0, out: expect.stringContaining(`smoke: OK (intake ${CLI_VERSION}`) });
  }, 60_000);

  test("smoke: the component's bundle layout; a missing script fails it", () => {
    const contents = join(tmp, "x.component", "Contents");
    const program = join(contents, "Helpers", "intake");
    const shim = join(contents, "Resources", "intake", "shim");
    mkdirSync(dirname(program), { recursive: true });
    cpSync(exe, program);
    copyShim(shim);
    expect(smoke(program, shim)).toEqual({ code: 0, out: expect.stringContaining("smoke: OK") });
    rmSync(join(shim, "tag_io.py"));
    expect(smoke(program, shim)).toEqual({ code: 1, out: expect.stringContaining("tag_io_unavailable") });
  }, 60_000);

  test("without the scripts: shim_unavailable and tag_io_unavailable, with the compiled build's hint", () => {
    const root = join(tmp, "income", "release");
    cpSync(join(FIXTURES, "income", "downloads", "Aes Dana [2012] Pollen (Ultimae Records; inre042)"), root, { recursive: true });
    const env = { INTAKE_SHIM_DIR: join(tmp, "no-shim"), INTAKE_PYTHON: "/usr/bin/false" };
    expect(cli(["resolve", root, "--json"], { env }).code).toBe(0);

    const identified = cli(["identify", root], { env });
    expect(identified.code).toBe(0);
    expect(JSON.parse(identified.stdout)[0].issues).toEqual(["shim_unavailable"]);
    expect(identified.stderr).toContain(`shim_unavailable; check Intake's requirements`);
    expect(identified.stderr).toContain(join(tmp, "no-shim"));
    expect(identified.stderr).not.toContain("INTAKE_BEETS_SHIM");

    const tags = JSON.parse(cli(["tags", root, "--offline", "--json"], { env }).stdout);
    expect(tags.errors).toEqual([{ code: "E_TAG_WRITER", msg: expect.stringContaining("tag_io_unavailable: no helper script"), path: root }]);
    expect(tags.errors[0].msg).toContain("check Intake's requirements");
  }, 60_000);

  test("reads no .env and no bunfig.toml from the working directory", () => {
    const cwd = join(tmp, "cwd");
    mkdirSync(cwd);
    writeFileSync(join(cwd, "bunfig.toml"), 'preload = ["./no-such-file.ts"]\n');
    writeFileSync(join(cwd, ".env"), `INTAKE_RULES_DIR=${join(FIXTURES, "rules")}\n`);
    expect(cli(["version", "--json"], { cwd }).code).toBe(0);
    expect(JSON.parse(cli(["income", "--json"], { cwd }).stdout).errors[0].code).toBe("E_NO_RULES");
  });

  test("a wrong call of compile.ts is a usage error", () => {
    for (const args of [[], [join(tmp, "x"), "ppc"], [join(tmp, "x"), "arm64", "extra"]]) {
      const r = Bun.spawnSync([process.execPath, "run", join(PKG, "scripts", "compile.ts"), ...args], { cwd: tmp });
      expect(r.exitCode).toBe(2);
    }
    expect(existsSync(join(tmp, "x"))).toBe(false);
  });
});
