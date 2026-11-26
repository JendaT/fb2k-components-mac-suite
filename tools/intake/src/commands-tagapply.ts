// `intake tag-apply` before placement (tag plan step 8): store the tag
// choices the dialog made (or "apply all better") in the sidecar, or clear
// them. Execute writes them to the library copies (commands-p3.ts). Not in
// doc 03 yet: dispatched only behind the developer switch that enables
// `tags` (cli.ts), until amendment 004 adopts the shape.
//
// `intake tag-apply <id|root> (--choices <file> | --all-better [--fields F,...]
//  [--mb <id>] [--discogs <id>] | --clear) [--remember-artist] [--dry-run] --json`
//
// - One release, addressed as `tags` addresses it (src/address.ts). Before
//   placement only: `resolved`, `proposed` or `approved`. `new`, `placing`
//   and `rejected` are E_BAD_STATUS. A placed release, a library release
//   (`--release-dir`, an id found through the journal), `--undo` and
//   `--recover` are run 6: E_BAD_ARGS "not built yet".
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
//   with `--mb`/`--discogs`), built before the lock (it may wait on the
//   network); then hints.ts selectAllBetter with `--fields`. Each selected
//   row becomes a change whose expect is the current value the comparison
//   showed; `by: "all-better"`; `releases` the ones the comparison used.
//   selectAllBetter's `ambiguous` rows are reported as skipped; the rows it
//   leaves out by design (an artist field not named, typography, an ID3v2.3
//   join, an id change) are not rows: they were never "better" to apply.
// - `--remember-artist` (and every apply when REMEMBER_SPELLING_ONLY_WHEN_ASKED
//   is false): each value entry of every stored ARTIST/ALBUMARTIST change is
//   remembered in artist-spelling.yaml (rules.ts rememberSpelling) and the
//   list saved. `replaced_spelling` is the first spelling it replaced (null
//   when none); `replaced_spellings` (additive, flagged for amendment 004)
//   lists every one, in order, when one call replaces several.
// - Folder name (question 3, tagchoices.ts FOLDER_NAME_CHOICE_FIELDS):
//   album-level choices of ALBUMARTIST, ALBUM, DATE, LABEL and CATALOGNUMBER
//   name the target folder, never the collection. When the root has a
//   proposal and a store or clear changes that naming, the proposal's
//   target_path is rebuilt (retarget) and the reply's `target_path` is
//   {before, after}; else null. A rebuilt target on a missing or unmounted
//   tier root: E_NO_TARGET, nothing stored.
// - `--dry-run`: the same reply, `mode` what would happen. Nothing is
//   written (no sidecar, no spelling file), no lock is taken, nothing is
//   recovered.
// - Reply (`data`, one object): {id, root_path, release_dir: null, mode:
//   "stored" | "cleared", recovered: null, applied, skipped, target_path,
//   replaced_spelling, replaced_spellings, undo_id: null}. Exit 0, also
//   with skipped rows (a partial apply). When nothing can be applied:
//   E_TAG_CONFLICT (exit 2), nothing stored (a stored set stays as it
//   was). Doc 03 gives exit 2 `data: null`, so the skipped rows are listed
//   in the error's message (`<path|album> <FIELD>: <reason>; ...`).

import { readFileSync } from "node:fs";
import { resolveReleases } from "./address.ts";
import { type CommandResult, type CommonOpts } from "./commands.ts";
import { assignInput, diskLibraryProbe, lockRoot, refreshTarget, targetInput, writeSidecarWithEvent, type RootRef } from "./commands-p2.ts";
import { comparator, releaseIdProblem, type TagsDeps, type TagsRelease } from "./commands-tags.ts";
import { loadAssignConfig, rulesDir } from "./config.ts";
import { fold } from "./fold.ts";
import { selectAllBetter, type FieldRow } from "./hints.ts";
import { loadArtistSpelling, rememberSpelling, saveArtistSpelling } from "./rules.ts";
import type { LibraryProbe } from "./layout.ts";
import {
  folderNameInput, parseChoicesFile, sameFolderName, validateChanges, type AppliedRow, type ChoicesFile, type ProposedChange,
  type SkippedRow,
} from "./tagchoices.ts";
import { subprocessTagIo, TAG_FIELDS, TagIoError, type TagField, type TagReadFile } from "./tagio.ts";
import { targetTierProblem } from "./tierroot.ts";
import type { JsonError, Sidecar, Status, TagChoices } from "./types.ts";
import { isoLocal } from "./util.ts";

