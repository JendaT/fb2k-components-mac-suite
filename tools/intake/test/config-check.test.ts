// structure.yaml and income.yaml values are checked when they are loaded: a
// wrong type, a decimal comma, a mistyped key or placeholder and a dropped
// entry are E_BAD_RULES naming the key, never a silent default.

import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import {
  DEFAULT_ASSIGN_CONFIG, DEFAULT_CONFIG, loadAssignConfig, loadConfig, loadIncome, loadP3Config, RulesError, rulesNotices,
} from "../src/config.ts";
import { runCli, childEnv } from "./setup-helpers.ts";

let dir: string;
beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "intake-config-"));
  rulesNotices.clear();
});
afterEach(() => {
  rmSync(dir, { recursive: true, force: true });
  rulesNotices.clear();
});

const structure = (text: string) => writeFileSync(join(dir, "structure.yaml"), text);
const income = (text: string) => writeFileSync(join(dir, "income.yaml"), text);

/** The key and the message of the RulesError `load` throws. */
function refusal(load: () => unknown): [string | null, string] {
  try {
    load();
  } catch (e) {
    if (e instanceof RulesError) return [e.key, e.message];
    throw e;
  }
  throw new Error("nothing was thrown");
}

describe("numbers", () => {
  test("a decimal comma is refused in both YAML styles, with a hint", () => {
    structure("assign:\n  needs_review:\n    confidence: 0,6\n    margin: 0,2\n");
    expect(refusal(() => loadAssignConfig(dir))).toEqual([
      "assign.needs_review.confidence", expect.stringMatching(/from 0 to 1, got "0,6"; write a decimal with a point$/),
    ]);
    // Inline, YAML reads confidence 0 and a key "6".
    structure("assign:\n  needs_review: { confidence: 0,6, margin: 0,2 }\n");
    expect(refusal(() => loadAssignConfig(dir))[1]).toContain("write a decimal with a point, not a comma");
  });

  test("wrong types, values out of range and mistyped keys name their key", () => {
    for (const [text, key] of [
      ["weights: { purity: 2 }", "resolver.weights.purity"],
      ["weights: { purty: 0.3 }", "resolver.weights.purty"],
      ["weights: [0.3]", "resolver.weights"],
      ["thresholds: { resolved: -0.1 }", "resolver.thresholds.resolved"],
      ["thresholds: { review: }", "resolver.thresholds.review"],
      ['lossy_tolerance_kbps: "256"', "resolver.lossy_tolerance_kbps"],
      ["hires: { bit_depth_over: .nan }", "resolver.hires.bit_depth_over"],
    ]) {
      structure(`resolver:\n  ${text}\n`);
      expect(refusal(() => loadConfig(dir))[0]).toBe(key!);
    }
    for (const [text, key] of [
      ['shim_accept_distance: "0.15"', "assign.shim_accept_distance"],
      ["short_circuit: { confidence: 95 }", "assign.short_circuit.confidence"],
      ["weights: { artist: yes please }", "assign.weights.artist"],
    ]) {
      structure(`assign:\n  ${text}\n`);
      expect(refusal(() => loadAssignConfig(dir))[0]).toBe(key!);
    }
  });

  test("an empty section, and a file without the section, give the defaults", () => {
    for (const text of ["", "resolver:\nassign:\nnaming:\ntiers:\njournal:\ngc:\n", "resolver:\n  weights:\nassign:\n  weights:\n"]) {
      structure(text);
      expect(loadConfig(dir)).toEqual(DEFAULT_CONFIG);
      expect(loadAssignConfig(dir)).toEqual(DEFAULT_ASSIGN_CONFIG);
      expect(loadP3Config(dir)).toEqual({ journal_path: null, gc: { dj_zone: null, dj_collections: [] } });
    }
  });
});

test("a naming template with an unknown placeholder is refused", () => {
  structure('naming:\n  release_no_label: "{artist} - {tittle}"\n');
  expect(refusal(() => loadAssignConfig(dir))).toEqual([
    "naming.release_no_label", expect.stringContaining("unknown placeholder {tittle} (allowed: {artist}, {year}, {album}, {label}, {catno})"),
  ]);
  structure('naming:\n  release: "{artist} - {album} [{label}, {catno}]"\n');
  expect(loadAssignConfig(dir).naming.release).toBe("{artist} - {album} [{label}, {catno}]");
});

