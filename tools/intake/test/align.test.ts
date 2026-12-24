// Track alignment (tag plan, "Track alignment"): Discogs tracklist <-> the
// release's files, by position when the counts match and every (disc, track)
// pairs up, else greedily by title skeleton and duration (±3 s); MusicBrainz
// from beets' mapping. Synthetic tracklists and files only.

import { expect, test } from "bun:test";
import * as A from "../src/align.ts";
import type { DiscogsTrack } from "../src/discogs.ts";
import type { MbReleaseTrack } from "../src/types.ts";

const track = (position: string, title: string, duration: string | null = null): DiscogsTrack => ({
  position, type: "track", title, duration, artists: [], sub_tracks: [],
});
const heading = (title: string): DiscogsTrack => ({
  position: "", type: "heading", title, duration: null, artists: [], sub_tracks: [],
});
const index = (position: string, title: string, subs: DiscogsTrack[]): DiscogsTrack => ({
  position, type: "index", title, duration: null, artists: [], sub_tracks: subs,
});
const file = (
  path: string, tracknumber: number | null, title: string | null, duration: number | null = null, disc: number | null = null,
): A.AlignFile => ({ path, duration, tags: { tracknumber, disc, title } });

/** path -> "disc:track position" of the paired track, or null. */
function pairs(r: A.TrackAlignment<A.AlignedDiscogsTrack>): Record<string, string | null> {
  const out: Record<string, string | null> = {};
  for (const [path, t] of r.tracks) out[path] = t === null ? null : `${t.disc}:${t.track} ${t.position}`;
  return out;
}
const keys = (tracklist: DiscogsTrack[]) => A.discogsTracks(tracklist).map((t) => `${t.disc}:${t.track} ${t.title}`);

// ---- positions -------------------------------------------------------------------

test("parsePosition: every numeric form", () => {
  expect(A.parsePosition("1")).toEqual({ kind: "number", disc: null, track: 1 });
  expect(A.parsePosition("01")).toEqual({ kind: "number", disc: null, track: 1 });
  expect(A.parsePosition(" 12 ")).toEqual({ kind: "number", disc: null, track: 12 });
  expect(A.parsePosition("1-3")).toEqual({ kind: "number", disc: 1, track: 3 });
  expect(A.parsePosition("2-05")).toEqual({ kind: "number", disc: 2, track: 5 });
  expect(A.parsePosition("1.1")).toEqual({ kind: "number", disc: 1, track: 1 });
  expect(A.parsePosition("CD2-05")).toEqual({ kind: "number", disc: 2, track: 5 });
  expect(A.parsePosition("cd1.3")).toEqual({ kind: "number", disc: 1, track: 3 });
  expect(A.parsePosition("DVD1-2")).toEqual({ kind: "number", disc: 1, track: 2 });
  expect(A.parsePosition("Disc 3 - 4")).toEqual({ kind: "number", disc: 3, track: 4 });
});

test("parsePosition: vinyl sides; anything else is null", () => {
  expect(A.parsePosition("A1")).toEqual({ kind: "side", side: "A" });
  expect(A.parsePosition("B2")).toEqual({ kind: "side", side: "B" });
  expect(A.parsePosition("A")).toEqual({ kind: "side", side: "A" });
  expect(A.parsePosition("B2a")).toEqual({ kind: "side", side: "B" });
  expect(A.parsePosition("C1.b")).toEqual({ kind: "side", side: "C" });
  for (const p of ["", "3a", "3.a", "Video", "CD", "AA1", "1-2-3"]) expect(A.parsePosition(p)).toBeNull();
});

test("parseDuration: m:ss and h:mm:ss in seconds, else null", () => {
  expect(A.parseDuration("4:05")).toBe(245);
  expect(A.parseDuration("0:59")).toBe(59);
  expect(A.parseDuration("1:02:03")).toBe(3723);
  expect(A.parseDuration("")).toBeNull();
  expect(A.parseDuration(null)).toBeNull();
  expect(A.parseDuration("4:5x")).toBeNull();
});

