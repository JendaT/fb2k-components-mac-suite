# Intake 03 — CLI ⇄ Component Contract

**Repo destination:** `docs/intake/intake-03-contract-spec.md`
**Owner:** SHARED — tools worker and extension worker both comply.
Changes require repo-overseer sign-off; this document is the interface.
**Status:** v1.3 — 2026-12-09

## Boundary principle

The component **reads** state (sidecars + CLI `--json` output) and **mutates
only through CLI commands**. It never writes sidecars, tags, or the journal
itself. The CLI never renders UI and never depends on foobar2000.

## Status lifecycle (normative)

```
new → resolved → proposed → approved → placing → placed → gc_done
 │      │            │          │
 └──────┴────────────┴──────────┴──▶ rejected        (terminal)
new/resolved/proposed may carry needs_review: true (orthogonal flag)
```

Legal transitions only via CLI commands; `placing` is transient (crash
recovery: `intake execute --resume` re-verifies and completes or reverts to
`approved`). Every transition appends to sidecar `history[]`.

`needs_review` is sticky: commands may raise it, and only `approve` clears
it (a `resolve --force` rebuild starts from scratch).

`rejected` is terminal: no command transitions out of it. Re-entry, if ever
wanted, is `resolve --force`, which rebuilds the sidecar from scratch.
Rejected roots remain listed in the default `status` inventory (consumers
need them to render the rejected state).

`gc_done` is a tombstone: `gc` keeps the sidecar, with status `gc_done`,
after it disposes of the local files, so `gc_done` roots stay listed in
`status`.

## CLI command surface (v1, semver)

All commands: `--json` (machine output, single JSON doc on stdout),
`--dry-run` where mutating, exit 0 ok / 1 partial / 2 error.

```
intake scan     [<income>|--all]
intake resolve  <path> [--force]
intake identify <root...>
intake assign   <root...> [--collection "<name>"] [--by user|engine]
intake propose  <root...>|--all-resolved      # identify+assign+naming
intake approve  <root...>|--batch <file>
intake reject   <root...>|--batch <file> [--reason "<text>"]
intake execute  <root...>|--approved [--resume]
intake gc       <root...>|--all [--age <days>] [--relocate-dj]
intake tags      (<root>... | --release-dir <abs>) [--offline] [--refresh]
                 [--mb <mbid>] [--discogs <id>]
intake tag-apply (<root> | --release-dir <abs>)
                 (--choices <file>
                  | --all-better [--fields F,...] [--mb <mbid>] [--discogs <id>]
                                 [--files-from income|library]
                  | --clear | --undo <undo_id> | --recover)
                 [--remember-artist] [--offline] [--dry-run]
intake status   [--filter k=v...]             # sidecar inventory
intake collections                            # genre map folder list (picker)
intake income                                 # income folders (income.yaml)
intake version                                # {cli, schema, engine, commands}
intake bootstrap --tree <path>... [--prior-weight <w>] [--out <dir>] [--force]
                                              # human-only; not part of the
                                              # component-facing contract
```

`reject` semantics: legal from `new`, `resolved`, `proposed`, `approved`;
refused from `placing`, `placed`, `gc_done` with `E_BAD_STATUS` (a placed
release is in the library; withdrawing it is a different, un-specced
operation). Sets `status: "rejected"`, appends a `history[]` entry carrying
the `--reason` text (free-form, no vocabulary), writes no tags, touches no
audio, writes no journal record (nothing entered the library). Local files
are NOT deleted: reject is a state change only, and rejected roots are not
gc-eligible in v1.1 (`gc` touches only `placed` roots); disposal of rejected
local bytes is manual.

`gc` semantics: takes roots or `--all`; with neither it returns
`E_BAD_ARGS` (an empty ref list never means every root). `--all` collects
every `placed` root in every income folder.

`gc --dry-run --json`: each row (`{id, root_path, dry_run, action, files}`)
gains `paths: [{path, kind, to}]`.

- `paths` lists every file gc would dispose of now, in sidecar order.
  Files already missing are left out. A `too_young` row has no `paths`.
