# Large list rendering

How SimPlaylist shows a playlist of tens of thousands of tracks: the row model and the draw, where a list lands when it
opens, what's read on main and what off it, how edits and detection's answers reach the screen without moving it, and what
is kept between opens. This describes the code as it is; how it got here is in `docs/DEVLOG.md`.

Elsewhere:

- `docs/GROUP_SUBGROUP_DETECTION.md`: detection itself, its paths and reads, estimated groups, subgroups, the background
  builder's rules and costs, the knob.
- `docs/ART_LOADING.md` and `docs/ART_STORE.md`: covers, from a draw to the local store and the network.
- `docs/OPEN_PATH_PROBE.md`: the probe and the timing matrix every number here comes from.
- `docs/VIEW_BOUNDARY.md`: what the view asks of its data source and tells its delegate, the frame and the viewport API in
  full, and the list operations behind it.
- `docs/V2_PLAN.md`, section 3.1: the targets. `docs/DEVLOG.md`, "Phase 3 before and after (S29)": the numbers against them.

## Where the code is

| File | What it does |
|---|---|
| `Core/PlaylistViewportSession.{h,mm}` | A panel's list: which playlist is up, its groups, where the viewport lands. Opens, commits, re-anchors, applies edits, holds answers while the knob is held. No SDK, main thread, tested with fakes in `Tests/PlaylistViewportSessionTests.mm` |
| `Core/GroupLayout.{h,mm}` | `GroupLayout`, the groups as detection found them, which is what's compared and cached; `DisplayLayout`, what the view shows of it under the current settings, estimated groups added |
| `Core/PlaylistLayoutModel.{h,mm}` | Row and pixel arithmetic over the sparse model |
| `UI/SimPlaylistView.mm` | The drawing, over a `PlaylistLayoutModel`; the only writer of its own frame, with its watch on the clip; the viewport by playlist index. No SDK |
| `UI/SimPlaylistController.mm` | The panel. Owns the session, the panel side and the knob watcher, and everything they hold |
| `UI/SimPlaylistPanelSide.{h,mm}` | `SimPlaylistPanelSide`, the session's `ViewportProbe` through the view's scroll and anchor methods, and the Mac's part of `core/simplaylist/PanelSide.h`, which is its `LayoutSink` and `PanelHooks` (the layout pushes, rows, the host's selection, focus and playing row, in order); `SimPlaylistKnobWatcher`, the live scroll and whether the knob is held. Moved from the controller in BX1 |
| `UI/SimPlaylistRowProvider.{h,mm}` | What the rows show that the view doesn't hold: covers and the art plan, decorations, column values. The view's data source (`SimPlaylistViewDataSource`); the controller is its delegate |
| `Core/DetectionCore.{h,mm}`, `Integration/GroupDetectionService.{h,mm}` | Detection, as `LayoutDetector`, reading through `metadb_v2` |
| `Core/GroupCacheStore.{h,mm}` over `core/simplaylist/CachedLayouts` and `LayoutFile`, `Integration/LayoutCache.{h,mm}` | Layout files, the in-memory LRU over them, the metadb epoch and the dirty marks |
| `Core/PlaylistChangeFlush.h`, `Core/PlaylistDelta.{h,mm}`, `Integration/PlaylistCallbacks.mm` | The host's callbacks, coalesced into one flush a turn, and what a flush does to a layout |
| `Integration/SdkPlaylistHost.{h,mm}` | `PlaylistHost` on `playlist_manager_v5`: GUIDs, track lists taken whole or patched |
| `Integration/BackgroundLayoutBuilder.{h,mm}`, `Core/BackgroundBuildPolicy.h` | Layout files for playlists that have none, after launch |
| `Integration/ConfigAnchorStore.{h,mm}`, `Core/ScrollAnchorCodec.{h,mm}` | Saved scroll positions, `scroll_anchor.g.<GUID>`: a track index and a pixel offset |

Each panel has its own session, detector and view. The layout store, the epoch and the marks are one per process.

## Rows: a sparse model

The view is a custom `NSView` that draws its own rows in `drawRect:`, not an `NSTableView`. Nothing is kept per row: the
model holds arrays per group and per subgroup, so storage is O(groups), and a row's kind, track and position are worked out
when asked.

- **Inputs** (`DisplayLayout`, through `-applyDisplayLayout:`): the item count, group starts, padding rows per group (so a
  short album is as tall as its art), subgroup starts and headers, subgroups per group, which groups are detected, the header
  style, row height and header height.
