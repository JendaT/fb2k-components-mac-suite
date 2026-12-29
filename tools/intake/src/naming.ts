// Folder-name grammars per docs/intake/intake-02-assignment-spec.md (fast path).
// The resolver only needs the parse to score the name_parse signal and to
// label untagged clusters; full identification is doc 02 / P2 scope.

import { normKey } from "./util.ts";

export interface NameParse {
  grammar: string; // which grammar matched
  score: number; // name_parse signal contribution: 1.0 full, 0.75 dated, 0.5 loose
  artist: string | null;
  album: string | null;
  year: string | null;
  label: string | null;
  catno: string | null;
}

// Label-block vocabulary: fields of a `(…; …)` / `[…, …]` block that are never
// a label. Discogs-style blocks put format, descriptors and country before the
// label (`[2CD, Comp, RM, US, Label #CAT290]`); year-first blocks put the
// original year there (`(1984; Label; CAT01)`).
const BLOCK_YEAR_RE = /^\d{4}$/;
/** Media/format tokens, optionally with a count: WEB, CD, 2CD, 2xLP, Cass, 12" … */
const BLOCK_FORMAT_RE =
  /^(?:\d+\s*x?\s*)?(?:web|cd|cdr|hdcd|sacd|dvd|dvda|blu-?ray|lp|vinyl|cass|cassette|file|files|flac|mp3|aac|alac|wav)$|^\d+"$/i;
/** Discogs release descriptors (compared casefolded, trailing "." ignored). */
const BLOCK_DESCRIPTORS = new Set([
  "album", "comp", "compilation", "deluxe", "ep", "enh", "ltd", "limited", "limited edition",
  "mini", "maxi", "mixed", "mono", "num", "numbered", "promo", "re", "reissue", "rm", "remastered",
  "rp", "repress", "sampler", "single", "smplr", "stereo", "unofficial",
]);
/** Country fields as Discogs writes them (codes and the common names). */
const BLOCK_COUNTRIES = new Set([
  "us", "usa", "uk", "eu", "europe", "worldwide", "unknown",
  "de", "germany", "fr", "france", "nl", "netherlands", "jp", "japan", "ca", "canada",
  "au", "australia", "it", "italy", "es", "spain", "se", "sweden", "ru", "russia", "be", "belgium",
]);

function isBlockToken(field: string): boolean {
  const f = field.trim().replace(/\.$/, "");
  const low = f.toLowerCase();
  return BLOCK_YEAR_RE.test(f) || BLOCK_FORMAT_RE.test(f) || BLOCK_DESCRIPTORS.has(low) || BLOCK_COUNTRIES.has(low);
}

/**
 * Label and catno from a label block's content. Year, format, descriptor and
 * country fields are skipped; the first remaining field is the label, a
 * `#CAT` suffix on it is the catno, otherwise the following fields are. Never
 * returns one of the skipped tokens as a label.
 */
