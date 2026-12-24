// Writing new rules files for `init` and `bootstrap` (doc 03 "Setup
// commands"): all of them or none, and never over a file that exists.
//
// Each file is first written whole to a hidden temp file beside its final
// path, then hard-linked into place: link() fails when the name is taken, so
// a file that appeared a moment ago is never replaced. On a failure the files
// this run published are removed again. Temp files are removed on every exit
// but SIGKILL. A file system without hard links (some shares) gets an
// exclusive create instead.
//
// Callers hold the stop signals meanwhile (src/proc.ts holdStopSignals).

import { closeSync, linkSync, openSync, renameSync, unlinkSync, writeFileSync } from "node:fs";
import { basename, dirname, join } from "node:path";
import type { JsonError } from "./types.ts";

export interface NewFile {
  path: string;
  text: string;
}

/** The file operations; injected so tests can fail one, or act between two. */
export interface PublishFs {
  /** Create `path`, which must not exist (EEXIST), and write it whole. */
  create(path: string, text: string): void;
  link(from: string, to: string): void;
  rename(from: string, to: string): void;
  unlink(path: string): void;
}

export const DISK_PUBLISH: PublishFs = {
  create(path, text) {
    const fd = openSync(path, "wx");
    try {
      try {
        writeFileSync(fd, text);
      } finally {
        closeSync(fd); // a share may report a failed write only here
      }
    } catch (e) {
      quietly(() => unlinkSync(path));
      throw e;
    }
  },
  link: linkSync,
  rename: renameSync,
  unlink: unlinkSync,
};

/** link() on a file system that has no hard links. */
const NO_HARD_LINKS = new Set(["ENOTSUP", "EOPNOTSUPP", "EPERM", "ENOSYS", "EMLINK"]);

/** Publish new files in order, all or none. Null, or why none was: `E_EXISTS` or `E_IO`, `path` the file. */
export function publishNew(files: readonly NewFile[], fs: PublishFs = DISK_PUBLISH): JsonError | null {
  const temps: string[] = [];
  const published: string[] = [];
  let failure: JsonError | null = null;
  let current = files[0]!.path;
  try {
    for (const f of files) {
      current = f.path;
      const tmp = tempPath(f.path);
      fs.create(tmp, f.text);
      temps.push(tmp);
    }
    for (const [i, f] of files.entries()) {
      current = f.path;
      try {
        fs.link(temps[i]!, f.path);
      } catch (e) {
        if (!NO_HARD_LINKS.has(errorCode(e))) throw e;
        fs.create(f.path, f.text);
      }
      published.push(f.path);
    }
  } catch (e) {
    failure = errorCode(e) === "EEXIST" ? existsError(current) : ioError(current, e);
  }
  if (failure !== null) for (const p of published.reverse()) quietly(() => fs.unlink(p));
  for (const t of temps) quietly(() => fs.unlink(t));
  return failure;
}

/** Write one file over whatever is there, atomically. Null, or `E_IO`. */
export function replaceFile(file: NewFile, fs: PublishFs = DISK_PUBLISH): JsonError | null {
  const tmp = tempPath(file.path);
  try {
    fs.create(tmp, file.text);
    fs.rename(tmp, file.path);
    return null;
  } catch (e) {
    quietly(() => fs.unlink(tmp));
    return ioError(file.path, e);
  }
}

export function existsError(path: string): JsonError {
  return { code: "E_EXISTS", msg: `${basename(path)} already exists`, path };
}

export function ioError(path: string, e: unknown): JsonError {
  return { code: "E_IO", msg: `cannot write ${basename(path)}: ${e instanceof Error ? e.message : String(e)}`, path };
}

/** A hidden name beside `path`. */
function tempPath(path: string): string {
  return join(dirname(path), `.${basename(path)}.tmp-${process.pid}-${Math.random().toString(16).slice(2)}`);
}

export function errorCode(e: unknown): string {
  return (e as NodeJS.ErrnoException | null)?.code ?? "";
}

/** Cleanup that may fail: the run's own error matters more. */
function quietly(fn: () => void): void {
  try {
    fn();
  } catch {
    // best effort
  }
}
