# Group and Subgroup Detection Architecture

This document describes the code flow for detecting album groups and disc subgroups in SimPlaylist.

## Overview

SimPlaylist can display playlist items grouped by album (or other metadata), with optional subgroup headers for multi-disc albums. The detection process must handle large playlists (10,000+ items) without blocking the UI.

`docs/LARGE_LIST_RENDERING.md` has the other side of this: the row model and the draw, the layout files and their freshness,
and what an open, a commit and an edit do on screen.

## Key Data Structures

### The groups as detected (`GroupLayout`, `Core/GroupLayout.h`)
What detection returns: the session's model of record (`m_raw`), what the store caches and what a layout file holds. Immutable
once shared, and nothing in it depends on a display setting.
- `itemCount`, and `detectedBegin` / `detectedEnd`: what detection covered. A window covers part of the list; `isFull()` is the whole list with groups found
- `groupStarts`, `groupHeaders`: playlist index and header text per group
- `subgroupStarts`, `subgroupHeaders`: per subgroup, single subgroups included whatever hideSingle says
- `groupDurations`: seconds per group, cut to 0.1 s; 0 shows no time
- `specKey` (the patterns and showFirstSubgroup, literally, and the group pattern when one is in effect: "Group Pattern"
  below) and `fingerprint`: what a cached layout is checked by

### What the view shows (`DisplayLayout`, `deriveDisplayLayout`)
The raw layout under the display settings, with estimated groups around a window: group starts and headers, `groupPaddingRows`
(so a short album is as tall as its art), subgroup starts and headers with single ones dropped under hideSingle,
`subgroupCountPerGroup`, and `detectedGroups`, which of the groups are real. `-[SimPlaylistView applyDisplayLayout:]` is the only
way the view's arrays change. A display setting derives again from the raw layout and never detects.

### Row caches (`PlaylistLayoutModel`)
Built when a layout is applied: the cumulative padding before each group, the header row of each group, and the header row of
each subgroup with the index of each group's first subgroup (vectors since E1, where an index set and a dictionary of boxed
rows cost about 2 ms on main per push at 50k).

### Detection State (PlaylistViewportSession)
Since S22 the panel's list is `PlaylistViewportSession` (`src/Core`), one per controller, which works through what the
controller gives it: `SdkPlaylistHost`, `GroupDetectionService` (behind `LayoutDetector`), `ConfigAnchorStore`, `CacheLayoutStore`
(`LayoutCache.h`), and the controller's `SimPlaylistPanelSide` (`UI/SimPlaylistPanelSide.h`) for the clip view, the rows and the
work the panel does around an open or an edit (`ViewportProbe`, `LayoutSink`, `PanelHooks`).
- `m_raw` - The groups as detection produced them, the model of record
- `m_estimatedK` - Tracks to an estimated group while a window's up, 0 otherwise, a window that read the whole list included
- `m_rawDirty` - What `m_raw` still has to read, when an edit shifted it or a refresh kept it for validation: never cached while set
- `m_rawEpoch`, `m_rawMarks` - The metadb epoch and mark sequence `m_raw` is known right at, which a put stamps (S21)
- `m_restoreRef` - The playlist awaiting a restore, if any (`restorePending()`, which the art plan reads)
- `m_held` - Saved scroll positions, per playlist; the store only seeds one

## Entry Point: PlaylistViewportSession::open

Called when:
- Switching to a different playlist (`openIfDifferent`, from a host event or a flush), and from `-loadView`
- The playlist on screen is still active at a switch or set-change handler but the store has marked it since the session
  last heard every change to it (`m_heardMarks`): an edit made while the host was away and back before the handler ran,
  which no callback noted (FX5). A refresh, as for an edit that can't be built on
- A grouping settings change (`endSettingsChange`), landing on the anchor taken before it
- Playlist content changes that the list on screen can't build on. Since S20 a flush of the host's item and metadb
  callbacks (`-applyPlaylistChanges:changedTracks:`, from `flushPendingNow` in `PlaylistCallbacks.mm`, into `applyChanges`)
  goes through `planRefresh` in `applyEdits` first: see "Edits" below. Only replaceAll, edits that reach a window,
  and notes that don't follow on from the count come here.

