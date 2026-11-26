// The tag I/O helper shim/tag_io.py and its client src/tagio.ts. Synthetic
// files made with ffmpeg (and metaflac) in a temp dir, a DSF built by hand,
// synthetic names and values only. The mutagen tests run under INTAKE_PYTHON
// or the interpreter of `beet` (src/python.ts, the real config.toml never
// read) with `-I`, and are skipped when neither imports mutagen. The ID3
// refusal parity test needs only a python3; it imports tag_io with `-B`, so
// no bytecode is written next to it.

import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { basename, dirname, join } from "node:path";
import { audioHash } from "../src/audioHash.ts";
import { id3HeadRefusal } from "../src/provenance.ts";
import { pythonInterpreter } from "../src/python.ts";
import { shimCommand } from "../src/providers.ts";
import {
  subprocessTagIo,
  TAG_FIELDS,
  TAG_IO_PROTOCOL,
  TAG_IO_SCRIPT,
  tagIoCommand,
  TagIoError,
  type TagField,
  type TagReadFile,
  type TagValues,
  type TagWriteFile,
} from "../src/tagio.ts";

let tmp: string;
let base: string; // the generated base files
let seq = 0;

// ---------------------------------------------------------------- interpreter

function findMutagenPython(): string | null {
  const noConfig = join(tmpdir(), "intake-no-config.toml"); // never created
  const candidates = [process.env.INTAKE_PYTHON, pythonInterpreter({ PATH: process.env.PATH }, { configFile: noConfig })];
  for (const py of candidates) {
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
const PYTHON3 = PYTHON ?? Bun.which("python3");
const withMutagen = describe.skipIf(PYTHON === null);
const tagIo = () => subprocessTagIo([PYTHON!, "-I", TAG_IO_SCRIPT]);

// ---------------------------------------------------------------- fixtures

const META = { title: "Example Title", artist: "Example Artist", album: "Example Album", track: "3/12", disc: "1/2" };

async function run(argv: string[]): Promise<void> {
  const proc = Bun.spawn(argv, { stdout: "ignore", stderr: "pipe" });
  if ((await proc.exited) !== 0) throw new Error(`${argv[0]} failed: ${await new Response(proc.stderr).text()}`);
}

async function ffmpeg(out: string, codec: string[], meta: Record<string, string> = META, rate = 44100): Promise<void> {
  const args = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi", "-i", `sine=frequency=440:duration=0.3:sample_rate=${rate}`];
  for (const [k, v] of Object.entries(meta)) args.push("-metadata", `${k}=${v}`);
  await run([...args, ...codec, out]);
}

const u32le = (n: number) => [n & 0xff, (n >>> 8) & 0xff, (n >>> 16) & 0xff, (n >>> 24) & 0xff];
const u64le = (n: number) => [...u32le(n), 0, 0, 0, 0];
const ascii = (s: string) => [...s].map((c) => c.charCodeAt(0));

/** A minimal valid DSF: DSD and fmt chunks, one 4096-byte block per channel of synthetic DSD data. */
function makeDsf(): Uint8Array {
  const data = new Uint8Array(2 * 4096).map((_, i) => (i * 37 + 11) & 0xff);
  const total = 28 + 52 + 12 + data.length;
  return new Uint8Array([
    ...ascii("DSD "), ...u64le(28), ...u64le(total), ...u64le(0),
    ...ascii("fmt "), ...u64le(52), ...u32le(1), ...u32le(0), ...u32le(2), ...u32le(2),
    ...u32le(2822400), ...u32le(1), ...u64le(4096 * 8), ...u32le(4096), ...u32le(0),
    ...ascii("data"), ...u64le(12 + data.length), ...data,
  ]);
}

/** An APEv2 tag with header and footer, as foobar2000 writes one. */
function apeTag(items: Record<string, string>): Uint8Array {
  const body: number[] = [];
  for (const [k, v] of Object.entries(items)) {
    const value = [...new TextEncoder().encode(v)];
    body.push(...u32le(value.length), ...u32le(0), ...ascii(k), 0, ...value);
  }
  const n = Object.keys(items).length;
  const head = (flags: number) => [...ascii("APETAGEX"), ...u32le(2000), ...u32le(body.length + 32), ...u32le(n), ...u32le(flags), 0, 0, 0, 0, 0, 0, 0, 0];
  return new Uint8Array([...head(0xa0000000), ...body, ...head(0x80000000)]);
}

/** A 128-byte ID3v1 tag with a synthetic title. */
function id3v1(): Uint8Array {
  const b = new Uint8Array(128);
  b.set(ascii("TAG"), 0);
  b.set(ascii("V1 Title"), 3);
  b[127] = 255;
  return b;
}

const bytes = (p: string) => new Uint8Array(readFileSync(p));

beforeAll(async () => {
  tmp = mkdtempSync(join(tmpdir(), "intake-tagio-"));
  base = join(tmp, "base");
  mkdirSync(base);
  if (PYTHON === null) return;
  await ffmpeg(join(base, "track.flac"), ["-c:a", "flac"]);
  await ffmpeg(join(base, "v3.mp3"), ["-c:a", "libmp3lame", "-b:a", "128k", "-id3v2_version", "3"]);
  await ffmpeg(join(base, "v4.mp3"), ["-c:a", "libmp3lame", "-b:a", "128k", "-id3v2_version", "4"]);
  await ffmpeg(join(base, "none.mp3"), ["-c:a", "libmp3lame", "-b:a", "128k", "-id3v2_version", "0", "-write_xing", "0"], {});
  await ffmpeg(join(base, "track.m4a"), ["-c:a", "aac", "-b:a", "96k"]);
  await ffmpeg(join(base, "track.ogg"), ["-c:a", "vorbis", "-strict", "-2", "-ac", "2"]);
  await ffmpeg(join(base, "track.opus"), ["-c:a", "libopus"], META, 48000);
  await ffmpeg(join(base, "track.wav"), ["-c:a", "pcm_s16le"], {});
  await ffmpeg(join(base, "v4.aiff"), ["-c:a", "pcm_s16be", "-write_id3v2", "1", "-id3v2_version", "4"]);
  await ffmpeg(join(base, "v3.aiff"), ["-c:a", "pcm_s16be", "-write_id3v2", "1", "-id3v2_version", "3"]);
  writeFileSync(join(base, "track.dsf"), makeDsf());
  // foobar2000 / Tidal component style: ALBUM ARTIST, not ALBUMARTIST.
  copyFileSync(join(base, "track.flac"), join(base, "fb2k.flac"));
  await run(["metaflac", "--remove-tag=ALBUMARTIST", "--set-tag=ALBUM ARTIST=Example Album Artist", join(base, "fb2k.flac")]);
  // Both album artist aliases, disagreeing; DATE and YEAR.
  copyFileSync(join(base, "track.flac"), join(base, "both.flac"));
  await run([
    "metaflac", "--set-tag=ALBUM ARTIST=Fb2k Spelling", "--set-tag=ALBUMARTIST=Other Spelling",
    "--set-tag=DATE=2003", "--set-tag=YEAR=2003", join(base, "both.flac"),
  ]);
  // An MP3 with ID3v2.4, an APEv2 tag and an ID3v1 tag behind it.
  writeFileSync(
    join(base, "ape.mp3"),
    new Uint8Array([...bytes(join(base, "v4.mp3")), ...apeTag({ Artist: "Example Artist", Year: "2001", Title: "Example Title" }), ...id3v1()]),
  );
}, 60_000);

afterAll(() => {
  rmSync(tmp, { recursive: true, force: true });
});

/** A fresh dir holding copies of the named base files; returns the dir. */
function caseDir(...names: string[]): string {
  const dir = join(tmp, `case-${++seq}`);
  mkdirSync(dir);
  for (const name of names) copyFileSync(join(base, name), join(dir, name));
  return dir;
}

async function readOne(dir: string, rel: string): Promise<TagReadFile> {
  const reply = await tagIo().read(dir, [rel]);
  expect(reply.files).toHaveLength(1);
  return reply.files[0]!;
}

async function current(dir: string, rel: string): Promise<Record<TagField, string[]>> {
  const f = await readOne(dir, rel);
  expect(f.error).toBeNull();
  return Object.fromEntries(TAG_FIELDS.map((k) => [k, f.fields![k].values])) as Record<TagField, string[]>;
}

/** Write `set` with `expect` defaulting to the file's current values. */
async function writeOne(dir: string, rel: string, set: TagValues, expectValues?: TagValues): Promise<TagWriteFile> {
  const now = expectValues ?? Object.fromEntries(Object.keys(set).map((k) => [k, [] as string[]]));
  if (!expectValues) {
    const cur = await current(dir, rel);
    for (const k of Object.keys(set) as TagField[]) now[k] = cur[k];
  }
  const reply = await tagIo().write({ base_dir: dir, files: [{ path: rel, set, expect: now }] });
  expect(reply.files).toHaveLength(1);
  return reply.files[0]!;
}

const fieldsOf = (f: TagReadFile) => Object.fromEntries(TAG_FIELDS.map((k) => [k, f.fields![k].values]));

// A change to every v1 field, multi-value where every format keeps it.
const CHANGE: TagValues = {
  ALBUM: ["Änderung Album"],
  ALBUMARTIST: ["Exämple Albüm Ártist"],
  DATE: ["2004-05-06"],
  LABEL: ["Synthetic Label"],
  CATALOGNUMBER: ["SYN-001"],
  TITLE: ["Nový Titul"],
  ARTIST: ["Example Artist", "Second Artist"],
  TRACKNUMBER: ["5"],
  DISCNUMBER: ["2"],
  MUSICBRAINZ_ALBUMID: ["a1000000-0000-4000-8000-000000000001"],
  MUSICBRAINZ_TRACKID: ["r1000000-0000-4000-8000-000000000001"],
  DISCOGS_RELEASE_ID: ["1234567"],
};

// ---------------------------------------------------------------- round trips

withMutagen("round trip", () => {
  test.each([
    ["track.flac", "flac", "ALBUM ARTIST"],
    ["v3.mp3", "mp3", "TPE2"],
    ["v4.mp3", "mp3", "TPE2"],
    ["track.m4a", "mp4", "aART"],
    ["track.ogg", "ogg", "ALBUM ARTIST"],
    ["track.opus", "opus", "ALBUM ARTIST"],
    ["track.wav", "wav", "TPE2"],
    ["v4.aiff", "aiff", "TPE2"],
    ["v3.aiff", "aiff", "TPE2"],
    ["track.dsf", "dsf", "TPE2"],
  ])("%s: every field written and read back", async (name, format, albumArtistAlias) => {
    const dir = caseDir(name);
    const w = await writeOne(dir, name, CHANGE);
    expect(w).toEqual({ path: name, written: [...TAG_FIELDS], conflict: {}, error: null, detail: null });

    const r = await readOne(dir, name);
    expect(r.format).toBe(format);
    expect(r.refused).toBeNull();
    const want: Record<string, string[]> = { ...CHANGE } as Record<string, string[]>;
    // n/total kept where the file had one (the ffmpeg-made files carry track
    // 3/12 and disc 1/2; the WAV and the DSF carry no tags).
    if (!["track.wav", "track.dsf"].includes(name)) {
      want.TRACKNUMBER = ["5/12"];
      want.DISCNUMBER = ["2/2"];
    }
    // ID3v2.3 joins multiple values with "/" (mutagen's v2.3 conversion); the
    // WAV and the DSF get a new ID3v2.3 tag.
    if (["v3.mp3", "v3.aiff", "track.wav", "track.dsf"].includes(name)) want.ARTIST = ["Example Artist/Second Artist"];
    expect(fieldsOf(r)).toEqual(want);
    // A file with no label field gets LABEL; with no album artist field, the first alias.
    const label: Record<string, string> = { flac: "LABEL", ogg: "LABEL", opus: "LABEL", mp4: "----:com.apple.iTunes:LABEL" };
    expect(r.fields!.LABEL.alias).toBe(label[format] ?? "TXXX:LABEL");
    expect(r.fields!.ALBUMARTIST.alias).toBe(albumArtistAlias);
    // Writing the values it now holds changes nothing: the file is not saved.
    const before = bytes(join(dir, name));
    const again = await writeOne(dir, name, fieldsOf(r) as TagValues, fieldsOf(r) as TagValues);
    expect(again.written).toEqual([...TAG_FIELDS]);
    expect(Buffer.from(bytes(join(dir, name))).equals(Buffer.from(before))).toBe(true);
  });

  test("tag_io and mutagen versions come with every reply", async () => {
    const dir = caseDir("track.flac");
    const r = await tagIo().read(dir, ["track.flac"]);
    expect(r.tag_io).toBe(TAG_IO_PROTOCOL);
    expect(r.mutagen).toMatch(/^\d+\.\d+/);
    const w = await tagIo().write({ base_dir: dir, files: [] });
    expect([w.tag_io, w.mutagen]).toEqual([TAG_IO_PROTOCOL, r.mutagen]);
  });

  test("unchanged fields, other tags and artwork are kept", async () => {
    const dir = caseDir("track.flac", "v4.mp3");
    const cover = join(tmp, "cover.png");
    writeFileSync(cover, new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, ...new Uint8Array(32)]));
    await run(["metaflac", "--set-tag=COMMENT=Keep me", "--set-tag=GENRE=Keep Genre", `--import-picture-from=3|image/png||1x1x24|${cover}`, join(dir, "track.flac")]);
    await writeOne(dir, "track.flac", { TITLE: ["New Title"] });
    const tags = Bun.spawnSync(["metaflac", "--export-tags-to=-", join(dir, "track.flac")]).stdout.toString();
    expect(tags).toContain("COMMENT=Keep me\n");
    expect(tags).toContain("GENRE=Keep Genre\n");
    // ffmpeg writes lower-case keys; the file's spelling is kept.
    expect(tags).toContain("album=Example Album\n");
    expect(tags).toContain("title=New Title\n");
    expect(Bun.spawnSync(["metaflac", "--list", "--block-type=PICTURE", join(dir, "track.flac")]).stdout.toString()).toContain("type: 3");
    const mp3 = await writeOne(dir, "v4.mp3", { TITLE: ["New Title"] });
    expect(mp3.written).toEqual(["TITLE"]);
    expect(fieldsOf(await readOne(dir, "v4.mp3"))).toMatchObject({ ALBUM: ["Example Album"], ARTIST: ["Example Artist"], TITLE: ["New Title"] });
  });
});