- `path` is absolute.
- `kind` is `audio`, `shadow` (a `quality_shadow` file) or `artifact` (one
  of a whole-dir root's other files).
- `to` is the absolute dj destination when `--relocate-dj` moves the file.
  Otherwise it is null: the file is renamed into
  `<root dir>/.intake-gc-<id>/` and deleted.

The dry run first re-verifies the library copy, as gc does, so it reads
every placed file.

**`tags`** is read-only. It compares a release's tags with MusicBrainz,
Discogs and the artist spelling list (data: "Tag command data" below).

- `--offline` reads only the CLI's caches, and `--refresh` skips them.
- `--mb` and `--discogs` (one release only) compare against the release
  they name.
- It accepts `--dry-run` and ignores it.

**`tag-apply`** applies one form to exactly one release.

- Before placement, it stores the changes in the sidecar for `execute` to
  write.
- In the library, it writes the files at once, with an undo record.
- `--offline` reads only the caches for the `--all-better` comparison, and
  skips the hash lookup of `--release-dir`.

**Argument errors of the tag commands.** Each of these is `E_BAD_ARGS`
(exit 2, `data: null`).

- `tags`:
  - no ref and no `--release-dir`;
  - `--offline` together with `--refresh`;
  - `--mb` that is not a UUID;
  - `--discogs` that does not match `^[1-9]\d{0,15}$`;
  - `--mb` or `--discogs` with more than one release.
- `tag-apply`:
  - not exactly one release;
  - not exactly one of the five forms;
  - `--fields`, `--mb`, `--discogs` or `--files-from` without
    `--all-better`;
  - `--remember-artist` without `--choices` or `--all-better`;
  - an `--undo` id that does not match `^u_[0-9a-f]{12}$`;
  - an unknown `--fields` name;
  - a malformed choices file (amendment 004 item 5, "Choices file" below).
- Both commands:
  - `--release-dir` together with refs;
  - a value option given twice or without a value.

An unreadable choices file is `E_NOT_FOUND`. Consumers detect both
commands with `version.commands`.

### Legal source statuses (normative)

A command applied to a root whose status is not legal for it reports
`E_BAD_STATUS` for that root in `errors[]`; the other roots proceed (exit 1
if some succeeded, 2 if none did). The all-roots forms (`propose
--all-resolved`, `execute --approved`, `execute --resume` without roots,
`gc --all`) select only roots in a legal status and skip the rest without
an error.

| Command | Legal source status | `E_BAD_STATUS` on |
|---|---|---|
| `scan`, `resolve` | any status (an existing sidecar is kept, with one exception for `scan`: a grown `new` root, see "Scan" below); `resolve --force` (rebuild): `new`, `resolved`, `proposed`, `approved`, `rejected` | `resolve --force` on `placing`, `placed`, `gc_done` (a rebuild would drop the placement record and its journal link) |
| `identify` | `new`, `resolved`, `proposed`, `approved` | `rejected`, `placing`, `placed`, `gc_done` |
| `assign` | `new`, `resolved`, `proposed`, `approved` | `rejected`, `placing`, `placed`, `gc_done` |
| `propose` | `resolved` | every other status |
| `approve` | `proposed` | every other status |
| `reject` | `new`, `resolved`, `proposed`, `approved` | `rejected`, `placing`, `placed`, `gc_done` |
| `execute` | `approved` | every other status |
| `execute --resume` | `placing` | every other status |
| `gc` | `placed` | every other status (`rejected` included) |
| `tags` | every status but `placing` (read-only) | `placing` |
| `tag-apply --choices`, `--all-better`, `--recover` | `resolved`, `proposed`, `approved` (stored); `placed`, `gc_done`, a journal-found release (written) | `new`, `placing`, `rejected` |
| `tag-apply --clear` | `resolved`, `proposed`, `approved` | every other status |
| `tag-apply --undo` | `placed`, `gc_done`, a journal-found release | every other status |
| `status`, `collections`, `income`, `version` | read-only, no root status | — |

A release found only in the journal has `status: null`.

**Stale comparisons.** A caller that showed a comparison states what it
saw: `files_from` in the choices file, or `--files-from` on
`--all-better`, copied from the `tags` reply or the dry-run preview. If
that differs from the release's current state, the reply is
`E_BAD_STATUS` ("placed since the comparison; reopen the comparison"), and
nothing is stored or written. Without the field or flag, the CLI acts on
the release's current state. Within one call, a status change between
addressing and the lock is always `E_BAD_STATUS`.

### Scan (normative)

**Unpacking is atomic.** `scan` extracts an archive into
`<name>.unpacked.partial/` beside it, and renames that to
`<name>.unpacked/` only after a clean extraction. A partial dir is never
resolved, and the next scan removes it before retrying. So a scan killed
mid-unpack leaves nothing that a later scan takes as a root or as half an
album.

**Scan budget.** `scan` starts no new unpack once it has run for 10
minutes. The archives it did not start are listed in the block's
`deferred: [<abs path>, ...]` (`[]` when none), and their roots are not
resolved in this run. The scan exits normally, and the next scan continues
with them. A consumer that scans automatically scans that income again
after a reply with a non-empty `deferred`, one scan at a time. It stops
when two scans return the same `deferred` list (no progress) or when the
income is disabled. The 15-minute cap (see "Timeouts") stays as the
backstop.

**A `new` root that grew.** An existing sidecar is kept, with one
exception: a whole-dir root in status `new` whose audio files (by name) no
longer match its `files[]`, and which has no `identification` and no
`proposal`. `scan` rebuilds that root as `resolve --force` would, keeping
its id and history, and lists it in `written`. A `new` root that grew but
already has an identification or a proposal is kept: `scan` sets
`needs_review` and the review signal `files_changed`.

**Income folders.** `scan` and `resolve` never make an income folder
itself a root, and never write `<income folder>/.intake.json`. Loose audio
files at an income folder's top level are not resolved.

## JSON conventions

- **Envelope (universal).** Every `--json` invocation emits exactly one
  JSON object on stdout: `{ "ok": bool, "data": …, "errors": [{code, msg,
  path}] }`. The per-command shapes below describe the `data` member only.
  No command emits a bare array, string, or number at top level.
- `ok` is `true` iff the exit code is 0. On exit 1 (partial) `ok` is
  `false`, `data` carries the successful subset, and `errors[]` is
  non-empty. On exit 2 (error) `data` is `null` and `errors[]` is
  non-empty. `errors[]` is `[]` whenever `ok` is `true`.
- Roots are addressed by sidecar `id` OR absolute path (CLI accepts both).
- **Tag command addressing.** The tag commands also accept two more forms.
  - **A sidecar id whose sidecar is gone.** It is found in the journal: the
    latest `placed`, `retagged` or `retag_undone` record with that
    `sidecar_id`.
  - **`--release-dir <abs>`, a library release dir.**
    - It is first matched against the journal's `target_path`. Both paths
      are made absolute and NFC; symlinks are not resolved. So pass the dir
      in the CLI's namespace, spelled the way `release_dir` and
      `target_path` are.
    - Failing that, the CLI hashes the dir's audio and matches the records'
      `audio_hashes` as a multiset. It does this only for a dir under a
      configured tier root (compared the same way), and never with
      `--offline`.
    - `--release-dir` never reads sidecars. It is `E_BAD_ARGS` at or under
      an income folder (compared by real path).

  **Errors:**
  - no record: `E_NOT_FOUND`. With `--offline`, for a dir under a
    configured tier root: `E_NOT_FOUND_OFFLINE` (only the slow lookup could
    still find it).
  - a library release intake never placed: out of v1 (`E_NOT_FOUND`).
  - a missing release dir or file, or a release without audio:
    `E_NOT_FOUND`. The `msg` says "run tag-apply --recover" when an
    interrupted tag write is in the dir.
  - a sidecar in `placing`: `E_BAD_STATUS`.
  - a journal form without `journal.path`: `E_NO_JOURNAL`.
  - a tier root that cannot be used: `E_NO_TARGET` (amendment 004 item 21,
    see "Error surfaces").

  **Paths:** `root_path` and `release_dir` are absolute, in the CLI's
  namespace. Every file `path` in the tag commands is relative to the
  release: the root dir before placement, the release dir after.
- `status --json` → `data` is an array of sidecar summaries:
  `{id, root_path, status, needs_review, cluster:{albumartist,album},
  proposal:{target_collection, confidence, ranked:[{collection,
  confidence}], assigned_by, target_path}, placed:{verified,
  target_path}}`. `proposal` and `placed` are `null` when the sidecar has
  none. `proposal.assigned_by` is `"engine"` or `"user"`.
  `proposal.target_path` is the planned placement (doc 02), `null` when no
  target can be built (e.g. the singles slot, tier `reject`).
- `proposal.ranked` is the assignment engine's ordered candidate list, best
  first, truncated to the top 5. Present whenever the summary has a
  `proposal`; `[]` when the engine produced no candidates (a proposal made
  only by `assign --by user`).
- `ranked[0]` is the engine's best candidate. For engine-chosen proposals
  `target_collection == ranked[0].collection`. After `intake assign --by
  user`, `target_collection` is the user's choice and MAY be absent from
  `ranked`, which retains engine order; `confidence` is 1; `assigned_by` is
  `"user"`; `needs_review` is NOT cleared (it is sticky, and may carry other
  reasons, such as the FLAC decoder fallback). Consumers show a
  user-assigned proposal distinctly, and still show `needs_review`.
- `confidence` is a float in `[0,1]`, as elsewhere in this document.
- **`tags: {chosen, stale, applied_at}`** in the status summary, present
  only when the root has stored tag choices.
  - `chosen`: the number of stored changes.
  - `stale`: true when an identify changed the release since the choices
    were made.
  - `applied_at`: set when execute wrote the choices.

  The sidecar field `tag_choices` and its history events
  (`tag_choices_stored`, `tag_choices_cleared`) are defined in doc 01.
- The status summaries also carry these fields, each optional:
  - **`placement_blocker`**, at summary level: why the root cannot be
    placed. Present only then.
    - Values: `no_collection`, `singles_slot`, `tier_reject`,
      `tier_unconfigured` or `naming_failed`. Open vocabulary.
    - `no_collection` means the last `propose` or `assign` found no
      assignment evidence; the CLI records that in the sidecar.
  - **`proposal.structure_slot`:** as in the sidecar. It is null without a
    target, except `singles`.
  - **`proposal.margin`** and **`cluster.confidence`:** as in the sidecar.
  - **`quality: {tier_eligible, issues, summary}`:** `summary` is one
    readable line.
  - **`identification`:** `{status, source, artist, album, year, label,
    distance, issues}`, or null.
  - **`review_signals: [string]`:** why the root needs review now. It is
    derived from the sidecar at `status` time, so a sticky `needs_review`
    whose reason is gone shows `[]`. Open vocabulary, listed in doc 02.
- `status --filter k=v` keys: `id`, `status`, `needs_review`,
  `income_folder`, `source_type`, `tier` (alias `tier_eligible`),
  `virtual`, `singles`, `albumartist`, `album`, `root_path`. A value matches
  the sidecar's value as a string, exactly (`true`/`false` for the flags; an
  absent value matches the empty string). One value per key; filters on
  different keys must all match. An unknown key returns `E_BAD_ARGS`. A
  filtered call is not guaranteed to cost less than a full load.
