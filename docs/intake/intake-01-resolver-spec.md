# Intake 01 — Release-Root Resolver & Sidecar Schema

**Repo destination:** `docs/intake/intake-01-resolver-spec.md`
**Owner:** tools worker · **Depends on:** doc 3 (contract) for CLI conventions
**Status:** draft v1 — 2026-07-11

## Purpose

Given an income folder of arbitrary mess (flat soulseek dumps, Bandcamp zips,
nested artist folders, scene rips, multi-disc sets, loose singles, ISOs),
detect **release roots** — the directory unit that maps 1:1 to one release in
the canonical library — and persist findings as `.intake.json` sidecars.
`resolve` is **pure**: it never modifies, moves, or tags audio files.
Archives are the one exception: unpack happens in `scan` (pre-resolve) into a
sibling folder; originals kept until `gc`.

## Algorithm

### Pass 1 — candidate discovery (bottom-up)
Walk the tree depth-first. Every directory directly containing ≥1 audio file
(`flac,mp3,wav,aiff,m4a,ogg,ape,wv`) becomes a candidate unit. Read a tag
snapshot per file (ffprobe or music-metadata lib): albumartist, artist, album,
tracknumber, disc, date, plus codec/bitrate/samplerate/bitdepth.

### Pass 2 — merge upward (multi-disc)
Merge sibling candidates into their parent when:
- child dir names match the disc pattern: a prefix `cd|disc|disk|vinyl|side|lp`
  (any case) followed by a numeric index (`CD1`, `cd 2`, `disk-2`, `Disc 07`),
  optionally followed by a disc title after whitespace, a dash or a bracket
  (`CD1 - Disc Title`, `CD1 Disc Title`, `Disc 2 - X`); or by a single letter
  after a separator (`Side A`); or by a spelled-out number one–ten
  (`Disc One`). Any other word after the prefix is not a disc dir ("Disk
  Jockey", "Side Projects", "Discography"), AND
- children share one (albumartist, album) cluster (album name may differ only
  by a disc suffix), OR children are untagged but parent name parses as a
  release per the naming convention, OR the children's files (with the
  parent's own, if any) form one Various Artists release (below).

The disc number comes from the numeric or spelled index, else the files' disc
tags, else sibling order. Bootstrap (doc 2) uses the same disc-dir detector.

### Pass 3 — split downward (dump folders)
Within one candidate, cluster files by normalized (albumartist|artist, album).
If >1 cluster with ≥2 files each → split into virtual roots (sidecar per
cluster, files enumerated explicitly; no file moves). Files not fitting any
cluster (singletons) → `singles` queue entries. A candidate whose files form
one Various Artists release is not split: it is one root.

### Various Artists releases
Some compilations set each track's album artist to the track's own artist,
so the (albumartist, album) clusters split one release into per-artist roots
or singles. A file set is one VA release when all of these hold:
- every file has the same normalized album tag;
- the album-artist tags disagree (≥2 distinct values; a set whose album
  artist is absent or uniform already forms one cluster);
- ≥3 distinct lead credits (album artist, else artist, with a `feat.`/`ft.`/
  `featuring` guest suffix dropped), none on half the files or more, so an
  artist album with a few guest-credited tracks stays that artist's album;
- every file has a track position and no (disc, track) position is claimed
  twice, except by copies of the same track (same artist and title: quality
  shadows). This keeps two artists' same-titled albums apart (both have a
  track 1).

A VA root gets `cluster.albumartist` "Various Artists" and its purity signal
clusters by album alone. Doc 2 routes an artist of Various Artists (also
Various, VA, V.A., V/A) to `structure_slot: "compilations"`.

### Disc in the track number
When no file of a candidate has a disc tag, every file has a track number,
each is ≥101 and not a multiple of 100, and the hundreds present are 1..k
with no gap (101.., 201.., …), the resolver reads disc = ⌊n/100⌋, track =
n mod 100. Files merged from disc dirs must decode to their dir's disc
number, else the numbers stay plain. The decoded positions feed the track
sequence signal, the quality-shadow pairing and the VA position check only;
`files[].tags` keep the track numbers as read.

