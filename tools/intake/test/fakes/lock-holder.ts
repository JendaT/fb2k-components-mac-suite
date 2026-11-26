// A second intake process for the lock tests (test/lock*.test.ts). Modes:
//
//   hold <dir> <name> <command> <readyFile> [holdMs]
//       take the lock, write readyFile, hold it holdMs (default: until
//       killed), release, exit 0. A LockBusyError prints "busy" and exits 3.
//   race <dir> <name> <goFile> <holdMs> <resultFile>
//       wait for goFile, try the lock once (no wait); on success append
//       "won <pid>", hold it holdMs while checking the lock file still holds
//       this process's nonce, then append "intact <pid>" or "lost <pid>";
//       when busy append "busy <pid>". Between judging a lock stale and
//       taking it over, each racer pauses 30 ms (lockHooks), so the racers'
//       takeovers overlap.
//   update <dir> <id> <sidecarPath> <readyFile> <delayMs>
//       take the root's lock as "propose", read its sidecar, write
//       readyFile, wait delayMs, write the sidecar back with a
//       "concurrent_write" history event, release.
//   create <dir> <rootDir> <readyFile> <delayMs> <sidecarFile>
//       take the path lock of a root that has no sidecar yet (as "scan"),
//       write readyFile, wait delayMs, copy sidecarFile to
//       <rootDir>/.intake.json, release.
//   edit <dir> <name> <fakeFlac> <tagsJson>
//       take the lock as "propose" (the default wait), rewrite the fake
//       FLAC's tags (test/libwrite-helpers.ts) to tagsJson, release. A
//       LockBusyError prints "busy" and exits 3.

import { appendFileSync, copyFileSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { acquireLock, LockBusyError, lockHooks, lockNameForDir, lockPath } from "../../src/lock.ts";
import { editFakeTags } from "../libwrite-helpers.ts";

const [mode, dir, ...rest] = process.argv.slice(2);
if (!mode || !dir) throw new Error("usage: lock-holder.ts <mode> <dir> ...");

if (mode === "hold") {
  const [name, command, ready, holdMs] = rest as [string, string, string, string | undefined];
  try {
    const lock = acquireLock(name, { command, dir });
    writeFileSync(ready, String(process.pid));
    await Bun.sleep(holdMs === undefined ? 600_000 : Number(holdMs));
    lock.release();
  } catch (e) {
    if (!(e instanceof LockBusyError)) throw e;
    console.log("busy");
    process.exit(3);
  }
} else if (mode === "race") {
  const [name, go, holdMs, result] = rest as [string, string, string, string];
  lockHooks.beforeBreak = () => Bun.sleepSync(30);
  while (!existsSync(go)) Bun.sleepSync(1);
  try {
    const lock = acquireLock(name, { command: "race", dir, waitMs: 0 });
    appendFileSync(result, `won ${process.pid}\n`);
    const mine = readFileSync(lockPath(name, dir), "utf8");
    let intact = true;
    const end = Date.now() + Number(holdMs);
    while (Date.now() < end) {
      let now: string | null = null;
      try {
        now = readFileSync(lockPath(name, dir), "utf8");
      } catch {
        // deleted under us
      }
      if (now !== mine) intact = false;
      await Bun.sleep(5);
    }
    appendFileSync(result, `${intact ? "intact" : "lost"} ${process.pid}\n`);
    lock.release();
  } catch (e) {
    if (!(e instanceof LockBusyError)) throw e;
    appendFileSync(result, `busy ${process.pid}\n`);
  }
} else if (mode === "update") {
  const [id, sidecarPath, ready, delayMs] = rest as [string, string, string, string];
  const lock = acquireLock(id, { command: "propose", dir });
  const doc = JSON.parse(readFileSync(sidecarPath, "utf8"));
  writeFileSync(ready, String(process.pid));
  await Bun.sleep(Number(delayMs));
  doc.history.push({ ts: new Date().toISOString(), event: "concurrent_write", by: "lock-holder" });
  writeFileSync(sidecarPath, JSON.stringify(doc, null, 2) + "\n");
  lock.release();
} else if (mode === "create") {
  const [rootDir, ready, delayMs, sidecarFile] = rest as [string, string, string, string];
  const lock = acquireLock(lockNameForDir(rootDir), { command: "scan", dir });
  writeFileSync(ready, String(process.pid));
  await Bun.sleep(Number(delayMs));
  copyFileSync(sidecarFile, join(rootDir, ".intake.json"));
  lock.release();
} else if (mode === "edit") {
  const [name, file, tags] = rest as [string, string, string];
  try {
    const lock = acquireLock(name, { command: "propose", dir });
    editFakeTags(file, JSON.parse(tags));
    lock.release();
  } catch (e) {
    if (!(e instanceof LockBusyError)) throw e;
    console.log("busy");
    process.exit(3);
  }
} else {
  throw new Error(`unknown mode ${mode}`);
}
