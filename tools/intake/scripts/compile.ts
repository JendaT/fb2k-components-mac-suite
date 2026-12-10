#!/usr/bin/env bun
// Compile the CLI into one program that runs without bun or a checkout
// (README "Compiled build"):
//   bun run scripts/compile.ts <outfile> [arm64|x64]
// The Python helper scripts are not in it: ship shim/*.py where
// src/shimdir.ts looks for them. x64 downloads that target's bun.

import { mkdirSync, statSync } from "node:fs";
import { dirname, join, resolve } from "node:path";

const TARGETS = { arm64: "bun-darwin-arm64", x64: "bun-darwin-x64" } as const;

const [out, arch = "arm64", ...rest] = process.argv.slice(2);
if (!out || rest.length > 0 || !Object.hasOwn(TARGETS, arch)) {
  console.error("usage: bun run scripts/compile.ts <outfile> [arm64|x64]");
  process.exit(2);
}
const target = TARGETS[arch as keyof typeof TARGETS];
const outfile = resolve(out);
mkdirSync(dirname(outfile), { recursive: true });

// Not minified: an E_INTERNAL message keeps its names. The program runs in
// whatever dir foobar2000 was started in, so it must read no .env or
// bunfig.toml from there.
await Bun.build({
  entrypoints: [join(import.meta.dir, "..", "src", "cli.ts")],
  compile: { target, outfile, autoloadDotenv: false, autoloadBunfig: false },
});
console.log(`compiled ${outfile} (${target}, bun ${Bun.version}, ${(statSync(outfile).size / 1e6).toFixed(1)} MB)`);
