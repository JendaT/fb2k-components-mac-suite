// The tag commands in the command surface (amendment 004, CLI 0.4.0):
// `tags` and `tag-apply` are dispatched and listed in `version`'s
// `commands` (after the doc 03 v1.2 commands), and the former
// developer switch INTAKE_DEV_COMMANDS changes nothing: it is not read.
// Through the real entrypoint; no rules dir is needed (nothing here gets
// past argument checks).

import { describe, expect, test } from "bun:test";
import { join } from "node:path";
import { isolatedEnv } from "./helpers.ts";

const CLI = join(import.meta.dir, "..", "src", "cli.ts");
const MBID = "1b2c3d4e-5f60-4a7b-8c9d-0e1f2a3b4c5d";

const V12 = [
  "scan", "resolve", "identify", "assign", "propose", "approve", "reject", "execute", "gc",
  "status", "collections", "income", "version", "bootstrap",
];

function cliEnv(extra: Record<string, string> = {}): Record<string, string> {
  return { PATH: process.env.PATH ?? "", HOME: process.env.HOME ?? "", INTAKE_RULES_DIR: "/nonexistent/rules", ...isolatedEnv(), ...extra };
}

function runCli(args: string[], env: Record<string, string>) {
  const proc = Bun.spawnSync([process.execPath, "run", CLI, ...args], { env, stdout: "pipe", stderr: "pipe" });
  return { code: proc.exitCode, stdout: proc.stdout.toString() };
}

const versionCommands = (env: Record<string, string>) => JSON.parse(runCli(["version", "--json"], env).stdout).data.commands as string[];

describe("tags and tag-apply in the command surface", () => {
  test("listed in version.commands, whatever INTAKE_DEV_COMMANDS says", () => {
    const switches: Record<string, string>[] = [{}, { INTAKE_DEV_COMMANDS: "" }, { INTAKE_DEV_COMMANDS: "tags" }, { INTAKE_DEV_COMMANDS: "other" }];
    for (const extra of switches) {
      expect(versionCommands(cliEnv(extra))).toEqual([...V12, "tags", "tag-apply", "init", "doctor"]);
    }
  });

  test("dispatched without any switch: no arguments is their usage (E_BAD_ARGS), not an unknown command", () => {
    const env = cliEnv();
    const t = runCli(["tags", "--json"], env);
    expect(t.code).toBe(2);
    expect(JSON.parse(t.stdout).errors[0].msg).toMatch(/^usage: intake tags/);
    const a = runCli(["tag-apply", "--json"], env);
    expect(a.code).toBe(2);
    expect(JSON.parse(a.stdout).errors[0].msg).toMatch(/^usage: intake tag-apply/);
  });

  test("their options: a repeated or missing value is E_BAD_ARGS before dispatch", () => {
    const env = cliEnv();
    const twice = JSON.parse(runCli(["tags", "--mb", MBID, "--mb", MBID, "x", "--json"], env).stdout);
    expect(twice.errors).toEqual([{ code: "E_BAD_ARGS", msg: "--mb given twice", path: null }]);
    const missing = JSON.parse(runCli(["tags", "--release-dir", "--json"], env).stdout);
    expect(missing.errors).toEqual([{ code: "E_BAD_ARGS", msg: "--release-dir needs an argument", path: null }]);
    for (const opt of ["--choices", "--fields", "--undo", "--files-from"]) {
      const r = JSON.parse(runCli(["tag-apply", "itk_00000000", opt, "--json"], env).stdout);
      expect(r.errors).toEqual([{ code: "E_BAD_ARGS", msg: `${opt} needs an argument`, path: null }]);
    }
    const choicesTwice = JSON.parse(runCli(["tag-apply", "x", "--choices", "a", "--choices", "b", "--json"], env).stdout);
    expect(choicesTwice.errors).toEqual([{ code: "E_BAD_ARGS", msg: "--choices given twice", path: null }]);
    const fromTwice = JSON.parse(runCli(["tag-apply", "x", "--all-better", "--files-from", "income", "--files-from", "library", "--json"], env).stdout);
    expect(fromTwice.errors).toEqual([{ code: "E_BAD_ARGS", msg: "--files-from given twice", path: null }]);
  });
});