// ---------------------------------------------------------------- hash safety

withMutagen("audio_hash", () => {
  test.each(["track.flac", "fb2k.flac", "v3.mp3", "v4.mp3", "none.mp3", "ape.mp3", "track.wav", "v4.aiff", "v3.aiff", "track.dsf"])(
    "%s: unchanged by a write",
    async (name) => {
      const dir = caseDir(name);
      const path = join(dir, name);
      const before = await audioHash(path);
      expect(before.hash).toMatch(/^(flacmd5|mp3sha1|pcmsha1):/);
      const w = await writeOne(dir, name, CHANGE);
      expect(w.error).toBeNull();
      expect(w.written).toEqual([...TAG_FIELDS]);
      expect(await audioHash(path)).toEqual(before);
    },
  );

  test.each(["v3.mp3", "v4.mp3", "none.mp3", "ape.mp3"])("%s: the written tag is one execute's provenance writer accepts", async (name) => {
    const dir = caseDir(name);
    await writeOne(dir, name, CHANGE);
    expect(id3HeadRefusal(bytes(join(dir, name)))).toBeNull();
  });
});

// ---------------------------------------------------------------- aliases

withMutagen("aliases", () => {
  test("a foobar2000-style FLAC keeps ALBUM ARTIST and gets no ALBUMARTIST", async () => {
    const dir = caseDir("fb2k.flac");
    const before = await readOne(dir, "fb2k.flac");
    expect(before.fields!.ALBUMARTIST).toEqual({ alias: "ALBUM ARTIST", values: ["Example Album Artist"], other_aliases: {} });
    const w = await writeOne(dir, "fb2k.flac", { ALBUMARTIST: ["Åpìs"] });
    expect(w.written).toEqual(["ALBUMARTIST"]);
    const tags = Bun.spawnSync(["metaflac", "--export-tags-to=-", join(dir, "fb2k.flac")]).stdout.toString();
    expect(tags).toContain("ALBUM ARTIST=Åpìs\n");
    expect(tags).not.toMatch(/^ALBUMARTIST=/m);
    expect((await readOne(dir, "fb2k.flac")).fields!.ALBUMARTIST).toEqual({ alias: "ALBUM ARTIST", values: ["Åpìs"], other_aliases: {} });
  });

  test("ALBUM ARTIST and ALBUMARTIST are aligned; ALBUM ARTIST is read first; YEAR gets the year of DATE", async () => {
    const dir = caseDir("both.flac");
    const before = await readOne(dir, "both.flac");
    expect(before.fields!.ALBUMARTIST).toEqual({
      alias: "ALBUM ARTIST",
      values: ["Fb2k Spelling"],
      other_aliases: { ALBUMARTIST: ["Other Spelling"] },
    });
    expect(before.fields!.DATE).toEqual({ alias: "DATE", values: ["2003"], other_aliases: { YEAR: ["2003"] } });
    const w = await writeOne(dir, "both.flac", { ALBUMARTIST: ["One Spelling"], DATE: ["2004-05-06"] });
    expect(w.written).toEqual(["ALBUMARTIST", "DATE"]);
    const after = await readOne(dir, "both.flac");
    expect(after.fields!.ALBUMARTIST).toEqual({ alias: "ALBUM ARTIST", values: ["One Spelling"], other_aliases: { ALBUMARTIST: ["One Spelling"] } });
    expect(after.fields!.DATE).toEqual({ alias: "DATE", values: ["2004-05-06"], other_aliases: { YEAR: ["2004"] } });
  });

  test("Vorbis keys keep their spelling and position", async () => {
    const dir = caseDir("track.flac");
    const path = join(dir, "track.flac");
    await run(["metaflac", "--remove-all-tags", "--set-tag=title=Old", "--set-tag=Album Artist=Old AA", "--set-tag=ZZZ=last", path]);
    await writeOne(dir, "track.flac", { TITLE: ["New"], ALBUMARTIST: ["New AA"] });
    const tags = Bun.spawnSync(["metaflac", "--export-tags-to=-", path]).stdout.toString();
    expect(tags.trim().split("\n")).toEqual(["title=New", "Album Artist=New AA", "ZZZ=last"]);
  });

  test("an empty list removes the field; an empty expect means absent", async () => {
    const dir = caseDir("both.flac", "v4.mp3");
    const w = await writeOne(dir, "both.flac", { ALBUMARTIST: [] });
    expect(w.written).toEqual(["ALBUMARTIST"]);
    expect((await readOne(dir, "both.flac")).fields!.ALBUMARTIST).toEqual({ alias: null, values: [], other_aliases: {} });
    // LABEL is absent: expect [] matches, ["x"] does not.
    expect((await writeOne(dir, "v4.mp3", { LABEL: ["L"] }, { LABEL: ["x"] })).conflict).toEqual({ LABEL: [] });
    expect((await writeOne(dir, "v4.mp3", { LABEL: ["L"] }, { LABEL: [] })).written).toEqual(["LABEL"]);
    expect((await writeOne(dir, "v4.mp3", { LABEL: [] }, { LABEL: ["L"] })).written).toEqual(["LABEL"]);
    expect((await readOne(dir, "v4.mp3")).fields!.LABEL.values).toEqual([]);
  });
});

