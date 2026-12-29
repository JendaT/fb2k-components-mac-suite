// The Python interpreter rule (src/python.ts) used by the beets shim and
// tag_io: INTAKE_PYTHON, then config.toml `python`, then `beet`'s shebang
// interpreter (PATH, then the Homebrew dirs), then python3. Fake `beet` files
// and config files in a temp dir only; the real ~/.config/intake is never
// read (every call names its config file or INTAKE_CONFIG_FILE).

import { afterAll, beforeAll, expect, test } from "bun:test";
import { chmodSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import { configFile, rulesDir, RulesError } from "../src/config.ts";
import { shimCommand } from "../src/providers.ts";
import { BEET_EXTRA_DIRS, findBeet, pythonInterpreter } from "../src/python.ts";

const SHIM = join(import.meta.dir, "..", "shim", "beets_identify.py");

let tmp: string;
let n = 0;
let noConfig: string;

beforeAll(() => {
  tmp = mkdtempSync(join(tmpdir(), "intake-interp-"));
  noConfig = join(tmp, "no-config.toml");
});

afterAll(() => {
  rmSync(tmp, { recursive: true, force: true });
});

/** A fresh dir holding executables `files` (name -> content); returns the dir. */
function binDir(files: Record<string, string>): string {
  const dir = join(tmp, `bin${n++}`);
  mkdirSync(dir);
  for (const [name, content] of Object.entries(files)) {
    writeFileSync(join(dir, name), content);
    chmodSync(join(dir, name), 0o755);
  }
  return dir;
}

/** A config.toml with `content`; returns its path. */
function config(content: string): string {
  const p = join(tmp, `config${n++}.toml`);
  writeFileSync(p, content);
  return p;
}

const BEET = (python: string) => ({ beet: `#!${python}\nimport sys\n` });

test("the Homebrew dirs are searched after PATH, /opt/homebrew/bin first", () => {
  expect(BEET_EXTRA_DIRS).toEqual(["/opt/homebrew/bin", "/usr/local/bin"]);
});

test("1. INTAKE_PYTHON wins over config.toml and beet", () => {
  const cfg = config('python = "/cfg/python3.11"\n');
  const path = binDir(BEET("/beet/python3.10"));
  expect(pythonInterpreter({ INTAKE_PYTHON: "/env/python3.12", PATH: path }, { configFile: cfg, extraDirs: [] })).toBe(
    "/env/python3.12",
  );
  // Empty or blank counts as unset.
  expect(pythonInterpreter({ INTAKE_PYTHON: "  ", PATH: path }, { configFile: cfg, extraDirs: [] })).toBe("/cfg/python3.11");
});

test("2. config.toml python wins over beet; ~/ is expanded", () => {
  const path = binDir(BEET("/beet/python3.10"));
  const opts = (content: string) => ({ configFile: config(content), extraDirs: [] });
  expect(pythonInterpreter({ PATH: path }, opts('rules_dir = "/r"\npython = "/cfg/python3.11"\n'))).toBe("/cfg/python3.11");
  expect(pythonInterpreter({ PATH: path }, opts('python = "~/venvs/beets/bin/python"\n'))).toBe(
    join(homedir(), "venvs/beets/bin/python"),
  );
  // Unset or empty: on to beet.
  for (const content of ['rules_dir = "/r"\n', 'python = ""\n']) {
    expect(pythonInterpreter({ PATH: path }, opts(content))).toBe("/beet/python3.10");
  }
  // Not a string or not TOML: refused, never another Python without a word.
  for (const content of ["python = 3\n", "python = [\n"]) {
    const o = opts(content);
    expect(() => pythonInterpreter({ PATH: path }, o)).toThrow(RulesError);
    expect(pythonInterpreter({ INTAKE_PYTHON: "/env/python3", PATH: path }, o)).toBe("/env/python3");
  }
});

test("2. the config file comes from INTAKE_CONFIG_FILE when not passed", () => {
  const cfg = config('python = "/cfg/python3.9"\n');
  expect(configFile({ INTAKE_CONFIG_FILE: cfg })).toBe(cfg);
  expect(pythonInterpreter({ INTAKE_CONFIG_FILE: cfg }, { extraDirs: [] })).toBe("/cfg/python3.9");
  expect(shimCommand({ INTAKE_CONFIG_FILE: cfg }, { extraDirs: [] })).toEqual(["/cfg/python3.9", SHIM]);
});

test("rulesDir reads rules_dir from the same config file", () => {
  const cfg = config('rules_dir = "/synthetic/rules"\npython = "/cfg/python3"\n');
  const prev = { rules: process.env.INTAKE_RULES_DIR, config: process.env.INTAKE_CONFIG_FILE };
  try {
    delete process.env.INTAKE_RULES_DIR;
    process.env.INTAKE_CONFIG_FILE = cfg;
    expect(rulesDir()).toBe("/synthetic/rules");
    process.env.INTAKE_CONFIG_FILE = noConfig;
    expect(rulesDir()).toBeNull();
  } finally {
    if (prev.rules === undefined) delete process.env.INTAKE_RULES_DIR;
    else process.env.INTAKE_RULES_DIR = prev.rules;
    process.env.INTAKE_CONFIG_FILE = prev.config;
  }
});

test("3. beet's shebang interpreter; 4. python3 without one", () => {
  const opts = { configFile: noConfig, extraDirs: [] };
  expect(pythonInterpreter({ PATH: binDir(BEET("/beet/python3.10")) }, opts)).toBe("/beet/python3.10");
  expect(pythonInterpreter({ PATH: binDir({ beet: "#!/bin/sh\nexec x\n" }) }, opts)).toBe("python3");
  expect(pythonInterpreter({ PATH: binDir({}) }, opts)).toBe("python3");
  expect(pythonInterpreter({}, opts)).toBe("python3");
});

test("3. a bare PATH still finds beet in the Homebrew dirs", () => {
  // As a Finder-launched foobar2000 has it: no Homebrew dir on PATH.
  const homebrew = binDir(BEET("/opt/homebrew/opt/python@3.10/bin/python3.10"));
  const bare = { PATH: "/usr/bin:/bin:/usr/sbin:/sbin" };
  expect(findBeet(bare, [])).toBeNull();
  expect(findBeet(bare, [homebrew])).toBe(join(homebrew, "beet"));
  expect(pythonInterpreter(bare, { configFile: noConfig, extraDirs: [homebrew] })).toBe(
    "/opt/homebrew/opt/python@3.10/bin/python3.10",
  );
  // No PATH at all: the extra dirs alone; the second one when the first has no beet.
  const usrLocal = binDir(BEET("/usr/local/opt/python@3.11/bin/python3.11"));
  expect(pythonInterpreter({}, { configFile: noConfig, extraDirs: [binDir({}), usrLocal] })).toBe(
    "/usr/local/opt/python@3.11/bin/python3.11",
  );
  // PATH's beet comes first.
  const onPath = binDir(BEET("/path/python3.12"));
  expect(pythonInterpreter({ PATH: onPath }, { configFile: noConfig, extraDirs: [homebrew] })).toBe("/path/python3.12");
});

test("3. an env shebang's bare name is resolved in the same dirs as beet", () => {
  const homebrew = binDir({ beet: "#!/usr/bin/env python3.10\n", "python3.10": "#!/bin/sh\n" });
  const bare = { PATH: "/usr/bin:/bin" };
  expect(pythonInterpreter(bare, { configFile: noConfig, extraDirs: [homebrew] })).toBe(join(homebrew, "python3.10"));
  // Not found anywhere: the bare name, looked up on PATH at spawn.
  const lone = binDir({ beet: "#!/usr/bin/env python3.99\n" });
  expect(pythonInterpreter(bare, { configFile: noConfig, extraDirs: [lone] })).toBe("python3.99");
});

test("the shim follows the rule; INTAKE_BEETS_SHIM still wins as a full command", () => {
  const cfg = config('python = "/cfg/python3.11"\n');
  const path = binDir(BEET("/beet/python3.10"));
  expect(shimCommand({ PATH: path, INTAKE_PYTHON: "/env/python3.12" }, { configFile: cfg, extraDirs: [] })).toEqual([
    "/env/python3.12",
    SHIM,
  ]);
  expect(shimCommand({ PATH: path }, { configFile: cfg, extraDirs: [] })).toEqual(["/cfg/python3.11", SHIM]);
  expect(
    shimCommand(
      { PATH: path, INTAKE_PYTHON: "/env/python3.12", INTAKE_BEETS_SHIM: "/x/python3.9 /y/shim.py" },
      { configFile: cfg, extraDirs: [] },
    ),
  ).toEqual(["/x/python3.9", "/y/shim.py"]);
});