/**
 * Question 8, working default: a spelling is remembered only with
 * `--remember-artist`. false: every stored ARTIST/ALBUMARTIST change is.
 */
export const REMEMBER_SPELLING_ONLY_WHEN_ASKED = true;

/** The statuses tag-apply's before-placement form works on. */
const BEFORE_PLACEMENT: ReadonlySet<Status> = new Set<Status>(["resolved", "proposed", "approved"]);

/** The fields `remember` reads. */
const ARTIST_FIELDS: ReadonlySet<TagField> = new Set<TagField>(["ARTIST", "ALBUMARTIST"]);

const USAGE =
  "usage: intake tag-apply <id|root> (--choices <file> | --all-better [--fields F,...] [--mb <id>] [--discogs <id>] | --clear) " +
  "[--remember-artist] [--dry-run] --json";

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
}

export interface TagApplyDeps extends TagsDeps {
  /** Collection dir listings for the folder-name rule's target rebuild; default diskLibraryProbe(). */
  library?: LibraryProbe;
}

export interface TagApplyData {
  id: string;
  root_path: string;
  release_dir: null;
  mode: "stored" | "cleared";
  recovered: null;
  applied: AppliedRow[];
  skipped: SkippedRow[];
  target_path: { before: string | null; after: string | null } | null;
  replaced_spelling: string | null;
  /** Additive (amendment 004 item): every spelling replaced, in order; replaced_spelling is the first. */
  replaced_spellings: string[];
  undo_id: null;
}

function fail(code: string, msg: string, path: string | null = null): CommandResult<null> {
  return { data: null, errors: [{ code, msg, path }], exitCode: 2 };
}

const notBuilt = (what: string) => fail("E_BAD_ARGS", `${what} is not built yet (the library form comes with tag plan step 9)`);

/** `--fields F,...` as fields, or the E_BAD_ARGS message. */
function parseFields(list: string): TagField[] | string {
  const names = list.split(",").map((s) => s.trim()).filter(Boolean);
  if (names.length === 0) return "--fields needs at least one field name";
  const unknown = names.filter((n) => !(TAG_FIELDS as readonly string[]).includes(n));
  if (unknown.length > 0) return `--fields: unknown field ${unknown.join(", ")} (fields: ${TAG_FIELDS.join(", ")})`;
  return names as TagField[];
}

/** The tag reads of `files` in `dir`, by path; a TagIoError throws. */
async function readTags(deps: TagApplyDeps, dir: string, files: readonly string[]): Promise<Map<string, TagReadFile>> {
  const tagIo = deps.tagIo ?? subprocessTagIo();
  const reply = await tagIo.read(dir, [...files]);
  return new Map(reply.files.map((f) => [f.path, f]));
}

/** The changes "apply all better" takes from a comparison, with the rows it skips as ambiguous. */
function allBetterChanges(row: TagsRelease, fields: TagField[] | undefined): { changes: ProposedChange[]; skipped: SkippedRow[] } {
  type Row = FieldRow & { expect: ProposedChange["expect"] };
  const rows: Row[] = [];
  for (const a of row.album) for (const c of a.candidates) rows.push({ ...c, path: null, field: a.field, expect: a.current });
  for (const t of row.tracks) {
    for (const f of t.fields) for (const c of f.candidates) rows.push({ ...c, path: t.path, field: f.field, expect: f.current });
  }
  const picked = selectAllBetter(rows, { fields });
  const skipped: SkippedRow[] = [];
  const seen = new Set<string>();
  for (const s of picked.skipped) {
    if (s.reason !== "ambiguous") continue;
    const key = JSON.stringify([s.path, s.field]);
    if (seen.has(key)) continue;
    seen.add(key);
    skipped.push({ path: s.path, field: s.field, scope: s.path === null ? "album" : "track", reason: "ambiguous" });
  }
  const changes = picked.changes.map((c): ProposedChange => ({ path: c.path, field: c.field, value: c.value, source: c.source, expect: c.expect }));
  return { changes, skipped };
}