- **Rows.** A group header (`headerHeight`; style 3 has none), then per group its subgroup headers, tracks and padding rows,
  all `rowHeight`. Rows = items + groups (not in style 3) + subgroups + padding.
- **Mapping** (`PlaylistLayoutModel.mm`). The header row of each group and of each subgroup is worked out in one pass when a
  layout is applied (`rebuildSubgroupRowCache`), with the cumulative padding before each group (`rebuildPaddingCache`, which
  has to run first). A group for a row is a binary search over the header rows, and a row's track is arithmetic inside its
  group. A row's y is `row * rowHeight` plus `(headerHeight - rowHeight)` for each header above it, so `rowAtPoint:` is a
  binary search over rows whose every probe is a search over groups: O(log rows x log groups). The total height is O(1).
- **Preconditions** (`PlaylistLayoutModel.h`): group starts begin at 0 and rise strictly, subgroup starts rise, the parallel
  arrays match. Detection, `applyDelta` and `deriveDisplayLayout` produce only layouts that meet them, estimated groups
  included; `decodeGroupCache` refuses a file that doesn't.
- **A push** is `deriveDisplayLayout`, the two cache rebuilds and `-reloadData`, once per commit: 1.5 to 2.1 ms at 50k in the
  edits trial, about half of it the model's caches (`p3x-tip-edits`, "On main, by part").
- **No Fenwick or segment tree.** Heights are fixed per row kind, so a y is arithmetic on a count of headers, not a prefix sum
  over arbitrary heights. A change of groups replaces the layout and rebuilds the O(groups) caches, about 1 ms at 50k, which
  is less than keeping a tree in step would save.

## Drawing

`-drawRect:` fills the background (not for glass), runs the art plan (`-prepareArtForDraw`, before any cover is looked up),
then draws the rows the dirty rect covers, found with `rowAtPoint:` at its top and bottom. A scroll's dirty rect is the
newly exposed strip. A draw that stays inside the group column draws only what's there: style 1's header text and the art,
not every cell. Row decorations are asked for over the visible rows and 32 each way. After the groups change, the next draw
covers the whole visible rect, as copy-on-scroll may have copied pixels from before. Column text is formatted from the
metadb as a row is drawn, into an `NSCache`.

The view is layer-backed (`wantsLayer`, `NSViewLayerContentsRedrawOnSetNeedsDisplay`, `drawsAsynchronously`). The layer keeps
what it drew, so a list scrolled away and back redraws nothing unless something marked it: the art column outside the view
is marked so a cover that came in meanwhile shows on return (`docs/ART_LOADING.md`, "What comes back into view").

An estimated group's header and padding draw as a blank band, with no text, time, art, badge or decoration; its tracks draw
as any others. `docs/GROUP_SUBGROUP_DETECTION.md`, "Estimated Groups", has the table.

## The frame and the viewport

**The view sizes its own document, and nothing else does** (M14, B1a). `-updateDocumentSize` takes the content's size, floored
at what the clip shows so a short list still takes clicks and drops in the whole panel, and sets it and asks for a redraw only
if it changed. It runs from `-reloadData` (so once per push, at the end of `-applyDisplayLayout:`), from the setters of the
width inputs (columns, group column width, decoration gutter), from the columns controller's refit when the fit changes nothing,
and from the view's watch on its clip's frame, on from the moment it becomes the scroll view's document. That watch sends a new
clip width to the delegate first, which fits the stretch columns to it, then sizes, a change in height alone included, then
marks the art column outside the view. The controller observes only the clip's bounds (the header bar's offset, the art marks,
the builder's activity note) and the live scroll, for the knob; it doesn't size the view or watch the clip's frame. A resize is
one `frame_cb` span.

**The session places and reads the viewport through the view** (B1b), by playlist index: `-anchorIndex:offset:` is
`capture()`, `-scrollToPlaylistIndex:pixelOffset:` is `apply()`, `-scrollPlaylistIndexToCenter:` is `center()`,
`-offsetOfPlaylistIndex:offset:` is `offsetOf()` for a correction's drift, and `viewportHeight` is the window's reach.
`-scrollViewportToY:` sets the top exactly, clamped to the document, where `-scrollRectToVisible:` would scroll as little as it
can and let a restored anchor land at the bottom edge. The reads are BOOL with out-parameters, so the session's types stay out
of the view's header; `SimPlaylistPanelSide` turns them into the `std::optional`s `ViewportProbe` returns. `docs/VIEW_BOUNDARY.md`
has both in full.

## Opening a playlist

