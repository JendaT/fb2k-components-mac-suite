// `intake tags` (src/commands-tags.ts): the comparison's shape, candidates
// and writable flags, source selection and issues at the command level, the
// read-only guarantee and the developer switch. Logic cases use a small fake
// tag_io and a fake shim release mode (objects); end-to-end cases use the
// real tag_io under a mutagen Python (skipped when there is none) on
// ffmpeg-made files. Synthetic names, temp dirs, no network: Discogs is a
// stub fetch, the shim a fake (an object in process, a script for CLI
// children), never beets.

import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import {
  copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { resolveReleases } from "../src/address.ts";
import { audioHash } from "../src/audioHash.ts";
import {
  compareRelease, cmdTags, FILL_DISCNUMBER_SINGLE_DISC, ID_FIELDS_FILL_ONLY, type TagsDeps, type TagsOpts, type TagsRelease,
} from "../src/commands-tags.ts";
import { RulesError } from "../src/config.ts";
import type { DiscogsFetch } from "../src/discogs.ts";
import { appendJournal } from "../src/journal.ts";
import type { ShimReleaseResult } from "../src/providers.ts";
import { pythonInterpreter } from "../src/python.ts";
import { serializeSidecar } from "../src/sidecar.ts";
import {
  ALBUM_FIELDS, subprocessTagIo, TAG_FIELDS, TAG_IO_SCRIPT, TagIoError, TRACK_FIELDS, WRITABLE_KEY_PREFIXES, type TagField,
  type TagIoClient, type TagReadFile,
} from "../src/tagio.ts";
import type { SourceRelease } from "../src/tagsources.ts";
import type { Identification, MbRelease, Sidecar, Status } from "../src/types.ts";
import { isolatedEnv } from "./helpers.ts";

const CLI = join(import.meta.dir, "..", "src", "cli.ts");
const FAKE_SHIM = join(import.meta.dir, "fakes", "fake-shim-release.ts");
const MBID = "1b2c3d4e-5f60-4a7b-8c9d-0e1f2a3b4c5d";
const MBID_OTHER = "2c3d4e5f-6071-4b8c-9d0e-1f2a3b4c5d6e";
const TOKEN = "synthetic-token-0123456789abcdef";

const OPTS: TagsOpts = {
  json: true, dryRun: false, force: false, filters: {}, offline: false, refresh: false, mb: null, discogs: null, releaseDir: null,
};

let tmp: string;
let rules: string;
let income: string;
let tierRoot: string;
let journalPath: string;
let savedRulesDir: string | undefined;
let seq = 0;

// ---------------------------------------------------------------- interpreter

function findMutagenPython(): string | null {
  const noConfig = join(tmpdir(), "intake-no-config.toml"); // never created
  for (const py of [process.env.INTAKE_PYTHON, pythonInterpreter({ PATH: process.env.PATH }, { configFile: noConfig })]) {
    if (!py) continue;
    try {
      if (Bun.spawnSync([py, "-I", "-c", "import mutagen"], { stdout: "ignore", stderr: "ignore" }).exitCode === 0) return py;
    } catch {
      // not runnable: try the next one
    }
  }
  return null;
}

const PYTHON = findMutagenPython();
const withMutagen = describe.skipIf(PYTHON === null);
const realTagIo = () => subprocessTagIo([PYTHON!, "-I", TAG_IO_SCRIPT]);

// ---------------------------------------------------------------- setup

function writeRules(dir: string, extra: string[] = []): void {
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "income.yaml"), `income:\n  - name: inbox\n    path: ${income}\n    source_type: web\n`);
  writeFileSync(
    join(dir, "structure.yaml"),
    ["tiers:", `  music.hq: { root: ${tierRoot}, gate: lossless-first, growth: primary }`, "journal:", `  path: ${journalPath}`, ...extra, ""].join("\n"),
  );
}

beforeAll(() => {
  savedRulesDir = process.env.INTAKE_RULES_DIR;
  tmp = mkdtempSync(join(tmpdir(), "intake-tags-"));
  income = join(tmp, "income", "inbox");
  tierRoot = join(tmp, "library", "music.hq");
  journalPath = join(tmp, "journal", "intake-journal.ndjson");
  rules = join(tmp, "rules");
  mkdirSync(income, { recursive: true });
  mkdirSync(tierRoot, { recursive: true });
  writeRules(rules);
  process.env.INTAKE_RULES_DIR = rules;
});

afterAll(() => {
  if (savedRulesDir === undefined) delete process.env.INTAKE_RULES_DIR;
  else process.env.INTAKE_RULES_DIR = savedRulesDir;
  rmSync(tmp, { recursive: true, force: true });
});

const freshDir = (label: string) => {
  const d = join(tmp, `${label}-${++seq}`);
  mkdirSync(d, { recursive: true });
  return d;
};
const nextId = () => `itk_${(0xb0000000 + ++seq).toString(16)}`;

function ident(over: Partial<Identification> = {}): Identification {
  return {
    status: "shim", source: null, release_id: null, artist: "Example Artist", album: "Example Album", year: "2004", label: null,
    catno: null, styles: [], genres: [], distance: null, grammar: null, candidates: null, identified_at: "2026-11-26T00:00:00+01:00",
    ...over,
  };
}

function sidecar(id: string, status: Status, files: { path: string; hash: string }[], identification: Identification | null): Sidecar {
  return {
    schema: 1, id, resolver_version: "0.2.0", resolved_at: "2026-11-26T00:00:00+01:00",
    source: { income_folder: "inbox", source_type: "web", archive: null },
    virtual: false,
    files: files.map((f) => ({
      path: f.path, audio_hash: f.hash, codec: "flac", lossless: true, sample_rate: 44100, bit_depth: 16, bitrate: null, duration: null,
      tags: { albumartist: null, artist: null, album: null, title: null, tracknumber: null, disc: null, date: null },
    })),
    discs: null,
    cluster: {
      albumartist: "Example Artist", album: "Example Album", confidence: 1, needs_review: false,
      signals: { purity: 1, seq: 1, artifacts: 1, name_parse: 1, quality_homog: 1 },
    },
    quality: { tier_eligible: "hq", issues: [] },
    identification, proposal: null, status, history: [],
  };
}

/**
 * An income root whose files are empty placeholders (the fake tag_io reads
 * them; nothing hashes them): `files` maps each path to its audio_hash key.
 */
function logicRoot(files: Record<string, string>, opts: { status?: Status; identification?: Identification | null } = {}) {
  const dir = join(income, `Logic ${++seq}`);
  for (const p of Object.keys(files)) {
    mkdirSync(join(dir, p, ".."), { recursive: true });
    writeFileSync(join(dir, p), "");
  }
  const id = nextId();
  const sc = sidecar(id, opts.status ?? "approved", Object.entries(files).map(([path, hash]) => ({ path, hash })), opts.identification ?? null);
  writeFileSync(join(dir, ".intake.json"), serializeSidecar(sc));
  return { dir, id };
}

// ---------------------------------------------------------------- fakes

interface FakeFile {
  fields?: Partial<Record<TagField, string[]>>;
  aliases?: Partial<Record<TagField, string>>;
  id3_version?: 2 | 3 | 4 | null;
  tidal?: boolean;
  refused?: boolean;
  error?: "unsupported_format" | "unreadable";
}

function readOf(path: string, f: FakeFile): TagReadFile {
  if (f.error) return { path, format: null, fields: null, refused: null, id3_version: f.id3_version ?? null, tidal: false, error: f.error, detail: null };
  const fields = Object.fromEntries(TAG_FIELDS.map((k) => {
    const values = f.fields?.[k] ?? [];
    return [k, { alias: values.length > 0 ? (f.aliases?.[k] ?? k) : null, values, other_aliases: {} }];
  })) as TagReadFile["fields"];
  return {
    path, format: "flac", fields, id3_version: f.id3_version ?? null, tidal: f.tidal ?? false, error: null, detail: null,
    refused: f.refused ? { reason: "id3_unsupported", detail: "more than one ID3v2 tag at the head" } : null,
  };
}