```
open
    |
    +-- [CACHE HIT] openCached
    |       |
    |       +-- CLEAN (S21): show it, restore the position. No list taken, no fingerprint, no validation
    |       +-- ELSE: the list taken, the fingerprint checked, then show it, restore, validate off main
    |
    +-- [SAME LIST, SAME SPEC, ALL GROUPS UP] Keep them, validate off main
    |
    +-- [MISS] openWindow
            |
            +-- landingFor: where it lands: a center, the saved anchor, the focus, or the first track
            +-- detectWindowNow around that track, on main
            +-- Apply it with estimated groups around it, performRestore, durations
            +-- IF it isn't the whole list:
            |       |
            |       +-- detectAsync, Path::Continuation: the whole list off main
            |       +-- continuationDidFinish, on main
            |               |
            |               +-- Capture what's in view, apply the layout, hold it, store it
            |
            +-- ELSE: validate off main, for the fingerprint a cached layout needs
```

Every path that has a list to show lands before the first draw, by the frame it has. So a switch's first paint is where it stays. The second run
on the next turn (`openNeedsSecondRun`) is only for a panel with no window yet, whose frame is the placeholder's, and a cold start's first draw comes
before that run, so its first paint isn't always where it stays. Two cases, with no change in behaviour meant: with no saved position and a focus it centres on
the placeholder's clip height, and moves to the real one's. With an anchor near the end, a first frame taller than the real one stops short of the anchor,
and the real frame keeps that top. The report has no number for how far: a sandbox cold sample ends at the host's switch, before that run, so `Moved after the first draw`
is `n/a` there. A short first draw shows as a `FLAG` on `First paint at the anchor`, and the centring is left to a hand.

## Edits

A flush on the list on screen (S20, speed design 8.5), decided by `planRefresh` in `PlaylistDelta.h`:

```
applyEdits
    |
    +-- holdPositionThrough: the first track on screen, or the held anchor, through translateIndex
    |
    +-- [NO GROUPING, OR NO TRACKS] flat rows of the new count
    +-- [REDETECT] open(false), landing on the held anchor
    +-- [SHIFT WINDOW] the window moved by applyDelta, K kept, the correction started again
    +-- [SPAN] applyDelta's shifted layout, and detectSpanOver over what the edits touched
            |
            +-- spanReadBound within kInlineSpanTracks: detectSpanNow on main, commit, cache
            +-- past it: the shifted layout up (m_rawDirty), Path::Span off main, spanDidFinish, cache
            +-- with the metadb's tracks in the same flush: the span waits for their lookup
```

The metadb's tracks go to `findTracksAsync`, on a queue of its own, and `changedTracksFound` reads what it finds in a span,
joined with any span an edit left, or reads a window again if they're in it. A lookup takes the list again if its count has
moved; if that leaves it with another count than the groups up, an edit no flush brought changed the list, and it's opened
again where it is (`groupsChangedAt`), as `detectSpan` would read every track for groups of another count. A shifted layout is never cached while `m_rawDirty` is set. Nor are
groups a refresh kept up for validation, after a sort that kept the count: `m_rawDirty` is the whole list until validation's answer lands.

## Clean Entries

Since S21 a hit from the store's memory is clean when it was put at the metadb epoch that's current and no item event has
marked it since the list its put went by was taken (`GroupCacheStore::Freshness`). Every item event on any playlist marks that
playlist, the active one too, from `simplaylist_playlist_set_callback`, with the next number of one count over all of them
(`markSequence`); every `on_changed_sorted` moves the epoch (`LayoutCache.h`). A put clears the marks up to `m_rawMarks`, the
count when its list was taken, so one that came after its read stays (FX3), and stamps `m_rawEpoch`: the epoch a full detection
or validation was asked for at, or the one a clean hit was clean at, kept through the spans built on it, and `kNoMetadbEpoch`
for anything else, a span on a file still to be validated among them. A file is never clean. What a clean entry skips, and what can get past that, is in DEVLOG, "Dirty marks and epoch (S21)".

## One Detection

Since S16 every path goes through `Scan` in `DetectionCore.mm`, which runs `buildGroups` (`GroupBuilder.h`) over a `TrackSource`. There is one
copy of the logic, and no state to hand across from one path to the next.

| Job | Path | Tracks | Where |
|---|---|---|---|
| A miss's window | `detectWindowNow` | 64 before the target to `windowTracksAfter` past it, out to whole groups | Main, `queryMulti` |
| After a window | `detectAsync`, `Path::Continuation` | All, the window's tracks again | The panel's serial queue at user-initiated QoS, `queryMultiParallel` per 2,048 |
| Validation | `detectAsync`, `Path::Validation` | All | The same |
| An edit's span, short | `detectSpanNow` | From the group before the edit to a stop past it, at most `kInlineSpanTracks` | Main, `queryMulti` |
| An edit's span, long | `detectAsync`, `Path::Span` | The same, past that | The panel's serial queue, `queryMultiParallel` |
| A background build (N1) | `BackgroundDetection::run` | All, for a playlist that has no layout file | The builder's serial queue at utility QoS, `queryMulti` per 64, paced |

