// The developer switch (cli.ts DEV_COMMANDS, tag plan "Contract timing"):
// `tags` is dispatched, and listed in `version`'s `commands`, only while
// INTAKE_DEV_COMMANDS (a comma list) names it; without it, it is an unknown
// command exactly as before. Through the real entrypoint; no rules dir is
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
  test("without INTAKE_DEV_COMMANDS, tags is an unknown command and not in version.commands", () => {
    const env = cliEnv({});
    const r = runCli(["tags", "itk_00000000", "--json"], env);
    expect(r.code).toBe(2);
    expect(JSON.parse(r.stdout).errors).toEqual([{ code: "E_BAD_ARGS", msg: "unknown command: tags", path: null }]);
    expect(versionCommands(env)).not.toContain("tags");
    for (const value of ["", "tagsx", "tag", "TAGS"]) expect(versionCommands(cliEnv({ INTAKE_DEV_COMMANDS: value }))).not.toContain("tags");
  });

  test("with it, tags is dispatched and listed last in version.commands", () => {
    const plain = versionCommands(cliEnv({}));
    for (const value of ["tags", " other , tags "]) {
      const env = cliEnv({ INTAKE_DEV_COMMANDS: value });
      const commands = versionCommands(env);
      expect(commands).toEqual([...plain, "tags"]);
      const r = runCli(["tags", "--json"], env);
      expect(r.code).toBe(2);
      expect(JSON.parse(r.stdout).errors[0].msg).toMatch(/^usage: intake tags/);
    }
  });

  test("tags' options: a repeated or missing value is E_BAD_ARGS before dispatch", () => {
    const env = cliEnv({ INTAKE_DEV_COMMANDS: "tags" });
    const twice = JSON.parse(runCli(["tags", "--mb", MBID, "--mb", MBID, "x", "--json"], env).stdout);
    expect(twice.errors).toEqual([{ code: "E_BAD_ARGS", msg: "--mb given twice", path: null }]);
    const missing = JSON.parse(runCli(["tags", "--release-dir", "--json"], env).stdout);
    expect(missing.errors).toEqual([{ code: "E_BAD_ARGS", msg: "--release-dir needs an argument", path: null }]);
  });
});
