// Doc 03 v1.3 status summary fields (amendment 004 item 20), all additive:
// summary-level `placement_blocker` (no_collection, singles_slot,
// tier_reject, tier_unconfigured, naming_failed), `proposal.structure_slot`,
// `proposal.margin`, `cluster.confidence`, `quality {tier_eligible, issues,
// summary}`, `identification {status, source, artist, album, year, label,
// distance, issues}` and `review_signals`, derived at status time. Plus the
// sidecar record behind `no_collection`: `assign` and `propose` record
// `no_evidence` (doc 01). Fixture corpus and synthetic sidecars only.

import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import { mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { cmdScan, cmdStatus } from "../src/commands.ts";
import { cmdAssign } from "../src/commands-p2.ts";
import { cmdPropose } from "../src/commands-p3.ts";
import type { Providers } from "../src/providers.ts";
import { readSidecar, summarize } from "../src/sidecar.ts";
import { DEFAULT_SUMMARY_CONTEXT, qualitySummary, type SummaryContext } from "../src/summary.ts";
import type { FileRecord, Identification, Proposal, Sidecar, TagSnapshot } from "../src/types.ts";
import { setupCorpus, type Corpus } from "./helpers.ts";

const OPTS = {
  json: true, dryRun: false, force: false, filters: {}, all: false,
  collection: null, by: null, allResolved: false,
};
const OFFLINE: { providers: Providers } = { providers: { discogs: null, similar: null, shim: null } };
const GOLDEN: Record<string, Sidecar> = JSON.parse(
  readFileSync(join(import.meta.dir, "expected", "sidecars.json"), "utf8"),
);
const POLLEN_KEY = "downloads/Aes Dana [2012] Pollen (Ultimae Records; inre042)/.intake.json";
const TIERS: SummaryContext["tiers"] = {
  "music.hq": { root: "/library/music.hq", gate: "lossless-first", growth: "primary" },
  "music.uhq": { root: "/library/music.uhq", gate: "hires", growth: "active" },
};
const CTX: SummaryContext = { ...DEFAULT_SUMMARY_CONTEXT, tiers: TIERS };

/** Pollen's golden sidecar, changed by `edit`. */
function pollen(edit: (s: Sidecar) => void = () => {}): Sidecar {
  const s = structuredClone(GOLDEN[POLLEN_KEY]!);
  edit(s);
  return s;
}

function proposal(over: Partial<Proposal> = {}): Proposal {
  return {
    engine_version: "0.2.0",
    ranked: [{ collection: "[C1]", score: 0.9, evidence: { artist_prior: 0.9, label_prior: 0, similar_vote: 0, style_hint: 0 } }],
    target_collection: "[C1]",
    confidence: 0.9,
    margin: 0.9,
    target_path: "/library/music.hq/[C1]/[Releases]/X",
    structure_slot: "releases",
    assigned_by: "engine",
    alternates_shown: false,
    ...over,
  };
}

function identification(over: Partial<Identification> = {}): Identification {
  return {
    status: "fast_path", source: "discogs", release_id: "1", artist: "Aes Dana", album: "Pollen", year: "2012",
    label: "Ultimae Records", catno: "inre042", styles: [], genres: [], distance: null, grammar: null, candidates: null,
    identified_at: "2026-12-09T10:00:00+01:00", ...over,
  };
}

const TAGS: TagSnapshot = { albumartist: null, artist: null, album: null, title: null, tracknumber: null, disc: null, date: null };
function file(over: Partial<FileRecord>): FileRecord {
  return {
    path: "x.flac", audio_hash: "flacmd5:0", codec: "flac", lossless: true, sample_rate: 44100, bit_depth: 16,
    bitrate: null, duration: 1, tags: TAGS, ...over,
  };
}

describe("placement_blocker", () => {
  const blocker = (s: Sidecar, ctx = CTX) => summarize(s, "/x", ctx).placement_blocker;

  test("absent when nothing stops the root: no proposal yet, or a proposal with a target", () => {
    expect(blocker(pollen())).toBeUndefined();
    expect("placement_blocker" in summarize(pollen(), "/x", CTX)).toBe(false);
    expect(blocker(pollen((s) => { s.proposal = proposal(); s.status = "proposed"; }))).toBeUndefined();
  });

  test("no_collection: no proposal and the last engine assignment found no evidence", () => {
    expect(blocker(pollen((s) => { s.no_evidence = { at: "2026-12-09T10:00:00+01:00", by: "propose" }; }))).toBe("no_collection");
  });

  test("singles_slot, with or without a proposal", () => {
    expect(blocker(pollen((s) => { s.singles = true; }))).toBe("singles_slot");
    expect(blocker(pollen((s) => {
      s.singles = true;
      s.proposal = proposal({ target_path: null, structure_slot: "singles" });
    }))).toBe("singles_slot");
  });

  test("tier_reject, ahead of no_collection", () => {
    expect(blocker(pollen((s) => {
      s.quality.tier_eligible = "reject";
      s.no_evidence = { at: "2026-12-09T10:00:00+01:00", by: "assign" };
    }))).toBe("tier_reject");
  });

  test("tier_unconfigured only when the tiers are known", () => {
    const uhqOnly: SummaryContext = { ...CTX, tiers: { "music.uhq": TIERS!["music.uhq"]! } };
    expect(blocker(pollen(), uhqOnly)).toBe("tier_unconfigured");
    expect(blocker(pollen((s) => { s.proposal = proposal(); }), uhqOnly)).toBe("tier_unconfigured");
    expect(blocker(pollen(), DEFAULT_SUMMARY_CONTEXT)).toBeUndefined(); // tiers unknown
  });

  test("naming_failed: a proposal without a target and no artist or album", () => {
    const noName = pollen((s) => {
      s.cluster.album = null;
      s.proposal = proposal({ target_path: null, structure_slot: null });
    });
    expect(blocker(noName)).toBe("naming_failed");
    // Named by an album tag choice: a target can be built now (propose rebuilds it).
    noName.tag_choices = {
      made_at: "2026-12-09T10:00:00+01:00", by: "user", releases: { mb: null, discogs: null }, applied_at: null,
      changes: [{ path: null, field: "ALBUM", value: ["Pollen"], source: "user", expect: [] }],
    };
    expect(blocker(noName)).toBeUndefined();
    // Without a proposal the name may still come from identify: not a blocker yet.
    expect(blocker(pollen((s) => { s.cluster.album = null; }))).toBeUndefined();
  });

  test("never once the root reached the library or was rejected", () => {
    for (const status of ["placing", "placed", "gc_done", "rejected"] as const) {
      expect(blocker(pollen((s) => { s.status = status; s.quality.tier_eligible = "reject"; }))).toBeUndefined();
    }
  });
});

describe("review_signals", () => {
  const signals = (s: Sidecar, ctx = CTX) => summarize(s, "/x", ctx).review_signals;
  const flagged = (edit: (s: Sidecar) => void) => pollen((s) => { s.cluster.needs_review = true; edit(s); });

  test("[] when needs_review is false, whatever the sidecar holds", () => {
    expect(signals(pollen((s) => { s.cluster.confidence = 0.2; s.quality.tier_eligible = "reject"; }))).toEqual([]);
  });

  test("[] for a sticky flag whose reasons are gone", () => {
    expect(signals(flagged(() => {}))).toEqual([]);
  });

  test("each reason, in the documented order", () => {
    const s = flagged((x) => {
      x.files_changed = { at: "2026-12-09T10:00:00+01:00", added: ["05.flac"], removed: [] };
      x.cluster.confidence = 0.6;
      x.quality.tier_eligible = "reject";
      x.quality.issues = ["flac_md5_unset", "flac_decoder_missing", "archive_name_code_page_guessed:cp852"];
      x.identification = identification({ status: "unconfirmed" });
      x.proposal = proposal({ confidence: 0.5, margin: 0.1 });
    });
    expect(signals(s)).toEqual([
      "files_changed", "low_confidence", "tier_reject", "flac_decoder_missing", "archive_name_code_page_guessed",
      "identification_unconfirmed", "assign_low_confidence", "assign_low_margin",
    ]);
  });

  test("low_confidence follows the resolver threshold in the context", () => {
    const s = flagged((x) => { x.cluster.confidence = 0.85; });
    expect(signals(s)).toEqual([]);
    expect(signals(s, { ...CTX, thresholds: { resolved: 0.9, review: 0.5 } })).toEqual(["low_confidence"]);
  });

  test("singles until identified; a user proposal raises no assign signal", () => {
    expect(signals(flagged((x) => { x.singles = true; x.cluster.confidence = 0.7; }))).toEqual(["singles"]);
    expect(signals(flagged((x) => {
      x.singles = true;
      x.identification = identification({ status: "unidentified" });
      x.proposal = proposal({ assigned_by: "user", confidence: 0.1, margin: 0 });
    }))).toEqual(["unidentified"]);
  });

  test("a disc image: iso_needs_manual_unpack, not low_confidence or tier_reject", () => {
    const iso = structuredClone(GOLDEN["downloads/Ambient Collection (1997)/.intake.itk_2675d76c.json"]!);
    expect(signals(iso)).toEqual(["iso_needs_manual_unpack"]);
  });
});

describe("the other fields", () => {
  test("cluster.confidence, proposal.margin and structure_slot, as in the sidecar", () => {
    const s = summarize(pollen((x) => { x.proposal = proposal({ margin: 0.25, structure_slot: "artist" }); }), "/x", CTX);
    expect(s.cluster).toEqual({ albumartist: "Aes Dana", album: "Pollen", confidence: 0.93 });
    expect(s.proposal).toMatchObject({ margin: 0.25, structure_slot: "artist" });
  });

  test("identification in brief, issues [] when the sidecar has none; null without one", () => {
    expect(summarize(pollen(), "/x").identification).toBeNull();
    const s = summarize(pollen((x) => { x.identification = identification({ distance: 0.1 }); }), "/x");
    expect(s.identification).toEqual({
      status: "fast_path", source: "discogs", artist: "Aes Dana", album: "Pollen", year: "2012",
      label: "Ultimae Records", distance: 0.1, issues: [],
    });
    const withIssues = summarize(pollen((x) => { x.identification = identification({ issues: ["discogs_unreachable"] }); }), "/x");
    expect(withIssues.identification!.issues).toEqual(["discogs_unreachable"]);
  });

  test("quality {tier_eligible, issues, summary}", () => {
    expect(summarize(pollen(), "/x").quality).toEqual({ tier_eligible: "hq", issues: [], summary: "FLAC 16-bit/44.1 kHz" });
  });

  test("quality.summary lines", () => {
    const sc = (files: FileRecord[], issues: string[] = []) => pollen((s) => { s.files = files; s.quality.issues = issues; });
    expect(qualitySummary(sc([file({ bit_depth: 24, sample_rate: 96000 })]))).toBe("FLAC 24-bit/96 kHz");
    expect(qualitySummary(sc([file({}), file({ bit_depth: 24, sample_rate: 48000 })]))).toBe("FLAC 16–24-bit/44.1–48 kHz");
    expect(qualitySummary(sc([file({ codec: "mp3", lossless: false, bit_depth: null, bitrate: 128 })], ["below_lossy_tolerance"])))
      .toBe("MP3 128 kbps, below the lossy tolerance");
    expect(qualitySummary(sc([
      file({}), file({ codec: "mp3", lossless: false, bit_depth: null, bitrate: 320, quality_shadow: true }),
    ]))).toBe("FLAC 16-bit/44.1 kHz, 1 lower-quality copy");
    expect(qualitySummary(sc([file({}), file({ codec: "mp3", lossless: false, bit_depth: null, bitrate: 256 })])))
      .toBe("FLAC 16-bit/44.1 kHz + MP3 256 kbps");
    expect(qualitySummary(sc([file({ codec: "dsf", bit_depth: 1, sample_rate: 2822400 })]))).toBe("DSF 1-bit/2822.4 kHz");
    expect(qualitySummary(sc([]))).toBe("no audio files");
  });
});

// ---- on disk: status --json, and the no_evidence record ------------------------

describe("status --json and the no_evidence record", () => {
  let corpus: Corpus;
  const dirOf = (...seg: string[]) => join(corpus.income, ...seg);
  const SYNC24 = () => dirOf("downloads", "Sync24 [2024] Omnimotion Remixed");
  const OTT = () => dirOf("todo", "Ott - Blumenkraft (2003)");
  const BLUETECH = () => dirOf("todo", "Bluetech [2011] Cosmic Dubwise");
  const OLDSKOOL = () => dirOf("todo", "Oldskool - Demo Tape (1998)");
  const LOOSE = () => dirOf("slsk", "loose");
  const doc = (dir: string): Sidecar => readSidecar(join(dir, ".intake.json"))!;
  const raw = (dir: string) => readFileSync(join(dir, ".intake.json"), "utf8");
  const rows = () => cmdStatus([], OPTS).data!;
  const row = (dir: string) => rows().find((r) => r.root_path === dir)!;
  let genreMap: string;

  /** The fixture genre map without the named artists: they get no assignment evidence offline. */
  function dropArtists(names: string[]): void {
    const out: string[] = [];
    let skipping = false;
    for (const line of genreMap.split("\n")) {
      if (/^  \S/.test(line)) skipping = names.some((n) => line === `  ${n}:`);
      else if (!/^    /.test(line)) skipping = false;
      if (!skipping) out.push(line);
    }
    writeFileSync(join(corpus.rules, "genre-map.yaml"), out.join("\n"));
  }

  beforeAll(async () => {
    corpus = setupCorpus();
    delete process.env.DISCOGS_TOKEN;
    delete process.env.LASTFM_API_KEY;
    genreMap = readFileSync(join(corpus.rules, "genre-map.yaml"), "utf8");
    dropArtists(["Sync24", "Ott", "Bluetech"]);
    expect((await cmdScan([], { ...OPTS, all: true })).errors).toEqual([]);
  });

  afterAll(() => {
    rmSync(corpus.dir, { recursive: true, force: true });
  });

  test("after a scan: blockers and summaries from the corpus", () => {
    expect(row(OLDSKOOL()).placement_blocker).toBe("tier_reject");
    expect(row(OLDSKOOL()).quality.summary).toBe("MP3 128 kbps, below the lossy tolerance");
    expect(rows().filter((r) => r.root_path === LOOSE()).map((r) => r.placement_blocker)).toEqual(
      ["singles_slot", "singles_slot", "singles_slot", "singles_slot"],
    );
    expect(row(OTT()).placement_blocker).toBeUndefined(); // not proposed yet: nothing known
    expect(row(OTT()).quality.summary).toBe("FLAC 16-bit/44.1 kHz, 3 lower-quality copies");
    expect(row(OTT()).identification).toBeNull();
  });

  test("assign without evidence: E_NO_EVIDENCE, no_evidence recorded once, no_collection", async () => {
    const r = await cmdAssign([SYNC24()], OPTS, OFFLINE);
    expect(r.errors.map((e) => e.code)).toEqual(["E_NO_EVIDENCE"]);
    const sc = doc(SYNC24());
    expect(sc.proposal).toBeNull();
    expect(sc.no_evidence).toEqual({ at: expect.any(String), by: "assign" });
    expect(sc.history.at(-1)!.event).toBe("no_evidence");
    expect(row(SYNC24()).placement_blocker).toBe("no_collection");

    const before = raw(SYNC24());
    expect((await cmdAssign([SYNC24()], OPTS, OFFLINE)).errors.map((e) => e.code)).toEqual(["E_NO_EVIDENCE"]);
    expect(raw(SYNC24())).toBe(before); // a repeat finding writes nothing
  });

  test("a user assignment removes the record; the blocker goes with it", async () => {
    expect((await cmdAssign([SYNC24()], { ...OPTS, collection: "[Ambient]" }, OFFLINE)).errors).toEqual([]);
    expect(doc(SYNC24()).no_evidence).toBeUndefined();
    expect(row(SYNC24()).placement_blocker).toBeUndefined();
  });

  test("propose without evidence records it by propose; an engine proposal later removes it", async () => {
    const r = await cmdPropose([OTT()], { ...OPTS }, OFFLINE);
    expect(r.errors.map((e) => [e.code, e.msg])).toEqual([["E_NO_TARGET", "cannot propose: no assignment evidence"]]);
    expect(doc(OTT()).no_evidence).toEqual({ at: expect.any(String), by: "propose" });
    expect(row(OTT()).placement_blocker).toBe("no_collection");

    writeFileSync(join(corpus.rules, "genre-map.yaml"), genreMap); // Ott is known again
    expect((await cmdAssign([OTT()], OPTS, OFFLINE)).errors).toEqual([]);
    expect(doc(OTT()).proposal!.assigned_by).toBe("engine");
    expect(doc(OTT()).no_evidence).toBeUndefined();
    expect(row(OTT()).placement_blocker).toBeUndefined();
    dropArtists(["Sync24", "Ott", "Bluetech"]);
  });

  test("--dry-run records nothing", async () => {
    const before = raw(BLUETECH());
    const r = await cmdAssign([BLUETECH()], { ...OPTS, dryRun: true }, OFFLINE);
    expect(r.errors.map((e) => e.code)).toEqual(["E_NO_EVIDENCE"]);
    expect(raw(BLUETECH())).toBe(before);
  });

  test("tier_unconfigured from structure.yaml; a structure.yaml status cannot use never fails status", () => {
    const path = join(corpus.rules, "structure.yaml");
    const original = readFileSync(path, "utf8");
    try {
      writeFileSync(path, original.replace(/^  music\.uhq:.*$/m, ""));
      expect(row(SYNC24()).placement_blocker).toBe("tier_unconfigured");
      writeFileSync(path, "tiers: [unclosed\n");
      const r = cmdStatus([], OPTS);
      expect(r.errors).toEqual([]);
      expect(r.exitCode).toBe(0);
      expect(row(SYNC24()).placement_blocker).toBeUndefined(); // tiers unknown
      expect(row(OLDSKOOL()).placement_blocker).toBe("tier_reject");
    } finally {
      writeFileSync(path, original);
    }
  });

  test("a structure.yaml that cannot be read (a directory: EISDIR) never fails status", () => {
    const path = join(corpus.rules, "structure.yaml");
    const original = readFileSync(path, "utf8");
    rmSync(path);
    mkdirSync(path);
    try {
      const r = cmdStatus([], OPTS);
      expect(r.errors).toEqual([]);
      expect(r.exitCode).toBe(0);
      expect(r.data!.length).toBeGreaterThan(0);
      expect(row(SYNC24()).placement_blocker).toBeUndefined(); // tiers unknown
      expect(row(OLDSKOOL()).placement_blocker).toBe("tier_reject");
    } finally {
      rmSync(path, { recursive: true });
      writeFileSync(path, original);
    }
  });
});
