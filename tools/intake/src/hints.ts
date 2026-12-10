// Hint engine (tag plan step 6, "Hint rules: the no-worsening rule"): how a
// candidate value from MusicBrainz, Discogs or the canonical spelling list
// compares with a file's current value, and which candidates "apply all
// better" takes. Pure: no I/O.
//
// Values are lists of strings ([] = the field is absent), compared after
// NFC. `judge` returns null when there is no candidate row at all:
// - the candidate equals the current value (after NFC; TRACKNUMBER and
//   DISCNUMBER numerically, so `01` = `1` and `1/12` = `1`);
// - the candidate is a placeholder: empty after trimming, a no-label credit
//   in LABEL (util.isNoLabel, discogs.cleanLabel), or `none` in
//   CATALOGNUMBER (discogs.cleanCatno). Placeholder entries of a list are
//   dropped; a list left empty is a placeholder. Blank entries of the
//   current value are dropped too.
//
// Otherwise it returns {hint, reasons}. Every aspect is judged on its own and
// adds one reason when the values differ in it; `reasons` lists them all, in
// REASONS order. Each reason has a verdict (REASONS), and the hint follows:
// worse if any reason is worse, else different if any is different, else
// better if any is better, else neutral. So a change that is better in one
// way and worse in another is worse.
//
// - presence: `fills` (better) when the current value is empty. The plan's
//   `removes` cannot arise: an empty candidate is a placeholder.
// - lists: element by element when the lengths match, else `list_length`
//   (different): ["A", "B"] vs ["A & B"].
// - ID3v2.3 join (context.id3v23 only): mutagen stores a multi-value field
//   in ID3v2.3 as one value joined with "/", so a written ["A", "B"] reads
//   back as ["A/B"]. A current single value equal to the candidate's
//   entries joined with "/" is neutral, `id3v23_join`, and apply-all never
//   takes it. In other formats "A/B" is a real single value.
// - ID fields (ID_FIELDS): `fills`, else `id_change` (different): a change
//   to an existing id is never better.
// - TRACKNUMBER, DISCNUMBER: `number_change` (different).
// - DATE (YYYY[-MM[-DD]], also with . or /; a 00 month or day counts as
//   absent): same year and more precise `more_precise` (better), less
//   precise `less_precise` (worse), the same date written differently
//   `date_format` (neutral); another year, month or day, or a value that is
//   not such a date, `date_change` (different).
// - Text fields (the rest), on a character analysis that folds exactly as
//   fold.ts does. Words are split at whitespace and at separators
//   (brackets, / , ; : & + |), each word reduced to its skeleton.
//   - text: when the skeletons without spaces are equal, the values have
//     the same text. When the candidate's words are the current words with
//     words added (in order), `adds_text` (neutral: `(Original Mix)`,
//     `feat. X`); words removed, `removes_text` (worse); anything else,
//     `substantive` (different), and nothing else is judged.
//   - The remaining aspects compare only the shared text: the letters of
//     the matched words, and the punctuation between letters that are
//     neighbours in both values (not next to added or removed words).
//   - diacritics: marks dropped `drops_diacritics` (worse), else restored
//     `restores_diacritics` (better), else changed `swaps_diacritics`
//     (neutral).
//   - case: when a shared letter's case differs: the current text all
//     upper or all lower and the candidate mixed `fixes_case` (better);
//     the reverse `flattens_case` (worse); otherwise `stylised_casing`
//     (neutral).
//   - punctuation (after the typographic mapping): only dropped
//     `drops_punctuation` (worse); only added `adds_punctuation` (better):
//     `Dont` -> `Don't`, `Title Remix` -> `Title (Remix)`; moved, or
//     replaced one for one in place (`(Remix)` -> `[Remix]`),
//     `moves_punctuation` (neutral); added and dropped otherwise, worse.
//   - typography: the same punctuation in another typographic form
//     (' vs ’, - vs –, ... vs …) `typography` (neutral).
//   - Values that differ in none of these differ in whitespace
//     (`whitespace`) or in compatibility forms such as ligatures
//     (`typography`), both neutral.
//
// Agreement (withAgreement) lists, per candidate, every source with the same
// value. It changes one thing (agreedCandidates, amendment 004 Q7 a):
// `fixes_case` counts as better only when at least FIXES_CASE_MIN_AGREE
// sources give the candidate's value, else as neutral, so one source's
// mixed-case spelling does not turn `ABBA` into `Abba` in apply-all. The
// reason stays listed. selectAllBetter picks what "apply all better"
// applies (see there); explicit per-field choices are not here.