- `collections --json` → `data` is an array `[{collection, artists,
  releases}]`, sorted by `collection` ascending. `collection` is a folder
  name usable with `assign --collection`; `artists` and `releases` are
  informational counts from the genre map (`releases` MAY be fractional:
  weighted priors).
- `income --json` → `data` is an array `[{name, path, exists}]`, one entry
  per income folder in `income.yaml`, in file order: `name` as configured,
  `path` absolute, `exists` true when `path` is an existing directory.
  Read-only. With no income folder configured it returns `E_NO_RULES`, as
  `status` does.
- `scan --json` → `data` is an array with one block per income folder:
  `{income, path, dry_run, archives, written, kept, deferred}`.
  `resolve --json` → `{target, dry_run, written, kept}`.
  - `archives[]`: `{archive, target, action, code_page}`. `action` is
    `unpacked`, `already_unpacked`, `tool_missing` or `failed`. `code_page`
    is `{cp, by}` or null (doc 01).
  - `written[]`: one row per root resolved (and written, unless
    `--dry-run`): `{id, root_path, sidecar_path, status, needs_review,
    confidence, tier_eligible, virtual, singles, albumartist, album}`.
  - `kept[]`: the dirs whose existing sidecars were kept.
  - `deferred[]`: see "Scan budget".
- `execute --dry-run --json` (without `--resume`) → `data` is an array with
  one row per root that passed the pre-checks (status, target):
  `{id, root_path, target_path, dry_run, files, artifacts,
  skipped_shadows}`. `dry_run` is `true`; `files` counts the primary audio
  files to place, `artifacts` the other files copied with a whole-dir root,
  `skipped_shadows` the `quality_shadow` files not placed. A root that fails
  a pre-check appears in `errors[]` only.

### Tag command data

