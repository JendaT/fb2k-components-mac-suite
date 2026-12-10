import { existsSync, lstatSync, readFileSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { isAbsolute, join, resolve } from "node:path";
import type { AssignConfig, IncomeFolder, P3Config, ResolverConfig, TierDef } from "./types.ts";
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

/** config.toml parsed; null when it is missing, unreadable or not valid TOML. */
export function readConfigToml(path: string = configFile()): Record<string, unknown> | null {
  if (!existsSync(path)) return null;
  try {
    const parsed = Bun.TOML.parse(readFileSync(path, "utf8"));
    return typeof parsed === "object" && parsed !== null ? (parsed as Record<string, unknown>) : null;
  } catch {
    return null;
  }
}

/**
 * config.toml `python = "..."`: the Python interpreter for the beets shim and
 * tag_io (src/python.ts pythonInterpreter), a leading `~/` expanded. Null when
 * unset, empty or not a string.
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
 * checks and refuses (income.yaml `archive_code_pages`, structure.yaml
 * `assign.shim_timeout_s`, the maps' entries). The message names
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

function readYaml(path: string): Record<string, unknown> | null {
  const parsed = parseRulesYaml(path);
  return typeof parsed === "object" && parsed !== null ? (parsed as Record<string, unknown>) : null;
}

/** Load resolver config: structure.yaml `resolver:` section merged over defaults. */
export function loadConfig(dir: string | null = rulesDir()): ResolverConfig {
  const cfg: ResolverConfig = structuredClone(DEFAULT_CONFIG);
  if (!dir) return cfg;
  const doc = readYaml(join(dir, "structure.yaml"));
  const r = doc?.["resolver"] as Record<string, unknown> | undefined;
  if (!r) return cfg;
  const weights = r["weights"] as Partial<ResolverConfig["weights"]> | undefined;
  if (weights) Object.assign(cfg.weights, weights);
  const thresholds = r["thresholds"] as Partial<ResolverConfig["thresholds"]> | undefined;
  if (thresholds) Object.assign(cfg.thresholds, thresholds);
  if (typeof r["lossy_tolerance_kbps"] === "number") cfg.lossy_tolerance_kbps = r["lossy_tolerance_kbps"];
  const hires = r["hires"] as Partial<ResolverConfig["hires"]> | undefined;
  if (hires) Object.assign(cfg.hires, hires);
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

/**
 * Load assign config: structure.yaml `assign:`/`naming:`/`tiers:` over
 * defaults. `assign.shim_timeout_s` is checked: anything but a finite number
 * above 0 throws a RulesError (E_BAD_RULES).
 */
export function loadAssignConfig(dir: string | null = rulesDir()): AssignConfig {
  const cfg: AssignConfig = structuredClone(DEFAULT_ASSIGN_CONFIG);
  if (!dir) return cfg;
  const file = join(dir, "structure.yaml");
  const doc = readYaml(file);
  if (!doc) return cfg;
  const a = doc["assign"] as Record<string, unknown> | undefined;
  if (a) {
    const weights = a["weights"] as Partial<AssignConfig["weights"]> | undefined;
    if (weights) Object.assign(cfg.weights, weights);
    const sc = a["short_circuit"] as Partial<AssignConfig["short_circuit"]> | undefined;
    if (sc) Object.assign(cfg.short_circuit, sc);
    const nr = a["needs_review"] as Partial<AssignConfig["needs_review"]> | undefined;
    if (nr) Object.assign(cfg.needs_review, nr);
    if (typeof a["shim_accept_distance"] === "number") cfg.shim_accept_distance = a["shim_accept_distance"];
    const timeout = a["shim_timeout_s"];
    if (timeout !== undefined) {
      if (typeof timeout !== "number" || !Number.isFinite(timeout) || timeout <= 0)
        throw new RulesError(file, "assign.shim_timeout_s", `must be a number of seconds above 0, got ${shown(timeout)}`);
      cfg.shim_timeout_s = timeout;
    }
  }
  const naming = doc["naming"] as Partial<AssignConfig["naming"]> | undefined;
  if (naming) Object.assign(cfg.naming, naming);
  const tiers = doc["tiers"] as Record<string, unknown> | undefined;
  if (tiers) {
    for (const [name, def] of Object.entries(tiers)) {
      if (typeof def !== "object" || def === null) continue;
      const { root, gate, growth } = def as Record<string, unknown>;
      if (typeof root !== "string") continue;
      cfg.tiers[name] = {
        root,
        gate: typeof gate === "string" ? gate : "none",
        growth: typeof growth === "string" ? growth : "primary",
      } satisfies TierDef;
    }
  }
  return cfg;
}

/** Load execute/gc config: structure.yaml `journal:` and `gc:` sections. */
export function loadP3Config(dir: string | null = rulesDir()): P3Config {
  const cfg: P3Config = { journal_path: null, gc: { dj_zone: null, dj_collections: [] } };
  if (!dir) return cfg;
  const doc = readYaml(join(dir, "structure.yaml"));
  if (!doc) return cfg;
  const journal = doc["journal"] as Record<string, unknown> | undefined;
  if (typeof journal?.["path"] === "string") {
    const p = journal["path"].replace(/^~(?=\/)/, homedir());
    cfg.journal_path = isAbsolute(p) ? p : resolve(dir, p);
  }
  const gc = doc["gc"] as Record<string, unknown> | undefined;
  if (gc) {
    if (typeof gc["dj_zone"] === "string") cfg.gc.dj_zone = gc["dj_zone"];
    if (Array.isArray(gc["dj_collections"]))
      cfg.gc.dj_collections = gc["dj_collections"].filter((x): x is string => typeof x === "string");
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
 * rules dir) and the top-level settings beside them.
 */
export function loadIncomeConfig(dir: string | null = rulesDir()): IncomeConfig {
  if (!dir) return { income: [], archiveCodePages: [] };
  const file = join(dir, "income.yaml");
  const doc = readYaml(file);
  const codePages = archiveCodePages(doc?.["archive_code_pages"], file);
  const list = doc?.["income"];
  if (!Array.isArray(list)) return { income: [], archiveCodePages: codePages };
  const out: IncomeFolder[] = [];
  for (const item of list) {
    if (typeof item !== "object" || item === null) continue;
    const { name, path, source_type } = item as Record<string, unknown>;
    if (typeof name !== "string" || typeof path !== "string") continue;
    const p = path.replace(/^~(?=\/)/, homedir());
    out.push({
      name,
      path: isAbsolute(p) ? p : resolve(dir, p),
      source_type: typeof source_type === "string" ? source_type : "unknown",
    });
  }
  return { income: out, archiveCodePages: codePages };
}

/** Load income folders from income.yaml. Relative paths resolve against the rules dir. */
export function loadIncome(dir: string | null = rulesDir()): IncomeFolder[] {
  return loadIncomeConfig(dir).income;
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
