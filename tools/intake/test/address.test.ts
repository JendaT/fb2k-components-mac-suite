// Addressing for the tag commands (src/address.ts): sidecar refs with the
// journal fallback for an id whose sidecar is gone, and --release-dir for a
// library folder (by path, else by the audio hashes of its files). Synthetic
// sidecars and journal records in a temp dir; the audio is copies of the
// synthetic fixture FLACs. The tier roots are temp dirs; the unmounted case
// answers from a fake MountFs, never from /Volumes.

import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, symlinkSync, unlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { basename, join } from "node:path";
import {
  libraryAudioFiles, recordByHashes, recordById, recordByPath, releaseDirProblem, resolveReleases,
  type AddressDeps, type AddressOptions, type Release,
} from "../src/address.ts";
import { audioHash } from "../src/audioHash.ts";
import { appendJournal } from "../src/journal.ts";
import { serializeSidecar } from "../src/sidecar.ts";
import type { MountFs } from "../src/tierroot.ts";
import type { JournalRecord, JsonError, Sidecar, Status } from "../src/types.ts";
import { FIXTURES } from "./helpers.ts";

const POLLEN = join(FIXTURES, "income", "downloads", "Aes Dana [2012] Pollen (Ultimae Records; inre042)");
const TRACKS = ["01 - Iliona.flac", "02 - Signs.flac", "03 - Adonai.flac"];

let tmp: string;
let rules: string;
let income: string;
let tierRoot: string;
let journalPath: string;
let hashes: Record<string, string>; // track name -> flacmd5 key
const key = (t: string): string => hashes[t]!;
let savedRulesDir: string | undefined;
let seq = 0;

const SIDECAR_REF: AddressOptions = { releaseDir: null, offline: false };

function writeRules(dir: string, withJournal: boolean): void {
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "income.yaml"), `income:\n  - name: inbox\n    path: ${income}\n    source_type: web\n`);
  writeFileSync(
    join(dir, "structure.yaml"),
    [
      "tiers:",
      `  music.hq: { root: ${tierRoot}, gate: lossless-first, growth: primary }`,
      ...(withJournal ? ["journal:", `  path: ${journalPath}`] : []),
      "",
    ].join("\n"),
  );
}

beforeAll(async () => {
  savedRulesDir = process.env.INTAKE_RULES_DIR;
  tmp = mkdtempSync(join(tmpdir(), "intake-address-"));
  income = join(tmp, "income", "inbox");
  tierRoot = join(tmp, "library", "music.hq");
  journalPath = join(tmp, "journal", "intake-journal.ndjson");
  rules = join(tmp, "rules");
  mkdirSync(income, { recursive: true });
  mkdirSync(tierRoot, { recursive: true });
  writeRules(rules, true);
  process.env.INTAKE_RULES_DIR = rules;
  hashes = {};
  for (const t of TRACKS) hashes[t] = (await audioHash(join(POLLEN, t))).hash;
});

afterAll(() => {
  if (savedRulesDir === undefined) delete process.env.INTAKE_RULES_DIR;
  else process.env.INTAKE_RULES_DIR = savedRulesDir;
  rmSync(tmp, { recursive: true, force: true });
});

/** A fresh dir holding copies of `files` (dest rel path -> fixture track name). */
function releaseDir(dir: string, files: Record<string, string>): string {
  mkdirSync(dir, { recursive: true });
  for (const [rel, track] of Object.entries(files)) {
    mkdirSync(join(dir, rel, ".."), { recursive: true });
    copyFileSync(join(POLLEN, track), join(dir, rel));
  }
  return dir;
}

const plain = () => Object.fromEntries(TRACKS.map((t) => [t, t]));
const nextId = () => `itk_${(0xa0000000 + ++seq).toString(16)}`;

function sidecar(id: string, status: Status, files: { path: string; hash: string; shadow?: boolean }[]): Sidecar {
  return {
    schema: 1, id, resolver_version: "0.2.0", resolved_at: "2026-11-26T00:00:00+01:00",
    source: { income_folder: "inbox", source_type: "web", archive: null },
    virtual: false,
    files: files.map((f) => ({
      path: f.path, audio_hash: f.hash, codec: "flac", lossless: true, sample_rate: 44100, bit_depth: 16, bitrate: null,
      duration: 1, tags: { albumartist: null, artist: null, album: null, title: null, tracknumber: null, disc: null, date: null },
      ...(f.shadow ? { quality_shadow: true as const } : {}),
    })),
    discs: null,
    cluster: {
      albumartist: "Example Artist", album: "Example Album", confidence: 1, needs_review: false,
      signals: { purity: 1, seq: 1, artifacts: 1, name_parse: 1, quality_homog: 1 },
    },
    quality: { tier_eligible: "hq", issues: [] },
    identification: null, proposal: null, status, history: [],
  };
}