/** A tag_io that answers from `files` (by path; an unlisted path reads as untagged). */
function fakeTagIo(files: Record<string, FakeFile>): TagIoClient & { reads: { base: string; paths: string[] }[] } {
  const reads: { base: string; paths: string[] }[] = [];
  return {
    reads,
    async read(base, paths) {
      reads.push({ base, paths });
      return { tag_io: 2, mutagen: "fake", files: paths.map((p) => readOf(p, files[p] ?? {})) };
    },
    async write() {
      throw new Error("tags never writes");
    },
  };
}

function fakeShim(answer: (which: string) => ShimReleaseResult) {
  const calls: string[] = [];
  return {
    calls,
    async release(_dir: string, _files: string[], which: string): Promise<ShimReleaseResult> {
      calls.push(which);
      return answer(which);
    },
  };
}

/** A MusicBrainz release with one track per path (titles and numbers in order). */
function mbRelease(paths: string[], over: Partial<MbRelease> = {}, tracks: Partial<MbRelease["tracks"][number]>[] = []): MbRelease {
  return {
    release_id: MBID, artist: "Example Artist", album: "Example Album", date: "2004-05-06", original_date: null, label: "Example Records",
    catno: "EX-001", country: "XE", media: "CD", albumdisambig: null, track_count: paths.length, artist_id: null,
    tracks: paths.map((file, i) => ({
      file, title: `Track ${i + 1}`, artist: "Example Artist", disc: 1, track: i + 1, length: null, track_id: `r-${i + 1}`,
      release_track_id: `t-${i + 1}`, ...tracks[i],
    })),
    unmatched_files: [], distance: 0.02, alternatives: [], ...over,
  };
}

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

/** Discogs on a stub fetch: `routes` by path ("search" for the search). */
function discogsDeps(routes: Record<string, () => Response>, dir = freshDir("discogs")): Pick<TagsDeps, "discogsToken" | "discogsClient"> & { paths: string[] } {
  const paths: string[] = [];
  const fetch: DiscogsFetch = async (url) => {
    const u = new URL(url);
    const key = u.pathname === "/database/search" ? "search" : u.pathname;
    paths.push(key);
    return (routes[key] ?? (() => json({ message: "not found" }, 404)))();
  };
  return {
    paths,
    discogsToken: { token: TOKEN, source: "env" },
    discogsClient: { baseUrl: "http://127.0.0.1:9", fetch, cacheDir: dir, minIntervalMs: 0, sleep: async () => {} },
  };
}

function discogsRelease(id: number, titles: string[], over: Record<string, unknown> = {}) {
  return {
    id, title: "Example Album", year: 2004, released: "2004", country: "Germany",
    artists: [{ name: "Example Artist (2)", anv: "", join: "" }],
    labels: [{ name: "Example Records", catno: "EX-001" }],
    formats: [{ name: "CD", qty: "1", descriptions: ["Album"] }],
    tracklist: titles.map((title, i) => ({ position: `${i + 1}`, type_: "track", title, duration: "" })),
    ...over,
  };
}

const NO_DISCOGS: Pick<TagsDeps, "discogsToken"> = { discogsToken: { token: null, issue: null } };

async function tags(args: string[], opts: Partial<TagsOpts>, deps: TagsDeps) {
  const r = await cmdTags(args, { ...OPTS, ...opts }, { cacheDir: freshDir("cache"), ...NO_DISCOGS, ...deps });
  return { ...r, rows: (r.data ?? []) as TagsRelease[] };
}

const albumField = (row: TagsRelease, field: TagField) => row.album.find((a) => a.field === field)!;
const trackField = (row: TagsRelease, path: string, field: TagField) => row.tracks.find((t) => t.path === path)!.fields.find((f) => f.field === field)!;

// ---------------------------------------------------------------- output

