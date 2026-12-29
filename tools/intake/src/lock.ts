// Per-album lock (tag plan step 0): one lock file per name in
// <cacheDir()>/locks/, never in an income folder or a library dir.
//
// Names are validated: a sidecar id (itk_<8 hex>), a brand-new root's
// `root_<sha1 of its NFC real path>` (lockNameForDir), or a fixed internal
// name (the Discogs rate limiter's, the genre map's). Never a path.
//
// The file holds one JSON line: host, the machine's hardware UUID
// (IOPlatformUUID from ioreg), pid, the process start time (`ps -o lstart=`),
// the command, a timestamp and a random nonce, so no two lock instances have
// the same content. It is written in full to a temp file
// opened with O_EXCL, then hard-linked to `<name>.lock`: link() creates the
// name atomically or fails with EEXIST, as O_EXCL does, and the name never
// appears empty or half-written. A file that is empty or half-written anyway
// (not one line of valid JSON) counts as held, never stale.
//
// Stale: on this machine, the holder's pid is gone, or the pid now belongs
// to a process with another start time (pid reuse). Another machine's lock is
// never taken over. "This machine" means the same hardware UUID, whatever the
// hostname: a Mac's hostname changes (DHCP, a Bonjour conflict rename to
// "-2"), and a lock written under the old name must still go stale. When the
// lock or this process has no machine id (ioreg missing or failed, or a lock
// written before the field existed), the hostname decides, as before. A stale lock is removed only by the process that wins the
// break token for that exact content (`<name>.lock.break-<sha1 of content>`,
// itself O_EXCL + link), after re-reading the lock and finding the same
// content. A lock instance is removed only by its holder or by that token's
// winner, so a lock taken by someone else in between (other content) is never
// deleted, and two takers of one stale lock cannot both win: the loser finds
// the token taken, or the lock changed. A break token whose own holder died
// is broken the same way (same rules), one level further.
//
// A second writer polls for up to lockDefaults.waitMs (5 s), then gets a
// LockBusyError naming the holder. The holder releases with release() on
// every exit path (callers use try/finally); a normal process exit releases
// whatever is still held. A SIGKILLed holder leaves its lock behind: its pid
// is gone, so the next writer takes it over.
//
// Read-only commands never take a lock; liveLockHolder reads one and judges
// its holder by the same stale rules, without creating or removing anything.

import {
  closeSync, constants, existsSync, fsyncSync, linkSync, mkdirSync, openSync, readFileSync, realpathSync, unlinkSync, writeSync,
} from "node:fs";
import { hostname } from "node:os";
import { join, resolve } from "node:path";
import type { JsonError } from "./types.ts";
import { cacheDir, SIDECAR_ID_RE, sha1Hex } from "./util.ts";

/** How long a second writer waits for a lock, and how often it looks. Tests lower `waitMs`. */
export const lockDefaults = { waitMs: 5000, pollMs: 50 };

/**
 * Test seams: `beforeBreak` runs after a lock was judged stale and before the
 * takeover starts, so a race test can widen that window (test/lock.test.ts);
 * `machineId` replaces this process's machine id (ioreg), null for none
 * (test/lock-machine.test.ts).
 */
export const lockHooks: { beforeBreak?: () => void; machineId?: () => string | null } = {};

/** The Discogs rate limiter's state file lock (src/discogs.ts). */
export const DISCOGS_LIMITER_LOCK = "discogs-limiter";

/** The lock around a read-change-write of genre-map.yaml (src/rules.ts updateGenreMap). */
export const GENRE_MAP_LOCK = "genre-map";

const INTERNAL_NAMES: ReadonlySet<string> = new Set([DISCOGS_LIMITER_LOCK, GENRE_MAP_LOCK]);
const DIR_NAME_RE = /^root_[0-9a-f]{40}$/;

/** Whether `name` may name a lock: a sidecar id, a lockNameForDir() name or an internal name. */
export function isLockName(name: string): boolean {
  return SIDECAR_ID_RE.test(name) || DIR_NAME_RE.test(name) || INTERNAL_NAMES.has(name);
}

/**
 * The lock name of a root that has no sidecar yet: derived from its dir's
 * real path, NFC-normalised (macOS and SMB names may come back NFD), so two
 * runs reaching one dir by different spellings share it.
 */