/** An income root with a sidecar over the plain tracks; returns its dir and id. */
function incomeRoot(status: Status, name = `Root ${++seq}`): { dir: string; id: string } {
  const dir = releaseDir(join(income, name), plain());
  const id = nextId();
  writeFileSync(join(dir, ".intake.json"), serializeSidecar(sidecar(id, status, TRACKS.map((t) => ({ path: t, hash: hashes[t]! })))));
  return { dir, id };
}

function record(event: string, sidecarId: string, target: string, audio = TRACKS.map((t) => hashes[t]!)): JournalRecord {
  const r: JournalRecord = {
    seq: ++seq, ts: "2026-11-26T00:00:00+01:00", event, sidecar_id: sidecarId, audio_hashes: audio, target_path: target,
    cli_version: "0.3.0",
  };
  appendJournal(journalPath, r);
  return r;
}

async function resolve1(refs: string[], opts: Partial<AddressOptions> = {}, deps: AddressDeps = {}) {
  const errors: JsonError[] = [];
  const releases = await resolveReleases(refs, { ...SIDECAR_REF, ...opts }, errors, deps);
  return { releases, errors };
}

/** A hash spy around audioHash. */
function hashSpy() {
  const calls: string[] = [];
  return { calls, hash: async (p: string) => (calls.push(basename(p)), audioHash(p)) };
}

const filesOf = (r: Release) => r.files.map((f) => [f.path, f.audio_hash]);

// ---- --release-dir: refusals --------------------------------------------------------

describe("--release-dir refusals (E_BAD_ARGS)", () => {
  test("relative, NUL, at or under an income folder (real paths), and mixed with refs", async () => {
    const link = join(tmp, "link-to-income");
    symlinkSync(income, link);
    const { dir: root } = incomeRoot("approved");
    const cases: [string, RegExp][] = [
      ["library/music.hq/X", /must be an absolute path/],
      [`${tierRoot}/X\u0000Y`, /NUL/],
      [income, /at or under income folder inbox/],
      [root, /at or under income folder inbox/],
      [join(link, basename(root)), /at or under income folder inbox/], // through a symlink
      [join(income, "not yet there"), /at or under income folder inbox/],
    ];
    for (const [dir, msg] of cases) {
      const { releases, errors } = await resolve1([], { releaseDir: dir });
      expect(releases).toEqual([]);
      expect(errors).toHaveLength(1);
      expect(errors[0]!.code).toBe("E_BAD_ARGS");
      expect(errors[0]!.msg).toMatch(msg);
    }
    const both = await resolve1([root], { releaseDir: join(tierRoot, "X") });
    expect(both.errors.map((e) => e.code)).toEqual(["E_BAD_ARGS"]);
    expect(both.releases).toEqual([]);
  });

  test("releaseDirProblem compares NFC real paths", () => {
    const inc = [{ name: "inbox", path: income, source_type: "web" }];
    expect(releaseDirProblem(join(income, "Café"), inc)).toMatch(/income folder inbox/);
    expect(releaseDirProblem(join(tierRoot, "Café"), inc)).toBeNull();
  });
});

describe("--release-dir never selects a sidecar root", () => {
  test("a library dir holding a sidecar is resolved from the journal only; the sidecar's id and status are ignored", async () => {
    const owner = nextId();
    const dir = releaseDir(join(tierRoot, "[Releases]", `Copied ${++seq}`), plain());
    writeFileSync(join(dir, ".intake.json"), serializeSidecar(sidecar(nextId(), "approved", TRACKS.map((t) => ({ path: t, hash: hashes[t]! })))));
    record("placed", owner, dir);
    const { releases, errors } = await resolve1([], { releaseDir: dir });
    expect(errors).toEqual([]);
    expect(releases).toHaveLength(1);
    expect(releases[0]).toMatchObject({
      id: owner, root_path: null, status: null, sidecar: null, sidecar_path: null, files_from: "library", found_by: "path",
    });
  });

  test("a sidecar root outside income and the tier roots: E_NOT_FOUND, never the sidecar", async () => {
    const dir = releaseDir(join(tmp, "elsewhere", `Stray ${++seq}`), plain());
    writeFileSync(join(dir, ".intake.json"), serializeSidecar(sidecar(nextId(), "approved", TRACKS.map((t) => ({ path: t, hash: hashes[t]! })))));
    const { releases, errors } = await resolve1([], { releaseDir: dir });
    expect(releases).toEqual([]);
    expect(errors).toEqual([{ code: "E_NOT_FOUND", msg: expect.stringContaining("no journal record"), path: dir }]);
  });
});

