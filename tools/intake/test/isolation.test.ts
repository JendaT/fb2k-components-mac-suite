// Test-run isolation (bunfig.toml preload, test/preload.ts): the suite runs
// against a fresh temp cache dir, never ~/.cache/intake, and never reads
// ~/.config/intake/discogs_token.

import { expect, test } from "bun:test";
import { existsSync, statSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { basename, dirname, join } from "node:path";
import { discogsTokenFile } from "../src/discogs.ts";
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

test("the Discogs token file path points at a file that does not exist, inside the temp dir", () => {
  const file = process.env.INTAKE_DISCOGS_TOKEN_FILE;
  expect(file).toBe(join(process.env.INTAKE_CACHE_DIR!, "no-discogs-token"));
  expect(existsSync(file!)).toBe(false);
  expect(discogsTokenFile()).toBe(file!);
  expect(isolatedEnv().INTAKE_DISCOGS_TOKEN_FILE).toBe(file!);
});