// ---------------------------------------------------------------- ID3 versions, APEv2

withMutagen("ID3", () => {
  test.each([
    ["v3.mp3", 3, 0],
    ["v4.mp3", 4, 0],
    ["none.mp3", 3, null], // no ID3v2 tag: a new v2.3 one
    ["v3.aiff", 3, null],
    ["v4.aiff", 4, null],
  ] as const)("%s: saved as ID3v2.%d", async (name, version) => {
    const dir = caseDir(name);
    await writeOne(dir, name, { TITLE: ["Nový Titul"], DATE: ["2004-05-06"] });
    const b = bytes(join(dir, name));
    // An AIFF's tag is the payload of its "ID3 " chunk.
    const at = name.endsWith(".mp3") ? 0 : Buffer.from(b).indexOf("ID3 ", 12) + 8;
    expect(Buffer.from(b.subarray(at, at + 3)).toString()).toBe("ID3");
    expect(b[at + 3]).toBe(version);
    const r = await readOne(dir, name);
    expect(r.fields!.TITLE.values).toEqual(["Nový Titul"]);
    expect(r.fields!.DATE).toEqual({ alias: version === 3 ? "TYER" : "TDRC", values: ["2004-05-06"], other_aliases: {} });
  });

  test("ID3v2.3 text beyond Latin-1 is written as UTF-16, never UTF-8", async () => {
    const dir = caseDir("v3.mp3");
    await writeOne(dir, "v3.mp3", { TITLE: ["Nový Titul"] });
    const b = Buffer.from(bytes(join(dir, "v3.mp3")));
    const at = b.indexOf("TIT2");
    expect(b[at + 10]).toBe(1); // encoding byte: UTF-16 with BOM
  });

  test("a stacked second ID3v2 tag: id3_unsupported, the file byte-identical", async () => {
    const dir = caseDir();
    const one = bytes(join(base, "v3.mp3"));
    const size = (one[6]! << 21) | (one[7]! << 14) | (one[8]! << 7) | one[9]!;
    const stacked = new Uint8Array([...one.subarray(0, 10 + size), ...one]);
    writeFileSync(join(dir, "stacked.mp3"), stacked);
    const w = await writeOne(dir, "stacked.mp3", { TITLE: ["X"] }, { TITLE: ["Example Title"] });
    expect(w).toEqual({ path: "stacked.mp3", written: [], conflict: {}, error: "id3_unsupported", detail: "more than one ID3v2 tag at the head" });
    expect(Buffer.from(bytes(join(dir, "stacked.mp3"))).equals(Buffer.from(stacked))).toBe(true);
    const r = await readOne(dir, "stacked.mp3");
    expect(r.refused).toEqual({ reason: "id3_unsupported", detail: "more than one ID3v2 tag at the head" });
    expect(r.fields!.TITLE.values).toEqual(["Example Title"]); // read, but never written
  });

  test.each<[string, (b: Uint8Array) => void, string]>([
    ["ID3v2.2", (b) => void (b[3] = 2), "ID3v2.2 tag (only ID3v2.3 and ID3v2.4 are merged)"],
    ["unsynchronisation", (b) => void (b[5]! |= 0x80), "ID3v2 unsynchronisation flag set"],
    ["an extended header", (b) => void (b[5]! |= 0x40), "ID3v2 extended header"],
    ["unknown flags", (b) => void (b[5]! |= 0x01), "unknown ID3v2.3 header flags 0x1"],
  ])("%s: id3_unsupported, the file byte-identical", async (_name, edit, detail) => {
    const dir = caseDir();
    const b = bytes(join(base, "v3.mp3"));
    edit(b);
    writeFileSync(join(dir, "odd.mp3"), b);
    const w = await writeOne(dir, "odd.mp3", { TITLE: ["X"] }, { TITLE: ["Example Title"] });
    expect([w.error, w.detail]).toEqual(["id3_unsupported", detail]);
    expect(Buffer.from(bytes(join(dir, "odd.mp3"))).equals(Buffer.from(b))).toBe(true);
  });

  test("APEv2 on an MP3 is read and kept in step; its ID3v1 tag stays behind it", async () => {
    const dir = caseDir("ape.mp3");
    const path = join(dir, "ape.mp3");
    const before = await readOne(dir, "ape.mp3");
    expect(before.fields!.ARTIST).toEqual({ alias: "TPE1", values: ["Example Artist"], other_aliases: { "APE:Artist": ["Example Artist"] } });
    // Only the APEv2 tag has a date: read from there.
    expect(before.fields!.DATE).toEqual({ alias: "APE:Year", values: ["2001"], other_aliases: {} });
    const hash = await audioHash(path);
    const w = await writeOne(dir, "ape.mp3", { ARTIST: ["Åpìs"], DATE: ["2004"], LABEL: ["Synthetic Label"] });
    expect(w.written).toEqual(["DATE", "LABEL", "ARTIST"]);
    const after = await readOne(dir, "ape.mp3");
    expect(after.fields!.ARTIST).toEqual({ alias: "TPE1", values: ["Åpìs"], other_aliases: { "APE:Artist": ["Åpìs"] } });
    expect(after.fields!.DATE).toEqual({ alias: "TDRC", values: ["2004"], other_aliases: { "APE:Year": ["2004"] } });
    // A field the APEv2 tag lacked is added to it too.
    expect(after.fields!.LABEL).toEqual({ alias: "TXXX:LABEL", values: ["Synthetic Label"], other_aliases: { "APE:Label": ["Synthetic Label"] } });
    const b = bytes(path);
    expect(Buffer.from(b.subarray(b.length - 128, b.length - 125)).toString()).toBe("TAG");
    expect(Buffer.from(b.subarray(b.length - 160, b.length - 152)).toString()).toBe("APETAGEX");
    expect(await audioHash(path)).toEqual(hash);
  });
});

