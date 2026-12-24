// Doc 03 v1.3 `gc --dry-run --json` (amendment 004 item 16): each row gains
// `paths: [{path, kind, to}]`, every file gc would dispose of now, in
// sidecar order; files already missing are left out; a `too_young` row has
// none. `path` is absolute; `kind` is audio, shadow or artifact; `to` is the
// absolute dj destination under --relocate-dj, else null. The dry run
// re-verifies the library copy first, as gc does, and changes nothing.

import { afterAll, beforeAll, expect, test } from "bun:test";
import { existsSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { basename, join } from "node:path";
import { cmdScan } from "../src/commands.ts";
import { cmdAssign } from "../src/commands-p2.ts";
import { cmdApprove, cmdExecute, cmdGc, cmdPropose, type GcPath } from "../src/commands-p3.ts";
import type { Providers } from "../src/providers.ts";
import { readSidecar } from "../src/sidecar.ts";
import type { Sidecar } from "../src/types.ts";
import { collectSidecars, makeTierRoots, setupCorpus, treeHash, type Corpus } from "./helpers.ts";

const CLI = join(import.meta.dir, "..", "src", "cli.ts");
const OPTS = {
  json: true, dryRun: false, force: false, filters: {}, all: false,
  allResolved: false, batch: null, approved: false, resume: false,
  age: null, relocateDj: false, collection: null, by: null,
};
const DRY = { ...OPTS, dryRun: true };
const OFFLINE: { providers: Providers } = { providers: { discogs: null, similar: null, shim: null } };
const DJ_COLLECTION = "[Psychill & Chillout & Psydub]";

let corpus: Corpus;
let journalPath: string;
let djZone: string;

const POLLEN = () => join(corpus.income, "downloads", "Aes Dana [2012] Pollen (Ultimae Records; inre042)");
const OTT = () => join(corpus.income, "todo", "Ott - Blumenkraft (2003)");
const doc = (dir: string): Sidecar => readSidecar(join(dir, ".intake.json"))!;

function world(): string {
  return JSON.stringify({
    income: treeHash(corpus.income),
    sidecars: collectSidecars(corpus.income),
    journal: existsSync(journalPath) ? readFileSync(journalPath, "utf8") : null,
    dj: existsSync(djZone),
  });
}

beforeAll(async () => {
  corpus = setupCorpus();
  delete process.env.DISCOGS_TOKEN;
  delete process.env.LASTFM_API_KEY;
  const library = join(corpus.dir, "library");
  journalPath = join(corpus.dir, "journal", "intake-journal.ndjson");
  djZone = join(corpus.dir, "dj");
  writeFileSync(
    join(corpus.rules, "structure.yaml"),
    [
      "tiers:",
      `  music.uhq: { root: ${library}/music.uhq, gate: hires, growth: active }`,
      `  music.hq: { root: ${library}/music.hq, gate: lossless-first, growth: primary }`,
      "journal:",
      `  path: ${journalPath}`,
      "gc:",
      `  dj_zone: ${djZone}`,
      `  dj_collections: ["${DJ_COLLECTION}"]`,
      "",
    ].join("\n"),
  );
  makeTierRoots(corpus.rules);
  expect((await cmdScan([], { ...OPTS, all: true })).errors).toEqual([]);
  // Ott (quality shadows) goes to a collection outside the dj list.
  expect((await cmdAssign([OTT()], { ...OPTS, collection: "[Ambient]" }, OFFLINE)).errors).toEqual([]);
  for (const dir of [POLLEN(), OTT()]) {
    expect((await cmdPropose([dir], OPTS, OFFLINE)).errors).toEqual([]);
    expect(cmdApprove([dir], OPTS).errors).toEqual([]);
    expect((await cmdExecute([dir], OPTS)).errors).toEqual([]);
    expect(doc(dir).status).toBe("placed");
  }
  expect(doc(POLLEN()).proposal!.target_collection).toBe(DJ_COLLECTION);
});

afterAll(() => {
  rmSync(corpus.dir, { recursive: true, force: true });
});

test("delete: audio and shadows in sidecar order, then the artifacts; to is null; nothing changes", async () => {
  const before = world();
  const r = await cmdGc([OTT(), POLLEN()], DRY);
  expect(r.errors).toEqual([]);
  const [ott, pollen] = r.data!;
  const sc = doc(OTT());
  expect(ott!.paths).toEqual(sc.files.map((f): GcPath => ({
    path: join(OTT(), f.path), kind: f.quality_shadow ? "shadow" : "audio", to: null,
  })));
  expect(ott!.paths!.filter((p) => p.kind === "shadow").map((p) => basename(p.path))).toEqual([
    "01 - Jack's Cheese and Bread Snack.mp3", "02 - Splitting an Atom.mp3", "03 - Smoked Glass and Chrome.mp3",
  ]);
  expect(ott!.files).toBe(6); // unchanged: every sidecar file
  expect(pollen!.paths).toEqual([
    ...doc(POLLEN()).files.map((f): GcPath => ({ path: join(POLLEN(), f.path), kind: "audio", to: null })),
    { path: join(POLLEN(), "cover.jpg"), kind: "artifact", to: null },
  ]);
  expect(world()).toBe(before);
});

test("--relocate-dj: the audio's absolute dj destination; artifacts are still deleted (to null)", async () => {
  const r = await cmdGc([POLLEN(), OTT()], { ...DRY, relocateDj: true });
  expect(r.errors).toEqual([]);
  const [pollen, ott] = r.data!;
  expect(pollen!.action).toBe("relocate_dj");
  const dest = join(djZone, basename(doc(POLLEN()).placed!.target_path));
  expect(pollen!.paths).toEqual([
    ...doc(POLLEN()).files.map((f): GcPath => ({ path: join(POLLEN(), f.path), kind: "audio", to: join(dest, f.path) })),
    { path: join(POLLEN(), "cover.jpg"), kind: "artifact", to: null },
  ]);
  // Ott's collection is not a dj collection: deleted, so no destination.
  expect(ott!.action).toBe("delete");
  expect(ott!.paths!.every((p) => p.to === null)).toBe(true);
});

test("a file already missing is left out; a too_young row has no paths", async () => {
  const shadow = join(OTT(), "02 - Splitting an Atom.mp3");
  const bytes = readFileSync(shadow);
  rmSync(shadow);
  try {
    const r = await cmdGc([OTT()], DRY);
    expect(r.errors).toEqual([]);
    expect(r.data![0]!.paths!.map((p) => p.path)).not.toContain(shadow);
    expect(r.data![0]!.paths!.length).toBe(5);
  } finally {
    writeFileSync(shadow, bytes);
  }
  const young = await cmdGc([OTT()], { ...DRY, age: 9999 });
  expect(young.errors).toEqual([]);
  expect(young.data).toEqual([{ id: doc(OTT()).id, root_path: OTT(), skipped: "too_young" }]);
});

test("gc --dry-run --json carries paths; a real gc disposes of exactly those files", async () => {
  const proc = Bun.spawnSync([process.execPath, "run", CLI, "gc", POLLEN(), "--relocate-dj", "--dry-run", "--json"], {
    env: { ...process.env, INTAKE_RULES_DIR: corpus.rules },
  });
  expect(proc.exitCode).toBe(0);
  const env = JSON.parse(proc.stdout.toString()) as { ok: boolean; data: { paths: GcPath[] }[] };
  expect(env.ok).toBe(true);
  const paths = env.data[0]!.paths;
  expect(paths.length).toBe(5);

  const r = await cmdGc([POLLEN()], { ...OPTS, relocateDj: true });
  expect(r.errors).toEqual([]);
  for (const p of paths) {
    expect(existsSync(p.path)).toBe(false);
    if (p.to !== null) expect(existsSync(p.to)).toBe(true);
  }
});
