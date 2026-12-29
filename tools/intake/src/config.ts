import { existsSync, lstatSync, readFileSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { isAbsolute, join, resolve } from "node:path";
import type { AssignConfig, IncomeFolder, P3Config, ResolverConfig } from "./types.ts";
import { codePageName, DEFAULT_CODE_PAGE_ORDER, parseCodePageName, type CodePage } from "./zipnames.ts";

export const DEFAULT_CONFIG: ResolverConfig = {
  weights: { purity: 0.35, seq: 0.25, artifacts: 0.15, name_parse: 0.15, quality_homog: 0.1 },
  thresholds: { resolved: 0.8, review: 0.5 },
  lossy_tolerance_kbps: 256,
  hires: { bit_depth_over: 16, sample_rate_over: 48000 },
};

export const DEFAULT_CONFIG_FILE = join(homedir(), ".config", "intake", "config.toml");

/**
 * The intake config file: INTAKE_CONFIG_FILE, else ~/.config/intake/config.toml.
 * The test preload points INTAKE_CONFIG_FILE at a file that does not exist,
 * so no test reads the real one.
 */
export function configFile(env: Record<string, string | undefined> = process.env): string {
  return env.INTAKE_CONFIG_FILE || DEFAULT_CONFIG_FILE;
}

/**
 * config.toml parsed; null when there is none. A file that cannot be read or
 * parsed, or whose `rules_dir` or `python` is not a string, throws a
 * RulesError (E_BAD_RULES): taken as "no configuration" it would send the
 * person looking for a missing file, and beets to another Python. Only what
 * needs a value of it reads the file: not `version`, `init`, `bootstrap
 * --out`, nor anything whose environment variable is set.
 */
export function readConfigToml(path: string = configFile()): Record<string, unknown> | null {
  if (!existsSync(path)) return null;
  let doc: Record<string, unknown>;
  try {
    doc = Bun.TOML.parse(readFileSync(path, "utf8")) as Record<string, unknown>;
  } catch (e) {
    throw new RulesError(path, null, e instanceof Error ? e.message : String(e));
  }
  for (const key of ["rules_dir", "python"])
    if (doc[key] !== undefined && typeof doc[key] !== "string") throw new RulesError(path, key, `must be a path in quotes, got ${shown(doc[key])}`);
  return doc;
}

/**
 * config.toml `python = "..."`: the Python interpreter for the beets shim and
 * tag_io (src/python.ts pythonInterpreter), a leading `~/` expanded. Null when
 * unset or empty.
 */
export function configPython(path: string = configFile()): string | null {
  const python = readConfigToml(path)?.["python"];
  if (typeof python !== "string" || python.trim() === "") return null;
  return python.trim().replace(/^~(?=\/)/, homedir());
}

/** Locate the rules dir: INTAKE_RULES_DIR env, else config.toml `rules_dir` (configFile()). */
export function rulesDir(): string | null {
  const env = process.env.INTAKE_RULES_DIR;
  if (env) return resolve(env);
  const dir = readConfigToml()?.["rules_dir"];
  if (typeof dir === "string") return resolve(dir.replace(/^~(?=\/)/, homedir()));
  return null;
}

/** The rules files a first setup is about, in the order doc 03 lists them (`found`). */
export const SETUP_RULES_FILES = ["income.yaml", "structure.yaml", "styles.yaml", "genre-map.yaml", "label-map.yaml"] as const;

/** A file system entry of any kind is at `path`: a dangling symlink counts. */
export function entryExists(path: string): boolean {
  try {
    lstatSync(path);
    return true;
  } catch {
    return false;
  }
}

/** An existing directory (symlinks followed). */
export function isDirectory(path: string): boolean {
  try {
    return statSync(path).isDirectory();
  } catch {
    return false;
  }
}

/** Which of SETUP_RULES_FILES exist in `dir` (doc 03 `found`, of E_NO_RULES and `init`). */
export function rulesFilesIn(dir: string | null): string[] {
  return dir === null ? [] : SETUP_RULES_FILES.filter((name) => entryExists(join(dir, name)));
}

/**
 * A rules file the CLI cannot use: a YAML syntax error, or a value the CLI
 * checks and refuses (income.yaml, structure.yaml, the maps' entries), or
 * the same in config.toml (readConfigToml). The message names
 * the file and, when known, the key. cli.ts reports it as `E_BAD_RULES`
 * (exit 2, `path` = the file) for the command that loaded the file.
 */
export class RulesError extends Error {
  constructor(
    readonly file: string,
    readonly key: string | null,
    detail: string,
  ) {
    super(`${file}: ${key === null ? "" : `${key}: `}${detail}`);
    this.name = "RulesError";
  }
}

/** A value as an error message shows it. */
export function shown(v: unknown): string {
  if (v === null || v === undefined) return "null";
  if (Array.isArray(v)) return "a list";
  if (typeof v === "object") return "a mapping";
  return typeof v === "string" ? JSON.stringify(v) : String(v);
}

/**
 * Parse a rules file (income.yaml, structure.yaml, the maps); undefined when
 * it does not exist. A YAML syntax error throws a RulesError naming the file;
 * a read error (I/O) is thrown as it is.
 */
export function parseRulesYaml(path: string): unknown {
  if (!existsSync(path)) return undefined;
  const text = readFileSync(path, "utf8");
  try {
    return Bun.YAML.parse(text);
  } catch (e) {
    throw new RulesError(path, null, e instanceof Error ? e.message : String(e));
  }
}

type Mapping = Record<string, unknown>;

/** A leading `~/` expanded; a relative path is relative to the rules dir. */
function rulesPath(dir: string, path: string): string {
  const p = path.replace(/^~(?=\/)/, homedir());
  return isAbsolute(p) ? p : resolve(dir, p);
}

/**
 * What a person should hear about this run's settings although nothing is
 * refused: a key nothing reads, an income folder that is not there. cli.ts
 * prints it in human mode; the `--json` envelope never carries it.
 */
export const runNotices = new Set<string>();

/** A value that must be a mapping, or absent (null: a key with nothing under it). */
function mapping(v: unknown, file: string, key: string | null): Mapping | null {
  if (v === undefined || v === null) return null;
  if (typeof v !== "object" || Array.isArray(v)) throw new RulesError(file, key, `must be a mapping, got ${shown(v)}`);
  return v as Mapping;
}

/** Load a rules file's top-level mapping, noting the keys that are not in `known`. */
function readSections(file: string, known: readonly string[]): Mapping | null {
  const doc = mapping(parseRulesYaml(file), file, null);
  if (doc) noteUnknown(doc, known, file, "");
  return doc;
}

function noteUnknown(m: Mapping, known: readonly string[], file: string, prefix: string): void {
  for (const k of Object.keys(m)) if (!known.includes(k)) runNotices.add(`${file}: ${prefix}${k} is not a setting intake knows; it is ignored`);
}

/** Checks a finite number in `min`..`max`. */
function numberIn(v: unknown, file: string, key: string, min: number, max: number): number {
  if (typeof v === "number" && Number.isFinite(v) && v >= min && v <= max) return v;
  const range = max === Infinity ? `of ${min} or more` : `from ${min} to ${max}`;
  const comma = typeof v === "string" && /^\d+,\d+$/.test(v) ? "; write a decimal with a point" : "";
  throw new RulesError(file, key, `must be a number ${range}, got ${shown(v)}${comma}`);
}

/**
 * Merge a mapping of numbers over its defaults, `into`. `max` is each key's
 * upper limit (the lower one is 0). A key it does not list is refused: Bun
 * reads the inline `{ confidence: 0,6 }` as confidence 0 and a key "6".
 */
function mergeNumbers<T extends { [K in keyof T]: number }>(
  into: T, v: unknown, file: string, key: string, max: Record<keyof T & string, number>,
): void {
  const m = mapping(v, file, key);
  if (!m) return;
  for (const k of Object.keys(m)) {
    if (Object.hasOwn(max, k)) continue;
    const comma = /^\d+$/.test(k) ? "; write a decimal with a point, not a comma" : "";
    throw new RulesError(file, `${key}.${k}`, `unknown key (allowed: ${Object.keys(max).join(", ")})${comma}`);
  }
  for (const [k, limit] of Object.entries(max) as [keyof T & string, number][])
    if (m[k] !== undefined) into[k] = numberIn(m[k], file, `${key}.${k}`, 0, limit) as T[typeof k];
}

const STRUCTURE_SECTIONS = ["resolver", "tiers", "assign", "naming", "journal", "gc"];

const readStructure = (file: string): Mapping | null => readSections(file, STRUCTURE_SECTIONS);

/**
 * Load resolver config: structure.yaml `resolver:` section merged over
 * defaults. A value of the wrong type or out of range is a RulesError.
 */
export function loadConfig(dir: string | null = rulesDir()): ResolverConfig {
  const cfg: ResolverConfig = structuredClone(DEFAULT_CONFIG);
  if (!dir) return cfg;
  const file = join(dir, "structure.yaml");
  const r = mapping(readStructure(file)?.["resolver"], file, "resolver");
  if (!r) return cfg;
  noteUnknown(r, ["weights", "thresholds", "lossy_tolerance_kbps", "hires"], file, "resolver.");
  mergeNumbers(cfg.weights, r["weights"], file, "resolver.weights", { purity: 1, seq: 1, artifacts: 1, name_parse: 1, quality_homog: 1 });
  mergeNumbers(cfg.thresholds, r["thresholds"], file, "resolver.thresholds", { resolved: 1, review: 1 });
  if (r["lossy_tolerance_kbps"] !== undefined)
    cfg.lossy_tolerance_kbps = numberIn(r["lossy_tolerance_kbps"], file, "resolver.lossy_tolerance_kbps", 0, Infinity);
  mergeNumbers(cfg.hires, r["hires"], file, "resolver.hires", { bit_depth_over: Infinity, sample_rate_over: Infinity });
  return cfg;
}

export const DEFAULT_ASSIGN_CONFIG: AssignConfig = {
  weights: { artist: 0.5, label: 0.25, similar: 0.15, style: 0.1 },
  short_circuit: { min_releases: 2, confidence: 0.95 },
  needs_review: { confidence: 0.6, margin: 0.2 },
  shim_accept_distance: 0.15,
  shim_timeout_s: 180,
  naming: {
    release: "{artist} [{year}] {album} ({label}; {catno})",
    release_no_label: "{artist} [{year}] {album}",
  },
  tiers: {},
};

/** The placeholders of the `naming:` templates (assign.ts buildTargetPath). */
const PLACEHOLDERS = ["artist", "year", "album", "label", "catno"];

function namingTemplate(v: unknown, file: string, key: string): string {
  if (typeof v !== "string" || v.trim() === "") throw new RulesError(file, key, `must be a folder name template, got ${shown(v)}`);
  for (const [whole, name] of v.matchAll(/\{([^{}]*)\}/g))
    if (!PLACEHOLDERS.includes(name!))
      throw new RulesError(file, key, `unknown placeholder ${whole} (allowed: ${PLACEHOLDERS.map((p) => `{${p}}`).join(", ")})`);
  return v;
}

/**
 * Load assign config: structure.yaml `assign:`/`naming:`/`tiers:` over
 * defaults. A value of the wrong type or out of range, an unknown naming
 * placeholder and a tier without a root throw a RulesError (E_BAD_RULES).
 * Other keys of a tier (the `gate` and `growth` of older files) are ignored.
 */
export function loadAssignConfig(dir: string | null = rulesDir()): AssignConfig {
  const cfg: AssignConfig = structuredClone(DEFAULT_ASSIGN_CONFIG);
  if (!dir) return cfg;
  const file = join(dir, "structure.yaml");
  const doc = readStructure(file);
  if (!doc) return cfg;
  const a = mapping(doc["assign"], file, "assign");
  if (a) {
    noteUnknown(a, ["weights", "short_circuit", "needs_review", "shim_accept_distance", "shim_timeout_s"], file, "assign.");
    mergeNumbers(cfg.weights, a["weights"], file, "assign.weights", { artist: 1, label: 1, similar: 1, style: 1 });
    mergeNumbers(cfg.short_circuit, a["short_circuit"], file, "assign.short_circuit", { min_releases: Infinity, confidence: 1 });
    mergeNumbers(cfg.needs_review, a["needs_review"], file, "assign.needs_review", { confidence: 1, margin: 1 });
    if (a["shim_accept_distance"] !== undefined)
      cfg.shim_accept_distance = numberIn(a["shim_accept_distance"], file, "assign.shim_accept_distance", 0, 1);
    const timeout = a["shim_timeout_s"];
    if (timeout !== undefined) {
      if (typeof timeout !== "number" || !Number.isFinite(timeout) || timeout <= 0)
        throw new RulesError(file, "assign.shim_timeout_s", `must be a number of seconds above 0, got ${shown(timeout)}`);
      cfg.shim_timeout_s = timeout;
    }
  }
  const naming = mapping(doc["naming"], file, "naming");
  if (naming) {
    noteUnknown(naming, ["release", "release_no_label"], file, "naming.");
    for (const k of ["release", "release_no_label"] as const)
      if (naming[k] !== undefined) cfg.naming[k] = namingTemplate(naming[k], file, `naming.${k}`);
  }
  for (const [name, def] of Object.entries(mapping(doc["tiers"], file, "tiers") ?? {})) {
    const root = mapping(def, file, `tiers.${name}`)?.["root"];
    if (typeof root !== "string" || root.trim() === "")
      throw new RulesError(file, `tiers.${name}.root`, `must be the path of the library folder, got ${shown(root)}`);
    cfg.tiers[name] = { root: rulesPath(dir, root) };
  }
  return cfg;
}

/** Load execute/gc config: structure.yaml `journal:` and `gc:` sections. A null or empty path is an unset one. */
export function loadP3Config(dir: string | null = rulesDir()): P3Config {
  const cfg: P3Config = { journal_path: null, gc: { dj_zone: null, dj_collections: [] } };
  if (!dir) return cfg;
  const file = join(dir, "structure.yaml");
  const doc = readStructure(file);
  if (!doc) return cfg;
  const path = (v: unknown, key: string): string | null => {
    if (v === undefined || v === null || v === "") return null;
    if (typeof v !== "string") throw new RulesError(file, key, `must be a path, got ${shown(v)}`);
    return rulesPath(dir, v);
  };
  const journal = mapping(doc["journal"], file, "journal");
  if (journal) {
    noteUnknown(journal, ["path"], file, "journal.");
    cfg.journal_path = path(journal["path"], "journal.path");
  }
  const gc = mapping(doc["gc"], file, "gc");
  if (gc) {
    noteUnknown(gc, ["dj_zone", "dj_collections"], file, "gc.");
    cfg.gc.dj_zone = path(gc["dj_zone"], "gc.dj_zone");
    const list = gc["dj_collections"] ?? [];
    if (!Array.isArray(list)) throw new RulesError(file, "gc.dj_collections", `must be a list of collection names, got ${shown(list)}`);
    cfg.gc.dj_collections = list.map((x, i) => {
      if (typeof x !== "string") throw new RulesError(file, `gc.dj_collections[${i}]`, `must be a collection name in quotes, got ${shown(x)}`);
      return x;
    });
  }
  return cfg;
}

export interface IncomeConfig {
  income: IncomeFolder[];
  /**
   * Top-level `archive_code_pages`: code pages ("cp852", ...) that come
   * first, in this order, when the code page of archive entry names is a tie
   * (zipnames.ts chooseCodePage). Empty when the key is absent.
   */
  archiveCodePages: CodePage[];
}

/**
 * `archive_code_pages` checked: a list of distinct names from cp437, cp852,
 * cp1252, cp1250. Anything else throws a RulesError, as a YAML syntax error
 * in income.yaml does (cli.ts reports it as E_BAD_RULES, exit 2), so a typo
 * is never ignored.
 */
function archiveCodePages(value: unknown, file: string): CodePage[] {
  if (value === undefined) return [];
  const allowed = DEFAULT_CODE_PAGE_ORDER.map(codePageName).join(", ");
  const bad = (what: string) => new RulesError(file, "archive_code_pages", `${what} (allowed: ${allowed})`);
  if (!Array.isArray(value)) throw bad("must be a list of code page names");
  const out: CodePage[] = [];
  for (const item of value) {
    const cp = typeof item === "string" ? parseCodePageName(item) : null;
    if (cp === null) throw bad(`unknown code page ${JSON.stringify(item)}`);
    if (out.includes(cp)) throw bad(`${item} listed twice`);
    out.push(cp);
  }
  return out;
}

/**
 * Load income.yaml: the income folders (relative paths resolve against the
 * rules dir) and the top-level settings beside them. An entry without a name or
 * a path, or with the name of another one, throws a RulesError, unless no
 * entry is usable: then the list is empty (E_NO_RULES).
 */
export function loadIncomeConfig(dir: string | null = rulesDir()): IncomeConfig {
  if (!dir) return { income: [], archiveCodePages: [] };
  const file = join(dir, "income.yaml");
  const doc = readSections(file, ["income", "archive_code_pages"]);
  const codePages = archiveCodePages(doc?.["archive_code_pages"], file);
  const list = doc?.["income"] ?? [];
  const out: IncomeFolder[] = [];
  let bad: RulesError | null = null; // the first entry that cannot be used
  const refuse = (key: string, detail: string) => void (bad ??= new RulesError(file, key, detail));
  if (!Array.isArray(list)) refuse("income", `must be a list of folders, got ${shown(list)}`);
  else
    for (const [i, item] of list.entries()) {
      const { name, path, source_type } = (typeof item === "object" && item !== null ? item : {}) as Mapping;
      // Other keys (doc 05 `trust`, `handling`) are the producer's.
      if (typeof name !== "string" || name === "") refuse(`income[${i}].name`, `must be text, got ${shown(name)}`);
      else if (typeof path !== "string" || path === "") refuse(`income[${i}].path`, `must be a path, got ${shown(path)}`);
      else if (out.some((f) => f.name === name)) refuse(`income[${i}].name`, `${shown(name)} is used twice`);
      else out.push({ name, path: rulesPath(dir, path), source_type: typeof source_type === "string" ? source_type : "unknown" });
    }
  if (bad !== null) {
    if (out.length > 0) throw bad;
    runNotices.add((bad as RulesError).message); // doc 03: no usable entry at all is E_NO_RULES
  }
  return { income: out, archiveCodePages: codePages };
}

/** Load income folders from income.yaml. Relative paths resolve against the rules dir. */
export function loadIncome(dir: string | null = rulesDir()): IncomeFolder[] {
  return loadIncomeConfig(dir).income;
}

/** "income folder <name> is not available: <path>" for each folder that is missing, such as one on a share not mounted. */
export function missingIncome(income: readonly IncomeFolder[]): string[] {
  return income.filter((i) => !existsSync(i.path)).map((i) => `income folder ${i.name} is not available: ${i.path}`);
}

/** The income folders for a command that looks at every root: a missing one is skipped, with a notice. */
export function availableIncome(): IncomeFolder[] {
  const income = loadIncome();
  for (const m of missingIncome(income)) runNotices.add(m);
  return income.filter((i) => existsSync(i.path));
}

/** Find the income folder containing the given absolute path, if any. */
export function incomeFor(path: string, income: IncomeFolder[]): IncomeFolder | null {
  const p = resolve(path);
  let best: IncomeFolder | null = null;
  for (const inc of income) {
    const root = resolve(inc.path);
    if (p === root || p.startsWith(root + "/")) {
      if (!best || root.length > resolve(best.path).length) best = inc;
    }
  }
  return best;
}
