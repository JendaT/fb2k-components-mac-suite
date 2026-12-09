// `intake tag-apply` (tag plan steps 8 and 9): store the tag choices the
// dialog made (or "apply all better") in the sidecar before placement, or
// clear them; write them to a release in the library; undo a write; recover
// an interrupted one. Execute writes stored choices to the library copies
// (commands-p3.ts); library writes, undo and recovery are src/libwrite.ts.
// In the command surface since CLI 0.4.0 (amendment 004).
//
// `intake tag-apply (<id|root> | --release-dir <abs>) (--choices <file> |
//  --all-better [--fields F,...] [--mb <id>] [--discogs <id>]
//  [--files-from income|library] | --clear | --undo <undo_id> | --recover)
//  [--remember-artist] [--offline] [--dry-run] --json`
//
// - One release, addressed as `tags` addresses it (src/address.ts). `new`,
//   `placing` and `rejected` are E_BAD_STATUS; a library release whose tier
//   root is not mounted is E_NO_TARGET.
// - Stale comparisons (amendment 004 item 3, Q10 a): a caller that showed a
//   comparison states which files it showed, `files_from` in the choices
//   file or `--files-from` with `--all-better` (copied from the `tags`
//   reply or the dry-run preview). When that is not the release's
//   `files_from` now (an album placed since the window compared its income
//   copy), the call is E_BAD_STATUS ("reopen the comparison") and nothing
//   is stored or written; a library form has run its recovery first. Not
//   stated: the release's current state decides (terminal use).
//
// Before placement (`resolved`, `proposed`, `approved`):
// - Under the album lock (commands-p2 lockRoot, command `tag-apply`) the
//   sidecar is re-read, the status checked again, the files' current tags
//   read through tag_io (which also checks the writer: tag_io must start and
//   import mutagen, else E_TAG_WRITER, at once rather than at a detached
//   execute), the changes checked (src/tagchoices.ts validateChanges) and
//   the set stored as `tag_choices` {made_at, by, releases, applied_at: null,
//   changes}. A second apply replaces the set; `--clear` removes it. Status
//   and needs_review are untouched; the sidecar's history gets
//   `tag_choices_stored` or `tag_choices_cleared`.
// - `--choices <file>`: the dialog's choices (tagchoices.ts header), `by:
//   "user"`, `releases` from the file. A `source: "user"` value is stored as
//   typed.
// - `--all-better`: the comparison `tags` builds (commands-tags comparator,
//   with `--mb`/`--discogs`); then hints.ts selectAllBetter with `--fields`.
//   Each selected row becomes a change whose expect is the current value the
//   comparison showed; `by: "all-better"`; `releases` the ones the comparison
//   used. selectAllBetter's `ambiguous` rows are reported as skipped; the
//   rows it leaves out by design (an artist field not named, typography, an
//   ID3v2.3 join, an id change) are not rows: they were never "better" to
//   apply. A MusicBrainz release that is a search hit (`search: true`)
//   farther than `assign.shim_accept_distance` (the bar identify accepts a
//   match at) is shown by `tags` but gives apply-all nothing: each row it
//   would have taken is reported skipped `weak_match` (one per album field,
//   or per file and field), unless another source's row changes that field,
//   and `releases.mb` is stored null. `--mb` and the identification's
//   release are taken at any distance. The
//   comparison and the selection run with no album lock held, in every form
//   (see "Every form" below).
// - Folder name (question 3, tagchoices.ts FOLDER_NAME_CHOICE_FIELDS):
//   album-level choices of ALBUMARTIST, ALBUM, DATE, LABEL and CATALOGNUMBER
//   name the target folder, never the collection. When the root has a
//   proposal and a store or clear changes that naming, the proposal's
//   target_path is rebuilt (retarget) and the reply's `target_path` is
//   {before, after}; else null. A rebuilt target on a missing or unmounted
//   tier root: E_NO_TARGET, nothing stored.
// - `--recover`: nothing is owed before placement: `mode: "recovered"`,
//   `recovered: null`. `--undo`: E_BAD_STATUS (undo records are about
//   library files).
//
// In the library (a `placed`/`gc_done` sidecar, an id found through the
// journal, `--release-dir`):
// - Every form but `--dry-run` takes the album lock (by sidecar id; a
//   release known only through the journal by the record's sidecar_id) and
//   recovers the release's interrupted writes first, before its files are
//   checked (address.ts prepareLibrary; libwrite.ts recoverDir). `recovered`
//   says what that did: "finished", "rolled_back" or null.
// - `--choices`/`--all-better`: the same checks as before placement against
//   the library files' tags (bad_path, unknown_field, not_writable,
//   bad_expect, the album expect list, conflict), then the two-phase write
//   (libwrite.ts writeLibrary). Nothing is stored in the sidecar. For
//   `--all-better` the lock taken while addressing is let go for the
//   comparison and taken again (with another recovery) for the checks and
//   the write.
//   `mode: "written"`, `undo_id` the new undo record (null when no value
//   changed). A field tag_io finds changed at write time is skipped
//   `conflict`.
// - `--undo <undo_id>`: the record is looked up in the release's own dir of
//   the undo store (src/undo.ts: per album, by sidecar id), so an unknown id
//   and another album's id are both E_NOT_FOUND; it must be "done" (else
//   E_BAD_ARGS). For each of its fields whose current value
//   still equals the record's `after`, the field is written back to
//   `before` through the same two-phase write; the others are skipped
//   `changed_since` (also every field of a file whose audio_hash key is not
//   the record's), a file no longer in the release `bad_path`. Rows carry
//   `source: "undo"`. Journal `retag_undone`; the undone record gains
//   `undone_at` and is kept. The undo's own write gets an undo record of
//   its own (`undo_id` in the reply, `redo_id` in the journal), so an undo
//   can be undone. `mode: "undone"`. Nothing applicable: E_UNDO_CONFLICT
//   or E_NO_CHANGES (see the reply below). Works for execute-written
//   records as for library writes.
// - `--recover`: recovery only, `mode: "recovered"`.
// - `--clear`: E_BAD_STATUS after the recovery (stored choices exist only
//   before placement).
//
// Every form:
// - Album IDs fill only (commands-tags ID_FIELDS_FILL_ONLY, tagchoices.ts
//   header): a MUSICBRAINZ_ALBUMID or DISCOGS_RELEASE_ID from a source goes
//   only to the files without one, with `--choices` as with `--all-better`,
//   so the `applied` rows (a dry run's too) name the files it fills. The
//   others get no row. `--undo` restores whatever the write replaced.
// - `--all-better` never holds the album lock while it compares: the
//   MusicBrainz and Discogs lookups can wait minutes (the Discogs rate
//   limit), and any other writer of the album (an auto-propose, a user
//   action) would get E_LOCKED after 5 s. The changes are selected first;
//   then the lock is taken, the sidecar re-read (before placement) and the
//   changes checked against the files as they are now: the store-time
//   expect check and tag_io's compare-and-set turn whatever changed in
//   between into `conflict` rows. A status that changed between addressing
//   and the lock is always E_BAD_STATUS (amendment 004 Q10 a): a root placed
//   meanwhile is not written, whatever `files_from` says. `--choices` does
//   no lookups and is checked under the lock as before.
// - `--remember-artist` (and every apply when REMEMBER_SPELLING_ONLY_WHEN_ASKED
//   is false): each value entry of every applied ARTIST/ALBUMARTIST change is
//   remembered in artist-spelling.yaml (rules.ts rememberSpelling) and the
//   list saved after the store or write. `replaced_spellings` lists every
//   spelling it replaced, in order (the singular `replaced_spelling` was
//   dropped, amendment 004 Q8).
// - `--dry-run`: the same reply, `mode` what would happen. Nothing is
//   written (no sidecar, no library file, no undo record or journal line, no
//   spelling file), no lock is taken, nothing is recovered; `issues` has
//   `recovery_pending` when a library release is owed recovery, or
//   `write_in_progress` when the write owed is one a live `tag-apply` is
//   running (the album's lock, read without taking it: libwrite.ts
//   recoveryIssue).
// - Reply (`data`, one object): {id, root_path, release_dir, mode,
//   recovered, applied, skipped, target_path, replaced_spellings, undo_id,
//   issues}. `issues` is additive (amendment 004 item), [] but for a dry
//   run's `recovery_pending` or `write_in_progress`. Exit 0, also with
//   skipped rows (a partial apply).
// - Nothing applicable (amendment 004 item 7, Q2 b): exit 2, nothing
//   stored or written (but the recovery a library form ran first).
//   E_TAG_CONFLICT (E_UNDO_CONFLICT for --undo) when a skipped row is
//   `conflict` or `changed_since` (also when the helper's compare-and-set
//   found every change changed at write time); E_NO_CHANGES otherwise: no
//   better row for --all-better, every file already has the album ID
//   picked, or every change skipped for another reason (ambiguous,
//   weak_match, not_writable, bad_path, unknown_field, bad_expect). The
//   swap's size/mtime check (libwrite.ts) is E_TAG_CONFLICT
//   (E_UNDO_CONFLICT for --undo) too, the write rolled back as a whole.
//   Exit 2 carries `data: null` (doc 03), so the skipped
//   rows are listed in the error's message, for display only
//   (`<path|album> <FIELD>: <reason>; ...`).

