// CLI surface tests through the real entrypoint: JSON envelope, exit codes,
// status summary shape per doc 03.

import { afterAll, beforeAll, expect, test } from "bun:test";
import { rmSync } from "node:fs";
import { join } from "node:path";
import { setupCorpus, type Corpus } from "./helpers.ts";

const CLI = join(import.meta.dir, "..", "src", "cli.ts");

let corpus: Corpus;

function run(args: string[]): { code: number; stdout: string; stderr: string } {
  const proc = Bun.spawnSync(["bun", "run", CLI, ...args], {
    env: { ...process.env, INTAKE_RULES_DIR: corpus.rules },
  });
  return { code: proc.exitCode, stdout: proc.stdout.toString(), stderr: proc.stderr.toString() };
}

beforeAll(() => {
  corpus = setupCorpus();
});

afterAll(() => {
  rmSync(corpus.dir, { recursive: true, force: true });
});

test("version --json returns {cli, schema, engine, commands, features} in an envelope", () => {
  const r = run(["version", "--json"]);
  expect(r.code).toBe(0);
  const env = JSON.parse(r.stdout);
  expect(env).toEqual({
    ok: true,
    data: { cli: "0.6.0", schema: 1, engine: "0.2.0", commands: expect.any(Array), features: ["bootstrap-safe"] },
    errors: [],
  });
});

test("unknown command exits 2 with E_BAD_ARGS envelope", () => {
  const r = run(["frobnicate", "--json"]);
  expect(r.code).toBe(2);
  const env = JSON.parse(r.stdout);
  expect(env.ok).toBe(false);
  expect(env.errors[0].code).toBe("E_BAD_ARGS");
});

test("resolve on a missing path exits 2 with E_NOT_FOUND", () => {
  const r = run(["resolve", "/nonexistent/nowhere", "--json"]);
  expect(r.code).toBe(2);
  expect(JSON.parse(r.stdout).errors[0].code).toBe("E_NOT_FOUND");
});

test("scan of unknown income exits 2; missing rules dir raises E_NO_RULES", () => {
  expect(JSON.parse(run(["scan", "nope", "--json"]).stdout).errors[0].code).toBe("E_NOT_FOUND");
  const proc = Bun.spawnSync(["bun", "run", CLI, "status", "--json"], {
    env: { ...process.env, INTAKE_RULES_DIR: "/nonexistent/rules" },
  });
  expect(proc.exitCode).toBe(2);
  expect(JSON.parse(proc.stdout.toString()).errors[0].code).toBe("E_NO_RULES");
});

test("scan + status --json round trip with doc 03 summary shape", () => {
  const scan = run(["scan", "--all", "--json"]);
  expect(scan.code).toBe(0);
  const scanEnv = JSON.parse(scan.stdout);
  expect(scanEnv.ok).toBe(true);

  const status = run(["status", "--json"]);
  expect(status.code).toBe(0);
  const env = JSON.parse(status.stdout);
  expect(env.ok).toBe(true);
  expect(Array.isArray(env.data)).toBe(true);
  expect(env.data.length).toBe(22);
  for (const s of env.data) {
    // No `tags` key: it appears only on a root with stored tag choices (tag plan, developer switch).
    // Amendment 004 item 20 adds identification, quality and review_signals, and
    // placement_blocker only on a root that cannot be placed.
    const keys = Object.keys(s).filter((k) => k !== "placement_blocker").sort();
    expect(keys).toEqual([
      "cluster", "id", "identification", "needs_review", "placed", "proposal", "quality", "review_signals", "root_path",
      "status",
    ]);
    expect(s.id).toMatch(/^itk_[0-9a-f]{8}$/);
    expect(s.proposal).toBeNull(); // P1: no propose stage yet
    expect(s.placed).toBeNull();
  }

  const filtered = JSON.parse(run(["status", "--json", "--filter", "status=new"]).stdout);
  expect(filtered.data.length).toBe(1); // the iso stub
  const tierFiltered = JSON.parse(run(["status", "--json", "--filter", "tier=reject", "--filter", "virtual=false"]).stdout);
  expect(tierFiltered.data.length).toBe(1); // Oldskool 128kbps
});

test("human output renders scan blocks, status rows and the dry-run note", () => {
  // Sidecars already exist by now, so a plain scan reports kept roots.
  const scan = run(["scan", "--all"]);
  expect(scan.code).toBe(0);
  expect(scan.stdout).toContain("income: downloads");
  expect(scan.stdout).toMatch(/archive (unpacked|already_unpacked): .*\.zip/);
  expect(scan.stdout).toMatch(/kept: .*Aes Dana/);

  // --force --dry-run re-resolves everything and prints written rows, without
  // touching the tree.
  const forced = run(["scan", "--all", "--force", "--dry-run"]);
  expect(forced.code).toBe(0);
  expect(forced.stdout).toMatch(/resolved 0\.\d+ (hq|uhq).*Aes Dana — Pollen/);
  expect(forced.stdout).toMatch(/\[(virtual|single|needs_review)[^\]]*\]/);
  expect(forced.stdout).toContain("(dry run: nothing written)");

  const status = run(["status"]);
  expect(status.code).toBe(0);
  expect(status.stdout).toMatch(/itk_[0-9a-f]{8}  resolved/);
  expect(status.stdout.trim().endsWith("22 sidecar(s)")).toBe(true);

  const resolveDry = run(["resolve", join(corpus.income, "todo"), "--force", "--dry-run"]);
  expect(resolveDry.code).toBe(0);
  expect(resolveDry.stdout).toContain("(dry run: nothing written)");
  expect(resolveDry.stdout).not.toContain("income:"); // resolve blocks carry no income line

  expect(run(["status", "--filter", "status=nonesuch"]).stdout.trim()).toBe("0 sidecar(s)");
});