test("discogsTracks: plain, disc-track and CD positions keep their numbers", () => {
  expect(keys([track("1", "One"), track("02", "Two"), track("3", "Three")])).toEqual(["1:1 One", "1:2 Two", "1:3 Three"]);
  expect(keys([track("1-1", "One"), track("1-2", "Two"), track("2-1", "Three")])).toEqual(["1:1 One", "1:2 Two", "2:1 Three"]);
  expect(keys([track("CD1-01", "One"), track("CD2-01", "Two"), track("CD2-02", "Three")]))
    .toEqual(["1:1 One", "2:1 Two", "2:2 Three"]);
  expect(keys([track("1.1", "One"), track("1.2", "Two"), track("2.1", "Three")])).toEqual(["1:1 One", "1:2 Two", "2:1 Three"]);
});

test("discogsTracks: vinyl sides are numbered in order across the release, multi-LP sides on disc 1 too", () => {
  expect(keys([track("A1", "a1"), track("A2", "a2"), track("B1", "b1")])).toEqual(["1:1 a1", "1:2 a2", "1:3 b1"]);
  expect(keys([track("A1", "a1"), track("B1", "b1"), track("B2", "b2"), track("C1", "c1"), track("D1", "d1"), track("D2", "d2")]))
    .toEqual(["1:1 a1", "1:2 b1", "1:3 b2", "1:4 c1", "1:5 d1", "1:6 d2"]);
  expect(keys([track("A", "side a"), track("B", "side b")])).toEqual(["1:1 side a", "1:2 side b"]);
});

test("discogsTracks: heading rows are skipped", () => {
  const list = [heading("Disc One"), track("1-1", "One"), track("1-2", "Two"), heading("Disc Two"), track("2-1", "Three")];
  expect(keys(list)).toEqual(["1:1 One", "1:2 Two", "2:1 Three"]);
});

test("discogsTracks: an index track's sub-tracks count as tracks, the index row does not", () => {
  const letters = [track("1", "One"), index("2", "Suite", [track("2a", "Part A"), track("2b", "Part B")]), track("3", "Three")];
  expect(keys(letters)).toEqual(["1:1 One", "1:2 Part A", "1:3 Part B", "1:4 Three"]);
  // `2.1` under an index numbers the sub-track: not disc 2.
  const dotted = [track("1", "One"), index("2", "Suite", [track("2.1", "Part A"), track("2.2", "Part B")])];
  expect(keys(dotted)).toEqual(["1:1 One", "1:2 Part A", "1:3 Part B"]);
  // The index row's disc carries to its sub-tracks.
  const onDisc2 = [track("1-1", "One"), track("2-1", "Two"), index("2-2", "Suite", [track("2-2a", "Part A"), track("2-2b", "Part B")])];
  expect(keys(onDisc2)).toEqual(["1:1 One", "2:1 Two", "2:2 Part A", "2:3 Part B"]);
});

// ---- Discogs alignment ----------------------------------------------------------

test("full by position: counts match and every (disc, track) pairs up, whatever the titles", () => {
  const files = [file("01 a.flac", 1, "First"), file("02 b.flac", 2, "Second"), file("03 c.flac", 3, "Something Else")];
  const r = A.alignDiscogs(files, [track("1", "First Track"), track("2", "Second Track"), track("3", "Third Track")]);
  expect(r.alignment).toBe("full");
  expect(pairs(r)).toEqual({ "01 a.flac": "1:1 1", "02 b.flac": "1:2 2", "03 c.flac": "1:3 3" });
});

test("full by position: disc tags against CD positions; vinyl sides against 1..n", () => {
  const discs = [file("a.flac", 1, "x", null, 1), file("b.flac", 2, "y", null, 1), file("c.flac", 1, "z", null, 2)];
  const r = A.alignDiscogs(discs, [track("CD1-1", "One"), track("CD1-2", "Two"), track("CD2-1", "Three")]);
  expect(r.alignment).toBe("full");
  expect(pairs(r)).toEqual({ "a.flac": "1:1 CD1-1", "b.flac": "1:2 CD1-2", "c.flac": "2:1 CD2-1" });
  const vinyl = [file("1.flac", 1, null), file("2.flac", 2, null), file("3.flac", 3, null), file("4.flac", 4, null)];
  const v = A.alignDiscogs(vinyl, [track("A1", "a"), track("A2", "b"), track("B1", "c"), track("B2", "d")]);
  expect(v.alignment).toBe("full");
  expect(pairs(v)).toEqual({ "1.flac": "1:1 A1", "2.flac": "1:2 A2", "3.flac": "1:3 B1", "4.flac": "1:4 B2" });
});