import { readFileSync } from "node:fs";
import { resolveReleases, tagTempIds, type Release } from "./address.ts";
import { type CommandResult, type CommonOpts } from "./commands.ts";
import { assignInput, diskLibraryProbe, lockRoot, refreshTarget, targetInput, writeSidecarWithEvent, type RootRef } from "./commands-p2.ts";
import { comparator, ID_FIELDS_FILL_ONLY, releaseIdProblem, type TagsDeps, type TagsRelease } from "./commands-tags.ts";
import { loadAssignConfig, loadP3Config, rulesDir } from "./config.ts";
import { fold } from "./fold.ts";
import { sameValues, selectAllBetter, type CandidateSource, type FieldRow } from "./hints.ts";
import { recoverDir, recoveryIssue, tempAlbum, writeLibrary } from "./libwrite.ts";
import { acquireLock, isLockName, LockBusyError, lockedError, lockNameForDir, type LockHandle } from "./lock.ts";
import { loadArtistSpelling, rememberSpelling, saveArtistSpelling, type ArtistSpelling } from "./rules.ts";
import type { LibraryProbe } from "./layout.ts";
import {
  expandChanges, FILES_FROM, folderNameInput, parseChoicesFile, sameFolderName, validateChanges, type AppliedRow, type ChoicesFile, type FileChange,
  type FilesFrom, type ProposedChange, type SkippedRow, type TagChoiceScope,
} from "./tagchoices.ts";
import {
  ALBUM_FIELDS, notWritableReason, subprocessTagIo, TAG_FIELDS, TagIoError, type TagField, type TagIoClient, type TagReadFile,
} from "./tagio.ts";
import { targetTierProblem } from "./tierroot.ts";
import type { JsonError, Sidecar, Status, TagChoices } from "./types.ts";
import { listUndoRecords, readUndoRecord, UNDO_ID_RE, type UndoRecord } from "./undo.ts";
import { isoLocal } from "./util.ts";

