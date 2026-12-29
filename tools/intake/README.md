# intake CLI

Release-root resolver and sidecar tooling for the intake system. Specs:
`docs/intake/intake-01-resolver-spec.md` (resolver + sidecars) and
`docs/intake/intake-03-contract-spec.md` (CLI contract — command surface,
JSON envelope, exit codes, status lifecycle, audio_hash).

Self-contained Bun package; no fb2k SDK or Xcode dependency. External tools:
`flac` (resolve: decodes FLACs whose STREAMINFO MD5 is unset), `metaflac`
(execute: provenance tags), `unzip` and `bsdtar` (archives; both ship with
macOS), optionally `7zz` or `7z` (7z, non-ASCII zip names, rar without bsdtar)
and optionally `unar` (`brew install unar`; used only for solid RAR4 archives,
which bsdtar cannot extract and which are refused without it).

## Usage

```bash
bun install

# Rules dir (income.yaml, structure.yaml, genre-map.yaml, label-map.yaml,
# styles.yaml) — real maps live in the private music-rules repo; this repo
# ships only schema docs, fixtures and the templates `init` fills ("Setup
# commands" below). A rules file with a YAML syntax error
# fails the command that loads it with E_BAD_RULES:
export INTAKE_RULES_DIR=/path/to/music-rules   # or ~/.config/intake/config.toml

bun run src/cli.ts scan --all          # discover, unpack archives (10 min budget), resolve
bun run src/cli.ts resolve <dir>       # (re)detect roots, write sidecars
bun run src/cli.ts identify <root>     # establish what a release is
bun run src/cli.ts assign <root>       # rank genre-collection folders
bun run src/cli.ts assign <root> --collection "[X]" --by user   # override + feedback
bun run src/cli.ts propose <root>      # identify+assign+naming -> proposed
bun run src/cli.ts approve <root>      # or --batch <file> of ids/paths
bun run src/cli.ts reject <root> --reason "<text>"   # or --batch <file>; -> rejected
bun run src/cli.ts execute --approved  # copy, tag, verify, journal, place
bun run src/cli.ts execute --resume    # crash recovery for `placing` roots
bun run src/cli.ts gc --all [--age 30] [--relocate-dj]   # or gc <root...>; verified local cleanup
bun run src/cli.ts collections         # genre map folder list (picker)
bun run src/cli.ts income              # income folders from income.yaml
bun run src/cli.ts doctor              # what the CLI needs from the system
bun run src/cli.ts init --rules-dir <abs> --spec <file>         # new rules folder
bun run src/cli.ts bootstrap --tree <path> --out <dir>          # build maps
bun run src/cli.ts status --json       # sidecar inventory
bun run src/cli.ts status --filter status=placed --filter id=itk_0a1b2c3d
bun run src/cli.ts version --json      # {cli, schema, engine, commands, features}
bun run src/cli.ts tags <root> --json  # compare tags with MusicBrainz, Discogs, spelling list
bun run src/cli.ts tag-apply <root> --choices <file> --json   # store or write tag choices
```

All commands accept `--json` (single envelope on stdout) and `--dry-run`.
Without `--json`, identify, assign, propose, approve, reject, execute and gc
print one line per album (id, what was done, folder, `->` target folder) and a
count; `status` shows the target too. Parse the `--json` output only.
Exit codes: 0 ok, 1 partial, 2 error. `--help` (or `help <command>`) prints
the usage and runs nothing. Each command accepts only the options its usage
lists: an unknown option, another command's option, a value option without a
value or given twice, a bad `--age` and a surplus argument are `E_BAD_ARGS`
before anything runs. Write a path that starts with `-` as `./-name`; a
`--reason` may start with `--`, unless it is exactly an option of `reject`.
`propose` keeps an identification or a proposal that exists; to look an album
up again, run `identify --force`, then `assign --force`. Roots are addressed by path or
sidecar id. A command on a root in a status it does not accept reports
`E_BAD_STATUS` for that root (doc 03 "Legal source statuses"); the
all-roots forms (`propose --all-resolved`, `execute --approved`,
`execute --resume`, `gc --all`) skip such roots silently. An income
folder that is not there (a share that is not mounted) is skipped by `status`
and the all-roots forms with a human-mode notice, and named in the error for
an unknown id. `status --filter`
keys: `id`, `status`, `needs_review`, `income_folder`, `source_type`, `tier`
(alias `tier_eligible`), `virtual`, `singles`, `albumartist`, `album`,
`root_path`; an unknown, malformed or repeated key is `E_BAD_ARGS`. A rules
file the command loads that it cannot use (a YAML syntax error in
income.yaml, structure.yaml, genre-map.yaml, label-map.yaml or styles.yaml,
a malformed genre-map.yaml or label-map.yaml entry, or a wrong value in
income.yaml or structure.yaml, such as a decimal comma, a mistyped threshold
or `{placeholder}`, or a tier without a root; the full list is under "Config"
in doc 02) fails that command with `E_BAD_RULES`, exit 2, `path`
the file, the message naming the file and, where known, the key. A key the CLI
does not know is ignored; human mode says so. A `config.toml` that does not
parse, or whose `rules_dir` or `python` is not a string, is `E_BAD_RULES` too,
for a command that needs a value from it (`doctor` prints a notice instead).

Concurrent runs (the per-album lock, `src/lock.ts`): every command that
writes a sidecar (scan, resolve, identify, assign, propose, approve, reject,
execute including `--resume`, gc), and `tag-apply` (below, also for a
library write), first takes that root's lock, one file per
album in `<cache dir>/locks/` (`INTAKE_CACHE_DIR`, default `~/.cache/intake`;
never in an income folder or a library dir). It is named by the sidecar id,
or, for a root that has no sidecar yet, by a hash of its real path, so two
scans cannot both create one. Under the lock the command re-reads the
sidecar, so another intake process's write in between is kept, and it
releases the lock after that root's last write; a batch holds one root's
lock at a time. A second writer waits up to 5 s, then that root gets
`E_LOCKED` (`path` the root dir, the message naming the holder's command, pid
and host) and the batch goes on with the other roots, as with
`E_BAD_STATUS`. `status`, `version`, `income`, `collections`, `tags`,
`doctor`, `init`, `bootstrap` and every `--dry-run` take no lock. A lock whose process is gone (killed or crashed)
is taken over by the next writer; so is one whose pid now belongs to a
process with another start time. A lock written on another machine is never
taken over: remove its file by hand if that machine's run is gone. The
machine is judged by its hardware UUID (`IOPlatformUUID`, from `ioreg`),
which the lock records next to the hostname, so a hostname change (DHCP, a
Bonjour rename to `-2`) does not strand a lock; when either side has no
UUID (ioreg missing or failed), the hostname decides. The lock covers
intake processes on one machine.

