// The tag I/O helper runs under a time limit, in its own process group
// (subprocessTagIo through runTool, src/proc.ts), like the beets shim
// (shim-timeout.test.ts). A fake helper only: a small sh script in a temp
// dir, no Python, no mutagen. It starts `sleep` in the background, records
// "<own pid> <sleep pid>" and waits, so the tests see that a kill reaches the
// whole helper. Every test kills what it started, even when it fails.
// - SIGTERM: a bun child running tag_io's read, signalled while the fake hangs;
// - time limit: tag_io_timeout, and both processes gone.

import { afterAll, afterEach, beforeAll, beforeEach, expect, test } from "bun:test";
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { subprocessTagIo, TagIoError } from "../src/tagio.ts";

const TAGIO_TS = join(import.meta.dir, "..", "src", "tagio.ts");

// The limit must leave the fake time to start sh and sleep and record both
// PIDs on a loaded machine (shim-timeout.test.ts uses the same).
const LIMIT_MS = 2000;

let tmp: string;
let pidFile: string;
/** `/bin/sh <fake>`: the helper's command line before its arguments; it hangs whatever they are. */
let helper: string[];

beforeAll(() => {
  tmp = mkdtempSync(join(tmpdir(), "intake-tagiostop-"));
  pidFile = join(tmp, "fake.pids");
  const script = join(tmp, "tag_io.sh");
  writeFileSync(script, [
    "/bin/sleep 30 &",
    `echo "$$ $!" > '${pidFile}.tmp' && mv '${pidFile}.tmp' '${pidFile}'`,
    "wait",
    "exit 0",
  ].join("\n") + "\n");
  helper = ["/bin/sh", script];
});

beforeEach(() => {
  rmSync(pidFile, { force: true });
});

afterEach(() => {
  for (const pid of fakePids()) {
    try {
      process.kill(pid, "SIGKILL");
    } catch {
      // gone, as it should be
    }
  }
});

afterAll(() => {
  rmSync(tmp, { recursive: true, force: true });
});

function fakePids(): number[] {
  return existsSync(pidFile) ? readFileSync(pidFile, "utf8").trim().split(" ").map(Number) : [];
}

function alive(pid: number): boolean {
  try {
    process.kill(pid, 0);
    return true;
  } catch (e) {
    return (e as NodeJS.ErrnoException).code !== "ESRCH";
  }
}

async function waitFor(cond: () => boolean, ms: number): Promise<boolean> {
  const end = Date.now() + ms;
  while (Date.now() < end) {
    if (cond()) return true;
    await Bun.sleep(20);
  }
  return cond();
}

/** Both PIDs of the hanging fake were recorded, and both are gone. */
async function expectGroupGone(): Promise<void> {
  const pids = fakePids();
  expect(pids).toHaveLength(2);
  for (const pid of pids) expect(await waitFor(() => !alive(pid), 2000)).toBe(true);
}

const FILES = ["01 - Track.flac"];

test("SIGTERM to intake mid-tag_io kills the helper's process group, and intake ends by SIGTERM", async () => {
  const code = [
    `import { subprocessTagIo } from ${JSON.stringify(TAGIO_TS)};`,
    `await subprocessTagIo(${JSON.stringify(helper)}, 60_000).read(${JSON.stringify(tmp)}, ${JSON.stringify(FILES)}).then(`,
    `  (r) => console.log("returned", JSON.stringify(r)),`,
    `  (e) => console.log("threw", String(e)),`,
    `);`,
  ].join("\n");
  const proc = Bun.spawn([process.execPath, "-e", code], { stdout: "pipe", stderr: "pipe", env: { ...process.env } });
  const guard = setTimeout(() => proc.kill("SIGKILL"), 10_000);
  try {
    expect(await waitFor(() => existsSync(pidFile), 5000)).toBe(true);
    proc.kill("SIGTERM");
    await proc.exited;
    expect(proc.signalCode).toBe("SIGTERM");
    expect(await new Response(proc.stdout).text()).toBe("");
    await expectGroupGone();
  } finally {
    clearTimeout(guard);
  }
}, 15_000);

test("a helper past the time limit gives tag_io_timeout, and its whole process group is killed", async () => {
  const started = Date.now();
  const e = await subprocessTagIo(helper, LIMIT_MS).read(tmp, FILES).catch((x) => x);
  expect(e).toBeInstanceOf(TagIoError);
  expect([e.failure, e.detail]).toEqual(["tag_io_timeout", `no reply within ${LIMIT_MS} ms`]);
  expect(Date.now() - started).toBeLessThan(LIMIT_MS + 3000);
  await expectGroupGone();
}, 15_000);
