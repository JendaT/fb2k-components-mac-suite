// artist-spelling.yaml (tag plan, "Canonical artist spelling"): the user's
// preferred spelling of artist names, `canonical: ["<Name>", ...]`, matched
// by fold key. A wrong shape, a non-string or empty entry, or two entries
// with one fold key is a RulesError naming the file and the entry (cli.ts
// reports it as E_BAD_RULES). Remember replaces the entry with the same fold
// key and reports the old spelling; a save keeps unknown top-level keys and
// goes through a temp file and a rename. Synthetic names, temp dirs only.

import { afterEach, beforeEach, expect, test } from "bun:test";
import { chmodSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { RulesError } from "../src/config.ts";
import * as R from "../src/rules.ts";

let dir: string;
const file = () => join(dir, "artist-spelling.yaml");
const write = (text: string) => writeFileSync(file(), text);

beforeEach(() => {
  dir = mkdtempSync(join(tmpdir(), "intake-spelling-"));
});

afterEach(() => {
  rmSync(dir, { recursive: true, force: true });
});

function rulesErrorOf(fn: () => unknown): RulesError {
  let thrown: unknown = null;
  try {
    fn();
  } catch (e) {
    thrown = e;
  }
  expect(thrown).toBeInstanceOf(RulesError);
  return thrown as RulesError;
}

test("load: the list as written, in file order", () => {
  write('canonical:\n  - "Åpìs"\n  - Example Artist\n  - "Guns N’ Example"\n');
  expect(R.loadArtistSpelling(dir)).toEqual({ canonical: ["Åpìs", "Example Artist", "Guns N’ Example"] });
});

test("load: a missing file, an empty file and a file without the section are an empty list", () => {
  expect(R.loadArtistSpelling(dir)).toEqual({ canonical: [] });
  write("");
  expect(R.loadArtistSpelling(dir)).toEqual({ canonical: [] });
  write("other: 1\n");
  expect(R.loadArtistSpelling(dir)).toEqual({ canonical: [] });
});

test("load: every wrong shape is a RulesError naming the file and the entry", () => {
  const cases: [string, string | null, string][] = [
    ["- Example Artist\n", null, "must be a mapping of sections, got a list"],
    ["canonical: Example Artist\n", "canonical", 'must be a list of artist names, got "Example Artist"'],
    ["canonical:\n", "canonical", "must be a list of artist names, got null"],
    ["canonical: {a: b}\n", "canonical", "must be a list of artist names, got a mapping"],
    ["canonical: [Example, 1999]\n", "canonical[1]", "must be an artist name, got 1999"],
    ["canonical: [Example, {a: b}]\n", "canonical[1]", "must be an artist name, got a mapping"],
    ["canonical: [Example, null]\n", "canonical[1]", "must be an artist name, got null"],
    ["canonical: [Example, [x]]\n", "canonical[1]", "must be an artist name, got a list"],
    ['canonical: [""]\n', "canonical[0]", "must not be empty"],
    ['canonical: [Example, "   "]\n', "canonical[1]", "must not be empty"],
  ];
  for (const [text, key, detail] of cases) {
    write(text);
    const e = rulesErrorOf(() => R.loadArtistSpelling(dir));
    expect(e.file).toBe(file());
    expect(e.key).toBe(key);
    expect(e.message).toBe(`${file()}: ${key === null ? "" : `${key}: `}${detail}`);
  }
});

test("load: a YAML syntax error is a RulesError naming the file", () => {
  write("canonical: [unclosed\n");
  expect(rulesErrorOf(() => R.loadArtistSpelling(dir)).file).toBe(file());
});

test("load: two entries with one fold key are a RulesError naming both", () => {
  write('canonical:\n  - "Åpìs"\n  - Example Artist\n  - "APIS"\n');
  const e = rulesErrorOf(() => R.loadArtistSpelling(dir));
  expect(e.key).toBe("canonical[2]");
  expect(e.message).toBe(`${file()}: canonical[2]: "APIS" has the same fold key as canonical[0] "Åpìs"`);
  write('canonical: ["Don’t Example", "DON\'T EXAMPLE"]\n');
  expect(rulesErrorOf(() => R.loadArtistSpelling(dir)).key).toBe("canonical[1]");
});

test("lookup: by fold key; the spelling or null", () => {
  write('canonical: ["Åpìs", "Example Artist"]\n');
  const list = R.loadArtistSpelling(dir);
  expect(R.canonicalSpelling(list, "Apis")).toBe("Åpìs");
  expect(R.canonicalSpelling(list, "  APIS ")).toBe("Åpìs");
  expect(R.canonicalSpelling(list, "Åpìs")).toBe("Åpìs");
  expect(R.canonicalSpelling(list, "example artist")).toBe("Example Artist");
  expect(R.canonicalSpelling(list, "Example Artists")).toBeNull();
  expect(R.canonicalSpelling(list, "")).toBeNull();
  expect(R.canonicalSpelling({ canonical: [] }, "Apis")).toBeNull();
});

test("lookup: an NFD entry is returned as NFC", () => {
  write('canonical: ["Åpìs"]\n');
  expect(R.canonicalSpelling(R.loadArtistSpelling(dir), "apis")).toBe("Åpìs");
});

test("remember: replaces the entry with the same fold key and reports the old spelling", () => {
  write('canonical: ["Example Artist", "Apis", "Other Name"]\n');
  const list = R.loadArtistSpelling(dir);
  expect(R.rememberSpelling(list, "Åpìs")).toBe("Apis");
  expect(list.canonical).toEqual(["Example Artist", "Åpìs", "Other Name"]);
  expect(R.rememberSpelling(list, "Åpìs")).toBeNull(); // already this spelling
  expect(R.rememberSpelling(list, " New Example ")).toBeNull(); // added, trimmed
  expect(list.canonical).toEqual(["Example Artist", "Åpìs", "Other Name", "New Example"]);
  expect(R.rememberSpelling(list, "Åpìs")).toBeNull(); // NFC of the same spelling
  expect(list.canonical[1]).toBe("Åpìs");
  expect(() => R.rememberSpelling(list, "  ")).toThrow("empty");
});

test("save: unknown top-level keys kept in place, the list replaced; it loads again", () => {
  write('version: 2\ncanonical:\n  - Apis\nnotes:\n  kept: [1, 2]\n');
  const list = R.loadArtistSpelling(dir);
  expect(R.rememberSpelling(list, "Åpìs")).toBe("Apis");
  R.rememberSpelling(list, "1999");
  R.rememberSpelling(list, "true");
  R.rememberSpelling(list, "- Dash: Example #1");
  R.saveArtistSpelling(dir, list);
  const doc = Bun.YAML.parse(readFileSync(file(), "utf8")) as Record<string, unknown>;
  expect(Object.keys(doc)).toEqual(["version", "canonical", "notes"]);
  expect(doc).toEqual({ version: 2, canonical: ["Åpìs", "1999", "true", "- Dash: Example #1"], notes: { kept: [1, 2] } });
  expect(R.loadArtistSpelling(dir).canonical).toEqual(["Åpìs", "1999", "true", "- Dash: Example #1"]);
});

test("save: a new file when there was none", () => {
  const list = R.loadArtistSpelling(dir);
  R.rememberSpelling(list, "Example Artist");
  R.saveArtistSpelling(dir, list);
  expect(R.loadArtistSpelling(dir)).toEqual({ canonical: ["Example Artist"] });
});

test("save: atomic; a write that dies midway leaves the old file and no temp file", () => {
  write("canonical:\n  - Apis\n");
  const before = readFileSync(file(), "utf8");
  const list = R.loadArtistSpelling(dir);
  R.rememberSpelling(list, "Åpìs");
  const dying = (path: string, text: string) => {
    writeFileSync(path, text.slice(0, 5));
    throw new Error("killed");
  };
  expect(() => R.saveArtistSpelling(dir, list, dying)).toThrow("killed");
  expect(readFileSync(file(), "utf8")).toBe(before);
  expect(readdirSync(dir)).toEqual(["artist-spelling.yaml"]);
  R.saveArtistSpelling(dir, list);
  expect(readdirSync(dir)).toEqual(["artist-spelling.yaml"]);
  expect(R.loadArtistSpelling(dir).canonical).toEqual(["Åpìs"]);
});

test("save: an existing file keeps its mode", () => {
  write("canonical: [Apis]\n");
  chmodSync(file(), 0o640);
  const list = R.loadArtistSpelling(dir);
  R.rememberSpelling(list, "Åpìs");
  R.saveArtistSpelling(dir, list);
  expect(statSync(file()).mode & 0o777).toBe(0o640);
});