**`tags --json`** → `data` is an array, one entry per release (exit 1 with
the others listed when one fails):

```
{ id, root_path, release_dir, status, files_from: "income" | "library",
  sources: [ {key: "current", label: "tidal" | null},
             {key: "mb", release_id, distance, search: bool, alternatives: [Alternative]},
             {key: "discogs", release_id, alternatives: [Alternative]},
             {key: "canonical"} ],
  alignment: {mb, discogs},                       each "full" | "partial" | "none"
  album:  [ {field, alias, current: [{value: [string], paths: [string]}], candidates: [Candidate]} ],
  tracks: [ {path, disc, track, writable: bool,
             fields: [ {field, alias, current: [string], candidates: [Candidate]} ]} ],
  not_writable: [ {path, reason} ],
  choices: <sidecar tag_choices> | null,
  undo: [ {undo_id, ts, tag_changes, state: "pending" | "done" | "rolled_back"} ],
  issues: [string] }
Candidate   = {source: "mb" | "discogs" | "canonical", value: [string], hint, reasons: [string], agree: [source]}
Alternative = {release_id, distance, title, date, country, format, catno, track_count}    (null where absent)
```

- **Nulls:** `root_path` and `status` are null without a sidecar.
  `release_dir` is null before placement. `id` is null only when the
  journal record names no sidecar.
- **Sources:** a source is absent when it gave nothing. `mb` or `discogs`
  with `release_id: null` means a search found hits but took none; the hits
  are listed as alternatives.
- **Fields:**
  - `album` lists the 7 album fields: ALBUM, ALBUMARTIST, DATE, LABEL,
    CATALOGNUMBER, MUSICBRAINZ_ALBUMID, DISCOGS_RELEASE_ID.
  - `tracks` lists every non-shadow file, each with the 5 track fields:
    TITLE, ARTIST, TRACKNUMBER, DISCNUMBER, MUSICBRAINZ_TRACKID.
  - Values are always arrays, and `candidates` may be empty.
- **Undo:** `undo` holds a library release's undo records, newest first.
  It is `[]` before placement.
- **Hints:** `hint` is one of `better`, `worse`, `neutral` or `different`;
  it is the only closed set in the tag data. A candidate with several
  reasons gets the first that applies, in this order: worse, different,
  better, neutral.
- **Open vocabularies:** `reasons`, `not_writable[].reason` and `issues`
  are listed in doc 02. Consumers show an unknown value as given. `issues`
  includes `recovery_pending`: an interrupted library write, which only
  `tag-apply` recovers.

**Choices file** (`tag-apply --choices <file>`):

```
{ "files_from": "income" | "library",                                optional; the component always sends it
  "releases": {"mb": <mbid> | null, "discogs": <id> | null},        optional; both null when left out
  "changes": [ {"path": <rel path>, "field": <track field>, "source": "mb"|"discogs"|"canonical"|"user",
                "value": [..], "expect": [..]},
               {"path": null, "field": <album field>, "source": .., "value": [..],
                "expect": [{"value": [..], "paths": [<rel path>, ..]}, ..]} ] }
```

- **`files_from`:** what the caller saw; see "Stale comparisons".
- **`changes`:** must not be empty. `value: []` removes the field, and
  `source: "user"` is a typed value.
- **Whole file refused** (`E_BAD_ARGS`): the file is not JSON, has a
  missing or mistyped key, names an unknown `source`, or names the same
  (path, field) pair twice.
- **Single change skipped** (a `skipped` row, see `tag-apply --json`):
  - a path that is not one of the release's non-shadow files (`bad_path`);
  - a field at the wrong scope (`unknown_field`);
  - an album change whose `expect` does not cover every non-shadow file
    exactly once: one `bad_expect` row;
  - a file whose current value differs from its `expect` entry
    (`conflict`);
  - a file that takes no tag writes (`not_writable`).
- **Album changes:** `expect` is the album's `current` list as `tags`
  showed it. Each file is checked against its own entry.
- **`releases`:** the releases the window showed. They are stored with the
  choices.

**`tag-apply --json`** → `data`:

```
{ id, root_path, release_dir,
  mode: "stored" | "cleared" | "written" | "undone" | "recovered",
  recovered: "finished" | "rolled_back" | null,
  applied: [ {path, field, scope: "album" | "track", before: [string], after: [string],
              source: "mb" | "discogs" | "canonical" | "user" | "undo"} ],
  skipped: [ {path: string | null, field, scope, reason} ],
  target_path: {before, after} | null,
  replaced_spellings: [string],
  undo_id: string | null,
  issues: [string] }
```

- **Rows:** one per file. A whole album change that was skipped is a
  single row with `path: null`. `skipped[].reason` is an open vocabulary
  (doc 02). Exit 0 still allows `skipped` rows (a partial apply).
- **Fields:**
  - `mode`: on `--dry-run`, what would happen.
  - `recovered`: the recovery that a library form runs first.
  - `target_path`: set only before placement, when the stored or cleared
    choices change the planned folder name.
  - `undo_id`: the new undo record of a library write. For `--undo`, the
    undo's own record. Null before placement, on every dry run, and when a
    library write changed no value.
  - `issues`: today only `recovery_pending`, on a dry run of a release
    owed recovery.
- **Stored releases:** under `--all-better`, the stored `releases` are the
  ones it used. `releases.mb` is null when apply-all took nothing from a
  weak MusicBrainz hit, so `choices.releases` cannot restore the window's
  release switch.
- **Re-reading files:** a library write keeps every file's mtime, so
  foobar2000 does not notice the change.
  - After exit 0, a consumer re-reads the files in `applied[].path` under
    `release_dir`.
  - After any exit 2 from a non-dry library form, a consumer re-reads
    `tags --offline` and refreshes every file of the release. The recovery
    that ran first may have changed files. The exceptions are an argument
    `E_BAD_ARGS` and `E_LOCKED`.