describe("output", () => {
  const PATHS = ["01 A.flac", "02 B.flac", "03 C.flac"];

  test("every v1 field for the album and each track; the album current grouping; the plan's example row", async () => {
    const { dir, id } = logicRoot(Object.fromEntries(PATHS.map((p) => [p, `flacmd5:${p}`])), {
      identification: ident({ source: "mb", release_id: MBID }),
    });
    const tagged = (title: string, track: string, albumArtist: boolean): FakeFile => ({
      fields: {
        TITLE: [title], ARTIST: ["Example Artist"], ALBUM: ["Example Album"], TRACKNUMBER: [track], DATE: ["2004-05-06"],
        LABEL: ["Example Records"], CATALOGNUMBER: ["EX-001"], ...(albumArtist ? { ALBUMARTIST: ["Example Artist"] } : {}),
      },
      aliases: { ALBUMARTIST: "ALBUM ARTIST" },
    });
    const tagIo = fakeTagIo({ "01 A.flac": tagged("Track 1", "1", true), "02 B.flac": tagged("Track 2", "2", true), "03 C.flac": tagged("Track 3", "3", false) });
    const shim = fakeShim(() => ({ release: mbRelease(PATHS, {}, [{ track_id: "r-1" }]) }));
    const dg = discogsDeps({
      search: () => json({ results: [{ id: 42, title: "Example Artist - Example Album", year: "2004", catno: "EX-001", label: ["Example Records"], country: "Germany", format: ["CD"] }] }),
      "/releases/42": () => json(discogsRelease(42, ["Track 1", "Track 2", "Track 3"])),
    });
    const { rows, errors, exitCode } = await tags([id], {}, { tagIo, shim, ...dg });
    expect(errors).toEqual([]);
    expect(exitCode).toBe(0);
    expect(rows).toHaveLength(1);
    const row = rows[0]!;
    expect(row).toMatchObject({
      id, root_path: dir, release_dir: null, status: "approved", files_from: "income", choices: null, undo: [], issues: [], not_writable: [],
      alignment: { mb: "full", discogs: "full" },
    });
    expect(row.sources).toEqual([
      { key: "current", label: null },
      { key: "mb", release_id: MBID, distance: 0.02, search: false, alternatives: [] },
      { key: "discogs", release_id: "42", alternatives: [] },
    ]);
    expect(row.album.map((a) => a.field)).toEqual([...ALBUM_FIELDS]);
    expect(row.tracks.map((t) => [t.path, t.disc, t.track, t.writable])).toEqual([
      ["01 A.flac", null, 1, true], ["02 B.flac", null, 2, true], ["03 C.flac", null, 3, true],
    ]);
    for (const t of row.tracks) expect(t.fields.map((f) => f.field)).toEqual([...TRACK_FIELDS]);
    // The plan's example: one album field, two current values, a fill both sources agree on.
    expect(albumField(row, "ALBUMARTIST")).toEqual({
      field: "ALBUMARTIST",
      alias: "ALBUM ARTIST",
      current: [{ value: ["Example Artist"], paths: ["01 A.flac", "02 B.flac"] }, { value: [], paths: ["03 C.flac"] }],
      candidates: [
        { source: "mb", value: ["Example Artist"], hint: "better", reasons: ["fills"], agree: ["mb", "discogs"] },
        { source: "discogs", value: ["Example Artist"], hint: "better", reasons: ["fills"], agree: ["discogs", "mb"] },
      ],
    });
    // Equal everywhere: listed, no candidate rows.
    expect(albumField(row, "ALBUM")).toEqual({
      field: "ALBUM", alias: "ALBUM", current: [{ value: ["Example Album"], paths: PATHS }], candidates: [],
    });
    expect(trackField(row, "02 B.flac", "TITLE")).toEqual({ field: "TITLE", alias: "TITLE", current: ["Track 2"], candidates: [] });
    // A single-disc release: no DISCNUMBER=1 fill from either source (FILL_DISCNUMBER_SINGLE_DISC). The ID tag from MB only.
    expect(trackField(row, "01 A.flac", "DISCNUMBER").candidates).toEqual([]);
    expect(trackField(row, "01 A.flac", "MUSICBRAINZ_TRACKID").candidates).toEqual([
      { source: "mb", value: ["r-1"], hint: "better", reasons: ["fills"], agree: ["mb"] },
    ]);
    expect(albumField(row, "DISCOGS_RELEASE_ID").candidates.map((c) => [c.source, c.value])).toEqual([["discogs", ["42"]]]);
    // tag_io was asked for the root's files, relative to the root dir.
    expect(tagIo.reads).toEqual([{ base: dir, paths: PATHS }]);
  });

  test("album current: NFC and NFD forms are one value; a candidate is judged against every value (worse wins)", async () => {
    const { id } = logicRoot({ "a.flac": "flacmd5:1", "b.flac": "flacmd5:2", "c.flac": "flacmd5:3" });
    const tagIo = fakeTagIo({
      "a.flac": { fields: { ALBUM: ["Café Album"] } },
      "b.flac": { fields: { ALBUM: ["Café Album"] } },
      "c.flac": { fields: { ALBUM: ["CAFE ALBUM"] } },
    });
    const shim = fakeShim(() => ({ release: mbRelease(["a.flac", "b.flac", "c.flac"], { album: "Cafe Album" }) }));
    const row = (await tags([id], {}, { tagIo, shim })).rows[0]!;
    const album = albumField(row, "ALBUM");
    expect(album.current).toEqual([{ value: ["Café Album"], paths: ["a.flac", "b.flac"] }, { value: ["CAFE ALBUM"], paths: ["c.flac"] }]);
    // Better for the upper-case file (case), worse for the others (drops diacritics): worse.
    expect(album.candidates).toEqual([
      { source: "mb", value: ["Cafe Album"], hint: "worse", reasons: ["drops_diacritics", "fixes_case"], agree: ["mb"] },
    ]);
  });

  test("ID fields get a candidate only where they are empty", async () => {
    expect(ID_FIELDS_FILL_ONLY).toBe(true);
    const { id } = logicRoot({ "a.flac": "flacmd5:1", "b.flac": "flacmd5:2" });
    const tagIo = fakeTagIo({
      "a.flac": { fields: { MUSICBRAINZ_TRACKID: ["old-recording"], MUSICBRAINZ_ALBUMID: ["old-release"] } },
      "b.flac": { fields: {} },
    });
    const shim = fakeShim(() => ({ release: mbRelease(["a.flac", "b.flac"]) }));
    const row = (await tags([id], {}, { tagIo, shim })).rows[0]!;
    expect(trackField(row, "a.flac", "MUSICBRAINZ_TRACKID").candidates).toEqual([]); // never a change
    expect(trackField(row, "b.flac", "MUSICBRAINZ_TRACKID").candidates.map((c) => [c.value, c.hint, c.reasons])).toEqual([[["r-2"], "better", ["fills"]]]);
    // Album: judged on the empty file only.
    expect(albumField(row, "MUSICBRAINZ_ALBUMID").candidates.map((c) => [c.value, c.hint, c.reasons])).toEqual([[[MBID], "better", ["fills"]]]);
    // Every file has an id: no row.
    const { id: id2 } = logicRoot({ "a.flac": "flacmd5:1" });
    const row2 = (await tags([id2], {}, { tagIo: fakeTagIo({ "a.flac": { fields: { MUSICBRAINZ_ALBUMID: ["old"] } } }), shim })).rows[0]!;
    expect(albumField(row2, "MUSICBRAINZ_ALBUMID").candidates).toEqual([]);
  });

  test("the ID3v2.3 join is neutral only on a v2.3 file (fake reads)", async () => {
    const { id } = logicRoot({ "v3.mp3": "mp3sha1:1", "v4.mp3": "mp3sha1:2" });
    const release = (await resolveReleases([id], { releaseDir: null, offline: false }, []))[0]!;
    const reads = (await fakeTagIo({
      "v3.mp3": { fields: { ARTIST: ["A/B"] }, id3_version: 3 },
      "v4.mp3": { fields: { ARTIST: ["A/B"] }, id3_version: 4 },
    }).read(release.base_dir, ["v3.mp3", "v4.mp3"])).files;
    const row = compareRelease(release, reads, listSource(["v3.mp3", "v4.mp3"]), null, { canonical: [] }, []);
    expect(trackField(row, "v3.mp3", "ARTIST").candidates).toEqual([
      { source: "mb", value: ["A", "B"], hint: "neutral", reasons: ["id3v23_join"], agree: ["mb"] },
    ]);
    expect(trackField(row, "v4.mp3", "ARTIST").candidates).toEqual([
      { source: "mb", value: ["A", "B"], hint: "different", reasons: ["list_length"], agree: ["mb"] },
    ]);
  });

  test("not_writable by key prefix and tag_io's refusal; writable per track", async () => {
    expect(WRITABLE_KEY_PREFIXES).toEqual(["flacmd5:", "mp3sha1:", "pcmsha1:"]);
    const { id } = logicRoot({
      "ok.flac": "flacmd5:1", "ok.wav": "pcmsha1:2", "t.m4a": "fsha1:3", "stacked.mp3": "mp3sha1:4", "odd.dsf": "pcmsha1:5", "bad.flac": "flacmd5:6",
    });
    const tagIo = fakeTagIo({ "stacked.mp3": { refused: true }, "odd.dsf": { error: "unsupported_format" }, "bad.flac": { error: "unreadable" } });
    const row = (await tags([id], {}, { tagIo, shim: null })).rows[0]!;
    expect(row.not_writable).toEqual([
      { path: "t.m4a", reason: "fsha1_key" },
      { path: "stacked.mp3", reason: "id3_unsupported" },
      { path: "odd.dsf", reason: "unsupported_format" },
      { path: "bad.flac", reason: "unreadable" },
    ]);
    expect(row.tracks.map((t) => [t.path, t.writable])).toEqual([
      ["ok.flac", true], ["ok.wav", true], ["t.m4a", false], ["stacked.mp3", false], ["odd.dsf", false], ["bad.flac", false],
    ]);
  });

  test("current is labelled tidal when any file has a Tidal marker", async () => {
    const { id } = logicRoot({ "a.flac": "flacmd5:1", "b.flac": "flacmd5:2" });
    const row = (await tags([id], {}, { tagIo: fakeTagIo({ "b.flac": { tidal: true } }), shim: null })).rows[0]!;
    expect(row.sources[0]).toEqual({ key: "current", label: "tidal" });
  });
});

// ---------------------------------------------------------------- DISCNUMBER on a single-disc release

