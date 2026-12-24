// Hint engine (tag plan step 6, "Hint rules: the no-worsening rule"): every
// aspect judged on its own (presence, text, diacritics, case, punctuation,
// typography, date), worse if any is worse; numbers numerically; lists
// element by element; the ID3v2.3 "/" join; placeholders and equal values
// give no row (null); agreement; and what "apply all better" takes.
// Synthetic values only.

import { expect, test } from "bun:test";
import * as H from "../src/hints.ts";
import type { TagField } from "../src/tagio.ts";

type Row = [field: TagField, current: string[], candidate: string[], hint: H.Hint, reasons: H.Reason[]];

/** Each row's judge result is {hint, reasons}. */
function table(rows: Row[], ctx?: H.JudgeContext): void {
  for (const [field, current, candidate, hint, reasons] of rows) {
    expect({ field, current, candidate, ...H.judge(field, current, candidate, ctx) })
      .toEqual({ field, current, candidate, hint, reasons });
  }
}

const T = (c: string, v: string, hint: H.Hint, reasons: H.Reason[]): Row => ["TITLE", [c], [v], hint, reasons];

// ---- one aspect at a time --------------------------------------------------------

test("presence: an empty current value is filled", () => {
  table([
    ["TITLE", [], ["Example Title"], "better", ["fills"]],
    ["TITLE", [""], ["Example Title"], "better", ["fills"]],
    ["ALBUMARTIST", ["  "], ["Example Artist"], "better", ["fills"]],
    ["DATE", [], ["2004"], "better", ["fills"]],
  ]);
});

test("text: words added are neutral, words removed worse, anything else different", () => {
  table([
    T("Example Title", "Example Title (Original Mix)", "neutral", ["adds_text"]),
    T("Example Title", "Example Title feat. Guest", "neutral", ["adds_text"]),
    T("Example (Remix)", "Example (Extended Remix)", "neutral", ["adds_text"]),
    T("Example Title (Original Mix)", "Example Title", "worse", ["removes_text"]),
    T("Example Song", "Other Song", "different", ["substantive"]),
    T("Example Remix", "Example Remixed", "different", ["substantive"]),
  ]);
});

test("diacritics: restored better, dropped worse, changed neutral; a drop wins", () => {
  table([
    T("Cafe Del Mar", "Café Del Mar", "better", ["restores_diacritics"]),
    T("Café Del Mar", "Cafe Del Mar", "worse", ["drops_diacritics"]),
    T("Café", "Cafè", "neutral", ["swaps_diacritics"]),
    ["ARTIST", ["Åpìs"], ["Apís"], "worse", ["drops_diacritics"]],
    ["ARTIST", ["Apis"], ["Åpìs"], "better", ["restores_diacritics"]],
  ]);
});

test("case: flat to mixed better, mixed to flat worse, otherwise stylised (neutral)", () => {
  table([
    T("example title", "Example Title", "better", ["fixes_case"]),
    T("EXAMPLE TITLE", "Example Title", "better", ["fixes_case"]),
    T("Example Title", "EXAMPLE TITLE", "worse", ["flattens_case"]),
    T("Example Title", "example title", "worse", ["flattens_case"]),
    T("Example title", "Example Title", "neutral", ["stylised_casing"]),
    T("EXAMPLE", "example", "neutral", ["stylised_casing"]),
  ]);
});

test("punctuation: added better, dropped worse, moved or replaced in place neutral", () => {
  table([
    T("Dont Stop", "Don't Stop", "better", ["adds_punctuation"]),
    T("Example Title Remix", "Example Title (Remix)", "better", ["adds_punctuation"]),
    T("Don't Stop", "Dont Stop", "worse", ["drops_punctuation"]),
    T("Example (Remix)", "Example [Remix]", "neutral", ["moves_punctuation"]),
    T("Example.Title", "Example Title.", "neutral", ["moves_punctuation"]),
    T("Example (Remix)", "Example - Remix", "worse", ["drops_punctuation"]),
  ]);
});

