// A second intake process for the Discogs tests (test/discogs.test.ts). Modes:
//
//   search <baseUrl> <cacheDir> <token> <label> <count> <minIntervalMs>
//       `count` release searches (distinct albums, so no cache hits) through
//       a client on <cacheDir>; prints the lookup statuses as JSON.
//   cachewrite <file> <bytes>
//       rewrite <file> through atomicWrite in a loop, each time a JSON doc
//       of about <bytes>, until killed. The temp file is written in 20
//       chunks 2 ms apart, so a kill usually lands in the middle of a write.

import { closeSync, openSync, writeSync } from "node:fs";
import { atomicWrite, discogsClient } from "../../src/discogs.ts";

const [mode, ...args] = process.argv.slice(2);

if (mode === "search") {
  const [baseUrl, cacheDir, token, label, count, minIntervalMs] = args as [string, string, string, string, string, string];
  const client = discogsClient({ token, baseUrl, cacheDir, minIntervalMs: Number(minIntervalMs) });
  const statuses: string[] = [];
  for (let i = 0; i < Number(count); i++) {
    statuses.push((await client.search({ artist: label, album: `Album ${i}` })).status);
  }
  console.log(JSON.stringify(statuses));
} else if (mode === "cachewrite") {
  const [file, bytes] = args as [string, string];
  const pad = "x".repeat(Number(bytes));
  const slowWrite = (path: string, text: string) => {
    const fd = openSync(path, "w", 0o600);
    try {
      const step = Math.ceil(text.length / 20);
      for (let i = 0; i < text.length; i += step) {
        writeSync(fd, text.slice(i, i + step));
        Bun.sleepSync(2);
      }
    } finally {
      closeSync(fd);
    }
  };
  for (let n = 0; ; n++) atomicWrite(file, JSON.stringify({ n, pad }), slowWrite);
} else {
  throw new Error(`unknown mode ${mode}`);
}
