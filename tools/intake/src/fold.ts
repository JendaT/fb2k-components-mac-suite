// The comparison keys of the tag comparison (tag plan, "Hint rules: the
// no-worsening rule"), used by the artist spelling list (rules.ts), track
// alignment (align.ts) and the hint engine (hints.ts):
//
// - fold(s): NFC, then NFKD with the combining marks dropped, casefolded,
//   typographic punctuation mapped to ASCII (’‘ -> ', “” -> ", –— -> -,
//   … -> ...), whitespace collapsed and trimmed. "Åpìs", "APIS" and "Apis"
//   share one fold key.
// - skeleton(s): fold(s) with all punctuation removed: only letters, digits
//   and single spaces are left. "Don't Stop" and "Dont Stop" share one
//   skeleton, as do "Title (Remix)" and "Title Remix".
//
// The per-character steps are exported so the hint engine's character
// analysis (hints.ts) folds exactly as fold() does.
//
// Details:
// - Combining marks are the nonspacing ones (\p{Mn}): the diacritics. Spacing
//   marks (Indic vowel signs) are kept as text.
// - Casefold is toLowerCase() plus ß -> ss and ς -> σ, the full casefold
//   mappings toLowerCase() lacks for these scripts.
// - ´ (U+00B4), ` and ʼ (U+02BC) are apostrophe stand-ins: they are mapped to
//   ' before NFKD, which would otherwise turn ´ into a space and a mark.
// - NFKD already maps … to ... and fullwidth forms to ASCII.

/** Apostrophe stand-ins mapped before NFKD (see above). */
const PRE_NFKD: Readonly<Record<string, string>> = { "´": "'", "`": "'", "ʼ": "'" };

/** Typographic punctuation and its ASCII form, applied after NFKD. */
const TYPOGRAPHIC: Readonly<Record<string, string>> = {
  "‘": "'", "’": "'", "‚": "'", "‛": "'", "′": "'", "‵": "'",
  "“": '"', "”": '"', "„": '"', "‟": '"', "″": '"', "‶": '"',
  "‐": "-", "‑": "-", "‒": "-", "–": "-", "—": "-", "―": "-", "−": "-",
};

const MARK_RE = /\p{Mn}/u;
const TEXT_RE = /[\p{L}\p{N}\p{M}]/u;
const SPACE_RE = /\s/u;

/** One NFC character as NFKD gives it, apostrophe stand-ins first mapped to '. */
export function decompose(ch: string): string {
  return (PRE_NFKD[ch] ?? ch).normalize("NFKD");
}

/** A nonspacing combining mark (a diacritic): dropped by fold. */
export function isMark(ch: string): boolean {
  return MARK_RE.test(ch);
}

/** A character skeleton keeps: a letter, a digit or a spacing mark. Anything else but whitespace is punctuation. */
export function isTextChar(ch: string): boolean {
  return TEXT_RE.test(ch);
}

export function isSpace(ch: string): boolean {
  return SPACE_RE.test(ch);
}

/** Casefold (see the header): may return more than one character (ß -> ss). */
export function caseFold(s: string): string {
  return s.toLowerCase().replace(/ß/g, "ss").replace(/ς/g, "σ");
}

/** A punctuation character's ASCII form; anything not typographic is returned as it is. */
export function typographic(ch: string): string {
  return TYPOGRAPHIC[ch] ?? ch;
}

/** The fold key of a value (see the header). */
export function fold(s: string): string {
  let out = "";
  for (const ch of s.normalize("NFC")) {
    for (const b of decompose(ch)) {
      if (isMark(b)) continue;
      out += isTextChar(b) ? caseFold(b) : typographic(b);
    }
  }
  return out.replace(/\s+/gu, " ").trim();
}

/** fold(s) with all punctuation removed: letters, digits and single spaces. */
export function skeleton(s: string): string {
  let out = "";
  for (const ch of fold(s)) out += isTextChar(ch) || isSpace(ch) ? ch : "";
  return out.replace(/\s+/gu, " ").trim();
}
