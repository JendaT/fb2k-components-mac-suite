// `intake init` (doc 03 "Setup commands", `init`, and "Setup command data",
// Spec file; amendment 005). Temp folders only; a temp folder stands for
// /Volumes (setup-helpers.ts).

import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { chmodSync, existsSync, linkSync, mkdirSync, readdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { buildTargetPath } from "../src/assign.ts";
import { cmdInit, type InitData, type SetupDeps } from "../src/commands-setup.ts";
import {
  DEFAULT_ASSIGN_CONFIG, DEFAULT_CONFIG, loadAssignConfig, loadConfig, loadIncomeConfig, loadP3Config,
} from "../src/config.ts";
import { NO_LIBRARY } from "../src/layout.ts";
import { DISK_PUBLISH, type PublishFs } from "../src/publish.ts";
import { loadGenreMap, loadLabelMap, loadStyleMap } from "../src/rules.ts";
import { FIXTURES } from "./helpers.ts";
import { childEnv, PKG, runChild, runCli, setupWorld, tree, type SetupWorld } from "./setup-helpers.ts";

let w: SetupWorld;
let rules: string; // does not exist yet
let spec: Record<string, unknown>; // a good one

const ALL = ["income.yaml", "structure.yaml", "styles.yaml"];

beforeEach(() => {
  w = setupWorld();
  rules = join(w.dir, "config", "rules");
  spec = {
    income: [
      { name: "downloads", path: w.mkdir("income", "downloads"), source_type: "web" },
      { name: "Second Folder", path: w.mkdir("income", "second"), source_type: "soulseek" },
    ],
    library: w.mkdir("library", "music.hq"),
    hires_library: w.mkdir("library", "music.uhq"),
    journal_path: join(w.dir, "library", "music.meta", "intake-journal.ndjson"),
  };
});
afterEach(() => w.remove());

const write = (doc: unknown): string => w.file("spec.json", typeof doc === "string" ? doc : JSON.stringify(doc));

function init(doc: unknown = spec, opts: { dryRun?: boolean; rulesDir?: string | null } = {}, deps: SetupDeps = {}) {
  return cmdInit(
    { rulesDir: opts.rulesDir === undefined ? rules : opts.rulesDir, spec: write(doc), dryRun: opts.dryRun ?? false },
    { volumes: w.volumes, ...deps },
  );
}

/** The run was refused with this one error; nothing was written. */
function refused(r: ReturnType<typeof init>, code: string, msg: RegExp | null = null, path?: string | null): void {
  expect(r.data).toBeNull();
  expect(r.exitCode).toBe(2);
  expect(r.errors.map((e) => e.code)).toEqual([code]);
  if (msg !== null) expect(r.errors[0]!.msg).toMatch(msg);
  if (path !== undefined) expect(r.errors[0]!.path).toBe(path);
  expect(tree(rules)).toEqual([]);
}

// ---- what it writes --------------------------------------------------------------

describe("the files", () => {
  test("exactly three, in a folder it creates with its parents, and nothing else anywhere", () => {
    write(spec);
    const before = tree(w.dir);
    const r = init();
    expect(r.errors).toEqual([]);
    expect(r.exitCode).toBe(0);
    expect(r.data).toEqual({
      rules_dir: rules,
      dry_run: false,
      files: ["structure.yaml", "styles.yaml", "income.yaml"].map((n) => join(rules, n)),
      found: [],
    } satisfies InitData);
    expect(tree(w.dir)).toEqual([...before, "config", "config/rules", ...ALL.map((n) => `config/rules/${n}`)].sort());
  });

  test("they load back to exactly the spec's values, everything else at the defaults", () => {
    init();
    expect(loadIncomeConfig(rules)).toEqual({ income: spec.income as never, archiveCodePages: [] });
    const assign = loadAssignConfig(rules);
    expect(Object.fromEntries(Object.entries(assign.tiers).map(([k, t]) => [k, t.root]))).toEqual({
      "music.hq": spec.library as string,
      "music.uhq": spec.hires_library as string,
    });
    expect({ ...assign, tiers: {} }).toEqual(DEFAULT_ASSIGN_CONFIG);
    expect(loadConfig(rules)).toEqual(DEFAULT_CONFIG);
    expect(loadP3Config(rules)).toEqual({ journal_path: spec.journal_path as string, gc: { dj_zone: null, dj_collections: [] } });
    expect(loadStyleMap(rules)).toEqual({ styles: {}, genres: {} });
    expect(loadGenreMap(rules).artists).toEqual({});
    expect(loadLabelMap(rules).labels).toEqual({});
  });

  test("no hi-res library, or one equal to the library: both tiers get the library", () => {
    for (const hires of [undefined, null, spec.library]) {
      const r = init({ ...spec, hires_library: hires });
      expect(r.errors).toEqual([]);
      const tiers = loadAssignConfig(rules).tiers;
      expect([tiers["music.hq"]!.root, tiers["music.uhq"]!.root]).toEqual([spec.library as string, spec.library as string]);
      rmSync(rules, { recursive: true });
    }
  });

  test("an hq and a uhq release get a target under their own root", () => {
    const target = (tier: "hq" | "uhq") =>
      buildTargetPath(
        { artist: "Example Artist", album: "Example", year: "2001", label: null, catno: null, tier_eligible: tier, singles: false } as never,
        "Some Folder", loadAssignConfig(rules), NO_LIBRARY,
      ).target_path;
    init();
    expect(target("hq")).toBe(`${spec.library}/Some Folder/[Releases]/Example Artist [2001] Example`);
    expect(target("uhq")).toBe(`${spec.hires_library}/Some Folder/[Releases]/Example Artist [2001] Example`);
    rmSync(rules, { recursive: true });
    init({ ...spec, hires_library: null });
    expect(target("uhq")).toBe(`${spec.library}/Some Folder/[Releases]/Example Artist [2001] Example`);
  });

  test("values YAML could read as something else, or that look like the templates, load back unchanged", () => {
    const odd = [
      "a: b", "# x", "x -", "'q'", "\"dq\"", "a\\b", " lead", "trail ", "null", "~", "true", "123", "1e3", "0x10", "12:30",
      "[x]", "{x}", "&a", "*a", "!t", "%d", "@x", "`x`", "x #y", "x:", "e\u0301", "😀", "\u2028", "\u00a0", "\ufeff", "<<", "=", "? x", "|", ">",
      "{{library}}", "$&", "$1", "...", "2026-01-01", "no", "\u200b",
    ];
    const income = odd.map((name, i) => ({ name, path: w.mkdir("odd", `${i} ${name}`), source_type: "x_1" }));
    const library = w.mkdir("lib: #1 {{hires_library}} $& 'q'");
    const journal_path = join(w.dir, "new\nline", " journal.ndjson ");
    const r = init({ income, library, journal_path });
    expect(r.errors).toEqual([]);
    expect(loadIncomeConfig(rules).income).toEqual(income);
    expect(loadAssignConfig(rules).tiers["music.hq"]!.root).toBe(library);
    expect(loadP3Config(rules).journal_path).toBe(journal_path);
  });

  test("paths are written as given, not normalized to NFC", () => {
    const library = w.mkdir("libre\u0301"); // NFD
    init({ ...spec, library, hires_library: null });
    expect(loadAssignConfig(rules).tiers["music.hq"]!.root).toBe(library);
  });

  test("it reads neither INTAKE_RULES_DIR nor config.toml", () => {
    const other = w.mkdir("other-rules");
    const config = w.file("config.toml", `rules_dir = "${w.mkdir("toml-rules")}"\n`);
    const r = runCli(["init", "--rules-dir", rules, "--spec", write(spec), "--json"], childEnv(w.dir, { INTAKE_RULES_DIR: other, INTAKE_CONFIG_FILE: config }));
    expect(r.code).toBe(0);
    expect(r.json()).toMatchObject({ ok: true, errors: [], data: { rules_dir: rules, dry_run: false, found: [] } });
    expect(tree(rules)).toEqual(ALL);
    expect(tree(other)).toEqual([]);
    expect(tree(join(w.dir, "toml-rules"))).toEqual([]);
    // And the CLI then works with them.
    const income = runCli(["income", "--json"], childEnv(w.dir, { INTAKE_RULES_DIR: rules }));
    expect(income.json().data).toEqual((spec.income as { name: string; path: string }[]).map(({ name, path }) => ({ name, path, exists: true })));
  });

  test("a rules folder that exists is used, with what else is in it left alone; found is what was there before", () => {
    w.file("config/rules/genre-map.yaml", "artists: {}\n");
    w.file("config/rules/notes.txt", "mine");
    const r = init();
    expect(r.data!.found).toEqual(["genre-map.yaml"]);
    expect(tree(rules)).toEqual([...ALL, "genre-map.yaml", "notes.txt"].sort());
    expect(readFileSync(join(rules, "notes.txt"), "utf8")).toBe("mine");
  });

  test("a relative --spec is taken from the working directory", () => {
    write(spec);
    const r = runCli(["init", "--rules-dir", rules, "--spec", "spec.json", "--json"], childEnv(w.dir), w.dir);
    expect(r.code).toBe(0);
  });

  test("--dry-run runs every check and writes nothing", () => {
    const r = init(spec, { dryRun: true });
    expect(r.errors).toEqual([]);
    expect(r.data).toEqual({ rules_dir: rules, dry_run: true, files: ["structure.yaml", "styles.yaml", "income.yaml"].map((n) => join(rules, n)), found: [] });
    expect(existsSync(join(w.dir, "config"))).toBe(false);
    refused(init({ ...spec, income: [] }, { dryRun: true }), "E_BAD_ARGS");
  });
});

// ---- templates -----------------------------------------------------------------

describe("the templates", () => {
  const dir = join(PKG, "templates", "rules");
  const text = (name: string) => readFileSync(join(dir, name), "utf8");

  test("structure.yaml's commented-out settings are the CLI's defaults", () => {
    // Prose comments are "# Text"; a commented-out setting is "#key" or "#  key".
    const settings = text("structure.yaml").split("\n").filter((l) => /^#(?! \S)./.test(l)).map((l) => l.slice(1)).join("\n");
    const doc = Bun.YAML.parse(settings) as Record<string, any>;
    expect(Object.keys(doc).sort()).toEqual(["assign", "gc", "naming", "resolver"]);
    expect(doc.resolver).toEqual(DEFAULT_CONFIG);
    expect({ ...doc.assign, naming: doc.naming, tiers: {} }).toEqual(DEFAULT_ASSIGN_CONFIG);
    expect(doc.gc).toEqual(loadP3Config(null).gc);
  });

  test("no collection names, nothing from the fixture rules, no gate or growth", () => {
    const all = readdirSync(dir).map(text).join("\n");
    expect(readdirSync(dir).sort()).toEqual(ALL);
    expect(all).not.toMatch(/"\[[^\]]+\]"|^\s*- \[/m);
    expect(all).not.toMatch(/\b(gate|growth)\b/);
    const names = ["genre-map.yaml", "label-map.yaml", "styles.yaml"].flatMap((f) => {
      const doc = Bun.YAML.parse(readFileSync(join(FIXTURES, "rules", f), "utf8")) as Record<string, object>;
      return Object.values(doc).flatMap((section) => (Array.isArray(section) ? section : Object.keys(section)));
    });
    expect(names.length).toBeGreaterThan(20);
    for (const n of names) expect(all.includes(n)).toBe(false);
  });
});

// ---- never overwriting -------------------------------------------------------------

describe("it never overwrites", () => {
  test("one E_EXISTS per file that exists, and nothing is written, on --dry-run too", () => {
    w.file("config/rules/income.yaml", "mine");
    symlinkSync("/nonexistent/target", join(rules, "styles.yaml")); // dangling
    for (const dryRun of [false, true]) {
      const r = init(spec, { dryRun });
      expect(r.exitCode).toBe(2);
      expect(r.data).toBeNull();
      expect(r.errors.map(({ code, path }) => ({ code, path })).sort((a, b) => (a.path! < b.path! ? -1 : 1))).toEqual([
        { code: "E_EXISTS", path: join(rules, "income.yaml") },
        { code: "E_EXISTS", path: join(rules, "styles.yaml") },
      ]);
      expect(tree(rules)).toEqual(["income.yaml", "styles.yaml"]);
      expect(readFileSync(join(rules, "income.yaml"), "utf8")).toBe("mine");
    }
  });

  test("a folder in a file's place counts", () => {
    w.mkdir("config", "rules", "structure.yaml");
    expect(init().errors.map((e) => [e.code, e.path])).toEqual([["E_EXISTS", join(rules, "structure.yaml")]]);
  });

  test("a file that appears during the run is kept, and the files already published are removed", () => {
    for (const name of ["structure.yaml", "styles.yaml", "income.yaml"]) {
      for (const how of ["file", "dangling symlink"]) {
        const publish: PublishFs = {
          ...DISK_PUBLISH,
          link(from, to) {
            if (to.endsWith(name)) how === "file" ? writeFileSync(to, "mine") : symlinkSync("/nonexistent/target", to);
            linkSync(from, to);
          },
        };
        const r = init(spec, {}, { publish });
        expect(r.errors.map((e) => [e.code, e.path])).toEqual([["E_EXISTS", join(rules, name)]]);
        expect(tree(rules)).toEqual([name]);
        if (how === "file") expect(readFileSync(join(rules, name), "utf8")).toBe("mine");
        rmSync(rules, { recursive: true });
      }
    }
  });

  test("two runs at once: the one that publishes first keeps its files", () => {
    const other = { ...spec, hires_library: null };
    let inner: ReturnType<typeof init> | null = null;
    const publish: PublishFs = {
      ...DISK_PUBLISH,
      link(from, to) {
        if (inner === null) inner = init(other); // a whole run, between this one's checks and its first file
        linkSync(from, to);
      },
    };
    const outer = init(spec, {}, { publish });
    expect(inner!.errors).toEqual([]);
    expect(outer.errors.map((e) => [e.code, e.path])).toEqual([["E_EXISTS", join(rules, "structure.yaml")]]);
    expect(tree(rules)).toEqual(ALL);
    expect(loadAssignConfig(rules).tiers["music.uhq"]!.root).toBe(spec.library as string);
  });

  test("several processes at once: one set of files, one success", async () => {
    const file = write(spec);
    const runs = await Promise.all(
      Array.from({ length: 4 }, async () => {
        const p = Bun.spawn([process.execPath, "run", join(PKG, "src", "cli.ts"), "init", "--rules-dir", rules, "--spec", file, "--json"], {
          env: childEnv(w.dir), stdout: "pipe", stderr: "pipe",
        });
        const out = await new Response(p.stdout).text();
        return { code: await p.exited, env: JSON.parse(out) };
      }),
    );
    expect(runs.filter((r) => r.code === 0)).toHaveLength(1);
    for (const r of runs.filter((r) => r.code !== 0)) expect(r.env.errors[0].code).toBe("E_EXISTS");
    expect(tree(rules)).toEqual(ALL);
  });
});

// ---- all or nothing -----------------------------------------------------------------

describe("all or nothing", () => {
  const eio = (op: string) => Object.assign(new Error(`EIO: ${op}`), { code: "EIO" });

  test("published in order, income.yaml last, so a killed run never leaves income.yaml alone", () => {
    const seen: string[][] = [];
    const publish: PublishFs = {
      ...DISK_PUBLISH,
      link(from, to) {
        linkSync(from, to);
        seen.push(readdirSync(rules).filter((n) => !n.startsWith(".")).sort());
      },
    };
    expect(init(spec, {}, { publish }).errors).toEqual([]);
    expect(seen).toEqual([["structure.yaml"], ["structure.yaml", "styles.yaml"], ALL]);
    // Cut short after either of the first two, the set reads as incomplete.
    for (const name of ["income.yaml", "styles.yaml"]) {
      rmSync(join(rules, name));
      const r = runCli(["status", "--json"], childEnv(w.dir, { INTAKE_RULES_DIR: rules }));
      expect(r.json().errors).toEqual([expect.objectContaining({ code: "E_NO_RULES", path: rules, path_exists: true, found: tree(rules) })]);
    }
  });

  test("a failed write leaves no file and no temp file: E_IO, path the file", () => {
    const failing: [string, PublishFs, string][] = [];
    for (const name of ["structure.yaml", "styles.yaml", "income.yaml"]) {
      failing.push(["link", { ...DISK_PUBLISH, link: (a, b) => (b.endsWith(name) ? fail(eio("link")) : linkSync(a, b)) }, name]);
      failing.push(["create", { ...DISK_PUBLISH, create: (p, t) => (p.includes(name) ? fail(eio("create")) : DISK_PUBLISH.create(p, t)) }, name]);
    }
    for (const [op, publish, name] of failing) {
      const r = init(spec, {}, { publish });
      expect({ op, name, errors: r.errors.map((e) => [e.code, e.path]) }).toEqual({ op, name, errors: [["E_IO", join(rules, name)]] });
      expect(r.exitCode).toBe(2);
      expect(tree(rules)).toEqual([]);
      refused(r, "E_IO");
    }
  });

  test("a folder that cannot be written", () => {
    const locked = w.mkdir("locked");
    chmodSync(locked, 0o555);
    try {
      const dir = join(locked, "rules");
      const r = init(spec, { rulesDir: dir });
      expect(r.errors.map((e) => [e.code, e.path])).toEqual([["E_IO", join(dir, "structure.yaml")]]);
      expect(existsSync(dir)).toBe(false);
    } finally {
      chmodSync(locked, 0o755);
    }
  });

  test("a file system without hard links: the same, with an exclusive create", () => {
    for (const code of ["ENOTSUP", "EPERM"]) {
      const noLinks: PublishFs = { ...DISK_PUBLISH, link: () => fail(Object.assign(new Error(code), { code })) };
      expect(init(spec, {}, { publish: noLinks }).errors).toEqual([]);
      expect(tree(rules)).toEqual(ALL);
      expect(loadIncomeConfig(rules).income).toEqual(spec.income as never);
      rmSync(rules, { recursive: true });

      let n = 0;
      const taken: PublishFs = { ...noLinks, link: (_a, b) => (++n === 2 && writeFileSync(b, "mine"), noLinks.link(_a, b)) };
      expect(init(spec, {}, { publish: taken }).errors.map((e) => [e.code, e.path])).toEqual([["E_EXISTS", join(rules, "styles.yaml")]]);
      expect(tree(rules)).toEqual(["styles.yaml"]);
      expect(readFileSync(join(rules, "styles.yaml"), "utf8")).toBe("mine");
      rmSync(rules, { recursive: true });
    }
  });

  test("temp files are hidden, in the rules folder", () => {
    const seen = new Set<string>();
    const publish: PublishFs = {
      ...DISK_PUBLISH,
      create(p, t) {
        DISK_PUBLISH.create(p, t);
        for (const n of readdirSync(rules)) seen.add(n);
      },
    };
    init(spec, {}, { publish });
    expect(seen.size).toBe(3);
    for (const n of seen) expect(n).toMatch(/^\.(structure|styles|income)\.yaml\.tmp-/);
    expect(tree(rules)).toEqual(ALL);
  });
});

// ---- stop signals -----------------------------------------------------------------

describe("stop signals", () => {
  test("one while it writes is held until the files are there; the envelope is the usual one", () => {
    for (const signal of ["SIGTERM", "SIGINT", "SIGHUP"]) {
      const r = runChild(
        `
        import { linkSync } from "node:fs";
        import { cmdInit } from "@/commands-setup.ts";
        import { DISK_PUBLISH } from "@/publish.ts";
        const link = (a, b) => { process.kill(process.pid, "${signal}"); linkSync(a, b); };
        const opts = { rulesDir: ${JSON.stringify(rules)}, spec: ${JSON.stringify(write(spec))}, dryRun: false };
        const r = await cmdInit(opts, { publish: { ...DISK_PUBLISH, link } });
        console.log(JSON.stringify(r));
        process.exit(r.exitCode);`,
        childEnv(w.dir),
      );
      expect({ signal, code: r.code, ended: r.signal, stderr: r.stderr }).toEqual({ signal, code: 0, ended: null, stderr: "" });
      expect(JSON.parse(r.stdout).errors).toEqual([]);
      expect(tree(rules)).toEqual(ALL);
      rmSync(rules, { recursive: true });
    }
  });

  test("the handlers are gone afterwards", () => {
    init();
    for (const s of ["SIGTERM", "SIGINT", "SIGHUP"] as const) expect(process.listenerCount(s)).toBe(0);
  });
});

// ---- errors and their order --------------------------------------------------------

describe("errors, in order", () => {
  test("1. the arguments", () => {
    const file = write(spec);
    const call = (rulesDir: string | null, s: string | null) => cmdInit({ rulesDir, spec: s, dryRun: false }, { volumes: w.volumes });
    refused(call(null, file), "E_BAD_ARGS", /--rules-dir is missing/);
    refused(call(rules, null), "E_BAD_ARGS", /--spec is missing/);
    for (const bad of ["rules", "./rules", `${rules}/`, `${w.dir}/./rules`, `${w.dir}/x/../rules`, `${w.dir}//rules`, "/", ""]) {
      refused(call(bad, file), "E_BAD_ARGS", /--rules-dir must be an absolute path/);
    }
    const occupied = w.file("occupied");
    refused(call(occupied, file), "E_BAD_ARGS", /not a folder/, occupied);
    refused(call(join(occupied, "rules"), file), "E_BAD_ARGS", /not a folder/);
    symlinkSync("/nonexistent/target", join(w.dir, "dangling"));
    refused(call(join(w.dir, "dangling"), file), "E_BAD_ARGS", /not a folder/);
    expect(readFileSync(occupied, "utf8")).toBe("");
  });

  test("a rules folder reached through a symlink is fine", () => {
    symlinkSync(w.mkdir("real-rules"), join(w.dir, "link"));
    expect(init(spec, { rulesDir: join(w.dir, "link") }).errors).toEqual([]);
    expect(tree(join(w.dir, "real-rules"))).toEqual(ALL);
  });

  test("2. a spec file that cannot be read", () => {
    for (const path of [join(w.dir, "nope.json"), w.mkdir("a-folder")]) {
      refused(cmdInit({ rulesDir: rules, spec: path, dryRun: false }, { volumes: w.volumes }), "E_NOT_FOUND", /spec file/, path);
    }
  });

  test("3. a volume that is not mounted, before the spec's own rules; nothing is created or written there", () => {
    const gone = join(w.volumesRoot, "gone");
    const leftover = w.mkdir("Volumes", "leftover");
    for (const d of ["income", "library", "rules"]) mkdirSync(join(leftover, d));
    const income = (path: string) => [{ name: "x", path, source_type: "web" }];
    for (const volume of [gone, leftover]) {
      const cases: [unknown, string?][] = [
        [{ ...spec, income: income(join(volume, "income")) }],
        [{ ...spec, library: join(volume, "library") }],
        [{ ...spec, hires_library: join(volume, "library") }],
        [{ ...spec, journal_path: join(volume, "meta", "journal.ndjson") }],
        [spec, join(volume, "rules")],
        // Other rules broken too: still the volume.
        [{ ...spec, library: join(volume, "library"), income: [], extra: 1 }],
        ["not json", join(volume, "rules")],
      ];
      for (const [doc, rulesDir] of cases) {
        for (const dryRun of [false, true]) refused(init(doc, { rulesDir, dryRun }), "E_NOT_FOUND", /not mounted/, volume);
      }
    }
    expect(tree(leftover)).toEqual(["income", "library", "rules"]);
    expect(existsSync(gone)).toBe(false);
    // One entry per volume.
    const both = init({ ...spec, library: join(gone, "a"), hires_library: join(gone, "b"), journal_path: join(leftover, "j") });
    expect(both.errors.map((e) => [e.code, e.path])).toEqual([["E_NOT_FOUND", gone], ["E_NOT_FOUND", leftover]]);
  });

  test("3. also through a symlink into the volume", () => {
    const gone = join(w.volumesRoot, "gone");
    symlinkSync(join(gone, "music"), join(w.dir, "share"));
    refused(init(spec, { rulesDir: join(w.dir, "share") }), "E_NOT_FOUND", null, gone);
    refused(init(spec, { rulesDir: join(w.dir, "share", "rules") }), "E_NOT_FOUND", null, gone);
    refused(init({ ...spec, library: join(w.dir, "share", "music.hq") }), "E_NOT_FOUND", null, gone);
  });

  test("3. a spec file on such a volume is not read", () => {
    const leftover = w.mkdir("Volumes", "leftover");
    const file = join(leftover, "spec.json");
    writeFileSync(file, JSON.stringify(spec));
    refused(cmdInit({ rulesDir: rules, spec: file, dryRun: false }, { volumes: w.volumes }), "E_NOT_FOUND", null, leftover);
  });

  test("a mounted volume is fine", () => {
    w.mounted.add(w.mkdir("Volumes", "share"));
    const r = init({ ...spec, library: w.mkdir("Volumes", "share", "lib"), hires_library: null, journal_path: join(w.volumesRoot, "share", "meta", "j") }, { rulesDir: join(w.volumesRoot, "share", "rules") });
    expect(r.errors).toEqual([]);
    expect(tree(join(w.volumesRoot, "share", "rules"))).toEqual(ALL);
  });

  test("4 before 5: a spec error wins over a file that exists", () => {
    w.file("config/rules/income.yaml", "mine");
    const r = init({ ...spec, income: [] });
    expect(r.errors.map((e) => e.code)).toEqual(["E_BAD_ARGS"]);
  });
});

// ---- the spec's rules ----------------------------------------------------------------

describe("the spec file", () => {
  const bad = (doc: unknown, msg: RegExp) => refused(init(doc), "E_BAD_ARGS", msg, null);
  const income = (over: Record<string, unknown>) => ({ ...spec, income: [{ ...(spec.income as object[])[0], ...over }] });
  const names = (...list: string[]) => ({ ...spec, income: list.map((name) => ({ name, path: w.mkdir("by-name", String(list.indexOf(name)), name.replaceAll("/", "_") || "_"), source_type: "web" })) });

  test("not JSON, or not an object", () => {
    for (const text of ["", "{", "income: []", "{\"income\": [],}", "\u0000"]) bad(text, /not JSON/);
    for (const doc of [[], "x", 1, null, true]) bad(JSON.stringify(doc), /must be a JSON object/);
    writeFileSync(join(w.dir, "latin1.json"), Buffer.from([0x7b, 0x22, 0xe9, 0x22, 0x3a, 0x31, 0x7d]));
    refused(cmdInit({ rulesDir: rules, spec: join(w.dir, "latin1.json"), dryRun: false }), "E_BAD_ARGS", /not JSON/);
    expect(init("\ufeff" + JSON.stringify(spec)).errors).toEqual([]); // a byte order mark is fine
  });

  test("a key missing, mistyped or unknown", () => {
    for (const key of ["income", "library", "journal_path"]) {
      const { [key]: _, ...rest } = spec;
      bad(rest, new RegExp(`^${key}: missing`));
      bad({ ...spec, [key]: 1 }, new RegExp(`^${key}: must be`));
      bad({ ...spec, [key]: null }, new RegExp(`^${key}: must be`));
    }
    bad({ ...spec, hires_library: 1 }, /^hires_library: must be/);
    bad({ ...spec, tiers: {} }, /unknown key "tiers"/);
    bad(JSON.stringify(spec).replace("{", '{"__proto__": {}, '), /unknown key "__proto__"/);
    bad({ ...spec, income: {} }, /^income: must be a list/);
    bad({ ...spec, income: ["x"] }, /^income\[0\]: must be an object/);
    for (const key of ["name", "path", "source_type"]) {
      bad(income({ [key]: undefined }), new RegExp(`^income\\[0\\]\\.${key}: missing`));
      bad(income({ [key]: 1 }), new RegExp(`^income\\[0\\]\\.${key}: must be`));
    }
    bad(income({ trust: 1 }), /^income\[0\]: unknown key "trust"/);
    bad(JSON.stringify(income({ name: "X" })).replace('"X"', '"\\ud800"'), /income\[0\]\.name: must be valid Unicode/);
  });

  test("income must not be empty", () => bad({ ...spec, income: [] }, /^income: must not be empty/));

  test("names", () => {
    bad(names(""), /income\[0\]\.name: must not be empty/);
    bad(names("x".repeat(65)), /must not be longer than 64/);
    bad(names("a/b"), /must not contain "\/"/);
    for (const c of ["a\tb", "a\nb", "\u007f", "\u0085"]) bad(income({ name: c }), /control character/);
    bad(names("-x"), /must not start with "-"/);
    bad({ ...spec, income: [spec.income, spec.income].flat().slice(1, 3).map((f) => ({ ...(f as object), name: "same" })) }, /income\[1\]\.name: "same" is already the name of income\[0\]/);
    bad({ ...spec, income: (spec.income as object[]).map((f, i) => ({ ...f, name: ["\u00e9", "e\u0301"][i] })) }, /already the name/);
    // 64 code points, not UTF-16 units; and a name with "-" elsewhere.
    expect(init(names("😀".repeat(64))).errors).toEqual([]);
    rmSync(rules, { recursive: true });
    expect(init(names("a-b", "A-b")).errors).toEqual([]);
  });

  test("source types", () => {
    for (const t of ["", "Web", "1x", "_x", "a-b", "a b", "\u00e9", "web\n"]) bad(income({ source_type: t }), /income\[0\]\.source_type: must be/);
    expect(init(income({ source_type: "a_1" })).errors).toEqual([]);
  });

  test("paths must be absolute and normalized", () => {
    const p = spec.library as string;
    for (const path of ["", "x", "./x", "~/x", `${p}/`, `${p}/.`, `${p}/..`, `${w.dir}/library/../library/music.hq`, `/${p}`, p.replace("/library", "//library"), `${p}\u0000`]) {
      bad(income({ path }), /income\[0\]\.path: must be an absolute path/);
      bad({ ...spec, library: path }, /^library: must be an absolute path/);
      bad({ ...spec, hires_library: path }, /^hires_library: must be an absolute path/);
      bad({ ...spec, journal_path: path }, /^journal_path: must be an absolute path/);
    }
  });

  test("the folders must exist", () => {
    for (const path of [join(w.dir, "nope"), w.file("a-file")]) {
      bad(income({ path }), /income\[0\]\.path: not an existing folder/);
      bad({ ...spec, library: path }, /^library: not an existing folder/);
      bad({ ...spec, hires_library: path }, /^hires_library: not an existing folder/);
    }
  });

  test("two income folders, or an income folder and a library root, must not be equal or nested", () => {
    const [a, b] = (spec.income as { path: string }[]).map((f) => f.path) as [string, string];
    const two = (x: string, y: string) => ({ ...spec, income: [x, y].map((path, i) => ({ name: `n${i}`, path, source_type: "web" })) });
    mkdirSync(join(a, "sub"));
    bad(two(a, a), /income\[0\]\.path and income\[1\]\.path: must not be the same folder/);
    bad(two(a, join(a, "sub")), /must not be the same folder, or one inside the other/);
    bad(two(join(a, "sub"), a), /must not be the same folder/);
    symlinkSync(a, join(w.dir, "alias"));
    bad(two(a, join(w.dir, "alias")), /must not be the same folder/); // by real path
    bad(two(a, join(w.dir, "alias", "sub")), /must not be the same folder/);
    const sibling = w.mkdir("income", "downloads 2"); // a name that only starts the same
    expect(init(two(a, sibling)).errors).toEqual([]);
    rmSync(rules, { recursive: true });

    for (const key of ["library", "hires_library"]) {
      bad({ ...spec, [key]: b }, new RegExp(`income\\[1\\]\\.path and ${key}: must not be`));
      bad({ ...spec, [key]: join(a, "sub") }, new RegExp(`income\\[0\\]\\.path and ${key}: must not be`)); // a library inside an income folder
    }
    expect(init({ ...spec, library: join(w.dir, "income") }).errors.map((e) => e.msg.split(":")[0])).toEqual(
      ["income[0].path and library", "income[1].path and library"], // a library that holds both
    );
  });

  test("the two library roots may be the same only by leaving hires_library out", () => {
    const lib = spec.library as string;
    mkdirSync(join(lib, "sub"));
    symlinkSync(lib, join(w.dir, "lib-alias"));
    for (const hires_library of [join(lib, "sub"), join(w.dir, "library"), join(w.dir, "lib-alias")]) {
      bad({ ...spec, hires_library }, /library and hires_library: must not be .*leave hires_library out/);
    }
  });

  test("equal after NFC counts as equal", () => {
    const nfc = w.mkdir("lib\u00e9");
    const nfd = w.mkdir("libe\u0301"); // the same folder on APFS
    bad({ ...spec, library: nfc, hires_library: nfd }, /library and hires_library: must not be/);
  });

  test("the journal: not a folder, not inside an income folder; inside a library root is fine", () => {
    const [a] = (spec.income as { path: string }[]).map((f) => f.path) as [string];
    bad({ ...spec, journal_path: w.mkdir("library", "music.meta") }, /^journal_path: must be a file/);
    bad({ ...spec, journal_path: join(a, "j.ndjson") }, /^journal_path: must not be inside income\[0\]\.path/);
    bad({ ...spec, journal_path: join(a, "no", "such", "j.ndjson") }, /^journal_path: must not be inside/);
    symlinkSync(a, join(w.dir, "alias"));
    bad({ ...spec, journal_path: join(w.dir, "alias", "new", "j.ndjson") }, /^journal_path: must not be inside/); // by real path
    expect(init({ ...spec, journal_path: join(spec.library as string, "meta", "j.ndjson") }).errors).toEqual([]);
    expect(existsSync(join(spec.library as string, "meta"))).toBe(false); // execute creates it later
    rmSync(rules, { recursive: true });
    expect(init({ ...spec, journal_path: w.file("existing.ndjson") }).errors).toEqual([]);
  });

  test("every broken rule is reported, each as an E_BAD_ARGS", () => {
    const r = init({ ...spec, library: "x", journal_path: "y", income: [{ name: "", path: "z", source_type: "Q" }] });
    expect(r.errors.map((e) => e.code)).toEqual(Array(5).fill("E_BAD_ARGS"));
    expect(r.errors.map((e) => e.msg.split(":")[0]).sort()).toEqual(
      ["income[0].name", "income[0].path", "income[0].source_type", "journal_path", "library"],
    );
  });

  test("the contract's example, with its paths moved into the test folder", () => {
    const at = (p: string) => join(w.dir, p);
    w.mkdir("Users/x/Music/fixture-income");
    w.mkdir("Volumes/music/fixture-library/music.hq");
    w.mounted.add(at("Volumes/music"));
    const doc = `{"income": [{"name": "downloads", "path": "${at("Users/x/Music/fixture-income")}", "source_type": "web"}],
      "library": "${at("Volumes/music/fixture-library/music.hq")}", "hires_library": null,
      "journal_path": "${at("Volumes/music/fixture-library/music.meta/intake-journal.ndjson")}"}`;
    expect(init(doc).errors).toEqual([]);
  });
});

function fail(e: Error): never {
  throw e;
}