describe("DISCNUMBER fill on a single-disc release", () => {
  const discs = (row: TagsRelease, path: string) => trackField(row, path, "DISCNUMBER").candidates.map((c) => [c.source, c.value, c.hint, c.reasons]);
  /** A Discogs release over `titles`, its positions as given (`1-1`, `2-1` for two discs). */
  const discogsWith = (positions: string[]) =>
    discogsDeps({ "/releases/9": () => json(discogsRelease(9, positions.map((_, i) => `Track ${i + 1}`), {
      tracklist: positions.map((position, i) => ({ position, type_: "track", title: `Track ${i + 1}`, duration: "" })),
    })) });

  test("single disc (every aligned track disc 1, no disc subdirs): no fill from either source", async () => {
    expect(FILL_DISCNUMBER_SINGLE_DISC).toBe(false);
    const { id } = logicRoot({ "01 A.flac": "flacmd5:d1", "02 B.flac": "flacmd5:d2" });
    const tagIo = fakeTagIo({ "01 A.flac": { fields: { TRACKNUMBER: ["1"] } }, "02 B.flac": { fields: { TRACKNUMBER: ["2"] } } });
    const shim = fakeShim(() => ({ release: mbRelease(["01 A.flac", "02 B.flac"]) }));
    const row = (await tags([id], { discogs: "9" }, { tagIo, shim, ...discogsWith(["1", "2"]) })).rows[0]!;
    expect(row.alignment).toEqual({ mb: "full", discogs: "full" });
    expect(discs(row, "01 A.flac")).toEqual([]);
    expect(discs(row, "02 B.flac")).toEqual([]);
    // A track without a disc in the source counts as disc 1.
    const noDisc = fakeShim(() => ({ release: mbRelease(["01 A.flac", "02 B.flac"], {}, [{ disc: null }, { disc: 1 }]) }));
    expect(discs((await tags([id], {}, { tagIo, shim: noDisc })).rows[0]!, "02 B.flac")).toEqual([]);
  });

  test("multi-disc still fills: a source with disc 2, or files in disc subdirs", async () => {
    const flat = logicRoot({ "01 A.flac": "flacmd5:d3", "02 B.flac": "flacmd5:d4" });
    // Titles as the sources have them, so a two-disc Discogs list aligns by title.
    const tagIo = fakeTagIo({
      "01 A.flac": { fields: { TRACKNUMBER: ["1"], TITLE: ["Track 1"] } }, "02 B.flac": { fields: { TRACKNUMBER: ["2"], TITLE: ["Track 2"] } },
    });
    // MB says disc 2 for the second file; Discogs (positions 1, 2) says one disc: only MB fills.
    const twoDiscs = fakeShim(() => ({ release: mbRelease(["01 A.flac", "02 B.flac"], {}, [{ disc: 1, track: 1 }, { disc: 2, track: 1 }]) }));
    let row = (await tags([flat.id], { discogs: "9" }, { tagIo, shim: twoDiscs, ...discogsWith(["1", "2"]) })).rows[0]!;
    expect(discs(row, "01 A.flac")).toEqual([["mb", ["1"], "better", ["fills"]]]);
    expect(discs(row, "02 B.flac")).toEqual([["mb", ["2"], "better", ["fills"]]]);
    // Discogs with two discs (1-1, 2-1) fills too.
    row = (await tags([flat.id], { discogs: "9" }, { tagIo, shim: null, ...discogsWith(["1-1", "2-1"]) })).rows[0]!;
    expect(row.alignment.discogs).toBe("full");
    expect(discs(row, "01 A.flac")).toEqual([["discogs", ["1"], "better", ["fills"]]]);
    expect(discs(row, "02 B.flac")).toEqual([["discogs", ["2"], "better", ["fills"]]]);
    // Files in disc subdirs: a fill even where every source track says disc 1.
    const subdirs = logicRoot({ "CD1/01 A.flac": "flacmd5:d5", "CD1/02 B.flac": "flacmd5:d6" });
    const sub = fakeTagIo({ "CD1/01 A.flac": { fields: { TRACKNUMBER: ["1"] } }, "CD1/02 B.flac": { fields: { TRACKNUMBER: ["2"] } } });
    const oneDisc = fakeShim(() => ({ release: mbRelease(["CD1/01 A.flac", "CD1/02 B.flac"]) }));
    row = (await tags([subdirs.id], {}, { tagIo: sub, shim: oneDisc })).rows[0]!;
    expect(discs(row, "CD1/01 A.flac")).toEqual([["mb", ["1"], "better", ["fills"]]]);
  });

  test("single disc, a file with DISCNUMBER 2: the 1 is still offered, judged as a change", async () => {
    const { id } = logicRoot({ "01 A.flac": "flacmd5:d7", "02 B.flac": "flacmd5:d8" });
    const tagIo = fakeTagIo({ "01 A.flac": { fields: { DISCNUMBER: ["2"] } }, "02 B.flac": {} });
    const shim = fakeShim(() => ({ release: mbRelease(["01 A.flac", "02 B.flac"]) }));
    const row = (await tags([id], {}, { tagIo, shim })).rows[0]!;
    expect(discs(row, "01 A.flac")).toEqual([["mb", ["1"], "different", ["number_change"]]]);
    expect(discs(row, "02 B.flac")).toEqual([]); // the empty one still gets no fill
  });

  test("the working default flipped (fillDiscnumberSingleDisc: true): the fill is back", async () => {
    const { id } = logicRoot({ "01 A.flac": "flacmd5:d9", "02 B.flac": "flacmd5:d10" });
    const release = (await resolveReleases([id], { releaseDir: null, offline: false }, []))[0]!;
    const reads = (await fakeTagIo({}).read(release.base_dir, ["01 A.flac", "02 B.flac"])).files;
    const mb: SourceRelease = {
      release_id: MBID, distance: 0.01, search: false, alternatives: [], alignment: "full", album: {},
      tracks: new Map([["01 A.flac", { DISCNUMBER: ["1"] }], ["02 B.flac", { DISCNUMBER: ["1"] }]]),
    };
    const off = compareRelease(release, reads, mb, null, { canonical: [] }, []);
    expect(discs(off, "01 A.flac")).toEqual([]);
    const on = compareRelease(release, reads, mb, null, { canonical: [] }, [], { fillDiscnumberSingleDisc: true });
    expect(discs(on, "01 A.flac")).toEqual([["mb", ["1"], "better", ["fills"]]]);
    expect(discs(on, "02 B.flac")).toEqual([["mb", ["1"], "better", ["fills"]]]);
  });
});

/** A MusicBrainz source whose track ARTIST is a two-entry list for each path. */
function listSource(paths: string[]): SourceRelease {
  return {
    release_id: MBID, distance: 0.01, search: false, alternatives: [], alignment: "full", album: {},
    tracks: new Map(paths.map((p) => [p, { ARTIST: ["A", "B"] }])),
  };
}

// ---------------------------------------------------------------- sources at the command level