// ---------------------------------------------------------------- compare-and-set

withMutagen("compare-and-set", () => {
  test("an expect mismatch is a conflict for that field only; the others are written", async () => {
    const dir = caseDir("v4.mp3");
    const w = await writeOne(dir, "v4.mp3", { ALBUM: ["New Album"], TITLE: ["New Title"] }, { ALBUM: ["Edited Since"], TITLE: ["Example Title"] });
    expect(w).toEqual({ path: "v4.mp3", written: ["TITLE"], conflict: { ALBUM: ["Example Album"] }, error: null, detail: null });
    expect(fieldsOf(await readOne(dir, "v4.mp3"))).toMatchObject({ ALBUM: ["Example Album"], TITLE: ["New Title"] });
  });

  test("expect matches after NFC; numbers numerically", async () => {
    const dir = caseDir("track.flac");
    await writeOne(dir, "track.flac", { TITLE: ["Café"] });
    const w = await writeOne(dir, "track.flac", { TITLE: ["Plain"], TRACKNUMBER: ["7"], DISCNUMBER: ["2"] }, {
      TITLE: ["Café"],
      TRACKNUMBER: ["03"], // the file has 3/12
      DISCNUMBER: ["1/9"], // the file has 1/2: only the number is compared
    });
    expect(w.written).toEqual(["TITLE", "TRACKNUMBER", "DISCNUMBER"]);
    const conflict = await writeOne(dir, "track.flac", { TRACKNUMBER: ["8"] }, { TRACKNUMBER: ["6"] });
    expect(conflict.conflict).toEqual({ TRACKNUMBER: ["7/12"] });
  });

  test.each(["track.flac", "v3.mp3", "track.m4a"])("%s: a number stored as n/total keeps its total", async (name) => {
    const dir = caseDir(name);
    expect((await readOne(dir, name)).fields!.TRACKNUMBER.values).toEqual(["3/12"]);
    await writeOne(dir, name, { TRACKNUMBER: ["5"], DISCNUMBER: ["2"] }, { TRACKNUMBER: ["3"], DISCNUMBER: ["01"] });
    expect(fieldsOf(await readOne(dir, name))).toMatchObject({ TRACKNUMBER: ["5/12"], DISCNUMBER: ["2/2"] });
    // A value with its own total replaces both.
    await writeOne(dir, name, { TRACKNUMBER: ["6/13"] });
    expect((await readOne(dir, name)).fields!.TRACKNUMBER.values).toEqual(["6/13"]);
  });

  test("a set field without an expect: missing_expect for that file only", async () => {
    const dir = caseDir("track.flac", "v4.mp3");
    const before = bytes(join(dir, "track.flac"));
    const reply = await tagIo().write({
      base_dir: dir,
      files: [
        { path: "track.flac", set: { TITLE: ["X"], ALBUM: ["Y"] }, expect: { ALBUM: ["Example Album"] } },
        { path: "v4.mp3", set: { TITLE: ["X"] }, expect: { TITLE: ["Example Title"] } },
      ],
    });
    expect(reply.files).toEqual([
      { path: "track.flac", written: [], conflict: {}, error: "missing_expect", detail: "TITLE" },
      { path: "v4.mp3", written: ["TITLE"], conflict: {}, error: null, detail: null },
    ]);
    expect(Buffer.from(bytes(join(dir, "track.flac"))).equals(Buffer.from(before))).toBe(true);
  });

  test("a format it cannot write: unsupported_format, in read and write", async () => {
    const dir = caseDir();
    writeFileSync(join(dir, "track.ape"), new Uint8Array(64));
    expect(await readOne(dir, "track.ape")).toEqual({
      path: "track.ape", format: null, fields: null, refused: null, id3_version: null, tidal: false,
      error: "unsupported_format", detail: null,
    });
    const w = await writeOne(dir, "track.ape", { TITLE: ["X"] }, { TITLE: [] });
    expect(w.error).toBe("unsupported_format");
  });
});