- **Dry runs:** `tag-apply --dry-run` writes nothing, takes no lock and
  never recovers.

**Nothing applicable.** When no change applies, `tag-apply` stores and
writes no tag change and exits 2 with `data: null`. The one exception is
the recovery a library form runs first (see `tag-apply --json`). The code
depends on why nothing applied:

- **`E_TAG_CONFLICT`** (`E_UNDO_CONFLICT` for `--undo`): at least one
  skipped change is `conflict` or `changed_since`, or a file changed during
  a library write. In that last case the write is rolled back as a whole.
- **`E_NO_CHANGES`:** any other case. Either `--all-better` found no better
  row, or every change was skipped for another reason (`ambiguous`,
  `weak_match`, `not_writable`, `bad_path`, `unknown_field` or
  `bad_expect`).

`msg` lists the skipped rows for display only; consumers do not parse it.
To show why, a consumer re-reads `tags --offline`.

**`E_VERIFY` after the journal line:** this can come from a library form,
and it means the write may be complete. `tags` then shows
`recovery_pending`, and `tag-apply --recover` finishes the write.

## Versioning

- `intake version --json` → `data: {cli, schema, engine, commands}`. `cli`
  and `engine` are semver strings (`engine` MAY be `null` when the beets
  shim is absent); **`schema` is an integer**, currently **1**. `commands`
  is an array of the command names this CLI accepts; consumers detect
  optional commands (e.g. `reject`, `income`, `tags`, `tag-apply`) with
  it, not from `E_BAD_ARGS` text.
- `schema` versions this document's JSON surface: the sidecar schema plus
  the `--json` `data` shapes specified here. It is bumped by the overseer
  in the amendment that makes a breaking change — removal, rename, type
  change, or semantic change. Additive fields do NOT bump it: within a
  schema version, fields may be added, and consumers MUST treat unknown
  fields as ignorable and newly-specified fields as optional
  (feature-detect, never assume presence).
- Consumers support one fixed `schema` value, MUST ignore unknown fields,
  MUST treat any field not present in the version they were built against
  as optional, and MUST refuse to operate on a different value. The
  component's supported schema for P4 is **1**.

## audio_hash (normative algorithm)

- FLAC: `"flacmd5:" + MD5`. The MD5 is the embedded STREAMINFO MD5 when it
  is set. When it is unset (all zeros), the MD5 is computed from the decoded
  audio with the `flac` decoder: interleaved samples, little-endian, signed,
  whole bytes per sample (`flac -d --force-raw-format --endian=little
  --sign=signed` → MD5). That is the value a correctly set STREAMINFO MD5
  holds, so the key is stable: tag edits do not change it, and neither does
  a later repair of the file. `flac_md5_unset` is recorded in
  `quality.issues` as the marker that the value was computed, not read. No
  repair is performed at any stage (`resolve` never mutates inputs,
  `execute` never mutates audio bytes of copies).
  - Fallback, when the decoder is missing or decoding fails: the file is
    keyed `"fsha1:" + SHA1(whole file)`, with `flac_decoder_missing` or
    `flac_decode_failed` in `quality.issues` (beside `flac_md5_unset`); the
    root gets
    `needs_review: true` (a decode failure often means a corrupt file); and
    execute writes no provenance tags to that file.
  - `flac` is a resolve-time dependency of the CLI.
- MP3: `"mp3sha1:" + SHA1(file bytes minus ID3v2 block(s) at head, minus
  ID3v1/APEv2 tail)`.
- WAV/AIFF: `"pcmsha1:" + SHA1(data/SSND chunk bytes)`.
- DSD (dsf): `"pcmsha1:" + SHA1(data chunk)`; dff and others (m4a/ogg):
  `"fsha1:" + SHA1(whole file)` v1 fallback (tag edits change it;
  acceptable, revisit).

Tag edits MUST NOT change audio_hash for flac/mp3/wav/aiff (a FLAC keyed by
the `fsha1:` fallback is protected by writing no tags to it). This key links
sidecars ↔ journal ↔ future sync-base snapshots.

Intake writes tag changes (`tag-apply`, and stored choices at execute)
only to files keyed `flacmd5:`, `mp3sha1:` or `pcmsha1:`. Files keyed
`fsha1:` are listed `not_writable` (`fsha1_key`).

## Execute protocol (tools worker implements; component displays)

1. Freeze the proposal, then compute the final tag set:
   - first provenance: `INTAKE_DATE`, `INTAKE_SOURCE` (the sidecar's
     `source.source_type`) and `INTAKE_BATCH`, as TXXX / VorbisComment;
   - then the root's stored `tag_choices`, with album changes expanded per
     file.
2. Copy the release to a temp dir on the NAS target volume, write the tag
   set to the **copies**, then fsync. No tags go to a FLAC keyed by the
   `fsha1:` fallback, and stored choices go only to files that take tag
   writes (see audio_hash).
   - A stored change whose field on the copy no longer equals its `expect`
     is skipped, with the row issue `tag_conflict:<path>:<field>`. The
     newer edit wins.
   - A failed tag write fails the root before step 4: nothing is placed or
     journaled, the root goes back to `approved`, and the error is a
     per-root `E_VERIFY`.
   - Income originals are never written.
3. Verify: audio_hash of every copy == sidecar hash; file count match.
4. Atomic rename temp dir → `target_path`.
5. Append the journal record. When stored choices changed a file, the
   record carries `undo_id`, the undo record of that write. Update the
   genre-map counts. Flip the sidecar to `placed` with
   `placed:{target_path, verified: true, journal_seq}`, and set
   `tag_choices.applied_at`.
   - `execute --resume` rebuilds an undo record that is still owed.
   - While the tag helper cannot run, the root stays `placing` with
     `E_TAG_WRITER`.