/**
 * Question 8, working default: a spelling is remembered only with
 * `--remember-artist`. false: every stored ARTIST/ALBUMARTIST change is.
 */
export const REMEMBER_SPELLING_ONLY_WHEN_ASKED = true;

/** The statuses tag-apply's before-placement form works on. */
const BEFORE_PLACEMENT: ReadonlySet<Status> = new Set<Status>(["resolved", "proposed", "approved"]);

/** Statuses refused in every form (placing is refused by the addressing). */
const REFUSED: ReadonlySet<Status> = new Set<Status>(["new", "rejected"]);

/** Sidecar statuses whose release is in the library (address.ts). */
const LIBRARY: ReadonlySet<Status> = new Set<Status>(["placed", "gc_done"]);

/** The fields `remember` reads. */
const ARTIST_FIELDS: ReadonlySet<TagField> = new Set<TagField>(["ARTIST", "ALBUMARTIST"]);

const ALBUM_FIELD_SET: ReadonlySet<string> = new Set(ALBUM_FIELDS);

const USAGE =
  "usage: intake tag-apply (<id|root> | --release-dir <abs>) (--choices <file> | --all-better [--fields F,...] [--mb <id>] [--discogs <id>] " +
  "[--files-from income|library] | --clear | --undo <undo_id> | --recover) [--remember-artist] [--offline] [--dry-run] --json";

export interface TagApplyOpts extends CommonOpts {
  choices: string | null;
  allBetter: boolean;
  fields: string | null;
  clear: boolean;
  rememberArtist: boolean;
  undo: string | null;
  recover: boolean;
  mb: string | null;
  discogs: string | null;
  releaseDir: string | null;
  /**
   * Caches only, as `tags --offline`: the `--all-better` comparison reads the
   * MB and Discogs caches and makes no request (so the dialog's preview can
   * stay offline), and `--release-dir` skips the hash lookup.
   */
  offline?: boolean;
  /** `--files-from income|library` (with --all-better): the files the comparison showed (see the header). */
  filesFrom?: string | null;
}

export interface TagApplyDeps extends TagsDeps {
  /** Collection dir listings for the folder-name rule's target rebuild; default diskLibraryProbe(). */
  library?: LibraryProbe;
}

export interface TagApplyData {
  id: string | null;
  root_path: string | null;
  release_dir: string | null;
  mode: "stored" | "cleared" | "written" | "undone" | "recovered";
  recovered: "finished" | "rolled_back" | null;
  applied: AppliedRow[];
  skipped: SkippedRow[];
  target_path: { before: string | null; after: string | null } | null;
  /** Every spelling --remember-artist replaced, in order (amendment 004). */
  replaced_spellings: string[];
  undo_id: string | null;
  /** Additive (amendment 004 item): `recovery_pending` or `write_in_progress` on a dry run of a library release owed recovery (libwrite.ts recoveryIssue). */
  issues: string[];
}

function fail(code: string, msg: string, path: string | null = null): CommandResult<null> {
  return { data: null, errors: [{ code, msg, path }], exitCode: 2 };
}

const ok = (data: TagApplyData): CommandResult<TagApplyData> => ({ data, errors: [], exitCode: 0 });

/** `--fields F,...` as fields, or the E_BAD_ARGS message. */
function parseFields(list: string): TagField[] | string {
  const names = list.split(",").map((s) => s.trim()).filter(Boolean);
  if (names.length === 0) return "--fields needs at least one field name";
  const unknown = names.filter((n) => !(TAG_FIELDS as readonly string[]).includes(n));
  if (unknown.length > 0) return `--fields: unknown field ${unknown.join(", ")} (fields: ${TAG_FIELDS.join(", ")})`;
  return names as TagField[];
}

/** The tag reads of `files` in `dir`, by path; a TagIoError throws. */
async function readTags(tagIo: TagIoClient, dir: string, files: readonly string[]): Promise<Map<string, TagReadFile>> {
  const reply = await tagIo.read(dir, [...files]);
  return new Map(reply.files.map((f) => [f.path, f]));
}