A sidecar is replaced through a temp file beside it
(`.intake-tmp-<pid>-<hex>.json`, ignored everywhere if a killed run leaves
one) and a rename, so a crash or a full disk leaves the old sidecar or the
new one. Only in a folder that takes no new file is it rewritten in place.

genre-map.yaml and label-map.yaml are rewritten whole by assign (user
feedback, learned aliases), execute (placement counts) and bootstrap; hand
comments do not survive. So their entries are checked on load, and anything
the CLI cannot represent is refused rather than dropped: an artist or label
must map to `{collection: count}` with counts that are finite numbers of 0
or more, `aliases:` values and `exceptions:` items must be strings, and each
section must have its type (`null` is refused). Such a command changes
nothing. A rewrite keeps top-level keys the CLI does not know, in place, and
keeps zero counts and empty distributions, which carry no evidence. assign
and execute reload genre-map.yaml under a short lock (`genre-map` in the same
locks dir) right before each write, change only their own entry, and replace
the file by a rename, so parallel runs keep each other's counts. A write that
fails costs only that count: assign reports `E_INTERNAL` beside the stored
proposal, execute the row issue `genre_map_not_updated: <reason>` on the
placed root. `bootstrap --force` takes no lock.

Identify/assign run fully offline by default; network evidence is opt-in via
a Discogs token (below) and `LASTFM_API_KEY` (similar-artist cache under
`INTAKE_CACHE_DIR`, default `~/.cache/intake`). The exception is the beets
hard path below: once the shim finds beets, it queries MusicBrainz. Without
beets, identification degrades to `unconfirmed` and flags review.

### Setup commands

`doctor`, `init` and `bootstrap` make a first setup possible without editing
a file by hand. Doc 03 "Setup commands" and "Setup command data" are
normative. The three accept only their own options and `--json`; anything
else (a positional argument, an unknown option, another command's option, a
value missing or given twice) is `E_BAD_ARGS`.

`doctor` reports the Python interpreter (path, what named it, version, or
why it could not be read), its beets and mutagen versions, the two helper
scripts, the external tools on `PATH`, and whether a usable Discogs token
exists. It exits 0 whatever it finds, starts the interpreter once (5 s at
most) and never prints the token.

`init` writes `structure.yaml`, `styles.yaml` and `income.yaml` into
`--rules-dir`, which it creates. It never overwrites: a file that exists is
`E_EXISTS` and nothing is written. It does not write `config.toml`; point
`INTAKE_RULES_DIR` or `rules_dir` at the folder yourself. The spec file:

```json
{ "income": [{ "name": "downloads", "path": "/Users/x/Music/fixture-income", "source_type": "web" }],
  "library": "/Volumes/music/fixture-library/music.hq",
  "hires_library": null,
  "journal_path": "/Volumes/music/fixture-library/music.meta/intake-journal.ndjson" }
```

The income folders and library roots must exist and must not overlap;
`hires_library` may be left out, and hi-res releases then go to `library`.
Every broken rule is reported, one `E_BAD_ARGS` each.

`bootstrap` walks library trees laid out as
`<tree>/<Collection>/<Artist>/<release>` and writes `genre-map.yaml`,
`label-map.yaml` and `docs/naming-variants-report.md` to `--out` (default:
the rules dir). It refuses existing maps before the walk (`E_EXISTS`), and
publishes both maps or neither, so a stopped run leaves nothing. A library
folder it cannot list, or a share that goes away, is `E_IO`; other unreadable
entries are skipped and counted (`read_errors`). `--force` replaces existing
maps, `--dry-run` only counts.

`init` and `bootstrap` use nothing under a `/Volumes/<name>` that is not
mounted (`E_NOT_FOUND`), so a leftover local folder is never mistaken for the
share.

A command that finds no usable rules answers `E_NO_RULES`; its error entry
adds `path` (the rules folder in use, or null), `path_exists`, and `found`
(which rules files are in it).

### Scan

`scan` unpacks each archive into `<name>.unpacked.partial/` beside it and
renames that to `<name>.unpacked/` only after a clean extraction. A partial
dir is never resolved; the next scan removes it before retrying. A scan
starts no new unpack once it has run for 10 minutes (`SCAN_UNPACK_BUDGET_MS`
in `src/commands.ts`), counted from the start of the run and across every
income folder of `--all`, `--dry-run` included. The archives it did not
start are listed in the block's `deferred` (`[]` when none; in human output
`deferred (not unpacked by this scan; the next one takes it up): <path>`), their
roots are not resolved in this run, and the next scan takes them up. An
archive already unpacked is never deferred. An archive that another scan is
unpacking right now (each unpack holds a lock, waited on for 5 s) is deferred
the same way.

A corrupt, password-protected or unsupported archive is extracted once. Its
error is remembered in `<cache dir>/unpack-failed/` and reported on every
scan without running the tool, until the archive (size, mtime, ctime), the
extraction tool or `archive_code_pages` changes; `touch` the archive, or
delete that dir, to force a retry. A timeout, a full disk and any error not
known to be the archive's own are not remembered.

An income folder is never a root: `scan` and `resolve` never write a
sidecar into an income folder itself, and loose audio files or a disc image
at its top level are not resolved. Give such a release a dir of its own.
The check compares real paths, so a symlinked income path is covered too.

