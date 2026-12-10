// Undo store (tag plan, "Journal and undo"): one JSON file per tag write,
// in one dir per album, next to the journal:
// `<journal dir>/intake-undo/<sidecar_id>/<undo_id>.json`:
//   {undo_id, sidecar_id, release_dir, state, ts, cli_version,
//    files: [{path, audio_hash, before: {FIELD: [values]}, after: {...}}]}
// - Per album, so every lookup lists only the addressed album's dir (tag-apply
//   --undo, recovery's pending scan, `tags`' undo list, execute --resume's
//   "record exists"): the store grows with every write, and a scan of the
//   whole store over SMB would grow with it. Every release a tag write can
//   address has a sidecar id (a placed record always carries `sidecar_id`);
//   it is checked against SIDECAR_ID_RE before it becomes a path component,
//   and a record's own `sidecar_id` must be its dir's.
// - `undo_id` matches UNDO_ID_RE (`u_` + 12 hex); `path` is relative to
//   `release_dir` (isSafeRelPath); `before`/`after` hold only the fields
//   whose stored values changed, exactly as tag_io read them before and
//   after the write.
// - Execute writes a record with state "done" after its commit point, for
//   the tag choices it wrote to the library copies (commands-p3.ts).
// - A library write (src/libwrite.ts) writes it "pending" before its first
//   rename (write-ahead), then sets "done" after its journal line, or
//   "rolled_back" once everything is renamed back.
// - Additive fields: `undoes` (an undo's own write: the record it undid, so
//   recovery knows to journal `retag_undone`) and `undone_at` (set, to the
//   latest undo's time, when the record's write is undone; the record is
//   kept).
// - Written through a temp file, fsynced, then renamed: a killed write
//   leaves no record or the whole one.
// - Retention (question 9, working default): kept forever; nothing deletes
//   records (UNDO_RETENTION). A successful undo keeps the undone record.

import { closeSync, existsSync, fsyncSync, mkdirSync, openSync, readdirSync, readFileSync, writeSync } from "node:fs";
import { randomBytes } from "node:crypto";
import { dirname, join } from "node:path";
import { atomicWrite } from "./discogs.ts";
import type { FileChange } from "./tagchoices.ts";
import type { TagField, TagReadFile } from "./tagio.ts";
import { isSafeRelPath, SIDECAR_ID_RE } from "./util.ts";

export const UNDO_ID_RE = /^u_[0-9a-f]{12}$/;

/** The undo store's dir name, inside the journal's dir. */
export const UNDO_DIR_NAME = "intake-undo";

/** Question 9, working default: undo records are kept forever (no pruning exists). */
export const UNDO_RETENTION = "forever" as const;

export type FieldValuesMap = Partial<Record<TagField, string[]>>;

export interface UndoFile {
  path: string;
  audio_hash: string;
  before: FieldValuesMap;
  after: FieldValuesMap;
}

export type UndoState = "pending" | "done" | "rolled_back";

const UNDO_STATES: readonly UndoState[] = ["pending", "done", "rolled_back"];

export interface UndoRecord {
  undo_id: string;
  /** The album's sidecar id: also the name of the record's dir. */
  sidecar_id: string;
  release_dir: string;
  state: UndoState;
  ts: string;
  cli_version: string;
  /** Additive: on an undo's own write, the undo_id of the record it undid. */
  undoes?: string;
  /** Additive: when this record's write was last undone. */
  undone_at?: string;
  files: UndoFile[];
}

export function newUndoId(): string {
  return "u_" + randomBytes(6).toString("hex");
}

/** The undo store's root dir. */
export function undoDir(journalPath: string): string {
  return join(dirname(journalPath), UNDO_DIR_NAME);
}

/** Whether `id` is a sidecar id, so may name an album's dir in the store. */
export const isUndoAlbum = (id: string | null | undefined): id is string => typeof id === "string" && SIDECAR_ID_RE.test(id);

/** The dir of `sidecarId`'s records (validated: never a path). */
export function undoAlbumDir(journalPath: string, sidecarId: string): string {
  if (!isUndoAlbum(sidecarId)) throw new Error(`invalid sidecar id for the undo store: ${JSON.stringify(sidecarId)}`);
  return join(undoDir(journalPath), sidecarId);
}

/** The record file of `undoId` in `sidecarId`'s dir (both validated: never a path). */
export function undoPath(journalPath: string, sidecarId: string, undoId: string): string {
  if (!UNDO_ID_RE.test(undoId)) throw new Error(`invalid undo id: ${JSON.stringify(undoId)}`);
  return join(undoAlbumDir(journalPath, sidecarId), `${undoId}.json`);
}

export function undoRecordExists(journalPath: string, sidecarId: string, undoId: string): boolean {
  return existsSync(undoPath(journalPath, sidecarId, undoId));
}