/** The skipped rows as the "nothing applicable" message lists them. */
function skippedText(rows: readonly SkippedRow[]): string {
  return rows.map((r) => `${r.path ?? "album"} ${r.field}: ${r.reason}`).join("; ");
}

/** Skip reasons that make "nothing applicable" a conflict (amendment 004 Q2 b). */
const CONFLICT_REASONS: ReadonlySet<SkippedRow["reason"]> = new Set<SkippedRow["reason"]>(["conflict", "changed_since"]);

/**
 * Nothing applicable (see the header): E_TAG_CONFLICT, or E_UNDO_CONFLICT
 * for an undo, when a skipped row is a conflict; else E_NO_CHANGES.
 */
function nothingApplies(skipped: readonly SkippedRow[], undo: boolean, msg: string, path: string): CommandResult<null> {
  const conflict = skipped.some((r) => CONFLICT_REASONS.has(r.reason));
  return fail(conflict ? (undo ? "E_UNDO_CONFLICT" : "E_TAG_CONFLICT") : "E_NO_CHANGES", msg, path);
}

/** "nothing to apply: ..." for the changes a call proposed, none of them stored: each skipped, or an album ID every file has. */
function nothingToApplyText(proposed: readonly ProposedChange[], skipped: readonly SkippedRow[]): string {
  if (skipped.length > 0) return `nothing to apply: ${skipped.length} change(s) skipped (${skippedText(skipped)})`;
  return `nothing to apply: ${proposed.length > 0 ? "every file already has an album ID" : "the comparison has no better rows"}`;
}

/**
 * Whether apply-all takes nothing from the comparison's MusicBrainz release:
 * a search hit farther than `acceptDistance` (see the header).
 */
function weakMbRelease(row: Pick<TagsRelease, "sources">, acceptDistance: number): boolean {
  const mb = row.sources.find((s) => s.key === "mb");
  return mb?.key === "mb" && mb.search && mb.release_id !== null && !(mb.distance !== null && mb.distance <= acceptDistance);
}

/** The changes "apply all better" takes from a comparison, with the rows it skips as ambiguous or weak_match. */
function allBetterChanges(
  row: TagsRelease,
  fields: TagField[] | undefined,
  acceptDistance: number,
): { changes: ProposedChange[]; skipped: SkippedRow[] } {
  type Row = FieldRow & { expect: ProposedChange["expect"] };
  const rows: Row[] = [];
  for (const a of row.album) for (const c of a.candidates) rows.push({ ...c, path: null, field: a.field, expect: a.current });
  for (const t of row.tracks) {
    for (const f of t.fields) for (const c of f.candidates) rows.push({ ...c, path: t.path, field: f.field, expect: f.current });
  }
  const weakSources = weakMbRelease(row, acceptDistance) ? new Set<CandidateSource>(["mb"]) : undefined;
  const picked = selectAllBetter(rows, { fields, weakSources });
  const skipped: SkippedRow[] = [];
  // One row per album field, or per file and field; none for a field another source's row changes.
  const seen = new Set<string>(picked.changes.map((c) => JSON.stringify([c.path, c.field])));
  for (const reason of ["ambiguous", "weak_match"] as const) {
    for (const s of picked.skipped) {
      if (s.reason !== reason) continue;
      const key = JSON.stringify([s.path, s.field]);
      if (seen.has(key)) continue;
      seen.add(key);
      skipped.push({ path: s.path, field: s.field, scope: s.path === null ? "album" : "track", reason });
    }
  }
  const changes = picked.changes.map((c): ProposedChange => ({ path: c.path, field: c.field, value: c.value, source: c.source, expect: c.expect }));
  return { changes, skipped };
}

/**
 * Remember each value entry of the ARTIST/ALBUMARTIST changes on the
 * spelling list (loaded from `rdir`), noting replaced spellings in `reply`.
 * Returns the list when it changed (the caller saves it), else null.
 */
function rememberSpellings(changes: readonly { field: TagField; value: string[] }[], rdir: string, reply: TagApplyData): ArtistSpelling | null {
  const spelling = loadArtistSpelling(rdir);
  let dirty = false;
  for (const c of changes) {
    if (!ARTIST_FIELDS.has(c.field)) continue;
    for (const name of c.value) {
      if (fold(name) === "") continue;
      const before = spelling.canonical.length;
      const old = rememberSpelling(spelling, name);
      if (old !== null) reply.replaced_spellings.push(old);
      if (old !== null || spelling.canonical.length !== before) dirty = true;
    }
  }
  return dirty ? spelling : null;
}

/**
 * The album locks and recoveries of the library releases a non-dry call
 * addresses (address.ts prepareLibrary): each lock is taken once and held
 * until release(); each dir's recovery outcome is kept for the reply.
 */
interface LibrarySession {
  prepare: (dir: string, id: string | null, errors: JsonError[]) => Promise<boolean>;
  recovered: (dir: string) => "finished" | "rolled_back" | null;
  /** Let go of every lock held so far (the outcomes are kept); a later prepare takes its lock again. */
  unlock: () => void;
  release: () => void;
}