import { cleanCatno, cleanLabel } from "./discogs.ts";
import { caseFold, decompose, isMark, isSpace, isTextChar, typographic } from "./fold.ts";
import type { TagField } from "./tagio.ts";

export type Hint = "better" | "worse" | "neutral" | "different";

export type Aspect =
  | "presence" | "text" | "diacritics" | "case" | "punctuation" | "typography" | "date" | "number" | "id" | "list";

/** Every reason with its aspect and verdict, in the order `reasons` lists them. */
export const REASONS = {
  fills: ["presence", "better"],
  removes_text: ["text", "worse"],
  adds_text: ["text", "neutral"],
  substantive: ["text", "different"],
  restores_diacritics: ["diacritics", "better"],
  drops_diacritics: ["diacritics", "worse"],
  swaps_diacritics: ["diacritics", "neutral"],
  fixes_case: ["case", "better"],
  flattens_case: ["case", "worse"],
  stylised_casing: ["case", "neutral"],
  adds_punctuation: ["punctuation", "better"],
  drops_punctuation: ["punctuation", "worse"],
  moves_punctuation: ["punctuation", "neutral"],
  typography: ["typography", "neutral"],
  whitespace: ["typography", "neutral"],
  more_precise: ["date", "better"],
  less_precise: ["date", "worse"],
  date_format: ["date", "neutral"],
  date_change: ["date", "different"],
  number_change: ["number", "different"],
  id_change: ["id", "different"],
  list_length: ["list", "different"],
  id3v23_join: ["list", "neutral"],
} as const satisfies Record<string, readonly [Aspect, Hint]>;

export type Reason = keyof typeof REASONS;

const REASON_ORDER = Object.keys(REASONS) as Reason[];

export interface Judgement {
  hint: Hint;
  reasons: Reason[];
}

export interface JudgeContext {
  /** The file's tag is ID3v2.3 (see the header). */
  id3v23?: boolean;
}

export const NUMBER_FIELDS: ReadonlySet<TagField> = new Set<TagField>(["TRACKNUMBER", "DISCNUMBER"]);
export const ID_FIELDS: ReadonlySet<TagField> = new Set<TagField>(["MUSICBRAINZ_ALBUMID", "MUSICBRAINZ_TRACKID", "DISCOGS_RELEASE_ID"]);

// ---- apply-all working defaults (each one constant; the user may still change them) ----

/**
 * Question 6: a typography difference (' vs ’, - vs –) is neutral style.
 * false: apply-all never applies a row that carries one, even when the row is
 * better in another aspect. A canonical row is exempt: it is the user's own
 * spelling, taken when neutral (APPLY_ALL_CANONICAL_NEUTRAL).
 */
export const APPLY_ALL_TYPOGRAPHY = false;

/**
 * Question 8: apply-all takes a `canonical` candidate the hint rules call
 * better or neutral (a remembered stylised spelling), never worse. The
 * default of selectAllBetter's `canonicalOk`.
 */
export const APPLY_ALL_CANONICAL_NEUTRAL = true;

/**
 * Amendment 004 Q7 a: `fixes_case` counts as better only when at least this
 * many sources (`agree`, the candidate's own included) give the candidate's
 * value; otherwise it counts as neutral (agreedCandidates).
 */
export const FIXES_CASE_MIN_AGREE = 2;

/** Question 7: fields apply-all leaves out unless named in `fields` or the candidate is canonical. */
export const APPLY_ALL_ARTIST_FIELDS: readonly TagField[] = ["ARTIST", "ALBUMARTIST"];

/**
 * Question 7: a field where two sources give different better values is
 * skipped as `ambiguous`. false: the first such row (input order) is taken.
 */
export const APPLY_ALL_SKIP_AMBIGUOUS = true;

// ---- values ---------------------------------------------------------------------

const nfc = (s: string): string => s.normalize("NFC");
const isBlank = (s: string): boolean => s.trim() === "";

/** A TRACKNUMBER/DISCNUMBER value's number (`01` -> 1, `1/12` -> 1), or null when it is not one. */
function numberOf(s: string): number | null {
  const m = s.match(/^\s*(\d+)\s*(?:\/.*)?$/);
  return m ? Number(m[1]) : null;
}