describe("sources", () => {
  const P = ["01 A.flac", "02 B.flac"];
  const untagged = () => fakeTagIo({});

  test("mbid from the identification, search without one, --mb switches; ids validated", async () => {
    const shim = fakeShim(() => ({ release: mbRelease(P) }));
    const { id: byMbid } = logicRoot({ [P[0]!]: "flacmd5:1", [P[1]!]: "flacmd5:2" }, { identification: ident({ source: "mb", release_id: MBID }) });
    const { id: bySearch } = logicRoot({ [P[0]!]: "flacmd5:3", [P[1]!]: "flacmd5:4" }, { identification: ident({ source: "discogs", release_id: "7" }) });
    expect((await tags([byMbid, bySearch], {}, { tagIo: untagged(), shim })).errors).toEqual([]);
    await tags([byMbid], { mb: MBID_OTHER.toUpperCase() }, { tagIo: untagged(), shim });
    expect(shim.calls).toEqual([MBID, "search", MBID_OTHER]);
    for (const [opts, msg] of [
      [{ mb: "not-a-uuid" }, /--mb takes a MusicBrainz release id/],
      [{ discogs: "0" }, /--discogs takes a Discogs release id/],
      [{ discogs: "12a" }, /--discogs takes a Discogs release id/],
      [{ offline: true, refresh: true }, /exclude each other/],
    ] as const) {
      const r = await tags([byMbid], opts, { tagIo: untagged(), shim });
      expect(r.exitCode).toBe(2);
      expect(r.errors).toEqual([{ code: "E_BAD_ARGS", msg: expect.stringMatching(msg), path: null }]);
    }
    const two = await tags([byMbid, bySearch], { mb: MBID }, { tagIo: untagged(), shim });
    expect(two.errors).toEqual([{ code: "E_BAD_ARGS", msg: "--mb and --discogs take exactly one release", path: null }]);
    const none = await tags([], {}, { tagIo: untagged(), shim });
    expect(none.errors[0]).toMatchObject({ code: "E_BAD_ARGS", msg: expect.stringContaining("usage: intake tags") });
  });

  test("--mb or --discogs with a dir holding two virtual roots: E_BAD_ARGS", async () => {
    const dir = join(income, `Virtual ${++seq}`);
    mkdirSync(dir, { recursive: true });
    for (const n of ["a.flac", "b.flac"]) writeFileSync(join(dir, n), "");
    for (const [n, i] of [["a.flac", nextId()], ["b.flac", nextId()]] as const)
      writeFileSync(join(dir, `.intake.${i}.json`), serializeSidecar(sidecar(i, "approved", [{ path: n, hash: `flacmd5:${n}` }], null)));
    expect((await tags([dir], {}, { tagIo: untagged(), shim: null })).rows).toHaveLength(2);
    const r = await tags([dir], { discogs: "42" }, { tagIo: untagged(), shim: null });
    expect(r.errors).toEqual([{ code: "E_BAD_ARGS", msg: expect.stringContaining("names several"), path: null }]);
  });

  test("Discogs: the identification's id, search with the track-count check, --discogs; alternatives labelled with nulls", async () => {
    const dg = discogsDeps({
      search: () => json({ results: [
        { id: 3, title: "Example Artist - Example Album", year: "2004", catno: "EX-001", format: ["CD", "Album"], country: "Germany" },
        { id: 4, title: "Example Artist - Example Album", year: "2004", catno: "EX-001" },
      ] }),
      "/releases/3": () => json(discogsRelease(3, ["One", "Two", "Three"])), // 3 tracks, 2 files
      "/releases/4": () => json(discogsRelease(4, ["One", "Two"])),
      "/releases/7": () => json(discogsRelease(7, ["One", "Two"])),
      "/releases/8": () => json(discogsRelease(8, ["One", "Two"])),
    });
    const { id: byIdent } = logicRoot({ [P[0]!]: "flacmd5:5", [P[1]!]: "flacmd5:6" }, {
      identification: ident({ source: "discogs", release_id: "7", candidates: [
        { source: "discogs", release_id: "8", artist: null, album: "Example Album (Remastered)", year: null, label: null, catno: null, distance: null, track_mapping: null },
      ] }),
    });
    const { id: bySearch } = logicRoot({ [P[0]!]: "flacmd5:7", [P[1]!]: "flacmd5:8" });
    let row = (await tags([byIdent], {}, { tagIo: untagged(), shim: null, ...dg })).rows[0]!;
    expect(row.sources.find((s) => s.key === "discogs")).toEqual({
      key: "discogs", release_id: "7",
      alternatives: [{ release_id: "8", distance: null, title: "Example Album (Remastered)", date: null, country: null, format: null, catno: null, track_count: null }],
    });
    row = (await tags([bySearch], {}, { tagIo: untagged(), shim: null, ...dg })).rows[0]!;
    expect(row.sources.find((s) => s.key === "discogs")).toEqual({
      key: "discogs", release_id: "4",
      alternatives: [{ release_id: "3", distance: null, title: "Example Album", date: "2004", country: "Germany", format: "CD", catno: "EX-001", track_count: 3 }],
    });
    row = (await tags([byIdent], { discogs: "8" }, { tagIo: untagged(), shim: null, ...dg })).rows[0]!;
    expect(row.sources.find((s) => s.key === "discogs")).toMatchObject({ release_id: "8", alternatives: [{ release_id: "7" }] });
    expect(dg.paths).toEqual(["/releases/7", "search", "/releases/3", "/releases/4", "/releases/8"]);
  });

  test("every issue, per release", async () => {
    const files = { [P[0]!]: "flacmd5:9", [P[1]!]: "flacmd5:10" };
    const { id } = logicRoot(files, { identification: ident({ source: "mb", release_id: MBID }) });
    const issuesWith = async (opts: Partial<TagsOpts>, deps: TagsDeps) => (await tags([id], opts, { tagIo: untagged(), ...deps })).rows[0]!.issues;
    expect(await issuesWith({}, { shim: null })).toEqual(["beets_unavailable", "discogs_token_missing"]);
    expect(await issuesWith({}, { shim: fakeShim(() => ({ error: "shim_unavailable" })), discogsToken: { token: null, issue: "discogs_token_file_mode" } }))
      .toEqual(["beets_unavailable", "discogs_token_file_mode"]);
    expect(await issuesWith({}, { shim: fakeShim(() => ({ error: "mb_release_not_found" })), ...discogsDeps({ search: () => json({}, 502) }) }))
      .toEqual(["mb_release_not_found", "discogs_unreachable"]);
    expect(await issuesWith({}, { shim: fakeShim(() => ({ error: "shim_timeout" })), ...discogsDeps({ search: () => json({ results: [] }) }) }))
      .toEqual(["shim_timeout", "discogs_release_not_found"]);
    // --offline with empty caches: no shim run, no request.
    const shim = fakeShim(() => ({ release: mbRelease(P) }));
    const dg = discogsDeps({});
    expect(await issuesWith({ offline: true }, { shim, ...dg })).toEqual(["mb_offline_miss", "discogs_offline_miss"]);
    expect(shim.calls).toEqual([]);
    expect(dg.paths).toEqual([]);
  });

  test("the MusicBrainz cache: --offline reads it, --refresh skips the read", async () => {
    const { id } = logicRoot({ [P[0]!]: "flacmd5:11", [P[1]!]: "flacmd5:12" });
    const cacheDir = freshDir("mbcache");
    const tagIo = fakeTagIo({ [P[0]!]: { fields: { ALBUM: ["Old"] } }, [P[1]!]: { fields: { ALBUM: ["Old"] } } });
    const run = async (opts: Partial<TagsOpts>, album: string) => {
      const shim = fakeShim(() => ({ release: mbRelease(P, { album }) }));
      const row = (await tags([id], opts, { tagIo, shim, cacheDir })).rows[0]!;
      return { calls: shim.calls.length, value: albumField(row, "ALBUM").candidates[0]?.value, issues: row.issues };
    };
    expect(await run({}, "First Lookup")).toMatchObject({ calls: 1, value: ["First Lookup"] });
    expect(readdirSync(join(cacheDir, "mb", "release"))).toHaveLength(1);
    expect(await run({ offline: true }, "Not Asked")).toMatchObject({ calls: 0, value: ["First Lookup"], issues: ["discogs_token_missing"] });
    expect(await run({ refresh: true }, "Second Lookup")).toMatchObject({ calls: 1, value: ["Second Lookup"] });
    expect(await run({ offline: true }, "Not Asked")).toMatchObject({ calls: 0, value: ["Second Lookup"] });
  });

  test("canonical candidates only for the artist fields", async () => {
    const spellingRules = freshDir("rules-spelling");
    writeRules(spellingRules);
    writeFileSync(join(spellingRules, "artist-spelling.yaml"), 'canonical: ["Åpìs", "Example Artist"]\n');
    const { id } = logicRoot({ "a.flac": "flacmd5:13", "b.flac": "flacmd5:14" });
    const tagIo = fakeTagIo({
      "a.flac": { fields: { ALBUMARTIST: ["Apis"], ARTIST: ["apis"], ALBUM: ["Apis"], TITLE: ["Apis"] } },
      "b.flac": { fields: { ALBUMARTIST: ["APIS"], ARTIST: ["Åpìs"], ALBUM: ["Apis"], TITLE: ["Apis"] } },
    });
    process.env.INTAKE_RULES_DIR = spellingRules;
    try {
      const row = (await tags([id], {}, { tagIo, shim: null })).rows[0]!;
      expect(row.sources.at(-1)).toEqual({ key: "canonical" });
      expect(albumField(row, "ALBUMARTIST").candidates).toEqual([
        { source: "canonical", value: ["Åpìs"], hint: "better", reasons: ["restores_diacritics", "fixes_case"], agree: ["canonical"] },
      ]);
      expect(trackField(row, "a.flac", "ARTIST").candidates.map((c) => [c.source, c.value, c.hint])).toEqual([["canonical", ["Åpìs"], "better"]]);
      expect(trackField(row, "b.flac", "ARTIST").candidates).toEqual([]); // already the canonical spelling
      for (const c of [...row.album, ...row.tracks.flatMap((t) => t.fields)].filter((f) => !["ARTIST", "ALBUMARTIST"].includes(f.field)))
        expect(c.candidates).toEqual([]);
      // An empty current value: the canonical form of a source's candidate.
      const shim = fakeShim(() => ({ release: mbRelease(["a.flac", "b.flac"], { artist: "APIS" }, [{ artist: "apis" }, { artist: "apis" }]) }));
      const { id: emptyId } = logicRoot({ "a.flac": "flacmd5:15", "b.flac": "flacmd5:16" });
      const empty = (await tags([emptyId], {}, { tagIo: fakeTagIo({}), shim })).rows[0]!;
      expect(albumField(empty, "ALBUMARTIST").candidates.map((c) => [c.source, c.value])).toEqual([["mb", ["APIS"]], ["canonical", ["Åpìs"]]]);
      // Album artists that are different artists: no album candidate.
      const { id: mixedId } = logicRoot({ "a.flac": "flacmd5:17", "b.flac": "flacmd5:18" });
      const mixed = (await tags([mixedId], {}, {
        tagIo: fakeTagIo({ "a.flac": { fields: { ALBUMARTIST: ["apis"] } }, "b.flac": { fields: { ALBUMARTIST: ["Somebody Else"] } } }), shim: null,
      })).rows[0]!;
      expect(albumField(mixed, "ALBUMARTIST").candidates).toEqual([]);
    } finally {
      process.env.INTAKE_RULES_DIR = rules;
    }
  });

  test("a malformed spelling list: RulesError (E_BAD_RULES)", async () => {
    const bad = freshDir("rules-bad");
    writeRules(bad);
    writeFileSync(join(bad, "artist-spelling.yaml"), 'canonical: ["Apis", "APIS"]\n');
    const { id } = logicRoot({ "a.flac": "flacmd5:19" });
    process.env.INTAKE_RULES_DIR = bad;
    try {
      await expect(tags([id], {}, { tagIo: untagged(), shim: null })).rejects.toBeInstanceOf(RulesError);
    } finally {
      process.env.INTAKE_RULES_DIR = rules;
    }
  });

  test("tag_io failing for one release: E_TAG_WRITER for it, the others listed (exit 1)", async () => {
    const { id: good } = logicRoot({ "a.flac": "flacmd5:20" });
    const { dir: badDir, id: bad } = logicRoot({ "b.flac": "flacmd5:21" });
    const ok = fakeTagIo({});
    const tagIo: TagIoClient = {
      async read(base, paths) {
        if (base === badDir) throw new TagIoError("mutagen_unavailable", "mutagen_unavailable");
        return ok.read(base, paths);
      },
      write: ok.write,
    };
    const r = await tags([good, bad], {}, { tagIo, shim: null });
    expect(r.exitCode).toBe(1);
    expect(r.rows.map((x) => x.id)).toEqual([good]);
    expect(r.errors).toEqual([{ code: "E_TAG_WRITER", msg: expect.stringContaining("mutagen_unavailable"), path: badDir }]);
  });
});

