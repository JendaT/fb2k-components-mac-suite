// Fake beets shim release mode for CLI tests of `intake tags`
// (INTAKE_BEETS_SHIM="bun <this file>"). Answers `--release <mbid>|search
// <dir> <file>... --json` with the JSON document in the file
// FAKE_SHIM_RELEASE: `{"release": {...}}` (exit 0) or `{"error": "..."}`
// (exit 3). Each invocation's arguments are appended as a JSON line to
// FAKE_SHIM_LOG when set. Synthetic data only; no beets, no network.

import { appendFileSync, readFileSync } from "node:fs";

const args = process.argv.slice(2);
if (process.env.FAKE_SHIM_LOG) appendFileSync(process.env.FAKE_SHIM_LOG, JSON.stringify(args) + "\n");
const doc = JSON.parse(readFileSync(process.env.FAKE_SHIM_RELEASE ?? "", "utf8"));
console.log(JSON.stringify(doc));
process.exit("error" in doc ? 3 : 0);