export function lockNameForDir(dir: string): string {
  let real: string;
  try {
    real = realpathSync(dir);
  } catch {
    real = resolve(dir);
  }
  return "root_" + sha1Hex(real.normalize("NFC"));
}

export interface LockHolder {
  host: string;
  /** The machine's IOPlatformUUID, or null (ioreg missing or failed; absent in older lock files). */
  machine?: string | null;
  pid: number;
  /** `ps -o lstart=` of the holder (TZ=UTC, LC_ALL=C), or null when ps gave none. */
  start: string | null;
  command: string;
  ts: string;
  nonce: string;
}

export class LockBusyError extends Error {
  constructor(
    readonly lockName: string,
    readonly holder: LockHolder | null,
  ) {
    super(`${lockName} is locked by ${holderText(holder)}`);
    this.name = "LockBusyError";
  }
}

/** The holder as an error message names it: command, pid and host. */
export function holderText(h: LockHolder | null): string {
  if (!h) return "another process (its lock file is not complete yet)";
  return `"${h.command}" (pid ${h.pid} on ${h.host})`;
}

/** The E_LOCKED error for a root whose lock another process holds: path the root dir, message the holder. */
export function lockedError(dir: string, e: LockBusyError): JsonError {
  return { code: "E_LOCKED", msg: `root is busy: locked by ${holderText(e.holder)}; try again later`, path: dir };
}

export interface LockOptions {
  /** The command taking the lock (e.g. "propose"), recorded for the error a second writer gets. */
  command: string;
  waitMs?: number;
  pollMs?: number;
  /** Lock dir; default <cacheDir()>/locks. */
  dir?: string;
}

export interface LockHandle {
  readonly name: string;
  /**
   * True when this process already held the lock (a nested take, e.g.
   * propose running identify on its root). Only the outer take re-reads the
   * sidecar; it may hold changes not yet written.
   */
  readonly reentrant: boolean;
  release(): void;
}

// ---- process facts --------------------------------------------------------

const PS = existsSync("/bin/ps") ? "/bin/ps" : "ps";
const IOREG = "/usr/sbin/ioreg";
let ownHost: string | null = null;
let ownStart: string | null | undefined;
let ownMachine: string | null | undefined;

function host(): string {
  ownHost ??= hostname();
  return ownHost;
}

/**
 * A process's start time as `ps -o lstart=` prints it, or null when ps gives
 * none (no such process, or ps failed). TZ and locale are fixed, so every
 * intake process prints the same string for one process.
 */
export function processStartTime(pid: number): string | null {
  try {
    const r = Bun.spawnSync([PS, "-o", "lstart=", "-p", String(pid)], {
      env: { LC_ALL: "C", TZ: "UTC", PATH: "/bin:/usr/bin" },
      stdout: "pipe",
      stderr: "ignore",
    });
    if (r.exitCode !== 0) return null;
    const s = r.stdout.toString().trim().replace(/\s+/g, " ");
    return s === "" ? null : s;
  } catch {
    return null;
  }
}

/** The IOPlatformUUID in `ioreg -rd1 -c IOPlatformExpertDevice` output, or null. */
export function parseIoregUuid(text: string): string | null {
  const m = /"IOPlatformUUID"\s*=\s*"([0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12})"/.exec(text);
  return m ? m[1]!.toUpperCase() : null;
}

/** This machine's hardware UUID from ioreg (macOS), or null when ioreg is missing or fails. */
export function hardwareUuid(): string | null {
  try {
    if (!existsSync(IOREG)) return null;
    const r = Bun.spawnSync([IOREG, "-rd1", "-c", "IOPlatformExpertDevice"], {
      env: { LC_ALL: "C", PATH: "/usr/sbin:/usr/bin:/bin" },
      stdout: "pipe",
      stderr: "ignore",
    });
    return r.exitCode === 0 ? parseIoregUuid(r.stdout.toString()) : null;
  } catch {
    return null;
  }
}

/** This process's machine id, computed once (lockHooks.machineId overrides it). */
function selfMachine(): string | null {
  if (lockHooks.machineId) return lockHooks.machineId();
  if (ownMachine === undefined) ownMachine = hardwareUuid();
  return ownMachine;
}

/**
 * Whether a lock was written on this machine: by machine id when both sides
 * have one, else by hostname.
 */
