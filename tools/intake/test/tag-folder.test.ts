// The folder-name rule (question 3, src/tagchoices.ts folderNameInput):
// album-level tag choices of ALBUMARTIST, ALBUM, DATE, LABEL and
// CATALOGNUMBER name the target folder, never the collection. Wired into
// tag-apply's store and clear (target_path {before, after}), refreshTarget
// (propose) and assign (engine and --collection). A fake tag_io, an empty
// temp library; synthetic names only.

import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { cmdStatus } from "../src/commands.ts";
import { cmdAssign } from "../src/commands-p2.ts";
import { cmdPropose } from "../src/commands-p3.ts";
import { cmdTagApply, type TagApplyData, type TagApplyDeps, type TagApplyOpts } from "../src/commands-tagapply.ts";
import type { Providers } from "../src/providers.ts";
import { readSidecar } from "../src/sidecar.ts";
import * as tagchoices from "../src/tagchoices.ts";
import type { Sidecar, TagChoices } from "../src/types.ts";
import { closeWorld, fakeTagIo, logicRoot, NO_DISCOGS, openWorld, proposal, writeRules, type FakeFile, type World } from "./tagapply-helpers.ts";

const OPTS: TagApplyOpts = {
  json: true, dryRun: false, force: false, filters: {}, choices: null, allBetter: false, fields: null, clear: false, rememberArtist: false,
  undo: null, recover: false, mb: null, discogs: null, releaseDir: null,
};
const OFFLINE: Providers = { discogs: null, similar: null, shim: null };

let w: World;
beforeAll(() => {
  w = openWorld("tagfolder");
});
afterAll(() => closeWorld(w));

const P = ["01 A.flac", "02 B.flac"];
const keys = () => Object.fromEntries(P.map((p, i) => [p, `flacmd5:${w.seq}-${i}`]));
const doc = (sidecarPath: string): Sidecar => readSidecar(sidecarPath)!;
const TAGGED: Record<string, FakeFile> = Object.fromEntries(P.map((p, i) => [p, { fields: { ALBUMARTIST: ["Example Artist"], TITLE: [`T${i}`] } }]));
const ALL_UNTAGGED = [{ value: [] as string[], paths: P }];
const release = (collection: string, folder: string) => join(w.tierRoot, collection, "[Releases]", folder);
const PLAIN = () => release("[Example]", "Example Artist [2004] Example Album");

function choicesFile(changes: unknown[]): string {
  const p = join(w.tmp, `choices-${++w.seq}.json`);
  writeFileSync(p, JSON.stringify({ changes }));
  return p;
}
const albumChange = (field: string, value: string[], expect = [{ value: ["Example Artist"], paths: P }]) => ({ path: null, field, source: "user", value, expect });
const titleChange = () => ({ path: "01 A.flac", field: "TITLE", source: "user", value: ["New"], expect: ["T0"] });

async function apply(args: string[], opts: Partial<TagApplyOpts>, deps: TagApplyDeps = {}) {
  const r = await cmdTagApply(args, { ...OPTS, ...opts }, { tagIo: fakeTagIo(TAGGED), shim: null, ...NO_DISCOGS, ...deps });
  return { ...r, reply: r.data as TagApplyData };
}