### Pass 4 — signals & confidence
Per root, compute confidence 0–1 from weighted signals:

| Signal | Weight (default) |
|---|---|
| tag cluster purity (share of files in majority cluster) | 0.35 |
| tracknumber sequence completeness (1..N, per disc) | 0.25 |
| release artifacts present (cue/log/nfo/m3u/cover.*/folder.*) | 0.15 |
| dir name parses as known naming convention (see doc 2 §naming) | 0.15 |
| codec/quality homogeneity | 0.10 |

Thresholds (config, `structure.yaml`): `≥0.80` → status `resolved`,
auto-eligible for propose; `0.50–0.79` → `resolved` + `needs_review: true`;
`<0.50` → status stays `new` + `needs_review: true` (doc 3 lifecycle has no
`unresolved` status; UIs render `new` roots as unresolved — manual action,
never auto-proposed).

### Untagged fallback chain
filename pattern parse (`NN - Title`, `NN. Title`, `Artist - Title`) →
parent dir name parse → fingerprint via identify stage (doc 2), not here.

### Cluster display values
`cluster.albumartist` and `cluster.album` come from tags (majority), the dir
name parse (doc 2 grammars) is the fallback. One narrow correction: a trailing
scene source token in the tag album (WEB, CD, VINYL, TAPE, FLAC, MP3, as in
"Album WEB") is dropped only when the dir name parse gives the same album
without it (normalized comparison). Any other tag album is kept as is. A
Various Artists release (above) is credited "Various Artists".
`files[].tags` record the tags as read, with one exception: a file merged
from a disc dir that has no disc tag gets the dir's disc number as `disc`.

## Edge cases (must-handle list)

- Archives (`zip,rar,7z`): `scan` unpacks to `<name>.unpacked/`; resolver
  treats unpacked dir; original archive referenced in sidecar `source.archive`.
  The unpack is atomic (doc 3, "Scan"): it extracts into
  `<name>.unpacked.partial/` beside the archive and renames that to
  `<name>.unpacked/` only after a clean extraction. A `.unpacked.partial`
  dir is never walked or resolved, and the next scan removes it before it
  retries the archive, so a scan killed mid-unpack leaves nothing that is
  taken as a root or as half an album.
  rar entries are verified against their header CRC32; encrypted,
  BLAKE2-only and multi-volume archives are refused. A solid RAR4 is
  extracted with `unar` when it is on PATH (bsdtar cannot extract one), else
  refused. Entry names in no recorded encoding (zip names without the UTF-8
  flag, plain RAR4 names) are decoded with the best-scoring of cp437, cp852,
  cp1252 and cp1250 (tools/intake README); when a tie between them was
  broken by the fixed order, every root from that archive gets
  `archive_name_code_page_guessed:<cp>` in `quality.issues` and
  `needs_review: true`.
- Scan budget (doc 3, "Scan"): `scan` starts no new unpack once it has run
  for 10 minutes, measured from the start of the run and across every
  income folder of `scan --all` (`--dry-run` included). An archive it did
  not start is listed in that income's block as `deferred` and its roots
  are not resolved in this run; the next scan takes it up. An archive whose
  `<name>.unpacked/` already exists is never deferred: no unpack is needed.
  An archive another scan is unpacking (its lock stays busy for 5 s) is
  deferred too, so two scans never extract into one partial dir.
- Archives that cannot be extracted (corrupt, password-protected,
  unsupported): the tool runs once; later scans report the stored
  `E_ARCHIVE` until the archive, the tool or the code page rules change.
  Failures that may pass (timeout, full disk, unknown) are tried again on
  every scan.
- Income folders (doc 3, "Scan"): an income folder is never a root.
  `scan` and `resolve` write no sidecar into the income folder itself
  (neither `.intake.json` nor a virtual `.intake.<id>.json`), so loose audio
  files at its top level are not resolved, not even as singles, and no
  dump dir split happens there. A disc image (`iso/bin+cue`) at its top
  level gets no stub either. Pass 2 never merges disc dirs into an income
  folder. The check compares both the configured path and its real path,
  so a symlinked income folder, or a `resolve` given the income folder
  itself, behaves the same.