test("typography and whitespace: neutral", () => {
  table([
    T("Don't Stop", "Don’t Stop", "neutral", ["typography"]),
    T("Don’t Stop", "Don't Stop", "neutral", ["typography"]),
    T("Part 1 - Part 2", "Part 1 – Part 2", "neutral", ["typography"]),
    T("Wait...", "Wait…", "neutral", ["typography"]),
    T('"Quoted"', "“Quoted”", "neutral", ["typography"]),
    T("Example Title ", "Example Title", "neutral", ["whitespace"]),
    T("Example  Title", "Example Title", "neutral", ["whitespace"]),
    T("ﬁne", "fine", "neutral", ["typography"]),
  ]);
});

test("date: more precise better, less precise worse, same date neutral, another date different", () => {
  table([
    ["DATE", ["2004"], ["2004-05-01"], "better", ["more_precise"]],
    ["DATE", ["2004-05"], ["2004-05-01"], "better", ["more_precise"]],
    ["DATE", ["2004-05-01"], ["2004"], "worse", ["less_precise"]],
    ["DATE", ["2004-05-01"], ["2004-05"], "worse", ["less_precise"]],
    ["DATE", ["2004-5-1"], ["2004-05-01"], "neutral", ["date_format"]],
    ["DATE", ["2004"], ["2004-00-00"], "neutral", ["date_format"]],
    ["DATE", ["2004"], ["2005"], "different", ["date_change"]],
    ["DATE", ["2004-05"], ["2004-06-01"], "different", ["date_change"]],
    ["DATE", ["unknown"], ["2004"], "different", ["date_change"]],
  ]);
});

test("TRACKNUMBER and DISCNUMBER compare numerically", () => {
  for (const [c, v] of [["01", "1"], ["1/12", "1"], ["1", "01/12"], [" 3 ", "3"]]) {
    expect(H.judge("TRACKNUMBER", [c!], [v!])).toBeNull();
    expect(H.judge("DISCNUMBER", [c!], [v!])).toBeNull();
  }
  table([
    ["TRACKNUMBER", ["2"], ["3"], "different", ["number_change"]],
    ["TRACKNUMBER", ["02/12"], ["3"], "different", ["number_change"]],
    ["TRACKNUMBER", ["A1"], ["1"], "different", ["number_change"]],
    ["TRACKNUMBER", [], ["3"], "better", ["fills"]],
    ["DISCNUMBER", ["1"], ["2"], "different", ["number_change"]],
  ]);
});

test("ID fields: fills, or a change that is never better", () => {
  table([
    ["MUSICBRAINZ_ALBUMID", [], ["00000000-0000-4000-8000-000000000001"], "better", ["fills"]],
    ["MUSICBRAINZ_TRACKID", ["00000000-0000-4000-8000-000000000001"], ["00000000-0000-4000-8000-000000000002"], "different", ["id_change"]],
    ["DISCOGS_RELEASE_ID", ["111"], ["222"], "different", ["id_change"]],
  ]);
  expect(H.judge("DISCOGS_RELEASE_ID", ["111"], ["111"])).toBeNull();
});

test("lists: element by element when the lengths match, else different", () => {
  table([
    ["ARTIST", ["Example A", "Example B"], ["Example A & Example B"], "different", ["list_length"]],
    ["ARTIST", ["Example A & Example B"], ["Example A", "Example B"], "different", ["list_length"]],
    ["ARTIST", ["Example A", "Example B"], ["Example Á", "Example B"], "better", ["restores_diacritics"]],
    ["ARTIST", ["Example A", "Example B"], ["Example Á", "EXAMPLE B"], "worse", ["restores_diacritics", "flattens_case"]],
    ["ARTIST", ["Example A", "Other"], ["Example Á", "Different"], "different", ["substantive", "restores_diacritics"]],
  ]);
});