export async function cmdTagApply(args: string[], opts: TagApplyOpts, deps: TagApplyDeps = {}): Promise<CommandResult<TagApplyData | null>> {
  // -- the form --
  const forms = [opts.choices !== null, opts.allBetter, opts.clear, opts.undo !== null, opts.recover].filter(Boolean).length;
  if (forms === 0) return fail("E_BAD_ARGS", USAGE);
  if (forms > 1) return fail("E_BAD_ARGS", "give one of --choices, --all-better, --clear, --undo, --recover");
  if (opts.undo !== null) return notBuilt("tag-apply --undo");
  if (opts.recover) return notBuilt("tag-apply --recover");
  if (opts.releaseDir !== null) return notBuilt("tag-apply --release-dir");
  if (!opts.allBetter && (opts.fields !== null || opts.mb !== null || opts.discogs !== null))
    return fail("E_BAD_ARGS", "--fields, --mb and --discogs go with --all-better");
  if (opts.clear && opts.rememberArtist) return fail("E_BAD_ARGS", "--remember-artist goes with --choices or --all-better");
  if (args.length !== 1) return fail("E_BAD_ARGS", `tag-apply takes exactly one release. ${USAGE}`);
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
  const remember = !opts.clear && (opts.rememberArtist || !REMEMBER_SPELLING_ONLY_WHEN_ASKED);
  const rdir = rulesDir();
  if (remember && !rdir) return fail("E_NO_RULES", "rules dir not found (INTAKE_RULES_DIR or ~/.config/intake/config.toml): no spelling list to remember in");

  // -- the release --
  const errors: JsonError[] = [];
  // The comparison loads the spelling list first: a malformed one is E_BAD_RULES before anything else.
  const compare = opts.allBetter ? comparator({ offline: false, refresh: false, mb: opts.mb, discogs: opts.discogs }, deps) : null;
  const releases = await resolveReleases(args, { releaseDir: null, offline: false }, errors, deps);
  if (errors.length > 0) return { data: null, errors, exitCode: 2 };
  if (releases.length !== 1) return fail("E_BAD_ARGS", "tag-apply takes exactly one release (this ref names several)");
  const release = releases[0]!;
  if (release.files_from === "library") return notBuilt("tag-apply on a placed release");
  if (!BEFORE_PLACEMENT.has(release.status!))
    return fail("E_BAD_STATUS", `cannot apply tags from status ${release.status}`, release.root_path);

  // -- the changes (--all-better: before the lock, it may wait on the network) --
  let proposed: ProposedChange[] = [];
  let preSkipped: SkippedRow[] = [];
  let releasesUsed: TagChoices["releases"] = file?.releases ?? { mb: null, discogs: null };
  if (file) proposed = file.changes;
  if (compare) {
    const row = await compare(release, errors);
    if (!row) return { data: null, errors, exitCode: 2 };
    ({ changes: proposed, skipped: preSkipped } = allBetterChanges(row, fields));
    const id = (key: "mb" | "discogs") => {
      const s = row.sources.find((x) => x.key === key);
      return s && "release_id" in s ? s.release_id : null;
    };
    releasesUsed = { mb: id("mb"), discogs: id("discogs") };
  }

  // -- under the lock --
  const root: RootRef = { dir: release.root_path!, sidecarPath: release.sidecar_path!, sidecar: release.sidecar! };
  const lock = lockRoot(root, "tag-apply", opts.dryRun, errors);
  if (!lock) return { data: null, errors, exitCode: 2 };
  try {
    return await applyLocked(root, opts, deps, { proposed, preSkipped, releasesUsed, remember, rdir });
  } catch (e) {
    if (!(e instanceof TagIoError)) throw e;
    return fail("E_TAG_WRITER", `the tag I/O helper failed: ${e.message}`, root.dir);
  } finally {
    lock.release();
  }
}