// ---------------------------------------------------------------- a weak MusicBrainz search hit

describe("MusicBrainz search distance", () => {
  const P5 = ["01 One.flac", "02 Two.flac", "03 Three.flac", "04 Four.flac", "05 Five.flac"];
  /** The real case, synthetic: our album (tags complete but the ids), not in MusicBrainz; a search identification. */
  const ours = () => logicRoot(Object.fromEntries(P5.map((p, i) => [p, `flacmd5:weak-${seq}-${i}`])), {
    identification: ident({ source: "discogs", release_id: null }),
  });
  const ourTags = () => fakeTagIo(Object.fromEntries(P5.map((p, i) => [p, {
    fields: {
      TITLE: [`Our Song ${i + 1}`], ARTIST: ["Example Artist"], ALBUMARTIST: ["Example Artist"], ALBUM: ["Example Album"], DATE: ["2004"],
      TRACKNUMBER: [String(i + 1)],
    },
  } satisfies FakeFile])));
  /** Another artist's album with the same title, as the search's best candidate at `distance`. */
  const theirs = (distance: number) => mbRelease(P5, { release_id: MBID_OTHER, artist: "Other Artist", date: "1999-01-01", label: null, catno: null, distance, alternatives: [
    { release_id: MBID, distance: 0.71, title: "Example Album", date: "2011", country: "XW", format: "Digital Media", catno: null, track_count: 12 },
  ] }, P5.map((_, i) => ({ title: `Their Song ${i + 1}`, artist: "Other Artist" })));
  const mbRows = (row: TagsRelease) => [
    ...row.album.flatMap((a) => a.candidates.filter((c) => c.source === "mb").map((c) => ["album", a.field, c.value])),
    ...row.tracks.flatMap((t) => t.fields.flatMap((f) => f.candidates.filter((c) => c.source === "mb").map((c) => [t.path, f.field, c.value]))),
  ];
  const fieldsOf = (rows: unknown[][]) => [...new Set(rows.map((r) => r[1]))].sort();

  test("the real case at 0.55: no MusicBrainz row anywhere, mb_weak_match, the hit listed as an alternative with its distance", async () => {
    const { id } = ours();
    const shim = fakeShim(() => ({ release: theirs(0.55) }));
    const r = await tags([id], {}, { tagIo: ourTags(), shim });
    expect(r.errors).toEqual([]);
    const row = r.rows[0]!;
    expect(shim.calls).toEqual(["search"]);
    expect(row.issues).toEqual(["mb_weak_match", "discogs_token_missing"]);
    expect(row.alignment.mb).toBe("none");
    expect(row.sources.find((s) => s.key === "mb")).toEqual({
      key: "mb", release_id: null, distance: null, search: true, alternatives: [
        { release_id: MBID_OTHER, distance: 0.55, title: "Example Album", date: "1999-01-01", country: "XE", format: "CD", catno: null, track_count: 5 },
        { release_id: MBID, distance: 0.71, title: "Example Album", date: "2011", country: "XW", format: "Digital Media", catno: null, track_count: 12 },
      ],
    });
    expect(mbRows(row)).toEqual([]);
    expect(albumField(row, "MUSICBRAINZ_ALBUMID").candidates).toEqual([]);
    expect(albumField(row, "ALBUMARTIST").candidates).toEqual([]);
  });

  test("0.20 and 0.10: the release shown with every row and hint, the ids included, marked search: true", async () => {
    const { id } = ours();
    for (const distance of [0.2, 0.1]) {
      const row = (await tags([id], {}, { tagIo: ourTags(), shim: fakeShim(() => ({ release: theirs(distance) })) })).rows[0]!;
      expect(row.issues).toEqual(["discogs_token_missing"]);
      expect(row.sources.find((s) => s.key === "mb")).toMatchObject({ release_id: MBID_OTHER, distance, search: true });
      expect(fieldsOf(mbRows(row))).toEqual(["ALBUMARTIST", "ARTIST", "DATE", "MUSICBRAINZ_ALBUMID", "MUSICBRAINZ_TRACKID", "TITLE"]);
      expect(albumField(row, "MUSICBRAINZ_ALBUMID").candidates).toEqual([
        { source: "mb", value: [MBID_OTHER], hint: "better", reasons: ["fills"], agree: ["mb"] },
      ]);
    }
  });

  test("--mb with a far release, or the identification's own: rows as before, the ids included", async () => {
    const { id } = ours();
    const shim = fakeShim(() => ({ release: theirs(0.55) }));
    const switched = (await tags([id], { mb: MBID_OTHER }, { tagIo: ourTags(), shim })).rows[0]!;
    expect(switched.issues).toEqual(["discogs_token_missing"]);
    expect(switched.sources.find((s) => s.key === "mb")).toMatchObject({ release_id: MBID_OTHER, distance: 0.55, search: false });
    expect(fieldsOf(mbRows(switched))).toEqual(["ALBUMARTIST", "ARTIST", "DATE", "MUSICBRAINZ_ALBUMID", "MUSICBRAINZ_TRACKID", "TITLE"]);
    const { id: identified } = logicRoot(Object.fromEntries(P5.map((p, i) => [p, `flacmd5:weak-id-${i}`])), {
      identification: ident({ source: "mb", release_id: MBID_OTHER }),
    });
    const own = (await tags([identified], {}, { tagIo: ourTags(), shim })).rows[0]!;
    expect(fieldsOf(mbRows(own))).toContain("MUSICBRAINZ_ALBUMID");
    expect(shim.calls).toEqual([MBID_OTHER, MBID_OTHER]);
  });

  test("a cached weak result is weak too (--offline, and a normal run reading the cache)", async () => {
    const { id } = ours();
    const cacheDir = freshDir("mbcache");
    await tags([id], {}, { tagIo: ourTags(), shim: fakeShim(() => ({ release: theirs(0.55) })), cacheDir });
    const never = fakeShim(() => ({ error: "never called" }));
    for (const opts of [{ offline: true }, {}]) {
      const row = (await tags([id], opts, { tagIo: ourTags(), shim: never, cacheDir })).rows[0]!;
      expect(row.issues[0]).toBe("mb_weak_match");
      expect(row.sources.find((s) => s.key === "mb")).toMatchObject({ release_id: null, alternatives: [{ release_id: MBID_OTHER, distance: 0.55 }, { release_id: MBID }] });
      expect(mbRows(row)).toEqual([]);
    }
    expect(never.calls).toEqual([]);
  });
});