- `iso/bin+cue`: flag `needs_review`, never auto-unpack.
- Mixed-quality duplicates in one dir (mp3 + flac of same tracks): cluster by
  (album, tracknumber); prefer lossless set as primary, mark each file of the
  other set with `"quality_shadow": true` in `files[]` and add a
  `quality_shadow_set:<codec>` entry to `quality.issues`. Signals are computed
  over primary (non-shadow) files.
- Nested artist dumps (artist dir containing many release dirs): each release
  dir is its own root; artist dir is never a root if ≥2 children resolved.
- Hidden/system junk: skip `@eaDir`, `.DS_Store`, `._*`, `Thumbs.db`.
- Pre-existing sidecar: re-resolve only with `--force`; otherwise trust it,
  with one exception: a grown `new` root (next item).
- A `new` root that grew (doc 3, "Scan"; plain `scan` only, never
  `resolve` without `--force`). It applies to a candidate dir whose only
  sidecar is `.intake.json`, a whole-dir (not virtual) root in status
  `new`. Such a root has **changed** when the set of audio file paths the
  walk finds for the candidate now (relative to the root, disc dirs
  included, quality shadows included) differs from the set of
  `files[].path`: a file was added, removed or renamed. Names only; a file
  rewritten under the same name is not a change. Then:
  - No `identification` and no `proposal`: `scan` rebuilds the root as
    `resolve --force` would, keeping its id and history and appending a
    `re-resolved` event, and lists it in `written` with its new status
    (the rebuild may leave `new`). This holds only while the rebuild is
    still one whole-dir root: when the dir would now split into virtual
    roots, the root is kept and flagged as below instead (a split root
    could not carry the id). Whether it would split is decided from the
    tags before any `audio_hash` is computed, so a root kept this way is
    never read in full, however often scan sees it. The rebuild is
    checked again under the album lock; a root identified or proposed in the meantime is kept,
    and the next scan flags it.
  - Otherwise: the root is kept, `cluster.needs_review` is set and
    `files_changed` is recorded (below), with a `files_changed` history
    event. Status reports the review signal `files_changed` (doc 2).
  - A later scan that finds a different change replaces `files_changed`
    (another history event); one that finds the files matching
    `files[]` again removes it, with no event. `needs_review` stays set,
    as always.
  - `--dry-run` writes neither; it lists a rebuild in `written`. A root
    whose lock is busy gets `E_LOCKED`; the next scan records it.
  - Roots in other statuses, and virtual roots, are never subject to it.
- FLAC with unset STREAMINFO MD5 (doc 3 v1.2, CR-003 option d): keyed
  `flacmd5:` + MD5 of the decoded audio (`flac -d --force-raw-format
  --endian=little --sign=signed`, streamed into the hasher), the value a
  correct STREAMINFO MD5 holds, so tag writes and a later repair keep the
  key. `flac_md5_unset` in `quality.issues` marks the value as computed. No
  repair at any stage: `resolve` never mutates inputs and `execute` never
  rewrites the audio of the copies. Without a usable decoder (`flac` not on
  PATH, or decoding fails, which often means a corrupt file) the file is
  keyed `fsha1:` (whole-file SHA1) with `flac_decoder_missing` or
  `flac_decode_failed` beside `flac_md5_unset`, the root gets
  `needs_review: true`, and execute writes no provenance tags to that file
  (issue `provenance_tags_skipped:flac_fsha1`). Verify re-checks each file
  against the key it was recorded with, so an `fsha1:` file still verifies
  after `flac` is installed. `flac` is a resolve-time dependency.

## Tier eligibility (normative)

`quality.tier_eligible` is computed per release from its file set
(rules configurable in `structure.yaml`, defaults below):

| Condition | tier_eligible |
|---|---|
| any DSD (dsf/dff) OR PCM above 16-bit/48 kHz | `uhq` |
| all lossless at ≤16/48, or tolerated high-bitrate lossy when marked unobtainable-lossless | `hq` |
| below lossy tolerance (e.g. <V0/~256 kbps) | `reject` (needs_review; never auto-proposed) |

