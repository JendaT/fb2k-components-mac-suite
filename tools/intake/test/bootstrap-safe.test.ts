// `intake bootstrap` as the component may run it (doc 03 "Setup commands",
// `bootstrap`; amendment 005, feature `bootstrap-safe`). What the walk counts
// is test/bootstrap.test.ts. Temp folders only; a temp folder stands for
// /Volumes (setup-helpers.ts).

import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { chmodSync, existsSync, linkSync, lstatSync, mkdirSync, readdirSync, readFileSync, renameSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { basename, join } from "node:path";
import { DISK_WALK, type TreeSpec, type WalkFs } from "../src/bootstrap.ts";
import { cmdBootstrap, type BootstrapOpts, type SetupDeps } from "../src/commands-setup.ts";
import { DISK_PUBLISH, type PublishFs } from "../src/publish.ts";
import { loadGenreMap, loadLabelMap } from "../src/rules.ts";
import { childEnv, runChild, runCli, setupWorld, tree, type SetupWorld } from "./setup-helpers.ts";

let w: SetupWorld;
let lib: string;
let out: string; // does not exist yet

const WRITTEN = ["docs", "docs/naming-variants-report.md", "genre-map.yaml", "label-map.yaml"];
const MAPS = ["genre-map.yaml", "label-map.yaml"];

/** A library of two collections, three artists and four releases, one name unparsed. */
beforeEach(() => {
  w = setupWorld();
  lib = join(w.dir, "lib");
  out = join(w.dir, "new", "rules");
  release("Folder A/Artist One/Artist One [2001] First (Example Label; EX001)");
  release("Folder A/Artist One/Artist One [2002] Second (Example Label; EX002)");
  release("Folder A/Artist Two/Artist Two [2003] Third (Other Label; OT001)");
  release("Folder B/Artist Three/no grammar parses this");
});
afterEach(() => w.remove());

function release(path: string, root = lib): void {
  mkdirSync(join(root, path), { recursive: true });
  writeFileSync(join(root, path, "01 Track.flac"), "x");
}

const trees = (...paths: string[]): TreeSpec[] => paths.map((path) => ({ path, weight: 1 }));

function boot(opts: Partial<BootstrapOpts> = {}, deps: SetupDeps = {}) {
  return cmdBootstrap({ trees: trees(lib), out, force: false, dryRun: false, ...opts }, { volumes: w.volumes, ...deps });
}

const codes = (r: ReturnType<typeof boot>) => r.errors.map((e) => [e.code, e.path]);

/** Refused with these errors and `data: null`, exit 2; the output folder is as it was. */
function refused(r: ReturnType<typeof boot>, errors: [string, string | null][], files: string[] = []): void {
  expect(codes(r) as unknown).toEqual(errors);
  expect(r.data).toBeNull();
  expect(r.exitCode).toBe(2);
  expect(tree(out)).toEqual(files);
}

/** A walk that must not happen: the checks answer before it. */
const NO_WALK: WalkFs = {
  readdir: (dir) => {
    throw new Error(`walked ${dir}`);
  },
  stat: () => {
    throw new Error("walked");
  },
};

// ---- the good run ----------------------------------------------------------------

describe("a run", () => {
  test("data and files", () => {
    const r = boot();
    expect(r.errors).toEqual([]);
    expect(r.exitCode).toBe(0);
    expect(r.data).toEqual({
      out,
      dry_run: false,
      trees: [{ path: lib, weight: 1 }],
      collections: 2,
      artists: 3,
      labels: 2,
      releases: 4,
      unparsed: 1,
      read_errors: 0,
      read_error_paths: [],
      report: join(out, "docs", "naming-variants-report.md"),
    });
    expect(tree(out)).toEqual(WRITTEN);
    expect(Object.keys(loadGenreMap(out).artists)).toHaveLength(r.data!.artists);
    expect(Object.keys(loadLabelMap(out).labels)).toHaveLength(r.data!.labels);
    expect(readFileSync(r.data!.report!, "utf8")).toContain("no grammar parses this");
  });

  test("--dry-run: the same counts, no report, nothing written", () => {
    const dry = boot({ dryRun: true });
    expect(existsSync(join(w.dir, "new"))).toBe(false);
    const real = boot();
    expect(dry.data).toEqual({ ...real.data!, dry_run: true, report: null });
  });

  test("through the CLI: relative paths made absolute; the rules folder is the default output", () => {
    const rules = w.mkdir("rules");
    const r = runCli(["bootstrap", "--tree", "lib", "--prior-weight", "0.5", "--json"], childEnv(w.dir, { INTAKE_RULES_DIR: rules }), w.dir);
    expect(r.code).toBe(0);
    expect(r.json()).toMatchObject({ ok: true, errors: [], data: { out: rules, dry_run: false, trees: [{ path: lib, weight: 0.5 }], releases: 4 } });
    expect(tree(rules)).toEqual(WRITTEN);
    const again = runCli(["bootstrap", "--tree", "lib", "--out", "elsewhere", "--json"], childEnv(w.dir, { INTAKE_RULES_DIR: rules }), w.dir);
    expect(again.json().data.out).toBe(join(w.dir, "elsewhere"));
  });

  test("a collection in two trees is one collection", () => {
    release("Folder A/Artist One/Artist One [2001] First (Example Label; EX001)", join(w.dir, "hires"));
    const r = boot({ trees: trees(lib, join(w.dir, "hires")) });
    expect(r.data).toMatchObject({ collections: 2, artists: 3, releases: 5 });
  });

  test("unparsed is the full count; the report lists the first 30", () => {
    for (let i = 0; i < 40; i++) release(`Folder B/Artist Three/unparseable ${String(i).padStart(2, "0")}`);
    const r = boot();
    expect(r.data!.unparsed).toBe(41);
    const listed = readFileSync(r.data!.report!, "utf8").split("\n").filter((l) => l.startsWith("- `"));
    expect(listed).toHaveLength(30);
    expect(readFileSync(r.data!.report!, "utf8")).toContain("41, the first 30");
  });

  test("an earlier report is replaced", () => {
    w.file("new/rules/docs/naming-variants-report.md", "old");
    w.file("new/rules/docs/notes.md", "mine");
    const r = boot();
    expect(readFileSync(r.data!.report!, "utf8")).toContain("# Naming variants report");
    expect(readFileSync(join(out, "docs", "notes.md"), "utf8")).toBe("mine");
  });

  test("hidden, junk and NAS folders are neither collections nor read, at any level, in any case", () => {
    const before = boot({ dryRun: true }).data;
    for (const junk of ["@eaDir", "#recycle", "#Recycle", "#snapshot", "#SNAPSHOT", ".hidden", "__MACOSX", ".AppleDouble"]) {
      release(`${junk}/Artist X/Artist X [2001] Y`);
      release(`Folder A/${junk}/Artist X [2001] Y`);
      release(`Folder A/Artist One/${junk}/Artist X [2001] Y`);
    }
    chmodSync(join(lib, "#recycle"), 0o000); // as a NAS shows it to another user
    const read: string[] = [];
    const walk: WalkFs = {
      readdir: (d) => (read.push(d), DISK_WALK.readdir(d)),
      stat: (p) => (read.push(p), DISK_WALK.stat(p)),
    };
    expect(boot({ dryRun: true }, { walk }).data).toEqual(before);
    expect(read.filter((p) => /#|@eaDir|\.hidden|MACOSX|AppleDouble/i.test(p))).toEqual([]);
    chmodSync(join(lib, "#recycle"), 0o755);
  });

  test("a folder named like an object's built-in member is an artist like any other", () => {
    release("Folder A/constructor/constructor [2001] First (toString; T1)");
    const r = boot();
    expect(loadGenreMap(out).artists["constructor"]).toEqual({ "Folder A": 1 });
    expect(loadLabelMap(out).labels["toString"]).toEqual({ "Folder A": 1 });
    expect(r.data!.artists).toBe(4);
  });
});

// ---- before the walk ---------------------------------------------------------------

describe("before the walk", () => {
  const check = (opts: Partial<BootstrapOpts>) => boot(opts, { walk: NO_WALK });

  test("no --tree", () => refused(check({ trees: [] }), [["E_BAD_ARGS", null]]));

  test("the same tree twice, or one inside another, as written or by real path", () => {
    const sub = join(lib, "Folder A");
    symlinkSync(lib, join(w.dir, "alias"));
    symlinkSync(w.dir, join(w.dir, "up"));
    for (const other of [lib, `${lib}/`, sub, join(w.dir, "alias"), join(w.dir, "alias", "Folder A"), w.dir, join(w.dir, "up", "lib"), join(lib, "Folder A", "..")]) {
      for (const pair of [[lib, other], [other, lib]]) {
        const r = check({ trees: trees(...pair) });
        expect(r.errors.map((e) => e.code)).toEqual(["E_BAD_ARGS"]);
        expect(r.errors[0]!.msg).toMatch(/the same folder, or one inside the other/);
      }
    }
    const nfd = w.mkdir("libre\u0301");
    expect(check({ trees: trees(nfd, join(w.dir, "libr\u00e9")) }).errors.map((e) => e.code)).toEqual(["E_BAD_ARGS"]);
    // A name that only starts the same is another tree.
    release("Folder A/Artist One/Artist One [2001] First", `${lib} 2`);
    expect(boot({ trees: trees(lib, `${lib} 2`) }).errors).toEqual([]);
  });

  test("no --out and no rules folder: E_NO_RULES", () => {
    const r = runCli(["bootstrap", "--tree", lib, "--json"], childEnv(w.dir));
    expect(r.code).toBe(2);
    expect(r.json()).toEqual({ ok: false, data: null, errors: [{ code: "E_NO_RULES", msg: expect.any(String), path: null, path_exists: false, found: [] }] });
  });

  test("a tree that is not a directory", () => {
    const nope = join(w.dir, "nope");
    const file = w.file("a-file");
    refused(check({ trees: trees(lib, nope, file) }), [["E_NOT_FOUND", nope], ["E_NOT_FOUND", file]]);
  });

  test("a tree or the output folder on a volume that is not mounted; nothing is created there", () => {
    const gone = join(w.volumesRoot, "gone");
    const leftover = w.mkdir("Volumes", "leftover");
    release("Folder A/Artist One/Artist One [2001] First", join(leftover, "lib"));
    mkdirSync(join(leftover, "rules"));
    const before = tree(w.volumesRoot);
    for (const dryRun of [false, true]) {
      for (const volume of [gone, leftover]) {
        refused(check({ trees: trees(join(volume, "lib")), dryRun }), [["E_NOT_FOUND", volume]]);
        refused(check({ trees: trees(lib, join(volume, "lib")), dryRun }), [["E_NOT_FOUND", volume]]);
        refused(check({ out: join(volume, "rules"), dryRun, force: true }), [["E_NOT_FOUND", volume]]);
        refused(check({ out: volume, dryRun }), [["E_NOT_FOUND", volume]]);
      }
    }
    symlinkSync(join(gone, "lib"), join(w.dir, "share"));
    refused(check({ trees: trees(join(w.dir, "share")) }), [["E_NOT_FOUND", gone]]);
    expect(tree(w.volumesRoot)).toEqual(before);
  });

  test("a map that exists, a dangling symlink included: one E_EXISTS each, on --dry-run too", () => {
    w.file("new/rules/genre-map.yaml", "mine");
    refused(check({}), [["E_EXISTS", join(out, "genre-map.yaml")]], ["genre-map.yaml"]);
    symlinkSync("/nonexistent/target", join(out, "label-map.yaml"));
    for (const dryRun of [false, true]) refused(check({ dryRun }), MAPS.map((m) => ["E_EXISTS", join(out, m)] as [string, string]), MAPS);
    expect(readFileSync(join(out, "genre-map.yaml"), "utf8")).toBe("mine");
  });

  test("the order: arguments, no rules, trees, existing maps; only the first kind is reported", () => {
    w.file("new/rules/genre-map.yaml", "mine");
    const nope = join(w.dir, "nope");
    const keep = ["genre-map.yaml"];
    expect(check({ trees: trees(nope, nope) }).errors.map((e) => e.code)).toEqual(["E_BAD_ARGS"]);
    refused(check({ trees: trees(nope) }), [["E_NOT_FOUND", nope]], keep);
    expect(runCli(["bootstrap", "--tree", nope, "--json"], childEnv(w.dir)).json().errors.map((e: { code: string }) => e.code)).toEqual(["E_NO_RULES"]);
    expect(runCli(["bootstrap", "--tree", nope, "stray", "--json"], childEnv(w.dir)).json().errors.map((e: { code: string }) => e.code)).toEqual(["E_BAD_ARGS"]);
  });
});

// ---- the walk --------------------------------------------------------------------------

describe("the walk", () => {
  const denied = () => Object.assign(new Error("EACCES"), { code: "EACCES" });
  /** The disk, with `readdir` or `stat` failing on some paths (relative to `lib`). */
  const broken = (what: "readdir" | "stat", ...paths: string[]): WalkFs => {
    const bad = new Set(paths.map((p) => join(lib, p)));
    return {
      ...DISK_WALK,
      [what]: (p: string) => {
        if (bad.has(p)) throw denied();
        return what === "readdir" ? DISK_WALK.readdir(p) : DISK_WALK.stat(p);
      },
    };
  };

  test("a collection folder that cannot be listed: E_IO, the first one, how many, nothing written", () => {
    release("Folder C/Artist Four/Artist Four [2001] First");
    const r = boot({}, { walk: broken("readdir", "Folder B", "Folder C") });
    refused(r, [["E_IO", join(lib, "Folder B")]]);
    expect(r.errors[0]!.msg).toContain("2 library folders could not be read");
    expect(boot({}, { walk: broken("readdir", "Folder C") }).errors[0]!.msg).toContain("1 library folder could not");
    expect(codes(boot({ dryRun: true }, { walk: broken("readdir", "Folder B") }))).toEqual([["E_IO", join(lib, "Folder B")]]);
    expect(codes(boot({ force: true }, { walk: broken("readdir", "Folder B") }))).toEqual([["E_IO", join(lib, "Folder B")]]);
    expect(existsSync(join(w.dir, "new"))).toBe(false);
  });

  test("the same with a real folder of mode 000", () => {
    chmodSync(join(lib, "Folder B"), 0o000);
    try {
      refused(boot(), [["E_IO", join(lib, "Folder B")]]);
    } finally {
      chmodSync(join(lib, "Folder B"), 0o755);
    }
  });

  test("a tree root that cannot be listed", () => {
    refused(boot({}, { walk: broken("readdir", "") }), [["E_IO", lib]]);
  });

  test("a share that goes away during the walk: its root is gone, or lists other folders", () => {
    const meanwhile = (act: () => void): WalkFs => {
      let done = false;
      return {
        ...DISK_WALK,
        readdir(d) {
          if (basename(d) === "Artist One" && !done) {
            done = true;
            act();
          }
          return DISK_WALK.readdir(d);
        },
      };
    };
    const aside = join(w.dir, "aside");
    const r = boot({}, { walk: meanwhile(() => renameSync(lib, aside)) });
    refused(r, [["E_IO", lib]]);
    expect(r.errors[0]!.msg).toContain("1 library folder changed while being read");
    renameSync(aside, lib);

    // Unmounted: the local folder under the mount point is empty.
    refused(boot({}, { walk: meanwhile(() => (renameSync(lib, aside), mkdirSync(lib))) }), [["E_IO", lib]]);
    rmSync(lib, { recursive: true });
    renameSync(aside, lib);

    // A collection folder came or went.
    refused(boot({}, { walk: meanwhile(() => mkdirSync(join(lib, "Folder C"))) }), [["E_IO", lib]]);
    refused(boot({}, { walk: meanwhile(() => rmSync(join(lib, "Folder C"), { recursive: true })) }), [["E_IO", lib]]);

    // With two trees, the path is the one that went away.
    const second = join(w.dir, "hires");
    release("Folder A/Artist X/Artist X [2001] First", second);
    refused(boot({ trees: trees(lib, second) }, { walk: meanwhile(() => renameSync(second, aside)) }), [["E_IO", second]]);
  });

  test("anything else that cannot be read is skipped and counted", () => {
    release("Folder A/[Releases]/Artist Five [2001] First");
    const artist = "Folder A/Artist One";
    const r = boot({}, { walk: broken("readdir", artist, "Folder A/[Releases]") });
    expect(r.errors).toEqual([]);
    expect(r.data).toMatchObject({ releases: 2, read_errors: 2, read_error_paths: [join(lib, artist), join(lib, "Folder A/[Releases]")] });
    expect(tree(out)).toEqual(WRITTEN);
    rmSync(out, { recursive: true });

    const one = boot({}, { walk: broken("stat", `${artist}/Artist One [2001] First (Example Label; EX001)`, artist) });
    expect(one.data).toMatchObject({ releases: 3, read_errors: 1, read_error_paths: [join(lib, artist)] });
    rmSync(out, { recursive: true });

    // One entry at the tree root: the others are still read.
    const root = boot({}, { walk: broken("stat", "Folder B") });
    expect(root.data).toMatchObject({ collections: 1, releases: 4, read_errors: 1, read_error_paths: [join(lib, "Folder B")] });
  });

  test("a dangling symlink is such an entry", () => {
    symlinkSync("/nonexistent/target", join(lib, "Folder A", "Artist Gone"));
    expect(boot().data).toMatchObject({ releases: 4, read_errors: 1, read_error_paths: [join(lib, "Folder A", "Artist Gone")] });
  });

  test("read_error_paths holds the first 10", () => {
    const paths = Array.from({ length: 12 }, (_, i) => `Folder A/Artist N${String(i).padStart(2, "0")}`);
    for (const p of paths) mkdirSync(join(lib, p));
    const r = boot({}, { walk: broken("readdir", ...paths) });
    expect(r.data!.read_errors).toBe(12);
    expect(r.data!.read_error_paths).toEqual(paths.slice(0, 10).map((p) => join(lib, p)));
  });

  test("no release at all: E_NOT_FOUND, path the first tree; on --dry-run and with --force too", () => {
    const empty = w.mkdir("empty");
    const hollow = w.mkdir("hollow", "Folder A", "Artist One"); // an artist folder with nothing in it
    for (const opts of [{}, { dryRun: true }, { force: true }]) {
      const r = boot({ trees: trees(empty, join(w.dir, "hollow")), ...opts });
      refused(r, [["E_NOT_FOUND", empty]]);
      expect(r.errors[0]!.msg).toBe("no release found under the trees");
    }
    expect(readdirSync(hollow)).toEqual([]);
    // --force keeps the maps there were.
    w.file("new/rules/genre-map.yaml", "mine");
    refused(boot({ trees: trees(empty), force: true }), [["E_NOT_FOUND", empty]], ["genre-map.yaml"]);
  });

  test("the trees are only read", () => {
    const before = tree(lib);
    boot();
    expect(tree(lib)).toEqual(before);
  });
});

// ---- the write phase ---------------------------------------------------------------------

describe("the write phase", () => {
  const error = (code: string) => Object.assign(new Error(code), { code });

  test("a map that appears during the walk is kept: E_EXISTS, and the other map is not left", () => {
    for (const name of MAPS) {
      const walk: WalkFs = {
        ...DISK_WALK,
        readdir(d) {
          if (basename(d) === "Artist Two") w.file(`new/rules/${name}`, "mine");
          return DISK_WALK.readdir(d);
        },
      };
      refused(boot({}, { walk }), [["E_EXISTS", join(out, name)]], [name]);
      expect(readFileSync(join(out, name), "utf8")).toBe("mine");
      rmSync(out, { recursive: true });
    }
  });

  test("one that appears between the two publishes: the first is removed again", () => {
    const publish: PublishFs = {
      ...DISK_PUBLISH,
      link(from, to) {
        if (to.endsWith("label-map.yaml")) writeFileSync(to, "mine");
        linkSync(from, to);
      },
    };
    refused(boot({}, { publish }), [["E_EXISTS", join(out, "label-map.yaml")]], ["label-map.yaml"]);
    expect(readFileSync(join(out, "label-map.yaml"), "utf8")).toBe("mine");
  });

  test("two runs at once: one pair of maps", () => {
    let inner: ReturnType<typeof boot> | null = null;
    const publish: PublishFs = {
      ...DISK_PUBLISH,
      link(from, to) {
        if (inner === null) inner = boot();
        linkSync(from, to);
      },
    };
    const outer = boot({}, { publish });
    expect(inner!.errors).toEqual([]);
    expect(codes(outer)).toEqual([["E_EXISTS", join(out, "genre-map.yaml")]]);
    expect(tree(out)).toEqual(WRITTEN);
  });

  test("a write that fails on either map leaves neither: E_IO, path the map", () => {
    for (const name of MAPS) {
      for (const op of ["create", "link"] as const) {
        const publish: PublishFs = {
          ...DISK_PUBLISH,
          [op]: (a: string, b: string) => {
            if ((op === "create" ? a : b).includes(name)) throw error("ENOSPC");
            DISK_PUBLISH[op](a, b);
          },
        };
        refused(boot({}, { publish }), [["E_IO", join(out, name)]]);
      }
    }
  });

  test("an output folder that cannot be created or written", () => {
    const locked = w.mkdir("locked");
    chmodSync(locked, 0o555);
    try {
      for (const dir of [locked, join(locked, "rules")]) {
        expect(codes(boot({ out: dir }))).toEqual([["E_IO", join(dir, "genre-map.yaml")]]);
      }
    } finally {
      chmodSync(locked, 0o755);
    }
    const file = w.file("a-file", "mine");
    expect(codes(boot({ out: file }))).toEqual([["E_IO", join(file, "genre-map.yaml")]]);
    expect(readFileSync(file, "utf8")).toBe("mine");
  });

  test("the output folder's volume is checked again: unmounted during the walk, nothing is written", () => {
    const share = w.mkdir("Volumes", "share");
    w.mounted.add(share);
    const walk: WalkFs = {
      ...DISK_WALK,
      readdir(d) {
        if (basename(d) === "Artist Two") w.mounted.delete(share);
        return DISK_WALK.readdir(d);
      },
    };
    expect(codes(boot({ out: join(share, "rules") }, { walk }))).toEqual([["E_NOT_FOUND", share]]);
    expect(tree(share)).toEqual([]);
    w.mounted.add(share);
    expect(boot({ out: join(share, "rules") }).errors).toEqual([]);
  });

  test("a report that cannot be written: the maps stay, report is null", () => {
    const publish: PublishFs = { ...DISK_PUBLISH, rename: () => { throw error("ENOSPC"); } };
    const r = boot({}, { publish });
    expect(r.errors).toEqual([]);
    expect(r.exitCode).toBe(0);
    expect(r.data!.report).toBeNull();
    expect(tree(out)).toEqual(["docs", ...MAPS]);
    rmSync(out, { recursive: true });

    w.file("new/rules/docs", "a file where the folder goes");
    expect(boot().data!.report).toBeNull();
    expect(tree(out)).toEqual(["docs", ...MAPS]);
  });

  test("--force replaces both maps, whatever is there, and the report", () => {
    w.file("new/rules/genre-map.yaml", "old");
    symlinkSync("/nonexistent/target", join(out, "label-map.yaml"));
    w.file("new/rules/docs/naming-variants-report.md", "old");
    expect(boot({ force: true }).errors).toEqual([]);
    expect(tree(out)).toEqual(WRITTEN);
    expect(lstatSync(join(out, "label-map.yaml")).isFile()).toBe(true);
    expect(Object.keys(loadGenreMap(out).artists)).toHaveLength(3);
    expect(Object.keys(loadLabelMap(out).labels)).toHaveLength(2);
  });

  test("--force: a map already replaced stays when the second fails", () => {
    w.file("new/rules/genre-map.yaml", "old");
    w.file("new/rules/label-map.yaml", "old");
    const publish: PublishFs = {
      ...DISK_PUBLISH,
      rename(a, b) {
        if (b.endsWith("label-map.yaml")) throw error("EIO");
        renameSync(a, b);
      },
    };
    expect(codes(boot({ force: true }, { publish }))).toEqual([["E_IO", join(out, "label-map.yaml")]]);
    expect(Object.keys(loadGenreMap(out).artists)).toHaveLength(3);
    expect(readFileSync(join(out, "label-map.yaml"), "utf8")).toBe("old");
    expect(tree(out)).toEqual(MAPS);
  });
});

// ---- stop signals --------------------------------------------------------------------------

describe("stop signals", () => {
  /** A child that runs bootstrap with `deps` (code), prints the result and exits as the CLI would. */
  const child = (deps: string) =>
    runChild(
      `
      import { linkSync } from "node:fs";
      import { cmdBootstrap } from "@/commands-setup.ts";
      import { DISK_WALK } from "@/bootstrap.ts";
      import { DISK_PUBLISH } from "@/publish.ts";
      const opts = { trees: [{ path: ${JSON.stringify(lib)}, weight: 1 }], out: ${JSON.stringify(out)}, force: false, dryRun: false };
      const r = cmdBootstrap(opts, ${deps});
      console.log(JSON.stringify(r));
      process.exit(r.exitCode);`,
      childEnv(w.dir),
    );

  test("one during the walk ends the CLI at once, with nothing written", () => {
    for (const signal of ["SIGTERM", "SIGINT", "SIGHUP"]) {
      for (const at of ["lib", "Folder B", "Artist Two"]) {
        const r = child(`{ walk: { ...DISK_WALK, readdir: (d) => {
          if (d.endsWith("/${at}")) process.kill(process.pid, "${signal}");
          return DISK_WALK.readdir(d);
        } } }`);
        expect({ signal, at, ended: r.signal, stdout: r.stdout }).toEqual({ signal, at, ended: signal as never, stdout: "" });
        expect(existsSync(join(w.dir, "new"))).toBe(false);
      }
    }
  });

  test("one during the write phase is held: both maps, the report, the usual result", () => {
    for (const signal of ["SIGTERM", "SIGINT", "SIGHUP"]) {
      for (const at of ["genre-map.yaml", "label-map.yaml"]) {
        const r = child(`{ publish: { ...DISK_PUBLISH, link: (a, b) => {
          if (b.endsWith("/${at}")) process.kill(process.pid, "${signal}");
          linkSync(a, b);
        } } }`);
        expect({ signal, at, code: r.code, ended: r.signal, stderr: r.stderr }).toEqual({ signal, at, code: 0, ended: null, stderr: "" });
        expect(JSON.parse(r.stdout)).toMatchObject({ errors: [], data: { releases: 4, report: join(out, "docs", "naming-variants-report.md") } });
        expect(tree(out)).toEqual(WRITTEN);
        rmSync(out, { recursive: true });
      }
    }
  });

  test("the handlers are gone afterwards", () => {
    boot();
    for (const s of ["SIGTERM", "SIGINT", "SIGHUP"] as const) expect(process.listenerCount(s)).toBe(0);
  });
});
