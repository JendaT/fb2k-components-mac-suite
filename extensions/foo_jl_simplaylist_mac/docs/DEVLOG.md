# foo_simplaylist_mac Development Log

## 2024-12-22: Phase 1 Implementation Complete

### Initial Implementation
Created core files for Phase 1 (flat list view):
- `src/fb2k_sdk.h` - SDK include wrapper
- `src/Prefix.pch` - Precompiled header
- `src/Core/GroupNode.h/.mm` - Node model for tracks/groups
- `src/Core/ColumnDefinition.h/.mm` - Column configuration
- `src/Core/TitleFormatHelper.h/.cpp` - Title formatting cache
- `src/Core/ConfigHelper.h` - Configuration persistence
- `src/UI/SimPlaylistView.h/.mm` - Custom NSView with virtual scrolling
- `src/UI/SimPlaylistController.h/.mm` - View controller
- `src/Integration/PlaylistCallbacks.h/.mm` - SDK callback handling
- `src/Integration/Main.mm` - Component registration

### Build Scripts
Created standard build script set matching foo_wave_seekbar_mac:
- `Scripts/generate_xcode_project.rb` - Pure Ruby pbxproj generator
- `Scripts/build.sh` - Build with options
- `Scripts/install.sh` - Install to foobar2000
- `Scripts/clean.sh` - Clean build artifacts
- `Scripts/test_install.sh` - One-command test workflow

### Bug: Segmentation Fault on Component Load

**Symptom**: foobar2000 crashed with segfault immediately after "Pre component load" message.

**Diagnosis**:
1. Temporarily moved `foo_simplaylist` out of user-components
2. foobar2000 loaded successfully without it
3. Confirmed crash was caused by our component

**Root Cause**: Static initialization of `playlist_callback_single_impl_base`

The original code had:
```cpp
static simplaylist_playlist_callback g_playlist_callback;
```

This creates a global static object whose constructor runs during dylib load, BEFORE the foobar2000 SDK is initialized. The `playlist_callback_single_impl_base` constructor tries to register with the playlist manager, which doesn't exist yet.

**Fix**: Defer callback creation to `initquit::on_init()`:

```cpp
// Pointer - created in on_init, destroyed in on_quit
static simplaylist_playlist_callback* g_playlist_callback = nullptr;

void SimPlaylistCallbackManager::initCallbacks() {
    if (!g_playlist_callback) {
        g_playlist_callback = new simplaylist_playlist_callback();
    }
}

void SimPlaylistCallbackManager::shutdownCallbacks() {
    delete g_playlist_callback;
    g_playlist_callback = nullptr;
}
```

Then in Main.mm:
```cpp
void on_init() override {
    SimPlaylistCallbackManager::instance().initCallbacks();
}

void on_quit() override {
    SimPlaylistCallbackManager::instance().shutdownCallbacks();
}
```

**Key Lesson**: Never create SDK-dependent objects as static globals. Use:
1. `FB2K_SERVICE_FACTORY` for services (handles timing correctly)
2. Pointer + `initquit::on_init()` for other objects that need SDK access

### Other Compile Fixes Applied

1. **service_ptr_t boolean check**: Use `.is_valid()` not implicit conversion
   ```cpp
   // Wrong: if (store)
   // Right: if (store.is_valid())
   ```

2. **ui_element_mac interface**: macOS uses different API than Windows
   - Methods: `instantiate()`, `match_name()`, `get_name()`, `get_guid()`
   - NOT: `get_view()`, `set_configuration()`

3. **Block capture of bit_array_bittable**: Collect to NSArray first
   ```objc
   // Blocks capture by value, making bit_array_bittable const
   NSMutableArray<NSNumber *> *indices = [NSMutableArray array];
   [view.selectedIndices enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
       [indices addObject:@(idx)];
   }];
   for (NSNumber *num in indices) {
       mask.set([num unsignedLongValue], true);
   }
   ```

### Status
- Component builds successfully
- Component loads without crash (4 services registered)
- Ready for UI testing

---

## 2024-12-22: Phase 2 Implementation - Grouping

### Phase 1 Fixes
Before implementing Phase 2, fixed issues from Phase 1 testing:

1. **Column loading from ConfigHelper**: Modified `ColumnDefinition.mm` to parse
   columns from `getDefaultColumnsJSON()` instead of hardcoded values.

2. **Font sizes**: Updated from 11pt to 13pt for tracks (standard list size),
   13pt bold for headers, 12pt medium for subgroups.

3. **Row heights**: Increased from 20px to 22px to accommodate larger font.

4. **Group column width**: Set to 0 until Phase 3 (album art) is implemented.

### New Files
- `src/Core/GroupPreset.h/.mm` - Group preset model with JSON parsing

### Grouping Implementation
Updated `SimPlaylistController::rebuildFromPlaylist` to:
1. Load active group preset from `GroupPreset::defaultPresets`
2. Compile header pattern and subgroup patterns via TitleFormatHelper
3. Create header nodes when header value changes between tracks
4. Create subgroup nodes when subgroup value changes
5. Apply proper indent levels (0 for flat, 1 for grouped, 2 for subgrouped)
6. Map row indices to playlist indices for selection/focus sync

### Group Preset Structure (from ConfigHelper JSON)
```json
{
  "presets": [{
    "name": "Artist - album / cover",
    "sorting_pattern": "%path_sort%",
    "header": {
      "pattern": "[%album artist% - ]['['%date%']' ][%album%]",
      "display": "text"
    },
    "group_column": {
      "pattern": "[%album%]",
      "display": "front"
    },
    "subgroups": [{
      "pattern": "[Disc %discnumber%]",
      "display": "text"
    }]
  }]
}
```

### Status
- Grouping engine implemented
- Header and subgroup nodes created based on titleformat patterns
- Track indentation based on group depth
- Ready for Phase 3 (album art) or Phase 4 (column headers)

## 2026-07-11: Scroll-Fill Benchmark Baseline (P4 Part A gate)

### Purpose
P4 Part A (decorator provider API) acceptance gate: SimPlaylist rendering
benchmarks must be unchanged with zero providers registered. This entry
records the pre-change baseline.

### Harness
`Tests/ScrollFillBenchmark.mm` via `Scripts/run_benchmark.sh` (standalone
clang, -O2, Foundation only). Simulates the drawSparseModelInRect /
drawSparseRow query sequence against PlaylistLayoutModel while scrolling a
5,000-track playlist (250 groups of 20, 63 subgroups, 0-2 padding rows per
group) end to end, 66 px per frame, 7 passes, min/median reported.
AppKit drawing is excluded (headless); this measures the model-side fill
path the decorator integration hooks into.

### Baseline (this machine, Release-equivalent -O2, 2026-07-11)
Two runs, min-of-7-passes each:

| Metric | Run 1 | Run 2 |
|--------|-------|-------|
| fill_pass_min_us | 1613137 | 1590470 |
| fill_pass_median_us | 1628075 | 1633047 |
| fill_frame_min_us | 864.95 | 852.80 |
| fill_row_min_us | 23.424 | 23.095 |
| reload_us | 20.5 | 21.4 |

Run-to-run variance ~1.5%, pass-to-pass ~3%. Post-change comparison must be
within this noise band with zero providers registered. Checksum 4419639474
(must stay identical — guards against accidental behavior change).

## 2026-07-11: P4 Part A Verification (zero-provider gate PASSED)

Post-integration benchmark, same machine and harness as the baseline above.
Zero-provider case (simulateFrame) is byte-identical code; a decorated-path
case (steady-state DecorationStore lookups, 200/5000 rows decorated) was
added alongside it.

| Metric | Baseline r1 | Baseline r2 | Post r1 | Post r2 |
|--------|------------|-------------|---------|---------|
| fill_frame_min_us | 864.95 | 852.80 | 853.53 | 856.56 |
| fill_row_min_us | 23.424 | 23.095 | 23.115 | 23.197 |
| reload_us | 20.5 | 21.4 | 20.6 | 19.8 |

Checksum 4419639474 identical across all runs. Post-change numbers sit
inside the baseline noise band (~1.5%): gate PASSED. Decorated-path
overhead measured at -0.27% / -1.50% (i.e. below noise; the per-row store
lookup is two hash probes).

Residual zero-provider cost not covered by the harness: one BOOL branch per
drawRect (prepare skip), one per row (decoration fetch skip), one per group
header (badge skip), and +0 pt gutter offsets. No allocations, no delegate
calls, no cache work on the zero-provider path (verified by inspection;
see drawSparseModelInRect / drawSparseRow guards).

Unit tests: all suites pass incl. new DecorationStoreTests (29 checks).
Release build: BUILD SUCCEEDED; dummy provider symbols absent from the
release binary (nm check), present in debug.

## 2026-11-06: Host behaviour from the sandbox probes

From two sandbox launches on foobar2000 2.26 preview, with the smoke and probes
trials (docs/OPEN_PATH_PROBE.md). No playback. The edits were to one playlist
the trial created. `# probe` lines are written at once and ring events later, so
order an events file by its timestamps, not by line.

### Startup order (D19)

`comp_loaded`, `init_stage` 10, 20, 30, `on_init`, `init_stage` 40, `instantiate`,
`load_view`. So `on_init` falls between stages 30 and 40, and the panel is
created only after all of them.

### Ensure-visible (L13)

- The host fires it at startup: one event on the active playlist, about 100 ms
  after `load_view` ended.
- It doesn't fire on a playlist switch, either way. A direct
  `playlist_ensure_visible` did fire it, so the watcher was working.
- Per track isn't covered, because the sandbox allows no playback.

Subscribing would move the viewport away from the restored anchor, so per D23
it stays unsubscribed, and the dead override and its handlers are deleted.

### Undo looks like a replacement (M4)

- Every `playlist_undo_restore` fires `on_items_removing` with new count 0,
  `on_items_removed`, then `on_items_added` at base 0, whatever the undone edit
  was. Undoing a plain remove of two items out of five fires
  `removing old=3 new=0`, `removed`, `added base=0 count=5`.
- That is the clear-then-add a Finder open produces. With Finder-open mode 1 or 2
  on, Cmd+Z ran the override, which unwinds another undo step and appends or sends
  tracks. This predates M4. Default mode 0 isn't affected.
- `playlist_redo_restore` fires the same three events.

The detector now also rejects when redo is available before the clear or after
the add. The second launch (`probes-2`) logged redo at the points the detector
reads it, through direct calls to the playlist manager:

| Sequence | Redo at `removing` | Redo at `added` | Detector |
|---|---|---|---|
| Clear, add, with nothing undone | 0 | 0 | fires |
| Backup, clear, add | 0 | 0 | fires |
| Undo | 1 | 1 | rejects |
| Redo, of the last point | 1 | 1 | rejects |
| Undo of a plain remove | 1 | 1 | rejects |
| Backup, clear, add, right after an undo | 0 | 0 | fires |
| Clear, add, right after an undo | 1 | 1 | rejects |

- The host makes the redo point before an undo's events and uses it up after a
  redo's: redo reads 1 inside both, and 0 once that redo has returned.
- `playlist_undo_backup` resets redo. A clear and an add don't.

Still untested: a real Finder open, including whether the host calls
`playlist_undo_backup` first. If it doesn't, an open right after any undo keeps
the plain replacement, as in the last row. That counts the override's own restore
in modes 1 and 2, and it's a safe failure: the override doesn't run, and the
replacement stands.

### Search command (M8)

`standard_commands::main_playlist_search` resolves but is reported disabled, and
running it returned true and opened no window. So Cmd+F stays on the title walk,
and the GUID isn't added. The app was in the background in this launch
(`app_active=0`), which may affect the disabled flag.

## 2026-11-06: Open-path baseline

The numbers V2_PLAN's speed work starts from, before the load path changes. From the
timing matrix in docs/OPEN_PATH_PROBE.md: 54 launches of a Release build with the
probe, on foobar2000 2.26 preview, in a throwaway clone of a real profile, with 3
samples per row. Median ms.

### How to read it

- **Rows:** `10k` and `50k` are concatenated real playlists (1,011 and 6,877 groups).
  `none`, `mid` and `deep` are the saved position: none, track 2,249, and track 8,000
  or 40,000, past the 5,000 limit of the synchronous prefix. `p4` (8,557 tracks, at
  6,320), `p2` (9,699, at 2,249) and `cached` (1,968, at 775) are real playlists at
  their saved positions. Only `cached` hits the group cache; every other row misses it,
  because of the 500-group cap.
- **Group durations are on** in this profile (`show_group_duration`). A user with them
  off has no durations column.
- **Cold (D10, D28):** counted from `loadView`, with launch to `loadView` beside it.
  Two consecutive launches on one run copy: OS-cold is the first launch on a fresh
  clone, as near to a boot as testing without `purge` gets; app-cold is a foobar2000
  restart with a warm OS cache, and is what V2_PLAN §3.1's target is judged on.
- **First visit** and **revisit** are switch-ins, counted from `switch_req`, both from
  the app-cold launch. A first visit is the first time this panel sees that playlist in
  the process. Read the 10k column with care: every track of the 10k fixture is also in
  the 50k one, so its first visit comes after the 50k cold trial, whose durations walk
  has touched them all. Its low numbers say that, not that a true first visit is fast.
  50k's first visit, after a 10k cold trial, is the one to go by.
- **First paint:** end of the first draw after this rebuild. **Grouped paint:** the
  first one at the anchor with its row inside the detected range. **Full detection:**
  `groups_complete`.
- **Cold rows stop at the host's own switch.** In this setup the host honours the
  config's active index for the first rebuild, then switches to the playlist it
  remembers (D46). That can't happen in daily use, where the two agree. So a cold
  column measures up to that switch: `n/a` means the switch came first, and full
  detection and visible art come from the first-visit column. If the switch came
  before `loadView` the launch was thrown away and rerun (12 of 67 attempts), so
  **rows sample only launches where the switch came after `loadView`** (D47).
- **Load was about 5** (median 5.2, highest 11.9), because other sessions were
  building. Take small differences between rows as noise. No trial timed out or was
  perturbed. A mark costs 10.7 ns.

### First paint and grouped paint

| Row | First paint: OS-cold | app-cold | first visit | revisit | Grouped paint: first visit | revisit | Full detection: first visit | revisit |
|---|---|---|---|---|---|---|---|---|
| 10k-none | 76.5 | 77.3 | 24.0 | 15.0 | 1954.6 | 15.5 | 1951.8 | 25.3 |
| 10k-mid | 2032.1 | 240.6 | 14.9 | 18.5 | 14.9 | 18.5 | 24.0 | 35.9 |
| 10k-deep | 2247.4 | 269.8 | 16.1 | 18.7 | 26.6 | 33.6 | 22.2 | 28.1 |
| 50k-none | 77.1 | 78.1 | 8.8 | 14.8 | 3180.5 | 18.7 | 3177.5 | 62.5 |
| 50k-mid | 3366.5 | 629.2 | 1342.1 | 17.2 | 1342.1 | 17.2 | 1367.5 | 47.3 |
| 50k-deep | 3309.7 | 676.6 | 1374.7 | 24.2 | 1396.7 | 54.9 | 1394.1 | 51.8 |
| p4-saved | 190.5 | 134.8 | - | - | - | - | - | - |
| p2-saved | 2010.2 | 234.1 | - | - | - | - | - | - |
| cached-saved | 647.2 | 129.1 | - | - | - | - | - | - |

The `none` rows paint flat first: the async path shows ungrouped rows at once and has
no saved position to find, so 76 ms there isn't the grouped paint the target asks for.

### Where the time goes

| Row | Durations: OS-cold | app-cold | first visit | revisit | Sync prefix: OS-cold | app-cold | Launch to `loadView`: OS-cold | app-cold |
|---|---|---|---|---|---|---|---|---|
| 10k-mid | 1475.9 | 124.4 | 1.5 | 2.1 | 481.8 | 40.0 | 1138.5 | 251.5 |
| 10k-deep | 1040.7 | 79.3 | 1.3 | 1.7 | 1119.2 | 93.4 | 1198.0 | 257.6 |
| 50k-mid | 3257.9 | 530.9 | 1303.0 | 6.1 | 29.6 | 16.4 | 1194.0 | 275.4 |
| 50k-deep | 3168.9 | 551.4 | 1305.0 | 7.0 | 60.2 | 34.5 | 1221.8 | 277.0 |
| p4-saved | 35.8 | 22.7 | - | - | 75.5 | 34.2 | 1173.1 | 256.3 |
| p2-saved | 1453.3 | 121.5 | - | - | 489.6 | 40.2 | 1217.6 | 243.4 |
| cached-saved | 573.5 | 51.1 | - | - | hit | hit | 1234.7 | 259.0 |

### What it says

- **`get_length` on main for group durations dominates when durations are on.**
  `recomputeGroupDurations` walks every handle on the main thread. At 50k-deep that is
  3,169 of a 3,233 ms rebuild OS-cold, 551 of 588 app-cold, and 1,305 of 1,370 on a
  first visit. At 10k it is half to three quarters of the rebuild, with the prefix's
  `format_title` as the rest. So the first thing to fix for large playlists isn't
  detection, and V2_PLAN's "durations inside detection, off main" (§3.1 item 7) moves up
  accordingly. With durations off, these rows should lose that time: not measured.
- **Launch to `loadView` belongs to the host and other components:** 1.1 to 1.2 s OS-cold,
  about 250 ms app-cold. Nothing in the panel can change it, which is why cold counts
  from `loadView` (D10). An OS-cold start's wait is that plus the above.
- **The sync prefix costs what its tracks cost.** Over 5,000 tracks: 1,119 ms OS-cold and
  93 app-cold at 10k-deep, 60 and 35 at 50k-deep, whose first tracks come from another
  source playlist. Durations differ the same way: `p4`, at 8,557 tracks, takes 36 ms
  OS-cold, against 1,453 for `p2`, at 9,699. So the cost isn't uniform per track. Why not
  is unexplained here; how much of each track's info was already loaded is one guess.
- **Revisits are already fast:** under 60 ms to grouped paint. The cost is the first
  contact with a playlist's handles in a process, not the panel's own work on each open.

These are one machine on one day, under load. They are a baseline to compare with, not a
claim about other setups.

## 2026-11-06: Crash at quit from an art worker (L5)

Seen once in about 70 sandbox launches. Not a proof either way: see the numbers below.

### What the report shows

- The worker faults in `mgr->open(...)`, reached from the art operation. The return address,
  offset 0x4818 in the component, sits straight after the vtable call to `open` in a probe
  build of the same source. The report's own binary is gone, so this is by matching offset.
- Top host frame: an `unordered_map` lookup. `x0` points into the host's data segment, the
  bucket count `x8` is 2, and the bucket array pointer `x12` is null, which is the state of
  a map whose destructor has run. `x9` holds bytes of `c-volu`, so it's probably a lookup
  keyed on the path's scheme (`mac-volume://`).
- Main is in `-[NSApplication terminate:]`, `exit`, `__cxa_finalize_ranges`, host code. So the
  host's static destructors were running with the worker still inside the host. `on_quit` had
  been and gone, and nothing had told the worker.

### What changed

`Core/ShutdownGate.h`: a process-wide gate. `on_quit` closes it first, stops the art queue,
saves, then waits up to 300 ms for every holder to leave. Holders:

- Art loads, detection workers and decoration batches: a `GateHeld`, which owns the place and
  the block's host objects, made when the block is queued and owned by the block.
- Async cache saves: an entry on the stack for the block's run. They capture no host objects.
- The art abort: see below.

*2026-11-07: the wait is 1 s now, not 300 ms (D70).* Rechecks mean a settled panel can have a worker in the host at quit for about 18 s after new covers come into view, 36 s after a tag edit, where it used to have none, and a recheck takes 143 ms on average and up to 547 ms at p90 by the earlier per-call figures. The wait returns as soon as the gate drains, so a quit with nothing out pays nothing.

Decoration's hops to main check the flag, as the art hop does, and `prepareTrackIndices:` and
`prepareGroup:` refuse after shutdown, so a draw during teardown can't queue another batch.

### Things that don't look like they matter, and do

- **Autorelease pools decide the wait.** `addOperationWithBlock:` and `cancelAllOperations`
  both autorelease operations on the calling thread, and an operation keeps its block. With
  the wait in the same pool, 500 queued operations gave up nothing in 10 s. With a pool around
  each call they drain in about 2 ms. `Tests/ShutdownGateTests.mm` has both calls, so taking
  either pool out of the test fails it. It can't see `AlbumArtCache`'s own two: those are in
  the code only, and missing ones would show as the timeout line in the console at quit.
- **A block's capture outlives the block's run.** A cancelled operation never runs, and a run
  that returned hasn't released its handles yet. So the place in the gate lives in the same
  object as the handles, ordered so the handles go first. A place on the worker's stack would
  be given up before those releases.
- **`abort_callback_impl::abort()` runs its `on_abort` notifications** synchronously on the
  caller, under the object's mutex. Who registers there is the host's business and can't be read
  from here, so it runs off main: on main, one that blocked would hang quit ahead of the wait. Its
  place in the gate is taken when the cache is made, since the gate has closed by the time it's
  sent, and goes once it has returned. So the wait bounds it and covers it. Nothing in `on_quit`
  needs it to have returned first. The cost: a notification that outlasts the wait now runs on
  during `exit`, where before it would have hung quit.
- **Static destructors run in this image too.** The gate and the abort object are leaked on
  purpose, since a worker that outlasted the wait may still touch them during `exit`.
- **Past the timeout, a holder leaks.** The wait giving up means the host may be in `exit`, so
  `GateHeld` gives up its place without releasing what it owns: a handle released there is this
  crash again. A release that began just before the timeout can't be recalled. What's on a surviving
  worker's stack still unwinds: the art manager's objects and a compiled title format script reach
  the host that way. Its copies of a handle are safe only because the leaked reference stays.

Not run in the host. The tests cover the gate and `GateHeld`, not the places that use them.

## 2026-11-06: Stable column ids

The stored format gets one more field per entry, `id`, and nothing else changes:
`name` and `pattern` stay, so 1.6.x reads it the same. Array order is still the order,
and `hidden` and `kind` are worked out at load. `clickable` and `minWidth` are gone from
the model; nothing read them, in 1.6.2 either.

Ids: `builtin.<key>` from an explicit key per template, `sdk.<GUID>` from
`playlistColumnProvider::columnID`, `custom.<uuid>` stored in the catalogue, and
`legacy.<name>` for an entry nothing else claims. The table is in `src/Core/ColumnMigration.h`.

The migration runs on the Store's first read in a launch, which the startup order above
puts before any panel reads columns.

- **Reads first.** Catalogue, layout and backup are all read before any write. Anything
  unreadable, malformed, or with an entry the parser would have to skip, or an incomplete
  provider enumeration, stops it with nothing written.
- **Writes in order:** catalogue, then `columns.pre_ids` (the old layout, byte for byte,
  once only), then the layout. Each is read back before the next starts. A failure stops
  there, the rest of the launch goes on with what's stored, and the next launch carries on.
- **Limit:** a read-back confirms the store's delay-write cache (`SDK/configStore.h`), so a
  later flush failure stays unseen. `columns.pre_ids` is the way back from that.
- **Never a guess:** a failed read isn't an empty catalogue, and a catalogue with an entry
  lacking an id can't be linked to, so resolving against either never persists. An empty
  layout is never written, because 1.6.x and the loader both take one for nothing stored.

Rollback was checked by building the real `ColumnDefinition.mm` from 1.6.2 (fca88b0)
against a migrated copy of a real layout: it reads the same 11 columns with the same
fields as before. A frozen copy of that parser and writer is in
`Tests/ColumnMigrationTests.mm`. Not run in the host: the check by launching 1.6.2 on a
migrated run copy comes after the loader moves to ids.

A 1.6.x save drops the ids from what it writes. The next launch here gives them back: the
same ones for built-ins, and for custom columns if either document still holds them. When
1.6.x has rewritten both, a custom column gets a new id, and nothing else stored refers to
the old one.

## 2026-11-06: Columns resolve by id, and what's done with a bad document

The loader goes through `+resolveStored:` by id, so a column is linked to its catalogue entry
or provider rather than matched by name. A rename, a pattern edit and an alignment edit are
catalogue writes and nothing else, and they reach panels on `ColumnsChanged`. Name-based orphan
removal, the catalogue resolve from phase 0 and the rename sync are gone. So is the rewrite each
way per launch when two catalogue entries share a name and the second is visible.

A hidden column stays in the stored layout, in its place and at its width. The controller holds
that layout, and gives the header and the view the shown list, which shares its objects. So
what they do to a width is what gets saved, and their indices never see a hidden column.

**Load policy** (`+loadLayoutWithIO:`):

| Stored layout | Shown | May be saved over |
|---|---|---|
| Nothing, or an empty list | defaults | yes |
| Whole | resolved | yes |
| Part malformed | what's left | if `columns.corrupt` is confirmed |
| All malformed | defaults | if `columns.corrupt` is confirmed |
| Unreadable | defaults | no, until a later load reads it |

The loader's only writes are the `.corrupt` copies, and only the first time for a given blob.
Anything else is a save the user caused, or a repair of a whole document. A copy is compared
as bytes: a malformed document may not be UTF-8.

**A malformed catalogue** used to block both the migration and the editor, a dead end for that
user. It's now copied to `custom_columns.corrupt` and the editor may save. The migration still
stops on it until something has. The trap is that first save: it makes the catalogue readable
again, and a custom id it lacks then reads as a column the user deleted. So the editor and the
menu list what can be read plus any custom column the layout holds that isn't among it, and those
stay. The same goes for a catalogue key that's gone while the layout holds custom ids. A
never-migrated layout has no custom ids to go by: its columns of unknown name go hidden with
their width and position, and return if an entry of that name is added.

**Layout writes keep the migration's order.** If the migration stopped, the loader's repair or a
user's drag would be the first write of ids into an old document, with no backup. `+saveLayout:`
does the backup first in that case, and stops if it can't. So a failed backup write can't be got
round by the next load.

The rollback check by launching 1.6.2 on a migrated run copy is the orchestrator's, in the
sandbox. Nothing here has been run in the host yet: the tables are in `Tests/ColumnMigrationTests.mm`.

## 2026-11-06: Header cursors

`NSTrackingCursorUpdate` sends `cursorUpdate:` on entering the tracking area, not on moving inside
it. With one area for the whole bar, a move along it onto a divider sends nothing, so `mouseMoved:`
still asks for an update when the answer changes. The cursor rects are gone: nothing invalidated
them on a scroll, which is how the resize cursor came to show where there was no divider.

The header's group column now scrolls with the content, which draws that column at document x = 0.
Nothing draws behind it any more, so the clip and the two "behind the strip" hit-test bounds went.
None of that changes anything at scroll offset 0.

## 2026-11-06: Scroll positions by GUID

New rows are `scroll_anchor.g.<GUID>`, not `scroll_anchor.<GUID>`. The sanitizer keeps letters, digits,
`_` and `-`, so a playlist named like a GUID has a v1 key that reads as a new one. It never keeps a
`.`, so no v1 key can land under `.g.`.

`foo_simplaylist_mac.schema` is what the profile has been brought up to (`src/Core/SchemaRunner.h`).
Step 1 copies a playlist's v1 row to its GUID key if that has no row. It runs before the first open,
not at `on_init` (D19), and doesn't record anything if the host lists no playlists, so a host still
loading can't mark it done with nothing moved. A failed read or write stops it and the next launch
goes again, which is safe because it only fills in what's missing.

**v1 rows stay until 2.0, read once and never written.** So a 1.6.x relaunch finds the positions it
had at the moment of the update, and whatever it saves there isn't carried back: the schema has moved,
and the GUID rows win from then on.

## 2026-11-06: Layout cache in files

`group_cache.*` rows gave way to one JSON file per playlist in `<profile>/simplaylist_layout/`
(speed design 4, D4). The cap of 500 groups is gone, and with it the rows that were 43% of
`config.sqlite`. Budget: 8 entries or about 64 MB in memory, 32 MB per file (above that, none, and that
playlist always detects), 8 MB to decode on main (above that the open is a miss, about 95k groups),
128 MB for the folder, oldest first at the sweep.

**Durations are in the layout, ahead of S16.** The file has always had them, and the baseline says why:
the walk over `get_length` is 551 of 588 ms on a 50k cold open. A hit that still walked on main would
gain nothing. So the three detection workers now sum them off main, from the list they detected on, and
every path but the sync prefix takes them from the layout. A prefix still walks on main until S18.
They're cut to 0.1 s, not rounded. The header rounds to whole seconds at .5, a multiple of 0.1, so it
can't show another time from a file than from a walk.

**A same-count refresh keeps what's on screen** and validates off main. No flat rows and no detection
on main, and a sort or tag edit shows the old groups until validation lands. A count that changed takes
the old path, sync prefix or async. Both go when S20's incremental refresh lands.

**1.6.x:** `group_cache.*` and `scroll_anchor.<name>` rows stay until 2.0, read by nothing here and
written by nothing here. A relaunch of 1.6.x finds them as they were at the update, and ignores
`scroll_anchor.g.*`, `schema` and the folder. A cached entry's preset hash includes hideSingle as it
always did, so it hits or misses as it did before. The art store, added to that folder later, stays
behind at its size with no in-app way to clear it: `docs/ART_STORE.md`, "Going back to 1.6.x".

**Orphan sweep:** once a session, 30 s after the first open, on main, with the file deletes off main.
Only `scroll_anchor.g.*` rows whose suffix parses as a GUID, and only `<GUID>.json` files. It doesn't run
if the host lists no playlists. `listDomainValues` has no use in the SDK or in any component to learn
from: the doc comment says it returns full key names, so `listConfigKeys` keeps strings with this
component's prefix and drops anything else. If that reading is wrong, the sweep lists nothing and deletes
nothing. The `orphan_sweep` probe mark has the counts, and marks a trial perturbed.

**Presets:** a root `schema` integer, fields this build doesn't know kept through a save at every
level, and a document that can't be read in full copied to `group_presets.corrupt` first. 1.6.x reads
by key, so it ignores the new field, and drops it at its next save.

## 2026-11-06: How a mac-volume path reaches the disk

Read from the arm64 slice of foobar2000 2.26 (build 66), with `otool` and the host's strings, for the
volume cut. None of it observed in a run yet. The host's own build, so it can change with an update.

- **One way to the disk.** A `mac-volume://<GUID>/...` path goes through `resolveVolumeID`, which reads
  only `configBlobs` `mac.volume.<GUID>.bookmark`. `filesystem_mac` reaches it through a virtual slot
  of `filesystem_redirect`, a host-internal interface that isn't in the SDK.
- **No row:** it throws `exception_io_denied` at once. No wait, no retry, no UI, and nothing is kept,
  so every access checks the row again.
- **With a row:** a worker runs `URLByResolvingBookmarkData:` with option 0x100
  (`NSURLBookmarkResolutionWithoutUI`), so no dialog, but it can mount. Up to 3 tries, then
  `exception_io_denied`. A stale bookmark is rewritten to the config.
- **Waiting on it:** the caller waits up to 10 s, or 1 s on the main thread, then gets
  `exception_io_timeout`. A filesystem call on the main thread can block that long, on any such path.
- **Kept for:** a good resolve 300 s, a failed one 30 s. Past that the next access resolves again, so a
  long session pays for a resolve every 5 minutes at most.
- **`mac.volume.<GUID>.originalPath` is text.** It serves `get_display_path`, `relative_path_create`
  and `relative_path_parse`, `getStatsOpportunist` (constants on `file://`, no disk access) and the
  "Open containing folder" command. With no row those throw `exception_io_denied`, and so does
  `is_remote`, which the SDK builds on `getStatsOpportunist`. So the volume cut leaves these rows.
- **`getNativePath`** goes through the resolver and catches, so with no bookmark it returns null.
- **The GUID is the host's own:** made when a `/Volumes/<name>` path is first canonicalized, which also
  writes both rows. A `file:///Volumes/...` path does that under a new GUID, and doesn't bring an old
  one back.
- **Modal alerts:** by the strings around them, `runModal` has 3 call sites: the keyboard shortcuts
  page, UI init failure and the debug toggle. `alertWithError:` has 6, none near the resolver. The
  host's popup message uses a sheet, which wouldn't stop a plan. The probe's plan doesn't play, and
  its guard stops any playback start.
- **The app isn't sandboxed:** no `app-sandbox` entitlement, so the bookmark isn't what grants access.
  A POSIX path on the mount opens without it.


## 2026-11-06: What an art load's answer means

From the SDK's source. The host's own behaviour on a lost volume isn't observed yet.

- **Answers.** `exception_album_art_not_found`, `_unsupported_entry`, `_unsupported_format`, empty data, a source the guard rejects and bytes nothing can decode are not-found. `exception_aborted` is an abort. Anything else is a failure, including plain `exception_io_not_found`, which `exception_album_art_not_found` derives from, so the catch order matters.
- **A not-found needs a reachable track to count.** `filesystem::g_exists` returns false only on `exception_io_not_found`. Any other I/O error comes out of it, which is what a `mac-volume://` path with no bookmark does (`exception_io_denied`, or `exception_io_timeout` on a resolve that takes too long). Both count as unreachable.
- **No filesystem for the scheme counts as reachable.** `g_exists` throws `exception_io_no_handler_for_path` for `tidal://` and `mixcloud://`, which only have an input and an art extractor. Treating that as unreachable would ask those services again every minute for a track with no art.
- **`file://` paths aren't percent-encoded.** `extract_native_path` only takes the scheme off. So a literal `%` is the normal case, and `stringByRemovingPercentEncoding` returned nil for most of them, which skipped the cover files. `normalizePath` decodes only a path that reads as encoded in full. A directory named with what looks like a valid escape, such as `a%20b`, still decodes to a path that isn't there, as before, and its art comes through the manager.
- **The mount clears everything.** A mount can't be tied to keys: see `docs/VOLUME_UUID_ISSUE.md`. A load running across the mount records nothing, so it can't put its key back. Both tables are in `ArtPathPolicy.h` and `ArtNegatives.h`, the only parts of this path a test can link.
- **What retry costs.** A file that's gone for good, as with a dead `file://` entry, now gets asked about every 60 s while it's drawn, where it used to be remembered for the session. Nothing asks by timer: only a draw does.


## 2026-11-06: Art loads by what's in view, per panel

Not run in the app yet, so none of this has a number. `docs/ART_LOADING.md` has the rules.

- **Rows that change meaning at this commit.** `art_req`, `art_mgr` and `art_done` now count only loads for keys in view, and overscan has its own marks. A cold hit's first draw used to ask for the top of the list as well (D62), and those rows counted that, so they can come out lower against earlier labels with no art having got faster. First visits, and a revisit with keys to load, can also come out higher with no art having got slower: see "What that costs the next trial".
- **Visible art gets a number where the last load finds nothing.** An answer of any kind asks for a redraw now, so a trial whose last cover is "none" has its full draw with no placeholders. The 8 of 18 trials with no `art_complete` were this.
- **Settled no longer waits for overscan**, so a trial can end with overscan loads running. They land in the next trial's window under their own marks, and the next trial's plan aborts what it doesn't want. On a volume cut the report still gives Visible art no number: there's no art to time.
- **What that costs the next trial.** Overscan can hold all four slots once what's in view has started, and the switch's abort doesn't free one: a load keeps its slot until it's back. So if overscan is still running at the next switch, about 850 ms after the last draw (300 ms quiet, the poll, 500 ms between trials), keys in view beyond the free slots wait, each for up to the rest of a host call (at S13: 110-116 ms median, about 500 ms at p90, up to 1.7 s). Visible art and Last art answer take that wait, and against a 300 ms target it reads as slow art. Earlier labels started every switch trial with four free slots, so a comparison across this commit has to say so. `Art loads aborted` above zero on a switch row is the sign, and nothing measures the wait itself. A cold trial is a launch's first, so it isn't affected. A user who switches while overscan is running pays the same wait. Keeping a slot back for keys in view would end it: not built, and a decision for the user.
- **A launch that waited for art still quits with no load out.** Settled used to give that for free. `finishPlan` now waits for the loads, up to 60 s, and writes `# loads_wait`. Smoke, probes and fixtures launches never waited and still don't, so smoke stays the launch that can catch a crash at quit (D49, D50).
- **The abort is per load**, as the plan says, against the local art store design, which would let started loads finish because a finished load has lasting value there. With no store yet, a load that's scrolled past is only worth what memory keeps of it.
- **The RAM budget stays at 256 MB.** The store design halves it because a refill would cost about 2 ms from local disk. Without the store a refill is a network load.


## 2026-11-06: What a changed track does to its art

Not run in the app yet. `docs/ART_LOADING.md`, "When a track changes", has the rules.

- **`fromhook` is from the SDK's comment:** true when the file hasn't changed and a display field provider asked for a retitle. So it's skipped here. Plain first reads come with it false, and can't be told from an edit.
- **The walk is on main and costs about 1 ms at the 2,000 cap.** 0.5 ms with nothing known and 1.2 ms with all of them held at one size, in a scratch `-O2` build of `AlbumArtCache.mm` over a fake host, with paths of about 130 bytes.
- **A trial with a change in it is already flagged.** The panel's `h_metadb` marks it perturbed, as it did. A reload's marks are the usual ones, a load that didn't land is an `art_aborted` with no `art_abort`, and `art_stale` says it happened. Settled waits for a key in view that's loading again, as for any other.
- **An image out of date isn't a placeholder,** so `loading` and Visible art don't count it as missing. A perturbed trial is the only place that can matter.
- **A believed not-found on a reload records no negative.** The first version did, to stop the asking, and the negative outlasted the image: once evicted the track had no art for the session, and no other size loaded. Clearing the mark stops the asking as well. The harm needs a wrong not-found on a cover that loaded, and none has been measured. A not-found for a size that isn't held still records one, so a second wrong answer there still costs the cover until a mount, a clear or another change.
- **The store design's step can't be built on this commit:** it needs the lane, `_checked`, the header and the recheck queue, which S28 adds. So S28's rule runs here on main and in memory, and `docs/ART_LOADING.md` names the two places where S28 takes over. Until then a first read of a shown cover is one network load for nothing.


## 2026-11-06: Covers decoded to the size they're drawn at

Not run in the app yet. The numbers are arithmetic and scratch runs on made-up covers. `docs/ART_LOADING.md`, "Sizes", has the rules.

- **What it saves.** 4 bytes a pixel, so 128 px is 64 KB and 512 px is 1 MB. At the default 64 pt at 2x that's 16x. At 154 pt at 2x it's 384 px and 576 KB, which is 1.8x. Above 256 pt at 2x a cover gets more pixels than the old 512 px cap, and more memory: 768 px is 2.25 MB.
- **What it does to the picture, on made-up covers with fine lines and small print.** Against 512 px drawn down to 128 px, through the same AppKit calls: a square source is 53-57 dB and at most 5 levels off, which is nothing to see. At 308 px from the 384 bucket it's 37-45 dB, with up to 13% of channels over 4 levels off, from resampling lines that fine. Real covers get the look by eye.
- **Why each side is capped on its own, against the design's "with the bucket instead of 512".** Keeping the shape means a 1500 x 750 cover at 128 is 128 x 64, and the draw then blows that up to a square: 33 dB, up to 98 levels off, and softer at a glance. 1000 x 990, the shape of a typical scan, is 128 x 127 and 39 dB. Capped per side they're 49 and 53 dB. A draw stretches every cover to a square anyway, so the screen loses no shape. The store's 512 px image is another matter: if Grid is to read it, that one should keep its shape.
- **The count had to move.** At 1000 covers the budget would have stopped at 64 MB at the default size, so the memory saved would have held no more covers. It's 4096 now, about what 256 MB holds at 128 px.
- **It changes art pixels for good**, as D7 allows: 128 px drawn 1:1 instead of 512 px drawn down. So this commit's comparison is masked to art rects, and later reference comparisons use a set captured from it.
- **The shots force the size as well as the render.** `-window.backingScaleFactor` belongs to the display, and the shots' 2x comes from the bitmap they draw into. Without `-probeSetArtScale:` a capture on a 1x display would decode smaller covers and draw them up.
- **A stand-in isn't a placeholder**, so `loading` can't see one. A shot could settle on another size's cover while a restore held the plan back. A stale plan now counts as pending in `shotWaitForArt`.
- **The masked comparison couldn't see lost art at first**, so the commit's "the tooling for that was already in" was wrong on that point. `compare_shots.sh` read `no_image` only when a pixel differed, and masking takes away the pixel. It now compares the art counts under `--masked`. See `docs/OPEN_PATH_PROBE.md`, "Comparing".
- **The local art store design rejects this step.** It stores one 512 px image per cover, so its hit and miss paths match and the slider causes no network reads, and it defers S26 and moves D7's procedure to its own commit. That deviation isn't logged, and the design says the plan wins until it is, so S26 is built as the plan has it. With the store, a hit could decode from the 512 px image to the bucket, as long as a miss does the same, and a size change would then be a local read. That drops `kArtBuckets` above 512, or draws those up. It also means D7's procedure runs twice.


## 2026-11-06: The local art store

Not run in the app, so the first numbers come from the orchestrator's sandbox gates. `docs/ART_STORE.md` has the rules, and `docs/ART_LOADING.md` the way there. What's here is what the code taught that the design didn't say.

- **What was built against S24 to S27 being there.** The design assumed they weren't. A key stays by size over one 512 px copy on disk, so S26's memory saving holds and a change of size is a read. `kArtBuckets` stops at 512, so S26's extra pixels above 256 pt at 2x go. A plan's keys go through the lane first, then `ArtRequestQueue`'s pump. S27's in-memory path goes, as it would have re-read the old row and called it fresh: `-artIsOutOfDate...` is now what a recheck does on other bytes, and `trackChanged` and `clearOutOfDate` are gone.
- **A block keeps a C++ reference as a reference.** A `const std::string &` parameter used in a `dispatch_async` block dangled, and ASan caught it in the first harness run. S25's blocks only ever used locals, so it hadn't come up. Copy first.
- **A suspended `NSOperationQueue` never gets round to a cancelled operation.** Its block stays, and with it the ticket and the place in the gate, so on_quit's wait would run out every time rechecks were queued while a load ran. `cancelQueuedWork` resumes it, and `Tests/ShutdownGateTests.mm` has a case that shows the block staying.
- **A hop to main can't hold a ticket, so a miss doesn't move its ticket to a load.** The design has the lane move it straight on. That would bypass S25's pump, so a miss hops to main with nothing and the pump makes a new ticket when a slot is free.
- **`--prime` can't reuse the run copy.** A shot's `saved` is what the copy opens with, and the first pass's panel saves over it. So the second pass starts from a reset that keeps only the art store.
- **A cut label's Visible art.** The report gave it no number, since every load came back empty. A trial with covers from the store has one now, which is what the volume-away row reads.
- **The store's copy keeps its shape, where S26's images don't.** A 2:1 cover is 512 x 256 on disk and 128 x 128 at the default size. At 512 it's 512 x 256 drawn to a square, as 1.6.x did. A stretched copy couldn't be undone if Grid wants the shape.
- **What the JPEG round trip does, on made-up soft pictures.** Bias at most 0.33 levels on any channel in a scratch run, and a drawn image's alpha stays at 255 at the edges, so an opaque source always comes out JPEG. A hard-edged test pattern has many pixels over 4 levels off, which is why the reference gate looks by eye and doesn't go by a number.
- **Rechecks during a trial.** They run in the window and nothing waits for them. `art_recheck` stays out of `art_mgr`, `art_manager` and what settled reads.
- **`art_mgr` changed meaning at this commit (608fe26), which went unsaid until AF5.** It was the manager and the decode, with the cover file before it and `g_exists` after it. Now it's all of a load on its worker: the cover file, the manager, the encode for the store, the decode and, after a not-found, `g_exists`. So the row reads higher against earlier labels with nothing having got slower. The report's row is now `Art fetched`.
- **`art_abort` and `art_aborted` are gone,** since a started load runs to its end. The report still reads them for older labels.
- **A cover's first draw can raise.** `artForStore` draws the host's bytes first, so it needs the guard `artDecode` had: nothing above it on a worker catches, and no row gets written, so the same cover would take the host down each launch. The guard is now in both functions that draw, and the drawing state goes back too. No real file has been found that does this: 2,324 corrupted or odd files through AppKit raised nothing, so `RaisingRep` in `Tests/ArtImageTests.mm` stands in for one.
- **"A failed write still delivers" only held for a load.** A recheck carries no image: it marks the sizes out of date and counts on the next read. With the write refused that read found the old row, and `admit` made it up to date again, for the rest of the launch and each launch after. On a no-art row, art added to the track never showed. A refused write now takes the row with it, and the miss that follows delivers. Reproduced before the fix and passing after, in a scratch harness of the real `AlbumArtCache.mm` over a fake host.
- **A change of tags went by `_checked`, which doesn't mean "seen".** A mount empties it, a read with the queue full never adds to it, and a held cover isn't read again to get back in, so the edit was dropped and the old cover stayed until the next launch. S27 went by what the cache held, and S28 narrowed that. It now goes by `_coversRead`, and has 64 places of its own, since the read with the queue full is when the queue is likely to be full for the edit too. Reproduced before the fix and passing after, in the same scratch harness. A change of more covers than that still waits for the next launch.
- **A plan's end has to stop rechecks too.** S25's wait made a label or shot launch quit with no load out, as a worker in the host at `exit()` is the crash at quit and only `smoke-check` reads crash reports. On a primed store a settled panel always has a recheck going, so the wait no longer did that. The plan's end now cancels what's queued, which quit was about to do anyway, aborts the running one, and waits up to 3 s for it. Daily use keeps the exposure: a quit within about 18 s of viewing stored covers has a worker in the host when on_quit starts. D50's 300 ms and D51 are what cover that, and no rate has been measured.
  *2026-11-07: that 300 ms is 1 s now (D70), for this exposure.* Rechecks mean a settled panel can have a worker in the host at quit for about 18 s after new covers come into view, 36 s after a tag edit, where it used to have none, and a recheck takes 143 ms on average and up to 547 ms at p90 by the earlier per-call figures. The wait returns as soon as the gate drains, so a quit with nothing out pays nothing.


## 2026-11-06: Exact pixels (AF1, D69)

The art batch's by-eye review found covers at 308 px softer than at tip-b9afc3c: 512 to 384 at decode, then 384 to 308 at draw. A cover now decodes to the pixels it's drawn at. Not run in the app, so no shot, sharpness number or slider feel is known yet: the orchestrator's gates get those. What the code taught:

- **A 1:1 draw is exact or it's nothing.** Through `cacheDisplayInRect:`, as a shot draws, in a flipped view in a scroll view, a cover on whole device pixels comes out with every pixel its own, and half a device pixel off it changes every pixel, in a standalone program with a pattern with fine detail: 94,864 of 94,864 at 308 px. At 2x whole and half points are all fine, which is every reference shot. At 1x an odd gap centres a cover on half a point. `Tests/ArtImageTests.mm` keeps this.
- **AppKit doesn't align a scroll.** `scrollToPoint:` with 100.25 stays at 100.25 in a 2x window. The rect went through the window's coordinates for that: 1,120 mixes of position, scroll and size at 1x and 2x were all 1:1 in the same program, with the method's body copied. Corrected on 2026-11-07 (AF6): that program drew through `cacheDisplayInRect:`, and it says nothing about the live panel, whose layer has its own raster. There it was wrong: see "What goes out of view redraws on return".
- **No bounded list of sizes.** A list that drops a size would strand what's held at it, out of reach of a change of bytes, so it would then need a walk of the image store to purge. A list that only grows is correct by construction, and it can't pass 481. So `_sizes` it is, sorted, added to at the one place an image is held. Stand-in lookups cost about 100 ns with 2 sizes, 362 ns with 8, 11.5 us with 241, measured off the panel.
- **Two sizes of a cover missing the store fetched twice.** A second panel at another scale, or a slider that moved while a slow fetch ran, each started their own. The harness below shows it red without the check in `popNext`: 2 host calls where 1 is right. A waiting size goes back to the store when an image lands, and no image answers it too. Without the second part an I/O error cost one more fetch per size.
- **The lane's order is what makes a waiting size safe.** A read that missed before the write has its hop on main before the load's, as the lane is serial and main keeps the order. So a read can't miss after `finished` has sent the sizes waiting back, and leave one nobody reads again.
- **Scratch harness of the real `AlbumArtCache.mm` over a fake host, with ASan and TSan:** 47 checks. One fetch across two panels and across a slider's sizes, no art and an error asked about once, a hit and a miss the same at 127, 128, 296, 308 and 512, stand-ins, a change of bytes reaching every size held, and a not-found in a second launch taking every size.
- **A size that holds also needed the shots' predicate.** A stand-in isn't a placeholder, so `loading` can't see one, and with the plan withdrawn nothing is pending. `shotWaitForArt` counts a size still holding as pending, as it does a stale plan. Without that a shot straight after a change of art size could settle on the old size's cover, and only `art_px` above `art_bucket` would say so.


## 2026-11-06: Restore before the first draw (AF2, D62, D71)

Not run in the app, so no number here is from this commit. What's measured is from the s28 labels, read event by event. `-restoreBeforeFirstDrawForRef:` restores inline wherever the layout is up and an anchor or a center says where it lands: a hit, cold or on a switch, and an ungrouped list. An async completion with a center waiting does the same.

- **Which first draws were at the wrong rows.** Over every trial in `out/`: cold hit 136 of 136, first visit hit 35 of 73, revisit hit 93 of 255. No first visit or revisit on a miss with an anchor, as the sync path restores inline. 40 cold misses too, all of them launches where the host's switch came first, which don't count. A switch is a race between the deferred run and the display pass, which is why it's only some trials.
- **The misses in view weren't from those draws.** D71 put them down to the plan asking at the wrong rows, but `-prepareArtForGroupRange:` already returns while `_scrollRestoreRef` is set, and the event logs agree: no `art_plan` on any of those draws. The 4 in `10k-deep r1`'s trial 2 (and in `s28-noart` and `s28-nr2`) are a priming gap. In all five labels with a fresh first visiting launch, trial 0's draws go from 8000 to 367, so 10k's covers at 8000 were never asked for, and its first real visit fetched them.
- **What moved the priming launch off the anchor.** The host's switch adds a track to its playlist and moves the focus to it, and both hop to main. The priming launch's first trial switched back to 10k 1.7 ms after the host's switch, so the focus landed on 10k: `-handleFocusChanged:` scrolled to row 452, track 367 at offset 0, with 368 tracks in that playlist. Inferred from those numbers: there was no mark, and now `h_focus` is one. So `quiet` waits it out.
- **That focus event is a real race, left as it is.** A focus change carries an index and no playlist, so it can land on the wrong list. It takes a switch within a hop of it, which only the sandbox's mismatch does routinely. The controller would need the ref at callback time.
- **Focus is why a host's playlist sits at its end in every cold trial** (rows 515-553). Whether a daily launch gets that add isn't known: nothing here has looked at the daily instance.
- **A first visit with no anchor is untouched,** so it can still draw once at the outgoing offset, with no plan. The focus isn't this playlist's yet at that point in the rebuild, so an inline fallback would center the old list's index. S18 owns it.
- **The second run stays** on every path but a center, for cold start's placeholder frame. On a switch it plans again, because `reloadData` moved the layout generation, with the same keys.


## 2026-11-07: Art redraws the art column, and Visible art reads the draws (AF3, D75)

Not run in the app, so no timing here is from this commit. What's measured is from the labels in `out/`, re-reported through the new script. S25 kept a full `setNeedsDisplay:` because `draw_full_visible` was how the report found Visible art, so a measuring tool set the cost of the redraw in production.

- **A column rect alone would have saved little.** `-drawSparseTrackRow:` lays out every cell, and nothing in the row loop looks at x, so a clipped row costs its text layout. So a draw that stays in the column skips the rows too, but for style 1's headers, whose text starts in the column.
- **Art can leave the column.** The column's own width and Album Art Size are separate settings, and a cover wider than its column runs on from the 6 pt gap. `artColumnReach` is the rect's width, with a table test that no cover up to the largest lands past it at 1x, 2x or 3x.
- **Settle boundary.** Settled's quiet is measured from the last draw, not the last answer, so it can be long over when the last answer lands. That's D72's flag in t1-normal: `art_done` at 1,329.7 ms, `trial_end` at 1,333.2, the draw at 1,360.5. Settled now waits for the batch, then for the next draw. Not by `-needsDisplay`: in a standalone layer-backed view in a scroll view, as this one is, it reads NO straight after `-setNeedsDisplayInRect:` and after `-setNeedsDisplay:YES`, so it says nothing.
- **What AppKit hands a partial redraw, from the same standalone view at 2x.** A column rect gives `drawRect:` that rect as dirty, one rect being drawn, and that rect as the context's clip, so the row skip holds. A scroll gives its strip. A scroll and a column rect in the same frame give one rect of the whole view. It draws with the window ordered out too. What it couldn't show is whether a non-opaque layer is cleared first: `renderInContext:` draws again and the layer's contents are private. A full redraw needs the same clear, and glass mode has been fine there, so this is reasoned and not measured.
- **No single draw can show that art is done.** After a scroll the view is strips from many draws. `draw_r4` adds them up per art rect, using `-getRectsBeingDrawn:` and not the dirty rect, which is a union and which `_needsFullRedraw` widens to the visible rect without the clip following.
  - *Note, 2026-11-14:* B8c (b3bf65f) removed `_needsFullRedraw`. It only widened `drawRect:`'s local dirty rect, which after the `setNeedsDisplay:YES` that always came with it is the visible rect already, so nothing relied on it (D146).
- **A placeholder in `draw_r3` isn't one on screen.** A draw looks up art for every group with a row in its rect, even if the art rect is above the view, and the placeholder count takes it in. Visible art no longer waits for those.
- **Re-reporting old labels.** t1-normal's flag and s28-flick's 4 of 6 go, by the fallbacks for labels with no `draw_r4`. In s28-flick's 4 the last placeholder was 74-98 ms before `flick_e`, with no draw after `flick_e` and no answer in the whole trial, so Last step to all art is 0.0 there, and the cells move from one trial's 686 and 836 ms to a median of 0.0 of 3. baseline keeps its 11: from a build where an empty answer asked for no redraw, so they were true.
- **Not checked in the app.** Stale pixels at the column's edge on a real scroll with answers landing: the reference shots can't see them, as they render through `cacheDisplayInRect:` and never go through `-setNeedsDisplayInRect:`. Whether the real panel's dirty rect stays in the column, as the standalone view's does: `draw_r3`'s flags and the draw's length after each `art_redraw` will say.

## 2026-11-07: An answer that lands on a hidden panel (AF3 review)

Not run in the app, and no gate hides a panel. From a standalone view set up as the panel is: layer-backed, `OnSetNeedsDisplay`, `drawsAsynchronously`, 200,000 pt tall, in a layer-backed scroll view.

- **Hidden.** With the view or an ancestor hidden, `visibleRect` is empty, as NSView.h says, so the column rect marks nothing, and unhiding drew nothing. With `-setNeedsDisplay:YES` instead, 20 answers while hidden drew nothing, and unhiding drew once, the visible rect in full. So a hidden panel takes that. `art_redraw` stays a = 0 there, as a settle can't wait on a draw that may be a long way off.
- **Who hides.** The shell switches pages by hiding (`knowledge_base/15_SHELL_READINESS.md`), and a switch back invalidates nothing of its own. A cover answered, a mount's no-path post or a recheck's out-of-date mark while the page is away all need a draw that wouldn't have come.
- **A column scrolled out sideways, open at the time, closed by AF6 below.** The same view drew nothing when scrolled out by 100 to 6,000 pt and back, as its layer keeps what it last drew. So an answer landing with the column out marks nothing, and a placeholder could stay after the scroll back. A column half out draws its visible half, and the other half has the same problem. Marking the column's rect unclipped to `visibleRect` drew nothing over 20 marks while out, then once on the way back, with only the column dirty, and half out drew the visible half at once and the other half on the way back. Not changed in this commit, and not checked in the panel.

## 2026-11-07: The art store's fix round (AF4, D75)

Nothing here ran in the app. The rows are `ArtStoreTests`, `ArtImageTests` and the like, and a scratch harness over a fake host, under ASan and TSan.

- **What gets past `artFromBytes`, on this OS.** A JPEG or PNG cut in its headers, a GIF or TIFF cut at any of the points tried, a BMP of only a header and a JPEG with 0 x 0 in its frame header all give an `NSImage`, with no representations and a size of 0, and `artForStore` gives nil. Only a recognized magic is checked. Garbage, and a PNG, GIF or TIFF too short to hold a header, give nil.
- **And what gets past `artForStore` as well.** A JPEG cut after its headers and a PNG cut in its first data chunk report the full size, then draw nothing and raise nothing, which came out as a clear PNG row: a false image rather than a false no-art. A PNG cut later, past a whole data chunk, draws what it has. So a draw that leaves nothing is a failure now, and a cover that's wholly clear goes with it. A JPEG with some scan left still renders, with the rest grey, as it always did.
- **A recheck and a mount.** The generation is what stops an answer from before a mount being kept, so taking it when a recheck was queued lost up to 36 s of changes to any mount, and a held cover is never read again to make up for that. It's taken when the recheck starts now, and one in the host at the mount asks again rather than losing the change, at the cost of one more fetch: only one runs at a time, so one per mount. A clear aborts as well, and that's how the lane tells the two apart. The window between the lane's write and main's hop stays open for a not-found, which waits for that cover's next launch, and is closed for other bytes.
- **The RAM budget is 128 MB,** as the store design has it, now that the store exists to refill from: about 2 ms a cover by the design's estimate, not measured in the panel. The count stays 4096, against 2048, which is what the bytes hold at 128 px. Exact sizes are why. At 64 px the bytes would hold 8192 and 2048 would stop at 32 MB, and with the bytes binding from 91 px up it only matters for covers small enough to cost little. At 512 px it holds 128 covers, which is more than a panel's view and overscan at any display size in use here.


## 2026-11-07: What a drag start touches

The brief was `access()` on main per track, skipped off the local volumes. It turned out to be one of four calls that reach the file. Checked in a scratch program with an interposer on `stat`, `access`, `getattrlist` and their kin, against a path under a `/Volumes` name that isn't there. Not checked in a real drag, or with a share that has stopped answering.

- **`+[NSURL fileURLWithPath:]`** stats the path to learn if it's a directory. `fileURLWithPath:isDirectory:NO` doesn't.
- **Writing a file URL to a pasteboard** does `stat` and `faccessat` on the file and `getattrlist` on its directory, on the caller's thread, per URL, whether it comes from `NSURL`, from an `NSPasteboardItem` holding the string, or from a writer returning the string. Only `NSPasteboardWritingPromised` puts that off, until something reads the type. A reader in another process gets the URL and the derived types as usual, with the owner asked on main.
- **AppKit reads in unread promises at quit,** on main, before it posts will-terminate, so the gate is no help there. So the pasteboard is cleared once the session has ended: at once if nothing was dropped, otherwise after 5 s, unless its change count says another drag has it by then.
- **`g_get_native_path` on `mac-volume://`** is the resolver (below, "How a mac-volume path reaches the disk"), up to 1 s per call on main. The display path comes from `mac.volume.<GUID>.originalPath`: the function that builds it (0x1002f3fa4 in 2.26's arm64 slice) reads the host's in-memory table under a mutex, then the config. From the disassembly the regions holding that mutex walk the table and make some virtual calls, and none can be told to wait on a volume. That the result is the POSIX path is read too, not seen: `smoke-check` has an INFO line comparing it with the resolver's on 20 tracks.
- **Local or not** comes from `getfsstat(MNT_NOWAIT)`, which returns what the kernel holds, once per drag, and the deepest mount by the path's text.
- **A symlink** can't be seen in the text and may lead onto a share, so the check on a local path is `fstatat` with `AT_SYMLINK_NOFOLLOW_ANY`. One on the way gives ELOOP. One as the file gives its own status, which is why it isn't `faccessat`: that only says it's there. Either is no answer, and no answer is promised like a share, because written plain the URL gets AppKit's `stat`, which follows the link whatever the check did. Seen with the interposer on a local link: plain gets `stat`, `faccessat` and `getattrlist`, promised gets none of them. So a local file behind a link is promised too, and if it's gone Finder reports it rather than the drag leaving it out. `/tmp`, `/etc` and `/home` are such links, and `/home` leads to an automount.
- **A firmlink** isn't a symlink, so no check finds one. The table lists a mount under a firmlinked folder by that folder's name, as an NFS mount under `/Users` and a disk image under `/private` show here, so those match by text. The data volume's own name reaches the same mount: `/System/Volumes/Data/private/...` gave the disk image's `st_dev` and `f_mntonname`. By text that's the local data volume, so a path under `/System/Volumes/Data` counts as not local, even for a local file.

What's left on main: a read of a promised URL, so Finder reading it as a drag passes over it or lands, is a stat for each URL, and a quit within 5 s of a drop. A display path can be out of date if the volume has since mounted elsewhere, and Finder then reports the files as missing, where the resolver would have found them.

*2026-11-07: the last of these, and the 5 s after a drop inside the app, are gone: see the AF7 section below.*


## 2026-11-07: What goes out of view redraws on return (AF6, D78, D80)

Not run in the app. Every number here is from a standalone program with the panel's layer setup: layer-backed, `OnSetNeedsDisplay`, `drawsAsynchronously`, in a layer-backed scroll view, at 2x. The panel's come from `--return` and `--flick`, which the sandbox gates run, and the first of those is also what says whether the panel does as these do. Not all of them: a flick's steps bring in rows not yet drawn and a return jumps there and back, so no trial scrolls by ticks over rows already drawn, and the column strip per tick below has no panel number. That's a hand check.

- **The finding.** The layer keeps what it drew, so a list scrolled away by 50 to 50,000 pt and back gets 0 draws on return, and a mark clipped to what's in view leaves the rest as it was. That meets three things in the code. AF3's redraw marks only the column in view, so a cover answered while away is a placeholder on return. S25's filter in `-artDidChange:` marks nothing at all for a cover not in view. And a plan is only made in a draw, S24 withdraws what a plan no longer wants, so with no draw on return nothing there is asked for again. 1.6.x hid all of it with a whole-view mark on any answer. The daily instance, at b9afc3c, has none of this art work.
- **The rule.** All of the column outside the view stays marked, set on every bounds change. A return draws the column only, dirty 80 x h. 60 ticks over rows already drawn draw 60 strips of 80 x 22. A forward scroll is unchanged. The mark is 4 us median and 12 us max per tick.
- **A mark only outside the view draws nothing.** 20 of them at rest, 16 ms apart: 0 draws. So an answer can mark while the list is away.
- **Why it isn't enough to mark once.** A place that comes into view uses up its mark as it draws, so it has to be set again when that place goes out, and that's any change of place. What marks stay across draws is D78's own check: a mark of the whole column drew only what was in view, and the rest on the way back.
- **Where else the visible rect changes.** A frame change: a clip view that grew from 600 to 750 pt and shrank to 500 posted 0 bounds notifications and 1 frame notification each time. So that's marked too. A scroll view's own frame changes nothing in view until it reaches the clip view. A list that gets longer goes through `-reloadData`, which marks the whole view.
- **The row skip and a fractional width.** `-artColumnRectInView` aligned out and the skip compares with the raw width, so at 80.25 pt it was 80.5 against 80.25, and every column draw laid out all its rows until the width changed. Comparing with the aligned width instead would have cleared a selected row's first pixel, and left it clear, as no row is drawn. So the edge aligns in, to the last whole pixel before the rows, and a cover in its column always fits inside that (`Tests/ArtColumnMarksTests.cpp`: 40 to 320 pt in eighths at 1x, 2x and 3x). A cover wider than its column still aligns out, as all of it has to be in, and that draw lays out rows.
- **The corrected claim: a 1:1 draw at any scroll.** The rect went through the window's coordinates, from a program drawing through `cacheDisplayInRect:`. The live view's raster is its own. With a 1 px checker, a strip across it drawn at a clip of 5000.25 or 5000.75 and read back through `CGWindowListCreateImage` at 5000: snapped in the window, the rect is at 5099.75 and 9 of 16 rows are grey with 4 breaks in the checker; snapped in the view, the rect is at 5100, with none and none. So it was never 1:1 at those offsets in the panel, and a strip could seam against the one beside it. In the view's own coordinates it's 1:1 into the layer at any scroll. What the compositor does with a layer scrolled to no whole pixel isn't covered by that. `scrollPoint:` in that same program rounds to whole device pixels, and `scrollToPoint:` doesn't, which is what `-scrollViewportToY:` calls. `-backingAlignedRect:` goes by the window too: for a y of 5100.3 it gave 5100 at a clip of 5000 and 5100.25 at 5000.25 and 5000.75. So AF3's column rect was half a pixel off the layer's grid there as well, and it now aligns in the view's own coordinates, as the marks do.
- **A decorator's change** marked `-visibleRect` since 0f8bd9b: rows out of view kept what they had, and a hidden panel marked nothing. It's `-setNeedsDisplay:YES` now. No provider exists in a sandbox run, so that's reasoned. It did ship in 1.x.
- **Left as they are.** The drop line's mark is one row and not a change to data. `prepareDecorationsForRowRange:` still takes a column-only draw's rows, so with a provider a strip moves the prepared range and rows re-bind when they come back: that costs a re-bind and shows nothing wrong, and no provider is in use here.
- **Not known yet.** Whether AppKit paints past the view in the panel: `# prepared_content` says. It showed nothing prepared in the standalone. If it does paint past it, the rows it painted use up their mark with what memory had then, and an answer marks them again, but a cover that's already there when they're painted is right as it stands.


## 2026-11-07: A promise asks for its path when it's read (AF7, D82)

The smoke at c2cc935 read what the section "What a drag start touches" left open: 19 of 20 text paths equal the resolver, and 1 names a mount that's out of date. So this happens in a real library, and with the text alone Finder would report those tracks as missing where 1.6.x found them.

Not run in the app or with a real drag. The class is under `Tests/DragItemTests.mm`, and what's marked "seen" is from scratch programs with the AF5 interposer, and with the real class where that's said. `smoke-check` reads a promise back on the real host, with `promise read back: N of M equal the resolver`.

- **The rule.** A promise's first read of a URL type asks `g_get_native_path` through `runGuarded`. With no answer, or a host on its way out, the text path stands. Either way it's remembered. A local file that goes as a plain URL is unchanged, and it's still the text that decides promise or plain.
- **A write and the list of types touch nothing.** `-[NSURL writableTypesForPasteboard:]` gave only `public.file-url`, for a file that's there and for a path that's gone, with no file call. So the text's URL is fine for that. With the real class the type list, the write and a read of the internal type made no file call and asked nothing. Written plain, the same class got `stat`, `faccessat`, `getattrlist` and `lstat`, as AF5 found.
- **What a read does.** AppKit asks the writer once, for `public.file-url`, and makes the other 5 types on the pasteboard itself, so a second read or another type doesn't come back. The remembering is there for a reader that asks for another type by name, and costs one property. Then it stats the path it was given: the resolved one, and never the text's.
- **The cost.** A read on main can now wait the resolver's 1 s as well as the stat it was already paying, per track. It breaks the rule that host calls don't go on the network path from main, on purpose: this is the one place, a read is what reaches the file anyway, and an in-app drag never gets here. Plorg and Queue Manager look for the internal type first, and `SimPlaylistView` takes the snapshot.
- **Off main.** AppKit asks the writer on the thread that reads, logs "synchronous promise fulfillment requested from a background thread" for each read, and doesn't need main: with main not serving, a read came back at once. So the smoke's sample reads on its worker, in its place in the gate, with the resolver inside that. That costs it some of what it proves. The worker's resolver call waits up to 10 s, and a real drag's on main gives up after 1 s, and the sample has no `SimPlaylistDragReads`, which stops a drag asking after one slow answer. So `promise read back` says a promise asks the resolver and hands over what it hears. It doesn't say a real drag hears it in time: with a resolver taking between 1 and 10 s and a stale mount name, the smoke passes and that drag goes to Finder by its text.
- **The writer no gate reaches.** The drag's own item is built by hand in `mouseDragged:`, and in a one-track drag it's all there is on the pasteboard. The smoke reads through `dragPromise`, and `Tests/DragItemTests.mm` builds one like it, so neither runs those lines. That's a hand check.
- **`fileURLWithPath:` decomposes a precomposed name,** and leaves a decomposed one as it is. The sample compares through NSURL on both sides, or a name in the other form would look like a wrong answer.
- **Sampling.** A mount name that's out of date belongs to one of the host's volume rows, so the sample takes the first track of each `mac-volume://` GUID first. That puts such a track in M only if it's read and the resolver answers it. It isn't read if its volume has no track in the first 200 of any playlist, if there are over 20 volumes and it's past those, or if its turn comes after the 5 s past which no track starts. `smoke-check` has `drag sample: N of M tracks read, the first track of N of M volumes`, and `the drag sample was cut` for any of the three. A track already going has no limit on its time: its read back stats on the worker, and on a share that has stopped answering that doesn't come back, so the launch's own wait is what ends that.
- **Retracting after a drop inside the app.** If the session's end point and its cursor are both over one of this app's windows, the pasteboard is cleared at once. `windowNumberAtPoint:belowWindowWithWindowNumber:` goes by what a mouse-down would hit. Seen with on-screen windows: an own window under one that ignores the mouse, as the drag image must, or under a clear one, is found. Another app's window, or none, isn't ours. 60 to 300 us. Both points are asked because no real drag has shown which the end point is, and a wrong yes takes a slow reader's URLs away, where a wrong no costs the grace as before.
- **A doubled slash** got past the text check, and the kernel reads `//` as `/`, so the existence check crossed the mount on main. Any empty component is no answer now, so the URL is promised. No host path is known to have one: it would take a hand-joined playlist entry.
- **What's left after the text check.** `AT_SYMLINK_NOFOLLOW_ANY` stops only at symlinks, so a mount reached by a name the table doesn't have goes through. The firmlinks in `/usr/share/firmlinks` all have their other name under `/System/Volumes/Data`, which is a no. That leaves a mount under a local folder, on the boot volume or on a local disk in `/Volumes`, in a path spelling its name in another Unicode form or a case beyond ASCII, and `/.nofollow`, `/.resolve` and `/.vol`. A name directly in `/Volumes` isn't in that list: with only the root as its mount by the text, it's a no. Seen on the data volume: a folder found through all four spellings with the flag on, and `/.nofollow/Users` and `/.resolve/1/Users` with it. No mount was tried behind them, and no track is known to have such a path.

What's left on main after this: a read of a promised URL, which is the resolver's wait and a stat per track, and a quit within 5 s of a drop outside the app. A text path that names a mount that's there and local, by another disk taking the old name, still decides from what it finds: plain if a file's there, left out if not. No case is known.


## 2026-11-07: Corrections from the fix batch's low findings (AF8)

Not run in the app.

- **What the second run is for.** Table v only had a first frame smaller than the real one, which can't clamp short. A first frame 3x the real one with an anchor at the end stops short by the difference in height, the real frame keeps that top, and only the second run gets to the end. So a panel shorter than the 300 pt placeholder needs it, and speed design 8's "intent consumed; later resize keeps position" would lose it: S18 and S22 have to keep that case when the open path moves. Rig has the second run as a call of its own, so this is the geometry and not the controller's timing: nothing here shows that the real frame is there by the time it runs.
- **Last step to all art, against what a trial's own draws show.** A screen done by the last step, then a later draw of it, read as that later draw. Then a draw past the trial's end, of anything, could make it 89 s or a flag. A later draw that shows as much doesn't take it back now, and one that shows less still does. With `draw_r4`, a draw past the end only counts where the trial's own leave it open. With none, a full draw with no placeholder past the end still counts first, so that's still 89 s on such a label. Visible art's cut branch applies, on the final screen only, as a flick passes others on its way. All 17 labels with a report come out byte-identical through the old and new script, the two flick labels included, as none has `draw_r4` on a flick yet, so these are checked on made-up events only.


## 2026-11-07: A clear's own count, drag edge cases and three art items (AF9)

Not run in the app. Cache rows are from a scratch harness that runs the real `AlbumArtCache.mm` over a fake host.

- **A clear's own count.** c9a56a2 had a recheck take the generation at its start, so that it lives through a mount, which left a clear with nothing that says "from before me" for a recheck. So one could write to the emptied store two ways. A read queued ahead of the clear's lane block runs after the clear's cancel, finds its row, and queues a recheck that takes the new generation. And a recheck that took the generation and then wasn't in `_recheckRunning` when the clear looked, or had finished and been displaced there, got no abort, so the lane took the changed generation for a mount and queued it again. A read and a change of tags now take `_clearEpoch` when they're asked for and hand it to any recheck they queue, and each is dropped from an earlier one, before queueing and before applying. A load carries none: it goes by the generation and `_loads`. `is_aborting()` no longer tells a clear from a mount. Red at the commit before, in all three cases, with the harness stopping a recheck just after its read of the generation.
- **Which errors mean gone.** The existence check counted every error but ELOOP and EINVAL as missing, so a local track in a folder this process can't search (EACCES, EPERM), an I/O error or a name too long dropped out of a Finder drag with no word, against its own comment. `access()` in 1.6.x did the same. Only ENOENT and ENOTDIR say a file isn't there now, and anything else is no answer, which is promised, so Finder has the say.
- **A mac-volume track is always promised.** Its display text went into the drag offer as if it were the file's path, and D82 showed this library has stale names. So text naming a local volume could become a plain URL, possibly to another disk's file that has taken the old name, or be left out, with the resolver never asked. No check is made on that text now. So on an external disk a track that's gone is reported by Finder rather than left out, as on a share, and a read pays the resolver, where a local disk should answer at once.
- **A drag's memory of a volume that isn't answering.** A read asked the resolver per promise on main, each up to about 1 s on a share that has stopped answering, so a drop of 500 tracks could hang main for minutes in the resolver alone, ahead of AppKit's stat. `SimPlaylistDragReads`, one per drag and shared by its promises, stops asking once one call has taken over 0.5 s or had no answer, and the rest read their text paths. The cost: it stands for the whole drag, so a track on another volume or a stale name after the first slow call goes to Finder by its text, and Finder then reports it missing. AppKit's own stat per URL remains, and is what a dead share still costs. The first track has two writers, the drag's item and the list's, each with its own `urlAtRead`, so it paid twice: the drag's item now reads through `sameTrack`. Injected resolver in `Tests/DragItemTests.mm`, 7 red at the commit before.
- **The grace counts from the last read too.** It counted from the session's end, so the pasteboard could be cleared between two slow reads, and Finder would copy part of a selection with no error. Now the promises go once 5 s have passed since the end and since the last read, and at 2 minutes from the end whatever's reading, so a quit isn't left exposed for ever. The stamp a read makes as it starts isn't enough, as most of its time is still to come in the resolver and AppKit's stat: a main-queue block makes another once main is free again, and it's queued ahead of a retract that came due meanwhile. A retract already queued as a read begins still clears after that read if it took over 5 s. A quit within that time pays what it did, and a selection still being read at 2 minutes loses the rest, with no error.
- **No-art check ahead of the stand-in walk.** A cover without its exact size walked every size held, up to 481, building a vector and a key per size, before the no-art check, so one with no art paid that on every draw on main. The no-art check is first now. Something did rely on the order: its branch returned the stand-in, and a cover waiting for its next try can be held at another size, when a fetch at a new size fails with the row gone. So that wait still walks, and only a cover known to have none skips it (`hasConfirmedNoArtForCover:`). Otherwise the only change is a confirmed cover with an image held at another size, which draws nothing where it drew that. That takes a recheck's not-found landing across a mount, as its hop then leaves the images, or an image the budget refuses, over 32 MB, which 512 px can't be. The probe's reading of a draw goes the same way. The draw path isn't in a test, as it takes the host; the harness has the cache's answers.
- **The hidden branch of the redraw.** AF6's marks made it redundant: `artDidChange:` marks all of the column on a hidden view, as its visible rect is empty, and the whole-view mark on top made a return draw every cell. Seen in a standalone on the panel's layer setup, hidden at the scroll view, its container and a page above that, using the real `artColumnOutsideView`: no mark draws nothing on unhide; the column mark alone draws once, dirty 80 x 600, at the top and scrolled to 50,000; 20 marks while hidden draw nothing; the whole-view mark draws 800 x 600. So it goes. One thing the standalone found, that dropping it outright would have broken: a panel hidden in the 16 ms between the answer and the redraw has had only what was outside the view marked, and drew nothing on unhide. So an empty rect marks again, and then it draws once. Not run in the panel.
- **Style 1's header text.** It worked out the art's left edge by hand, from `_albumArtSize` and with no move to a whole pixel, so at 1x with an odd gap the text the comment calls aligned with the art sat half a point off it, since AF1 snapped the art. It's the same two calls as the art's rect now. At 2x with whole-point metrics nothing moves, as both land on the half point they were on. A cover in a group too short for the configured size is smaller and centred, so the text isn't at its edge, as before: going by the group's own art would move text at 2x. `SimPlaylistView` isn't in a test: `Tests/ArtSizeTests.cpp` has the two calls.
- **A cover file's size.** Cover files beside a track were read whole with no limit, and four workers can do that at once. A stat, which also does the job of the check it replaces, says the size first: over 128 MiB is Failed and not Not found, so it writes no no-art row, gives way to the next name and the manager, and logs one console line per file, however often it's retried. Harness rows on sparse files with a real JPEG at the start: a byte over, the limit itself, the next name, the manager's image, a file of mode 0 told by its size alone, a stored row left as it was through a recheck.


## 2026-11-07: A deadline on looking at the mount, and words put right (AF10)

Not run in the app, and no launch: the self-test and the report's check are all that ran these.

- **A look at a mount.** A `-d` or a stat on one that has stopped answering doesn't come back, and the driver did both ahead of a launch's own timeout. So a process of its own does the looking, and `read -t` on a process substitution bounds the wait for its line, at 5 s. A timeout is a result (`stat_ms=timeout`, `no answer in 5 s`), and the process is left to end when its stat does, one per check. A real stat can't be made to hang in the self-test, so a sleep stands in for it in the same process, and it hasn't been tried on a real mount that has stopped answering.
- **What holds a capture open.** A process left behind keeps every stream it inherited, and a caller's `$(... 2>&1)` waits for those. A redirection on a function call isn't enough, as bash keeps the originals for the way back. `exec </dev/null 2>/dev/null` inside the process is.
- **Bash 3.2 reads quotes in a comment inside `<( )`.** An odd apostrophe in a comment there gave no syntax error. It paired with a later one, and `stat_ms` came out empty on every launch. So those bodies are functions.
- **The report on a no-`draw_r4` flick** can still read 89 s from a full draw past the trial's end, where its own strips were clean. The doc says so now and a check row holds it, as all of those labels are from before and the numbers have been reported as they are.
- **What a smoke launch's polls count.** `launch` polls once and `wait` polls on entry, about 0.1 s apart, so counting every poll gave 3 on a launch of about 2 s, and the FAIL D90 set out to stop stayed. D90's 2 was the poll log's distinct seconds, which isn't a count. It's `wait`'s polls now, about 1.1 s apart. From the 36 smoke launches in the old folders, by when `wait` returned, so modelled and not from a launch on this count: with 1 poll, 1 of 7 never showed `config.sqlite`; 2, 2 of 15; 3, 3 of 8; 4 or more, 0 of 6. Counted over all 613 folders, whatever kind of launch each held, the 3 read 3 of 36, which hid it. Below 4 is the INFO, one past what D90 asks, as 3 polls can miss it too.

## 2026-11-07: Last small items from the art round (AF11)

Not run in the app, and no launch: the self-test, the test suites and the builds are all that ran these.

- **The third look at a mount.** `capture_refshots.sh` had the same `-d` as the two drivers AF10 bounded, in its preflight and after each capture, with no timeout around either. It goes through the same kind of process now. Not answering in 5 s at the start is a refusal, as with `measure_open_path.sh`, and after a capture it's exit 2 with nothing stored, as a mount that has gone is. As before, a sleep stands in for the hang in the self-test, and it hasn't been tried on a real mount that has stopped answering.
- **What a cut sample can hide.** A stale mount name belongs to a volume, so a sample stopped by its deadline with every volume's first track read can't have left one out, and the smoke's suffix was false there. It now prints where a volume went unread, or where a playlist looked at in part could have hidden one, as such a volume isn't in the count at all: a large library has that on every launch, so the suffix stays there, and it's true. The sample notes everything when it ends, so a hung share held until the launch's wait leaves the same `no record` as an old build, and those lines now say both.
- **`CHECK_EQ` on a double.** It casts both sides to `long long`, so `DragItemTests`' retract-wait table compared whole seconds and took 0.9 s left for they go now, and "off the run loop, nothing has moved it" passed for anything inside the same second. `CHECK_DOUBLE_EQ` compares exactly. A scratch copy with a grace of 5.9 s, and one with an off-main stamp 5 ms after a read, pass every row on the old check and fail 6 rows and that row on the new. The ten other rows with a double in `CHECK_EQ` (`PlaylistViewportSessionTests`' `y`, `SimPlaylistSettingsTests`' widths) went over to it too, and `CHECK_EQ` now has a `static_assert` against a floating type on either side, which is what found exactly those ten.

## 2026-11-07: Detection on metadb_v2, with the shadow check (S16)

Not run in the app: the builds, the test suites, the report's check, the self-test and a dry run of the driver are what ran this. The orchestrator's gates are the shadow check, the in-flight trial, the shots and the timing labels. `Integration/GroupDetectionService.{h,mm}` is `LayoutDetector` on `metadb_v2`, and the three workers, `completeLayoutForCache`, `recomputeGroupDurations` and its call sites have gone.

- **What's read how.** A job's patterns are compiled once, on the thread that asks. A worker reads 2,048 tracks at a time with `queryMultiParallelEx_` and `formatTitle_v2_`, as `sort_by_format` does, without its `tfhook_sort`, which only adds `$rand`. `format_title` went without a hook here too. A sync prefix reads with `queryMulti_` on main, in one call. `kBatchedMetadbReads` makes every read the old loop, for the shadow check's other answer.
- **The handle list's `operator[]`.** `sort_by_format` indexes its list through the list interface, which returns a reference-counted copy per call. Here the callback goes through `metadb_handle_list` itself, which returns a reference, so no thread touches a track's count.
- **The reads clear what they hold first.** Strings are reused across chunks for their capacity, so a track with no callback would otherwise keep the header of a track in the chunk before. The SDK says every track gets one, and the shadow check counts any that doesn't, as `unanswered`.
- **The sync path, S16's shape of it.** The prefix goes on showing what it showed, and the worker that follows detects the whole list where it used to go on from the seam: `continueLayout`'s tests had already shown the two equal, so it's gone with them. That worker reads up to 5,000 more tracks, off main, for no state to hand across a seam. S18 takes the prefix away.
- **A prefix has durations now.** The walk gave the prefix's last group the length of everything to the end of the list, which is how a walk over 45,000 tracks came to be on main for an anchor of 40,000 (551 of 588 ms in the baseline). It now counts what's read. So until the whole list is in, that one header shows a shorter time. It's off screen unless the anchor is within a screen of the prefix's end, and no shot or report row can see it, as they read after detection. The numbers are cut to 0.1 s where they used to be raw, which can't change a time shown.
- **Off main, one at a time.** A private serial queue at user-initiated, as speed section 3.3 says, where the workers were on the default global queue. A job takes a token, and a new one cancels the last. Cancelled goes by the token and the gate's flag, per chunk, with one more look on main before its completion, so `cancelAll` stops a running job within one chunk's read and a queued one before it starts. A job's `GateHeld` owns its list, its compiled patterns and the metadb, so they go before its place does.
- **Against the design.** `LayoutDetector` is in `DetectionCore.h`, not `PlaylistHost.h`, as it takes `IndexRange`, which is there. `Job` has what's used: no id, epoch, ref or `ChangedTracks` until S20 needs them. A cancelled job doesn't call `Done`, and a result is never null, where the design had null for both: nothing here had use for a call that says nothing. `detectPrefixNow` is added, and S18 takes it out. Durations were off main already (D58), so this takes away the prefix's walk, the last one.
- **Timers.** Moved with their code, by path, and each path's completion still ends its hop. `dur_handles` has nothing left to time, and stays in the list with no mark. `dur_walk` marks the setting of the array, so the report's Durations row goes on existing, and reads what's left on main. `job_compile` is new, for what a job adds on main. The report says all that once a label shows `query_returned`.
- **`dynamic_cast` in `handlesOf`.** `TrackList` has no SDK in it, and its one real kind is private to `SdkPlaylistHost.mm`. A list of another kind is a programmer's error, and this throws, inside the guard on a worker.

- **The in-flight trial's overlap goes by the query's number.** The plan's "a `query_returned` before `quit_requested`" is written for one query, and detection makes one per 2,048 tracks. Reading it across the job would put the quit in the first chunk or nowhere, and that chunk is over in a few ms by estimate, as main finishes the open. So each query sends main a hop, and the first to find its own query out quits. That also leaves the most of the list unread when the gate closes. If main is busy for all of the read and no hop finds one out, the trial's 60 s timeout quits in the last hop's query, so the events read as the plan's no overlap and the driver tries again. Not run in the app.

Tools: `measure_open_path.sh --shadow` and `--inflight`, `probe_sandbox.sh quit-check`, `probe_report.py --inflight-verdict`, the report's two tables. See "Shadow check" and "In-flight shutdown" in `docs/OPEN_PATH_PROBE.md`.

What to read from the gates, as nothing here has a number yet. The hit path should read about the same, as it only reads through this off main. OS-cold first paint at 50k deep is what should move: its loadView held the walk and 5,000 `format_title` calls on main.

## 2026-11-07: Estimated groups, and what reads a group (S17)

Not run in the app: nothing commits a window until S18, so the guards only run there. `Tests/EstimatedLayoutTests.mm` has P4, keyboard moves and drops, on the real models. The view's own guards are on S18's manual list. What everything does with an estimated group is in `docs/GROUP_SUBGROUP_DETECTION.md`, "Estimated Groups".

- **Against the design.** It names four guards and says selection, keyboard and drag need none. Those hold. Reading every user of a group number found two more: a duration goes by the view's number, so a window's would land on the wrong header, and the art plan's walk needs a range clamped to the detected end and not intersected. `DisplayLayout` has no `groupDurations` as the design's does: `displayGroupDurations` works them out where they're pushed, as validation can change durations with no push of the layout.
- **K is an argument with 0 meaning none.** A window at the top of a list has the same shape as a sync prefix, and the prefix has to go on showing what it does until S18, so only K tells them apart. A first start past 0 can't be shown any other way and takes 8 with no K. S18 can pass K always and drop that rule with the prefix.
- **K has to be kept with the window.** A settings change derives again, and a new K would renumber the groups, which a badge and a duration go by. S18 keeps the one it chose until the correction.
- **Estimated padding is for K tracks,** as the design says, also for a last estimated group that's shorter. The groups in question have no art, and it's one call to the real function.
- **What a push costs, -O2 standalone, median of 25, derive and then the model's rebuild, K 2 as the worst case:** 10k, 0.29 and 0.36 ms; 50k, 0.81 and 1.02 ms; 200k, 2.80 and 3.72 ms. At K 8: 0.19 and 0.24 ms at 50k. So that's not what a window's first paint will wait on.
- **Tooling.** Grouped paint now also takes no estimated group in view, through a new bit in `draw_r3`'s flags, and the probe's group count and art rects are detected groups only. Old labels never set the bit, and read as they did.

## 2026-11-07: Anchor-first open (S18)

Not run in the app, so no number here is from this commit and the view's estimated-group guards still haven't run. What's measured is from the `s16-t1` label, read per track. A miss now takes a snapshot, works out where the list lands, commits `detectWindowNow`'s window around that track with estimated groups around it, restores there before any draw, and detects the whole list off main. `-continuationDidFinish:` commits that with what's in view held to the pixel. The sync prefix, its 5,000 cap, `detectPrefix`, the flat rows and `Path::Async` are gone. See `docs/GROUP_SUBGROUP_DETECTION.md`.

- **What should move, going by the rates below.** A window at 22 pt rows reads about 250 tracks, 64 + 1 + 55 + 2 margins of 64, against up to 5,000 for the prefix: at a first read of warm pages about 12 ms where the prefix took 235 ms at 10k, so a first visit's first paint should fall from 244 ms to under 100, and 50k's from 50 ms to about the same. Full detection doesn't get faster: 726 ms at 10k on a first visit is off main, and now behind what a user sees. If a miss row still reads slow, `kBatchedMetadbReads` against the loop on a first read gets measured then (D103).
- **Against the design.** It has `openActive` in the session. The open stays in the controller, as the commit and the six fields are S22's, and two holders of one state wouldn't stay in step. What the session decides is shared instead, as `classifyOpen` already was: `restoreIntentFor`, `kWindowTracksBefore`, `windowTracksAfter`, `openNeedsSecondRun`. Tests use those and a real `detectWindow`, and Rig's paths are the controller's. The design's floor of 1,200 pt is also taken up to the screen's height, as a first load has the placeholder's frame and a tall panel would otherwise have estimated groups at its bottom. `_currentPlaylistInitialized`, one of S22's six, had no reader left, so it's gone now.
- **A first visit with no saved position (D9, D57, D71).** Lands by the focus from the host, as the view doesn't have this list's yet on the way in, or at the first track with none, which is the top. Every path does that inline: a miss, a hit, an ungrouped list. So no draw is at the outgoing offset. Corrected in AF13: that's not to say a first paint is positioned paint on a miss too. See the next point, and "What a first paint leaves out" under that date.
- **The second run.** Only for a panel with no window yet, so it hasn't its real frame: `openNeedsSecondRun`. A first frame taller than the real one stops short of an anchor near the end, and the real frame keeps that top (AF8), and table v has that on a miss too. A cold start's first draw comes before that run (events in `s16-hit`, from `load_view_b`: `frame_cb` at 64 ms, `draw_b` at 96, `restore_deferred` at 133), so in that corner the first draw is still short by the difference in height, as it was. A re-apply on the frame change would get there first, but it needs its own end point, and nothing here says the corner is common. A switch lands once, so `Deferred restore` should be gone from a switch's column.
- **S14's low, a long group.** A walk that runs out of the 64-track margin now goes on by itself in steps that double, and `WindowReads` keeps what's read, as a source's reads only hold until its next prepare. No track is read twice. A group of 65 past the window reads 193 tracks in 2 queries, where S14 read 4,226. Each step is one query, on main.

| Group runs past the window by | Reads, on top of the window | Queries |
|---|---|---|
| Up to 63 tracks | Both margins, 128 | 1 |
| 64 to 127 | 192 | 2 |
| 128 to 255 | 320 | 3 |
| 1,000 | 1,024 + 64 | 5 |
| Past the cap, one side | 2,048 + 64 | 6 |
| Past the cap, both sides | 4,096 | 11 |

  Rates from the prefix's 5,000 tracks at 10k in `s16-t1`: 195 us a track OS-cold (975 ms), 47 on a first read of warm pages (235 ms, first visit), 14 app-cold (69 ms). So the worst case, a group past both caps, is about 800, 200 and 60 ms on main. That's bounded and not under 100 ms, for a group of over 4,096 tracks on a list with no layout file. These are the high end: the 50k fixture's first 5,000 took 33, 41 and 11 ms in the same label, which is 6 to 30 times less, so a rate goes by which tracks are read and what has read them. The caps are `kWindowWalkCap`, and the report's `Sync detection: tracks read` and `queries` show what a label's did.
- **A window that can't find its group's start** commits from the cut with what it read: the right text, the group's real rows, maybe a subgroup at the cut, no time, and estimated groups before it. Its cut is at least 2,048 tracks from the target, so it's only seen by scrolling there before the whole list lands. Art there asks for the cut track's cover until then.
- **Durations.** Only what's known. A group read to both its ends has its real time. An estimated one and a cut one show none. The whole list's landing puts in the rest. So a first paint shows no wrong time, where the prefix's last group could show a shorter one (D101).
- **Art, read through.** The plan reads the groups committed, the detected part only, and memory and the store answer by key, so a real group asks as it would in a full layout. An answer redraws the column as ever. The landing moves the layout generation, so the next draw plans again with the same keys in view and more overscan, and `setWantedVisible` keeps what's wanted. The flick and return trials run after a revisit that has settled, so they only see a full layout, and go by `probeEachArtRectInView:`, which gives detected groups only. Neither depends on what S18 changed. A miss's art is what `--matrix miss` reads.
- **Scrolling or dragging the knob into the undetected region** is section 5's: rows as ever, blank bands for headers and padding, nothing on demand. A correction during a knob drag holds the track and moves the knob under the mouse, so the next drag event goes by the knob's new place, as a merge with a prefix did. Its deferral is S23's.
- **K** comes from what the cache has for this list, then the window, then 8, and stays with the window, for a settings change's derive. `lookup` now keeps a file that doesn't fit in memory, so a list whose count changed while nothing ran pays one decode and not two. With no prefix to tell apart from a window, whatever isn't full shows estimated groups.
- **Timers.** `sync_*` now time the window, `cont_*` its correction, and `complete_sync_merge` ends it. `async_*` and `complete_async` stay in the lists with no mark, as `dur_handles` does, for labels from before. Their code went: nothing moved.

Tools: `--matrix miss` and `prepare-run --no-layouts`, the report's "A miss against its target", `First paint where it lands` from a new `focus_index` on `trial_end`, and `Sync detection: tracks read` and `queries`. The art store stays through `--no-layouts`, though the plan's wording predates it being in that folder: a list with no layout file can have its covers, and it isn't what the row is about.

On the manual list, unrun: a click on an estimated header and art column during detection, a draw of one, a badge, a knob drag into the region and a correction landing during it, a cold start on a miss with a panel shorter than the placeholder, and a first visit on the daily profile. AF13's `--estimated` takes the click, the draw and the badge off that list, and adds Focus Playing Now into a list with no file, a quit during detection on a first visit and a grouping preset change on a large list.

## 2026-11-07: What's held across a correction (AF13)

S18 commits a window on every miss, and its correction holds the track on screen to the pixel while it renumbers every row. So whatever holds a row across events now has a case for going wrong on any deep first visit, where it took a resort before. Read through the view and the controller for what's held from one event to the next:

| What | Held from, to | As | What a correction did to it | Now |
|---|---|---|---|---|
| `_pendingClickRow` | `mouseDown:` to `mouseUp:` | Row | Selected another track, or a header, which did nothing | `PlaylistSelectionModel`'s held click, a playlist index. `-rebuildFromPlaylist...` drops it through `-tracksMayHaveChanged`, as every change to a playlist comes through there and a correction doesn't. A row isn't checked: the index can't be a header, as only a track already selected gets held |
| `_dropTargetRow` | `draggingUpdated:` to the next, and `performDragOperation:` | Row | The indicator at another place, and the drop at another track | Cleared in `-applyDisplayLayout:`, so at most one draw has no indicator, until the next `draggingUpdated:`, which AppKit sends while the mouse is still. `performDragOperation:` asks from `draggingLocation` over the rows as they are |
| `_dragStartPoint` | `mouseDown:` to `mouseDragged:` | The view's y | **Not on the brief.** The y moves by however far the rows did, so a press with no movement past the 5 pt start a drag at the next event | `_dragStartInWindow`. A scroll wheel turned with the button down no longer counts towards the 5 pt either |
| `_decorPreparedRange` | One draw to the next | Rows | Nothing: `-pushDisplayLayout` resets it | As it was |
| `_artPlan`'s group range | One plan to the next | Group numbers | Nothing: `layoutGeneration` is in the same comparison, and a push moves it | As it was |
| `_scrollAnchors`, `_pendingCenterIndex`, a drag's snapshot, the selection, focus and anchor, the formatted values cache | Various | Playlist index | Nothing: a correction moves no track | As they were |
| The art column's marks | One draw to the next | The layer's own y | Nothing: a push reloads and draws all of the view | As they were |

A double-click finds its row from the point when the mouse comes up and uses it there, and so do `rightMouseDown:` and the tooltip. A drag's row goes to the delegate in the same call, which turns it into an index.

`mouseDown:` drops a held click too, for a `mouseUp:` that never came. Classic is the same but for the wheel above, and one more corner: a drop now goes by where the mouse is at the drop, where it went by the last `draggingUpdated:` before it, a difference with no correction only if the mouse moved in that moment. An outside drag over the list could show the focus ring for the one draw with no indicator, as that goes by `_dropTargetRow < 0`. No shot can move: none has a press or a drag in it, so this isn't an R commit.

`Tests/PlaylistSelectionModelTests.mm` has the held click, and `Tests/EstimatedLayoutTests.mm` both across a real window and its correction, where the row from before names something else. Not run in the app by this commit: the next one's trial has a click straddle a correction, and a drop across one stays on the hand-check list.

## 2026-11-07: A trial for the estimated state (AF13)

Tooling, D21. Not run yet: agents don't launch the host, so the gate is the orchestrator's `measure_open_path.sh --estimated`. See "Estimated groups, held" in `docs/OPEN_PATH_PROBE.md`.

- **Why a hold.** The guards S17 added only run while a window's up, and on a first read of 50k that's about a second, so a hand can't look at them steadily and no timing trial looks at them at all. A worker held before its first query keeps the window up for as long as the trial likes, in nothing but a probe build.
- **What a blank band is.** The hand check says no text, time, badge, line or art. Counting look-ups would only say what the guards are written to do, so the trial draws what's in view and asks if a band's pixels are all one colour, next to a real header that has to not be. So a wrong draw of any kind fails, one nobody thought of too.
- **Clicks stop at the view.** `mouseDown:` and `mouseUp:` with real `NSEvent`s, and not `-[NSWindow sendEvent:]`: that makes the window key, which in a sandbox next to the daily instance would take focus from the user, and the guards are all in the view.
- **Against the brief, more of it.** It asks for the anchor and the window's rows at the release. The hold also makes the one thing that can't otherwise come at a known moment, a click straddling a correction, so item 1's fix gets a look in the app. And a second launch quits with the worker held, since "must still let quit go" should be seen to and `quit-check` is there.
- **The provider** is the probe's own, as `DebugDummyDecorator.mm` is `#if DEBUG` and a probe build is Release. Only with `SPL_PROBE_DECORATOR=1`, set by `probe_sandbox.sh launch --decorator`, so no other label has a gutter or a decoration in it. It's read from the environment and not the plan, as nothing on a cold trial's start touches a file.

Also moved: `writeReturnWindowPng` is now `writeWindowPng` with a name and a tag, and `--inflight`'s `quit-check` goes by a `QUIT_CHECK` in the driver that both modes set.

## 2026-11-07: What a first paint leaves out (AF13)

The report's two rows on a first paint read as if every open lands once. For no anchor, `Positioned paint` is the first paint by definition, and `First paint where it lands` only asks whether the focus is within the first draw's rows, so a cold start that moves after its first draw shows nowhere. So S18's "first paint is positioned paint on a miss too", which reads that way in this file and in the docs, has two exceptions, both on a panel with no window yet, whose first restore runs on the placeholder's frame:

- **A cold start with no saved position and a focus** centres on the placeholder's clip height. The second run centres on the real one's, after that first draw. It's a jump of half the difference in height, and the focus stays in view.
- **The taller first frame.** A first frame taller than the real one stops short of an anchor near the end, and the first draw is short by the difference (table v, the S18 point above).

No change in behaviour. The new row, `Moved after the first draw`, in rows, and in px at the same top, says how far, the most of a cell's samples, and a move on a list with an anchor is flagged. It goes by the first and last draws with the window visible, so a cold column sees only as far as the host's switch, and that leaves it almost nothing. Over all 59 labels with a cold sample so far, 597 of the 598 the host cut have one draw before the cut, and the second run comes after it in 491 of the 492 that have one. The other sample has two draws at the same top. So a cut sample with one draw shows `n/a`: it first shipped as a 0 that read as measured.

So neither exception has a number from this row in the sandbox. The taller first frame shows as a `FLAG` on `First paint at the anchor`. The centring shows nowhere: `First paint where it lands` passes it, and no trial in any column has a focus with no anchor, so it joins the manual list. A switch has the whole trial, and there the row does its work: against some labels from before S18, a first visit or a revisit at a deep anchor has a first draw far short of it, and then the anchor.

## 2026-11-07: Coalescing (S19)

Not run in the app. A turn's item events and metadb notes reach the panels as one flush: the callbacks turn masks and orders into ranges while they're good and note them in `PlaylistChangeFlush` (Core), the first note arms one hop to main, and every panel gets the same `PlaylistChanges`. Each flush is still a full refresh; S20 applies the deltas.

- **The order.** Every other host event reaches the panels through `dispatchToControllers`, which flushes first, so no handler reads rows from before an edit the host has already made, whichever block the main queue runs first: switch, set-changed, selection, focus, new track, stop, queue. A detection answer's hop flushes first too, and the answer is dropped if that refresh cancelled its job. `Tests/PlaylistViewportSessionTests.mm` has q and r and the flush-first, in-flight and two-panel rows. They reach a stand-in, `Shared::deliver`'s flush and `Rig::onDetected`'s, not the product's two call sites (`dispatchToControllers` in `PlaylistCallbacks.mm` and the answer hop in `GroupDetectionService.mm`): without either flush in the stand-in they fail, and no test reaches the product's own.
- **Against the design.** It names an ensure-visible handler: there's none, as nothing subscribes to it (D45). It keeps `-handleItemsRemoved:` and `-handleItemsAdded:` as per-event blocks for the Finder logic: that left the panel in M4, its own blocks stay as they were, and table r has the order, so the two handlers went. `on_items_replaced` was subscribed in phase 0 and now notes a modify. A flush that finds another playlist active is that switch, through `-openActivePlaylistIfDifferent`, so the pushed-focus reset and selection tracking come with it whichever block runs first; an item block that ran ahead of a switch used to rebuild without them. A note the accumulator finds nothing in, such as a reorder that moved nothing, still refreshes, as its event did.
- **A tag edit.** One filter, one decoration drop, one rebuild and one job, where it was two of each. That rests on the host firing `on_changed_sorted` and `on_items_modified` in one turn, which is the design's reading of the SDK and isn't measured: no trial makes a tag edit, and the media rule keeps the sandbox from making a real one.
- **Timers.** `h_added`, `h_removed`, `h_reordered`, `h_modified` and `h_metadb` are marked once a flush, ahead of the panels' rebuilds, with the events taken in `a` (`h_metadb`: tracks in `a`, notes in `b`), where each panel marked each event. A burst is one `rebuild`, so a perturbed trial's "rebuilds" reads smaller and the flag stays. `cont_hop` and `val_main` hold the answer's flush, and one it cancels has no end, as a cancelled job's never had. `rebuild_b`, `groups_complete` and settled are as they were.
- **By hand.** A tag edit on a track in view: one refresh, the groups follow, the viewport holds. One during a first visit's detection: the groups that land have the edit in them. Remove a multi-selection, reorder by a drag, and a Finder open in each override mode: the list ends right and the view doesn't jump. Two panels on one playlist through an edit: each keeps its own place.

## 2026-11-08: Incremental (S20)

Not run in the app: the builds, the test suites, the report's checks, the driver's self-test and a dry run are what ran this. A flush on the list on screen no longer rebuilds it. `planRefresh` (`PlaylistDelta.h`) decides, and `-applyEdits:waitingForTracks:` in the controller does the work, as the open stays in the controller until S22. The metadb's tracks are looked for off main.

| The layout up | The flush's deltas | What happens |
|---|---|---|
| Full | Edits `applyDelta` can shift | The span they touched is read: inline on main within `kInlineSpanTracks`, cached; past it the shifted layout goes up and the span goes off main, cached when it lands |
| Full | replaceAll, or notes that don't follow on from the count | Opened again at the held anchor, as a refresh did: the full layout kept and validated if the count is the same, a window if not |
| A window, S18's | Edits that keep a track clear of it each side | It moves as a whole; its correction starts again |
| A window | Anything else | Read again at the held anchor; its correction starts again |
| Any | No edit at all (a reorder that moved nothing) | Nothing |
| None, or no grouping | Any | Flat rows of the new count |

- **(a) A shifted layout is never cached.** `_rawDirty` marks one whose span is still out, and `-storeFullLayoutForRef:` puts nothing while it's set: inside that span its groups and text are what's left from before the edit. A layout is put when its span is done, inline or off main, or when validation's answer lands. A switch away saves what the store had. A tag edit on a list closed before its span landed then shows the old groups at its next open until validation, which is the design's row for a tag edit while a list is closed. Groups a refresh keeps up for validation, after a sort or another replaceAll that kept the count, are dirty over the whole list until its answer lands: a span built on them would get a fingerprint taken on the sorted list and pass at the next open with the old groups (found in review). So an edit or a found track meanwhile reads the whole list, inline within `kInlineSpanTracks`, otherwise through validation started again, and a lookup that finds nothing leaves that validation to land. So it does for a span past `kInlineSpanTracks` with a validation out, which reads it with the rest and started after it: started again, it was cancelled at each note for tracks in no list, and under a stream of them never landed (FX3). Only a shorter span an edit left with a validation out, waiting for a lookup in the same flush that finds nothing, is read at once, inline (FX3). What that puts carries the epoch what's up is known right at, which for a hit still to be validated is none, so it's never taken as clean, and validation starts again behind it.
- **(b) An edit that lands before a window's correction.** The window moves if no edit reaches its tracks or the track either side of them, a rule on the dirty span a track wider each way (`reaches`), which a removal two tracks before the window fails though it need not: then it's read again, which is right too, and costs a window's read.

| What lands before the correction | The window | `detectedBegin`, `detectedEnd` | K | The correction out |
|---|---|---|---|---|
| An edit a track or more clear of the window either side | Moves as a whole, nothing read | Move by what came or went before them | Kept | Cancelled, started again on the list as it is |
| An edit in the window or on the track either side | Read again on main at the held anchor | The new window's | As for any window: from the cache's stale layout for the list if there is one, the same K then; otherwise the new window's average, or 8 | Cancelled, started again |
| replaceAll | Read again at the held anchor, its index kept | The new window's | As above | Cancelled, started again |
| A metadb note for a track in it or next to it, no playlist event | Read again, if the window was read before the note | The new window's | As above | Started again |
| A metadb note for a track elsewhere in the list | Kept | The same | Kept | Started again if it began before the note, as it may have read the old tags |
| A metadb note for no track in the list | Kept | The same | Kept | Left alone, and its answer lands |
| The list emptied | Flat rows | - | 0 | Cancelled |

- **(c) The inline span's size, worked out from the rates and not timed.** A first read of a track was 47 us at the high end (the 10k fixture's first visit in `s16-t1`, 235 ms for the prefix's 5,000), 8 us for the 50k fixture's first 5,000, 50 to 65 us in D103's no-layout matrix, 195 us OS-cold. D104's miss read 254 to 269 tracks in 9.2 to 11.5 ms of first visit, open and all, so at most 45 us a track there. At those rates 512 tracks are 24 ms at 47 us and 33 ms at 65 us, one and a half to two frames at 60 Hz (16.7 ms, 8.3 at 120 Hz), and 100 ms OS-cold. 256 tracks are 12 and 17 ms, so `kInlineSpanTracks` is 256. What a span may read is `spanReadBound`, worked out from the shifted layout before anything is read: from the group holding the track before the dirty span to the first start past it sure to stop the scan. A one-track edit on this profile's albums of about 7 is two groups and a track or two, about 16 tracks, under 1 ms at 47 us. A span the list has already read this session costs a fraction of a first read. The commit after it, a derive and a push, is 0.8 to 1 ms at 50k (S17). The list taken again for it is a handle copy on main, as validation's was before (`delta_handles`, unmeasured).
- **The track on screen holds (D8, table x).** Before the layout changes the viewport's first track, or what's held for the list if the viewport isn't a position yet, goes through `translateIndex`: a track on screen stays still when tracks come or go above it, and a removed one gives its next survivor at the same offset. It's kept as the list's anchor, so a restore still to come lands on it, and a pending center moves with its track. A replaceAll keeps the index.
- **Metadb notes, off main (M11, L10).** `-changedTracksAreOnScreen:` went: a handle copy of the list and a set lookup per track on main, in every panel, for every note. `findTracksAsync` walks the list held from the last open or edit on a queue of its own, so it neither waits behind a job nor cancels one, and answers on main after the flush its hop takes first. Nothing found changes nothing. Tracks found are read in a span, with any span an edit left joined in, or, on a window, read again if they're in it and it's older than the note, and a correction older than the note starts again. An answer older than an open is dropped, as the open read the list after the change; one about a list taken again since is asked again. At most one is out per panel (FX3): notes while it is join one set, with how things stood at the newest of them, that goes when it's back, or with it if it's sent back to a list taken again, and an open lets go of that set. So a burst of flushes while one is out costs two lookups, where each flush added one and each edit sent every one out back again.
- **One tag edit, one detection.** When the list's modify comes in the same flush as the note, its span waits for the lookup and is read with what it finds (`delta` path 6). That rests on the host firing `on_changed_sorted` and `on_items_modified` in one turn, the design's reading, which no trial has shown.
- **Decorations after the lookup, only for tracks found,** and not at all if an edit's refresh since the note dropped them all, the tag edit's case, so D42's redundant drop is gone. **Art stays as the art batch put it:** `AlbumArtCache`'s invalidation runs in `on_changed_sorted` for every track, before any panel, as what's in memory is shared and outlives every panel; the design's "art after the filter" predates it.
- **Against the design.** `applyDelta` and the window rule live in Core and are shared with the tables, as S18 shared `restoreIntentFor`; the open and the commit are still the controller's. `LayoutDetector::Job` has no `ChangedTracks`: the lookup is its own call on its own queue, as a lookup that cancelled the correction would cost an unrelated note the correction, which S19's table rules out. `ChangedTracks::positionsIn(list)` is the design's `tracks->positionsOf(changed)`, as `TrackList` has three kinds. The design's threshold of 512 is 256. Its window budget, "the same at 49,000 as at 100", holds at 1,000 and 49,000 and is less at 100, where the window's reach runs into the list's start. A replaceAll that keeps the count still shows the old groups until validation, as before, and only one that changes it shows estimated groups. A flush that is also a switch doesn't apply the outgoing list's delta: its stored layout is the one from before, which S21's dirty marks are for.
- **Tests.** `PlaylistDeltaTests.mm`: a window that moves, P6 for a window and composed, `spanReadBound` against every span P6 reads, `reaches`, `planRefresh`. `PlaylistViewportSessionTests.mm`: table x, an edit while a window's up, a full layout's spans, the counting budgets on a 50k fake (a one-track edit within 2 x group size + 4 header calls, the same at 49,000 as at 100), and P2, P3 and P6 through the panel, where the fake runs `detectFull` and `detectSpan` as the service does. Without the anchor's translation 245 checks fail.
- **Tools (D21).** An edit's flush is a `delta` span, `a` the path, with `delta_handles`, `span_sync`, `span_bg`, `span_hop`, and `find_bg` and `find_hop` for a lookup. It marks no rebuild unless it opens again, and settled waits for no job or lookup of the panel's to be out. The new trial, `measure_open_path.sh --edits`, edits the run copy's list (a track added at the end and removed, one in the middle, a `dispatch_refresh` with nothing written) and the report's "Edits on a large list" says what each took on main from the edit to the next draw and whether the whole list was read. See `docs/OPEN_PATH_PROBE.md`.

By hand, unrun: a tag edit on a track in view, one refresh, its album regrouped, the view still; the same during a first visit's detection; adding and removing tracks above the view of a long list, the track on screen staying; a drag reorder within the list; a removal of a multi-selection spread over the list (a wide span, off main); a Finder open in each override mode; two panels on one playlist through an edit. The edits trial takes the first two kinds of edit and a tag-style update off that list once it has run.

## 2026-11-08: Dirty marks and epoch (S21)

Not run in the app: the builds, the test suites, the report's checks, the driver's self-test and a dry run are what ran this. A switch back to a layout the store holds clean goes up as it is: no list taken, no fingerprint, no validation (speed design 8.5, C21). The open is still the controller's, in `-openCachedLayoutForRef:playlist:itemCount:freshness:`, until S22.

**What stays validated, and when.** An entry in the store's memory is clean at the epoch a lookup asks at when it was put at that epoch and nothing has marked it since (`GroupCacheStore::Freshness`).

- **The epoch** (`LayoutCache.h`) starts at 1 and moves on every `on_changed_sorted`, whatever tracks it names, from a display hook too, and whether or not a panel exists.
- **A mark** comes from any `on_items_added`, `on_items_reordered`, `on_items_removed`, `on_items_modified` or `on_items_replaced` on that playlist, from `simplaylist_playlist_set_callback`, by the GUID of the number the callback is given, looked up inside it. Every playlist, the active one too. Nothing with no store yet. Not a mark: a rename, a tab reorder, the removal of another playlist, selection, focus, `on_items_modified_fromplayback` (a stream's dynamic info, which detection doesn't read).
- **A put** stamps the entry with `_rawEpoch` and clears its marks from before the list it went by was taken (`_rawMarks`, FX3). `_rawEpoch` is the epoch the whole list was read from: the one a continuation or validation was asked for at, on main as it's queued, so a change during the job leaves its put unclean; or the one a clean hit was clean at. A span, an edit's or one over a lookup's tracks, keeps the stamp of what it was built on, as it reads only what it touched, so a tag edit on the list on screen costs its next switch back one validation. Every rebuild starts at `kNoMetadbEpoch`, an epoch no entry is clean at, so a span on a file still to be validated is put at none. A validation that finds nothing puts too: no write when the store has those contents, only the stamp.
- **Not clean, so as before**: an entry read from its file this session, which is the first open of each list in a session; one marked; one put at an older epoch. The list is taken, the fingerprint checked, and validation runs off main, with the entry up meanwhile.
- **Stays clean across**: a rename, a tab reorder, other playlists coming and going, a setting that doesn't change the spec (those derive, S5), opens in other panels, switching away. A spec change misses as it did.
- **Gone**: when the LRU lets an entry go (8 entries or about 64 MB), it comes back from its file, not clean. At quit nothing of it is saved: a mark isn't, and the next launch reads files, which are never clean.

**What can get past a clean switch back.** Before, every switch back took the list, checked the fingerprint and read the whole list again off main, so it found anything that changed what detection reads, reported or not. Now a clean entry is trusted, so only what the host reports is seen until something moves the epoch:

- A title-format result that changes with no `on_changed_sorted`: a component's field (`metadb_display_field_provider`, such as a rating or a play count) that changes without calling `dispatch_refresh`; a host setting that changes how a field formats without a refresh; a pattern reading anything but the track's info. A group pattern with such a field keeps its old groups after a switch back until any `on_changed_sorted` (any tag read, any component's refresh), an item event on that list, or the next launch.
- Not a gap: tags changed on disk by another app that the host hasn't read again. Validation reads the host's metadb, so it couldn't see those either.
- Not a gap: item events from before the marks listened. The callbacks are made at `on_init`, which comes before the first panel is (D19's order), and only a panel's put makes an entry clean.
- Not a gap since FX3: a job's answer, a continuation's, a validation's or a span's, queued on main ahead of the panel's switch block after the host has switched away, with an item event on that list in between. The flush its hop takes first has nothing about it, as the callback notes only the active list, so the answer was put, and the put cleared the event's mark with a layout read before the event. Marks are in order now (`GroupCacheStore::markSequence`, a count over every playlist), and a put carries the count from when the list it went by was taken, which is at or before the moment its epoch is taken. It clears only marks up to that, so the event's stays, the first put of a list nothing was held for included, and the switch back validates. A span carries its own read's count, as every mark on the list on screen since its base reached it as an edit.
- Still a gap: the host switching away and back before the panel's switch block runs, with an item event on the list while it was away. The panel never hears that event: the callback notes only the active list, and both switch blocks find the list on screen active, so nothing reads it again. Before S21 the next switch back's validation found it. Now a later put of that list from a read after the event clears its mark, and the old groups can stay until a metadb change makes a switch back validate, an edit that reads the whole list, or the next launch. It takes two switches in one turn of the main queue, which only a script or another component makes.
- **The next launch's validation still catches all of these**: a layout read from a file is never clean, so the first open of each list in a session takes the list, checks the fingerprint and validates the whole list, as it always has. So does the next switch back after any epoch move, which most library traffic is.

- **Against the design.** It marks non-active playlists only. The active one is marked too: its panels' puts clear the mark, but a switch, a quit or a panel closing before a span or validation lands, or a flush that is also a switch (S20), leaves what's stored from before the edit, with a count and a fingerprint that pass it; two rows show it, and with the design's rule 9 checks fail. The design's commit stamps `metadbEpoch()` when it puts; here it's the epoch the read was asked for at, kept through spans, as a change during a job or a span on an older read would otherwise go in clean. Its table m says no commit and no write when validation finds nothing; that holds, with the stamp put. `markDirty`, `validatedEpoch` and `Hit::clean` were in the store from S12; S21 wires them, and `Hit` says why one isn't clean, for the probe.
- **Cost.** The set callback hears every playlist's item events now: a GUID lookup and a look through at most 8 entries each, on main inside the host's callback, two for each refill of the library viewer's selection. Not measured. Library traffic about other tracks costs each list one validation off main at its next switch back, which every switch back cost before.
- **Tests.** `GroupCacheStoreTests.mm`: each freshness, marked over another epoch, a file then a mark, a put clearing a mark with nothing written, the no-epoch put, a mark at quit, a mark on an entry let go of. `PlaylistViewportSessionTests.mm`, where `Shared` now holds the store's stamps and marks and the epoch: a clean switch back (no list taken, nothing read, no job, at its position), a file validated once then clean, every kind of item event while away, an edit the fingerprint can't see, the list on screen edited in the turn it's left and left with its span out, an edit on screen staying clean, a span on a file, library traffic, a tag update while away, a note during validation, a tag edit on screen, a change nothing reported until a note or the next launch, a rename, a removal by GUID, no panel, a panel closed with its span out, two panels. With no marks 27 checks fail, with no epoch 14.
- **Hidden panels.** A hidden panel is a registered controller like any other: nothing in the flush, the open or the store looks at whether it's shown, so its list is kept up and put as a shown one's. Where nobody puts, a panel closed or none at all, the marks and the epoch are the process's and still apply, which the no-panel rows show.
- **Tools (D21).** `cache_e`'s `b` is the entry's freshness, `groups_complete` has `complete_clean`, signalled inside the rebuild as an ungrouped list's is, and the report's Completion row says `clean`, its new Cache entry row says why a hit wasn't, and Handle copy and Background detection read 0 on a clean completion. A label from before reads as it did. For the gate: a revisit whose list nothing touched since its first visit's detection or validation should read `clean` with those two at 0; one that reads `metadb moved` had an `on_changed_sorted` in between, such as the host's own library scan (D89), and reads as before S21.
- **R.** Not by the design, and none expected: the shot driver's panel opening a list the real panel validated in that launch is now clean where it was a validated hit, with the same layout up.

By hand, unrun: a long list left and come back to with nothing changed, no background read (Activity Monitor) and the same position; a list changed while another is on screen (tracks sent to it from the context menu), the change there on return; a tag edit to a list not on screen, its groups right on return; a rename while away, a clean return; a group pattern with a component's field, changed while away, its groups following only if that component refreshes; two panels.

## 2026-11-08: Background layout builder (N1)

Not run in the app: the builds, the test suites, the report's checks, the driver's self-test and dry runs are what ran this. After
launch a playlist with no layout file gets one in the background, one at a time, so its first open is a hit with every album in place.
The rules are `Core/BackgroundBuildPolicy.h`, with tables; `Integration/BackgroundLayoutBuilder.mm` runs them. What it cost, as the
orchestrator's runs measured it later, is in "What it cost" below; nothing else here is measured.

**The store's limits, read first.**

- **The entry cap**, 8 entries or about 64 MB in memory. A `put` would push the oldest out: its file stays, but S21's clean state goes
  with it, so the next switch back to a list the user opened would read it again. So the builder never puts. `writeBuilt` writes the
  file and takes no place in memory: a store with 8 entries held keeps all 8, clean ones clean (a test does 30 built writes against 2).
- **The size cap**, 128 MB of layout files, which the sweep, once a session, takes down oldest first. Built files would be the newest,
  so a panel's older file would go first. So a built file is dated a second past the start of 1970 (`kBuiltFileTime`), older than any
  save writes, and the builder stops once the folder has reached 64 MB of layout files, half the cap (the file that reaches it is
  written, so built files can pass it by that one, at most 8 MB): the sweep only removes anything once files panels wrote push the
  total past 128 MB, and then built files go before any of theirs. A built file a panel opens is kept unsaved in memory, so
  its next save, its eviction or quit writes it again with today's date, and from then on it's that panel's.
- **Far more playlists than the cap.** The entry cap doesn't come into it, as nothing is held. The 64 MB is about 790,000 groups at the
  design's 85 bytes a group, about 5.5 million tracks at 7 a group; this profile's 86,000 tracks take about 1 MB. Past it the pass ends
  (`bld_done`, budget) and the rest open on S18's miss path, as before N1; a later launch's pass ends at its first look, having read
  nothing. Which ones get files first is the host's order of playlists.

**When it runs.** Some seconds after the first panel's first open (10 s), once every panel is idle (no job, no window, no lookup out)
and the first list's art in view is in, or 60 s from that open, as a share that has stopped answering can keep a key waiting for
minutes and nothing the builder reads is on it. Then each turn waits for no detection job out, any panel's (`DetectionJobCount`,
owned by each job's block, so it counts until the block is gone), 3 s after the latest open, scroll, playback start or new track, or
job's end, and 0.25 s after the last turn. A running build looks at the same between chunks and pauses there, polling every 50 ms.

**Which spec.** The one every panel has, if it groups. With today's one global preset two panels only differ inside one settings
change, between one panel's notification and the next's; then nothing is built, and a build out for the old spec is dropped at its
answer and tried again. Building for one panel's spec while another shows another would write files the other's open misses, and
its own open would write over them. When per-panel bindings come (phase 7), this rule means no builds with two specs showing.

**QoS, and what `queryMultiParallel` would do to it.** The builder's queue is utility QoS, the store's own. `queryMultiParallel` fans
a read out over the host's threads, at whatever QoS the host gives them and on every core at once, so the builder's QoS wouldn't
hold for the reads. So it reads with `queryMulti`, on its own thread: one core at most, at its QoS, in chunks of 256 tracks (about
12 ms at the 47 us a track a first read took elsewhere; 64 since N1F) with a sleep asked for as long as the chunk took by the clock,
so that thread is in chunks at most about half the time by the clock, and the sleeps run longer than asked (N1F). Not background QoS: that throttles disk reads hard, and a chunk held up there inside whatever lock the host's metadb takes
could hold up an open's window read on main, which can't be seen into from here. The audio thread is real-time and a utility thread
can't take its core; what touches audio is disk, and this reads the metadb only.

**What it reads.** The metadb, through `formatTitle_v2` on a `queryMulti` record, as detection does: no media file, no folder, no mount.
A track with no info in the metadb answers with empty fields, and nothing is loaded for it, so nothing waits on a share. What it
can't speak for: a component's field in the group pattern (`metadb_display_field_provider`) runs as it does in any detection. The
fingerprint reads the paths in the handles, as text. It writes only through the store, under `simplaylist_layout/`, in order with
every other write on the store's queue.

**What's skipped, and why.** The active playlist (the panels' own detection saves it); one the store holds (a panel opened it this
session, and the store's own rules write it; S21's clean entries are these); one with a file, whatever spec it's for (a file is
validated when opened, and a spec's miss writes over it; a grouping change doesn't rebuild these); 512 tracks or fewer (a miss reads
the whole list off main within about 25 ms of its open at 47 us a track, so the estimated groups are gone in a frame or two); more
than 100,000 (one turn reads every track, about 4.7 s on one thread at 47 us and twice that paced, and past about 95k groups the file
would be over the 8 MB the store decodes on main, which opens as a miss anyway); and one whose two tries an edit cancelled. On the
store's queue a built file isn't written if a file is there by then, if it's over the 8 MB decode cap, or if the folder has reached
the budget, by the rule the builder looks at before a read (`GroupCacheStore::builtBudgetReached`). A file over the decode cap is read
again at every launch, as only a file says a playlist was done, until a panel's open writes its own: decided, see "Where built files
stop". A disk that has refused a write
this launch ends the pass. Playlists created during the session wait for their
first open or the next launch.

**With S21.** Clean and marked entries are held, so skipped. An item event on the playlist being read (`markLayoutDirty`, which every
item event on every playlist reaches, then `backgroundBuilderNoteEdited`) cancels the build: the worker stops at its next chunk, an
answer already on its way to main is dropped there, and the playlist goes to the end of the pass. An open of it does the same, and then
it's held and skipped. A tag edit made through the host is such an event, as it fires `on_items_modified` on each playlist with the
track (the design's reading of the SDK, as S19 says, not measured). Not seen: a change to what the pattern reads with no item event on
that playlist, such as a component's field refreshed with only `on_changed_sorted`, as the builder doesn't follow the metadb epoch; and
any change once the answer has queued the write. What's written then can have old headers for those tracks, and since a file is never
clean, the first open validates it and corrects it in place, as it would a file from another session.

**Quit.** The build's block owns the list and the compiled patterns in a `GateHeld`; the worker looks at the gate's flag between chunks,
before its pacing sleep, after it and while it pauses. Before FX4 the wait at quit was the rest of the chunk or the rest of the sleep
after it, never both, as the flag is looked at before the sleep: a sleep asked for at most 100 ms and measured longer (N1F). From FX4
the sleep and the pause's polls wake when the gate closes, so it's the rest of the chunk out at most. on_quit stops any
further look. A throw in the host is caught and still answers main, so the builder isn't left waiting.

**What an open costs during a build.** The open notes itself before it reads anything, the build pauses at its next chunk, so the open
can find at most the chunk the builder had begun. What that costs depends on whether the host's metadb lets two readers through at
once, which isn't known: `--builder-switch` measures it against the same open with no builder. Measured: see "What it cost".

**What it cost**, measured at 4ec0ce1 on the sandbox profile with 256-track chunks (D114), and to be measured again with 64 (N1F).
A pass over 41 playlists wrote 20 files, 757,270 bytes, and skipped 20 at 512 tracks or fewer and the active one. It read 143,551
tracks in 53.0 s from a fresh copy, 47.6 s of it reading (each build from its first chunk to its end, the sleeps in it) with the
builder's CPU at 3.17 s, 331 us a track reading and 22 us CPU; and in 26.4 s warm, 21.0 s reading and 2.04 s CPU, 146 and 14 us.
Main thread 6.4 and 7.3 ms over the whole pass. The largest build, 50,000 tracks, read in 1.52 s with 0.09 s CPU. No waits or
pauses. An open during a chunk had its first paint 4.6 ms later in the median than with no builder, and the builder paused after
the switch 3 of 3. A quit during a read was clean, with a 146.7 ms wait at quit. N1F has what the reading was made of and what
the wait was.

**Off.** `kBackgroundBuilderEnabled` in `Core/BackgroundBuildPolicy.h`. No preference: nothing about it is the user's to choose. In an
armed probe it's off unless the plan turns it on, so no timing trial, first visit or shot sees it.

**Against the plan and the design.** The plan's row says through `GroupDetectionService` and `GroupCacheStore`. It reads through the
service's `SdkTrackSource` and compiled patterns, as `BackgroundDetection`, not `detectAsync`, which is per panel, user-initiated and
parallel; and it writes through the store's `writeBuilt`, not `put`, for the limits above. The design has no N1.

**Marks and tools (D21).** `bld_pass`, `bld_wait`, `bld_skip`, `bld_handles` (main), `bld_read` (tracks, waits, the thread's CPU),
`bld_yield`, `bld_resume`, `bld_hop` (outcome), `bld_write` (bytes, outcome), `bld_done`; its reads mark `query_called` with `b` = 2.
`measure_open_path.sh --background-builder` (the cost, a first read and a warm one), `--builder-switch` (an open during a build against
none), `--builder-inflight` (a quit in one of its reads): docs/OPEN_PATH_PROBE.md, "Background builder", which says what passes. The
report's sections are checked on fixtures, the driver's modes in its self-test.

**R.** Not by the design, and none expected: it changes no view, and it's off in shot launches.

By hand, unrun: a launch on the daily profile with music playing and Activity Monitor on the builder's thread, no dropouts; a playlist
never opened opening with every album in place after the builder has passed it; a scroll and a playback start during a build, the
build pausing; a quit during a build.

## 2026-11-08: Where built files stop (N1 review)

Not run in the app. Built files alone never ended the pass at the budget: the builder looked for a folder at or over 64 MB before a
read, and the store's queue refused a file the folder couldn't take whole. So built files stopped just under 64 MB, and from there
each playlist left whose file didn't fit was read in full and refused on the queue, the pass ended `done`, and every later launch read
them all again. The queue's verdict never reaches the builder, as `writeBuilt` answers when the file is queued.

- **One rule now.** `GroupCacheStore::builtBudgetReached`, the folder at or over the budget, is what the builder looks at before a
  read and the queue before a write. The file that takes the folder to 64 MB is written, the next turn's look ends the pass with
  `budget`, and a later launch ends at its first look. Built files can pass 64 MB by that one file, at most the 8 MB decode cap, which
  leaves files panels write at least 56 MB before the sweep's 128 MB, and the sweep takes built files first either way.
- **What can still waste a read.** A write landing between the builder's look and the queue's, a panel's save or the builder's own
  last file still queued, gets one read refused for the budget; the next look ends the pass. A playlist of 100,000 tracks or fewer
  whose file is over the 8 MB decode cap is read and refused at every launch until a panel opens it, as only a file says a playlist
  was done. Decided by the orchestrator (FX3): left as it is. Each such playlist costs one paced read per launch, at utility QoS on the
  builder's thread, and the report flags it ("too big", `bld_write` outcome 4). Writing that file anyway, as a panel's open would up to
  the 32 MB file cap, would stop the repeat but spend the budget on a file that's a miss when opened.
- **The report** flags built files over the decode cap and ones read and then refused for the budget, besides the stop.

## 2026-11-08: An open during a build lands in a builder read (N1 review)

Not run in the app. `--builder-switch` switched once a build was out with a chunk read, and the builder stores that count as the
pacing sleep after the chunk begins, so the 2 ms poll mostly switched in the sleep. The open then noted itself and the build paused
without reading, no read of the builder's was out during the window's, and the report flagged nothing for that: the mode could pass
without testing whether the host's metadb lets the two reads through at once.

- **The switch.** The builder now says when a chunk is being read (`chunkOut`, from the go between chunks to the next look). The
  switch waits for a poll that sees the build between chunks, past its first, and then one that sees a chunk out, so it comes within
  a poll of that chunk's start, while its `queryMulti` is out.
- **The first touch.** In earlier runs a first switch spent 8 to 41 ms between `trial_begin` and `switch_req`, more for 50k than
  10k, where the trial asks the target's item count, and a later one 0.03 ms: the host loads a list when it's first touched. That
  came after the trigger and before the switch, longer than a chunk, so the count is now asked before the wait. Both sides still have
  that load before `switch_req`, and nothing is timed before it.
- **The report** shows how many opens had a chunk out at the switch, and flags an open with none of the builder's reads out during
  the window's read (`sync_build`). From the switch to the window's read is a few ms, so a chunk shorter than that, a warm read,
  can't overlap and leaves every open flagged: then the mode doesn't answer its question, and says so.

## 2026-11-08: Fixes from detect-3's review (FX3)

Not run in the app: the builds, the test suites and the probe build are what ran these. One commit each.

- **Marks in order (S21).** `GroupCacheStore::put` cleared a mark whenever one was set. A job's answer for a list the host had just switched away from, queued ahead of the panel's switch block, put what it read before an item event that marked it, and the entry then read clean and went up stale on later switch backs with no validation. `markDirty` now gives each mark the next number of a count over every playlist (`markSequence`), kept by playlist whether or not anything's held, and a put carries the count from when the list it went by was taken (`_tracksMarks`, taken in `-setTracks:`, which makes the store if it isn't yet). It clears only marks up to that. A continuation, a validation and a span carry their own list's count, an inline span too, and a clean hit the count at its open. The sweep lets go of the marks of playlists that are gone. `writeBuilt` meets no mark: it writes a file, and a file is never clean. Tables: each of the three jobs' answers after a switch away with an item event in between leaves the entry marked and the switch back validates, which 11 checks fail without the order; a put whose read came after the mark clears it; a mark before a list's first put. "What can get past a clean switch back" above has the gap that's left.
- **An ungrouped list's edit lets go of the list (S20).** `-applyEdits:`'s flat path, no grouping or no tracks, changed the list without taking `_tracks` again or letting go of it, and `-findChangedTracks:` uses `_tracks` whenever its count is the list's. So after a same-count edit on an ungrouped panel, a reorder or a track replaced in place, a lookup searched the handles from before it: a replaced track wasn't found, so its decorations weren't dropped, and the positions were the old ones. It lets go of it now, as the Rig did. A row with a reorder and then a note fails without it.
- **A validation that finds nothing ends the span (S20).** The review read `-validationDidFinish:` as clearing `_rawDirty` in neither branch when nothing changed, after `-groupsChangedAt:find:` put a fingerprinted full layout up again as the shifted one with a span past `kInlineSpanTracks` and validation started again. It was already cleared after both branches, since 315b3c9, and the list put, so no code changed but a comment there on why it's cleared there: everything that sets `_rawDirty` cancels what's out first and starts any validation again after it, so the answer always started after the span it ends. The Rig does the same. A row now has that case, and fails if the answer leaves the span.
- **A short span doesn't wait for validation (S20).** 315b3c9's early return in `-groupsChangedAt:find:`, for a lookup that finds nothing while a span or validation is out, also caught a short span `-applyEdits:`'s waiting branch left while a hit's validation ran, so a one-track drop that came with an unrelated note waited for the whole restarted validation, about a second at 50k on a first read, instead of being read at once. The validation half now holds for a span over the whole list, the sort's case, and for one past `kInlineSpanTracks`, which the validation out reads with the rest and started after; one within it is read as before, inline, at the hit's epoch, none, so never clean (S20's (a)). The first version held it for the whole list alone, and its review found the long case dropped with the short one: each lookup that found nothing, a note for tracks in another list, committed the shifted layout again and restarted the validation, which under a stream of them never landed, so the span kept the groups from before. Tables: a sort then an edit and a note in one flush, which starts no span and leaves the validation to land, and fails without the whole-list half; a hit then a one-track drop and a note, read inline at once; a hit with a lookup's span from 100 to 900 and then two notes for no track, which leave the validation out to land, put at the epoch it was asked at, and fail in 5 checks without the long half.
- **One lookup out per panel (S20).** Nothing merged a lookup of changed tracks asked again: every edit of a grouped list while lookups were out moved `_tracksGeneration` and sent each back to the worker, and each flush with metadb notes added one more, so under a stream of edits, a folder added in batches while the host reads its tags, `_finds` grew and the waiting branch's dirty span stayed unread until they had all come back. Now `_findOut` is the one lookup out and `_findNext` the tracks of every note since, merged (`mergeChangedTracks`, each track once) with how things stood at the newest. That set goes when the one out comes back, or with it if it's sent back, and an open lets go of it. The bound: one out at a time, and a burst that lands while one is out costs two in all, the first and the set; one that keeps coming while the set is out sends it back once more each time it lands on a list taken again. The probe's settled waits for both. Tables: a burst of 8 flushes, each an insert and a note for it, has one lookup out at a time, two in all, and its span read once at the end, where it had 8 out; one a flush when each is answered before the next; an open while one's out, whose waiting set goes with it.
- **A built file is dated before it has its name (N1).** `performBuiltWrite` set the 1970 date with `utimes` on the final path after `writeAtomically` had renamed the file there, so a lookup on main that stat'ed it in between read today's date and kept it as a panel's file, saved, and later the date marked the file the user had opened as built, first for the sweep. `writeAtomically` takes a date now and sets it with `futimes` on the temp file before the rename, which keeps it; a date that can't be set fails the write. A row looks at the file as the write that names it returns, and fails with the old order; another checks the date survives the rename.
- **The kill switch flips alone (N1).** `BackgroundBuildPolicyTests.mm` checked `kBackgroundBuilderEnabled` was true, and `build.sh` stops on a failed test, so setting it false, the documented way off, failed the build. That check is gone. Built once with it false: the 42 suites passed and both the component and the probe built, with no new warning; then put back to true.
- **A held press keeps its track (AF13).** 38c339d held a click on a track in a multi-selection by playlist index, and `-tracksMayHaveChanged` dropped it at every rebuild and edit, so a click across any change did nothing, though the track hadn't gone. `PlaylistSelectionModel` now holds the press, any press on a track row, with what the delegate knows its track by (`-playlistView:trackAtPlaylistIndex:`, the playlist and the handle, only while the rows are the active playlist's), and a change keeps it only if that index still has an equal track: a rebuild that's a switch never does. A double-click took its row from the point the mouse came up, so one whose second press straddled a correction could play another track: it now plays the second press's track, at its row now, and nothing if that press wasn't on a track or the track went. Classic differs in one corner: a second press and release on either side of a row edge, under the 5 pt a drag needs, plays the pressed track, where it played the one under the release. Untested in the app either way; the hand checks are in `docs/OPEN_PATH_PROBE.md` with AF13's. `Tests/PlaylistSelectionModelTests.mm` has a change that kept the track, one that put another there, a press with no track, and `Tests/EstimatedLayoutTests.mm` the double-click's track across a real correction.
- **Words put right.** S19's "without either flush they fail" is about the tables' stand-in, `Shared` and `Rig::onDetected`, not the product's two call sites, and says so. The shot line's `perturbed` counts marks, one a flush for each kind of change since S19, not handlers (`docs/OPEN_PATH_PROBE.md` and the probe's comment). N1's "a tag edit during a build isn't seen" contradicted the line before it: a tag edit through the host fires `on_items_modified`, which cancels the build, so N1's entry and `GROUP_SUBGROUP_DETECTION.md` now say what is and isn't seen. The changelogs' line on dragging a track from a folder that can't be read says untested in Finder, as its neighbour does since b6b765d. N1's oversized file read at every launch is stated as decided. S19's header comment that named unwired callers was put right in 08592e0 already, and nothing else names a caller that's wired now. The reason AF13's trial isn't R was "compiled out of normal builds", which doesn't hold, as shots are taken by the probe build: it's that the trial only runs when a plan asks for it, and no shot plan does. That was written in the orchestrator's hands-on checks, which aren't in the repo; corrected there, and the commit message stays.

## 2026-11-08: The builder's chunk, its pacing as measured, the in-flight report and the cost (N1F)

Not run in the app: the builds, the test suites, the report's checks, the driver's self-test, and the marks of the orchestrator's
runs at 4ec0ce1, read without changing them, are what this rests on. One commit each.

- **The chunk is 64 tracks, from 256 (D115).** At 4ec0ce1 a quit during a build waited 146.7 ms, and an open during a chunk had
  its first paint 4.6 ms later in the median (14.2 / 9.3 ms against 9.5 / 7.0), as everything on main slowed while the chunk was
  out: the handle copy 3.4 ms against 0.9, the window's query 5.2 against 1.2 to 2.0. A quarter of the chunk should bound both to
  about a quarter, for 4x the calls: to be measured again. Its queries took 12.8 s for 143,551 tracks on a first read and 2.3 s
  warm, 89 and 16 us a track, so about 6 ms and 1 ms a chunk at 64; the slowest first read was 219 ms at 256.
- **What the pacing is.** After a chunk `paceFor` asks for a sleep as long as the chunk took by the steady clock, from the go at
  the end of one look between chunks to the next look, so its query and its scan, within 1 and 100 ms. Not its CPU time: then
  the gap after a chunk would be its few ms of CPU whatever its query took, and the gaps grow with the query. So up to 100 ms
  a chunk is followed by at least as long asleep, and the thread is in chunks at most about half the time by the clock; a
  longer chunk gets 100 ms. "One core at most half busy" said more than that: it's the thread's time by the clock, its CPU is far
  less as a first read mostly waits on the host, and nothing picks the core. Measured over the two passes of the cost run, 549
  gaps each: from one query's return to the next one's call, the scan and the sleep, came to 34.7 s on the first read and 18.7 s
  warm, where the rule asks for the queries' 10.4 s and 2.4 s again plus the scan's, at most the thread's whole CPU, 3.2 s and
  2.0 s. So the sleeps ran 2.3 to 3.4 times as long as asked on a first read and 3.7 to 7.8 times warm: a gap's median was 8.7
  ms after a 0.5 ms query, 74 to 104 ms after one of 5 to 20 ms, 172 ms after one of 20 to 50 ms, and none more than about 150 ms
  past what the rule asks. The reading time is mostly sleep: in queries 12.8 s of 47.6 s on the first read and 2.3 s of 21.0
  warm, CPU 3.17 s and 2.04 s. Why the sleeps run long isn't verified; an overshoot that grows with the sleep up to a cap is what
  the kernel's timer coalescing for a utility thread would look like. The rule is kept.
- **What that does to a quit.** The sleep doesn't look at the gate's flag, so the wait at quit can be the rest of a sleep for as long
  as the system makes it, which N1's "at most a chunk and a sleep of 100 ms" didn't allow for (put right there). Not a chunk and then
  its sleep, as this said at first: `between()` looks at the flag before it sleeps, so a quit in a chunk ends at its end, and it's
  the rest of the chunk or the rest of the sleep (FX4, which also makes the sleep wake at the close). In the
  in-flight run the builder's first query, 16.6 ms, came back 3.4 ms before on_quit closed the gate, no other query was called,
  and the read ended 146.7 ms after the gate: the wait was the sleep after that chunk, asked for at about 17 ms, not the read
  itself as D114 took it. At 64 the sleep asked is about a quarter, and if its overshoot scales as above, so is the wait. A sleep
  that wakes when the gate closes would bound it to the query out; not done, as it's not this step's (done in FX4).
- **`--builder-switch` with 64.** The trigger doesn't depend on the chunk's size: it waits for a poll that sees the build between
  chunks and then one that sees `chunkOut`, set from the go to the next look, so the poll that triggers the switch sees a chunk
  out, within a poll of its start. Not the switch itself, as this said at first: the switch's own prework came after that poll,
  and a 64-track chunk can end in it (N1F review below; FX4 moved the prework and looks again). With chunks out about 1 ms warm against gaps of 9 ms or more, more polls go by before one lands in a
  chunk; the 10k fixture's build has about 157 of them. Whether that chunk's query is still out when the window reads is less
  likely: at 4ec0ce1 the switch came 0.5 to 2.4 ms after the builder's query began and the window's read 1.5 to 5.0 ms after the
  switch, and the 256-track query took 4 to 11 ms alone and 14 to 27 ms beside the open. If the 64-track one is back first, the
  report counts those opens as not showing whether the two wait on each other, and no longer flags them (N1F review, below).
- **Tables and fixtures.** The limits table checks 64. The builder's fixtures and the driver self-test's fake events read 64-track
  chunks, though the report never read the chunk's size from them; the in-flight fixture from before keeps its 256 as an old
  folder.
- **The in-flight report goes by the builder's read.** Its table said "In a query at the gate: no", and added that the worker
  wasn't in a query when on_quit closed the gate, for the in-flight run above, where `bld_read_b` came before `gate_closed` and
  `bld_read_e` after: the builder's query was back, its read and its place in the gate weren't. For the builder the column is now
  "In a read at the gate", from `bld_read_b` and `bld_read_e` before the gate, as it holds its place for the whole read and looks
  at the flag only between chunks; a folder without those marks goes by its queries, and detection's tries by theirs, as before.
  A fixture has that run's shape in round numbers, with no names, and fails 6 checks with the report from before. The run's own
  folder, put through the report again, reads yes; the detection in-flight run's section comes out as it did.
- **The cost, measured.** N1's entry ("What it cost") and `GROUP_SUBGROUP_DETECTION.md` ("What it costs") had it as not measured
  yet. They now have D114's numbers, stated as measured on the sandbox profile with 256-track chunks and to be measured again
  with 64. Nothing in them contradicts the changelogs' line, so it stands.

## 2026-11-08: An open during a build, held to what a 64-track chunk can show (N1F review)

Not run in the app. N1F's chunk of 64 left `--builder-switch`'s gate asking for one of the builder's reads out during the
window's read in 3 of 3 opens, and the report flagging each that had none. At 4ec0ce1 the window's read began 1.5 to 5.0 ms after
the switch, and a warm 64-track query is about 1 ms alone; the 256-track one took about 3 to 7 times as long beside the open as
alone, so a shorter one may stretch too, but 3 of 3 is unlikely, and the gate would mostly fail on the very thing D115 asked for.

- **The gate** asks for 3 of 3 with a build reading and a chunk of it out at the switch, no FLAG in the section, and both sides
  under 100 ms. The overlap is counted, not flagged: it was N1's question, whether the two reads wait on each other, which the run
  at 4ec0ce1 answered with 256-track chunks (3 of 3, everything on main slower: contention, D114). An open that began beside a chunk
  whose read was back before the window's is the case D115 bounds, so its first paint is the number to measure again. This
  loosens the gate: an open with no chunk out at its switch would nearly always have failed the overlap, and fails the new flag.
- **A chunk out at the switch is flagged** when missing, which nothing did: only the read and the overlap were. The poll that
  triggers the switch sees a chunk out by construction, but the switch then resolves the list, reads its anchor and flushes the
  marks before it notes `builder_at_switch` and asks for the switch. At 4ec0ce1 the builder's query to `trial_begin` was 0.49,
  2.11 and 2.36 ms in the three opens, the poll's lag included, and `trial_begin` to `switch_req` 0.02 to 0.05 ms. A 64-track chunk,
  about 1 ms warm, can end in that time; how often isn't known, and the run will show it.
- **Checks.** The bad fixture's flags have the missing chunk in place of the overlap, and its overlap line is there unflagged; the
  good fixture with the builder's read moved back before the window's flags nothing and counts 0 of 1. Four checks fail with the
  report from before.

## 2026-11-08: The session owns the open (S22)

Not run in the app: the builds, the test suites and the probe build are what ran this. The panel's list is
`PlaylistViewportSession` (`src/Core`): the open (first load, switch, a set change that made another playlist active),
the window's commit and its correction, validation, the edits with `planRefresh` and `applyDelta` applied, the lookups of
changed tracks, every restore and the second run, the pending center, and each capture and re-anchor around a commit. It
was ported from `SimPlaylistController.mm` as it was, with its timers. The controller went from 2,817 lines to 1,975 and
keeps the clip view's bodies (`-captureScrollAnchor`, `-scrollToPlaylistIndex:pixelOffset:`, `-scrollPlaylistIndexToCenter:`),
the view, the SDK calls and the wiring. `_scrollAnchors`, `_scrollRestoreRef`, `_pendingCenterRef`, `scrollPositionEstablished`,
`pendingCenterIndex`, `-performScrollRestore` and `-scheduleDeferredScrollRestore` are gone, and so is every field that held the
list's state: it's the session's now.

*Note, 2026-11-14:* B1b (f7e0942) moved those clip view bodies into the view: `-captureScrollAnchor` is
`-[SimPlaylistView anchorIndex:offset:]`, a BOOL with out-parameters, and the two scrolls keep their names there.
`SimPlaylistPanelSide` calls the view (`docs/VIEW_BOUNDARY.md`).

- **The interfaces, against the design (step 9).** `ViewportProbe` has `capture` and `apply`, and also `center`, as today's
  centre is the row rect's arithmetic and an anchor offset of `(rowHeight - viewportHeight) / 2` could round apart; the
  window's reach (`viewportHeight`, `screenHeight`, `rowHeight`); `isDragSession`; and `frameIsReal` for the second run.
  `isKnobDragging` waits for S23. `LayoutSink` has `push` (with whether the groups changed, for decorations), `pushDurations`,
  `reload`, `redraw`, and the view's group count for `out_save`'s `a`. No `beginCommit` and `endCommit`. The one
  `CATransaction` around a commit is the controller's: `-applyPlaylistChanges:changedTracks:` opens one with
  `setDisableActions:YES` around a whole flush that has a removal, outside the session, and the session doesn't need to know
  of it. Hooks around each commit would put every other commit, an open's, a correction's, any other edit's, in a transaction
  with actions off that it never had, which changes what's drawn when. (The first version of this said no commit ran in a transaction, as 90d9c5b's message does: wrong,
  put right in FX4.) `AnchorStore` is as designed. Beside them:
  `LayoutStore` (`CacheLayoutStore` in `LayoutCache.h`) for the cache's calls and the metadb epoch, the existing
  `LayoutDetector` and `PlaylistHost` (which gains `mergeChangedTracks`), and `PanelHooks` for what the controller does
  around an open or an edit in the order it did: caches by row, the drag source, selection, focus and playing row, the art
  plan, the background builder, the second run's hop, and an edit's refresh. The design's `openActive`, `metadbChanged` and
  `settingsChanged` are `open`/`openIfDifferent`, `applyChanges` and `beginSettingsChange`/`endSettingsChange`.
- **Tables (M2).** `Tests/PlaylistViewportSessionTests.mm` drives the product's session; the Rig is only fakes: the host,
  detection (its answer's hop flushing first, as `GroupDetectionService`'s does), the layout cache, and the controller's clip
  view, rows and hooks on a real `PlaylistLayoutModel`. The fake host's lists read tags as they are now, as handles do. New
  rows, written against the Rig first: o (a scroll kept through a window's, a hit's and a span's correction), s (row height,
  art size and the header bar hold the anchor, no detection), t (a preset change takes the miss path at the captured anchor
  and overwrites the cache; grouping off and on), u (two panels, each its own viewport, one store entry), w (quit during
  detection stores the anchor and drops the answer), and P5 (80 random lists and viewports, the top track's screen y across a
  window's correction to 0.001 pt unless the document clamps it). p is S23's.
- **Where the Rig and the controller differed.** The Rig sent a tag edit's lookup after the edit had opened the window again,
  and dropped its answer; the controller never sent it. "in flight: an edit while a window's correction detects" now checks
  that no lookup goes out, with no third read either way. The Rig counted a fresh panel as established; the controller started
  it at no, which nothing reads before an open, so the session starts at yes. The Rig re-took the list after a lookup to read
  new tags, which the host's handles don't need, so the fake's lists read live tags instead.
- **One change in behaviour, its own commit before the move (D57).** An empty list on screen counts as established, so an
  ungrouped list filled while on screen keeps its position when it's left (table j).
- **Timers.** None renamed, none with another meaning: the spans moved with the code into the session, and the controller
  keeps `sel_sync` and `playing` in an open's landing, `apply` in a push and `dur_walk`. The `rebuild`, `delta` and handle-copy
  spans now include one or two more lookups of the playlist by GUID, as the session asks the host by identity where the
  controller used the active playlist's number; unmeasured, and a few microseconds against those spans' milliseconds.
  Settled still waits for `probeEditWorkPending`, now the session's `workPending`. `docs/OPEN_PATH_PROBE.md` says where they
  live.

By hand, unrun: everything the shots and trials cover runs this code now, so the batch's sandbox gates are its check. An
ungrouped playlist that's empty when opened, filled, scrolled and left: its position should come back.

## 2026-11-08: The knob held, and a correction's drift (S23)

Not run in the app: the builds, the test suites, the probe build and the script self-test are what ran this. Speed design 5,
"While the knob is held", and C23. A knob drag maps where the knob is to an absolute y, so a correction landing during one
moved the knob under the mouse and the next drag event threw the view.

- **What waits.** Every answer the session gets while the knob is held: a window's correction, a validation's, an edit's span
  off main, and a lookup of changed tracks, which is how a tag change reaches a span or a window read again
  (`PlaylistViewportSession::takeOrWait`). `liveScrollEnded` takes them in the order they came, each answer's own routine
  capturing the viewport then, so one answer is one commit at the release. A waiting answer counts as still out: `workPending`,
  the background builder waits, and whatever would cancel an answer out drops it waiting (`cancelDetection`), so one from before
  an edit or a switch never lands over it. That held only once the release flushed first, as every other way in an answer has
  (FX4): an edit whose flush was still queued as the knob was let go came after what waited. At most a job's answer and a lookup's
  wait at once, as a new job starts only after the one before is cancelled and a lookup goes only once the one out has answered.
- **What doesn't.** An edit: every row is read from the host by its index, so the rows can't lag its list (the flush-first rule,
  S19). Its commit and an inline span go at once with its held anchor, which the knob's next drag event can still move by up to the
  height the edit changed. What it starts waits. A switch, a settings change and Focus Playing Now are the user's and go at once; a
  switch drops the outgoing answer and stores the outgoing position from the live viewport. A quit stores the live viewport and drops
  what waits, as with an answer still out (table w): the next launch reads the list again. A panel out of its window stops counting
  as held; what's already waiting is taken at the live scroll's end, which AppKit is expected to post at the mouse-up wherever the
  panel is. Unseen: no hand can hide a panel while it drags the knob.
- **Held** is `-isKnobHeld`: the scroll view's live scroll, between its will-start and did-end notifications, with the left button
  down now (`NSEvent.pressedMouseButtons & 1`) and a window. A gesture or a wheel is a live scroll with no button, scrolling by deltas,
  so it holds nothing back. `hitPart` isn't used: it stays at the last hit after tracking. A click held in the slot reads as held if
  AppKit makes that a live scroll, which holds back no more than a page's scrolling. None of this is seen with a real drag.
- **Against the design.** Its commit routine kept one deferred correction with its delta (`deferred_ = {next, delta}`) and only for
  `CommitKind::Correction`. S22 built no such routine, so here every answer's own routine waits whole, and an edit's delta is applied
  when it comes: what waits is never an edit, and anything an edit changes cancels it. `isKnobDragging` is `isKnobHeld`. The design's
  `anchorDriftPx` signpost is the `anchor_drift` timer event (plan, D2).
- **Drift (D21).** Each correction, a window's, a validation's that changed the groups and a span's off main, marks `anchor_drift`
  as its last step (and from FX4 a tag change's span read on main that changed them): how far the anchor's track moved on screen in 1/100 px, from its captured offset to `ViewportProbe::offsetOf`
  after, which correction, and whether it waited for the knob. The report's tables have "Anchor drift at a correction, px, largest
  (exit 0.00)" wherever a label has the mark, flagging anything else by trial. The exit is 0.00 on both fixtures; the miss matrix is
  where both have corrections. No label has the row yet.
- **Tables.** p in `Tests/PlaylistViewportSessionTests.mm`: a correction held and taken at the release with the capture then, the knob
  let go before the answer, a validation's, an edit with a window up and with a span off main, a tag change on a full layout and in a
  window, a switch, a settings change and two quits while held. P5 holds the knob in about a quarter of its rounds and moves it before
  the release. Disabling the wait fails 62 checks; leaving a cancelled answer waiting fails 6, among them a stale correction landing
  over an edit's shorter list.
- **The trial.** `measure_open_path.sh --knob` (`docs/OPEN_PATH_PROBE.md`, "Knob held"): in a probe build the knob test can be told
  it's held, as a real `NSScroller` drag can't be made without bringing the sandbox window to the front. It holds a window up on 50k,
  holds the knob, lets the worker go, checks nothing commits and no row moves while held, lets go and checks one commit that waited,
  drift 0.00, the window's rows unmoved and the whole list up. Not run yet.

By hand, unrun: a real knob drag into the undetected region with a correction landing during it. The trial covers the session's
half; what's left is whether AppKit's live scroll and the button read as held during a real drag, and how the knob feels at the
release, when the knob jumps to the corrected height.

## 2026-11-08: A one-track edit's cost on main at 50k (E1)

Not run in the app: the builds, the test suites, the benchmark and the probe build are what ran this. d3-edits at 4ec0ce1 had a
one-track add or remove at 50k cost 8.5-15 ms on main against 1.2-3.4 ms at 10k, while reading 10-29 tracks, so something in the
flush scaled with the list.

- **Where it went**, from the spans d3-edits already had (medians, 50k, add at the end / remove it / add in the middle / remove it /
  tag update): the list taken again 3.3 / 4.4 / 2.4 / 2.7 / 3.0 ms (`delta_handles`); the inline span outside its query 3.5 / 3.9 /
  2.4 / 2.9 / 2.1 (the query itself 0.01-0.06); the push 3.1 / 3.8 / 2.2 / 2.8 / 2.1, of it the model's caches 2.0 / 2.5 / 1.4 / 1.7 /
  1.5; the rest of the delta 2.2 / 2.5 / 1.7 / 1.8 / 0.5. At 10k each of those was 0.2-1.2 ms.
- **What scaled, and why.** (1) The list: `playlist_get_all_items` enumerated and counted all 50,000 handles, and letting go of the list
  before counted them down again. (2) The arrays: `applyDelta` built every array of the shifted layout anew, through a mutable copy and
  a copy of that, and the span's splice did the same again, so every header and duration object was retained two to four times, each
  a cache miss on a list this long, even for an edit that moved no start. (3) The model: the subgroup rows were an `NSIndexSet` and an
  `NSDictionary` of boxed rows, with two binary searches, a hash insert and two objects a subgroup, then copied. (4) The fingerprint:
  the paths of up to 4,096 group starts hashed, two cache misses apiece, about 0.9 ms (`cache_valid` at 50k). (5) The store's size
  estimate read every header's length. (6) The edit's refresh reads the host's selection mask, one enumeration of the playlist.
- **Cut, in that order.** Sub-marks first (`delta_plan`, `delta_store`, `delta_finish`, `span_compile`, `span_print`) and the report's
  "On main, by part" under the edits table, so the next `--edits` shows each step's split. Then: arrays an edit doesn't change are the
  old ones, and what's new is built in one pass (`applyDelta`, `detectSpan`'s splice); the model's subgroup rows are vectors built in
  one pass, queried with binary searches inside the row's group (benchmark checksum 4419639474, fill pass 20.7 to 18.6 ms here); an
  edit's list is patched from the one before (`trackPatchFor`, `PlaylistHost::snapshotPatched`), moving the kept handles and reading
  only what the edit took, unless something else holds the list or it was taken while a note waited for its flush; a clean switch back
  takes back the list it left with if the playlist has no mark since (`kParkedLists` 4); the track list keeps the location hashes it
  works out and a patch carries them; and a put whose headers are the same arrays keeps its size estimate.
- **Off the app, on a synthetic 50k layout (7,189 groups, 8,265 subgroups, -O2, warm caches):** `planRefresh` for an add at the end
  0.64 to 0.13 ms, the span 0.23 to 0.013 ms, the model's rebuild 3.6 to 0.37 ms, `deriveDisplayLayout` 0.27 to 0.21 ms. The app's
  are colder, which is what made the copies cost there: the split in the next run is the measure.
- **Scattered edits (E1 review).** `trackPatchFor` runs on main in every span flush, before the host decides whether it can build on
  the patch. It first split the runs from their start and inserted into the middle of a vector for each range, quadratic in an edit's
  ranges: a search's selection in a shuffled list, retagged or removed, is thousands. It now walks the runs once an edit: 25k ranges at
  50k (every other track), modify / remove, 353 / 301 ms before and 0.40 / 0.26 ms now (-O2, off the app); the test bounds it.
- **Left on main, and why.** The host's selection mask in the edit's refresh is O(tracks) and stays: shifting the view's selection
  instead would rest on it always mirroring the host's. One changed duration rebuilds the durations array, a retain a group, as an
  `NSArray` can't change one element. `deriveDisplayLayout` still boxes a padding and a count a group, and the model reads the starts
  into integers again. AppKit's frame change in the push (0.3 ms at both sizes) and the pattern compile and the position's config write
  are the same at any length. An edit copies the whole list when none is held (after flat rows, an ungrouped open, or a clean
  switch back with no kept list to take back: none kept, or one whose playlist was marked since it was taken), when a job or a
  lookup still holds the one held, when that one was taken while a note waited for its flush or a note waits now, when the counts
  don't agree with the playlist's, when the deltas aren't a patch (a replaceAll, a list emptied, ranges out of order), and from FX4
  when the list held doesn't match the playlist where the host checks it (`delta_handles` `a` 2). The first version of this said
  only "when none is held".
- **Against the plan.** None: E1 is this batch's own step. The design (speed design 8.5) has the flush apply deltas to the layout but
  says nothing of the track list, which S20 took again whole at each edit; the patch and the kept lists are new.
- **Decision for the user.** The kept lists hold the handles of up to four playlists left, 16 bytes a track for one that was
  fingerprinted (the handle's 8 and 356a050's location hash's 8; FX4 put the 8 right); they go at quit, when their playlist is gone
  (from FX4 at the set change that removes it, whichever playlist is on screen: before, only an open with the removed one on screen
  let go of it, so a list kept for one removed from behind stayed until quit), past the newest four, and on a switch back that
  isn't clean. Recommended as it stands.

By hand, unrun: an edit in a long playlist with the selection, focus and playing row on screen, and a switch away and back between
two edits.

## 2026-11-08: Fixes from detect-4's review (FX4)

Not run in the app: the builds, the test suites, the probe build and the script self-test are what ran these. One commit each.

- **The release flushes first (S23).** `liveScrollEnded` took what waited without flushing what the callbacks had noted, so the
  live scroll's end was the one place an answer landed without S19's rule: an edit whose flush was still queued as the knob was
  let go came after a correction from before it, which went up over the list as it was. It now flushes first
  (`PanelHooks::flushNoted`, `SimPlaylistCallbackManager::flushPendingNow` in the panel), when anything waits. The edit lands,
  cancels a job's answer waiting as it would one still out, and a lookup's finds the list taken again and is asked again. Table p
  has an edit not yet flushed at the release with a window's correction waiting: the edit lands first, the correction is dropped
  and started again, and lands once for the list as it is. 5 checks fail without the flush.
- **A live scroll whose end never comes (S23).** `_liveScrolling` was cleared, and what waited taken, only by
  `-liveScrollDidEnd:`. `-[SimPlaylistView scrollWheel:]` handled Ctrl with the group column shown itself, without `super`, so
  a gesture the scroll view saw begin could lose its ended or momentum events to it, and the flag then stayed on: any answer
  that came while the left button was down, a row's click or drag, waited until some later live scroll on that panel ended. Two
  changes. The release no longer rests on the pairing: once an answer waits, the session asks the panel to watch
  (`PanelHooks::watchKnobRelease`), and a 0.1 s timer in the default run loop mode calls `knobMayHaveBeenReleased` while anything
  waits; once the knob test reads not held, the flag goes and what waited is taken, once, as at the live scroll's end. Default
  mode only, as a knob drag's tracking loop runs in the event-tracking mode and ends with the did-end itself. Chosen over a
  mouse-up monitor, which wouldn't see a mouse-up a tracking loop takes. And the Ctrl path keeps a gesture that began without
  Ctrl the scroll view's to its end, its momentum included (`Core/WheelRoute.h`): a gesture begun with Ctrl and a wheel go as
  before. What that changes: Ctrl pressed partway through a plain trackpad scroll no longer turns the rest of it into a resize
  (a changelog line). Table p: an answer waiting with the knob test reading held asks for the watch once, a firing with the
  button down keeps it waiting, one with it up takes it once with the capture then, and a late live scroll end takes nothing;
  a lookup's answer waiting later asks again. `Tests/WheelRouteTests.cpp` has the routes. Neither the timer nor the routing has
  run with a real gesture.
- **Drift where it was missing, and a P5 that can fail (S23).** `anchor_drift` covered a window's correction, a validation that
  changed the groups and a span off main, but not a tag change's span read inline, which commits other groups with a re-anchor in
  answer to a lookup off main: it marks one now, `b` 4 (`CorrectionKind::correction_span_inline`, the report's "an inline span's").
  An edit's own inline span isn't a correction and marks none. P5's drift check computed `anchorDriftCentipixels` in the test from
  the probe's offsets, and the test target is built without `SIMPLAYLIST_PROBE`, so the session's mark was never compiled there:
  it couldn't fail. The session now works the drift out at each correction in every build (`markDrift`, into `Counts`: how many,
  the last one's size, its `Correction` and whether it waited), and the mark logs that, with its name and meaning as before. So
  `ViewportProbe::offsetOf` is asked once a correction in normal builds too. P5 checks the session's number against how far the
  top track moved, in every round; table p checks a window's, a validation's, a span's and an inline span's, waited or not. Reading
  the offset off the next row fails 163 checks, and leaving out the inline span's mark fails table p. The `--edits` report flags a
  step whose drift isn't 0.00, as the timing tables do.
- **A removed playlist's kept list (E1).** The only prune was in `open()`, keyed on the playlist on screen, which is never one of
  the kept lists, so a playlist removed while another was on screen kept its list, and its handles, until quit: against the
  header's comment, f2cf1ba's message and E1's decision. `openIfDifferent`, where the set-changed handler and the switch handler
  both come, now lets go of the kept list of any playlist that's gone, by GUID, before anything else. A removed or restored
  playlist gets a new GUID, so it never comes back for its list. Table: three lists, a reorder keeps both kept, removing one from
  behind lets go of its list with no list of its own held anywhere (the fake host counts what it handed out and is still held),
  and the other's clean switch back still patches. 2 checks fail without the prune. E1's decision had a kept list at 8 bytes a
  track; one that was fingerprinted also holds its location hashes, so 16.
- **A patched list the panel can't vouch for (E1).** `snapshotPatched` built on the list held whenever its counts agreed, which
  assumes every change since it was taken came as a delta. Notes come only from `playlist_callback_single`, the active playlist's,
  so an edit made while the host had switched away and back before the panel's switch block ran, with the count kept, was never
  noted, and E1 had removed the whole copy that used to bring the list back in line. Now, before anything moves, the host holds the
  list's handles to the playlist's at `patchCheckPlaces` (`PlaylistDelta.h`): the two kept tracks either side of each place the
  edits changed, at up to 16 of those spread over the patch, and the kept ones among 32 places spread over the list, at most 96
  `playlist_get_item_handle` calls, each O(1), and one walk over the runs. Any mismatch copies the whole list
  (`PatchOutcome::Mismatch`, `delta_handles` `a` = 2), which the `--edits` report counts and flags. Not timed in the app; off it, the
  places for 25k scattered ranges take well under the test's 20 ms bound under the sanitizers, and 96 gets is far under 0.1 ms
  at any plausible cost per get. What it can still miss: an edit nobody heard that changed no place it looks at, such as a track
  replaced or two swapped in the middle of a long run, away from the heard edit and the spread; that track stays wrong in the list
  held, so a lookup won't find it there and a span reads the old one, until the next whole read (an open, a validation, a list a
  job still holds). Not S21's marks: every item event marks its playlist through the set callback, heard or not, and on the active
  list a heard edit marks it too, so a mark since the list was taken can't tell one from the other. A stronger guard for the gap
  named here would be a second mark kept per playlist for item events while it isn't active, which `playlist_callback_single`
  can't hear: not done, as it needs the store and the callbacks changed and rests on which events the single callback hears, which
  isn't verified. Tables: the gap, with the unheard track next to a heard insert, is caught and copied whole, and a lookup then
  finds that track where it is; one away from every place checked gets past, which only the fake host's whole compare (the debug
  build's) sees. The places' own tables are in `Tests/PlaylistDeltaTests.mm`, and P6's random edits check each place is a kept
  track where the patch has it.
- **The builder's sleep at quit (N1F).** The pacing sleep and the pause's 50 ms polls were `sleep_for`, deaf to the gate, so a quit
  in one waited out the rest of it, overshoot included: up to about 250 ms between chunks was seen, and d3-binf's 146.7 ms wait was
  a sleep, not a read. Both now wait on `ShutdownGate::pauseUnlessClosing`, a condition variable that `beginShutdown` signals, so
  the wait at quit is the rest of the chunk out at most, its query and its scan. The timer coalescing that stretches a utility
  thread's sleeps stretches this wait the same way, but the close wakes it at once. `Tests/ShutdownGateTests.mm`: a 10 s pause ends
  at the close and says so, one on an open gate runs its time, one on a closed gate is none; without the signal the first fails 2
  checks. The docs that said a quit's wait "can be a chunk and then its sleep" or "covers a chunk and the sleep after it" (N1, N1F,
  `GROUP_SUBGROUP_DETECTION.md`, `BackgroundLayoutBuilder.h`) are put right: it was the rest of the chunk or the rest of the sleep,
  and now only the chunk. Not measured: `--builder-inflight` is the run for it.
- **`--builder-switch`'s trigger (N1F).** Its gate asks for a chunk out at the switch in 3 of 3 opens, but after the poll that saw
  one the switch resolved the list, read its anchor, asked the load, wrote the events out and wrote `trial_begin`, all before it
  sampled `builder_at_switch`, and a 64-track chunk is about 1 ms warm: an open could miss it by timing alone. That prework now
  comes before the wait, as the item count already did (`prepareSwitch`), and after the poll the switch samples the builder, notes
  it, looks at `chunkOut` once more, and goes back to waiting if the chunk has ended, up to 20 tries (`kBuilderSwitchTries`), then
  the existing `no_build_in_flight`. A try notes `builder_at_switch`, with its `tries=`, only when its first look sees a chunk out, and
  the second look that decides the switch isn't noted; the report keeps the last note per open. So the two rows that count a build
  reading and a chunk out at the switch read 3 of 3 for every open that switched, and their FLAGs can't fire: the check is the
  switch itself, and `no_build_in_flight` is what fails. What's left between the last look and `switch_req` is the counts it starts from and a clock read. `docs/OPEN_PATH_PROBE.md`
  had the 4ec0ce1 query to `trial_begin` "at most 0.49 ms": it was the shortest of three, 0.49, 2.11 and 2.36 ms, put right there
  and in N1F's review; N1F's bullet that said the switch still came with a chunk out now says it's the poll that does. Self-test
  rows: the fake app writes the switch in the new order, `trial_begin` before the error when no build comes, which still stops the
  driver and says which, and an open that tried twice notes the builder twice and counts once (3 of 3, three samples a side). With
  `trial_begin` before the wait, the report's Perturbed counts only from `switch_req` (or `load_view_b`) on, so an orphan sweep or a
  flush in the wait doesn't mark the open; in every other trial nothing comes between the two, and two report checks hold it. Not
  run: the probe's own loop runs only in the app.
- **Docs that said more than is so.** S22's reason for no `beginCommit` and `endCommit`, "no commit runs in a `CATransaction`
  today", was wrong, as `-applyPlaylistChanges:changedTracks:` opens one with `setDisableActions:YES` around a flush with a
  removal: the true reason is that that one is the controller's, around a whole flush and outside the session, and hooks around
  each commit would put every other commit in a transaction it never had (90d9c5b's message says the same wrong thing and stays).
  E1's "Left on main" had an edit copy the whole list only when none is held; it lists every fallback now: none held, a list a job
  or a lookup still holds, one taken while a note waited or with a note waiting now, counts that don't agree, deltas that aren't a
  patch, and the guard's mismatch. The changelogs' line said the track list, albums and rows are updated where the edit is: the rows
  are still rebuilt whole on each push, only with less to do, and the line says so.

## 2026-11-13: Phase 3 before and after (S29)

Phase 3's exit run (D127) and the OS-cold hit run (D129) side by side. Every number is a median in ms from a probe report, in
the sandbox, with the fixtures and rows of "Open-path baseline" above: `10k` and `50k` are concatenated saved playlists (1,011
and 6,877 groups), `deep` is the saved position at track 8,000 or 40,000, past the old 5,000-track prefix, `mid` is track 2,249
and `none` no saved position.

**Where each column comes from.**

- **Before:** 3d647e3, phase 1's last commit, whose archived probe build the 2026-11-06 baseline also came from, run again
  under today's driver: label `p3x-old-full`, the full matrix, 54 launches. Its probe can't run the miss, hit or edit
  matrices, so those rows have no before.
- **After:** the tip at 1de2281. `p3x-tip-full` is the full matrix with no layout files, so every app-cold and first-visit cell
  is a miss; `p3x-tip-miss` the miss matrix at the deep anchor, OS cache warm and art store primed; `p3x-tip-edits` the hit
  matrix with layout files and the art store primed, and `--edits`. OS-cold hits are from `x2-coldhit` at 277f37b, which only
  adds probe tooling to 1de2281.
- **One sitting:** both builds ran on 2026-11-13 from 16:52 to 17:18, rows alternating which build went first, on the built-in
  display only (120 Hz in every tip launch; 3d647e3's probe doesn't record the screen, and the external display was
  disconnected for the run), with the daily instance open and load medians of 6.4 (tip) and 6.9 (old). The cold-hit run was
  18:26 to 18:31 on the same display. Every label exited 0, no crash report, no flag on the tip's full, miss or edits labels.
- Cold columns count from `loadView`, switch columns from `switch_req` (D10). A cold trial ends at the host's own switch away
  (D46), so full detection and art come from the first visit.

| Median ms | 10k before | 10k after | 50k before | 50k after |
|---|---|---|---|---|
| App-cold first paint at the saved position, `deep`, no layout file | 231.2, flat | 83.4 | 528.5, flat | 88.4 |
| The same at `mid`, grouped in both | 242.8 | 82.5 | 515.4 | 87.8 |
| App-cold first paint, layout file hit, `deep` | none kept | 90.1 | none kept | 93.8 |
| App-cold grouped paint, no saved position | flat at 80.1 | 89.3 | flat at 77.2 | 85.0 |
| First visit, grouped paint, `deep`: no file / hit | 25.4 | 32.9 / 11.5 | 1,323.5 | 16.1 / 9.8 |
| First visit, grouped paint, no saved position | 2,049.5 | 12.4 | 3,142.7 | 7.7 |
| Revisit, grouped paint, `deep` | 31.5 | 12.2 | 54.6 | 13.7 |
| Visible art, first visit, from the store | no store | 37.5 | no store | 35.7 |
| Visible art, first visit, store empty (over the network share) | 4,034.8 | 2,217.5 | 2,509.8 | 1,778.7 |
| Full detection, first visit, `deep` | 20.6 | 549.1 | 1,318.0 | 1,083.5 |
| Full detection, revisit, `deep` | 25.4 | 1.7 | 51.3 | 3.1 |
| On main per edit: one track added, removed or tag-updated | not measured | 1.0-1.6 | not measured | 2.4-3.9 |
| Full replace (D11, under 50): visible region grouped / whole list | not measured | 12.3 / 34.4 | not measured | 14.1 / 24.5 |
| OS-cold first paint at the saved position, `deep`, reported: miss / hit | 1,987.3, flat | 101.6 / 84.8 | 3,278.7, flat | 97.2 / 88.1 |

- **flat:** at the saved track, with no headers on the rows there yet: past the old prefix, or, with no saved position, the
  old async path's ungrouped rows. **none kept:** the old build kept no layout over 500 groups.
- **Full detection.** The old 50k first visit spent 1,230.5 ms of its 1,318 walking durations on main, before its first paint
  at 1,294.7. The tip's full detection runs off main after its first paint, and Durations reads 0.0 to 0.2 ms on main
  everywhere, where the old walk took up to 3,289 ms OS-cold (50k `mid`).
- **The 10k first visit** comes after a 50k cold trial in the same launch, and the 50k fixture holds every 10k track. The old
  build's cold trial walked all 50k on main, so its 10k first visit read warm tags, as the baseline entry warned; the tip's
  cold trial reads a window only, so its 10k first visit reads tags nothing has read: 27.3 ms on main for the window's 265
  tracks, 549 ms off main for the rest. 50k's first visit, after a 10k cold trial, is the one to compare.
- **Edits and the full replace** (hit matrix). Every edit patched the list, 3 of 3, with no whole-list read, 9.7 to 15.7 ms
  from the edit to its draw. The replace swaps the list for the other fixture's tracks in one clear-and-add, so one flush: the
  10k column replaces 10k with 50k tracks, the 50k column the reverse. 3 of 3 under 50 ms on both, anchored rows moved 0, put
  back track for track 6 of 6.
- **Three saved playlists** (the baseline's `p4`, `p2` and `cached`), app-cold first paint at the saved position: 140.7 (flat),
  233.7 and 119.6 (at the top of the list, not at the saved position, D62) before; 81.5, 87.4 and 85.2 after, all misses.
  OS-cold: 185.0, 2,072.1 and 621.6 before; 87.1, 108.1 and 142.5 after on a miss, 83.9 for `cached` on a hit.

**Against V2_PLAN section 3.1, at app-cold on both fixtures:** first paint at the saved position, grouped, 82.5 to 93.8 ms on
every row, miss or hit (81.0 to 87.4 on the saved playlists); visible art from the store 23.5 to 37.5 ms (miss and hit
matrices); full detection off main, anchored rows moved 0 and drift 0.00 px in every switch column; D11's full replace 12.3
and 14.1 ms. Met. OS-cold, reported: a hit is 84.8 and 88.1 on the fixtures and 83.9 on `cached`, within 3 ms of app-cold, so
N2 was skipped (D129). Two of its 18 samples were over 100 ms (123.9 OS-cold at 10k, 103.5 app-cold at 50k), both in the
host's part before the panel's first draw.

**Still open.**

- **A cover never stored** comes over the network share on a first visit: 654 to 5,672 ms over the tip's rows (old 2,510 to
  8,808), against 300. Only covers seen before meet the target. The share's latency changes by the day (the same old build read
  765 to 2,933 in the 2026-11-06 baseline), so art compares only within one run.
- **No saved position:** the tip's grouped paint comes about a frame (8 to 9 ms) after the old build's ungrouped first paint,
  89.3 against 80.1 and 85.0 against 77.2.
- **A first open nothing has read:** the window's tags are read cold (the 10k first visit, 32.9 ms against 25.4), and until full
  detection lands, 520 to 549 ms at 10k and 1,023 to 1,084 ms at 50k on a first visit, albums away from the view have blank
  headers and the scrollbar is an estimate.
- **OS-cold misses** are 101.6 to 142.5 ms on 4 of 9 rows: the window's cold read on main, 60.7 ms for 254 tracks on `cached`. A
  hit reads nothing there, and the background builder leaves a miss to a list's first open only.
- **A replace that keeps the count**, such as a sort, shows the old headers until validation ends. The probe's replace changes
  the count, so there's no number for it (D125).

## 2026-11-13: Fixes from the phase 3 review (FX5)

From the cross-model review over b7a8728..1de2281's product files (D131). Not run in the app or the sandbox: the builds, the test
suites, the probe build and the benchmark are what ran these. One commit each, 8303fad..cfd4227.

- **A window that read the whole list kept its K.** `openWindow` gave every window an estimated K of at least 2, and a window
  that covered the list goes to validation, whose same-groups branches swap `m_raw` in without `applyRawLayout`, so K stayed
  and `idleForBackgroundBuild()` never said idle on that list. `applyRawLayout` now sets K to 0 for any full layout, which
  `deriveDisplayLayout` already ignored K for. Table (miss): a 40-track list with no file is idle once validation lands.
- **A lookup's list of another count.** `findChangedTracks` takes the list again when its count no longer matches the host's,
  which only an unheard edit does, and `groupsChangedAt` then ran a span over groups of the old count: inline by
  `spanReadsOver`, which went by the groups alone, and `detectSpan` fell back to `detectFull` on main, with no cancel. It now
  opens the list again where it is; `spanReadsOver` also takes the list's count, so no caller can judge such a span short.
  Table (full): an add no callback heard, then a tag change's lookup: a window, no span, where the commit before read 2,002
  tracks inline.
- **The set waiting for the next lookup** was copied whole at every flush while a lookup was out, quadratic in the flushes
  while the knob held an answer. `SdkPlaylistHost`'s merge now grows a set it made in place when nothing else holds it
  (`use_count() == 1`), and the session passes the waiting set first. Table (p): 200 flushes under a held answer walk at most
  400 tracks in the fake host's mirror of that rule.
- **A worker that throws.** `dispatchAsyncGuarded` logs and swallows it, and the job or lookup never told the session, which
  kept `m_job` or `m_findOut` and never went idle. `LayoutDetector::Failed` is a completion on main for it, after a flush,
  and never for a cancelled job: the session lets go of the request, keeps what's up and what it still has to read, and the
  next edit, lookup or open reads it; nothing retries from the failure. After a failed continuation the window stays up, so
  the builder still waits for that panel until then. Table (failures).
- **A drag promise with no resolver answer** fell back to the display text's path, which after a remount can name another
  disk's file, and with "Drag to Finder moves files" on a drop could move it. The drag start now takes the host's stats for
  each track (`get_filestats`, from memory), and the text path stands only if the file there has the same size and a time
  less than a second off; otherwise the item gives no URL. What a reader sees for that, through a private pasteboard: empty
  data for the URL type; `readObjectsForClasses:` gives an empty, non-file `NSURL` for it, and AppKit's file name list
  leaves it out and logs "An invalid URL was found on the pasteboard". What Finder does with it is untested. A copy that kept
  the file's size and time matches too.
- **An edit made while the host was away and back.** The session keeps the mark sequence of the last time it heard every
  change to its playlist (`m_heardMarks`, at an open and at each flush of item events), and a switch or set-change handler
  that finds the playlist still active opens it again as a refresh if the store marked it since. Not caught: the same with an
  edit the panel heard after the unheard one and before the handler, as both mark and the store keeps the last; the host's
  check of a patched list is what's left for it, as before. Tables (patched).

From the second review of FX5's commits, two more (not run in the app or the sandbox either):

- **The text check read a dead stack slot.** `dragPromise` took the host's stats as `const HostFileStats &`, and a block
  captures a variable of reference type as a reference, not a copy, unlike a lambda's `[=]`. The drag start passes a
  loop-body local, gone before the session starts, so at a read with no answer the check compared the file with whatever was
  in that slot, and a right text path got no URL. The probe passed a vector element still alive during its synchronous read,
  so its smoke line didn't show it. `textIsTheTrackByStats` (`SimPlaylistDragItem.h`) takes the stats by value; DragItemTests
  calls the block past the stats' scope, and the suite's ASan stops a by-reference variant with stack-use-after-scope.
- **What that check goes by is the host's memory.** `get_filestats` is what the host last read, so a right path whose file
  another app changed since, or one the host has no stats for, is left out of a drop after no answer or a slow one, which
  D131 takes. Smoke's `promise_stats` line counts, for the tracks the resolver answers, how many of the files it names have
  the host's stats, and the first difference with no path; no run has it yet.

## 2026-11-14: The view sizes its own document (B1a, M14)

Not run in the app or the sandbox: the builds, the view suites and the probe build are what ran this.

- **One writer.** `-updateDocumentSize` (was `-sizeFrameToContent`) runs from `-reloadData`, from the setters of the three
  width inputs (columns, group column width, decoration gutter), from the columns controller's no-fit branch, and from the
  view's own watch on its clip's frame, put on in `viewDidMoveToSuperview` and taken off in `viewWillMoveToSuperview:`.
  It asks for a redraw when it changes the size. The watch replaced the controller's two frame observers: the scroll
  view's, which refit on every frame change, and the clip's, which refit on a new width and marked the art column. A
  change of the clip's height alone, a legacy horizontal scroller showing or hiding with the scroll view's frame as it
  was, sized nothing before (B9's pin), so a short list's document stayed as tall as the clip had been.
- **A resize gives one `frame_cb` span, not two.** That isn't a saving. Between them the two spans did one fit and one
  sizing that changed anything (the other observer's fit found nothing to do), and the one span does the same, so "Our
  frame callbacks" should read about the same; only the count of `frame_cb_b`/`_e` pairs in an events file drops. The one span can still nest, when a
  refit shows or hides a scroller. The watch is on from the moment the view becomes the document, earlier in `-loadView`
  than the controller's observers were, so a scroller settling there is a `frame_cb` inside `load_view`, which the gap
  table counts as loadView's.
- **The refit goes by width only.** The handler sends a new clip width to the delegate (`visibleWidthDidChange:`, the
  columns' `refitIfClipWidthChanged`) before it sizes, so a stale content width can't show a horizontal scroller in
  between. A change that leaves the clip's width alone no longer refits, so a stretch fit left stale by a column drag waits
  for the next width change instead of the next resize of any kind (with legacy scrollers a height change that shows or
  hides the vertical scroller changes the clip's width, so it still refits).
- **Tests.** SimPlaylistViewFrameTests' two pins are flipped and renamed (`testClipHeightChangeSizesDocument`,
  `testWidthSettersSizeDocument`), with three cases more: a size change alone asks for a redraw and the same size doesn't;
  the new width reaches the delegate once per change, never for a height alone, before the sizing; the watch leaves with
  the view and comes with the next clip. Eleven scratch mutants of the view each fail at least one of them.

## 2026-11-14: Phase 4: the view boundary

The plan's B1-B10, built from `code-reviews/2026-11-05-v2/p4-design.md` (D134): the view behind a data source and a delegate,
with no foobar2000 SDK, and every list operation behind `PlaylistCommands` and `PlaylistEditHost`. 34 commits, 95720f4 to this
one, in seven batches, each ended by sandbox gates the orchestrator ran with no agent running. Every move kept behaviour as it
was, quirks included (`BACKLOG.md`, "Found in the phase 4 design read"), and console lines word for word, which `--listops`
compares. `docs/VIEW_BOUNDARY.md` describes the result.

**The batches.**

- **P4-0** (B9s, scratch only): a window-less layer-backed view in an ASan/UBSan binary draws, scrolls and takes drags, 63 of 63
  checks, so the view suites are ordinary `run_tests.sh` suites and not the plan's probe fallback (D135).
- **P4-1** (95720f4..31331c0, BT1-BT3f): tooling first, as no list operation, drag build or drop had been measured in the app.
  `host_same` in `--estimated`, the Finder-open policy's marks, a drag start that builds its items before its session
  (`-buildDragStart:`), and the 33-step `--listops` trial, recorded as `p4-base`.
- **P4-2** (8e41594..338a39b): `PlaylistActionPlan`, `PlaylistEditHost` with track identity on `TrackList`, the fake as an edit
  host, `SdkPlaylistHost` as one, and `PlaylistCommands` for the selection push, focus echo, press, activate, queue, remove, sort
  and reverse.
- **P4-3** (0cc1fc7..537ed71): local drags (M5 moved, not changed), path, location and URL drops, the import's place through
  `planImportInsert` (B4c), and `FinderOpenPolicy`, `PlayingPlaylistGuard` and `LibrarySelectionSort` out of
  `PlaylistCallbacks.mm`.
- **P4-4** (90d3c9b..1898fd6): `SimPlaylistDropPayload`, the drag source built on the delegate's side (`DragSourceBuilder`),
  undo, redo, play/pause and search through the delegate, and `SimPlaylistRowProvider` for art, decorations and column values.
- **P4-5** (4481c3f..b3bf65f): the view compiles with no SDK (`AlbumArtPlaceholder` out, `check_sdk_free`), the view suites, the
  one protocol split into a data source and a delegate with every method `@required`, and no `_needsFullRedraw`.
- **P4-6** (144eb1a..f7e0942): the view is the only writer of its frame (B1a, the entry above), and the session scrolls and
  captures through the view (B1b).
- **P4-7** (ef37235 and this commit): no SDK types in the controller's header, changed tracks made once per flush for every
  panel, and these docs.

| Lines | At 7a13034 | At this commit |
|---|---|---|
| `SimPlaylistController.mm` | 2,120 | 1,161 |
| `SimPlaylistView.mm` | 2,519 | 2,358 |
| `SimPlaylistView.h` | 270 | 321 |
| `PlaylistCallbacks.mm` | 915 | 518 |
| `build.sh` suites | 43 | 54 |

**Against the plan's exit.**

- **Controller at or under 800 lines: unmet**, at 1,161. The design expected about 1,150 (1,050-1,250); per the plan, the count
  is reported and no more moves are forced. P4-X (the panel side and knob watch in their own file, the probe category in a
  probe-only file, to about 700-780) waits for the user's yes.
- **The view compiles without the SDK: met.** `PASS check_sdk_free` in every `build.sh` since B8a (22efeb5): the view, the drop
  payload, the drag item, the placeholder, `PlaylistCommands` and, since B10, the controller's header, plain and as the probe
  build, after a negative control that has to fail in both. `SimPlaylistViewLinkTests` is the link half.
- **Offscreen draw test: met.** `SimPlaylistViewDrawTests` draws a model slice with a fake data source and no window, under ASan
  and UBSan, with `SimPlaylistViewFrameTests` and `SimPlaylistViewKeyTests` beside it.

**The batch-tip gates, as decisions.md records them.**

- **P4-1, `p4-base`** (D139, 31331c0): shots 29 of 29 the same as `s18-tip`, primed, stable; `--listops` twice, 33 of 33
  driven, checks 5 of 5, M5's answer yes (the read-back found the tracks where `playlist_insert_items` said), the two runs the
  same; `--estimated` both launches, host same 111 of 111 clicks; `--edits` on main 0.8-1.4 ms at 10k and 2.4-4.1 ms at 50k per
  edit, no whole-list read outside the replace steps, patched 3 of 3, Finder marks "armed, detected, refused: no undo point
  (append)" 3 of 3 in every replace row; smoke promise read back 20 of 20, the host's stats 20 of 20.
- **P4-2** (D141, 338a39b): `--listops` the same as `p4-base`; shots 29 of 29; `--estimated` host same 111 of 111; `--edits` 0.6-1.4
  and 3.2-4.3 ms, Finder marks equal.
- **P4-3** (D143, 537ed71): `--listops` the same; `--edits` Finder marks equal, 0.8-1.3 and 1.9-3.9 ms.
- **P4-4** (D145, 1898fd6): `--listops` the same; smoke 20 of 20 on both lines; shots 29 of 29, manifest totals art 75, no_image
  29, loading 0 as at `s18-tip`; `--edits` Finder marks equal; visible art from the store 37.8 and 37.5 ms; `--return` all shown,
  1-2 draws, none of the whole view; `--flick` longest draw 6.6 and 8.4 ms, the 8.4 the machine that hour (run alternately with P4-3's tip:
  8.3 and 7.8 against 8.2 and 8.2); `--estimated` 111 of 111.
- **P4-5** (D147, b3bf65f): `PASS check_sdk_free` and the four view suites; `--listops` the same; smoke passed, with the drag
  source's own promises 20 of 20 and none with another track's stats; shots 29 of 29, manifest totals equal (the placeholder
  check); `--return` all shown; `--flick` 6.4 and 6.5 ms; `--estimated` 111 of 111.
- **P4-6** (D149, f7e0942): `--listops` the same; shots 29 of 29, totals equal; hit rows first paint at the anchor in every
  sample, shift 0 rows and 0 px, first paint equal to positioned paint, app-cold 90.7, 93.3 and 80.8 ms, first visit 12.2-12.4,
  revisit 12.6-13.3; miss rows the same, app-cold 89.6 and 89.7, visits 10.0-12.2; the cold breakdown as at FX5, our frame
  callbacks 0.0 ms; `--estimated` 111 of 111 with anchor shift 0.00; `--knob` 8 of 8, drift 0.00; `--edits` 0.8-1.4 and 2.0-4.1
  ms; visible art 30.5 and 37.8 ms; `--return` all shown; `--flick` 6.7 and 7.2 ms.
- **Crash reports:** two, at D139's and D143's `--listops` quits, both in another component's art worker on a global queue with
  no SimPlaylist frame (D139's rule), and none after.

**P4-7's tip and the phase exit** (D151), on a0ed72a's archive, 16:04-16:10, built-in display, no agent running:

- **`--listops`:** 33 of 33 driven, checks 5 of 5, the same as p4-base field for field.
- **Smoke:** passed; the drag source's promises 20 of 20, read back 20 of 20, the host's stats 20 of 20.
- **`--edits`:** per span edit on main 10k 0.9-1.4 ms and 50k 2.5-3.8 ms, 0 whole-list reads outside the replace steps, the
  tag-update rows (now one changed-tracks set per flush, B10) span after their lookup in all 3 samples, 0.9 and 2.5 ms on
  main, Finder marks equal to p4-base.
- **Reduced timing matrix:** hit rows first paint at the anchor in every sample, shift 0 rows and 0 px, moved after the first
  draw 0, first paint equal to positioned paint; app-cold 85.2 (10k), 88.5 (50k) and 80.2 ms (cached), first visit 10.7-11.4,
  revisit 12.8-14.1. Miss rows the same: app-cold 87.0 and 89.0, first visit 9.3-10.2, revisit 11.9-14.4. Phase 3's exit
  (FX5, D133): app-cold 81-104, visits 8-15.
- **`run_benchmark.sh`:** checksum 4419639474; fill_frame_min 9.96 us and reload 9.6 us against 10.42 and 10.5 at FX5, faster
  by more than its noise with no model change in phase 4, so read as the machine's state, not a gain.
- **`nm`** on the normal binary: no `spl_probe` symbol. **Crash reports:** still the two above. **Controller:** 1,161 lines,
  short of the plan's 800 (BX1 and BX2 wait for the user, D134).

The phase review runs after this.

**What a user sees,** in both changelogs, untested in the app:

- **B4c** (89e57d9): dropped files and URLs go in where the list is when the import ends, at the end if the drop place is past it
  by then, and the first added track gets focus, appended too; a playlist locked against adding by then gets nothing, and the
  console says so.
- **B1a** (115c735): with scroll bars always shown, a list shorter than the panel grows into the room a hiding horizontal
  scroller leaves, instead of keeping a strip that took no clicks or drops.
- **B1a's refit** (D148): after a column drag, a resize that leaves the clip's width as it was no longer refits the
  stretch columns; they refit on the next change of that width.
- **Smaller, no changelog line** (D142, D144): a cross-playlist Move finds both playlists by ref for its read-back and second
  source check, where an index could name another playlist after a tab moved inside the insert's callbacks; a path or URL with
  no UTF-8 form is left out of a drop instead of reaching the host as a null pointer; an exception while capturing a drag gives
  a drag with no paths instead of ending in AppKit. Untested in the app.

**Not reached by any suite or trial:** the controller's side of `visibleWidthDidChange:` (the refit) and the columns' no-fit
branch, which only the tip gates run; the import completion in `PlaylistImport.mm`, whose rule the fake copies; and
double-click and Return activating the right track since B8b passes the playlist index. The view's key rules behind the
first-responder gate are out of a window-less suite's reach; the `--listops` trial's five undo and redo steps send Cmd+Z and
Cmd+Shift+Z through them. These are on the design's hands-on list (section 5), with the rest of what needs a
hand. `AlbumArtCache.mm` in `src/Core` now includes `UI/AlbumArtPlaceholder.h`, the first Core to UI include, left for the phase
review (D146).

## 2026-11-14: Layout params (F1)

Phase 5's first step, from `code-reviews/2026-11-05-v2/p5-design.md` (D153). Not run in the app or the sandbox: the builds,
the suites and the probe build are what ran this.

- **Parsed, not read.** `instantiate` unwraps the host's parameters as album art does (`unwrapNSObject`, a dictionary or
  nil) and makes the controller with `-initWithParameters:`, now its designated initializer; `-init` passes nil. The parse
  (`Core/PanelHostParams`, no SDK) runs first, then `-init`'s old body as it was, in its order. Nothing reads
  `_hostParams` yet: F5 and F6 read `shell` and `chrome`, phase 7 `bind`.
- **The rules.** Anything but a dictionary gives the defaults; a key or value that isn't a string is skipped before any
  `UTF8String`; keys match exactly, keyword values in any ASCII case; `guid:` has to be `guid:{8-4-4-4-12}` or the bind
  is Unknown; any other value is the key's default. `jl_slot` and `jl_bind` are kept verbatim.
- **Shell sets.** `capture_refshots.sh --params jl_host=shell,jl_slot=main` puts `panel_params` in the shots trial, and
  the probe hands them to the shot panel's `-initWithParameters:` and notes what it parsed. The default identity is the
  hash of the shots alone, as before, so no classic set's name moves; `--identity` prints it. `OPEN_PATH_PROBE.md`,
  "Shell sets".
- **The glass shot's limit, corrected.** Offscreen, the effect view paints opaque grey, not nothing (design correction
  9), so alpha 0 in a shot means nothing filled that pixel. F5 can be gated on it offscreen.

## 2026-11-14: A shell run copy (FTa)

Tooling only, from `p5-design.md`'s FTa. Not run against the real profile: the self-test's fake tree is what ran it.

- **`prepare-run --add-component foo_jl_shell`** clones the installed shell from the daily `user-components` into the run
  copy only, refused if a file of it changes during the clone or the copy doesn't match, and records its version and
  binary sha256 in `run/.extra_components`. It stays on `EXCLUDED_COMPONENTS`, so base never holds it, and the next
  reset drops it.
- **`prepare-run --layout <file>`** writes one of the tracked templates in `Scripts/layouts/` as the run copy's
  `UI-Layout.txt` and reads it back. A layout naming `jl_shell` is refused without the shell in the copy.
- **Stacked templates.** `shell-tabs`, `shell-typed` and `shell-chrome` each put two panels under one
  `splitter horizontal`, so both get the full width. That this splitter stacks is read from base's nesting, not seen:
  the first panels launch should show both panels at x = 0. `OPEN_PATH_PROBE.md`, "Shell run copy".

## 2026-11-14: The panels trial (FTb)

Tooling only, from `p5-design.md`'s FTb. Nothing here was launched: the unit tests, the report's fixtures and the
self-test's fake tree are what ran it. `OPEN_PATH_PROBE.md`, "Panels".

- **Trial kind `panels`.** Every panel the host made, in the real window, through `glass0`, `glass1`, `header` (settings
  through the config overlay, as the shots set them) and `resize` (a 40 pt drag of a column of the first visible shell
  panel, through the columns controller's header delegate). Each step settles on its settings applied in every panel,
  every cover in view of a visible panel answered and drawn, then a second with no draw, or 30 s. Then a `# panel` line
  per panel and the window's image, `panels-<step>.png`.
- **What a panel's covers show** is folded from its own draws from its first, as Visible art is for one panel, so
  `art_held_placeholder` can show a second panel's cover left on the placeholder (F7). The fold runs after `draw_e`, and
  only in a plan with this trial.
- **`fill_index` and `stored_fill_w` are -1** until F4a's `ColumnFitter`: no column fills the width yet.
- **`alpha0_pct`** comes from rendering each panel's root offscreen at the window's scale, which draws what memory has,
  so it's taken after the art fields and folds nothing. `bg_rgb` is the window's image under that render's most
  common pixel, reported only.
- **`measure_open_path.sh --panels`**: one launch on a fresh run copy, with `--layout`, `--add-component`,
  `--no-art-store`, `--hold` and `--component`, every per-launch check and `quit-check`. The copy is marked as the
  label's, and `--reuse-run` refuses it, so no timing runs on these layouts.

## 2026-11-14: Panels trial fixes (FTc)

Probe tooling only, from P5-1's review (D155). Nothing here was launched: the report's fixture and the self-test's fake
tree are what ran it.

- **The resize step's header.** `-probeResizeColumnBy:steps:` marks the header bar for display after each
  `didResizeColumn:` call, as the header's `mouseDragged:` does, so `panels-resize.png` shows the divider where it went.
- **The scroll view's rect.** The `# panel` line gains `scroll_top` and `scroll_h` (points, from the panel's top), after
  `header_accent`, and the report's Panels table with it. The exit's shell-chrome row, "scroll view at full panel height",
  reads them: 0 and the root's height.
- **Three refusals self-tested.** `prepare-run --add-component` with an Info.plist that has no version, or names no
  binary (each takes the copy out again), and with the daily component folder a symlink.

## 2026-11-14: Colour roles and the header bar pinned (FH)

Tests only, from `p5-design.md`'s FH, before F2a and F2b move SimPlaylist's colours onto `shared/UIStyles.h` roles. As
measured on this machine (macOS 27.2.1, Reduce transparency off).

- **`SimPlaylistColourRolesTests`**: each role SimPlaylist draws with `isEqual:` today's catalog colour, and
  `headerBackgroundColorForGlass(None)` is nil. Identity is the only thing that sees some swaps: `textBackgroundColor` and
  `windowBackgroundColor` resolve to `controlBackgroundColor`'s bytes here (255 light, 30 dark), so no pixel probe can
  tell them apart.
- **`SimPlaylistHeaderBarTests`**: NSRectFill copies, so a divider and the bottom border leave `separatorColor` alone in
  the bitmap, opaque bar or not: (0,0,0,26) light, (31,31,31,31) dark, premultiplied. The hovered cell is alpha 15, and
  can't tell `labelColor` from `secondaryLabelColor`: same RGB, alpha replaced. Over nothing, a title's most opaque pixel
  is its colour's alpha exactly: 127 light, 140 dark (`labelColor` 216).
- **Resolving a derived colour.** `[[NSColor labelColor] colorWithAlphaComponent:0.06]` resolved to sRGB inside
  `performAsCurrentDrawingAppearance` for Aqua gives white, while drawing it there gives black. The suites resolve the
  catalog colour and set the alpha themselves.
- **Empty playlist, no fill**: "Playlist is empty" peaks at alpha 127 light and 140 dark, `secondaryLabelColor`'s.
- **Baseline builds** at this tree, before F2b touches `shared/`: `build.sh --regenerate` in cloud_streamer,
  queue_manager, spectrum, tidal, vectorscope and album_art all printed BUILD SUCCEEDED.

## 2026-11-14: The scroll view's background pinned (FH fix)

FH left `fb2k_ui::configureScrollViewForGlass` out, though F2b rewrites its opaque branch. Its colour shows only in
elastic overscroll, since the document view is never shorter than the clip, so no shot sees it.
`SimPlaylistColourRolesTests` now checks it by `isEqual:`: `drawsBackground` YES with `controlBackgroundColor`, NO with
`clearColor`, and opaque again after glass. A new `NSScrollView` already draws `controlBackgroundColor`, so the opaque
case starts from a stray state, or a branch that sets nothing would pass. Swapping in `windowBackgroundColor` or
`textBackgroundColor`, or emptying either branch, fails it (scratch copies of `UIStyles.h`).

## 2026-11-14: Colours through existing UIStyles roles (F2a)

From `p5-design.md`'s F2a. Nine view and header bar sites call a `shared/UIStyles.h` role in place of the catalog colour,
and each role is that same colour by `SimPlaylistColourRolesTests`' `isEqual:` check, so nothing draws differently:
- `fb2k_ui::textColor()` (`labelColor`): the group header title and the header bar's hovered cell (alpha 0.06 as before).
- `fb2k_ui::separatorColor()` (`separatorColor`): the group header line and the subgroup line.
- `fb2k_ui::secondaryTextColor()` (`secondaryLabelColor`): style 3's text, the duration, the badge fallback, the subgroup
  text and "Playlist is empty".

The title and subgroup attribute dictionaries stay static (C2): they hold dynamic system colours, resolved at draw time.
They go per view with `jl_theme`. Still literals: the decorator's sRGB colours, the debug text, the drag image,
AlbumArtPlaceholder and Preferences. The playing fill, the queue accent and the drop band move in F2b.

## 2026-11-14: Playing, accent and drop-indicator roles in shared UIStyles (F2b)

From `p5-design.md`'s F2b, the only phase 5 commit that touches `shared/`. Nothing draws differently.
- **`shared/UIStyles.h`**: new `nowPlayingBackgroundColor()` (`systemYellowColor` at alpha 0.15) and `accentColor()`
  (`controlAccentColor`). `dropIndicatorColor()` is now `systemBlueColor`, the colour SimPlaylist's drop band always drew;
  nothing called it on any ref. `headerBackgroundColor`'s base and `configureScrollViewForGlass`'s opaque branch call
  `backgroundColor()`, the same catalog colour; SimPlaylist is their only caller. Untouched: `alternateRowColor`, the
  tinted header's two `controlAccentColor` reads, `blendColors`, `isDarkMode`.
- **View sites**: the playing fill, the queue column's accent style and the drop band call those roles, still `NSRectFill`.
- **Tests first**: `SimPlaylistColourRolesTests` pins the drop band and the accent by `isEqual:`, and the playing fill by
  what it resolves to in light and dark, ±1/255. Against the old header the suite didn't compile (the two roles were
  missing); with only the two roles added, the drop band row failed. An alpha of 0.2, system orange and a colour made once
  and kept each fail it (scratch copies of the header).
- **A derived colour takes the appearance current when it is made.** `[[NSColor systemYellowColor]
  colorWithAlphaComponent:0.15]` made outside `performAsCurrentDrawingAppearance` resolves with NSApp's appearance even
  when converted or drawn under Aqua: green 214, dark's (NSApp is dark here), where Aqua's is 204. Made inside, as the view
  makes it in `-drawRect:`, it resolves with the block's. So the role returns a new colour on each call, and the suite
  calls it inside the block.
- **Builds**: simplaylist, then `build.sh --regenerate` in cloud_streamer, queue_manager, spectrum, tidal, vectorscope and
  album_art, one at a time: all printed BUILD SUCCEEDED, each recompiling its files that include `UIStyles.h`, with no
  warning from it. Spectrogram, on main only, is built at merge time.

## 2026-11-14: jl_chrome honoured (F6)

From `p5-design.md`'s F6. Not run in the app or the sandbox: the build, the suites and the probe build are what ran this.

- **Meanings** (design §11, question 1, the default taken). `none` hides the column header and the list starts at the
  panel's top; `minimal` keeps the header, with resize, reorder and the column menu, but drops the accent tint; `full`, or
  no `jl_chrome`, is the header as the settings make it. `showsHeader` and `headerAccent` in `Core/PanelHostParams`.
- **With `none` that panel has no column menu, resize or reorder**, of the content columns or the group column: they all
  start on the header, and a hidden view takes no clicks. The layout is shared, so an edit in another panel that shows its
  header still reaches it, and Ctrl+scroll over the list still sizes the group column. For SHELL_HOSTING.md (F8).
- **One layout path.** `-layoutHeaderAndScrollView` sets the header's frame at the root's top and its `hidden`, and gives
  the scroll view the rest, or the full height under a hidden header. It replaces loadView's two frames and the header
  size branch of `-applyAppearanceChangedFrom:`, whose `reloadData` now runs only when the scroll view's height moved:
  always in classic (the three header heights differ), never under a hidden header. The session's `viewportResized` is
  false there too. The hidden header stays the columns controller's, so the probe's resize step still drives it.
- **Classic is unchanged.** With no `jl_chrome` the frames are the ones loadView set (from its 400 x 300 root) and the
  header-size branch set, and the accent is the setting, cast as before.
- **Panels trial.** `shell-chrome` should now show `header_hidden=1`, `scroll_top=0` and `scroll_h` the root's height in
  the `none` panel at every step, `header` included, and `header_hidden=0`, `header_accent=0` in the `minimal` one.

## 2026-11-15: Column fitting through ColumnFitter (F4a)

From `p5-design.md`'s F4a. Classic only: not run in the app or the sandbox; the build, the suites and the probe build are
what ran this.

- **`Core/ColumnFitter`** (SDK-free, in `check_sdk_free`) holds two lists: the stored objects, which scripts, persistence,
  reorder, remove and the chooser go by, and the display list the header and the view draw. With forceFill NO, every
  panel in this commit, the display list is the stored array itself and a fit is `fitStretchColumns` on it, with the
  undrawn sum that `-fitColumns` kept now in the fitter. `ColumnFitterTests` compares the two fit for fit, return value
  and widths, over a sequence of widths and a fresh array halfway, as an `applyColumns:` gives.
- **Forced (F4c's)**: only the fill column is a copy, the widest left-aligned by stored width (the first of equals; the
  last column if none is left-aligned). Its width is `MAX(stored, floor((room - others) * scale) / scale)`, so the sum
  stays within the room by under a device pixel; its moves count toward the redraw. `refillToWidth:` sets the copy alone.
- **The header's `lockedColumnIndex`** (default -1) has no resize handle, so no resize cursor or drag: the fill column's
  shown width isn't its stored one. The controller sets it to the fitter's fill index, -1 in classic.
- **Scale**: the window's `backingScaleFactor`, else the main screen's, else 2.
- **Trap kept as a rule**: never swap the header's array inside `didFinishResizingColumn:`. `mouseUp:` pops the cursor
  first and calls it with the resize still marked, so `setColumns:` would pop a second time.
- **Panels trial**: `fill_index` is the fitter's fill index and `stored_fill_w` that entry's stored width; both stay -1
  while forceFill is NO, so in every panel until F4c.

## 2026-11-15: Stretch to Fill in the column menu (F4b)

From `p5-design.md`'s F4b. Not run in the app or the sandbox: the build, the suites and the probe build are what ran
this. No unit test: the menu is in the columns controller, an SDK file; the codec and the stretch fit are tested already.

- **The item.** Right-clicking a column header puts "Stretch “<name>” to Fill" first, then a separator, ticked from the
  stored column's `autoResize`, enabled explicitly (`autoenablesItems` is NO). None on the group column or past the
  last column. Shown in shell panels too: it is the user's saved flag either way.
- **Display index = stored index.** The header's index is into the fitter's display list, which has the stored list's
  order and count; with forceFill NO it is `_columns` itself, and with forced fill only the fill entry is a copy. The
  item's `representedObject` is `_columns[index]`, the stored object, and the action checks it is still in `_columns`
  by identity, as the chooser does.
- **The action** toggles `autoResize`, fits, redraws unconditionally, saves and posts. No `applyColumns:`, so no array
  swap. Unticking keeps the width the last fit gave the column. The `auto_resize` key is 1.6.x's, written only when YES.
- **Known limit kept (D148).** A later drag of another column leaves a band until the next change of the clip's width,
  so the changelog line doesn't promise the fill holds for good.

## 2026-11-15: What a Stretch tick moves (F4b fix)

F4b's review found the changelog line promising more than the fit gives. `fitStretchColumns` shares the room the fixed
columns leave by the stretch columns' current widths, so what a tick moves depends on whether stretch columns already
fill the panel. Read in code and pinned at the fit; not run in the app.

- **Stretch columns already fill the panel.** That is the default layout (Title and Artist stretch, as in 1.6.x) and
  any layout with a chooser template that stretches (Artist, Album, Artist/album, Title, Title / track artist, File
  name, File path). A tick moves no width: the column's width leaves the fixed sum and joins the stretch total, so every
  share comes back as the width it was. From then on the column shares each change of the clip's width by its width. An
  untick of one of several moves nothing either, as the design intends ("unticking keeps the fitted width").
- **A band** (room no stretch column holds, as a drag leaves it, D148): a tick fills it at once. With no other stretch
  column the ticked one takes it all; with others they share it by width.
- **Wording.** Both changelogs now say the column follows the panel's width, sharing the spare width with any other
  stretch columns by their widths, where the design's line said it takes the panel's spare width. The controller's
  comment says the same. `ColumnDefinitionTests` pins the three cases (`fit-tick-on-a-filled-panel`,
  `fit-untick-on-a-filled-panel`, `fit-tick-with-a-band`); the menu action itself is still reached by no test.

## 2026-11-15: Shell panels fill the width, for display only (F4c)

From `p5-design.md`'s F4c. Not run in the app or the sandbox: the build, the suites and the probe build are what ran
this.

- **forceFill from the layout line.** The columns controller's initializer is `initWithHost:forceFill:`, and the
  controller passes `_hostParams.shell`, parsed first in `-initWithParameters:`, so the first load's `applyColumns:` and
  every fit after it see it. A shell panel's fitter is forced: the header and the view draw the stored list with the
  fill column (the widest left-aligned by stored width, else the last) swapped for a copy that takes the room the others
  leave, floored to the device pixel. Classic passes NO: the display list is the stored array, as at F4a.
- **Each drag tick** of a column's divider writes the stored width as before, then, forced only, refills the copy alone
  for the clip's room (`refillToWidth:`), then reloads. Classic still refits nothing per tick (D148). A tick for the fill
  column itself returns at once: the lock already keeps its handle from the header, and its shown width is stored plus
  the slack.
- **What stays stored.** `_columns` and `_layout` keep the stored objects, so scripts, persistence, reorder, remove, the
  chooser and the Stretch item go by them. The copy is in no list the layout is saved from: the drag's end saves
  `_layout`, whose fill entry is the stored object the refill never touches.
- **Panels trial.** A shell panel now prints its fill column as `fill_index`, that column's stored width as
  `stored_fill_w`, unchanged across the `resize` step, and a `band_pt` under one device pixel (0.5 pt at scale 2) at
  every step; a classic panel prints -1 for both and keeps its band.
- **Tests.** `SimPlaylistViewFrameTests`: a forced fitter's display list on a 1,280 pt clip makes the document exactly
  the clip's width, with the columns ending under a device pixel short of it, through a drag tick, a wider clip and a
  narrower one; classic's leaves a band. Its widths are a shape whose copy, unfloored, sums 2.3e-13 pt over the clip: a
  scratch fitter without the floor fails 12 checks there. `ColumnFitterTests`' classic comparison now swaps the arrays
  where the undrawn sum is 0.3 pt, and the step after it moves 0.9 pt: F4a's version passed against a scratch fitter
  that starts the sum over in `setColumns:`; this one fails it in all three layouts with a stretch column, at every
  scale.

## 2026-11-15: Shell hosting docs, readiness audit and plan wording (F8)

From `p5-design.md`'s F8. Docs and one comment; no code changes.

- **`docs/SHELL_HOSTING.md`** (new): what each layout parameter does here, the background table, the fill rules and
  invariants, `jl_chrome`'s meanings (with `none` that panel has no column menu, resize or reorder, and Column Header Size
  changes nothing on screen), a typed `jl_host=shell` in a classic layout, what isn't done, and where the sandbox checks it.
  Its measured lines name their run: the tabs page's `jl_host=shell` with `jl_slot=page` and default chrome and bind
  (P5-1 and P5-3 panels runs), the transparent panels and the hidden header (P5-3).
- **The header's fill in the shell, corrected.** F5's changelog line and the `PanelBackground` comment said the column
  header draws no background of its own in the shell. It does with Header Accent Tinted (accent at 0.15) or with the
  system's Reduce transparency on (its classic colour at 0.8): with no fill the header draws
  `fb2k_ui::headerBackgroundColorForGlass`, which returns nil only otherwise. Both changelogs, the comment in
  `Core/PanelHostParams.h`, SHELL_HOSTING.md, VIEW_BOUNDARY.md and KB 15 now say so. Read in code; no test or shot draws the
  Tinted header (D157).
- **`knowledge_base/15_SHELL_READINESS.md`**, each fact grepped in this tree first: SimPlaylist reads the four keys and is
  the only component reading a `jl_` key; album art, biography and playback controls read their own keys and scrobble
  none; tabs mode's parameters as measured; own blur only outside the shell; `SimPlaylistView`'s hugging and compression
  resistance 1 and no intrinsic size; two repeating timers (the knob watch while an answer waits for the knob, the global
  playing-playlist guard); `keyWindow` only in the probe, `mainWindow` nowhere; the colour row, the remaining literals and
  the theme owner's notes.
- **`docs/V2_PLAN.md`**: the phase 5 exit says "transparent background"; the glass shot's limit says what offscreen glass
  draws (opaque grey) and that the shell's look is gated offscreen; §3.2's shell bullets as built.
- **`docs/VIEW_BOUNDARY.md`**: `glassBackground` means no fill, on the view and the header bar; the header and the view
  hold the fitter's display list.

## 2026-11-15: The controller's probe category in a probe-only file (BX2)

From `p4-design.md` §6 (BX2), run as batch P5-X (D154). A pure move; in the normal binary only the controller's ivar layout
changes.

- **The move.** `SimPlaylistController (OpenPathProbe)`'s implementation went from `UI/SimPlaylistController.mm` to
  `UI/SimPlaylistController+Probe.mm`, verbatim (the `@implementation` block diffs empty against c1f7fc5), with the
  `ColumnDefinition.h` import only it used. The declaration stays in `SimPlaylistController.h` under `SIMPLAYLIST_PROBE`.
  The file is in `PROBE_ONLY_SOURCES` (`Scripts/generate_xcode_project.rb`), so the normal build doesn't compile it, and is
  wrapped in `#if SIMPLAYLIST_PROBE` as `OpenPathProbe.mm` is. The generator now quotes a file reference's path with a `+`
  in it, as scrobble's does. Controller 1,260 lines before, 1,099 after.
- **`UI/SimPlaylistController+Private.h`**, a class extension with what the category reads and nothing else: `_columnsController`,
  `_host`, `_session`, `_hostParams`, `_probeKnobHeld` (probe build only), the explicit storage of the `playlistView`,
  `headerBar`, `scrollView` and `rows` properties (the `.mm`'s class extension still declares the properties; auto-synthesis
  takes these ivars), and `-knobReleased`. SDK-free: the host and the session are forward-declared, and `check_sdk_free`
  compiles a one-line file importing it, plain and as the probe build (18 compiles, from 16).
- **Ivar layout, the one change in the normal binary.** clang lays a later class extension's ivars out first (checked with a
  scratch program and on the binary with `otool -ov`). The `.mm` imports the private header before its own extension, so
  the moved ivars now come after the `.mm`'s: offsets differ, and `.cxx_construct`/`.cxx_destruct` run in the new order. Same
  `__text` size (899,676 bytes on arm64), same symbols, same selectors. What the new destruction order changes, after
  `-dealloc` has run: the session still goes before everything it holds references to (the stores, the detector, the panel
  side, the host); `_commands` is released after the session and `_host` instead of before them, so when nothing else holds
  either, the stateless `SdkPlaylistHost` (defaulted destructors, no members) is freed at that release rather than at
  `_host`'s; `_columnsController` (its dealloc removes its observers, its host is weak) is released earlier; `_knobWatch`
  is nil by then (`-stopKnobWatch`). Construction moves only
  the empty `_host` and `_session` and the default `_hostParams` later. Imported after the extension, the header's ivars
  would come first and the session would be destroyed after what it references: the header and the `.mm` say so.
- **nm.** Normal build: `spl_probe` 0, `SimPlaylistController(OpenPathProbe)` 0, `probe`-named selectors 0, as before. Probe
  build: the same 18 category methods and its method list as c1f7fc5's archive, `spl_probe` 65 as before, 96 probe
  selectors as before; its new translation unit adds one `___cxx_global_var_init` (the prefix header's, which is why the
  file is kept out of the normal build) and 168 bytes of `__text`.

## 2026-11-15: The session's panel side and knob watch in their own file (BX1)

From `p4-design.md` §6 (BX1), run as batch P5-X after BX2 (D154). A pure move: the same calls in the same order, the same
main-thread hops, the same marks; no console line added or removed. Controller 1,099 lines before, 705 after.

- **`UI/SimPlaylistPanelSide.{h,mm}`.** `SimPlaylistPanelSide`, the session's `ViewportProbe`, `LayoutSink` and `PanelHooks`,
  with the controller methods its overrides called written into them: `pushLayout:` and `pushDisplayLayoutOf:` into `push()`,
  `pushGroupDurationsOf:` into `pushDurations()`, `showPlaylist:` into `showing()`, `openLanded` into `landed()`,
  `scheduleSecondRunFor:` into `scheduleSecondRun()`, `activePlaylistOpened` into `activeOpened()`, `editFinished` into
  `editFinished()`, `backgroundBuildSpec`'s body into `groupSpec()` (the controller keeps `-backgroundBuildSpec` for the
  background builder). `currentPlaylistIndex`, `syncSelectionFromPlaylist`, `updatePlayingIndicator` and
  `refreshSelectionTracking` became its public members, which the controller's handlers call too. Each body diffs empty
  against a8a9f2c's once the receivers are renamed, except `scheduleSecondRun` (below) and `refreshSelectionTracking`, which
  reads and sets the controller's holder through a reference.
- **What it holds**, all the controller's and never retained: the session, the host, the commands, the knob watcher, the settings
  and the selection holder (by pointer), bound in `-initWithParameters:` once they exist; the view and the rows, from `-loadView`
  right after the rows are made. Nothing calls it earlier: the session's constructor only keeps it, and the first call is
  `-loadView`'s open. Not the columns controller, which the design listed: nothing moved uses it. The host and the selection
  holder, which the design didn't list, are what `currentPlaylistIndex` and `refreshSelectionTracking` need. The holder stays the
  controller's ivar, so it is released where it was.
- **`SimPlaylistKnobWatcher`**, the knob watch as a small NSObject: `_liveScrolling`, the timer and `_probeKnobHeld`, the
  will-start and did-end observers, and `-liveScrollWillStart:`, `-liveScrollDidEnd:`, `-knobReleased`, `-watchKnobRelease`,
  `-knobWatchFired`, `-stopKnobWatch` and `-isKnobHeld`, byte for byte. The controller makes it in `-initWithParameters:` after the
  session it tells, has it observe the scroll view where `-loadView` observed it, stops its timer where it stopped its own (at
  quit and in `-dealloc`), and removes its observers in `-dealloc` next to its own. It is an ivar in
  `SimPlaylistController+Private.h`, where `_probeKnobHeld` was, so the probe's `-probeSetKnobHeld:` forwards to it;
  `-knobReleased` left the header. `-probeKnobWaiting` still reads the session.
- **Captures that changed form.** `scheduleSecondRun`'s main-queue block held the controller weakly; it now holds a `weak_ptr`
  to the panel side's alive token (`std::shared_ptr<char>`, as the session's own `m_alive`) and reaches the session through the
  panel side. `-dealloc` resets the token first, so the block finds it gone from the same point the weak reference read nil
  (the last release, which runs `-dealloc` at once on the same thread). The old block also held the controller strongly while
  `secondRun` ran; nothing `secondRun` reaches (`performRestore`: the host's focus read, the view's scroll methods and the
  scroll's handler, the rows' `restoreDidEnd`) releases the controller, which the host holds. The knob timer's block held the controller weakly and now
  holds the watcher weakly; the watcher is owned only by the controller, and the timer is invalidated in `-dealloc` (after
  only `-[SimPlaylistRowProvider detach]`, which runs no run loop) and at quit, as before, so it can't fire with the controller
  gone.
- **Binary.** Normal build: the controller lost those 19 methods, `SimPlaylistKnobWatcher` has its 7 plus init, observe, stop
  observing and `.cxx_destruct`; `_liveScrolling` and `_knobWatch` left the controller's ivars and `_knobWatcher` comes after
  `_hostParams`, so it is released before the session, with its timer nil and its observers gone. The new translation unit adds
  one `___cxx_global_var_init`, the prefix header's guarded `_service_by_guid_data_container<ui_element>::data`, which every
  translation unit has and only the first to run initializes. arm64 `__text` 899,676 to 899,156 bytes; `spl_probe` 0. Probe
  build: `spl_probe` 65 as before; the marks are the same (`sel_sync` and `playing` in `landed()`, `apply` in `push()`,
  `dur_walk` in `pushDurations()`, four, two and two cold paths as `openLanded`, `pushDisplayLayoutOf:` and
  `pushGroupDurationsOf:` had).
- **No unit tests.** The moved code reads the SDK (the playing item, the selection manager); the session's side of these
  interfaces stays covered by `Tests/PlaylistViewportSessionTests.mm`'s fakes.

## 2026-11-15: Phase 5: formatting and shell readiness

The plan's phase 5, built from `code-reviews/2026-11-05-v2/p5-design.md` (D153), plus the two controller cuts phase 4 left
for the user's yes (P4-X, given 2026-11-14). 19 commits, 3596404 to 31f8ea5, and this one, in five batches, each ended by
sandbox gates the orchestrator ran with no agent running. `docs/SHELL_HOSTING.md` describes the result.

**The batches.**

- **P5-1** (3596404..1448057): the layout parameters read once at instantiate (`PanelHostParams`), a run copy with a layout
  and the installed shell component cloned in, the panels trial, and an open that lands before it returns.
- **P5-2** (8f9c0d4..b9c5fbf): panels trial fixes, the colour roles and the header bar pinned by tests first, then every colour
  through a `shared/UIStyles.h` role, the same value in light and dark, glass on and off. The playing, accent and
  drop-indicator roles are the only `shared/` change; the six other components that include it built.
- **P5-3** (9e1c78b..95600d0): transparent in the shell with no blur of its own, `jl_chrome` honoured, column fitting through
  `ColumnFitter` (classic unchanged).
- **P5-4** (7a72438..c1f7fc5): Stretch "<name>" to Fill in the column menu, shell panels fill the width for display only, and
  the shell hosting doc and readiness audit.
- **P5-X** (a8a9f2c, 31f8ea5): the controller's probe category in a probe-only file, and the session's panel side and knob
  watch in `SimPlaylistPanelSide.{h,mm}`. Both pure moves; the gates found no difference.

| Lines | At e616d77 | At this commit |
|---|---|---|
| `SimPlaylistController.mm` | 1,161 | 705 |
| `SimPlaylistColumnsController.mm` | 525 | 621 |
| `SimPlaylistView.mm` | 2,358 | 2,358 |
| `build.sh` suites | 54 | 58 |
| `check_sdk_free` compiles | 10 | 18 |

The design expected the controller at about 1,190 without the cuts; P4-X expected 700-780 with them.

**Against the exit** (p5-design section 6), from the panels runs on the P5-4 and P5-X tips (D162, D164):

| Layout | Check | Result |
|---|---|---|
| `shell-tabs` | params arrive | the page panel reads `host=1`, `slot=page` (measured since P5-1, D156) |
| | no empty band | shell `band_pt` 0.44 at every step (under 1/scale); classic 863.91 |
| | transparent | shell `fill=0 blur=0` at glass0 and glass1; `alpha0_pct` 92.5-94.1, classic 0 |
| | own blur separated | classic `fill=1 blur=0` at glass0, `fill=0 blur=1` at glass1 |
| | two panels | both visible, `art_unanswered=0`, `art_held_placeholder=0` |
| `shell-typed` | as above, accent | same rows; both panels `header_accent=1` at the header step |
| | resize | shell `band_pt` 0.44 after, `stored_fill_w` 388.03 unchanged; dragged column stored +40.00; classic band 863.91 to 823.91 |
| `shell-chrome` | none | `header_hidden=1` at every step, column header size 2 included; `scroll_top` 0, `scroll_h` 618.50, the full height |
| | minimal | `header_hidden=0`, `header_accent=0` at the header step |

The captures are the in-process own-window capture only: Screen Recording isn't granted to the terminal (D154).

**The gates, as decisions.md records them.** Every batch tip: `--listops` 33 of 33 driven, checks 5 of 5, the same as
`p4-base` field for field; classic shots 29 of 29 the same as `s18-tip`, primed, manifests equal; smoke passed (promises and the
host's stats 20 of 20); hit and miss app-cold 77-95 ms (one 106 ms median at P5-4, 92 on a re-run, the host's time), anchor shift 0. Shell sets, each stable: `p5-1-shell` (the reference),
`p5-2-shell` the same (colours through roles changed no pixel), `p5-3-shell` transparent as designed (alpha 0 in 87-88% of the
rows; glass equals no glass, pixel for pixel), `p5-3-none` and `p5-3-minimal`, `p5-4-shell` (the fill column takes the band),
`p5-x-shell` the same as `p5-4-shell`. P5-X also ran every anchor trial (hit, miss, t1, cut, return, flick), `--knob` 8 of 8 with
drift 0.00, `--estimated` every check, `--edits` with no whole-list read outside the replace steps, in-flight and the three
builder trials, all as at FX5 and phase 4's tips. One flag carried: builder-switch first paint with a build running +9.5 ms
(FX5 +6.7), with the sync path unchanged at 8 ms (`BACKLOG.md`).

**Also at the exit.** Benchmark checksum 4419639474. `nm` on the normal binary: no `spl_probe`, and since BX2 no probe
category symbol or probe selector. Crash reports: 3 on the machine, all Album Art's at quit in the sandbox
(`AlbumArtController`, `AlbumArtFetcher`), none with a SimPlaylist frame; the third came at P5-4's gates.

**Cross-model review** (D165), e616d77..31f8ea5, 17 product files. GPT (3 passes): one medium, that a drag of a column right of
the shell's fill column leaves its divider in place. It is the designed behaviour (`SHELL_HOSTING.md`, "What a drag does in
the shell") and waits on the hands-on judgment. Claude (one reviewer, 59 moved functions and 9 call sites compared against
c1f7fc5, the destruction order checked with a scratch program): none.

**Not done, waiting on an install and a restart** (p5-design section 7): Stretch across a restart, the drags either side of the
fill column, the locked divider's cursor, live resize at 55 fps or more in the shell, legibility in light and dark, Reduce
Transparency, legacy scrollers, the glass toggle with a shell panel open, full `jl_shell` mode, and a shell page opened
mid-playback. Section 11's defaults stand until the user says otherwise.

## 2026-11-15: A styles trial; shots log classes, rebuilds and style (Y1)

From `code-reviews/2026-11-05-v2/p6-design.md` §3 (Y1), batch P6-A. Probe and tooling only: nothing in the normal build
changed. Untested in the host: nothing was launched; the orchestrator runs it at the batch tip.

- **`measure_open_path.sh --styles --label <name> [--first-visit]`.** A first visiting launch saves both fixtures' layout
  files, then one launch per fixture at its deep anchor: a quiet trial on the other fixture, then the probe's new `styles`
  trial, which switches to this one and runs each step of the driver's `STYLES_STEPS` through the config overlay (for now
  `header_display_style` 0, 2, 0). `--first-visit` takes the layout files out before each launch, as the miss matrix does, so
  the switch is a first visit. Each step's `# styles_step` has its classes, rebuilds, `query_called`, job, sync and `dur_walk`
  counts, the apply span's time, post to first draw and to art settled, where it left the view, `art_bucket` and the style;
  a 2x render of the panel follows it. `trial_end` has `round_trip_equal` (the first and last renders, byte for byte) and
  `anchor_back`. A step settles on `isStylesStepSettled` (table-tested): a step whose settings the panel already had draws
  nothing, so it waits for no draw.
- **"rebuilds"** is `rebuild_b` (`PlaylistViewportSession::open`) plus `job_compile_b` (`GroupDetectionService::detectAsync`):
  what rebuilds the raw model or starts detection, never a derive. The trial's counter is `StylesCounts::rebuilds`, the
  shots' `g_rebuildsBegun` plus the new `g_jobsBegun`.
- **The verdict**, `probe_report.py --styles-verdict` and the report's "Styles": the open settled; every step applied and
  settled; no step's classes outside kLayout, and every step after the first exactly kLayout (a step that changes nothing
  proves nothing about a switch); rebuilds, `query_called`, jobs, sync and `dur_walk` 0 in every step; `round_trip_equal`;
  `anchor_back`; and on a first visit exactly one detection job in the whole trial. Fixtures `stylesok`, `stylesbad`,
  `stylesfirst`, and a check case per rule.
- **Shots.** The `# shot` line ends with `classes=`, `rebuilds=` (both from the shot's settings step on, so a playlist switch
  before it isn't counted) and `style=`, the configStore key `display_style` as the probe reads it, absent 0, until Y3's
  settings field. The manifest appends the same three columns. `compare_shots.sh` reads columns by name: copies of `s18-tip`
  with and without the three compared 29 of 29 the same, either way round and masked, and the self-test now compares a set
  with its manifest cut back to the old columns. `capture_refshots.sh --identity` is `1fb6b587a552` before and after.

## 2026-11-15: List's view geometry and input pinned; the List-paths check (Y2)

From `code-reviews/2026-11-05-v2/p6-design.md` §3 (Y2) with correction C1, batch P6-A. Tests only: no product file changed.
Untested in the host: nothing was launched.

- **`Tests/SimPlaylistViewListGoldenTests.mm`**, a new view suite. Real `deriveDisplayLayout` output for the policy
  `displayPolicy()` makes: a flat list of 3,000, groups with subgroups (sizes 1 to 30, none, single, two, and two with no
  subgroup at the group's start) with hideSingle off and on, and a window over [1500, 2100) of 4,000 with estimated groups of
  8 around it; each at header styles 0-3, display sizes 0-2 and art 64 and 154, 96 cases, in the window-less host. Per case an
  FNV-1a 64 geometry checksum (the rows' rects and maps up to 2,000, then sampled; `rowAtPoint`; the index maps; the group
  header rows; the document size, `artPixels`, `configuredArtSize`; at nine scroll positions the anchor reads, the visible rect,
  `artColumnRectInView` and the drop row through the fake `NSDraggingInfo` every 7.5 points; the scrolls by index) and an input
  checksum (the delegate's log, with the selection, focus and scroll after each event, for 36 synthesized keys and two rounds
  of clicks on a header, the group column and track rows with Cmd, Shift, double-click and Ctrl). Recorded with
  `SPL_GOLDEN_RECORD=1` on this tree, whose product code is c624231's: `git diff --stat c624231 -- src/` names only
  `OpenPathProbeCore.h` and `OpenPathProbe.mm`, which the suite doesn't compile. Two recordings gave the same table. Styles
  0 and 1 share both checksums (same rows); a flat list's change with the header style only at style 2 (its cover size).
- **Mouse events reach the view with no window.** `+[NSEvent mouseEventWithType:...]` with window number 0, sent straight to
  `mouseDown:` and `mouseUp:`, keeps its location as the root view's (the scroll view's, unflipped), and the view's own
  `convertPoint:fromView:nil` takes it back to the point it came from (checked per case). A plain click selects its track
  (checked). So the design's hidden-window fallback wasn't needed (p6-design §8, "not verified").
- **It catches a change.** Scratch copies of `SimPlaylistView.mm`, compiled with the suite and never in the tree: a row rect
  one point narrower fails all 96 geometry checksums and no input one; a page one row longer fails all 96 input checksums and
  no geometry one; the anchor's scan limit at 3 rows instead of 50 fails 30 geometry checksums, the grouped and window cases
  with that many rows between the top and a track.
- **`Scripts/check_list_paths.sh`**, the suite `check_list_paths` (D182, C1). The blob id at c624231 of each guarded file:
  zero diff (`git hash-object`) for `PlaylistLayoutModel`, `PlaylistSelectionModel`, `GroupPadding.h`, `ArtColumnMarks.h`,
  `ArtSize.h`, `ArtBudget.h`, `PlaylistViewportSession`, `ScrollAnchorCodec`, `GroupCacheCodec`, `GroupCacheStore` and
  `DetectionCore`, all in `src/Core`; no removed or changed line in `diff -U0` against the blob's content for
  `SimPlaylistView.{h,mm}`, `GroupLayout.{h,mm}` and `SimPlaylistRowProvider.mm`. A recorded blob missing from the store fails,
  naming it; outside a git work tree it prints "skipped" and passes. Its negative control (canned diffs with and without
  removals, one removal a line starting "--", and a live `diff -U0` of two scratch files) runs every time. A self-test in a
  scratch repo holding the 23 blobs: appended and prepended lines pass; a changed line, a removed line, a zero-diff file with a
  line more, a file gone and a blob taken out of the store each fail, naming the file; outside a work tree, skipped; a parser
  that counts the headers fails the control. Y16 takes it out of `run_tests.sh`.
- `FakeDraggingInfo` moved from `SimPlaylistViewDrawTests.mm` to `Tests/ViewFixtures.h`, unchanged, for both suites.

| | Before | After |
|---|---|---|
| `build.sh` suites | 58 | 60 |

## 2026-11-15: A display style setting, List by default (Y3)

From `code-reviews/2026-11-05-v2/p6-design.md` §3 (Y3) with §2.1 and §2.6, batch P6-A. No visible change: the loader accepts
List only, so every path below is List's or unreachable until Y4 (Rows) and Y9 (Grid). Untested in the host: nothing was
launched.

- **`src/Core/DisplayStyle.h`**, header-only, no SDK and no Foundation: the enum (List 0, Rows 1, Grid 2);
  `acceptedDisplayStyle` (List only; anything else, a later build's style after a downgrade included, reads as List) and the
  option clamps (`rows_group_headers` 0..1, `grid_tile_size` 0..2); Rows' 40/48/56 pt rows, covers row − 8 and 25/28/32 pt
  headers; Grid's 120/160/200 pt covers, caption (two header lines and 4), gaps, margin and open-list sizes;
  `styleShowsColumnHeader`/`styleShowsGroupColumn` (List only); `styledViewSettings`, the view's fold, the identity for List;
  `anchorAcrossStyles` (D177). `Tests/DisplayStyleTests.cpp`: the fold field by field over display size × header style ×
  spacing × art with every other field off its default (a scratch copy whose List fold moved one field failed 72 checks), the
  accept and clamp table, the metrics, Rows' and Grid's folds, and Y4's anchor cases.
- **Settings.** `displayStyle`, `rowsGroupHeaders`, `gridTileSize` in the kLayout block: sizeof 136 → 160 (confirmed with a
  scratch build), both static_asserts moved. `diffSettings` has three kLayout rows, `SimPlaylistSettingsTests` three field rows;
  its projection check now lists the two options with `headerHeight` as view-only (they don't move `DisplayPolicy`). Keys
  `display_style`, `rows_group_headers`, `grid_tile_size`, defaults 0, 1, 1; the loader reads them through the accept and
  the clamps. An updated install has no keys, so it reads List.
- **The derive.** `DisplayPolicy` gained `displayStyle` (appended), which `displayPolicy()` copies. `deriveDisplayLayout`'s
  new first line returns into `deriveStyledDisplayLayout` for anything but List: the raw's own starts and headers, empty
  subgroup arrays, one array of zeros for padding and counts, estimated groups every K as List adds them with their padding
  zeroed, the detected range as List's. Timed as `apply_pad`, since there's no filter. Additions only in `GroupLayout.{h,mm}`.
  `GroupLayoutTests`: full layouts (both showFirst, every hideSingle and header style), 40 random lists, a mid-list window
  against List's starts and range (where List's estimated groups have padding), a top window, flat and empty, and List's
  output with the field set explicitly.
- **Controller and view.** Both handoffs, `-loadView` and `applySettings:classes:`, give the view
  `styledViewSettings(settingsForView(...))`; the push still derives with `displayPolicy(_settings)`.
  `src/UI/SimPlaylistView+Styles.h`, a class extension with `displayStyle` and `gridTileSize` only (Rows' text cache and
  Grid's state wait for the commits that use them, as `GridLayout` doesn't exist yet), imported by one added line in
  `SimPlaylistView.mm`; `takeSettings:` gained two lines that store them. check_sdk_free compiles both new headers through
  `SimPlaylistView.mm`, so its file list is as it was (18 compiles).
- **Session.** `PlaylistViewportSessionTests` "three style switches in a row": List → Rows → Grid → List, each a kLayout
  change with a given anchor (Grid's at another track), lands once on that anchor, with no open, no detection, nothing read,
  no list taken and no layout file written, Rows and Grid with no padding rows and List with its own back.
- **The probe's style pin (D183).** `ConfigOverlay::pinInt`: a pinned key answers whether the overlay is on or not, unless the
  overlay is on and holds the key. The plan's `pin_settings` sets it at the plan's start, before any panel reads its
  settings; List's 0, 1, 1 by default, so every armed launch is pinned. `# pin_settings` logs it, `# pin_error` what it
  refused. Table-tested. `capture_refshots.sh`'s `base_settings` gained `display_style: 0` (the self-test checks it);
  `--identity` is `1fb6b587a552` before and after, and `61390e5af0a8` with `--params jl_host=shell,jl_slot=main` before and
  after. The shots' and the styles trial's `style=` now read the style the panel's view took (`-probeDisplayStyle`, added to
  the view's probe category).
- Benchmark checksum 4419639474, unchanged. The Y2 golden suite and check_list_paths pass with no change to either.

| | Before | After |
|---|---|---|
| `build.sh` suites | 60 | 61 |
| `sizeof(SimPlaylistSettings)` | 136 | 160 |

## 2026-11-15: The styles verdict reads the open, the cache case and pin errors (Y1 fix)

From batch P6-A's review of Y1 and Y3's probe. Probe tooling only: nothing in the normal build changed. Untested in the
host: nothing was launched.

- **The switch that opens the list.** A styles trial skipped `analyse_trial`, so nothing read its `active_ok`, its open's
  place or its cache case. `styles_checks` now has three checks after the open's: `active_ok=1`; the open at the seeded
  anchor, `anchor_ok=1` and `# styles_open`'s top at `trial_end`'s anchor by `at_anchor`, the timing trials' rule (the same
  track, within `ANCHOR_TOLERANCE_PX`), now a named function `analyse_trial` uses too; and the cache case against the plan's
  `expect`, through `open_cache` (the first `cache_e` after the switch's `rebuild_b`), which the timing tables' cache column
  now goes by as well. Without that last one a first visit's "one detection job" could be a hit's and a step's.
- **Refreshes without an open.** `rebuild_b` marks `PlaylistViewportSession::open` only. Since S20 `applyEdits` moves a
  window, reads a span or puts up flat rows through `commitEditedLayout`/`applyRawLayout` with no open, and its span on
  main runs `detectSpanNow`, so no `job_compile_b` either. A new check fails on any `delta*` begin (`applyEdits`' spans,
  `delta_handles`), `span_sync_b` or `span_bg_b` from `switch_req` to `trial_end`. The rebuilds check is renamed "No step
  opened the list again or started a detection job", and the probe's comments, the report, the driver's help and
  OPEN_PATH_PROBE.md say what `rebuilds` counts and what it doesn't.
- **`# pin_error`** (Y3) is a launch error in the report, so Flags lists it in any launch, whatever its trials.
- `probe_report_check`: a case per new rule, and copies of 12 launches across the trial kinds with a pin error put in; the
  timed trials' tables unchanged. The self-test's fake styles trial writes its open's `cache_e`, and a mode with the other
  cache case fails the driver's verdict.

## 2026-11-15: List goldens at a 2x backing scale (Y2 fix)

From batch P6-A's review of Y2. Tests only: no product file changed. Untested in the host: nothing was launched.

- **Why.** With no window `-[SimPlaylistView artScale]` reads 1, so Y2's geometry checksum held `artPixels` and
  `artColumnRectInView` at a backing scale of 1 only, and the user's display runs at 2.
- **The 2x pass.** `Retina2xPlaylistView`, a test-only subclass of `CountingPlaylistView` whose `artScale` returns 2 (the
  selector declared in the suite's own category on the view), hosted through a new optional class argument of
  `hostedView`. A third checksum per case: `artPixels`, `configuredArtSize`, and `artColumnRectInView` at the geometry
  checksum's nine scroll positions (now one `scrollPositions` list both use). Each case also checks the subclass reads 2
  and asks for more pixels than the 1x view. Its own table, `kRecorded2x`, 96 rows; the 1x table is untouched.
- **Recorded on c624231.** The suite and its fixtures compiled with clang++ (`run_tests.sh`'s flags) against c624231's
  `src/` and `shared/` taken with `git archive` into a scratch folder: two recordings identical, and its 1x table the same
  as the file's. The current tree records the same three tables. Scratch mutations, never in the tree: the art column's
  top snapped at scale 1, and `artPixels` with its scale capped at 1.5, each fail all 96 2x rows and no 1x one.

## 2026-11-15: Rows at List's renderer: no column header, no group column, anchors kept across styles (Y4)

From `code-reviews/2026-11-05-v2/p6-design.md` §3 (Y4) with §2.1-2.4, D171, D173 and D177, batch P6-B. Rows is reachable
only through the `display_style` config key until the menu (Y13), so no changelog line here (D188). Until Y6 Rows draws
through List's renderer at Rows' metrics (`styledViewSettings`: 40/48/56 pt rows, 25/28/32 pt light headers, model header
style 0 with light headers and 3 with none, the user's columns): functional, not the look. Untested in the host: nothing was
launched.

- **The loader** accepts Rows (`acceptedDisplayStyle`); Grid still reads as List.
- **The group column (D173).** `-[SimPlaylistColumnsController setGroupColumnHidden:]`: the view and the header show 0,
  which is never stored; `applyStoredGroupColumnWidth` keeps 0 while hidden; a gesture's ticks (Ctrl+scroll, a header drag)
  are ignored and their ends store nothing; showing it again shows the stored width as it is then; a gesture under way when
  it hides ends first, stored and posted as its own end would. The rules are a new pure `src/Core/GroupColumnShown.h`, which
  the controller asks at each of those points in place of its gesture flag (List's paths give what they gave: the stored
  width, a gesture ahead of it, its end storing, on_quit's store). `Tests/GroupColumnShownTests.cpp`: List's gestures as
  before, hidden at 0 and never stored, ticks ignored, shown again at the stored width, hidden mid-gesture.
- **The column header.** `layoutHeaderAndScrollView` shows it iff `showsHeader(host) && styleShowsColumnHeader(style)`. When
  the style changes, `applySettings:classes:` hides or shows the group column and lays the header out while the view still
  has its old rows (so the width and clip-height callbacks on the way read one geometry), then the view takes the settings,
  and `endSettingsChange` gets `viewportResized` when the header's visibility changed. `-loadView` starts a panel that opens
  in Rows with neither. List-to-List changes run as before: the same order, the same anchor, the same `viewportResized`.
- **Anchors across styles (D177), and a deviation from the design.** The design re-bases the captured anchor with
  `anchorAcrossStyles` (`offset = min(offset − headerGrowth, 0)`, headerGrowth the header height that went, less the one
  that came) and keeps Rows' capture as List's. Worked through with the styles trial's steps, that doesn't come back: List
  at track N, offset 0, goes into Rows at N, −28 (the header went); the row at Rows' top is then N − 1 (always in Rows none,
  and in Rows light unless N starts a group), so the next capture names N − 1 at +20, and back in List the clamp puts N − 1 at
  0, so `anchor_back` would fail. So before the re-base a style switch takes the first track at or below the viewport's top:
  `anchorAtOrBelowTop`, a captured track partly above the top gives way to the next one, at the offset it reads as first in
  view (`offsetOfPlaylistIndex:`, below 0), as Grid's capture does by itself in the design. With it List → Rows light → Rows
  none → List with no scroll comes back to the same track and offset from offset 0, a track row's top at the viewport's
  top, and from a row partly above the top with the next track right below it in List (more than 2 pt of it hidden, at the
  default sizes). Not from everywhere: corrected in the Y4 fix below, where padding or header rows sit next to the
  anchor's track it can land off. In the controller only: the view's capture, List's and Rows', is unchanged, and within a
  style the anchor is applied as captured. `DisplayStyleTests`: the function's cases, that round trip step by step, the
  partly-above case, and the clamp alone failing it as a control.
- **Tests.** `DisplayStyleTests` accepts Rows. `SimPlaylistViewFrameTests` (TEST_DEPS gain `GroupLayout.mm` and
  `SimPlaylistSettings.mm`): a view given Rows' styled settings and the layout the push derives with `displayPolicy` of the
  same settings, from a raw layout with subgroups and groups List would pad, is tracks × 48 + groups × 28 tall with light
  headers and tracks × 48 with none (40/25 compact, 56/32 large; a window with estimated groups the same); the group column
  at 0, wide columns, a gutter and the clip's width change its width only and leave the clip's offset. A scratch copy with
  one group and one track fewer in the expectations failed both. Every existing case is unchanged.
- **The styles trial.** `STYLES_STEPS` now: `list` (header style 0, List, light), `header2`, `header0`, `rows-light`,
  `rows-none`, `list`, each a settings step through the overlay, all kLayout. The verdict is as it was: classes 2 after the
  first, 0 rebuilds, 0 reads, no job/sync/dur_walk/delta/span, `round_trip_equal` and `anchor_back` between the first and
  last steps, both List.
- **The round trip leaves the scrollers out (D187).** At the P6-A tip a first-visit 10k run failed `round_trip_equal` on 711
  px in a 16x48 px patch at the overlay scroller's knob, channels at most 2 apart, the list's pixels the same: AppKit's
  knob fade at render time. Of the two ways the brief allowed, the root render stays and the scrollers' rects are left out
  of the comparison: the PNG files keep showing the whole panel (header and all) and the classic shots' renders aren't
  touched, while rendering the clip view instead would have changed what a styles PNG shows and stopped comparing the
  header, which a style switch hides and shows. Each `# styles_step` records `scroller_v_px`/`scroller_h_px` (render pixels,
  `-` for a hidden scroller); `trial_end` compares outside both renders' rects (`diffRendersOutside` in
  `OpenPathProbeCore.h`) and appends `round_trip_diff_px` and `round_trip_scroller_diff_px`. `OpenPathProbeCoreTests`: a
  knob-only difference matches, one content pixel next to it doesn't, the horizontal scroller's row, bytes past the width,
  a missing render. `probe_report.py` holds `round_trip_equal=1` to `round_trip_diff_px` 0 where the line has it, and its
  evidence says both counts; a new fixture `stylesrows` (the six steps, a knob-only difference of 711 px) passes, and
  copies of it with a content pixel off, or a 1 against a count, fail.
- **The panels trial.** Each `# panel` line appends `style=` (the view's display style); `header_hidden=` was already there
  and now follows the style too. The report's table has a `style` column, `-` for an older probe's line. Under the pin
  (D183) every panel of a panels run is in List until a trial or Y7's `--style` sets the keys.
- **List proof.** `capture_refshots.sh --identity` 1fb6b587a552 (unchanged). The Y2 golden tables (1x and 2x) and
  `check_list_paths` pass unchanged, and no List-guarded file changed. Benchmark checksum 4419639474.

| | Before | After |
|---|---|---|
| `build.sh` suites | 61 | 62 |
| styles trial steps | 3 | 6 |
| controller lines | 708 | 743 |

## 2026-11-15: Rows text: title, artist, length (Y5)

From `code-reviews/2026-11-05-v2/p6-design.md` §3 (Y5) with §2.2 and §2.3's Text row, batch P6-B. Nothing draws the text
yet (Y6 does), so no behaviour changes and there is no changelog line. Untested in the host: nothing was launched.

- **Protocol.** `SimPlaylistViewDataSource` gains `@required -playlistView:rowsTextForIndex:`: title, artist and length,
  always three strings, artist and length possibly empty; nil draws no text and asks again at the next draw. An added
  declaration in `SimPlaylistView.h`. `docs/VIEW_BOUNDARY.md`'s table has the seventh method.
- **Formatting.** `-[SimPlaylistColumnsController rowsTextForIndex:inPlaylist:]`, beside the column values and in their
  shape: nil out of range, `%title%`, `[%artist%]` and `[%length%]` compiled on first use with `TitleFormatHelper::compile`,
  each formatted with playlist context, invalid UTF-8 read as an empty string. The scripts are dropped in
  `recompileColumnScripts`, the column scripts' one invalidation, and compile again when next asked for. The row provider
  forwards in the column values' try/catch shape (the active playlist, nil with none); on a throw it logs and answers three
  empty strings, which the view caches, so a throwing row isn't formatted again every frame.
- **View.** `rowsTextCache` (NSCache, count limit 1000) in `SimPlaylistView+Styles.h`, made in `commonInit` by two inserted
  lines; `clearFormattedValuesCache` gets one appended line that empties it. Every existing line of the guarded files is as
  it was.
- **Fixture.** `FakeViewDataSource` answers `T<i>`, `A<i>`, `D<i>`, logs `rowsAsked`, and returns its new `artImage` (nil
  unless a test sets it) for every cover, for Y6's tests. It and the row provider are the protocol's only implementers.
- **Tests.** `SimPlaylistViewDrawTests`: a List draw, header styles 0-3, grouped and flat, a 300 pt slice and the whole
  document, asks for every track's column values and for Rows text 0 times; a scratch copy whose view asks once per draw
  failed all 16 of those checks. The cache has its count limit and the clear empties it. The formatting has no unit test:
  the columns controller and the row provider reach `playlist_manager` and `titleformat_compiler` directly, and no suite
  links the SDK, so it waits for Y6's Rows draw in the host.
- **List proof.** `capture_refshots.sh --identity` 1fb6b587a552 (unchanged). The Y2 golden tables and `check_list_paths`
  pass unchanged. Benchmark checksum 4419639474.

## 2026-11-15: The Rows style (experimental) (Y6)

From `code-reviews/2026-11-05-v2/p6-design.md` §3 (Y6) with §2.2, §2.3, §2.5, D171-D174 and D178, batch P6-B. Rows is
reachable only through the `display_style` config key until the menu (Y13), so no changelog line here (D188). Untested in
the host: nothing was launched, and Rows' draw cost is unmeasured (Y7's probe and the batch's Rows flick measure it).

- **Files.** `src/UI/SimPlaylistView+Rows.mm`, a category with Rows' draw, art plan and cell column;
  `src/UI/SimPlaylistView+ListParts.h`, a named category with no `@implementation` that declares the List methods and
  accessors the style files reuse (§2.2's list, plus the `suppressFocusRing` getter, which the focus ring's condition
  reads); `src/UI/SimPlaylistViewDrawing.h`, a copy of `colorFromRGBA` (List keeps its own). The Rows entry points are a
  `SimPlaylistView (Rows)` category declared in `SimPlaylistView+Styles.h`, which `SimPlaylistView.mm` already imports, so
  the guards need no new import. Under `check_sdk_free`'s `-Wall` the redeclaring category compiles with no warning (§8's
  open point), plain and as the probe build.
- **Guards in `SimPlaylistView.mm`**, six added lines, each a first-line guard on `displayStyle == Rows`:
  `calculatedContentSize` (`{0, model height}`, so the document is the clip's width), `drawSparseModelInRect:`,
  `prepareArtForDraw`, `configuredArtSize` (`rowsArtSide`, 32/40/48), `artColumnRectInView` and
  `markArtColumnOutsideView`. `takeSettings:` already stored the style (Y3). No `windowPointsPerTrack`: in Rows the
  detection window's points per track is the view's `rowHeight`, already Rows' 48 through the styled settings, which
  `SimPlaylistPanelSide::rowHeight()` reads; Grid needs the new property (Y9). No Grid code.
- **The draw.** The row range and the decorations' preparation as List's. Each track row across the full width: the
  decoration's tint, then the selection or the playing fill (List's colours and compositing). Text from
  `rowsTextForIndex:` through `rowsTextCache`: the title (▶ when playing, dimmed parentheses, a decoration's
  strikethrough, which strikes all three lines as List strikes every cell) over the artist (secondary colour, 1 pt
  smaller), the length right-aligned in monospaced digits 8 pt in from the right, the title and artist cut 12 pt short of
  it; with no artist the title is centred. Text starts at the cell's right edge plus 4 (x 56 at display size 1), or at x 8
  for an ungrouped playlist. Then the covers, over the rows: each track row of a detected group shows its group's cover at
  `artRectAtX:` with x = `kArtColumnGap`, 4 pt down, looked up once per group a draw (`SPL_NOTE_ART` per lookup,
  `SPL_NOTE_ART_RECT` per cover drawn, inside a `draw_art` scope as List's art draw is); an estimated group's cell is blank
  and looks nothing up. Then List's focus ring and drop indicator, full width with the group column at 0.
- **The light header** (`rows_group_headers` 1, model header style 0): the header string from List's
  `headerAttributedStringForGroup:titleAttrs:` (text, duration when shown, badge) in semibold at the row font's size and
  the secondary colour, from the covers' left edge and cut at the right; a rule one device pixel high along the top of
  each header but one at the document's top. The badge keeps its decoration colour where it has one, as in List. An
  estimated group's header is a blank band. With none (model style 3) there are no header rows.
- **Art.** The plan is List's without the group-column gate: the detected groups in view, and in view plus a screen each
  way. `artColumnRectInView` and `markArtColumnOutsideView` run `ArtColumnMarks.h`'s functions over a column
  `rowsArtSide + 2 × kArtColumnGap` wide (52 at display size 1), empty for an ungrouped playlist. A draw that stays inside
  that column (a cover's arrival) paints the rows' backgrounds, the headers and the covers and lays out no track text.
  Covers decode at `rowsArtSide` (80 px at 2x at display size 1).
- **Width, and a test change.** With `calculatedContentSize`'s guard Rows' document is the clip's width: Rows draws none
  of the user's columns, so their widths and the gutter's no longer widen it (the header that shows them is hidden in
  Rows), and each row's length stays in view. Y4's FrameTests case "Rows: width changes" had asserted the columns' width
  (600, 616) for Rows on List's renderer; its three width expectations now read the clip's (400, 400, 250). Its heights
  and the clip's offset are as they were, and no List case changed.
- **Registration.** `check_sdk_free.sh` FILES gains `SimPlaylistView+Rows.mm` (20 compiles, from 18), and every suite that
  links `SimPlaylistView.mm` lists it in `TEST_DEPS` (Draw, Frame, Key, Link, ListGolden, HeaderBar; only the deps line
  of the golden suite changed, no table). `SimPlaylistViewLinkTests` asks the class for each Rows entry point and each
  method `+ListParts.h` declares (not `-layout`, which NSView answers anyway).
- **Tests.** New `Tests/SimPlaylistViewRowsTests.mm` (103 checks): a solid fake cover in every track row's cell for
  detected groups, light headers and none, and none in header rows or right of the cell; estimated groups' cells blank
  and only the detected starts asked; an ungrouped playlist with no cover, nothing left of x 8 and the title from x 8;
  covers asked once per group a draw (the whole document 0, 5, 12, 20; a 300 pt slice 0, 5); the title and artist bands
  inked from x 56, the length in the right 60 pt, nothing between cover and text or between text and length; no column
  values asked, Rows text only for the rows a 300 pt slice meets at three scroll positions, each once, and from the cache
  the second time; a light header 28 pt with its rule (none at the top), 25/40 and 32/56 at the other sizes, with none the
  first track at 0; the selection and the playing tint from x 0 in light and dark; the art plan with the group column at 0;
  the cell column in view and marked outside it, and a draw inside it asking no text; List → Rows → List giving List's
  bytes, at the top and scrolled, light and dark. Scratch mutations each failed it: no draw guard (28 failures), a per-row
  art lookup, text drawn in the cell-only draw, estimated groups looked up, no art-plan guard, no column guards; with no
  width guard the FrameTests case failed. `SimPlaylistViewKeyTests`: in Rows Down moves one track and PageDown 300 / 48 = 6,
  light headers and none, against List's 13 rows. `PlaylistLayoutModelTests`: headers shorter than rows (48/28, 40/25,
  56/32), light and none, by hand and 100 random layouts: each offset the sum of the rows above, each row's top, middle and
  last half point hit by `rowAtPoint`, each track's offset back to its row. The model has zero diff.
- **Probe.** No probe change here: Y7 adds `probeEachArtRectInView`'s Rows branch. Until it lands the probe sees no art
  rect in view in Rows (the List branch returns early with the group column at 0), so a Rows art-settled reading is
  vacuous; classic runs are pinned to List (D183).
- **List proof.** `capture_refshots.sh --identity` 1fb6b587a552 (unchanged). The Y2 golden tables (1x and 2x) and
  `check_list_paths` pass unchanged (`SimPlaylistView.mm` 16 lines added since c624231, none removed or changed). Benchmark
  checksum 4419639474.

| | Before | After |
|---|---|---|
| `build.sh` suites | 62 | 63 |
| `check_sdk_free` compiles | 18 | 20 |
| lines added to `SimPlaylistView.mm` since c624231 | 10 | 16 |

## 2026-11-15: Rows in the probe (Y7)

From `code-reviews/2026-11-05-v2/p6-design.md` §3 (Y7) with §2.2's probe row and §4's batch B gates. Probe build and
tooling only: the normal binary's code is as it was (below). Untested in the host: nothing was launched; the orchestrator
runs the batch B gates.

- **Art rects in Rows.** `-probeEachArtRectInView:` gets a first-line Rows guard in `SimPlaylistView.mm` that hands it to
  `-rows_probeEachArtRectInView:` (`SimPlaylistView+Rows.mm`, under `SIMPLAYLIST_PROBE`): for each detected group with rows
  in view, the cell of its first track row at or below the view's top, where the draw puts the cover; with only the light
  header in view the cell is the row below, out of view, and the callers drop it, as they drop List's rect beside a header
  at the bottom of the view. Before this, List's early return on a group column of 0 left the probe no art rect in Rows.
- **What's on screen, folded per group.** `foldDrawnArt` keeps one run of y per group (`ArtRectShown`), and a draw in Rows
  notes a cover per track row, in cells 8 pt apart at 48 pt rows, so the runs never joined: only the last row drawn would
  have counted, and the first row's cell would never read as shown. The design's "cell of each group's first row" alone
  didn't work with the fold. So the fold now takes each drawn cover as the view says it stands for
  (`-probeShownRectOfDrawnArt:`, a new probe method with a first-line Rows guard): the rect itself in List, as before; in
  Rows the cell's x across its row's full height (`-rows_probeShownRectOfDrawnArt:`), so a group's rows join into one run.
  The shots' art rects (`.art.tsv`) and counts still take the exact cover rect each draw notes, and `+Rows.mm`'s draw is
  unchanged.
- **`-probeRowsInRect:` has no Rows branch**, against §2.2's table: Rows takes its rows exactly as List does
  (`-rowAtPoint:` at the rect's top and bottom, `rows_drawModelInRect:`'s first lines), which is what the method computes, so
  a branch would repeat its three lines. Grid's (Y10) will differ.
- **`capture_refshots.sh --set styles`.** Its own 9 shots on the classic `base_settings`, each with `display_style` 1,
  `rows_group_headers` 1 or 0 and `header_display_style` 0 in its own settings, as the overlay holds a shot's keys over the
  run-wide pin (D183): `cached-saved`, `cached-top` and `p4-saved` light, `cached-saved` none, and on `cached-saved` light
  the ungrouped preset, the selection, the playing row, aqua and glass. Identity: the hash of `{"set": "styles",
  "shots": ...}` (with `panel_params` under `--params`), `7f8d6640f2b6` on this machine's `local.conf`; `--identity` with
  no `--set`, or `--set classic`, still prints `1fb6b587a552`. `--list --set styles`, `provenance.txt` gains `set styles`,
  and bisect takes the set from the ref's provenance as it takes the params. `compare_shots.sh` is unchanged: it goes by
  name and reads manifest fields by the header's names, so a styles set compares with another styles set.
- **`measure_open_path.sh --style list|rows|grid`.** Every mode but `--fixtures` and `--styles` takes it, and every plan of
  the run, the first visiting launch's too, gets `pin_settings` `{"display_style": 0|1|2, "rows_group_headers": 1}`. Without
  it a plan has no `pin_settings`, so every existing invocation writes the plans it wrote. `grid` draws List until Y9.
  `probe_report.py` names a pinned style under the Matrix line (`Display style, pinned by the plans (--style): rows, light
  group headers in 6 launches.`), nothing where no plan pinned one, and flags a label that mixes styles and a launch whose
  probe noted no `# pin_settings`, or another value, than its plan pinned.
- **Tests.** `probe_report_check.py` (1,070 checks, from 1,058): the style line for rows light and none, grid and an explicit
  list, the same timing tables as unpinned, no line for unpinned labels (`expected-report.md` unchanged), and the three flags.
  `probe_sandbox_selftest.sh` (2,025 passed, 0 failed): the fake app notes `# pin_settings` and gives each shot the style its
  settings set; `--style` refusals, a dry run, a Rows flick whose four plans all carry the pin and whose trials equal the
  unpinned label's, grid, list, the panels; `--set styles` list, refusals, dry run, identity (against the plan's shots by
  hand), a capture (base settings, each shot's keys, the style column 1, provenance), the gate with the primed pass, a
  styles set against a styles set (same 9) and against a classic one (exit 2), and bisect of a styles reference.
- **Docs.** `OPEN_PATH_PROBE.md`: "Styles sets" under Reference shots, "Display style" under Timing (with Rows' art rects
  and the fold), the style pin and the plan file's `pin_settings`.
- **A check outside the suites.** No suite builds the view as the probe does, so a scratch program (not committed)
  compiled `SimPlaylistView.mm` and `+Rows.mm` with `SIMPLAYLIST_PROBE=1` and the probe's entry points stubbed, so a real
  Rows draw's `SPL_NOTE_ART_RECT` calls were recorded: at eight scroll positions, light and none, each group's probe rect
  was the first cover the draw put down for it, a group visited with nothing drawn was out of view, and folding a whole
  draw, or two half-view strips, through the new rect showed every rect in view, where folding the bare cover rects showed
  0 or 1 of 2 (the control); estimated groups were never visited; a header alone at the bottom gave an out-of-view rect;
  List's rects passed through. 150 checks, 0 failed.
- **Normal binary.** Byte-identical to Y6's build (`cmp`), so `nm` shows no `spl_probe` and `otool -ov` no `probe[A-Z]`
  selector; `capture_refshots.sh --identity` 1fb6b587a552. `check_list_paths`: `SimPlaylistView.h` 14 lines added since
  c624231 and `SimPlaylistView.mm` 22, none removed or changed. The Y2 golden tables and every view suite pass unchanged.

## 2026-11-15: Rows' probe cell under the view's top (Y7 fix)

From batch P6-B's review of Y7. Probe build only: the normal binary is byte-identical to Y7's. Untested in the host: nothing
was launched.

- **The defect.** `-rows_probeEachArtRectInView:` gave a group whose rows start above the view the cell of the row that holds
  the view's top. A cell is 4 pt in from its row's top and bottom (`rowsArtSide` is the row less 8), so with the top in that
  row's bottom 4 pt the cell was wholly above the view, and every caller (`noteArtShown`, `tallyReturnRects`,
  `returnLeaveR`, `panelArtOf`) dropped the group while its next rows showed its cover or placeholder in view. `draw_r4`'s
  `art_rects` and `art_shown` were both one short, so `shows_all_art` could pass with that group's placeholders on screen,
  and the return trial's and the panels' art counts were one low: at 4 of every 40, 48 or 56 pt of scroll.
- **The fix.** The row comes from `rowsFirstCellRowInView` (`DisplayStyle.h`, pure): the group's first track row when it is
  below the row that holds the top; else that row, or the row after it when the view's top is at or under that row's cell
  and the row after is still one of the group's track rows. A group whose last track row holds the top under its cell keeps
  that row's cell, out of view, as none of its covers is on screen; a group with only its light header in view is as
  before.
- **Tests.** `DisplayStyleTests`, "Rows' first cell in view": at each size, the top at every half point of a row: the
  chosen cell reaches below the top, the next row for exactly the bottom 4 pt, the group's first or last row holding the
  top, a group below the top row, and three exact points at the normal size. 53 of its checks fail with Y7's
  `MAX(startRow, topRow)`. Outside the suites, Y7's scratch program (the view and `+Rows.mm` built as the probe with its
  entry points stubbed, not committed) swept every half point of scroll at the three sizes, light headers and none, and at
  2x through `probeArtScale`: each group's probe rect is the first cell the draw put down in view, and a group visited with
  none drawn in view is out of view. 52,892 checks, 0 failed; against Y7's `+Rows.mm`, 992 failed, every one with the top
  in a row's bottom 4 pt.
- **Docs.** `OPEN_PATH_PROBE.md`'s "Display style", and the probe comments in `SimPlaylistView.h` and `+Styles.h`, say
  which cell the probe takes. The `SimPlaylistView.h` line is one Y7 added, so `check_list_paths` still reads additions
  only: 14 lines added since c624231, none removed or changed.
- **Normal binary.** `cmp` equal to Y7's build, so `nm` shows no `spl_probe`; `capture_refshots.sh --identity`
  1fb6b587a552, `--set styles` 7f8d6640f2b6. All 63 suites pass, the Y2 golden tables and every view suite unchanged.

## 2026-11-15: What the round trip through Rows holds; the document's height in the styles trial (Y4 fix)

From batch P6-B's review of Y4. Probe tooling, tests and comments only: the normal binary is byte-identical to the Y7
fix's (`cmp`). Untested in the host: nothing was launched.

- **The round trip's claim.** `anchorAtOrBelowTop`'s comment and Y4's entry said List → Rows light → Rows none → List with
  no scroll comes back to the same track and offset, a row partly above the top included. Worked through against the
  view's capture (`anchorIndex:offset:`: the track whose row holds the top, or the first one below header and padding
  rows) with a scratch model (not committed) of List's rows (a header row per group, padding for 64 pt art), Rows light
  and Rows none at the default sizes, run through the controller's steps at every half point of 3,000 pt of scroll: exact
  from offset 0, a track row's top at the viewport's top (104 of 104 tops); from a row partly above the top with the next
  track right below it in List, exact unless 2 pt or less of it is hidden (List's 22 pt row and 28 pt column header less
  Rows' 48), and then that little off (368 of 3,948 tops); never with padding or a header row after it (516 of 516, up to
  28 pt off), nor with header or padding rows in view above the first track (1,432 of 1,432, up to 68 pt off). Rows has no
  padding and Rows none no header rows, and the step from Rows light to none keeps the track above the anchor's where it
  was while the header between them goes. Off by no more than the header and padding rows next to the anchor's track, or
  those 2 pt. p6-design §2.4 accepts a partly scrolled-off first row landing off. The comment and Y4's entry now say what
  holds; the code is unchanged.
- **`DisplayStyleTests`** (8,404 checks, from 8,397), each step's capture worked out from that geometry as the existing
  round trips are: a row 2 pt above the top (back at 0, 2 pt off), a padded group's last row 10 pt above the top (back 8 pt
  below it, 18 pt off), and a group header wholly in view at the top (back with the header above the top through Rows
  none; straight back from Rows light it comes back, the control). The model gave the same.
- **The document's height.** D187's fix left both scroller rects out of `round_trip_equal`, and with them the knob, the
  styles trial's only sign of the List document's height and scroll extent. Each `# styles_step` now appends `doc_h` (the
  view's frame height) and `clip_h` (`viewportHeight`), in points, `-` with no view. A new check after the renders', "The
  first and last steps' documents are the same height": every planned step ran and the two `doc_h` are within 0.5 pt
  (`STYLES_HEIGHT_TOLERANCE_PT`). A probe from before Y4 has no `doc_h` and passes it, as its round trip compared every
  byte; one from Y4 until this fix (`round_trip_diff_px` on its end, no `doc_h`) fails it, as nothing held the height. The
  report's section, OPEN_PATH_PROBE.md, the trial's comment in `OpenPathProbe.mm` and `diffRendersOutside`'s in
  `OpenPathProbeCore.h` say the scrollers' pixels are left out and what holds the height in their place.
- **`probe_report_check.py`** (1,087 checks, from 1,070): `stylesrows` gains the heights, List's equal at both ends, and
  passes with only the scroller's pixels differing; copies with the last height a row taller, 0.51 pt off, `-`, or the
  field gone from the last line or from every line fail the new check alone, and it says why, as it does for a copy with
  the last step missing; 0.5 pt passes; a copy's `--styles-verdict` names it. The pre-Y4 fixtures pass it, and `expected-report.md` is unchanged. The
  self-test's fake styles trial writes the heights, and `styles_bad`'s last step, a row taller, fails the check.

## 2026-11-15: A plan with no style pin counts as List in the style mix (Y7 fix)

From batch P6-B's review of Y7. Probe tooling only: no source file changed. Untested in the host: nothing was launched.

- **The defect.** `style_flags` compared `pinned_style(l) or "list (no pin_settings)"`, so a label with a `--style list`
  plan (`pin_settings` `display_style` 0) and a plan with no pin, which the probe pins to List with the same values (0, 1,
  1, `pinStyleSettings`' defaults), read as two styles and was flagged as mixing them in its medians.
- **The fix.** `drawn_style`: a plan's pin in words, or with none what the probe pins (`UNPINNED_PIN`, named by the same
  `style_name`), and `style_flags` compares that. `style_lines` is unchanged, so the header still says which launches had
  no pin: `list in 1 launch; list (no pin_settings) in 1 launch.` OPEN_PATH_PROBE.md's "Display style" says so.
- **`probe_report_check.py`** (1,091 checks, from 1,087): a `--style list` and no-pin label names both and isn't flagged
  (it is with Y7's `style_flags`), a `--style list` and `--style rows` label is, as the existing rows and no-pin label still
  is. `expected-report.md` is unchanged.

## 2026-11-15: GridLayout (Y8)

From `code-reviews/2026-11-05-v2/p6-design.md` §3 (Y8) with §2.2's Grid bullet, §2.3's Grid column, §2.4, §2.5's Grid
row and D172, D175, D176, D178, D181, batch P6-C. Nothing uses it yet: no product file includes it, so nothing changes
and there is no changelog line. Untested in the host: nothing was launched.

- **The header.** `src/Core/GridLayout.h`, header-only, standard library only (N4). Inputs: the item count, the group
  starts as a shared `std::vector<long>` (the view copies them once per layout generation; a rebuild for a width or the
  open group copies nothing), the detected group range, the content width, `GridMetrics` (DisplayStyle.h's Grid
  constants, filled in by the caller, so no dependency on the settings) and the open group (only a detected one opens).
  The queries of §2.2, plus `tileRowAt`, `rowTop`, `groupOf` and the open block's extents. Everything is O(1) but
  `groupOf`, a binary search.
- **Choices the design left open**, each said in the header for Y9-Y12 and the hands-on look:
  - a tile row's `minGap` is above its cover, so the first row has a top gap, and `minGap` more follows the last row;
  - one column starts at the margin with the spare width on its right, so tile 0 is at the margin at every width;
  - a closed group's track's item rect is its tile's column of the tile row, the gap above included; the view outsets it
    for the selection ring;
  - a hit is the cover or the caption, not the 6 pt between them (§2.2's table) or the gap above;
  - a drop in a tile row goes by the tile centres (left of a centre: before that group; past the row's last: after it),
    its caret a line at the middle of the gap or margin; a boundary over an estimated tile goes to the nearest real one;
  - Page moves by the page height in the focus's column, so through a long open list by the screenful, and at least a
    step; End is the last group's tile, or its last track when it is open; with no focus a move starts from tile 0, as
    List's from row 0; keys can focus an estimated tile, Open refuses one;
  - the art window always wants the whole view: when the view alone is over 48 MiB (L at 2x on a 3,008 pt wide panel,
    104 tiles, 66.6 MB) it wants just the view; when the cap splits the overscan, below gets the odd one;
  - `pointsPerTrack` is tile row height / (columns x tracks per group), raised just enough that ceil(reach / it) is at
    most the cap. Constants: `kGridWindowTracksPerGroup` 8, `kGridWindowMaxTracks` 1,024, `kGridArtOverscanScreens` 0.5,
    `kGridArtMaxBytes` 48 MiB.
- **Tests.** `Tests/GridLayoutTests.cpp`, 509 checks, auto-discovered by `run_tests.sh` (64 suites): every item of the
  design's Y8 list. The anchor is checked at every top against a brute-force definition from `yOfIndex` (least item top
  at or below the top, first track there), in 24 layouts. At 7,189 groups the most group starts a query read: `hitTest`
  and `dropTarget` 1; `groupsBetween`, `artGroupWindow`, `tileRowAt`, `pointsPerTrack` and the rects 0; `anchorAt` 12 (a
  search only past the last row); `yOfIndex`, `itemRectOfIndex` and `groupOf` 13 (ceil(log2 7,190)); `moveFocus` 15. The
  suite's bounds are 2 and 17. Full-screen art windows at 2x (1440 x 900 to 2560 x 1440, S, M and L, half a screen each
  way): at most 50,227,200 bytes of 50,331,648.
- **`check_sdk_free`** is unchanged: it compiles the view's files and two Core .mm files, not Core headers. The suite
  compiling `GridLayout.h` as plain C++ with no include path is that proof.
- **List proof.** The normal binary is byte-identical (`cmp`) to 020022f's build. `capture_refshots.sh --identity`
  1fb6b587a552. Benchmark checksum 4419639474. The Y2 golden tables, `check_list_paths` and the Rows suites pass
  unchanged.

## 2026-11-15: the Grid style (prototype): tiles (Y9)

From `code-reviews/2026-11-05-v2/p6-design.md` §3 (Y9) with §2.2-2.5 and D172-D178, batch P6-C. Grid is reachable only
through the `display_style` config key until the menu (Y13), so no changelog line (D188's rule for Rows). Untested in
the host: nothing was launched. Grid's draw cost and art time are unmeasured here (Y10 and the sandbox).

- **The category.** `src/UI/SimPlaylistView+Grid.mm`, Y6's pattern: a `SimPlaylistView (Grid)` category declared in
  `SimPlaylistView+Styles.h`, List's parts through `+ListParts.h`. Grid's state is one C++ struct ivar,
  `GridViewState _grid`, in a class extension in `+Styles.h`, so the main `@implementation` constructs and destroys it.
  The `GridLayout` is built lazily for the layout generation, the clip's width, the tile size, the display size, the row
  height and the open group (always closed here); the group starts are copied once per layout generation.
- **Drawing.** Tiles with the group's cover or the placeholder, looked up only for a detected tile whose cover the rect
  meets; the caption from `headerAttributedStringForGroup:titleAttrs:` (badge included), two lines, the last cut short;
  an estimated tile as a 1 pt outline with no lookup and no caption; a 3 pt accent ring 2 pt out from the cover when all
  of its group is selected, 1 pt when part is; a play badge on the playing group's cover; a focus ring inside the edge of
  the focused track's tile's cover; `SPL_NOTE_ART`/`SPL_NOTE_ART_RECT` per cover inside `draw_art`, `art_mark` around the
  marks. No groups: every track as a List row through `drawSparseRow:inRect:`, with List's focus ring and drop bar (the
  rows' y is the model's there).
- **Guards in `SimPlaylistView.mm`**, one added line each: `calculatedContentSize` ({0, GridLayout height}),
  `yOffsetForRow:`, `rectForRow:`, `rowAtPoint:` (tile -> its group's first track; gaps, margins, caption gap, estimated
  tile -> -1), `anchorIndex:offset:` (the hint, else `anchorAt`), the end of `scrollToPlaylistIndex:pixelOffset:` (the
  hint), `clipFrameDidChange:` (after `SPL_SCOPE`: capture, outermost call only; after `updateDocumentSize`: scroll the
  anchor's item back when the column count changed), `drawSparseModelInRect:`, `prepareArtForDraw`
  (`artGroupWindow`), `configuredArtSize` (`gridCoverSide`), `artColumnRectInView` and `markArtColumnOutsideView`
  (visible rect; full width outside, on whole device pixels), `setPlaylistToken:` (closes the open group in any style).
  `takeSettings:` already stored the tile size (Y3). A new method, `windowPointsPerTrack`, and
  `SimPlaylistPanelSide::rowHeight()` returns it. `check_list_paths`: no removed line.
- **Choices the design left open**, each provisional until the hands-on look:
  - the caption is the row font's size, semibold, left-aligned, wrapped at words; its line height is the text system's
    for that font, on whole points (16 at normal size, so a 36 pt caption);
  - the selection ring goes round the cover, not the caption, and estimated tiles get it too (their tracks are real);
  - the hint holds while the top, the width, the open group and the layout generation are as it left them: a scroll
    away and back to the same top revives it, as it then names the same place; a width within a threshold keeps it;
  - `windowPointsPerTrack` in Grid is a one-group `GridLayout` at the clip's width, whatever is on screen, since a
    window opens the next playlist; an ungrouped playlist in Grid therefore reads up to the cap after its target rather
    than a screen of rows (the window's 64 before the target and its whole groups at both ends are not capped). The reach is the session's (`kWindowFloorPoints`, from `PlaylistViewportSession.h`).
- **Gaps until Y10-Y12**, all on the List code Grid runs for now: a drop with groups goes where List's model puts the
  pointer's y and draws no indicator (Y12); a click on a tile selects its group's first track (Y11); the probe's
  row and art readouts are List's (Y10); a decoration tooltip over a tile names its group's first track. A caption's
  badge shows only once cached: Grid has no header rows, so nothing prepares group decorations, as with List's style 3.
- **Loader.** `acceptedDisplayStyle` accepts Grid. `DisplayStyleTests`' accept row for 2 changes from "Grid can't draw
  yet" to Grid, as its comment ("Grid from Y9") anticipated; nothing else in the Rows suites changed.
- **Tests.** New `Tests/SimPlaylistViewGridTests.mm` (246 checks): the design's Y9 list (cover ink in detected tiles'
  cover rects and none, only an outline, for estimated ones; art asked only for detected tiles a slice meets; caption
  ink; the ring, 3 and 1 pt; the document height at 400, 800 and 1,600 against `GridLayout`; a width across a threshold
  keeps the anchor's item at its screen y, within one keeps the height and the clip; document width = clip width; the
  Grid anchor round trip and the hint; a List anchor lands on its track's tile row; List bytes -> Grid -> List bytes),
  plus the metrics, the play badge, the hit test, the no-groups rows, the art plan and marks, and
  `windowPointsPerTrack` (uncapped and capped). `SimPlaylistViewFrameTests`: `windowPointsPerTrack == rowHeight` in List
  and Rows. `SimPlaylistViewLinkTests`: every Grid entry point. The Grid file joins `check_sdk_free.sh` and every view
  suite's `TEST_DEPS`. `build.sh` runs 65 suites.
- **List proof.** The Y2 golden tables (1x and 2x), `check_list_paths` and every view suite pass unchanged.
  `capture_refshots.sh --identity` 1fb6b587a552; `--identity --set styles` 7f8d6640f2b6 (no probe change). Benchmark
  checksum 4419639474. `nm` on the normal binary: no `spl_probe`.

## 2026-11-15: Grid in the probe (Y10)

From `code-reviews/2026-11-05-v2/p6-design.md` §3 (Y10) with §4's batch C row and §5's Grid rows, batch P6-C. Probe build
and tooling only: the normal binary is byte-identical to Y9's (`cmp`). Untested in the host: nothing was launched.

- **The view's readouts in Grid** (`SimPlaylistView+Grid.mm` under `SIMPLAYLIST_PROBE`, one first line each in
  `SimPlaylistView.mm`'s probe category, Y7's pattern). `-probeRowsInRect:` (`draw_r1`): the playlist indices of the tiles
  of the tile rows the rect crosses (`groupsBetween`), with the open group's tracks it meets, first to last; with no groups
  the rows exactly as `-grid_drawRowsInRect:` takes them. List's lines gave 0 to the last track in Grid, as `-rowAtPoint:`
  at x 0 is in the left margin. `-probeEachArtRectInView:`: each detected tile of the tile rows in view with its cover rect
  as the draw puts it down. `-probeShownRectOfDrawnArt:` needs no Grid branch: a tile draws its group's cover once, so the
  fold takes the bare rect, as in List.
- **Beyond the design's list:** `-probeEstimatedGroupInView` gets a Grid branch too (`draw_r3`'s estimated flag), as List's
  lines also went by `-rowAtPoint:` at x 0. The timing tables' grouped paint goes by that flag, so without it a Grid hit's
  first paint and a miss's estimated tiles in the first screen (§5) couldn't be read.
- **New readouts:** `-probeGridColumns` (0 outside Grid or with no groups), `-probeGridTileRect:` (by group: cover and
  caption) and `-probeGridArtWanted:visible:bytes:`, the art window Grid's draw gives the plan (`artGroupWindow` from the
  same inputs as `-grid_prepareArtForDraw`, which is left alone so the normal binary doesn't move).
- **The styles trial.** `STYLES_STEPS` keeps Y4's six and continues List -> Grid M -> 200 pt narrower -> 200 pt wider ->
  Grid L -> Rows -> Grid S -> List: thirteen steps; `grid_tile_size` 1 joins the first and last steps so the round trip's
  two ends hold every style key. A width step (`name width=<points>`) changes the panel's scroll view's width in its own
  superview: the clip's width changes by exactly the step and reaches the view through `-clipFrameDidChange:`, as a live
  resize's does. Not the window (the host splits a window's change among the layout's panels) and not the panel's root (the
  host's to lay out). Narrower first, so the panel never reaches past the window. It posts nothing, so it waits for no
  `settings_applied` (`StylesStepProgress::widthStep`, table-tested) and for a draw only if the width changed. Its line has
  the clip's width, Grid's columns, the anchor's track and its item's top from the viewport's top before, and that top
  after. Every step's line gains `kind`, `applies` (apply spans), `asked_style`, `clip_w`, `columns` and in Grid the art
  window's tiles and bytes. The driver refuses a width step that's first or last, beside settings, 0, past 4,000 points or
  with a leading zero; the wait grows with the count (780 s on top for 13).
- **The verdict** adds "Every step drew in the style its settings asked for" (a Grid step a pre-Y9 build draws in List
  would pass every other check; a probe from before Y10 passes it), and for width steps "Each width step changed Grid's
  column count", "Each width step kept its anchor's tile row where it was" (within 1 pt) and "No width step applied
  settings, derived the rows or opened the list". "Every step applied its settings and settled" takes a width step as
  settled with no `settings_applied`; "Every step after the first changed the layout" leaves width steps to their own check.
- **Report lines (no verdict):** each Grid step's columns, tiles in view and wanted, art px, wanted MiB (tiles x px^2 x 4)
  and post to art settled; the most wanted against D175's 48 MiB; the covers in view after each switch to or within Grid;
  a table of the width steps.
- **The styles set.** Grid's 9 after Rows' 9 (Rows' run as before): `cached-saved-grid-m`, `cached-top-grid-m`,
  `cached-saved-grid-s`, `cached-saved-grid-l`, `p4-saved-grid-m`, `cached-saved-grid-ungrouped`,
  `cached-saved-grid-selection`, `cached-saved-grid-playing`, `cached-saved-grid-aqua`, each with every style key and
  its tile size. Identity on this machine `7f8d6640f2b6` -> `62c82b4ecdf9`; `--identity --set styles --only <Rows' 9>`
  still prints `7f8d6640f2b6`; classic `1fb6b587a552`.
- **`compare_shots.sh --only <shot,shot>`** compares those shots alone and no other either set has; each is held to both
  sets as before, one in neither is missing. `--subset` is the other way round (the new set holds only some), so a Y10
  styles set against P6-B's goes `<p6-b> <new> <diff> --only <P6-B's manifest names>`.
- **`--style grid`** pins `grid_tile_size` 1 too, and the report names `grid, medium tiles` (small, large from the pin).
- **Tests.** `OpenPathProbeCoreTests`: the width step's settle rows. `probe_report_check.py` 1,151 checks (from 1,091): a
  new `stylesgrid` fixture with the thirteen steps, every check passing, and a failing case for each new check, the
  report's Grid and width lines, wanted bytes over the cap, and the driver's verdict on a copy whose width left the
  columns; the grid style line at each tile size. `compare_shots.sh --self-test` 94 passed (from 72). The sandbox
  self-test (2,055 passed, 0 failed): the fake app's width steps and Y10 fields, the dry run's thirteen steps and 1,500 s wait, the plan's width
  steps, the new checks passing and a width step that left the columns failing, a Grid flick and a Grid return per style,
  the 18 shots (Grid's settings and states, the manifest's style column, Rows' 9 hashing to Rows' identity), and a
  Rows-only styles set against the 18: exit 2 without `--only`, same 9 with it.
- **A check outside the suites** (scratch, not committed), as Y7's: the view, Rows and Grid built as the probe with its
  entry points stubbed. Every 7 pt of scroll at three tile sizes and two widths, and every 3.5 pt at 2x: each cover a draw
  put down in view is the probe's rect for its tile, no tile visited in view went undrawn, no estimated tile was visited,
  and the bare fold, one draw or two strips, showed every rect in view; `-probeEstimatedGroupInView` against `GridLayout`
  on 371 screens of a detection window; `-probeRowsInRect:` against `groupsBetween` and the covers a draw of the rect puts
  down, and List's lines with no groups; columns, tile rects and the art window against `GridLayout` and the plan the view
  sends, within 48 MiB; and the width step done as the probe does it, from an applied anchor and a scroll: 5 to 4 to 5
  columns at 1,013 pt, the anchor's item at the same y. 267,844 checks, 0 failed; with the three Grid guard lines removed,
  41,463 failed (the control).
- **Normal binary.** Byte-identical to Y9's build (`cmp`), so `nm` shows no `spl_probe` and `otool -ov` no `probe[A-Z]`
  selector; `capture_refshots.sh --identity` 1fb6b587a552. `check_list_paths`: `SimPlaylistView.mm` 16 more lines and
  `SimPlaylistView.h` 10, none removed or changed.

## 2026-11-15: Grid: a click opens an album's tracks under its tiles (Y11)

From `code-reviews/2026-11-05-v2/p6-design.md` §3 (Y11) with §2.2's Grid input rows, §2.3's Grid column, §2.4 "Open and
close" and D167, batch P6-C. Grid is still reachable only through the `display_style` key (the menu comes at Y13), so no
changelog line. Untested in the host: nothing was launched.

- **The open group** (`SimPlaylistView+Grid.mm`; `GridViewState::openStart`, by the group's first track). A plain click on a
  detected tile, within List's 5 pt drag threshold, opens its group under its row of tiles as the mouse comes up; a second
  click closes it; one group open at a time. The clicked tile row keeps its screen y (`-grid_openGroup:keepingRowOfGroup:`:
  a block above it that closes scrolls the view up by its height). An open whose block would end below the view scrolls down
  as far as the block's end needs, never past that tile row's top. The block: a band in UIStyles' `alternateRowColor()`,
  none under glass (`glassBackground`, as List decides its background); a header row drawn as List's style-0 header row (bold
  12, the header text with its duration and badge, a separator line after it); the group's tracks through List's own
  `-drawSparseRow:inRect:` across the width (group column 0, so selection and text from x 0), with decorations prepared for
  the open rows the rect meets and 32 each way, within the group; the 12 pt pad. The focus ring is List's on the open row
  when the focus is a track of the open group, else on the tile's cover as at Y9.
- **Kept and closed** (§2.4). A push keeps the open group while a detected group still starts at its first track and
  closes it otherwise (`-grid_keepOpenGroupAcrossPush`, an inserted line in `-applyDisplayLayout:` right after it takes the
  groups; it does anything only with a group open, which List never has unless Grid opened one). A playlist token change
  closes it (Y9's line). A switch to List or Rows and back keeps it: the state is the view's in any style, and List draws
  nothing of it (a test draws List's bytes after a round trip with a group open).
- **Input**, one added first line each in `SimPlaylistView.mm`:
  - `-mouseDown:` → `-grid_mouseDown:`. A detected tile: List's press bookkeeping (drag start, no drag, no held press), the
    group's first track pressed so a double-click plays it (D167), then List's group click, `clickGroupRange:` (Cmd toggles,
    Shift extends; neither opens or closes). The open group's header: selects the group, leaves it open. An estimated tile:
    takes the press and selects nothing, as List's estimated header row. Open rows, gaps, Ctrl+click and a list with no
    groups return NO, for List's body (rows are playlist indices with no header rows and no group column, so List's track
    and empty-space rules apply as they are).
  - `-mouseUp:` → `-grid_mouseUp:` (returns nothing): the plain single click's toggle. List's body then commits a held click
    and sends a double-click's `activateIndex`.
  - `-rightMouseDown:` → `-grid_rightMouseDown:`: a detected tile selects its group unless all of it is selected, then asks
    for the menu. Anywhere else List's.
  - `-keyDown:` → `-grid_keyDown:`: arrows, Page Up and Down, Home and End through `GridLayout::moveFocus`; Cmd+Down opens
    the focused group and focuses its first track; Cmd+Up and Escape close it and focus its tile. A tile target selects its
    group (Shift: whole groups from the anchor's to it, the anchor kept); a track target is selected as List's arrows select
    one (`selectPlaylistIndex:extendFromAnchor:`); then it's scrolled into view and the selection sent. These keys return YES.
    Return, Space, Delete, Q and Cmd+A go to List's switch (Return on a tile plays its group's first track, as the focus is
    that track). With no groups every key is List's.
- **Decisions taken here, for review:**
  1. The right-click menu is for the selection, as List's right-click on a row already selected: the group's tracks, unless
     the whole group was already selected among other tracks, when it's that whole selection (the brief says "the group's
     indices"; the menu acting on fewer tracks than are highlighted seemed the worse surprise).
  2. Escape and Cmd+Up with nothing open do nothing and are taken (YES, as the brief lists them), so Escape isn't passed up
     in Grid with groups as it is in List.
  3. Cmd+Down, Cmd+Up and Escape move the focus alone and leave the selection as it is.
  4. Keys extend by whole groups (§2.3 "Shift extends by groups"); a Shift-click on a tile stays List's `clickGroupRange:`
     (D167), which to the left of the anchor takes the anchor's own group only up to the anchor's track.
  5. A double-click's second press goes to the tile the first click opened or closed, wherever the open moved it: a block
     that ends below the view scrolls the tile from under the mouse, and the second press would otherwise land on the open
     block and play a track, or nothing.
  6. The anchor hint (§2.4) stays across an open or close that moves neither the viewport's top nor the hint's item: a group
     opened beside the anchor's leaves the next capture where it was. The styles trial's open step relies on it (below).
- **Tests** (`SimPlaylistViewGridTests`, window-less; mouse events sent straight to the handlers in root coordinates, as Y2's
  goldens do; keys synthesized as `SimPlaylistViewKeyTests` does): a click opens (the document grows by the block, the tile
  row's y holds), a second closes, another tile with one open above it keeps its row; the open scrolls only as far as the
  block's end or the tile row; a double-click asks `activateIndex` with the group's first track and leaves it open, also
  when the open scrolled the tile from under the mouse; a click in the open list is List's (that track, Cmd, Shift), a gap
  deselects; Cmd and Shift tile clicks; a right-click and a Ctrl+click on a tile ask the menu, in the open list List's; a drag
  from a tile asks `dragSourceForIndices` with the group and the mouse-up after it opens nothing; an estimated tile takes no
  click; the open header selects the group; arrows across tiles and through the open list, Cmd+Down, Escape, Cmd+Up, Home,
  End, Page, Shift by groups, Return on a tile; the open group kept across pushes by its start, closed when no group or only
  an estimated one starts there, closed on a token change, kept across List and back; the block's band, none under glass,
  header ink, column values for the open tracks alone, decorations prepared within the group, a selected open track filled
  from x 0; the hint kept by an open beside the anchor and not by an open of its own group; List's bytes after a round trip
  with a group open. `SimPlaylistViewLinkTests`: the five new entry points. Control: with the four input guard lines removed
  (a scratch copy, the file put back byte for byte), the suite fails 99 of its checks.
- **The probe** (under `SIMPLAYLIST_PROBE`; the normal binary has none of it): `-probeGridToggleGroupAt:` (a tile's click on
  that track's group), `-probeGridOpenStart`, `-probeGridGroupStartBeside:`. `OpenPathProbeCoreTests`: the open step's
  settle rows.
  - **Shots:** state `grid_open={"offset":0}` opens the first track in view's group after the position, and the shot's end
    closes it; `bad_grid_open` outside Grid, for an estimated group or with one already open. The `# shot` line and the
    manifest (last column) gain `grid_open`. The styles set gains `cached-saved-grid-open` last (19 shots).
  - **The styles trial:** after `grid-s`, `grid-s-open` (an open step, `grid_open=1`: a click on the detected tile beside the
    anchor's in its tile row), `list-open` (`display_style` 0) and `grid-s-back` (`display_style` 2), then the last List step:
    sixteen steps. Not the anchor's own group: opening it moves the anchor's item into the block, the List step after it would
    land on another track, and so would the round trip's last render. Beside it, with the block below the anchor's row and no
    scroll, the view keeps its hint, so `list-open` is the List the last step had before Y11, and `grid-s-back` to the last
    step is List to Grid to List, which §2.4 holds exact. Every step's line has `grid_open`; an open step's has its target,
    whether the view took it, the open group and document height before, and the anchor's item before and after.
  - **The verdict** adds four checks for open steps (none on a launch without one): each opened a group in Grid (taken, none
    open before, that group open after, the document taller); each kept its anchor (the same top track, its item within
    1 pt); none applied settings, derived or opened the list (classes, settings_applied, apply spans and rebuilds 0: no push);
    and the first later step back in Grid from another style has the same open group and top track. "Every step applied its
    settings and settled" and "Every step after the first changed the layout" treat an open step as a width step. A table of
    open steps; an open step is left out of the covers after a switch. `probe_report_check.py` 1,204 checks (from 1,151): a
    new `stylesopen` fixture (`stylesgrid`'s with the three steps and `grid_open` on every line), every check passing, and a
    failing case for each part of each new check.
  - **Self-tests:** `probe_sandbox.sh --self-test` 2,069 passed, 0 failed (the fake app's open steps and `grid_open`, the
    dry run's sixteen steps and 1,680 s wait, the plan's open step, the four new checks passing and a group closed back in
    Grid failing, the 19 shots, the manifest's `grid_open` column, the first 18 hashing to Y10's identity).
- **Identities.** `capture_refshots.sh --identity` 1fb6b587a552 (classic, unchanged); `--identity --set styles`
  `62c82b4ecdf9` -> `47bf50e3c049` on this machine; `--only` the 18 before `grid-open` still `62c82b4ecdf9`, Rows' 9 still
  `7f8d6640f2b6`.
- **Not verified in the host:** the open block's look against the tiles, the band's contrast in dark and light, the scroll on
  a long album, and whether the sandbox panel's group beside the anchor opens with no scroll (the trial's anchor check).

## 2026-11-15: Grid drops between tiles and into the open album (Y12)

From `code-reviews/2026-11-05-v2/p6-design.md` §3 (Y12) with §2.3's Drop row and D181, batch P6-C. Grid is still reachable
only through the `display_style` key (the menu comes at Y13), so no changelog line. Untested in the host: nothing was
launched.

- **Where a drop goes** (`-grid_dropRowForInfo:`, `SimPlaylistView+Grid.mm`): `GridLayout::dropTarget` (Y8) at the pointer,
  whose row is a playlist index, as a model row is in Grid (D172). In a gap between tiles, or over a tile on the side nearer
  its centre: before the next group, its start. Past a row's last tile: before the next row's first group. In the open
  group's block: the boundary between its tracks nearest the pointer (the header before its first track, the pad after its
  last). Past the last tile, or under the last tile row: the row count, which `-insertionPlaylistIndexForDropRow:` gives as
  -1, List's "append". Over an estimated tile, the nearest real boundary: the first detected group's start before the
  detected ones, the first estimated group's start after them, the end past the last tile. With no groups, the rows' nearest
  boundary. `-performDragOperation:` is List's, unchanged: it asks `-dropRowForInfo:` again and gives the delegate that row's
  insertion index.
- **The caret.** Between tiles a line 3 pt wide down the tile row's covers and captions, centred on the gap's middle (or the
  margin's, before a row's first tile and after a full row's last) and put on whole device pixels; in the open group's block
  and with no groups a bar 3 pt high across the width at the boundary, as List's indicator. In List's drop indicator colour,
  drawn last over the tiles, the open block and the focus ring (which isn't drawn during a drop, as in List).
- **Why the caret's rect is kept** (`GridViewState::dropCaret`): one insertion row can have two places, before a row's first
  tile and after the row above's last tile, and List's `-updateDropTargetRow:` asks redraws only when the row changes, and
  only by row. So `-grid_dropRowForInfo:` keeps the rect it placed, and while a caret shows asks a redraw where it was and
  where it goes when the rect moves, row changed or not; `-grid_invalidateDropIndicatorAtRow:` asks one around the kept rect
  for any row of 0 or more; the draw fills the kept rect while `dropTargetRow` is 0 or more. A push still clears
  `dropTargetRow` (List's line), so nothing is drawn from a stale rect after the rows change until the next drag update.
- **Guards**, one added first line each in `SimPlaylistView.mm`: `-dropRowForInfo:` and `-invalidateDropIndicatorAtRow:`.
  `check_list_paths`: `SimPlaylistView.mm` two more lines, none removed or changed.
- **Tests** (`SimPlaylistViewGridTests`, window-less, through `FakeDraggingInfo` with a file URL, the view a subclass that
  records every redraw rect): a gap gives the next group's start and the delegate receives it; another point of the same gap
  asks no redraw; the caret is drawn down the gap's middle and nowhere else; after the drop the drop row is cleared and no
  caret is drawn; over a tile, its left half before it and its right half after; past a row's last tile the next row's first
  group, and the next row's left margin the same row with the caret moved (a redraw where it was and where it goes, the row
  unchanged); another row's gap redraws both places; the drag leaving clears it. In the open group: near a track's row top
  that track's index, a bar across the width, the header before its first track, the pad after its last, its tile row's gap
  as any row's. Past the last tile and under the last row: row count, -1 to the delegate, the caret after the last tile; with
  the last group open, a bar under its last track. Estimated tiles: the first detected start, the detected boundary, the first
  estimated start after them, -1 past the last, and the caret at the real boundary, not under the pointer. No groups: the
  nearest boundary, List's bar, -1 under the last row's middle. `SimPlaylistViewLinkTests`: the two new entry points.
  Control: with the two guard lines removed (a scratch copy of `SimPlaylistView.mm`), the suite fails 37 of its 456 checks.
- **The probe:** nothing new. The list-operations trial drives List's drops only, and a Grid drop step isn't in this commit
  (see the commit's report): the host parts a drop goes through after the row is chosen are List's code.
- **Not verified in the host:** the caret's look and contrast over covers and the open block's band, and a real drag's
  updates over the tiles.

## 2026-11-15: fixes from P6-C's review (Y8-Y12)

Findings from the batch's review, each checked against the code before it was fixed. Grid is still reachable only through
the `display_style` key, so no changelog line. Untested in the host: nothing was launched.

- **A drop over the estimated tiles after the detected ones** (`GridLayout::dropTarget`, Y8, live since Y12) always went to
  the first estimated group's start, never to the end, though the header said "the nearest real boundary". It now takes
  whichever of the two is fewer tiles away, the first on a tie; before the detected tiles it is still the first detected
  start. `GridLayoutTests` and `SimPlaylistViewGridTests` have both directions, the caret at the end included.
- **Keys on an estimated tile** (`-grid_keyDown:`, Y11) selected its placeholder range as if it were a group, plainly or with
  Shift, while the mouse refuses an estimated tile (§2.3). Now a key may still move the focus onto one (Y8's choice, as
  List's keys go through estimated groups), and the selection stays as it was there, Shift or not. Shift onto a detected
  tile extends by whole detected groups only: an anchor left in an estimated group (from List) extends from the nearest
  detected group. `GridLayout` gains `detectedBegin()` and `detectedEnd()` for it.
- **The tile press across a playlist switch** (Y11): `pressedTileStart` and `toggledTileStart` are playlist indices, and
  survived `-setPlaylistToken:` and `-tracksMayHaveChanged`, so a mouse-up after a switch could open the new playlist's
  group starting at the same index, and a double-click's second press could play it. Both now go on a token change (next
  to the open group's line), at `-dropPress`, and at `-tracksMayHaveChanged`: the press when List's press went (it holds
  the same index, with the track to know it by), the double-click's tile always (an index with no track). Three added
  lines in `SimPlaylistView.mm`.
- **A double-click on the open group's tile** closed it at the first click's mouse-up and left it closed, though Y11's
  comment and design say a double-click leaves its group open. The second press of a plain double-click now opens the
  group again if it isn't open, its tile row kept, and still asks `activateIndex` with the group's start. A Cmd or Shift
  double-click opens nothing, as those clicks open nothing.
- **Tests** for these (`SimPlaylistViewGridTests`, 528 checks): every move onto and off estimated tiles with and without
  Shift, and from an anchor in one; a mouse-up after a switch, after a change that keeps or drops List's press, after
  `-dropPress`; a second press after a switch and after a change; a double-click on an open tile (closed by the first
  click, open again at the second press, the row kept), on one whose block ends below the view, and a Cmd double-click.
  Control: against the view files as they were (a scratch copy), 17 of them fail.
- **Group badges in Grid** (Y9's captions, Y11's open header) read the decoration cache through
  `headerAttributedStringForGroup:titleAttrs:`, and only header rows ever filled it: the row provider prepares a group's
  decoration for a row where `isRowGroupHeader:` is true, and Grid's model (header style 3) has none, so the badge almost
  never showed, though Y9's and Y11's messages and comments said the caption carries it (Y9's entry above did say so). The
  protocol gains one method, `-playlistView:prepareDecorationsForGroupRange:` (group indices, detected only, while
  decorations are on; never called by List or Rows), added to `SimPlaylistView.h` and implemented in
  `SimPlaylistRowProvider.mm`, both additions only: each detected group in the range goes to the coordinator's
  `prepareGroup:`, as a header row's does, with no prepared range kept (the coordinator passes over a group it has
  resolved or has in flight). Grid's draw calls it first with the detected groups of the tile rows the rect meets and one
  tile row each way, and the open group when the rect meets its header. `FakeViewDataSource` implements it as a no-op.
  List's draw path is untouched; List with header style 3 still prepares no group decorations, as before.
- **Tests** for it (`SimPlaylistViewGridTests`, 548 checks): a fake that holds a badge only for a group a draw asked to
  prepare; nothing asked and no badge with decorations off; the detected tiles in view asked for and their captions showing
  the badge, estimated ones neither; a strip at a tile row's bottom asks for the next row too; a draw of the open header
  alone prepares its group and shows its badge; List at header styles 0, 1 and 3 asks for no group range. Control: with
  Grid's draw as it was, 7 of them fail.
- **The 1,024-track cap** (D178): `kGridWindowMaxTracks` caps only what the window reads after its target
  (`windowTracksAfter`); `openWindow` also reads `kWindowTracksBefore` (64) before it, and `detectWindow` goes out to whole
  groups at both ends, so a window can read more than 1,024 tracks in all. The comments in `SimPlaylistView.h`,
  `+Styles.h`, `+Grid.mm` and `GridLayout.h` said the window reads no more than 1,024; they now say what's capped, and so
  does Y9's entry above. No code changed.
- **Bisect against an older styles reference** (`capture_refshots.sh bisect`, Y10's tooling): Y10 and Y11 added Grid's
  shots to every styles capture, and `judge_commit` compares with `--subset`, so a bisect against a styles set from before
  them (P6-B's, Rows' 9) captured all 19 and counted the 10 the reference lacks as extra: exit 2 at the first capture.
  Bisect now reads the reference's `manifest.tsv` before anything starts (`reference_shots`): without `--only` it takes
  the set's shots the manifest names, as `--only` would, when that leaves any out, and says which it left out; `--only`
  naming a shot the reference hasn't is refused. The shots chosen are the same as `--only` with those names, so the
  identity, the bisect sets' names and their reuse are too; against a reference with every shot nothing changes. The
  help and `OPEN_PATH_PROBE.md` say so. Self-test: a one-shot classic reference and a one-shot styles reference bisected
  with no `--only` (the reference's shot alone, the sets made with `--only` reused, the commit found), and `--only` with a
  shot the reference hasn't, refused before any capture: 14 checks, 2,083 in all. Two runs, 4 and then 2 failures, every
  one in `measure_open_path.sh`'s or the primed pass's sections beside the known fake-host race ("more than one new
  foobar2000 process" in that launch's log); the bisect section passed in both.

## 2026-11-16: whole step lines, and Grid's anchor in the timing trials (Y10 fix)

Two readout faults from P6-C's sandbox run on 9453030, both in the probe build and its report; the normal binary is
byte-identical. Untested in the host: nothing was launched.

- **Step lines cut at 63 characters.** The probe's `formatted()` wrote into a 64-byte buffer, and Y10 and Y11 build a
  styles step's Grid art window (`grid_tiles_wanted= grid_tiles_visible= grid_wanted_bytes=`) and a width or open step's
  own fields (`width_pt= ... anchor_index= anchor_y_before= anchor_y_after=`) with it. Every one of those is longer than 63
  characters, so every width and open step lost its anchor's fields, the anchor checks failed on "track -'s item - pt",
  and `grid_wanted_bytes` read as its first two digits (11 for 11,059,200). `formatted()` moves to `OpenPathProbeCore.h`
  and measures with `vsnprintf` before it writes into a string of that length. The other fixed buffers that held a line's
  fields (the first draw's screen, a screen's numbers, a split view's frames, the drag sample's stats, a cold trial's end
  fields, a list-operations step's list fields) were within their sizes, and use it now too; what's left is file names
  and a runloop mode's name, bounded by what goes in them. Guards: `OpenPathProbeCoreTests` builds both fields and the art
  window at the sandbox's sizes and a 5,000-character one (7 checks fail against the 64-byte version); the styles verdict
  gains "Every step's line has the fields its kind needs", which reads each Y10-on line for its kind's fields and a Grid
  step's wanted bytes for at least its tiles in view x `art_bucket`^2 x 4, and the self-test's fake writes cut lines in
  a `styles_cut` mode that the verdict must fail. The fake writes its lines in Python, not through `formatted()`, which is
  why it never saw the cut. On copies of P6-C's styles launches the new check fails, naming each cut line; the old lines
  can't be mended.
- **Grid's anchor in the timing trials.** "First paint at the anchor", Positioned paint, "Anchor shift" and "Moved after
  the first draw" go by the top track a draw names (`draw_r2`, `-anchorIndex:offset:`). In Grid that's the hint while it
  holds and then the first track of the top tile row's leftmost open tile (§2.4), so a Grid hit read "0 of 3" where its
  top track was its tile row's first (7978 for the anchor 8000, offset 0.00), and a miss read "Anchor shift, rows 22" and
  flagged "moved 22 rows" where real groups took the window's place (8000 to 7978, offset 0.00 both times). In the miss
  launches every such trial's `anchor_drift` at its correction is 0.00: the session's own measure, on screen, of the track
  the view's capture named just before it (8000 on the 10k first visit, whose first draw named 8000), and the top's offset
  is 0.00 before and after. So the evidence is that nothing moved, but the old events can't say where the anchor track's
  item was: that is not measured. Now, in Grid, while a cold or switch trial has an anchor track (a switch's saved anchor; a cold trial's
  plan's `anchor_seed`), each draw also marks `draw_r5`: that track's item top from the viewport's top (`stylesItemY`) and
  its height, in 1/100 pt, and the track. The report holds a Grid draw with it to "that item's top at minus the anchor's
  offset, within 1 pt", and its shift and move to how far the item went, in pt, with the whole tile rows of its height in
  that as rows; a note under a table with such samples says so. List and Rows draws have no `draw_r5`, so their rows,
  and the timing fixtures' expected report, are as before. "Moved after the first draw" is changed with the other two, as
  the miss's 22-row flags were the same readout; its flag in Grid reads "the anchor's item moved after the first draw, in
  Grid". `probe_report_check.py` has synthetic Grid draws: a new layout that renames the top track, a first paint whose top
  tile row starts at another track, a real two-row move, a move under a row, a nudge under 1 pt, an anchor offset, a
  `draw_r5` of another track and one with no item.
- **Gates**: all 65 suites (`OpenPathProbeCoreTests` 590 checks, `probe_report_check` 1,233, from 1,204); the self-test
  2,087 passed, 0 failed, in one run; the normal binary byte-identical to 9453030's, with no `spl_probe` symbol;
  `--identity` 1fb6b587a552, `--identity --set styles` 47bf50e3c049.

## 2026-11-16: Grid keeps its anchor track across a correction that re-flows the tiles (Y9 fix)

P6-C's rerun on 027dfd8 read Grid's anchor by its own item (`draw_r5`): on a first visit to the 50k fixture in Grid, the
first draws had the anchor track's item at the top, and after the whole-list correction it was one tile row (218 pt)
lower, 6 of 6 samples (the 50k launches' and the 10k launches' switch to it), `anchor_drift` 0. Untested in the host:
nothing was launched.

- **Cause.** The hint held while the layout generation was the one it was taken at, and every `-reloadData` moves it on.
  A miss's open goes: the window's push (`sync_apply`), the saved anchor applied (`sync_restore`, which takes the hint),
  the durations (`sync_dur`, which sets `groupDurations` and reloads nothing), then `PlaylistViewportSession::open`'s own
  `m_sink.reload()` after `landed()` (`reload_b`/`reload_e`), a reload with no layout change. So at the correction
  (`cont_merge`) the hint had lapsed and the capture was `anchorAt(top)`, the first track of the top tile row's leftmost
  tile; the session held that track exactly (drift 0), and the real groups re-flowed the tile rows, which put the anchor's
  track in the next row.
- **Rule.** The hint no longer keys on the generation. It holds while the viewport's top, the width, the open group and
  its item's top (`yOfIndex(index)`, kept when it's taken) are as they were: a reload, or a push that leaves its item where
  it was, keeps it; a push that moves its item with no apply after it (a refresh the session leaves where it is) drops it.
  The session captures before every push that moves rows and applies after it, which takes the hint again. The item's top
  says directly whether the hint still describes the viewport, whatever moved the generation, so List's reload path needs
  no Grid code.
- **The index still names its track.** By geometry alone, an edit applied with nothing held (`commitEditedLayout` before
  the restore) could leave the index on another track: one track in above, the anchor's group beside the one it went into,
  and index 15 is the track before it, at the same item top. So the hint also keeps the delegate's track at its index
  (`-trackAtPlaylistIndex:`, the press's `-playlistView:pressedTrackAtIndex:`), and `-tracksMayHaveChanged` (an open's
  start, an edit's end) drops it unless its index still gives that track, as List's press does. An edit with the anchor
  held through it (`holdPositionThrough`) applies the moved anchor before `editFinished`, so the hint is at the track's new
  index and stays. At a switch the delegate gives no track (the playlist on screen isn't the active one), so a switch's
  outgoing capture, and the anchor it saves, is still the tile row's first track (D177). One added line in
  `SimPlaylistView.mm`; `PlaylistViewportSession` untouched.
- **What else reads it.** The hint now outlives an open's and a correction's reloads, so until the user scrolls, a capture
  for the position saved at quit or at a correction's or validation's store, a width change and a style switch out of Grid
  get the anchored track rather than its tile row's first track. Both put the same tile row at the top in Grid.
- **Tests** (`SimPlaylistViewGridTests`, 583 checks, from 548): the open and the correction by the session's calls at 400
  and 800 points (the window's rows, the anchor applied, the durations, the open's reload; the capture, the whole list's
  rows, the capture applied, the durations, the reload): the capture is the anchor and its item stays at the top, with the
  preconditions checked (the reload moved the generation on, the anchor isn't its tile row's first track, the real groups
  put that track in another row). A reload keeps the hint; a scroll, and a push that moves its item with nothing applied,
  don't; a change of the tracks with no track at its index (a switch) gives the tile row's first track. An edit above the
  anchor with nothing applied gives GridLayout's own anchor; held through it, the anchor at its new index. Controls:
  against the view files as they were, 8 fail ("after it: the anchor's item still at the top: got 218, expected 0" at both
  widths); without the `-tracksMayHaveChanged` line, 3 fail (the edit's capture got 15). The existing Grid tests pass
  unchanged. "The hint, a new layout" re-pushes the same groups, so its capture is now the hint, which its check (an
  offset of 0 or less) passes as GridLayout's own anchor did: at that top the two are the same anchor.
- **Gates**: all 65 suites, the List goldens at 1x and 2x, `check_sdk_free`, `check_list_paths` (18 unchanged, 5
  additions only); the normal binary with no `spl_probe` symbol; `--identity` 1fb6b587a552, `--identity --set styles`
  47bf50e3c049; benchmark checksum 4419639474.

## 2026-11-16: a Display Style menu (Y13)

From `code-reviews/2026-11-05-v2/p6-design.md` §3 (Y13) with §2.7 and D180, batch P6-D. Rows and Grid are now reachable
from a menu, so the three changelog lines land here. The menu was not opened in the host: nothing was launched.

- **The options** (`Core/DisplayStyleOptions.h`, header-only, no SDK): one table of nine choices in menu order, each
  `{style, headerStyle, rowsGroupHeaders, gridTileSize, title}` with only its own style's option set. List's four are
  Preferences' Header Display titles at the same values (`header_display_style` 0-3); Rows has With / Without Group Headers
  (`rows_group_headers` 1 / 0); Grid Small / Medium / Large Tiles (`grid_tile_size` 0-2). `applyChoice` sets the style and
  its option, and for a List choice recomputes `headerHeight` with `groupHeaderHeight()` from the settings' row height and
  spacing, as the loader does; the other styles' options are kept. `choiceMatches` is the check mark: the style and its own
  option, so a stored header style outside List's four checks nothing in List. `choiceKeyWrites` is the style, then its
  option, as keys the controller maps to `ConfigHelper.h`'s names (that header needs the SDK).
- **The menu** (`UI/SimPlaylistStyleMenu.{h,mm}`, SDK-free, in `check_sdk_free`): a "Display Style" item with the submenu,
  a new one each call, and a standalone menu with the same items. Three sections, a separator between two, each a disabled
  title item (macOS 12 target: no `sectionHeaderWithTitle:`) with its options at indentation level 1;
  `autoenablesItems` off. An option targets the menu object, its `representedObject` the choice's index; choosing it calls
  the host's `-styleMenuCommitChoice:` once. The host protocol has `-styleMenuCurrentSettings` and
  `-styleMenuCommitChoice:` only: the preview's `beginPreview`, `previewChoice:` and `revertPreview` come with Y14, which
  calls them.
- **Where it shows** (D180): the track menu, right after the Sort submenu in the v2 and v1 builders (Sort, Display Style,
  then the section's separator; with Sort hidden, Display Style alone in that section); the column header menu, last,
  after a separator (the header shows only in List); and in Rows and Grid, a right-click on empty space with nothing
  selected (`-playlistView:contextMenuForIndices:atPoint:` with no handles) pops the standalone menu. List keeps nothing
  there, as before.
- **The commit** (`SimPlaylistController+Styles.mm`): the two keys written with `setConfigInt`, the path Preferences
  writes with, then `SimPlaylistSettingsChangedNotification`, as Preferences' Header Display does; every panel, this one
  included, loads the settings and applies the kLayout difference, and no panel detects. The check mark goes by
  `loadSettings()`, the stored settings, as Preferences' controls read them, which is also what Y14's preview takes as its
  base. Synchronous from the item's action: after a menu returns, neither the view's right-click nor the header bar's reads
  any state the switch changes.
- **Where the glue is.** The design put the two host items (`-contextMenuDisplayStyleItem`,
  `-columnsControllerDisplayStyleItem:`) in the new category. Clang's `-Wprotocol`, an error in the controller, wants a
  protocol's methods in the class that adopts it, and the main class extension adopts both hosts (a category's
  declaration doesn't count, checked with a scratch file), so they are two one-line methods in `SimPlaylistController.mm`,
  as is the empty-space pop, which needs the controller's `_styleMenu`. The category (`SimPlaylistController+Styles.h`,
  checked SDK-free as the controller's third header) is the style menu's host: the key writes and the post. The main file is
  764 lines.
- **Tests:** `DisplayStyleOptionsTests` (77,046 checks): the table; over 810 stored states (display size, spacing, header
  style 0-4, style, both options) and every choice, the diff is within kLayout | kAppearance, never kGrouping, and is exactly
  kLayout, or 0 for the checked option; the loader's reading of the store after the key writes (its row heights from
  `shared/UIStyles.h`) equals `applyChoice`, `headerHeight` included; one check mark after any choice, on that choice; the
  other styles' options kept; the key writes. `SimPlaylistStyleMenuTests` (137 checks, window-less, a fake host): the item
  order with the separators, disabled title items with no action, options enabled, indented, targeting the menu with their
  index; one check mark per choice, none for a header style of 4 and none with the host gone; a new "Display Style" item and
  submenu each call; each option through `-[NSMenu performActionForItemAtIndex:]` tells the host once with its index, and a
  represented object out of range or not a number tells it nothing.
- **Not verified in the host:** the menus' look, the check mark and indentation in the track and column menus, the
  standalone menu's position on empty space, and a switch chosen from a menu (the commit path is the one the styles trial
  drives through the config overlay).
- **Gates**: all 67 suites, the List goldens at 1x and 2x unchanged, `check_sdk_free` (26 compiles), `check_list_paths`
  (18 unchanged, 5 additions only; no guarded file touched); the normal binary with no `spl_probe` symbol; the probe build;
  `--identity` 1fb6b587a552, `--identity --set styles` 47bf50e3c049; benchmark checksum 4419639474.

## 2026-11-16: live style preview while the menu is open (Y14)

From `code-reviews/2026-11-05-v2/p6-design.md` §3 (Y14) with §2.7, D179 and correction C2, and D190's switch pin. Batch
P6-D. Nothing was launched: the repaint while a menu tracks is the sandbox's `menu_preview` to show.

- **The session** (`Core/StylePreview.h`, header-only, no SDK): a pin `{anchor, across, style, headerTop}`, read from the
  right-clicked track with `offsetOfPlaylistIndex:` (`pinOfItem`: it keeps its screen y) or from the viewport's capture
  (`pinOfCapture`: into another style from the first track at or below the top, `anchorAtOrBelowTop`). `pinnedAnchor`: into
  the pin's own display style the anchor as read, into another `anchorAcrossStyles(across, false, headerTop − target's)`.
  `StylePreview` holds the pin and the choice shown: `preview(stored, choice)` is the stored settings with the choice taken
  (`applyChoice`), -1 or out of range the stored settings, at the pin; `overlay(stored)` keeps the choice over a load;
  `revert` is the stored settings at the pin, then the session ends; `commit` shows the choice at the pin and marks the
  session committed, so the load its own SettingsChanged sets off keeps it (it's what's stored by then) and a revert does
  nothing. A second `begin` while one is under way resumes it.
- **D190's switch pin** (`StyleSwitchPin`, `isStyleSwitch`, `ViewportMark`): `-applySettings:classes:` takes a fresh pin
  from the capture at a switch from or to Rows or Grid, or between their options, and keeps it while the viewport is where
  that switch left it (top, clip size, document height within 0.01 pt, and the view's `reloadGeneration`, an added accessor
  of `_layoutGeneration`): no scroll, resize or push between. The next switch then re-bases from the first pin, so List ->
  Rows light -> Rows none -> List comes back to the same track and offset. A fresh pin gives exactly the anchor the
  controller gave before (a table of 45 cases checks it), and a change within List never takes the pin: List's path is the
  capture applied as captured, as before. A change that detects again (kGrouping) takes a fresh pin and drops it after. A
  committed preview's pin is held where its commit left the viewport; a revert that puts the viewport back keeps a pin held
  before the preview.
- **The controller**: `applySettings:classes:` is now the capture and the pin, then `applySettings:classes:anchor:`, the
  rest as it was (group column, header layout, the view's settings, appearance, `endSettingsChange`). Pure refactor
  otherwise: the re-base's header heights come from the same settings as before. `handleSettingsChanged:` applies
  `_stylePreview.overlay(loadSettings())`, which is `loadSettings()` with no session. The preview's state is a class
  extension in `SimPlaylistController+Styles.h`, so both .mm files reach it; the host methods and the pin are in
  `SimPlaylistController+Styles.mm`. A step goes through `applySettings:classes:anchor:` with the pin's anchor (none if the
  view's `playlistToken` changed since the pin was read) and no config write or notification, marks
  `SPL_MARK(style_preview, classes, choice, kind)` instead of `settings_applied`, and ends with `[window displayIfNeeded]`
  and `[CATransaction flush]` (the design's fallback for the repaint under menu tracking, in from the start since it can't
  be measured here without a launch).
- **The pin's source** (`_stylePinFrom`): the track menu pins the track under the right-click (a header or padding row:
  its group's first track; in Grid the tile's group start, which is the row there); Rows' and Grid's empty-space menu the
  capture; the column header menu, and anything after a menu returned, the first selected track whose row or tile is in
  view, else the capture. The preview never scrolls to a selection off screen.
- **The menu's wiring** (`SimPlaylistStyleMenu` is the delegate of every menu it builds, `<NSMenuDelegate>` in its
  header): `menuWillOpen:` cancels a pending revert and begins or resumes; `menu:willHighlightItem:` replaces any waiting
  highlight and asks for `previewChoice:` after 80 ms (`performSelector:...afterDelay:inModes:@[NSRunLoopCommonModes]`, so
  it fires while the menu tracks), a title, separator or nil as -1; `menuDidClose:` drops a waiting highlight and asks for
  the revert a run-loop turn later, which an action or a reopening cancels; `flushPendingPreview` asks now. The controller
  brackets the menus it pops (the track menu and Rows' and Grid's empty-space menu): the pin source before, and after the
  return a `style_menu` return mark and the session's end a turn later, reverting if it still shows an option. The column
  header menu, which the columns controller pops, ends through the submenu's close.
- **Probe**: `-probeStylePreview{Begin,Choice,End}:` and `-probeStylePreviewActive` on the controller. The styles trial's
  preview step kind (`stylesStartPreviewStep`): each part settles as a settings step with `style_preview` for
  `settings_applied` (`StylesStepProgress::previewStep`, table-tested); the line has the session's marks, the component's
  config writes and their keys (counted in the overlay's write hooks, `noteConfigWrite`), and the step's own round trip.
  `STYLES_STEPS` gains `preview preview=4,7,3` (Rows light, Grid medium, List under the art, revert) and
  `preview-commit preview=7 commit=0` (Grid, then List above tracks chosen, the first step's own List) after the first
  step, so every step after them runs as before. The panels trial's opt-in `menu_preview` (`--menu-preview`): the real track
  menu on the right-click path, popped from a run loop timer's callout so the main queue is served while it tracks; Grid
  highlighted through the style menu's delegate 300 ms in (opening it through its delegate first, as the pointer never
  reaches the submenu), the tracking cancelled 700 ms later. `# menu_preview` and `--menu-preview-verdict`.
  `style_preview` and `style_menu` are new marks (`OpenPathTimers.h`).
- **Deviations from the brief**: the preview step doesn't select a track: it pins the track in the middle of the view as a
  right-click would, so the trial's own round trip (first step against last) still compares; a selected track would change
  the last render. The commit variant commits the first step's own List after previewing Grid, so the panel ends where it
  began. `menu_preview` drives the track menu, so AppKit never sends the submenu's own `menuWillOpen:`/`menuDidClose:`; the
  probe opens it through the delegate and the controller's end after the return reverts. `revert` in `StylePreview` ends
  the session itself; the controller's end after a return covers a close it didn't hear.
- **Tests**: `StylePreviewTests` (241 checks): `pinnedAnchor`, and a fresh pin against the pre-D190 anchor over 45 cases;
  begin, A, B, the stored settings and the revert with the right anchors (B from the pin, not from A); A -> B -> C -> A with
  no drift; a commit shown once whose two key writes and own load apply nothing more, a commit of what's shown, none with no
  session; a load from another panel mid-preview keeps the preview and takes the change; `isStyleSwitch`; the switch pin's
  table. Then D190 on a real view, window-less, stepped as the controller steps it: List -> Rows light -> Rows none -> List
  with a group header in view at the top and with a padded group's last track 10 pt above the top comes back to the same
  clip origin, track and offset; without the pin each lands off; a track at the top comes back either way; a scroll between
  switches lets the pin go. `SimPlaylistStyleMenuTests` (157): the delegate on every menu, highlights collapsing into one
  preview of the last with a synchronous flush and with the delay, -1 for a title, a separator or nothing, the revert a turn
  after a close, cancelled by a reopening and by an action. `OpenPathProbeCoreTests`: a preview part's settle. Report: the
  `stylespreview` and `menupreview` fixtures and their failing variants.
- **Not verified in the host**: the repaint while the menu tracks (C2: with no draw there, choosing applies and resting
  previews nothing), the order of the close, the action and the return, keyboard highlights, and D190 in the host (its
  viewport mark must hold across a switch's own layout pass there as it does window-less).
- **Gates**: all 68 suites (`check_sdk_free` 26 compiles, `check_list_paths` 18 unchanged and 5 additions only), the List
  goldens at 1x and 2x unchanged; the normal binary with no `spl_probe` symbol; the probe build; `--identity` 1fb6b587a552,
  `--identity --set styles` 47bf50e3c049; benchmark checksum 4419639474.

## 2026-11-16: switches chosen from the menu keep D190's pin (Y14 fix)

From Y14's review. D190 scheduled for Y14 that "the preview session's pin is kept across committed switches while the
viewport hasn't scrolled". Y14 kept it only for switches posted through the config (Preferences, the probe, another panel's
choice): those reach `-applySettings:classes:` and its `pinFor()`. A switch chosen from the menu doesn't: its commit shows
the choice through `applySettings:classes:anchor:`, and its own SettingsChanged then finds nothing to apply in this panel.
`-styleMenuBeginPreview` worked out whether a pin was held but began the session with `-stylePreviewPin`, a fresh capture
whenever the menu named no track in view, and the commit's `hold()` replaced the held pin with it. So List -> Rows light ->
Rows none -> List chosen from the empty-space menu compounded as before D190, and so did a menu switch between two config
switches.

- **Rule**: a session whose menu names no track in view (the empty-space menu, the column header menu with no selected
  track in view) begins with the held pin while it holds (`StyleSwitchPin::heldOr`, `Core/StylePreview.h`), else with the
  capture. Its commit holds that same pin again. A right-clicked track, or a selected one in view, is still the session's
  pin (D179). With the held pin, a revert re-applies the anchor the last switch landed at, in the same layout, so it puts
  the viewport back as before.
- **Tests** (`StylePreviewTests`, 343 checks): `heldOr`'s table; on the view, List -> Rows light -> Rows none -> List
  chosen from the menu, every switch or the middle one between two config switches, with a header at the top and with a
  padded group's last track partly hidden, comes back to the same clip origin, track and offset. The control (each session
  from its own capture, as at Y14) lands 28 pt off (header at the top, every switch from the menu) and 18 pt off (the
  padded track, both orders). A header at the top between config switches lands where it began either way.
- **Not verified in the host**: as Y14 (D190's viewport mark across a switch's own layout pass).

## 2026-11-16: leaving the style menu puts List's columns back (Y14 fix)

From Y14's review. Each preview step from or to List, and its revert, goes through `applySettings:classes:anchor:`, whose
style change hides or shows the group column (`setGroupColumnHidden:` -> `applyGroupColumnWidth:` -> `fitColumns`), and the
fit writes the stretch widths for the new room into the stored `ColumnDefinition` objects. A fit to the wider room and
back isn't the identity: with the fixed columns past List's room, the step into Rows or Grid shrinks or widens the stretch
columns into the room past them and the fit back returns early (`fitStretchColumns`, no room left), so they stay; after a
column drag (D148, nothing refits) the fit back fills the room the drag left. So resting on Rows or Grid and leaving the
menu changed List's columns, and the next drag end or reorder stored them. Before Y14 only a deliberate change did that.

- **Rule**: the session holds the columns' widths as it found them, with the room they had (`ColumnFitter`
  `-holdWidthsAtRoom:`, through `-[SimPlaylistColumnsController holdColumnWidthsForPreview]`): the stored widths, the shell
  fill copy's and the redraw sum. After every preview step, back at the held room, they're put back
  (`-restoreHeldWidthsAtRoom:`) and the view reloads and the header redraws if a width moved. A step at another room
  (Rows or Grid from List) keeps that room's fit, which they don't draw. A commit of a List option after resting on Grid
  shows the columns as they were; a commit into Rows or Grid keeps the fit a committed switch gives, as before. A column
  change (`-setColumns:`) lets the hold go, as does the session's end. The restore comes before the step's draw and before
  the revert reads its viewport mark, so the switch pin sees the reload's generation.
- **Tests** (`ColumnFitterTests`, 2337 checks): fixed columns past the room, classic and forced (the fit back leaves the
  stretch column at 20 pt; the restore gives 200, as a fitter with no preview); after a drag (the fit back fills the room;
  the restore gives the drag's width); the redraw sum restored (the next fit answers as with no preview); another room, a
  column change, a release and no hold restore nothing. The controller's wiring needs the SDK and has no unit test.
- **Not verified in the host**: the columns after a hover in a panel whose fixed columns are wider than it, and after a
  column drag.

## 2026-11-16: Display Style in Preferences (Y15)

From `code-reviews/2026-11-05-v2/p6-design.md` §3 (Y15), batch P6-D. The Preferences page gets a Display Style box. The page
was not opened in the host: nothing was launched.

- **The box** (`UI/SimPlaylistPreferences.mm`): in the right column under the pattern help text, x 500, y 470, 320 × 150 pt,
  beside Display Settings; no existing control moved. Three pop-ups, Style (List / Rows (Experimental) / Grid (Prototype)),
  Rows (With / Without Group Headers) and Grid (Small / Medium / Large Tiles), the menu's titles, and a one-line note,
  "For List, see Header Display in Display Settings." The design's 200 pt height had empty room under the note.
- **Enabled only with their style.** The Rows pop-up is enabled while Style is Rows, the Grid pop-up while it is Grid, their
  labels dimmed with them; the Style pop-up always. Chosen over "always enabled" because it reads which options apply now,
  and an option chosen there is then exactly the menu's choice of that option.
- **One key per pop-up.** Each item's write is the menu choice's own key write (`choiceKeyWrites`, Y13): a Style item the
  style write every choice of that style starts with, an option item its choice's option write, which leaves the stored
  style alone. So the box and the menu store the same values, and an option chosen while the page is stale (a style switched
  from a panel's menu since it opened) can't switch the style back. Each write goes through the new
  `storeDisplayStyleKeyWrite` in `Integration/SimPlaylistSettingsLoader.mm`, the key mapping that was the controller's
  (`SimPlaylistController+Styles.mm` now calls it too), then `SimPlaylistSettingsChangedNotification`, as Header Display
  posts, so every panel applies the kLayout difference and none detects. No hover preview. The controls read the values
  through `loadSettings()` when the page opens, as the panels read them (style accepted, options clamped); the page doesn't
  refresh while open, as none of its other controls do.
- **The pure part** (`Core/DisplayStyleOptions.h`, the `prefs*` functions): each pop-up's items, titles and key writes from
  the menu's table, the item the settings select, and which pop-up is enabled.
- **Tests** (`DisplayStyleOptionsTests`, 133,820 checks, from 77,046): the items, titles and writes by value (Rows' first
  item writes 1, its second 0), nothing outside the items, and each write equal to a menu choice's; over the 810 stored
  states, the item the loader's settings select, the selected item's write changes nothing, every item's write is read back
  as that item at kLayout at most (never kGrouping, 0 for the selected one) with the other pop-ups and List's header style
  kept, and an option item with its style showing gives the settings `applyChoice` gives for the menu choice of that title,
  checked in the menu; a value no item has selects -1; enabled per style. Negative controls on a scratch copy of the header:
  options always enabled (5,408 failures), an option item writing the style key (9,733), Rows reading Grid's value (4,320),
  the Style items reversed (4).
- **Not verified in the host**: the box's look on the page, the pop-ups' enabling as Style changes, and a choice applying in
  every panel. The box's frames were drawn offscreen in a scratch harness with the same constants (labels and pop-ups fit,
  the note on one line); that harness is not the page.
- **Gates**: all 68 suites, the List goldens at 1x and 2x unchanged, `check_sdk_free` (26 compiles), `check_list_paths`
  (18 unchanged, 5 additions only; no guarded file touched); the normal binary with no `spl_probe` symbol; the probe build;
  `--identity` 1fb6b587a552, `--identity --set styles` 47bf50e3c049; benchmark checksum 4419639474.

## 2026-11-16: Phase 6: display styles (Y16)

The plan's phase 6 (`V2_PLAN.md` §3.3), built from `code-reviews/2026-11-05-v2/p6-design.md` (D185) with its corrections C1
and C2. 29 commits, 420b347 to 723e9f0, and this one, in four batches, each ended by sandbox gates the orchestrator ran with no
agent running. `docs/DISPLAY_STYLES.md` describes the result: one global Display Style setting, List (the default and today's
look), Rows (experimental) and Grid (prototype), switched without detecting again.

**The batches.**

- **P6-A** (420b347..830d42f, Y1-Y3): the guards first. The styles trial and the shots' `classes=`, `rebuilds=` and `style=`;
  List's view geometry and input pinned as golden checksums at 1x and 2x, recorded on c624231; `check_list_paths`; the
  display style setting with List the only accepted value, the styled derive and the probe's run-wide List pin (D186, D187).
- **P6-B** (a3bc57b..020022f, Y4-Y7): Rows. No column header and no group column outside List, anchors re-based across
  styles, Rows' text, Rows' own draw, Rows in the probe, `--style` and the styles shot set (D189-D191).
- **P6-C** (8ae302d..92f9131, Y8-Y12): Grid. `GridLayout`, the tiles, Grid in the probe, the open group and its input, the
  drops, then the review's fixes and the anchor fix the tip gates found (D193-D196).
- **P6-D** (6d993a4..723e9f0, Y13-Y15, and this commit): the picker. The Display Style menu in three places, the live preview
  in the panel with the switch pin kept across menu switches and List's columns put back after a hover, the Preferences box,
  and these docs. C1 here: `check_list_paths` is out of the build's suite list, so phases 7-8 can edit List's code; the script
  stays as phase 6's record, and List's goldens stay as ordinary tests.

| Lines | At c624231 | At this commit |
|---|---|---|
| `SimPlaylistController.mm` | 705 | 814, plus `SimPlaylistController+Styles.mm` 208 |
| `SimPlaylistView.mm` | 2,358 | 2,445 (87 added, none removed or changed) |
| `SimPlaylistView+Rows.mm`, `SimPlaylistView+Grid.mm` | - | 435, 1,061 |
| `Core/GridLayout.h` | - | 708 |
| `build.sh` suites | 58 | 67 (68 from Y14 to Y15; `check_list_paths` out at Y16) |
| `check_sdk_free` compiles | 18 | 26 |

The controller is past phase 4's 800-line target by 14: two host items and the empty-space pop had to stay in the main file
(`-Wprotocol`, DEVLOG Y13).

**Against the exit** ("styles switch without re-detection", p6-design §4).

1. **Units** (this commit's `build.sh`): the session's row (`PlaylistViewportSessionTests`, Y3: three kLayout changes in a
   row each land once, with no open, no detection and nothing read); `DisplayStyleOptionsTests` (no menu choice and no
   Preferences item reaches kGrouping, over 810 stored states); the List identity (`DisplayStyleTests`: `styledViewSettings`
   of List equals its input field by field); List's goldens at 1x and 2x unchanged since c624231; List's bytes the same after
   a round trip through Rows and through Grid in one process. All pass. `check_list_paths`, run by hand at this commit: 18 files
   unchanged, 5 additions only.

2. **Sandbox: the styles verdict.** Every step: classes within kLayout, rebuilds 0, `query_called` 0, no job, sync,
   `dur_walk`, delta or span event, the open group and anchor held; one detection job in a first-visit run.

| Run | At P6-C's tip, 92f9131 (D196): 16 steps | At P6-D's tip: 18 steps, with the two preview steps |
|---|---|---|
| 10k, layout file | pass: every check, width and open anchors at 28.00 pt, renders equal outside the scrollers, document heights equal, anchor back | pass at 428f20c (D200): every check, width and open anchors at 28.00 pt, renders equal outside the scrollers, document heights equal, anchor back |
| 50k, layout file | pass, as 10k | pass, as 10k |
| 10k, first visit | pass, one detection job | pass, one detection job |
| 50k, first visit | pass, one detection job | pass, one detection job |
| Preview steps: revert equal, 0 config writes; commit writes 2 keys once, classes 0 | - (Y14) | pass in all four runs: Rows, Grid and List header style 3 previewed and back, 0 px apart outside the scrollers, 0 config writes, no session left; the commit wrote `display_style` and `header_display_style` once, this panel's classes 0 |
| `menu_preview`: draws during tracking, final render equal, second panel unchanged | - (Y14) | pass: 3 draws while the menu tracked, the preview shown, the final render 0 px from the first, the other panel 0 px, 0 config writes. The draws are the ones the preview apply forces; repaint under a real hover is a hands-on check (D198) |

   Per step, from the P6-D tip's styles runs (median over the four runs, and the worst):

| Step kind | Apply ms | Post to first draw ms | Post to art settled ms |
|---|---|---|---|
| List header style | 0.37 / 0.65 | 3.96 / 8.48 | 161.7 / 167.9 |
| Into or within Rows | 0.25 / 0.45 | 5.50 / 9.25 | 158.1 / 168.6 |
| Into or within Grid | 0.30 / 0.65 | 7.69 / 10.17 | 184.3 / 444.0 |
| Back to List | 0.34 / 0.58 | 5.55 / 9.19 | 167.6 / 173.9 |
| Width (Grid) | 0 (no apply) | 5.09 / 7.83 | 5.09 / 7.83 |
| Open (Grid) | 0 (no apply) | 4.72 / 7.80 | 4.72 / 7.80 |
| Preview (4 parts) | 1.94 / 2.75 | 1.64 / 1.82 | 3245 / 4331: Grid's cold covers, `BACKLOG.md` |
| Preview, then commit | 0.58 / 0.93 | 1.46 / 1.66 | 796 / 823 |

3. **The classic set,** at every tip.

| Tip | Result |
|---|---|
| P6-A, 830d42f (D187) | `--listops` the same as p4-base; shots 29 of 29 against s18-tip, primed, manifests equal; estimated every check; edits as D164; knob 8 of 8; hit and miss at the anchor every row, shift 0 (84-92 ms cold); t1 and cut as p5-x; return and flick the same shape (6.5 / 7.5 ms); smoke; shell 10 of 10; panels 4 of 4 settled; crash count 3. One flake, an overlay scroller's knob in a first-visit round trip, taken out of the comparison (D187) |
| P6-B, 020022f (D191) | as P6-A, flick 7.0 / 6.7 ms; crash count 3 |
| P6-C, 92f9131 (D195, D196) | as P6-A, flick 6.6 / 7.0 ms; crash count 4, the new one Album Art's at the sandbox's quit with no SimPlaylist frame (D139) |
| P6-D, 428f20c (D200) | as P6-A: `--listops` the same as p4-base; shots 29 of 29, primed; estimated; edits; knob; hit and miss at the anchor 9 of 9, shift 0; t1 and cut; return; flick 6.1 / 6.1 ms; smoke; shell 10 of 10; panels typed, chrome and tabs; crash count 5, the new one Album Art's at the sandbox's quit with no SimPlaylist frame (D139) |

**Performance** (p6-design §5). The baselines are the design's.

| Measure | Baseline | Target | At the batch tips | At P6-D's tip |
|---|---|---|---|---|
| Style switch apply (derive, model, frame) | kLayout 0.53 ms at 1,011 groups; 1.31 ms (max 2.31) at 6,877 | the same per switch | not tabulated | 0.25-0.37 ms median, 0.65 ms worst, over 4 runs at 10k and 50k |
| Switch to first draw | List full draw 2.5-8.4 ms | apply plus one draw | not tabulated | 4.0-7.7 ms median, 10.2 ms worst |
| Rows flick, longest draw (10k / 50k) | List 7.0 / 7.2 ms at p5-x | ≤ 8.3 ms | 2.7 / 2.6 ms against List 6.9 / 5.6 in the same sitting (P6-B, D191) | not rerun, see P6-B (P6-D changed no drawing path) |
| Grid flick, longest draw (10k / 50k) | - | ≤ 8.3 ms in the sandbox panel | 2.7 / 3.7 ms against List 6.5 / 8.2 in the same sitting (P6-C, D195) | not rerun, see P6-C |
| Grid covers in view after a switch | 2.8 ms a store read | about 45 ms in the sandbox panel; ≤ 300 ms | 0.16-0.2 s from the store; 1-11 s when never fetched (P6-C, D195; `BACKLOG.md`) | into Grid art settled 184 ms median, 444 ms worst (styles runs, covers from the store) |
| Grid wanted bytes | budget 128 MB shared | ≤ 48 MiB | at most 14.1 MiB in the sandbox panel (P6-C, D195) | at most 14.1 MiB |
| Grid first paint on a hit | List 77-95 ms | ≤ 100 ms | at the anchor in every column, shift 0 px (P6-C, D196); ms not logged | not rerun, see P6-C |
| Grid miss: estimated tiles in the first screen | - | 0 | not reported | not reported |
| Rows art loads per screen | List's in the same mode | no more than List's | equal to List's: in view 0 / 3, overscan 4 / 5; `art_plan` visible never more than one over the covers in view (P6-B, D191) | - |
| Live resize in Grid | List 59 fps before the fill | the hands-on 55 fps check | not run | hands-on |

**Also at the exit.** The styles shot sets: `p6-b-styles-set` (Rows' 9, identity 7f8d6640f2b6, stable and primed, D191) and
`p6-c-styles-set` (19, identity 47bf50e3c049, its Rows 9 equal to P6-B's, D195). The panels trial in Rows: `style=1` and
`header_hidden=1` in both panels (D191). The classic identity is still 1fb6b587a552. Benchmark checksum 4419639474; `nm` on
the normal binary: no `spl_probe`.

**Cross-model review** (D201), as at D165, over the 38 product files c624231..428f20c (probe, tests, scripts and docs out). GPT (gpt-6-astra, 3 passes, 3 of 3 ok): 2 high, one bug reported from both ends: Grid's anchor hint kept one of the host's tracks past on_quit (the quit path dropped the press, not the hint); fixed in the commits after this one. 2 medium, accepted: Grid copies its group starts again on a column-fit reload (a copy of the starts per live-resize step, microseconds at 10k groups); a committed preview doesn't check that the config writes took (no other writer here does). Claude (one reviewer; GridLayout fuzzed over 200k random layouts with no failure): 3 low: Grid's open group kept by index across edits (fixed after this commit); a tile press replaced a multi-selection before a drag could carry it (fixed after this commit); the open block's columns past the right edge can't be reached, with no horizontal scroll in Grid (`BACKLOG.md`, Grid prototype). No finding from both.

**What a user sees,** in both changelogs (Y13-Y15), untested in the app: the Display Style submenu in the track and column
header menus with List, Rows (Experimental) and Grid (Prototype); Rows' tall rows with the album cover in each; Grid's album
tiles, a click opening the album's tracks under its row of tiles and a double-click playing it from its first track; the
live preview while resting on an option; the Preferences box and the empty-space menu in Rows and Grid. An updated install has
no `display_style` key and draws List as before.

**Not done, waiting on an install and the hands-on look:** the menus' look, the repaint while a menu tracks (C2: if
`menu_preview` shows no draw, choosing applies and resting previews nothing, for the user's review), keyboard highlights,
the Preferences box, Rows' and Grid's look values (D168, D189, D193), Grid's live resize at 55 fps, Grid at full screen, and
a switch chosen from a menu in the host. Design §9's defaults stand until the user says otherwise; Grid's cold covers load
serially, a user decision (`BACKLOG.md`).

## 2026-11-16: the profile census (W1)

From `code-reviews/2026-11-05-v2/p7-design.md` §4 (W1), batch A1. Phase 7's Browsing is off for every install, and off it
creates nothing and writes nothing (§3.12). The census is the gate that shows it, built before any product code changes so
there is a baseline on 7e6fc44. Probe and scripts only: nothing in the normal build changes.

- **Out of process**: `probe_sandbox.sh census <name> before|after`, with the run copy's process down: index.txt's GUIDs (a
  count and hashes, names dropped), each playlist's props file in parts (the whole file, the `props` table, its property
  GUIDs, the `markers` table, the rest) keyed by the GUID's FNV-1a hash, the files index.txt doesn't name, and the
  `jl.browsing.*` rows of the five config tables. Read-only: SQLite's `mode=ro` URI is the census's only way in.
- **In process**, at the plan's end and before `quit_held`'s quit mid-trial: `# census_pl` per playlist (lock, mask, the
  lock name's hash) and `# census_cfg` (`listDomainValues("jl.browsing")` on the real store). Not at the in-flight trial's
  quit, which sits in the gap that trial times (moved out in the A1 lows below); that launch's verdict is incomplete.
- **Verdict**: `probe_report.py`, untouched, changed or incomplete per launch, with each delta by the code
  `Scripts/census_host_deltas.txt` names. That file holds what a control run shows the host doing by itself; it can't allow a
  playlist added or removed, a property GUID, or a jl.browsing row or key, and it starts empty.
- **Wiring**: `measure_open_path.sh` takes the census around every launch of every mode and writes `census=` into
  `measure.done`; it fails no launch, the report flags. `capture_refshots.sh` isn't wrapped (W1 names
  `measure_open_path.sh`); a shots capture's census is two `probe_sandbox.sh census` calls by hand.
- **Tests**: `probe_report_check.py` (a pass fixture, a fail fixture with a property added to a user playlist, and copies of
  the pass one with a new playlist, a removed one, a lock, a jl.browsing row, a jl.browsing key in the store, each part of a
  props file, the order, the orphans, what each host delta allows and doesn't, and every way to incomplete);
  `probe_sandbox_selftest.sh` (refusals, read-only by times and sums, a census on a fake tree for each kind of write, and the
  driver's line and `measure.done` for a write, a jl.browsing key, a lock and a build from before W1);
  `OpenPathProbeCoreTests` (the census key, the same value the self-test holds the script to).

**K1's controls** (the orchestrator's, 2026-11-16; `p7-design.md`, "K1 outcomes"): on 7e6fc44's archive across smoke,
listops, panels in its three layouts and styles (out of process only, as that build has no in-process lines), and on
7fc54db's across listops, panels and the bound runs. The host deltas were the same in every run kind on both: the markers
table (the focus) and the playlist file of one and the same user playlist, every time the one active at launch, which the
host saves at quit; and `orphans` 2 -> 0 at the first launch on a fresh copy, two files base holds that index.txt doesn't
name gone. No other delta: no property GUID or value, schema or other table on any playlist, no playlist added or
removed. In process (7fc54db): no lock and no jl.browsing key on any playlist. A blanket `content:user` would hide the
write K11 is there to catch, so W2d (below) gives the playlist active at launch a class of its own, and
`census_host_deltas.txt` holds `* markers:active`, `* content:active` and `* orphans`, nothing else. Which playlist that
is: in every control the one at the index base's config.sqlite holds, seeded or not (listops and `--edits --bound` seed a
fixture as active, and the host still wrote that one), so the host's own index, not the seed.

## 2026-11-16: bound panels in the probe (W2)

From `code-reviews/2026-11-05-v2/p7-design.md` §4 (W2), batch A1, with K1, K7 and K11. The phase 7 exit's tooling, built
before the binding (W3-W6) so it has a negative control. Probe and scripts only: nothing in the normal build changes.

- **Layouts**: `Scripts/layouts/bound-pair.txt`, `bound-mixed.txt` and `bound-one.txt`, with `@F10K@` and `@F50K@` and no
  GUID. `prepare-run --layout` fills them in from base's index.txt (`base_fixture_guid`, refusing a base without the
  fixtures) into `run/.layout.txt`, holds that with `check_layout` and writes it with `write_layout`; any `@...@` left over is
  refused. The pair and the mixed one are side by side (`splitter vertical`), as the verdicts' first check needs two x.
- **The panel line** gains, after `style=`: `ref`, `count`, `top_index`, `active`, `sel`, `focus`, `opens`, `rows_hash`,
  `text_ok`, `band=-`, `band_h=-` (W7's), and three the design doesn't list: `bind_form` (the jl_bind text's shape, so the
  braces question has an answer beyond `bind=unknown`), `bind_ref` (which fixture the text names: a panel plays its part by
  it, so the steps hold on a build that ignores jl_bind) and `s_differs` (K7's assertion).
- **Bound steps** (`"bound_steps": 1`): bound_start, switch, edit_active, edit_bound, select_active, select_bound,
  undo_bound, queue_bound, focus_bound, focus_active, put_back, each with `# bound_step`. bound_start, a record point before
  the switch, isn't in the design's list; the checks hold the switch against it. select_active selects 3 rows of S, not 5, so
  the mixed verdict's Properties check can tell the panels apart.
- **Verdicts**: `probe_report.py --bound-verdict`, `--mixed-verdict` and `--bound-edits-verdict`, which the driver prints and
  exits 2 on. The mixed verdict's last check, Properties following first responder, is named W6's (K6).
- **`--edits --bound`**: bound-one, the 50k fixture active, X1's replace and put back on the 10k fixture by GUID, then
  `playlist_update_content` and a same-count replace (EditStep 8 and 9), each put back, `# edits_bound` after each step.
- **K11**: the census, now version 2, hashes each playlist's `.fplite` (`content=`), held for the playlists the plan doesn't
  name. W1's fixtures were moved to version 2.
- **For W4**: a bound flush marks `b_edits`, which `g_flushMarks` and the report's `FLUSH_MARKS` don't count yet; W4 adds it
  to both, or `--edits --bound` can't settle a step on a build with the bound callback.

**Negative control** (the orchestrator's, K1): not run yet. To record here: bound-pair, bound-mixed and `--edits --bound` on
W2's own archive, each verdict failing on what the panels show; and from bound-pair on 7e6fc44's archive, the panels' `bind=`
(`guid` if the host keeps a layout value's braces, `unknown` if not).

## 2026-11-16: the mixed verdict's Properties check holds a known selection (W2 fix)

From W2's review. In bound-mixed no panel is bound to the 50k fixture, so B is A. undo_bound restores the undo point's
selection (as listops measured at p4-base), which takes select_bound's 5 rows back, and it leaves A first responder, so
focus_bound neither changed the first responder nor gave the bound panel a selection any step controls. The check then
compared what the run copy's fixture held with itself: 0 and 0 in the fixture, which a W6 whose bound panel sets an empty
selection would pass, and a fixture saved with 3 selected would fail a correct W6 as "the same size". Probe and scripts
only; the normal build doesn't compile any of it. Untested in the host: nothing was launched.

- **focus_bound**, where B is A: the Active panel first responder, the 10k fixture's rows 0-4 selected through the host
  while A isn't first responder, then A first responder. As this commit built it, the selection and the focus change ran in
  one main-queue turn, while a selection reaches a panel a dispatch_async hop later, so A heard the 5 only once it was
  first responder and the check couldn't tell the focus change from the selection's arrival. The A1 lows below put a poll
  between them and record what A and Properties held before the focus change. bound-pair is unchanged: B keeps
  select_bound's 5 and focus_bound moves the first responder from A to it.
- **The check** also holds the bound panel's `sel` at focus_bound to 5 (`BOUND_SELECTED`). Three new
  `probe_report_check.py` cases: Properties 0 with the panel at 5, both 0, both 4. The last two pass the report from
  before this fix. mixedok and the self-test's fake have the bound panel at 5 from focus_bound on.
- **For the negative control** (K1): this commit's archive has focus_bound as W5 and W6 will run it; on fcdab2cc's, the
  bound panel in bound-mixed comes to focus_bound with what the undo restored.

## 2026-11-16: the self-test's styles trial has Y14's preview steps

The self-test's 46 failures in "measure_open_path.sh: the styles trial", there since Y14 (f74e514f) put the preview steps in
`STYLES_STEPS`: the fake app read a settings step's `settings` from every step that isn't a width or open step, so it stopped
at the first preview step, and the expectations listed 16 steps. Self-test only.

- **The fake** writes a preview step as the probe does: a `style_preview` and a `# styles_preview_png` per choice, then the
  revert's, or the commit's with one `settings_applied` of classes 0, and a line of `kind=preview` with the parts, nothing
  written for a revert and the choice's two keys once for a commit.
- **The expectations**: 18 steps, the wait at 1800 s, the plan's preview steps (their choices, the commit, no settings), the
  renders two places on (`styles-3-header2.png`, and a preview's `styles-1-preview-c7.png`), the two preview checks passing,
  and the step numbers in the width, open and cut rows two on.
- **Pids that come round**: the pgrep stub and `kill_fakes` go by a fake's pid and its start time (`ps -o lstart=`). A long run
  comes round to a pid the file holds from an ended fake; one launch in each recent run then saw two "new" fakes (`more than
  one new foobar2000 process`, two consecutive pids at bs3), a retry, and a failed count in a section nothing had changed, and
  `kill_fakes` could have signalled a process that wasn't a fake.

## 2026-11-16: the census leaves the in-flight trial's timed gap (W1, A1 lows)

From W1's review, batch A1. Probe and scripts only: the normal build compiles none of it. Untested in the host: nothing was
launched.

- **The in-flight quit**: W1 put `noteCensus()` in `quitInQuery`, between `quit_requested` and `[NSApp terminate:nil]`, which
  is the gap that trial times (to the gate, with its query still out): a playlist walk, the lines' writes and
  `listDomainValues` on main. It's out. A census before the trial's own switch was the other way, and wasn't taken: it would
  miss what the open itself does, so it couldn't stand for the plan's end. `quit_held`'s census stays: its verdict times
  nothing between `quit_requested` and the gate (held, let go at the gate, the wait at quit from `on_quit`).
- **Which launches have no in-process census**: every `--inflight` and `--builder-inflight` try that quits in a query. Their
  verdict is incomplete and says why ("the in-flight trial quits in its query, and a census there would sit in the gap it
  times"), where before it would have read as a build from before W1; the census after still holds their files. A try that
  finds no query goes on to `endPlan` and its census, as before.
- **K1's two controls**, in OPEN_PATH_PROBE.md "Census", the W1 entry above and `census_host_deltas.txt`: out of process on
  7e6fc44's archive, which writes no in-process line and so answers for the files only; in process on W1's own archive, the
  host's locks and the store's jl.browsing keys at the plan's end. The host deltas file's list of what a control may allow
  gains `content:fixture` and `content:user` (K11), which `probe_report.py` already took.
- **Tests**: `probe_report_check.py`: an in-flight launch with no in-process census is incomplete with that reason, alone and
  beside a change out of process; one that found no query and has its census is untouched. The self-test's fake writes no
  census at an in-flight quit, and the `--inflight` launch reads incomplete in `measure.done` and on its line.

## 2026-11-16: W2's bound fields can fail (A1 lows)

From the review of W2 and its fix, batch A1. Probe and scripts only: the normal build compiles none of it. Untested in the
host: nothing was launched.

- **`s_differs`** (K7): an index in view past S's 20 tracks counted as a difference, so with more than about 21 rows in view
  it was always 1. Only an index both S and the panel's own playlist have is compared now (`scratchDiffersOf`), and with none
  it's `-`, which the bound verdict fails.
- **`text_ok`**: it compared the first column that isn't the queue's, which in the default set is Playing, whose empty
  pattern formats to "" for every track, so any playlist passed. It compares every title-format column with something in its
  pattern now (`textOkColumns`: the first such and the rest), and is `-`, which fails, when no compared cell has any text
  (`textOkOf`).
- **focus_bound in bound-mixed**: the selection and the focus change ran in one main-queue turn, while a selection reaches a
  panel a dispatch_async hop later (`dispatchToControllers`), so A heard the 5 only once it was first responder. A becomes
  first responder a poll (100 ms) after the selection now (`boundFocusAfterTurn`), and the step's line records `pre_sel` (A's
  selected count) and `pre_selection` (Properties' count) just before the focus change. The mixed verdict's Properties check
  holds `pre_sel` to 5 and `pre_selection` to a count other than the bound panel's: the 5 arrived first, and the focus
  change, not their arrival, moved Properties. A W6 that sets the selection while not first responder (K10) fails it.
- **Tests**: `OpenPathProbeCoreTests` (`textOkColumns`, `textOkOf`, `scratchDiffersOf`); `probe_report_check.py` (`text_ok=-`
  and `s_differs=-` fail; the selection not yet in the panel, Properties already at 5, Properties unread, and a probe from
  before the poll each fail the Properties check, which the report before this passed; the steps table's two columns).
  mixedok and boundok carry the fields; the self-test's fake writes them.
- **For the negative control** (K1): bound-mixed on this commit's archive; 2ffd02fb's runs focus_bound without the poll.

## 2026-11-16: census host deltas scoped to the playlist active at launch (W2d)

From K1's outcomes (`p7-design.md`), the first step of batch A2. Probe scripts and tests only: nothing the normal build or
the probe build compiles changes. Untested in the host: nothing was launched.

- **Which playlist**: the census (version 3) adds `active index= gh= from= config=`, the playlist active at launch as a
  position in index.txt and its hash. The brief's way in, the active playlist at the probe's `on_init`, would be the seed's:
  the host honours `core.activePlaylistIndex` until its own switch back to the playlist it remembers (D46), about 270 ms
  after `on_init` in W1's listops control, and in every K1 control the host's write landed on the playlist at base's index,
  not the seed's. The profile after `prepare-run --active` doesn't say that index any more, so `prepare-run --active` notes
  it in `run/.active_seed` (`before`, `seeded`, and config.sqlite's size and mtime once its edits are done), and the census
  takes the note's index while config.sqlite is as that prepare-run left it (`from=seed`), else the index config.sqlite
  holds (`from=config`). Unsure gives `gh=-` and why (`config_unread`, `no_row`, `bad_seed_note`, `bad_index`,
  `out_of_range`).
- **The verdict**: on that playlist, a markers or playlist-file delta is `markers:active` or `content:active`, fixture or
  user; its other parts stay `fixture` or `user`. Any other user playlist's stay `markers:user` and `content:user`, which no
  `active` line allows. With the playlist unknown, nothing is `active` and the verdict is incomplete at best, never
  untouched. W1's and W2's census files (version 1 and 2) read as incomplete.
- **`census_host_deltas.txt`**: `* markers:active`, `* content:active`, `* orphans`, each with K1's reason.
- **Checked on K1's own census files** (copies, version and `active` line added by hand, the playlist at base's index): the
  launches on W1's and W2's archives come out untouched; with the seed's playlist as `active`, listops and `--edits --bound`
  come out `changed` on `markers:user` and `content:user`.
- **Tests**: `probe_report_check.py` (content and markers on the active playlist allowed, not by a `user` line; on another
  user playlist changed with every allowance; its other parts stay `user`; orphans allowed; K1's shape untouched under the
  repo's file and changed on another playlist; a fixture as active; the census after's line not read; every way to unknown,
  incomplete, and changed when a delta needs the class; version 2 incomplete; the repo's file holds exactly the three). The
  self-test: the line on an unseeded copy; the note and its stamp; the census taking the host's index over a seed; a
  markers and a file delta on the active playlist allowed, and both on another user playlist not; a later prepare-run
  keeping a note that holds through its own config edit; a second seed keeping the host's index; a refusal leaving the
  note; the host's write ending it; a prepare-run with no seed dropping a stale note; out of range, no row, a link, a bad
  note and a GUID twice each unknown; prepare-run refusing a linked note before any change; a reset dropping the note;
  through the driver, listops' census `from=seed` and, with the repo's file, the fake host's write on the active playlist
  untouched and on another user playlist changed. W1's two cases on the copy's first user playlist now read `active`, as
  that playlist is the one at the copy's index.
- **Not verified in the host**: whether the host's playlist at launch is still the one at the index it saved on a copy a
  launch has used before (app-cold, cold-hit, builder r2), where the note holds what that copy's config.sqlite had before
  the seed, written by the host at the last quit. K1's styles launches had already answered it against the note: fixed in
  the next entry.

## 2026-11-16: the census's playlist active at launch is base's (W2d fix)

Two findings on W2d, each confirmed by two reviewers and here on K1's census files. Probe scripts and tests only: nothing
the normal build or the probe build compiles changes. Untested in the host: nothing was launched.

- **What was wrong**: on a copy a launch had already used, W2d's census took the index the run copy's config.sqlite held.
  The seed note stops holding once the host writes config.sqlite, which it does in every launch, so the next
  `prepare-run --active` noted what that launch had left there, a fixture's index. K1's styles launches show the host's
  write still landing on base's playlist on such a copy: styles' second and third launches, both on the copy the first
  visiting launch left, change only the playlist at base's index. So every launch after the first on one copy (styles,
  the hit matrix's rows after its prime, cold-hit, app-cold after its OS-cold launch, builder r2, `--reuse-run`) would
  have read the host's own write as `markers:user` and `content:user`, `changed`. The self-test encoded it: the census
  named the second seed's fixture once the fake host had written config.sqlite. The docs' re-read of K1's files used
  base's index by hand for every launch, which the code didn't produce for those launches.
- **Now**: the census takes base's `core.activePlaylistIndex`, the GUID on that line of base's index.txt, and its
  position in the run copy's index.txt: `active index= gh= from=base base= config=`, with `config` the run copy's own index
  for the record. No seed note: prepare-run is back to what it was before W2d. Unknown: `base_unread` (base's
  config.sqlite or index.txt missing, a link, a journal beside it), `no_row`, `bad_index` (either index.txt), `out_of_range`,
  `not_listed` (base's playlist not in the run copy's index.txt). The census refuses a base outside the probe root.
  Census version stays 3: the probe's out folder has no census of W2d's first version.
- **Checked on K1's census files** (scratch copies, version 3 and the line this census writes, base's playlist): all 13
  launches come out untouched (W1's and 7fc54db's archives) or incomplete only for the in-process census 7e6fc44's build
  hasn't got, styles' second and third launches included. With the fixture's index config.sqlite held before their seed
  as `active`, those two come out `changed: markers:user on 1 playlist; content:user on 1 playlist`. The new census code
  run on scratch copies of the run copy as K1's `--edits --bound` launch left it (the 50k fixture's index in its
  config.sqlite) names base's playlist, `config` the fixture's.
- **Tests**: the self-test's census cases now hold base's playlist over a seed and over what a launch saved on a used copy,
  through a run copy with no row, base's playlist moved (found by its GUID) and not listed (incomplete with every
  allowance), a GUID twice in the run copy's index.txt, and on base's side an index past its list, no row, a journal, a
  link and a line that isn't one, base put back as it was; prepare-run leaves no note; a base outside the root refused.
  The fake host's `census_host` and `census_other` also write config.sqlite as the host does, the plan's last playlist's
  index in it, and a `--styles` run under `census_host` has all three launches on one copy untouched, the second's census
  naming base's playlist over its seed. `probe_report_check.py`'s active lines and fixtures use the new words; the report
  doesn't read them, so its checks are as they were.
- **Not verified in the host**: where the host keeps the playlist it goes back to (D46), so whether a launch could move it
  off base's; none of K1's did. A launch that did would come out `changed`, not untouched.

## 2026-11-16: a panel's target playlist in Core (W3)

The binding seam of `p7-design.md` 3.1 and 3.3 (D205, D206, D208, K9), in Core with nothing that sets it yet: no panel has
a target until W5 reads `jl_bind=guid`, so every panel runs today's path. Untested in the host: nothing was launched.

- **`PlaylistTarget.h`**: `resolve()`, the playlist a bound panel shows, nullopt for none.
- **`PlaylistViewportSession`**: `setTarget` (not owned, null by default), `target()` (the target's `resolve()`, or the
  host's `activePlaylist()` with none) and `followsActive()`. `open()`, `openIfDifferent()` and `applyChanges()` read
  `target()` where they read `activePlaylist()`, once each as before, so a panel with no target makes the same host calls
  in the same order. The drag-switch rule (a hover's switch keeps no outgoing position) applies only to a panel that
  follows the active playlist. `activeOpened` comes only in such a panel, and now names the playlist it left. K9:
  `applyChanges` returns early when a target names no playlist and nothing is on screen, so a "Playlist not found" panel
  doesn't open again on every flush. The "notes name another list" refresh opens only in a panel that follows the active
  playlist and only for an unflagged delta.
- **Flags**: `PlaylistDelta::bound`; `PlaylistChanges::boundNotes` counts flagged notes apart from the kinds the `h_*`
  marks count, and `touchesPlaylist()` includes it; `PlaylistChangeFlush::note*(…, bound)` with a new delta on a flag
  change, as on a playlist change. Nothing notes a flagged change until W4's bound callback.
- **`PlaylistCommands`**: `-initWithHost:playlist:target:hop:log:` (the old initializer passes nil). The gate is the
  playlist on screen while it's the target (the active one with nil); `-hostSelection`, `-hostFocus` and Cmd+Z read the
  target, and `-undoActivePlaylist`/`-redoActivePlaylist` are `-undoPanelPlaylist`/`-redoPanelPlaylist`. The focus echo
  keeps one push a playlist (`FocusEchoPushes`, `FocusEcho.h`): `-focusEchoFor:inPlaylist:`, `+forgetPushedFocusIn:`,
  and `-focusEchoFor:` looks in the playlist on screen, which is where every focus change the panels' own callback
  reports lands while a panel follows the active playlist. The pusher is a number no other commands are given, in place
  of the weak pointer, so a panel made at a closed one's address still isn't taken for it. An Active panel's
  `activeOpened` forgets the pushes in the playlist it left and the one it opened (before: every push); a removal forgets
  its playlist's (before: every push). With every push made in the active playlist, as in classic, the map holds at most
  that one push and decides as the one value did. It could differ only after a switch that skipped `activeOpened` (a
  settings change landing between a switch and its handler) and an echo equal to the stale index: the old value then
  compared against the other playlist's push.
- **Tests**: `PlaylistViewportSessionTests` keeps every table and adds `tableBound` with a `FakeTarget` on B while A is
  active (a switch doesn't reopen; B's deltas apply as edits; an A-only flush is ignored; a bound-only flush doesn't
  reopen a panel with no target, while the same delta unflagged still does; B going active keeps applying notes, a flush
  with both flags in one turn as one edit; the target going to none gives an empty layout; K9; no drag-switch, and a
  target change during a drag keeps the outgoing position). The rig's `Shared` notes a watched playlist's events flagged,
  as W4's callback will, and its hooks count `activeOpened`. `PlaylistChangeFlushTests`: flagged notes counted apart, a
  flag change splits deltas. `PlaylistCommandsTests`: the gate, the push, selection, focus, undo and redo by target with
  another playlist active; the echo one push a playlist; a removal forgetting only its playlist's push; a nil target
  through the new initializer giving today's transcript. The existing undo tables call the renamed methods; their
  expectations are unchanged. `FocusEchoTests`: panel A's switch doesn't clear panel B's push, and the decision table
  through the map. Each new session and commands check was seen to fail with its piece of the change taken out.
- **Checked**: `build.sh` 67 suites, the probe build, `nm` on the normal binary 0 `spl_probe`, benchmark checksum
  4419639474 (unchanged: the model isn't touched).

## 2026-11-16: a bound-only flush keeps an unheard mark for the panel on the active playlist (W3 fix)

W3 put `boundNotes` in `PlaylistChanges::touchesPlaylist()`, so a flush with nothing but the bound callback's notes now
reaches the end of `applyChanges` in a panel that follows the active playlist, which moved `m_heardMarks` forward there
though the flush had nothing of its playlist's. The host away from A and back in one turn, with an edit to A nobody
noted and an edit to a watched B the bound callback did, then left FX5's switch handler no mark to reopen A for, and no
`snapshotPatched` backstop, as nothing was applied. Latent until W4 notes bound edits and W5 binds panels; classic has no
bound notes. Untested in the host: nothing was launched.

- **Fix**: `PlaylistChanges::touchesActivePlaylist()`, the panels' own callback's notes (insertions, removals, reorders,
  modifications), and `touchesPlaylist()` is that or `boundNotes`. A panel that follows the active playlist moves
  `m_heardMarks` only when the flush has a delta for its playlist or such a note; a bound panel as before, as the bound
  callback hears every event on its playlist while another is active (p7-design 3.1). With no bound notes the condition
  is always true, so classic moves it exactly as before.
- **Left as is**: a bound note that changed nothing (a reorder that moved nothing) on the active panel's playlist, while
  it wasn't active, gives no delta, so that panel keeps the mark and its switch handler refreshes the list once. Rare, and
  a refresh, not a stale list.
- **Tests**: `tableBound` "a bound-only flush ahead of the switch handler leaves an edit nobody heard to the panel on A"
  (seen to fail before the fix: no open, A's groups stale); `PlaylistChangeFlushTests` checks `touchesActivePlaylist()`
  for metadb notes alone, a reorder that moved nothing and flagged notes.

## 2026-11-16: the bound callback and per-playlist routing (W4)

`p7-design.md` 3.2 and section 4's W4 (D207), with nothing that calls it yet: W5's `SimPlaylistPanelSide::showing` is
what will tell the callbacks which playlist a bound panel shows, so until then nothing is watched, no bound callback
exists and every panel runs today's path. Untested in the host: nothing was launched.

- **`SimPlaylistCallbackManager::setWatched(controller, ref)`**: the playlist each bound panel shows, by panel, and how
  many panels show each. The first watched playlist makes `simplaylist_bound_playlist_callback` (a
  `playlist_callback_impl_base`, held by pointer), the last one's going deletes it, and `shutdownCallbacks` deletes it
  with the panels' own callback and forgets every watch; nothing is made once on_quit has begun. A panel's watch goes
  with it in `unregisterController`. The watch tables are made once and never destroyed, as the focus pushes are.
- **The bound callback**: items added, reordered, removed, modified and replaced, selection and focus. An event on a
  watched playlist that isn't the active one (the active one's are the panels' own callback's, so none is heard
  twice) is noted flagged bound in the one accumulator (`g_changes`), so a turn's events keep their order when a
  watched playlist becomes active; its selection and focus changes go to every panel, marked bound, through
  `dispatchToControllers`' flush-first fan-out. Only reads inside, as the SDK asks (`playlist.h`,
  `playlist_callback`). Renames aren't subscribed: what one refreshes is the band, which is W7's, so W7 adds the flag
  with it.
- **Selection and focus carry the playlist**: `-handleSelectionChangedInPlaylist:bound:` and
  `-handleFocusChanged:to:inPlaylist:bound:`. The panels' own callback's pass the active playlist's ref only while the
  bound callback exists (no call is made otherwise), the bound callback's their playlist. Who takes one is
  `PlaylistViewportSession::takesChangeIn(ref, bound)`: a panel that follows the active playlist takes every one of its
  own callback's, as always, and none of the bound callback's; a bound panel takes either only in the playlist it shows.
  After that check the Active branch is the old handler line for line, `h_focus` included; a bound panel's focus echo
  looks in the playlist the change is in (D208).
- **Marks**: `flushMarkCounts` (`PlaylistChangeFlush.h`): `h_added`, `h_removed`, `h_reordered` and `h_modified` from
  the panels' own callback's notes, as before, and the new point `b_edits` from the bound callback's, of any kind,
  once a flush with the count in `a`. `PlaylistChanges::boundRemovals`, so a bound panel's refresh of its own playlist's
  removal runs with implicit animations off, as an Active panel's does (the Active condition is unchanged).
- **Tooling, same commit**: the probe counts `b_edits` in `g_flushMarks` (what an edits step waits for) and
  `g_perturbations`; `probe_report.py` in `FLUSH_MARKS` and `PERTURBING`. The W2 bound edits fixture's flushes are now
  `b_edits`, as a W4 build marks a bound list's, and `probe_report_check.py` holds that the step's flush is found by
  `b_edits` alone. `OPEN_PATH_PROBE.md`: the bound edits' flush, Perturbed and the shots' `perturbed`.
- **Tests**: `PlaylistChangeFlushTests`: the mark counts (the active playlist's notes as before with no `b_edits`, a
  bound replace as `b_edits` 2 and no `h_*`, every bound kind, both callbacks in one flush) and `boundRemovals`.
  `FakePlaylistHost` gains `watched`: a watched playlist's item, selection and focus events while another is active
  are queued bound with their playlist, `pumpHeard` hands every event on with where it was heard, `pump` leaves the
  bound ones out, `hostEventIn` fires a selection or focus event in a playlist; `PlaylistHostTests` "bound events".
  The viewport rig delivers through `pumpHeard`, with the panels' own callback's ref only while something is watched,
  and its panels act on a selection or focus change only when their session takes it, as the controller does; the
  watched set moved from the rig to the fake host. New `tableBoundRouting`: B's changes reach only the bound panel on
  B and A's only the panel on A; B made active, both panels on B take its changes; nothing watched, every Active panel
  as before; flush first for a bound change queued before a bound edit; a removal that takes B's focus. Each new check
  was seen to fail with its piece taken out (the take rule three ways, `b_edits`, `boundRemovals`, the fake's bound
  events, `pump` leaving them out, the rig's ref, the report's `FLUSH_MARKS`).
- **Classic**: nothing calls `setWatched` until W5, so there is no bound callback, no extra SDK call on a selection or
  focus change, no `b_edits`, and the h_* marks count what they counted.
- **Checked**: `build.sh` 67 suites, the probe build, `nm` on the normal binary 0 `spl_probe`, benchmark checksum
  4419639474 (unchanged: the model isn't touched), `probe_sandbox.sh --self-test` 2340 passed.

## 2026-11-16: two bound panels in the routing tables (W4 fix)

From W4's review. Every bound selection and focus change goes to every panel (`dispatchToControllers`), so in a bound
panel the playlist comparison in `PlaylistViewportSession::takesChangeIn` is all that keeps another bound playlist's
change out. Every bound table had one target, so no bound change ever reached a bound panel on another playlist: taking
every bound change (`return bound || (ref && ref == m_current)`) passed every suite. With two bound panels (W5's exit
layout) that would put the other playlist's focus row in a panel, with a scroll for a change from outside. Code
unchanged: the comparison was right, untested. Untested in the host: nothing was launched.

- **Tests**: `tableBoundRouting` "two bound panels, B's and C's each reach only their own": panels on B and C, A active,
  B and C watched. B's selection and focus reach only the panel on B, C's only the panel on C; one turn with each
  playlist's focus reaches each panel once; C made active, B's bound focus reaches only the panel on B and C's reaches
  both panels on C. Seen to fail with that mutation (5 checks, all in the new table).

## 2026-11-16: jl_bind=guid shows that playlist (W5)

p7-design W5 (D205, D206, D220, K1, K6). A layout line `simplaylist jl_bind=guid:{…}` makes a bound panel: it shows that
playlist whichever one is active, and selection, focus, edits, drags, ⌘Z, Q and its own commands act on it. Batch A2's
seam (W3) and callback (W4) were inert until this; nothing here creates a playlist, sets a property, installs a lock or
writes a `jl.browsing` key. Untested in the host: nothing was launched; the probe verdicts are the orchestrator's.

- **The parse**: `PanelHostParams::bindRef`, the playlist a guid bind names, set exactly when `bind` is Guid
  (`guidBindRef`, which the Guid/Unknown decision now goes through). K1's outcome (the host keeps the braces) leaves the
  bare `guid:8-4-4-4-12` Unknown, with a test. `describe` is unchanged: no GUID reaches the probe's notes.
- **The target**: `Integration/PanelTargets.h`'s `GuidTarget`, the ref while the host has it, otherwise none, asked of the
  host at each resolve (no cache, so a removal shows at the next open, switch or set change). SDK-free over
  `PlaylistHost`, so the session's table drives the real class. The controller makes one in `-bindTarget` for a Guid bind
  and sets it on the session before the first open; the role binds stay Active until W14. Unknown follows the active
  playlist and prints one console line at the panel's making, the typed value cut at 64 bytes on a character's start. The
  commands get a target block (the session's `target()`) only with a target, so an Active panel's are built as before.
- **`-resolvePanelPlaylist:`** replaces `-resolveActivePlaylist:`: a panel that follows the active playlist runs the old
  body line for line; a bound one passes while its target is the playlist on screen, with the host's number for it. Its
  callers: the row provider's art and decoration gate, the style preview's pin through edits, the context menu's tracks.
- **The row provider's text**: `textPlaylist`, a block from the controller for a bound panel (the host's number for the
  playlist on screen); nil for every other panel, which keeps `get_active_playlist()`, the old expression, for the column
  values and the Rows text.
- **The callbacks**: `SimPlaylistPanelSide::showing` tells `setWatched` what a bound panel shows, none included, so the
  bound callback (W4) exists while one shows a playlist. The panel side now holds its controller (unretained) as the key.
- **Focus Playing Now**: a bound panel offers it only while the playing playlist is the one it shows
  (`-contextMenuMayFocusPlayingIn:`, checked again at the click), centres there and never calls `set_active_playlist`.
  An Active panel's menu and click are as before.
- **The background builder**: "shown" is the active playlist or one a bound panel shows
  (`SimPlaylistCallbackManager::isWatched`), as that panel's own detection saves it.
- **D220**: `-[PlaylistCommands dragIndicesNameActivePlaylist]` (YES with no target; with one, only while the playlist on
  screen is active) goes through `buildDragSource` to the new
  `+dragDataWithSourcePlaylist:sourceRef:indices:paths:archivesIndices:`, which archives `indices` as an empty array, the key
  and every other key kept. The four-argument form is the YES case, byte for byte. In-process drops read the capture, so
  they're unchanged.
- **Probe and report (K6)**: two bound steps before put_back. `drag_bound` begins and ends a drag of B's rows 0-4 with no
  session (`-probeBeginDrag:`), unarchives and validates its internal data as a drop does, and records `drag_indices`,
  `drag_source`, `drag_ref`, `drag_paths` and `drag_active` on its `# bound_step`; then it makes the 10k fixture active.
  `drag_bound_active` does the same through A. The bound verdict gains "A drag from the 50k fixture's panel, S active,
  archives no indices but its source and ref; one from the 10k fixture's, its playlist active, its indices (D220)". The
  mixed verdict's Properties check is W6's: `UNGATED_CHECKS` shows its row as "fail, not gated yet" and leaves it out of
  the verdict, the driver's exit and the Flags. Fixtures (boundok, mixedok, 13 steps) and the self-test's fake have the
  drag steps; `probe_report_check.py` has a failing case for each condition of the drag check and holds the ungated row.
- **Tests**: `PanelHostParamsTests` (bindRef for each form, none for Active, roles, Unknown, a bare GUID, no key; describe
  unchanged). `PlaylistViewportSessionTests` "bound: a GuidTarget, its playlist removed" (the real class: B on screen
  with A active, then an empty list, no activeOpened, and K9 after). `PlaylistCommandsTests`: D220's rule; drops into a
  bound panel off the active playlist (paths, URLs, locations, a copy from the Active panel), and none while the rows
  aren't the target's; M5's Move between two bound panels with a third playlist active, with both undo points.
  `SimPlaylistDropPayloadTests`: the writer with `archivesIndices:NO` (four keys, indices empty, the rest kept; YES
  archives byte for byte as today) and the reader (validates, reads as Paths, plorg's and the queue manager's contract).
- **Classic**: a panel with no jl_bind or `jl_bind=active` gets no target, registers no bound callback and runs today's
  code: the same commands initializer argument (nil), the same resolver body, the same text expression, the same drag
  payload, the same Focus Playing Now. The builder's extra check is a lookup in an empty map.
- **Left for W6**: bound panels still call `set_playlist_selection_tracking` (at load and on a new track) and set no
  selection of their own (K10, D209).
- **Checked**: `build.sh --regenerate` 67 suites PASS (`probe_report_check` 1501 checks), the probe build, `nm` on the
  normal binary 0 `spl_probe`, benchmark checksum 4419639474 (the model isn't touched), `probe_sandbox.sh --self-test`
  2340 passed, 0 failed. Each new unit check seen to fail with its piece taken out, in a scratch copy: bindRef never set,
  the D220 rule always YES, `archivesIndices` ignored, GuidTarget ignoring a removal, the commands ignoring the target;
  and the report's drag check and `UNGATED_CHECKS`.

## 2026-11-16: Selection Properties follow a bound panel (W6)

p7-design W6 (3.4, D209, K10, K6). Until this a bound panel told its selection holder to track the active playlist's
selection at its load and at every new track, like any panel, and never set its own, so Selection Properties showed the
active playlist's selection while the user selected in a bound panel. Untested in the host: nothing was launched; the
mixed verdict and the new-track case are the orchestrator's.

- **The rule** (`Core/SelectionHolderPolicy.h`, SDK-free): at five moments (load, a panel on the active playlist opening
  another, a new track, the view becoming first responder, the panel's own selection changing) and a scene (bound or not,
  its view first responder, a bound panel exists, a bound panel's view is first responder) the holder hears nothing,
  `set_playlist_selection_tracking` or `set_selection` with the panel's own selected tracks. A bound panel never tracks
  (K10, at load and at a new track included) and sets its tracks as its view becomes first responder, then on a change of
  its selection or a new track while it is first responder. A panel on the active playlist tracks at load, switch and new
  track as before, except while a bound panel's view is first responder; and, since a set on any holder ends tracking
  (ui.h), it takes tracking back as its view becomes first responder while a bound panel exists.
- **The view**: `-playlistViewDidBecomeFirstResponder:`, the delegate's fifteenth method, sent from `-becomeFirstResponder`
  once each time it accepts. `@required`, not optional as 3.4 says: VIEW_BOUNDARY.md's "required means required" (every
  delegate turns `-Wprotocol` into an error) is the code's rule. The view stays SDK-free.
- **The panel side**: `followSelection(moment)` reads the scene and runs the rule with itself as the holder
  (`trackPlaylistSelection`, the old `refreshSelectionTracking` body; `setOwnSelection`, the playlist on screen's selected
  tracks while it is the panel's target, an empty selection included, nothing when it shows no playlist). The bound panels'
  sides are in a main-thread list (`bind` adds a panel whose session has a target, `detach` takes it out); with the list
  empty the scene is all false and no view is read. Moments: `-loadView` (Loaded), `activeOpened` (ActiveOpened),
  `-handlePlaybackNewTrack` (NewTrack), the new delegate method (BecameFirstResponder, guarded, as it runs inside AppKit's
  `-makeFirstResponder:`), `-handleSelectionChangedInPlaylist:bound:` and `editFinished` (SelectionChanged: an edit can
  change which tracks are selected).
- **Beyond D209's text**: D209 names only the per-track reclaim as skipped while a bound view is first responder. The
  rule skips the load and switch reclaims too: a switch made with a bound panel's view still first responder (a menu
  command, the core's playlist picker) would otherwise move Properties to the active playlist while focus stays in the
  bound panel, the bug the per-track skip exists for. A bound panel's new-track set is its reclaim. No bound panel, no
  difference.
- **Report (K6)**: the mixed verdict's "Properties follow first responder (W6)" gates now: `UNGATED_CHECKS` is empty, kept
  with its "fail, not gated yet" mark for a later step's check. `probe_report_check.py` runs the Properties cases through
  the verdict, checks the failing row reads FAIL and is flagged, and still checks the ungated mark with the check put back
  in the list for one report. The probe's `focus_*` steps are W2's, unchanged.
- **Tests**: `SelectionHolderPolicyTests` (new suite): a table of moments and scenes over a fake holder with K10's
  new-track rows, every scene with no bound panel against today's calls, every bound scene for no tracking and nothing
  while not first responder but at becoming it, and two panels through focus changes and new tracks against a fake
  Properties where a set ends tracking. `SimPlaylistViewKeyTests`: `-becomeFirstResponder` by hand tells the delegate
  once, a resign nothing, again once more, and with no delegate it accepts. Seen to fail, in scratch copies: the bound
  new track tracking (23 failures), a bound set while not first responder (10), the Active new track ignoring a bound
  first responder (6), no reclaim at first responder (5), a reclaim with no bound panel (3), a bound panel tracking at
  load (9), no set at first responder (8), and the view without its delegate call (4).
- **Classic**: with no bound panel the list is empty, the scene is all false, and the calls are today's: tracking at load,
  switch and new track, nothing at first responder or on a selection change or edit. The new delegate method then does
  nothing.
- **Checked**: `build.sh --regenerate` 68 suites PASS (the new one; `probe_report_check` 1503 checks), the probe build,
  `nm` on the normal binary 0 `spl_probe`, `probe_sandbox.sh --self-test` 2340 passed, 0 failed. No benchmark: the model
  and the session's model path aren't touched.

## 2026-11-17: Selection Properties follow Cmd+Z in a bound panel (W6 fix)

Found while checking the review's finding that nothing tested D209's "after its own selection changes" half. W6 sets a
bound panel's tracks again from `-handleSelectionChangedInPlaylist:bound:` and `editFinished`. Cmd+Z reaches neither in a
grouped list: `playlist_undo_restore` is a clear, then the point's tracks added at 0 (M4), which the session can't build on
(replaceAll, `RefreshPlan::Redetect`), so the list opens again and the panel reads the point's selection in `landed()`.
Whether the host also fires a selection event for it isn't measured (the fake fires none). So with the panel first
responder, Properties kept the tracks selected before the undo while the panel showed the point's.

- **Fix**: `SimPlaylistPanelSide::landed()` ends with `followSelection(SelectionChanged)`, as `editFinished` does. A bound
  panel whose view is first responder sets its tracks; every other panel hears nothing (SelectionChanged is None for a
  panel on the active playlist, and with no bound panel the scene is all false and no view is read). The timers in
  `landed()` stay where they were, the call after them.
- **Test**: `PlaylistViewportSessionTests` "bound: an undo in B opens it again and lands, with no editFinished" pins what
  the fix rests on: one open, one landing, no `edit` in the log. Seen to fail in a scratch copy with the facts inverted.
- **Classic**: unchanged by construction, as above. Untested in the host: nothing was launched; the mixed verdict's
  undo_bound check (next commit) is what shows it.

## 2026-11-17: the mixed verdict checks Properties after the bound panel's own selection changes (W6 review)

The review's finding: D209's second half (a bound panel sets its tracks again after its own selection changes, while its
view is first responder) had no check. The mixed verdict read Properties only at `focus_bound` and `focus_active`, which
measure the set at becoming first responder, and `select_bound` clicked through `mouseDown:` without the first responder
change the app's `-[NSWindow sendEvent:]` makes first. So deleting the set in `-handleSelectionChangedInPlaylist:bound:`
or in `editFinished` passed every gate. Probe and scripts only; the normal build doesn't compile any of it.

- **The probe**: `select_bound` makes B first responder before its click, as the app does, and records `pre_sel` and
  `pre_selection` (B's selected count and Properties' count then). The set at becoming first responder has what B held
  before the click; the clicked 5 reach Properties only through the selection change that follows. In bound-pair B is the
  50k fixture's panel and nothing else moves: undo_bound still makes A first responder and focus_bound B. In bound-mixed
  A stays first responder through queue_bound, as undo_bound made it before; focus_bound is as it was.
- **The verdict**: two checks in `mixed`. "Properties follow a click in the bound panel, its view first responder (W6)":
  at `select_bound` the panel's `sel` and Properties' `selection` are 5 and `pre_selection` was another count. "Properties
  follow the selection Cmd+Z puts back in the bound panel (W6)": with Properties at the clicked 5 before it, `undo_bound`'s
  `selection` equals the panel's `sel`, which isn't 5 (the undo point's, from edit_bound, before the click). That one needs
  the previous commit: in a grouped list Cmd+Z reaches the panel through a reopen, not `editFinished`. Either check reads
  "tells nothing" (and fails) when the counts can't tell, as the focus check does: a fixture saved with 5 selected would.
- **Tests**: `probe_report_check.py` (1514 checks): mixedok has the new fields and passes; a failing case for each condition
  of both checks, and the pre-A1 case now fails the click check too. boundok's select_bound line has the new fields. The
  self-test's fake writes them.
- **For the orchestrator**: the mixed verdict at the batch tip now covers the click path in the app's order. Before this
  commit's archive, the click check fails (no `pre_selection` at `select_bound`).

## 2026-11-17: an Active panel takes Properties back on first responder (W6f)

A2's gate failure (D245): in bound-mixed, at `focus_active` Properties kept the bound panel's 5 after the Active panel's
view became first responder, where the Active playlist's 3 was due. The first-responder path is wired (the view's
`-becomeFirstResponder` calls the delegate, the policy answers Track for a panel on the active playlist while a bound
panel exists, and no skip rule applies at that moment) and the probe reads a settled step (over 1.1 s after the change),
so neither the wiring nor the probe's timing is the cause. The core is: it doesn't do what ui.h says.

- **What the core does** (foobar2000 2.26, the arm64 slice of the installed app, read with `otool -tV`; the holder's
  vtable is found through its RTTI name `N12_GLOBAL__N_124ui_selection_holder_implE`; nothing was launched). One stored
  selection. Each holder has a tracking flag, clear when `acquire()` makes it. `set_playlist_selection_tracking()` on a
  holder whose flag is clear sets it, counts it, and stores the active playlist's selected tracks at once; on a holder
  whose flag is set it returns at once and stores nothing. `set_selection` and `set_selection_ex` store what they get and
  clear no holder's flag, so "tracking ends when a set method is called on any holder" doesn't happen. A flag goes only
  with its holder's last release. The core also has its own playlist callback (items added, reordered, removed, selection
  changed, replaced, and a switch) that posts a refresh of the stored selection while any holder tracks. Corrected in the
  W6f review entry below: that callback hears the active playlist only, not any playlist.
- **So**: the Active panel's holder has tracked since its load. W6's take-back at first responder called
  `set_playlist_selection_tracking()` on that same holder: it returned at once, and Properties kept what the bound panel
  had set. The run shows it twice: `focus_active` (5, not 3), and `focus_bound`'s `pre_selection` (0), read after the
  Active panel became first responder there too, where 3 was due.
- **Fix**: the take-back goes to a holder acquired then (`SelectionHolderCall::TrackAnew`,
  `SimPlaylistPanelSide::trackPlaylistSelectionAnew`): acquire, `set_playlist_selection_tracking()` on the new holder
  (flag clear, so it stores the active playlist's selection at once), then the new one takes the old one's place, which
  releases the old one after the call, so a holder is held throughout and the core never posts its clear. Only at
  first responder and only while a bound panel exists, as before; with no bound panel the policy still answers nothing
  there, and load, switch and new track stay Track on the panel's own holder, today's calls.
- **Tests**: `SelectionHolderPolicyTests` (81 checks): the take-back row reads "track anew", also with the window still
  holding the bound view as first responder (inside `-becomeFirstResponder`, AppKit hasn't moved it yet); the two-panel
  run now goes against a fake core that keeps flags as the core does (a second call on a flagged holder stores nothing, a
  set clears no flag), with a second round of focus changes, which needs a second new holder. With the policy's old
  answer (Track) in a scratch copy: 9 failures, the two rows and the run's checks from P's first take-back on.
- **The core's posted refresh** (this bullet first called it unsettled, on a misreading of the run; the W6f review entry
  below has the corrected reading and the fix): the refresh runs on the active playlist's events only. `focus_bound`'s 0
  comes from a selection change in the 10k fixture, which isn't active, so it doesn't show the refresh failing to run.
  A2's own data shows it running on the active playlist: `select_active` stored S's 3 in bound-mixed and 0 in bound-pair,
  where no holder tracks, and `put_back`'s switch stored 1 against 5.
- **Classic**: unchanged. The new call never happens without a bound panel. Untested in the host: nothing was launched;
  the bound-mixed run at the run's tip is the check.

## 2026-11-17: census allowances for the trials' own fixture focus (W6f)

A2's gates (D245): the census read `changed: markers:fixture on 1 playlist` in the estimated run's first launch and in
bound-pair, nowhere else in 40 launches. Both trials click in a probe fixture, which moves its focus, and the host saves
the focus marker at quit; the bound steps' put_back sets a fixture's focus back only where it had one at bound_start
(bound-mixed came out untouched, as its Cmd+Z put the 10k fixture's focus back). Probe and scripts only.

- **Scope**: `census_host_deltas.txt`'s first word may now name a scope beside the trial kinds (`CENSUS_SCOPES` in
  `probe_report.py`, read by `census_kinds`): `panels_bound`, a panels trial with `bound_steps` 1. A plain `panels` line
  would have allowed it on the typed, chrome and tabs runs too, which click in no fixture.
- **Lines**: `estimated markers:fixture` and `panels_bound markers:fixture`, each with why. `markers:user` stays a failure
  on both, as everywhere; so do a fixture's content and the rest.
- **Tests**: `probe_report_check.py` (1526 checks): the repo's file holds the five lines; on censusok given an estimated
  plan, a bound panels plan, a plain panels plan and `bound_steps` 0: a fixture's markers pass only on the first two, a
  user playlist's fail on both (alone and beside an allowed fixture's), a fixture's content fails on the bound plan, and
  `census_kinds` for five plans. With the scope taken out in a scratch copy: 2 failures.
- **Docs**: OPEN_PATH_PROBE.md, "Census".

## 2026-11-17: the mixed verdict checks Properties after an edit in the bound panel (W6f)

A2's recheck left one D209 path with no gate: a bound panel whose view is first responder sets its tracks again after an
edit of its own playlist (`SimPlaylistPanelSide::editFinished`). A Delete in a bound panel needs it unless the host sends
a selection change for a removal, which isn't measured: without it Properties could keep the removed tracks. Probe and
scripts only.

- **No new step**: a 14th would shift the step list, the self-test fake's slices and both fixtures. `edit_bound` does it:
  it makes A first responder first (`pre_sel`, `pre_selection` then), then takes its undo point and adds the 10k fixture's
  first track at the top as before, now selected. A's selection grows by one through an edit the session builds on, so
  what moves Properties from `pre_selection` to A's new count is the set after the edit. Every later step is unchanged:
  Cmd+Z still takes the edit back (and its selection, the undo point's), put_back still has nothing to take out, the drags
  take rows 0-4 by index, and focus_bound selects rows 0-4 with the whole list affected. In bound-mixed A stays first
  responder from `edit_bound` on, so `select_bound` no longer changes the first responder there (the click check holds:
  `pre_selection` isn't the clicked 5).
- **The check** (mixed verdict): "Properties follow an edit of the bound panel's own playlist, its view first responder
  (W6)": at `edit_bound` A's `sel` is `pre_sel` + 1, `selection` equals it, and `pre_selection` was another count. Whether
  the host also sends a selection change for a track added selected isn't measured; either way it's the panel's set after
  the edit that Properties shows. A probe from before this commit has no `pre_sel` there and fails it, so the gate needs
  this commit's archive.
- **Free evidence for the open question** (the previous entries): with A first responder from `edit_bound` on,
  `select_active`'s `selection` in both layouts says whether the core's posted refresh puts the active playlist's
  selection over a bound panel's set: A's count there (1 with the fixture's usual empty selection) means no, S's 3 means
  yes. No check reads it. (From the W6f review on, a check does, and A2's data had already answered: yes. See the two
  entries below.)
- **Legend** (W6f item 4): the Bound panels legend now says `pre_sel` and `pre_selection` appear at `edit_bound` and
  `select_bound` in both layouts, and at bound-mixed's `focus_bound`.
- **Tests**: `probe_report_check.py` (1536 checks): boundok and mixedok carry the step's new fields (A's 1 through
  `select_active`, and in bound-pair `select_bound`); mixedok passes; a failing case for each condition (Properties left
  at 0 or showing 3, A's selection not grown or grown by two, Properties already at the count or unread, no `pre_*` at
  `edit_bound`, the step not driven), and the probe-before-the-poll case now fails three checks. The self-test's fake
  writes the fields. Docs: OPEN_PATH_PROBE.md, the step table, the fields and the mixed verdict.

## 2026-11-17: a panel on the active playlist lets go of tracking when a bound panel sets (W6f review)

The review's finding: the W6f entry above read A2's data wrongly, and called the core's posted refresh unsettled. It runs,
on the active playlist's events. Since a panel on the active playlist holds a tracking holder for its whole life (its
original one, then the one W6f's take-back acquires), any selection, edit or switch in the active playlist put the
active playlist's selection over a bound panel's set while the bound view was first responder, against D209 ("Properties
would show the active playlist's selection while the user selects elsewhere"). The bound panel never hears those
changes, so it can't set its tracks again. Nothing gated it.

- **The corrected reading** (the same arm64 slice, `otool -tV`; nothing launched). The callback is a
  `playlist_callback_single_static`, so it hears the active playlist only, with flags `0x51b`: items added, reordered,
  removed, a selection change, items replaced, and a playlist switch. Each posts one refresh (one pending at a time), and
  only while some holder tracks the selection or the playlist. When it runs, the refresh checks the counts again: it
  stores the active playlist's selected tracks while a holder tracks the selection, and does nothing when none does.
  A holder's last release takes its flag off the count. When the core's last holder goes, it posts its clear. This
  matches all of A2's data: `select_active` stored S's 3 in bound-mixed and 0 in bound-pair (no Active panel, so no
  holder tracks); `put_back`'s switch stored 1 against 5; `focus_bound`'s selection change in the 10k fixture, which isn't
  active, stored nothing (0).
- **Fix**: after a bound panel's set (`SimPlaylistPanelSide::setOwnSelection`), every panel on the active playlist hears
  `SelectionMoment::BoundPanelSet`, and the policy answers `LetGo`. `letGoOfTracking` acquires a holder, puts it in place
  of the panel's tracking one and lets the old one go, so the tracking count falls to 0 (only SimPlaylist's holders
  track in the sandbox: bound-pair's 0 shows that). Some holder is held throughout, so the core never posts its clear.
  A refresh already pending finds no tracking holder and does nothing. Tracking comes back as before. At the panel's own
  first responder, `TrackAnew` stores the active playlist's selection at once. With no bound view first responder, a
  load, a switch or a new track makes a `Track` on the holder it let go to, which has no flag, so this time the call
  takes tracking back (D209's per-track reclaim). Before, that call did nothing on this core. The side keeps `m_tracks`,
  so a set that finds nothing tracking acquires nothing. The panels on the active playlist go in a second list next to
  the bound ones. Only a bound panel's set reads it.
- **Tests**: `SelectionHolderPolicyTests` (107 checks). Table rows: "let go" at `BoundPanelSet` in the three scenes an
  Active panel can be in then (inside a bound view's `-becomeFirstResponder` the window still holds the previous first
  responder), nothing for a bound panel, and nothing with no bound panel (in the no-bound sweep). The fake core now
  keeps the refresh (`activeChanged`: while a holder's flag is set, the active playlist's selection is stored again) and
  the flag going with the release. The two-panel run checks that Properties stays B's after a selection, a selection
  change and a switch in the active playlist while B is first responder. It checks that P lets go at each of B's sets,
  and that a new track with neither view first responder takes tracking back on P's own holder. With the policy
  answering nothing at `BoundPanelSet` in a scratch copy: 16 failures, among them each "leaves it B's" check after a
  change in the active playlist.
- **Classic**: unchanged. Only a bound panel's set tells anyone, and with no bound panel the policy answers nothing at
  `BoundPanelSet`. The new list and `m_tracks` are written in classic and never read. Untested in the host: nothing was
  launched. The mixed verdict's new check (next commit) is the gate, on the bound-mixed run at the run's tip.
- **Not covered**: another component's tracking holder, outside SimPlaylist, would keep the core refreshing. No component
  in this repo tracks. The sandbox shows none (bound-pair's 0).

## 2026-11-17: the mixed verdict checks Properties through a selection in the active playlist (W6f review)

The previous entry's fix needs a gate. `select_active` already does the case: the bound panel is first responder from
`edit_bound` on, and S's rows 0-2 are selected through the host. No step, field or fixture changes. Probe and scripts only.

- **The check** (mixed verdict): "Properties keep the bound panel's tracks through a selection in the active playlist, its
  view first responder (W6)". At `select_active` the Active panel's `sel` is 3, A's is another count, and `selection`
  equals A's. It rests on `edit_bound` having made A first responder (driven, with its `pre_sel`). A probe from before
  W6f didn't do that, so it reads "tells nothing" and fails, as the edit check does. The other caveats are S's rows not
  in the Active panel, A holding as many, and A's count unread. On A2's bound-mixed data, a pre-W6f probe, it reads
  that caveat with Properties at 3. On a W6f probe without the let-go it would read 3 where A's 1 is due.
- **Tests**: `probe_report_check.py` (1544 checks). mixedok passes as it was, since its `select_active` line already has
  A's 1, as does the self-test's fake. The new failing cases: Properties at S's 3 (the only failing check then), at 0, or
  unread; S's rows not in the Active panel; A at 3 too; A's count unread; the step not driven. The cases with no
  `pre_sel` at `edit_bound` and with `edit_bound` not driven now fail this check too.
- **Docs**: OPEN_PATH_PROBE.md, the mixed verdict.
- **For the orchestrator**: this check needs a probe from 5ce91b1a on (A first responder at `edit_bound`) and the fix.
  Bound-mixed at the run's tip gates both.
- **Left open by the fix** (not measured, no step covers it): if the last bound panel goes while a panel on the active
  playlist stays (it had let go), that panel takes tracking back only at the next switch, new track or load. With no
  bound panel, its first responder answers nothing, as in classic. Until then Properties keeps the bound panel's last
  tracks. Before the fix, the next change in the active playlist refreshed it. Whether the host ever closes one panel
  and keeps another (rather than rebuilding the layout) isn't known here. Telling the panels from `detach()` would add a
  host call on the way out, so it waits for a decision.

## 2026-11-17: the art queue says how many loads go out; a mount census (G1)

Commit 1 of `code-reviews/2026-11-05-v2/grid-art-design.md` (D242), no change in behaviour, and K19 of the phase 7 design
(D241). Commit 2 (G2) sets the slots to eight, overscan held to four.

- **The slots** (`Core/ArtRequestQueue.h`): `ArtLoadSlots {total, background}` and `kArtLoadSlots{4, 4}`. `popNext(slots)`
  starts nothing once `total` loads are out, a key in view in any free slot, and a key near the view only while
  `backgroundCount()` is under `background`. Background is a started load whose key no panel wants in view: overscan, or a
  key that left the view while its load ran, asked again at each pump. `firstWanted` takes the tier, so the queue can ask
  for a key in view first and for overscan only when the slots allow it; `popNextRead` and the no-argument `popNext` ask
  both tiers in the same order as before. `AlbumArtCache`'s `pumpLoads` is `while (next = popNext(slots)) startLoad`, and
  the load queue's width is `slots.total`; `kMaxRunningLoads` is gone. At `{4, 4}` background can't reach 4 before total
  does, so the starts are today's: `popNext()` while fewer than four are out.
- **Probe only:** an `art_host` span around the host's part of `askHostForArt` (the fetch, `a = 0`; the check of the track
  after a not-found, `a = 1`), inside `art_mgr`, `art_mgr_over` or `art_recheck` on the same thread; a plan field
  `art_slots` (`{"loads": n, "background": m}`, 1 <= m <= n <= 16, applied at the plan's start as `art_fault` is, with the
  queue's width set to it; `# art_slots` or `# art_slots_error`); `probe_report.py`'s line of the host's part against the
  rest by host calls in flight, the slots that ran, and `art_host` paired per thread; `measure_open_path.sh --art-slots`
  (with `--matrix` or `--styles`, every launch's plan) and `--styles --no-art-store` (each styles launch's copy loses the
  store). `--styles` refused `--no-art-store` before.
- **Tests:** `ArtRequestQueueTests` 241 checks (190 before; the old blocks as they were). In view first at 8; overscan only
  while fewer than 4 are background; a key that leaves the view counts as background (eight new keys start in order as the
  old eight finish, and with a view of two the slots that come free stay empty while four or more old loads run, then go to
  overscan); overscan alone leaves room; two panels share eight by rank, one load per cover. `{4, 4}` against today's loop:
  60 seeded random runs of wants, answers, drops and closes, 1,691 starts (702 overscan), all four slots full at 2,855
  pumps, no difference. The fake fetcher replays p6-c-styles-2's 10k `grid-m` (the 11 loads in view in start order, their
  measured durations, the reads' misses at 154.688 and 175.954 ms, and the step's 16 overscan keys at its one measured
  overscan fetch, 810.9 ms): last cover in view at 3,676 ms at `{4, 4}` and 2,202 ms at `{8, 4}`, as the design's replay.
  At every pump in that and 40 random views at six widths: never more than total out, no overscan start with background
  full (counted by the test, not by the queue), no key in view waiting with a slot free, and the queue's background equal
  to the overscan running. Negative controls in scratch: without the background check 10 checks fail (the fake fetcher's
  overscan count among them); with `total` off by one, 16 (the `{4, 4}` comparison parts in 45 of 60 seeds, the replay
  reads 3,139 ms); with background never counted, 14. `probe_report_check.py` 1556 checks (1544 before): `art_host`
  pairing, each load's parts and in-flight count by hand, the line, a launch from before G1 with none, the slots line and a
  refused `art_slots` flagged.
- **The mount census (K19):** `probe_sandbox.sh launch` lists the music share's smbfs mounts into `mounts-before.txt`, and
  `wait` lists them again once the process has gone (and after a kill on a timeout, and at a containment stop), into
  `mounts-after.txt` and `mounts.status` (`same`, `new:<point>`, `unknown`). A line is the point and the share's path; the
  host and the user stay inside awk. Nothing unmounts. `measure_open_path.sh` writes `mounts=` into `measure.done` and onto
  the launch's line when it isn't `same`, `capture_refshots.sh` a new one onto its line; the report counts it and flags each
  new one. K19's rule for `ALLOWED_COMPONENTS` (none joins while `git grep -E 'NSHomeDirectory|Library/foobar2000'` finds
  anything in its source) is a comment beside the list and a line in OPEN_PATH_PROBE.md; the seven of this repo on it are
  clean today, and the two others have no source here. Found on the way, read-only on this machine: the share's two mounts
  (D241) reach it under two different names for the host, so matching by host and share missed the second one. The census matches by the share's path alone (case aside), and lists both today. Self-test cases
  in "the mount census (K19)" and "measure_open_path.sh: the mount census (K19)": a stub `mount` swaps the machine's smbfs
  lines for fake ones, so no self-test run reads a real share; no host or user in any file or line; a duplicate under
  another host name flagged, another share's new mount not; the share mounted by the launch; a hang; `mount` failing
  before the launch (the launch goes on, `unknown`); the flag on measure's and a capture's line, and in the report. Also
  `--art-slots` refusals, plans and the styles dry run. Self-test 2438 passed, 0 failed; `compare_shots.sh --self-test`
  94 passed.
- **Classic:** the same starts, the same images, the same pixels. Untested in the host: nothing was launched. The shots,
  primed and smoke at the run's tip are the gate. `check_list_paths.sh` (by hand since Y16) fails on three files phase 7's
  binding changed, none of them G1's.

## 2026-11-17: eight cover loads at once, overscan held to four (G2)

Commit 2 of `code-reviews/2026-11-05-v2/grid-art-design.md` (D242), on G1's mechanism. `kArtLoadSlots` goes from `{4, 4}`
to `{8, 4}`: up to 8 cover loads out at once; overscan starts only once everything in view has started, as before, and
only while fewer than 4 of the loads out are background (overscan, or a key that left the view while its load ran). A key in
view takes any free slot. (Corrected in BC-F: this entry first said "of those no more than 4 background", but the 4 gates
overscan and caps nothing else; a load whose key left the view keeps its slot to its end, D64, so all 8 can be
background.) Only timing changes: the plan, the keys, the fetch, `artEncode`, `artDecode`, the store, the negatives, the abort
and quit rules, D64 (a started load runs to its end) and Grid's 48 MiB and the 128 MB / 4,096 budget are as they were, so
List, Rows and Grid draw the same pixels once their art is in.

- **Why 8:** per-fetch host time measured flat up to 5 in flight (G1's design, section 2: 5,355 fetches at 4); a replay of
  the measured fetches halves the waves of a cold Grid view (11 covers in 2 waves instead of 3, 7 in 1). Predicted, not
  measured: 10k cold `grid-m` 3.7-4.1 s to 2.2-2.7 s, 50k 1.0 s to 0.8-0.9 s. `ArtRequestQueueTests`' fake fetcher on
  p6-c-styles-2's step: 3,676 ms at `{4, 4}`, 2,202 ms at `{8, 4}`.
- **Overscan and a new view:** overscan never holds more than 4 slots, so a switch or a scroll while only overscan runs has
  at least 4 free. That settles the choice the 2026-11-06 entry left open ("No slot is kept back for keys in view"). After a
  far flick up to 8 loads for the view that was left can still fill every slot for up to one fetch, as 4 could before.
- **Quit:** up to 9 threads in the host at once (8 loads plus 1 recheck) where there were 5. The gate, the aborts off main
  and on_quit's 1 s wait are unchanged.
- **Memory:** a load holds the source bytes and a full-size decode while it renders; up to 8 at once instead of 4. Cover
  files beside a track (file:// only) are read whole up to 128 MiB, so the worst case is 1 GiB across 8 workers, 512 MiB
  before. Held images stay within the unchanged budget.
- **Code and docs:** `kArtLoadSlots{8, 4}`; comments in `ArtRequestQueue.h`, the `AlbumArtCache.h` header, `kMaxCoverFileBytes`
  ("eight workers") and the return trial's hold in `OpenPathProbe.mm`; `ShutdownGateTests`' "operation queue drains" is as
  wide as `kArtLoadSlots.total` (8 running, the other 492 queued, cancelled and closed, drained to 0 well within the wait;
  a queue one wider fails "every slot running" and "and the rest queued", checked in scratch). ART_LOADING (flow step 5,
  sizes per style, "What it costs"), ART_STORE (threads, quit), DISPLAY_STYLES and OPEN_PATH_PROBE (the return trial's
  slots, `--art-slots`' default). The backlog's and DISPLAY_STYLES' "serial lane" were wrong: fetches already ran 4 at a
  time, and the serial store lane is 22-56 ms of a cold switch.
- **The A/B in the sandbox** (one build, `--art-slots 4,4` against the build's own `{8, 4}`, alternated ABBA; filled in
  by the orchestrator on 2026-11-20 at fa071d33, D316: `--styles --no-art-store` with and without `--first-visit`, 3
  launches per arm each; return and flick 2 per arm; idle- and load-gated, no build running). Two values per cell are the
  `--styles` and the `--first-visit` runs; medians of the launches' values.

  | Check | 4 slots (A) | 8 slots (B) | B / A | Pass |
  |---|---|---|---|---|
  | 10k `grid-m` post to art settled | 158.7 / 155.6 ms | 162.6 / 163.9 ms | 1.02 / 1.05 | not cold: see below |
  | 50k `grid-m` post to art settled | 168.5 / 164.5 ms | 161.4 / 168.1 ms | 0.96 / 1.02 | not cold: see below |
  | The trial's cold step (`preview`: List, Rows, Grid and back, store empty), 10k | 2,330 / 2,359 ms | 2,171 / 2,155 ms | 0.93 / 0.91 | gain, short of 0.75 |
  | The same, 50k | 2,469 / 2,275 ms | 2,128 / 2,108 ms | 0.86 / 0.93 | gain |
  | `grid-l`, 10k / 50k | 205.7, 198.7 / 203.6, 198.2 ms | 195.2, 217.7 / 194.0, 199.6 ms | 0.95, 1.10 / 0.95, 1.01 | no worse |
  | `grid-s`, 10k / 50k | 731.6, 514.9 / 243.2, 240.1 ms | 681.8, 727.1 / 228.7, 221.3 ms | 0.93, 1.41 / 0.94, 0.92 | no worse (10k is two-valued, about 480 or 730 ms, in both arms) |
  | First cover in view | not in the styles report | | | not read |
  | Host part of a fetch (`art_host`), median of launch medians at the arm's width (4 for A, 8 for B) | 158.4 / 114.9 ms | 114.9 / 144.5 ms | 0.73 / 1.26 | at the 1.25 line on `--first-visit` |
  | B's settle against a replay of A's fetches on 8 slots | n/a | not run | n/a | |
  | Return: R's covers in view withdrawn; return to all art | 0 in 6 of 6; 1.1-1.4 ms | 0 in 6 of 6; 1.0-1.5 ms | n/a | same |
  | Flick, cold: last step to all art, median of the launch medians: Grid 10k, Grid 50k | 591, 618 ms | 383, 545 ms | 0.65, 0.88 | shorter |
  | The same, List 10k, List 50k | 426, 161 ms | 270, 173 ms | 0.63, 1.07 | shorter at 10k, same at 50k |
  | Longest draw in a flick: Grid, List | 2.5-3.5, 4.5-7.0 ms | 3.1-4.3, 5.9-6.6 ms | n/a | unchanged |

  The design's cold `grid-m` (3.7-4.1 s at 10k) isn't what the styles trial measures any more: by its `grid-m` step the
  List and preview steps have loaded those covers, and its 160 ms is mostly the 150 ms size hold. The trial's cold step is
  `preview`, 7-14% sooner at 8. A cold flick at 10k fills in about a third sooner in both styles; at 50k, where fewer covers
  are new per step, the arms are within noise. The host part at 5 in flight was 437-485 ms (n=28 each run), against 115-145
  ms at 8: a few slow fetches, not a slope. Kept at `{8, 4}`: a gain where covers are cold, nothing worse elsewhere.

  Not A/B, at the tip: shots 29 of 29 primed (D246, at 4315d1f5); styles set identity 47bf50e3c049 (fa071d33); hit matrix
  Visible art on a store hit 34.9 / 34.2 ms (fa071d33, 29-46 ms before); quit, smoke x8 under `delay_ms=5000`: 8 of 8,
  quit_wait 0.6-2.3 ms, none still in (D246); hang fault: the wait ends at 1,000-1,002 ms with 6-7 still in, no crash
  (D246); crash count unchanged across the 25 A/B launches; listops the same as P8's reference, field for field (P9 gates);
  benchmark checksum 4419639474 (the model didn't change).
- **Fallback:** if the contention check fails (the route limited by bandwidth), the slots go to `{6, 4}` or back to
  `{4, 4}`, one constant, with the mechanism kept. Playback from the same share during a cold flick can't be measured in the
  sandbox, where playback is blocked: a hand check after install.

## 2026-11-17: a bound panel's band; copy a layout line (W7)

p7-design W7 (D224, 3.9). A panel bound by `jl_bind=guid:{…}` has a band above its column header that names the playlist,
or says "Playlist not found" once it's gone; Preferences copies a playlist's layout line. Nothing here creates a playlist,
sets a property, installs a lock or writes a setting. Untested in the app: nothing was launched; the probe verdicts are
the orchestrator's.

- **The text** (`Core/RoleBandText.h`, pure C++): a state (`Name`, `NotFound`), its text and its button's title, empty for
  W7's two. The name is kept to one line (ASCII control characters and DEL become spaces, UTF-8 untouched). The role states
  and their buttons come with W14 and W17. `roleBandStateName` is what the probe prints, never the text.
- **The view** (`UI/SimPlaylistRoleBand.{h,mm}`, SDK-free): one line at the column header's height, filled as the header is
  (its accent, glass, top highlight and bottom line), the text from the left, truncated at its tail, and an optional button
  at the right end (hidden with no title; a hidden button's action is dropped, as `performClick:` still fires on a hidden
  button). Its mask keeps it at its root's top through a host's resize.
- **The stack**: `-layoutHeaderAndScrollView` lays out through `SimPlaylistLayoutPanelStack`: band, header and scroll view
  from the top. With no band it sets exactly the frames the method set before; the band shows in every style, so in Rows
  and Grid the hidden header keeps its frame under it and the list starts under the band.
- **Who has one**: `showsBand` in `Core/PanelHostParams.h`: a guid bind, unless `jl_chrome=none`. Active panels, a role bind
  (until W14) and a malformed bind have none. The controller makes it in `-loadView` and sets its size, accent and glass with
  the header's.
- **D177's re-base**: `-columnHeaderTopFor:` adds the band, which is on both sides of a style switch. Column Header Size
  moves a bound panel's list in every style (the band takes the size), so the settings change reports a moved top there
  with the header hidden too; an Active panel's condition is as before.
- **When it reads** (`SimPlaylistController+Binding.mm`, one `playlist_get_name`): at the panel side's `showing()`, which
  every open reaches, rather than at `landed()` as section 3.9 has it: `landed()` isn't reached for an empty playlist or
  a gone one, which would leave the band on the last name. And on a rename: the bound callback adds
  `flag_on_playlist_renamed`; a rename of a watched playlist, active or not (the panels' own callback hears none), goes to
  every panel, and the band on that playlist reads the name again. No re-read on a flush: neither W7 state depends on the
  list (W14 and W17's labels do).
- **Preferences**: a "Layout Lines" box under Display Style: every playlist by name in tab order (the active one selected,
  read when the page opens, items added through the menu so two playlists of one name both show; "(no name)" for an empty
  one) and Copy Line, which puts `simplaylist jl_bind=guid:{…}` on the general pasteboard (`bindLayoutLine`, GUID upper
  case). It writes no setting. The disabled Finder target pop-up in the same page (BACKLOG) was unresponsive to clicks; this
  pop-up is built in `-loadView` and filled in `-loadSettings`, as the working preset pop-up is. Whether it responds is a
  hands-on check.
- **Probe**: the `# panel` line's `band=` is the state's name (`-` with no band), `band_h=` its height, and a new
  `header_h=` the shown column header's, each 0 for none. The bound verdict gains "Each panel's band names its playlist above
  the column header: scroll_top is band_h plus header_h (W7)" and the mixed verdict "The bound panel's band names its
  playlist above the column header, and the Active panel has none (W7)", at every bound step. A probe from before W7 fails
  both. Fixtures (boundok, mixedok) and the self-test's fake have W7's lines.
- **Tests**: `RoleBandTextTests` (new): both states, one line, UTF-8 whole, the probe names. `PanelHostParamsTests`:
  `showsBand`'s table (guid with each chrome, Active, roles, Unknown, the shell) and `bindLayoutLine` read back by the parse
  to the same playlist. `SimPlaylistViewFrameTests`: with no band the old frames, exactly, in each header size, shown and
  hidden, at two root sizes (Active frames identical); with a band the stack, through a host's resize by the masks and a new
  header size; the band's button. `check_sdk_free` compiles `SimPlaylistRoleBand.mm` and `SimPlaylistController+Binding.h`
  (30 compiles).
- **Classic**: no band, so `-layoutHeaderAndScrollView` sets the same frames (the test above), `-columnHeaderTopFor:` and the
  settings change's moved-top condition are as before, and the bound callback, which carries the rename, exists only with a
  bound panel. Preferences gains the Layout Lines box, which only reads.
- **Checked**: `build.sh --regenerate`, then `build.sh`: 69 suites PASS (`RoleBandTextTests` new; `probe_report_check` 1568
  checks; `check_sdk_free` 30 compiles), the probe build, `nm` on the normal binary 0 `spl_probe`, shot set identities
  1fb6b587a552 and 47bf50e3c049 unchanged, `probe_sandbox.sh --self-test` 2438 passed, 0 failed. The model isn't touched,
  so the benchmark wasn't run. Each new check seen to fail with its piece taken out, in a scratch copy: `showsBand`
  ignoring `jl_chrome`, `bindLayoutLine` without braces, the stack ignoring the band, the band with no autoresizing mask,
  a hidden button keeping its action, `bandLine` keeping control characters, and the report's `scroll_top` comparison.

## 2026-11-17: the play router's core, shared/JLPlayRouterCore.h (W11)

p7-design W11 (3.5, D212-D215, D218; K3, K14, K15, K16, K18). A header-only router core in `shared/`, pure C++20 (no SDK,
no Foundation, no Objective-C), written against a host it is given: what Browsing does with Browser and Now Playing. No
consumer yet: nothing in the component includes it, so the normal and probe binaries are as they were apart from build
noise. W12 binds it to the SDK (`shared/JLPlayRouter.h`) and starts it in SimPlaylist.

- **Hygiene (D218)**: the body is in `#pragma GCC visibility push(hidden)` and `jl_router::v1` (inline); no mutable inline
  variable, no static member; a Router's state is its own. `nm -gU -C` on the normal binary shows no `jl_router` symbol (0,
  trivially: no consumer).
- **Switch**: `browsingOn()` is `jl.browsing.mode == 1`; absent, 0 and any other value are off. In mode 0 every verb returns
  Refused (or none) after one read of the mode: no other read, no property read (3.12), no write.
- **Roles (D211, K3, K15)**: `ensure` creates at the end, named "Browser" or "Now Playing", tags in the same call and writes
  the owner key; never adopts by name; a panel that opens creates only while no owner was ever recorded. `resolveRole`
  follows K3: the live tagged owner; else, with an owner recorded, the one tagged playlist the Router saw created after it
  saw the owner removed, in this session and in mode 1 (`noteRemoved` with the removed GUIDs, `noteCreated` with a new
  one, from W12's playlist callback, and not a known copy); else none. No owner recorded means no adoption. Every other
  tagged playlist is a copy (recorded, up to 16, never written). Any read of a mode other than 1 ends the watch
  (`forgetRemovals` too). `roleOf` is the resolved owner, so a tagged copy is an ordinary playlist.
- **Fork (D214)**: `forkFromBrowser` is exactly `undoBackup, clear, add, setProperty(origin), setFocus, start` on Now Playing,
  or `setFocus, start` when Now Playing's origin came through the Browser with the same non-zero generation and it holds
  the same tracks in the same order. `play` (a source's list) always copies, clears the caller's `via`, and puts one track
  in for `Single`; it never falls back to a user or the active playlist (NoRole). A lock on Now Playing against adds or
  removes gives Locked.
- **Show (K18)**: one undo point first: `undoBackup, clear, add, setProperty(origin)` on the Browser, with a fresh random
  non-zero generation. Every origin the router writes records its list: count and an order hash (FNV-1a 64 over each
  track's `trackKey`, itself FNV-1a over path, a 0 byte and subsong, so it survives a restart). `holdsList` tells when the
  playlist no longer holds that list (after the Browser's undo, an edit): the band then reads plain "Browser" (W14/W17).
- **Echo (D225)**: `echoIndex` as 3.9 has it, plus: a Browser origin that records a count must equal the Browser's count.
- **Queue and the rest (K14)**: `addToQueue` by handle; `playNext` reads the queue, flushes it, adds the new tracks by handle,
  then puts each old entry back by position only while that position still holds its track, else by handle
  (`playNextPlan`); `addToCurrent` appends after an undo point, refused for the Browser; `save` creates at the end, never
  tags, never activates. They stay in the core with their tests; SimPlaylist exposes none of them in phase 7.
  `lockVersion` is dropped; `lockName()` gives "JL Browser: plays in Now Playing (router 1)" for W12.
- **Origin codec**: a flat JSON object, `"v":1` and string values only (numbers as canonical decimals), label cut to 256
  bytes on a UTF-8 boundary, nullopt over 4 KiB or for a field that isn't UTF-8 (the router then writes the origin without
  its text fields, so a playlist never keeps the previous list's generation). The reader is strict: escapes checked,
  surrogate pairs whole, no `\u0000`, no raw control character, well-formed UTF-8, no duplicate key, `gen` required,
  `count` and `order` together; unknown string keys ignored.
- **Differences from 3.5's sketch** (the code is the record): `resolveRole` takes the restored list and drops
  `ownerLiveAndTagged` (it reads that from the scan), and `Resolution` carries the index; `playNextPlan` takes what each
  position holds now and returns steps that index into the old queue and the new tracks, because the host re-adds real
  handles, not identities; `addToQueue` and `playNext` return a Result (mode 0 refuses them); `Result` sits at namespace
  scope with an alias in the Router; the host concept is what the Router calls (it adds `single`, `trackKey`,
  `itemIdentity`, `queueContents(Items &)`, and leaves out `hasProperty`, `indexOf`, `name`, `itemCount`,
  `handleIdentity`, `lockPresent`, `lockName`, `log`).
- **Known edge (K3 as written)**: after the owner's removal in mode 1, a duplicate of a tagged copy made before the
  restore is also "created after the removal" and would be re-linked; the core can't tell it from a recycler restore.
- **Tests**: `JLPlayRouterCoreTests` (204 checks): keys, the lock name, ids, role tags, track keys and order hashes,
  origin round trips and exact text, the label's cut at each UTF-8 width, the 4096-byte edge, 59 malformed inputs and
  what the reader takes, the copies codec (cap, dedupe, junk), every resolveRole row of the design adapted to K3 plus K3's
  own (a duplicate made in mode 0 before the owner's removal), `mayCreate`, `forkPlan`, `echoIndex`, `holdsList`,
  `playNextPlan` with mixed entries. `JLPlayRouterTests` (246 checks) against `Tests/FakeRouterHost.h`: mode 0 (absent, 0,
  2, -1) refusing every verb with one mode read each and nothing else; `ensure`; the fork's exact log and StartOnly; play;
  show's log, two Shows, the Browser's undo restoring the first list's order hash while the origin stops holding; the
  origin fallback; the queue verbs; Add to Current; save; roleOf; K3 through the Router (a duplicate never written, remove
  and restore re-linked, the K3 row ending in a fresh Browser with the duplicate's tracks and properties unchanged, two
  restores, startup, a restore in mode 0, mode 0 or `forgetRemovals` between removal and restore, a removal of another
  playlist). Each was seen to fail with its piece taken out, in scratch copies of the header (21 mutations, from "adopt
  the first tagged with no owner" and "show without its undo point" to "the reader takes any v").
- **K16, suite `shared_versions`** (`Scripts/check_shared_versions.sh`, `Tests/SharedVersionsLib.cpp`,
  `Tests/SharedVersionsMain.cpp`): two dylibs from the header, versions 1 and 2 with the same inline namespace (the worst
  case), loaded into one process with `RTLD_NOW | RTLD_GLOBAL` in both orders, each report their own version through
  `lockName()` (built at -O0 so it stays a call), and export no `jl_router` symbol. Control: the same with the two
  visibility pragmas taken out: the second reports the first's version (measured on this system: dyld coalesces exported
  weak definitions across `RTLD_GLOBAL` images; with `RTLD_LOCAL` it didn't in a scratch try). If a later system stops
  mixing, the control fails the suite rather than letting the pass prove nothing. W9 adds `jl_pasteboard.h` to it.
- **`check_sdk_free`**: compiles a one-line file including the header as C++ (`-x c++`), in both variants, after the SDK
  control and a new control that a C++ file including Foundation fails: 32 compiles.
- **Checked**: `build.sh`: 72 suites PASS (`JLPlayRouterCoreTests`, `JLPlayRouterTests`, `shared_versions` new;
  `check_sdk_free` 32 compiles), BUILD SUCCEEDED; `build_probe.sh` BUILD SUCCEEDED; `nm` on the normal binary 0
  `spl_probe`, `nm -gU -C` 0 `jl_router`/`jl_pb`. The header compiles clean with the product's warnings plus `-Wextra
  -Wconversion -Wsign-conversion -Wcomma -pedantic`. No model, plan or drawing code changed: the benchmark and the shot
  sets weren't run.

## 2026-11-17: a fork from a Browser that no longer holds its origin's list carries no label (W11 review)

Review finding on W11 (K18, D238). `forkFromBrowser` copied the Browser's origin whole into Now Playing and the fork then
recorded the snapshot's count and order over it. After two Shows and the Browser's Cmd+Z (which restores items, not
properties), a Play wrote `{via: browser, gen: second, label: "Second", list: first}` into Now Playing: `holdsList` passed
there, so W17's band would read "Playing from" the second list while the first played.

- **Fix**: on a copy, when the snapshot isn't the list the Browser's origin records (`holdsList` false: after its undo, an
  edit, or an origin with no list), Now Playing's origin keeps `via` and the generation and gets its own list, with no
  text field (`detail::withoutText`, which `writeOrigin`'s fallback now uses too). The generation stays (D214): the echo
  keeps its count and same-handle checks, and a repeat Play from the same undone Browser still starts only. `play` is
  unchanged. `kRouterVersion` stays 1: the router has never shipped.
- **Tests**: `JLPlayRouterTests` `testForkFromStaleBrowser` (16 checks; all 5 label checks fail on W11's header): two
  Shows, the Browser's undo, a fork (full log, no text field, gen kept, its list recorded), a repeat Play (start only,
  still no label), a fork of the list the origin holds (label back), an edited Browser (same count, another order), an
  origin with no list. `testFork`'s Browser origin now records its list, as `show` writes it.
- **Checked**: `build.sh` 72 suites PASS (`JLPlayRouterTests` 262 checks), BUILD SUCCEEDED; `build_probe.sh` BUILD
  SUCCEEDED; `nm` 0 `spl_probe`, `nm -gU -C` 0 `jl_router`/`jl_pb`. No model or drawing code changed.

## 2026-11-17: JLPlayRouter.h; SimPlaylist starts its router (W12)

p7-design W12 (3.6, 3.7, 3.14, D210, D213, D214, D216, D230; K2, K3, K4, K8, K11, K15, K18). The play router's SDK binding as a
shared header, and SimPlaylist's one router, started a main-queue hop after `on_init`. No user path writes
`jl.browsing.mode` yet, so outside the probe Browsing stays off: in mode 0 the router registers one configStore notify and
reads the mode, and nothing else (3.12). Untested in the app: nothing here was launched by the agent that wrote it.

- **`shared/JLPlayRouter.h`** (D218's hygiene: hidden visibility, `jl_router::v1`, no mutable inline or static state, no
  Objective-C): the role and origin property GUIDs (fresh, `uuidgen`); `SdkHost`, the core's host concept on
  `playlist_manager` (v2 properties, v5 GUIDs) and configStore, one SDK call a method; `BrowserLock` (mask
  `filter_default_action` only, every query allowed, name `JL Browser: plays in Now Playing (router 1)`): its
  `execute_default_action` returns false when quitting, in mode 0, with the Browser gone or the item past its end, and
  otherwise reads the Browser's tracks and origin, returns true and forks one hop later; `Instance`: `start()` (the hop:
  the notify, then the mode applied), `browsingChanged()` (any thread, hops to main, idempotent, K4: then `Hooks::changed`,
  from the start hop too), `stop()` (K8: our lock off by pointer, the notify and the callback let go of), a
  `playlist_callback_impl_base` made with `new` in mode 1 only (created, removing, removed, reorder) that feeds K3's
  `noteRemoved`/`noteCreated` as they come and schedules one refresh hop (find both roles, then the lock), and `syncLock`
  (ours on the Browser unless it has another lock, logged once; ours anywhere else off). Hooks for config, start, log,
  marks and changes. Hops use `dispatch_async_f`, so the header compiles as plain C++ too (checked in scratch with the SDK
  and `-Wall -Wextra -Wconversion -Wcomma`: no warning from the header).
- **`src/Integration/PlayRouterService.{h,mm}`**: the one `Instance` (heap, never freed), `startPlayRouter` last in
  `initCallbacks`, `stopPlayRouter` first in `shutdownCallbacks`; `browsingOn()` (a cached atomic set on main by the
  changed hook), `browsingChanged()`, `roleOfIndex`, `originOfIndex` (none in mode 0 with nothing read). Config through new
  `simplaylist_config::getSharedConfigInt/String/Guid` and `setSharedConfigString/Guid` (`ConfigHelper.h`): no `kPrefix`,
  overlay and pin aware in probe builds. The changed hook posts `SimPlaylistBrowsingChangedNotification`, which W14's role
  panels observe.
- **K2**: in every probe build the router's start hook is the recorder `# router_start playlist=<role|other> item=` (D230);
  in an armed probe build `SdkPlaylistHost::executeDefaultAction` and `togglePlayPause` write `# default_action` and
  `# play_pause` and start nothing. No existing trial sends Return, Space or a double-click, so no trial's record changes.
- **K11**: marks `router_lock` (install, uninstall) and `router_prop` (each property write), and the span `router_fork`
  (OpenPathTimers.h). The census verdict holds both marks to none in a launch whose pin says mode 0: `router_marks`,
  which no host delta can allow. `# census_pl` gains `role=0|1 origin=0|1` (`playlist_have_property`), and the census row
  names role tags and origins at the plan's end beside the locks when any carried one.
- **D230**: the pin answers `jl.browsing.mode = 0` in every run unless the plan's `pin_settings` gives it;
  `# pin_settings` logs it. The report reads a `pin_settings` with none of the style keys (`--router`'s) as no style pin.
- **The `--router` trial** (`measure_open_path.sh --router`, `probe_report.py --router-verdict`, "Router" in
  OPEN_PATH_PROBE.md): start, census, ensure (with the lock a hop later), show1, fork1 and start_only through the
  installed lock's `execute_default_action` (K2, never the core's `playlist_execute_default_action`), fork2 with Now
  Playing's undo and redo, browser_undo (K18: two Shows, Cmd+Z through a panel showing the Browser gives the first list
  and its origin stops holding, Cmd+Shift+Z the second), the Finder step (W13's negative control, shown and not gated),
  the queue verbs, mode_off, cleanup. Nothing in it starts playback; every check of nothing playing is gated.
- **Deviations from the design**: step 4 tests the fork through the lock directly (K2), so the design's question whether the
  core routes its own default action through a bit-6 lock (section 11 item 2), and whether the core flushes the queue then
  (item 3), aren't answered by the trial: both are hands-on with the user's go-ahead. The K18 band check reads the
  Browser's origin against its list (`holdsList`), as the band's role states come with W14 and W17. The trial makes the
  Browser active for its Cmd+Z step and for the Finder step (the router itself never activates it, K12). 3.6 registers
  the notify in `start()`; it's registered in the start hop, as 3.12 and D230 have it.
- **Tests**: `probe_report_check.py` (the router fixture `routerok`, its verdict, 9 failing copies and a launch with no
  router trial, the report's section and flags, a pin of the mode alone pinning no display style, the command line;
  K11's census cases: mode 0 with and without router marks, mode 1, a build from before W12, role tags beside the
  locks); each new check seen to fail with its piece of `probe_report.py` taken out (five mutations in a scratch copy). `OpenPathProbeCoreTests`: `router` waits for loads at the plan's end. The self-test's fake
  app writes the router trial and the mode in its pin line; new cases for `--router`'s refusals, dry run, launch, rerun,
  the copy refused for `--reuse-run`, and a failing fork.
- **Checked**: `build.sh --regenerate` then `build.sh`: 72 suites PASS (`probe_report_check` 1605 checks), BUILD SUCCEEDED;
  `build_probe.sh` BUILD SUCCEEDED; `nm` 0 `spl_probe`, `nm -gU -C` 0 `jl_router`/`jl_pb` on the normal binary;
  `probe_sandbox.sh --self-test` 2464 passed, 0 failed; `measure_open_path.sh --router --dry-run` prints the one launch
  and writes nothing. No model or drawing code changed: the benchmark and the shot sets weren't run. Not run (the
  orchestrator's, at the run's tip): the `--router` trial and the mode-0 census on smoke, listops, panels and styles.

## 2026-11-17: every trial gates the playback guard (W12 review)

Review finding on W12 (K2, D233: `guard_stops == 0` in every trial). Only the router verdict read `launch.guard_stops`; the
estimated, knob, menu preview, bound, mixed, bound edits and styles verdicts, the driver and `smoke-check` (an INFO line)
passed a launch whose guard had stopped playback, which showed only as a line under the report's Flags. W12's
OPEN_PATH_PROBE.md line said every trial gated it.

- **Fix**: `measure_open_path.sh`'s `check_trials` fails any launch of any mode with a `# guard` line, before its verdict
  and before a host-first rerun could hide it (exit 2, the lines printed, no retry, no `measure.done`), so trials with no
  verdict of their own (timing rows, listops, panels, in-flight, census) gate it too. `capture_refshots.sh` fails a capture
  the same way. Each pass-or-fail verdict of `probe_report.py` adds `the playback guard stopped playback N times (K2)` for a
  folder read on its own (`guard_failures`); the router's own check is unchanged. `smoke-check` FAILs on one, counted from
  the launch's `# guard` lines rather than the smoke line's count, which is taken once in the smoke trial. The report's
  sections and flags are unchanged.
- **Tests**: `probe_report_check.py`: each of the seven verdicts on its passing fixture with no guard line, a stop at
  arming and two later stops (21 checks), a failing knob launch naming its own checks first, the router's own check on a
  guard line; the new checks fail on W12's `probe_report.py` (15 of them, in a scratch copy). The self-test's fake app
  writes a `# guard` line with `app_guard`: `smoke-check` FAILs on it and passes the clean run's gate, a `--listops`
  launch exits 2 with no `measure.done` and no second try, a capture exits 2 with no retry and nothing stored.
- **Checked**: `build.sh` 72 suites PASS (`probe_report_check` 1628 checks), BUILD SUCCEEDED; `build_probe.sh` BUILD
  SUCCEEDED; `nm` 0 `spl_probe`, `nm -gU -C` 0 `jl_router`/`jl_pb` on the normal binary; `probe_sandbox.sh --self-test`
  2476 passed, 0 failed. Tooling only: no source, model or drawing code changed, so the benchmark and the shot sets
  weren't run. Not run (the orchestrator's): any launch.

## 2026-11-17: Finder-open and the playing guard leave role playlists alone (W13)

p7-design W13 (3.7 policies, D217, with K3 and K15). With Browsing on, the play router fills the Browser and Now Playing with
a clear and an add, the shape of a Finder open, and points continuation at Now Playing before its track starts, the shape of
a ReFacets redirect. Both policies now keep off the role playlists. With Browsing off (every install in phase 7) each reads
one cached flag and does what it did. Untested in the app.

- **Finder-open** (`FinderOpenPolicy.mm`, `on_items_removing`, after the behaviour and active checks): with Browsing on and
  the playlist a role playlist, the clear never reaches the detector, so nothing arms; probe mark `finder_role_skip` (a =
  the role, b = the playlist). K15: the role is `simplaylist::roleOfIndex`, the router's resolved owner, so a user's
  duplicate that carries the tag keeps the override as any playlist does.
- **Playing guard** (`PlayingPlaylistGuard.mm`, `PlayingGuardDecision.h`): `PlayingGuardInput` gains `playingIsNowPlaying`
  (default false), and `playingGuardTarget` finds no target with it set. The guard reads the role only after the rest of
  the decision found a target, and only with Browsing on, so a tick with nothing to restore reads no property. Now
  Playing is the resolved owner (K15) here too.
- **Reads only, of playlists**: `roleOfIndex` runs the router's `find`, which in mode 1 may record a newly met copy in
  `jl.browsing.owner.copies` (or write the owner key on a K3 re-link), as every `find` does; no playlist is written, and in
  mode 0 nothing is read. Called inside the Finder policy's playlist callback, where reads and configStore writes are allowed.
- **Tests**: `PlayingGuardDecisionTests` 7 new rows (Now Playing with Browsing on left alone from another playlist, the same
  playlists without the flag restored, Now Playing itself guarded when continuation leaves it, the out-of-range and
  nothing-playing rows unchanged by the flag); `FinderOpenDetectorTests` unchanged.
- **The router trial's Finder step is gated** (W12's negative control): each of its 4 parts must keep its clear from the
  detector (`skips_*=1`) and change no list (`acts_*=0`); the report also holds it to the marks (at least 4
  `finder_role_skip`, no `finder_exit` acted or cleared). `ROUTER_UNGATED` is empty. On W12's archive it fails.
- **The roles trial** (`measure_open_path.sh --roles`, `probe_report.py --roles-verdict`, "Roles" in OPEN_PATH_PROBE.md): two
  launches on one copy, mode 1 pinned. Part 1: ensure, show, a duplicate of the Browser made with its side info (a copy:
  tagged, recorded, no role, no lock, untouched by the next show), the Browser removed (its lock goes) and restored from the
  recycler by the id its removal added (re-linked, owner key updated, lock back; `restored_tag` re-measures item 7), then
  `# roles` and quit. Between the launches, from part 1's census: 3 new GUIDs, the roles line's, each with a props file, and
  the copy's props file the same before part 2. Part 2: the startup scan (same hashes, the copy still a copy, the lock back
  from the start hop, the counts), K3's case (mode 0: a second duplicate made and the Browser removed; mode 1: no re-link;
  the next show makes a fresh Browser, both copies unchanged), K15's Finder case (a tagged copy's Finder-like replace reaches
  the detector, the Browser's doesn't), cleanup. Reported, not gated: item 7 (the recycler keeps the tag) and item 5
  (playlists loaded at `on_init`: part 2's first `# state` line against the scan).
- **Deviations from the design**: K3's "the duplicate's props dump unchanged" is checked in process, as a hash of the
  router's two properties and the side info's size, because that duplicate is made and removed within part 2 and the
  out-of-process census never sees it; the launch-1 copy is held both ways (in process across the restart, and its props
  file between the launches). "Clean up, reset": part 2 removes what the trial made; the copy is then the label's and the
  next run without `--reuse-run` resets it, as with `--router`. The trial adds a K15 step the design doesn't list
  (`copy_finder`), since K15 is what makes a tagged copy keep the override.
- **Not verified in the host**: that `on_playlist_created` fires for a recycler restore before the router's refresh (the
  `restore` step needs it); whether `create_playlist_ex` leaves an undo point (`copy_undo`, reported); the guard skip in real
  playback (table tests only, K2).
- **Checked**: `build.sh` 72 suites PASS (`PlayingGuardDecisionTests` 27 checks; of the 7 new rows 2 fail with the flag's
  check taken out in a scratch copy, the two Now Playing rows from another playlist, and the other 5 are controls that pass
  either way: corrected in BC-F, this said each new row failed; `probe_report_check` 1677 checks, the new checks each seen to fail with their piece of
  `probe_report.py` taken out, eight mutations in a scratch copy), BUILD SUCCEEDED; `build_probe.sh` BUILD SUCCEEDED; `nm`
  0 `spl_probe`, `nm -gU -C` 0 `jl_router`/`jl_pb` on the normal binary; `probe_sandbox.sh --self-test` 2504 passed, 0
  failed; `measure_open_path.sh --roles --dry-run` prints the two launches and writes nothing. No model or drawing code
  changed: the benchmark and the shot sets weren't run. Not run (the orchestrator's): any launch, so the `--router` Finder
  step, its negative control on W12's archive and the `--roles` pair are untested in the host.

## 2026-11-17: The Browsing switch and role panels (W14)

p7-design W14 (3.12, D210, D211, D224, D226; K4, K15, K17). Browsing gets its switch in Preferences, and layout lines
`simplaylist jl_bind=role:browser` and `role:nowplaying` get panels that show the play router's two playlists. With Browsing
off, every install's state in phase 7, a role panel shows an empty list under "Browsing is off" with [Turn On…], and nothing
is made, written or read but the router's cached mode. Untested in the app.

- **Preferences › SimPlaylist, Browsing** (`Core/BrowsingPrefs.h`, `SimPlaylistPreferences.mm`): 3.12's checkbox and note,
  Copy Browser Panel Line and Copy Now Playing Panel Line. The checkbox reads `jl.browsing.mode` when the page opens and on
  the router's event (checked at 1 only, as the router reads it); a click writes 1 or 0
  (`simplaylist_config::setSharedConfigInt`, new) and calls `browsingChanged`. Opening the page writes nothing.
- **RoleTarget** (`Integration/PanelTargets.h`): the router's `find` for the role as a ref, none in mode 0 with nothing read;
  kept until `invalidate()`, as the session asks its target at every open and flush and `find` reads every playlist's role
  property. Invalidated on a playlist created, removed or moved (`-handlePlaylistSetChanged`), on the router's event (K4),
  and after the panel's own ensure. `-bindTarget` gives it to role binds, so they register as bound with the callbacks
  (`SimPlaylistPanelSide::bind` goes by `followsActive`), as guid panels do.
- **What a role panel shows** (`Core/RolePanelPlan.h`, the binding table): before the router's start hop `waiting` (an empty
  band: the mode isn't known, and the start hop's event follows, K4); mode 0 `browsing_off` and no ensure; mode 1 with the
  role's playlist found, "Browser" or "Now Playing" with the label of the list it holds (K18's count and order check,
  `simplaylist::heldOriginLabel`, the order hash read only when the count matches); mode 1 with none found and no owner
  ever recorded, `waiting` and an ensure (PanelOpen); mode 1 with the owner recorded and gone, "Browser was removed" or "Now
  Playing was removed" with [Create] and no ensure (D211). The router's own `mayCreate` answers the same for PanelOpen; the
  table says when the panel asks at all, so mode 0 asks nothing.
- **K4, K17**: the router's event (`SimPlaylistBrowsingChangedNotification`, its start hop and every change) makes each role
  panel invalidate its target, `openIfDifferent`, read its band, and one main-queue hop later ensure (PanelOpen) where the
  table says so, then invalidate and `openIfDifferent` again. `-loadView` schedules the same hop after the first open.
  Never from `RoleTarget::resolve()`, which runs inside the session's open and flush.
- **The band** (`Core/RoleBandText.h`): the states above with their texts and buttons; [Turn On…] opens Preferences at
  SimPlaylist's page (`SimPlaylistShowPreferencesPage`, `ui_control::show_preferences`), [Create] calls `ensure(UserAsked)`.
  `showsBand` now holds for a role bind too (not under `jl_chrome=none`). It reads again on every open (`showing`), on the
  event, after a flush with a delta for its playlist (an origin written after a Show's add), and on a rename. "Playing from",
  Save and the echo wait for W17.
- **Router service** (`PlayRouterService`): `routerApplied`, `findRole`, `ensureRole`, `roleOwnerRecorded`, `heldOriginLabel`;
  each answers none, false or empty with Browsing off without reading anything. They take SimPlaylist's own `PanelRole` and
  `RoleEnsure` (`Core/RolePanelPlan.h`), never a `jl_router` type: a parameter of one would put the router's namespace in an
  exported symbol's mangled name, and D218's `nm -gU -C` gate holds those to none (a first build with `jl_router::Role`
  parameters showed 4).
- **Tests**: `RoleBandTextTests` (each role state, its button, labels kept to one line, every probe name a token of its own),
  `RolePanelPlanTests` (new: the binding table, mode 0 never ensures in any combination, `RoleTarget`'s cache),
  `BrowsingPrefsTests` (new: the box reflects the key, a click writes 0 or 1, a round trip, 3.12's texts, the two lines),
  `PanelHostParamsTests` (`showsBand` for role binds, the role lines parse back to their roles), `OpenPathProbeCoreTests`
  (`isRoleStepReady`).
- **Probe**: `ref=` names `browser` and `nowplaying` by the router's resolved owner (K15); a role panel's `bind_ref` is its
  role and its own playlist (for `text_ok`) the one on screen. The panels trial's role steps (plan `role_steps`, "Role
  panels" in OPEN_PATH_PROBE.md): mode pinned to 1, 0 and 1 with `browsingChanged`, each settled by `isRoleStepReady` and the
  panel quiet, then `# role_step` and the panel lines. The roles trial's part 2 waits for the role panels and records what
  they show in its scan.
- **Scripts**: `Scripts/layouts/role-pair.txt`; `measure_open_path.sh --panels --layout role-pair.txt [--role-steps]` with
  `probe_report.py --role-panels-verdict`; `--roles` runs part 2 with role-pair.txt and a launch 3 (fresh copy, role-pair,
  Browsing off), and `--roles-verdict` takes the three. The report has a "Role panels" section.
- **Tests (tooling)**: `probe_report_check.py`: fixtures `roleoff` and `roleon` and rolesok's launch 3, with failing copies
  for each check (a band of another state, a playlist shown with Browsing off, a missing panel, a census changed, K11's mark,
  the pin, a step unsettled, a guard stop, each role step's record and lines, the census's two new GUIDs, the lock at the
  plan's end), the roles scan's panel fields (a W13-shaped record fails), launch 3 missing or failing. The self-test: the
  fake app's role-pair panel lines and scan fields, `--role-steps` refusals and dry run, role-pair with Browsing off passing
  and with a bad band failing (exit 2, flagged), `--roles` with three launches.
- **Deviations from the design**: the design's `note=browsing_off` is the panel line's existing `band=` field
  (`band=browsing_off`); no new field. A `waiting` state the design doesn't name: a role panel before the router's first
  apply, and while its playlist is being made, shows an empty band rather than "Browsing is off". The mode-1 check runs as
  the panels trial's role steps (0 -> 1 -> 0 -> 1 in one launch: K4's toggle, then once more to show none is made again and
  to leave the lock for the census at the plan's end) rather than a separate mode-1 launch; the owner keys stay in the
  config overlay that trial turns on, so its census sees the two playlists but no jl.browsing row. Launch 3 is the panels
  trial on role-pair.txt with Browsing off.
- **Not verified in the host**: what a role panel shows between `loadView` and the router's start hop; [Turn On…] and
  [Create]; the Preferences box itself (texts tested, the controller not); a two-line checkbox title in the box.
- **Checked**: `build.sh --regenerate` 74 suites PASS (72 plus `RolePanelPlanTests` 90 checks and `BrowsingPrefsTests` 31;
  `RoleBandTextTests` 58, `PanelHostParamsTests` 270, `OpenPathProbeCoreTests` 641, `probe_report_check` 1733), BUILD
  SUCCEEDED; `build_probe.sh` BUILD SUCCEEDED; `nm` 0 `spl_probe`, `nm -gU -C` 0 `jl_router`/`jl_pb` on the normal binary;
  `probe_sandbox.sh --self-test` 2534 passed, 0 failed; `capture_refshots.sh --identity` 1fb6b587a552 and `--set styles`
  47bf50e3c049, unchanged; `measure_open_path.sh --panels --layout role-pair.txt --role-steps --dry-run` and `--roles
  --dry-run` print their launches (three for `--roles`) and write nothing. No model or drawing code changed, so the
  benchmark wasn't run. Not run (the orchestrator's): any launch, so the role panels in mode 0 and through the role steps,
  the roles trial's part 2 panels and launch 3 are untested in the host.

## 2026-11-17: Play from the Browser plays in Now Playing; Q queues tracks (W15)

p7-design W15 (3.8, D213, D214, D216, D222, D223; K2, K15, K18). With Browsing on, a Play in the router's Browser (double
click, Return, Grid's group double-click, and Space while stopped) copies the Browser into Now Playing through the router's
fork and plays there, so the Browser itself never plays and no user playlist is written; Q in Browser and Now Playing queues
the tracks themselves. With Browsing off, every install's state in phase 7, each makes today's host calls. Untested with real
playback.

- **`PlaylistEditHost`** gains the part of 3.8's list this step uses: `browsingOn()`, `roleOf(ref)` (SimPlaylist's own
  `PlaylistRole`, so no `jl_router` type reaches the Core or a mangled name, D218), `playFromBrowser(ref, item)`,
  `queueTracks(ref, positions)`, and `isPlaying()` for Space. Show, Play Next, Add to Current and Save wait for W16 (K14).
  `SdkPlaylistHost` answers `roleOf` with none before it looks the playlist up when Browsing is off; `FakePlaylistHost` takes
  the mode and the roles from the test and records the two verbs as writes.
- **`PlaylistCommands`**: `-activateIndex:preserveQueue:` reads the gated playlist's role (D216: the playlist decides,
  whichever panel shows it, an Active panel on the Browser too; K15: the resolved owner) and calls `playFromBrowser` for the
  Browser, `executeDefaultAction` otherwise; the queue save before and the replay one hop later wrap either, unchanged.
  `-queueIndices:` calls `queueTracks` once, ascending, for a role playlist, and `queueItem` per index elsewhere. New
  `-playPauseWithFocus:selection:preserveQueue:` (D222): with Browsing on, the panel's playlist the Browser and
  `!is_playing()` (paused counts as playing), the view's focus, else the first selected, else 0, through the same play;
  otherwise `togglePlayPause()`, with no gate, as Space always was. The controller's Space now goes through it.
- **`PlayRouterService`**: `playFromBrowserAt` is SimPlaylist's own Play (D213): the Browser's tracks and origin read as the
  lock's `execute_default_action` reads them, then `forkFromBrowser` at once, so the start in Now Playing comes before the
  double click's queue replay; `router_fork` times it as it times the lock's hop. `queueTracksAt` is the router's
  `addToQueue` on the handles at those places. `playlistRoleOfIndex` maps the router's role to `PlaylistRole`. The hooks'
  mark function is now a named one (`routerMark`) both paths share.
- **The queue column** (`SimPlaylistColumnsController -buildQueuePositionMap`): with an entry by handle in the queue and the
  panel's playlist a role playlist (none in mode 0, with nothing read), each handle entry's first position goes on every row
  that holds that track, one walk of the playlist's handles (`playlist_enum_items`, no reference taken), a position entry's
  smaller number kept where both name a row. The probe mark `queue_map` (a tracks by handle, b rows found, c the playlist).
  Position entries are matched as before.
- **K2**: all three play paths stay recorders in armed probe builds: the fork's start is the router's start hook (the
  recorder in every probe build), and `executeDefaultAction` and `togglePlayPause` record. Nothing here starts playback in the
  sandbox.
- **K18** needed no product change: Cmd+Z in a Browser panel is `undoPanelPlaylist` on the Browser, whose Show made the undo
  point (W11). The trial's second launch checks it through the role panel.
- **Tests**: `PlaylistCommandsTests`: a Play in the Browser calls `playFromBrowser`, never the default action, with the save
  before it and the replay after the host's flush; the role decides whichever panel shows the Browser (an Active panel, a
  panel bound to it while another is active), Now Playing and user playlists play in place, a stale gate plays nothing; Q by
  handle in Browser and Now Playing (one call, ascending, past the end left out), by position in a user playlist; Space
  when stopped (focus, first selected, first track, each past-the-end case), the queue kept, and the toggle when playing,
  playing elsewhere, in Now Playing, in a user playlist or with the gate failing; and Browsing off: every call as today
  whatever roles the host would give.
- **Probe**: `--router` runs a second launch (`<label>.router.r2.app`, its own fresh copy, `role-pair.txt`, plan `"panels":
  1`, `trial_begin ... panels=1`) with its own steps: `panels` (the role panels made Browser and Now Playing at their open),
  `show1`, `key_return` (row 3 clicked, Return: the recorder at `nowplaying:3` as the key returns, `direct=1`,
  `lock_reached=0`, Now Playing the Browser's list via the Browser at show1's generation), `key_space` (stopped: the same Play
  again, only started), `key_return2` (a second Show, row 7), `np_undo` (Cmd+Z and Cmd+Shift+Z through the Now Playing
  panel), `browser_undo` (launch 1's step through the role:browser panel, the Browser never made active), `key_queue` (rows
  0-4 and Q: 5 entries by handle, the map naming rows 0-4 as 1-5 through the new `probeQueueMap`; then rows 0-1 of Now
  Playing and Q: 2 more by handle), `cleanup`. `RouterProbeCounts.directPlays` counts SimPlaylist's own Plays.
- **Scripts**: `measure_open_path.sh --router` runs the two launches and prints `Router:` and `Router with role-pair.txt:`,
  failing if either fails; `probe_report.py` picks the steps by `panels=1`, gates `key_queue` on a `queue_map` mark with the
  5 tracks each on a row, and names the second launch in the "Router" section.
- **Tests (tooling)**: `probe_report_check.py`: fixture `routerok.router.r2.app.a1` passing, with failing copies (Return
  recorded as the Browser's default action, a Space toggle, a key step's record, Q with no `queue_map` mark or one that found
  fewer rows, a missing step, something playing; launch 1's records read as the panels' and the reverse); the label's report
  with both launches. The self-test: the fake app's second launch, the dry run's two launches and role-pair layout, both
  plans, both verdicts, and `router_panels_bad` (Return reaching the default action) failing with exit 2.
- **Deviations from the design**: Return and Space go through the view's `keyDown:`, not `performKeyEquivalent:`: the view
  takes them there (its `performKeyEquivalent:` takes only Cmd+Z and Cmd+F), so the probe sends them as AppKit does. The
  role-pair steps run as a second launch of `--router` on its own fresh copy, not inside launch 1: with role-pair.txt the role
  panels make Browser and Now Playing at their open (D211's PanelOpen), which launch 1's `census` and `ensure` steps must not
  see. Q in the Now Playing panel is checked too (the design names Q in both role playlists). Space's track falls back to the
  first selected, then the first, also when the focus is past the end.
- **Not verified in the host**: what the core does with `playlist_execute_default_action` on a Now Playing that isn't active
  (p7-design section 11 item 4); Space and Return with real playback; the queue column's numbers in a role panel drawn
  (the trial reads the map, not pixels); whether the core flushes the queue after the fork's start as after a default action
  (the replay assumes it, as the double click always has).
- **Checked**: `build.sh` 74 suites PASS (no suite added; `PlaylistCommandsTests` 556 checks, `probe_report_check` 1753),
  BUILD SUCCEEDED; `build_probe.sh` BUILD SUCCEEDED; `nm` 0 `spl_probe`, `nm -gU -C` 0 `jl_router`/`jl_pb` on the normal
  binary; `probe_sandbox.sh --self-test` 2546 passed, 0 failed; `capture_refshots.sh --identity` 1fb6b587a552 and `--set
  styles` 47bf50e3c049, unchanged; `measure_open_path.sh --router --dry-run` prints the two launches, the second with
  role-pair.txt, and writes nothing. No model or drawing code changed, so the benchmark wasn't run. Not run (the
  orchestrator's): any launch, so the second router launch, its keys through the panels and the classic gates at this tip
  are untested in the host.

## 2026-11-17: a Play from the Browser that starts nothing leaves the queue alone (W15 review)

Review finding on W15. `-play:in:fromBrowser:preserveQueue:` saved the queue and always scheduled the replay one hop later,
counting on the start in Now Playing to flush the queue first. `playFromBrowser` was void, so a fork the router didn't run
(a place past the Browser's end, which Space in an empty Browser reaches; `forkFromBrowser`'s `NoRole`, or `Locked` when
another component's lock on Now Playing filters adds or removes) started nothing and flushed nothing, and the replay, which
only appends (`SdkQueueSnapshot::replay`), queued every saved entry a second time: N entries became 2N, then 4N on the next
press. Mode 1 only; Browsing is off for every install in phase 7.

- **Fix**: `PlaylistEditHost::playFromBrowser` returns whether the fork ran (`playFromBrowserAt`'s result, false for a gone
  playlist), and `-startPlay:` hands it back; the replay is skipped when it's false. The saved queue is a read, so the queue
  stays exactly as it was. The default action still reports nothing and counts as made, so classic is unchanged (its own
  stale-index skip in `executeDefaultAction`, D140, stays as it is).
- **Tests**: `PlaylistCommandsTests`: a place past the Browser's end, three refused forks in a row and a refused Space, each
  with the queue saved and no replay, the two entries once each at their places; then a fork that runs, replayed as before
  (10 checks fail on W15's `PlaylistCommands.mm`, the queue reaching 64 entries). `FakePlaylistHost::playFromBrowser` returns
  its verdict, logs `-> refused`, and takes `refuseBrowserPlays` for the router's `NoRole` and `Locked`.

## 2026-11-17: Space in an empty Browser toggles (W15 review)

Review finding on W15 (D222). With Browsing on and playback stopped, Space in a Browser panel fell back to the Browser's
track 0 even when the Browser was empty, which is its state from W14's panel open until W16's Show fills it. Nothing could
play, so Space did nothing where it used to start playback (`play_or_unpause`, from the queue among others). The design's
"else 0" assumes a track 0.

- **Fix**: `-playPauseWithFocus:selection:preserveQueue:` plays from the Browser only when it holds a track; an empty
  Browser takes the toggle, as Space always did (the design's "Otherwise toggles, as today"). No queue save. An empty
  Browser can't play its own tracks, so the toggle can't make the Browser play. A refused fork in a Browser with tracks
  stays a Play that starts nothing, not a toggle: the toggle could start the Browser itself.
- **Tests**: `PlaylistCommandsTests`: Space three times in an empty Browser panel, a stale focus and selection, and a panel
  bound to the empty Browser while another playlist is active, each the toggle with no save or fork and the queue as it
  was (4 checks fail on the previous commit's `PlaylistCommands.mm`).
- **Not verified in the host**: what `play_or_unpause` starts with an empty Browser active and nothing queued (today's
  behaviour, unchanged from before W15).
- **Checked** (both W15 review commits): `build.sh` 74 suites PASS (`PlaylistCommandsTests` 570 checks after the first,
  577 after this), BUILD SUCCEEDED; `build_probe.sh` BUILD SUCCEEDED; `nm` 0 `spl_probe`, `nm -gU -C` 0 `jl_router`/`jl_pb`
  on the normal binary; `capture_refshots.sh --identity` 1fb6b587a552 and `--set styles` 47bf50e3c049, unchanged. No model
  or drawing code changed, so the benchmark wasn't run. Not run (the orchestrator's): any launch.

## 2026-11-17: Show in Browser (W16)

p7-design W16 as K14 and K12 cut it (3.8, D222; K14, K12, K15, K18). With Browsing on, Option+Return in any panel but the
Browser's, or the track menu's new Show in Browser item, puts the view's selection in the router's Browser: one undo point
there first (the router's, W11), the origin labelled with the source playlist's name, and the Browser never made active, so
the result shows in a Browser panel's band. It is the only way to fill the Browser in phase 7. Play Next, Add to Current
Playlist, the menu section's Save and Shift+Return stay in the router core with their tests until TIDAL adopts the router
(K14). With Browsing off, every install's state in phase 7, the key and the menu are as they were. Untested in the app.

- **`PlaylistEditHost::show(ref, positions)`**: the router's `show`, false in mode 0, from the Browser (K15), with no place
  left, or when the router refuses. `SdkPlaylistHost` answers false in mode 0 before it looks the playlist up, then
  `PlayRouterService::showTracksAt`: the handles at those places, the playlist's name (one `playlist_get_name`), an origin
  `{source: foo_jl_simplaylist, kind: playlist, label: <name>}`, `router.show` (which makes the Browser at the end if there
  is none, and never activates it). `RouterProbeCounts` gains `shows` and `lastShowResult`.
- **`PlaylistCommands`**: `-mayShowInBrowser` (Browsing on, the gate, and the gated playlist not the Browser; in mode 0 only
  the mode is read) and `-showIndices:` (the indices past the end left out, ascending, one host call; no undo point, no
  selection push or other write of its own).
- **The view**: Return or keypad Enter with Option alone of Cmd, Shift, Option and Control asks the new
  `-playlistView:handleReturnWithModifiers:focusIndex:` first, once a press; YES ends it, NO goes on as Return, which is all
  the key did before. No other modifier is asked about (K14: Shift+Return waits). `@required`, as every delegate method is
  (VIEW_BOUNDARY), not the design's optional: the controller and both test delegates implement it. The controller answers
  YES when `-mayShowInBrowser` holds and shows the view's selection; otherwise NO.
- **The track menu**: SimPlaylist's own items and their order moved, as they were, from `SimPlaylistContextMenu.mm` into
  the new SDK-free `UI/SimPlaylistTrackMenu.{h,mm}`, which reads what they need from a source protocol in the old order
  (the reload rows after compaction, the Sort state, the Display Style item, Focus Playing Now's state after the host's
  commands) and takes the host's commands and the decorators' actions as a block at their place. `SimPlaylistContextMenu`
  is the source and keeps the SDK side: the contextmenu managers, the reload, the sort prompt and the actions. New first
  section: Show in Browser (shown with Option+Return) and a separator, only while `-mayShowInBrowser` holds, so never with
  Browsing off and never in a Browser panel. The click shows the view's selection through the host
  (`-contextMenuShowSelectionInBrowser`). `check_sdk_free` compiles the new file.
- **Tests**: `PlaylistCommandsTests`: Show from a user playlist (one call, ascending, past the end left out, no lock read,
  no undo point, the active playlist, the source's selection and undo as they were, nothing played or queued), from Now
  Playing, nothing for no indices or all past the end; never from the Browser, an Active panel on it or a panel bound to it,
  a panel bound to a user playlist while the Browser is active shows by its ref, nothing past the gate; a refusal the
  router's; Browsing off, no host call whatever roles the host would give. `SimPlaylistViewKeyTests`: Return's log, then
  Option+Return and Option+keypad Enter with the delegate answering NO (mode 0) activate exactly as Return, asked once each
  with Option and the focus; answering YES (mode 1) nothing is activated; a repeat isn't asked; Shift, Cmd+Option,
  Ctrl+Option and Shift+Option with Return aren't asked and activate; no focus; no delegate. New
  `SimPlaylistTrackMenuTests`, the mode-0 snapshot: titles, separators and order equal 7e6fc44's (checked against
  `git show 7e6fc44:` of the context menu), the Sort submenu's nine titles, tags and patterns, in each shape (a selection,
  Sort disabled or hidden, no Display Style item, reload rows, Focus Playing Now disabled, no host command), the source read
  in 7e6fc44's order; with Browsing on the same menu under Show in Browser and a separator, the item showing Option+Return;
  each action reaching the source.
- **Probe**: launch 1 of `--router` gains `key_show` after `browser_undo`: `# menu_keys opt_return= titles=` (the main
  menu's items on Option+Return, K14), then the 10k fixture active, a panel showing it first responder, rows 2-4 clicked,
  Option+Return through its `keyDown:`: one Show of SimPlaylist's own, the Browser holding the 3 tracks at a new
  generation, the origin of kind playlist labelled with the fixture's name (compared, not printed) and holding them, one
  undo point (undo gives the list before, redo the 3), the fixture active and the Browser not, the fixture's list unchanged,
  nothing recorded or playing, `menu_keys=0`. `routerListOf` compares a slice of the fixture.
- **Scripts**: `probe_report.py` adds the step and gates it on its record's `menu_keys=0` too; `measure_open_path.sh`'s
  launch text; the self-test's fake app writes the step and its `# menu_keys` line, and `router_menu_keys` (an item on the
  key) fails the verdict with exit 2. `probe_report_check.py`: the fixture `routerok.router.r1.app.a1` with the step, and
  failing copies (its record says no, `menu_keys=1` under `ok=1`, no `menu_keys`, no record).
- **Deviations from the design**: the delegate method is `@required` (above); the view asks only about Option+Return (K14),
  so Shift+Return isn't routed through the delegate yet; the menu item is the single item K14 leaves, its key shown; the
  snapshot test runs on the SDK-free builder the menu's own items moved into, since the context menu's SDK half can't build
  in a suite. `key_show` runs in launch 1, which has a panel following the active playlist; launch 2's two panels are both
  role panels. Decided here: with Browsing on, outside the Browser, Option+Return with nothing selected shows nothing and
  doesn't fall back to playing the focus; in a Browser panel it plays as Return does (the delegate answers NO there).
- **Not verified in the host**: Option+Return as the window delivers it (through the menu bar first; `key_show` reads the
  key equivalents instead), the context menu's item (no step opens the menu), and the band after a Show in the app.
- **Checked**: `build.sh --regenerate`, then `build.sh` on the final tree: 75 suites PASS (one added,
  `SimPlaylistTrackMenuTests` 199 checks; `PlaylistCommandsTests` 620, `SimPlaylistViewKeyTests` 79, `probe_report_check`
  1759), BUILD SUCCEEDED; `build_probe.sh` BUILD SUCCEEDED; `nm` 0 `spl_probe`, `nm -gU -C` 0 `jl_router`/`jl_pb` on the
  normal binary; `probe_sandbox.sh --self-test` 2550 passed, 0 failed; `measure_open_path.sh --router --dry-run` prints the
  two launches, launch 1 with Option+Return's Show; `capture_refshots.sh --identity` 1fb6b587a552 and `--set styles`
  47bf50e3c049, unchanged. No model or drawing code changed, so the benchmark wasn't run. Not run (the orchestrator's): any
  launch, so `key_show`, the menu's key equivalents and the classic gates at this tip are untested in the host.

## 2026-11-17: Now Playing's band and the echo (W17)

p7-design W17 (3.9, D224, D225; K15, K18). With Browsing on, a Now Playing panel's band says "Playing from <label>" while
Now Playing plays and "Now Playing · <label>" otherwise; the Browser's and Now Playing's bands get [Save]; and a panel
showing the Browser marks the row Now Playing is playing (the echo). With Browsing off, every install's state in phase 7,
nothing new is read, drawn or written: the echo stays -1 and every draw path is as before. Untested in the app.

- **The band** (`Core/RoleBandText.h`, `Core/RolePanelPlan.h`): two states. `PlayingFrom` (`playing_from`): a Now Playing
  panel whose playlist is the playing one (the playing item's place is in it, paused included): "Playing from" and the held
  label, plain "Now Playing" with none (K18: never "from" a list it no longer holds). `Saved` (`saved`): "Saved as <name>",
  no button, for 3 s after a Save. [Save] goes with Browser, NowPlaying and PlayingFrom (`roleBandSaves`), shown only while
  the playlist has tracks (`RolePanelPlan.save`). The facts W17 adds, `hasTracks` and `playingHere`, are read only with the
  playlist found and on screen: one item count, and for Now Playing one `get_playing_item_location`.
  `roleBandStateNamed` reads a state back from its probe name.
- **[Save]** (`-saveRolePlaylist`, `PlayRouterService::saveRolePlaylistAt`): the router's `save` of the playlist on screen,
  a new playlist at the end, untagged, no origin, never activated, named after the label the band shows or, with none,
  "Browser copy" or "Now Playing copy" (`roleSaveName`). Refused in mode 0, for a playlist that isn't a role's resolved owner
  (K15), with an empty name, and once the band no longer offers it. The note "Saved as …" holds 3 s: a serial names the
  timer that may clear it, so a second Save's note gets its own 3 s; a state without [Save] (Browsing off, say) drops it.
- **When the band reads again for playback**: a Now Playing role panel on every new track and stop
  (`-refreshBandForPlayback`); any other panel does nothing there.
- **The echo** (`SimPlaylistView.echoIndex`, default -1; a set redraws only a change): List draws the playing row's fill at
  half its alpha (`SimPlaylistViewDrawing.h`'s `echoBackgroundColor`, local to SimPlaylist as D225 has it) where the playing
  fill goes, with Now Playing shading on as the playing row's is, and "▷ " before the first column's text; Rows the same from
  x 0 and before the title; Grid an outlined play badge on its group's cover (the accent ring at the disc's edge over a dark
  wash, the triangle a white line), and the open group's rows as List's. The playing row wins on the same row. The view
  stays SDK-free; `SimPlaylistView.mm` imports `SimPlaylistViewDrawing.h` now that phase 6's List guard is retired.
- **Which row** (`Core/RoleReads.h`, `browserEcho`): with Browsing on, something playing in another playlist that is the
  router's Now Playing, a panel showing the router's Browser (each the role's resolved owner, K15), both origins, and
  `jl_router::echoIndex` (the same non-zero generation, Now Playing filled `via` the Browser, the Browser's count as its
  origin records it) and then the same track at that item in both (`metadb_handle_ptr` equality): that item. Reads stop at
  the first no: in mode 0 only the cached mode, with nothing playing only the playing item's place, the two handle reads
  last. `SimPlaylistPanelSide::updateEchoIndicator` runs after `updatePlayingIndicator` in `landed()` and `editFinished()`
  and on a new track; a stop sets -1 as it does the playing row; and a flush with a delta naming another playlist than the
  panel's own (`-refreshEchoForChanges:`, Now Playing's edits in a Browser panel) reads it again.
- **The label rule moved**: W14's `heldOriginLabel` is now `Core/RoleReads.h`'s `heldLabel` over the same reads (origin,
  count, the order hash only at a matching count), so K18's stale-label rule has its tests.
- **Tests**: `RoleBandTextTests` (the two states, [Save] on exactly its three states and only when it can save, canSave
  changes no text, the save names, the probe names read back); `RolePanelPlanTests` (Playing from for Now Playing only,
  [Save] with tracks, neither without the playlist found); new `RoleReadsTests` (the band's label: held, mode 0, no origin,
  no list, another count without an order read, another order, no label; the echo's rows, each with its read log: the echo,
  first and last rows, mode 0, nothing playing, the panel's own playlist playing, a user playlist playing, no Now Playing,
  not the Browser, a copy, no origins, another generation, not via the Browser, generation 0, the Browser's count changed,
  past the end, another track there); `SimPlaylistViewDrawTests` (List: -1 draws a never-set view's bytes, set back too; the
  half tint and the group column untouched; the mark; every other row as before; unlike the playing row's fill and mark; the
  playing row wins; shading off leaves the mark; a set to the same index asks no redraw); `SimPlaylistViewRowsTests` (the
  same in Rows, from x 0 with the cover over it); `SimPlaylistViewGridTests` (the outlined badge: the ring, the wash where
  the play badge is solid, the cover elsewhere, no other cover touched, the play badge winning on its group).
  `SimPlaylistViewListGoldenTests` is unchanged and passes.
- **Probe**: `-[SimPlaylistView probeEchoIndex]`/`probeSetEchoIndex:`; the controller's `-probeSetBandText:state:` (the
  state by its probe name, the text that state says, the button by title, `_bandState` set so `band=` follows; nil reads the
  band again), `-probeFollowsActive` and `-probeShownPlaylistIndex`. The shots trial takes `band={"state", "text"}` and
  `echo={"offset"}` (`bad_band`, `bad_echo`), undone at the shot's end, and for a bound shot panel switches nothing: the shot's
  playlist has to be the one it shows, or `bound_elsewhere`.
- **Scripts**: `capture_refshots.sh --set roles`: 14 shots of one panel bound to `guid_cached` by `jl_bind=guid:{…}` from
  `local.conf` at run time (bands: name, Browser with and without a label, Now Playing, Playing from, Saved, not found,
  Browsing off, Browser removed, one light; the echo in List, List light, Rows and Grid), its own identity
  (`{"set": "roles", "panel_params", "shots"}`, `851bfd36b0aa` here), "set roles" in provenance, no `--params`. The
  self-test: the list, the refusal of `--params`, a dry run with the gate, the identity unlike the others, a capture with its
  plan's panel, states and identity checked.
- **Deviations from the design**: [Save] shows only while the role playlist has tracks (an empty Browser would save an empty
  playlist). "Playing from" with no held label reads plain "Now Playing" (K18's rule carried over). A save with no label
  names the playlist "Browser copy" or "Now Playing copy" (section 12 item 11 names only the labelled case). The echo's fill
  follows the Now Playing shading setting, as the playing row's does; with it off only the mark shows. The flush that
  re-reads the echo is any naming another playlist than the panel's, since naming Now Playing would need the router's
  `find` first; it reads nothing more while nothing plays. `probeSetBandText` takes a state and its text, not a raw text, so
  the shots draw what `roleBandText` gives. The roles set's band states are set by the probe over the cached playlist's
  list, since the sandbox makes no role playlist and plays nothing; the list under "Browsing is off" or "Playlist not found"
  is therefore not the empty one the app shows. W14's label rule moved to Core to be tested, unchanged.
- **Decided here**: the save names above; the Grid echo badge's look (provisional, as Grid's look values are); `saved` and
  `playing_from` as probe names.
- **Not verified in the host**: the live echo and "Playing from" (playback is blocked in the sandbox, K2), [Save] and its
  note, the band's refresh on a new track or stop. The roles shot set is the orchestrator's to capture.
- **Checked**: `build.sh --regenerate` 76 suites PASS (75 plus `RoleReadsTests` 42 checks; `RoleBandTextTests` 153,
  `RolePanelPlanTests` 162, `SimPlaylistViewDrawTests` 141, `SimPlaylistViewRowsTests` 121, `SimPlaylistViewGridTests` 657,
  `SimPlaylistViewListGoldenTests` 1349 unchanged and passing), BUILD SUCCEEDED; `build_probe.sh` BUILD SUCCEEDED; `nm` 0
  `spl_probe`, `nm -gU -C` 0 `jl_router`/`jl_pb` on the normal binary; `probe_sandbox.sh --self-test` 2572 passed, 0
  failed; `run_benchmark.sh` checksum 4419639474 (no model change; run anyway); `capture_refshots.sh --identity`
  1fb6b587a552 and `--set styles` 47bf50e3c049, unchanged, `--set roles` 851bfd36b0aa. Not run (the orchestrator's): any
  launch, so the roles shot set, its stability and the classic sets at this tip are untested in the host.

## 2026-11-17: the batch BC lows (BC-F)

The low findings of the BC batch's reviews, taken as D248, after the BC tip `4315d1f5` passed every sandbox gate (D246). One
commit an area, each with a test or a probe check that fails without it; classic draws and behaves as before. Untested in
the app: nothing was launched, and the sandbox re-gates are the orchestrator's.

- **An Active panel that let go takes Properties back after the bound panel goes** (W6, finding on `679b68dc`; left open in
  `96aba1fe`'s entry). A panel on the active playlist lets go of tracking at a bound panel's set, by swapping its tracking
  holder for one that doesn't track. With the bound panel's controller gone and the Active panel kept (a host that removes
  one panel without rebuilding the layout, not known to exist), nothing told it to track again until a switch, a new track
  or a load, so Selection Properties kept the bound panel's tracks. Now the panel side keeps the let-go (`m_letGo`, set by
  `letGoOfTracking`, cleared by either tracking call) and passes it in the scene with or without a bound panel
  (`SelectionScene::letGo`); `selectionHolderCall` answers TrackAnew to it at the panel's first responder and at a selection
  change in its playlist while no bound view is first responder. `detach()`, which can run at quit, still calls nothing.
  Classic never has the flag: only a bound panel's set lets go. The bound-mixed gates' steps are unchanged: at
  `select_active` the bound view is first responder, so the Active panel's let-go holds (None), and at `focus_active` it was
  TrackAnew already. `SelectionHolderPolicyTests`: nine let-go rows and `testBoundPanelGone` (by a selection change and by
  first responder), 14 checks of which fail on the old policy (a scratch copy with only the field added).
- **The Browser re-links only to a restore of itself** (K3 tightened, W11). K3 re-linked any tagged playlist created after
  the owner's removal, so a user's duplicate of a tagged copy made then became the Browser and the next Show wrote over it.
  Now the binding reads each removed playlist's name in `on_playlists_removing` (before the removal; a read, as the
  callback allows) and passes it to `noteRemoved` (`RemovedPlaylist`), the watch keeps the owner's name, and `find` hands
  `resolveRole` only the candidates that have that name now (`restoresOf`, a new host read `nameAt`, made only while a
  watch runs). A recycler restore keeps the name (the recycler stores it, `recycler_get_name`); a duplicate is named
  "<name> (copy)" by the host, and `FakeRouterHost::duplicate` does the same. The name is read at `find`, in the refresh
  hop, rather than taken from `on_playlist_created`, so a restore that the core names after creating it still matches.
  `resolveRole` and its rows are unchanged. `JLPlayRouterTests` (not `JLPlayRouterCoreTests`: the watch is the Router's):
  a renamed owner's restore re-links; a duplicate of a copy made after the removal doesn't, and the next Show makes a new
  Browser and leaves it as it was; a duplicate and a restore together re-link the restore (two candidates before); a
  restore renamed before the refresh doesn't. 9 checks fail with the name check taken out (scratch). `kRouterVersion`
  stays 1: nothing with the router has shipped and SimPlaylist is its only consumer, as with `a2d31365`. The `--roles`
  trial's `restore` step is what shows the host's restore keeps the name; it re-gates with this.
- **No copies write per lookup** (W11; the W13 review found it under the Finder policy and the playing guard, whose
  `roleOfIndex` runs `find` twice). With more than 16 live tagged copies (both roles share the list), each `find` met the
  copy `decodeCopies` had dropped as new, stored it and dropped another, so every `find` and every `roleOf` wrote
  `jl.browsing.owner.copies`. Now newly met copies are stored only while fewer than `kMaxCopies` are known, the rest not at
  all, and the key is written only when something is added. A copy that isn't stored is no risk: K3 re-links only a
  restore it watched. The list can fill with copies since removed; it's bookkeeping (K3), and nothing prunes it.
  `JLPlayRouterTests::testCopiesOverflow`: with 17 copies and with 40 of both roles, one write at the first `find` and
  none in five rounds of `find` and `roleOf` after (fails on the previous core: a write each call).
- **Origins with a NUL read back** (W11). `validUtf8` accepted a NUL and `appendJsonString` wrote it as `\u0000`, which
  `decodeOrigin` refuses, so such an origin was written and then read as none. Now `encodeOrigin` refuses a text field
  with a NUL (`detail::originText`), as it refuses one that isn't UTF-8, and `writeOrigin` falls back to the origin
  without its text fields, which reads back. The reader stays strict. Tests: every byte below 0x20 in every field encodes
  and reads back, NUL in any field doesn't encode; a Show with a NUL in its label writes an origin with its generation and
  list and no text, which reads back (fails on the previous core: nothing read back). A playlist name can't hold a NUL
  through the SDK, so this changes nothing a user can reach today.
- **The echo goes when Browsing does** (W17). Only role panels heard `SimPlaylistBrowsingChangedNotification`, and their
  handling never read the echo again, so a panel showing the Browser that isn't a role panel (an Active panel with the
  Browser active, D216, or a `jl_bind=guid` panel on it) kept drawing its echo in mode 0. Now every controller observes the
  event (`-handleBrowsingChangedEcho:`) and calls `updateEchoIndicator`, which in mode 0 reads the cached mode only and sets
  -1; the view's setter redraws only a change, so a classic panel draws as before. Probe: the `--router` trial's
  `mode_off` sets every panel's echo to row 0 before the pin (a stand-in, as the sandbox plays nothing, K2) and requires
  `echoes=0` of `panels=` after the event, the Active panel showing the Browser there (the Finder step leaves it active);
  the report also holds the step to `echoes=0`, so a record without it (a probe from before) fails. `probe_report_check`:
  routerok passes; `echoes=1` and no `echoes=` fail (both pass with the report's check taken out, scratch). Without the
  controller change, the step's `echoes` is 1 in the host: a sandbox re-gate (`--router`) shows it.
- **Probe checks that can fail** (W7, W12). Four checks that passed whatever happened:
  - *The band* (W7): `band=` printed `_bandState`, an ivar `alloc` zeroes, and `RoleBandState::Name` is the zero
    enumerator, so a band `-refreshBand` never touched read `band=name`. The state is now `std::optional`, unset until the
    first refresh, and the panel line prints `-` for it, as for no band; the bound and mixed verdicts already require
    `band=name`. A role panel's first refresh sets its button as before (no role state is `Name`, so the old comparison was
    always true there). `probe_report_check`: a band with its height but `band=-`, in bound and in mixed, fails.
  - *The guard on failed attempts* (W12 review's recheck): `run_launch` and `capture_attempt` returned a failed launch's
    status before the guard check, so `with_retry` and `capture_set` retried it and a second attempt that didn't repeat the
    start hid the first one's stop. Both scripts now have `guard_gate`, called on a failed launch before it returns and in
    place of the old check after: any started attempt with a `# guard` line ends the run with exit 2 and no retry. Self-test
    (`guard_crash_once`, a guard line and then a crash): measure `--listops` and a capture each exit 2 after one attempt, the
    FAILED line and then the guard's, no "Retrying once".
  - *The router's marks in mode 1* (W12): the mode-0 census gate counts `router_lock` and `router_prop`, but nothing showed
    they fire when the router writes. The `ensure` step now needs `installs` and `prop_writes` of at least 1 (`why=no_marks`),
    and the report checks every router launch for at least one `router_lock` install (a = 1) and one `router_prop` in its
    events, the marks the census reads. The self-test's fake router writes them at `ensure` and `panels` (none in its
    `router_no_marks` mode). `probe_report_check`: no `router_lock`, an uninstall only, and no `router_prop` each fail.
  - *browser_undo as K18 says* (W12): the step required the origin to still name the second Show after Cmd+Z; K18 allows the
    band plain or the first Show's label, never the second's. Now `band=plain|first|second|other` from the origin after the
    undo (its label while it holds the list), `plain` or `first` pass, and `label_second` is reported only; the report also
    holds the record's band to those two. `probe_report_check`: `band=first` with `label_second=0 holds_after_undo=1` passes;
    `second`, and the old probe's `label`, fail. At the BC gates the host's undo left the origin alone (`label_second=1`,
    `band=plain`), so that run passes either way.
  - Self-test 2584 passed, 0 failed (`guard_crash_once` lives a second before its crash, so the launch sees its process:
    the first run, without it, failed the capture case on "no new foobar2000 process appeared", an attempt that never
    started); `probe_report_check` 1772 checks, the new router checks each seen to fail with their piece of the report
    taken out (scratch).
- **The mount census keeps one filter per launch** (G1, K19). Each census picked its own filter, the music share's mounts
  when something was mounted at `music_mount` and every smbfs mount otherwise, so a music mount gone during a launch made
  the census after count any other share, there all along, as a new mount of the music share. `probe_sandbox.sh launch` now
  picks the filter once (`mount_filter`: the share path at `music_mount`, lower case, or `*`), keeps it in
  `mounts-filter.txt` and takes the census before by it; `wait`'s census goes by the same file (no file: `unknown`). And a
  launch `check_trials` rejected (the host's switch first, which `with_retry` runs again) printed no line, so its new mount
  reached neither a line nor the report: `run_launch` now prints "doesn't count" with the mount flag for it, a
  `check_trials` stop carries the flag on its FAILED message (`LAUNCH_NOTE`, in `capture_refshots.sh` too for its checks
  after a launch), and the report flags a new mount in every attempt it leaves out, from the `mounts.status` in its folder
  (`left_out_mount_flags`). Self-test: the filter file (`*` with no `music_mount`, `/music` with it); the music mount gone
  during a launch beside another share reads `same` (the fake app's `app_drop_mount`); a host-first launch that left a mount
  has it on its "doesn't count" line and in the report, and isn't done. `probe_report_check`: a left-out attempt's new mount
  is flagged, a `same` one isn't, in the flags too. Self-test 2602 passed, 0 failed; `probe_report_check` 1776. The old
  census would read the gone-mount case as `new:/Volumes/fakephotos` (reasoned from its code, not run).
- **What the art slots hold back** (G2). G2's texts said that of the 8 loads no more than 4 are background, but the code
  checks `backgroundCount() < 4` only before it starts an overscan key: a key in view takes any free slot, and a load whose
  key leaves the view keeps its slot to its end (D64), so all 8 can be background. Corrected: `ArtRequestQueue.h`'s
  `ArtLoadSlots` and `kArtLoadSlots` comments, `AlbumArtCache.h`'s header and `setWantedVisible` comment, ART_LOADING (flow
  step 5, "What it costs"), ART_STORE's threads table, OPEN_PATH_PROBE (the flick cost, `--art-slots`, the return trial),
  `measure_open_path.sh` (`--art-slots` help, the run's "Art load slots" line, the `RETURN_SETTLE_MS` comment),
  `OpenPathProbe.mm`'s return-trial hold, and G2's own entry above. The return trial at `{8, 4}`: with at most 5 covers in
  view, all 5 start in the 30 ms hold and `popNext` starts up to 3 of R's overscan keys with them, which land while the list
  is away; one of R's covers is withdrawn only with 4 or more slots still held when it starts (at 4,4 each slot held
  withdraws one). `static_assert(kArtLoadSlots.background < kArtLoadSlots.total)`, and `ArtRequestQueueTests`' "the shipped
  slots" reads `kArtLoadSlots` itself: `{8, 4}`, five in view and then three overscan, all eight background once the view is
  left. G2's A/B placeholders and changelog line are left for the orchestrator's A/B.
- **Docs** (W13, W6f, W7). W13's entry said each of the 7 new `PlayingGuardDecisionTests` rows failed with the flag check
  taken out; 2 do (the Now Playing rows from another playlist), the other 5 are controls (checked again here against
  `playingGuardTarget` without the line). The knowledge base's `ui_selection_holder` section now says how it was
  established (read from the core 2.26, then measured at the BC gates: `focus_active` 3, `select_active` 1, against A2's 5
  and 3 before the fix) and that the core keeps refreshing a tracking holder's stored selection. W7's changelog line, in
  both changelogs, gains "untested in the app". No changelog line for the fixes above: each corrects a feature that hasn't
  shipped and whose [Unreleased] line stands.
- **Checked** (each commit): `build.sh` 76 suites PASS and BUILD SUCCEEDED, `nm` 0 `spl_probe`, `nm -gU -C` 0
  `jl_router`/`jl_pb` on the normal binary, `build_probe.sh` BUILD SUCCEEDED, then `--archive` after the commit.
  `probe_sandbox.sh --self-test`: 2572 at the echo commit, 2584 at the probe checks, 2602 at the mount census and at the
  tip (the art-slots line's new wording among them), 0 failed each. `measure_open_path.sh --dry-run` of `--router`,
  `--roles`, bound-mixed and role-pair `--role-steps`: exit 0. No model or drawing code changed: the benchmark wasn't run,
  nor the shot identities (`capture_refshots.sh --identity` is the orchestrator's; no plan changed). Not run (the
  orchestrator's): any launch.

## 2026-11-18: the drag contract, shared/jl_pasteboard.h (W9)

p7-design W9 (3.10, D218, D219; K5, K16). A header-only drag contract in `shared/`, Objective-C++ with Foundation and
AppKit only: the entity list a drag carries under `com.foobar2000.jl.entities`, its writer and its readers, and the legacy
TIDAL rows' reader. No consumer yet: nothing in the component includes it, so the normal and probe binaries are as they
were. W10 makes SimPlaylist write and read it.

- **Hygiene (D218)**: the body is in `#pragma GCC visibility push(hidden)` and `jl_pb::v1` (inline); no mutable inline
  variable, no static member, no Objective-C class. The two type strings are `inline NSPasteboardType const`: constant
  initialized (they sit in `__DATA_CONST,__const`, no guard variable, no initializer; read with `nm -m` and `otool -l`).
  `kPasteboardVersion` (1) is written as each entity's `v`.
- **The format**: `[{v, drag, ord, src, kind, id?, loc?, sub?, locs?}]` as 3.10 has it. The reader takes any whole `v` of 1
  or more and ignores keys it doesn't know (a later version may add keys; a change of meaning takes a new type string);
  `drag`, `src` and `kind` must be strings (the writer writes nil as ""), `ord` a whole number from 0, `sub` one from 0 to
  2^32-1 (absent is 0), `id` and `loc` strings, `locs` an array. The writer writes `sub` with a location, and without one
  when it isn't 0.
- **readEntities**: 3.10's four steps. Choices the design left open, the code is the record: a container (an entity with
  `locs`) gives only its contents, so its own `loc` is unused and an empty `locs` gives nothing; a `public.url` fallback
  that is a file URL becomes `file://` and the unescaped path, the form foobar2000 keeps (`PlaylistImport` passes native
  paths as they are, `DragNativePath.h` strips `file://` as text), since `allLocal` sends such locations as exact paths;
  nullopt only when no item declares the type, otherwise an `OrderedDrop` that may hold no location (the reader goes on to
  its next type) with what it left out in `rejected`. The cap (`kMaxEntities`, 1,000,000) bounds one item's array, the
  entities met and the locations once expanded; past it the whole drag is refused. Class allowlist: an entity is a
  dictionary of strings and numbers, arrays and dictionaries at most three deep, no array over the cap.
- **`legacyTidal`** (named in 3.10, meaning not given): item 0 also declares the legacy TIDAL type, read from the types
  alone; a TIDAL build that writes both during the switch. Nothing reads it yet.
- **readLegacyTidal**: `DragPayload.h`'s checks moved unchanged (`detail::validatedLegacyTidalURLs`, same cap), read from
  item 0 only as D219 says. Measured in scratch: `-[NSPasteboard types]` is the union of every item's types, and
  `-dataForType:` gives the first item that has the type, not item 0. So today's read (`pb.types` then `dataForType:`)
  and item 0 only differ only on a pasteboard whose item 0 lacks the type while a later item has it, which no TIDAL build
  writes (every TIDAL item carries the type with the whole list, `pasteboardWriterForRow:` and the album rows' provider).
  `DragPayload.h` and its tests stay until W10 takes the reader over.
- **Data providers** (measured in the suite): in one process a provider runs at the item's `dataForType:`, once, and
  `types` runs none, so `hoverHasOrderedTypes(pb.types)` reads no data. readEntities reads `public.url` only for an entity
  with neither `loc` nor `locs`, once per item. It asks every item for its types: a drag of N files has N+1 items (cost at
  a large N not measured; W10's smoke).
- **Tests**: `JLPasteboardTests` (145 checks, AppKit, unique pasteboards): one array on item 0 in the N+1 layout; an array
  per item, sorted; the N+1 dedupe and the first of a repeated ordinal; two drag ids, the first kept (also when the first
  entry is malformed); a container through a data provider (no provider call at the hover, one at the drop) expanded in
  place, its bad entries, an empty one; the `public.url` fallback (as is, a file URL unescaped, a promised URL asked once
  at the drop, none: left out); `allLocal`; the legacy TIDAL shape, wrong roots and elements, the cap through the
  validator, item 0 only, beside entities; class, shape and scheme rejects with `isAllowedLocation` and `isLocalLocation`
  tables; the hover; the cap at 3 through `detail::readEntities(pb, cap)`; no entities; the writer's keys and a round trip.
  Each of 15 mutations of the header in a scratch copy fails it (no sort, no dedupe, no drag id check, no unescape,
  today's any-item TIDAL read, the hover without the legacy type, no class check, no gather cap, no expansion cap, no TIDAL
  cap, `allLocal` on nothing, a scheme dropped, the fallback over a `loc`, a container's `loc` over its contents, `v` 0
  taken).
- **K16, suite `shared_versions`**: `check_shared_versions.sh` now runs for both headers. The pasteboard side builds
  `Tests/SharedVersionsPasteboardLib.mm` as Objective-C++ with ARC, Foundation and AppKit against versions 1 and 2, and
  reports the version twice: the folded constant and the `v` that `entitiesPlist()` (an inline function, -O0) writes. Own
  dylibs export no `jl_pb` symbol and keep their own version in both load orders; the control without the pragmas
  exports 9 and the second reports the first's version. The loader takes a tag (`router`, `pasteboard`); both libraries
  export `jl_shared_versions_constant` and `jl_shared_versions_name`.
- **`check_sdk_free`**: a one-line file including the header, as Objective-C++, in both variants: 36 compiles (34 before:
  VIEW_BOUNDARY's 32 had not counted W16's track menu; corrected there).
- **Checked**: `build.sh` 77 suites PASS (`JLPasteboardTests` new), BUILD SUCCEEDED; `build_probe.sh` BUILD SUCCEEDED; `nm`
  on the normal binary 0 `spl_probe`, `nm -gU -C` 0 `jl_router`/`jl_pb`. The header compiles clean with `-Wall -Wextra
  -Wconversion -Wsign-conversion -Wcomma -Wshadow`. No model, plan or drawing code changed: the benchmark and the shot
  sets weren't run. No changelog line: nothing a user sees changes until W10.

## 2026-11-18: drags write and read the JL entity list (W10)

p7-design W10 (3.10, D219, D220, K5). SimPlaylist is the first consumer of `shared/jl_pasteboard.h`: its drags carry the
JL entity list and its drops read one. Nothing else writes or reads the type yet, so in the app this changes what a drag
puts on the pasteboard (one private type more) and nothing a drop does today.

- **The writer**: `buildDragSource` (`DragSourceBuilder.mm`) walks the capture once for the paths, the host's stats and now
  each track's subsong, and builds one `track` entity per path the payload has: `loc` the host's path (`get_path()`, the
  same UTF-8 check), `sub` its subsong, `ord` from 0 in the capture's order, `src` the layout element's GUID as
  `pfc::print_guid` writes it (`simplaylist::componentGuidText()`, declared in `ComponentInfo.h`, defined in `Main.mm` from
  the one GUID there), one `newDragId()` per drag. No capture, no paths, no entities. The source carries the plist
  (`SimPlaylistDragSource.entitiesPlist`), and `+firstItemForWriters:internalData:entitiesPlist:reads:` puts it on the
  drag's one item only: `SimPlaylistDragItem.entitiesPlist`, declared in `writableTypesForPasteboard:` only when set, never
  promised (`writingOptionsForType:` leaves it out with the internal type), returned before `noteRead` so it asks nothing
  and doesn't keep a drag's promises on the pasteboard (K5). With no file writer (remote tracks, files that are missing) the
  plain `NSPasteboardItem` carries it beside the internal data (K5). The N+1 layout, the file writers and the
  `simplaylist.rows` keys are as they were; D220 stays in the payload, and the entities are written either way.
- **The reader**: `+payloadFromPasteboard:` follows D219: the capture; the entity list (`jl_pb::readEntities`), as Locations
  (path and subsong, `insertLocations:`, no sort) when every location is local, otherwise as OrderedURLs (`importURLs
  keepOrder:YES`, each location through `URLWithString:`, as TIDAL's are); the source view's payload, else the archived
  one; TIDAL's legacy rows from item 0 through `jl_pb::readLegacyTidal`; the rest as before. Nothing read from the entities
  (none, or none a drop takes) goes on to the next type, with "Ignoring entity list drop with unexpected shape" when the
  reader left something out; a read prints "Entity list drop: N tracks" (", M left out" when it did), never a location.
  A declared type with no value counts as left out in the reader, so alone it's refused with that line, unlike the
  internal type's silent nil. `registerForDraggedTypes:` adds the type and `-dragOperationForInfo:` offers Copy for it from
  the types alone, after the SimPlaylist branch, before the location, URL and string ones.
- **In-process drops are unchanged**: a SimPlaylist drag has entities only with a capture, and the capture goes first. A
  TIDAL drag today has no entities and takes the legacy path: the same URLs in the same order and the same line, from item
  0 (W9 measured that today's `dataForType:` read differs from item 0 only when item 0 lacks the type, which no TIDAL build
  writes; a test pins TIDAL's own N-item shape). `src/Core/DragPayload.h` and `Tests/DragPayloadTests.mm` are gone: the
  check lives on in `jl_pb::detail::validatedLegacyTidalURLs`, its cases in `JLPasteboardTests`.
- **Not decided by the design, the code is the record**: a mixed drop (local and remote) goes as OrderedURLs, and a
  `mac-volume://` location with a character `URLWithString:` escapes (a space) reaches the import escaped; no writer makes
  such a list today (SimPlaylist's own drops take the capture). `legacyTidal` is still read by nothing.
- **Tests**: `DragItemTests` (190 checks): kEntities declared only when set; not promised on a promise or a plain URL; the
  value read with no ask and no promise read (`lastReadAt` stays 0); a promise item with entities and the list's writers
  through a pasteboard: three items as before, the entities on item 0 only and read back in order, both URL reads still
  hold, asked once; the plain item with no file carries both types and reads back the `tidal://` list (K5); no internal
  data and no file is still no drag. `SimPlaylistDropPayloadTests` (225 checks): entities after a capture and before every
  other type (the source view's payload too); local entities as Locations with their subsongs; remote and mixed as
  OrderedURLs in order; some left out; one entity per item with the N+1 repeat; the fall-throughs (none readable, wrong
  shapes on to TIDAL with both lines, an empty list silently, URLs that don't read); TIDAL's legacy rows as TIDAL writes
  them (an item per row with its URL, the archive and the text) give the same URLs; rows on item 1 only aren't read.
  Mutations, each in a scratch copy, each failing its suite: kEntities promised; returned after `noteRead`; left off the
  plain item; left off the drag item; declared when not set; `allLocal` ignored; remote entities with no URL not falling
  through; entities skipped beside the archived rows; TIDAL read from any item; the unexpected-shape line dropped.
- **Probe**: listops prints `# drag_entities` for each drag begun, on its own line, so `--compare` against `p4-base` holds
  `# listops_drag` field for field: the item's value read back through `readEntities` on a pasteboard of the probe's own
  (no file URL written, no promise read), `n` against the tracks dragged and the capture's tracks place by place. The
  report's sixth listops check (`listops_entities_check`) fails without the line (a label from before W10) or with any drag
  start off. Smoke reads the sample's drag back the same way from the item `firstItemForWriters` makes
  (`drag_entities=S of C the same, in order, R read back, first F, local L`) and K5's scratch list of three `tidal://`
  handles in no playlist (`drag_entities_remote`, which also needs the plain item and `local 0`); `smoke-check` passes S = R
  = C, with no result at 0 of 0. The fixtures `listopsok`, `listopssame` and `listopsdiff` gain the lines; the sandbox
  self-test's fake writes them for listops and smoke, with failing cases.
- **Not checked here** (the orchestrator's, in the sandbox, and by hand): the smoke and listops lines in a real launch, the
  promise read-back staying 20 of 20, and a hands-on Finder drag with the extra type. Not measured: the cost of building
  and writing the list eagerly for a very large drag (one dictionary per track on main at drag start, serialized when the
  item is written).
- **Checked**: `build.sh --regenerate` then `build.sh`: 76 suites PASS (77 at W9 less `DragPayloadTests`), BUILD SUCCEEDED;
  `build_probe.sh` BUILD SUCCEEDED, 76 PASS; `nm` on the normal binary 0 `spl_probe`, `nm -gU -C` 0 `jl_router`/`jl_pb`
  (every `jl_pb` symbol "non-external (was a private external)"); `probe_sandbox.sh --self-test` 2645 passed, 0 failed. No
  model, plan or drawing code changed: the benchmark and the shot identities weren't run.

## 2026-11-18: column documents keep a schema and fields from a later version (Z2)

p8-design Z2 (2.1-2.6, P8-8, L8). `columns` and `custom_columns` now work the way `group_presets` has since phase 3: a
root `"schema": 1`, and fields this build doesn't know kept through a save, at the root and per entry.

- **The encoder**: `+[ColumnDefinition columnsToJSON:overJSON:]`. Each entry starts from its column's `storedFields` (the
  entry as parsed, kept by `-copy`), the root from the stored document's. The known fields always win: name, pattern, width
  and alignment are written, `auto_resize` only when YES and `id` only when not empty, and either is taken out otherwise
  even if the stored entry had it. `schema` is the higher of the stored number and 1. A stored root that doesn't parse or
  isn't an object keeps nothing; a `schema` that isn't a number counts as absent. Keys are written sorted, so the same
  columns over the same document give the same bytes however either was put together (without that, a dictionary
  copied from a parsed entry can serialise its keys in another order than a fresh one). `+columnsToJSON:` is the same
  over nothing.
- **The four writes** go over the document read just before them: the catalogue and layout writes of the id migration,
  `+saveLayout:` (which now encodes after its reads, still before any write) and `+saveCatalogueEdit:`.
- **Each entry's fields stay in their own document.** `resolveStored:` keeps the layout entry's fields on the resolved
  column whatever row it takes (a column resolved from the catalogue takes the catalogue's name and pattern, not its
  fields). A catalogue rebuilt from the layout's custom columns, and a column the column menu adds to the layout, start
  with none: a later version must read entries an older one wrote anyway, while fields copied into the other document
  would make an entry no version wrote.
- **`clickable`**: 1.6.x's, out of the model since stable ids (A9), is now a field this build doesn't know, so it survives
  a 2.0 save and 1.6.2 reads it back as before.
- **No write for the schema alone.** The migration persists only when an entry's id, name, pattern or alignment changes,
  so a profile whose documents already have ids writes nothing at launch; `schema` arrives with the next save.
- **After a 1.6.x save** the schema, the ids and every field 1.6.x doesn't know are gone from that document (it keeps its
  own `clickable`). The next launch gives the ids back: the same for built-ins and for custom columns the layout holds;
  a catalogue entry the layout doesn't hold gets a new id, which nothing stored refers to. The later fields can't come
  back.
- **Byte comparisons, audited**: the read-back after each write compares the bytes just written; the `.corrupt` copies
  and `columns.pre_ids` are the stored bytes, compared with the stored bytes, and never encoded here; the backup's
  "about to change" is the field comparison above, and `+saveLayout:`'s is "an entry without an id". Nothing compares an
  encoding with what's stored to skip a write: the codec's only other callers parse (`probeStoredWidthAt`, the fitter
  test). The census hashes what's stored, so a launch with no save is unchanged and a save now changes the bytes.
- **Tests**: `ColumnDefinitionTests` (412 checks): the schema; each entry's fields from the parser; a later document
  round-trips field for field (`clickable` among them); known fields win over stored ones and over stored junk;
  `auto_resize` true, false, true; `schema` higher, equal, lower and not a number; roots that aren't objects; stored fields
  that aren't a dictionary; the same bytes from two key orders; copy keeps the fields. `ColumnMigrationTests` (1180):
  every resolution row keeps the layout entry's fields; a launch with nothing to change writes nothing; the migration,
  `saveLayout`, a backup owed and a catalogue edit keep later fields, with `columns.pre_ids` byte for byte; a catalogue
  rebuilt from the layout takes none of its fields; the `.corrupt` copies unchanged by the saves; the frozen 1.6.2
  parser reads a Z2 document as it read the one before; 1.6.2's save of it, migrated again, gives the same ids and keeps
  `clickable`; the spare catalogue id re-issued. Mutations, each in a scratch copy, each failing a suite: no copy of the
  fields, none from the parser, `auto_resize` or `id` left in, unsorted keys, no max, no stored root, stored over known,
  each of the four writes over nothing, the rebuilt catalogue keeping the layout's fields.
- **Not checked here**: in the app. The round trip 2.0 to 1.6.2 to 2.0 on a real profile is a hands-on item (L6).

## 2026-11-18: the welcome sheet's rules (Z3)

p8-design Z3 (4.1-4.7), with L1 (no install-kind detection, one wording) and L8 (writes against the show-time snapshot).
`src/Core/WelcomeSheetPolicy.h`, header-only, no SDK and no Foundation, with no consumer yet: Z5's sheet and coordinator do
what it decides.

- **Texts**: 4.2's update wording for every install (L1): "SimPlaylist 2.0", the intro, the Double-click pair with each
  option's note, Look, and the footer. No `decideInstallKind`, no `kNewInstallPreselectsBrowsing`.
- **`welcomeStep`**, in this order: Quitting, Answered (`welcome_seen` from 1 up, so a later sheet's answer counts too),
  Showing (the sheet is already up, the automatic one or Preferences'), NoPanel, Hidden, Busy, Show. Showing is one more
  than 4.7 lists: it's how "one at a time" reads. The panel is the first visible one in the key window, else the first
  visible one; visible means the view isn't hidden and its window is on screen and not in the Dock. Busy is the chosen
  panel's window with a sheet, or entering or leaving full screen (L8), or an app-modal session; a sheet on a window that
  wasn't chosen doesn't matter. Quitting comes before Answered, so nothing is read during quit; 4.1's table lists
  `welcome_seen` first, but both mean never. After a Closed (the window went, L8) the next check may show it again.
- **`welcomePreselection`**: Browsing only at mode 1, as the router and Preferences' Browsing box read it; the style and
  the tile size as the loader reads them (`acceptedDisplayStyle`, `acceptedGridTileSize`). The row size is read as the
  panels draw it: 0-2 as stored, Normal for anything else (`shared/UIStyles.h`'s `rowHeight` and `rowsTrackHeight` both
  fall back to Normal). Preferences' Row Size pop-up clamps instead (`selectClampedItem`); classic, left as it is.
- **`welcomeSizeControl`**: "Tile size:" with Preferences' Grid titles in Grid, "Row size:" with Compact / Normal / Large
  otherwise, item i being value i for both.
- **`welcomeWrites`**: Closed nothing; Skip only `welcome_seen`; Done each value whose control differs from what the
  snapshot preselected, in the order mode, `display_style`, the size key, then `welcome_seen`. Compared with the
  preselection, not with the raw stored value: a stored value no control offers (a later build's style, a `display_size`
  of 9) stays unless its control is moved, and a value changed elsewhere while the sheet is up isn't undone. Only the
  size key the chosen style shows is written, so a row size changed before switching to Grid, then hidden, isn't.
  `welcome_seen` is written only while the snapshot's isn't answered, so a sheet reopened from Preferences writes only
  differences, and a later sheet's answer is never lowered. Flags: `browsingChanged` with the mode, `postSettingsChanged`
  with a display key. `welcomeDisplayStyleKey` maps `display_style` and `grid_tile_size` to `storeDisplayStyleKeyWrite`'s
  keys.
- **Tests**: `WelcomeSheetPolicyTests` (422 checks): every step reason and its order over all flag combinations; the
  panel chosen; shown once, and again after a Closed; the mode absent, 0, 1, 7 and the extremes; the look over valid,
  stray and extreme values; the size pop-up per style against Preferences' items; 28 write rows; a sweep of 124416
  snapshot, choice, answer and `welcome_seen` combinations (each key at most once, in order, `welcome_seen` last, Done's
  writes read back as the choice and a second Done writes nothing); the texts. 24 mutations of the header in scratch
  copies each fail it.
- **`check_sdk_free`**: the header compiles as plain C++ through a one-line file, like the router core: 38 compiles.
- **Not checked here**: in the app; nothing calls it yet.

## 2026-11-18: a welcome sheet on the first launch of 2.0 (Z5)

p8-design Z5 (4.1-4.7), with L1 (one wording, no install kind), L2 (no `playlist_manager` call; Done with Browsing goes
through the Preferences box's path), L4 (`display_size` already in the run-wide pin since Z1) and L8 (one transaction,
checked writes against the show-time snapshot, the window's close, full-screen transitions, a newly visible panel's
`landed()`). R: one int read at the first `landed()` of an answered profile.

- **`src/UI/SimPlaylistWelcomeSheet.{h,mm}`**, no SDK: an `NSWindowController` built in code, frame-based, 480 pt wide, from
  `WelcomeSheetPolicy.h`'s texts. The Double-click radio pair (each note also its button's `accessibilityHelp`), Style and
  the size pop-up (Row size, or Tile size in Grid, with Preferences' titles), the footer, Skip and Done. Return is Done (the
  default button), Escape and Command-period are Skip (the button's Escape key, Command-period among the window's key
  equivalents, `cancelOperation:`); the window counts the key events it's handling, so an answer says whether a key or a
  click sent it. `-beginOnWindow:completion:` (a nil parent attaches nothing, for the tests), `-endClosedVia:`; the
  completion runs once. Its window's own close with the sheet up (AppKit ending it) reads as Closed via window. Probe
  category: `-probeChooseBrowsing:style:size:`, `-probePressReturn`, `-probePressEscape` (key-downs through the sheet's
  window), `-probeRenderPNG:` (on the window's background colour).
- **`src/Integration/WelcomeCoordinator.{h,mm}`**: `welcomeNoteLanded` (last in `SimPlaylistPanelSide::landed()`), `stopWelcome`
  (in `shutdownCallbacks`, after the gate closes and its mark), `probeWelcomeSheet`. The first `landed()` reads `welcome_seen`
  once: answered or quitting ends it for the process. Unanswered: views remembered weakly in the order they land, a check
  1 s later, then 0.3 s after another `landed()`, a remembered window's key, deminiaturize or sheet end, the app's
  activation, or a full-screen transition's end. `welcomeStep` decides; the sheet goes on the chosen view's window.
  Full-screen transitions are tracked from the will-notifications to the did-notifications; a failed transition has no
  notification (only a delegate method, so the design's "or its failure" can't be observed), so one lapses after 5 s with
  a check.
- **Writes** (4.3, L8): `welcomeWrites` against the snapshot read at show time, in one `acquireTransactionScope()`, each read
  back through the same pin-aware read; the first that doesn't read back stops the rest, so `welcome_seen` isn't written and
  the sheet shows again next launch (a console line names the key). The mode through `storeBrowsingMode`, the display keys
  as Preferences stores them, one `SettingsChanged` post after a display key. Done prints `[SimPlaylist] Welcome: kept as it
  was` or `… set Browsing, Rows, Large rows` (`welcomeDoneSummary`, added to the policy header with tests). Closed for the
  window: nothing written, and a check 1 s later may show it again this session. Closed for the quit, or any answer once
  quitting: nothing written. An exception while attaching: nothing written, tried again next launch (2.6). The sheet and
  its window are let go a turn after the answer, so the key event or button action that ended it never runs on a freed
  window.
- **`storeBrowsingMode(int64_t)`** (3.2) in `PlayRouterService`: the shared write, its read back, then `browsingChanged()`.
  Preferences' Browsing box uses it; its behaviour is the same (write, then `browsingChanged()`), plus one read.
- **`ConfigHelper.h`**: `kWelcomeSeen`, `setConfigIntConfirmed`, `setSharedConfigIntConfirmed` (a read back whose miss
  default differs from the value written).
- **Probe**: `pin_settings` pins `welcome_seen` to 1 unless the plan gives it; a JSON `null` unpins any pinnable key, logged
  `key=real` (`OpenPathProbeCore.h`'s `SettingPin`, `applyPinSetting`, `pinSettingsFields`, `ConfigOverlay::unpinInt`). Notes
  `welcome_check`, `welcome_shown`, `welcome_end` (docs/OPEN_PATH_PROBE.md, "Welcome sheet"). `kind=auto` stands where 4.7's
  install kind stood (L1); `via` adds `window` (L8) and `exception`; `welcome_end` adds `readback=`.
- **Tooling**: the self-test's fake probe notes `welcome_seen` in its `pin_settings` line (and `real` for a null);
  `probe_report_check.py`'s census extras drop `welcome_seen`, which `ConfigHelper.h` now names (the census's fixed names and
  their order are unchanged).
- **Tests**: `SimPlaylistWelcomeSheetTests` (540 checks), offscreen with no parent window: preselection over several
  snapshots and values the controls can't hold; Return through the window and through the probe gives Done with the chosen
  values, once; Escape, Command-period, `cancelOperation:` give Skip via key, clicks via button; Closed for the quit and for
  the window, nothing after an end, begun once; Grid swaps the size label, titles and value, and each size moves only its
  key; nothing empty (texts, titles, items, frames inside the content, no label cut short, no overlap, the keys, the default
  button, a PNG as large as the content). 7 of 8 scratch mutations of the sheet fail it; the 8th, the second end guard in
  `-finish:`, is backed by the delivered flag. `OpenPathProbeCoreTests` "pin settings": null and int rows, refusals, null then int
  then null, the overlay unpinned. `WelcomeSheetPolicyTests` (499 checks): Done's words.
- **`check_sdk_free`**: `SimPlaylistWelcomeSheet.mm` in both variants: 40 compiles.
- **Not checked here**: anything in the app, the sheet on a real window, the arrow keys between the radios, VoiceOver,
  full screen, the window closing with it up, the key-equivalent paths through `NSApp` (the tests send through the
  sheet's window). The sandbox notes need an orchestrator launch; Z6 adds the trial.

## 2026-11-18: the welcome sheet re-checks when a hidden panel is shown (Z5 review)

Review finding on Z5. L8 asks for a re-check on a tab reveal and names the mechanism as "`landed()` of a newly visible panel";
the Z5 commit and `WelcomeCoordinator.h` said a revealed tab lands. It doesn't: `landed()` comes only at the end of an open,
the panel opens in `-loadView` whether it's visible or not, and nothing in SimPlaylist ran on a reveal. The JL shell switches
pages by toggling `hidden` alone (every page made up front, hidden), and a tab view puts the selected tab's view back into the
window. So with SimPlaylist on a shell page that isn't selected at launch, the 1 s check noted `reason=hidden`, and a click on
that page in a window that's already key, in an active app, fired none of the coordinator's triggers: the sheet waited for an
unrelated playlist switch, key change, activation or the next launch. Nothing was written meanwhile.

- **Fix**: the view posts `SimPlaylistViewRevealedNotification` (new in `Core/SimPlaylistNotifications.h`, object: the view)
  from `viewDidUnhide`, which AppKit sends to every descendant when a hidden ancestor is shown, and from
  `viewDidMoveToWindow`, each only with a window and nothing above it hidden. The coordinator observes it with its other
  triggers (registered at the first unanswered `landed()`, removed when finished) and schedules a check 0.3 s later for a
  remembered view. The intent of L8 holds; its parenthetical's mechanism is replaced, since a reveal never lands. The view
  stays SDK-free and writes no frame for it; nothing else observes the post, so the controller, the delegate and classic are
  as they were. An answered profile has no observer.
- **Tests**: `SimPlaylistViewFrameTests` (359 checks), in a borderless window never ordered in: a page hidden, put in the
  window and shown posts once with the view as object, a hide posts nothing, the content shown under a page still hidden
  posts nothing, the view's own hide and show posts once; a tab view posts when its tab is selected and not for another tab;
  nothing with no window. Five scratch mutations of the hook (no `viewDidUnhide`, no `viewDidMoveToWindow`, no hidden guard,
  no window guard, a nil object) each fail it. AppKit's descendant `viewDidUnhide` was checked first in a standalone program.
  Nine suites that link `SimPlaylistView.mm` add `src/Core/SimPlaylistNotifications.mm` to `TEST_DEPS`.
- **Not checked here**: the coordinator's observer in the app (it uses the SDK, so no unit test) and the shell's own page
  switch (the shell isn't on this branch). No trial selects a shell page yet: on an `--unanswered` copy with `welcome_seen`
  unpinned and SimPlaylist on a shell page other than the first, the launch should note `welcome_check reason=hidden`, then
  `welcome_shown` about 0.3 s after that page is selected; a hands-on check or a later trial.

## 2026-11-18: the probe writes the welcome lines at the next flush (Z5 review)

Review finding on Z5. `spl_probe::noteWelcome` wrote each line at once (`fprintf` and `fflush` on the main thread). With the
default pin the first, `# welcome_check reason=answered`, comes from the first `landed()`, which `PlaylistViewportSession::open`
calls before `m_sink.reload()` and the first draw, inside `load_view` and a cold trial's window. So from Z5 every armed launch
did one file write between a cold trial's start and its first draw, against the probe's rule that a timing trial does no file
work ("Timing trials"; a cold trial's begin line waits for the same reason). One small buffered write, no `fsync`: likely
microseconds, never measured, as no run has a `welcome_check` line yet. Still, cold rows after Z5 carried a cost those before
it didn't.

- **Fix**: `noteWelcome` keeps the tag, its `t_ns` and the text in memory (main thread, once the interlock has passed, as
  before), and `flush` writes them through `noteAt`, after the first-draw, screen, prepared and sample notes, as the start
  screen note is written. Lines keep the time they came; a report matches by `t_ns`. SimPlaylist's last flush at quit comes
  after `stopWelcome`, so a quit's `welcome_end` still reaches the file. The coordinator, the line names and their fields are
  unchanged; no tooling reads them yet (Z6 adds the trial, which waits in process).
- **Tests**: none added: the change is a buffer in the SDK-side probe, with no pure logic. `build_probe.sh` compiles it.
- **The orchestrator's check** (any armed launch with a panel and the default pin): exactly one `# welcome_check
  reason=answered` line, whose `t_ns` is before the first `draw_b` of the launch and whose place in the file is after the
  launch's first flush (the cold trial's events), not among the startup lines.

## 2026-11-18: a welcome trial drives the sheet in the sandbox (Z6)

p8-design Z6, with L1 (no `new` run), L2 (a browsing-role run on role-pair.txt; skip, classic and style hold K11's marks at
0), L3 (a priming launch 0 before each welcome launch, judged exactly), L4 (`--unanswered`; the trial chooses relative to the
copy's real values), L5 (the probe-only `welcome_fault`, and the writes seen between `welcome_shown` and `welcome_end`) and
L8 (quit's launch 2 runs smoke; listops is held against p4-base in skip and classic only). Probe and scripts only.

- **The trial** (`OpenPathProbe.mm`, kind `welcome`): from the first draw it reads the real store past the pins and the
  overlay, waits up to 10 s for the sheet, draws it into `welcome-<action>.png`, sets its controls (`keep`, or `other` than
  the real value: `OpenPathProbeCore.h`'s `welcomeTrialChoice`) and answers it, Return or Escape as key-downs through the
  sheet's window or a click on Done or Skip; action `quit` leaves it up for the plan's quit. Then the real store again, and
  per run: Browsing pinned on with the default layout (`browsing_on_after`), the role panels' playlists (`role`), the style
  drawn (`applied`). Lines in docs/OPEN_PATH_PROBE.md, "Welcome trial".
- **The writes seen** (L5): `noteWelcome` starts keeping the overlay hooks' writes at `welcome_shown` and stops at
  `welcome_end`, which adds `# welcome_writes keys=`, by name or family (`welcomeWriteName`), so no playlist's name or GUID is
  written. A same-value rewrite changes no file; the census can't see it, this line can.
- **The fault** (L5): the plan's `"welcome_fault": "extra_write"` makes Skip write `display_size` too, a size other than the
  snapshot's, before `welcome_seen` (`WelcomeCoordinator.mm`, under `SIMPLAYLIST_PROBE`). The normal binary's `__text` is the
  same before and after (sha256 of `otool -t` per arch, first 16: arm64 dcf27d43ffdd4628, x86_64 7ccd67dcd7787faf).
- **`measure_open_path.sh --welcome <run>`**, runs skip, classic, browsing, browsing-role, style, quit, pair (new
  `Scripts/layouts/welcome-pair.txt`, two plain panels) and browsing-preset; `--welcome-fault pinned|extra_write` with skip.
  Three launches on one fresh copy: launch 0 smoke with the default pin, `prepare-run --unanswered`, launch 1 the trial,
  launch 2 smoke (listops first in skip and classic; in quit a welcome trial that waits for the sheet again). `smoke-check`
  after launches 0 and 2 (not browsing-role's launch 2: its copy holds the role playlists). The copy is the label's.
- **`probe_report.py --welcome-verdict`** and the report's "Welcome sheet": the checks listed in OPEN_PATH_PROBE.md, the
  census of launch 1 judged with no `migrating` allowance. Flags: a launch with no welcome trial that showed the sheet or
  noted a check other than `answered`. A welcome label no longer gets the "display styles mix" flag (no medians; the style
  run unpins the style on purpose).
- **Tests**: `OpenPathProbeCoreTests` (the picks, 15 choice rows, 20 write names); `probe_report_check.py` with five
  synthetic runs (`welcomeok` skip, `welcomestyle`, `welcomequit`, `welcomerole`, `welcomeon` browsing), each passing, and
  copies with one thing broken: the three negative controls (default pin, `extra_write`, a wrong `expect.writes`), a
  same-value rewrite only the hooks saw, a migration in launch 1, a router mark, a second sheet, a sheet in launch 2, a guard
  line, a Play recorded, style's detection job, browsing-role's lock on Now Playing, and more; the self-test's fake app
  answers the sheet as the coordinator does, and a `--welcome` section runs every run and both faults through the driver.
- **Deviations**: launch 2 runs smoke alone in browsing, browsing-role, style, pair and browsing-preset, where L8 holds no
  listops to p4-base (with role-pair.txt there is no Active panel for listops at all); quit's launch 2 adds a welcome trial
  that only waits for the sheet, so a quick smoke can't quit before the sheet's 1 s check; the trial's choices are `keep` or
  `other` (L4) rather than the design's numbers; the probe-only fault is a hook in `WelcomeCoordinator.mm`, compiled out of
  normal builds.
- **Not verified in the host**: everything. The orchestrator's runs and negative controls are in the commit's
  orchestratorNeeds; `census_spl_allow.txt` is still empty, so a SimPlaylist write at a second launch's quit (anchors) would
  fail launch 1's census until Z1's controls fill it.

## 2026-11-18: browsing-role's welcome run gets a plain panel beside the role pair (Z6 review)

Review finding on Z6. The browsing-role run used `role-pair.txt`, whose only panels are `jl_bind=role:browser` and
`jl_bind=role:nowplaying`. With Browsing off (launch 0's pin; launch 1 reads the copy's absent mode as 0) `findRole` returns
none, so `PlaylistViewportSession::open` returns before `landed()`, and `SimPlaylistPanelSide::landed()` is the only caller of
`welcomeNoteLanded`: no `welcome_check` in launch 0, no sheet in launch 1 (`no_sheet` after 10 s), and Done with Browsing,
what L2 has the run record, never ran. Measured: `p7-bc-rp-off.panels.r1` (role-pair, mode 0) has no `sel_sync` or `playing`
span and two `groups_complete` a=6 (`complete_empty`), panels `ref=none band=browsing_off`. The synthetic `welcomerole`
fixtures and the self-test's fake app noted a check whatever the layout, so neither caught it.

- **Fix**: new `Scripts/layouts/welcome-role.txt`, a plain panel beside role-pair's two; browsing-role takes it. The plain
  panel lands on base's active playlist and brings the sheet; Done turns Browsing on and the role panels make the Browser
  and Now Playing as before. A deviation from L2's wording ("on role-pair"), not its intent: the run still records what Done
  with Browsing makes with role panels in the layout. role-pair.txt is unchanged for `--panels`, `--router` and `--roles`.
- **Tooling**: the fake app notes `welcome_check` only when a panel lands (a plain one, or a role one with Browsing on) and
  counts the sheet's `panels=` from those; the `welcomerole` fixture's `welcome_shown` says `panels=1`, as the coordinator
  counts the panels landed by its check. Self-test: the layout's panels, the dry run and the run copy's layout, and the run
  with role-pair.txt in welcome-role.txt's place (a copy of `Scripts/` in the fake tree) failing on launch 0's check, the
  trial's end and the sheet, with no `welcome_check` in launch 1.
- **Not verified in the host**: the run itself. Side note, not changed here: an Active panel on an empty playlist also
  returns before `landed()` (`itemCount == 0`), so a profile whose only visible panel shows an empty playlist gets no sheet
  until a panel lands.

## 2026-11-18: Preferences shows the welcome sheet again (Z7)

p8-design Z7 and 4.6, with L1 (one wording) and L8 (a sheet test for the Preferences entry). R: Preferences only; opening
the page reads and writes what it did before.

- **The button**: "Welcome Sheet…" (`BrowsingPrefs.h`'s `kWelcomeSheetButtonTitle`) at the bottom of Preferences' Browsing
  box, which grows by one row (238 pt; the side column still ends above the left one). A click calls
  `simplaylist::showWelcomeFromPreferences(self.view.window, done)`.
- **`showWelcomeFromPreferences`** (`WelcomeCoordinator.{h,mm}`): the same sheet on the Preferences window, preselected from
  the values read then, pin-aware (`readStored`, shared with the automatic sheet), the snapshot its writes go by with the
  `welcome_seen` read then. The automatic sheet's attach moved into `attach()`, shared; its notes are byte for byte as
  before. Its answer goes through the same `sheetEnded`: Done writes only what was moved, Skip nothing, both in one
  transaction with read-back, and `welcome_seen` only while it isn't answered (a sheet answered from Preferences before the
  automatic one ever showed counts as answered, as `welcomeWrites` already decides from the snapshot's `welcome_seen`).
  An answer there ends the automatic sheet's watch for the process (`finishForGood`, as the automatic sheet's own answer
  does). The Preferences window closing with it up writes nothing and leaves that watch as it was; a waiting watch checks
  again 1 s later, since the Preferences window isn't one it watches. While a sheet is up, the automatic one or an earlier
  one from here, the button opens no second one: that sheet's window comes to the front (deminiaturized if it has to be)
  and the page's completion waits for that sheet's end. Nothing once quitting, with no parent window, or while the
  Preferences window has another sheet. `stopWelcome` now also ends a sheet up after the automatic watch has finished
  (Preferences' sheet at the quit); with no sheet up it returns at once as before.
- **The page's reload** (D198): at the sheet's end, after its writes and posts, but not at the quit, the page reads again the
  controls of the keys the sheet writes: the Browsing checkbox, Display Style's three pop-ups and their enabled state
  (`-loadDisplayStyleControls`, moved out of `-loadSettings` unchanged), and Display Size. Not the whole `-loadSettings`: it
  would put the stored group presets back into the pattern fields over an edit whose debounced save is still due.
- **Probe**: `# welcome_shown kind=prefs host=- panels=- chosen=-` for this sheet; no plan presses the button, so the
  report's existing checks (one `kind=auto` sheet in a welcome run, none elsewhere) already treat such a line as a fault.
  The timers and settled predicates are untouched.
- **Tests**: `SimPlaylistWelcomeSheetTests` (648 checks) "the Preferences entry": the sheet preselected from nine sets of
  current values shows them (Browsing on, Rows, Grid's tile size, values no control holds), and each answer, written
  against those values, writes only what was moved: nothing for Return unchanged, Escape and Closed, the stray values left
  stored as they are, one key for one change, `welcome_seen` too (last) while unanswered; a second opening preselects what
  the first one wrote, and a value changed elsewhere in between. `BrowsingPrefsTests`: the button's title. The policy's
  "reopened" rows are Z3's.
- **Not checked here**: anything in the app: the button, the sheet on the Preferences window, the window closing with it up,
  the front-bringing of the automatic sheet's window, and the page's reload. Hands-on item "Welcome Sheet… in Preferences".

## 2026-11-18: The sweep removes 1.6.x's group cache rows (Z8)

p8-design Z8 and 2.3 item 3, with L8 (the mark has `us=` and is on the Perturbed list). R: config only; nothing drawn moves.

- **What goes**: every `foo_simplaylist_mac.group_cache.<sanitized name>` row, the JSON layout cache 1.6.x keeps per playlist
  name, read and written by nothing since layouts moved to files (D4, 2026-11-06). `sweepV1GroupCaches` (`SchemaRunner.{h,mm}`,
  pure, beside `sweepScrollAnchors`) lists the domain `group_cache` and deletes only keys that begin with exactly
  `group_cache.`, whatever the list holds: `group_presets`, `group_presets.corrupt`, the bare `group_cache`, `group_caches.*`
  and `group_cache_*` stay. 1.6.x's empty playlist name gives `group_cache.`, which goes. It runs in `runOrphanSweep`
  (`LayoutCache.mm`), right after the anchor sweep, 30 s after the first open, once a session, whatever playlists the host
  lists (the rows are abandoned whichever playlists exist, so the anchor sweep's "no playlists listed" guard doesn't apply).
- **Failure**: a list that fails (no store, or a throw: `listConfigKeysChecked`, new in `ConfigHelper.h`; `listConfigKeys`
  is now it with an empty list for a failure, as before) deletes nothing, and so does an empty one. The deletes go in one
  `configStore::acquireTransactionScope()`; if none opens, nothing goes this session. A delete that fails isn't counted and
  comes round next session, as do rows a reinstalled 1.6.x writes again. One console line with the count when there was
  anything to delete (inside the sweep's `SPL_CONSOLE_ASIDE`, so no listops step takes it).
- **Probe**: a new point, `v1_cache_sweep`: a = keys the list gave (`listed=`, -1 for a failed list), b = rows erased
  (`erased=`), c = microseconds for the list and the transaction (`us=`). L8 names it `v1_cache_sweep listed= erased= us=`;
  it's a TSV mark rather than a `#` note because the Perturbed list (`PERTURBING` in `probe_report.py`) is of marks. It joins
  `PERTURBING` beside `orphan_sweep` (new `SWEEPS`), and like it stays out of `REDRAWS_WHOLE_VIEW`, as it draws nothing. In a
  probe build with the config overlay on (the reference shots), the deletes go to the overlay as every write there does, so
  the real store keeps its rows.
- **Census**: `census_spl_allow.txt`'s first line, `* spl:v1cache`, from the design, not a control: the removal comes in the
  first launch on a copy that runs past 30 s and no launch after it. `probe_report_check.py` holds the repo's file to letting
  `spl:v1cache` through and nothing beside it; the self-test does the same on its fake profile's row.
- **Tests**: `SchemaRunnerTests` "v1 cache sweep": only `group_cache.*` goes, with `group_presets`, `group_presets.corrupt`,
  `scroll_anchor.*` (both kinds), the bare domain name and look-alike names present in a list that holds every row; one
  transaction with every delete inside it; nothing, and no transaction, on a failed list, an empty one, or one with no cache;
  nothing on a refused transaction; a failed delete not counted and taken the next session; the counts. Five mutations in a
  scratch copy (the prefix without its dot, deletes outside the transaction, counting failed deletes, a transaction for
  nothing, a failed list read as empty) each fail the suite. `probe_report_check.py`: the mark perturbs a switch trial after
  `switch_req` and not before it, beside `orphan_sweep` with both named, with a failed list's -1 too, and not a return trial.
- **Not verified in the host**: the delete of a real 1.6.x row through `deleteConfigString` and the transaction's commit; that
  `listDomainValues` on `foo_simplaylist_mac.group_cache` lists exactly those rows (the anchor sweep's reading of the SDK, as
  for `scroll_anchor.g`); that `acquireTransactionScope()` gives a scope (the SDK's example takes one unchecked; a host that
  gave none would keep the rows, read as b = 0 with a > 0 and "Removed 0 of N"). A launch past 30 s on a run copy answers both: `v1_cache_sweep` with b equal to the census before's
  `v1cache` count, and the census after's count 0.

## 2026-11-18: census allowances from Z1's controls (P8 tip)

- **Controls**: Z1's control set (listops, panels typed, chrome and tabs, styles, the hit matrix, bound pair and mixed, role
  pair with Browsing off, smoke) ran once each on the P8 tip's archive (566f7659, the same probe binary as 670da404), not on
  Z1's: Z2's schema and sorted keys and Z8's sweep change what gets written after Z1.
- **What SimPlaylist wrote by itself**: the first launch on every fresh copy (the migrating scope) changed `spl:columns`
  and `spl:custom_columns`, added `spl:columns.pre_ids` and `spl:schema`, and added the anchors by GUID (0 before, 27 to 31
  after). Every later launch on the same copy (styles' 10k and 50k, the hit matrix's app launches) changed only
  `spl:anchors` (the same names, other values). No mode-0 launch showed a `jl:` delta, `spl:other`, `spl:welcome_seen`,
  `spl:v1anchors` or (in launches under 30 s) `spl:v1cache`. These became the `migrating` lines and `* spl:anchors` in
  `census_spl_allow.txt`.
- **Verdicts after the file**: every mode-0 label reads "Profile untouched" (listops 1 of 1, typed, chrome, tabs, pair,
  mixed and role-off 1 of 1, styles 2 of 2, hit 9 of 9), the smoke census verdict is untouched, `--role-panels-verdict` on
  the role-off launch passes, and `# pin_settings` carries `display_size=1` and `welcome_seen=1`. Listops is the same as
  p4-base field for field; every launch had one `# welcome_check reason=answered` and no sheet; no `# guard` line.
- **p8-design section 8 item 1**: the probe's `spl_keys` at the plan's end equals the census after's total of SimPlaylist
  keys present (fixed names plus family counts: 142 and 142 for listops, 138 and 138 for typed), so `listDomainValues` on
  the bare domain lists every key.
- **Mounts**: the first launch mounted the music share's IP mount again (the daily profile's migration had dropped it; the
  frozen base's fixtures still reach it through volume bookmarks), flagged `mounts=new`; every later launch read `same`.

## 2026-11-18: the welcome sheet lets foobar2000 quit; the probe's Return reaches Done (P8 tip gates)

- **Found at the P8 tip's welcome runs**: `--welcome classic` (Done by Return) timed out in launch 1, and the plan's quit
  after it left the sandbox process running with the sheet up (main thread idle in `-[NSApplication run]`, no on_quit).
- **Measured in a standalone AppKit program** (a window, a sheet by `beginSheet:completionHandler:`, an app in the
  background): `[NSApp terminate:nil]` returns at once with the sheet up and never asks `applicationShouldTerminate:`;
  with the sheet window's `preventsApplicationTerminationWhenModal = NO` it asks and terminates. A Return key event reaches
  the default button neither through `-[NSWindow sendEvent:]` nor `-performKeyEquivalent:` (on the window or the button)
  while the window isn't key, which AppKit never makes it in a background app; `[defaultButtonCell performClick:]` does.
- **App fix**: the sheet's window sets `preventsApplicationTerminationWhenModal = NO`. Before it, Quit, a logout or the
  host's own restart did nothing while the sheet was up; now the quit goes on and `stopWelcome()` ends the sheet as Closed
  (p8-design 4.1), so it shows next launch. Classic never builds the sheet (welcome_seen pinned), so nothing else changes.
- **Probe fix**: `-probePressReturn` sends the key event as before (the unit tests' unattached window takes it there) and,
  when that did nothing, presses the window's default button as a key (`probeAsKey:` counts it in the window's key depth,
  so the answer reads `via=key`), only while that button's key equivalent is Return.
- **Tests**: `SimPlaylistWelcomeSheetTests` "nothing empty": Done is the default button and the window doesn't prevent
  termination; with the line taken out, both style rows fail. The sandbox's classic and quit runs are the host check.

## 2026-11-20: P9 in the sandbox: what it measured, and what it found in the host

P9 (`code-reviews/2026-11-05-v2/p9-design.md`, D250-D252) hid Browsing, rebuilt Preferences in cards, added the group pattern,
the header sort and its own window (P9-8), and the shell trial with its Try JL Shell card. The orchestrator's gate batches ran
from the frozen gate checkout, each on its commit's archive: A on 9d9ef06d (`p9t-*`, D301), B on d3f3505a (`p9u-*`, D303), C on
16410813 (`p9v-*`, D306). What each trial checks, and each one's results, are under its own heading in `docs/OPEN_PATH_PROBE.md`;
the group pattern's rules are in `docs/GROUP_SUBGROUP_DETECTION.md` and the shell trial's in `docs/SHELL_HOSTING.md`. The fix
steps' own entries follow as subsections.

### A header sort's cost (P9-7, `p9v-sort`, D306)

By Title, at three quarters down each fixture, own_window on (the shipped behaviour). Times in ms; the main-thread spans are
`sort_snapshot` (the list taken), `sort_apply` (the list taken again and compared, the lock, `undoBackup` and the host's
`reorderItems`, which is `sort_reorder` inside it) and `sort_flush` (the panels' flush of the reorder, with P9-8's window read),
the order is `sort_order` off main, the gap the longest on main while the order was out:

| Step | snapshot | apply | reorder | flush | order (off main) | longest gap | first grouped paint | groups |
|---|---|---|---|---|---|---|---|---|
| 10k, first click | 0.3 | 0.3 | 0.1 | 0.8 | 40 | 10.2 | 2.1 | 1,011 → 9,360 |
| 10k, second click | 0.1 | 0.3 | 0.1 | 1.0 | 27 | 3.5 | 3.6 | 9,360 → 9,368 |
| 50k, first click | 1.3 | 1.9 | 0.4 | 2.1 | 277 | 7.5 | 3.8 | 6,877 → 46,143 |
| 50k, second click | 0.6 | 1.8 | 0.3 | 3.4 | 242 | 6.2 | 5.0 | 46,143 → 46,166 |
| 200k, first click (repeated items) | 2.5 | 7.5 | 3.0 | 5.5 | 1,287 | 14.8 | 10.2 | 27,508 → 81,033 |

- **The order off main** took 27-40 ms at 10k, 242-277 ms at 50k and 1.3 s at 200k, against p9-design section 4's estimate
  (warm, about 130 ms at 50k; cold tags, about 1.1 s). The 200k list repeats the 50k one four times, so its cold reads
  undercount.
- **Main's part** is at most 15.5 ms in all at 200k (snapshot 2.5, apply 7.5 with the reorder's 3.0 in it, flush 5.5), and the
  longest gap on main while the order was out was 14.8 ms. The host's `playlist_sort_by_format` would have put the whole
  format pass on main.
- **Groups split** as N13 said: by Title nearly every group holds one track (10k: 1,011 groups to 9,360). The first grouped
  paint after the reorder stayed at 2.1-10.2 ms with them.
- **Stale headers, P9-8's A/B** (`p9v-ab-*`, ABBA, D306): the stale header time per launch, median, was 300.1 ms with own_window
  off against 115.2 ms on; the on arm's first grouped paint 5.2 ms, against D11's 12.3-14.1 ms for count-changing replaces.
  `result: gain`, so P9-8 stays (N15). In `p9v-sort` (on) no sort step drew a stale header; what stayed was the undo steps on
  the active playlist, one stale draw of 10.2 to 51.0 ms each, which P9-8b's subsection below takes on (untested in the host).
- **Quit while sorting** (`p9v-sort-quit`): the 200k sort aborted 38 ms after the shutdown gate closed and the wait was 37.9 ms
  with nothing left in, once the trial waited out the art loads (P9-F2 below).

### The shell trial in the host (P9-9; D301, D303, D306)

- **R2 holds**: a `UI-Layout.txt` written from outside while foobar2000 runs is still there after a normal quit, so the core
  doesn't rewrite the file at quit when the layout wasn't edited. `main` passed in all three batches: the line launch 1 wrote
  survived its quit, and Back put the layout back byte for byte. So P9-10 went ahead (N15).
- **The live window doesn't react** to the outside write: launch 1's panels a second after it were the same. The new layout
  takes effect at the next launch only.
- **`Mac.UI.layoutID`** (read in probe builds through `configStore::getConfigString`, hashed, never written): the same in every
  launch of every shell run, the shell's launch and Back's included. It doesn't follow `UI-Layout.txt`, and a switch needn't
  touch it.
- **Splitter frames**: the shared `com.foobar2000.mac` defaults read clean (added 0, changed 0, removed 0) in all 30 launches of
  the shell runs, so nothing of the window's frames moved through a switch, the shell's launch and Back.
- **`componentversion`** reports JL Shell under the file name `foo_jl_shell` on the Mac, with its version (0.1.3 for the daily
  build), so the card's gate can compare versions rather than fall back to `jl_shell` resolving.
- **Crash points**: each step fault exited where it should, and the next launch on the same copy ran its plan with nothing of the
  host's in its way and read the mode the table says. `main_restart()` is only counted in probe builds: whether it returns true
  on the Mac, and whether its quit rewrites the file, stay hands-on checks (N14).

### Host facts the fix steps found (D303, D305)

Each is measured in its subsection below; in short:
- **The host's undo and redo on the active playlist arrive as two switches**: `playlist_callback_single` hears two
  `on_playlist_switch` calls and no item event. On a playlist that isn't active, a bound panel hears the undo as a clear and an
  add through `playlist_callback`. So what a panel keeps
  about the list has to end at the reopen the switch handler makes (P9-F1), or the panel reopens the list itself (P9-8b).
- **AppKit parks a default button's Return while its window isn't key**: ordering a window in and `-resignKeyWindow` set the
  default button cell's key equivalent to empty, and `-becomeKeyWindow` gives Return back. A background app's sheet, as in the
  sandbox, never gets it; a user's key sheet does (P9-F3).
- **Art loads stuck in the host's album art manager on a slow share hold the quit's gate** to its 1000 ms limit, not the
  header sort, whose abort ends its work within about 40 ms (P9-F2; D70's known exposure, in the backlog).

### Build speed (D295, D296)

- **Where a builder's time went**, measured on P9-6's six-hour step: the tools took 49 min (three `build.sh` runs of about
  4.5 min, four probe builds of about 4.5 min, self-tests up to 12 min) and the agent's own turns 5.2 h, each turn reading again a
  context full of the probe's large files. So faster builds save little; context size is the lever, and from the next run a step
  with large probe work gets two builders, the code first and its probe trial after.
- **`run_tests.sh` runs the suites in parallel** (7b6c6ce0, 9d9ef06d): up to `SPL_TEST_JOBS` jobs at once (default the CPU count,
  `SPL_TEST_JOBS=1` the old serial run), every suite compiled in parallel with the three script suites alongside, then the
  binaries in parallel; a suite marked `// TEST_RUN: alone` (three, which hold code to millisecond bounds) runs by itself after the
  rest. Each job logs to `build/tests/logs` and prints in suite order, so the output, the PASS and FAIL lines, the exit status and
  `core-deps.txt` read as the serial run's. The test step inside `build.sh` went from about 5.5 min to about 1 min, and
  `build_probe.sh`'s likewise. The sorted PASS list and the whole output with timestamps removed were the serial script's, also
  with `SPL_TEST_JOBS=1`, and the negative controls failed as before. An interrupt stops each process before the kill, and
  `TestHarness.h` line-buffers stdout so a suite's FAIL lines print before a sanitizer's report.
- **Not done**: the self-test's sections in parallel (its sections, 81 at 0014d62a, share one fake tree and depend on each other), each source
  compiled as its own job, and `check_sdk_free.sh`'s two variants side by side, all in the backlog.

### A header sort's mark goes when its sort is undone (P9-F1, D303)

- **Found in the sandbox** (`p9u-sort`, d3f3505a's archive): on the active panel, Cmd+Z and Undo Sort put the order back
  exactly (each undo's order hash equals the earlier step's), but the mark and the chevron stayed (`mark_col=same` after
  both undos and after Undo Sort), so the next header menu checked Sort Descending on a list that wasn't sorted. The
  bound variant passed.
- **Measured** (events of the same run; listops' undo and redo read the same in W1's run and the P9 tip's): Cmd+Z, Undo
  Sort and Redo on the active playlist reach the panels' own callback (`playlist_callback_single`) as two
  `on_playlist_switch` calls and no item event: `cb_switch` twice per step, no `h_removed`, `h_added` or `delta_b`. The
  layout store's callback (a `playlist_callback`) still marks the playlist, so the first switch's handler opens the list
  again for an item event no flush brought (FX5, `openIfDifferent`), and the second opens nothing. M4's clear and add
  are what a `playlist_callback` hears: the bound callback hears a bound playlist's undo that way (`b_edits` 2 in
  `p9u-sort-bound`), which is why that variant's mark ended at its flush. P9-7 ended the mark on a delta that moved
  tracks and on the panel showing another playlist; the active panel's undo is neither.
- **Fix**: `PlaylistViewportSession::openIfDifferent` returns whether it opened, another playlist or the one on screen
  again, and the controller ends the mark on such an open: the switch and set-change handlers and a role target's
  change. The rules are `SortMarkKeeper` in Core/ColumnSort.h (set while the panel shows the playlist; a flush whose
  delta moved the mark's playlist's tracks, another playlist shown, an open from `openIfDifferent` and the column's
  removal end it; a change of tags or another playlist's edit doesn't), which the header sort category now keeps in
  place of its optional. A sort's own reorder still ends the mark before it in its flush, and the sort sets the new one
  after (unchanged).
- **Not changed here**: P9-8 arms Cmd+Z and Undo Sort with the mark live as the panel's own reorder and flushes at once.
  On the active playlist that flush holds nothing, so the list opens again unarmed on the switches' handler: the main
  variant's undo steps read `own_windows` 0 in both arms, and only `bound_undo` is armed. Reported with D303's batch.
- **Tests**: `ColumnSortTests` (the keeper's transitions) and `PlaylistViewportSessionTests` `tableSortMark` (the Rig
  keeps the mark as the controller does: a sort's own reorder; Cmd+Z and Redo on the active playlist as the host sends
  them, made in the fake by going to no playlist and back around the undo in one turn; a switch away and back with no
  edit and a change of tags, which leave it; a bound panel's undo and redo). With the open's note taken out of the Rig's
  switch handler, as before the fix, four checks fail (the active undo's and redo's).
- **Classic**: unchanged. With no header sort there is no mark, and the session's paths are the same (benchmark checksum
  4419639474). Untested in the host until `--sort` runs again.

### The sort quit trial waits out the art loads; its verdict checks the sort's own end (P9-F2, D303)

- **Found in the sandbox** (`p9u-sort-quit`, d3f3505a's archive): a quit while the 200k header sort ran waited the shutdown
  gate's whole 1000 ms (`still_in=4`, `quit_wait` 1002 ms), against N3's "none left, well under".
- **Measured** (the same launch's events): the four places were overscan art loads, not the sort. Four `art_host` and
  `art_mgr_over` spans were begun and never ended (three 592 ms before `gate_closed`, from the scrolled 200k list's
  overscan, one 3.9 s before), and no other span was open. The sort's work ended 32.7 ms after `gate_closed`,
  `sort_order_e` with b = 2 (aborted); on its own the 200k order takes about 1.3 s
  (`p9u-sort`). `stopHeaderSortsForQuit` runs right after `beginShutdown`, 0.9 ms before `quit_wait_b`. The SDK's
  `sort_by_format_get_order_v2` checks the abort per track while it formats (inside `queryMultiParallelEx_` for a pattern
  that reads tags) and at each partition of its sort (foosort.cpp), so it has no long stretch without a check. All 11
  launches of batch B and P8's welcome runs that left workers in at quit had exactly as many `art_host` spans open as
  `still_in` (1 to 5, begun 0.3 s to 45 s before the gate closed). That is D70's exposure: an art call on a slow mount
  that doesn't answer its abort.
- **Fix, in the tooling only**: the quit variant waited for settled, which covers only keys in view, so the click came about
  400 ms after the 200k list's overscan loads went out. It now waits as a plan's end does before its click
  (`sortQuitWaitForArt`: every load out back, overscan's too, and the rechecks stopped, up to 60 s), and `# sort_quit` gains
  `loads_out`, `rechecks_out` and `art_waited_ms`. `--sort-quit-verdict` adds two checks, no art load or recheck out at the
  click, and the sort's work ended at the quit's abort within 500 ms of `gate_closed`, or came back first, before the wait
  ended. The wait check's evidence names who was in when it ended (`art=` open `art_host` spans by thread, `sort=` a
  `sort_order_b` with no end). On `p9u-sort-quit` it now reads: no art fields (a label from before), the sort's end
  passes (`outcome=aborted after_gate=32.7 ms`), the wait fails with `art=4 sort=0`.
- **Not changed**: the product. The sort's abort already ends its work well inside the wait, and an art load stuck in a host
  call on the share can't be ended from here; the gate leaks its `GateHeld` after the wait as before.
- **Tests**: probe_report_check.py, 14 new checks (art out at the click, a recheck, a label from before; the sort aborted
  before the quit, failed, late, still in at the wait's end; art loads in at the wait's end; and each check's evidence).
  The self-test's simulated quit line carries the new fields.
- **Untested in the host** until `--sort --quit` runs again on this archive.

### The welcome probe's Return takes AppKit's key step first; a user's Return already works (P9-F3, D303)

- **Found in the sandbox** (`p9u-w-done`, `p9u-w-mode`, d3f3505a's archive): `welcome_return` read `event=0
  default_before=done key_before=none enabled=1 pressed=0 ended=0`: Done was still the window's default button but had
  no key equivalent, so the probe refused to click and the trial timed out. Escape (skip, pair) passed.
- **Measured in standalone AppKit programs** (scratch only): AppKit gives a default button its Return only while its window
  is key. Ordering a window in (`-[NSWindow _doWindowWillBeVisibleAsSheet:]`, for a sheet and a plain window alike) and
  `-resignKeyWindow` call `_disableEnablingKeyEquivalentForDefaultButtonCell`, which sets the default button cell's key
  equivalent to empty, the cell still the default button; `-becomeKeyWindow` calls
  `_enableEnablingKeyEquivalentForDefaultButtonCell`, which gives Return back. While it is parked, AppKit keeps the default
  button whatever the key equivalent is set to, and the key step gives Return back to it. The public
  `enableKeyEquivalentForDefaultButtonCell` doesn't undo the parking. The sandbox's host runs in the background, so the
  sheet never becomes key: AppKit parks Done's Return and leaves it parked. That is also why the P8 tip's classic run
  timed out.
- **A user's Return works with the code as it is**: the product's sheet code, unchanged, built into a scratch program
  that made itself the active app (keyboard navigation on, the Style pop-up first responder), with the sheet attached to
  a key parent window: the sheet became key, Done had Return, and Return, then keypad Enter, sent through NSApp each
  ended it as Done via key; Escape gave Skip. The same holds when the app becomes active only after the sheet is up:
  `-becomeKeyWindow` gives Return back then. So there is no product change: the cause was the probe's path.
- **Probe fix**: `-probePressReturn`, on a window that isn't key, first takes `-becomeKeyWindow`'s step for the default
  button (`probeUnparkDefaultButton`: the private method looked up by name, probe builds only; without it nothing is done),
  so Done reads as a key window holds it, then the key event and the strict check as before. The step gives back the
  default button cell's Return only: with no default button (Done's key equivalent cleared or another before the sheet is
  ordered in, or the default button taken away) nothing comes back and the probe presses nothing, as a user's key window
  would have no Return for Done either. `# welcome_return` gains `key_window=0|1` and `unparked=0|1` before `event=`;
  probe_report.py's Return check shows them and says when the key step gave Return back, or gave nothing back in a window
  that isn't key.
- **Tests**: `SimPlaylistWelcomeSheetTests` `testAttachedReturn` attaches the sheet as the coordinator does (a parent never
  shown, the sheet off every screen) in the test process, which is in the background: AppKit parks Done's Return (no key
  equivalent, Done the default button). Without the fix the probe's note there is the sandbox's, word for word, and the
  sheet doesn't end; with it, `key_window=0 unparked=1 event=1 ... ended=1`, Done via key. With Done's key equivalent
  cleared before the sheet is attached, or the default button taken away, nothing comes back and nothing is pressed.
  Escape is Skip with Return parked. After `-becomeKeyWindow`, Done has Return again and Return or keypad Enter as the
  window receives them end the sheet as Done. probe_report_check.py: the fixtures carry the new fields; a note with Done's
  Return parked and not given back fails and says why. The self-test's fake writes the note as the probe now does.
- **Untested in the host** until the welcome runs (done, style, mode-one) run again on this archive. Not checked: the real
  foobar2000 with an active window (a hands-on Return on the welcome sheet), beyond the standalone program above.

### A header sort's undo opens its own window on the active playlist too (P9-8b, D305)

- **Found** (P9-F1's note, measured in batch C's A/B on 16410813, `p9v-ab-*`): with `own_window` on, every sort step read
  `own_windows` 1, but the undo steps on the active playlist (`10k_undo`, `10k_undo_sort`, the 50k ones, `200k_undo`) read 0
  in both arms; only the bound variant's `bound_undo` read 1. P9-8 arms Cmd+Z and Undo Sort, with the mark live and its sort's
  undo point, and flushes at once, but on the active playlist the host's undo brings that flush no item event (D303: two
  switches only), so the arming went unused and the list opened again later, unarmed, on the first switch's handler
  (`openIfDifferent`), keeping the old groups up until validation.
- **Fix**: `-undoWithHeaderSortMark` (Cmd+Z and the menu's Undo Sort), after the undo and its flush, opens the list again
  itself through the session's `openIfDifferent` while the arming is still there, and ends the mark when it opened; the
  switches' handlers then find nothing marked since and open nothing. The arming still being there is the test: any flush
  that reached the panel took it, so a bound panel on a playlist that isn't active (its clear and add from the bound
  callback, taken armed by that flush) goes exactly as before, and so does an undo whose flush brought the panel any item
  event. Not after `on_quit` (`hostIsShuttingDown`). The session is unchanged.
- **Unchanged**: own_window off (the A/B's off arm), Redo, a second Cmd+Z, another panel on the playlist, and every undo
  with no live mark still open on the switch handler, unarmed.
- **Tests**: `PlaylistViewportSessionTests` `tableSortMark`: the Rig gains `undoWithSortMark`, the controller's sequence; on
  the active playlist with tableSortMark's model of the host's undo (no playlist active, the undo, the playlist active again,
  in one turn), one open right after the undo, the panel's own window, landing where the row on top was with the starting
  order's group on top, the mark gone, and no open after the switches' handlers; a bound panel's own Cmd+Z is its flush's,
  armed, with nothing opened after. With the Rig's reopen taken out, five checks of the active case fail. The earlier active
  undo case now stands for an unarmed undo.
- **Docs**: OPEN_PATH_PROBE.md's Header sort (the host's undo on the active playlist, P9-8's A/B).
- **Classic**: unchanged: no header sort, no mark (benchmark checksum 4419639474). Untested in the host until `--sort` and
  P9-8's A/B run again: the on arm's active undo steps should then read `own_windows` 1, the off arm's 0.

### The status line host in the sandbox (P9-S; D327, D328)

- **What landed** (D323-D326): the status line host of `code-reviews/2026-11-05-v2/p9s-design.md`. Intake's
  `shared/jl_status_api.h` byte for byte, the model, the pill and its popover, the host, the probe's dummy provider and
  the status trial (S1-S6), two review lows (a883c402, d33fd2d2), then S7 (Rows draws the decorator's row icon) and S8
  (header style 3 asks for its groups' decorations). How it works: `docs/STATUS_LINE_HOST.md`.
- **Builds**: 92 suites at f93ee029, b0d98a48 and 5326b8ff (`SimPlaylistStatusPillTests` 229 checks at the last); the
  release `nm` gates, C5's probe names and the router's, 0 each time.
- **Sandbox gate** (b0d98a48, 2026-11-24 10:31-11:19; batches B and C at once, f93ee029's archive kept for bisecting):
  status plain passed: the storm's 150 fires gave 13 reads in 2985 ms (the bound), `list_draws=0`; the popover opened
  with 3 rows; the quit step read `calls_after_stop=0`, the host's stops 1 after the trial and 2 at exit. Mixed passed,
  C3's hide step included. No provider passed (`panel_hops=0`). The nocoalesce and noguard controls each failed exactly
  their own checks ("control ok"). Decorated passed (List, Rows with S7's icon, List style 3 with S8's groups). Smoke
  passed (prefs clean, manifest unchanged); listops 33/33 and 6/6 checks. C6's pixel comparison of the classic, styles
  and roles sets against 09661567 found no difference; identity hashes 1fb6b587a552, 47bf50e3c049 and 851bfd36b0aa
  unchanged.
- **The panels rule run failed on a probe bug**: its show and put-back checks found another playlist active and the pill
  on a bound panel. The host goes back at launch to the playlist it remembers, by identity (D46), not to `prepare-run
  --active`'s seed. With no candidate showing the active playlist, the fallback picked a bound panel, as the rule says.
  ccc1a0b4 has the trial make the 10k fixture active itself, as the mixed rule does. The re-run passed: the pill on the
  10k panel, the fixture active again at the end, the scratch playlist gone.
- **A repeat with the display off**: a control re-run of the plain status run at 11:25 failed its hit check
  (`scroll_moved=0`) and gave blank pill images. The display had turned off at 11:13. With it off the window server
  updates no window capture and runs no display-linked scrolling. Not a product failure.
- **Crash report**: one, during the listops launch: Album Art's known crash (a null dereference in its fetcher on a
  background queue), not SimPlaylist's. Listops still ended ok.
- **The ghost** (P9S-G): the 10:31 images, display on, showed a piece of an older, wider pill ("50" and a full bar)
  right of the current pill's right edge. From macOS 14 a view doesn't clip unless told, and AppKit backs a drawing view
  with a content layer wider than the view. When the right-anchored pill narrowed, its origin moved right, and that
  layer kept the old drawing past the new edge: only the bounds are drawn again. Confirmed in a scratch program first.
  a5448a76: the pill sets `clipsToBounds = YES`. `testNothingOutsideItsFrame` composites the root's layers with
  `CARenderer` and fails without the fix (183 and 185 pixels outside the frame). The mechanism is in the root
  `docs/TROUBLESHOOTING.md`, "Stale Pixels Beside a Layer-Backed View After It Shrinks".
- **Display-off robustness** (P9S-G, 5326b8ff): the trial records `display=on|off` and `locked` on `trial_begin`,
  `status_hit` and each `status_png`. `wheel_reached` counts the wheel reaching the list's own scroll handling, so the
  hit check has evidence with the display off. `scroll_moved` and the window captures are judged only with the display
  on; otherwise the images are drawn again from the root after a `# status_capture status=failed` line. Those can't show
  a layer's leftovers, so the ghost's absence needs a run with the display on.
- **Follow-up run (5326b8ff)**: all six status runs pass with the display on: plain (`wheel_reached=1 scroll_moved=1
  display=on`, the images `capture=window`), the panels rule, bound-mixed, no provider, and both controls `control ok`. No
  crash report. Nothing sits right of "Probe 3/10" in the images: the ghost is gone. The three images were all dark,
  though: the step took the first in the app's own look (dark, as the system is). It now sets the pill's window to light,
  then dark, as the shots trial does.

### A field refresh storm, measured (P9S-F; D331-D334)

- **Why**: Intake's title fields (`%intake_status%`, `%intake_target%`, `%intake_collection%`) come through
  `metadb_display_field_provider` and call `dispatch_refresh` for the changed tracks alone, at most once a second. Nothing had
  measured what that costs SimPlaylist, or checked C10 (a field change on a list that isn't on screen shows on the switch back).
- **The trial** (cec286f5, 622c817a, 142d024d): `--fields`, a probe-only provider (`%spl_probe_field%`, registered only with
  `SPL_PROBE_FIELDS=1`) in the group header, rounds of 1, 50, 256, 257, 2,000 and all 10,000 rows, contiguous and scattered,
  a ten-round storm of 100 scattered rows once a second, then C10. The verdict judges correctness only. "Fields refresh" in
  OPEN_PATH_PROBE.md.
- **Measured** (2026-11-25, 10k fixture): every round and storm round updated, and C10 passed (22 ms after the switch back,
  through a validation). Main thread per refresh: 1.0 to 3.2 ms; storm p50 2.0, max 2.3. Latency to the headers: 9 to 22 ms.
- **Scattered changes re-read nearly the whole list.** `PlaylistViewportSession::groupsChangedAt` merges the lookup's
  positions into one range, first to last, so 50 scattered rows re-read 9,806 tracks: off main, 7 to 10 ms at 10k. Contiguous
  changes re-read only around them. Kept as it is: the cost is off main and small at this size. Several narrow spans would be
  the change if much larger lists with scattered refreshes ever show it.

## 2026-12-14: The search census and keystroke-cost trial (U1-0)

- **Why**: `docs/design/2026-11-17-unified-search.md` puts facts before any search UI. Nothing had checked whether the Mac
  core resolves `search_index_manager` (master section 13 Q1), what a union index of every playlist costs to build, or what
  a keystroke costs per corpus. The local corpus's shape (U, P or plan B), flag_sort, narrowing and the debounce wait on it.
- **The trial**: `measure_open_path.sh --search`, probe only. A quiet first launch, a reclone, then an OS-cold and an
  app-cold search launch. Each takes the census (5.2) and Shape U's snapshot on main, timed whole, and builds Shape U off
  main, cold then warm. Then a custom index over each fixture's tracks off main, each fixture's playlist index, the library
  index, Shape P and plan B. flag_sort is measured on the two custom indexes. 12 seeded picks are typed at 80 ms a key into
  each corpus, a full pass and a narrowing one, each key aborting the one before. Then the fixed queries, the bare word,
  quoting, a tag edit and an abort storm. `probe_report.py --search-report` gives the 100k figure as a linear fit over the
  custom indexes (the two fixtures' and the union), and the exit's verdicts. "Search trial" in OPEN_PATH_PROBE.md.
- **Choices where the design is silent**: the fixtures are found by name, as every trial's are (the design's U1-0 now says
  so). Query text is logged only as its length and its pick's number. Quoting is tested with `search_filter_v4::test_v4` on
  info the probe gives, so nothing is written for it. The tag edit hints one location nowhere twice, the trial's only write
  (one metadb row).
- **Review fixes, the same day** (a fresh review of 7e36862e):
  - A salted FNV-1a hash of each prefix gave the typed text back a character at a time, so no hash of any text is logged;
    keystrokes match by pick and length.
  - The fit mixed index kinds: Shape U's is now fitted over custom indexes only (`u10k`, `u50k`, the union), the playlist
    indexes kept as their own corpora.
  - flag_sort's first plain search paid the index's warm-up: one untimed warm-up, then 3 alternating repetitions, medians.
  - An aborted keystroke was dropped from the times, hiding the slowest: it now counts as infinite, and `started` is set
    after the worker's pre-check.
  - The shape needs a Shape U build that made an index and keystrokes on it; it is judged by the cold build plus the first
    search, and by the larger of the p95 at N and at the fit.
  - The snapshot's time now holds the library's `get_all_items` and the merge, with ms per 10k tracks.
  - The quoting control is unquoted, with a quoted plain album beside it.
  - The app-cold launch types the narrowing pass first; a gain counts only when both orders show it.
  - Minor: builds after the union say `after_union`, the abort's real offset is logged, a settle that timed out fails the
    report, the workers follow ShutdownGate.h's `GateHeld` rule, the copy is barred before the OS-cold launch, and picks
    whose first word is a query keyword are skipped.
- **The first run crashed, the same day.** aba7a9b2's sandbox run crashed in every search launch: 4 crash reports, each on
  the queue `jl.search.probe`, in the block from the union's first build, `create_index` off main. The last lines before the
  crash were `search_census` (a playlists' union of 80231 tracks, 121.94 ms on main, 41 playlists) and `search_picks`.
  - **The cause**: a deliberate bugcheck. The core spells its message into the stack as one tiny function per character;
    decoded, all four say `FB2K_BUGCHECK__ENSURE_MAIN_THREAD`. A custom index's constructor registers a callback through a
    set whose add and remove both call `core_api::ensure_main_thread`. So on the Mac core 2.26 `create_index` is main-thread
    only, despite `search_tools.h` ("OK to call from any thread"), and the index's release almost certainly is too.
    `knowledge_base/07_DEBUGGING.md` 4.5 has the decoding method, `03_SDK_SERVICE_PATTERNS.md` 13 the rule.
  - **The fix**: every `create_index` runs on main and is timed as main-thread cost (`where=main`): the union cold and warm,
    `u10k`, `u50k` and the tag edit's two. Every index is let go on main: a worker hands the run back to main without
    keeping a reference. Searching stays off main.
  - **New**: Shape U built in slices on main (`union_sliced`: an empty `create_index`, then `add_tracks` 4096 tracks a
    run-loop turn), typed into like the union. And a fourth launch, `search_offmain`, last on the same copy: `add_tracks`
    off main on an index made on main, each step's begin line written first. A crash there is its answer: the driver neither
    retries it nor fails the run, and names the step and the crash report.
  - **The rule**: Shape U needs a main-safe build path, one of these three:
    - a one-shot build within 16 ms;
    - a sliced build whose longest slice is within 16 ms;
    - `add_tracks` off main ok.

    The 1 s rule applies to the fastest such path's wall time plus its first search. With no main-safe path, the verdict
    is "Shape U not main-safe".
- **Run u10-r3 (2026-12-15) ended, all 4 launches ok.** `add_tracks` off main works: an empty index made on main and
  filled off main gives a first search in 720 ms at 80,240 tracks. The core's index can't meet the 30 ms keystroke
  target, the snapshot on main is over 16 ms, and the report's "Shape P" came from a flaw in the exit rule (it never
  checked P). The numbers and what follows from them, two engines chosen by a setting, are the search design's S30.

## 2026-12-16 — Album spacing across List headers

Under album art now reserves caption space before adding the selected gap. The One row
fixture previously shared that row with the caption on short albums, so subsequent
groups, scroll positions and mouse targets moved. Updated only the 18 grouped and
windowed h3 cases in both List golden tables after checking the row arithmetic,
hit testing and rendered captions. The other 78 cases are unchanged.

## 2026-12-16: The search sources' header and its contract checker (U1-1)

- **`shared/jl_source_api.h`**: section 5.4's draft as written, with S23's `badge_note` after `badge`, and the four
  interfaces' GUIDs minted (checked against their comments). Marked as an unreleased layout until SimPlaylist 2.1
  freezes v1. Nothing includes it yet; it was syntax-checked once against the SDK by hand (no diagnostics of its own).
- **`shared/jl_source_contract.h`**: pure C++20, header-only, hidden visibility, `jl_source_contract::v1`. A
  provider's test records its calls as events and `violations()` names each broken rule at the event that breaks it.
  - One addition to the design's event list: `Start`, recorded when the host calls `search()` or `resolve()`. Without
    it a task that never delivers anything couldn't be caught missing its completion.
  - Row counts are kept for kinds 0-31 only (a declared kind fits a 32-bit mask); a larger kind is "kind not
    declared" and isn't counted, so a bad value can't make the checker allocate.
- **Tests**: `JLSourceContractTests.cpp`, each rule with a log that keeps it and one that breaks it; `check_sdk_free`
  compiles the contract header as plain C++.

## 2026-12-16: Search's pure parts (U1-2)

- **`LocalQuery.h`**: what the field's text means to Local. Kinds Empty, Words, Prefixed and Syntax; the core's query
  for each; the words the own index matches; `narrows` over folded words; the label. The rules the design left open
  are its S31 (D482): keywords count in capitals only, words beside a prefix search the own index's eight fields, and
  a double quote splits a value, since U1-0 found no way to quote one.
- **`TextIndex.{h,cpp}`**: the own engine's store and scan, no SDK. Ad hoc at 100k synthetic rows it searched in
  0.3-2 ms, so a plain `string_view::find` is kept; U1-3's trial measures it on the daily library.
- **`SearchSession.h`**: the host's schedule, generations, deadlines, fixed slots, Enter target and line texts, on a
  fake clock, and `searchOrigin`. Its enums mirror `jl_source_api.h`'s; U1-3's host static_asserts them.
- **`SearchElementPolicy.h`**: `searchElementMatches`, an exact compare with `jl_search`.
- **Not built:** `albumQuery` / `artistQuery`. S30 made album and artist ids formatted values, so there is no query
  text to build.
- **Tests**: four suites, about 280 checks; `check_sdk_free` compiles the four headers as plain C++.

## 2026-12-16: The source host and the Local provider (U1-3)

- **`LocalSourceProvider.mm`**: Local as a `jl_source_provider`. Its corpus is the library plus every playlist but
  the live role playlists, read on main in slices of at most 8,192 tracks and deduplicated off main. Each engine is
  built the first time a search needs it: the core's index is made empty on main and filled off main in chunks of
  4,096 (U1-0's path); the own one folds eight fields per track into a `TextIndex`. A dirty corpus is rebuilt at a
  search start, 2 s or more after the last build, and the old one serves until the new one has every engine it had.
- **`SourceHost.{h,mm}`**: the host. It enumerates providers at the first session, reads each one's state and
  debounce at every keystroke, runs `SearchSession`'s schedule on timers, and sends Return through a resolve to
  `showFound`, capped at 50,000. Every provider call is guarded; a provider that throws is hidden until restart.
- **`SearchFold.{h,mm}`**: case, diacritic and width folding through `CFStringFold`, with an ASCII fast path.
- **Rules the design left open** are its S32 (D483). Among them: `get_state` never starts a build, and the engine
  setting's control waits for U2's Preferences card.
- **Quit**: `stopSearchForQuit` runs after the header sorts' stop. It cancels every session's tasks, aborts Local's
  builds and searches, and drops its callbacks.
- **Reread fixes before the first build**: a rebuild that could never take over when the current corpus finished
  an engine after it began; tag refolds lost when a search was cancelled before it ran; an aborted build reported
  as a failure instead of a cancel; words that fold to nothing matching every row.
- **Not run in the app yet**: the sandbox is held by the intake session. U1-4's fake-source trial and the search
  trial's own-index numbers come after it.

## 2026-12-16: The search trial measures the own engine (U1-3)

- **Own corpus**: the `--search` trial builds SimPlaylist's `TextIndex` over Shape U's snapshot on its worker, from
  `ownSearchText` (now in `LocalSearch.h`, so the trial folds exactly what Local folds), and types the same picks
  on it at the same 80 ms. Syntax keys skip it: syntax always runs on the core.
- **Snapshot slices**: a `# search_snapslice` line times Local's way of taking the snapshot, the library's
  `get_all_items` in one turn, then the playlists at most `kLocalSliceTracks` (8,192) a run-loop turn.
- **Report**: four rows after Debounce: the slices (16 ms a turn), the own engine (p95 under 30 ms at N and scaled
  to 100k), the core (each pick's last key p95 plus the 150 ms debounce within 600 ms), and the default engine they
  give. With both meeting their targets, the user decides.
- **Shape rule fix**: the exit rule ended "else P" without checking P. P now has to meet the same two targets (its
  builds within 1 s, its p95 under 30 ms), else the shape is undecided.
- **Local's snapshot fix**: `playlist_get_items` clears its output list (the SDK's retrieve callback calls
  `remove_all`), so Local's slices kept only the last range read, the library's tracks lost with the rest. Each range
  now lands in a scratch list and is appended. The trial's slice loop had the same bug; both found on reread, before
  any run.
- **Not run in the app yet.**

## 2026-12-17: The fake sources and the search host trial (U1-4)

- **Fake sources** (`SearchProbeFake.{h,mm}`, probe build only): three `jl_source_provider`s, Fake A, B and C,
  registered when the launch has `SPL_PROBE_FAKE_SOURCE=1` (`probe_sandbox.sh launch --fake-source`). Each follows
  a script the trial sets: pages, a hang, an error, signed out, a racy late page, a C++ or Objective-C throw.
- **Host record**: in a probe build `SourceHost.mm` records each task and every call in `jl_source_contract.h`'s
  form, and runs `violations()` with the provider's kinds and the host's limit.
- **`search_host` trial**: one host session, Local first, then the fakes. Steps: warm, Local typed through the host,
  a storm of 300 keys 2 ms apart, a flood of 500 pages, a hang to the 15 s deadline, two throws. Verdict and report
  in `probe_report.py --search-host-verdict` / `--search-host-report`; driver `measure_open_path.sh --search-host`.
- **Session fix**: `SearchSession::page` kept counting rows past the limit and reported every page as a change, so
  a flood redrew the line per page. It now takes rows up to `kRowsPerKind` and returns whether anything changed.
- **Status enum rename**: `jl_source_api.h`'s `jl_status` and `jl_status_*` clashed with the released
  `jl_status_api.h`'s `jl_status_failed`; a file including both didn't compile. Now `jl_source_status` and
  `jl_source_*`, values unchanged. TIDAL and Cloud keep their own copies of the values (`ts_*`, `cs_*`), so neither
  breaks.
- **Not run in the app yet**: the sandbox is held by the intake session.

## 2026-12-17: The jl_search element (U2-1)

- **Element** (`Integration/SearchElement.mm`): a second `ui_element_mac`, "Search", answering only to `jl_search`.
  GUID `{27278802-A1B0-41B6-92EA-49B477F2474A}`, final from here: the shell keys its one-of-each rule on it.
- **Layout parameters** (`Core/SearchHostParams.{h,mm}`): `jl_browser` embedded (default) or none, plus the panel
  keys as a panel parses them. The embedded Browser gets `jl_bind=role:browser`, `jl_chrome` at most minimal (an
  element's `none` gives the Browser `minimal`, so its band stays), and the element's `jl_style`, `jl_host`, `jl_slot`.
- **Views** (SDK-free, in `check_sdk_free.sh`): `JLSearchBar` (the field; Return, Esc, Down through the field
  editor's commands) and `JLSearchStripView` (one line per source as the host words it, one notice, a button per
  line, the spinner).
- **Controller** (`UI/JLSearchController.{h,mm}`): field, strip and embedded Browser stacked by frames; the root has
  no intrinsic size and hugs at 1. The host session opens at the first character typed. Return with Browsing off
  says "Browsing isn't available yet" (U2-2 adds the button); with it on, the host's Show runs and focus moves to the
  embedded Browser's first row. A typed change that leaves the query the same (a trailing space) doesn't drop the
  Show's outcome, since the host keeps that Show.
- **`isVisibleBrowserPanel`** on the panel controller: a role:browser panel in a visible window, not hidden. Used
  for `jl_browser=none` ("This layout has no Browser panel" with Copy Browser Panel Line), and by S21 in U2-2.
- **Not run in the app yet**: the sandbox is held by the intake session. The `search_flow` trial is the next commit.

## 2026-12-17: The search flow trial (U2-1)

- **Layouts**: `search-browser.txt` (`jl_search` alone) and `search-split.txt` (`jl_search jl_browser=none` beside a
  role:browser panel).
- **`search_flow` trial**: types the search trial's picks through the element's field editor (`insertText:`) and presses
  Return through `doCommandBySelector:`. The strip's Local count is checked against a reference index the trial builds
  over Local's corpus with the pinned engine. Then 14 Shows near 10k hits (alternating pair), 50k and the largest; Cmd+Z;
  an empty Return; Return in the Browser (the router's fork, recorded); a drag read back through `readEntities`.
  Browsing off: typing and the "isn't available" notice.
- **Report**: `probe_report.py --search-flow-verdict` / `--search-flow-report`. Return to the first grouped draw is timed
  from the Return to the first grouped draw after the Show's flush, so a redraw of the old list doesn't count.
- **Driver**: `measure_open_path.sh --search-flow`, three launches (Browsing on, off, and the split layout), own engine.
- **Not run in the app yet**: the sandbox is held by the intake session.

## 2026-12-17: The completion hop's crash, and the first runs in the app (U1-4, U2-1)

- **Crash**: the first sandbox runs of `--search-host` and `--search-flow` crashed foobar2000 within seconds, in
  `deliverNow` (EXC_BAD_ACCESS in `std::remove` over Local's live tasks). `deliver(const JobPtr &)` captured its
  parameter in the main-queue block, and a block captures a C++ reference as the reference: `flushPending`'s local
  vector was gone by the hop. The block now holds a copy (d460aa31). Five probe helpers had the same shape and take
  their run by value. A new suite, `block_captures` (`Scripts/check_block_captures.py`), fails on any block literal under
  `src/` that uses a reference parameter; `knowledge_base/16_BLOCKS_AND_CPP_REFERENCES.md` records the rule.
- **After the fix** (12:27, load 15-35 from other sessions): `search_host` ran its 273 tasks per source and 75 cancelled
  Local searches without a crash; `search_flow` passed every step with Browsing on (8/8 picks, 14/14 Shows, undo, empty,
  fork, drag) and off (typing, the prompt with both buttons). The split launch didn't run: the daily foobar2000 was
  restarted and its Preferences opened during the off launch, and the guard stopped there.
- **The host trial's two failures were the trial's**: 12 of 121 keys typed a space after a word, which leaves the
  normalized query as it was, so no search starts; they read as aborted and made the p95 inf (the slowest real key took
  11.84 ms). They now log `same=1` and leave the p95. The storm's paged script sent 3 x 4 rows, over the limit of 10, so
  the one task it doesn't cancel broke OverLimit in Fakes A and B; it is 3 x 3 now.

## 2026-12-17: Browsing turns on, and Cmd+F finds the search field (U2-2, U2-3)

- **`kBrowsingOffered` true**: an unpinned switch is read from the store again; the role bands say "Browsing is off"
  with [Turn On…], which opens Preferences.
- **Preferences card "Browsing and Search"** (7th column card): D210's checkbox and note through a restored
  `storeBrowsingMode`, the search engine pop-up (foobar2000 / SimPlaylist (fast), a `kPrefsControls` row), and Copy
  Search / Browser / Now Playing Panel Line. Opening Preferences writes nothing.
- **`jl_search`'s prompt**: Return with Browsing off shows design 3.2's text with [Not Now] [Turn On Browsing]; the
  strip wraps a prompt and puts its buttons on a row under it. Turn On writes the switch alone and, once the router has
  applied it, runs the same Return.
- **Show in Browser (S21)**: offered, and Option+Return shows, only with a Browser panel the user can see somewhere in
  the process; otherwise the item is absent and Option+Return beeps.
- **Cmd+F (U2-3)**: with a `jl_search` visible in the window, Cmd+F in any SimPlaylist panel or inside the element
  focuses its field with the text selected; otherwise the core's search item runs as before. The rule and a weak registry
  of elements are in `SimPlaylistMenuSearch.h`.
- **Probe**: `search_flow` mode 0 now clicks [Turn On Browsing] (`turn_on`: the switch the only config write, the Browser
  made at the click, the Return shown) and then forks (`np_made`: Now Playing made by the first Play); its launch
  seeds only the old key and leaves the switch unpinned. `--browsing-hidden` logs `build_offered`: the bands then show
  [Turn On…], and the `new` run is a negative control.
- **Untested in the app**: the sandbox is held by the intake session's rerun.

## 2026-12-17: The review of S31-S35, and the own engine as default (D499, D500)

- **Default engine**: SimPlaylist's own index (`kDefaultSearchEngine` 1); both engines met their targets and the user
  chose (D499). The probe pins it only when a plan does.
- **Local on an empty corpus**: "No Media Library folders" only for a current, finished, clean snapshot with no tracks;
  a snapshot started clears the dirty mark, so a rebuild that is still empty says so again.
- **Focus after a kept Show**: once Return's Show lands, focus moves to the Browser only if the field wasn't edited in
  between.
- **Visible means some area left**: with `clipsToBounds` NO, the default, `visibleRect` isn't limited to the view's own
  bounds (a 200x100 view in a 400x300 window reports 400x300; knowledge_base/17), so a pane collapsed to no size still
  read as visible. Cmd+F's
  registry and the Browser panel check intersect it with `bounds` (`viewHasVisibleArea`), checked against collapsed,
  out of the window, a clipping parent and a scroll view's clip.
- **Cmd+F's registry in order**: an `NSHashTable` iterates by hash, so "the first registered" wasn't; a weak
  `NSPointerArray` keeps registration order (8 owners created and registered in reverse, the first wins).
- **Router trial under S21**: launch 1 (base layout, no Browser panel) checks that Option+Return does nothing and the
  item is absent; launch 2 moves to `role-trio.txt` (a plain panel plus the two role panels) and runs `key_show` there
  with the Browser panel in view. The report holds each launch's `browser_panel` to 0 and 1.
- **Hint**: the empty field reads "Type to search. Return shows the results in the Browser."
- **Untested in the app**: the sandbox is still held by the intake session's rerun.

## 2026-12-18: The Browser band's memo (W18b)

- **Where the 200k Show's block went**: of w18bpre's 38.7 ms block, about 32 ms sat in an unmarked gap inside the delta,
  and the flush ran another 32 ms after its draw, outside the gate. Both were the role band's label check (K18):
  `heldLabel` hashes every track's path (`playlist_get_all_items` and FNV-1a over each `trackKey`), and the band is read
  twice a Show, in the open (`SimPlaylistPanelSide::showing`) and in the flush's tail (`refreshRoleBandForChanges`). The
  stores the design named (anchor, layout file, parking) cost about 0 ms there (D542).
- **The probe (step 0)**: `band` and `band_hash` spans; `band` joins the panel's work on main, so the tail read is gated
  too and w18b0, not w18bpre, is the baseline. `browser_show` gains `band_ok` and `hash_us`; `# browser_band` holds a
  same-count undo and redo after step 12 to a plain band and the label back; the router's `browser_undo` waits for each
  key's flush and gains `band_undo_ok`/`band_redo_ok`.
- **The memo (step 1)**: `Core/RoleListMemo.h`, two entries of (playlist, the origin's generation, count and order hash,
  the layout store's mark sequence). Made when SimPlaylist's router writes an origin over a list it has just added (the
  `hooks.mark` PropertySet hook, every build), or when a hash finds the list held; good while
  `GroupCacheStore::markedSince` says no item event marked the playlist since. It never says "not held", so a miss only
  costs the hash. `layoutMarkSequenceIfStore`/`layoutMarkedSince` read the store without making it.
- **Not covered**: Shows by TIDAL or Cloud Streamer through their own router instances (D218) aren't heard, so the band's
  first read after one still hashes once. The first read after a launch hashes once too.
- **Untested in the app**: `--browser` and `--router` runs are pending.

## 2026-12-19: Result sections, row verbs, drags and the Local split (U3-1)

Design S40 records U3-1 as built. Parts P0-P6, each gated by the coordinator's sandbox runs (run14 the baseline on
67a348aa's product code, run15-run21 after each part). Numbers below are from those runs' reports.

- **P0, the core gate through the host**: `--search-host --engine core`; a key the 150 ms debounce swallowed is
  `started=0` (no time, not aborted); a key is timed at Local's first track page (`track_ms`). Baseline: own p95 6.96 ms
  (8.68 scaled to 100k), core last keys p95 456.51 ms against 600.
- **P1, rows and the layout rule**: `Core/CorpusDedup.h` (Local's dedup, used by Local and both probe references); the
  session keeps up to 10 rows per kind and source; the no-reflow layout; stale rows; the 150 ms syntax debounce under
  the own engine. run15: flow 3/3.
- **P2, Local's albums and artists**: a second hop after the track page, grouped from the first 2,000 hits; "N+" past
  that window. run16: 78,098 hits read "10+ albums, 10+ artists" (the index's 22,192 and 13,576). Grouping over 109
  keys: p50 about 0.3 ms, p95 5.6-6.4 ms, max 6.8-7.8 ms (run16-run20); `on_done` p95 13.9-16.7 ms against the track
  page's 9.2-10.0 ms.
- **The Hang edge (P2 follow-up)**: u31p2's own run read "isn't answering" at 14999.77 ms. The host's clock is whole
  milliseconds, floored, so a search expired up to 1 ms early. It now expires past the deadline (6c65c0af).
- **The own local step's longest pass** (19.10 ms baseline, 1.66 P1, 24.86 P2, 20.00-28.29 since; not gated): it holds
  none of Local's deliveries (each under 0.1 ms, at other times, since d7938138 logs them). Still not attributed.
- **P3, the sections over the Browser**: `JLSearchResultsView`, the alpha-0 cover, keys, focus, accessibility, the
  strip's left-click, a fifth flow launch inside JL Shell. run17: flow 4/4 with the shell; listops 33/33 steps and 6/6
  checks; refshots classic 29/29, styles 19/19, roles 13/14 (the known band, D515); benchmark 4419639474.
- **A spinning timer (P3 review)**: `nextWake` offered a "still searching" time already past, so with a deadline over
  15 s (TIDAL's 30 s) the main queue spun from 15 s to the deadline. From U1; fixed with a 30 s deadline test
  (7c741379).
- **P4, row verbs**: `playFound`, `queueFound`, Local's container resolve. run18: flow 4/4, router pass, refshots and
  benchmark as run17. In run21 a track row plays in 1.3-1.9 ms; an album (60 tracks) and an artist (162) show in about
  105 ms, Local's pass over the 80k corpus 43 ms (the plan guessed 100-250 ms); Show all (75,336) in 524 ms.
- **Glass off (P4 review)**: run18's Glass-off shots had no field or strip. From macOS 14 a view doesn't clip unless told,
  and the results' fill drew over them. The results view now clips (b74ae7ca); "Field and strip drawn" checks every PNG.
- **P5, track-row drags**: one item as a panel's one-track drag, Copy only; mac-volume tracks as promises. run19: flow
  4/4 with the drag; the sandbox's row is a promise. A press then a refresh no longer drags another row (267549bb).
- **P6, the Local split (H7)**: Library and Elsewhere from the strip's menu, off by default. run20: host own and split
  pass; core and core split fail only the known Hang row; router, listops, refshots and benchmark as before; flow's split
  launch passes. The sandbox's 15-file library matched none of the picks, so Library ran with 0 hits there.
- **The "regression" that was noise**: run20 failed "Sections while typing" at 21.36 ms, its rerun at 20.98 and 16.25 ms,
  while a P5 build passed beside it. The sections line gained the busy attribution (2244a18b). run21 ran the builds
  interleaved on a calm machine: P6 5/5 twice, pick medians 13.55 and 13.13 ms, none at 16; P5 medians 13.67 and 13.56
  ms, one run with two picks over 16 (max 18.28). The check is wall time near its line; see OPEN_PATH_PROBE.md.
- **Two P6 review fixes**: a split launch fails when its probe refused the pin or didn't split (149563c5; P5's builds now
  fail it, as they should); a split change drops the focused row and selection and moves focus from the rows to the
  field (764f5afc).

| Part | Own p95 ms (at 100k) | Core last keys p95 ms | Flow Return p95 ms (flow / split) | Picks' longest pass, median ms |
|---|---|---|---|---|
| Baseline | 6.96 (8.68) | 456.51 | 88.5 / 64.0 | - |
| P1 | 9.80 (12.22) | 451.58 | 68.0 / 59.9 | - |
| P2 | 9.95 (12.41) | 465.13 | 88.0 / 85.6 | - |
| P3 | 9.37 (11.69) | 453.91 | 67.6 / 64.0 | 10.14 |
| P4 | 9.53 (11.89) | 464.88 | 88.3 / 82.6 | 12.74 |
| P5 | 10.01 (12.48) | 457.38 | 89.3 / 86.6 | 12.91 |
| P6 | 9.22 (11.50) | 454.69 | 89.9 / 83.7 | 13.41 |
| P6, run21 | - | - | 86.6 / 85.4, 87.4 / 85.5 | 13.55, 13.13 |

- **Targets**: own under 30 ms, core under 600, Return under 100 at 10k warm, a pick's longest pass under 16: all met
  in every part's run but the wall-time outliers above. The own p95's rise from the baseline (about 7 to 9-10 ms) isn't
  attributed.
- **The split's host numbers**: Library p95 9.12 and 10.42 ms, Elsewhere 13.86 and 14.35 ms (run20, run21; 17.90 at most
  scaled to 100k); under core 458.39 and 458.42 ms.
- **Core's Hang row** fails as on the baseline in every run: the hang step's longest main pass 20.28 ms on the baseline,
  21.78-29.74 ms after.
- **Noted in review, not fixed**: a large container's queue loop on main; `act()` throwing inside `on_resolved` leaves
  the spinner; a duplicate location and subsong in a section plays from the first; the drag promise isn't withdrawn
  after the drag.
- **In the app**: the coordinator installed 764f5afc; the hands-on check is pending. The U3-1 exit run follows.

## 2026-12-19: Back to the results, and a result's drop on a file target (S43 K1, K4)

Design S43. Commits c3318556 (K4) and 635975b1-e8fa551a (K1, its review's fixes in cec685ac). Sandbox runs k1-*, k1b-*,
k1c-* and k1d-*; the last two passes of the search flow (k1d) pass all five rows, and the recur check four of four
(search_flow_splitlocal has no sections line, so it isn't one of them).

- **K4**: a drop that takes file URLs alone reads the right file from a result row (`url_same=1 stats_known=1 via_link=1`),
  so nothing in SimPlaylist's drag changed. What a plorg drop does with it is plorg's.
- **K1**: the router trial's `key_delete` and `browser_drop` and the flow's `browser_back` (nine cases) pass. With
  Browsing off, the list operations are field for field those of U3-1's exit.
- **foobar2000's own commands in the Browser**: the main menu has no Remove or Crop item and Cut is disabled there, and
  nothing in it is bound to Backspace or Forward Delete.
- **A rebuild changes the corpus with no new search** (the review): a search of a changed library starts the rebuild and is
  served by the old corpus, so the same Return after the rebuild was taken for a held Show. The Show key now has the id
  of the corpus its resolve read.
- **A key sent through `[NSApp sendEvent:]` alone goes nowhere in the sandbox**: the app is never active and has no key
  window. Local key monitors do see it, but no first responder does, so the first version of the repeat check passed with
  nothing proven; its control caught that. `flowSendKey` now gives the event to the window too.
- **`hasPrefix:@""` is NO**: the control's text can be one character long, and what a Backspace leaves of it is empty.

## 2026-12-20: Filling the Browser while typing, and the search settings (S43 K2, K5)

Design S43. Commits 62926ad0-56ad3aff, the ceiling in 7d92f87f, the review's fixes in 0bb60bc5 and 3cd9a5cc, the timing
rule in f41c9803. Sandbox runs k2a-* (the 30,000 ceiling) and k2b-* (two passes, all six launches and Preferences pass).

| Fill | Tracks | Show ms | Refresh ms | Longest pass ms (two runs) |
|---|---|---|---|---|
| near the ceiling, three each | 14,558 | 2.25-2.46 | 0.90-1.10 | 9.27, 13.00, 13.31 / 8.95, 12.31, 13.59 |
| between them, two each | 10,821 | 1.76-2.23 | 0.84-0.96 | 8.88, 11.96 / 11.84, 10.91 |
| the launch's first | 10,821 | 1.60, 1.79 | 1.00, 1.13 | 45.02 / 32.58 |
| a key every 80 ms | 10,847 | 2.40, 2.82 | 1.13, 1.15 | 24.78 / 22.86 |
| Down before the fill | 10,821 | 1.94, 2.62 | 1.31, 1.50 | 29.73 / 30.10 |

- **What grows with the tracks** is the Show call (about 0.19 us a track) and the panel's refresh (about 0.07). Drawing the
  Browser and handing it to the window server costs about 8 ms at any count.
- **The wait at the commit isn't the removal's CATransaction.** A removal's refresh runs between an explicit begin and
  commit, which ends the outermost transaction and draws there and then. The third near fill of both runs had a
  transaction open already, so its flush drew nothing (1.1 ms), and its draw right after waited 6 ms all the same.
- **Two draws in one pass**: a fill is drawn at that commit and again when the group headers land or the focus moves.
- **Over the ceiling the results wait for a pause.** A text's first letters often match more than 15,000 tracks, and
  brought the results up for a key or two at the start of most searches.
- **AppKit tells no text change for marked text**, so nothing is searched while an input method composes, in both modes. A
  composition ended by `unmarkText` with its text kept tells none either; the field compares its text when one ends.
- **No test yet**: Instant with the split on, Down with a failed search or a library still loading, the mode changed with a
  fill pending.

## 2026-12-20: Album and artist links (S43 K6)

Design S43. Commits 767ee1d4-580b01b1, the review's fixes in 6b7142b6, the trial's in c579d964 and f19b2286, the redraw
in 9a90a281, the state save in 1cde30ae. Sandbox runs k6c-* on 1cde30ae: the first search flow passes all seven launches,
the second all but "Sections while typing" (below); reference shots and the benchmark's checksum are unchanged.

| Link clicked in | The Show after the click | Of it the double-click wait |
|---|---|---|
| the Browser | 623-626 ms | 500 ms |
| a playlist panel | 624-730 ms | 500 ms |
| JL Shell's Playlist page, Local's corpus let go | 726-727 ms | 500 ms |

- **A track just added needs a second resolve**, which waits for Local's new corpus: it came as fast as the shell's first
  Show. A track taken out of every playlist stays in an artist's Show until Local's next rebuild, as in any search.
- **macOS saves its windows' state in whatever pass comes** (`NSPersistentUIManager`, for "reopen windows"): 4 to 26 ms of
  waiting for the window server. It failed the Instant timing check, before K6 as with it. The probe times it apart, and
  a pass that waits 6 ms or more now leaves the main thread's stack (`main_blocked`), which is what found it.
- **The host's focus callback comes after an edit's own pass**, which read the same focus, and the panel then drew its
  whole list again: 12 to 16 ms of CPU in the first fill after Return, about 8 without it. Older than K6.
- **The result sections' own refresh is near the limit while typing.** "Sections while typing" failed in 1 of the 2 final
  flows, and then, the build before K6 and K6's run in turn, in 2 of 4 launches each. Each failing pass had no key in it:
  it fills and draws the sections, 12.5-13.4 ms of CPU (17.6 once) and 3.8-5.3 ms of waits against 16. Open, in the backlog.
- **The sandbox can't judge** the underline's look, the hand cursor or the feel of a real double-click. "Local split shows
  an album from both sources" is not tested: no album or artist of the clone is in both.

## 2026-12-20: The results while sources stream (U3-2)

Design S42. Probe only: commits bc67982f-ad5bd437, the fixes in 2935007d; the Release binary is unchanged. Sandbox runs
u32b* on 2935007d: the stream trial twice, the host trial and the search flow's seven launches pass.

| In the stream trial | Launch 1 | Launch 2 |
|---|---|---|
| Filled rows that kept their place, over redraws | 758 over 280 | 758 over 278 |
| A source's own rows moved up at its end | 6, at most 7.1 ms after they were drawn | 6, 7.9 ms |
| Return on a row to its tracks, through `resolve()` | 103-105 ms | 104-104 ms |
| The pass with the most CPU and waits | 18.81 ms | 27.47 ms |
| A refresh of 34 lines, mean and most | 1.50, 3.98 ms | 1.54, 3.95 ms |

- **What a constructor at load sets must not be a plain global of another file.** The fakes' identities were set from
  `OpenPathProbe.mm`'s initializer, and `SearchProbeFake.mm`'s own then built the array over them. The host read three
  plain sources, and 8 of 12 checks failed in the first run. No unit test could see it. The slots are made at first use
  now, and the trial prints what the host read of each fake.
- **A retry can hide the failure it retries.** Two steps are typed again when their events come in the wrong order. Now every
  try has its own lines and all of them are judged.
- **The long passes wait for Core Animation,** not for SimPlaylist: all 20 stacks of waits over 6 ms are in a commit or a
  display, for a layer's drawing surface (`CABackingStoreGetFrontTexture` in 16).

## 2026-12-20: Columns in Rows, and the Columns page (S44 K3)

Design S44. Commits 20d82b70-5fd34145, the review's fixes in b4fa1bf1. Sandbox runs k3a* on 5fd34145 and k3b* on b4fa1bf1:
reference shots and the benchmark's checksum unchanged, every trial passes but the search flow's two timing checks (below).
They also close U3-2's regression rows (D599).

| Rows flick, longest draw (limit 8.3 ms) | 10k | 50k |
|---|---|---|
| Duration alone | 3.1 ms | 3.7 ms |
| Album, Date, Codec, BPM, Duration | 4.8 ms | 4.5 ms |

- **Escape in a table's field doesn't send `controlTextDidEndEditing:`.** The table takes the edit back by itself, so what
  waits for the end of an edit must also watch `control:textView:doCommandBySelector:` for `cancelOperation:`.
- **A save can give ids to rows a table already shows.** With custom columns stored without ids, the first edit's save gave
  every entry one, and the next edit, begun before the table was read again, no longer found its column.
- **A check that nothing is written proves little where nothing would be.** The styles trial's previews wrote nothing with
  Rows' columns read-only or not, as none were stored. Its launches now store a document an ordinary load copies aside, and a
  build with the fault fails both.
- **"Sections while typing" and Instant's near-ceiling check failed by CPU alone,** 17.6 and 29.9 ms against 16, on a machine
  slower than in the morning. Run in turn on one machine, before K3 and with it, two launches each:

| Worst pass, CPU and waits | Before K3 (2935007d) | With K3 (b4fa1bf1) |
|---|---|---|
| Sections while typing | 17.8, 16.0 ms | 18.2, 21.5 ms |
| Instant, the fills near the ceiling | 33.8, 30.3 ms | 29.0, 38.9 ms |

  Both builds fail alike, so it isn't K3's. In the morning 2935007d passed both, at 14.6 and 13.8 ms. What slowed the machine
  isn't known; macOS's `signpost_reporter` and OrbStack each took close to half a core afterwards.

## 2026-12-22: The search host for remote sources (S47)

Design S47. Unit tests only: no remote source ran against it, and the wiring in `SourceHost.mm` has no test of its own.

- **A provider's `on_done` isn't the place to call it back.** The states are read a main-queue turn after a search ended signed
  out, through the poll's timer. Read at once, the provider's `get_state` would run inside its own `on_done`, and a source due
  at that moment would start its search there.
- **Nothing extra stops a loop.** A search starts again only when a source's state changes to ready, so one that ends its
  searches signed out and reads ready stays as it is. If another source's poll read it as signed out while its search ran, it
  gets one more search. A provider whose state goes back and forth would be searched at each change to ready.
- **The order's rule is in `SearchSession.h`,** by GUID text, so a table test reaches it with no SDK.

## 2026-12-22: The Behavior preferences page (S47)

Unit tests and offscreen renders only: the page wasn't opened in the app, and the prefs trial wasn't run on it.

- **Why.** SimPlaylist's page keeps what the list looks like; what it does went to a page of its own. At two columns the main
  page is 1273 pt high with its columns ending 33 pt apart, and Behavior's cards are 655 and 595 pt.
- **One card a column, at every width.** The Behavior page stays 660 pt wide: two cards have nothing to fill a third column.
- **Each row of `PrefsControls.h` names its page.** The page tests hold that a row's control is on that page once and on the
  other never, and the prefs trial's drive looks for it there.
- **An observer left on a field counts later edits too.** The trial's 1c step now edits the header field, which the open's
  end-of-editing count already watched. The count is taken off before 1c, or 1c's end of editing would pass for the open's.

## 2026-12-22: Tags edited in the list (S47)

Unit tests only: no tag was written by foobar2000 yet, and the sandbox trial comes next. `docs/TAG_EDITING.md` has the design.

- **Leaving saves, as Finder's rename does,** and only if the user left. AppKit ends a field's editing before the view is
  taken out of its window, with the window still set, but after an ancestor is hidden. So the save waits one main-queue turn
  and then looks whether the view can still be seen.
- **`-selectText:` on a field that has the focus ends its editing.** Called after `-makeFirstResponder:`, which selects the text
  already, it sent `controlTextDidEndEditing:`, and the field closed and saved as it opened. The window-less tests passed;
  only those in a window saw it.
- **A cell's `drawingRectForBounds:` doesn't place its editor.** AppKit gives the editor the cell's whole frame, so the text
  moved by a point as the field opened. The cell insets the frame in `editWithFrame:` and `selectWithFrame:` too.
- **The click waits where a link's does.** One timer, one monitor and one list of what cancels serve both, and the request for
  the tag keeps them until its answer, so a key pressed while a slow file is read still cancels.
- **An empty component field looks like a missing tag.** Both format to nothing. The worker puts a mark under the name in a
  copy of the info and formats it: a tag's name shows the mark. Whether a component's name doesn't is for the trial to show.

## 2026-12-22: The first tag editing trial, and the key's two names (S47)

s47tag on 4b02e18e ran all 68 cases. The fixes below have unit tests only; the trial hasn't run on them.

- **The Key column showed nothing for most MP3s.** foobar2000 gives an ID3 tag's TKEY as `INITIAL KEY`, and `%INITIALKEY%` finds
  only a field of that very name. In a real library's metadb 10,643 MP3 and 1,616 AIFF tracks have `INITIAL KEY`, 25,963 FLAC
  and 155 M4A `INITIALKEY`, 18 MP3 `INITIALKEY`, 17 FLAC and 26 WAV `INITIAL KEY`. An edit there started empty and added a
  second key as a TXXX frame.
- **A built-in column's pattern is stored with the layout,** so a new template alone reaches nobody who has the column. The old
  pattern is replaced at load, by id or, from before ids, by name.
- **The writer picks the name, not the request.** It has the file's own info, so a key another program added under the other
  name since isn't doubled.
- **A blank value has no text to click.** Rows draws nothing for one, so the slot takes the click. A dash there would have
  changed how every row with a missing value looks.
- **The host says success (0) when the filter writes nothing.** Only the filter's own step tells such a save from a write.
- **A pinned layout isn't enough for a custom column.** One missing from the catalogue counts as deleted and is dropped, so
  the trial's never showed. A user's custom columns are in the catalogue and aren't affected.
- **A trial with no volume may not show a cloned playlist.** With no bookmarks the cover lookup still listed a folder on the
  mount, by its path.

## 2026-12-23: Date, genre and BPM links (S48)

Unit tests only. The link, the menu and the two search prefixes haven't run in foobar2000.

- **A cut text is a little narrower than its cell.** `NSStringDrawingTruncatesLastVisibleLine` drops whole glyphs, so a centred or
  right-aligned text that is cut starts some points into the cell. `drawing::partRects` measures the cut line itself with
  CoreText. AppKit sometimes keeps a glyph more, so there a genre's place can be a few points off; uncut text is exact.
- **A Genre cell is several links but one text to edit.** Press and release had to be compared as links, not as places, or a
  slip from one genre to the next would have opened the tag's field with clicks set to edit.
- **foobar2000 joins a tag's values with a comma and a space,** and a genre can have a comma in it. So the parts come from the
  track's values, matched one after another in the drawn text; a text that isn't exactly those has no link.

## 2026-12-24: The source lines by keyboard (S49)

Design S49, rules in `Core/SourceWalk.h`. Unit tests only: the element's part in `JLSearchController.mm` has no test of its own,
and neither the keys nor VoiceOver were tried in foobar2000.

- **Putting the mark back can start a fill.** In Instant every change of the marked source asks for a settle. After a source whose
  own settle has come, the Browser takes the focus first and the mark put back counts as settled. After one only passed over, the
  mark goes back first, so its pending settle is cancelled and the first source's runs, if it hadn't.
- **A row's focus marks its source,** so a walk that ends in the result rows puts the old mark back first and takes that source's first row.
- **A field editor's command doesn't say how the key was pressed.** Ctrl+N is `moveDown:` too. `JLSearchBar` reads repeats and
  modifiers from `NSApp.currentEvent`; an arrow's own Function and NumericPad flags aren't modifiers.
- **The search_flow trial's five Downs:** its sandbox has Local alone, one source, where Down goes to the tracks as before. Four
  stay Down, the empty field's among them; the one before Esc is now Tab. No expected result changes.

## 2026-12-24: Track radio, and a source's own album and artist links (S50, S51)

Design S50 and S51. Rules in `Core/SourceRelations.h`, `Core/KindStyle.h`, `Core/RoleReads.h` and `Core/BrowserLinks.h`. In the
sandbox the search_stream trial's steps all passed on 5aa31395. The kinds trial's `k12` failed there by the step's own fault: its
Browser carries no role tag, so the Finder-open override took the hand-made Show for a Finder open, undid it and appended the
tracks. The step now pins the override off and passes on 9a9f7b9d.

- **A radio is told by its origin, not by a flag.** The origin's entity says radio and its hash says the playlist still holds that
  list, so undo, redo and another component's Show each give the right style with nothing to keep in step.
- **A sorted radio is one by memory.** Its hash no longer matches, so `Core/RoleReads.h`'s `heldRadio` remembers the generation and the
  set mark at which it did (`Core/RoleListMemo.h`): a reorder moves no set mark. The host's undo and redo do, as a clear and an add, so
  a redone sort, or an undo back to an earlier sort, is the search view, as is a sorted radio after a restart.
- **The host's undo of the active playlist brings a panel no delta** (D303), and an open of the same playlist adopts no style. So every
  caller whose `openIfDifferent` returned true asks the Browser's kind again (`-noteOpened`).
- **A source answers seconds later.** Input in the Browser drops a navigation, but a Show from another panel or component is none, so
  one to a source also compares the Browser's generation and set mark with those at its start (`browserContent`).
- **The style has to change in the flush.** A hop after it, the new rows had been drawn once in the old style. So a panel on the
  Browser asks as its flush ends (`refreshBrowserKind`). The strip has no flush of its own and gets a notification a hop later.
- **Before the router's start hop its `origin()` answers nothing.** `browserHoldsRadio` reads the owner key and the property itself, so a
  radio still in the Browser is in its own style from the first frame of a launch.
- **A provider's id may hold for one session or one call.** The entity therefore names the seed track by its location, cut to 1024
  bytes: an origin over 4096 bytes is not written at all.
- **Links aren't asked about while drawing.** Which source a click goes to is known only at the click, so the underline looks the same for both.