interface Pending {
  proposed: ProposedChange[];
  preSkipped: SkippedRow[];
  releasesUsed: TagChoices["releases"];
  remember: boolean;
  rdir: string | null;
}

async function applyLocked(
  root: RootRef,
  opts: TagApplyOpts,
  deps: TagApplyDeps,
  p: Pending,
): Promise<CommandResult<TagApplyData | null>> {
  const sc: Sidecar = root.sidecar;
  if (!BEFORE_PLACEMENT.has(sc.status)) return fail("E_BAD_STATUS", `cannot apply tags from status ${sc.status}`, root.dir);
  const reply: TagApplyData = {
    id: sc.id, root_path: root.dir, release_dir: null, mode: opts.clear ? "cleared" : "stored", recovered: null, applied: [], skipped: [],
    target_path: null, replaced_spelling: null, replaced_spellings: [], undo_id: null,
  };

  if (opts.clear) {
    const old = sc.tag_choices;
    if (old) {
      delete sc.tag_choices;
      const problem = retarget(root, old, reply, deps);
      if (problem) return { data: null, errors: [problem], exitCode: 2 };
      writeSidecarWithEvent(root, "tag_choices_cleared", opts.dryRun);
    }
    return { data: reply, errors: [], exitCode: 0 };
  }

  // The files as the sidecar has them now (a resolve --force may have changed them since the early read).
  const files = sc.files.filter((f) => !f.quality_shadow).map((f) => ({ path: f.path, audio_hash: f.audio_hash }));
  const reads = await readTags(deps, root.dir, files.map((f) => f.path));
  const checked = validateChanges(p.proposed, { files, reads, albumIdFillOnly: opts.allBetter });
  reply.applied = checked.applied;
  reply.skipped = [...p.preSkipped, ...checked.skipped];
  if (checked.stored.length === 0) {
    // Doc 03: exit 2 carries `data: null`, so the skipped rows go into the message.
    const rows = reply.skipped.map((r) => `${r.path ?? "album"} ${r.field}: ${r.reason}`);
    const why = rows.length > 0 ? `${rows.length} change(s) skipped (${rows.join("; ")})` : "the comparison has no better rows";
    return fail("E_TAG_CONFLICT", `nothing to apply: ${why}`, root.dir);
  }
  const old = sc.tag_choices;
  sc.tag_choices = {
    made_at: isoLocal(), by: opts.allBetter ? "all-better" : "user", releases: p.releasesUsed, applied_at: null, changes: checked.stored,
  };
  const problem = retarget(root, old, reply, deps);
  if (problem) return { data: null, errors: [problem], exitCode: 2 };

  // Spellings: remembered on the list in memory now, saved after the sidecar.
  let spelling: ReturnType<typeof loadArtistSpelling> | null = null;
  let spellingDirty = false;
  if (p.remember) {
    spelling = loadArtistSpelling(p.rdir!);
    for (const c of checked.stored) {
      if (!ARTIST_FIELDS.has(c.field)) continue;
      for (const name of c.value) {
        if (fold(name) === "") continue;
        const before = spelling.canonical.length;
        const old = rememberSpelling(spelling, name);
        if (old !== null) reply.replaced_spellings.push(old);
        if (old !== null || spelling.canonical.length !== before) spellingDirty = true;
      }
    }
    reply.replaced_spelling = reply.replaced_spellings[0] ?? null;
  }

  writeSidecarWithEvent(root, "tag_choices_stored", opts.dryRun);
  if (spelling && spellingDirty && !opts.dryRun) saveArtistSpelling(p.rdir!, spelling);
  return { data: reply, errors: [], exitCode: 0 };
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
