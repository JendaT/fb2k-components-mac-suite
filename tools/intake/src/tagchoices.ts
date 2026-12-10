// Tag choices before placement (tag plan step 8, "Where changes are
// applied": Before placement): the choices file's shape, the checks a set of
// changes goes through before `intake tag-apply` stores it in the sidecar
// (`tag_choices`, types.ts), and the per-file expansion execute writes.
// Pure: tag values come in as tag_io reads; nothing here does I/O.
//
// Choices file (`tag-apply --choices <file>`), JSON:
//   {"files_from": "income" | "library",
//    "releases": {"mb": "<id>" | null, "discogs": "<id>" | null},
//    "changes": [{"path": "<rel>" | null, "field": "<FIELD>",
//                 "source": "mb" | "discogs" | "canonical" | "user",
//                 "value": ["..."], "expect": <see below>}, ...]}
// - A track change (`path` a string) has `expect` = the value the dialog
//   showed for that file, a list of strings.
// - An album change (`path: null`) has `expect` = the album's current list
//   as shown, [{"value": [...], "paths": [...]}].
// - `files_from` (amendment 004 Q10 a): the files the dialog's comparison
//   showed, copied from the `tags` reply; tag-apply refuses the file when
//   the release is no longer there (E_BAD_STATUS). Left out or null: not
//   stated, and tag-apply acts on the release's current state.
// - `releases` may be left out (both null). `changes` must not be empty
//   (`--clear` removes stored choices).
// - Anything else (not JSON, a missing or mistyped key, an unknown source,
//   one file and field named twice) is E_BAD_ARGS for the whole file.
//
// Checks per change (validateChanges), each a `skipped` row:
// - `unknown_field`: not a v1 field at the change's scope: album changes take
//   ALBUM_FIELDS, track changes TRACK_FIELDS (tags lists them that way), so
//   an album field always stays album-level and the folder-name rule sees it.
// - `bad_path`: a track path that is not one of the release's non-shadow
//   files.
// - `bad_expect`: an album change whose expect paths do not cover every
//   non-shadow file exactly once.
// - `not_writable`: the file's key is not writable or tag_io refuses or
//   cannot read it (tagio.ts notWritableReason).
// - `conflict`: the file's current value no longer equals `expect` (after
//   NFC; TRACKNUMBER/DISCNUMBER numerically: hints.ts sameValues).
// - An album change is checked per file against that file's own expect
//   entry: a skipped file is left out of the stored change and the other
//   files keep it. A change with no file left is not stored.
// - An album ID field (MUSICBRAINZ_ALBUMID, DISCOGS_RELEASE_ID) from a source
//   (mb, discogs, canonical) fills only the files where it is empty, in every
//   form (`albumIdFillOnly`). A file that has an ID keeps it: it is left out
//   of the stored change without a row, and is no conflict. A typed value
//   (`user`) overwrites, and `value: []` removes.
// Every applied file gets an `applied` row {path, field, scope, before,
// after, source}; album changes are expanded per file with scope "album".
// Change-level skips of an album change (unknown_field, bad_expect) are one
// row with `path: null`.

import { ID_FIELDS, sameValues } from "./hints.ts";
import { ALBUM_FIELDS, notWritableReason, TRACK_FIELDS, type TagField, type TagReadFile } from "./tagio.ts";
import type { AssignInput } from "./assign.ts";
import type { AlbumTagChange, TagChange, TagChoices, TagChoiceSource, TrackTagChange } from "./types.ts";

export const TAG_CHOICE_SOURCES: readonly TagChoiceSource[] = ["mb", "discogs", "canonical", "user"];

/**
 * Question 3, working default: album-level choices of these fields feed the
 * target folder name (assign.ts buildTargetPath's input), never assignment
 * (the collection choice). Each maps to the AssignInput key it overrides;
 * {} turns the rule off.
 */
export const FOLDER_NAME_CHOICE_FIELDS: Readonly<Partial<Record<TagField, "artist" | "album" | "year" | "label" | "catno">>> = {
  ALBUMARTIST: "artist",
  ALBUM: "album",
  DATE: "year",
  LABEL: "label",
  CATALOGNUMBER: "catno",
};

export type TagChoiceScope = "album" | "track";

/** `changed_since`: an undo's field whose value is no longer the one the undone write left (tag-apply --undo). */
export type TagChoiceSkipReason =
  | "conflict" | "changed_since" | "not_writable" | "bad_path" | "bad_expect" | "unknown_field" | "ambiguous" | "weak_match";

export interface AppliedRow {
  path: string;
  field: TagField;
  scope: TagChoiceScope;
  before: string[];
  after: string[];
  /** "undo": a row of tag-apply --undo (the value the undone write replaced). */
  source: TagChoiceSource | "undo";
}

export interface SkippedRow {
  path: string | null;
  /** As given; an `unknown_field` row names a field this CLI does not know. */
  field: string;
  scope: TagChoiceScope;
  reason: TagChoiceSkipReason;
}