function sameMachine(h: LockHolder): boolean {
  const mine = selfMachine();
  if (mine !== null && typeof h.machine === "string") return h.machine === mine;
  return h.host === host();
}

/** This process's start time, computed once. */
function selfStart(): string | null {
  if (ownStart === undefined) ownStart = processStartTime(process.pid);
  return ownStart;
}

/** Whether a process with this pid exists (EPERM: it does, another user's). */
export function pidAlive(pid: number): boolean {
  if (!Number.isInteger(pid) || pid <= 0) return false;
  try {
    process.kill(pid, 0);
    return true;
  } catch (e) {
    return (e as NodeJS.ErrnoException).code === "EPERM";
  }
}

// ---- lock files --------------------------------------------------------------

/** Locks this process holds: lock path -> nesting count and the content it wrote. */
const held = new Map<string, { count: number; content: string }>();
let exitHook = false;

function randomHex(): string {
  return Buffer.from(crypto.getRandomValues(new Uint8Array(8))).toString("hex");
}

function errCode(e: unknown): string | undefined {
  return (e as NodeJS.ErrnoException)?.code;
}

function readRaw(path: string): string | null {
  try {
    return readFileSync(path, "utf8");
  } catch (e) {
    if (errCode(e) === "ENOENT") return null;
    throw e;
  }
}

function unlinkQuiet(path: string): void {
  try {
    unlinkSync(path);
  } catch {
    // already gone
  }
}

/** A lock file's holder, or null when the file is not one complete JSON line of the right shape. */
export function parseHolder(raw: string): LockHolder | null {
  if (!raw.endsWith("\n")) return null;
  try {
    const d = JSON.parse(raw) as Record<string, unknown>;
    if (
      typeof d.host !== "string" || d.host === "" ||
      (d.machine !== undefined && d.machine !== null && typeof d.machine !== "string") ||
      typeof d.pid !== "number" || !Number.isInteger(d.pid) || d.pid <= 0 ||
      (d.start !== null && typeof d.start !== "string") ||
      typeof d.command !== "string" || typeof d.ts !== "string" || typeof d.nonce !== "string"
    ) return null;
    return d as unknown as LockHolder;
  } catch {
    return null;
  }
}

/**
 * Stale per the header rules. A file naming this process's pid that it does
 * not hold (acquireLock checks that first) is stale too: an earlier process
 * with the same pid, or a release that could not remove the file.
 */
function isStale(h: LockHolder): boolean {
  if (!sameMachine(h)) return false;
  if (h.pid === process.pid) return true;
  if (!pidAlive(h.pid)) return true;
  if (h.start === null) return false;
  const now = processStartTime(h.pid);
  // ps gave nothing: the process ended meanwhile, or ps failed (then still alive).
  if (now === null) return !pidAlive(h.pid);
  return now !== h.start;
}

/**
 * Create `path` holding `content`, or return false when it exists. The temp
 * file is O_EXCL and fsynced before the link, so the name only ever appears
 * with its full content.
 */
function tryCreate(path: string, content: string): boolean {
  const tmp = `${path}.tmp-${process.pid}-${randomHex()}`;
  const fd = openSync(tmp, constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL, 0o600);
  try {
    try {
      writeSync(fd, content);
      fsyncSync(fd);
    } finally {
      closeSync(fd);
    }
    linkSync(tmp, path);
    return true;
  } catch (e) {
    if (errCode(e) === "EEXIST") return false;
    throw e;
  } finally {
    unlinkQuiet(tmp);
  }
}

/**
 * Remove the stale lock instance `raw` at `path` if this process wins its
 * break token. True when progress was made (the instance is gone, or the
 * token went away), so the caller retries at once; false when another
 * process is breaking it right now, so the caller waits.
 */
function breakStale(path: string, raw: string, content: string, depth: number): boolean {
  const token = `${path}.break-${sha1Hex(raw).slice(0, 16)}`;
  if (tryCreate(token, content)) {
    try {
      if (readRaw(path) === raw) unlinkQuiet(path);
      return true;
    } finally {
      unlinkQuiet(token);
    }
  }
  const traw = readRaw(token);
  if (traw === null) return true;
  if (depth >= 2) return false;
  const th = parseHolder(traw);
  return th !== null && isStale(th) && breakStale(token, traw, content, depth + 1);
}

