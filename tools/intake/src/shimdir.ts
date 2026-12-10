// Where the two Python helper scripts are: shim/beets_identify.py
// (src/providers.ts) and shim/tag_io.py (src/tagio.ts). One rule for both.
//
// From source: tools/intake/shim. In a compiled binary (scripts/compile.ts)
// import.meta.dir lies inside the binary (`/$bunfs/root`), where Python
// cannot open a file, so the scripts ship as files and their folder is the
// first of:
//   1. INTAKE_SHIM_DIR, when set, whether or not it exists;
//   2. <exe dir>/../Resources/intake/shim, when it is a dir (a component
//      bundle, the binary in Contents/Helpers);
//   3. <exe dir>/shim, when it is a dir.
// With none of them it is 2, so that the errors name a folder.

import { statSync } from "node:fs";
import { dirname, join, resolve } from "node:path";

/**
 * This is a compiled binary, not a run from source. The cast: bun-types does
 * not know the property yet. A Bun without it counts as source.
 */
export const IS_COMPILED: boolean =
  (Bun as unknown as { isStandaloneExecutable?: boolean }).isStandaloneExecutable === true;

export interface ShimDirOptions {
  /** Default: IS_COMPILED. */
  compiled?: boolean;
  /** The running program; default: process.execPath (Bun resolves symlinks in it). */
  exePath?: string;
}

/** The folder of the helper scripts (see the file header). `env` and `opts` are parameters for the tests. */
export function shimDir(env: Record<string, string | undefined> = process.env, opts: ShimDirOptions = {}): string {
  if (!(opts.compiled ?? IS_COMPILED)) return join(import.meta.dir, "..", "shim");
  if (env.INTAKE_SHIM_DIR) return resolve(env.INTAKE_SHIM_DIR);
  const exeDir = dirname(opts.exePath ?? process.execPath);
  const inBundle = join(exeDir, "..", "Resources", "intake", "shim");
  return [inBundle, join(exeDir, "shim")].find((d) => kind(d) === "dir") ?? inBundle;
}

/** The path of one helper script. */
export function shimScript(name: "beets_identify.py" | "tag_io.py"): string {
  return join(shimDir(), name);
}

/** The path of a helper script; null when it is missing. */
export function existingScript(name: "beets_identify.py" | "tag_io.py", dir: string = shimDir()): string | null {
  const path = join(dir, name);
  return kind(path) === "file" ? path : null;
}

/**
 * `cmd` runs `script`, which is missing. Checked before Python is started:
 * Python's own answer to a missing script is exit 2 and no JSON, which says
 * nothing. A command that does not name `script` (INTAKE_BEETS_SHIM, which
 * may run on another machine) is not checked.
 */
export function scriptMissing(cmd: readonly string[], script: string): boolean {
  return cmd.includes(script) && kind(script) !== "file";
}

/**
 * What to check when a helper does not run, for a compiled build: its user
 * has no checkout and, inside foobar2000, no environment to set
 * INTAKE_BEETS_SHIM in.
 */
export function requirementsHint(dir: string = shimDir()): string {
  return `check Intake's requirements: beets (brew install beets), and the helper scripts in ${dir}`;
}

function kind(path: string): "file" | "dir" | null {
  try {
    const st = statSync(path);
    return st.isFile() ? "file" : st.isDirectory() ? "dir" : null;
  } catch {
    return null;
  }
}