function librarySession(): LibrarySession {
  const locks: LockHandle[] = [];
  const held = new Set<string>();
  const outcomes = new Map<string, "finished" | "rolled_back">();
  const unlock = () => {
    for (const l of locks.splice(0).reverse()) l.release();
    held.clear();
  };
  return {
    async prepare(dir, id, errors) {
      const journalPath = loadP3Config().journal_path;
      if (!journalPath) return true; // the addressing reports E_NO_JOURNAL
      let sid = id;
      if (sid === null) {
        // The hash lookup, before hashing: only an interrupted write can be
        // seen here, and its temp dir names the album (libwrite.ts tempAlbum).
        const temps = tagTempIds(dir);
        if (temps.length === 0) return true;
        sid = temps.map((t) => tempAlbum(dir, t)).find((x) => x !== null) ?? null;
      }
      const name = sid !== null && isLockName(sid) ? sid : lockNameForDir(dir);
      if (!held.has(name)) {
        try {
          locks.push(acquireLock(name, { command: "tag-apply" }));
        } catch (e) {
          if (!(e instanceof LockBusyError)) throw e;
          errors.push(lockedError(dir, e));
          return false;
        }
        held.add(name);
      }
      const r = recoverDir(dir, sid, journalPath);
      if (r.recovered && outcomes.get(dir) !== "rolled_back") outcomes.set(dir, r.recovered);
      if (r.error) {
        errors.push(r.error);
        return false;
      }
      return true;
    },
    recovered: (dir) => outcomes.get(dir) ?? null,
    unlock,
    release: unlock,
  };
}

export async function cmdTagApply(args: string[], opts: TagApplyOpts, deps: TagApplyDeps = {}): Promise<CommandResult<TagApplyData | null>> {
  // -- the form --
  const forms = [opts.choices !== null, opts.allBetter, opts.clear, opts.undo !== null, opts.recover].filter(Boolean).length;
  if (forms === 0) return fail("E_BAD_ARGS", USAGE);
  if (forms > 1) return fail("E_BAD_ARGS", "give one of --choices, --all-better, --clear, --undo, --recover");
  if (opts.undo !== null && !UNDO_ID_RE.test(opts.undo)) return fail("E_BAD_ARGS", `--undo takes an undo id (u_ and 12 hex digits): ${opts.undo}`);
  const filesFromArg = opts.filesFrom ?? null;
  if (!opts.allBetter && (opts.fields !== null || opts.mb !== null || opts.discogs !== null || filesFromArg !== null))
    return fail("E_BAD_ARGS", "--fields, --mb, --discogs and --files-from go with --all-better");
  if (filesFromArg !== null && !FILES_FROM.includes(filesFromArg as FilesFrom))
    return fail("E_BAD_ARGS", `--files-from takes income or library: ${filesFromArg}`);
  if (opts.rememberArtist && opts.choices === null && !opts.allBetter) return fail("E_BAD_ARGS", "--remember-artist goes with --choices or --all-better");
  if (opts.releaseDir === null && args.length !== 1) return fail("E_BAD_ARGS", `tag-apply takes exactly one release. ${USAGE}`);
  const badId = releaseIdProblem(opts);
  if (badId) return fail("E_BAD_ARGS", badId);
  let fields: TagField[] | undefined;
  if (opts.fields !== null) {
    const parsed = parseFields(opts.fields);
    if (typeof parsed === "string") return fail("E_BAD_ARGS", parsed);
    fields = parsed;
  }
  let file: ChoicesFile | null = null;
  if (opts.choices !== null) {
    let text: string;
    try {
      text = readFileSync(opts.choices, "utf8");
    } catch {
      return fail("E_NOT_FOUND", "choices file not found or unreadable", opts.choices);
    }
    const parsed = parseChoicesFile(text);
    if ("error" in parsed) return fail("E_BAD_ARGS", parsed.error, opts.choices);
    file = parsed;
  }
  const applying = opts.choices !== null || opts.allBetter;
  const remember = applying && (opts.rememberArtist || !REMEMBER_SPELLING_ONLY_WHEN_ASKED);
  const rdir = rulesDir();
  if (remember && !rdir) return fail("E_NO_RULES", "rules dir not found (INTAKE_RULES_DIR or ~/.config/intake/config.toml): no spelling list to remember in");

  // -- the release (a library one: locked and recovered while it is resolved) --
  const errors: JsonError[] = [];
  // The comparison loads the spelling list first: a malformed one is E_BAD_RULES before anything else.
  const offline = opts.offline === true;
  const compare = opts.allBetter ? comparator({ offline, refresh: false, mb: opts.mb, discogs: opts.discogs }, deps) : null;
  const session = opts.dryRun ? null : librarySession();
  try {
    const releases = await resolveReleases(
      args, { releaseDir: opts.releaseDir, offline }, errors, { ...deps, ...(session ? { prepareLibrary: session.prepare } : {}) },
    );
    if (errors.length > 0) return { data: null, errors, exitCode: 2 };
    if (releases.length !== 1) return fail("E_BAD_ARGS", "tag-apply takes exactly one release (this ref names several)");
    const release = releases[0]!;
    if (release.status !== null && REFUSED.has(release.status))
      return fail("E_BAD_STATUS", `cannot apply tags from status ${release.status}`, release.root_path);
    const stated = (filesFromArg as FilesFrom | null) ?? file?.files_from ?? null;
    if (stated !== null && stated !== release.files_from) return fail("E_BAD_STATUS", staleMessage(stated), release.root_path ?? release.release_dir);
    const pending: Pending = { file, compare, fields, remember, rdir, proposed: null };
    if (applying) {
      // The changes, before the checks and the write. --all-better's comparison
      // runs with no album lock held (see "Every form"): the lock taken while
      // addressing is let go, and taken again (with another recovery) after.
      if (opts.allBetter) session?.unlock();
      pending.proposed = await proposedChanges(release, pending, errors);
      if (!pending.proposed) return { data: null, errors, exitCode: 2 };
      if (opts.allBetter && session && release.files_from === "library" && !(await session.prepare(release.release_dir!, release.id, errors)))
        return { data: null, errors, exitCode: 2 };
    }
    if (release.files_from === "library") return await libraryApply(release, opts, deps, pending, session?.recovered(release.release_dir!) ?? null);
    return await beforePlacement(release, opts, deps, pending);
  } finally {
    session?.release();
  }
}

