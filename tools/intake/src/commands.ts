import { existsSync, readdirSync, statSync } from "node:fs";
import { join, resolve } from "node:path";
import { unpackArchive, unpackTarget, type UnpackResult } from "./archive.ts";
import { ENGINE_VERSION } from "./assign.ts";
import { incomeFor, isDirectory, loadConfig, loadIncome, loadIncomeConfig, rulesDir, rulesFilesIn } from "./config.ts";
import { Resolver, type ResolveContext } from "./resolver.ts";
import { LockBusyError, lockedError } from "./lock.ts";
import { readSidecar, recordFilesChanged, summarize, writeRootLocked, type SidecarSummary } from "./sidecar.ts";
import { statusContext } from "./summary.ts";
import { CLI_VERSION, type IncomeFolder, type JsonError, type NoRulesError, type Sidecar } from "./types.ts";
import { ARCHIVE_EXTS, ext, isSidecarName, walkDirs } from "./util.ts";
import { codePageName, type CodePage, type CodePageBy } from "./zipnames.ts";

/**
 * `data` is the JSON envelope's payload (doc 03). It is generic so each command
 * can state its own row shape — consumers (printHuman, tests, and any future
 * in-process caller) were casting `unknown` back into the shape the command
 * had just built, which no compiler could check. The default keeps callers that
 * only care about errors/exitCode working unchanged.
 */
export interface CommandResult<T = unknown> {
  data: T;
  errors: JsonError[];
  exitCode: 0 | 1 | 2;
  /**
   * One-line hints for a person at the terminal (e.g. the beets shim failed).
   * Human mode prints them to stderr; they are never part of the `--json`
   * envelope, whose shape doc 03 fixes.
   */
  notices?: string[];
}

/** One release resolved and (unless --dry-run) written during scan/resolve. */
export interface WrittenRoot {
  id: string;
  root_path: string;
  sidecar_path: string;
  status: string;
  needs_review: boolean;
  confidence: number;
  tier_eligible: string;
  virtual: boolean;
  singles: boolean;
  albumartist: string | null;
  album: string | null;
}

export interface ResolveData {
  target: string;
  dry_run: boolean;
  written: WrittenRoot[];
  kept: string[];
}

/**
 * One archive of a scan. `code_page` is the code page the entry names were
 * decoded with (zip names that are not UTF-8, plain RAR4 names) and how it
 * was chosen: `score` (lowest penalty), `name_match` (a tie broken by the
 * archive's own name) or `order` (a tie broken by the tie order, a guess the
 * resolver flags); null when the names needed none or nothing was decided.
 */
export interface ScanArchive {
  archive: string;
  target: string;
  action: UnpackResult["action"];
  code_page: { cp: string; by: CodePageBy } | null;
}

export interface ScanBlock {
  income: string | null;
  path: string;
  dry_run: boolean;
  archives: ScanArchive[];
  written: WrittenRoot[];
  kept: string[];
  /** Doc 03 v1.3 "Scan budget": the archives this scan did not start (absolute paths), `[]` when none. */
  deferred: string[];
}

/**
 * Doc 03 v1.3 "Scan budget": once a scan has run this long it starts no new
 * unpack. The archives left are listed in `deferred` and the next scan
 * continues with them. The consumer's 15-minute cap stays the backstop.
 */
export const SCAN_UNPACK_BUDGET_MS = 10 * 60 * 1000;

/** Test seams of cmdScan. */
export interface ScanDeps {
  /** Overrides SCAN_UNPACK_BUDGET_MS. */
  budgetMs?: number;
  /** A clock in milliseconds; defaults to Date.now. */
  now?: () => number;
}

export interface CommonOpts {
  json: boolean;
  dryRun: boolean;
  force: boolean;
  filters: Record<string, string>;
}

/**
 * Doc 03 exit codes: 0 ok / 1 partial / 2 error. Keeps two envelope invariants
 * the component relies on (CR-EXT-001 CR-1): `ok` is true iff the exit code is
 * 0, and a command that produced nothing reports `data: null` rather than an
 * empty collection — exit 2 previously emitted `null` from fail() but `[]` from
 * the "nothing matched" paths, for no reason a consumer could predict.
 */
export function finish<T>(rows: T[], errors: JsonError[]): CommandResult<T[] | null> {
  if (errors.length === 0) return { data: rows, errors, exitCode: 0 };
  return rows.length > 0 ? { data: rows, errors, exitCode: 1 } : { data: null, errors, exitCode: 2 };
}

