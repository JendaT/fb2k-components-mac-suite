// E_NO_RULES (doc 03 "Error surfaces"; amendment 005 item 3): from every
// command that reports it, the entry names the rules folder in use and what
// is in it.

import { afterAll, beforeAll, expect, test } from "bun:test";
import { mkdirSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { childEnv, runCli, setupWorld, type SetupWorld } from "./setup-helpers.ts";

let w: SetupWorld;
beforeAll(() => {
  w = setupWorld();
});
afterAll(() => w.remove());

interface Entry {
  code: string;
  msg: string;
  path: string | null;
  path_exists: boolean;
  found: string[];
}

/** The one E_NO_RULES entry of a call; exit 2 and data null. */
function noRules(args: string[], env: Record<string, string> = {}, cwd?: string): Omit<Entry, "code" | "msg"> {
  const r = runCli([...args, "--json"], childEnv(w.dir, env), cwd);
  expect({ args, code: r.code }).toEqual({ args, code: 2 });
  const envelope = r.json() as { ok: boolean; data: unknown; errors: Entry[] };
  expect(envelope).toMatchObject({ ok: false, data: null });
  expect(envelope.errors.map((e) => e.code)).toEqual(["E_NO_RULES"]);
  const { code: _c, msg, ...members } = envelope.errors[0]!;
  expect(msg).not.toBe("");
  return members;
}

const READING = [["status"], ["income"], ["scan", "--all"]];

test("no rules folder configured: path null, on every command that needs one", () => {
  const calls = [
    ...READING,
    ["assign", w.dir],
    ["collections"],
    ["bootstrap", "--tree", w.dir],
    ["tag-apply", "itk_00000000", "--all-better", "--remember-artist"],
  ];
  for (const args of calls) expect(noRules(args)).toEqual({ path: null, path_exists: false, found: [] });
});

test("a rules folder that does not exist, or is a file", () => {
  const missing = join(w.dir, "missing");
  const file = w.file("a-file");
  for (const args of READING) {
    expect(noRules(args, { INTAKE_RULES_DIR: missing })).toEqual({ path: missing, path_exists: false, found: [] });
    expect(noRules(args, { INTAKE_RULES_DIR: file })).toEqual({ path: file, path_exists: false, found: [] });
  }
});

test("found: the five files, in the contract's order, whatever kind of entry; nothing else", () => {
  const rules = w.mkdir("rules");
  const at = (env: Record<string, string> = { INTAKE_RULES_DIR: rules }) => noRules(["status"], env);
  expect(at()).toEqual({ path: rules, path_exists: true, found: [] });

  writeFileSync(join(rules, "label-map.yaml"), "");
  writeFileSync(join(rules, "overrides.log.yaml"), "");
  mkdirSync(join(rules, "styles.yaml"));
  expect(at().found).toEqual(["styles.yaml", "label-map.yaml"]);

  symlinkSync("/nonexistent/target", join(rules, "income.yaml"));
  writeFileSync(join(rules, "structure.yaml"), "");
  writeFileSync(join(rules, "genre-map.yaml"), "");
  expect(at()).toEqual({
    path: rules,
    path_exists: true,
    found: ["income.yaml", "structure.yaml", "styles.yaml", "genre-map.yaml", "label-map.yaml"],
  });

  symlinkSync(rules, join(w.dir, "rules-link"));
  expect(at({ INTAKE_RULES_DIR: join(w.dir, "rules-link") })).toMatchObject({ path: join(w.dir, "rules-link"), path_exists: true });
});

test("an income.yaml without a usable folder is E_NO_RULES; a broken one is E_BAD_RULES", () => {
  const rules = w.mkdir("empty-income");
  const env = { INTAKE_RULES_DIR: rules };
  for (const text of ["", "income: []\n", "income:\n  - name: x\n", "other: 1\n"]) {
    writeFileSync(join(rules, "income.yaml"), text);
    for (const args of READING) expect(noRules(args, env)).toEqual({ path: rules, path_exists: true, found: ["income.yaml"] });
  }
  writeFileSync(join(rules, "income.yaml"), "income: [\n");
  const r = runCli(["status", "--json"], childEnv(w.dir, env)).json();
  expect(r.errors.map((e: { code: string }) => e.code)).toEqual(["E_BAD_RULES"]);
  expect(r.errors[0]).not.toHaveProperty("found");
});

test("path: INTAKE_RULES_DIR made absolute, else config.toml's rules_dir", () => {
  const rules = w.mkdir("toml-rules");
  const config = w.file("config.toml", `rules_dir = "${rules}"\n`);
  expect(noRules(["status"], { INTAKE_CONFIG_FILE: config })).toEqual({ path: rules, path_exists: true, found: [] });
  expect(noRules(["status"], { INTAKE_CONFIG_FILE: config, INTAKE_RULES_DIR: "relative/rules" }, w.dir)).toEqual({
    path: join(w.dir, "relative", "rules"), path_exists: false, found: [],
  });
});

test("a config.toml that cannot be used is E_BAD_RULES naming it, not a missing configuration", () => {
  const rules = w.mkdir("toml-ok");
  for (const text of [`rules_dir = "${rules}\n`, "rules_dir = 3\n"]) {
    const config = w.file("broken.toml", text);
    const env = childEnv(w.dir, { INTAKE_CONFIG_FILE: config });
    for (const args of [["status"], ["collections"], ["propose", "--all-resolved"]]) {
      expect(runCli([...args, "--json"], env).json()).toMatchObject({ data: null, errors: [{ code: "E_BAD_RULES", path: config }] });
    }
    // What needs nothing of it still works.
    expect(runCli(["version", "--json"], env).code).toBe(0);
    expect(runCli(["doctor", "--json"], { ...env, INTAKE_PYTHON: "/nonexistent/python" }).code).toBe(0);
    const spec = w.file("spec.json", "{}");
    expect(runCli(["init", "--rules-dir", join(w.dir, "new"), "--spec", spec, "--json"], env).json().errors[0].code).toBe("E_BAD_ARGS");
    expect(runCli(["status", "--json"], { ...env, INTAKE_RULES_DIR: rules }).json().errors[0].code).toBe("E_NO_RULES");
  }
});

test("for a person: the message says so when no folder is configured", () => {
  const r = runCli(["status"], childEnv(w.dir));
  expect(r.code).toBe(2);
  expect(r.stderr).toBe("error E_NO_RULES: no income folders configured: no rules folder is configured (INTAKE_RULES_DIR or ~/.config/intake/config.toml)\n");
});