6. Local originals untouched until `gc` (which re-verifies against journal
   before delete, or relocates into SSD dj/ zone with `--relocate-dj`).

Each placed file lands at `target_path/<path relative to the root>` (its
sidecar `files[].path`, disc subdirectories kept); a whole-dir (non-virtual)
root's other files (artifacts: covers, cues, logs) are copied the same way.

Files marked `quality_shadow: true` in the sidecar are not placed. The
copy set, the hash verification of step 3, and the file-count match are
all over primary (non-shadow) files. Shadows remain local and are disposed
of by `gc` with the rest of the local original; with `--relocate-dj`,
shadows are relocated into the dj zone along with the primary files
(relocate means move, not delete — disposal by deletion is plain `gc`).

## Journal (NAS)

`/volume1/music/music.meta/intake-journal.ndjson` *(location pending
confirmation)* — deliberately a sibling of ALL `music.*` tiers: one journal
for the whole share; the tier is encoded in each record's `target_path`.
Append-only, one JSON object per line:
`{seq, ts, event, sidecar_id, audio_hashes[], target_path, cli_version}`.
Journal is the authority for "is it in the library"; sidecars are working
copies; tags are projection.

**Events:**
- `placed`: execute;
- `gc_done` and `gc_relocated`: gc;
- `retagged`: a library tag write;
- `retag_undone`: `tag-apply --undo`.

**The two new events** (`retagged`, `retag_undone`) keep the record shape.
`audio_hashes` stay those of the release's previous record; `target_path`
is the release dir's current path.

**Additive fields:**
- `undo_id`: on `placed` and `retagged`, the undo record of that write; on
  `retag_undone`, the record undone.
- `redo_id`: on `retag_undone`, the undo's own record.
- `tag_changes`: the number of (file, field) changes written.

**Commit point:** the journal line commits a library tag write.

**Finding a release:** by `sidecar_id`, by `target_path` (absolute and NFC,
no symlink resolution) or by `audio_hashes` (as a multiset), over
`placed`, `retagged` and `retag_undone` records. The latest record wins.

**Undo store:** `<journal dir>/intake-undo/<sidecar_id>/<undo_id>.json`,
one dir per album.
- Record: `{undo_id, sidecar_id, release_dir, state, ts, cli_version,
  undoes?, undone_at?, files: [{path, audio_hash, before: {FIELD:
  [string]}, after: {FIELD: [string]}}]}`.
- `undo_id` matches `^u_[0-9a-f]{12}$`.
- `path` is relative to `release_dir`.
- `before` and `after` hold only the fields that changed.
- `state`: `pending` (written before the first file is replaced), `done`
  (after the journal line) or `rolled_back`.
- Only a `done` record can be undone. Records are kept; doc 02 sets the
  retention.

## Component read patterns

- Component matches playlist row paths against sidecar roots obtained from
  `intake status --json`.
- Refresh: FSEvents watch on income roots (`intake income --json`) for
  `.intake.json` changes + post-command refresh. No polling loops.
- Version gate: component calls `intake version` at init; refuses decoration
  (logs, stays inert) if `schema` is not the supported integer.

## Error surfaces

Error codes are of two kinds.

**CLI-emitted**, in the envelope's `errors[]`: `E_NO_RULES`,
`E_NO_JOURNAL`, and the other codes the CLI defines. The vocabulary is
**open** — consumers MUST render unrecognised codes generically from
`msg`/`path` rather than failing. Consumers must handle four codes
specifically: `E_NO_RULES`, `E_BAD_RULES`, `E_NO_JOURNAL` and
`E_BAD_STATUS`. Any other code, `E_BAD_ARGS` included, is rendered
generically. The current full inventory stays discoverable in docs 01/02
without being frozen into this contract.

**`E_LOCKED`:** another intake process holds the release's lock. The CLI
waits 5 s before reporting it.
- **Reporting:** per root in `errors[]`, like `E_BAD_STATUS`. `path` is the
  root or release dir, and `msg` names the holder's command, pid and host.
  Nothing was changed for that root, and a retry later is safe.
- **Who takes the lock:** every command that writes a sidecar, the journal
  or tags, for each root it changes. `execute` holds it for the whole copy.
  Read-only commands and `--dry-run` runs take none, so `status` never
  reports `E_LOCKED` and it never makes a consumer inert.
- **Scope:** the lock is per album. Journal appends and shared rules files
  (the genre map, the spelling list) are not serialized across albums
  until the full CLI lock arrives (a later amendment).
- **Lock files:** in the CLI's local cache dir, never in an income folder
  or the library (doc 02).

**`E_NO_TARGET`:** `propose`, `execute`, `execute --resume`, `tags` or
`tag-apply` cannot use a target or library path. The reasons:
- there is no assignment evidence;
- no target can be built;
- the target or release dir is outside every configured tier root;
- its tier root is missing, not mounted, or resolves off the configured
  share (a leftover `/Volumes/<share>` dir on the local disk, or a symlink
  pointing elsewhere).

`msg` says which. The error is reported per root and the status is
unchanged; an `execute --resume` root stays `placing`. Before placement,
`tag-apply` stores nothing when album choices would move the target onto
such a tier root.

**`E_BAD_RULES`:** a rules file the command loads exists but cannot be
used. `path` is the file. `msg` names the key when a single value is at
fault. The command changes nothing. A broken `income.yaml` fails `status`,
so `E_BAD_RULES` counts like `E_NO_RULES` in the inert-state rule below.
Otherwise the code is handled per command: a broken
`artist-spelling.yaml` fails `tags` but not `status`, and must not make a
consumer inert.

