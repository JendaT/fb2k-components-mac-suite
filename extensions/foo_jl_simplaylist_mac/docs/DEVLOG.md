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

From one sandbox launch on foobar2000 2.26 preview, with the smoke and probes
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
- Redo wasn't run in this launch, and is assumed to look the same.

The detector now also rejects when redo is available before the clear or after
the add: an undo should leave it available after, and a redo should have it
available before. Untested in the host. The next probes launch logs those values
at the points the detector reads them, and whether a backup or a clear resets
redo. If neither does, an open after any undo is rejected as well.

### Search command (M8)

`standard_commands::main_playlist_search` resolves but is reported disabled, and
running it returned true and opened no window. So Cmd+F stays on the title walk,
and the GUID isn't added. The app was in the background in this launch
(`app_active=0`), which may affect the disabled flag.