function fail(code: string, msg: string, path: string | null = null): CommandResult<null> {
  return { data: null, errors: [{ code, msg, path }], exitCode: 2 };
}

/** `E_NO_RULES`, for every command that reports it: the rules folder in use and what is in it (doc 03). */
export function noRules(msg: string): CommandResult<null> {
  const path = rulesDir();
  const error: NoRulesError = {
    code: "E_NO_RULES",
    msg: path === null ? `${msg}: no rules folder is configured (INTAKE_RULES_DIR or ~/.config/intake/config.toml)` : msg,
    path,
    path_exists: path !== null && isDirectory(path),
    found: rulesFilesIn(path),
  };
  return { data: null, errors: [error], exitCode: 2 };
}

/**
 * Resolve `target` and write its sidecars (unless --dry-run). With --force, a
 * root whose status forbids a rebuild (doc 03: placing, placed, gc_done) keeps
 * its sidecar untouched and comes back as an E_BAD_STATUS error carrying the
 * root dir as `path`; `verb` names the command in that message. For `scan`
 * (doc 03 v1.3 "A new root that grew") a grown `new` root is rebuilt and
 * listed in `written`, or kept and flagged `files_changed`.
 */
async function resolveInto(
  target: string,
  income: IncomeFolder | null,
  allIncome: readonly IncomeFolder[],
  archiveCodePages: readonly CodePage[],
  opts: CommonOpts,
  verb: string,
): Promise<{ written: WrittenRoot[]; kept: string[]; errors: JsonError[] }> {
  const ctx: ResolveContext = {
    config: loadConfig(),
    income: income ? { name: income.name, source_type: income.source_type, root: income.path } : null,
    incomeRoots: allIncome.map((i) => i.path),
    refreshGrown: verb === "scan",
    archiveCodePages,
    force: opts.force,
    now: () => new Date(),
  };
  const { roots, kept, blocked, filesChanged } = await new Resolver(ctx).resolveTree(target);
  const errors: JsonError[] = blocked.map((b) => ({
    code: "E_BAD_STATUS", msg: `cannot ${verb} --force from status ${b.status}`, path: b.dir,
  }));
  // scan: kept `new` roots whose files changed get needs_review and the
  // files_changed record (or lose the record when the files match again).
  // They stay in `kept`. A dry run writes nothing.
  if (!opts.dryRun) {
    for (const change of filesChanged) {
      const out = recordFilesChanged(change, verb);
      if ("locked" in out) errors.push(lockedError(change.dir, out.locked));
    }
  }
  const written: WrittenRoot[] = [];
  const ours = new Set<string>(); // sidecar paths this run wrote
  for (const root of roots) {
    let sidecarPath = join(root.dir, root.sidecarName);
    let id = root.sidecar.id;
    if (!opts.dryRun) {
      // Under the root's lock (sidecar.ts writeRootLocked); a dry run takes none.
      const out = writeRootLocked(root, verb, opts.force, ours);
      if ("locked" in out) {
        errors.push(lockedError(root.dir, out.locked));
        continue;
      }
      if ("blocked" in out) {
        errors.push({ code: "E_BAD_STATUS", msg: `cannot ${verb} --force from status ${out.blocked}`, path: root.dir });
        continue;
      }
      if ("kept" in out) {
        if (!kept.includes(root.dir)) kept.push(root.dir);
        continue;
      }
      sidecarPath = out.written.path;
      id = out.written.id; // a rebuild keeps the existing id
      ours.add(sidecarPath);
    }
    const s = root.sidecar;
    written.push({
      id,
      root_path: root.dir,
      sidecar_path: sidecarPath,
      status: s.status,
      needs_review: s.cluster.needs_review,
      confidence: s.cluster.confidence,
      tier_eligible: s.quality.tier_eligible,
      virtual: s.virtual,
      singles: s.singles === true,
      albumartist: s.cluster.albumartist,
      album: s.cluster.album,
    });
  }
  return { written, kept, errors };
}