// ---------------------------------------------------------------- refused jobs

withMutagen("refused invocations: nothing read or written", () => {
  async function rejected(p: Promise<unknown>): Promise<TagIoError> {
    try {
      await p;
    } catch (e) {
      expect(e).toBeInstanceOf(TagIoError);
      return e as TagIoError;
    }
    throw new Error("not rejected");
  }

  test("an unknown field, in set or expect", async () => {
    const dir = caseDir("track.flac", "v4.mp3");
    const before = bytes(join(dir, "v4.mp3"));
    for (const entry of [
      { set: { GENRE: ["Ambient"] }, expect: { GENRE: [] } },
      { set: { TITLE: ["X"] }, expect: { TITLE: ["Example Title"], COMMENT: [] } },
    ]) {
      const e = await rejected(
        tagIo().write({
          base_dir: dir,
          // A good file first: the whole job is refused before anything is written.
          files: [
            { path: "v4.mp3", set: { TITLE: ["X"] }, expect: { TITLE: ["Example Title"] } },
            { path: "track.flac", ...(entry as unknown as { set: TagValues; expect: TagValues }) },
          ],
        }),
      );
      expect(e.failure).toBe("tag_io_rejected");
      expect(e.detail).toMatch(/^unknown_field: (GENRE|COMMENT)$/);
      expect(e.info).toEqual({ tag_io: TAG_IO_PROTOCOL, mutagen: expect.any(String) });
    }
    expect(Buffer.from(bytes(join(dir, "v4.mp3"))).equals(Buffer.from(before))).toBe(true);
  });

  test("paths escaping the base dir, or not regular files", async () => {
    const dir = caseDir("track.flac");
    copyFileSync(join(base, "v4.mp3"), join(tmp, "outside.mp3"));
    symlinkSync(join(tmp, "outside.mp3"), join(dir, "linked.mp3"));
    mkdirSync(join(dir, "sub"));
    const outsideBefore = bytes(join(tmp, "outside.mp3"));
    const cases: [string, string][] = [
      ["../outside.mp3", "file_outside_base_dir: ../outside.mp3"],
      ["sub/../track.flac", "file_outside_base_dir: sub/../track.flac"],
      [join(dir, "track.flac"), `file_outside_base_dir: ${join(dir, "track.flac")}`],
      ["linked.mp3", "file_outside_base_dir: linked.mp3"],
      ["missing.flac", "file_not_found: missing.flac"],
      ["sub", "file_not_found: sub"],
    ];
    for (const [rel, error] of cases) {
      const r = await rejected(tagIo().read(dir, ["track.flac", rel]));
      expect([r.failure, r.detail]).toEqual(["tag_io_rejected", error]);
      const w = await rejected(
        tagIo().write({ base_dir: dir, files: [{ path: rel, set: { TITLE: ["X"] }, expect: { TITLE: ["Example Title"] } }] }),
      );
      expect([w.failure, w.detail]).toEqual(["tag_io_rejected", error]);
    }
    expect(Buffer.from(bytes(join(tmp, "outside.mp3"))).equals(Buffer.from(outsideBefore))).toBe(true);
  });
});