/** A change as given (choices file or --all-better), before the checks. `field` is unchecked. */
export interface ProposedChange {
  path: string | null;
  field: string;
  value: string[];
  source: TagChoiceSource;
  expect: string[] | { value: string[]; paths: string[] }[];
}

export type FilesFrom = "income" | "library";

export const FILES_FROM: readonly FilesFrom[] = ["income", "library"];

export interface ChoicesFile {
  /** The files the comparison showed; null when the file does not say. */
  files_from: FilesFrom | null;
  releases: { mb: string | null; discogs: string | null };
  changes: ProposedChange[];
}

// ---- the choices file ---------------------------------------------------------------

const isObject = (x: unknown): x is Record<string, unknown> => typeof x === "object" && x !== null && !Array.isArray(x);
const isStrings = (x: unknown): x is string[] => Array.isArray(x) && x.every((v) => typeof v === "string");

/** The choices file's content, or the reason it is refused (E_BAD_ARGS). */
export function parseChoicesFile(text: string): ChoicesFile | { error: string } {
  let doc: unknown;
  try {
    doc = JSON.parse(text);
  } catch (e) {
    return { error: `the choices file is not JSON: ${e instanceof Error ? e.message : String(e)}` };
  }
  if (!isObject(doc)) return { error: "the choices file must be a JSON object" };
  let filesFrom: FilesFrom | null = null;
  if (doc.files_from !== undefined && doc.files_from !== null) {
    if (!FILES_FROM.includes(doc.files_from as FilesFrom)) return { error: 'files_from must be "income" or "library"' };
    filesFrom = doc.files_from as FilesFrom;
  }
  const releases = { mb: null as string | null, discogs: null as string | null };
  if (doc.releases !== undefined) {
    if (!isObject(doc.releases)) return { error: "releases must be an object {mb, discogs}" };
    for (const k of ["mb", "discogs"] as const) {
      const v = doc.releases[k];
      if (v === undefined || v === null) continue;
      if (typeof v !== "string" || v === "") return { error: `releases.${k} must be a release id or null` };
      releases[k] = v;
    }
  }
  if (!Array.isArray(doc.changes)) return { error: "changes must be a list" };
  if (doc.changes.length === 0) return { error: "changes is empty (tag-apply --clear removes stored choices)" };
  const changes: ProposedChange[] = [];
  const seen = new Set<string>();
  for (const [i, c] of doc.changes.entries()) {
    const at = `changes[${i}]`;
    if (!isObject(c)) return { error: `${at} must be an object` };
    if (c.path !== null && (typeof c.path !== "string" || c.path === "")) return { error: `${at}.path must be a file path or null` };
    if (typeof c.field !== "string" || c.field === "") return { error: `${at}.field must be a field name` };
    if (typeof c.source !== "string" || !TAG_CHOICE_SOURCES.includes(c.source as TagChoiceSource))
      return { error: `${at}.source must be one of ${TAG_CHOICE_SOURCES.join(", ")}` };
    if (!isStrings(c.value)) return { error: `${at}.value must be a list of strings` };
    let expect: ProposedChange["expect"];
    if (c.path === null) {
      if (!Array.isArray(c.expect) || !c.expect.every((e) => isObject(e) && isStrings(e.value) && isStrings(e.paths)))
        return { error: `${at}.expect must be the album's current list [{value, paths}]` };
      expect = (c.expect as { value: string[]; paths: string[] }[]).map((e) => ({ value: e.value, paths: e.paths }));
    } else {
      if (!isStrings(c.expect)) return { error: `${at}.expect must be a list of strings` };
      expect = c.expect;
    }
    const key = JSON.stringify([c.path, c.field]);
    if (seen.has(key)) return { error: `${at}: ${c.path ?? "the album"} ${c.field} is named twice` };
    seen.add(key);
    changes.push({ path: c.path as string | null, field: c.field, value: c.value, source: c.source as TagChoiceSource, expect });
  }
  return { files_from: filesFrom, releases, changes };
}

// ---- the checks ------------------------------------------------------------------------

export interface ValidateInput {
  /** The release's non-shadow files with their audio_hash keys. */
  files: readonly { path: string; audio_hash: string }[];
  /** tag_io's read of those files (by path). */
  reads: ReadonlyMap<string, TagReadFile>;
  /** commands-tags ID_FIELDS_FILL_ONLY: a source's album ID fills only the files without one (see the header). */
  albumIdFillOnly: boolean;
}

export interface ValidateResult {
  stored: TagChange[];
  applied: AppliedRow[];
  skipped: SkippedRow[];
}

const ALBUM_FIELD_SET: ReadonlySet<string> = new Set(ALBUM_FIELDS);
const TRACK_FIELD_SET: ReadonlySet<string> = new Set(TRACK_FIELDS);

/** The file's current value of `field` ([] when absent or unreadable). */
const currentOf = (read: TagReadFile | undefined, field: TagField): string[] => read?.fields?.[field]?.values ?? [];