describe("tag-apply: target_path before and after", () => {
  test("an album ALBUMARTIST choice renames the target; the collection stays; a dry run reports it and writes nothing; --clear renames back", async () => {
    expect(Object.keys(tagchoices.FOLDER_NAME_CHOICE_FIELDS ?? {})).toEqual(["ALBUMARTIST", "ALBUM", "DATE", "LABEL", "CATALOGNUMBER"]);
    const { id, sidecarPath } = logicRoot(w, keys(), { status: "approved", proposal: proposal(PLAIN()) });
    const file = choicesFile([albumChange("ALBUMARTIST", ["Åpìs Artist"])]);
    const renamed = release("[Example]", "Åpìs Artist [2004] Example Album");
    const bytes = readFileSync(sidecarPath, "utf8");
    const dry = await apply([id], { choices: file, dryRun: true });
    expect(dry.reply.target_path).toEqual({ before: PLAIN(), after: renamed });
    expect(readFileSync(sidecarPath, "utf8")).toBe(bytes);

    const r = await apply([id], { choices: file });
    expect(r.errors).toEqual([]);
    expect(r.reply.target_path).toEqual({ before: PLAIN(), after: renamed });
    const sc = doc(sidecarPath);
    expect(sc.proposal).toMatchObject({ target_collection: "[Example]", target_path: renamed, structure_slot: "releases", assigned_by: "engine" });
    expect(sc.status).toBe("approved");
    expect(cmdStatus([], { ...OPTS, filters: { id } }).data![0]!.proposal!.target_path).toBe(renamed);
    // Storing the same naming again: no change, null.
    expect((await apply([id], { choices: file })).reply.target_path).toBeNull();

    const cleared = await apply([id], { clear: true });
    expect(cleared.reply.target_path).toEqual({ before: renamed, after: PLAIN() });
    expect(doc(sidecarPath).proposal!.target_path).toBe(PLAIN());
  });

  test("DATE gives the year; LABEL with CATALOGNUMBER switch to the label template; a set without folder fields renames back", async () => {
    const { id, sidecarPath } = logicRoot(w, keys(), { status: "proposed", proposal: proposal(PLAIN()) });
    const labelled = release("[Example]", "Example Artist [2005] Example Album (Example Records; EX-001)");
    const r = await apply([id], { choices: choicesFile([
      albumChange("DATE", ["2005-01-02"], ALL_UNTAGGED),
      albumChange("LABEL", ["Example Records"], ALL_UNTAGGED),
      albumChange("CATALOGNUMBER", ["EX-001"], ALL_UNTAGGED),
    ]) });
    expect(r.errors).toEqual([]);
    expect(r.reply.target_path).toEqual({ before: PLAIN(), after: labelled });
    // A replacing set with only a track change: back to the identification's naming.
    expect((await apply([id], { choices: choicesFile([titleChange()]) })).reply.target_path).toEqual({ before: labelled, after: PLAIN() });
    // And a track change on top of that names nothing: null, proposal untouched.
    const before = doc(sidecarPath).proposal;
    expect((await apply([id], { choices: choicesFile([titleChange()]) })).reply.target_path).toBeNull();
    expect(doc(sidecarPath).proposal).toEqual(before);
  });

  test("an empty album value names nothing; no proposal: no target_path", async () => {
    const { id } = logicRoot(w, keys(), { status: "approved", proposal: proposal(PLAIN()) });
    expect((await apply([id], { choices: choicesFile([albumChange("ALBUMARTIST", [])]) })).reply.target_path).toBeNull();
    const { id: bare, sidecarPath } = logicRoot(w, keys(), { status: "resolved" });
    const r = await apply([bare], { choices: choicesFile([albumChange("ALBUMARTIST", ["Åpìs Artist"])]) });
    expect(r.reply.target_path).toBeNull();
    expect(doc(sidecarPath).proposal).toBeNull();
  });

  test("a rebuilt target on a missing tier root: E_NO_TARGET, nothing stored; a track change is still stored", async () => {
    const rules = join(w.tmp, `rules-missing-tier-${++w.seq}`);
    const missing = join(w.tmp, `missing-tier-${w.seq}`);
    writeRules({ ...w, tierRoot: missing }, rules);
    process.env.INTAKE_RULES_DIR = rules;
    try {
      const { id, sidecarPath } = logicRoot(w, keys(), {
        status: "approved", proposal: proposal(join(missing, "[Example]", "[Releases]", "Example Artist [2004] Example Album")),
      });
      const bytes = readFileSync(sidecarPath, "utf8");
      const r = await apply([id], { choices: choicesFile([albumChange("ALBUMARTIST", ["Åpìs Artist"])]) });
      expect(r.exitCode).toBe(2);
      expect(r.errors).toEqual([{ code: "E_NO_TARGET", msg: expect.stringContaining("cannot rename the target folder"), path: expect.any(String) }]);
      expect(readFileSync(sidecarPath, "utf8")).toBe(bytes);
      expect((await apply([id], { choices: choicesFile([titleChange()]) })).exitCode).toBe(0);
    } finally {
      process.env.INTAKE_RULES_DIR = w.rules;
    }
  });
});

describe("propose and assign", () => {
  const choices = (artist: string): TagChoices => ({
    made_at: "2026-11-26T00:00:00+01:00", by: "user", releases: { mb: null, discogs: null }, applied_at: null,
    changes: [{ path: null, field: "ALBUMARTIST", value: [artist], source: "user", expect: [{ value: ["Example Artist"], paths: P }] }],
  });

  test("propose: refreshTarget names the folder from the stored choice", async () => {
    const { id } = logicRoot(w, keys(), { status: "resolved", proposal: proposal(PLAIN()), tagChoices: choices("Åpìs Artist") });
    const r = await cmdPropose([id], { ...OPTS, allResolved: false }, { providers: OFFLINE });
    expect(r.errors).toEqual([]);
    expect(r.data![0]).toMatchObject({ status: "proposed", target_path: release("[Example]", "Åpìs Artist [2004] Example Album") });
  });

  test("assign: the collection from the identification's artist, the folder from the choice; --collection too", async () => {
    const rules = join(w.tmp, `rules-assign-${++w.seq}`);
    writeRules(w, rules);
    writeFileSync(join(rules, "genre-map.yaml"), [
      "artists:", '  Example Artist: { "[Downtempo]": 10 }', '  Other Name: { "[Ambient]": 10 }', "",
    ].join("\n"));
    writeFileSync(join(rules, "label-map.yaml"), "labels: {}\n");
    process.env.INTAKE_RULES_DIR = rules;
    try {
      const { id, sidecarPath } = logicRoot(w, keys(), { status: "resolved", tagChoices: choices("Other Name") });
      const engine = await cmdAssign([id], { ...OPTS, collection: null, by: null }, { providers: OFFLINE });
      expect(engine.errors).toEqual([]);
      expect(engine.data![0]).toMatchObject({ target_collection: "[Downtempo]", target_path: release("[Downtempo]", "Other Name [2004] Example Album") });
      expect(doc(sidecarPath).proposal!.target_path).toBe(release("[Downtempo]", "Other Name [2004] Example Album"));
      const user = await cmdAssign([id], { ...OPTS, collection: "[Psybient]", by: null }, { providers: OFFLINE });
      expect(user.data![0]).toMatchObject({ target_collection: "[Psybient]", target_path: release("[Psybient]", "Other Name [2004] Example Album") });
      // The override's feedback still learns the identification's artist, not the chosen spelling.
      const map = readFileSync(join(rules, "genre-map.yaml"), "utf8");
      expect(map).toContain("Example Artist");
      expect(map).not.toMatch(/feedback:[\s\S]*Other Name/);
    } finally {
      process.env.INTAKE_RULES_DIR = w.rules;
    }
  });
});