export async function cmdResolve(args: string[], opts: CommonOpts): Promise<CommandResult<ResolveData | null>> {
  const targetArg = args[0];
  if (!targetArg) return fail("E_BAD_ARGS", "usage: intake resolve <path> [--force]");
  const target = resolve(targetArg);
  if (!existsSync(target) || !statSync(target).isDirectory())
    return fail("E_NOT_FOUND", "not a directory", target);
  const config = loadIncomeConfig();
  const income = incomeFor(target, config.income);
  const { written, kept, errors } = await resolveInto(target, income, config.income, config.archiveCodePages, opts, "resolve");
  const data: ResolveData = { target, dry_run: opts.dryRun, written, kept };
  // Doc 03 legal source statuses: refused roots are errors, the rest proceed
  // (exit 1 when some root was written, 2 when none was).
  if (errors.length === 0) return { data, errors, exitCode: 0 };
  return written.length > 0 ? { data, errors, exitCode: 1 } : { data: null, errors, exitCode: 2 };
}

function findArchives(root: string): string[] {
  const out: string[] = [];
  for (const e of walkDirs(root)) {
    if (e.path.endsWith(".unpacked") || e.path.includes(".unpacked/")) continue;
    for (const n of e.otherFiles) if (ARCHIVE_EXTS.has(ext(n))) out.push(join(e.path, n));
  }
  return out.sort();
}

export async function cmdScan(
  args: string[],
  opts: CommonOpts & { all: boolean },
  deps: ScanDeps = {},
): Promise<CommandResult<ScanBlock[] | null>> {
  const now = deps.now ?? Date.now;
  const started = now();
  const budgetMs = deps.budgetMs ?? SCAN_UNPACK_BUDGET_MS;
  const { income, archiveCodePages } = loadIncomeConfig();
  if (income.length === 0)
    return noRules("no income folders configured");
  loadConfig(); // a structure.yaml that cannot be used fails the scan before it unpacks anything

  let targets: IncomeFolder[];
  if (opts.all) {
    targets = income;
  } else {
    const sel = args[0];
    if (!sel) return fail("E_BAD_ARGS", "usage: intake scan <income>|--all");
    const match = income.find((i) => i.name === sel || resolve(i.path) === resolve(sel));
    if (!match) return fail("E_NOT_FOUND", `unknown income folder: ${sel}`);
    targets = [match];
  }

  const errors: JsonError[] = [];
  const data: ScanBlock[] = [];
  for (const inc of targets) {
    if (!existsSync(inc.path)) {
      errors.push({ code: "E_NOT_FOUND", msg: `income path missing: ${inc.name}`, path: inc.path });
      continue;
    }
    const archives: UnpackResult[] = [];
    const deferred: string[] = [];
    for (const arc of findArchives(inc.path)) {
      // The budget spans the whole run (every income of --all). An archive
      // already unpacked starts no unpack, so it is listed as before; one
      // not started is left for the next scan, and has no roots this run.
      if (!existsSync(unpackTarget(arc)) && now() - started >= budgetMs) {
        deferred.push(arc);
        continue;
      }
      let r: UnpackResult;
      try {
        r = await unpackArchive(arc, opts.dryRun, { codePages: archiveCodePages });
      } catch (e) {
        if (!(e instanceof LockBusyError)) throw e;
        deferred.push(arc); // another scan is unpacking it
        continue;
      }
      archives.push(r);
      if (r.action === "failed")
        errors.push({ code: "E_ARCHIVE", msg: r.error ?? "unpack failed", path: r.archive });
      if (r.action === "tool_missing")
        errors.push({ code: "E_ARCHIVE_TOOL", msg: r.error ?? "tool missing", path: r.archive });
    }
    const resolved = await resolveInto(inc.path, inc, income, archiveCodePages, opts, "scan");
    errors.push(...resolved.errors);
    const { written, kept } = resolved;
    data.push({
      income: inc.name,
      path: inc.path,
      dry_run: opts.dryRun,
      archives: archives.map((a) => ({
        archive: a.archive,
        target: a.target,
        action: a.action,
        code_page: a.codePage ? { cp: codePageName(a.codePage.cp), by: a.codePage.by } : null,
      })),
      written,
      kept,
      deferred,
    });
  }
  return finish(data, errors);
}

/**
 * Doc 03 `status --filter` keys, each the sidecar value compared as a string:
 * `true`/`false` for the flags, "" for an absent value. `tier_eligible` is an
 * alias of `tier` (one key, so giving both is giving one key twice).
 */