// ---------------------------------------------------------------- client errors

describe("client", () => {
  test("tag_io never uses INTAKE_BEETS_SHIM; the shim still does", () => {
    const env = { INTAKE_BEETS_SHIM: "/x/python3.9 /y/shim.py", INTAKE_PYTHON: "/env/python3.12" };
    const opts = { configFile: join(tmpdir(), "intake-no-config.toml"), extraDirs: [] };
    expect(tagIoCommand(env, opts)).toEqual(["/env/python3.12", TAG_IO_SCRIPT]);
    expect(shimCommand(env, opts)).toEqual(["/x/python3.9", "/y/shim.py"]);
    expect(tagIoCommand({ INTAKE_BEETS_SHIM: "/x/python3.9 /y/shim.py", PATH: "" }, opts)).toEqual(["python3", TAG_IO_SCRIPT]);
    expect(basename(TAG_IO_SCRIPT)).toBe("tag_io.py");
    expect(basename(dirname(TAG_IO_SCRIPT))).toBe("shim");
  });

  test("an interpreter that cannot start: tag_io_unavailable", async () => {
    const e = await subprocessTagIo([join(tmp, "no-such-python"), TAG_IO_SCRIPT]).read(tmp, ["x.flac"]).catch((x) => x);
    expect(e).toBeInstanceOf(TagIoError);
    expect(e.failure).toBe("tag_io_unavailable");
  });

  test.skipIf(PYTHON3 === null)("mutagen missing: mutagen_unavailable, with the protocol version", async () => {
    // -S: no site-packages, so no mutagen.
    const dir = caseDir();
    writeFileSync(join(dir, "x.flac"), "");
    const e = await subprocessTagIo([PYTHON3!, "-I", "-S", TAG_IO_SCRIPT]).read(dir, ["x.flac"]).catch((x) => x);
    expect(e).toBeInstanceOf(TagIoError);
    expect([e.failure, e.info]).toEqual(["mutagen_unavailable", { tag_io: TAG_IO_PROTOCOL, mutagen: null }]);
  });

  test("a hung helper: tag_io_timeout; no JSON: tag_io_unavailable or tag_io_bad_output", async () => {
    const sh = (name: string, body: string) => {
      writeFileSync(join(tmp, name), body);
      return ["/bin/sh", join(tmp, name)];
    };
    const timeout = await subprocessTagIo(sh("hang.sh", "exec /bin/sleep 10\n"), 300).read(tmp, ["x"]).catch((x) => x);
    expect(timeout.failure).toBe("tag_io_timeout");
    const crash = await subprocessTagIo(sh("crash.sh", "echo Traceback >&2\nexit 1\n")).read(tmp, ["x"]).catch((x) => x);
    expect([crash.failure, crash.detail]).toEqual(["tag_io_unavailable", "exit 1: Traceback"]);
    const noise = await subprocessTagIo(sh("noise.sh", "echo hello\n")).read(tmp, ["x"]).catch((x) => x);
    expect(noise.failure).toBe("tag_io_bad_output");
    const noVersion = await subprocessTagIo(sh("nover.sh", "echo '{\"files\": []}'\n")).read(tmp, ["x"]).catch((x) => x);
    expect(noVersion.failure).toBe("tag_io_bad_output");
  });

  test("the write job goes on stdin", async () => {
    const seen = join(tmp, "stdin.json");
    writeFileSync(join(tmp, "cat.sh"), `cat > '${seen}'\necho '{"tag_io": ${TAG_IO_PROTOCOL}, "mutagen": "x", "files": []}'\n`);
    const job = { base_dir: tmp, files: [{ path: "ü.flac", set: { TITLE: ["Ť"] }, expect: { TITLE: [] } }] };
    const reply = await subprocessTagIo(["/bin/sh", join(tmp, "cat.sh")]).write(job);
    expect(reply).toEqual({ tag_io: TAG_IO_PROTOCOL, mutagen: "x", files: [] });
    expect(JSON.parse(readFileSync(seen, "utf8"))).toEqual(job);
  });
});