test("ID3v2.3: a single value equal to the entries joined with / is neutral id3v23_join; not in other formats", () => {
  table([["ARTIST", ["Example A/Example B"], ["Example A", "Example B"], "neutral", ["id3v23_join"]]], { id3v23: true });
  table([["ARTIST", ["Example A/Example B"], ["Example A", "Example B"], "different", ["list_length"]]]);
  table([["ARTIST", ["Example A/Example B"], ["Example A", "Example B"], "different", ["list_length"]]], { id3v23: false });
  table([["ARTIST", ["Example A / Example B"], ["Example A", "Example B"], "different", ["list_length"]]], { id3v23: true });
  // A real single value with a slash still compares as text.
  table([["ARTIST", ["AB/CD"], ["Ab/Cd"], "better", ["fixes_case"]]], { id3v23: true });
});

test("equal values (after NFC; numbers numerically) give no row", () => {
  expect(H.judge("TITLE", ["Example Title"], ["Example Title"])).toBeNull();
  expect(H.judge("TITLE", ["Café"], ["Café"])).toBeNull();
  expect(H.judge("ARTIST", ["Example A", "Example B"], ["Example A", "Example B"])).toBeNull();
  expect(H.judge("TITLE", ["Example Title", ""], ["Example Title"])).toBeNull();
});

test("placeholders give no row: a no-label credit, catno none, empty after cleanup", () => {
  expect(H.judge("LABEL", ["Example Label"], ["Not On Label (Example Artist Self-released)"])).toBeNull();
  expect(H.judge("LABEL", [], ["Self-Released"])).toBeNull();
  expect(H.judge("CATALOGNUMBER", ["EX001"], ["none"])).toBeNull();
  expect(H.judge("CATALOGNUMBER", [], ["None"])).toBeNull();
  expect(H.judge("TITLE", ["Example"], [""])).toBeNull();
  expect(H.judge("TITLE", ["Example"], ["   "])).toBeNull();
  expect(H.judge("TITLE", ["Example"], [])).toBeNull();
  expect(H.judge("ALBUM", [], [])).toBeNull();
  // A placeholder entry of a list is dropped; the rest is the value.
  expect(H.candidateValue("LABEL", ["Example Label", "Not On Label"])).toEqual(["Example Label"]);
  table([["LABEL", [], ["Example Label", "Not On Label"], "better", ["fills"]]]);
});

// ---- the plan's compound cases --------------------------------------------------------

test("compound cases: worse wins over better", () => {
  table([
    T("Dont Stop Me Now", "DON'T STOP ME NOW", "worse", ["flattens_case", "adds_punctuation"]),
    T("Cafe Del Mar", "CAFÉ DEL MAR", "worse", ["restores_diacritics", "flattens_case"]),
    T("Cafe Del Mar (Radio Edit)", "Café Del Mar", "worse", ["removes_text", "restores_diacritics"]),
    T("Example Title", "EXAMPLE TITLE (Remix)", "worse", ["adds_text", "flattens_case"]),
  ]);
});

test("compound cases: better and neutral", () => {
  table([
    T("Title Remix", "Title (Remix)", "better", ["adds_punctuation"]),
    T("Title", "Title (Original Mix)", "neutral", ["adds_text"]),
    ["DATE", ["2004"], ["2004-05-01"], "better", ["more_precise"]],
    ["DATE", ["2004-05-01"], ["2004"], "worse", ["less_precise"]],
    T("Don't Stop", "Don’t Stop", "neutral", ["typography"]),
    // The added words' own brackets are not counted as added punctuation.
    T("Dont Stop", "Don't Stop (Remix)", "better", ["adds_text", "adds_punctuation"]),
    T("Cafe Del Mar", "Café Del Mar (Original Mix)", "better", ["adds_text", "restores_diacritics"]),
    T("Dont Stop - Live", "Don’t Stop – Live", "better", ["adds_punctuation", "typography"]),
  ]);
});