function sameValue(field: TagField, a: string, b: string): boolean {
  if (NUMBER_FIELDS.has(field)) {
    const x = numberOf(a);
    const y = numberOf(b);
    if (x !== null && y !== null) return x === y;
  }
  return nfc(a) === nfc(b);
}

/** Two values are equal: same length, each entry equal after NFC (numerically for TRACKNUMBER/DISCNUMBER). */
export function sameValues(field: TagField, a: readonly string[], b: readonly string[]): boolean {
  return a.length === b.length && a.every((x, i) => sameValue(field, x, b[i]!));
}

/** A candidate as a value (NFC, placeholder entries dropped), or null when it is a placeholder (see the header). */
export function candidateValue(field: TagField, values: readonly string[]): string[] | null {
  const out = values.map(nfc).filter((v) => {
    if (isBlank(v)) return false;
    if (field === "LABEL") return cleanLabel(v) !== null;
    if (field === "CATALOGNUMBER") return cleanCatno(v) !== null;
    return true;
  });
  return out.length > 0 ? out : null;
}

/**
 * The hint `reasons` give (see the header). `agreeCount`: how many sources
 * give the value; below FIXES_CASE_MIN_AGREE, `fixes_case` counts as
 * neutral. Left out: as many as needed (judge knows no agreement).
 */
export function hintOf(reasons: readonly Reason[], agreeCount = Number.POSITIVE_INFINITY): Hint {
  const verdict = (r: Reason): Hint => (r === "fixes_case" && agreeCount < FIXES_CASE_MIN_AGREE ? "neutral" : REASONS[r][1]);
  const verdicts = new Set<Hint>(reasons.map(verdict));
  for (const h of ["worse", "different", "better"] as const) if (verdicts.has(h)) return h;
  return "neutral";
}

function judgement(reasons: readonly Reason[]): Judgement {
  const sorted = REASON_ORDER.filter((r) => reasons.includes(r));
  return { hint: hintOf(sorted), reasons: sorted };
}

/** Several judgements as one (e.g. a list's entries): their reasons together, null when there are none. */
export function combineJudgements(judgements: readonly (Judgement | null)[]): Judgement | null {
  const reasons = judgements.flatMap((j) => j?.reasons ?? []);
  return reasons.length === 0 ? null : judgement(reasons);
}

// ---- dates ------------------------------------------------------------------------

/** [year, month?, day?] of a date value, or null when it is not one. */
function dateParts(s: string): number[] | null {
  const m = s.trim().match(/^(\d{4})(?:[-./](\d{1,2})(?:[-./](\d{1,2}))?)?$/);
  if (!m) return null;
  const parts = [Number(m[1])];
  for (const x of [m[2], m[3]]) {
    if (x === undefined || Number(x) === 0) break;
    parts.push(Number(x));
  }
  return parts;
}

function judgeDate(c: string, v: string): Reason[] {
  const a = dateParts(c);
  const b = dateParts(v);
  if (!a || !b) return ["date_change"];
  for (let k = 0; k < Math.min(a.length, b.length); k++) if (a[k] !== b[k]) return ["date_change"];
  if (b.length > a.length) return ["more_precise"];
  if (b.length < a.length) return ["less_precise"];
  return ["date_format"];
}

// ---- text ----------------------------------------------------------------------------

interface Letter {
  /** The casefolded letter without marks. */
  base: string;
  /** Its nonspacing marks (diacritics). */
  marks: string;
  upper: boolean;
  lower: boolean;
}

/** The punctuation between two letters: after the typographic mapping, and as written. */
interface Gap {
  mapped: string;
  raw: string;
}

interface Word {
  skel: string;
  start: number;
  end: number;
}

interface Analysis {
  letters: Letter[];
  /** gaps[g] is before letters[g]; gaps[letters.length] is after the last letter. */
  gaps: Gap[];
  words: Word[];
}

/** Punctuation (after the typographic mapping) that ends a word. */
const SEPARATORS = new Set(["(", ")", "[", "]", "{", "}", "<", ">", "/", "\\", ",", ";", ":", "|", "&", "+"]);

