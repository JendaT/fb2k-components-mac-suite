// Test-run isolation (bunfig.toml preload): every test, and every CLI child a
// test spawns with `env: { ...process.env }`, uses a fresh temp cache dir
// instead of ~/.cache/intake, and a Discogs token file path and a config.toml
// path that do not exist instead of ~/.config/intake/discogs_token and
// ~/.config/intake/config.toml (never read in tests), and no developer
// commands. The dir is removed when the run ends.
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
process.env.INTAKE_CONFIG_FILE = join(dir, "no-config.toml");
// The developer switch (cli.ts DEV_COMMANDS) off, whatever the shell has:
// tests that want it set it on their CLI child.
delete process.env.INTAKE_DEV_COMMANDS;

// A preload's afterAll runs once, after the last test file.
afterAll(() => {
  rmSync(dir, { recursive: true, force: true });
});