function releasePath(path: string): void {
  const mine = held.get(path);
  if (!mine) return;
  if (--mine.count > 0) return;
  held.delete(path);
  try {
    // Only our own instance: never a lock someone took over from us.
    if (readRaw(path) === mine.content) unlinkSync(path);
  } catch {
    // gone, or unreadable: nothing of ours to remove
  }
}

function ensureExitHook(): void {
  if (exitHook) return;
  exitHook = true;
  process.on("exit", () => {
    for (const path of [...held.keys()]) {
      held.get(path)!.count = 1;
      releasePath(path);
    }
  });
}

/** The lock file path of `name`. */
export function lockPath(name: string, dir: string = join(cacheDir(), "locks")): string {
  if (!isLockName(name)) throw new Error(`invalid lock name: ${JSON.stringify(name)}`);
  return join(dir, `${name}.lock`);
}

/**
 * Take the lock `name`, waiting up to `waitMs` while another process holds
 * it, then throw LockBusyError. Stale locks are taken over (header). A lock
 * this process already holds is taken again (nested, `reentrant`) and
 * released by the matching release().
 */
export function acquireLock(name: string, opts: LockOptions): LockHandle {
  const dir = opts.dir ?? join(cacheDir(), "locks");
  const path = lockPath(name, dir);
  const handle = (reentrant: boolean): LockHandle => {
    let done = false;
    return {
      name,
      reentrant,
      release() {
        if (done) return;
        done = true;
        releasePath(path);
      },
    };
  };
  const mine = held.get(path);
  if (mine) {
    mine.count++;
    return handle(true);
  }
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  const me: LockHolder = {
    host: host(), machine: selfMachine(), pid: process.pid, start: selfStart(), command: opts.command,
    ts: new Date().toISOString(), nonce: randomHex(),
  };
  const content = JSON.stringify(me) + "\n";
  const waitMs = opts.waitMs ?? lockDefaults.waitMs;
  const pollMs = Math.max(1, opts.pollMs ?? lockDefaults.pollMs);
  const deadline = Date.now() + waitMs;
  // Holders on this machine already found live with their recorded start
  // time: while waiting, only their pid is checked again (no ps spawn per
  // poll). Another machine's lock is never stale, whatever its pid (isStale).
  const live = new Set<string>();
  for (;;) {
    if (tryCreate(path, content)) {
      held.set(path, { count: 1, content });
      ensureExitHook();
      return handle(false);
    }
    const raw = readRaw(path);
    if (raw === null) continue; // released between the two calls
    const holder = parseHolder(raw);
    const stale = holder !== null && (live.has(holder.nonce) ? !pidAlive(holder.pid) : isStale(holder));
    if (holder && !stale && sameMachine(holder)) live.add(holder.nonce);
    if (stale) lockHooks.beforeBreak?.();
    if (stale && breakStale(path, raw, content, 0)) continue;
    const left = deadline - Date.now();
    if (left <= 0) throw new LockBusyError(name, holder);
    Bun.sleepSync(Math.min(pollMs, left));
  }
}

/** Run `fn` under the lock `name`; the lock is released however `fn` ends. */
export function withLock<T>(name: string, opts: LockOptions, fn: () => T): T {
  const lock = acquireLock(name, opts);
  try {
    return fn();
  } finally {
    lock.release();
  }
}

/** The current holder of `name`, or null when it is free or its file is not complete. */
export function readLockHolder(name: string, dir?: string): LockHolder | null {
  const raw = readRaw(lockPath(name, dir));
  return raw === null ? null : parseHolder(raw);
}

/**
 * The holder of `name` when it is live, read without taking the lock: null
 * when the lock is free, its file is not complete or cannot be read, or its
 * holder is stale (header rules: another machine's lock is live; a lock
 * this process holds is live). Never creates or removes anything (no lock
 * dir, no break token). For read-only commands that must tell a live
 * holder from a dead one (libwrite.ts recoveryIssue).
 */
export function liveLockHolder(name: string, dir?: string): LockHolder | null {
  const path = lockPath(name, dir);
  let raw: string | null;
  try {
    raw = readRaw(path);
  } catch {
    return null;
  }
  const holder = raw === null ? null : parseHolder(raw);
  if (!holder) return null;
  if (held.get(path)?.content === raw) return holder;
  return isStale(holder) ? null : holder;
}