/** The E_BAD_STATUS message for a comparison of `stated` files that the release no longer has (see the header). */
function staleMessage(stated: FilesFrom): string {
  return stated === "income"
    ? "placed since the comparison: the release is in the library now; reopen the comparison"
    : "the comparison showed a library release, but this release is before placement; reopen the comparison";
}

/** What a --choices or --all-better call proposes (proposedChanges). */
interface Proposed {
  proposed: ProposedChange[];
  preSkipped: SkippedRow[];
  releasesUsed: TagChoices["releases"];
}

interface Pending {
  file: ChoicesFile | null;
  compare: ReturnType<typeof comparator> | null;
  fields: TagField[] | undefined;
  remember: boolean;
  rdir: string | null;
  /** The changes of a --choices or --all-better call, selected before the lock; null for the other forms. */
  proposed: Proposed | null;
}

/** The changes a --choices or --all-better call proposes (the comparison: may wait on the network); null after pushing errors. */
async function proposedChanges(release: Release, p: Pending, errors: JsonError[]): Promise<Proposed | null> {
  if (!p.compare) return { proposed: p.file?.changes ?? [], preSkipped: [], releasesUsed: p.file?.releases ?? { mb: null, discogs: null } };
  const row = await p.compare(release, errors);
  if (!row) return null;
  const accept = loadAssignConfig().shim_accept_distance;
  const { changes, skipped } = allBetterChanges(row, p.fields, accept);
  const id = (key: "mb" | "discogs") => {
    const s = row.sources.find((x) => x.key === key);
    return s && "release_id" in s ? s.release_id : null;
  };
  // A MusicBrainz release apply-all took nothing from is not one the choices came from.
  return { proposed: changes, preSkipped: skipped, releasesUsed: { mb: weakMbRelease(row, accept) ? null : id("mb"), discogs: id("discogs") } };
}

// ---- before placement ------------------------------------------------------------------

async function beforePlacement(release: Release, opts: TagApplyOpts, deps: TagApplyDeps, p: Pending): Promise<CommandResult<TagApplyData | null>> {
  if (!BEFORE_PLACEMENT.has(release.status!)) return fail("E_BAD_STATUS", `cannot apply tags from status ${release.status}`, release.root_path);
  if (opts.undo !== null) {
    return fail("E_BAD_STATUS", `cannot undo from status ${release.status}: undo records are about a release in the library`, release.root_path);
  }
  const root: RootRef = { dir: release.root_path!, sidecarPath: release.sidecar_path!, sidecar: release.sidecar! };
  if (opts.recover) return ok(emptyReply(release, "recovered"));

  // -- under the lock (the changes were selected before it: cmdTagApply) --
  const errors: JsonError[] = [];
  const lock = lockRoot(root, "tag-apply", opts.dryRun, errors);
  if (!lock) return { data: null, errors, exitCode: 2 };
  try {
    return await storeLocked(root, opts, deps, p);
  } catch (e) {
    if (!(e instanceof TagIoError)) throw e;
    return fail("E_TAG_WRITER", `the tag I/O helper failed: ${e.message}`, root.dir);
  } finally {
    lock.release();
  }
}

function emptyReply(release: Release, mode: TagApplyData["mode"]): TagApplyData {
  return {
    id: release.id, root_path: release.root_path, release_dir: release.release_dir, mode, recovered: null, applied: [], skipped: [],
    target_path: null, replaced_spellings: [], undo_id: null, issues: [],
  };
}