function analyse(s: string): Analysis {
  const letters: Letter[] = [];
  const gaps: Gap[] = [{ mapped: "", raw: "" }];
  const words: Word[] = [];
  let word: Word | null = null;
  const endWord = (): void => {
    if (word) word.end = letters.length;
    word = null;
  };
  for (const ch of s.normalize("NFC")) {
    let rawTaken = false;
    for (const b of decompose(ch)) {
      if (isMark(b)) {
        const last = letters[letters.length - 1];
        if (last) last.marks += b;
      } else if (isSpace(b)) {
        endWord();
      } else if (isTextChar(b)) {
        if (word === null) {
          word = { skel: "", start: letters.length, end: letters.length };
          words.push(word);
        }
        const upper = b !== b.toLowerCase();
        const lower = b !== b.toUpperCase();
        for (const f of caseFold(b)) {
          letters.push({ base: f, marks: "", upper, lower });
          gaps.push({ mapped: "", raw: "" });
          word.skel += f;
        }
      } else {
        const mapped = typographic(b);
        const gap = gaps[letters.length]!;
        gap.mapped += mapped;
        if (!rawTaken) gap.raw += ch;
        rawTaken = true;
        if (SEPARATORS.has(mapped)) endWord();
      }
    }
  }
  endWord();
  return { letters, gaps, words };
}

/** For each of `short`'s words, the index of the same word in `long` (in order), or null when they are not all there. */
function matchWords(short: readonly Word[], long: readonly Word[]): number[] | null {
  const out: number[] = [];
  let j = 0;
  for (const w of short) {
    while (j < long.length && long[j]!.skel !== w.skel) j++;
    if (j === long.length) return null;
    out.push(j++);
  }
  return out;
}

type CaseClass = "upper" | "lower" | "mixed" | "none";

function caseClass(letters: readonly Letter[]): CaseClass {
  const cased = letters.filter((l) => l.upper || l.lower);
  if (cased.length === 0) return "none";
  if (cased.every((l) => l.upper)) return "upper";
  if (cased.every((l) => l.lower)) return "lower";
  return "mixed";
}

const isFlat = (k: CaseClass): boolean => k === "upper" || k === "lower";

function bag(s: string): Map<string, number> {
  const out = new Map<string, number>();
  for (const ch of s) out.set(ch, (out.get(ch) ?? 0) + 1);
  return out;
}

/** `a` has a character `b` lacks (as multisets). */
function hasExtra(a: Map<string, number>, b: Map<string, number>): boolean {
  for (const [ch, n] of a) if (n > (b.get(ch) ?? 0)) return true;
  return false;
}

