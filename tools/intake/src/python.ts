// The Python interpreter for the beets shim (src/providers.ts) and the tag
// I/O helper (src/tagio.ts), in this order:
//   1. INTAKE_PYTHON;
//   2. `python = "..."` in config.toml (src/config.ts configPython);
//   3. the interpreter of `beet`, read from its shebang;
//   4. `python3`.
// `beet` is looked up on PATH and then in BEET_EXTRA_DIRS: a foobar2000
// started from the Finder has a bare PATH (/usr/bin:/bin:/usr/sbin:/sbin)
// without Homebrew's dirs, so the component passes nothing and the CLI still
// finds beets' Python. The shim's INTAKE_BEETS_SHIM (a full command) is
// handled by shimCommand, not here: tag_io never uses it.
//
// No `-I` is added to the launch: a user-installed beets or mutagen lives in
// the user site-packages, which `-I` would hide.

import { closeSync, openSync, readSync } from "node:fs";
import { basename, isAbsolute } from "node:path";
import { configFile, configPython } from "./config.ts";

/** Searched for `beet` after PATH, in this order. */
export const BEET_EXTRA_DIRS: readonly string[] = ["/opt/homebrew/bin", "/usr/local/bin"];

const PYTHON_NAME = /^python(\d+(\.\d+)?)?$/; // python, python3, python3.10
const SHEBANG_MAX = 512; // macOS reads at most this much of a #! line

/**
 * A file's first line, or null when it cannot be read or has no line break
 * within SHEBANG_MAX bytes (a binary, or a #! line too long to trust).
 */
export function readFirstLine(file: string): string | null {
  let fd: number | null = null;
  try {
    fd = openSync(file, "r");
    const buf = Buffer.alloc(SHEBANG_MAX);
    const n = readSync(fd, buf, 0, buf.length, 0);
    const nl = buf.subarray(0, n).indexOf(0x0a);
    if (nl < 0 && n === buf.length) return null;
    return buf.subarray(0, nl < 0 ? n : nl).toString("utf8").replace(/\r$/, "");
  } catch {
    return null;
  } finally {
    if (fd !== null) closeSync(fd);
  }
}

/**
 * The Python interpreter a `#!` line names, or null when it names none:
 * `#!/abs/path/python3.10` gives that path, `#!/usr/bin/env [-S] python3`
 * gives the bare name. Interpreter flags after the name are dropped.
 */
export function shebangPython(line: string | null): string | null {
  if (!line?.startsWith("#!")) return null;
  const words = line.slice(2).trim().split(/[ \t]+/);
  const first = words[0] ?? "";
  if (!isAbsolute(first)) return null;
  if (basename(first) === "env") {
    const name = words[words[1] === "-S" ? 2 : 1] ?? "";
    return PYTHON_NAME.test(name) ? name : null;
  }
  return PYTHON_NAME.test(basename(first)) ? first : null;
}

export interface InterpreterOptions {
  /** config.toml to read `python` from; default: configFile(env). */
  configFile?: string;
  /** Reads `beet`'s first line; default: readFirstLine. */
  readLine?: (file: string) => string | null;
  /** Searched for `beet` after PATH; default: BEET_EXTRA_DIRS. */
  extraDirs?: readonly string[];
}

/** PATH's dirs, then `extraDirs`, joined as a PATH value. */
function searchPath(env: Record<string, string | undefined>, extraDirs: readonly string[]): string {
  return [...(env.PATH ?? "").split(":"), ...extraDirs].filter(Boolean).join(":");
}

/** The `beet` found on PATH or in `extraDirs`, or null. */
export function findBeet(
  env: Record<string, string | undefined> = process.env,
  extraDirs: readonly string[] = BEET_EXTRA_DIRS,
): string | null {
  const path = searchPath(env, extraDirs);
  return path ? Bun.which("beet", { PATH: path }) : null;
}

/** Which step of the interpreter rule named the interpreter (doc 03 `doctor` data, `python.source`). */
export type InterpreterSource = "env" | "config" | "beet" | "default";

/**
 * The interpreter (see the file header), and which step named it. A bare name from an env shebang
 * (`#!/usr/bin/env python3.10`) is resolved in the same dirs as `beet`, so a
 * bare PATH does not pick another Python; unresolved, it stays bare and is
 * looked up on PATH at spawn. `env` and `opts` are parameters so tests use
 * temp files only.
 */
export function findInterpreter(
  env: Record<string, string | undefined> = process.env,
  opts: InterpreterOptions = {},
): { python: string; source: InterpreterSource } {
  const fromEnv = env.INTAKE_PYTHON?.trim();
  if (fromEnv) return { python: fromEnv, source: "env" };
  const fromConfig = configPython(opts.configFile ?? configFile(env));
  if (fromConfig) return { python: fromConfig, source: "config" };
  const extraDirs = opts.extraDirs ?? BEET_EXTRA_DIRS;
  const beet = findBeet(env, extraDirs);
  const fromBeet = beet ? shebangPython((opts.readLine ?? readFirstLine)(beet)) : null;
  if (fromBeet === null) return { python: "python3", source: "default" };
  const python = isAbsolute(fromBeet) ? fromBeet : (Bun.which(fromBeet, { PATH: searchPath(env, extraDirs) }) ?? fromBeet);
  return { python, source: "beet" };
}

/** findInterpreter's interpreter. */
export function pythonInterpreter(
  env: Record<string, string | undefined> = process.env,
  opts: InterpreterOptions = {},
): string {
  return findInterpreter(env, opts).python;
}