Existing sidecars are kept, with one exception (doc 03, "A `new` root that
grew"): a whole-dir root in status `new` whose audio files, by path
relative to the root, no longer match its `files[]` (a file added, removed
or renamed). Plain `scan` handles it; `resolve` without `--force` does not.
- With no `identification` and no `proposal`, scan rebuilds it as `resolve
  --force` would, keeping its id and history (a `re-resolved` event), and
  lists it in `written`.
- Otherwise, and also when the dir would now split into virtual roots,
  scan keeps it, sets `needs_review` and records `files_changed: {at,
  added, removed}` with a `files_changed` history event (doc 01). `status`
  reports it as the review signal `files_changed`. A later scan updates the
  record, and removes it once the files match again; `needs_review` stays.
  A busy lock is `E_LOCKED` for that root, and the next scan records it.

### Status summary

`status --json` summaries also carry these fields (amendment 004 item 20,
all additive; doc 03):
- `cluster.confidence`, `proposal.margin` and `proposal.structure_slot`
  (null without a target, except `singles`), as in the sidecar.
- `quality: {tier_eligible, issues, summary}`. `summary` is one line over
  the primary files, for example `FLAC 16-bit/44.1 kHz`, `FLAC
  16–24-bit/44.1–96 kHz + MP3 320 kbps`, `MP3 128 kbps, below the lossy
  tolerance` or `FLAC 16-bit/44.1 kHz, 3 lower-quality copies`; `disc
  image, needs a manual unpack` or `no audio files` for a root without
  audio.
- `identification: {status, source, artist, album, year, label, distance,
  issues}`, or null.
- `placement_blocker`, only on a root in `new`, `resolved`, `proposed` or
  `approved` that cannot be placed: `singles_slot` (the singles slot is
  still pending), `tier_reject`, `tier_unconfigured` (no `music.<tier>` in
  structure.yaml), `no_collection` (no proposal, and the last `assign`, or
  `propose` running it, found no assignment evidence) or `naming_failed` (a
  proposal without a target because the folder name has no artist or
  album). For `no_collection`, an engine run that finds no evidence for a
  root without a proposal records `no_evidence: {at, by}` in the sidecar,
  once, with a `no_evidence` history event (doc 01); the next proposal
  written removes it. `E_NO_EVIDENCE` is reported as before, and
  `needs_review` is not changed.
- `review_signals`: why the root needs review now, derived at `status`
  time (the vocabulary is in doc 02). It is `[]` when `needs_review` is
  false, and also when it is set but none of its reasons holds any more.

status reads structure.yaml once per run for the resolver thresholds, the
assign review limits and the tiers. A structure.yaml it cannot use (it does
not parse, holds a refused value, or cannot be read) does not fail status:
the defaults apply and `tier_unconfigured` is not given. Human
output shows the signals as `[needs_review: <signals>]` and the blocker as
`[cannot be placed: <blocker>]`.

### Discogs

The token is `DISCOGS_TOKEN` if set, else the first line of
`~/.config/intake/discogs_token` (a personal access token from the Discogs
settings), so a foobar2000 started from the Finder needs no wrapper.
`INTAKE_DISCOGS_TOKEN_FILE` names another file. Create the file readable by
you only (`chmod 600 ~/.config/intake/discogs_token`): a token file group or
others can read is refused, Discogs is not used, and every root identify
works on gets the issue `discogs_token_file_mode` (reported where
`discogs_unreachable` is). No token, or an empty file, means no Discogs and
no issue. The token is sent in the Authorization header only; it never
reaches a URL, a cache file, a log or the JSON output.

Requests (`src/discogs.ts`) go through a rate limiter whose state,
`<cache dir>/discogs/limiter.json`, is shared by every intake process, since
Discogs counts per IP (60 requests a minute with a token, over a moving 60 s
window; these figures are from memory and unverified against Discogs' docs).
It starts at 1 request/s and slows down when Discogs'
`X-Discogs-Ratelimit-Remaining` drops below 5. After an HTTP 429 every intake
process waits out `Retry-After` (else 60 s); a lookup waits at most 2 minutes
in total, then counts as `discogs_unreachable`.

Responses are cached in `<cache dir>/discogs/{release,search,artist}/`: a
release for 30 days, an artist for 90, a search for 7, and a real empty
result (a search with no hits, a 404) for 1 day. A failed request is never
cached. Entries are written to a temp file and renamed, so a killed run
leaves the old entry or none. identify's search, assign's artist aliases and
`tags` go through the cache; delete the dir to start over.

### Archive entry names

`scan` unpacks zip, rar and 7z archives next to themselves. Zip entry names
that carry no UTF-8 flag and are not valid UTF-8, and plain (non-Unicode)
RAR4 names, are raw Windows code-page bytes, and neither format records the
code page. Intake decodes every such name with cp437 and cp852 (DOS/OEM),
cp1252 and cp1250 (Windows/ANSI), and scores each result
(`src/zipnames.ts`):

- A page that gives a control character or an undefined byte is out.
- Each non-ASCII char costs 1 unless it is a letter or punctuation; box
  drawing, symbols, superscripts, fractions and cp437's Greek letters cost 1.
- A letter or punctuation mark also costs 1 when it stands alone (no letter
  or digit beside it), and a letter when it breaks its word's case
  ("EspaĄa").
- The lowest total wins. Pages that decode every name the same count as one.

A tie between pages that give different names goes to the page whose
decoding of the top-level dir equals the archive's own file name, if exactly
one does, else to the first in the tie order: cp437, cp852, cp1252, cp1250.
A tie broken by that order is a guess, so every root resolved from the
archive gets `archive_name_code_page_guessed:<page>` in `quality.issues` and
`needs_review: true` (the resolver makes the choice again from the archive).
Names no page can decode fail the archive (`E_ARCHIVE`). Each archive row of
the scan output carries `code_page: {cp, by}`, `by` being `score`,
`name_match` or `order`; it is `null` when the names needed no code page.

One optional top-level key in income.yaml changes the tie order:

```yaml
archive_code_pages: [cp852, cp1250]   # these first, in this order, then the rest in the default order
income:
  - name: downloads
    path: /path/to/income/downloads
```

It only orders ties: all four pages are always scored. Allowed names are
`cp437`, `cp852`, `cp1252` and `cp1250`. An unknown name, a duplicate or a
value that is not a list fails every command that reads income.yaml, the way
a malformed income.yaml does (`E_BAD_RULES`, exit 2). There is no setting per
income folder.

### beets hard path

`identify` runs `shim/beets_identify.py` when the fast path has no single
Discogs confirmation, as `beets_identify.py <root_dir> <file>... --json`.
The files are the root's own audio, its sidecar `files[].path` without
quality shadows, so a multi-disc root's `cd1/`, `cd2/` tracks are included
and a virtual root's neighbours are not. The shim never lists the dir. It
refuses a file that is absolute, has a `..` component, resolves outside the
root dir or is not a regular file. Candidates' `track_mapping` is keyed by
that relative path. The shim must run on the Python interpreter beets is
installed in. The CLI picks it (as for `shim/tag_io.py`), first match wins:

1. `INTAKE_PYTHON`;
2. `python = "/path/to/python3.10"` in `~/.config/intake/config.toml`
   (`INTAKE_CONFIG_FILE` names another file);
3. `beet`'s interpreter: the CLI finds `beet` on PATH, then in
   `/opt/homebrew/bin` and `/usr/local/bin` (a foobar2000 started from the
   Finder has neither on its PATH), and reads its shebang
   (`head -1 "$(which beet)"`). An absolute `#!/path/to/python3.10` gives
   that path; `#!/usr/bin/env [-S] python3.10` gives that name, looked up in
   the same dirs. An unreadable or binary `beet`, or a non-Python shebang
   (such as a shell wrapper), gives nothing;
4. `python3`. If that `python3` has no beets the shim reports
   `beets_unavailable`.

`INTAKE_BEETS_SHIM` overrides the shim's default with the full command (the
tag helper `shim/tag_io.py` always uses the rule above):

```bash
# Homebrew python@3.10 with beets 1.6:
export INTAKE_BEETS_SHIM="/opt/homebrew/opt/python@3.10/bin/python3.10 /path/to/tools/intake/shim/beets_identify.py"
```

The value is split on spaces, so neither path may contain one.

Supported beets: 1.6 and 2.x. Checked against real 1.6.0, 2.13.1 and 2.14.1.
The shim detects the API shape itself:

- **beets 2.4+**: every metadata source, MusicBrainz included, is a plugin.
  The shim loads the plugins in the beets config's `plugins:` list before
  tagging. With no `plugins:` entry, beets' default (`[musicbrainz]`) applies.
  A list without `musicbrainz` gets no MusicBrainz candidates, as with
  `beet import`; the shim does not add it.
- **beets < 2.4**: MusicBrainz is built in. The shim loads no plugins and, as
  before, does not apply the config's `musicbrainz:` section (host,
  ratelimit).