function judgeText(c: string, v: string): Reason[] {
  const A = analyse(c);
  const B = analyse(v);
  const nA = A.letters.length;
  const nB = B.letters.length;
  const reasons: Reason[] = [];

  // text: which letters are shared (partner[i] = B's letter for A's letter i, or -1)
  const partner: number[] = new Array<number>(nA).fill(-1);
  const link = (wa: Word, wb: Word): void => {
    for (let k = 0; k < wa.end - wa.start; k++) partner[wa.start + k] = wb.start + k;
  };
  if (A.letters.map((l) => l.base).join("") === B.letters.map((l) => l.base).join("")) {
    for (let i = 0; i < nA; i++) partner[i] = i;
  } else {
    const added = matchWords(A.words, B.words);
    const removed = added ? null : matchWords(B.words, A.words);
    if (added) {
      reasons.push("adds_text");
      added.forEach((j, i) => link(A.words[i]!, B.words[j]!));
    } else if (removed) {
      reasons.push("removes_text");
      removed.forEach((i, j) => link(A.words[i]!, B.words[j]!));
    } else {
      return ["substantive"];
    }
  }
  const shared: [number, number][] = [];
  for (let i = 0; i < nA; i++) if (partner[i]! >= 0) shared.push([i, partner[i]!]);

  // diacritics
  let dropped = false;
  let restored = false;
  let swapped = false;
  for (const [i, j] of shared) {
    const mc = A.letters[i]!.marks;
    const mv = B.letters[j]!.marks;
    if (mc === mv) continue;
    if (mc === "") restored = true;
    else if (mv === "") dropped = true;
    else swapped = true;
  }
  if (dropped) reasons.push("drops_diacritics");
  else if (restored) reasons.push("restores_diacritics");
  else if (swapped) reasons.push("swaps_diacritics");

  // case
  if (shared.some(([i, j]) => A.letters[i]!.upper !== B.letters[j]!.upper || A.letters[i]!.lower !== B.letters[j]!.lower)) {
    const cc = caseClass(shared.map(([i]) => A.letters[i]!));
    const cv = caseClass(shared.map(([, j]) => B.letters[j]!));
    if (isFlat(cc) && cv === "mixed") reasons.push("fixes_case");
    else if (cc === "mixed" && isFlat(cv)) reasons.push("flattens_case");
    else reasons.push("stylised_casing");
  }

  // punctuation and typography, in the gaps both values share: between two
  // letters that are neighbours in both, and at the ends when both ends are shared
  const gaps: [Gap, Gap][] = [];
  if (nA === 0 || nB === 0) {
    if (nA === 0 && nB === 0) gaps.push([A.gaps[0]!, B.gaps[0]!]);
  } else {
    if (partner[0] === 0) gaps.push([A.gaps[0]!, B.gaps[0]!]);
    for (let g = 1; g < nA; g++) {
      const left = partner[g - 1]!;
      if (left >= 0 && partner[g] === left + 1) gaps.push([A.gaps[g]!, B.gaps[left + 1]!]);
    }
    if (partner[nA - 1] === nB - 1) gaps.push([A.gaps[nA]!, B.gaps[nB]!]);
  }
  const bagC = bag(gaps.map(([a]) => a.mapped).join(""));
  const bagV = bag(gaps.map(([, b]) => b.mapped).join(""));
  const lost = hasExtra(bagC, bagV);
  const gained = hasExtra(bagV, bagC);
  if (lost && gained) {
    const inPlace = gaps.every(([a, b]) => [...a.mapped].length === [...b.mapped].length);
    reasons.push(inPlace ? "moves_punctuation" : "drops_punctuation");
  } else if (lost) {
    reasons.push("drops_punctuation");
  } else if (gained) {
    reasons.push("adds_punctuation");
  } else if (gaps.some(([a, b]) => a.mapped !== b.mapped)) {
    reasons.push("moves_punctuation");
  }
  if (gaps.some(([a, b]) => a.mapped === b.mapped && a.raw !== b.raw)) reasons.push("typography");

  if (reasons.length === 0) reasons.push(c.replace(/\s/gu, "") === v.replace(/\s/gu, "") ? "whitespace" : "typography");
  return reasons;
}

// ---- judge ------------------------------------------------------------------------------

/** One entry of a list value against the candidate's entry at the same index (not equal). */
function judgeEntry(field: TagField, c: string, v: string): Reason[] {
  if (NUMBER_FIELDS.has(field)) return ["number_change"];
  if (field === "DATE") return judgeDate(c, v);
  return judgeText(c, v);
}

/**
 * How `candidate` compares with `current` for `field` (see the header), or
 * null for no candidate row: the candidate equals the current value or is a
 * placeholder.
 */
export function judge(
  field: TagField,
  current: readonly string[],
  candidate: readonly string[],
  context: JudgeContext = {},
): Judgement | null {
  const cand = candidateValue(field, candidate);
  if (cand === null) return null;
  const cur = current.map(nfc).filter((v) => !isBlank(v));
  if (sameValues(field, cur, cand)) return null;
  if (cur.length === 0) return judgement(["fills"]);
  if (context.id3v23 && cur.length === 1 && cand.length > 1 && cur[0] === cand.join("/")) return judgement(["id3v23_join"]);
  if (ID_FIELDS.has(field)) return judgement(["id_change"]);
  if (cur.length !== cand.length) return judgement(["list_length"]);
  return judgement(cur.flatMap((c, i) => (sameValue(field, c, cand[i]!) ? [] : judgeEntry(field, c, cand[i]!))));
}

// ---- agreement and apply-all ----------------------------------------------------------------

export type CandidateSource = "mb" | "discogs" | "canonical";

export interface Candidate {
  source: CandidateSource;
  value: string[];
  hint: Hint;
  reasons: Reason[];
}

/**
 * One field's candidates (one file's, or the album's) with `agree`: the
 * candidate's own source, then every other source whose value is the same
 * (sameValues). Hints are untouched.
 */
export function withAgreement<T extends { source: CandidateSource; value: readonly string[] }>(
  field: TagField,
  candidates: readonly T[],
): (T & { agree: CandidateSource[] })[] {
  return candidates.map((c) => ({
    ...c,
    agree: [c.source, ...candidates.filter((o) => o !== c && sameValues(field, o.value, c.value)).map((o) => o.source)],
  }));
}