test("disc subdirs: without disc and track tags, the cd dir and the leading number in the name", () => {
  const files = [
    file("CD1/01 First.flac", null, null), file("CD1/02 Second.flac", null, null),
    file("cd2/01 - Third.flac", null, null), file("cd2/02 Fourth.flac", null, null),
  ];
  const r = A.alignDiscogs(files, [track("1-1", "First"), track("1-2", "Second"), track("2-1", "Third"), track("2-2", "Fourth")]);
  expect(r.alignment).toBe("full");
  expect(pairs(r)).toEqual({
    "CD1/01 First.flac": "1:1 1-1", "CD1/02 Second.flac": "1:2 1-2",
    "cd2/01 - Third.flac": "2:1 2-1", "cd2/02 Fourth.flac": "2:2 2-2",
  });
});

test("the disc in the track number (101, 201) is decoded when no file has a disc tag", () => {
  const files = [file("a.flac", 101, null), file("b.flac", 102, null), file("c.flac", 201, null)];
  const r = A.alignDiscogs(files, [track("1-1", "One"), track("1-2", "Two"), track("2-1", "Three")]);
  expect(r.alignment).toBe("full");
  expect(pairs(r)).toEqual({ "a.flac": "1:1 1-1", "b.flac": "1:2 1-2", "c.flac": "2:1 2-1" });
});

test("files with one disc per LP miss the position match and are aligned by title", () => {
  const files = [
    file("1-1.flac", 1, "Alpha Song", null, 1), file("1-2.flac", 2, "Beta Song", null, 1),
    file("2-1.flac", 1, "Gamma Song", null, 2), file("2-2.flac", 2, "Delta Song", null, 2),
  ];
  const r = A.alignDiscogs(files, [track("A1", "Alpha Song"), track("B1", "Beta Song"), track("C1", "Gamma Song"), track("D1", "Delta Song")]);
  expect(r.alignment).toBe("full");
  expect(pairs(r)).toEqual({ "1-1.flac": "1:1 A1", "1-2.flac": "1:2 B1", "2-1.flac": "1:3 C1", "2-2.flac": "1:4 D1" });
});

test("a count mismatch is never full: matched by title, the rest unpaired", () => {
  const list = [track("1", "Alpha Song"), track("2", "Beta Song"), track("3", "Gamma Song"), track("4", "Bonus Song")];
  const fewer = A.alignDiscogs([file("1.flac", 1, "Alpha Song"), file("2.flac", 2, "Beta Song"), file("3.flac", 3, "Gamma Song")], list);
  expect(fewer.alignment).toBe("partial");
  expect(pairs(fewer)).toEqual({ "1.flac": "1:1 1", "2.flac": "1:2 2", "3.flac": "1:3 3" });
  const more = A.alignDiscogs([
    file("1.flac", 1, "Alpha Song"), file("2.flac", 2, "Beta Song"), file("3.flac", 3, "Hidden Extra"), file("4.flac", 4, "Gamma Song"),
  ], list.slice(0, 3));
  expect(more.alignment).toBe("partial");
  expect(pairs(more)).toEqual({ "1.flac": "1:1 1", "2.flac": "1:2 2", "3.flac": null, "4.flac": "1:3 3" });
});

test("greedy: titles by skeleton, an added mix name still matches; the file name stands in for a missing title", () => {
  const files = [
    file("x.flac", null, "Track Name (Original Mix)"), file("y.flac", null, "DONT STOP"), file("03 - Example Tune.flac", null, null),
  ];
  const r = A.alignDiscogs(files, [track("1", "Don’t Stop"), track("2", "Track Name"), track("3", "Example Tune")]);
  expect(r.alignment).toBe("full");
  expect(pairs(r)).toEqual({ "x.flac": "1:2 2", "y.flac": "1:1 1", "03 - Example Tune.flac": "1:3 3" });
});

test("durations: a pair needs ±3 s where both are known, and the closer one wins a title tie", () => {
  const list = [track("1", "Untitled", "3:00"), track("2", "Untitled", "5:00")];
  const far = A.alignDiscogs([file("a.flac", null, "Untitled", 299), file("b.flac", null, "Untitled", 181)], list);
  expect(pairs(far)).toEqual({ "a.flac": "1:2 2", "b.flac": "1:1 1" });
  expect(far.alignment).toBe("full");
  const near = [track("1", "Intro", "3:00"), track("2", "Intro", "3:02")];
  const tie = A.alignDiscogs([file("x.flac", null, "Intro", 182.5), file("y.flac", null, "Intro", 180.2)], near);
  expect(pairs(tie)).toEqual({ "x.flac": "1:2 2", "y.flac": "1:1 1" });
  const out = A.alignDiscogs([file("z.flac", null, "Untitled", 190)], [track("1", "Untitled", "3:00")]);
  expect(out.alignment).toBe("none");
  expect(pairs(out)).toEqual({ "z.flac": null });
  // No Discogs duration: the title alone decides.
  const noDur = A.alignDiscogs([file("z.flac", null, "Untitled", 190)], [track("1", "Untitled")]);
  expect(noDur.alignment).toBe("full");
});