test("combineJudgements and hintOf: worse, then different, then better, then neutral", () => {
  expect(H.hintOf(["fills", "drops_diacritics"])).toBe("worse");
  expect(H.hintOf(["substantive", "restores_diacritics"])).toBe("different");
  expect(H.hintOf(["adds_text", "restores_diacritics"])).toBe("better");
  expect(H.hintOf(["typography", "adds_text"])).toBe("neutral");
  expect(H.combineJudgements([null, null])).toBeNull();
  expect(H.combineJudgements([
    { hint: "better", reasons: ["fills"] }, null, { hint: "worse", reasons: ["flattens_case", "fills"] },
  ])).toEqual({ hint: "worse", reasons: ["fills", "flattens_case"] });
});

// ---- agreement ---------------------------------------------------------------------------

test("agreement: every source with the same value (after NFC); hints unchanged", () => {
  const rows = [
    { source: "mb" as const, value: ["Åpìs"], hint: "better" as const, reasons: ["restores_diacritics" as const] },
    { source: "discogs" as const, value: ["APIS"], hint: "neutral" as const, reasons: ["stylised_casing" as const] },
    { source: "canonical" as const, value: ["Åpìs"], hint: "better" as const, reasons: ["restores_diacritics" as const] },
  ];
  const out = H.withAgreement("ARTIST", rows);
  expect(out.map((r) => [r.source, r.agree, r.hint])).toEqual([
    ["mb", ["mb", "canonical"], "better"],
    ["discogs", ["discogs"], "neutral"],
    ["canonical", ["canonical", "mb"], "better"],
  ]);
  const numbers = H.withAgreement("TRACKNUMBER", [
    { source: "mb" as const, value: ["01"] }, { source: "discogs" as const, value: ["1/10"] },
  ]);
  expect(numbers.map((r) => r.agree)).toEqual([["mb", "discogs"], ["discogs", "mb"]]);
});

test("fixes_case (amendment 004 Q7 a): better only when two sources give the value, else neutral; the reason stays", () => {
  expect(H.FIXES_CASE_MIN_AGREE).toBe(2);
  expect(H.hintOf(["fixes_case"])).toBe("better"); // judge knows no agreement
  expect(H.hintOf(["fixes_case"], 1)).toBe("neutral");
  expect(H.hintOf(["fixes_case"], 2)).toBe("better");
  expect(H.hintOf(["restores_diacritics", "fixes_case"], 1)).toBe("better"); // better in another aspect
  expect(H.hintOf(["fixes_case", "drops_punctuation"], 1)).toBe("worse");
  const cand = (source: H.CandidateSource, value: string): H.Candidate => {
    const j = H.judge("ARTIST", ["ABBA"], [value])!;
    return { source, value: [value], hint: j.hint, reasons: j.reasons };
  };
  // One source: neutral.
  expect(H.agreedCandidates("ARTIST", [cand("mb", "Abba")]).map((c) => [c.source, c.hint, c.reasons, c.agree])).toEqual([
    ["mb", "neutral", ["fixes_case"], ["mb"]],
  ]);
  // MusicBrainz and Discogs agree: better; a third spelling from one source stays neutral.
  expect(H.agreedCandidates("ARTIST", [cand("mb", "Abba"), cand("discogs", "Abba"), cand("canonical", "AbBa")]).map((c) => [c.source, c.hint])).toEqual([
    ["mb", "better"], ["discogs", "better"], ["canonical", "neutral"],
  ]);
  // Apply-all follows the hint: one source's case fix is not taken, two sources' is.
  const rows = (cands: H.Candidate[]) => H.agreedCandidates("TITLE", cands).map((c) => ({ ...c, path: "01.flac", field: "TITLE" as TagField }));
  const title = (source: H.CandidateSource, value: string): H.Candidate => {
    const j = H.judge("TITLE", ["EXAMPLE TITLE"], [value])!;
    return { source, value: [value], hint: j.hint, reasons: j.reasons };
  };
  expect(H.selectAllBetter(rows([title("mb", "Example Title")])).changes).toEqual([]);
  expect(brief(H.selectAllBetter(rows([title("mb", "Example Title"), title("discogs", "Example Title")])).changes)).toEqual([
    "01.flac TITLE mb Example Title",
  ]);
});

