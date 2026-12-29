# foo_jl_intake

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Changelog](CHANGELOG.md)**

---

Shows music intake status on SimPlaylist rows and runs intake steps from
the context menu. New releases in your income folders can be reviewed,
assigned, approved, placed into the library and cleaned up without leaving
foobar2000, and their tags compared with MusicBrainz and Discogs.

The component has no layout element. It registers a row decorator provider
(`jl_row_decorator_provider`, `shared/jl_decorator_api.h`), and SimPlaylist
draws what it returns. SimPlaylist itself knows nothing about intake.

**Privacy and safety:** the component reads the intake sidecars
(`.intake.json`, `.intake.<id>.json`) and the CLI's JSON output. It changes
music files and sidecars only through the intake command-line tool. Swap
to library paths edits playlist entries, not files.

## Requirements

- foobar2000 for macOS, on macOS 13 or later.
- A SimPlaylist build that hosts row decorators (doc 04 Part A). Without
  it the component loads but shows no tints and adds no menu items.
- For the intake command-line tool that comes with Intake: an Apple silicon
  Mac. It needs no bun and no checkout, and has every feature below. Without
  one, see [Using your own CLI](#using-your-own-cli).
- beets, to identify albums and write tags (`brew install beets`), and flac
  (`brew install flac`).
  [`tools/intake/README.md`](../../tools/intake/README.md) lists every
  program the CLI can use. The preferences page lists what is missing
  (Command-line tool card, Requirements).

### Using your own CLI

Set its path under "Use another CLI (advanced)" (see [Setup](#setup)); it
then runs instead of the bundled one, also on an Intel Mac. It must answer
`version --json` with `"schema": 1`. The component is written against CLI
0.3.0 and detects newer features by command. For example, Resume placement
needs 0.2.1 or later, the income folder list needs a CLI that offers
`income`, the automatic scan one that offers `scan` and `income`, and the
tag review one that offers `tags` and `tag-apply` (0.4.0). What needs CLI
0.5.0 is marked so below; with an older CLI those parts work as before. A
CLI path that names the CLI's `cli.ts` also needs bun.

## First setup

Without rules Intake does nothing. The Rules card says why (no rules yet,
the folder not found, empty, or without income folders) and offers
**Set Up…**, which opens a sheet on the preferences window:

1. **Requirements**: the programs the CLI runs, found or missing
   (`intake doctor`). A missing one limits what Intake can do; you can go
   on and install it later.
2. **Income folders**: the folders where new downloads arrive, each with a
   name and a type (web, soulseek or manual).
3. **Library**: where finished releases go, and the hi-res library (by
   default the same folder). Intake expects
   `<library>/[Collection]/<Artist>/<release>`.
4. **Journal**: the file Intake adds a line to for every release it places.
5. **Rules folder**: where the rules are written. The sheet checks the
   whole setup first (a dry run) and lists the files it will write;
   **Create** writes them with `intake init`. It never overwrites rules
   that are already there.

Create points Intake at the new rules folder and turns on the bundled CLI
(with your own CLI path set, that stays in use). Intake is then on. With
"Scan income folders automatically" on (the default), it scans the income
folders at once and whenever new files arrive, writing a small
`.intake.json` in each release folder and unpacking archives next to them.
Nothing goes into your library until you approve and execute it.

6. **Collection maps**: the sheet then offers to build the genre and
   label maps from the library folders (`intake bootstrap`). This reads
   every library folder and can take several minutes on a network share;
   Intake's other commands wait until it ends. **Later** skips it; **Build
   Maps…** on the Rules card offers it again. Build the maps before you
   assign or place releases. Once Intake has assigned or placed a release,
   it keeps its own genre map, and Build Maps is no longer offered; the
   maps can then only be rebuilt from Terminal.

The rules folder is a setting of the component. To run the CLI from
Terminal on the same rules, set `INTAKE_RULES_DIR` to that folder, or give
the CLI its own `config.toml`.

Set Up needs CLI 0.6.0 or later. Already have rules? Turn on "Use the
bundled CLI" and choose their folder under Rules folder instead.

## Setup

Open **Tools > Intake** in foobar2000's preferences. Every change applies
at once; nothing needs a restart.

The page groups its settings in cards, in as many columns (one to three)
as the preferences pane's width allows: a wider window adds a column, and
the cards never stretch. The wide Income folders card sits under the
columns. Each setting's name is above its field, with Browse… at the
right of the name where there is one; hints and check results are under
the field.

| Card | Setting | What it does |
|---|---|---|
| Command-line tool | Use the bundled CLI | Runs the CLI that comes with Intake. Off by default: with no CLI path set, nothing runs and no row is tinted. |
| | Requirements | The programs the CLI runs and the Discogs token, from `intake doctor`: "All found." or what is missing. Checked when the page opens and when the CLI changes; **Check Again** checks now. |
| | CLI path | Under "Use another CLI (advanced)". Your own intake CLI: an executable, or its `cli.ts` (run through bun). Set, it runs instead of the bundled one; a warning by the bundled one says when yours is older. |
| | bun | In the same place. The bun to run a `cli.ts` with. Empty: found in `~/.bun/bin`, `/opt/homebrew/bin` or `/usr/local/bin`. |
| Rules | Rules folder | Passed to the CLI as `INTAKE_RULES_DIR`. Empty: the CLI's own rules setting. |
| | Set Up… / Build Maps… | Under the field while Intake has no rules, or no collection maps yet: why, with **Set Up…** (see [First setup](#first-setup)), **Build Maps…**, or **Show in Finder** for a rules file to fix by hand. |
| Status | | The state, the CLI version and which CLI it is, the number of releases and the last error. **Test CLI** runs `intake version`, and **Reload now** reloads everything. |
| Watched folders | | Extra folders to watch for sidecar changes, one absolute path per line. The income folders and the folders of known releases are always watched. |
| Share links | | Local symlinks to the music share (such as the plorg shadow link), one absolute path per line. See [Share links](#share-links). Each line shows where the link points, or why it is not used. |
| Row colours | | One colour per status, with opacity, a "No tint" switch for each, and Reset colours. |
| Behaviour | Confirmations | Ask before Delete local copy, Ask before Reject (both on by default). Execute placement always asks. |
| | Logging | The log level: Error, Info or Debug. Lines appear in View > Console with an `[intake]` prefix. |
| Income folders | Scan income folders automatically | Runs `intake scan` on an income folder by itself when new files arrive there. On by default. See [Automatic scan](#automatic-scan). |
| | Income folder list | The folders the CLI reports, or the folders that hold the loaded releases, with a note under the list. |

## What the rows show

Rows are matched to intake releases (roots) by their file path.

| Status | Tint (default) | Icon | Notes |
|---|---|---|---|
| new, resolved | blue | ○ | |
| new with needs review | blue | ○ | "needs review" in the tooltip |
| resolved with needs review | amber | ⚠ | "needs review" in the tooltip |
| proposed | teal | ◐ | |
| proposed with needs review | amber | ◐ | "needs review" in the tooltip, also after your own Assign |
| approved | teal | ◑ | |
| placing (during Execute) | teal | → | "placing — see intake status" in the tooltip |
| placed and verified | green | ● | |
| placed unverified, gc_done | none | none | the local copy is gone or unconfirmed |
| rejected | grey | ✕ | struck through |

- **Row tooltip.** Hovering a tinted row shows, one line each: the status
  (`Intake: Proposed · needs review`), the target folder from the tier on
  (`Target: music.hq/[Collection A]/Artist/Release`), or for a single
  waiting for its slot `Target: [Collection A] · slot pending`, or for a
  release that can never be placed (for example graded tier reject)
  `Target: none, cannot be placed (see intake status)`, or, for a resolved
  release with no proposal, `No target yet: Propose (or Assign to a
  collection first)`;
  then who assigned it (`Assigned by you`, `Assigned by the engine
  (confidence 0.91)`). With CLI 0.5.0 it also says why a release needs
  review (`Intake: New · needs review: files changed after the first scan`)
  or can't be placed (`Target: none, quality too low for the library: MP3
  128 kbps`).
- A failed command adds its error to the release's tooltip until the
  release's status changes. An error from a timeout (a command still
  running after 10 seconds, or stopped at the 15-minute limit) says
  nothing about the release, so Refresh intake status also clears it.
- While intake is inactive (the CLI cannot run, or it reports an
  unsupported schema), rows of the last known releases show a tooltip
  naming the reason.
- **Group header badge.** When every row of a group belongs to one
  proposed or approved release, the header shows the target and the
  confidence, e.g. `→ [Collection A] · 0.91`, or `· yours` after your own
  Assign. The badge is amber when the release needs review or the
  confidence is below 0.6, with the next candidate as a hint:
  `→ [Collection A] · 0.61 (alt: [Collection B])`.

## Share links

foobar2000 can keep tracks of a network share under a local symlink, as
`file:///Users/x/Music/NAS/music/...` with `/Users/x/Music/NAS/music`
pointing at `/Volumes/music` ([`docs/shadow-link.md`](../../docs/shadow-link.md)).
The intake CLI still reports the share's releases under `/Volumes/...`.
Add the link under **Share links** and those rows match too.

- While the link points at the mounted share (also a second mount such as
  `/Volumes/music-1`), its rows match like rows on the share itself.
- Pointed anywhere else, such as a local mirror, its rows match only
  releases that lie under that folder. Pointed at `/Volumes/music` while
  the share is unmounted, they keep the last tint.
- The links are read when a load starts, when a share mounts or unmounts
  (and 2 s and 10 s later), on Refresh and when the setting changes. They
  are read without touching the share.
- Spell each link as foobar2000's items do, letter case included. Rows
  that spell it differently match nothing, count as not checked in Delete
  local copy, and Swap skips rather than write a second spelling.
- **Swap to library paths** keeps the link form in a playlist that uses a
  link. A row whose link does not lead to the library copy is skipped
  rather than given a second spelling.
- **Delete local copy…** counts rows under a link that does not point at
  the mounted share as not checked, so "Swap, then delete" deletes
  nothing while such rows exist. Plain Delete still runs.

## Title-formatting fields

Three fields for any title-formatting script, such as a SimPlaylist column
or group pattern. A row gets the values of the release it belongs to,
matched as for the tints.

| Field | Value |
|---|---|
| `%intake_status%` | The status: `new`, `resolved`, `proposed`, `approved`, `placing`, `placed`, `rejected` or `gc_done`. |
| `%intake_target%` | The target folder from the tier on, as in the tooltip. |
| `%intake_collection%` | The target collection. |

- A row with no value gets nothing, so `[%intake_target%]` collapses: rows
  outside every release, every row while intake is inactive or before the
  first load, and a release without a target or collection.
- Rows on a network share need a volume foobar2000 resolves. An older
  volume id of a share that is still mounted gets values once SimPlaylist
  has shown one of its rows.
- When a value changes, playlist rows are updated within about a second.
  Items in no playlist (a library viewer, the Properties dialog) keep the
  old value until their viewer formats them again for another reason.

Details are in the spec,
[`docs/intake/intake-04-extension-spec.md`](../../docs/intake/intake-04-extension-spec.md).

## Context menu

Select rows and right-click. An item runs on the selected releases that
qualify. "(2 of 3)" in a title means it runs on only some of them.

| Item | Runs | Enabled on |
|---|---|---|
| Propose | `propose` (more than 4 releases: in chunks of 4, see below) | resolved, not of too low quality (CLI 0.5.0) |
| Assign to *X* | `assign --collection X --by user` | one release that has other candidates (up to 4 shown), not of too low quality (CLI 0.5.0) |
| Assign to other collection… | `collections`, then `assign` with the collection picked | new, resolved, proposed, approved, not of too low quality (CLI 0.5.0) |
| Approve | `approve` | proposed with a target |
| Reject… | `reject`, with a reason picked from presets (Already in library, Lower quality than library copy, Not wanted) or typed under Other… | new, resolved, proposed, approved |
| Execute placement… | `execute --dry-run`, then a sheet, then `execute` in the background; when it ends, Swap to library paths and, if ticked in the sheet, `gc` | approved with a target |
| Resume placement | `execute --resume` in the background | placing, when no run is going on it |
| Swap to library paths | no CLI call: points the playlist rows at the library copies | placed and verified |
| Delete local copy… | a sheet listing the files (with CLI 0.5.0 from `gc --dry-run`), then `gc` | placed and verified |
| Review tags… | `tags`, then the [tag review](#tag-review) window | one release: resolved, proposed, approved |
| Edit library tags… | the same, on the library files | one release: placed and verified, or cleaned up after placing |
| Find intake record for this folder… | `tags --release-dir`, then the same window | rows of one album folder outside the income folders that no release owns |
| Refresh intake status | a full reload; clears timeout errors from the tooltips | always |

- An ellipsis means a dialog comes first. Reject and Delete local copy
  lose it when their confirmation is turned off.
- Only one command runs at a time. While one runs, the other command items
  are disabled; during an Execute their titles say "(execute running)",
  during an automatic scan "(scan running)", during a tag write "(tag
  write running)". Swap to library paths, the tag items and Refresh stay
  available.
- **The files Delete local copy removes.** With CLI 0.5.0 the sheet lists
  what intake would delete: the tracks, lower-quality copies and other
  files, up to 10, then "and N more". For that the CLI reads the library
  copies first. If that takes more than 10 seconds, the sheet opens with
  the list from the album's record and changes to intake's own when it
  arrives.
- The three tag items show only where they apply, and only with a CLI that
  has the tag commands. They take one album at a time.
- An Execute keeps running when foobar2000 quits. The next start picks it
  up again, with the swap and delete chosen in its sheet.
- Propose on more than 4 releases (also the propose after an Assign and
  after an automatic scan) runs `propose` for 4 at a time, one after the
  other, because each release can take the CLI a minute or two. A batch
  killed at the 15-minute limit loses only its 4 releases. While a batch
  runs, the menu's other commands stay disabled, as for any command; a
  click (before CLI 0.5.0 also an automatic scan) gets in only in the short
  gap between two batches, and the next batch then waits for it. A Propose
  on more than 4 releases in such a gap joins the batches; releases that
  already failed in them do not (the console says so: propose them again afterwards).
  A Propose on 4 or fewer runs at once on its own, also for releases that
  failed in the batches. A batch stopped at the 15-minute limit, or a
  missing CLI, stops the rest (one console line lists the releases not
  proposed); errors of single releases do not.
  When foobar2000 quits, the batch running finishes; the releases not
  started stay resolved: propose them again.

How commands are run, timed out and watched is described in
[`docs/runtime-notes.md`](docs/runtime-notes.md). The settings, including
the ones not on the preferences page, are in
[`docs/hidden-options.md`](docs/hidden-options.md).

## Tag review

Review tags… and Edit library tags… open a window with one row per tag
field: the current value, what MusicBrainz, Discogs and your spelling list
say, and the new value you pick. Not yet checked in the app.

- **Hints.** Each value is marked better (green), worse (red), neutral
  (grey) or different (orange), as the CLI judges it.
- **Picking.** Click a value to pick it, click Current to take the pick
  back, double-click or press Return to type one, right-click to pick a
  whole column. Pick all better fills the rows you have not picked yet.
  Preview… shows what would change, with the target folder.
- **Before placement** Apply stores the picks and Execute writes them into
  the library copies. **After placement** Apply writes them into the
  library files at once, and Undo… takes a write back. Your download files
  are never changed.
- **The lookup** can take minutes. The current tags show at once; Stop ends
  the lookup only.
- **A write is never cut off**, also not by closing the window or quitting
  foobar2000; the next start picks it up. If one hangs on a share that went
  away, intake commands stay disabled until that process ends (after 30
  minutes the menu titles name it); a restart of foobar2000 picks it up
  again while it runs.
- **A write that was interrupted** shows "Finish the interrupted write" the
  next time the window opens.
- **Find intake record for this folder…** is for an album you moved after
  placing it. If the folder itself is not known, "Look up by audio" hashes
  its files and looks for them in intake's journal.

## Automatic scan

With "Scan income folders automatically" on (the default), new music in an
income folder is scanned without a menu item:

- **When.** 60 seconds after the last new file arrives in an income folder,
  `intake scan <income>` runs for that folder only. Copying many files
  gives one scan, after the last one. A file still being written holds the
  scan, for at most 30 minutes.
- **At startup.** After the first successful load, each income folder on
  this Mac's disks is scanned once. Folders on a network share are scanned
  only when files arrive in them through this Mac.
- **Then propose.** Releases the scan wrote as resolved are proposed in the
  same run, also those that need review (the flag stays until you
  approve). Releases it left as new are not, nor, with CLI 0.5.0, those of
  too low quality. More than 4 are proposed 4 at a time, as for the menu's
  Propose.
- **Archives left (CLI 0.5.0).** A scan starts no new archive after 10
  minutes. When it leaves some, the folder is scanned again 5 seconds after
  the propose ends, until none is left or a scan gets no further.
- **Ignored.** Sidecars, partial downloads (`.part`, `.download`, ...),
  Finder files such as `.DS_Store`, removals, and the files a scan or a
  Delete local copy moves around itself.
- **One at a time.** A scan waits for a running command (and for the swap
  and delete after an Execute) and blocks the other command items while it
  runs. With CLI 0.5.0 it also waits while a command's confirmation is open.
  The reload follows when it ends.
- **Errors** go to the console only, never a dialog. A scan stopped at the
  15-minute limit is not run automatically again for that folder until
  foobar2000 restarts. A missing folder or an unmounted share is skipped.
- **Limits.** Files put on the NAS by another computer start no scan: run
  `intake scan` by hand. The CLI keeps a folder's sidecar once written, so
  tracks that reach a folder after its scan are not added to it. With CLI
  0.5.0 the next scan adds them to a release that is still new, or marks it
  as needing review if it has an identification or a proposal (then run
  `intake resolve --force "<album folder>"` in Terminal; it takes the folder,
  not the id, and discards the identification and the proposal).

The status bar shows the scan ("Scanning income local…") and its result
("Scanned local: 3 new albums", "Scanned local, proposed 2 albums", with
CLI 0.5.0 also "Scanned local: 1 new album, 1 updated, 2 archives left").

## Status bar

While a command runs, SimPlaylist shows a line at the bottom right of the
panel with the active playlist, for example "Proposing 3 albums…",
"Proposing 10/49: Artist – Album" (a propose in batches of 4) or "Placing
12/40: Artist – Album". When it ends, the result stays for 10
seconds ("Proposed 3 albums", "Execute failed: 1 of 5 albums"), then the
line goes. Nothing shows while intake is idle. Click the line for the list
of running commands and those that ended in the last 10 seconds.

- Shown: Propose, Assign, Approve, Reject, Execute (its check, the
  placement, and a placement picked up at start), Resume, Delete local copy
  (and its file list reads), Swap to library paths, tag writes ("Writing
  tags of Artist – Album…"), and the automatic scan with the propose after
  it. Loads, Refresh and tag lookups are not.
- A command that failed for some albums shows as failed ("Assign failed: 1
  of 3 albums"), also when the propose after an assign succeeded. A propose
  in batches shows one line for all of them ("Propose failed: 3 of 49
  albums"). A
  placement check that never answers (a share that stopped responding)
  leaves the line after 15 minutes as "Placement check failed: no answer
  within 15 min".
- The placement count moves when a load sees the sidecars change, in steps
  of a few seconds. On a network share without file events (SMB is
  untested) it stays at 0/40 until you refresh or the placement ends.
- Needs a SimPlaylist build that hosts status lines (`jl_status_provider`,
  `shared/jl_status_api.h`). Older builds show no line; everything else
  works as before.

## Building from Source

From this folder:

```bash
./Scripts/build.sh                # Release build; runs the unit tests first
./Scripts/build.sh --regenerate   # after adding or removing source files
./Scripts/build.sh --install      # build and install into foobar2000
./Scripts/run_tests.sh            # Core unit tests only (ASan and UBSan)
```

The build compiles the bundled CLI from `tools/intake`, so it needs
[bun](https://bun.sh); see [`docs/intake-bundled-cli.md`](../../docs/intake-bundled-cli.md).

Never call `xcodebuild` directly: it builds into DerivedData, and
`--install` would then copy a stale binary.

## Documentation

- `docs/intake/intake-04-extension-spec.md`: this component's spec.
- `docs/intake/intake-03-contract-spec.md`: the CLI and component contract.
- `knowledge_base/14_INTAKE_SYSTEM_OVERVIEW.md`: the system map.
- [`docs/intake-mac-paths.md`](../../docs/intake-mac-paths.md): how
  foobar2000 stores paths on network shares.
- [`docs/intake-bundled-cli.md`](../../docs/intake-bundled-cli.md): how the
  CLI gets into the bundle.

## License

MIT. The bundled CLI contains Bun and other software under their own
licences: [Resources/THIRD-PARTY-NOTICES](Resources/THIRD-PARTY-NOTICES).
