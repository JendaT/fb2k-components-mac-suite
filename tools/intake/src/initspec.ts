// The spec file of `intake init` and the rules files it becomes (doc 03
// "Setup command data", amendment 005).

import { realpathSync } from "node:fs";
import { basename, dirname, isAbsolute, join } from "node:path";
import { isDirectory, shown } from "./config.ts";
import incomeTemplate from "../templates/rules/income.yaml" with { type: "text" };
import structureTemplate from "../templates/rules/structure.yaml" with { type: "text" };
import stylesTemplate from "../templates/rules/styles.yaml" with { type: "text" };

export interface InitIncome {
  name: string;
  path: string;
  source_type: string;
}

export interface InitSpec {
  income: InitIncome[];
  library: string;
  /** Null: the same folder as `library`. */
  hires_library: string | null;
  journal_path: string;
}

const NAME_MAX = 64; // Unicode code points
const SOURCE_TYPE_RE = /^[a-z][a-z0-9_]*$/;

// ---- reading -------------------------------------------------------------------

/** The file's JSON value, or why it is not JSON. Bytes that are not UTF-8 are refused, not replaced. */
export function parseSpecJson(bytes: Uint8Array): { doc: unknown } | { error: string } {
  try {
    return { doc: JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes)) };
  } catch (e) {
    return { error: `the spec file is not JSON: ${e instanceof Error ? e.message : String(e)}` };
  }
}

/**
 * Every absolute path the spec names, whatever else is wrong with it: the
 * /Volumes check comes before the spec's own rules.
 */
export function specPaths(doc: unknown): string[] {
  if (!isObject(doc)) return [];
  const income = Array.isArray(doc.income) ? doc.income.map((i: unknown) => (isObject(i) ? i.path : null)) : [];
  return [...income, doc.library, doc.hires_library, doc.journal_path].filter(
    (p): p is string => typeof p === "string" && isAbsolute(p),
  );
}

/**
 * Absolute and normalized: no `.`, `..` or empty segment, no trailing `/`.
 * A NUL, which no path can hold, counts as not normalized.
 */
export function isNormalizedPath(p: string): boolean {
  return p.startsWith("/") && !p.includes("\u0000") && p.slice(1).split("/").every((s) => s !== "" && s !== "." && s !== "..");
}

/**
 * The spec, checked, or every rule it breaks, each message naming the key.
 * A later group of rules is looked at only when the groups before it hold:
 * the shape, then each value, then how the folders lie to each other.
 */
export function checkSpec(doc: unknown): { spec: InitSpec } | { errors: string[] } {
  const errors = shapeErrors(doc);
  if (errors.length > 0) return { errors };
  const raw = doc as { income: InitIncome[]; library: string; hires_library?: string | null; journal_path: string };
  const spec: InitSpec = {
    income: raw.income,
    library: raw.library,
    hires_library: raw.hires_library === raw.library ? null : (raw.hires_library ?? null),
    journal_path: raw.journal_path,
  };
  errors.push(...valueErrors(spec));
  if (errors.length === 0) errors.push(...overlapErrors(spec));
  return errors.length > 0 ? { errors } : { spec };
}