// ---- apply-all ---------------------------------------------------------------------------

function row(
  path: string | null, field: TagField, source: H.CandidateSource, current: string[], value: string[], ctx?: H.JudgeContext,
): H.FieldRow {
  const j = H.judge(field, current, value, ctx);
  if (j === null) throw new Error(`no row: ${field} ${current} -> ${value}`);
  return { path, field, source, value, hint: j.hint, reasons: j.reasons };
}
const brief = (rows: H.FieldRow[]) => rows.map((r) => `${r.path ?? "album"} ${r.field} ${r.source} ${r.value.join("|")}`);
const skips = (rows: (H.FieldRow & { reason: string })[]) => rows.map((r) => `${r.path ?? "album"} ${r.field} ${r.source} ${r.reason}`);

test("apply-all takes only better rows", () => {
  const rows = [
    row("01.flac", "TITLE", "discogs", ["Dont Stop"], ["Don't Stop"]), // better
    row("02.flac", "TITLE", "mb", ["Example"], ["Example (Original Mix)"]), // neutral
    row("03.flac", "TITLE", "mb", ["Example Title"], ["EXAMPLE TITLE"]), // worse
    row(null, "ALBUM", "discogs", ["Example Album"], ["Other Album"]), // different
    row(null, "DATE", "mb", ["2004"], ["2004-05-01"]), // better
  ];
  const r = H.selectAllBetter(rows);
  expect(brief(r.changes)).toEqual(["01.flac TITLE discogs Don't Stop", "album DATE mb 2004-05-01"]);
  expect(r.skipped).toEqual([]);
});

test("apply-all: two sources with different better values are ambiguous; the same value is one change", () => {
  const rows = [
    row("01.flac", "TITLE", "mb", ["dont stop"], ["Dont Stop"]),
    row("01.flac", "TITLE", "discogs", ["dont stop"], ["Don't Stop"]),
    row("02.flac", "TITLE", "mb", ["Cafe"], ["Café"]),
    row("02.flac", "TITLE", "discogs", ["Cafe"], ["Café"]),
  ];
  expect(rows.every((r) => r.hint === "better")).toBe(true);
  const r = H.selectAllBetter(rows);
  expect(brief(r.changes)).toEqual(["02.flac TITLE mb Café"]);
  expect(skips(r.skipped)).toEqual(["01.flac TITLE mb ambiguous", "01.flac TITLE discogs ambiguous"]);
});

test("apply-all: artist fields only when named in fields, or from the canonical list", () => {
  const rows = [
    row("01.flac", "ARTIST", "discogs", ["Apis"], ["Åpìs"]),
    row(null, "ALBUMARTIST", "mb", ["Apis"], ["Åpìs"]),
    row("01.flac", "TITLE", "discogs", ["Cafe"], ["Café"]),
  ];
  const plain = H.selectAllBetter(rows);
  expect(brief(plain.changes)).toEqual(["01.flac TITLE discogs Café"]);
  expect(skips(plain.skipped)).toEqual(["01.flac ARTIST discogs artist_field", "album ALBUMARTIST mb artist_field"]);

  const named = H.selectAllBetter(rows, { fields: ["ARTIST"] });
  expect(brief(named.changes)).toEqual(["01.flac ARTIST discogs Åpìs"]);
  expect(named.skipped).toEqual([]); // ALBUMARTIST and TITLE are not considered at all

  const canonical = H.selectAllBetter([...rows, row(null, "ALBUMARTIST", "canonical", ["Apis"], ["Åpìs"])]);
  expect(brief(canonical.changes)).toEqual(["01.flac TITLE discogs Café", "album ALBUMARTIST canonical Åpìs"]);
  expect(skips(canonical.skipped)).toEqual(["01.flac ARTIST discogs artist_field", "album ALBUMARTIST mb artist_field"]);
});