- Only MusicBrainz (`mb`) and Discogs (`discogs`) candidates are reported;
  other metadata plugins' candidates are dropped. Discogs candidates via the
  beets `discogs` plugin need beets 2.4+ and a `user_token` (or saved token)
  in the beets config. The shim gives plugins no stdin, so the interactive
  Discogs login cannot run. chroma/AcoustID adds nothing: beets fingerprints
  during `beet import`, which the shim does not run.
- A MusicBrainz failure (beets < 2.4) that leaves no candidate is the shim
  error `beets_error: MusicBrainz not reachable`, stored in
  `identification.issues`; `propose` does not look such an album up again on
  its own, `identify --force` does. With beets 2.4+ a failure still reads as
  no candidates.
- MusicBrainz turns away a share of all requests at random (HTTP 503). The
  shim makes musicbrainzngs try such a request again every 1.2 s, up to 20
  times, instead of after 2, 4, 6 ... 14 s.

The shim reads the beets config from `$BEETSDIR` (default `~/.config/beets`),
never opens the library database and never writes to the release dir.

Each shim run has a time limit, set in structure.yaml:

```yaml
assign:
  shim_timeout_s: 180   # seconds per root (the default)
```

A value that is not a number above 0 fails every command that loads the
assign settings (identify, assign, propose, execute and gc, which read
`tiers:` with them) with `E_BAD_RULES`. The shim runs in its own process
group. Past the limit the CLI kills the whole group, and the root goes the
way of any shim error: `unconfirmed` (or `unidentified`), `needs_review`,
`shim_timeout` in `identification.issues`, and the human-mode notice "beets
shim failed for N root(s): shim_timeout". The next root then starts, so one
stalled lookup cannot hold up a `propose` batch. A SIGTERM, SIGINT or SIGHUP
to the CLI during a shim run kills the shim's group first, then the CLI ends
by that signal. Inside the shim every socket gets a 30 s default timeout,
because neither beets nor musicbrainzngs sets one: a stalled MusicBrainz read
then raises `socket.timeout`, which musicbrainzngs retries, instead of
blocking for good.

