// The developer switch (cli.ts DEV_COMMANDS, tag plan "Contract timing"):
// `tags` and `tag-apply` are dispatched, and listed in `version`'s
// `commands`, only while INTAKE_DEV_COMMANDS (a comma list) names the value
// `tags`; without it, they are unknown commands exactly as before. Through the real entrypoint; no rules dir is
// needed (nothing here gets past argument checks).

import { describe, expect, test } from "bun:test";
import { join } from "node:path";
import { isolatedEnv } from "./helpers.ts";

const CLI = join(import.meta.dir, "..", "src", "cli.ts");
const MBID = "1b2c3d4e-5f60-4a7b-8c9d-0e1f2a3b4c5d";

function cliEnv(extra: Record<string, string>): Record<string, string> {
  return { PATH: process.env.PATH ?? "", HOME: process.env.HOME ?? "", INTAKE_RULES_DIR: "/nonexistent/rules", ...isolatedEnv(), ...extra };
}

function runCli(args: string[], env: Record<string, string>) {
  const proc = Bun.spawnSync([process.execPath, "run", CLI, ...args], { env, stdout: "pipe", stderr: "pipe" });
  return { code: proc.exitCode, stdout: proc.stdout.toString() };
}

const versionCommands = (env: Record<string, string>) => JSON.parse(runCli(["version", "--json"], env).stdout).data.commands as string[];

describe("developer switch", () => {
  test("without INTAKE_DEV_COMMANDS, tags and tag-apply are unknown commands and not in version.commands", () => {
    const env = cliEnv({});
    for (const cmd of ["tags", "tag-apply"]) {
      const r = runCli([cmd, "itk_00000000", "--json"], env);
      expect(r.code).toBe(2);
      expect(JSON.parse(r.stdout).errors).toEqual([{ code: "E_BAD_ARGS", msg: `unknown command: ${cmd}`, path: null }]);
    }
    expect(versionCommands(env)).not.toContain("tags");
    expect(versionCommands(env)).not.toContain("tag-apply");
    for (const value of ["", "tagsx", "tag", "TAGS", "tag-apply"]) {
      const commands = versionCommands(cliEnv({ INTAKE_DEV_COMMANDS: value }));
      expect(commands).not.toContain("tags");
      expect(commands).not.toContain("tag-apply");
    }
  });

  test("with it, tags and tag-apply are dispatched and listed last in version.commands", () => {
    const plain = versionCommands(cliEnv({}));
    for (const value of ["tags", " other , tags "]) {
      const env = cliEnv({ INTAKE_DEV_COMMANDS: value });
      const commands = versionCommands(env);
      expect(commands).toEqual([...plain, "tags", "tag-apply"]);
      const r = runCli(["tags", "--json"], env);
      expect(r.code).toBe(2);
      expect(JSON.parse(r.stdout).errors[0].msg).toMatch(/^usage: intake tags/);
      const a = runCli(["tag-apply", "--json"], env);
      expect(a.code).toBe(2);
      expect(JSON.parse(a.stdout).errors[0].msg).toMatch(/^usage: intake tag-apply/);
    }
  });

  test("tags' and tag-apply's options: a repeated or missing value is E_BAD_ARGS before dispatch", () => {
    const env = cliEnv({ INTAKE_DEV_COMMANDS: "tags" });
    const twice = JSON.parse(runCli(["tags", "--mb", MBID, "--mb", MBID, "x", "--json"], env).stdout);
    expect(twice.errors).toEqual([{ code: "E_BAD_ARGS", msg: "--mb given twice", path: null }]);
    const missing = JSON.parse(runCli(["tags", "--release-dir", "--json"], env).stdout);
    expect(missing.errors).toEqual([{ code: "E_BAD_ARGS", msg: "--release-dir needs an argument", path: null }]);
    for (const opt of ["--choices", "--fields", "--undo"]) {
      const r = JSON.parse(runCli(["tag-apply", "itk_00000000", opt, "--json"], env).stdout);
      expect(r.errors).toEqual([{ code: "E_BAD_ARGS", msg: `${opt} needs an argument`, path: null }]);
    }
    const choicesTwice = JSON.parse(runCli(["tag-apply", "x", "--choices", "a", "--choices", "b", "--json"], env).stdout);
    expect(choicesTwice.errors).toEqual([{ code: "E_BAD_ARGS", msg: "--choices given twice", path: null }]);
  });
});