`kBatchedMetadbReads` in `GroupDetectionService.mm` turns the metadb reads into a plain loop over `format_title` and `get_length`.

In the phase 3 exit run (DEVLOG, "Phase 3 before and after (S29)") a window read 126 to 265 tracks in one query, 0.4 to 3.4 ms on
main at app-cold and 27 ms on a first visit to tracks nothing had read. The whole list off main on a first visit with cold tags
took 520 to 549 ms at 10k and 1,023 to 1,084 ms at 50k; a validation on a hit, tags warm, 8.5 and 130 ms.

### Reads through metadb_v2

`SdkTrackSource` in `GroupDetectionService.mm` is detection's `TrackSource`. `Scan` asks it to prepare a range and then reads
inside it, so each range is one query: the record of each track comes back from the metadb, and the header and subgroup are
formatted from that record with `formatTitle_v2_`, with no database access of their own, and the length is taken from the
record's info (0 with none). Patterns are compiled once per job, on the thread that asks, and shared by the host's threads, as
the SDK's `sort_by_format` does.

- **Batch** (`queryMulti_`) for what runs on main, a window and a short span, and for the builder on its own thread: every answer
  on the thread that asked.
- **Parallel** (`queryMultiParallelEx_`, one `pfc::string8` per host thread) for a job off main: the answers come from the host's
  threads at once, each track into its own slot, so they share nothing.
- **Loop** (`format_title` and `get_length` per track) with `kBatchedMetadbReads` off or on a host without `metadb_v2`.

What these calls return, what they cost, the threading and S16's shadow comparison against the loop (D102: 80,304 tracks, 0
mismatches) are in the suite's knowledge base: `knowledge_base/12_METADATA_AND_METADB.md`, "metadb_v2 batch reads".

### Durations

Group durations are summed inside detection, from the same records as the headers, so nothing walks `get_length` on main. `Scan`
keeps a running total per group in doubles, in list order, and the layout keeps each cut to 0.1 s (`keptGroupDuration`), which
can't move the whole seconds a header shows. They're in the layout file (`gd`), so a hit has them with no read.

- **A window** has the time of every group it read to both ends. A group its walk cut at `kWindowWalkCap` and every estimated
  group have 0, which shows no time, rather than the shorter sum of what was read. The whole list's landing puts in the rest.
- **A span** splices its groups' totals into the shifted layout's (`finishInto`), so the groups it didn't read keep theirs.
- **The view** numbers its groups with the estimated ones in, so `displayGroupDurations` puts the layout's at the detected groups'
  numbers and 0 elsewhere; with durations switched off the view shows none, and detection sums them anyway.
- **On main** the report's Durations row is only the setting of the array: 0.0 to 0.2 ms in the exit run, where the walk it
  replaced took up to 3,289 ms at 50k OS-cold.

## Group Pattern: Key Versus Header