// ---------------------------------------------------------------- a Discogs search hit by another artist

describe("Discogs search: the hit must match the album's artist and title", () => {
  const P2 = ["01 A.flac", "02 B.flac"];
  const ourTags = () => fakeTagIo(Object.fromEntries(P2.map((p, i) => [p, {
    fields: { TITLE: [["One", "Two"][i]!], TRACKNUMBER: [String(i + 1)], ARTIST: ["Example Artist"], ALBUMARTIST: ["Example Artist"], ALBUM: ["Example Album"] },
  } satisfies FakeFile])));
  /** A Discogs whose search gives one hit, `title` ("Artist - Album"), release 51 by `artist`. */
  const oneHit = (title: string, artist: string) => discogsDeps({
    search: () => json({ results: [{ id: 51, title, year: "2004", catno: "EX-001", label: ["Example Records"], country: "Germany", format: ["CD"] }] }),
    "/releases/51": () => json(discogsRelease(51, ["One", "Two"], { artists: [{ name: artist, anv: "", join: "" }] })),
  });
  const discogsRows = (row: TagsRelease) => [
    ...row.album.flatMap((a) => a.candidates.filter((c) => c.source === "discogs").map(() => a.field)),
    ...row.tracks.flatMap((t) => t.fields.flatMap((f) => f.candidates.filter((c) => c.source === "discogs").map(() => f.field))),
  ];

  test("a same-titled hit by another artist: weak, no rows (no DISCOGS_RELEASE_ID fill), listed as an alternative", async () => {
    const { id } = logicRoot({ [P2[0]!]: `flacmd5:dw-${seq}-1`, [P2[1]!]: `flacmd5:dw-${seq}-2` });
    const dg = oneHit("Other Artist - Example Album", "Other Artist");
    const row = (await tags([id], {}, { tagIo: ourTags(), shim: null, ...dg })).rows[0]!;
    expect(row.issues).toEqual(["beets_unavailable", "discogs_weak_match"]);
    expect(row.alignment.discogs).toBe("none");
    expect(row.sources.find((s) => s.key === "discogs")).toEqual({
      key: "discogs", release_id: null,
      alternatives: [{ release_id: "51", distance: null, title: "Example Album", date: "2004", country: "Germany", format: "CD", catno: "EX-001", track_count: null }],
    });
    expect(discogsRows(row)).toEqual([]);
    expect(albumField(row, "DISCOGS_RELEASE_ID").candidates).toEqual([]);
    expect(dg.paths).toEqual(["search"]);
  });

  test("matching artist and title: the release as before; --discogs with another artist: used", async () => {
    const { id } = logicRoot({ [P2[0]!]: `flacmd5:dm-${seq}-1`, [P2[1]!]: `flacmd5:dm-${seq}-2` });
    const match = (await tags([id], {}, { tagIo: ourTags(), shim: null, ...oneHit("Example Artist (2) - Example Album", "Example Artist (2)") })).rows[0]!;
    expect(match.issues).toEqual(["beets_unavailable"]);
    expect(match.sources.find((s) => s.key === "discogs")).toMatchObject({ release_id: "51" });
    expect(albumField(match, "DISCOGS_RELEASE_ID").candidates.map((c) => [c.source, c.value, c.hint])).toEqual([["discogs", ["51"], "better"]]);

    const dg = oneHit("Other Artist - Example Album", "Other Artist");
    const chosen = (await tags([id], { discogs: "51" }, { tagIo: ourTags(), shim: null, ...dg })).rows[0]!;
    expect(chosen.issues).toEqual(["beets_unavailable"]);
    expect(chosen.sources.find((s) => s.key === "discogs")).toMatchObject({ release_id: "51" });
    expect(albumField(chosen, "DISCOGS_RELEASE_ID").candidates.map((c) => [c.source, c.value])).toEqual([["discogs", ["51"]]]);
    expect(albumField(chosen, "ALBUMARTIST").candidates.map((c) => [c.source, c.value, c.hint])).toEqual([["discogs", ["Other Artist"], "different"]]);
    expect(dg.paths).toEqual(["/releases/51"]);
  });
});

// ---------------------------------------------------------------- end to end (real tag_io)

async function ff(out: string, codec: string[], meta: Record<string, string>, extra: string[] = []): Promise<void> {
  const args = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "sine=frequency=440:duration=0.3:sample_rate=44100"];
  for (const [k, v] of Object.entries(meta)) args.push("-metadata", `${k}=${v}`);
  const p = Bun.spawn([...args, ...codec, ...extra, out], { stdout: "ignore", stderr: "pipe" });
  if ((await p.exited) !== 0) throw new Error(`ffmpeg: ${await new Response(p.stderr).text()}`);
}

const E2E = ["01 First.flac", "02 Second.mp3", "03 Third.mp3", "04 Fourth.m4a", "05 Fifth.mp3"];