Execute/gc need `journal.path` in structure.yaml (the NAS location is
pending confirmation; nothing runs without it). Execute copies and verifies —
income originals are only ever removed by `gc`, which re-verifies both the
journal record and the placed files' audio hashes first. A subfolder that is
a root of its own (a sidecar in it, and none of this root's files) is left
alone by execute and gc: its files are neither copied nor deleted with the album around
it. A FLAC's hash is
read from its header, so execute, `--resume` and gc also compare the length
of its audio frames (file size minus tags and metadata) with the income
original: a truncated copy is refused (`truncated or damaged`), and so is a
library file that was re-encoded since (`re-encoded in the library`), both
as `E_VERIFY` with the originals kept. Bytes flipped inside the frames are
not found; `flac -t` finds those. gc then leaves the
sidecar behind as a `gc_done` tombstone. gc deletes a root's local files (or
with `--relocate-dj` moves its audio to the dj zone) all or none: it first
renames every file into `.intake-gc-<id>/` inside the root's dir (or to its
dj destination) and deletes the staged files only once every rename worked.
If one fails (an append-only flag, an existing dj file, ...) the renames are
reversed, the root stays `placed` with no journal line, and a per-root
`E_VERIFY` (`E_TARGET_EXISTS` for an existing dj file) names the file. A
read-only dir inside the root's dir gets u+w while gc works and its mode
back afterwards; nothing outside the root's dir is chmodded. The
user-immutable flag `uchg` (how macOS shows the DOS read-only attribute on
an SMB share, where chmod has no effect) is cleared first on the files gc
renames and on the dirs inside the root's dir it goes through (the root's
dir, the files' dirs, a whole-dir root's disc dirs), with
`/usr/bin/chflags` on those paths only: one `stat` spawn per root reads the
flags, one `chflags` spawn clears them. The row's `issues` reports the files
(`cleared_readonly_flag: <n> file(s)`). A whole-dir root's artifact (cover,
cue, booklet, ...) is disposed of only when the library holds an identical
file at the same path under the placed folder. Any other one, such as a file
that arrived after execute or whose library copy was changed, stays in the
income folder; the row's `issues` names it (`kept_local: <path> (...)`), as
gc does not visit a `gc_done` folder again, and `--dry-run` leaves it out of
`paths`. A failed gc sets uchg back on all of
them; a successful one on the dirs that remain. Other files in the root's
dir (a virtual root's neighbours), anything outside it, and the flags
`uappnd`, `schg` and `sappnd` are never touched; a relocated file arrives in
the dj zone without the flag. Before it disposes anything, gc makes sure it
can write the bookkeeping that follows: the sidecar (uchg cleared and u+w
added if needed, both put back after the tombstone write) must open
read-write and the journal must open for append (never chmodded or
unflagged). If either fails nothing is disposed, the root stays `placed`
with no journal line, and the root gets `E_VERIFY` (sidecar) or
`E_NO_JOURNAL` (journal). In a batch, a file error of one root (a read-only
folder, a file that cannot be read) is that root's `E_VERIFY`; execute and gc
go on with the others. A stage dir left by a gc that died is never
walked or resolved; a gc rerun deletes it. `gc --dry-run --json` rows
carry `paths: [{path, kind, to}]` (doc 03): every file gc would dispose of
now, in sidecar order, files already missing left out; `kind` is `audio`,
`shadow` or `artifact`, and `to` is the absolute dj destination with
`--relocate-dj`, else null. A `too_young` row has none. For an
archive-sourced root gc removes the root's files inside `<name>.unpacked/`;
the archive and the `.unpacked` dir stay. Each copy gets u+w (a 0444
original copies as 0444 and could not be tagged) and loses uchg
(`copyFileSync` clones a file over 128 KiB on APFS, flags included); the
original is never changed. Provenance tags are part of the placement: a failed tag write
(`metaflac_missing`, `metaflac_failed`, `provenance_write_failed`) fails the
root before the rename, so nothing is placed or journaled, the temp dir is
removed and the root goes back to `approved` with a per-root `E_VERIFY`. A
skipped write (`provenance_tags_skipped:*`: an `fsha1:`-keyed FLAC, a format
with no writer) stays an issue on the placed root. An MP3's TXXX provenance
frames are merged into its ID3v2.3 or ID3v2.4 tag (old `INTAKE_*` frames
replaced, every other frame and the audio bytes kept), or go into a new
ID3v2.3 tag when it has none. A tag that cannot be rebuilt safely is a
`provenance_write_failed`: ID3v2.2, unsynchronisation, an extended header,
two tags at the head, or frames that do not parse.

`propose --all-resolved` never picks up `needs_review` roots — offline (no
Discogs confirmation) that is every root, so unattended auto-proposing
effectively requires network identify. `needs_review` is sticky: only
`approve` clears it.

Targets follow the library layout (doc 02, amendment 003), read from the
target collection dir when proposing: `<Collection>/<Artist>/` when the
artist already has a release in that collection (an artist dir, or a
release in `[Releases]` or loose), else `<Collection>/[Releases]/`; Various
Artists releases go to `<Collection>/[Compilations]/`. Existing slot dirs
are reused whatever their case; other bracketed dirs are never targets.
Existing library folders are never moved: when a new release opens an
artist folder, the artist's earlier releases outside it are listed as
`restructure_candidates` on the proposal and the propose row.

`reject` is a state change only (legal from `new`, `resolved`, `proposed`,
`approved`; `E_BAD_STATUS` otherwise): it flips the sidecar to `rejected` and
appends a history entry carrying the optional `--reason`. No tags, audio,
journal or deletion; rejected roots stay in `status`, are never picked up by
propose/approve/execute/gc, and their local files are disposed of by hand.
`rejected` is terminal; `resolve --force` rebuilds the sidecar from scratch.

### Tag commands: `tags` and `tag-apply`

In the command surface since CLI 0.4.0 (amendment 004); `version --json`
lists both in `commands`. The developer switch `INTAKE_DEV_COMMANDS` that
gated them before is no longer read. The rules behind them (sources, fields
and aliases, hints, apply-all, working defaults, library writes) are in doc
02, "Tag comparison and merge".

```bash
bun run src/cli.ts tags <id|root>... --json         # income or placed releases, by sidecar ref
bun run src/cli.ts tags --release-dir <abs> --json  # a library folder intake placed
#   [--offline] [--refresh] [--mb <mbid>] [--discogs <release id>]
```

`tags` lists a release's current tags next to MusicBrainz (the beets shim's
release mode), Discogs (with a token) and `artist-spelling.yaml` (ARTIST and
ALBUMARTIST only), every v1 field for the album and each file, each
difference with a hint (`better`, `worse`, `neutral`, `different`). `data`
has one entry per release: `{id, root_path, release_dir, status,
files_from, sources, alignment, album, tracks, not_writable, choices, undo,
issues}`; `choices` is the sidecar's stored `tag_choices` (before
placement), `undo` a library release's undo records, newest first. It is
read-only: no lock, no sidecar or journal write, nothing written in the
release or root dir; only the caches are written. `--offline` uses the
caches only and skips the hash lookup below; `--refresh` skips reading them
(the two exclude each other); `--mb` and `--discogs` switch the release and
take exactly one release. MusicBrainz results are cached in
`<cache dir>/mb/release/` for 30 days. Positional refs are sidecar ids or
root dirs; an id whose sidecar is gone is looked up in the journal.
`--release-dir` never reads sidecars: it is refused at or under an income
folder, and looked up in the journal by path, else (not with `--offline`,
and only under a tier root) by its audio files' hashes, for a folder moved
by hand. With `--offline`, a dir under a tier root that the path lookup
does not find is `E_NOT_FOUND_OFFLINE`: only the hash lookup could still
find it, so run again without `--offline`. Outside every tier root it is
`E_NOT_FOUND` (no hash lookup there), and a tier root that cannot be used
is `E_NO_TARGET`. A release found through the journal (an id whose sidecar is gone,
every `--release-dir`) gets its files' keys by hashing them, also with
`--offline`: every audio file is read, which is slow over SMB. Only files
keyed `flacmd5:`, `mp3sha1:` or `pcmsha1:` are writable by `tag-apply`; the
others are listed in `not_writable`. A source that gives nothing leaves an
issue on the release: `beets_unavailable`, `mb_release_not_found` (not
found or unreachable: beets does not tell them apart), `shim_timeout`,
`mb_offline_miss`, `mb_weak_match` (the search's best candidate is above
distance 0.25: listed as an alternative, not used), any other shim error as
named (`shim_bad_output`, `shim_exit_<n>`, `beets_error: <text>`),
`discogs_token_missing`, `discogs_token_file_mode`, `discogs_unreachable`,
`discogs_offline_miss`, `discogs_release_not_found`, `discogs_weak_match`
(no search hit's artist and title match the album's: the hits are listed as
alternatives, not used). A library release with an interrupted tag write
gets `recovery_pending`; `tags` never repairs it. While a `tag-apply` is
still writing the release (the album lock, read without taking it, has a
live `tag-apply` holder) it gets `write_in_progress` instead: nothing to
recover, try again when the write ends. A tag I/O helper that
cannot run is `E_TAG_WRITER` for that release; the others are still listed
(exit 1). A MusicBrainz search hit between `assign.shim_accept_distance`
(0.15) and 0.25 is shown with its rows, but `tag-apply --all-better` takes
none of them: they are listed as skipped `weak_match`.