function isObject(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

/** Keys missing, unknown or mistyped. */
function shapeErrors(doc: unknown): string[] {
  if (!isObject(doc)) return [`the spec must be a JSON object, got ${shown(doc)}`];
  const errors: string[] = [];
  const unknownKeys = (o: Record<string, unknown>, known: readonly string[], at: string) => {
    for (const k of Object.keys(o)) if (!known.includes(k)) errors.push(`${at}unknown key ${JSON.stringify(k)}`);
  };
  const string = (o: Record<string, unknown>, key: string, at: string) => {
    const v = o[key];
    if (v === undefined) errors.push(`${at}${key}: missing`);
    else if (typeof v !== "string") errors.push(`${at}${key}: must be a string, got ${shown(v)}`);
    // A lone surrogate cannot be written to a file as it is.
    else if (!v.isWellFormed()) errors.push(`${at}${key}: must be valid Unicode text`);
  };

  unknownKeys(doc, ["income", "library", "hires_library", "journal_path"], "");
  if (doc.income === undefined) errors.push("income: missing");
  else if (!Array.isArray(doc.income)) errors.push(`income: must be a list, got ${shown(doc.income)}`);
  else if (doc.income.length === 0) errors.push("income: must not be empty");
  else {
    for (const [i, item] of (doc.income as unknown[]).entries()) {
      if (!isObject(item)) {
        errors.push(`income[${i}]: must be an object, got ${shown(item)}`);
        continue;
      }
      unknownKeys(item, ["name", "path", "source_type"], `income[${i}]: `);
      for (const key of ["name", "path", "source_type"]) string(item, key, `income[${i}].`);
    }
  }
  string(doc, "library", "");
  if (doc.hires_library !== undefined && doc.hires_library !== null) string(doc, "hires_library", "");
  string(doc, "journal_path", "");
  return errors;
}

/** Each value on its own. */
function valueErrors(spec: InitSpec): string[] {
  const errors: string[] = [];
  const names = new Map<string, number>();
  for (const [i, { name, source_type }] of spec.income.entries()) {
    const at = `income[${i}]`;
    if (name === "") errors.push(`${at}.name: must not be empty`);
    if ([...name].length > NAME_MAX) errors.push(`${at}.name: must not be longer than ${NAME_MAX} characters`);
    if (name.includes("/")) errors.push(`${at}.name: must not contain "/", got ${shown(name)}`);
    if (/\p{Cc}/u.test(name)) errors.push(`${at}.name: must not contain a control character, got ${shown(name)}`);
    if (name.startsWith("-")) errors.push(`${at}.name: must not start with "-", got ${shown(name)}`);
    const first = names.get(name.normalize("NFC"));
    if (first !== undefined) errors.push(`${at}.name: ${shown(name)} is already the name of income[${first}]`);
    else names.set(name.normalize("NFC"), i);
    if (!SOURCE_TYPE_RE.test(source_type))
      errors.push(`${at}.source_type: must be lower-case letters, digits and "_", starting with a letter, got ${shown(source_type)}`);
  }
  for (const [key, path] of folders(spec)) {
    if (!isNormalizedPath(path)) errors.push(notNormalized(key, path));
    else if (!isDirectory(path)) errors.push(`${key}: not an existing folder: ${path}`);
  }
  if (!isNormalizedPath(spec.journal_path)) errors.push(notNormalized("journal_path", spec.journal_path));
  else if (isDirectory(spec.journal_path)) errors.push(`journal_path: must be a file, but this is a folder: ${spec.journal_path}`);
  return errors;
}

function notNormalized(key: string, path: string): string {
  return `${key}: must be an absolute path with no ".", ".." or empty part and no "/" at the end, got ${shown(path)}`;
}

/** The spec's folders, with their keys: the income folders, then the library roots. */
function folders(spec: InitSpec): [key: string, path: string][] {
  return [...spec.income.map((f, i): [string, string] => [`income[${i}].path`, f.path]), ...libraries(spec)];
}

function libraries(spec: InitSpec): [key: string, path: string][] {
  const out: [string, string][] = [["library", spec.library]];
  if (spec.hires_library !== null) out.push(["hires_library", spec.hires_library]);
  return out;
}

/** Folders that must lie apart, and the journal outside the income folders. */
function overlapErrors(spec: InitSpec): string[] {
  const errors: string[] = [];
  const all = folders(spec);
  for (const [j, [keyB, b]] of all.entries()) {
    for (const [keyA, a] of all.slice(0, j)) {
      if (!pathsOverlap(a, b)) continue;
      const hint = keyA === "library" && keyB === "hires_library" ? " (to use one folder for both, leave hires_library out)" : "";
      errors.push(`${keyA} and ${keyB}: must not be the same folder, or one inside the other${hint}`);
    }
  }
  for (const [i, { path }] of spec.income.entries()) {
    if (pathInside(spec.journal_path, path)) errors.push(`journal_path: must not be inside income[${i}].path`);
  }
  return errors;
}

// ---- comparing paths -------------------------------------------------------------

/** `a` and `b` are the same place, or one lies inside the other. */
export function pathsOverlap(a: string, b: string): boolean {
  return pathInside(a, b) || pathInside(b, a);
}

/** `path` is `dir` or lies inside it, as written (after NFC) or by real path. */
export function pathInside(path: string, dir: string): boolean {
  const inside = (p: string, d: string) => p === d || p.startsWith(d.endsWith("/") ? d : d + "/");
  return inside(path.normalize("NFC"), dir.normalize("NFC")) || inside(realPath(path), realPath(dir));
}

/** The real path (NFC) of as much of `path` as exists, and the rest as written. */
function realPath(path: string): string {
  const rest: string[] = [];
  for (let dir = path; ; dir = dirname(dir)) {
    try {
      return join(realpathSync.native(dir), ...rest).normalize("NFC");
    } catch {
      if (dir === dirname(dir)) return path.normalize("NFC");
      rest.unshift(basename(dir));
    }
  }
}

// ---- writing ------------------------------------------------------------------------

/**
 * The rules files for a spec, in the order they are published: income.yaml
 * last, so that an interrupted run reads as incomplete. The templates hold
 * only the CLI's defaults (src/config.ts); every value goes through the YAML
 * writer.
 */
export function rulesFileTexts(spec: InitSpec): { name: string; text: string }[] {
  const values: Record<string, string> = {
    library: yaml(spec.library),
    hires_library: yaml(spec.hires_library ?? spec.library),
    journal_path: yaml(spec.journal_path),
    income: yaml(spec.income.map(({ name, path, source_type }) => ({ name, path, source_type }))),
  };
  const fill = (template: string) => template.replace(/\{\{(\w+)\}\}/g, (_, key: string) => values[key]!);
  return [
    { name: "structure.yaml", text: fill(structureTemplate) },
    { name: "styles.yaml", text: stylesTemplate },
    { name: "income.yaml", text: fill(incomeTemplate) },
  ];
}

function yaml(value: unknown): string {
  return Bun.YAML.stringify(value, null, 2);
}