/** Check `changes` against the release's files and their current tags (see the header). */
export function validateChanges(changes: readonly ProposedChange[], input: ValidateInput): ValidateResult {
  const keyOf = new Map(input.files.map((f) => [f.path, f.audio_hash]));
  const out: ValidateResult = { stored: [], applied: [], skipped: [] };
  const writable = (path: string): boolean => {
    const read = input.reads.get(path);
    return notWritableReason(keyOf.get(path)!, read ?? { refused: null, error: "unreadable" }) === null;
  };
  for (const c of changes) {
    const scope: TagChoiceScope = c.path === null ? "album" : "track";
    const skip = (path: string | null, reason: TagChoiceSkipReason) => out.skipped.push({ path, field: c.field, scope, reason });
    if (!(scope === "album" ? ALBUM_FIELD_SET : TRACK_FIELD_SET).has(c.field)) {
      skip(c.path, "unknown_field");
      continue;
    }
    const field = c.field as TagField;
    if (c.path !== null) {
      const expect = c.expect as string[];
      if (!keyOf.has(c.path)) skip(c.path, "bad_path");
      else if (!writable(c.path)) skip(c.path, "not_writable");
      else {
        const before = currentOf(input.reads.get(c.path), field);
        if (!sameValues(field, before, expect)) skip(c.path, "conflict");
        else {
          out.applied.push({ path: c.path, field, scope, before, after: c.value, source: c.source });
          const stored: TrackTagChange = { path: c.path, field, value: c.value, source: c.source, expect };
          out.stored.push(stored);
        }
      }
      continue;
    }
    const entries = c.expect as { value: string[]; paths: string[] }[];
    const named = entries.flatMap((e) => e.paths);
    if (named.length !== keyOf.size || new Set(named).size !== named.length || !named.every((p) => keyOf.has(p))) {
      skip(null, "bad_expect");
      continue;
    }
    const fillOnly = input.albumIdFillOnly && ID_FIELDS.has(field) && c.source !== "user" && c.value.length > 0;
    const kept: AlbumTagChange["expect"] = [];
    for (const e of entries) {
      const paths: string[] = [];
      for (const path of e.paths) {
        const before = currentOf(input.reads.get(path), field);
        if (fillOnly && e.value.length > 0 && before.length > 0) continue; // it keeps its ID
        if (!writable(path)) {
          skip(path, "not_writable");
          continue;
        }
        if (!sameValues(field, before, e.value)) {
          skip(path, "conflict");
          continue;
        }
        out.applied.push({ path, field, scope, before, after: c.value, source: c.source });
        paths.push(path);
      }
      if (paths.length > 0) kept.push({ value: e.value, paths });
    }
    if (kept.length > 0) out.stored.push({ path: null, field, value: c.value, source: c.source, expect: kept });
  }
  return out;
}

// ---- execute's expansion ----------------------------------------------------------------

export interface FileChange {
  path: string;
  field: TagField;
  value: string[];
  expect: string[];
  scope: TagChoiceScope;
}

/** Every stored change per file: an album change once per path of its expect entries, with that entry's value as expect. */
export function expandChanges(changes: readonly TagChange[]): FileChange[] {
  const out: FileChange[] = [];
  for (const c of changes) {
    if (c.path !== null) out.push({ path: c.path, field: c.field, value: c.value, expect: c.expect, scope: "track" });
    else for (const e of c.expect) for (const path of e.paths) out.push({ path, field: c.field, value: c.value, expect: e.value, scope: "album" });
  }
  return out;
}

// ---- the folder name (question 3) ---------------------------------------------------------

/**
 * `input` with the album-level choices of FOLDER_NAME_CHOICE_FIELDS in place
 * of its naming fields. A value's entries are joined with ", "; DATE gives
 * its leading year (`2004-05-06` -> `2004`). An empty value overrides
 * nothing: an absent album artist is not "no artist". Collection-choice
 * inputs (styles, genres, tier) are never touched.
 */
export function folderNameInput(input: AssignInput, choices: TagChoices | null | undefined): AssignInput {
  if (!choices) return input;
  const out = { ...input };
  for (const c of choices.changes) {
    if (c.path !== null) continue;
    const key = FOLDER_NAME_CHOICE_FIELDS[c.field];
    const entries = c.value.map((v) => v.trim()).filter((v) => v !== "");
    if (!key || entries.length === 0) continue;
    const joined = entries.join(", ");
    out[key] = key === "year" ? (joined.match(/^\d{4}/)?.[0] ?? joined) : joined;
  }
  return out;
}

/** Whether two inputs name a folder the same way (the FOLDER_NAME_CHOICE_FIELDS keys). */
export function sameFolderName(a: AssignInput, b: AssignInput): boolean {
  return Object.values(FOLDER_NAME_CHOICE_FIELDS).every((k) => a[k!] === b[k!]);
}

// ---- the status summary -------------------------------------------------------------------

export interface TagsSummary {
  chosen: number;
  stale: boolean;
  applied_at: string | null;
}

/** `status --json`'s `tags`: the stored changes' count, stale and applied_at; null without choices. */
export function tagsSummary(choices: TagChoices | null | undefined): TagsSummary | null {
  if (!choices) return null;
  return { chosen: choices.changes.length, stale: choices.stale === true, applied_at: choices.applied_at ?? null };
}