// ---- --release-dir: lookup -------------------------------------------------------------

describe("--release-dir lookup", () => {
  test("by path, NFC journal vs NFD argument (and the reverse); files hashed, at their relative paths", async () => {
    const nfcName = `Åpìs [2020] Example ${++seq}`;
    const dir = releaseDir(join(tierRoot, "[Releases]", nfcName), { ...plain(), "cover.jpg": TRACKS[0]! });
    const owner = nextId();
    record("placed", owner, dir); // NFC
    const nfd = join(tierRoot, "[Releases]", nfcName.normalize("NFD"));
    expect(nfd).not.toBe(dir);
    const spy = hashSpy();
    const { releases, errors } = await resolve1([], { releaseDir: nfd }, { hash: spy.hash });
    expect(errors).toEqual([]);
    expect(releases).toHaveLength(1);
    const r = releases[0]!;
    expect(r).toMatchObject({ id: owner, found_by: "path", release_dir: nfd, base_dir: nfd, files_from: "library" });
    expect(r.record?.sidecar_id).toBe(owner);
    // cover.jpg is not audio: not hashed, not a file.
    expect(filesOf(r)).toEqual(TRACKS.map((t) => [t, key(t)]));
    expect(spy.calls.sort()).toEqual([...TRACKS].sort());

    const nfdName = `Ëxämplé Ärtist ${++seq}`.normalize("NFD");
    const dir2 = releaseDir(join(tierRoot, "[Releases]", nfdName), plain());
    const owner2 = nextId();
    record("placed", owner2, dir2); // NFD in the journal
    const nfcArg = join(tierRoot, "[Releases]", nfdName.normalize("NFC"));
    const again = await resolve1([], { releaseDir: nfcArg });
    expect(again.errors).toEqual([]);
    expect(again.releases[0]).toMatchObject({ id: owner2, found_by: "path" });
  });

  test("by path: the latest placed/retagged record wins; other events never match", async () => {
    const dir = releaseDir(join(tierRoot, "[Releases]", `Retagged ${++seq}`), plain());
    const first = nextId();
    const second = nextId();
    record("placed", first, dir);
    const later = record("retagged", second, dir);
    record("gc_done", nextId(), dir); // not a placement record
    const { releases } = await resolve1([], { releaseDir: dir + "/" });
    expect(releases[0]?.id).toBe(second);
    expect(releases[0]?.record?.seq).toBe(later.seq);
  });

  test("a moved dir is found by its files' hashes; files are mapped by hash at their current paths", async () => {
    const owner = nextId();
    const oldDir = join(tierRoot, "[Releases]", `Apis [2020] Example ${++seq}`); // never created: moved away
    record("placed", owner, oldDir);
    const moved = releaseDir(join(tierRoot, "Åpìs", `Åpìs [2020] Example ${seq}`), {
      "cd1/1. Iliona.flac": TRACKS[0]!,
      "cd1/2. Signs.flac": TRACKS[1]!,
      "cd2/1. Adonai.flac": TRACKS[2]!,
    });
    writeFileSync(join(moved, "cd1", "._1. Iliona.flac"), new Uint8Array(82)); // AppleDouble
    writeFileSync(join(moved, "folder.jpg"), new Uint8Array(4));
    // A tag write's temp dir is never one of the release's files.
    releaseDir(join(moved, ".intake-tmp-u_000000000001", "new"), { "x.flac": TRACKS[0]! });
    const { releases, errors } = await resolve1([], { releaseDir: moved });
    expect(errors).toEqual([]);
    expect(releases).toHaveLength(1);
    expect(releases[0]).toMatchObject({ id: owner, found_by: "hashes", release_dir: moved, base_dir: moved });
    expect(releases[0]!.record?.target_path).toBe(oldDir);
    expect(filesOf(releases[0]!)).toEqual([
      ["cd1/1. Iliona.flac", key(TRACKS[0]!)],
      ["cd1/2. Signs.flac", key(TRACKS[1]!)],
      ["cd2/1. Adonai.flac", key(TRACKS[2]!)],
    ]);
  });

  test("--offline skips the hash lookup: under a tier root E_NOT_FOUND_OFFLINE saying so, nothing hashed", async () => {
    const owner = nextId();
    record("placed", owner, join(tierRoot, "[Releases]", `Gone ${++seq}`));
    const moved = releaseDir(join(tierRoot, "Moved", `Here ${seq}`), plain());
    const spy = hashSpy();
    const { releases, errors } = await resolve1([], { releaseDir: moved, offline: true }, { hash: spy.hash });
    expect(releases).toEqual([]);
    expect(errors).toEqual([{ code: "E_NOT_FOUND_OFFLINE", msg: expect.stringContaining("the hash lookup was skipped (--offline)"), path: moved }]);
    expect(spy.calls).toEqual([]);
    // Without --offline the same dir is found.
    expect((await resolve1([], { releaseDir: moved })).releases[0]?.found_by).toBe("hashes");
  });

  test("no hash lookup outside the tier roots: E_NOT_FOUND, also with --offline (the slow lookup would not find it either)", async () => {
    const owner = nextId();
    record("placed", owner, join(tierRoot, "[Releases]", `Away ${++seq}`));
    const outside = releaseDir(join(tmp, "outside-tiers", `Copy ${seq}`), plain());
    const spy = hashSpy();
    for (const offline of [false, true]) {
      const { releases, errors } = await resolve1([], { releaseDir: outside, offline }, { hash: spy.hash });
      expect(releases).toEqual([]);
      expect(errors).toEqual([{ code: "E_NOT_FOUND", msg: expect.stringContaining("outside the configured tier roots"), path: outside }]);
    }
    expect(spy.calls).toEqual([]);
  });

  test("--offline under a tier root: a dir that is not there is E_NOT_FOUND, not E_NOT_FOUND_OFFLINE", async () => {
    const missing = join(tierRoot, "Moved", `Not There ${++seq}`);
    const { releases, errors } = await resolve1([], { releaseDir: missing, offline: true });
    expect(releases).toEqual([]);
    expect(errors).toEqual([{ code: "E_NOT_FOUND", msg: "release dir not found", path: missing }]);
  });

  test("no record by path or hashes: E_NOT_FOUND (a library release intake never placed)", async () => {
    const dir = releaseDir(join(tierRoot, "Unknown", `Pre-intake ${++seq}`), { "a.flac": TRACKS[0]! });
    const { releases, errors } = await resolve1([], { releaseDir: dir });
    expect(releases).toEqual([]);
    expect(errors).toEqual([{ code: "E_NOT_FOUND", msg: expect.stringContaining("by the audio hashes of its files"), path: dir }]);
  });

  test("record lookups: by id, by path, by hashes (multiset)", () => {
    const recs = [
      { seq: 1, event: "placed", sidecar_id: "itk_00000001", target_path: "/l/A", audio_hashes: ["x", "y"] },
      { seq: 2, event: "gc_done", sidecar_id: "itk_00000001", target_path: "/l/A", audio_hashes: ["x", "y"] },
      { seq: 3, event: "retagged", sidecar_id: "itk_00000001", target_path: "/l/B", audio_hashes: ["y", "x"] },
    ] as JournalRecord[];
    expect(recordById(recs, "itk_00000001")?.seq).toBe(3);
    expect(recordByPath(recs, "/l/A/")?.seq).toBe(1);
    expect(recordByHashes(recs, ["x", "y"])?.seq).toBe(3);
    expect(recordByHashes(recs, ["x", "y", "y"])).toBeNull();
    expect(recordByHashes(recs, ["x"])).toBeNull();
  });

  test("libraryAudioFiles: audio only, sorted, no AppleDouble, no tag temp dir", () => {
    const dir = releaseDir(join(tmp, "listing"), { "b.flac": TRACKS[0]!, "cd2/a.flac": TRACKS[1]! });
    writeFileSync(join(dir, "._b.flac"), new Uint8Array(82));
    writeFileSync(join(dir, "notes.txt"), "x");
    releaseDir(join(dir, ".intake-tmp-u_000000000002", "orig"), { "b.flac": TRACKS[0]! });
    expect(libraryAudioFiles(dir)).toEqual(["b.flac", "cd2/a.flac"]);
  });
});

