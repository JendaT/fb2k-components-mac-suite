// The beets shim's MusicBrainz release mode (shim/beets_identify.py
// --release <mbid>|search), against the stub beets packages for each API
// shape (test/fakes/beets-1.6, test/fakes/beets-2.x; synthetic releases in
// test/fakes/beets-common/stub_releases.py), and its TS consumer
// (subprocessShim().release). No real beets, no network. `python3 -S` keeps
// the host's site-packages (and any real beets in them) out. Today's mode,
// without --release, is covered unchanged by test/beets-shim.test.ts.

import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { subprocessShim } from "../src/providers.ts";
import type { MbRelease } from "../src/types.ts";

const SHIM = join(import.meta.dir, "..", "shim", "beets_identify.py");
const STUBS = join(import.meta.dir, "fakes");
const RELEASE_USAGE = { error: "usage: beets_identify.py --release <mbid>|search <release_dir> <file>... --json" };

const MBID = "1b2c3d4e-5f60-4a7b-8c9d-0e1f2a3b4c5d"; // stub_releases.RELEASE_ID
const UNKNOWN = "99999999-0000-4000-8000-000000000000";

let tmp: string;
let release: string;

// Alpha and Beta are tracks of the stub release; Gamma is not; cover.jpg is
// not audio and is skipped.
const FILES = ["01 - Alpha.flac", "02 - Beta.mp3", "03 - Gamma.flac"];

beforeAll(() => {
  tmp = mkdtempSync(join(tmpdir(), "intake-shimrel-"));
  release = join(tmp, "Stub Artist - Stub Album");
  mkdirSync(release);
  for (const name of [...FILES, "cover.jpg"]) writeFileSync(join(release, name), "");
  writeFileSync(join(tmp, "outside.flac"), "");
  symlinkSync(join(tmp, "outside.flac"), join(release, "linked.flac"));
});

afterAll(() => {
  rmSync(tmp, { recursive: true, force: true });
});

type Stub = { pkg: "beets-1.6" | "beets-2.x"; api: "2.4" | null; label: string };
const SHAPES: Stub[] = [
  { pkg: "beets-1.6", api: null, label: "beets 1.6 (tag_album(items) 3-tuple)" },
  { pkg: "beets-2.x", api: "2.4", label: "beets 2.4-2.13 (plugins, tag_album(items) 3-tuple)" },
  { pkg: "beets-2.x", api: null, label: "beets 2.14 (plugins, Source in, Proposal out)" },
];

function env(stub: Stub | null, extra: Record<string, string> = {}): Record<string, string> {
  return {
    PATH: process.env.PATH ?? "",
    PYTHONDONTWRITEBYTECODE: "1",
    ...(stub ? { PYTHONPATH: join(STUBS, stub.pkg) } : {}),
    ...(stub?.api ? { STUB_BEETS_API: stub.api } : {}),
    ...extra,
  };
}

function runShim(args: string[], stub: Stub | null, extra: Record<string, string> = {}) {
  const proc = Bun.spawnSync(["python3", "-S", SHIM, ...args], { env: env(stub, extra), stdout: "pipe", stderr: "pipe" });
  const stdout = proc.stdout.toString();
  return { code: proc.exitCode, doc: JSON.parse(stdout), stdout, stderr: proc.stderr.toString() };
}

