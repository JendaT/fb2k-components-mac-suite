// Setup commands: init, bootstrap, doctor (doc 03 "Setup commands",
// amendment 005). src/setupargs.ts has checked the options; none of them
// addresses a root or takes an album lock.

import { lstatSync, mkdirSync, readFileSync, statSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { bootstrapTrees, type TreeSpec, type WalkFs } from "./bootstrap.ts";
import { noRules, type CommandResult } from "./commands.ts";
import { entryExists, isDirectory, rulesDir, rulesFilesIn } from "./config.ts";
import { checkSpec, isNormalizedPath, parseSpecJson, pathsOverlap, rulesFileTexts, specPaths } from "./initspec.ts";
import { holdStopSignals } from "./proc.ts";
import { errorCode, existsError, ioError, publishNew, replaceFile, type NewFile, type PublishFs } from "./publish.ts";
import { genreMapText, labelMapText } from "./rules.ts";
import type { JsonError } from "./types.ts";
import { round2 } from "./util.ts";
import { unmountedVolume, type VolumeFs } from "./volumes.ts";

/** Seams for the tests; each defaults to the real one. */
export interface SetupDeps {
  volumes?: VolumeFs;
  publish?: PublishFs;
  walk?: WalkFs;
}

function failed(errors: JsonError[]): CommandResult<null> {
  return { data: null, errors, exitCode: 2 };
}

const badArgs = (msg: string, path: string | null = null): JsonError => ({ code: "E_BAD_ARGS", msg, path });

/** `E_NOT_FOUND` for each /Volumes/<name> that one of `paths` lies in and that is not mounted. */
function volumeErrors(paths: readonly string[], volumes: VolumeFs | undefined): JsonError[] {
  const missing = new Set(paths.map((p) => unmountedVolume(p, volumes)).filter((v): v is string => v !== null));
  return [...missing].map((path) => ({ code: "E_NOT_FOUND", msg: "this volume is not mounted", path }));
}

// ---- init ---------------------------------------------------------------------

export interface InitOpts {
  rulesDir: string | null;
  spec: string | null;
  dryRun: boolean;
}

export interface InitData {
  rules_dir: string;
  dry_run: boolean;
  /** Absolute, in the order they are published. */
  files: string[];
  found: string[];
}

/** Doc 03 "Setup commands", `init`: the checks in its order, then the three files, all or none. */
export function cmdInit(opts: InitOpts, deps: SetupDeps = {}): CommandResult<InitData | null> {
  const dir = opts.rulesDir;
  const usage = "usage: intake init --rules-dir <abs> --spec <file> [--dry-run]";
  if (dir === null || opts.spec === null) return failed([badArgs(`${dir === null ? "--rules-dir" : "--spec"} is missing; ${usage}`)]);
  if (!isNormalizedPath(dir))
    return failed([badArgs(`--rules-dir must be an absolute path with no ".", ".." or empty part and no "/" at the end, got ${dir}`)]);
  if (isOccupied(dir, deps.volumes)) return failed([badArgs("--rules-dir is not a folder", dir)]);

  const specFile = resolve(opts.spec);
  const specUnmounted = volumeErrors([specFile], deps.volumes);
  if (specUnmounted.length > 0) return failed(specUnmounted);
  let bytes: Uint8Array;
  try {
    bytes = readFileSync(specFile);
  } catch (e) {
    return failed([{ code: "E_NOT_FOUND", msg: `cannot read the spec file: ${messageOf(e)}`, path: specFile }]);
  }
  const json = parseSpecJson(bytes);
  const unmounted = volumeErrors([dir, ...("doc" in json ? specPaths(json.doc) : [])], deps.volumes);
  if (unmounted.length > 0) return failed(unmounted);

  if ("error" in json) return failed([badArgs(json.error)]);
  const checked = checkSpec(json.doc);
  if ("errors" in checked) return failed(checked.errors.map((msg) => badArgs(msg)));

  const files: NewFile[] = rulesFileTexts(checked.spec).map(({ name, text }) => ({ path: join(dir, name), text }));
  const existing = files.filter((f) => entryExists(f.path));
  if (existing.length > 0) return failed(existing.map((f) => existsError(f.path)));

  const data: InitData = { rules_dir: dir, dry_run: opts.dryRun, files: files.map((f) => f.path), found: rulesFilesIn(dir) };
  if (!opts.dryRun) {
    const failure = holdStopSignals(() => makeDir(dir, files[0]!.path) ?? publishNew(files, deps.publish));
    if (failure !== null) return failed([failure]);
  }
  return { data, errors: [], exitCode: 0 };
}

/**
 * Something that is not a folder is at `dir`, or at one of its parents. A
 * symlink that leads nowhere counts, unless it leads to a volume that is
 * not mounted: that is reported as such.
 */
function isOccupied(dir: string, volumes: VolumeFs | undefined): boolean {
  try {
    return !statSync(dir).isDirectory();
  } catch (e) {
    if (errorCode(e) === "ENOTDIR") return true;
  }
  try {
    return lstatSync(dir).isSymbolicLink() && unmountedVolume(dir, volumes) === null;
  } catch {
    return false;
  }
}

/** Create a folder and its missing parents. Null, or `E_IO` for `file`, which cannot be written then. */
function makeDir(dir: string, file: string): JsonError | null {
  try {
    mkdirSync(dir, { recursive: true });
    return null;
  } catch (e) {
    return ioError(file, e);
  }
}

// ---- bootstrap ------------------------------------------------------------------

export interface BootstrapOpts {
  trees: TreeSpec[];
  out: string | null;
  force: boolean;
  dryRun: boolean;
}

export interface BootstrapData {
  out: string;
  dry_run: boolean;
  trees: TreeSpec[];
  collections: number;
  artists: number;
  labels: number;
  releases: number;
  unparsed: number;
  read_errors: number;
  read_error_paths: string[];
  report: string | null;
}

/** `read_error_paths` lists at most this many. */
const READ_ERRORS_SHOWN = 10;

/** Doc 03 "Setup commands", `bootstrap`: the checks, the walk, then the write phase. */
export function cmdBootstrap(opts: BootstrapOpts, deps: SetupDeps = {}): CommandResult<BootstrapData | null> {
  const trees = opts.trees.map((t) => ({ path: resolve(t.path), weight: t.weight }));
  if (trees.length === 0)
    return failed([badArgs("usage: intake bootstrap --tree <path>... [--prior-weight <w>] [--out <dir>] [--force] [--dry-run]")]);
  const treeErrors = treeArgErrors(trees);
  if (treeErrors.length > 0) return failed(treeErrors);

  const outDir = opts.out ?? rulesDir();
  if (outDir === null) return noRules("no output folder (--out)");
  const out = resolve(outDir);

  const missing = [...volumeErrors([...trees.map((t) => t.path), out], deps.volumes)];
  for (const { path } of trees) {
    if (unmountedVolume(path, deps.volumes) === null && !isDirectory(path))
      missing.push({ code: "E_NOT_FOUND", msg: "tree is not a directory", path });
  }
  if (missing.length > 0) return failed(missing);

  const genrePath = join(out, "genre-map.yaml");
  const labelPath = join(out, "label-map.yaml");
  if (!opts.force) {
    const existing = [genrePath, labelPath].filter(entryExists);
    if (existing.length > 0) return failed(existing.map(existsError));
  }

  const walk = bootstrapTrees(trees, deps.walk);
  const gone = walk.unreadable.length > 0 ? walk.unreadable : walk.changed;
  if (gone.length > 0) {
    const what = walk.unreadable.length > 0 ? "could not be read" : "changed while being read (a share that went away?)";
    return failed([{ code: "E_IO", msg: `${gone.length} library folder${gone.length === 1 ? "" : "s"} ${what}; no map was written`, path: gone[0]! }]);
  }
  if (walk.stats.releases === 0)
    return failed([{ code: "E_NOT_FOUND", msg: "no release found under the trees", path: trees[0]!.path }]);

  const data: BootstrapData = {
    out,
    dry_run: opts.dryRun,
    trees,
    ...walk.stats,
    read_errors: walk.readErrors.length,
    read_error_paths: walk.readErrors.slice(0, READ_ERRORS_SHOWN),
    report: null,
  };
  if (!opts.dryRun) {
    const maps: NewFile[] = [
      { path: genrePath, text: genreMapText(walk.genre) },
      { path: labelPath, text: labelMapText(walk.labels) },
    ];
    const report: NewFile = { path: join(out, "docs", "naming-variants-report.md"), text: walk.report };
    const errors = holdStopSignals(() => {
      const unmounted = volumeErrors([out], deps.volumes);
      if (unmounted.length > 0) return unmounted;
      const failure = makeDir(out, genrePath) ?? (opts.force ? replaceMaps(maps, deps.publish) : publishNew(maps, deps.publish));
      if (failure !== null) return [failure];
      if (writeReport(report, deps)) data.report = report.path;
      return [];
    });
    if (errors.length > 0) return failed(errors);
  }
  return { data, errors: [], exitCode: 0 };
}

/** A bad weight, or trees that are the same folder or one inside another. */
function treeArgErrors(trees: readonly TreeSpec[]): JsonError[] {
  const errors: JsonError[] = [];
  for (const [i, t] of trees.entries()) {
    // Positive and finite once rounded (round2 of 1e307 overflows). A weight
    // that rounds to 0 is allowed here: its zero counts load as inert. The
    // argument parser refuses one a user types (setupargs.ts).
    if (!Number.isFinite(round2(t.weight)) || !(t.weight > 0)) errors.push(badArgs(`--prior-weight must be a number above 0, got ${t.weight}`, t.path));
    for (const other of trees.slice(0, i)) {
      if (pathsOverlap(other.path, t.path)) errors.push(badArgs(`--tree ${other.path} and --tree ${t.path} are the same folder, or one inside the other`, t.path));
    }
  }
  return errors;
}

/** --force: each map replaced atomically, the pair not. */
function replaceMaps(maps: readonly NewFile[], fs: PublishFs | undefined): JsonError | null {
  for (const m of maps) {
    const failure = replaceFile(m, fs);
    if (failure !== null) return failure;
  }
  return null;
}

/** The naming report, over an earlier one. False when it could not be written: the maps stay. */
function writeReport(report: NewFile, deps: SetupDeps): boolean {
  if (unmountedVolume(report.path, deps.volumes) !== null) return false;
  return (makeDir(dirname(report.path), report.path) ?? replaceFile(report, deps.publish)) === null;
}

function messageOf(e: unknown): string {
  return e instanceof Error ? e.message : String(e);
}