test("apply-all: a canonical candidate is taken when neutral, never when worse", () => {
  const neutral = row("01.flac", "ARTIST", "canonical", ["Example artist"], ["Example Artist"]);
  const worse = row("02.flac", "ARTIST", "canonical", ["Example Artist"], ["EXAMPLE ARTIST"]);
  const typo = row(null, "ALBUMARTIST", "canonical", ["Guns N' Example"], ["Guns N’ Example"]);
  expect([neutral.hint, worse.hint, typo.hint]).toEqual(["neutral", "worse", "neutral"]);
  const r = H.selectAllBetter([neutral, worse, typo]);
  expect(brief(r.changes)).toEqual(["01.flac ARTIST canonical Example Artist", "album ALBUMARTIST canonical Guns N’ Example"]);
  expect(r.skipped).toEqual([]);
  // canonicalOk false: the canonical list is a source like any other.
  const off = H.selectAllBetter([neutral, worse, typo, row("03.flac", "ARTIST", "canonical", ["Apis"], ["Åpìs"])], { canonicalOk: false });
  expect(off.changes).toEqual([]);
  expect(skips(off.skipped)).toEqual(["03.flac ARTIST canonical artist_field"]);
  expect(H.APPLY_ALL_CANONICAL_NEUTRAL).toBe(true);
});

test("apply-all: ID fields only as fills", () => {
  const fill = row(null, "MUSICBRAINZ_ALBUMID", "mb", [], ["00000000-0000-4000-8000-000000000001"]);
  const change = row(null, "DISCOGS_RELEASE_ID", "discogs", ["111"], ["222"]);
  expect(change.hint).toBe("different");
  // A row claiming better for a changed id (not something judge gives) is still refused.
  const forged: H.FieldRow = { path: "01.flac", field: "MUSICBRAINZ_TRACKID", source: "mb", value: ["x"], hint: "better", reasons: ["restores_diacritics"] };
  const r = H.selectAllBetter([fill, change, forged], { fields: ["MUSICBRAINZ_ALBUMID", "DISCOGS_RELEASE_ID", "MUSICBRAINZ_TRACKID"] });
  expect(brief(r.changes)).toEqual(["album MUSICBRAINZ_ALBUMID mb 00000000-0000-4000-8000-000000000001"]);
  expect(skips(r.skipped)).toEqual(["01.flac MUSICBRAINZ_TRACKID mb not_fill"]);
});

test("apply-all never takes a typography change or an ID3v2.3 join", () => {
  const typo = row("01.flac", "TITLE", "discogs", ["Dont Stop - Live"], ["Don’t Stop – Live"]);
  expect(typo.hint).toBe("better");
  const join = row("02.flac", "ARTIST", "canonical", ["Example A/Example B"], ["Example A", "Example B"], { id3v23: true });
  const joinMb = row("02.flac", "ARTIST", "mb", ["Example A/Example B"], ["Example A", "Example B"], { id3v23: true });
  expect([join.hint, joinMb.hint]).toEqual(["neutral", "neutral"]);
  const r = H.selectAllBetter([typo, join, joinMb], { fields: ["TITLE", "ARTIST"] });
  expect(r.changes).toEqual([]);
  expect(skips(r.skipped)).toEqual(["01.flac TITLE discogs typography", "02.flac ARTIST canonical id3v23_join"]);
  expect(H.APPLY_ALL_TYPOGRAPHY).toBe(false);
});
