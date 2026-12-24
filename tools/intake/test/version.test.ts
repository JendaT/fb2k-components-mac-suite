// package.json's version and the CLI_VERSION that `version --json`, the
// sidecars and the journal carry are one number, kept in two places.

import { expect, test } from "bun:test";
import pkg from "../package.json";
import { CLI_VERSION } from "../src/types.ts";

test("package.json version is CLI_VERSION", () => {
  expect(pkg.version).toBe(CLI_VERSION);
});