/** The stub release as release mode prints it for FILES. */
const BY_ID: MbRelease = {
  release_id: MBID,
  artist: "Stub Artíst", // the credit, not the artist
  album: "Stub Album",
  date: "2012-03",
  original_date: "2011-11-05",
  label: "Stub Label",
  catno: "STUB-1",
  country: "XE",
  media: "CD",
  albumdisambig: "stub edition",
  track_count: 3,
  artist_id: "a0000000-0000-4000-8000-000000000001",
  tracks: [
    {
      file: "01 - Alpha.flac",
      title: "Alpha",
      artist: "Stub Artíst feat. Stub Guest",
      disc: 1,
      track: 1,
      length: 241.5,
      track_id: "r0000000-0000-4000-8000-000000000001",
      release_track_id: "t0000000-0000-4000-8000-000000000001",
    },
    {
      file: "02 - Beta.mp3",
      title: "Beta",
      artist: "Stub Artist", // no credit on the track: the artist
      disc: 1,
      track: 2,
      length: 180,
      track_id: "r0000000-0000-4000-8000-000000000002",
      release_track_id: "t0000000-0000-4000-8000-000000000002",
    },
  ],
  unmatched_files: ["03 - Gamma.flac"],
  distance: 0.0312,
  alternatives: [],
};

/** A search candidate of the stubs, as the top release for Alpha and Beta. */
function searched(release_id: string, catno: string, distance: number): MbRelease {
  return {
    release_id,
    artist: "Stub Artist",
    album: "Stub Album",
    date: "2012",
    original_date: null,
    label: "Stub Label",
    catno,
    country: "XE",
    media: "Digital Media",
    albumdisambig: null,
    track_count: 2,
    artist_id: null,
    tracks: [1, 2].map((n) => ({
      file: FILES[n - 1]!,
      title: n === 1 ? "Alpha" : "Beta",
      artist: "Stub Artist",
      disc: 1,
      track: n,
      length: null,
      track_id: `${release_id}-r${n}`,
      release_track_id: `${release_id}-t${n}`,
    })),
    unmatched_files: [],
    distance,
    alternatives: [],
  };
}

const alt = (release_id: string, catno: string, distance: number) => ({
  release_id,
  distance,
  title: "Stub Album",
  date: "2012",
  country: "XE",
  format: "Digital Media",
  catno,
  track_count: 2,
});

describe.each(SHAPES)("$label", (stub) => {
  test("--release <mbid>: album fields, the matched files' tracks, the unmatched file", () => {
    const { code, doc, stderr } = runShim(["--release", MBID, release, ...FILES, "cover.jpg", "--json"], stub);
    expect(code).toBe(0);
    expect(doc).toEqual({ release: BY_ID });
    // Looked up by id through tag_album; beets' prints stay off stdout; the
    // socket timeout is set as in today's mode.
    expect(stderr).toContain(`stub beets: search_ids ['${MBID}']`);
    expect(stderr).toContain("stub beets: socket timeout 30.0");
  });

  test("an upper-case MBID is looked up lower-case", () => {
    const { code, doc } = runShim(["--release", MBID.toUpperCase(), release, ...FILES, "--json"], stub);
    expect(code).toBe(0);
    expect(doc.release.release_id).toBe(MBID);
  });

  test("an MBID MusicBrainz does not have: mb_release_not_found, exit 3", () => {
    const { code, stdout } = runShim(["--release", UNKNOWN, release, ...FILES, "--json"], stub);
    expect(code).toBe(3);
    expect(stdout).toBe('{"error": "mb_release_not_found"}\n');
  });
});