describe("paths", () => {
  test("tier roots, dj_zone and journal.path: ~/ expanded, relative ones against the rules folder", () => {
    structure("tiers:\n  music.hq: { root: ~/lib/hq }\n  music.uhq: { root: ../uhq }\n  music: { root: /lib/music }\njournal: { path: ~/j.ndjson }\ngc: { dj_zone: ~/dj }\n");
    expect(loadAssignConfig(dir).tiers).toEqual({
      "music.hq": { root: join(homedir(), "lib/hq") },
      "music.uhq": { root: join(dir, "..", "uhq") },
      music: { root: "/lib/music" },
    });
    expect(loadP3Config(dir)).toMatchObject({ journal_path: join(homedir(), "j.ndjson"), gc: { dj_zone: join(homedir(), "dj") } });
    structure("gc: { dj_zone: dj }\n");
    expect(loadP3Config(dir).gc.dj_zone).toBe(join(dir, "dj"));
  });

  test("a tier without a root is refused; gate and growth of older files are ignored", () => {
    for (const def of ["{ roto: /lib }", "", '""', "{ root: 5 }", '{ root: "" }']) {
      structure(`tiers:\n  music.hq: ${def}\n`);
      expect(refusal(() => loadAssignConfig(dir))[0]).toStartWith("tiers.music.hq");
    }
    structure("tiers:\n  music.hq: { root: /lib, gate: hires, growth: 7 }\n");
    expect(loadAssignConfig(dir).tiers).toEqual({ "music.hq": { root: "/lib" } });
    expect([...rulesNotices]).toEqual([]);
  });

  test("dj_collections must be a list of names: [X] without quotes is a list in YAML", () => {
    for (const v of ["[[Collection A]]", '"[Collection A]"']) {
      structure(`gc:\n  dj_collections: ${v}\n`);
      expect(refusal(() => loadP3Config(dir))[0]).toStartWith("gc.dj_collections");
    }
  });
});

describe("income.yaml", () => {
  test("an entry that cannot be used is refused instead of dropped", () => {
    const good = "income:\n  - { name: a, path: /in/a }\n";
    for (const [entry, key] of [
      ["{ name: b }", "income[1].path"], ["{ path: /in/b }", "income[1].name"], ["{ name: 2024, path: /in/b }", "income[1].name"],
      ["{ name: a, path: /in/b }", "income[1].name"], ["/in/b", "income[1].name"],
    ]) {
      income(`${good}  - ${entry}\n`);
      expect(refusal(() => loadIncome(dir))[0]).toBe(key!);
    }
    income("income:\n  - { name: a, path: /in/a, source_type: tidal, trust: api, handling: promoted_only }\n");
    expect(loadIncome(dir)).toEqual([{ name: "a", path: "/in/a", source_type: "tidal" }]);
    expect([...rulesNotices]).toEqual([]);
  });

  test("no usable entry at all stays E_NO_RULES (doc 03); a person is told why", () => {
    income("income:\n  - name: x\n");
    const env = childEnv(dir, { INTAKE_RULES_DIR: dir });
    expect(runCli(["status", "--json"], env).json().errors[0].code).toBe("E_NO_RULES");
    expect(runCli(["status"], env).stderr).toContain("income[0].path: must be a path, got null");
  });
});

test("a key intake does not know is ignored, and a person is told", () => {
  structure("asign:\n  shim_timeout_s: 10\nassign:\n  shim_acept_distance: 0.3\n");
  income(`income:\n  - { name: a, path: ${dir} }\n`);
  const env = childEnv(dir, { INTAKE_RULES_DIR: dir });
  const human = runCli(["status"], env);
  expect(human.code).toBe(0);
  expect(human.stderr.match(/notice: .*?(\S+) is not a setting/g)).toHaveLength(2);
  expect(runCli(["status", "--json"], env)).toMatchObject({ code: 0, stderr: "" });
});

test("a refused structure.yaml stops scan before it unpacks, and never status", () => {
  structure("resolver:\n  hires: { bit_depth_over: 16,5 }\n");
  income(`income:\n  - { name: a, path: ${dir} }\n`);
  const env = childEnv(dir, { INTAKE_RULES_DIR: dir });
  expect(runCli(["scan", "--all", "--json"], env).json()).toMatchObject({
    data: null, errors: [{ code: "E_BAD_RULES", path: join(dir, "structure.yaml") }],
  });
  expect(runCli(["status", "--json"], env).code).toBe(0);
});