const FILTER_KEYS: Record<string, (s: Sidecar, dir: string) => string> = {
  id: (s) => s.id,
  status: (s) => s.status,
  needs_review: (s) => String(s.cluster.needs_review),
  income_folder: (s) => s.source.income_folder ?? "",
  source_type: (s) => s.source.source_type ?? "",
  tier: (s) => s.quality.tier_eligible,
  virtual: (s) => String(s.virtual),
  singles: (s) => String(s.singles === true),
  albumartist: (s) => s.cluster.albumartist ?? "",
  album: (s) => s.cluster.album ?? "",
  root_path: (_s, dir) => dir,
};
const FILTER_ALIASES: Record<string, string> = { tier_eligible: "tier" };

/** Resolve filter keys to their field readers; an unknown or repeated key is E_BAD_ARGS. */
function compileFilters(filters: Record<string, string>): { tests: [(s: Sidecar, dir: string) => string, string][]; errors: JsonError[] } {
  const tests: [(s: Sidecar, dir: string) => string, string][] = [];
  const errors: JsonError[] = [];
  const seen = new Map<string, string>();
  for (const [key, value] of Object.entries(filters)) {
    const canonical = Object.hasOwn(FILTER_ALIASES, key) ? FILTER_ALIASES[key]! : key;
    if (!Object.hasOwn(FILTER_KEYS, canonical)) {
      errors.push({ code: "E_BAD_ARGS", msg: `unknown --filter key: ${key}`, path: null });
      continue;
    }
    const prior = seen.get(canonical);
    if (prior !== undefined) {
      errors.push({ code: "E_BAD_ARGS", msg: `--filter key given twice: ${prior} and ${key}`, path: null });
      continue;
    }
    seen.set(canonical, key);
    tests.push([FILTER_KEYS[canonical]!, value]);
  }
  return { tests, errors };
}

export function cmdStatus(_args: string[], opts: CommonOpts): CommandResult<SidecarSummary[] | null> {
  const filters = compileFilters(opts.filters);
  if (filters.errors.length > 0) return { data: null, errors: filters.errors, exitCode: 2 };
  const income = loadIncome();
  if (income.length === 0)
    return noRules("no income folders configured");

  const summaries: (SidecarSummary & { _sort: string })[] = [];
  const errors: JsonError[] = [];
  const ctx = statusContext(); // structure.yaml once per run; it never fails status
  for (const inc of income) {
    if (!existsSync(inc.path)) continue;
    for (const e of walkDirs(inc.path)) {
      let names: string[];
      try {
        names = readdirSync(e.path);
      } catch {
        continue;
      }
      for (const n of names.filter(isSidecarName).sort()) {
        const p = join(e.path, n);
        const sc = readSidecar(p);
        if (!sc) {
          errors.push({ code: "E_PARSE", msg: "unreadable sidecar", path: p });
          continue;
        }
        const match = filters.tests.every(([field, v]) => field(sc, e.path) === v);
        if (match) summaries.push({ ...summarize(sc, e.path, ctx), _sort: p });
      }
    }
  }
  summaries.sort((a, b) => a._sort.localeCompare(b._sort));
  const data = summaries.map(({ _sort, ...rest }) => rest);
  return { data, errors, exitCode: errors.length === 0 ? 0 : 1 };
}

/** One configured income folder (doc 03 `income --json`). */
export interface IncomeRow {
  name: string;
  path: string;
  exists: boolean;
}

/**
 * The income folders from income.yaml, in file order. `path` is the absolute
 * path every other command walks (loadIncome: `~` expanded, relative paths
 * against the rules dir), so status `root_path`s start with it. Read-only.
 */
export function cmdIncome(): CommandResult<IncomeRow[] | null> {
  const income = loadIncome();
  if (income.length === 0)
    return noRules("no income folders configured");
  const data = income.map((inc) => {
    let exists = false;
    try {
      exists = statSync(inc.path).isDirectory();
    } catch {
      // missing or unreadable: exists stays false
    }
    return { name: inc.name, path: inc.path, exists };
  });
  return { data, errors: [], exitCode: 0 };
}

export interface VersionData {
  cli: string;
  schema: number;
  engine: string;
  commands: string[];
  features: string[];
}

/** `commands` is the dispatch table's key list, `features` its FEATURES (cli.ts), passed in so they cannot drift. */
export function cmdVersion(commands: readonly string[], features: readonly string[]): CommandResult<VersionData> {
  return {
    data: { cli: CLI_VERSION, schema: 1, engine: ENGINE_VERSION, commands: [...commands], features: [...features] },
    errors: [],
    exitCode: 0,
  };
}
