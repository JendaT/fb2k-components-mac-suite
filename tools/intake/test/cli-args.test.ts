// The command line of every command but the setup ones (test/setup-args.test.ts):
// a mistyped, misplaced or incomplete option is E_BAD_ARGS before anything
// runs, help is an answer, and everything the component sends is accepted.

import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { existsSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { cmdIdentify } from "../src/commands-p2.ts";
import { cmdPropose } from "../src/commands-p3.ts";
import { cmdResolve } from "../src/commands.ts";
import { isolatedEnv } from "./helpers.ts";
import { approve, COLLECTION, makeAlbum, OFFLINE, OPTS, place, setupBench, sidecarOf, type Bench } from "./place-helpers.ts";

const CLI = join(import.meta.dir, "..", "src", "cli.ts");

let b: Bench;

function run(...args: string[]) {
  const r = Bun.spawnSync([process.execPath, "run", CLI, ...args], {
    env: { ...process.env, ...isolatedEnv(), INTAKE_RULES_DIR: b.rules, INTAKE_BEETS_SHIM: "/nonexistent/shim" },
  });
  const stdout = r.stdout.toString();
  return { code: r.exitCode, stdout, stderr: r.stderr.toString(), json: () => JSON.parse(stdout) };
}

/** Refused as a whole: exit 2, one envelope, only E_BAD_ARGS. Returns the messages. */
function refused(...args: string[]): string[] {
  const r = run(...args, "--json");
  expect({ args, code: r.code }).toEqual({ args, code: 2 });
  expect(r.json()).toMatchObject({ ok: false, data: null });
  const errors = r.json().errors as { code: string; msg: string }[];
  expect([...new Set(errors.map((e) => e.code))]).toEqual(["E_BAD_ARGS"]);
  return errors.map((e) => e.msg);
}

beforeAll(() => {
  b = setupBench();
});
afterAll(() => rmSync(b.dir, { recursive: true, force: true }));

describe("gc --age", () => {
  test("a missing, malformed or repeated value deletes nothing", async () => {
    const dir = makeAlbum(b, "aged", "Example Artist", "Aged Album");
    await place(dir);
    const track = join(dir, "01 - Track 1.flac");
    for (const value of [["oops"], ["1w"], ["-1"], ["1,5"], [""], [], ["Infinity"], ["3", "--age", "4"]]) {
      refused("gc", "--all", "--age", ...value);
      expect(existsSync(track)).toBe(true);
    }
    expect(sidecarOf(dir).status).toBe("placed");
    expect(run("gc", "--all", "--age", "30", "--json").json().data).toMatchObject([{ skipped: "too_young" }]);
    expect(run("gc", "--all", "--age", "0.0", "--json").json().data).toMatchObject([{ action: "delete" }]);
    expect(existsSync(track)).toBe(false);
  });
});

describe("unknown and misplaced options", () => {
  test("a mistyped --dry-run runs nothing", async () => {
    const dir = makeAlbum(b, "typo", "Example Artist", "Typo Album");
    await approve(dir);
    const { id } = sidecarOf(dir);
    expect(refused("execute", id, "--dryrun")).toEqual(["unknown option for execute: --dryrun"]);
    refused("execute", "-n", id);
    refused("--dryrun", "execute", id);
    expect(sidecarOf(dir).status).toBe("approved");
  });

  test("another command's option is refused", () => {
    expect(refused("execute", "x", "--age", "5")).toEqual(["unknown option for execute: --age"]);
    for (const args of [
      ["gc", "--all", "--force"], ["propose", "x", "--force"], ["status", "--all"], ["approve", "x", "--reason", "y"],
      ["version", "--offline"], ["version", "--rules-dir", "/x"], ["version", "--tree"], ["tags", "x", "--choices", "y"],
      ["tag-apply", "x", "--clear", "--refresh"], ["scan", "--all", "--filter", "a=b"],
    ]) refused(...args);
  });

  test("a surplus argument is refused where a command takes a fixed number", () => {
    expect(refused("scan", "inbox", "nonexistent")).toEqual(["unexpected argument for scan: nonexistent"]);
    for (const args of [["resolve", b.income, "x"], ["status", "x"], ["income", "x"], ["collections", "x"], ["version", "x"]])
      refused(...args);
  });
});

describe("options with a value", () => {
  test("the next option is not taken as the value", async () => {
    const dir = makeAlbum(b, "values", "Example Artist", "Values Album");
    expect((await cmdResolve([dir], OPTS)).errors).toEqual([]);
    const { id } = sidecarOf(dir);
    const map = readFileSync(join(b.rules, "genre-map.yaml"), "utf8");
    expect(refused("reject", id, "--reason", "--dry-run")).toEqual(["--reason needs an argument"]);
    expect(refused("assign", id, "--collection")).toEqual(["--collection needs an argument"]);
    for (const args of [
      ["assign", id, "--collection", ""], ["assign", id, "--by", "--dry-run"], ["approve", "--batch", "--dry-run"],
      ["reject", id, "--reason"], ["reject", id, "--reason", "a", "--reason", "b"],
      ["assign", id, "--collection", "[A]", "--collection", "[B]"],
    ]) refused(...args);
    expect(sidecarOf(dir)).toMatchObject({ id, status: "resolved", proposal: null });
    expect(readFileSync(join(b.rules, "genre-map.yaml"), "utf8")).toBe(map);
  });

  test("a reason is free text, also when it looks like another command's option", async () => {
    const dir = makeAlbum(b, "reason", "Example Artist", "Reason Album");
    expect((await cmdResolve([dir], OPTS)).errors).toEqual([]);
    expect(run("reject", sidecarOf(dir).id, "--reason", "--approved", "--json").code).toBe(0);
    expect(sidecarOf(dir).history.at(-1)).toMatchObject({ event: "rejected", reason: "--approved" });
  });
});

test("every argument list the component builds passes the parser", () => {
  // core/intake/IntakeCommandArgs.cpp buildInvocation. The ids are unknown,
  // so a command that got past its arguments answers with another code.
  const id = "itk_00000000";
  const undo = "u_000000000000";
  const mb = "00000000-0000-0000-0000-000000000000";
  const lists = [
    ["version"], ["income"], ["collections"], ["doctor"], ["status"], ["status", "--filter", "status=placed", "--filter", `id=${id}`],
    ["scan", "nope"], ["scan", "/nonexistent/-income"],
    ["identify", id], ["identify", id, "--dry-run"], ["propose", id, id], ["propose", id, "--dry-run"],
    ["assign", id, "--collection", COLLECTION, "--by", "user"], ["assign", id, "--collection", COLLECTION, "--by", "user", "--dry-run"],
    ["approve", id, "--dry-run"], ["reject", id], ["reject", id, "--reason", "some text"], ["reject", id, "--reason", "--approved", "--dry-run"],
    ["execute", id], ["execute", id, "--dry-run"], ["execute", id, "--resume"], ["execute", id, "--resume", "--dry-run"],
    ["gc", id], ["gc", id, "--dry-run"],
    ["tags", id], ["tags", id, "--mb", mb, "--discogs", "12", "--offline"], ["tags", "--release-dir", "/nonexistent/r", "--offline"],
    ["tag-apply", id, "--choices", "/nonexistent/c.json", "--remember-artist"],
    ["tag-apply", id, "--choices", "/nonexistent/c.json", "--dry-run"],
    ["tag-apply", id, "--all-better", "--files-from", "income", "--mb", mb, "--discogs", "12", "--offline", "--dry-run"],
    ["tag-apply", id, "--clear"], ["tag-apply", id, "--undo", undo], ["tag-apply", "--release-dir", "/nonexistent/r", "--recover"],
  ];
  for (const args of lists) {
    const codes = (run(...args, "--json").json().errors as { code: string }[]).map((e) => e.code);
    expect({ args, badArgs: codes.includes("E_BAD_ARGS") }).toEqual({ args, badArgs: false });
  }
});

describe("help", () => {
  test("--help, -h and help print the usage to stdout and exit 0", () => {
    for (const args of [["--help"], ["-h"], ["help"]]) {
      const r = run(...args);
      expect({ code: r.code, stderr: r.stderr }).toEqual({ code: 0, stderr: "" });
      for (const cmd of run("version", "--json").json().data.commands) expect(r.stdout).toContain(`\n  ${cmd} `);
    }
    expect(run("--version").stdout).toBe(run("version").stdout);
  });

  test("with a command: only that command's text, and nothing is run", () => {
    for (const args of [["gc", "--all", "--help"], ["help", "gc"], ["--help", "gc"], ["gc", "-h", "--dryrun"]]) {
      const r = run(...args);
      expect(r.code).toBe(0);
      expect(r.stdout).toContain("--age");
      expect(r.stdout).not.toContain("tag-apply");
    }
    expect(run("init", "--help").code).toBe(0);
  });

  test("no command, or an unknown one, is still an error; --json always gets an envelope", () => {
    for (const args of [[], ["frobnicate"], ["help", "frobnicate"]]) {
      const r = run(...args);
      expect({ code: r.code, stdout: r.stdout }).toEqual({ code: 2, stdout: "" });
    }
    refused("status", "--help");
    refused("help");
  });
});

test("propose keeps an identification that exists, and says no to --force", async () => {
  const dir = makeAlbum(b, "force", "Example Artist", "Force Album");
  expect((await cmdResolve([dir], OPTS)).errors).toEqual([]);
  expect((await cmdIdentify([dir], OPTS, OFFLINE)).errors).toEqual([]);
  const at = sidecarOf(dir).identification!.identified_at;
  expect(refused("propose", dir, "--force")).toEqual(["unknown option for propose: --force"]);
  writeFileSync(join(b.rules, "genre-map.yaml"), `artists:\n  Example Artist: { "${COLLECTION}": 3 }\n`);
  expect((await cmdPropose([dir], OPTS, OFFLINE)).errors).toEqual([]);
  expect(sidecarOf(dir)).toMatchObject({ status: "proposed", identification: { identified_at: at } });
});
