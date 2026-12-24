// Shared by the setup command tests (init, bootstrap, doctor; amendment 005):
// a temp world whose /Volumes is a folder in it, so no test touches the real
// one, and a child process whose seams act at a fixed point instead of a timer.

import { existsSync, mkdirSync, mkdtempSync, readdirSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { isolatedEnv } from "./helpers.ts";
import type { VolumeFs } from "../src/volumes.ts";

export const PKG = join(import.meta.dir, "..");
export const CLI = join(PKG, "src", "cli.ts");

export interface SetupWorld {
  /** The temp dir, by its real path. */
  dir: string;
  /** Stands for /Volumes. */
  volumesRoot: string;
  /** The volumes that count as mounted, by path. */
  mounted: Set<string>;
  volumes: VolumeFs;
  /** A new folder under `dir`. */
  mkdir(...path: string[]): string;
  /** A new file under `dir`, its folders included. */
  file(path: string, text?: string): string;
  remove(): void;
}

export function setupWorld(): SetupWorld {
  const dir = realpathSync.native(mkdtempSync(join(tmpdir(), "intake-setup-")));
  const volumesRoot = join(dir, "Volumes");
  mkdirSync(volumesRoot);
  const mounted = new Set<string>();
  const volumes: VolumeFs = {
    root: volumesRoot,
    dev: (path) => (existsSync(path) ? (mounted.has(path) ? 2 : 1) : null),
  };
  return {
    dir,
    volumesRoot,
    mounted,
    volumes,
    mkdir(...path) {
      const p = join(dir, ...path);
      mkdirSync(p, { recursive: true });
      return p;
    },
    file(path, text = "") {
      const p = join(dir, path);
      mkdirSync(dirname(p), { recursive: true });
      writeFileSync(p, text);
      return p;
    },
    remove: () => rmSync(dir, { recursive: true, force: true }),
  };
}

/** Every path under `dir`, relative, sorted; [] when it does not exist. */
export function tree(dir: string): string[] {
  return existsSync(dir) ? (readdirSync(dir, { recursive: true }) as string[]).sort() : [];
}

/**
 * A CLI child's environment: an emptied one, HOME in the temp world, no rules
 * folder unless given. Bun's own cache would otherwise appear in that HOME.
 */
export function childEnv(home: string, extra: Record<string, string> = {}): Record<string, string> {
  return { PATH: "/usr/bin:/bin:/usr/sbin:/sbin", HOME: home, BUN_RUNTIME_TRANSPILER_CACHE_PATH: "0", ...isolatedEnv(), ...extra };
}

/** Run the CLI; `env` as childEnv gives it. */
export function runCli(args: string[], env: Record<string, string>, cwd?: string) {
  const r = Bun.spawnSync([process.execPath, "run", CLI, ...args], { env, cwd, stdout: "pipe", stderr: "pipe" });
  const stdout = r.stdout.toString();
  return { code: r.exitCode, stdout, stderr: r.stderr.toString(), json: () => JSON.parse(stdout) };
}

/** Run TypeScript in a bun child; imports from src/ are written as `@/x.ts`. */
export function runChild(code: string, env: Record<string, string>) {
  const r = Bun.spawnSync([process.execPath, "-e", code.replaceAll("@/", `${PKG}/src/`)], { env, stdout: "pipe", stderr: "pipe" });
  return { code: r.exitCode, signal: r.signalCode ?? null, stdout: r.stdout.toString(), stderr: r.stderr.toString() };
}