`PlaylistViewportSession::open` is the one routine for a first load, a switch, a set change that makes another playlist
active, a grouping change, and a refresh that can't build on what's up. Where the list lands is decided before detection
starts, so the order answers come in can't change it, and every path lands before the first draw.

```
open
  the outgoing list: its anchor if the viewport is a position, its position saved, its layout saved off main if it
                     changed, its track list kept (E1, the last 4)
  cancel whatever is out
  the anchor: what's held for this playlist, else its stored row
  grouped, a switch: the store, by GUID, spec key and item count
      clean hit  -> up as it is, landed. Nothing read
      other hit  -> list taken, fingerprint checked, up, landed, validated off main
      miss       -> a window
  grouped, the same playlist, same count and spec, the whole list up -> kept, validated off main
  grouped, otherwise                                                   -> a window
  ungrouped                                                            -> flat rows, landed
  then: selection, focus and playing row from the host, reload; a panel with no window yet runs once more next turn
```

### Where it lands

`restoreIntentFor`: a Focus Playing Now center, else the saved anchor (track and pixel offset), else the host's focus, else the
first track. Clamped to what the list has now. The session holds an anchor per playlist, pixel-exact, so a switch away and
back lands on the same pixels; the stored row only seeds a playlist the session hasn't held yet. The viewport counts as a
position (`established`) only once its restore has run, so a viewport before that is never taken as an anchor.

### A hit

A layout file or the store's memory has this spec and item count.

- **Clean** (S21): in memory, put at the metadb epoch that's current, and nothing has marked the playlist since the list its put
  went by was taken. It goes up as it is: no list taken, no fingerprint, no validation. If the list kept from when the panel
  left it is still the playlist's, it's taken back, so the first edit patches it.
- **Any other** (read from its file this session, marked since, or put at another epoch): the list is taken, the fingerprint
  checked against it, and the layout goes up with its durations and lands; validation reads the whole list off main and
  replaces it only if the groups differ. A fingerprint that doesn't match is a miss.

At app-cold the file's parse is 0.4 ms at 10k and 2.6 ms at 50k and its fingerprint 0.3 and 1.3 ms; on a first visit, validation
off main takes 8.5 and 130 ms (`p3x-tip-edits`).

### A miss: anchor first

1. **The window**, read on main with `queryMulti` (`detectWindowNow`): 64 tracks before the landing track (`kWindowTracksBefore`),
   `max(2 x viewport, screen height, 1,200 pt) / rowHeight` after it (`windowTracksAfter`; a first load has the placeholder's 300
   pt frame), then out to whole groups, walking on in doubling steps up to 2,048 tracks each side (`kWindowWalkCap`). In the
   exit run that was 126 to 265 tracks in one query: 0.4 to 3.4 ms app-cold, 27 ms on a first visit to tracks nothing had read,
   up to 21 ms OS-cold, and 60 ms OS-cold on one saved playlist whose metadb pages were cold (`p3x-tip-full`, Sync detection).
   The cost doesn't depend on the list's length or how deep the anchor is.
2. **Estimated groups** around it, one every K tracks: K from this list's last layout under any spec, else the window's average
   if it has 8 groups, else 8, within 2 to 64. Row mapping over them is exact, so selection, clicks, keys and drops go to real
   tracks. K stays with the window until it's corrected.
3. **Land** there before the first draw, push the durations of the groups read whole, draw.
4. **The whole list off main** (`Path::Continuation`, `queryMultiParallel` 2,048 tracks at a time). When it lands
   (`continuationDidFinish`) the viewport is captured against the estimated layout, the full one applied, the anchor applied
   again, the layout and position stored, the durations pushed. If the window was the whole list, a validation runs instead,
   for the fingerprint a file needs.

A miss is a list's first open with no file: the background builder (below) makes files for the rest.

### A revisit

The store's memory holds 8 layouts or about 64 MB, shared by every panel, and the session holds each playlist's anchor and the
lists of the last 4 it left. A switch back to a list nothing has touched is a clean hit: 10.6 to 13.7 ms to grouped paint, and
full detection 1.5 to 3.5 ms, as nothing is read (`p3x-tip-full`, revisit).

### The first frame

Every path applies its landing before the first draw, by the frame the panel has. A panel with no window yet, at a cold start,
still has the placeholder's frame, so it lands once more on the next turn by its real one (`openNeedsSecondRun`). That panel's
first draw comes before the second run, so with an anchor near the end, or a focus and no anchor, its first frame isn't always
where it stays. No art is asked for until the restore has run (`restorePending`), so nothing is fetched for rows passed
through.

## Commit and re-anchor