// ---- sidecar refs -------------------------------------------------------------------------

describe("sidecar refs", () => {
  test("before placement: the root dir and the sidecar's files without shadows, with their keys", async () => {
    const dir = releaseDir(join(income, `Shadowed ${++seq}`), { ...plain(), "hires/01 - Iliona.flac": TRACKS[0]! });
    const id = nextId();
    writeFileSync(join(dir, ".intake.json"), serializeSidecar(sidecar(id, "proposed", [
      ...TRACKS.map((t) => ({ path: t, hash: hashes[t]! })),
      { path: "hires/01 - Iliona.flac", hash: "flacmd5:shadow", shadow: true },
    ])));
    for (const ref of [id, dir]) {
      const spy = hashSpy();
      const { releases, errors } = await resolve1([ref], {}, { hash: spy.hash });
      expect(errors).toEqual([]);
      expect(releases).toHaveLength(1);
      expect(releases[0]).toMatchObject({
        id, root_path: dir, release_dir: null, status: "proposed", files_from: "income", base_dir: dir, record: null, found_by: "sidecar",
      });
      expect(filesOf(releases[0]!)).toEqual(TRACKS.map((t) => [t, key(t)]));
      expect(spy.calls).toEqual([]); // keys from the sidecar
    }
    // Named twice (id and dir): one release.
    expect((await resolve1([id, dir])).releases).toHaveLength(1);
  });

  test("a root dir with no sidecar: E_NOT_FOUND, as today", async () => {
    const dir = releaseDir(join(income, `Bare ${++seq}`), plain());
    const { releases, errors } = await resolve1([dir]);
    expect(releases).toEqual([]);
    expect(errors).toEqual([{ code: "E_NOT_FOUND", msg: "no sidecar in directory (run resolve first)", path: dir }]);
  });

  test("placing: E_BAD_STATUS", async () => {
    const { dir, id } = incomeRoot("placing");
    const { releases, errors } = await resolve1([id]);
    expect(releases).toEqual([]);
    expect(errors).toEqual([{ code: "E_BAD_STATUS", msg: expect.stringContaining("status placing"), path: dir }]);
  });

  test("placed: the latest record's target_path; keys from the sidecar, nothing hashed", async () => {
    const { dir, id } = incomeRoot("placed");
    const first = releaseDir(join(tierRoot, "[Releases]", `Placed ${++seq}`), plain());
    record("placed", id, first);
    const spy = hashSpy();
    let r = await resolve1([dir], {}, { hash: spy.hash });
    expect(r.errors).toEqual([]);
    expect(r.releases[0]).toMatchObject({ id, root_path: dir, release_dir: first, base_dir: first, status: "placed", files_from: "library" });
    expect(filesOf(r.releases[0]!)).toEqual(TRACKS.map((t) => [t, key(t)]));
    expect(spy.calls).toEqual([]);
    // A later retagged record (the dir's current path) wins.
    const second = releaseDir(join(tierRoot, "Moved", `Placed ${seq}`), plain());
    record("retagged", id, second);
    r = await resolve1([id]);
    expect(r.releases[0]?.release_dir).toBe(second);
  });

  test("placed, but the release dir is gone: E_NOT_FOUND pointing at --release-dir", async () => {
    const { dir, id } = incomeRoot("gc_done");
    const target = join(tierRoot, "[Releases]", `Vanished ${++seq}`);
    record("placed", id, target);
    const { releases, errors } = await resolve1([dir]);
    expect(releases).toEqual([]);
    expect(errors).toEqual([{ code: "E_NOT_FOUND", msg: expect.stringContaining("--release-dir"), path: target }]);
  });

  test("an id falls back to the journal once its sidecar is gone; files hashed", async () => {
    const { dir, id } = incomeRoot("gc_done");
    const target = releaseDir(join(tierRoot, "[Releases]", `Tombstone ${++seq}`), plain());
    record("placed", id, target);
    unlinkSync(join(dir, ".intake.json"));
    const { releases, errors } = await resolve1([id]);
    expect(errors).toEqual([]);
    expect(releases).toHaveLength(1);
    expect(releases[0]).toMatchObject({
      id, root_path: null, release_dir: target, base_dir: target, status: null, sidecar: null, files_from: "library", found_by: "journal_id",
    });
    expect(filesOf(releases[0]!)).toEqual(TRACKS.map((t) => [t, key(t)]));
    // An id with neither: E_NOT_FOUND.
    const unknown = await resolve1(["itk_ffffffff"]);
    expect(unknown.errors).toEqual([{ code: "E_NOT_FOUND", msg: "no sidecar or journal record with id itk_ffffffff", path: null }]);
  });

  test("a placed sidecar with no record in the journal: E_NOT_FOUND", async () => {
    const { dir, id } = incomeRoot("placed");
    const { errors } = await resolve1([dir]);
    expect(errors).toEqual([{ code: "E_NOT_FOUND", msg: `no placed record in the journal for ${id}`, path: dir }]);
  });

  test("a sidecar without audio files (an iso stub): E_NOT_FOUND", async () => {
    const dir = join(income, `Stub ${++seq}`);
    mkdirSync(dir, { recursive: true });
    const id = nextId();
    writeFileSync(join(dir, ".intake.json"), serializeSidecar(sidecar(id, "resolved", [])));
    const { releases, errors } = await resolve1([id]);
    expect(releases).toEqual([]);
    expect(errors).toEqual([{ code: "E_NOT_FOUND", msg: "the release has no audio files", path: dir }]);
  });

  test("a sidecar file missing from the root dir: E_NOT_FOUND naming it", async () => {
    const { dir, id } = incomeRoot("resolved");
    unlinkSync(join(dir, TRACKS[1]!));
    const { errors } = await resolve1([id]);
    expect(errors).toEqual([{ code: "E_NOT_FOUND", msg: `release file missing: ${TRACKS[1]}`, path: join(dir, TRACKS[1]!) }]);
  });
});