describe("--release search", () => {
  test("beets 2.14: the best MusicBrainz candidate plus 3 alternatives; Discogs candidates skipped", () => {
    const { code, doc } = runShim(["--release", "search", release, "01 - Alpha.flac", "02 - Beta.mp3", "--json"], SHAPES[2]!, {
      STUB_BEETS_PLUGINS: "musicbrainz,discogs",
    });
    expect(code).toBe(0);
    // The stub's order: mb-1 0.05, discogs 1234 0.08, mb-2 0.1, mb-3 0.15, mb-4 0.2, mb-5 0.25.
    expect(doc).toEqual({
      release: {
        ...searched("mb-1", "STUB-2", 0.05),
        alternatives: [alt("mb-2", "STUB-2", 0.1), alt("mb-3", "STUB-2", 0.15), alt("mb-4", "STUB-2", 0.2)],
      },
    });
  });

  test("beets 2.4: same through the items API", () => {
    const { code, doc } = runShim(["--release", "search", release, "01 - Alpha.flac", "02 - Beta.mp3", "--json"], SHAPES[1]!);
    expect(code).toBe(0);
    expect(doc.release.release_id).toBe("mb-1");
    expect(doc.release.alternatives.map((a: { release_id: string }) => a.release_id)).toEqual(["mb-2", "mb-3", "mb-4"]);
  });

  test("beets 1.6: alternatives up to 3; one candidate gives none", () => {
    const many = runShim(["--release", "search", release, "01 - Alpha.flac", "02 - Beta.mp3", "--json"], SHAPES[0]!, {
      STUB_BEETS_CANDIDATES: "5",
    });
    expect(many.code).toBe(0);
    expect(many.doc).toEqual({
      release: {
        ...searched("mb-16", "STUB-16", 0.0712),
        alternatives: [alt("mb-16-2", "STUB-16", 0.1712), alt("mb-16-3", "STUB-16", 0.2712), alt("mb-16-4", "STUB-16", 0.3712)],
      },
    });
    const one = runShim(["--release", "search", release, "01 - Alpha.flac", "02 - Beta.mp3", "--json"], SHAPES[0]!);
    expect(one.code).toBe(0);
    expect(one.doc).toEqual({ release: searched("mb-16", "STUB-16", 0.0712) });
  });

  test("no MusicBrainz candidate (beets 2.x without the musicbrainz plugin): mb_release_not_found", () => {
    for (const args of [["search"], [MBID]]) {
      const { code, doc } = runShim(["--release", ...args, release, ...FILES, "--json"], SHAPES[2]!, { STUB_BEETS_PLUGINS: "discogs" });
      expect(code).toBe(3);
      expect(doc).toEqual({ error: "mb_release_not_found" });
    }
  });
});

describe("bad invocations", () => {
  test("an MBID that is not a UUID: exit 2, before beets is imported", () => {
    for (const bad of ["not-a-uuid", "1234", "Search", `${MBID}x`, ` ${MBID}`, MBID.replaceAll("-", ""), "zb2c3d4e-5f60-4a7b-8c9d-0e1f2a3b4c5d"]) {
      for (const stub of [SHAPES[0]!, null]) {
        const { code, doc } = runShim(["--release", bad, release, ...FILES, "--json"], stub);
        expect(code).toBe(2);
        expect(doc).toEqual({ error: `bad_mbid: ${bad}` });
      }
    }
  });

  test("no value after --release, no release dir, no files: the release usage, exit 2", () => {
    for (const args of [["--release"], ["--release", MBID], ["--release", MBID, join(tmp, "missing"), ...FILES], ["--release", "search", release]]) {
      const { code, doc } = runShim([...args, "--json"], SHAPES[2]!);
      expect(code).toBe(2);
      expect(doc).toEqual(RELEASE_USAGE);
    }
  });

  test("the file checks of today's mode: escaping or missing files refused, exit 2", () => {
    for (const file of ["../outside.flac", join(release, "01 - Alpha.flac"), "linked.flac"]) {
      const { code, doc } = runShim(["--release", MBID, release, ...FILES, file, "--json"], null);
      expect(code).toBe(2);
      expect(doc).toEqual({ error: `file_outside_release_dir: ${file}` });
    }
    const { code, doc } = runShim(["--release", MBID, release, "04 - Missing.flac", "--json"], SHAPES[0]!);
    expect(code).toBe(2);
    expect(doc).toEqual({ error: "file_not_found: 04 - Missing.flac" });
  });

  test("beets missing: beets_unavailable, exit 3", () => {
    const { code, doc } = runShim(["--release", MBID, release, ...FILES, "--json"], null);
    expect(code).toBe(3);
    expect(doc).toEqual({ error: "beets_unavailable" });
  });

  test("an interactive plugin prompt gets EOF, as in today's mode", async () => {
    const proc = Bun.spawn(["python3", "-S", SHIM, "--release", MBID, release, ...FILES, "--json"], {
      env: env(SHAPES[2]!, { STUB_BEETS_PLUGINS: "prompt,musicbrainz" }),
      stdin: "pipe", // left open: a prompt reading the real stdin would hang
      stdout: "pipe",
      stderr: "pipe",
    });
    const timer = setTimeout(() => proc.kill(), 5000);
    const code = await proc.exited;
    clearTimeout(timer);
    expect(code).toBe(0);
    expect(JSON.parse(await new Response(proc.stdout).text())).toEqual({ release: BY_ID });
  });
});