`applyRawLayout` is the one way the groups change: the raw layout becomes the model of record, and `LayoutSink::push` derives
what the settings make of it and applies it to the view, once, with the frame right when it returns.

Every correction captures the first track in view and its pixel offset before it applies, and applies that anchor after:
a continuation, a validation that found other groups, an edit's span off main, and a span read on main in answer to a lookup
of changed tracks. What's in view stays to the pixel; what's above it and the scroller's knob move. Each correction's drift is
counted (`markDrift`, the probe's `anchor_drift`), and was 0.00 px in every switch column of the exit run.

A settings change captures the anchor before anything moves (`beginSettingsChange`). A display setting derives again from the
raw layout with no detection and applies the anchor; a grouping change opens the list again landing on it
(`endSettingsChange`).

## Updates: coalesced, then incremental

**Coalesced** (S19). The host's item callbacks and `on_changed_sorted` turn their masks and orders into ranges inside the
callback, while they're good, and note them in `PlaylistChangeFlush`. The first note arms one hop to main, and every note until
it runs joins it, so a turn's events reach every panel as one `PlaylistChanges`. The accumulator merges edits of one kind;
over 32 edits, a reorder spanning more than a quarter of the list, or a list emptied and then added to is `replaceAll`.

**Flush first.** Every other host event's handler, every detection answer's hop to main and every lookup's answer takes what's
waiting first (`flushPendingNow`), so nothing reads rows from before an edit the host has already made, and an answer about
the list before an edit never goes up over it.

**Incremental** (S20, `planRefresh`). The track at the top of the view is moved through the edits first (`translateIndex`): it
stays when tracks come or go above it, and a removed one gives its next survivor at the same offset.

| What's up | The flush | What happens |
|---|---|---|
| The whole list | Edits `applyDelta` can shift | The span they touched is read: on main within 256 tracks (`kInlineSpanTracks`, by `spanReadBound`), otherwise off main with the shifted layout up meanwhile |
| A window | Edits a track or more clear of it | It moves as a whole, and its correction starts again |
| A window | An edit in it or next to it | Read again where it lands |
| Any | `replaceAll`, counts that don't follow | Opened again at the held anchor: a window if the count changed, the groups kept and validated if not |
| None, or no grouping | Any | Flat rows |

- **The track list is patched** (E1): the list for the next read is made from the one held, moving what's kept and taking from
  the host only what the edits put in or changed (`trackPatchFor`, `SdkPlaylistHost::snapshotPatched`). It's checked against the
  host at up to 96 places first (`patchCheckPlaces`), and any mismatch takes the whole list.
- **Changed tracks** from `on_changed_sorted` are looked for off main on a queue of their own (`findTracksAsync`), so a note about
  tracks the list hasn't got costs nothing on main and cancels nothing. One lookup out per panel; what comes meanwhile waits
  as one set, which each flush's tracks are merged into in place. Tracks found are read in a span, or a window is read again
  if they're in it.
- **A shifted layout is never cached** while its span is out, nor groups a same-count refresh kept up for validation.
- **Measured** (`p3x-tip-edits`): one track added, removed or tag-updated is 1.0 to 1.6 ms on main at 10k and 2.4 to 3.9 ms at
  50k, patched in every sample, with no whole-list read. A full replace (one clear-and-add) has the visible region grouped 12.3
  and 14.1 ms after the edit and the whole list 34.4 and 24.5 ms after, with nothing moved.
- **Not yet:** a replace that keeps the count, such as a sort, goes the validate path and shows the old headers until validation
  ends.

## While the knob is held

A knob drag maps where the knob is to an absolute y, so a commit that changed the document under it would throw the view at the
next drag event. While it's held (live scroll, left button down, panel in a window) every detection and lookup answer waits
(`takeOrWait`) and is taken at the live scroll's end, flush first, each capturing the viewport then. A 0.1 s timer watches for a
release whose end never comes. Edits, switches, settings changes and Focus Playing Now go at once. Details:
`docs/GROUP_SUBGROUP_DETECTION.md`, "While the knob is held".

## The layout file store

`<profile>/simplaylist_layout/<GUID>.json`, one per playlist (`LayoutFile.h`): JSON version 2 with the spec key, item
count, fingerprint, group starts, headers and durations, subgroup starts and headers. Raw arrays only: no padding, no
hideSingle, no positions, so a display setting never makes a file stale. Anything wrong with a file is a miss, and the codec is
fuzzed under the sanitizers.

- **Limits** (`GroupCacheStore::Limits`): 8 entries or about 64 MB in memory; no file over 32 MB (that playlist always detects);
  a file over 8 MB isn't decoded on main, so it's a miss (about 95,000 groups); 128 MB for the folder, which the sweep cuts
  oldest first. Built files are dated 1970, so they go first.
- **Reads** are on main, where a file costs less than a hop. **Writes** go in order on one serial queue at utility QoS: a
  playlist's first full layout at once, so a crash keeps it; later ones at a switch away, an eviction or quit. One that
  matches what's stored writes nothing and only stamps its epoch.
- **Fingerprint** (`layoutFingerprint`): FNV-1a over the item count and the location of each group's first track, sampled down to
  4,096 groups. It catches adds, removals and most reorders made while the list wasn't watched, not a tag edit, which
  validation finds.
- **Freshness** (S21, `GroupCacheStore::Freshness`). The metadb epoch (`LayoutCache.h`) moves on every `on_changed_sorted`. Every
  item event on any playlist marks it, from the set callback, with a sequence over all playlists. A put stamps the entry with
  the epoch its read was asked at and clears marks up to the sequence when its list was taken. A lookup is clean only for an
  entry in memory, put at the current epoch, with no mark since. A file is never clean, so the first open of each list in a
  session takes the list, checks the fingerprint and validates.
- **What a clean switch back can miss:** a title-format result that changes with no `on_changed_sorted` (a component's field that
  doesn't call `dispatch_refresh`). The next epoch move or the next launch catches it. DEVLOG, "Dirty marks and epoch (S21)".
- **An edit the panel never heard** (FX5): one made to the playlist on screen while the host had another active, when it switched
  back before the panel's switch handler ran, is noted by nobody but marked. The session keeps the mark sequence of the last time
  it heard every change to its playlist (`m_heardMarks`: at an open, and at each flush of item events), and the switch or
  set-change handler that finds that playlist still active opens it again as a refresh if it was marked since. With an edit the
  panel did hear after the unheard one and before the handler, the marks can't tell them apart, and only the host's check of a
  patched list at up to 96 places stands between that edit and the list held.
- **Sweep:** once a session, 30 s after the first open, the files and anchor rows of playlists that no longer exist go, and not
  at all if the host lists none. `flushLayoutCacheForQuit` writes what's unsaved at quit, waiting up to 0.3 s for the queue.

## The background builder

After launch, `BackgroundLayoutBuilder` makes a layout file for each playlist that has none, one at a time, so its first open is
a hit with every album in place. It starts 10 s after the first open once the panels are idle, skips lists of 512 tracks or
fewer or over 100,000, reads with `queryMulti` 64 tracks at a time on a utility-QoS queue, sleeps between chunks, pauses while
anything is opened, scrolled or played, and stops at 64 MB of files. Measured with 64-track chunks (D121): a pass over 143,551
tracks in 104.6 s on a fresh copy and 36.8 s warm, 6.5 to 6.9 ms on main in all; an open during a chunk had its first paint 4.2
ms later (13.0 against 8.8). The rules and the rest of the costs: `docs/GROUP_SUBGROUP_DETECTION.md`, "Background Builder".

## Where art fits

Art isn't part of opening a list. A draw asks for the detected groups in view and a screen each way (`-prepareArtForGroupRange:`),
only once the restore has run; the local store answers covers seen before, and only the rest go to the host's art manager
and the network. Visible art on a first visit is 24 to 38 ms from the store, and anything from 0.65 to 5.7 s for a cover never
stored, over a network share (exit run). An answer redraws the art column only. `docs/ART_LOADING.md` and `docs/ART_STORE.md`.

## Threads

| Where | What |
|---|---|
| Main | The open, the window, spans within 256 tracks, every commit, store lookups and file reads, drawing |
| The panel's detection queue, serial, user-initiated | Continuations, validations, long spans: one job at a time, a new one cancelling the last, each reading through `queryMultiParallel`, which fans out over the host's threads |
| The panel's changed-tracks queue, serial, user-initiated | Lookups of changed tracks |
| The store's queue, serial, utility | Layout file writes and the sweep's deletes |
| The builder's queue, serial, utility | Background builds, `queryMulti` on that one thread |

A job's answer comes back to main on a hop that flushes first and checks its token again. A worker that throws is logged by
its guard, and the same hop brings a failure instead (`LayoutDetector::Failed`): the panel lets go of the job or lookup, keeps
what's up and what it still has to read, and the next edit, lookup or open reads that; nothing is retried from the failure,
and it's never taken as an empty answer. At quit, `on_quit` closes the
shutdown gate; a worker looks at it between chunks and leaves, holding the host's handles in its place in the gate until then.
