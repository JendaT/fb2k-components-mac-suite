// Test-run isolation (bunfig.toml preload, test/preload.ts): the suite runs
// against a fresh temp cache dir, never ~/.cache/intake.

import { expect, test } from "bun:test";
import { statSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { basename, dirname, join } from "node:path";
import { cacheDir } from "../src/providers.ts";
import { isolatedEnv } from "./helpers.ts";

test("the preload points INTAKE_CACHE_DIR at a fresh temp dir", () => {
  const dir = process.env.INTAKE_CACHE_DIR;
  expect(dir).toBeDefined();
  expect(dirname(dir!)).toBe(join(tmpdir()));
  expect(basename(dir!)).toMatch(/^intake-cache-/);
  expect(statSync(dir!).isDirectory()).toBe(true);
  expect(dir).not.toBe(join(homedir(), ".cache", "intake"));
});

test("cacheDir() and hand-built child envs use it", () => {
  expect(cacheDir()).toBe(process.env.INTAKE_CACHE_DIR!);
  expect(isolatedEnv().INTAKE_CACHE_DIR).toBe(process.env.INTAKE_CACHE_DIR!);
});