// ---- the TS consumer --------------------------------------------------------

describe("subprocessShim().release", () => {
  const withStub = async <T>(stub: Stub, fn: () => Promise<T>): Promise<T> => {
    const prev = { PYTHONPATH: process.env.PYTHONPATH, PYTHONDONTWRITEBYTECODE: process.env.PYTHONDONTWRITEBYTECODE };
    process.env.PYTHONPATH = join(STUBS, stub.pkg);
    process.env.PYTHONDONTWRITEBYTECODE = "1";
    try {
      return await fn();
    } finally {
      for (const [k, v] of Object.entries(prev)) {
        if (v === undefined) delete process.env[k];
        else process.env[k] = v;
      }
    }
  };

  test("parses the real shim's release, not found and bad MBID replies", async () => {
    await withStub(SHAPES[2]!, async () => {
      const shim = subprocessShim(["python3", "-S", SHIM]);
      expect(await shim.release(release, FILES, MBID)).toEqual({ release: BY_ID });
      expect(await shim.release(release, FILES, UNKNOWN)).toEqual({ error: "mb_release_not_found" });
      expect(await shim.release(release, FILES, "nope")).toEqual({ error: "bad_mbid: nope" });
      const search = await shim.release(release, ["01 - Alpha.flac", "02 - Beta.mp3"], "search");
      expect("release" in search && search.release.alternatives.length).toBe(3);
    });
  });

  /** A /bin/sh fake shim with `body`. */
  function fake(name: string, body: string): string[] {
    const p = join(tmp, name);
    writeFileSync(p, body);
    return ["/bin/sh", p];
  }

  test("passes --release <id> <dir> <files>... --json, in that order", async () => {
    const args = join(tmp, "args.txt");
    const shim = fake("echo-args.sh", `printf '%s\\n' "$@" > '${args}'\necho '{"release": {"tracks": [], "unmatched_files": [], "alternatives": []}}'\n`);
    const r = await subprocessShim(shim).release(release, ["cd1/01 - A.flac", "02 - B.flac"], MBID);
    expect(r).toEqual({ release: { tracks: [], unmatched_files: [], alternatives: [] } as unknown as MbRelease });
    expect(await Bun.file(args).text()).toBe(["--release", MBID, release, "cd1/01 - A.flac", "02 - B.flac", "--json", ""].join("\n"));
  });

  test("errors map as for identify: shim_bad_output, shim_exit_<n>, shim_timeout, shim_unavailable", async () => {
    const files = ["01 - Alpha.flac"];
    for (const out of ['{"candidates": []}', '{"release": {"tracks": []}}', '{"release": null}', "not json"]) {
      expect(await subprocessShim(fake("bad.sh", `echo '${out}'\n`)).release(release, files, MBID)).toEqual({ error: "shim_bad_output" });
    }
    expect(await subprocessShim(fake("exit4.sh", "echo oops\nexit 4\n")).release(release, files, MBID)).toEqual({ error: "shim_exit_4" });
    expect(await subprocessShim(fake("slow.sh", "exec /bin/sleep 10\n"), 300).release(release, files, MBID)).toEqual({ error: "shim_timeout" });
    expect(await subprocessShim([join(tmp, "no-such-python")]).release(release, files, MBID)).toEqual({ error: "shim_unavailable" });
  });
});