function labelFromBlock(block: string, sep: string): { label: string | null; catno: string | null } {
  const kept = block
    .split(sep)
    .map((f) => f.trim())
    .filter((f) => f !== "" && !isBlockToken(f));
  if (kept.length === 0) return { label: null, catno: null };
  const first = kept[0]!;
  const hash = first.match(/^(.*?)\s*#\s*(\S.*)$/);
  const label = hash ? hash[1]!.trim() : first;
  const catno = hash ? hash[2]!.trim() : kept.length > 1 ? kept.slice(1).join(`${sep} `) : null;
  return { label: label !== "" && !isBlockToken(label) ? label : null, catno };
}

/** The label's own name and a number after it: "Label Label 045". */
const LABEL_TWICE_RE = /^(.+)\s+\1[ -]?\d+$/i;
/** A name, then a code: capitals and digits, at most one space or hyphen between them, a short suffix allowed. */
const LABEL_CODE_RE = /^(.*\p{L}.*?)\s+(?:[A-Z]{2,}[A-Z0-9]*[ -]?\d{2,}[A-Za-z]{0,3}|[A-Z]\d{3,})$/u;
/** The same with lower-case letters, written as one word: "inre042", "LblREC047". "Studio54" is a name. */
const LABEL_LOWER_CODE_RE = /^(.*\p{L}.*?)\s+(?![A-Z][a-z]+\d+$)[A-Za-z]{2,}\d{3,}$/u;

/**
 * A label without the catalogue number a folder name's single block field
 * leaves on it ("Some Label SR 002" -> "Some Label"), for counting and
 * looking up labels; folder names and tags keep the field as it is.
 * Conservative: "Hall 12", "QX 12" and Discogs' "Some Label (3)" stay whole.
 */
export function bareLabel(label: string): string {
  const m = label.match(LABEL_TWICE_RE) ?? label.match(LABEL_CODE_RE) ?? label.match(LABEL_LOWER_CODE_RE);
  return m ? m[1]!.trim() : label;
}

/** Source tokens of scene names (`…-WEB-2011-GRP`); also stripped from "Album WEB" tag albums. */
const SCENE_SOURCES = ["WEB", "CD", "VINYL", "TAPE", "FLAC", "MP3"];
const SCENE_SOURCE = `(?:${SCENE_SOURCES.join("|")})`;

/** Artist/album separator of the dash grammars: a spaced hyphen, en dash or em dash. */
const DASH = "\\s+[-\u2013\u2014]\\s+";

const YEAR = "((?:19|20)\\d{2})";

/** `[CAT001]` or `(CAT 001)` at the start of a name. */
const LEADING_CATNO_RE = /^(?:\[([A-Za-z]+[ ._-]?\d+[A-Za-z0-9]*)\]|\(([A-Za-z]+[ ._-]?\d+[A-Za-z0-9]*)\))\s*(?=\S)/;
/** A bracketed block at the end of a name; dropped when it holds format words only. */
const TRAILING_BLOCK_RE = /^(.*\S)\s*(?:\[([^[\]]+)\]|\(([^()]+)\))$/;
const FORMAT_DETAIL_RE = /^(?:\d+(?:\.\d+)?(?:bits?|k?hz|kbps)?|bits?|k?hz|kbps|v0|lossless)$/i;
/** "31.01.2020", "2023-02-14": a date, not an artist. */
const FULL_DATE_RE = /^(?:\d{1,2}([.\-_/ ])\d{1,2}\1\d{4}|\d{4}([.\-_/ ])\d{1,2}\2\d{1,2})$/;

/** "WEB-FLAC", "FLAC 24bit-96kHz", "2CD": format words and nothing else. */
function isFormatBlock(block: string): boolean {
  const words = block.split(/[\s,;_/-]+/).filter(Boolean);
  return words.some((w) => BLOCK_FORMAT_RE.test(w)) && words.every((w) => BLOCK_FORMAT_RE.test(w) || FORMAT_DETAIL_RE.test(w));
}

/** "FLAC24", "MP3", "WEB 320", "CD1", "Disc 2", "Vol 3": a format or a disc or volume number, not a catalogue number. */
const NOT_CATNO_RE = /^(?:(?:flac|mp3|aac|alac|wav|web|cdr?|dvd|vinyl|lp|dis[ck]|vol|volume|part|pt)[ ._-]?\d{1,2}|(?:flac|mp3|aac|web)[ ._-]?\d{3})$/i;

/** A name for the dash grammars: without a leading catalogue number and trailing format blocks. */
function stripDashName(name: string): { name: string; catno: string | null } {
  const lead = name.match(LEADING_CATNO_RE);
  let rest = lead ? name.slice(lead[0].length) : name;
  for (let m = rest.match(TRAILING_BLOCK_RE); m && isFormatBlock(m[2] ?? m[3]!); m = rest.match(TRAILING_BLOCK_RE)) rest = m[1]!;
  const catno = lead ? (lead[1] ?? lead[2]!) : null;
  return { name: rest, catno: catno !== null && !isFormatBlock(catno) && !NOT_CATNO_RE.test(catno) ? catno : null };
}

const GRAMMARS: {
  grammar: string;
  score: number;
  re: RegExp;
  map: (m: RegExpMatchArray) => Partial<NameParse>;
  dash?: boolean; // dash family: also tried on underscore-spaced names (VA_-_Title)
}[] = [
  {
    // Artist [YYYY] Title (Label; Cat#)  — also (YYYY; Label; Cat#)
    grammar: "bracket_year_paren_label",
    score: 1.0,
    re: /^(.+?)\s+\[(\d{4})\]\s+(.+?)\s+\(([^()]*;[^()]*)\)$/,
    map: (m) => ({ artist: m[1], year: m[2], album: m[3], ...labelFromBlock(m[4]!, ";") }),
  },
  {
    // Artist [YYYY] Title [Label, Cat#]  — also Discogs-style
    // [2CD, Comp, RM, US, Label #CAT290] and [YYYY, Label]
    grammar: "bracket_year_bracket_label",
    score: 1.0,
    re: /^(.+?)\s+\[(\d{4})\]\s+(.+?)\s+\[([^\[\]]*,[^\[\]]*)\]$/,
    map: (m) => ({ artist: m[1], year: m[2], album: m[3], ...labelFromBlock(m[4]!, ",") }),
  },
  {
    // Artist [YYYY] Title  (a single-field block like [LABEL CD 97] stays in
    // the title: it cannot be split into label and catno safely)
    grammar: "bracket_year",
    score: 0.75,
    re: /^(.+?)\s+\[(\d{4})\]\s+(.+)$/,
    map: (m) => ({ artist: m[1], year: m[2], album: m[3] }),
  },
  {
    // Scene: Artist_Name-Album_Title[-(CAT)]-WEB[-…]-YYYY-GRP. "-" separates
    // fields, "_" separates words inside a field; the catno field is optional.
    grammar: "scene",
    score: 1.0,
    re: new RegExp(
      `^([A-Za-z0-9_.]+)-([A-Za-z0-9_.]+)(?:-\\(?([A-Za-z0-9_.]+?)\\)?)?-${SCENE_SOURCE}[A-Za-z0-9]*(?:[-_.][A-Za-z0-9]+)*-(\\d{4})-([A-Za-z0-9]+)$`,
      "i",
    ),
    map: (m) => ({
      artist: m[1]!.replace(/_/g, " "),
      album: m[2]!.replace(/_/g, " "),
      catno: m[3],
      year: m[4],
    }),
  },
  {
    // (YYYY) Artist - Title  (discography dumps; any dash)
    grammar: "paren_year_dash",
    score: 0.75,
    re: new RegExp(`^\\((\\d{4})\\)\\s*(.+?)${DASH}(.+)$`),
    map: (m) => ({ year: m[1], artist: m[2], album: m[3] }),
    dash: true,
  },
  {
    // YYYY - Artist - Title  /  [YYYY] Artist - Title
    grammar: "paren_year_dash",
    score: 0.75,
    re: new RegExp(`^(?:${YEAR}(?:\\s+[-\u2013\u2014]\\s*|[-\u2013\u2014]\\s+)|\\[${YEAR}\\]\\s*)(\\S.*?)${DASH}(.+)$`),
    map: (m) => ({ year: m[1] ?? m[2], artist: m[3], album: m[4] }),
    dash: true,
  },
  {
    // Artist - YYYY - Title, the same year once more at the end or not. Only
    // right after the artist: "Artist - Title - YYYY - FLAC" is not this.
    grammar: "dash_year",
    score: 0.75,
    re: new RegExp(`^((?:(?!${DASH}).)+)${DASH}${YEAR}${DASH}(?!\\d{4}$)(.+?)(?:\\s*[(\\[]\\2[)\\]])?$`),
    map: (m) => ({ artist: m[1], year: m[2], album: m[3] }),
    dash: true,
  },
  {
    // Artist - Title (YYYY)  /  Artist - Title [YYYY]
    grammar: "dash_year",
    score: 0.75,
    re: new RegExp(`^(.+?)${DASH}(.+?)\\s*[(\\[](\\d{4})[)\\]](?:\\s*\\[[^\\]]*\\])?$`),
    map: (m) => ({ artist: m[1], album: m[2], year: m[3] }),
    dash: true,
  },
  {
    // Artist - Title
    grammar: "dash",
    score: 0.5,
    re: new RegExp(`^(.+?)${DASH}(.+)$`),
    map: (m) => ({ artist: m[1], album: m[2] }),
    dash: true,
  },
  {
    // (YYYY) Title  — no artist in the name (it sits in a parent dir)
    grammar: "paren_year",
    score: 0.5,
    re: /^\((\d{4})\)\s*(\S.*)$/,
    map: (m) => ({ year: m[1], album: m[2] }),
  },
];

/** Collapse whitespace runs; empty becomes null. */
function tidy(v: string | null | undefined): string | null {
  if (v == null) return null;
  const t = v.replace(/\s+/g, " ").trim();
  return t === "" ? null : t;
}

export function parseDirName(name: string): NameParse | null {
  const clean = name.trim();
  // Underscore-spaced names (no spaces, words joined by "_", "_-_" between
  // artist and title) read as spaced for the dash family only, after the
  // scene grammar had its go at the original.
  const spaced = !/\s/.test(clean) && clean.includes("_-_") ? clean.replace(/_/g, " ") : clean;
  const stripped = stripDashName(spaced);
  for (const g of GRAMMARS) {
    const m = (g.dash ? stripped.name : clean).match(g.re);
    if (!m) continue;
    const f = g.map(m);
    if (g.dash) {
      // A folder named after a day: better no name than a wrong one.
      if (FULL_DATE_RE.test(f.artist ?? "")) return null;
      f.catno ??= stripped.catno;
    }
    return {
      grammar: g.grammar,
      score: g.score,
      artist: tidy(f.artist),
      album: tidy(f.album),
      year: tidy(f.year),
      label: tidy(f.label),
      catno: tidy(f.catno),
    };
  }
  return null;
}

const TRAILING_SOURCE_RE = new RegExp(`^(.*\\S)[\\s_-]+${SCENE_SOURCE}$`, "i");

/**
 * Album from tags, with one narrow correction: a trailing scene source token
 * ("Album WEB") is dropped only when the dir-name parse gives the same album
 * without it (normalized comparison). Every other tag album stays as is.
 */
export function albumFromTags(tagAlbum: string, parsed: NameParse | null): string {
  const m = tagAlbum.match(TRAILING_SOURCE_RE);
  if (!m || !parsed?.album) return tagAlbum;
  return normKey(m[1]!) === normKey(parsed.album) ? m[1]!.trim() : tagAlbum;
}
