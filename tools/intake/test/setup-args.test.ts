// Arguments of the setup commands (doc 03 "Setup commands", Arguments;
// src/setupargs.ts): only their own options and --json, everything else
// E_BAD_ARGS with an envelope. The other commands' parser is unchanged.

import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { parseSetupArgs, type SetupCommand } from "../src/setupargs.ts";
import { childEnv, runCli, setupWorld, tree, type SetupWorld } from "./setup-helpers.ts";

const messages = (cmd: SetupCommand, ...argv: string[]) => parseSetupArgs(cmd, argv).errors.map((e) => e.msg);

describe("parseSetupArgs", () => {
  test("each command's own options", () => {
    expect(parseSetupArgs("init", ["--rules-dir", "/r", "--spec", "s.json", "--dry-run", "--json"])).toEqual({
      opts: { json: true, dryRun: true, force: false, rulesDir: "/r", spec: "s.json", out: null, trees: [] },
      errors: [],
    });
    expect(
      parseSetupArgs("bootstrap", ["--tree", "/a", "--tree", "/b", "--prior-weight", "0.3", "--out", "o", "--force", "--dry-run", "--json"]),
    ).toEqual({
      opts: {
        json: true, dryRun: true, force: true, rulesDir: null, spec: null, out: "o",
        trees: [{ path: "/a", weight: 1 }, { path: "/b", weight: 0.3 }],
      },
      errors: [],
    });
    expect(parseSetupArgs("doctor", ["--dry-run", "--json"]).errors).toEqual([]);
    expect(parseSetupArgs("doctor", []).opts.json).toBe(false);
  });

  test("a positional argument, an unknown option and another command's option are refused", () => {
    const refused: [SetupCommand, string[]][] = [
      ["init", ["extra"]], ["init", ["--force"]], ["init", ["--out", "/x"]], ["init", ["--tree", "/x"]], ["init", ["--rules-dir=/x"]], ["init", ["-h"]],
      ["bootstrap", ["extra"]], ["bootstrap", ["--offline"]], ["bootstrap", ["--all"]], ["bootstrap", ["--progress", "f"]], ["bootstrap", ["--spec", "s"]],
      ["doctor", ["extra"]], ["doctor", ["--force"]], ["doctor", ["--tree", "/x"]], ["doctor", ["--mb", "x"]], ["doctor", [""]],
    ];
    for (const [cmd, argv] of refused) {
      const { errors } = parseSetupArgs(cmd, argv);
      expect({ cmd, argv, n: errors.length > 0 }).toEqual({ cmd, argv, n: true });
      for (const e of errors) expect(e).toMatchObject({ code: "E_BAD_ARGS", path: null });
      expect(errors[0]!.msg).toContain(cmd);
    }
  });

  test("a value option without a value, with an option in its place, or given twice is refused", () => {
    expect(messages("init", "--rules-dir")).toEqual(["--rules-dir needs an argument"]);
    expect(messages("init", "--rules-dir", "")).toEqual(["--rules-dir needs an argument"]);
    expect(messages("init", "--spec", "--rules-dir", "/r")).toEqual(["--spec needs an argument"]);
    expect(messages("init", "--spec", "a", "--spec", "b")).toEqual(["--spec given twice"]);
    expect(messages("bootstrap", "--out", "a", "--out", "b")).toEqual(["--out given twice"]);
    expect(messages("bootstrap", "--tree")).toEqual(["--tree needs an argument"]);
    const swallowed = parseSetupArgs("bootstrap", ["--tree", "--json"]);
    expect(swallowed.errors.map((e) => e.msg)).toEqual(["--tree needs an argument"]);
    expect(swallowed.opts).toMatchObject({ json: true, trees: [] });
  });

  test("--prior-weight: after a tree, once per tree, a whole number above 0", () => {
    expect(messages("bootstrap", "--prior-weight", "1", "--tree", "/a")).toEqual(["--prior-weight must follow a --tree"]);
    expect(messages("bootstrap", "--tree", "/a", "--prior-weight", "1", "--prior-weight", "2")).toEqual(["--prior-weight given twice for --tree /a"]);
    expect(messages("bootstrap", "--tree", "/a", "--prior-weight")).toEqual(["--prior-weight needs an argument"]);
    expect(messages("bootstrap", "--tree", "/a", "--prior-weight", "1", "--tree", "/b", "--prior-weight", "2")).toEqual([]);
    for (const w of ["0", "-1", "2x", "x", "0x10", "Infinity", "NaN", "1e999", " 1", "1,5", ".", "0.004", "1e307"]) {
      expect(messages("bootstrap", "--tree", "/a", "--prior-weight", w)).toEqual([`--prior-weight must be a number above 0, got ${w}`]);
    }
    for (const [w, n] of [["1", 1], ["0.3", 0.3], [".5", 0.5], ["1e-1", 0.1]] as const) {
      expect(parseSetupArgs("bootstrap", ["--tree", "/a", "--prior-weight", w]).opts.trees).toEqual([{ path: "/a", weight: n }]);
    }
  });
});

describe("through the CLI", () => {
  let w: SetupWorld;
  beforeAll(() => {
    w = setupWorld();
  });
  afterAll(() => w.remove());
  const cli = (args: string[], env: Record<string, string> = {}) => runCli(args, childEnv(w.dir, env));

  test("refused arguments: exit 2, data null, one envelope; nothing is written", () => {
    const rules = w.mkdir("rules");
    const lib = w.mkdir("lib", "Some Folder", "Example Artist", "Example Artist [2001] Example");
    const calls = [
      ["init", "--force", "--json"],
      ["init", "stray", "--rules-dir", rules, "--spec", "s.json", "--json"],
      ["bootstrap", "--offline", "--tree", join3(lib), "--out", rules, "--json"],
      ["bootstrap", "stray", "--tree", join3(lib), "--out", rules, "--json"],
      ["bootstrap", "--tree", "--json"],
      ["bootstrap", "--json"],
      ["doctor", "--force", "--json"],
      ["doctor", "stray", "--json"],
      ["--json", "--offline", "doctor"], // before the command too
    ];
    for (const args of calls) {
      const r = cli(args);
      expect({ args, code: r.code }).toEqual({ args, code: 2 });
      expect(r.json()).toMatchObject({ ok: false, data: null });
      expect(r.json().errors[0].code).toBe("E_BAD_ARGS");
    }
    expect(tree(rules)).toEqual([]);
  });

  test("an option before the command counts as after it", () => {
    const r = cli(["--json", "--dry-run", "doctor"], { INTAKE_PYTHON: "/nonexistent/python" });
    expect(r.code).toBe(0);
    expect(r.json().ok).toBe(true);
  });

  test("the other commands still ignore what they do not know", () => {
    for (const args of [["version", "--force", "--offline", "stray", "--unknown", "--json"], ["version", "--rules-dir", "/x", "--spec", "y", "--json"]]) {
      const r = cli(args);
      expect({ args, code: r.code }).toEqual({ args, code: 0 });
    }
    // and --tree still takes the next argument whatever it is.
    expect(cli(["version", "--tree", "--json"]).stdout.startsWith('{"ok"')).toBe(false);
  });
});

/** `<tree>/<Collection>/<Artist>/<release>` -> `<tree>`. */
function join3(release: string): string {
  return release.split("/").slice(0, -3).join("/");
}
