# Intake 02 — Identification & Genre-Folder Assignment Engine

**Repo destination:** `docs/intake/intake-02-assignment-spec.md`
**Owner:** tools worker · **Depends on:** doc 1 (sidecars), doc 3 (contract)
**Status:** draft v1 — 2026-07-11

## Purpose

Two pure modules invoked after resolve:

1. **identify** — establish what the release *is* (canonical artist, title,
   year, label, cat#, Discogs/MB ids).
2. **assign** — decide *where it belongs*: ranked genre-collection folders
   with confidence. Target ≥90% top-1 accuracy on typical ingest.

`assign` is a standalone library export — consumed by intake, by the Tidal
cache feature in the tidal integration plugin, and by future downloaders.

## Identify

### Fast path (try first)
1. Parse folder name against known conventions (ordered grammar):
   `Artist [YYYY] Title (Label; Cat#)`, `Artist [YYYY] Title [Label, Cat#]`,
   Discogs-block variant, scene pattern `Artist-Title-(CAT)-WEB-YYYY-GRP`,
   dash variants (`Artist - Title`, `(YYYY) Artist - Title`), underscore
   variants. Emit parsed fields + which grammar matched (order and rules under
   Implementation notes, "Folder-name grammars").
2. Merge with embedded tags (tags win for artist/title, folder wins for
   label/cat# when tags lack them). The year is the one most files' date tags
   start with; a value that starts with no year from 1900 to 2099 (`0`, `NaN`)
   does not count, and without one the folder's year is used.
3. Confirm against Discogs API (search by artist+title+cat#). One confirmed
   match → done (`identification.status: "fast_path"`). The results naming
   the artist and title are one release, often in several pressings: the
   artist compares without Discogs' ` (n)` suffixes and word-final `*`
   (also not recorded). The pick: the pressings with the folder's cat#
   when one has it, then the earliest year, then a download (File) or CD
   before other formats, then Discogs' order. When the pressings it was
   picked from differ in label or cat#, `needs_review` is set and the others
   are `identification.candidates`. A search with no result is tried once
   more with trailing format, bit-depth and year words taken off the title
   (`Pollen 2012 FLAC` → `Pollen`).

### Hard path — beets shim
Python adapter `tools/intake/shim/beets_identify.py` (thin, ~100 lines):
uses beets internals (autotag candidate search, discogs plugin, chroma/fpcalc
fingerprinting) **without** the import flow. Interface:

```
beets_identify.py <release_dir> <file>... --json
→ { "candidates": [ { "source": "discogs|mb", "release_id": …,
     "artist": …, "album": …, "year": …, "label": …, "catno": …,
     "distance": 0.08, "track_mapping": { "<file>": "<track title>", … } } ] }
```

`<release_dir>` is the root's sidecar dir and each `<file>` is one entry of
its `files[].path`, relative to that dir, quality shadows excluded. The root's
own file list, not a listing of the dir, is what beets sees: a multi-disc
root's tracks sit in its disc dirs (`cd1/01 x.flac`), and a virtual root's dir
holds other roots' files too. The shim refuses a file that is absolute, has a
`..` component, resolves outside `<release_dir>` or is not an existing regular
file (exit 2), and skips files without an audio extension. `track_mapping` is
keyed by the `<file>` argument as given, so `cd1/01 x.flac` and `cd2/01
x.flac` stay apart; for a flat root that is the file name.

Invoked as subprocess by the CLI only when fast path fails or its Discogs
confirmation is ambiguous. Distance ≤0.15 → accept top candidate; else attach
top 3 as `identification.candidates` and set `needs_review`.

*beets versions:* the shim supports beets 1.6 and 2.x and detects the API
shape. beets ≥ 2.14 takes a `Source` and returns `Proposal(candidates,
recommendation)`; older versions take the items and return
`(artist, album, Proposal)`. From 2.4 every metadata source, MusicBrainz
included, is a plugin: the shim loads the beets config's `plugins` list
(beets' default `[musicbrainz]`) and never adds to it. Only MusicBrainz and
Discogs candidates are emitted. In practice chroma/fpcalc adds nothing
(beets fingerprints only in its import flow), and the discogs plugin adds
candidates only on beets ≥ 2.4 with a configured token. The shim must run on
beets' own interpreter: the CLI picks it by the interpreter rule ("Tag
comparison and merge", Interpreter) unless `INTAKE_BEETS_SHIM` gives the
full command (`tools/intake/README.md`).

## Tier routing (precedes collection choice)

Tiers are first-class in `structure.yaml`:

```yaml
tiers:
  music.uhq: { root: /volume1/music/music.uhq }
  music.hq:  { root: /volume1/music/music.hq }
  music:     { root: /volume1/music/music }  # never a placement target; library tag edits are allowed in it
```

A release goes to `music.uhq` or `music.hq`, and nowhere else. Which of the
two is decided by `resolver.hires` in the same file (`bit_depth_over`,
`sample_rate_over`), not by a setting of the tier. Any other tier listed only
says that its folder is part of the library (`tags` and `tag-apply` accept a
`--release-dir` in it). The keys `gate` and `growth` of older files are
ignored. A `root` may start with `~/`; a relative one is relative to the
rules folder, as are `journal.path` and `gc.dj_zone`.

`assign` receives `tier_eligible` from the sidecar (doc 1) and resolves the
tier root first; the collection scorer then picks the genre folder **within**
that tier. The genre map is tier-independent (one artist → one collection,
regardless of tier); cross-tier duplicates are expected and legal (uhq copy =
quality shadow of an hq release; distinct audio_hash, distinct journal rows).

## Assign — ranked evidence scorer

```
score(folder) = wa·P(folder|artist) + wl·P(folder|label)
              + ws·simVote(folder)  + wt·styleHint(folder)
```
Default weights `wa=0.5, wl=0.25, ws=0.15, wt=0.10` (config in
`structure.yaml`; tune after feedback data exists). Evaluation is lazy: if the
artist prior is unique and strong (single folder, ≥2 releases), short-circuit
with confidence 0.95+ and skip network tiers.

### Tier 1 — artist prior
From `genre-map.yaml`: P(folder|artist) = release-count distribution of the
artist across collections. Matching is normalized: casefold, strip diacritics,
`&`↔`and`, articles. Collab handling: try full string first (exceptions list
covers names containing separators); else split on `&, feat., ft., vs., x,
meets, with` (spaces around them) and on a comma followed by a space ("A, B";
"10,000 Maniacs" never splits) — each known member votes with its own prior,
averaged.
Alias expansion: on first miss, fetch Discogs artist aliases/ANVs + groups
once, cache into `genre-map.yaml` under `aliases:`.

### Tier 2 — label prior
From `label-map.yaml`: P(folder|label) from the label's release distribution
in the existing tree (labels are highly genre-coherent — Ultimae ⇒ Psychill).
Catches "new artist, known label".
A catalogue number that a folder name's single block field leaves at the end
(`Some Label SR 002`) is not part of the label: `bootstrap` counts the release
for `Some Label`, and keys of an older map that carry one count together with
it. Only a clear number comes off (a code of capitals and digits, or the
label's own name again with a number); `Hall 12`, `QX 12` and `Some Label (3)`
stay whole. Folder names and tags keep the field as it is.

### Tier 3 — similarity vote
- Last.fm `artist.getSimilar` (API client exists in the suite / scrobbler):
  intersect similar artists with genre-map; each known one votes for its
  folder weighted by Last.fm match score. Cache per artist, TTL 90d.
- Discogs styles/genres of the identified release mapped through
  `styles.yaml` (hand-curated style → folder hints).

### Output (into sidecar `proposal`)
```json
"proposal": {
  "engine_version": "0.1.0",
  "ranked": [
    { "collection": "[Psychill & Chillout & Psydub]", "score": 0.91,
      "evidence": { "artist_prior": 0.95, "label_prior": 0.88 } },
    { "collection": "[Ambient]", "score": 0.31, "evidence": { … } }
  ],
  "target_collection": "[Psychill & Chillout & Psydub]",
  "confidence": 0.91, "margin": 0.60,
  "target_path": "/volume1/music/music.hq/[Psychill & Chillout & Psydub]/Aes Dana/Aes Dana [2012] Pollen (Ultimae Records; inre042)",
  "structure_slot": "artist",        // artist | releases | compilations | singles
  "assigned_by": "engine",           // engine | user
  "alternates_shown": true
}
```
Confidence = top score; `margin` = top − second. `confidence <0.6` or
`margin <0.2` ⇒ `needs_review` (extension shows the picker prominently).
Naming/slot computation applies `structure.yaml` (threshold, templates —
values pending the five TBDs; implement behind config).

### Feedback loop
Every user override (`assign --collection X --by user`) appends to
`overrides.log.yaml` and increments the artist's count for X in
`genre-map.yaml` with `source: feedback`. Corrections are training signal;
priors sharpen with use.

## Bootstrap (one-off command)

Doc 03 "Setup commands" pins `bootstrap`'s options, safety rules and data
(amendment 005).

`intake bootstrap --tree /volume1/music/music.hq [--tree …uhq]` — a scan
that only reads the trees, producing: `genre-map.yaml` (artist → per-collection release counts, from
artist dirs and parsed release-folder names in `[Releases]`/flat dirs),
`label-map.yaml` (from `(Label; Cat#)`/`[Label, Cat#]` parses, label-block
rules under Implementation notes), and
`naming-variants-report.md` (evidence for the TBD decisions).
Optional `--tree /volume1/music/music --prior-weight 0.3`: the legacy mp3
tree can contribute artist priors at reduced weight (hoarding-era assignments
are less curated) — **pending the user's decision**.

## Setup: the rules folder `init` writes (amendment 005)

`intake init` (doc 03 "Setup commands") writes the three files a first
setup needs, from a spec file and the templates in
`tools/intake/templates/rules/`:

- **`structure.yaml`**: `tiers.music.hq.root`, `tiers.music.uhq.root` and
  `journal.path`, the spec's values. Every other setting of that file is
  there as a comment with its default: `naming`, `assign`, `resolver` and
  `gc`. A test compares those comments with the defaults in the code.
- **`styles.yaml`**: empty `styles` and `genres`. The style tier then votes
  for nothing.
- **`income.yaml`**: one `income` entry per folder (`name`, `path`,
  `source_type`), in spec order.

The maps (`genre-map.yaml`, `label-map.yaml`) come from `bootstrap`, or grow
from use; `artist-spelling.yaml` and `overrides.log.yaml` are created when
first needed. The templates name no collection and no artist: which folders
a library has is the user's.

## Rules repo layout — Appendix A (private, Forgejo)

```
music-rules/
├── genre-map.yaml       # artist → {collection: count}, aliases, exceptions
├── label-map.yaml       # label → {collection: count}
├── styles.yaml          # discogs style/genre → collection hints
├── income.yaml          # income folders: path, source_type, trust, handling (doc 5)
├── structure.yaml       # naming templates, tier roots, thresholds, weights
├── overrides.log.yaml   # append-only feedback events
└── docs/music.hq-structure.md
```
CLI locates it via `INTAKE_RULES_DIR` env or `~/.config/intake/config.toml`. A
`config.toml` that does not parse, or whose `rules_dir` or `python` is not a
string, is `E_BAD_RULES` (`path`: that file) for a command that needs a value
from it.
The public repo contains schema docs + fixtures only, never the real maps.

## Library layout and credit rules (amendment 003)

Normative. Where earlier text in this document disagrees (e.g. the "values
pending the five TBDs" note under Output, the Feedback loop for VA roots,
any note that gives the compilations slot `target_path: null` or calls its
layout pending), this section wins. The singles slot stays pending
(below).

### Various Artists credits

A Various Artists (VA) credit is an artist value that, ignoring case and
diacritics and with whitespace, `.` and `/` removed, reads
`variousartists`, `various` or `va` (Various Artists, Various, VA, V.A.,
V/A).

- **Assign:** for a VA credit the artist tier and the similar tier are
  unavailable: no artist prior, no short-circuit, no similar-artist vote,
  and `wa`/`ws` stay out of the score denominator. Label and style decide.
- **Feedback:** a user override on a VA root is still appended to
  `overrides.log.yaml`, but does not increment feedback in
  `genre-map.yaml`.
- **Placement:** the genre-map count update at execute (doc 03 Execute
  protocol step 5) skips a VA credit.
- **Bootstrap** never records a VA-like name as an artist. VA-like means a
  VA credit, or a name that starts with a VA token followed by whitespace:
  `VA` (uppercase only), or `V.A.`, `V.A`, `V/A`, `Various Artists` in any
  case. A VA release still counts as a release, and for its label.

### No-label credits

A no-label credit is a label value that names no label: a self-released
spelling (Self-Released, Self Released, Self Release, Self-Releases,
SelfReleased) or `No Label`, each as the whole value in any case and with
any separators, or any value starting with `Not On Label` (Discogs:
`Not On Label (X Self-released)`).

- It is never a key in `label-map.yaml`.
- In assign, an input label of that kind is absent, not evidence: no label
  prior, and `wl` stays out of the score denominator, as for a null label.

### Library layout for new placements

Decides the artist-folder threshold and the compilations slot. A placement
targets a collection dir `<tier root>/<Collection>` in the target tier.
Within it:

| Release | `target_path` under the tier root | `structure_slot` |
|---|---|---|
| Artist already has ≥1 release in this collection | `<Collection>/<Artist>/<release folder>` | `artist` |
| Artist has no release in this collection | `<Collection>/[Releases]/<release folder>` | `releases` |
| Various Artists release | `<Collection>/[Compilations]/<release folder>` | `compilations` |

- "Already has" is read from the collection dir on disk at propose time:
  an existing artist dir, or a release of that artist in `[Releases]` or
  loose in the collection dir. Counting is per collection within one tier:
  releases in another collection, or in the same collection in another
  tier, do not count.
- Artist names are compared after the normalization the assign engine
  applies to map keys (Unicode NFD with diacritics removed, case folded,
  whitespace collapsed); a release's artist is parsed from its folder name
  with the naming grammars. This is interim: fuller name normalization
  (collabs, aliases, a leading "The") stays pending.
- Compilations get a real `target_path`; it is no longer `null`.
- The rule applies to every collection, including collections that still
  use the old flat layout (release dirs loose in the collection). Those
  collections are to be converted to the new layout (see Existing library
  folders).
- Existing `[Releases]` and `[Compilations]` dirs are reused whatever their
  case (one collection has `[releases]`/`[compilations]`).
- Intake never places into any other bracketed dir inside a collection:
  those are curated selections, and releases in them do not count toward
  "already has".
- `<release folder>` is unchanged: the `naming.release` /
  `naming.release_no_label` template.

### Existing library folders

`propose` and `execute` never move existing library folders.

- When a placement makes an artist's existing release(s) in `[Releases]` or
  loose in the collection belong in an artist folder, the user is notified,
  and the move is a separate, approvable action.
- The same applies to converting an old flat collection to the new layout.
- That restructure operation (proposal, approval, journaled move, impact on
  foobar2000 playlist paths) is left to a later amendment.

### Still pending

- Singles slot (`structure_slot: "singles"`, `target_path: null` until
  decided), collab handling, name normalization, bracket style.
- Folder name for a no-label credit: a Discogs label `Not On Label (X
  Self-released)` with catno `none` currently yields a folder name ending
  in `(Not On Label (X Self-released); none)`.

## Tag comparison and merge (amendment 004)

`intake tags` (read the comparison) and `intake tag-apply` (apply chosen
fields, clear stored choices, undo, recover) are in the command surface
since CLI 0.4.0 (amendment 004, contract v1.3) and listed in `version`
`commands`. The developer switch `INTAKE_DEV_COMMANDS` that gated them
before is no longer read. Synopses, reply shapes and exit codes:
`tools/intake/README.md`, "Tag commands". This section describes the
behaviour as built; constants are named with their file under
`tools/intake/`.

### Sources and which release

- **current**: the release's files as the tag I/O helper reads them, the
  root's files before placement and the library files after. Labelled
  `tidal` when any file carries `TIDAL_TRACK_ID` or `TIDAL_ALBUM_ID` (a
  Vorbis comment, an ID3 TXXX frame or an MP4 freeform atom). The CLI has
  no Tidal client: Tidal data enters only as the tags in the files.
- **mb**: the beets shim's release mode (`beets_identify.py --release
  <mbid>|search`), with beets' item→track mapping. The release is `--mb
  <id>`, else `identification.release_id` when `identification.source` is
  `mb`, else the best MusicBrainz candidate of a normal search.
  - A search hit counts only at a distance at or below
    `MB_SEARCH_MAX_DISTANCE` (0.25, beets' `medium_rec_thresh`;
    `src/tagsources.ts`). Above it, or without a distance, it is a weak
    match: no release (`release_id: null`, no values, alignment `none`),
    the issue `mb_weak_match`, and the hit listed first among the
    alternatives. The check runs after the cache read.
  - A release by id (`--mb`, the identification's) is never cut off. The
    source carries `search` (true for a search hit) and `distance`.
  - Values: the album artist credit as printed, album, date
    (`YYYY[-MM[-DD]]`), label, catno, the release MBID; per matched file
    title, artist credit, track, disc and the recording MBID.
- **discogs** (`/releases/{id}`; needs a token): `--discogs <id>`, else
  the identification's release when its source is `discogs`, else a search
  by artist and album (the identification's, else the sidecar cluster's,
  else the most common current tags), at most 5 hits.
  - Hits are taken in search order. A hit is set aside when its catno or
    year disagrees with the query's (where both are known), or when its
    artist and title do not both match the query's (`sameArtistTitle`:
    identify's normKey comparison, the hit's artist also without ` (n)`
    and `*`; two Various Artists spellings match). The others are fetched
    one by one (at most `MAX_DISCOGS_FETCHES`, 3) until one has as many
    tracks as the release has files.
  - None left: no release; the issue `discogs_weak_match` when a hit was
    set aside for its artist or title, else `discogs_release_not_found`;
    the hits stay listed as alternatives. A release by id is never checked
    this way.
  - Values after cleanup: artist names lose ` (n)` and a trailing `*`, a
    credit's `anv` wins, credits are joined with their `join` strings; a
    no-label credit (`util.isNoLabel`) and catno `none` are no value. DATE
    is `released` without a `00` month or day, else the year. Per aligned
    file: title, the track's artists (else the release's), track, disc.
- **canonical**: `artist-spelling.yaml` (below), ARTIST and ALBUMARTIST
  only: the list's spelling of the current value, or of the first source
  candidate when the current value is empty. An album candidate needs
  every non-empty current value to map to one spelling.
- **Alternatives**: up to 3 per source (`MAX_ALTERNATIVES`), each
  `{release_id, distance, title, date, country, format, catno,
  track_count}`, null where the source has no such label. They cost no
  extra request: search results, the fetches already made, or, for a
  release by id, the identification's stored candidates.
- **Issues** when a source gives nothing: `beets_unavailable` (shim or
  beets missing), `mb_release_not_found` (beets 2.4+ does not tell "not
  found" from "unreachable"; with an older one an outage is `beets_error:
  MusicBrainz not reachable`), `shim_timeout`, `mb_offline_miss`, `mb_weak_match`,
  `discogs_token_missing`, `discogs_token_file_mode`, `discogs_unreachable`,
  `discogs_offline_miss`, `discogs_release_not_found`, `discogs_weak_match`.
  Any other shim error is passed on as named (`shim_bad_output`,
  `shim_exit_<n>`, `beets_error: <text>`).

### Fields (v1), aliases and writing

- Album fields, listed once per release (`ALBUM_FIELDS`, `src/tagio.ts`):
  ALBUM, ALBUMARTIST, DATE, LABEL, CATALOGNUMBER, MUSICBRAINZ_ALBUMID,
  DISCOGS_RELEASE_ID. Track fields, per file (`TRACK_FIELDS`): TITLE,
  ARTIST, TRACKNUMBER, DISCNUMBER, MUSICBRAINZ_TRACKID. Not in v1: GENRE,
  COMMENT, artwork, totals, composer and other credits.
- Alias sets (`ALIASES`, `shim/tag_io.py`), read in this order. Vorbis and
  APEv2 keys and TXXX/freeform descriptions match case-insensitively; `…`
  stands for `----:com.apple.iTunes`.

| Field | Vorbis (FLAC, Ogg, Opus) | ID3v2 (MP3, WAV, AIFF, DSF) | MP4 | APEv2 (MP3) |
|---|---|---|---|---|
| ALBUM | `ALBUM` | `TALB` | `©alb` | `Album` |
| ALBUMARTIST | `ALBUM ARTIST`, `ALBUMARTIST` | `TPE2` | `aART` | `Album Artist`, `AlbumArtist` |
| DATE | `DATE`, `YEAR` | `TDRC` (`TYER` in v2.3) | `©day` | `Year` |
| LABEL | `LABEL`, `PUBLISHER`, `ORGANIZATION` | `TXXX:LABEL`, `TPUB` | `…:LABEL` | `Label`, `Publisher` |
| CATALOGNUMBER | `CATALOGNUMBER`, `CATALOG #` | `TXXX:CATALOGNUMBER` | `…:CATALOGNUMBER` | `CatalogNumber` |
| TITLE | `TITLE` | `TIT2` | `©nam` | `Title` |
| ARTIST | `ARTIST` | `TPE1` | `©ART` | `Artist` |
| TRACKNUMBER | `TRACKNUMBER`, `TRACK` | `TRCK` | `trkn` | `Track` |
| DISCNUMBER | `DISCNUMBER`, `DISC` | `TPOS` | `disk` | `Disc` |
| MUSICBRAINZ_ALBUMID | `MUSICBRAINZ_ALBUMID` | `TXXX:MusicBrainz Album Id` | `…:MusicBrainz Album Id` | `MUSICBRAINZ_ALBUMID` |
| MUSICBRAINZ_TRACKID | `MUSICBRAINZ_TRACKID` | `UFID:http://musicbrainz.org` | `…:MusicBrainz Track Id` | `MUSICBRAINZ_TRACKID` |
| DISCOGS_RELEASE_ID | `DISCOGS_RELEASE_ID` | `TXXX:DISCOGS_RELEASE_ID` | `…:DISCOGS_RELEASE_ID` | `DISCOGS_RELEASE_ID` |

- Read: the first alias present gives the value; the read also reports
  that alias and every other alias present.
- Write (a compare-and-set job):
  - A field goes to every alias of it the file already has, all set to the
    same value in one save: the alias already used is kept and the other
    aliases are aligned. A file without the field gets `NEW_FIELD_ALIAS`
    (for LABEL: `LABEL`, `TXXX:LABEL`, `…:LABEL`, `Label`), else the first
    alias. An empty value removes every alias.
  - The Vorbis `YEAR` alias gets only the year of a DATE. A TRACKNUMBER or
    DISCNUMBER stored as `n/total` keeps its total.
  - The ID3v2 version is kept (v2.3 is saved through mutagen's
    `update_to_v23()`); a file without an ID3v2 tag gets v2.3
    (`NEW_ID3_VERSION`). An MP3's APEv2 tag is written in step with its
    ID3v2 tag (foobar2000 reads both); its ID3v1 tag stays behind it.
  - Refused before mutagen parses the file, file untouched: an ID3v2 tag
    execute's provenance writer refuses (ID3v2.2, unsynchronisation, an
    extended header, unknown flags, two tags at the head, frames that do
    not parse), `id3_unsupported`; a format the helper cannot write,
    `unsupported_format`. Stacked tags are never collapsed: that would
    mean guessing which tag's value wins.
  - Per field: written only when the file's current value still equals
    `expect`; otherwise a conflict for that field, and the file's other
    fields are still written. Audio data, other tags and artwork are left
    alone.
- Writable files (question 1): only files whose audio_hash key survives a
  tag write, `flacmd5:`, `mp3sha1:` and `pcmsha1:`
  (`WRITABLE_KEY_PREFIXES`). Every `fsha1:` file (m4a, ogg, ape, wv, dff,
  the FLAC decoder fallback) is listed in `not_writable` (`fsha1_key`), as
  is a file the helper refuses or cannot read (`id3_unsupported`,
  `unsupported_format`, `unreadable`). Its candidates are shown but cannot
  be applied.
- Values are lists of strings (`[]` is an absent field). Comparisons are
  after NFC; TRACKNUMBER and DISCNUMBER compare numerically (`01` = `1`,
  `1/12` = `1`).
- The helper (`shim/tag_io.py`, mutagen) runs under the interpreter rule
  below, 5 minutes per run (`TAG_IO_TIMEOUT_MS`, `src/tagio.ts`). Each
  reply carries its protocol (`tag_io: 2`) and the mutagen version. Not
  starting, mutagen missing, a timeout, bad output or another protocol:
  `E_TAG_WRITER`.

### Track alignment

`src/align.ts`; quality shadows are left out.

- Discogs positions give (disc, track): `1`, `01`; `1-3`, `1.1`; `CD2-05`
  (also DVD, Disc, Disk). Vinyl sides (`A1`, `B2`, `A`, `B2a`) are numbered
  in tracklist order across the release, all on disc 1 (`C1` continues
  after `B2`). A position without a disc takes the previous track's.
- `heading` rows are skipped; an `index` row's `sub_tracks` count as tracks
  (the index row does not; `3.1` or `3a` numbers a sub-track under its
  index row, not on disc 3). The numbers are used as given when every
  track has one and no two share a key, else each disc is numbered 1, 2, 3
  in tracklist order.
- A file's (disc, track): its tags, else its path (a disc dir, the leading
  number of the name), with the resolver's 101/201 disc decoding.
- `full`: as many files as tracks, and every file's key is exactly one
  track's. Otherwise greedy pairing on title skeleton similarity (equal 1,
  words added 0.9, else bigram Dice; at least `MIN_TITLE_SIMILARITY`,
  0.6), durations within `DURATION_TOLERANCE_S` (3 s) where both are
  known, ties to the smaller duration gap, then to the matching position.
  A file without a title tag is matched by its name.
- The result is `full` when every file and track pair up, `partial` when
  some do, `none` when none do. An unpaired file gets no candidates from
  that source.
- MusicBrainz: beets' own mapping (release mode `tracks` and
  `unmatched_files`); `full` when every file has a track and the release
  has no other tracks.

### Hint rules

`src/hints.ts`, `src/fold.ts`.

- `fold(s)`: NFC, then NFKD with the nonspacing marks dropped, casefolded
  (plus ß→ss, ς→σ), typographic punctuation mapped to ASCII (’‘→', “”→",
  –—→-, …→...), whitespace collapsed. `skeleton(s)`: `fold(s)` without
  punctuation. "Åpìs", "APIS" and "Apis" share one fold key.
- No candidate row: the candidate equals the current value (after NFC,
  numbers numerically), or it is a placeholder (empty after trimming, a
  no-label LABEL, catno `none`).
- Otherwise every aspect is judged on its own and adds one reason. The
  reason codes and their verdicts are `REASONS`:
  - presence: `fills` (better);
  - text: `adds_text` (neutral: `(Original Mix)`, `feat. X`),
    `removes_text` (worse), `substantive` (different; nothing else is then
    judged);
  - diacritics: `restores_diacritics` (better), `drops_diacritics` (worse),
    `swaps_diacritics` (neutral);
  - case: `fixes_case` (all upper or all lower to mixed: better when at
    least two sources give the value, else neutral; see `agree` below),
    `flattens_case` (worse), `stylised_casing` (neutral);
  - punctuation: `adds_punctuation` (better: `Dont` → `Don't`, `Title
    Remix` → `Title (Remix)`), `drops_punctuation` (worse),
    `moves_punctuation` (neutral);
  - `typography` (' vs ’, - vs –, ligatures) and `whitespace`: neutral;
  - DATE: `more_precise` (better), `less_precise` (worse), `date_format`
    (neutral), `date_change` (different);
  - `number_change` (TRACKNUMBER, DISCNUMBER), `id_change` (an existing
    id), `list_length` (`["A", "B"]` vs `["A & B"]`): different;
  - `id3v23_join` (neutral): in an ID3v2.3 file, a single current value
    equal to the candidate's entries joined with `/`, which is how mutagen
    stores a list there. With v1's sources it does not arise: every source
    value is one string.
- The hint: worse if any reason is worse, else different if any is
  different, else better if any is better, else neutral. A change that is
  better in one way and worse in another is worse (`Dont Stop Me Now` →
  `DON'T STOP ME NOW`).
- Lists are compared entry by entry when the lengths match. An album
  candidate is judged against each distinct current value (ID3v2.3 files
  apart) and the judgements are combined: worse for any file is worse.
- ID fields are offered only to fill an empty value (question 5).
- `agree` lists the candidate's own source and every other source with the
  same value. It changes one hint (amendment 004, Q7 a): `fixes_case`
  counts as better only when `agree` has at least two sources
  (`FIXES_CASE_MIN_AGREE`, `src/hints.ts`), else as neutral; the reason
  stays listed. For every field but ARTIST and ALBUMARTIST (the only
  canonical fields) that means MusicBrainz and Discogs agree. So apply-all
  does not turn `ABBA` into `Abba` on one source's spelling.

### Apply-all (`tag-apply --all-better`)

- Builds the comparison `tags` builds (live lookups through the caches, or
  the caches only with `--offline`; `--mb`/`--discogs` switch the release),
  then `selectAllBetter`.
- Considered: the rows of the `--fields` fields (every field without it)
  that are `better`, and canonical rows that are better or neutral.
- Left out without a row: an ID3v2.3 join; an ID field that is not a fill;
  an artist field (ARTIST, ALBUMARTIST) not named in `--fields` and not
  canonical; a non-canonical row carrying `typography`.
- Skipped with a row:
  - `weak_match`: every row of a MusicBrainz release that is a search hit
    farther than `assign.shim_accept_distance` (structure.yaml, default
    0.15, the bar identify accepts a match at). These rows take no part in
    the grouping below. One row per album field, or per file and field,
    and none where another source's row changes the field. The stored
    `releases.mb` is then null. `--mb` and the identification's release
    are taken at any distance.
  - `ambiguous`: two sources give different better values for one file and
    field, or for one album field.
- Each remaining row becomes a change whose `expect` is the current value
  the comparison showed. An album ID field goes only to the files where
  it is empty. The changes then go through a choices file's checks
  (`bad_path`, `unknown_field`, `not_writable`, `bad_expect`, `conflict`).
- An explicit choice (a choices file, `source` any candidate's or `user`
  for a typed value) is applied as given, whatever its hint. One exception,
  in every form: an album ID from a source fills only the files without one
  (the others get no row); a typed value overwrites, `value: []` removes.
- **Stale comparisons** (amendment 004, Q10 a): the caller states which
  files its comparison showed, `files_from` in the choices file or
  `--files-from income|library` with `--all-better`. When the release's
  files are no longer there (placed since the window compared the income
  copy), the call is `E_BAD_STATUS` and nothing is stored or written. Not
  stated: the release's current state decides. A status change between
  addressing and the lock within one call is always `E_BAD_STATUS`; a root
  placed while `--all-better` compared is never written in the library
  instead.

### Working defaults

Confirmed by the user in amendment 004 (Q6, Q7); each is one constant.

| Question | Default | Constant |
|---|---|---|
| Q1 writable files | keys `flacmd5:`, `mp3sha1:`, `pcmsha1:` only | `WRITABLE_KEY_PREFIXES`, `src/tagio.ts` |
| Q3 folder name | album choices of ALBUMARTIST, ALBUM, DATE, LABEL, CATALOGNUMBER name the target folder, never the collection | `FOLDER_NAME_CHOICE_FIELDS`, `src/tagchoices.ts` |
| Q4 label field | the file's own label alias, else LABEL | `ALIASES`, `NEW_FIELD_ALIAS`, `shim/tag_io.py` |
| Q5 ID tags | offered only to fill an empty value | `ID_FIELDS_FILL_ONLY`, `src/commands-tags.ts` |
| Q6 quotes and dashes | neutral; apply-all never takes a non-canonical row carrying `typography` | `APPLY_ALL_TYPOGRAPHY` (false), `src/hints.ts` |
| Q7 apply-all | better rows only; artist fields only when named in `--fields` or canonical; a field two sources disagree on is skipped | `APPLY_ALL_ARTIST_FIELDS`, `APPLY_ALL_SKIP_AMBIGUOUS`, `src/hints.ts` |
| All-caps names (004 Q7) | `fixes_case` is better only when two sources give the value, else neutral | `FIXES_CASE_MIN_AGREE` (2), `src/hints.ts` |
| Q8 spelling list | apply-all takes a canonical row that is better or neutral, never worse | `APPLY_ALL_CANONICAL_NEUTRAL`, `src/hints.ts` |
| Q8 remembering | only with `--remember-artist` | `REMEMBER_SPELLING_ONLY_WHEN_ASKED`, `src/commands-tagapply.ts` |
| Q9 undo records | kept forever | `UNDO_RETENTION`, `src/undo.ts` |
| Single-disc DISCNUMBER | no fill of an empty DISCNUMBER when, for that source, every aligned track is disc 1 (or none) and no file is in a disc subdir; a file with a DISCNUMBER still gets the source's value | `FILL_DISCNUMBER_SINGLE_DISC` (false), `src/commands-tags.ts` |

### Stored choices and execute

- `tag-apply` before placement (`resolved`, `proposed`, `approved`) stores
  the checked changes as the sidecar's `tag_choices` (shape: doc 01),
  under the album lock. The files' current tags are read through the
  helper, so a missing writer is `E_TAG_WRITER` at once, not at a detached
  execute. A second apply replaces the set, `--clear` removes it; status
  and `needs_review` are untouched. History: `tag_choices_stored`,
  `tag_choices_cleared`.
- An album change stays album-level, so the folder-name rule sees it. Its
  `expect` is the album's current list as shown, `[{value, paths}]`, whose
  paths must cover every non-shadow file exactly once (else `bad_expect`).
  Each file is checked against its own entry; a file that fails
  (`conflict`, `not_writable`) is left out of the stored change, and the
  other files keep it.
- An identify that changes the identification's source or release marks
  stored choices `stale: true`; the values are kept. `resolve --force`
  rebuilds the sidecar without them.
- Execute step 2: provenance as before, then the stored choices through
  the helper, both on the temp copies, before step 3's verify.
  - A field whose copy (the income file's value) no longer equals `expect`
    is skipped, with the row issue `tag_conflict:<path>:<field>`: the
    user's newer edit wins.
  - A writer failure fails the root before the commit point, as a
    provenance failure does (`E_VERIFY`, back to `approved`). The income
    originals are never written.
  - When a file changed, a `done` undo record is written after the commit
    point and the `placed` journal record carries its `undo_id`;
    `tag_choices.applied_at` is set. `execute --resume` rebuilds an owed
    undo record from the income originals and the library files; when the
    helper cannot run the root stays `placing` with `E_TAG_WRITER`.

### Album choices name the folder (question 3)

- Album-level stored choices of ALBUMARTIST, ALBUM, DATE, LABEL and
  CATALOGNUMBER (`FOLDER_NAME_CHOICE_FIELDS`) replace those inputs of the
  release folder name: entries joined with ", ", DATE gives its year, an
  empty value overrides nothing. Every target build uses them: propose's
  `refreshTarget`, `assign --collection` and the engine's proposal.
- They never feed assignment: the collection choice, override feedback and
  genre-map learning read the identification as before.
- A store or `--clear` that changes the naming on a root with a proposal
  rebuilds `proposal.target_path` (same collection, the library read now)
  and replies `target_path: {before, after}`. A rebuilt target on a
  missing or unmounted tier root is `E_NO_TARGET`, and nothing is stored.

### Discogs client

`src/discogs.ts`.

- **Token:** `DISCOGS_TOKEN`, else the first line of
  `~/.config/intake/discogs_token` (`INTAKE_DISCOGS_TOKEN_FILE` names
  another file), so a foobar2000 started from the Finder needs no wrapper.
  A token file that group or others can read is refused: no Discogs, the
  issue `discogs_token_file_mode`. A missing, empty or blank one: no
  Discogs (`tags` reports `discogs_token_missing`). The token goes in the
  Authorization header only: never in a URL, a cache file, a log, stdout
  or an error message, and a response that contains it is not cached.
- **Rate limit:** one limiter shared by every intake process (Discogs
  counts per IP; an auto-scan and a dialog's `tags` can run at once). Its
  state is `<cache dir>/discogs/limiter.json`, updated under the lock
  `discogs-limiter`, which is held only while the state is read and
  written, never across a request or a wait. 1 request/s; while
  `X-Discogs-Ratelimit-Remaining` is below 5, one request per 60 s /
  (remaining + 1). After an HTTP 429 every process waits `Retry-After`,
  else 60 s; one call waits at most 2 minutes in total for 429s, then
  counts as `discogs_unreachable`. 10 s per request. Discogs' own figures
  (60 requests a minute with a token, per IP, over a moving 60 s window;
  the `X-Discogs-Ratelimit*` headers; 429 when exceeded) are from memory
  and unverified: Discogs' documentation refused an automated fetch.
- **Cache:** `<cache dir>/discogs/{release,search,artist}/<key>.json`, the
  raw response (`<cache dir>` is `INTAKE_CACHE_DIR`, default
  `~/.cache/intake`). TTL: release 30 days, artist 90, search 7; a real
  empty result (a search without hits, a 404 on a release or an artist) 1
  day; a failed request never. Written to a temp file and renamed, so a
  killed run leaves the old entry or none. identify's search, assign's
  artist aliases and `tags` share it. `--refresh` skips the read;
  `--offline` reads only the cache (a miss: `discogs_offline_miss`).
- User-Agent `jl-intake/<CLI version>`: nothing that identifies the user.

### MusicBrainz release cache

- beets has no cache of its own and `--offline` must work, so release-mode
  results are cached in `<cache dir>/mb/release/<key>.json`. The key is a
  SHA1 of the release asked for (`search` or the lower-case MBID) and the
  release files' sorted audio_hash keys; 30 days (`MB_CACHE_TTL_MS`);
  written to a temp file and renamed.
- The entry keeps each file's path and key, so a hit for renamed files is
  mapped to their current paths by key.
- `--refresh` skips the read; `--offline` reads only the cache (a miss:
  `mb_offline_miss`). Errors are never cached. beets keeps MusicBrainz'
  1 request/s itself.

### Interpreter

The beets shim and the tag helper run under one Python (`src/python.ts`),
first match wins:

1. `INTAKE_PYTHON`;
2. `python = "..."` in config.toml (`INTAKE_CONFIG_FILE`, else
   `~/.config/intake/config.toml`; a leading `~/` is expanded);
3. the shebang interpreter of `beet`, looked up on PATH, then in
   `/opt/homebrew/bin` and `/usr/local/bin` (a foobar2000 started from the
   Finder has neither on its PATH); a bare name from an env shebang is
   looked up in the same dirs;
4. `python3`.

`intake doctor` (doc 03 "Setup commands") reports the interpreter this rule
picks, the versions it finds there, and which step named it.

`INTAKE_BEETS_SHIM` (a full command) still overrides the shim's command;
the tag helper never uses it. No `-I` is added. mutagen comes with beets.
In a compiled build both scripts come from `INTAKE_SHIM_DIR` when set, else
the bundle's `Resources/intake/shim`, else `shim/` beside the program
(`tools/intake/README.md`, "Compiled build").

### Artist spelling list

- `artist-spelling.yaml` in the rules dir: `canonical: ["<Name with exact
  spelling>", ...]`. A missing file or section is an empty list.
- Matched by fold key: "Apis" and "APIS" find "Åpìs". Checked on load
  (`E_BAD_RULES` naming the file and the entry): a mapping, `canonical` a
  list of non-empty strings, no two entries with one fold key.
- `tag-apply --remember-artist` (with `--choices` or `--all-better`)
  remembers each value entry of every stored or written ARTIST and
  ALBUMARTIST change: it replaces the entry with the same fold key, or
  adds one, and reports the spellings it replaced. The file is rewritten
  whole (unknown top-level keys kept, comments lost, its mode kept)
  through a temp file and a rename, after the sidecar or library write.
  Without a rules dir: `E_NO_RULES`.
- Kept separate from `genre-map.yaml aliases:`, which links different
  names of one artist for assignment. Nothing reads the spelling list for
  assignment.

### The per-album lock

- One lock file per album in `<cache dir>/locks/<name>.lock`, never in an
  income folder or a library dir. The name is the sidecar id, or
  `root_<SHA1 of the NFC real path>` for a root without a sidecar, or an
  internal name (`discogs-limiter`; `genre-map`, held for each reload,
  change and rename of genre-map.yaml by assign and execute).
- Taken by every command that writes a sidecar (scan, resolve, identify,
  assign, propose, approve, reject, execute including `--resume`, gc) and
  by every `tag-apply` form but `--dry-run`, held across a library write.
  Never taken by `tags`, `status`, `version`, `income`, `collections` or
  any `--dry-run`. `tag-apply --all-better` lets it go while it compares
  (the lookups can wait minutes on the Discogs rate limit) and takes it
  again before it checks and writes; a status that changed in between is
  `E_BAD_STATUS`.
- The file is one JSON line: host, the machine's hardware UUID
  (`IOPlatformUUID`), pid, the process start time, the command, a
  timestamp and a nonce. On this machine (same UUID, else same hostname) a
  lock whose pid is gone, or now has another start time, is stale and
  taken over. Another machine's lock never is.
- A second writer waits up to 5 s, then gets `E_LOCKED` for that album
  (the message names the holder's command, pid and host); a batch goes on
  with its other roots.
- The lock covers intake processes on one machine. If the CLI ever runs on
  the NAS too, the lock has to move next to the journal.

### Open vocabularies (amendment 004)

Doc 03 v1.3 closes only `hint` (`better`, `worse`, `neutral`,
`different`). These lists are open: a consumer shows an unknown value as
given.

- `tags` candidate `reasons`: `REASONS` (`src/hints.ts`; "Hint rules").
- `not_writable[].reason`: `fsha1_key`, `id3_unsupported`,
  `unsupported_format`, `unreadable`.
- `tag-apply` `skipped[].reason`: `conflict`, `changed_since`,
  `not_writable`, `bad_path`, `bad_expect`, `unknown_field`, `ambiguous`,
  `weak_match`.
- `tags` entry `issues`: `beets_unavailable`, `mb_release_not_found`,
  `shim_timeout`, `mb_offline_miss`, `mb_weak_match`,
  `discogs_token_missing`, `discogs_token_file_mode`, `discogs_unreachable`,
  `discogs_offline_miss`, `discogs_release_not_found`, `discogs_weak_match`,
  `recovery_pending`, `write_in_progress`; any other shim error as named
  (e.g. `shim_unavailable`, `shim_bad_output`, `shim_exit_<n>`,
  `beets_error: <text>`).
- `tag-apply` `issues`: `recovery_pending`, `write_in_progress` (dry runs
  only).
- `execute` row `issues` from stored choices: `tag_conflict:<path>:<field>`;
  from the placement count: `genre_map_not_updated: <reason>` (placed and
  journaled, only the count is missing).
- `gc` row `issues`: `cleared_readonly_flag: <n> file(s)`,
  `kept_local: <path> (...)` (an artifact the library has no identical copy
  of; it stays in the income folder).
- Status summary `placement_blocker` (doc 03 v1.3, amendment 004 item 20),
  given only for a root in `new`, `resolved`, `proposed` or `approved`
  (`src/summary.ts`, `placementBlocker`):
  - `singles_slot`: a singles root (the slot is still pending);
  - `tier_reject`: the quality tier is `reject`;
  - `tier_unconfigured`: `music.<tier>` is not in structure.yaml's `tiers:`
    (not given when status cannot use structure.yaml);
  - `no_collection`: no proposal, and the last engine assignment found no
    evidence (the sidecar's `no_evidence`, doc 01);
  - `naming_failed`: a proposal without a target whose folder name has no
    artist or album, after the album tag choices.

  The first three hold with or without a proposal, in that order. Without
  a proposal and without `no_evidence` nothing is known yet; a proposal
  without a target that could be built now (a tier added since) gives none,
  as `propose` rebuilds the target.
- Status summary `review_signals` (doc 03 v1.3, amendment 004 item 20):
  why `needs_review` is set now, derived from the sidecar at `status` time
  (`src/summary.ts`, `reviewSignals`). `[]` when `needs_review` is false,
  and when none of these holds any more (the flag is sticky). In this
  order:
  - `files_changed`: scan recorded that a `new` root's audio files changed
    (doc 01, "A `new` root that grew");
  - `low_confidence`: the cluster confidence is below the resolver's
    `thresholds.resolved` (not for singles or a disc image);
  - `tier_reject`: the quality tier is `reject` (not for a disc image);
  - `singles`: a singles root that has no identification;
  - `iso_needs_manual_unpack`: a disc image intake does not unpack;
  - `flac_decoder_missing`, `flac_decode_failed`: an unset-MD5 FLAC keyed
    by whole-file SHA1 (doc 01);
  - `archive_name_code_page_guessed`: the archive's entry names were
    decoded with a code page picked by the tie order (the page itself is
    in `quality.issues`);
  - `identification_unconfirmed`, `unidentified`: the identification's
    status;
  - `assign_low_confidence`, `assign_low_margin`: an engine proposal whose
    confidence or margin is below `assign.needs_review` (defaults 0.6 and
    0.2). A user's proposal raises neither.

### Timeout classes (amendment 004, Q3)

The report budgets are the consumer's (doc 03 v1.3 "Timeouts"); the CLI
sets none. How the tag commands are classified, and why:

- **`tags` and `tag-apply --dry-run`: read-only, killable.** No lock, no
  sidecar, journal or tag write; only cache files, each written to a temp
  file and renamed. A consumer may kill them at its report budget: 60 s
  with `--offline` when the release is addressed by its sidecar, 5 minutes
  otherwise. They can be slow: one beets shim run
  (`assign.shim_timeout_s`, default 180 s), Discogs requests at 1/s with up
  to 2 minutes of 429 waits per call, the tag helper (5 minutes per run,
  `TAG_IO_TIMEOUT_MS`), and a release found through the journal or by
  `--release-dir` has every audio file hashed, also with `--offline`.
- **`tag-apply` without `--dry-run`: mutating, never killed** by a consumer,
  like `execute`, whatever its form. An interrupted library write is
  recovered by the next non-dry `tag-apply` on that release; until then
  `tags` reports `recovery_pending`.
- **A kill** signals the command's process group. On SIGTERM, SIGINT or
  SIGHUP during a helper run (unpack tool, beets shim, tag helper) the CLI
  kills that helper's process group and waits up to 5 s for it
  (`STOP_GRACE_MS`, `src/proc.ts`); doc 03 v1.3 has the consumer wait at
  least 10 s before SIGKILL.

### Library writes

`tag-apply` on a release in the library (`src/libwrite.ts`), under the
album lock:

1. **Prepare:** only the files that get a change are copied, to
   `<release dir>/.intake-tmp-<undo_id>/new/`; uchg is cleared and u+w
   added on the copies; the helper writes them (compare-and-set); each
   copy's audio_hash is checked against the file's key. Any failure: the
   temp dir is deleted and nothing changed (`E_TAG_WRITER`, or `E_VERIFY`
   for a hash mismatch).
2. **Write-ahead:** the undo record, `state: "pending"`.
3. **Swap,** per file: size and mtime are re-checked against prepare (an
   edit in between, e.g. by foobar2000, aborts every file:
   `E_TAG_CONFLICT`, `E_UNDO_CONFLICT` for an undo); the original is
   renamed into `orig/` and the copy into place, then given the original's
   mode, atime, mtime and uchg.
4. **Commit:** the journal line `retagged` (`retag_undone` for an undo) is
   the commit point; then the record is set `done` and the temp dir
   deleted.

- A failure before the journal line renames everything back and sets the
  record `rolled_back`: nothing changed. A failure after it leaves the
  write in place, and `tag-apply --recover` finishes it. There is no
  in-place fallback: a rename the share refuses fails the write.
- uchg (an SMB share's DOS read-only attribute) is cleared on the release
  dir, the files' dirs and the files written, and set back afterwards.
  `readonly.json` in the temp dir lists them, with the album's sidecar id,
  for a recovery.
- **mtime is kept** to the nanosecond (`touch -r` from the original), so
  neither foobar2000's file monitor nor its media library notices the
  change: foobar2000 must be told to re-read the files' info (component
  item 13; doc 04). The btime changes.
- **Duration:** every changed file is copied, written, verified and
  swapped over SMB, so a library write takes minutes per album (the first
  test-share round: about 3 minutes for 5 FLAC tracks). Read-only calls on
  the same share slow down meanwhile (`tags` took 54 s during that write).
- **Recovery** runs only inside `tag-apply`, under the lock: first in
  every form but `--dry-run`, or alone with `--recover`. Per interrupted
  write (a temp dir, or a `pending` record of the album):
  - record `done`: the temp dir is deleted (`finished`);
  - record `pending` and every new file in place (decided by names only:
    `orig/<path>` there, `new/<path>` gone, `<path>` there), or its
    journal line written and the temp dir gone: the new files get their
    originals' mode, times and uchg, the journal line is appended unless
    there, the record is set `done` (`finished`);
  - anything else: every file in `orig/` is renamed back, uchg restored, a
    pending record set `rolled_back` (`rolled_back`).
  - `tags` and dry runs never recover; they report the issue
    `recovery_pending`. They take no lock either, so a temp dir alone
    cannot tell them a running write from an interrupted one: they read
    the album lock without taking it, and when its holder is live (not
    stale by the lock rules; another machine's lock counts as live) and
    its command is `tag-apply`, they report `write_in_progress` instead
    (the write is running; nothing to recover). A lock held by another
    command, a stale lock or none: `recovery_pending`. gc never touches
    library dirs.
- **Undo:** `tag-apply --undo <undo_id>` writes each field still equal to
  the record's `after` back to `before`, through the same two-phase
  write. The other fields are skipped `changed_since` (every field of a
  file whose audio_hash key changed); a file no longer in the release is
  `bad_path`. Only a `done` record can be undone. The undo's own write
  gets a record of its own (`undoes`), so an undo can be undone; the
  undone record gains `undone_at` and is kept.
- **Undo store:** `<journal dir>/intake-undo/<sidecar_id>/<undo_id>.json`,
  one dir per album, written through a fsynced temp file and a rename:

  ```
  {undo_id, sidecar_id, release_dir, state, ts, cli_version, undoes?,
   undone_at?, files: [{path, audio_hash, before: {FIELD: [values]},
   after: {FIELD: [values]}}]}
  ```

  `undo_id` matches `^u_[0-9a-f]{12}$`; `path` is relative to
  `release_dir`; `before`/`after` hold only the fields that changed;
  `state` is `pending`, `done` or `rolled_back`. Execute writes a `done`
  record for the choices it wrote. A release without a sidecar id (a
  journal record naming none) cannot be written: `E_NOT_FOUND`.
- **Journal:** `retagged` and `retag_undone` have the existing record
  shape (`audio_hashes` unchanged, `target_path` the dir's current path,
  so a dir found by its hashes is found by path next time), plus additive
  `undo_id`, `tag_changes` and, on `retag_undone`, `redo_id` (the undo's
  own record). An execute that wrote choices adds `undo_id` to its
  `placed` record.

## Testing

- Priors unit-tested on a frozen genre-map fixture; collab/alias matrix.
- Accuracy harness: replay N already-placed releases (strip location, run
  assign, compare) → report top-1/top-3 accuracy; gate: top-1 ≥0.90.
- Network tiers mocked; caches deterministic in tests.

## Implementation notes (v1, tools/intake)

Decisions made during implementation; normative for schema v1 consumers.

- **`identification` object** (sidecar): `{ status, source, release_id,
  artist, album, year, label, catno, styles[], genres[], distance, grammar,
  candidates, identified_at, issues? }`. `issues` (optional, present only
  when non-empty) names each evidence source that failed, e.g.
  `shim_unavailable`, `beets_unavailable` (the beets shim's error text),
  `shim_timeout` (the shim ran past `assign.shim_timeout_s`) or
  `discogs_unreachable`, so `unconfirmed` is not read as checked and not
  found. `status` ∈ `fast_path` (Discogs-confirmed) |
  `shim` (beets candidate accepted, distance ≤ threshold) | `unconfirmed`
  (parse+tags merged, no external confirmation — offline or ambiguous;
  ambiguous Discogs hits and rejected shim candidates land in `candidates`,
  max 3) | `unidentified` (no usable artist/album). Anything except
  `fast_path`/`shim` sets `needs_review`. `needs_review` is sticky: identify/
  assign can raise it, never clear it; only `approve` clears it (doc 03
  v1.2), and `assign --by user` does not.
- **Score normalization**: `score = Σ wᵢ·eᵢ / Σ wᵢ over available tiers`, so
  absent network tiers don't deflate confidence. Artist/label tiers count as
  available whenever the input carries a value (an unknown artist is evidence
  of absence), except a Various Artists credit (artist and similar tiers
  unavailable) and a no-label credit (label tier unavailable), see "Library
  layout and credit rules (amendment 003)"; similar/style tiers only when
  they produced votes.
- **Ties** break deterministically by collection name (ascending) after score.
- **Feedback** lives in a separate `feedback:` section of `genre-map.yaml`
  (same artist→{collection: count} shape, merged with `artists:` at prior
  computation). Programmatic writes (feedback, learned `aliases:`, execute's
  placement counts) rewrite the file via YAML serializer — hand comments are
  not preserved; keep curated notes in the rules repo's git history instead.
  Because of that rewrite, `genre-map.yaml` and `label-map.yaml` are checked
  on load and a malformed entry is refused, never dropped: `E_BAD_RULES`
  naming the file and the key, and the command changes nothing. Malformed is
  a section or entry of the wrong type (`null` included), a count that is not
  a finite number of 0 or more, and an alias value or `exceptions:` item that
  is not a string. A count of 0 and an empty distribution are accepted, carry
  no evidence, and a rewrite keeps them; top-level keys the CLI does not know
  survive a rewrite unchanged, in place.
- **Singles**: `target_path: null` — the singles slot is still pending
  ("Library layout and credit rules (amendment 003)", Still pending);
  propose reports it as pending. Tier `reject`, a tier missing from
  `structure.yaml`, and a release with no artist or album name likewise get
  `target_path: null`. Without a target there is no slot: `structure_slot`
  is `null` in the proposal and the assign row, except that a singles root
  keeps `structure_slot: "singles"` as "Still pending" specifies; `assign`
  says why there is no target on stderr in human mode. `propose` refuses a
  tier `reject` root before any online lookup; `identify` still looks it up.
- **No evidence**: when no tier gives any collection a score (the ranked
  list is empty), `assign` reports `E_NO_EVIDENCE`
  for the root and writes no proposal. If the root has no proposal either,
  `assign` (or `propose`, which runs it) records `no_evidence: {at, by}` in
  the sidecar (doc 01), behind the status summary's `placement_blocker:
  "no_collection"`; the next proposal written removes it.
- **Library layout** (implements "Library layout for new placements"): the
  target collection dir in the target tier is listed once per command run
  (symlinks not followed; a missing dir reads as empty, any other read error
  stops the command). An artist dir is a non-bracketed subdir whose
  normalized name equals the artist's; it is reused with its on-disk
  spelling. Otherwise releases parsed from folder names in `[Releases]` (any
  case) or loose in the collection dir count, and the new release opens an
  artist folder spelled as the input artist. Those earlier releases are
  listed, relative to the tier root, in the optional proposal field
  `restructure_candidates` and in the propose row; nothing is moved. Names
  are compared as the map-key normalization of the name after path
  sanitizing (so "AC/DC" matches the "AC-DC" dir intake creates). A Various
  Artists release goes to `[Compilations]` (an existing dir reused whatever
  its case) with the usual release-folder template. `assign` builds the
  target, and `propose` rebuilds it from the library at propose time for the
  proposal's collection.
- **Config** (`structure.yaml`): `assign.weights{artist,label,similar,style}`,
  `assign.short_circuit{min_releases,confidence}`,
  `assign.needs_review{confidence,margin}`, `assign.shim_accept_distance`,
  `assign.shim_timeout_s` (time limit on one beets shim run, in seconds,
  default 180; anything but a number above 0 is `E_BAD_RULES`; a root whose
  run passes it is identified without the shim, `needs_review` and issue
  `shim_timeout`), `naming.release`/`naming.release_no_label` templates,
  `tiers.*` as specced. `structure.yaml` and `income.yaml` are checked on
  load, and what cannot be used is `E_BAD_RULES` naming the key: a value of
  the wrong type (a decimal comma: `0,6`), a confidence, weight or distance
  outside 0 to 1, an unknown key in `weights`, `thresholds`, `hires`,
  `short_circuit` or `needs_review`, an unknown `{placeholder}` in a naming
  template, a tier without a `root`, an income entry without a `name` or
  `path` or with a name used twice (no usable entry at all stays
  `E_NO_RULES`), and a `gc.dj_collections` item that is not a string. An
  unknown key elsewhere in these files is ignored with a human-mode notice;
  extra keys of a tier or of an income entry (doc 05) give none. The shim's
  command, time limit and process handling
  are documented in `tools/intake/README.md`, "beets hard path".
- **Providers**: Discogs via `DISCOGS_TOKEN` or the token file, through
  the shared rate limiter and cache ("Tag comparison and merge", Discogs
  client), Last.fm via `LASTFM_API_KEY`
  (similar-artist cache in `INTAKE_CACHE_DIR`, default `~/.cache/intake`,
  TTL 90 d), shim command override via `INTAKE_BEETS_SHIM`. Without
  credentials the engine runs fully offline on priors alone.
- **Bootstrap** (options and refusals: doc 03 "Setup commands"). Collection
  dirs are the tree root's children; hidden dirs, `@eaDir` and the other
  junk dirs, `#recycle` and `#snapshot` are skipped at any level. Inside
  a collection, release-grammar dirs are flat releases,
  `[Slot]`-style dirs hold flat releases, a dir whose subdirs are mostly disc
  dirs (doc 1 pass 2 pattern, e.g. `Title/CD1`…`CD8`, extras such as `Scans`
  tolerated) is one release with no artist level, and anything else is an
  artist dir (its subdirs are releases; disc dirs inside those are not
  looked at). A release with no artist level gets its artist only from a name
  parse, never from its dir name; unparsed, it counts as a release with no
  artist and is listed in the report (the first 30). `releases` in the data counts
  every release dir, with or without an artist. VA-like names are never recorded as
  artists and no-label credits never as labels (amendment 003 section). The
  maps go to `--out`, the naming report to `<out>/docs/`. The walk lists
  every tree root and collection dir before it reads further, so one that
  cannot be listed ends the run within seconds.
- **Folder-name grammars**, tried in order, first match wins (score = the
  resolver's `name_parse` signal):
  `bracket_year_paren_label` `Artist [YYYY] Title (Label; Cat#)` 1.0;
  `bracket_year_bracket_label` `Artist [YYYY] Title [Label, Cat#]` 1.0;
  `bracket_year` `Artist [YYYY] Title` 0.75;
  `scene` `Artist_Name-Album_Title[-(CAT)]-WEB-YYYY-GRP` 1.0 ("-" separates
  fields, "_" separates words inside a field, the catno field is optional,
  source token WEB/CD/VINYL/TAPE/FLAC/MP3, extra fields may follow it, the
  group may be mixed case);
  `paren_year_dash` `(YYYY) Artist - Title`, `[YYYY] …` or `YYYY - …` 0.75;
  `dash_year` `Artist - YYYY - Title`, `Artist - Title (YYYY)` / `[YYYY]` 0.75;
  `dash` `Artist - Title` 0.5;
  `paren_year` `(YYYY) Title` 0.5 (no artist; the artist sits in a parent
  dir, as in discography dumps).
  The dash grammars accept a spaced hyphen, en dash (U+2013) or em dash
  (U+2014) between artist and title. A name with no spaces that contains
  `_-_` is read with underscores as spaces by the dash grammars (after the
  scene grammar was tried on the original), so `VA_-_Compilation_Title` gives
  artist "VA". They read a name without a leading `[CAT001]` or `(CAT 001)`,
  which is the catno, and without trailing blocks of format words only
  (`[WEB-FLAC]`, `(24bit FLAC)`). A full date as the artist (`31.01.2020 - …`)
  is no parse; a plain number is a name (`1984`). Whitespace runs inside every parsed field collapse to one
  space.
- **Label blocks** (`(…; …)` after `[YYYY] Title`, `[…, …]` likewise): the
  block is split into fields; fields that are a 4-digit year, a format token
  (WEB, CD, 2CD, 2xLP, Vinyl, Cass, Cassette, DVD, SACD, File, FLAC, MP3, 12"
  …), a release descriptor (Comp, RM, RE, Ltd, Promo, EP, Single, Album, Mixed
  …) or a country (US, UK, Europe, Germany, Japan …) are skipped. The first
  remaining field is the label; a `#CAT` suffix on it is the catno, otherwise
  the fields after it are. So `(1984; Label; CAT01)` and `[1984, Label]` give label
  "Label", and Discogs-style `[2CD, Comp, RM, US, Label #CAT290]` gives label
  "Label", catno "CAT290". Nothing left: label and catno are null. A
  single-field block (`[LABEL CD 97]`) is not split (label and catno cannot be
  told apart safely); the name parses as `bracket_year` with the block kept
  in the title.
- `intake bootstrap` is component-facing since CLI 0.6.0 (amendment 005,
  which replaces amendment 002's "human-only"): a consumer runs it when
  `version` lists the feature `bootstrap-safe`.