#### `tag-apply`

```bash
bun run src/cli.ts tag-apply <id|root> --choices <file> --json
bun run src/cli.ts tag-apply <id|root> --all-better [--fields TITLE,ALBUM] [--mb <mbid>] [--discogs <id>] [--files-from income|library] --json
bun run src/cli.ts tag-apply <id|root> --clear --json            # before placement only
bun run src/cli.ts tag-apply <id|root> --undo <undo_id> --json   # in the library only
bun run src/cli.ts tag-apply <id|root> --recover --json
#   --release-dir <abs> in place of <id|root>; [--remember-artist] with --choices
#   or --all-better; [--dry-run] and [--offline] with any form
```

`--offline` works as for `tags`: the `--all-better` comparison reads only
the MB and Discogs caches (no request; a cold cache gives the `*_offline_miss`
issues and takes nothing from that source), and `--release-dir` skips the
hash lookup. With it, `--all-better --dry-run` is a fast, offline preview.

One release per call (one sidecar ref, or `--release-dir`, addressed as
`tags` addresses it) and exactly one of the five forms. `E_BAD_ARGS`
otherwise, and for `--fields`, `--mb`, `--discogs` or `--files-from`
without `--all-better`, a `--files-from` other than `income` or `library`,
`--remember-artist` without `--choices` or `--all-better`, an unknown
`--fields` name, an undo id that is not `u_` and 12 hex digits.

The choices file (`--choices`) is JSON. A malformed one (not JSON, a
missing or mistyped key, an unknown `source`, an empty `changes`, one file
and field named twice) is `E_BAD_ARGS`; an unreadable one `E_NOT_FOUND`.

```
{ "files_from": "income" or "library",
  "releases": {"mb": "<mbid>" or null, "discogs": "<id>" or null},
  "changes": [
    {"path": "cd1/01 Example Track.flac", "field": "TITLE", "source": "discogs",
     "value": ["Don't Stop"], "expect": ["Dont Stop"]},
    {"path": null, "field": "ALBUMARTIST", "source": "user", "value": ["Example Artist"],
     "expect": [{"value": ["EXAMPLE ARTIST"], "paths": ["cd1/01 Example Track.flac"]},
                {"value": [], "paths": ["cd1/02 Other Track.flac"]}]} ] }
```

- `source`: `mb`, `discogs`, `canonical`, or `user` for a typed value.
  `value` and a track `expect` are lists of strings, `[]` an absent field.
- A track change names one of the release's non-shadow files and a track
  field (TITLE, ARTIST, TRACKNUMBER, DISCNUMBER, MUSICBRAINZ_TRACKID);
  `expect` is the value the dialog showed.
- An album change (`path: null`) names an album field (ALBUM, ALBUMARTIST,
  DATE, LABEL, CATALOGNUMBER, MUSICBRAINZ_ALBUMID, DISCOGS_RELEASE_ID);
  `expect` is the album's `current` list from `tags`, whose paths must
  cover every non-shadow file exactly once. Each file is checked against
  its own entry. An album ID (the last two fields) from `mb`, `discogs` or
  `canonical` fills only the files without one, and the others keep theirs
  with no row; `user` overwrites, `value: []` removes.
- `releases` (optional) are the releases the dialog showed; they are
  stored with the choices.
- `files_from` (optional): the `files_from` of the `tags` reply the dialog
  showed. See "Stale comparisons" below.

**Stale comparisons** (amendment 004, Q10): a caller that showed a
comparison states which files it showed, `files_from` in the choices file
or `--files-from` with `--all-better`, copied from the `tags` reply or the
dry-run preview. When that is not where the release's files are now (the
album was placed after the window compared its income copy), the call is
`E_BAD_STATUS` ("reopen the comparison") and nothing is stored or written;
a library form has run its recovery first. Without it, `tag-apply` acts on
the release's current state. A status change between addressing and the
album lock within one call (an execute that placed the root while
`--all-better` compared) is always `E_BAD_STATUS`: the library copy is
never written in its place.

**Before placement** (`resolved`, `proposed`, `approved`): `--choices` and
`--all-better` check the changes against the files' current tags and store
them in the sidecar as `tag_choices` (doc 01), under the album lock; execute
writes them to the library copies, never to the income files. A second
apply replaces them, `--clear` removes them (`mode` `stored`, `cleared`).
Status and `needs_review` are untouched. `tags` shows the stored choices in
`choices`, and `status --json` gets `tags: {chosen, stale, applied_at}` for
a root that has them. When album choices change the folder name of a root
with a proposal, the proposal's target is rebuilt and `target_path` is
`{before, after}`. `--recover` answers `mode: "recovered"`, `recovered:
null`; `--undo` is `E_BAD_STATUS`.