/**
 * withAgreement, then each candidate's hint from its reasons and its
 * agreement (hintOf: the fixes_case rule, see the header). `tags` builds
 * its candidates this way, so apply-all sees the same hints.
 */
export function agreedCandidates<T extends Candidate>(field: TagField, candidates: readonly T[]): (T & { agree: CandidateSource[] })[] {
  return withAgreement(field, candidates).map((c) => ({ ...c, hint: hintOf(c.reasons, c.agree.length) }));
}

/** A candidate row as apply-all sees it: `path` is the file, null for an album field. */
export interface FieldRow extends Candidate {
  path: string | null;
  field: TagField;
}

export type AllBetterSkipReason = "ambiguous" | "artist_field" | "typography" | "id3v23_join" | "not_fill" | "weak_match";

export interface AllBetterOptions {
  /** `--fields`: only these fields are considered, and named artist fields are included. */
  fields?: readonly TagField[];
  /** Take canonical candidates that are better or neutral, also for artist fields. Default APPLY_ALL_CANONICAL_NEUTRAL. */
  canonicalOk?: boolean;
  /** Sources apply-all takes nothing from (a MusicBrainz search hit not close enough: commands-tagapply). */
  weakSources?: ReadonlySet<CandidateSource>;
}

/**
 * What "apply all better" applies. A row is considered when its field is in
 * `fields` (all fields when absent) and it is `better`, or, with
 * canonicalOk, a canonical row that is better or neutral; other rows are
 * left out silently. A considered row is skipped, with its reason, when it:
 * - is an ID3v2.3 join (`id3v23_join`);
 * - changes an existing id: an ID field counts only as `fills` (`not_fill`);
 * - is an artist field (APPLY_ALL_ARTIST_FIELDS) not named in `fields` and
 *   not canonical (`artist_field`);
 * - carries a typography difference and is not canonical
 *   (APPLY_ALL_TYPOGRAPHY; `typography`);
 * - comes from one of `weakSources` (`weak_match`): such a row never takes
 *   part in the grouping below, so it neither gives a change nor makes
 *   another source's row ambiguous.
 * Then per file and field: rows with different values (two sources'
 * different better values) are all skipped `ambiguous`
 * (APPLY_ALL_SKIP_AMBIGUOUS); rows with one value give one change, the
 * first row. Changes are in input order.
 */
export function selectAllBetter<T extends FieldRow>(
  rows: readonly T[],
  opts: AllBetterOptions = {},
): { changes: T[]; skipped: (T & { reason: AllBetterSkipReason })[] } {
  const canonicalOk = opts.canonicalOk ?? APPLY_ALL_CANONICAL_NEUTRAL;
  const named = opts.fields ? new Set<TagField>(opts.fields) : null;
  const skipped: (T & { reason: AllBetterSkipReason })[] = [];
  const groups = new Map<string, T[]>();
  for (const row of rows) {
    if (named && !named.has(row.field)) continue;
    const canonical = canonicalOk && row.source === "canonical";
    if (!(row.hint === "better" || (canonical && row.hint === "neutral"))) continue;
    let reason: AllBetterSkipReason | null = null;
    if (row.reasons.includes("id3v23_join")) reason = "id3v23_join";
    else if (ID_FIELDS.has(row.field) && !row.reasons.includes("fills")) reason = "not_fill";
    else if (APPLY_ALL_ARTIST_FIELDS.includes(row.field) && !canonical && !named?.has(row.field)) reason = "artist_field";
    else if (!APPLY_ALL_TYPOGRAPHY && !canonical && row.reasons.includes("typography")) reason = "typography";
    else if (opts.weakSources?.has(row.source)) reason = "weak_match";
    if (reason) {
      skipped.push({ ...row, reason });
      continue;
    }
    const key = JSON.stringify([row.path, row.field]);
    const group = groups.get(key);
    if (group) group.push(row);
    else groups.set(key, [row]);
  }
  const changes: T[] = [];
  for (const group of groups.values()) {
    const first = group[0]!;
    if (APPLY_ALL_SKIP_AMBIGUOUS && group.some((r) => !sameValues(r.field, r.value, first.value))) {
      for (const r of group) skipped.push({ ...r, reason: "ambiguous" });
      continue;
    }
    changes.push(first);
  }
  return { changes, skipped };
}
