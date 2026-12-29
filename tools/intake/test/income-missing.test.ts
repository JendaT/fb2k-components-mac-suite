// An income folder that is not there (a share that is not mounted) must not
// look like an empty queue: a person gets a notice, and an unknown id says
// which folder could not be searched. The JSON envelope has the same shape.

import { afterAll, beforeAll, expect, test } from "bun:test";
import { rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { setupBench, type Bench } from "./place-helpers.ts";
import { childEnv, runCli } from "./setup-helpers.ts";

let b: Bench;
const away = () => join(b.dir, "share", "income");
const run = (...args: string[]) => runCli(args, childEnv(b.dir, { INTAKE_RULES_DIR: b.rules }));

beforeAll(() => {
  b = setupBench();
  writeFileSync(join(b.rules, "income.yaml"), `income:\n  - { name: inbox, path: ${b.income} }\n  - { name: nas, path: ${away()} }\n`);
});
afterAll(() => rmSync(b.dir, { recursive: true, force: true }));

test("status and the all-roots forms say which income folder is not available", () => {
  for (const args of [["status"], ["propose", "--all-resolved"], ["execute", "--approved"], ["execute", "--resume"], ["gc", "--all"]]) {
    const human = run(...args);
    expect({ args, code: human.code }).toEqual({ args, code: 0 });
    expect(human.stderr).toBe(`notice: income folder nas is not available: ${away()}\n`);
    const json = run(...args, "--json");
    expect(json.json()).toEqual({ ok: true, data: [], errors: [] });
    expect(json.stderr).toBe("");
  }
});

test("an unknown id names the folder that could not be searched", () => {
  for (const cmd of ["approve", "identify", "gc"]) {
    const { errors } = run(cmd, "itk_00000000", "--json").json();
    expect(errors).toEqual([
      { code: "E_NOT_FOUND", msg: `no sidecar with id itk_00000000; income folder nas is not available: ${away()}`, path: null },
    ]);
  }
});