**`E_TAG_WRITER`:** the tag helper cannot run, or it failed before
anything changed. Nothing changed. For `execute --resume`, the root stays
`placing`.

**Host-synthesized**, produced by a consumer when no envelope can exist:
`E_NO_CLI` (binary not found, not executable, spawn failed, or stdout is
not a parseable envelope — a CLI that cannot be understood is functionally
absent) and `E_CLI_TIMEOUT` (no exit within the report budget below). The
CLI MUST NOT emit these two; they are reserved.

**Timeouts.** A consumer reports `E_CLI_TIMEOUT` when a command has not
exited after its report budget. Reporting the timeout does not end the
command.
- **Report budgets:**
  - 10 s for most commands;
  - `tags` and `tag-apply --dry-run`: 60 s with `--offline` when the
    release is addressed by its sidecar, and 5 minutes otherwise. They may
    run a MusicBrainz lookup and rate-limited Discogs requests. A release
    found through the journal or `--release-dir` has its audio hashed, even
    offline;
  - none for `execute`, which runs detached.
- **Read-only commands** (`status`, `collections`, `income`, `version`,
  `tags` and `tag-apply --dry-run`) MAY be killed at their report budget.
- **Mutating commands** write sidecars, tags or the journal: `scan`,
  `resolve`, `identify`, `assign`, `propose`, `approve`, `reject`,
  `execute`, `gc` and `tag-apply`. They are classified by command,
  whatever the flags, except `tag-apply --dry-run`. A mutating command
  MUST NOT be killed before a 15-minute cap. The consumer lets it run and
  refreshes when it exits.
- **Never killed by a consumer:**
  - `execute`. It runs detached and survives the consumer quitting. An
    interrupted run leaves `placing` roots for `execute --resume`.
  - `tag-apply` without `--dry-run`. An interrupted library tag write is
    recovered by the next non-dry `tag-apply` on that release; until then,
    `tags` reports `recovery_pending`.

**Killing a command.** A consumer signals the command's process group:
SIGTERM first, then SIGKILL no sooner than 10 s later.
- On SIGTERM, SIGINT or SIGHUP during a helper run (unpack tool, beets
  shim, tag helper), the CLI kills that helper's process group and waits
  up to 5 s for it. It then removes the helper's partial output, best
  effort.
- A stop signal outside a helper run ends the CLI at once.
- The next `scan` removes anything an unpack left behind.

**Inert state.** A consumer renders an inert state (explanatory tooltip)
only when the version gate fails, or when no `status` load has succeeded
yet and `version` or `status` fails with `E_NO_CLI`, `E_NO_RULES`,
`E_BAD_RULES` or `E_CLI_TIMEOUT`. Every other error is reported for the
command that produced it (e.g. `E_BAD_STATUS` on one root) and does not
make the consumer inert. A failed refresh after a successful load keeps the last
loaded data. In every case a consumer logs and never blocks playback UI.

## v1.1 changes (amendment 002, 2026-08-26)

Applied by CR adjudication; decision table in `AMENDMENTS.md` entry 002.

- **CR-001.1** — `intake reject` added to the command surface with pinned
  semantics; `rejected` now reachable (also from `new` — lifecycle diagram
  updated); terminality, `resolve --force` re-entry, non-gc-eligibility,
  and visibility in the default `status` inventory stated.
- **CR-001.2** — `intake bootstrap` listed, marked human-only / not part of
  the component-facing contract.
- **CR-001.3** — `quality_shadow` handling in execute/gc made explicit
  (primary-files-only copy/verify/count; shadows relocated by
  `--relocate-dj`, current behavior confirmed).
- **CR-001.4** — FLAC unset-MD5 "recompute+fix" dropped (option B): such
  files stay keyed `fsha1:` with `flac_md5_unset` as permanent marker; no
  repair at any stage.
- **CR-001.5 / CR-002.4** — error surfaces rewritten: open CLI-emitted
  vocabulary; `E_NO_CLI` and `E_CLI_TIMEOUT` are host-synthesized and
  reserved (CLI MUST NOT emit); unparseable stdout folds into `E_NO_CLI`.
- **CR-002.1** — universal `--json` envelope made explicit; `ok` ↔
  exit-code relation and `data` on failure specified.
- **CR-002.2** — `proposal.ranked` added to the `status --json` summary
  (top 5, ordered, feature-detected by consumers).
- **CR-002.3** — Versioning section added (option A): `schema` is an
  integer, currently 1; additive changes do not bump it; consumers
  feature-detect and ignore unknown fields.

No accepted item is breaking; `schema` remains **1**.

## v1.2 changes (amendment 003, 2026-11-15)

Applied by CR adjudication; decision table in `AMENDMENTS.md` entry 003.

- **CR-003** — FLAC with unset STREAMINFO MD5 keyed `flacmd5:` + MD5 of
  the decoded audio (option d). When the `flac` decoder is missing or
  decoding fails: `fsha1:` fallback, `flac_decoder_missing` /
  `flac_decode_failed` issue, `needs_review` on the root, no provenance tag
  write for that file. `flac` is a resolve-time dependency. Supersedes the
  v1.1 CR-001.4 option B wording. Migration: none — no sidecars or journal
  exist, production or test (the NAS test environment
  `music.intake-test` has only seen a `scan --dry-run`).
- **CR-004.1** — version gate compares the integer `schema`.
- **CR-004.2** — the three specifically handled codes named: `E_NO_RULES`,
  `E_NO_JOURNAL`, `E_BAD_STATUS`.
- **CR-004.3** — inert state limited to a failed version gate or no
  successful `status` load; other errors are per command; a failed refresh
  keeps the last data.
- **CR-004.4** — `collections --json` data shape pinned.
- **CR-004.5** — `--filter` keys pinned, `id` added, unknown key →
  `E_BAD_ARGS`, no cost guarantee for filtered calls.