describe("client: protocol", () => {
  test("a reply in another protocol: tag_io_protocol (an old helper beside a new CLI)", async () => {
    writeFileSync(join(tmp, "old.sh"), `echo '{"tag_io": 1, "mutagen": "x", "files": []}'\n`);
    const e = await subprocessTagIo(["/bin/sh", join(tmp, "old.sh")]).read(tmp, ["x.flac"]).catch((x) => x);
    expect(e).toBeInstanceOf(TagIoError);
    expect([e.failure, e.info]).toEqual(["tag_io_protocol", { tag_io: 1, mutagen: "x" }]);
    expect(TAG_IO_PROTOCOL).toBe(2);
  });
});

// ---------------------------------------------------------------- read: ID3 version, Tidal markers

/** Run a mutagen snippet on `file` (sys.argv[1]) under the mutagen Python. */
function mutagenEdit(file: string, code: string): void {
  const r = Bun.spawnSync([PYTHON!, "-I", "-c", `import sys\n${code}`, file], { stdout: "pipe", stderr: "pipe" });
  if (r.exitCode !== 0) throw new Error(`mutagen edit failed: ${r.stderr.toString()}`);
}

withMutagen("read: id3_version and tidal", () => {
  test.each([
    ["v3.mp3", 3],
    ["v4.mp3", 4],
    ["none.mp3", null], // no ID3v2 tag
    ["v3.aiff", 3], // the AIFF's "ID3 " chunk
    ["v4.aiff", 4],
    ["track.wav", null], // a WAV without an ID3 chunk
    ["track.flac", null], // not an ID3 format
    ["track.m4a", null],
  ] as const)("%s: id3_version %p", async (name, version) => {
    const dir = caseDir(name);
    const r = await readOne(dir, name);
    expect(r.error).toBeNull();
    expect(r.id3_version).toBe(version);
    expect(r.tidal).toBe(false);
  });

  test("a WAV and a DSF given a tag: the version of their ID3 chunk / metadata block", async () => {
    const dir = caseDir("track.wav", "track.dsf");
    for (const name of ["track.wav", "track.dsf"]) {
      expect((await readOne(dir, name)).id3_version).toBeNull();
      expect((await writeOne(dir, name, { TITLE: ["Synthetic"] })).error).toBeNull(); // a new ID3v2.3 tag
      expect((await readOne(dir, name)).id3_version).toBe(3);
    }
  });

  test("a stacked or ID3v2.2 tag still reports its version, with the refusal", async () => {
    const dir = caseDir();
    const one = bytes(join(base, "v3.mp3"));
    const size = (one[6]! << 21) | (one[7]! << 14) | (one[8]! << 7) | one[9]!;
    writeFileSync(join(dir, "stacked.mp3"), new Uint8Array([...one.subarray(0, 10 + size), ...one]));
    const v22 = bytes(join(base, "v3.mp3"));
    v22[3] = 2;
    writeFileSync(join(dir, "v22.mp3"), v22);
    const stacked = await readOne(dir, "stacked.mp3");
    expect([stacked.id3_version, stacked.refused?.reason]).toEqual([3, "id3_unsupported"]);
    const old = await readOne(dir, "v22.mp3");
    expect([old.id3_version, old.refused?.reason]).toEqual([2, "id3_unsupported"]);
  });

  test("tidal: TIDAL_TRACK_ID in a FLAC Vorbis comment", async () => {
    const dir = caseDir("track.flac", "fb2k.flac");
    await run(["metaflac", "--set-tag=TIDAL_TRACK_ID=100000001", join(dir, "track.flac")]);
    expect((await readOne(dir, "track.flac")).tidal).toBe(true);
    expect((await readOne(dir, "fb2k.flac")).tidal).toBe(false);
  });

  test("tidal: TIDAL_ALBUM_ID in an MP3's TXXX frame (any case of the description)", async () => {
    const dir = caseDir("v3.mp3", "v4.mp3");
    mutagenEdit(join(dir, "v4.mp3"), [
      "from mutagen.id3 import ID3, TXXX",
      "t = ID3(sys.argv[1])",
      "t.add(TXXX(encoding=3, desc='TIDAL_ALBUM_ID', text=['200000002']))",
      "t.save(sys.argv[1], v2_version=4)",
    ].join("\n"));
    mutagenEdit(join(dir, "v3.mp3"), [
      "from mutagen.id3 import ID3, TXXX",
      "t = ID3(sys.argv[1])",
      "t.add(TXXX(encoding=1, desc='tidal_track_id', text=['100000001']))",
      "t.update_to_v23()",
      "t.save(sys.argv[1], v2_version=3)",
    ].join("\n"));
    const v4 = await readOne(dir, "v4.mp3");
    expect([v4.tidal, v4.id3_version]).toEqual([true, 4]);
    const v3 = await readOne(dir, "v3.mp3");
    expect([v3.tidal, v3.id3_version]).toEqual([true, 3]);
  });

  test("tidal: TIDAL_TRACK_ID in an M4A freeform atom; an empty one does not count", async () => {
    const dir = caseDir("track.m4a");
    const other = join(dir, "other.m4a");
    copyFileSync(join(dir, "track.m4a"), other);
    mutagenEdit(join(dir, "track.m4a"), [
      "from mutagen.mp4 import MP4, MP4FreeForm",
      "f = MP4(sys.argv[1])",
      "f.tags['----:com.apple.iTunes:TIDAL_TRACK_ID'] = [MP4FreeForm(b'100000001')]",
      "f.save()",
    ].join("\n"));
    mutagenEdit(other, [
      "from mutagen.mp4 import MP4, MP4FreeForm",
      "f = MP4(sys.argv[1])",
      "f.tags['----:com.apple.iTunes:TIDAL_ALBUM_ID'] = [MP4FreeForm(b'')]",
      "f.save()",
    ].join("\n"));
    const r = await tagIo().read(dir, ["track.m4a", "other.m4a"]);
    expect(r.files.map((f) => [f.path, f.tidal, f.id3_version])).toEqual([["track.m4a", true, null], ["other.m4a", false, null]]);
  });
});

// ---------------------------------------------------------------- one ID3 rule

