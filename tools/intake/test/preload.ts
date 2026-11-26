// Test-run isolation (bunfig.toml preload): every test, and every CLI child a
// test spawns with `env: { ...process.env }`, uses a fresh temp cache dir
// instead of ~/.cache/intake, and a Discogs token file path that does not
// exist instead of ~/.config/intake/discogs_token (never read in tests). The
// dir is removed when the run ends.
//
// Bun.spawn without an `env` option passes the environment the test process
// started with, not process.env as changed here: a test that spawns the CLI
// passes `env` explicitly (helpers.ts isolatedEnv() for a hand-built one).

import { afterAll } from "bun:test";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const dir = mkdtempSync(join(tmpdir(), "intake-cache-"));
process.env.INTAKE_CACHE_DIR = dir;
process.env.INTAKE_DISCOGS_TOKEN_FILE = join(dir, "no-discogs-token");

// A preload's afterAll runs once, after the last test file.
afterAll(() => {
  rmSync(dir, { recursive: true, force: true });
});