Since P9-5 and P9-6 (p9-design, P9-D9, P9-D10, N5; after PR #26 by Scannou) a preset can split the header pattern's two jobs.
Without a group pattern the header text both names a group and decides where groups break. With one, the **key** (the group
pattern's text for a track) decides where groups break, and the **header** (the header pattern's text) only names the group,
from its first track. A compilation whose tracks carry their own album artists is then one group under a key such as
`['['%date%']' ][%album%]`, named after its first track's `[%album artist% - ][%album%]`.

**When it's in effect.** `GroupSpec::groupPattern` is set only from `GroupPreset`'s `effectiveGroupingPattern`: the option ticked,
the pattern non-empty, the header pattern non-empty, and the two different. Otherwise it's empty and nothing below runs.
`SimPlaylistSettingsLoader` copies it next to the header and subgroup patterns, and `diffSettings` counts it as kGrouping, so a
change detects again.

**Every boundary compares the key.** `TrackSource::key(i)` (`DetectionCore.h`) returns the group pattern's text when the spec has
one and the header otherwise, valid until the next call as `header`'s is. The places that decide a boundary all ask it:
- `buildGroups` (`GroupBuilder.h`): with `formatGroupKey` set, a group starts where the key differs from `currentKey`, the key is
  copied into `currentKey` before `formatHeader` runs (the two may share a buffer), and the header is formatted only for a
  group's first track. Without it the loop is the one from before P9, untouched;
- `Scan` sets `formatGroupKey` only when `spec.hasGroupPattern()`, and `Scan::startsGroupAt` compares keys;
- `detectWindow`'s two edge walks compare keys (`firstKey`, `lastKey`), through `WindowReads`, which reads a key per track only
  with a group pattern;
- `SdkTrackSource` (`GroupDetectionService.mm`) compiles the third pattern and formats it from the same metadb_v2 record, into
  `m_keys`, which is sized only then; the shadow check compares keys too (`keyMismatches`).

Subgroups are unchanged: `SubgroupDetector` starts afresh at every group the key starts. Grid, Rows, estimated groups and art
need nothing: there are only fewer groups, each named and covered by its first track (D174).

**Compilations.** A track tagged as a compilation (`%compilation%` or `%tcmp%` is `1`; `kCompilationFlagScript`) keeps its
header's text in its key (`groupKeyFor`, `Core/CompilationGroupKey.h`): the group pattern's text, U+001F and the header. So
under a group pattern, neighbouring tracks flagged as a compilation form one group only where their header text is the same, as
it did before the group pattern, and a different artist starts a group of its own; they no longer all take the first track's
artist. A flagged track never shares a key with an unflagged one. Tracks that aren't flagged are keyed as before, and with no
group pattern nothing is read or changed.

**The spec key rule.** `GroupSpec::key()` is `header '\0' subgroup '\0' showFirst`, and appends `'\0' 'g2' '\0'` and the group
pattern only when one is in effect (`g` until the compilation rule, which changes the groups a key gives, so a layout file written
before it isn't used). So with the option off the key is byte for byte the one from before P9, and every layout file
written before still hits: the sandbox's hit rows read `cache=hit` on files that predate P9 (D301, D306). With it on, the key is
longer, so each playlist misses once and writes a file under the new key; the background builder skips a playlist that has a file
for any spec, as after a header edit. Patterns can't hold a NUL, so no key can be read as two specs. `GroupCacheCodec` stays
version 2: an old key can never equal a new one.

**How it's stored.** `grouping_pattern` and `grouping_pattern_enabled` sit in the preset's JSON only alongside a non-empty
pattern. An empty pattern takes both out of what's stored, `storedFields` included (N5): the merge keeps a stored key nothing sets,
which would bring a cleared pattern back at the next load. A missing flag reads as on when there's a pattern. Unticking keeps
the pattern with the flag false; ticking with none fills in `['['%date%']' ][%album%]`.

**Cost.** One more short format per track from the same record while the option is on (unmeasured, against a first read of
a track of 8 to 65 us warm and 195 us OS-cold in DEVLOG's span sizing), none while it's off.

**Limits.** Only neighbouring tracks can share a group, so the playlist's order still decides. A key without the artist also
joins neighbouring albums that share a title and year. Preferences says, after a warning sign, that the right fix is correct
Album Artist tags.

Measured in the sandbox (`--group-pattern`, D301): the cue fixture's split album is three groups off and one on, in List, Rows
and Grid, with the next album keeping its own; on the 10k and 50k fixtures a spec whose header adds `%title%` with the default
header as its group pattern gives exactly the default's starts, after the window and in full, and the shadow check reads no key
mismatch ("Group pattern" in `docs/OPEN_PATH_PROBE.md`). Tests: `GroupPresetTests`, `GroupBuilderTests`, `DetectionCoreTests`,
`PlaylistDeltaTests`, `GroupLayoutTests` (the key's golden bytes), `GroupCacheCodecTests`, `GroupCacheStoreTests`,
`BackgroundBuildPolicyTests`, `SimPlaylistSettingsTests`.

## Background Builder

Since N1 a playlist with no layout file gets one in the background after launch, so its first open in a session is a hit,
with every album in place, rather than S18's window with estimated groups around it. `Integration/BackgroundLayoutBuilder.mm`
runs the rules in `Core/BackgroundBuildPolicy.h`, which has the tables.

- **When.** 10 s after the first panel's first open, once every panel is idle (no job, no window, no lookup) and the first list's
  art in view is in, or 60 s have gone. Then each turn waits for no detection job out (`DetectionJobCount`, owned by each job's
  block) and 3 s of quiet after an open, a scroll, a playback start or new track, or a job's end, and 0.25 s after the last turn.
- **What.** One pass over the playlists in the host's order, one at a time. Skipped: the active one (the panels' own detection
  saves it), one the store holds (opened this session, S21's clean ones among them), one with a file for whatever spec, 512 tracks
  or fewer, more than 100,000, and one an edit cancelled twice. Only for the spec every panel has, if it groups.
- **How.** `BackgroundDetection`, compiled on main, read on the builder's own queue with `queryMulti`, 64 tracks a chunk (256
  before N1F), and after each a sleep asked for as long as the chunk took by the steady clock, its query and its scan, within 1
  and 100 ms: at most about half its time in chunks by the clock, less by CPU. The sleeps run longer than asked (DEVLOG, N1F).
  Between chunks it pauses while a turn would wait, so an open finds at most one chunk going.
- **Writes.** `GroupCacheStore::writeBuilt`: no place in memory, so no panel's entry is let go of for it; dated
  `kBuiltFileTime`, so the sweep's cap takes built files first; written again with today's date once a panel opens one. The pass
  stops once the folder has reached 64 MB of layout files, half the store's cap, by one rule before each read and each write
  (`GroupCacheStore::builtBudgetReached`), so the file that reaches it is written; or when the disk has refused a write this launch.
- **Edits.** An item event on the playlist being read, or an open of it, cancels the build, which goes to the end of the pass; a
  spec change does the same. A tag edit through the host is such an event, through `on_items_modified`. Not seen: a change with no
  item event on that playlist, such as a component's field refreshed with only `on_changed_sorted`, and any change once the write is
  queued. The file is never clean, so its first open validates it.
- **Quit.** The worker holds the list and the patterns in a `GateHeld` and looks at the gate's flag between chunks, before and
  after its pacing sleep and while it pauses, not inside a chunk. The sleep and the pause's polls wake when the gate closes
  (`ShutdownGate::pauseUnlessClosing`, FX4), so a quit waits for the rest of the chunk out at most; before, it was the rest of
  the chunk or the rest of the sleep, never both, as the flag is looked at before the sleep. `kBackgroundBuilderEnabled` turns
  it off.

**What it costs**, measured at 76f5a56 on the sandbox profile with 64-track chunks (D121, labels `d4-bld`, `d4-bsw`, `d4-binf`):
`measure_open_path.sh --background-builder`, `--builder-switch` and `--builder-inflight` (docs/OPEN_PATH_PROBE.md, "Background
builder"). Reading is each build from its first chunk to its end, the sleeps between chunks in it.

- **A pass** over 41 playlists: 20 written, 757,270 bytes; 20 skipped at 512 tracks or fewer, and the active one. 143,551 tracks
  read in 104.6 s from a fresh copy, 99.2 s of it reading with the builder's CPU at 4.40 s (691 us a track reading, 31 us CPU),
  and in 36.8 s warm (31.4 s reading, 2.35 s CPU, 219 / 16 us). No waits or pauses in either pass, as nothing else was going on.
  With 256-track chunks at 4ec0ce1 the pass was 53.0 s and 26.4 s: four times the chunks each pay the pacing sleep's overshoot,
  and the reading is mostly sleeps (DEVLOG, N1F, where the queries were 12.8 s of 47.6 s and 2.3 s of 21.0).
- **On main**, 6.5 ms and 6.9 ms over the whole pass: each list taken, the patterns compiled, each answer's checks and its write
  queued.
- **The largest build**, 50,000 tracks: 5.66 s reading, 0.13 s CPU.
- **An open during a chunk**: first paint 4.2 ms later in the median than the same open with no builder (13.0 / 10.9 ms, median /
  min, against 8.8 / 8.6), flagged by the run's 2 ms tolerance and taken as it is (D115): under the target, only in the minutes
  after launch, and the builder paused after the switch 3 of 3. One of its reads overlapped the window's read in 1 of 3, so
  it's everything on main running slower while the builder is awake, not one read waiting for the other. With 256-track chunks
  it was 4.6 ms (14.2 / 9.3 against 9.5 / 7.0).
- **A quit during a read**: clean, the quit overlapping one of its queries, with a wait at quit of 0.0 ms. With 256-track chunks
  and before FX4 it was 146.7 ms, nearly all of it the pacing sleep after the chunk, which now wakes at the close.

How `queryMulti` on one thread compares with `queryMultiParallel` on a first read hasn't been measured anywhere.

## Estimated Groups

A window (`detectWindow`) has only the groups around one track. `deriveDisplayLayout` with an `estimatedK` shows it with a group
every K tracks on either side, so the model's preconditions hold and row mapping is exact: real titles, real order, real selection.
`DisplayLayout.detectedGroups`, then the model's and the view's `detectedGroupRange`, say which groups are real. K stays with the window
(the session's `m_estimatedK`) until the whole list lands, as a new one would renumber the groups a badge and a duration go by.

K is what the cache has for this list under any spec, then the window's own average if it has 8 groups, then 8. Only the knob and the
estimated rows' places depend on it. What's held across the correction is the track at the viewport's top, to the pixel.

Everything that reads a group was gone through by hand for S17. A group number on its own says nothing about a track, so what needs
a real group checks `isGroupDetected:`:

| What | With an estimated group |
|---|---|
| Header row (`drawSparseHeaderRow:`) | A blank band: no text, time, badge or line |
| Art loop (`drawAlbumArtInRect:`), style 3's text | Skipped, so no look-up and no placeholder |
| Art plan (`prepareArtForDraw`, `-prepareArtForGroupRange:`) | Only the detected part of what's in reach. See `docs/ART_LOADING.md` |
| Click on a header or the art column (`mouseDown:`) | Not a group click. The normal click takes a track and ignores any other row |
| Group decorations (`prepareDecorationsForRowRange:`) | Not asked for. A badge is only asked for by a header's draw, so that goes too |
| Durations (`SimPlaylistPanelSide::pushDurations`) | `displayGroupDurations` puts the layout's at the view's numbers, 0 for an estimated one, which shows no time |
| Group column fill, style 1 (`fillGroupColumnBackgroundInRect:`) | Unchanged: it's only background |
| Probe (`probeGroupCount`, `probeEachArtRectInView:`, `draw_estimated_in_view`) | Counts and art rects are detected groups only. A draw with an estimated group in view isn't a grouped paint |

`measure_open_path.sh --estimated` holds a window up in a probe build and runs what's in this table on it, drawn and clicked: "Estimated groups, held" in `docs/OPEN_PATH_PROBE.md`.

What goes by row mapping needs no change. `Tests/EstimatedLayoutTests.mm` runs part of that over estimated groups on the real models: keyboard moves,
shift across groups, a page, drop positions and where a drop inserts, and a held click and a drop across a correction. Next to that it has P4, what the art
plan is given and a duration's number. Track decorations and their tooltips, a double-click, a right-click and anchors go by the same mapping and have no
test over an estimated group: `--estimated` looks at a track's decoration and at clicks in the app, and a tooltip, a double-click and a right-click there are
untested. A knob drag only moves the clip view, and maps where the knob is to an absolute y, so a correction landing during one
would move the knob under the mouse and the next drag event would throw the view. From S23 what detection sends back while the
knob is held waits for the live scroll's end, and is taken then with the viewport captured then: "While the knob is held" below.

Scrolled to while they're estimated (speed design 5): rows draw as they always do, with real titles, order, selection and clicks. A header
and its padding are a blank band, no text or art. Nothing detects on demand: the whole list replaces them all at once.

### What a window shows

- **Durations:** only what's known. A group the window read to both its ends has its time, the same as the full scan's, as the walk reads
  it all. An estimated one shows none. A group a walk cut at its cap (`kWindowWalkCap`) has the right text and shows no time, as what's read
  is only part of it. The whole list's landing puts in every time. That's no worse than a sync prefix was, whose last group showed a shorter
  time until then.
- **Art:** the plan reads groups from what's committed, and the store and memory answer by key. A real group's key is its first track's, the
  same in a window as in the full layout unless the group's cut. A cut group's start is at least 2,048 tracks from the target, and it asks for
  its cut track's cover until the correction. Overscan is the detected part only, so what's asked for grows when the whole list lands.
- **A group longer than the cap:** the window can't find its start, and commits it from the cut with what it read. Reads by how far a group runs
  past the window, on top of the window and its margins, on one side: 65 tracks, 64 more; 1,000, about 960 more; past 2,048, the cap. Each side
  goes by itself, and past both caps it's 4,096 tracks plus the window. At the most a prefix cost a track in the s16-t1 label (about 195 us OS-cold,
  47 on a first read of warm pages, 14 at app-cold, and 6 to 30 times less on another stretch of the library) that's about 800, 200 and 60 ms on main,
  against about 50, 12 and 3.5 for an ordinary window of 250. The report's `Sync detection: tracks read` and `queries` say what a label's did.

### While the knob is held

S23, speed design 5 and table p. A knob drag maps where the knob is to an absolute y, so a commit that changes the document's
height or the scroll position under it is thrown at the next drag event. So while the knob is held, what detection sends back
waits (`PlaylistViewportSession::takeOrWait`), and the live scroll's end takes it, in the order it came, each answer's own routine
capturing the viewport then (`liveScrollEnded`). One commit lands at the release for one answer.

- **Held** (`-[SimPlaylistKnobWatcher isKnobHeld]`, `UI/SimPlaylistPanelSide.mm`): between
  `NSScrollViewWillStartLiveScrollNotification` and `...DidEndLiveScrollNotification` for the panel's scroll view, with the left
  button down (`NSEvent.pressedMouseButtons & 1`) and the panel in a window. A gesture or a
  wheel is a live scroll too, but scrolls by deltas and has no button down, so its answers land at once. A click held in the slot,
  where AppKit makes that a live scroll, reads as held: it holds back no more than a page's scrolling. `hitPart` isn't used, as it
  stays at the last hit after tracking.
- **What waits:** every answer: a window's correction, a validation's, an edit's span off main, and a lookup of changed tracks,
  which is how a tag change reaches a span or a window read again. A waiting answer counts as still out (`workPending`, the
  background builder waits), and whatever would cancel one out cancels it waiting, so an answer from before a change never goes
  up over it: at most one job's answer and one lookup's wait.
- **What doesn't:** an edit. Every row is read from the host by its index, so the rows can't lag its list (the flush-first rule,
  S19). Its own commit and an inline span go at once, its held anchor with them, and the knob's next drag event can still move the
  view by up to the height the edit added or took away. What it starts waits. A switch, a settings change and Focus Playing Now are
  the user's and go at once; a switch drops the outgoing list's answer and stores its position from the live viewport.
- **Quit** drops what waits, as a quit drops an answer still out (table w): the position stored is the live viewport's, and the
  next launch reads the list again.
- **Hide:** a panel that leaves its window stops counting as held, and what's waiting is taken at the live scroll's end, which
  AppKit is expected to post at the mouse-up wherever the panel is. Not seen: no hand can hide a panel while dragging its knob.

The session's half is under table p and P5 in `Tests/PlaylistViewportSessionTests.mm`, and in the app under `measure_open_path.sh
--knob` (`docs/OPEN_PATH_PROBE.md`, "Knob held"), which tells the knob test it's held, as a real drag can't be made without bringing
the sandbox window to the front. The hand check of a real drag into the undetected region with a correction landing during it stays
on the list.

## Subgroup Detection Logic

The subgroup detection uses this decision tree:

```
1. Is formattedSubgroup empty?
   |
   +-- YES: Skip (ignore tracks with missing disc tags)
   |
   +-- NO: Continue to step 2

2. Is this the FIRST non-empty subgroup in this group?
   (currentSubgroup.length == 0)
   |
   +-- YES: Is this the START of a new group? (isNewGroup == true)
   |   |
   |   +-- YES: Is showFirstSubgroup enabled?
   |   |   |
   |   |   +-- YES: ADD subgroup header (e.g., "Disc 1" at album start)
   |   |   +-- NO: Don't add (user doesn't want first disc headers)
   |   |
   |   +-- NO: Don't add (this is mid-album, not album start)
   |
   +-- NO: Is the subgroup DIFFERENT from current?
       |
       +-- YES: ADD subgroup header (real disc change: Disc 1 -> Disc 2)
       +-- NO: Don't add (same disc)

3. Update currentSubgroup = formattedSubgroup (track non-empty values)
```

### Critical Rule: "First Subgroup" Only at Group Start

The key insight is that "first subgroup in group" (`currentSubgroup.length == 0`) should ONLY trigger a header when:
1. We're at the START of a new album (`isNewGroup == true`), AND
2. The "Show First Subgroup Header" setting is enabled

This prevents the scenario where:
- Album starts with tracks WITHOUT discnumber tags (tracks 1-5)
- Mid-album, track 6 has discnumber=1
- We should NOT show "Disc 1" header between tracks 5 and 6

## SubgroupDetector Helper Struct

`buildGroups` holds one of these for a detection, and it holds all of the subgroup logic:

```cpp
// SubgroupDetector.h
struct SubgroupDetector {
    std::string currentSubgroup;
    bool showFirstSubgroup;

    explicit SubgroupDetector(bool showFirst);

    // Called when entering a new album group
    void enterNewGroup();

    // Core decision logic - returns true if subgroup header should be added
    bool shouldAddSubgroup(const char* formattedSubgroup,
                           bool isNewGroup,
                           NSMutableArray<NSNumber*>* subgroupStarts,
                           NSMutableArray<NSString*>* subgroupHeaders,
                           size_t playlistIndex);
};
```

### Usage

```objc
// In buildGroups, per track:
if (isNewGroup) {
    detector.enterNewGroup();  // Clear state for new album
}
if (hasSubgroups) {
    detector.shouldAddSubgroup(cb.formatSubgroup(i), isNewGroup, subgroupStarts, subgroupHeaders, i);
}
```

## State Carried Between Chunks

A `Scan` reads in chunks, and holds the current header and the detector across them, so a chunk's end changes nothing. A range after the scan's
first passes `forceFirstNewGroup` as false:
- Disc changes that span a chunk's end are still found
- A group's first subgroup after a chunk's end is still only emitted on the group's first track

The test for it is P2, every chunk size against one pass over the list (`Tests/DetectionCoreTests.mm`).

## Cache Rebuild Chain

After a commit the view's caches are rebuilt **IN THIS ORDER**, all in one place:

```
1. deriveDisplayLayout (GroupLayout.mm), in the panel's LayoutSink::push
   - Filters single subgroups, if set
   - Calculates how many subgroups are in each group, used for row count calculations
   - Calculates groupPaddingRows, which depend on track count per group
   - Adds estimated groups around a window

2. -[SimPlaylistView applyDisplayLayout:], which sets the above on the model and runs 3 and 4

3. -[PlaylistLayoutModel rebuildPaddingCache]
   - totalPaddingRowsCached and the cumulative padding before each group

4. -[PlaylistLayoutModel rebuildSubgroupRowCache] (MUST BE LAST)
   - The header row of each group, and of each subgroup with each group's first subgroup, in one pass
   - Reads the cumulative padding: it MUST come after rebuildPaddingCache
```

The order once went wrong (December 2025): with the subgroup rows worked out before the padding, subgroup headers showed at the
wrong rows, off by the old or no padding, so sometimes right by accident. The rebuilds now run only inside
`applyDisplayLayout:`, and a setter that feeds the group header rows drops them, so they're built again on the next query.

## Cancellation

A job takes a token from `DetectionTokens` (`DetectionCore.h`), and a new one cancels the one before it:

```cpp
// Main, in detectAsync:
const Cancelled cancelled = m_tokens.cancelledFor(m_tokens.begin());

// Before each chunk's read, and once more on main before Done:
if (cancelled()) return;  // Stale, or the host is going down
```

This ensures that if user switches playlists rapidly, old detections are discarded. A cancelled job never calls its `Done`.

## Known Issues to Watch For

### Issue 1: Inconsistent Metadata
Albums where some tracks have discnumber and others don't can cause unexpected behavior.

**Expected:** No disc headers for albums without consistent discnumber metadata.

### Issue 2: Subgroup Pattern Format
- `[Disc %discnumber%]` - With brackets: returns empty if tag missing (CORRECT)
- `Disc %discnumber%` - Without brackets: returns "Disc " if tag missing (WRONG)

### Issue 3: State Initialization
`SubgroupDetector` starts with currentSubgroup empty, and `buildGroups` and the detector then:
1. Clear currentSubgroup when entering new group
2. Only update currentSubgroup when formattedSubgroup is non-empty

### Issue 4: Cache Consistency
A layout reaches the view whole, through `applyDisplayLayout:`, which runs `rebuildPaddingCache` and then `rebuildSubgroupRowCache`. Anything that
changes the view's subgroup or padding arrays has to come through there.

## Testing Checklist

- [ ] Album with NO discnumber tags: Should show NO disc headers
- [ ] Album with discnumber=1 on ALL tracks: Should show "Disc 1" only at album start (if showFirstSubgroup=YES)
- [ ] Album with Disc 1 + Disc 2: Should show both headers
- [ ] Album with PARTIAL discnumber (some tracks tagged, some not): Should NOT show mid-album headers
- [ ] Large playlist scrolling: No UI freeze
- [ ] Switching playlists: Scroll position preserved
- [ ] Settings change: Groups re-detected correctly