describe.skipIf(PYTHON3 === null)("ID3 refusal rule: tag_io.py agrees with provenance.ts", () => {
  // Hand-built tags, no ffmpeg: frames TIT2 and TPE1, 16 bytes of padding, some "audio".
  const syncsafe = (n: number) => [(n >> 21) & 0x7f, (n >> 14) & 0x7f, (n >> 7) & 0x7f, n & 0x7f];
  const u32be = (n: number) => [(n >>> 24) & 0xff, (n >>> 16) & 0xff, (n >>> 8) & 0xff, n & 0xff];
  const frame = (v: 3 | 4, id: string, text: string) => {
    const body = [0, ...ascii(text)];
    return [...ascii(id), ...(v === 3 ? u32be(body.length) : syncsafe(body.length)), 0, 0, ...body];
  };
  const AUDIO = [0xff, 0xfb, 0x90, 0x00, ...new Array(64).fill(0x55)];
  function tag(v: 3 | 4, opts: { flags?: number; padding?: number; frames?: number[]; footer?: boolean } = {}): number[] {
    const frames = opts.frames ?? [...frame(v, "TIT2", "Example Title"), ...frame(v, "TPE1", "Example Artist")];
    const size = frames.length + (opts.padding ?? 16);
    const flags = opts.flags ?? (opts.footer ? 0x10 : 0);
    const head = [v, 0, flags, ...syncsafe(size)];
    const out = [...ascii("ID3"), ...head, ...frames, ...new Array(opts.padding ?? 16).fill(0)];
    return opts.footer ? [...out, ...ascii("3DI"), ...head] : out;
  }
  const v3 = tag(3);
  const titleAt = 10;
  const CASES: Record<string, number[]> = {
    "no tag": AUDIO,
    "v2.3": [...v3, ...AUDIO],
    "v2.4": [...tag(4), ...AUDIO],
    "v2.4 with footer": [...tag(4, { footer: true, padding: 0 }), ...AUDIO],
    "v2.4 footer mismatch": (() => { const t = tag(4, { footer: true, padding: 0 }); t[t.length - 4] = 0x7f; return [...t, ...AUDIO]; })(),
    "v2.2": (() => { const t = [...v3]; t[3] = 2; return [...t, ...AUDIO]; })(),
    "v2.5": (() => { const t = [...v3]; t[3] = 5; return [...t, ...AUDIO]; })(),
    unsync: [...tag(3, { flags: 0x80 }), ...AUDIO],
    "extended header": [...tag(4, { flags: 0x40 }), ...AUDIO],
    "v2.3 flag 0x10": [...tag(3, { flags: 0x10 }), ...AUDIO],
    "v2.4 unknown flag": [...tag(4, { flags: 0x01 }), ...AUDIO],
    "size not syncsafe": (() => { const t = [...v3]; t[9] = 0x80; return [...t, ...AUDIO]; })(),
    stacked: [...v3, ...v3, ...AUDIO],
    "past the end": v3.slice(0, 30),
    truncated: [...ascii("ID3"), 3, 0],
    "bad frame id": (() => { const t = [...v3]; t[titleAt] = 0x61; return [...t, ...AUDIO]; })(),
    "frame past the tag end": (() => { const t = [...v3]; t.splice(titleAt + 4, 4, 0, 0, 0x7f, 0xff); return [...t, ...AUDIO]; })(),
    "v2.4 frame size not syncsafe": (() => { const t = tag(4); t[titleAt + 7]! |= 0x80; return [...t, ...AUDIO]; })(),
    "non-zero padding": (() => { const t = [...v3]; t[t.length - 1] = 1; return [...t, ...AUDIO]; })(),
    "frame header past the tag end": [...tag(3, { frames: [...frame(3, "TIT2", "X"), ...ascii("TPE")], padding: 0 }), ...AUDIO],
  };

  test("every case gets the same verdict and reason", () => {
    const dir = join(tmp, "parity");
    mkdirSync(dir, { recursive: true });
    const names = Object.keys(CASES);
    names.forEach((name, i) => writeFileSync(join(dir, `${i}.mp3`), new Uint8Array(CASES[name]!)));
    const script = [
      "import json, sys",
      "sys.path.insert(0, sys.argv[1])",
      "import tag_io",
      "out = []",
      "for p in sys.argv[2:]:",
      "    with open(p, 'rb') as f:",
      "        out.append(tag_io.id3_problem(f.read()))",
      "print(json.dumps(out))",
    ].join("\n");
    const files = names.map((_, i) => join(dir, `${i}.mp3`));
    const r = Bun.spawnSync([PYTHON3!, "-I", "-B", "-c", script, dirname(TAG_IO_SCRIPT), ...files], { stdout: "pipe", stderr: "pipe" });
    expect(r.stderr.toString()).toBe("");
    const python: (string | null)[] = JSON.parse(r.stdout.toString());
    const ts = names.map((name) => id3HeadRefusal(new Uint8Array(CASES[name]!)));
    expect(Object.fromEntries(names.map((n, i) => [n, python[i]]))).toEqual(Object.fromEntries(names.map((n, i) => [n, ts[i]])));
    // The cases cover both verdicts.
    expect(ts.filter((x) => x === null)).toHaveLength(4);
  });

  test("tag_io's head read gives the whole-file verdict (head bytes only)", () => {
    const dir = join(tmp, "parity-head");
    mkdirSync(dir, { recursive: true });
    const names = Object.keys(CASES);
    names.forEach((name, i) => writeFileSync(join(dir, `${i}.mp3`), new Uint8Array(CASES[name]!)));
    const script = [
      "import json, sys",
      "sys.path.insert(0, sys.argv[1])",
      "import tag_io",
      "print(json.dumps([tag_io.id3_head(p, 'mp3')[1] for p in sys.argv[2:]]))",
    ].join("\n");
    const r = Bun.spawnSync([PYTHON3!, "-I", "-B", "-c", script, dirname(TAG_IO_SCRIPT), ...names.map((_, i) => join(dir, `${i}.mp3`))], {
      stdout: "pipe",
      stderr: "pipe",
    });
    expect(r.stderr.toString()).toBe("");
    expect(JSON.parse(r.stdout.toString())).toEqual(names.map((name) => id3HeadRefusal(new Uint8Array(CASES[name]!))));
  });
});