**After placement** (a `placed` or `gc_done` sidecar, an id found through
the journal, or `--release-dir`): `--choices` and `--all-better` write the
library files now, in two phases (`mode: "written"`, `undo_id` the new undo
record, null when no value changed); `--undo <undo_id>` writes back each
field still equal to what that write left (`mode: "undone"`, rows `source:
"undo"`, `undo_id` the undo's own record, so it can be undone too);
`--recover` only recovers (`mode: "recovered"`). Every form but `--dry-run`
first takes the album lock and recovers an interrupted write of the
release; `recovered` says what that did: `finished`, `rolled_back` or null.
Nothing is stored in the sidecar; `--clear` is `E_BAD_STATUS`.

`new`, `placing` and `rejected` are `E_BAD_STATUS` in every form.

`--all-better` takes the better rows of the comparison `tags` builds (doc
02, "Apply-all"); its lookups run with no album lock held, and the lock is
taken for the checks and the write. `--remember-artist` remembers every
applied ARTIST/ALBUMARTIST value in `artist-spelling.yaml` (`E_NO_RULES`
without a rules dir). `--dry-run` gives the same reply with `mode` set to
what would happen. It writes nothing (no sidecar, library file, undo record,
journal line or spelling file), takes no lock, never recovers, and adds
`recovery_pending` to `issues` for a library release owed recovery
(`write_in_progress` when that write is one a live `tag-apply` is still
running, as for `tags`); it still runs `--all-better`'s lookups.

Reply (`data`, one object):

```
{id, root_path, release_dir, mode, recovered,
 applied: [{path, field, scope: "album" | "track", before, after, source}],
 skipped: [{path, field, scope, reason}],
 target_path: {before, after} | null,
 replaced_spellings: [...], undo_id, issues: [...]}
```

Rows are per file; `scope: "album"` marks the rows of an album change, an
album change skipped as a whole (`unknown_field`, `bad_expect`) is one row
with `path: null`. `replaced_spellings` lists every spelling
`--remember-artist` replaced, in order (there is no singular
`replaced_spelling`). Skip reasons:

- `conflict`: the file's value is no longer `expect` (at store time, or
  found by the helper's compare-and-set at write time);
- `changed_since`: `--undo`, the field no longer has the value the undone
  write left, or the file's audio_hash key changed;
- `not_writable`: the file's key is not writable, or the helper refuses or
  cannot read it;
- `bad_path`: not one of the release's non-shadow files;
- `bad_expect`: an album change whose `expect` paths do not cover every
  non-shadow file exactly once;
- `unknown_field`: not a v1 field at that scope;
- `ambiguous`, `weak_match`: `--all-better` only (doc 02, "Apply-all").

Exit codes: 0, also with `skipped` rows (a partial apply). 2 when nothing
can be applied, nothing stored or written (only the recovery a library form
runs first may have changed files):

- `E_TAG_CONFLICT` (`E_UNDO_CONFLICT` for `--undo`): at least one skipped
  row is `conflict` or `changed_since` (also found by the helper at write
  time);
- `E_NO_CHANGES`: any other case: `--all-better` found no better row ("the
  comparison has no better rows"), or every change was skipped for another
  reason (`ambiguous`, `weak_match`, `not_writable`, `bad_path`,
  `unknown_field`, `bad_expect`).

Exit 2 carries `data: null` (doc 03), so the skipped rows are listed in the
error's message (`<path|album> <FIELD>: <reason>; ...`), for display only:
to show why, re-read `tags --offline`.

The other exit 2 errors: `E_LOCKED` (another intake process holds the
album, past 5 s), `E_TAG_WRITER` (the helper or mutagen missing, or the
write failed before anything changed), `E_TAG_CONFLICT` (`E_UNDO_CONFLICT`
for `--undo`) when a file's size or mtime changed between its copy and the
swap (nothing changed), `E_VERIFY` (a copy's
audio_hash, a failed swap or recovery; when the journal line was written,
run `--recover`), `E_NOT_FOUND` (an unknown undo id or another album's, a
dir not in the journal, a missing file, the choices file),
`E_NOT_FOUND_OFFLINE` (as for `tags`), `E_NO_TARGET`
(the tier root is missing or not mounted), `E_NO_JOURNAL`, `E_BAD_STATUS`,
`E_BAD_ARGS`, `E_NO_RULES`, `E_BAD_RULES` (a malformed
`artist-spelling.yaml`).

mtime kept on a library write: the files keep their modification time (to
the nanosecond), so foobar2000's file monitor and media library do not
notice the new tags. Tell foobar2000 to reload info for those files.

A library write copies each changed file over SMB, writes and verifies it,
then swaps it in: expect minutes per album (about 3 minutes for 5 FLAC
tracks in the first test-share round), and slower reads on that share
meanwhile.

Time limits (amendment 004; doc 02, "Timeout classes"): `tags` and
`tag-apply --dry-run` are read-only and may be killed at the caller's
budget (60 s with `--offline` for a release addressed by its sidecar, 5
minutes otherwise). `tag-apply` without `--dry-run` must not be killed: an
interrupted library write waits for the next non-dry `tag-apply` to
recover it.

## Compiled build

```bash
bun run scripts/compile.ts <outfile> [arm64|x64]        # default arm64
scripts/smoke_compiled.sh <exe> <shim dir>              # needs neither bun nor Python
INTAKE_COMPILE_TEST=1 bun test test/compiled.test.ts    # both, in a temp dir
```

`compile.ts` puts the CLI and bun's runtime into one program that needs no
bun and no checkout. With bun 1.4.2 for arm64 it is 63.0 MB, needs macOS 13
or later (`minos` in `otool -l <exe>`) and is signed ad hoc. It reads no
`.env` or `bunfig.toml` from the directory it runs in. bun must have
`Bun.isStandaloneExecutable` (1.4.2 does); x64 downloads that target's bun.
Write the outfile to a `build/` dir, which git ignores. While compiling, bun
keeps a 62 MB `.<hash>.bun-build` file in the working directory; a killed
compile leaves it behind (ignored by git too).

The Python helper scripts cannot be inside the program, because Python has
to open them. Ship `shim/beets_identify.py` and `shim/tag_io.py` of the same
checkout as files. A compiled CLI takes both from one folder, the first of
(`src/shimdir.ts`):

1. `INTAKE_SHIM_DIR`, when set (a run from source does not read it);
2. `<exe dir>/../Resources/intake/shim`: a component bundle, the program in
   `Contents/Helpers`;
3. `<exe dir>/shim`.

A script that is missing is not started: identify records `shim_unavailable`,
tag reads and writes fail with `E_TAG_WRITER` (`tag_io_unavailable`). In a
compiled build the messages point at the requirements, not at
`INTAKE_BEETS_SHIM`. Those are the same as from source: Python with beets
(`brew install beets`; interpreter rule above) and the external tools named
at the top.

`smoke_compiled.sh` runs `version`, `resolve` (tags of a FLAC and an MP3
fixture), `identify`, `tags --offline`, `init` (its templates are inside the
program) and `doctor` on copies in a temp dir, with a
fake Python that records the scripts it is given. It fails unless both came
from `<shim dir>`, which it does not pass to the program, and unless
`tag_io.py` speaks the program's protocol.

## Development

```bash
bun test                               # golden + property + unit suites
bun run scripts/gen-fixtures.ts        # regenerate fixture corpus (ffmpeg)
bun run scripts/gen-fixtures.ts --only=todo/Foo   # add/refresh one fixture in place
bun run scripts/bless-golden.ts        # re-bless golden expectations
```

`bun test` preloads `test/preload.ts` (`bunfig.toml`): `INTAKE_CACHE_DIR`,
`INTAKE_DISCOGS_TOKEN_FILE` and `INTAKE_CONFIG_FILE` point into a fresh temp
dir, removed after the run, so no test touches `~/.cache/intake` or reads a
real token or config.toml. A test
that builds a CLI child's environment by hand adds `isolatedEnv()` from
`test/helpers.ts`. Discogs tests use a stub fetch or a fake server on
127.0.0.1; nothing in the suite reaches the network.

`--only=<relpath prefix>` skips the wipe and generates just the matching
fixtures, so previously committed audio bytes — and the goldens keyed to their
hashes — stay byte-identical. A partial run does not advance the tone-frequency
counter, so fixtures added this way must pass an explicit `freq` (enforced) to
stay reproducible in a later full run.

The fixture corpus (`fixtures/income/`) is fully synthetic — sine-tone audio,
public artist/label names as test literals only, no personal data. Tests copy
it to a temp dir; the committed tree never receives sidecars. Junk files
(`.DS_Store`, `._*`, `Thumbs.db`) are injected by the test helper because the
repo `.gitignore` excludes those names. Archive fixtures cover zip only
(`unzip` ships with macOS); the tests build zips and RAR4/RAR5 archives at
test time (`test/zipbuild.ts`, `test/rarbuild.ts`). 7z, and zips with any
non-ASCII name (macOS's `unzip` mangles those from Windows tools), go through
`7zz`, else `7z`. A solid RAR4 (main header solid flag, or an entry that
continues a solid stream) goes to `unar` (The Unarchiver's CLI, `brew install
unar`) when it is on PATH: libarchive 3.7.4 writes its first member and then
fails. With no `unar` on PATH a solid RAR4 is refused before anything is
written ("solid RAR4 is not supported without unar on PATH"). Every other rar,
solid RAR5 included, goes to `bsdtar` (libarchive, `/usr/bin/bsdtar` on
macOS), else `7zz`/`7z`, which extract stored rar members only. bsdtar can
exit 0 after writing a member with a wrong CRC32, or the ciphertext of an
encrypted one, so intake checks rar itself (`src/rarheaders.ts`), whichever
tool extracts it: before anything is written it reads the headers and
refuses multi-volume sets, header- or file-encrypted archives, entries with
no CRC32 (RAR5 BLAKE2-only), RAR5 hard link, file copy and junction entries,
unsafe or duplicate paths and damaged headers; after extraction it checks
each data entry's size and CRC32 and fails the archive on a mismatch, a
missing entry or a file the headers do not list. Plain OEM RAR4 names are
decoded with the code page chosen as for zips ("Archive entry names" above),
passed to bsdtar as `rar:hdrcharset` (libarchive 3.7.4 on macOS takes CP437,
CP852, CP1252 and CP1250, each checked against iconv for every defined byte)
and to unar as `-e` (`cp437`, `cp852`, `windows-1252`, `windows-1250`; unar
1.10.7 matches the same tables for every defined byte). unar runs with
`-D -nr -k skip -nq -s -q` (see `unarArgv` in `src/archive.ts`); the real-unar
tests (`test/archive-unar.test.ts`) skip without it. With no
tool on PATH a rar/7z reports `E_ARCHIVE_TOOL` and such a zip `E_ARCHIVE`.
The `E_ARCHIVE_TOOL` surface is covered in `test/archive.test.ts` by
re-running the CLI with `PATH` stripped, since `Bun.which()` reads the
environment at process start. An unpack tool run is
killed after 30 minutes (`UNPACK_TIMEOUT_MS` in `src/archive.ts`) and the
archive reported `failed`; SIGTERM, SIGINT or SIGHUP during a run kill the
tool and remove the partial dir before intake exits. The tools restore an
archive's read-only modes (a 0555 dir blocks removing the files in it, a
0444 file cannot be tagged), so after every tool run, and before a partial
dir is removed, the extracted tree loses uchg (one `chflags -R` spawn, no
symlink followed) and gets u+rwx on dirs and u+rw on files
(`test/archive-readonly.test.ts`).

One fixture (`todo/Bluetech [2011] Cosmic Dubwise`) carries a zeroed FLAC
STREAMINFO MD5 on two of three files, so the decoded-audio key (`flacmd5:`
computed with `flac`, CR-003) and the `flac_md5_unset` quality issue are
covered end-to-end alongside the embedded `flacmd5:` path. The `fsha1:`
fallback without a usable decoder is covered in
`test/flac-unset-md5.test.ts`, which runs the CLI with a `PATH` that lacks
`flac`.

Re-blessing goldens: run only after hand-verifying resolver output; the
golden file is the reviewed source of truth. Regenerating fixtures changes
audio bytes only if ffmpeg's encoders change; re-bless afterwards.

P1 acceptance gate (asserted in `test/golden.test.ts`): >=90% of fixture
roots correctly bounded; zero file mutations, verified by recursive tree hash
before/after every command (sidecars and `*.unpacked/` are the only legal
additions, and only for non-`--dry-run` scan).