async function storeLocked(root: RootRef, opts: TagApplyOpts, deps: TagApplyDeps, p: Pending): Promise<CommandResult<TagApplyData | null>> {
  const sc: Sidecar = root.sidecar;
  if (!BEFORE_PLACEMENT.has(sc.status)) {
    // A status change between addressing and the lock is always E_BAD_STATUS (amendment 004 Q10 a): a root placed meanwhile is not written.
    const msg = LIBRARY.has(sc.status)
      ? `placed meanwhile (status ${sc.status}): the release is in the library now; reopen the comparison`
      : `cannot apply tags from status ${sc.status}`;
    return fail("E_BAD_STATUS", msg, root.dir);
  }
  const reply: TagApplyData = {
    id: sc.id, root_path: root.dir, release_dir: null, mode: opts.clear ? "cleared" : "stored", recovered: null, applied: [], skipped: [],
    target_path: null, replaced_spellings: [], undo_id: null, issues: [],
  };

  if (opts.clear) {
    const old = sc.tag_choices;
    if (old) {
      delete sc.tag_choices;
      const problem = retarget(root, old, reply, deps);
      if (problem) return { data: null, errors: [problem], exitCode: 2 };
      writeSidecarWithEvent(root, "tag_choices_cleared", opts.dryRun);
    }
    return ok(reply);
  }

  // The files as the sidecar has them now (a resolve --force may have changed them since the early read).
  const proposed = p.proposed!;
  const files = sc.files.filter((f) => !f.quality_shadow).map((f) => ({ path: f.path, audio_hash: f.audio_hash }));
  const reads = await readTags(deps.tagIo ?? subprocessTagIo(), root.dir, files.map((f) => f.path));
  const checked = validateChanges(proposed.proposed, { files, reads, albumIdFillOnly: ID_FIELDS_FILL_ONLY });
  reply.applied = checked.applied;
  reply.skipped = [...proposed.preSkipped, ...checked.skipped];
  // Doc 03: exit 2 carries `data: null`, so the skipped rows go into the message.
  if (checked.stored.length === 0) return nothingApplies(reply.skipped, false, nothingToApplyText(proposed.proposed, reply.skipped), root.dir);
  const old = sc.tag_choices;
  sc.tag_choices = {
    made_at: isoLocal(), by: opts.allBetter ? "all-better" : "user", releases: proposed.releasesUsed, applied_at: null, changes: checked.stored,
  };
  const problem = retarget(root, old, reply, deps);
  if (problem) return { data: null, errors: [problem], exitCode: 2 };

  // Spellings: remembered on the list in memory now, saved after the sidecar.
  const spelling = p.remember ? rememberSpellings(checked.stored, p.rdir!, reply) : null;
  writeSidecarWithEvent(root, "tag_choices_stored", opts.dryRun);
  if (spelling && !opts.dryRun) saveArtistSpelling(p.rdir!, spelling);
  return ok(reply);
}

/**
 * The folder-name rule at store time (question 3): when the root has a
 * proposal and its stored choices (already set on the sidecar, `old` the
 * ones they replace) name the folder differently, the proposal's target is
 * rebuilt (commands-p2 refreshTarget: same collection, the library read
 * now) and reply.target_path set to {before, after} when it changed. A
 * rebuilt target on a missing or unmounted tier root is refused with
 * E_NO_TARGET, as propose refuses it: an unmounted share reads as an empty
 * library, so its layout cannot be trusted. Returns that error, or null.
 */
function retarget(root: RootRef, old: TagChoices | undefined, reply: TagApplyData, deps: TagApplyDeps): JsonError | null {
  const p = root.sidecar.proposal;
  if (!p || sameFolderName(folderNameInput(assignInput(root), old), targetInput(root))) return null;
  const cfg = loadAssignConfig();
  const before = p.target_path;
  refreshTarget(root, deps.library ?? diskLibraryProbe(), cfg);
  const problem = p.target_path ? targetTierProblem(p.target_path, cfg.tiers, deps.mountFs) : null;
  if (problem) return { code: "E_NO_TARGET", msg: `cannot rename the target folder: ${problem}`, path: root.dir };
  if (p.target_path !== before) reply.target_path = { before, after: p.target_path };
  return null;
}

// ---- in the library ----------------------------------------------------------------------

const scopeOf = (field: string): TagChoiceScope => (ALBUM_FIELD_SET.has(field) ? "album" : "track");

/**
 * An undo's changes (see the header): for each field of each file of
 * `record`, the record's `before` when the file still has its `after`.
 */
function undoChanges(
  record: UndoRecord,
  release: Release,
  reads: ReadonlyMap<string, TagReadFile>,
): { changes: FileChange[]; applied: AppliedRow[]; skipped: SkippedRow[] } {
  const keyOf = new Map(release.files.map((f) => [f.path, f.audio_hash]));
  const out = { changes: [] as FileChange[], applied: [] as AppliedRow[], skipped: [] as SkippedRow[] };
  for (const f of record.files) {
    const fields = Object.keys(f.after);
    const skipAll = (reason: SkippedRow["reason"]) => {
      for (const field of fields) out.skipped.push({ path: f.path, field, scope: scopeOf(field), reason });
    };
    const read = reads.get(f.path);
    if (!keyOf.has(f.path)) skipAll("bad_path");
    else if (keyOf.get(f.path) !== f.audio_hash) skipAll("changed_since");
    else if (notWritableReason(f.audio_hash, read ?? { refused: null, error: "unreadable" }) !== null) skipAll("not_writable");
    else {
      for (const name of fields) {
        const scope = scopeOf(name);
        if (!(TAG_FIELDS as readonly string[]).includes(name)) {
          out.skipped.push({ path: f.path, field: name, scope, reason: "unknown_field" });
          continue;
        }
        const field = name as TagField;
        const current = read!.fields![field].values;
        if (!sameValues(field, current, f.after[field]!)) {
          out.skipped.push({ path: f.path, field, scope, reason: "changed_since" });
          continue;
        }
        const value = f.before[field] ?? [];
        out.changes.push({ path: f.path, field, value, expect: current, scope });
        out.applied.push({ path: f.path, field, scope, before: current, after: value, source: "undo" });
      }
    }
  }
  return out;
}