Mixed sets (e.g. hi-res + redbook in one release) → highest tier of the
primary cluster; quality shadows noted in `quality.issues`.
`music` (legacy mp3 tree) is **never an intake target** — it is frozen;
it may serve as a low-weight prior source only (doc 2).

## Sidecar schema — `.intake.json` v1

Written at release root as `.intake.json`. Virtual/split roots have no
directory of their own: their sidecars are written in the candidate directory
(the dump dir) as `.intake.<id>.json`, one per cluster, with `"virtual": true`
and files enumerated explicitly. Singles-queue entries are per-file virtual
sidecars additionally marked `"singles": true` (their `cluster.album` is null;
they always carry `needs_review: true` until identify). `id` is deterministic
(hash of income folder, root path relative to it, and cluster file set), so
re-resolving reproduces the same id; `--force` re-resolve preserves the
existing id and appends a `re-resolved` history event. `files[].bitrate` is
integer kbps (lossy only, null for lossless); `discs` is
`[{ "dir": "CD1", "disc": 1 }, …]` for merged multi-disc roots, else null.

```json
{
  "schema": 1,
  "id": "itk_9f3ac2d1",
  "resolver_version": "0.1.0",
  "resolved_at": "2026-07-11T14:30:00+02:00",
  "source": { "income_folder": "slsk", "source_type": "soulseek",
              "archive": null },
  "virtual": false,
  "files": [
    { "path": "01 - Iliona.flac",
      "audio_hash": "flacmd5:af3e…",
      "codec": "flac", "sample_rate": 44100, "bit_depth": 16,
      "bitrate": null, "duration": 512.3,
      "tags": { "albumartist": "Aes Dana", "album": "Pollen",
                "tracknumber": 1, "date": "2012" } }
  ],
  "discs": null,
  "cluster": { "albumartist": "Aes Dana", "album": "Pollen",
               "confidence": 0.93, "needs_review": false,
               "signals": { "purity": 1.0, "seq": 1.0, "artifacts": 0.5,
                            "name_parse": 1.0, "quality_homog": 1.0 } },
  "quality": { "tier_eligible": "hq", "issues": [] },
  "identification": null,
  "proposal": null,
  "status": "resolved",
  "history": [
    { "ts": "2026-07-11T14:30:00+02:00", "event": "resolved",
      "by": "intake@0.1.0" } ]
}
```

`identification` and `proposal` objects are defined in doc 2; `status`
lifecycle and `audio_hash` algorithm are normative in doc 3.