test("partial and none", () => {
  const list = [track("1", "Alpha Song"), track("2", "Beta Song"), track("3", "Gamma Song")];
  const partial = A.alignDiscogs(
    [file("a.flac", null, "Alpha Song"), file("b.flac", null, "Beta Song"), file("c.flac", null, "Completely Different")], list,
  );
  expect(partial.alignment).toBe("partial");
  expect(pairs(partial)).toEqual({ "a.flac": "1:1 1", "b.flac": "1:2 2", "c.flac": null });
  const none = A.alignDiscogs([file("a.flac", null, "Nothing Alike"), file("b.flac", null, "Other Words")], list);
  expect(none.alignment).toBe("none");
  expect(pairs(none)).toEqual({ "a.flac": null, "b.flac": null });
  expect(A.alignDiscogs([], list).alignment).toBe("none");
  expect(A.alignDiscogs([file("a.flac", 1, "Alpha Song")], []).alignment).toBe("none");
});

test("titleSimilarity: equal skeletons 1, added words 0.9, bigram Dice otherwise, empty 0", () => {
  expect(A.titleSimilarity("Don't Stop", "DONT STOP")).toBe(1);
  expect(A.titleSimilarity("Title", "Title (Original Mix)")).toBe(0.9);
  expect(A.titleSimilarity("Tradition", "Traditon")).toBeGreaterThan(A.MIN_TITLE_SIMILARITY);
  expect(A.titleSimilarity("Alpha Song", "Gamma Tune")).toBeLessThan(A.MIN_TITLE_SIMILARITY);
  expect(A.titleSimilarity("", "Title")).toBe(0);
  expect(A.titleSimilarity("...", "...")).toBe(0);
});

// ---- MusicBrainz -------------------------------------------------------------------

const mbTrack = (file: string, track: number): MbReleaseTrack => ({
  file, title: `Title ${track}`, artist: "Example Artist", disc: 1, track, length: 200, track_id: null, release_track_id: null,
});

test("alignMb: beets' mapping as the same shape; unmatched files map to null", () => {
  const full = A.alignMb({ tracks: [mbTrack("01.flac", 1), mbTrack("02.flac", 2)], unmatched_files: [], track_count: 2 });
  expect(full.alignment).toBe("full");
  expect([...full.tracks.keys()]).toEqual(["01.flac", "02.flac"]);
  expect(full.tracks.get("02.flac")?.track).toBe(2);

  const partial = A.alignMb({ tracks: [mbTrack("01.flac", 1)], unmatched_files: ["bonus.flac"], track_count: 1 });
  expect(partial.alignment).toBe("partial");
  expect(partial.tracks.get("bonus.flac")).toBeNull();

  // Every file matched, but the release has a track no file has.
  expect(A.alignMb({ tracks: [mbTrack("01.flac", 1)], unmatched_files: [], track_count: 2 }).alignment).toBe("partial");
  // track_count unknown: judged by the files.
  expect(A.alignMb({ tracks: [mbTrack("01.flac", 1)], unmatched_files: [], track_count: null }).alignment).toBe("full");
  expect(A.alignMb({ tracks: [], unmatched_files: ["a.flac"], track_count: 3 }).alignment).toBe("none");
});

test("alignMb: `paths` sets the files and their order; a file beets did not report maps to null", () => {
  const r = A.alignMb(
    { tracks: [mbTrack("02.flac", 2), mbTrack("01.flac", 1)], unmatched_files: [], track_count: 2 },
    ["01.flac", "02.flac", "03.flac"],
  );
  expect([...r.tracks.keys()]).toEqual(["01.flac", "02.flac", "03.flac"]);
  expect(r.tracks.get("01.flac")?.track).toBe(1);
  expect(r.tracks.get("03.flac")).toBeNull();
  expect(r.alignment).toBe("partial");
});
