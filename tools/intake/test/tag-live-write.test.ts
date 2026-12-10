// `tags` and `tag-apply --dry-run` tell a running library tag write from an
// interrupted one (src/libwrite.ts recoveryIssue, src/lock.ts
// liveLockHolder). Both are read-only and take no lock, so a temp dir alone
// looked like an interrupted write: in the test-share round `tags` reported
// `recovery_pending` during a live `tag-apply` on the same album, and the
// component would have offered "recover", which only waits 5 s for E_LOCKED.
// Now, with a write owed recovery, the album lock is read without taking it:
// a live `tag-apply` holder (this machine's, by pid and start time, or
// another machine's) gives `write_in_progress`; a lock held by another
// command, a stale lock (its holder SIGKILLed) or no lock gives
// `recovery_pending`. Neither command creates, takes or removes a lock file.
//
// The write left owed is the real write killed after its write-ahead
// (libWriteHooks.crash); the lock is held by a child process
// (test/fakes/lock-holder.ts) or written by hand for another machine. Fake
// FLAC files and a fake tag_io (libwrite-helpers.ts). Synthetic names, temp
// dirs, no network.

import { afterAll, afterEach, beforeAll, describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { cmdTagApply, type TagApplyData, type TagApplyOpts } from "../src/commands-tagapply.ts";
import { cmdTags, type TagsRelease } from "../src/commands-tags.ts";
import { libWriteHooks } from "../src/libwrite.ts";
import { liveLockHolder, lockPath, readLockHolder } from "../src/lock.ts";
import type { TagIoClient } from "../src/tagio.ts";
import { clearUchgTree, fileTagIo, placeRelease, snapshot, tempDirsIn, type Placed } from "./libwrite-helpers.ts";
import { closeWorld, NO_DISCOGS, openWorld, type World } from "./tagapply-helpers.ts";

const HOLDER = join(import.meta.dir, "fakes", "lock-holder.ts");

const OPTS: TagApplyOpts = {
  json: true, dryRun: false, force: false, filters: {}, choices: null, allBetter: false, fields: null, clear: false, rememberArtist: false,
  undo: null, recover: false, mb: null, discogs: null, releaseDir: null,
};

let w: World;
beforeAll(() => {
  w = openWorld("taglive");
});
afterEach(() => {
  libWriteHooks.at = undefined;
  libWriteHooks.crash = undefined;
});
afterAll(() => {
  clearUchgTree(w.tmp);
  closeWorld(w);
});

const cache = () => join(w.tmp, "cache");
const locks = () => join(process.env.INTAKE_CACHE_DIR!, "locks");
const lockNames = (): string[] => (existsSync(locks()) ? readdirSync(locks()).sort() : []);

async function apply(args: string[], opts: Partial<TagApplyOpts>, tagIo: TagIoClient = fileTagIo()) {
  const r = await cmdTagApply(args, { ...OPTS, ...opts }, { cacheDir: cache(), ...NO_DISCOGS, shim: null, tagIo });
  return { ...r, reply: r.data as TagApplyData };
}

async function tags(args: string[], tagIo: TagIoClient = fileTagIo()) {
  const r = await cmdTags(args, { ...OPTS, offline: true, refresh: false }, { tagIo, shim: null, ...NO_DISCOGS, cacheDir: cache() });
  return { ...r, rows: (r.data ?? []) as TagsRelease[] };
}

const F1 = "01 First.flac";
const F2 = "02 Second.flac";
const TAGS = {
  [F1]: { TITLE: ["Frist"], ARTIST: ["Example Artist"] },
  [F2]: { TITLE: ["Secnod"], ARTIST: ["Example Artist"] },
};

function choices(): string {
  const p = join(w.tmp, `choices-${++w.seq}.json`);
  writeFileSync(
    p,
    JSON.stringify({
      changes: [
        { path: F1, field: "TITLE", source: "user", value: ["First"], expect: ["Frist"] },
        { path: F2, field: "TITLE", source: "user", value: ["Second"], expect: ["Secnod"] },
      ],
    }),
  );
  return p;
}

/** A placed release with a write owed recovery: killed right after its write-ahead (a temp dir and a pending record). */
async function owed(): Promise<Placed> {
  const rel = placeRelease(w, TAGS);
  libWriteHooks.crash = true;
  libWriteHooks.at = (s, p) => {
    if (s === "swap_check" && p === F1) throw new Error("crash at swap_check");
  };
  await expect(apply([rel.id], { choices: choices() })).rejects.toThrow("crash at swap_check");
  libWriteHooks.crash = undefined;
  libWriteHooks.at = undefined;
  expect(tempDirsIn(rel.dir)).toHaveLength(1);
  return rel;
}

/** A child process holding lock `name` as `command` until stopped (lock-holder.ts hold). */
async function holdLock(name: string, command: string) {
  const ready = join(w.tmp, `ready-${++w.seq}`);
  const child = Bun.spawn([process.execPath, "run", HOLDER, "hold", locks(), name, command, ready], {
    env: { ...process.env }, stdin: "ignore", stdout: "ignore", stderr: "inherit",
  });
  for (let i = 0; i < 1500 && !existsSync(ready); i++) await Bun.sleep(10);
  expect(existsSync(ready)).toBe(true);
  return {
    child,
    /** Kill the holder; its lock file stays behind (no exit hook runs). */
    async kill(signal: "SIGTERM" | "SIGKILL" = "SIGTERM") {
      if (child.exitCode === null && child.signalCode === null) child.kill(signal);
      await child.exited;
    },
    /** Kill the holder and remove the lock file it left. */
    async stop() {
      await this.kill();
      if (readLockHolder(name)?.pid === child.pid) rmSync(lockPath(name));
    },
  };
}

/** The issue `tags` and `tag-apply --dry-run` report for `rel`, each; the release dir and the lock dir unchanged by them. */
async function issuesOf(rel: Placed): Promise<{ tags: string[]; dry: string[] }> {
  const dir = snapshot(rel.dir);
  const lockDir = lockNames();
  const lockFile = existsSync(lockPath(rel.id)) ? readFileSync(lockPath(rel.id), "utf8") : null;
  const t = await tags([rel.id]);
  expect(t.errors).toEqual([]);
  const dry = await apply([rel.id], { choices: choices(), dryRun: true });
  expect(dry.errors).toEqual([]);
  expect(dry.exitCode).toBe(0);
  expect(snapshot(rel.dir)).toEqual(dir);
  expect(lockNames()).toEqual(lockDir);
  expect(existsSync(lockPath(rel.id)) ? readFileSync(lockPath(rel.id), "utf8") : null).toBe(lockFile);
  const pick = (xs: string[]) => xs.filter((x) => x === "write_in_progress" || x === "recovery_pending");
  return { tags: pick(t.rows[0]!.issues), dry: pick(dry.reply.issues) };
}

describe("a write owed recovery: running or interrupted", () => {
  test("the album lock held by a live tag-apply: tags and tag-apply --dry-run report write_in_progress", async () => {
    const rel = await owed();
    const h = await holdLock(rel.id, "tag-apply");
    try {
      expect(await issuesOf(rel)).toEqual({ tags: ["write_in_progress"], dry: ["write_in_progress"] });
      expect(readLockHolder(rel.id)).toMatchObject({ pid: h.child.pid, command: "tag-apply" }); // still the holder's
    } finally {
      await h.stop();
    }
  }, 30_000);

  test("another machine's tag-apply lock counts as live (never stale): write_in_progress", async () => {
    const rel = await owed();
    mkdirSync(locks(), { recursive: true });
    const holder = {
      host: "other-mac.example", machine: "00000000-0000-4000-8000-000000000001", pid: 999_999, start: null, command: "tag-apply",
      ts: new Date().toISOString(), nonce: "0123456789abcdef",
    };
    writeFileSync(lockPath(rel.id), JSON.stringify(holder) + "\n");
    try {
      expect(liveLockHolder(rel.id)).toEqual(holder);
      expect(await issuesOf(rel)).toEqual({ tags: ["write_in_progress"], dry: ["write_in_progress"] });
    } finally {
      rmSync(lockPath(rel.id));
    }
  });

  test("the same lock held by another command (propose): recovery_pending", async () => {
    const rel = await owed();
    const h = await holdLock(rel.id, "propose");
    try {
      expect(await issuesOf(rel)).toEqual({ tags: ["recovery_pending"], dry: ["recovery_pending"] });
    } finally {
      await h.stop();
    }
  }, 30_000);

  test("a stale tag-apply lock (its holder SIGKILLed): recovery_pending, and the stale lock file is left as it is", async () => {
    const rel = await owed();
    const h = await holdLock(rel.id, "tag-apply");
    try {
      await h.kill("SIGKILL");
      const left = readFileSync(lockPath(rel.id), "utf8");
      expect(readLockHolder(rel.id)).toMatchObject({ pid: h.child.pid, command: "tag-apply" });
      expect(liveLockHolder(rel.id)).toBeNull();
      expect(await issuesOf(rel)).toEqual({ tags: ["recovery_pending"], dry: ["recovery_pending"] });
      expect(readFileSync(lockPath(rel.id), "utf8")).toBe(left); // not broken by a read-only command
    } finally {
      await h.stop();
    }
  }, 30_000);

  test("no lock: recovery_pending; tags and the dry run take no lock and create no lock file", async () => {
    const rel = await owed();
    expect(existsSync(lockPath(rel.id))).toBe(false);
    const seen: boolean[] = [];
    const watch = fileTagIo({ onRead: () => seen.push(existsSync(lockPath(rel.id))) });
    const t = await tags([rel.id], watch);
    expect(t.rows[0]!.issues).toContain("recovery_pending");
    expect(t.rows[0]!.issues).not.toContain("write_in_progress");
    const dry = await apply([rel.id], { choices: choices(), dryRun: true }, watch);
    expect(dry.reply.issues).toEqual(["recovery_pending"]);
    expect(seen.length).toBeGreaterThan(0);
    expect(seen.every((x) => !x)).toBe(true);
    expect(existsSync(lockPath(rel.id))).toBe(false);
    expect(await issuesOf(rel)).toEqual({ tags: ["recovery_pending"], dry: ["recovery_pending"] });
  });

  test("nothing owed: neither issue, even with a live tag-apply holding the lock", async () => {
    const rel = placeRelease(w, TAGS);
    const h = await holdLock(rel.id, "tag-apply");
    try {
      expect(await issuesOf(rel)).toEqual({ tags: [], dry: [] });
    } finally {
      await h.stop();
    }
  }, 30_000);
});

describe("liveLockHolder", () => {
  test("never creates anything: a missing lock dir stays missing; an incomplete lock file is no holder", () => {
    const dir = join(w.tmp, "no-locks-here");
    expect(liveLockHolder("itk_0badc0de", dir)).toBeNull();
    expect(existsSync(dir)).toBe(false);
    mkdirSync(dir);
    writeFileSync(join(dir, "itk_0badc0de.lock"), '{"host":"x"'); // half-written: no newline
    expect(liveLockHolder("itk_0badc0de", dir)).toBeNull();
    expect(readdirSync(dir)).toEqual(["itk_0badc0de.lock"]);
  });
});