`history[]` is append-only, one entry per transition or stage:
`{ "ts", "event", "by" }`. `by` is `intake@<CLI semver>`, the CLI that made
the transition (the resolver's own version is `resolver_version`, the
engine's is `proposal.engine_version`). A `rejected` entry (`intake reject`, doc 3) also
carries `"reason"` (free-form text) when `--reason` was given:
`{ "ts": "…", "event": "rejected", "by": "intake@0.2.0", "reason": "…" }`.
`tag_choices_stored` and `tag_choices_cleared` (amendment 004) are
appended by `tag-apply` when it stores tag choices or `--clear` removes
them; `--clear` on a root without choices writes nothing.
`files_changed` (amendment 004 item 18) is appended by `scan` when it
records or replaces `files_changed`; `no_evidence` (amendment 004 item 20)
by `assign` or `propose` when they record `no_evidence`. Both are below.

### `files_changed` (additive; amendment 004)

Written only by `scan`, on a kept `new` whole-dir root whose audio files
changed, when that root has an identification or a proposal, or when its
rebuild would split it into virtual roots (Edge cases, "A `new` root that
grew"); absent otherwise:

```json
"files_changed": { "at": "2026-12-09T10:00:00+01:00",
                   "added": ["05 New Track.flac"], "removed": [] }
```

`added` and `removed` are paths relative to the root, sorted, against
`files[]`; `at` is when this change was first recorded. `resolve --force`,
and the rebuild of a grown root, drop it.

### `no_evidence` (additive; amendment 004)

The record behind the status summary's `placement_blocker: "no_collection"`
(doc 3): the last engine assignment found no assignment evidence for a root
that has no proposal.

```json
"no_evidence": { "at": "2026-12-09T10:00:00+01:00", "by": "propose" }
```

- Written by `assign` (`by: "assign"`), or by `propose`, which runs the
  engine on a root without a proposal (`by: "propose"`), when the engine
  returns no proposal and the root has none. Only then: an `assign
  --force` that finds no evidence keeps the older proposal and records
  nothing. `E_NO_EVIDENCE` is reported as before; status and
  `needs_review` are untouched.
- Written once: a repeat finding while the record is present writes
  nothing. `--dry-run` writes nothing.
- Removed whenever a proposal is written (an engine proposal or `assign
  --collection`), so a sidecar with `no_evidence` never has a proposal.
  `resolve --force` rebuilds the sidecar without it.

### `tag_choices` (additive; amendment 004)

Written only by `tag-apply` (doc 2, "Tag comparison and merge"); absent when the root has no stored choices. The tag choices
the dialog made (or `--all-better` selected) before placement, which
execute writes to the library copies, never to the income files:

```json
"tag_choices": {
  "made_at": "2026-11-26T10:00:00+01:00",
  "by": "user",
  "releases": { "mb": null, "discogs": "1234567" },
  "applied_at": null,
  "changes": [
    { "path": "01 Example Track.flac", "field": "TITLE",
      "value": ["Don't Stop"], "source": "discogs", "expect": ["Dont Stop"] },
    { "path": null, "field": "ALBUMARTIST", "value": ["Åpìs"],
      "source": "canonical",
      "expect": [ { "value": ["Apis"], "paths": ["01 Example Track.flac"] },
                  { "value": [], "paths": ["02 Other Track.flac"] } ] }
  ]
}
```

- `by`: `user` (a choices file) or `all-better`.
- `releases`: the releases the dialog showed (the choices file's), or the
  ones `--all-better` used; `mb` is null when apply-all took nothing from a
  weak MusicBrainz search hit.
- `applied_at`: null until execute has written the choices to the library
  copies, then its timestamp.
- `stale`: present, `true`, only after an identify changed the
  identification's source or release_id; the values are kept.
- `undo_id`: absent until execute, which sets it at the `placing` write to
  the id of the undo record the placement writes (`u_` + 12 hex), so
  `execute --resume` can finish that record. Null after a failed or
  reverted execute, or once placed when no file changed.
- `changes[]`: `source` is `mb`, `discogs`, `canonical` or `user` (a typed
  value); `value` is a list of strings (`[]` removes the field).
  - A track change: `path` relative to the root dir (the same path after
    placement), a track field (TITLE, ARTIST, TRACKNUMBER, DISCNUMBER,
    MUSICBRAINZ_TRACKID), `expect` the value the dialog showed.
  - An album change: `path: null`, an album field (ALBUM, ALBUMARTIST,
    DATE, LABEL, CATALOGNUMBER, MUSICBRAINZ_ALBUMID, DISCOGS_RELEASE_ID),
    `expect` one entry per distinct current value with the files holding
    it. Only the files that passed the checks when stored are listed, so
    the entries name exactly the files the change is written to.
- A second `tag-apply` replaces the object; `--clear` removes it. Status
  and `needs_review` are untouched. `resolve --force` rebuilds the sidecar
  without it.

## CLI surface (this doc's commands)

```
intake scan   [<income>|--all]   # discover, unpack archives, then resolve
intake resolve <path> [--force]  # (re)detect roots, write sidecars
intake status [--json] [--filter status=…]
```

All commands support `--json` and `--dry-run` per doc 3 conventions.
`scan --json` blocks carry `deferred` (the scan budget, above); a rebuilt
grown root is a row in `written`, a flagged one is in `kept`. The
`status --json` summary fields of amendment 004 item 20 (doc 3) are
derived from the sidecar at `status` time; `placement_blocker:
"no_collection"` reads `no_evidence`, and the review signal
`files_changed` reads `files_changed`.

## Testing

Fixture corpus: read-only copy of a `music.todo` slice (contains zips, ISO,
scene names, dumps). Golden tests: fixture tree → expected sidecar set.
Property: resolver idempotent (second run without `--force` = no-op).
Acceptance gate for P1: ≥90% of fixture roots correctly bounded; zero file
mutations (verified by tree hash before/after).
