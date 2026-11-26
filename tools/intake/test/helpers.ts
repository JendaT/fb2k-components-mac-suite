import { chmodSync, cpSync, lstatSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { loadAssignConfig } from "../src/config.ts";
import { CLI_VERSION } from "../src/types.ts";
import { isSidecarName, sha1Hex } from "../src/util.ts";

export const FIXTURES = join(import.meta.dir, "..", "fixtures");

export interface Corpus {
  dir: string; // temp root
  income: string; // <dir>/income
  rules: string; // <dir>/rules
}

/**
 * Copy the committed fixture corpus into a fresh temp dir and inject the
 * junk files the repo .gitignore cannot carry. Sets INTAKE_RULES_DIR.
 */
export function setupCorpus(): Corpus {
  const dir = mkdtempSync(join(tmpdir(), "intake-test-"));
  cpSync(join(FIXTURES, "income"), join(dir, "income"), { recursive: true });
  cpSync(join(FIXTURES, "rules"), join(dir, "rules"), { recursive: true });
  const income = join(dir, "income");

  // Junk files: must be skipped by the resolver and never referenced.
  writeFileSync(join(income, "downloads", ".DS_Store"), new Uint8Array([0, 0, 0, 1]));
  const ott = join(income, "todo", "Ott - Blumenkraft (2003)");
  writeFileSync(join(ott, ".DS_Store"), new Uint8Array([0, 0, 0, 1]));
  writeFileSync(join(ott, "._01 - Jack's Cheese and Bread Snack.flac"), new Uint8Array(82));
  writeFileSync(join(income, "slsk", "loose", "Thumbs.db"), new Uint8Array(16));
  const eaDir = join(income, "slsk", "Solar Fields", "@eaDir");
  mkdirSync(eaDir, { recursive: true });
  writeFileSync(join(eaDir, "SYNO_THUMB.jpg"), new Uint8Array([0xff, 0xd8, 0xff, 0xd9]));

  process.env.INTAKE_RULES_DIR = join(dir, "rules");
  return { dir, income, rules: join(dir, "rules") };
}

/**
 * The test-run isolation variables (test/preload.ts) for a CLI child whose
 * environment is built by hand rather than from `...process.env`: without
 * them the child would use ~/.cache/intake, ~/.config/intake/discogs_token and
 * ~/.config/intake/config.toml.
 */
export function isolatedEnv(): Record<string, string> {
  const cache = process.env.INTAKE_CACHE_DIR;
  const token = process.env.INTAKE_DISCOGS_TOKEN_FILE;
  const config = process.env.INTAKE_CONFIG_FILE;
  if (!cache || !token || !config) throw new Error("test isolation env is not set: run the tests from tools/intake (bunfig.toml preload)");
  return { INTAKE_CACHE_DIR: cache, INTAKE_DISCOGS_TOKEN_FILE: token, INTAKE_CONFIG_FILE: config };
}

/**
 * Create every tier root named in `rules`/structure.yaml: propose and execute
 * refuse a tier root that does not exist. Temp paths only: a root outside the
 * OS temp dir (e.g. the fixture's synthetic /library roots) throws.
 */
export function makeTierRoots(rules: string): void {
  for (const [name, def] of Object.entries(loadAssignConfig(rules).tiers)) {
    if (!def.root.startsWith(tmpdir() + "/")) throw new Error(`tier ${name} root is not a temp path: ${def.root}`);
    mkdirSync(def.root, { recursive: true });
  }
}

/**
 * Point the corpus copy of the fixture structure.yaml at a temp library
 * (<dir>/library) instead of its synthetic /library tier roots, and create the
 * roots. Returns the library dir.
 */
export function useTempLibrary(corpus: Corpus): string {
  const library = join(corpus.dir, "library");
  const path = join(corpus.rules, "structure.yaml");
  writeFileSync(path, readFileSync(path, "utf8").replaceAll("root: /library/", `root: ${library}/`));
  makeTierRoots(corpus.rules);
  return library;
}

/**
 * Mutation-guard tree hash: relpath + content hash of every file, EXCLUDING
 * sidecars and unpacked archive output (the two legal additions). Any change
 * to pre-existing bytes changes this hash.
 */
export function treeHash(root: string): string {
  const lines: string[] = [];
  const visit = (dir: string, rel: string) => {
    for (const name of readdirSync(dir).sort()) {
      const p = join(dir, name);
      const r = rel ? `${rel}/${name}` : name;
      if (statSync(p).isDirectory()) {
        if (name.endsWith(".unpacked")) continue;
        visit(p, r);
      } else {
        if (isSidecarName(name)) continue;
        lines.push(`${r}:${sha1Hex(new Uint8Array(readFileSync(p)))}`);
      }
    }
  };
  visit(root, "");
  return sha1Hex(lines.join("\n"));
}

/** All sidecar files under root, as [relpath, parsed] pairs sorted by path. */
export function collectSidecars(root: string): [string, Record<string, unknown>][] {
  const out: [string, Record<string, unknown>][] = [];
  const visit = (dir: string, rel: string) => {
    for (const name of readdirSync(dir).sort()) {
      const p = join(dir, name);
      const r = rel ? `${rel}/${name}` : name;
      if (statSync(p).isDirectory()) visit(p, r);
      else if (isSidecarName(name)) out.push([r, JSON.parse(readFileSync(p, "utf8"))]);
    }
  };
  visit(root, "");
  out.sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
  return out;
}

/**
 * Strip volatile fields so sidecars compare deterministically: timestamps, and
 * the current CLI version in history `by` (any other version still mismatches).
 */
export function normalizeSidecar(doc: Record<string, unknown>): Record<string, unknown> {
  const copy = structuredClone(doc);
  copy.resolved_at = "<ts>";
  for (const h of (copy.history as Record<string, unknown>[]) ?? []) {
    h.ts = "<ts>";
    if (h.by === `intake@${CLI_VERSION}`) h.by = "intake@<cli>";
  }
  return copy;
}

/**
 * u+rwx on every dir and u+rw on every file under `p` (lstat; symlinks left
 * alone), so a test tree with read-only entries can be removed.
 */
export function makeTreeWritable(p: string): void {
  let st;
  try {
    st = lstatSync(p);
  } catch {
    return;
  }
  if (st.isSymbolicLink()) return;
  if (st.isDirectory()) {
    chmodSync(p, (st.mode & 0o7777) | 0o700);
    for (const n of readdirSync(p)) makeTreeWritable(join(p, n));
  } else {
    chmodSync(p, (st.mode & 0o7777) | 0o600);
  }
}
