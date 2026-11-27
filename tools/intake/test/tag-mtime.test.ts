// A library tag write keeps each file's mtime to the nanosecond
// (src/libwrite.ts copyTimes): the swap and recovery's finish path copy the
// times from the original in orig/ with `touch -r`, where utimes() in float
// seconds turned .138667200 s into .138667345 s on the local disk (and into
// .138667300 s on the SMB share of the test-share round). A touch that is
// missing or fails falls back to utimesSync (microsecond precision) and the
// write still lands.
//
// Fake FLAC files and a fake tag_io (libwrite-helpers.ts). Times with a
// sub-microsecond part are set with Python's os.utime(ns=...). Synthetic
// names, temp dirs, no network.

import { afterAll, afterEach, beforeAll, describe, expect, test } from "bun:test";
import { mkdirSync, statSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { cmdTagApply, type TagApplyData, type TagApplyOpts } from "../src/commands-tagapply.ts";
import { copyTimes, libWriteHooks } from "../src/libwrite.ts";
import type { TagIoClient } from "../src/tagio.ts";
import { clearUchgTree, fakeTags, fileTagIo, hasUchg, placeRelease, setUchg, tempDirsIn, type Placed } from "./libwrite-helpers.ts";
import { closeWorld, NO_DISCOGS, openWorld, type World } from "./tagapply-helpers.ts";

const OPTS: TagApplyOpts = {
  json: true, dryRun: false, force: false, filters: {}, choices: null, allBetter: false, fields: null, clear: false, rememberArtist: false,
  undo: null, recover: false, mb: null, discogs: null, releaseDir: null,
};

let w: World;
beforeAll(() => {
  w = openWorld("tagmtime");
});
afterEach(() => {
  libWriteHooks.at = undefined;
  libWriteHooks.crash = undefined;
  libWriteHooks.touch = undefined;
});
afterAll(() => {
  clearUchgTree(w.tmp);
  closeWorld(w);
});

async function apply(args: string[], opts: Partial<TagApplyOpts>, tagIo: TagIoClient = fileTagIo()) {
  const r = await cmdTagApply(args, { ...OPTS, ...opts }, { cacheDir: join(w.tmp, "cache"), ...NO_DISCOGS, shim: null, tagIo });
  return { ...r, reply: r.data as TagApplyData };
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

/** Per file: atime and mtime in ns, each with a sub-microsecond part that float seconds do not keep. */
const TIMES: Record<string, { atime: bigint; mtime: bigint }> = {
  [F1]: { atime: 1577934245_138667201n, mtime: 1577934245_138667200n },
  [F2]: { atime: 1577934300_271828183n, mtime: 1577934300_271828100n },
};

/** `ns` since the epoch as touch -d's UTC form with nine fraction digits: YYYY-MM-DDThh:mm:ss.nnnnnnnnnZ. */
function touchStamp(ns: bigint): string {
  const s = ns / 1_000_000_000n;
  const frac = (ns % 1_000_000_000n).toString().padStart(9, "0");
  return new Date(Number(s) * 1000).toISOString().replace(/\.\d{3}Z$/, `.${frac}Z`);
}

/**
 * Set `p`'s times in nanoseconds with touch -d (Node's utimes takes float
 * seconds, which drop the sub-microsecond part this test is about). No
 * Python: /usr/bin/python3 is a stub that prompts for an install on a Mac
 * without the command line tools.
 */
function setTimesNs(p: string, atime: bigint, mtime: bigint): void {
  for (const [flag, ns] of [["-a", atime], ["-m", mtime]] as const) {
    const r = Bun.spawnSync(["/usr/bin/touch", "-c", flag, "-d", touchStamp(ns), p], { stdout: "ignore", stderr: "pipe" });
    if (r.exitCode !== 0) throw new Error(`setting times failed: ${r.stderr.toString()}`);
  }
}

const mtimeNs = (p: string): bigint => statSync(p, { bigint: true }).mtimeNs;

/** A placed release whose files carry TIMES; returns it with each file's mtime in ns as read back. */
function placeWithTimes(): { rel: Placed; before: Record<string, bigint> } {
  const rel = placeRelease(w, TAGS);
  const before: Record<string, bigint> = {};
  for (const p of [F1, F2]) {
    setTimesNs(join(rel.dir, p), TIMES[p]!.atime, TIMES[p]!.mtime);
    before[p] = mtimeNs(join(rel.dir, p));
    expect(before[p]).toBe(TIMES[p]!.mtime); // the disk keeps nanoseconds
  }
  return { rel, before };
}

describe("mtime kept to the nanosecond", () => {
  test("a library write and its undo: each written file's mtime is the original's, ns equal (one file with uchg)", async () => {
    const { rel, before } = placeWithTimes();
    setUchg(join(rel.dir, F2), true);
    try {
      const r = await apply([rel.id], { choices: choices() });
      expect(r.errors).toEqual([]);
      expect(r.reply.mode).toBe("written");
      const undoId = r.reply.undo_id!;
      expect(undoId).toBeTruthy();
      expect(fakeTags(join(rel.dir, F1)).TITLE).toEqual(["First"]);
      expect(fakeTags(join(rel.dir, F2)).TITLE).toEqual(["Second"]);
      for (const p of [F1, F2]) expect(mtimeNs(join(rel.dir, p))).toBe(before[p]!);
      expect(hasUchg(join(rel.dir, F2))).toBe(true);

      const u = await apply([rel.id], { undo: undoId });
      expect(u.errors).toEqual([]);
      expect(u.reply.mode).toBe("undone");
      expect(fakeTags(join(rel.dir, F1)).TITLE).toEqual(["Frist"]);
      expect(fakeTags(join(rel.dir, F2)).TITLE).toEqual(["Secnod"]);
      for (const p of [F1, F2]) expect(mtimeNs(join(rel.dir, p))).toBe(before[p]!);
      expect(hasUchg(join(rel.dir, F2))).toBe(true);
    } finally {
      clearUchgTree(rel.dir);
    }
  });

  test("recovery's finish path: the new file placed but not settled gets its original's mtime from orig/, ns equal", async () => {
    const { rel, before } = placeWithTimes();
    libWriteHooks.crash = true;
    libWriteHooks.at = (s, p) => {
      if (s === "swap_times" && p === F2) throw new Error("crash at swap_times");
    };
    await expect(apply([rel.id], { choices: choices() })).rejects.toThrow("crash at swap_times");
    libWriteHooks.crash = undefined;
    libWriteHooks.at = undefined;
    expect(tempDirsIn(rel.dir)).toHaveLength(1);
    expect(fakeTags(join(rel.dir, F2)).TITLE).toEqual(["Second"]); // placed
    expect(mtimeNs(join(rel.dir, F2))).not.toBe(before[F2]!); // not settled: the copy's own mtime

    const r = await apply([rel.id], { recover: true });
    expect(r.errors).toEqual([]);
    expect(r.reply.recovered).toBe("finished");
    expect(tempDirsIn(rel.dir)).toEqual([]);
    for (const p of [F1, F2]) expect(mtimeNs(join(rel.dir, p))).toBe(before[p]!);
  });
});

describe("touch failing", () => {
  test.each([
    ["exits non-zero", "/usr/bin/false"],
    ["is missing", "/nonexistent/intake-test/touch"],
  ])("touch %s: the write still lands, mtime set by utimesSync to the microsecond", async (_label, touch) => {
    const { rel, before } = placeWithTimes();
    libWriteHooks.touch = touch;
    const r = await apply([rel.id], { choices: choices() });
    expect(r.errors).toEqual([]);
    expect(r.reply.undo_id).toBeTruthy();
    expect(fakeTags(join(rel.dir, F1)).TITLE).toEqual(["First"]);
    for (const p of [F1, F2]) {
      const drift = mtimeNs(join(rel.dir, p)) - before[p]!;
      expect(drift < 0n ? -drift : drift).toBeLessThan(1000n);
    }
  });

  test("copyTimes directly: touch copies ns-exact; a failing or missing touch falls back (false); a failing fallback throws", () => {
    const dir = join(w.tmp, "copytimes");
    mkdirSync(dir, { recursive: true });
    const ref = join(dir, "ref");
    const target = join(dir, "target");
    writeFileSync(ref, "r");
    writeFileSync(target, "t");
    setTimesNs(ref, TIMES[F1]!.atime, TIMES[F1]!.mtime);
    const st = statSync(ref);

    expect(copyTimes(ref, target, st)).toBe(true);
    expect(statSync(target, { bigint: true })).toMatchObject({ atimeNs: TIMES[F1]!.atime, mtimeNs: TIMES[F1]!.mtime });

    for (const touch of ["/usr/bin/false", join(dir, "no-such-touch")]) {
      setTimesNs(target, 1_000_000_000n, 1_000_000_000n);
      libWriteHooks.touch = touch;
      expect(copyTimes(ref, target, st)).toBe(false);
      const drift = mtimeNs(target) - TIMES[F1]!.mtime;
      expect(drift < 0n ? -drift : drift).toBeLessThan(1000n);
    }

    libWriteHooks.touch = "/usr/bin/false";
    expect(() => copyTimes(ref, join(dir, "missing"), st)).toThrow();
  });
});