// ---- tier roots, journal ------------------------------------------------------------------

describe("unmounted tier, no journal", () => {
  /** The tier root answers as a dir on /Volumes/fakeshare, which is (not) a mount point. */
  function fakeShare(mounted: boolean): MountFs {
    return {
      realDir: (p) => (p === tierRoot ? "/Volumes/fakeshare/music.hq" : null),
      dev: (p) => (p === "/Volumes" ? 1 : p === "/Volumes/fakeshare" ? (mounted ? 2 : 1) : null),
    };
  }

  test("an unmounted tier: E_NO_TARGET for a placed sidecar, a journal id and --release-dir (path and hashes)", async () => {
    const { dir, id } = incomeRoot("placed");
    const target = releaseDir(join(tierRoot, "[Releases]", `Share ${++seq}`), plain());
    record("placed", id, target);
    const deps = { mountFs: fakeShare(false) };
    for (const [refs, opts] of [[[dir], {}], [[], { releaseDir: target }]] as const) {
      const { releases, errors } = await resolve1([...refs], opts, deps);
      expect(releases).toEqual([]);
      expect(errors).toEqual([{ code: "E_NO_TARGET", msg: expect.stringContaining("not a mount point"), path: target }]);
    }
    const moved = releaseDir(join(tierRoot, "Moved", `Share ${seq}`), { "x/a.flac": TRACKS[0]! });
    const byHash = await resolve1([], { releaseDir: moved }, deps);
    expect(byHash.errors.map((e) => e.code)).toEqual(["E_NO_TARGET"]);
    // --offline: the tier root is checked before the offline branch, so not E_NOT_FOUND_OFFLINE.
    const offline = await resolve1([], { releaseDir: moved, offline: true }, deps);
    expect(offline.errors.map((e) => e.code)).toEqual(["E_NO_TARGET"]);
    // Mounted: fine.
    expect((await resolve1([dir], {}, { mountFs: fakeShare(true) })).errors).toEqual([]);
  });

  test("no journal path: E_NO_JOURNAL for the forms that need the journal; income releases still resolve", async () => {
    const noJournal = join(tmp, "rules-nojournal");
    writeRules(noJournal, false);
    const { dir: placedDir } = incomeRoot("placed");
    const { dir: approvedDir, id: approvedId } = incomeRoot("approved");
    process.env.INTAKE_RULES_DIR = noJournal;
    try {
      const msg = "structure.yaml journal.path is not configured";
      let r = await resolve1([placedDir]);
      expect(r.errors).toEqual([{ code: "E_NO_JOURNAL", msg, path: placedDir }]);
      r = await resolve1(["itk_fffffffe"]);
      expect(r.errors).toEqual([{ code: "E_NO_JOURNAL", msg, path: null }]);
      const libDir = join(tierRoot, "Any");
      r = await resolve1([], { releaseDir: libDir });
      expect(r.errors).toEqual([{ code: "E_NO_JOURNAL", msg, path: libDir }]);
      r = await resolve1([approvedId]);
      expect(r.errors).toEqual([]);
      expect(r.releases[0]).toMatchObject({ root_path: approvedDir, files_from: "income" });
    } finally {
      process.env.INTAKE_RULES_DIR = rules;
    }
  });
});