async function libraryApply(
  release: Release,
  opts: TagApplyOpts,
  deps: TagApplyDeps,
  p: Pending,
  recovered: TagApplyData["recovered"],
): Promise<CommandResult<TagApplyData | null>> {
  const dir = release.release_dir!;
  if (opts.clear) {
    return fail("E_BAD_STATUS", "cannot clear tag choices of a release in the library: stored choices exist only before placement", dir);
  }
  const journalPath = loadP3Config().journal_path!;
  const reply = emptyReply(release, opts.recover ? "recovered" : opts.undo !== null ? "undone" : "written");
  reply.recovered = recovered;
  if (opts.dryRun) {
    const issue = recoveryIssue(dir, release.id ?? release.record?.sidecar_id ?? null, listUndoRecords(journalPath, release.id));
    if (issue) reply.issues.push(issue);
  }
  if (opts.recover) return ok(reply);

  const tagIo = deps.tagIo ?? subprocessTagIo();
  try {
    if (opts.undo !== null) {
      // Only the release's own dir of the undo store is looked in: another album's id is not found there.
      const record = readUndoRecord(journalPath, release.id, opts.undo);
      if (!record) return fail("E_NOT_FOUND", `no undo record ${opts.undo} for this release`, dir);
      if (record.state !== "done")
        return fail("E_BAD_ARGS", `undo record ${opts.undo} is ${record.state}: only a finished write ("done") can be undone`, dir);
      const reads = await readTags(tagIo, dir, release.files.map((f) => f.path));
      const plan = undoChanges(record, release, reads);
      reply.applied = plan.applied;
      reply.skipped = plan.skipped;
      if (plan.changes.length === 0) return nothingApplies(plan.skipped, true, `nothing to undo: ${skippedText(plan.skipped) || "the record holds no change"}`, dir);
      if (opts.dryRun) return ok(reply);
      return await write(reads, plan.changes, record, null);
    }
    // The changes were selected before the lock (cmdTagApply); checked against the files as they are now.
    const proposed = p.proposed!;
    const reads = await readTags(tagIo, dir, release.files.map((f) => f.path));
    const checked = validateChanges(proposed.proposed, { files: release.files, reads, albumIdFillOnly: ID_FIELDS_FILL_ONLY });
    reply.applied = checked.applied;
    reply.skipped = [...proposed.preSkipped, ...checked.skipped];
    if (checked.stored.length === 0) return nothingApplies(reply.skipped, false, nothingToApplyText(proposed.proposed, reply.skipped), dir);
    // Spellings: remembered on the list in memory now (a dry run reports them), saved after the write.
    const spelling = p.remember ? rememberSpellings(checked.stored, p.rdir!, reply) : null;
    if (opts.dryRun) return ok(reply);
    return await write(reads, expandChanges(checked.stored), null, spelling);
  } catch (e) {
    if (!(e instanceof TagIoError)) throw e;
    return fail("E_TAG_WRITER", `the tag I/O helper failed: ${e.message}`, dir);
  }

  /** The two-phase write of `changes` (an undo's when `undone` is set); the spelling list saved after it. */
  async function write(
    reads: Map<string, TagReadFile>,
    changes: FileChange[],
    undone: UndoRecord | null,
    spelling: ArtistSpelling | null,
  ): Promise<CommandResult<TagApplyData | null>> {
    const result = await writeLibrary({ release, journalPath, changes, before: reads, tagIo, undoes: undone });
    if (!result.ok) return { data: null, errors: [result.error], exitCode: 2 };
    // A field tag_io found changed at write time was not written.
    const reason: SkippedRow["reason"] = undone ? "changed_since" : "conflict";
    for (const c of result.conflicts) {
      const i = reply.applied.findIndex((r) => r.path === c.path && r.field === c.field);
      if (i < 0) continue;
      const [row] = reply.applied.splice(i, 1);
      reply.skipped.push({ path: c.path, field: c.field, scope: row!.scope, reason });
    }
    if (reply.applied.length === 0) return nothingApplies(reply.skipped, undone !== null, `nothing to ${undone ? "undo" : "apply"}: ${skippedText(reply.skipped)}`, dir);
    reply.undo_id = result.undo_id;
    if (spelling) saveArtistSpelling(p.rdir!, spelling);
    return ok(reply);
  }
}