/** Write `record` atomically into its album's dir (see the header); returns its path. */
export function writeUndoRecord(journalPath: string, record: UndoRecord): string {
  for (const f of record.files) if (!isSafeRelPath(f.path)) throw new Error(`undo record path is not relative: ${f.path}`);
  const file = undoPath(journalPath, record.sidecar_id, record.undo_id);
  mkdirSync(dirname(file), { recursive: true });
  atomicWrite(file, JSON.stringify(record, null, 2) + "\n", (tmp, text) => {
    const fd = openSync(tmp, "wx");
    try {
      writeSync(fd, text);
      fsyncSync(fd);
    } finally {
      closeSync(fd);
    }
  });
  return file;
}

/**
 * The undo record's files for `changes` (tagchoices.ts expandChanges), from
 * tag_io's reads of the files before and after the write: per file, the
 * named fields whose values differ (exactly). A file with none is left out.
 * A file either read could not give throws.
 */
export function undoFiles(
  changes: readonly FileChange[],
  before: ReadonlyMap<string, TagReadFile>,
  after: ReadonlyMap<string, TagReadFile>,
  keyOf: ReadonlyMap<string, string>,
): UndoFile[] {
  const fieldsOf = new Map<string, TagField[]>();
  for (const c of changes) {
    const list = fieldsOf.get(c.path) ?? [];
    if (!list.includes(c.field)) list.push(c.field);
    fieldsOf.set(c.path, list);
  }
  const out: UndoFile[] = [];
  for (const [path, fields] of fieldsOf) {
    const b = before.get(path)?.fields;
    const a = after.get(path)?.fields;
    if (!b || !a) throw new Error(`cannot read the tags of ${path} for the undo record`);
    const file: UndoFile = { path, audio_hash: keyOf.get(path)!, before: {}, after: {} };
    for (const field of fields) {
      if (JSON.stringify(b[field].values) === JSON.stringify(a[field].values)) continue;
      file.before[field] = b[field].values;
      file.after[field] = a[field].values;
    }
    if (Object.keys(file.before).length > 0) out.push(file);
  }
  return out;
}

const isObject = (x: unknown): x is Record<string, unknown> => typeof x === "object" && x !== null && !Array.isArray(x);
const isStrings = (x: unknown): x is string[] => Array.isArray(x) && x.every((v) => typeof v === "string");
const isValuesMap = (x: unknown): x is FieldValuesMap => isObject(x) && Object.values(x).every(isStrings);

/**
 * The record of `undoId` in `sidecarId`'s dir, or null when there is none,
 * the sidecar id is not one (null for a release without one), or the file is
 * not a well-formed record of that id and album (a torn or hand-edited file
 * is never acted on).
 */
export function readUndoRecord(journalPath: string, sidecarId: string | null, undoId: string): UndoRecord | null {
  if (!isUndoAlbum(sidecarId)) return null;
  let doc: unknown;
  try {
    doc = JSON.parse(readFileSync(undoPath(journalPath, sidecarId, undoId), "utf8"));
  } catch {
    return null;
  }
  if (!isObject(doc) || doc.undo_id !== undoId || doc.sidecar_id !== sidecarId) return null;
  if (typeof doc.release_dir !== "string" || typeof doc.ts !== "string") return null;
  if (!UNDO_STATES.includes(doc.state as UndoState)) return null;
  if (doc.undoes !== undefined && (typeof doc.undoes !== "string" || !UNDO_ID_RE.test(doc.undoes))) return null;
  if (!Array.isArray(doc.files)) return null;
  for (const f of doc.files) {
    if (!isObject(f) || typeof f.path !== "string" || !isSafeRelPath(f.path) || typeof f.audio_hash !== "string") return null;
    if (!isValuesMap(f.before) || !isValuesMap(f.after)) return null;
  }
  return doc as unknown as UndoRecord;
}

/**
 * Every well-formed record of `sidecarId`'s album: its dir only (none when
 * it does not exist, or for a release without a sidecar id).
 */
export function listUndoRecords(journalPath: string, sidecarId: string | null): UndoRecord[] {
  if (!isUndoAlbum(sidecarId)) return [];
  let names: string[];
  try {
    names = readdirSync(undoAlbumDir(journalPath, sidecarId));
  } catch {
    return [];
  }
  const out: UndoRecord[] = [];
  for (const n of names.sort()) {
    const m = n.match(/^(u_[0-9a-f]{12})\.json$/);
    const rec = m ? readUndoRecord(journalPath, sidecarId, m[1]!) : null;
    if (rec) out.push(rec);
  }
  return out;
}

/** The number of field changes a record holds: every (file, field) pair. */
export function tagChangeCount(record: Pick<UndoRecord, "files">): number {
  return record.files.reduce((n, f) => n + Object.keys(f.after).length, 0);
}