- **CR-004.6** — per-file placement layout under `target_path` pinned.
- **CR-004.7** — `intake income` added (read-only).
- **CR-004.8** — `needs_review` allowed on `new`.
- **CR-004.9** — timeouts: 10 s report budget (`execute` excepted);
  read-only commands may be killed; mutating commands not before a
  15-minute cap; `execute` never.
- **CR-004.10** — `commands` added to `version` data.
- **CR-004.11** — state after `assign --by user` pinned;
  `proposal.assigned_by` added to the summary; `needs_review` stays set
  until `approve`.
- **CR-004.12** — legal source statuses per command; `execute --dry-run`
  data shape pinned; `proposal.target_path` added to the summary.
- **CR-004.13** — the sidecar survives `gc` as a `gc_done` tombstone.
- **CR-004.14** — `gc` takes roots or `--all` (`E_BAD_ARGS` otherwise); a
  named ref that is not `placed` gets `E_BAD_STATUS`.
- `proposal.ranked` is present whenever the summary has a `proposal`.

`schema` remains **1**: every `data` shape change is additive, and the
CR-003 key keeps the shape and type of `audio_hash`. CLI minor bump to
**0.3.0** for the surface changes: `gc --all`, the unknown filter key
error, the new `E_BAD_STATUS` cases (`identify`/`assign` on `rejected`,
`placing`, `placed`, `gc_done`; `resolve --force` on `placing`,
`placed`, `gc_done`; `gc` on a ref that is not `placed`), and the `income`
command.

## v1.3 changes (amendment 004, 2026-12-09)

Decision table in `AMENDMENTS.md` entry 004. Items are numbered as in the
amendment ("amendment 004 item N" elsewhere in this document).

- **Item 1** — `tags` and `tag-apply` added to the command surface, with
  their argument errors; consumers detect them with `version.commands`.
- **Item 2** — tag command addressing: a sidecar id found in the journal,
  `--release-dir` (absolute and NFC, no symlink resolution);
  `E_NOT_FOUND_OFFLINE` for an offline miss under a tier root.
- **Item 3** — legal source statuses of the tag commands. A caller states
  what it saw (`files_from`, `--files-from`); a stale comparison, or a
  status change within one call, is `E_BAD_STATUS`.
- **Item 4** — `tags --json` data; only `hint` is a closed set.
- **Item 5** — the choices file of `tag-apply --choices`.
- **Item 6** — `tag-apply --json` data (`replaced_spellings`, plural
  only); the re-read rules after a library write.
- **Item 7** — nothing applicable: exit 2, `data: null`, rows in `msg` for
  display only; `E_TAG_CONFLICT`/`E_UNDO_CONFLICT` only for `conflict` or
  `changed_since` rows or a failed file check, everything else
  `E_NO_CHANGES`; `E_VERIFY` after the journal line.
- **Item 8** — execute: the final tag set is provenance plus stored
  choices; `tag_conflict:` row issue; a failed tag write fails the root
  before the rename; `undo_id` on `placed`. Correction: step 1 no longer
  names an "identify result"; execute never wrote identify-result tags.
- **Item 9** — only files keyed `flacmd5:`, `mp3sha1:` or `pcmsha1:` take
  tag writes.
- **Item 10** — journal events `retagged` and `retag_undone`; fields
  `undo_id`, `redo_id`, `tag_changes`; finding a release in the journal;
  the undo store.
- **Item 11** — `tags` in the status summary.
- **Item 12** — `E_LOCKED` and the per-album lock.
- **Item 13** — timeouts: `tags` and `tag-apply --dry-run` get 60 s
  offline when addressed by sidecar, else 5 minutes; `tag-apply` is never
  killed. Replaces amendment 003's single 10 s budget with no separate
  class (CR-004.9), and the "whatever its flags" wording.
- **Item 14** — kills signal the process group; SIGKILL no sooner than
  10 s after SIGTERM.
- **Item 15** — atomic unpack; scan budget of 10 minutes and `deferred`;
  automatic scanners rescan until done; the 15-minute cap stays.
- **Item 16** — `gc --dry-run` lists `paths`.
- **Item 17** — `scan` and `resolve` data pinned as shipped.
- **Item 18** — `scan` rebuilds a grown `new` root that has no
  identification and no proposal (id and history kept); otherwise it sets
  `needs_review` and the review signal `files_changed`.
- **Item 19** — an income folder is never a root.
- **Item 20** — status summary: `placement_blocker` (including
  `no_collection`), `proposal.structure_slot`, `proposal.margin`,
  `cluster.confidence`, `quality`, `identification`, `review_signals`.
- **Item 21** — `E_NO_TARGET` described, including the tag commands and a
  tier root that resolves off its share.
- **Item 22** — `E_BAD_RULES` described; it joins the specifically handled
  codes and the inert-state rule.
- **Item 26** — `E_TAG_WRITER` described.

Items 23 and 25 concern the worker docs and the overview; item 24 is this
section and the status line. Deferred to a later amendment: restructuring
existing library folders, deleting rejected roots, and removing emptied
folders after gc.

Items 3, 15, 18 and 19 change behaviour but no data shape. `schema`
remains **1**: every other `data` change is additive or documents shipped
output, and a v1.2 consumer copes with any row in `written` and ignores
`deferred`. CLI minor bumps: **0.4.0** for the tag commands (registration,
`E_LOCKED`, `E_TAG_WRITER`, `E_TAG_CONFLICT`, `E_UNDO_CONFLICT`,
`E_NO_CHANGES`, `E_NOT_FOUND_OFFLINE`, the journal events, `files_from`
and `--files-from`), then **0.5.0** for the scan budget, the `new`-root
rebuild, the income-folder rule, `gc --dry-run` paths and the status
summary fields.