/** An income root of real files (FLAC with a Tidal marker, ID3v2.3 and v2.4 MP3s, an M4A, a stacked-ID3 MP3) and its sidecar. */
async function e2eRoot(status: Status = "approved"): Promise<{ dir: string; id: string }> {
  const dir = join(income, `E2E Example Artist - Example Album ${++seq}`);
  mkdirSync(dir, { recursive: true });
  const meta = (title: string, track: string, artist = "Example Artist") => ({ title, track, artist, album: "Example Album" });
  await ff(join(dir, E2E[0]!), ["-c:a", "flac"], meta("First", "1"));
  Bun.spawnSync(["metaflac", "--set-tag=ALBUM ARTIST=Example Artist", "--set-tag=TIDAL_TRACK_ID=100000001", join(dir, E2E[0]!)]);
  await ff(join(dir, E2E[1]!), ["-c:a", "libmp3lame", "-b:a", "128k", "-id3v2_version", "3"], meta("Second", "2", "A/B"));
  await ff(join(dir, E2E[2]!), ["-c:a", "libmp3lame", "-b:a", "128k", "-id3v2_version", "4"], meta("Third", "3", "A/B"));
  await ff(join(dir, E2E[3]!), ["-c:a", "aac", "-b:a", "96k"], meta("Fourth", "4"));
  const single = join(dir, "single.tmp");
  await ff(single, ["-c:a", "libmp3lame", "-b:a", "128k", "-id3v2_version", "3", "-f", "mp3"], meta("Fifth", "5"));
  const one = new Uint8Array(readFileSync(single));
  const size = (one[6]! << 21) | (one[7]! << 14) | (one[8]! << 7) | one[9]!;
  writeFileSync(join(dir, E2E[4]!), new Uint8Array([...one.subarray(0, 10 + size), ...one])); // as execute stacked them before 53609e8b
  rmSync(single);
  const files = [];
  for (const p of E2E) files.push({ path: p, hash: (await audioHash(join(dir, p))).hash });
  const id = nextId();
  writeFileSync(join(dir, ".intake.json"), serializeSidecar(sidecar(id, status, files, ident({ source: "mb", release_id: MBID }))));
  return { dir, id };
}

withMutagen("end to end, real tag_io", () => {
  let root: { dir: string; id: string };

  beforeAll(async () => {
    root = await e2eRoot();
  }, 60_000);

  test("not_writable for the fsha1: file and the stacked-ID3 MP3; current labelled tidal; ID3 versions read", async () => {
    const shim = fakeShim(() => ({ release: mbRelease(E2E) }));
    const { rows, errors } = await tags([root.id], {}, { tagIo: realTagIo(), shim });
    expect(errors).toEqual([]);
    const row = rows[0]!;
    expect(row.not_writable).toEqual([{ path: "04 Fourth.m4a", reason: "fsha1_key" }, { path: "05 Fifth.mp3", reason: "id3_unsupported" }]);
    expect(row.tracks.map((t) => t.writable)).toEqual([true, true, true, false, false]);
    expect(row.sources[0]).toEqual({ key: "current", label: "tidal" });
    expect(albumField(row, "ALBUMARTIST").current).toEqual([
      { value: ["Example Artist"], paths: ["01 First.flac"] },
      { value: [], paths: ["02 Second.mp3", "03 Third.mp3", "04 Fourth.m4a", "05 Fifth.mp3"] },
    ]);
    expect(trackField(row, "05 Fifth.mp3", "TITLE").current).toEqual(["Fifth"]); // read, though never written
    expect(trackField(row, "02 Second.mp3", "TITLE")).toMatchObject({ alias: "TIT2", candidates: [{ source: "mb", value: ["Track 2"], hint: "different" }] });
  });

  test("the ID3v2.3 join is neutral only on the v2.3 file (versions from the real helper)", async () => {
    const release = (await resolveReleases([root.id], { releaseDir: null, offline: false }, []))[0]!;
    const reads = (await realTagIo().read(release.base_dir, E2E)).files;
    expect(reads.map((r) => r.id3_version)).toEqual([null, 3, 4, null, 3]);
    const row = compareRelease(release, reads, listSource(["02 Second.mp3", "03 Third.mp3"]), null, { canonical: [] }, []);
    expect(trackField(row, "02 Second.mp3", "ARTIST")).toMatchObject({ current: ["A/B"], candidates: [{ hint: "neutral", reasons: ["id3v23_join"] }] });
    expect(trackField(row, "03 Third.mp3", "ARTIST")).toMatchObject({ current: ["A/B"], candidates: [{ hint: "different", reasons: ["list_length"] }] });
  });
});

// ---------------------------------------------------------------- read-only, through the CLI

/** Every file under each path (a file or a dir), with its content hash, mode and mtime. */
function snapshot(paths: string[]): string[] {
  const out: string[] = [];
  const visit = (p: string) => {
    const st = statSync(p);
    if (st.isDirectory()) {
      out.push(`${p}/ ${st.mode}`);
      for (const n of readdirSync(p).sort()) visit(join(p, n));
    } else {
      out.push(`${p} ${st.mode} ${st.mtimeMs} ${new Bun.CryptoHasher("sha1").update(readFileSync(p)).digest("hex")}`);
    }
  };
  for (const p of paths) visit(p);
  return out;
}

function cliEnv(extra: Record<string, string>): Record<string, string> {
  return {
    PATH: process.env.PATH ?? "", HOME: process.env.HOME ?? "", INTAKE_RULES_DIR: rules, ...isolatedEnv(), ...extra,
  };
}

function runCli(args: string[], env: Record<string, string>) {
  const proc = Bun.spawnSync([process.execPath, "run", CLI, ...args], { env, stdout: "pipe", stderr: "pipe" });
  return { code: proc.exitCode, stdout: proc.stdout.toString(), stderr: proc.stderr.toString() };
}

withMutagen("read-only (CLI)", () => {
  test("tags changes nothing in the root dir, the release dir, the sidecars or the journal; takes no lock", async () => {
    const income1 = await e2eRoot("approved");
    const placed = await e2eRoot("placed");
    const library = join(tierRoot, "[Releases]", `Placed Example ${++seq}`);
    mkdirSync(library, { recursive: true });
    for (const p of E2E) copyFileSync(join(placed.dir, p), join(library, p));
    const audio = [];
    for (const p of E2E) audio.push((await audioHash(join(library, p))).hash);
    appendJournal(journalPath, {
      seq: 1000 + seq, ts: "2026-11-26T00:00:00+01:00", event: "placed", sidecar_id: placed.id, audio_hashes: audio, target_path: library,
      cli_version: "0.3.0",
    });
    const cache = freshDir("cli-cache");
    const shimDoc = join(tmp, `shim-${seq}.json`);
    writeFileSync(shimDoc, JSON.stringify({ release: mbRelease(E2E) }));
    const shimLog = join(tmp, `shim-${seq}.log`);
    const env = cliEnv({
      INTAKE_DEV_COMMANDS: "tags", INTAKE_PYTHON: PYTHON!, INTAKE_CACHE_DIR: cache, INTAKE_BEETS_SHIM: `${process.execPath} ${FAKE_SHIM}`,
      FAKE_SHIM_RELEASE: shimDoc, FAKE_SHIM_LOG: shimLog,
    });
    const watched = [income1.dir, placed.dir, library, journalPath];
    const before = snapshot(watched);

    const byRef = runCli(["tags", income1.id, placed.dir, "--json"], env);
    expect(byRef.stderr).toBe("");
    const doc = JSON.parse(byRef.stdout);
    expect(doc.errors).toEqual([]);
    expect(byRef.code).toBe(0);
    expect(doc.data.map((r: TagsRelease) => [r.id, r.files_from, r.root_path, r.release_dir])).toEqual([
      [income1.id, "income", income1.dir, null],
      [placed.id, "library", placed.dir, library],
    ]);
    const byDir = runCli(["tags", "--release-dir", library, "--json"], env);
    expect(JSON.parse(byDir.stdout)).toMatchObject({ ok: true, data: [{ id: placed.id, root_path: null, release_dir: library, status: null }] });
    const offline = runCli(["tags", income1.id, "--offline", "--json"], env);
    expect(JSON.parse(offline.stdout).data[0].sources.map((s: { key: string }) => s.key)).toEqual(["current", "mb"]);

    expect(snapshot(watched)).toEqual(before);
    // No album lock (nor any other: no Discogs token, so no limiter lock either).
    expect(existsSync(join(cache, "locks"))).toBe(false);
    expect(readdirSync(cache)).toEqual(["mb"]);
    // The shim ran with the root's files, relative, and the identification's MBID.
    const calls = readFileSync(shimLog, "utf8").trim().split("\n").map((l) => JSON.parse(l) as string[]);
    expect(calls[0]).toEqual(["--release", MBID, income1.dir, ...E2E, "--json"]);
  }, 60_000);
});
