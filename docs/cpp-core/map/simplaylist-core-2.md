# SimPlaylist core, files N to Z

Slice: `extensions/foo_jl_simplaylist_mac/src/Core`, every file whose name starts with N to Z. 76 files, 19003 lines.

Most of this slice is already plain C++. What isn't hangs mostly on part 1's `GroupLayout` and the headers that include it (`DetectionCore`, `GroupCacheStore`), and on three Objective-C classes: the layout model, the selection model and the playlist commands.

Basis: source reading and include checks. Nothing was compiled or run for this map, on either platform. "Compiles" below means that the code uses only the standard library and other plain headers; MSVC is untested. Line ranges and the split figures are approximate.

| Class | Meaning | Files | Lines |
|---|---|---|---|
| P | already plain C++ | 49 | 12179 |
| M | mechanical conversion | 11 | 3994 |
| S | split needed | 11 | 2473 |
| F | foobar2000 SDK on both | 2 | 112 |
| N | native only | 3 | 245 |

After the splits, about 17926 lines are core, 112 are the SDK layer and 965 stay native. The core figure includes about 3,100 lines of probe tooling (OpenPathProbeCore.h, OpenPathTimers.h), which the product does not need, and about 1,950 lines for the JL Shell trial, which may stay a Mac feature.

## Files

Targets are relative to a proposed `shared/simplaylist/`, after the `shared/vectorscope/{core,fb2k}` layout in the Vectorscope Windows design. "Stays" means the Mac component.

| File | Lines | Class | Target file | What blocks it | Existing tests |
|---|---|---|---|---|---|
| OpenPathProbeCore.h | 2635 | P | `core/probe/OpenPathProbeCore.h` (move last or leave on the Mac) | Probe builds only; one user, `Integration/OpenPathProbe.mm`. MSVC: `__attribute__((format))`, `<cctype>` on bytes. Includes VolumeLocality.h (POSIX) and ShellTrialCard.h. The product does not need it. | OpenPathProbeCoreTests.cpp |
| OpenPathTimers.h | 489 | P | `core/probe/OpenPathTimers.h` | Every file with SPL_ macros includes it. Without SIMPLAYLIST_PROBE only the empty macros remain (last ~20 lines), so it is portable as it is. An armed build needs `__builtin_expect` replaced, and draw/scroll hooks that take an AppKit view. | none of its own; compiled through the ViewportSession and Commands tests |
| PanelHostParams.h | 106 | S | `core/PanelHostParams.h`; adapter stays in `src/UI` | `parsePanelHostParams(id)` under `__OBJC__` (~5 lines); `long headerAccent(long, ...)`. | PanelHostParamsTests.mm |
| PanelHostParams.mm | 177 | S | `core/PanelHostParams.cpp` | Moves: every word parser and rule (~150 lines), plus a new parse from key/value string pairs. Stays: the NSDictionary filter in `parsePanelHostParams` (150-175). Private ASCII case helpers duplicate those in SearchHostParams.mm and SearchFold.mm. | PanelHostParamsTests.mm, SearchHostParamsTests.mm |
| PatternWarnings.h | 164 | P | `core/PatternWarnings.h` | Nothing in the code. | PatternWarningsTests.cpp |
| PlayingGuardDecision.h | 41 | P | `core/PlayingGuardDecision.h` | Nothing in the code. | PlayingGuardDecisionTests.cpp |
| PlaylistActionPlan.cpp | 105 | P | `core/PlaylistActionPlan.cpp` | Nothing in the code. Removal runs and next focus, lock filter, local drop, queue replay, import position. | PlaylistActionPlanTests.cpp |
| PlaylistActionPlan.h | 126 | P | `core/PlaylistActionPlan.h` | Nothing in the code. | PlaylistActionPlanTests.cpp |
| PlaylistChangeFlush.h | 188 | P | `core/PlaylistChangeFlush.h` | Transitive only: PlaylistDelta.h includes GroupLayout.h and DetectionCore.h. | PlaylistChangeFlushTests.mm, PlaylistViewportSessionTests.mm |
| PlaylistCommands.h | 311 | S | `core/PlaylistCommandsCore.h`; ObjC interface stays | NSIndexSet, NSString, NSURL, NSInteger and blocks in the interface; the drag capture is an NSObject box. | PlaylistCommandsTests.mm |
| PlaylistCommands.mm | 895 | S | `core/PlaylistCommandsCore.cpp`; ObjC wrapper stays | Moves (~620 lines): run and insertion helpers 39-79, focus pushes and echo 103-106 and 185-255, activate/play/queue/show 313-445, remove 450-506, sorts and the column sort steps 510-678, capture, local drop, reorder, insert, remove moved 682-822, insert plans in 826-873. Stays: selectors, weak self, `dispatch_async` hop, NSObject boxes 81-130, NSURL import 875-893. Includes DragSourceCheck.h (part 1, plain) for the in-place check. | PlaylistCommandsTests.mm |
| PlaylistDelta.h | 212 | M | `core/PlaylistDelta.h` | Includes GroupLayout.h (NSArrays) and DetectionCore.h (imports Foundation), both core part 1. | PlaylistDeltaTests.mm, PlaylistViewportSessionTests.mm, StylePreviewTests.mm |
| PlaylistDelta.mm | 613 | M | `core/PlaylistDelta.cpp` | NSArray/NSNumber in `startsOf`, `boxedStarts`, `keptFrom`, `applyDelta`, `planRefresh`. Needs shared immutable arrays: an unmoved array is returned as the same object today. | PlaylistDeltaTests.mm, PlaylistChangeFlushTests.mm, PlaylistViewportSessionTests.mm |
| PlaylistEditHost.h | 170 | P | `core/PlaylistEditHost.h` | Nothing in the code. The interface the SDK layer implements. | through FakePlaylistHost.h |
| PlaylistFind.cpp | 137 | P | `core/PlaylistFind.cpp` | Links SearchFold; includes LocalQuery.h (part 1, plain). `m_anchor` casts to `long`, as in the header. | PlaylistFindTests.mm |
| PlaylistFind.h | 98 | P | `core/PlaylistFind.h` | `long` for a row or -1 (32 bits on Windows); use `int64_t`. | PlaylistFindTests.mm |
| PlaylistHost.h | 127 | P | `core/PlaylistHost.h` | Nothing in the code. | PlaylistHostTests.mm |
| PlaylistLayoutModel.h | 104 | M | `core/PlaylistLayoutModel.h`; ObjC facade stays until the views convert | ObjC class with NSArray setters, NSRange, NSPoint, CGFloat. | PlaylistLayoutModelTests.mm, EstimatedLayoutTests.mm, RowMappingBudgetTests.mm |
| PlaylistLayoutModel.mm | 686 | M | `core/PlaylistLayoutModel.cpp` | All geometry moves: header rows 135-157, padding 161-182, subgroup rows 184-236, row mapping 263-518, detected range 522-532, pixels and hit test 538-610, drop row 614-671, drop index 673-684. RowMappingBudgetTests counts reads through NSArray subclasses and has to be rewritten on a counting container. | as above, plus GroupLayoutTests, GroupCacheCodecTests and the view tests |
| PlaylistRef.h | 108 | P | `core/PlaylistRef.h` | Nothing in the code. | PlaylistRefTests.cpp |
| PlaylistSelectionModel.h | 93 | M | `core/PlaylistSelectionModel.h`; ObjC facade stays | ObjC class; `selectedIndices` is an NSMutableIndexSet; the pressed track is an `id`. | PlaylistSelectionModelTests.mm |
| PlaylistSelectionModel.mm | 188 | M | `core/PlaylistSelectionModel.cpp` | The view and the controller hold and mutate the same NSMutableIndexSet instance. Needs a core index set and an end to that alias. Pressed track becomes a token compared through a callback. | PlaylistSelectionModelTests.mm, EstimatedLayoutTests.mm, view key tests |
| PlaylistTarget.h | 28 | P | `core/PlaylistTarget.h` | Nothing in the code. | through PlaylistViewportSessionTests.mm |
| PlaylistViewportSession.h | 570 | M | `core/PlaylistViewportSession.h` | Already a C++ class with ports; includes GroupLayout.h, DetectionCore.h and GroupCacheStore.h (core part 1). | PlaylistViewportSessionTests.mm |
| PlaylistViewportSession.mm | 1269 | M | `core/PlaylistViewportSession.cpp` | Five places read NSArrays (604, 660, 757, 926, 1219). Rename once GroupLayout converts. `std::lround` in the header returns a 32-bit `long` on Windows (drift figures only); use `llround`. | PlaylistViewportSessionTests.mm |
| PrefsControls.h | 133 | P | `core/PrefsControls.h` | Nothing in the code. The settings schema: key, default, kind and page of 30 controls. | PrefsControlsTests.cpp |
| PrefsRules.h | 48 | P | `core/PrefsRules.h` | Nothing in the code. | PrefsRulesTests.cpp |
| PrefsText.h | 560 | P | `core/PrefsText.h` | Compiles as it is. Some texts name Finder, the Option key (⌥) and Mac menus, and the keep-playing help describes what ReFacets does "on the Mac"; Windows needs its own strings for those. | PrefsTextsTests.cpp |
| ProbeMainTime.h | 133 | N | stays (`src/Core`, probe builds) | `pthread_main_np`, `clock_gettime_nsec_np`. Measurement only; empty without SIMPLAYLIST_PROBE. A Windows probe would need its own clocks. | none |
| ReorderPlanner.cpp | 106 | P | `core/ReorderPlanner.cpp` | Nothing in the code. | ReorderPlannerTests.cpp |
| ReorderPlanner.h | 51 | P | `core/ReorderPlanner.h` | Nothing in the code. | ReorderPlannerTests.cpp |
| RoleBandText.h | 140 | P | `core/RoleBandText.h` | Nothing in the code. `\u` escapes in narrow strings need `/utf-8` on MSVC. | RoleBandTextTests.cpp |
| RoleListMemo.h | 88 | P | `core/RoleListMemo.h` | `#pragma GCC visibility`: MSVC warns (C4068) and ignores it. | RoleListMemoTests.cpp |
| RolePanelPlan.h | 73 | P | `core/RolePanelPlan.h` | Nothing in the code. | RolePanelPlanTests.cpp |
| RoleReads.h | 92 | P | `core/RoleReads.h` | Includes shared/JLPlayRouterCore.h by relative path; visibility pragma. | RoleReadsTests.cpp |
| RowsBand.h | 111 | P | `core/RowsBand.h` | Nothing in the code. | RowsBandTests.cpp |
| SchemaRunner.h | 116 | P | `core/SchemaRunner.h` | Nothing in the code. | SchemaRunnerTests.mm |
| SchemaRunner.mm | 126 | P | `core/SchemaRunner.cpp` | Extension only; the earlier research compiled it as C++. Links ScrollAnchorCodec, so rename after that. | SchemaRunnerTests.mm |
| ScrollAnchorCodec.h | 54 | P | `core/ScrollAnchorCodec.h` | Nothing in the code. | ScrollAnchorCodecTests.mm |
| ScrollAnchorCodec.mm | 88 | S | `core/ScrollAnchorCodec.cpp` | `decodeScrollAnchor` (41-60) uses NSJSONSerialization and a CFBoolean check. Encoding, keys and limits are plain. With a core JSON reader the whole file moves. | ScrollAnchorCodecTests.mm, SchemaRunnerTests.mm |
| SearchElementPolicy.h | 225 | P | `core/SearchElementPolicy.h` | Nothing in the code. Its types are in the global namespace (`ShowKey`, `BackTarget`, `SearchMode`). | SearchElementPolicyTests.cpp |
| SearchFold.h | 21 | P | `core/SearchFold.h` | Nothing in the code. | SearchFoldTests.mm |
| SearchFold.mm | 64 | S | `core/SearchFold.cpp` on a text port | Moves: ASCII path, trimming (~20 lines). Behind the port: `CFStringFold` and NFC (~40 lines). | SearchFoldTests.mm (60 lines), PlaylistFindTests.mm |
| SearchHostParams.h | 55 | S | `core/SearchHostParams.h` | `parseSearchHostParams(id)` under `__OBJC__`. | SearchHostParamsTests.mm |
| SearchHostParams.mm | 75 | S | `core/SearchHostParams.cpp` | Stays: `parseSearchHostParams` (64-73). The rest moves with the string-pair parse. | SearchHostParamsTests.mm |
| SearchNavigation.h | 86 | P | `core/SearchNavigation.h` | Transitive only: TrackPathKey.h includes CoreFoundation. `placeOf` calls NFC. | SearchNavigationTests.mm |
| SearchRowVerbs.h | 125 | P | `core/SearchRowVerbs.h` | Nothing in the code. | SearchRowVerbsTests.cpp |
| SearchSession.h | 987 | P | `core/SearchSession.h` | `<strings.h>` and one `strcasecmp` (957), which MSVC lacks. Needs `/utf-8` for its literals. | SearchSessionTests.cpp |
| SelectionHolderPolicy.h | 136 | P | `core/SelectionHolderPolicy.h` | Compiles. It encodes what the Mac 2.26 core does with selection holders; Windows behaviour is untested. | SelectionHolderPolicyTests.cpp |
| ShellDependencyRules.h | 599 | P | `core/ShellDependencyRules.h` | Compiles; includes shared/jl_dependency/jl_dependency_core.h; visibility pragma. `%.1f MB` follows the C locale's decimal mark. Names the Mac repository, tags and assets. Mac-only feature unless Windows gets JL Shell. | ShellDependencyTests.mm, SimPlaylistShellSetConfirmViewTests.mm |
| ShellPreviewLayout.h | 305 | P | `core/ShellPreviewLayout.h` | Compiles. Draws the Mac shell (window buttons on the left). Only useful on Windows if JL Shell exists there. | ShellPreviewLayoutTests.cpp, SimPlaylistShellPreviewTests.mm |
| ShellTrial.h | 324 | P | `core/ShellTrial.h` | Compiles. Rules for the Mac `UI-Layout.txt`. | ShellTrialTests.cpp |
| ShellTrialCard.h | 274 | P | `core/ShellTrialCard.h` | Compiles. Texts for the same Mac feature. | ShellTrialTests.cpp, PrefsTextsTests.cpp |
| ShellTrialFiles.h | 179 | P | `core/ShellTrialFiles.h` | Nothing in the code. | ShellTrialFilesTests.mm |
| ShellTrialFiles.mm | 460 | S | `core/ShellTrialFiles.cpp` on a file port, or stays | Moves (~270 lines): `snapshot`, `refusalReason`, `isOneAsciiLine`, `switchToShell` 273-367, `restoreLayout` 369-460. `restoreLayout` calls `lstat` itself (two places), so the port needs an "is it there" call. Native: open/read/lstat, F_FULLFSYNC, folder sync, rename, CommonCrypto SHA-256 (~190 lines, mostly 24-182 and 236-246). | ShellTrialFilesTests.mm |
| ShowHold.h | 115 | P | `core/ShowHold.h` | Nothing in the code. | ShowHoldTests.cpp |
| ShutdownGate.h | 172 | P | `core/ShutdownGate.h` | ProbeMainTime.h in probe builds only. | ShutdownGateTests.mm |
| SimPlaylistNotifications.h | 83 | N | stays | NSNotification names. Windows needs its own observer list. Only the rule for which column set changed is portable. | SimPlaylistNotificationsTests.mm |
| SimPlaylistNotifications.mm | 29 | N | stays | NSString constants and an NSNotification user-info read. | SimPlaylistNotificationsTests.mm |
| SimPlaylistSettings.h | 108 | M | `core/SimPlaylistSettings.h` | Compiles; eleven `long` fields, `groupHeaderHeight`, `albumPaddingRows` and `acceptedLinkClick` change width on Windows. Use `int64_t`. | SimPlaylistSettingsTests.mm, DisplayStyleTests.cpp |
| SimPlaylistSettings.mm | 73 | M | `core/SimPlaylistSettings.cpp` | `static_assert(sizeof == 200)` holds for libc++ only (also in two tests). Includes GroupLayout.h. | SimPlaylistSettingsTests.mm |
| SourceWalk.h | 79 | P | `core/SourceWalk.h` | `SourceMove::AppKit` is only a name. One `long` parameter. | SourceWalkTests.cpp |
| StatusLineModel.h | 648 | P | `core/StatusLineModel.h` | Compiles; raw UTF-8 literal. `pillFrame` works in AppKit's unflipped coordinates (y grows up, y is the bottom edge), so Windows must flip its result. Holds a strict UTF-8 decoder that the common library can take over. | StatusLineModelTests.cpp |
| StylePreview.h | 482 | P | `core/StylePreview.h` | `long` for a style and a choice, tied to SimPlaylistSettings. | StylePreviewTests.mm |
| SubgroupDetector.h | 78 | M | `core/SubgroupDetector.h` | NSMutableArray outputs. Text that is not UTF-8 becomes an empty string today. | SubgroupDetectorTests.mm |
| TagEditRules.h | 372 | P | `core/TagEditRules.h` | Nothing in the code. Modifier bits come from BrowserLinks.h; Windows maps its keys to them. | TagEditRulesTests.cpp |
| TagValues.h | 203 | P | `core/TagValues.h` | Nothing in the code. | TagValuesTests.cpp |
| TextIndex.cpp | 109 | P | `core/TextIndex.cpp` | Nothing in the code. | TextIndexTests.cpp, PlaylistFindTests.mm |
| TextIndex.h | 67 | P | `core/TextIndex.h` | Nothing in the code. | TextIndexTests.cpp |
| TitleFormatHelper.cpp | 13 | F | `fb2k/TitleFormatHelper.cpp` | SDK only. | none |
| TitleFormatHelper.h | 99 | F | `fb2k/TitleFormatHelper.h` | Includes `../fb2k_sdk.h`, which imports Cocoa for ObjC++ files. Needs an SDK header without Cocoa. | none |
| TrackFacets.h | 104 | P | `core/TrackFacets.h` | Nothing in the code. | TrackFacetsTests.cpp |
| TrackPathKey.h | 61 | S | `core/TrackPathKey.h` on the text port | Moves: `isAsciiPath`, the key format. Behind the port: NFC (~20 lines). | TrackPathKeyTests.mm, CorpusDedupTests.mm |
| VolumeLocality.h | 181 | S | rules to `core/VolumeLocality.h`; system calls stay in `src/Core/VolumeLocalityMac.h` | Moves: `isUnderMount`, `hasOddComponent`, `isOnLocalVolume`, `isMacVolumePath`, `fileMatchesHostStats` (~70 lines). `isOnLocalVolume` knows `/`, `/Volumes` and `/System/Volumes/Data`, so it is a Mac rule: Windows needs its own for drive letters and UNC paths, and only the stats comparison is shared. Stays: `getfsstat`, `fstatat`, `stat` (~50). MSVC lacks `__int128`, `strncasecmp` and `timespec` file times. | VolumeLocalityTests.cpp |
| WelcomeSheetPolicy.h | 402 | P | `core/WelcomeSheetPolicy.h` | `long` style and sizes. The footer names Mac Preferences. | WelcomeSheetPolicyTests.mm |
| WheelRoute.h | 51 | P | `core/WheelRoute.h` | Nothing in the code. The view maps wheel phases; a Windows wheel has none. | WheelRouteTests.cpp |

## Behaviour that must not change

**Stored keys and formats**

- Schema number: `foo_simplaylist_mac.schema`, current value 1. The runner sweeps the `scroll_anchor.g` and `group_cache.` keys.
- Scroll anchor key: `scroll_anchor.g.<GUID>`. The 1.x key is `scroll_anchor.<name>`, with every byte outside `[A-Za-z0-9_-]` turned into `_` and a cut at 64 bytes.
- Scroll anchor value: `{"index":N,"offset":D.d}`, one decimal, always a point as the decimal mark.
- Anchor decoding: the index must be a whole, non-negative number below 2^53 and not a boolean. A missing, boolean or out-of-range offset (limit 1e9) reads as 0.
- Playlist GUID text is upper case, 8-4-4-4-12; parsing takes either case and no braces. `PlaylistRef` holds the GUID's fields big-endian, so convert with `fromGuid`/`toGuid` and never copy a Windows GUID's memory.
- `hashTrackLocation` is stored through the layout cache's fingerprint: FNV-1a 64 over the path bytes, then the subsong as little-endian bytes.
- Setting names and defaults are in PrefsControls.h. The accepted ranges are not: they sit in `acceptedDisplayStyle`, `acceptedGridTileSize`, `acceptedLinkClick`, `searchModeOf` and the settings loader. `-1` is a valid stored style for a playlist kind.
- Shell trial `state.txt`: six `key=value` lines, version 1, lower-case SHA-256, layouts up to 64 KiB.
- Install resume note: key `jl.dependency.simplaylist_set`.

**JSON quirks.** NSJSONSerialization decides today what happens with duplicate keys, a byte-order mark, UTF-16 input, invalid UTF-8, numbers such as `1e400` and text after the object. Record its answers as fixtures before replacing it.

**Text**

- Core strings are UTF-8 bytes. No UTF-16 index is stored or returned in this slice; genre parts (`TagValues::parts`) are UTF-8 byte ranges, which the Mac view converts.
- `searchFold` ignores case, diacritics and width, with no locale. Its result is not composed to NFC afterwards. `tagKey` trims, ignores case only, then composes to NFC. ASCII text skips Unicode handling. Invalid UTF-8 gets ASCII lower case and keeps its other bytes.
- Two functions are called `trimmed`. `TagValues::trimmed` also turns every inner run of white space, no-break space included, into one space; `TagEdit::trimmed` only cuts space, tab, CR and LF at the ends. Don't merge them.
- `nfcPathKey` is the NFC path, a newline and the subsong. An invalid path stays as its bytes.
- Source names sort with `strcasecmp`, after the fixed GUID order. A replacement should fold ASCII only and compare as unsigned bytes. Under a non-C locale `strcasecmp` may differ for other bytes, so add a test with a non-ASCII name.
- SubgroupDetector turns text that is not UTF-8 into an empty header.
- Counts use a comma every three digits in every locale (`groupDigits`).

**Layout**

- Lookups return -1 for "none", except `playlistIndexRangeForGroup`, which gives (NSNotFound, 0); the selection model checks for that. A list without groups is flat.
- Rows are 22 high and headers 28 by default. The detected range starts as 0 to NSIntegerMax. CGFloat is a double here, so the core uses double.
- Header styles: 0 above, 1 beside the art, 2 inline, 3 under the art. Style 3 has a header row only with an album inset.
- With two drop positions equally near, the upper one wins.
- Header rows rebuild lazily after a setter; the padding and subgroup rows only when their rebuild method is called. The number of element reads per lookup is under test (RowMappingBudgetTests).
- An array whose starts did not move is reused, not copied (PlaylistDelta). Keep that with a shared immutable vector, or large lists slow down on every edit.
- An insert at 0 leaves the first group's start at 0. When a removal takes a group's first track, the group's start moves to the next survivor, but a subgroup's start is dropped.
- A delta starts over (`replaceAll`) past 32 edits, on a reorder over more than a quarter of the list, on counts that don't follow on, and when an emptied list is filled again.

**Viewport session**

- A list lands by this order: Focus Playing Now, the held or saved anchor, the host's focus, the first track. It lands before the first draw.
- An anchor is taken only once the viewport is the user's (`established`), so a viewport before its restore never overwrites a saved position.
- Pending host notes are flushed before a waiting answer is taken, so an edit always lands before an older detection answer.
- While the scroll knob is held, detection and lookup answers wait, in order, and count as pending work. Cancelling a job drops its waiting answer. Windows has to report thumb tracking, and a release whose end event was lost.
- A correction captures the anchor before the new layout and applies it after, so the top track stays at the same pixels.
- A layout with something still to read (`rawDirty`) is never cached. A cache entry is clean only at the same metadb epoch with no later mark.
- An answer checks the `m_alive` token before it touches the session. A worker that threw is not retried.
- Spans up to 256 tracks are read on the main thread; longer ones are not.
- Track lists hold host handles, so they are released at quit (`releaseForQuit`).

**Search**

- Time comes from the caller in whole milliseconds. A search expires past its deadline, not at it.
- Each search start has a new generation; a page or an end with another one is ignored. A row keeps its slot once drawn, and stale rows are inert.
- `EntityKind`, `Status` and `SourceState` repeat the values of `jl_source_api.h`; their numbers must not change.

**Shutdown.** `ShutdownGate` is never destroyed. Once its wait has given up, `GateHeld` leaks its value on purpose, because releasing it could run inside the host's exit. Keep both on Windows.

**Selection**

- Toggling a track leaves focus and anchor alone. Cmd-click on a group moves the focus to its first track, but not the anchor. Deselect all keeps both. Select all adds to what is selected.
- Moving the focus looks for a row in the direction of movement first, then the other way.

**Commands**

- The order of host calls is the contract, including the undo point made before it is known whether a removal does anything. The tests record it.
- Console lines stay word for word.
- Focus is pushed before the selection, and is read after the hop, not before it.
- No track is removed from the Browser playlist. A Move between the Browser and another playlist copies.
- A Move to another playlist inserts, reads the tracks back, checks that the source still holds them, and only then removes. Every failure leaves copies, never a wrong removal.
- A null sort pattern means randomize. An empty one sorts nothing but still makes an undo point.
- The queue is saved before a play and replayed a turn later, except after a Browser play that did not start.
- A sort result is applied only if the tracks still match its snapshot. A cancelled or older sort is dropped by its serial number.
- Selection and focus reach the host one main-loop turn later, and the playlist is checked again at that point.

**Struct size.** `sizeof(SimPlaylistSettings) == 200` makes a new field fail the build. The number depends on libc++ and a 64-bit `long`. Keep the check for the Mac build and add a field-by-field test for both.

## Dependencies on other components

- `shared/JLPlayRouterCore.h`: RoleReads.h, SearchSession.h, and through it SearchRowVerbs.h and SourceWalk.h. Standard library only.
- `shared/jl_dependency/jl_dependency_core.h`: ShellDependencyRules.h. Standard library only.
- `shared/jl_source_api.h`, `jl_status_api.h` and `jl_decorator_api.h`: mirrored, not included, by SearchSession.h and StatusLineModel.h. The hosts assert that the values match.
- JL Shell, Album Art and Playback Controls: ShellDependencyRules.h has their file names, tags and minimum versions. ShellPreviewLayout.h copies the shell's sizes.
- SimPlaylist core part 1:
  - GroupLayout blocks PlaylistDelta, PlaylistChangeFlush, PlaylistViewportSession and SimPlaylistSettings.mm.
  - DetectionCore and GroupCacheStore import Foundation themselves. PlaylistDelta.h includes the first, the viewport session both. Both also include ShutdownGate.h from this slice.
  - GroupBuilder uses SubgroupDetector. GridLayout, GroupCacheCodec and GroupLayout use the layout model.
  - BrowserLinks (which includes LocalGroups), LocalQuery, DragSourceCheck, DisplayStyle, DisplayStyleOptions, ConfigDefaults, ConfigRead, HelpMarkup, BrowsingOffered, ColumnSort and FocusEcho are plain headers that must move with, or before, their users here.
  - ImportURLString and AtomicFile are used by PlaylistCommands.mm and ShellTrialFiles.mm.

## Facilities needed

| Facility | Used by | Notes |
|---|---|---|
| Unicode fold and NFC | SearchFold, TrackPathKey | A port with a platform implementation, or one bundled library. Results must match CoreFoundation on fixtures: ß, dotted İ, ø, ł, Hangul, full-width forms, combining marks. |
| JSON reader | ScrollAnchorCodec, and SchemaRunner through it | Tells booleans from numbers; limits depth and range. |
| UTF-8 validation and decoding | SubgroupDetector, SearchFold | StatusLineModel.h already has a strict decoder. |
| ASCII case helpers | PanelHostParams, SearchHostParams, SearchFold, TagEditRules, ShellTrial, SearchSession, VolumeLocality | At least five private copies exist. |
| Index set of sorted runs | PlaylistSelectionModel, PlaylistCommands | contains, range add and remove, count, next and previous, run iteration. `IndexRange` in PlaylistHost.h is a start. |
| Shared immutable arrays | PlaylistDelta, GroupLayout | `shared_ptr<const vector>`. |
| Main-thread hop | PlaylistCommands | `std::function` given by the platform, plus a token that says whether the owner is alive. |
| File and volume queries | VolumeLocality, ShellTrialFiles | Is a path on a local volume, a stat with and without following links, size and modification time in 100 ns units. Windows gives FILETIME directly, which matches the host's unit. |
| Millisecond clock and timer | SearchSession, InstantSettle, StatusLineModel's Coalescer | The rules take the time as a parameter; the platform supplies it. |
| Locale-free number formatting | ShellDependencyRules | `%.1f` only; the rest prints integers. |
| Key and value pairs for panel parameters | PanelHostParams, SearchHostParams | Replaces the NSDictionary parse. |
| Config store port | SchemaRunner | Read, write, list and erase, with "unreadable" kept apart from "missing"; writes are read back. |
| Observer list | SimPlaylistNotifications users | Windows has no NSNotificationCenter. About 20 Mac files use the names. |
| SHA-256, durable file write | ShellTrialFiles | Only if the feature moves. |
| SDK header without Cocoa | TitleFormatHelper | `fb2k_sdk.h` imports Cocoa in ObjC++ files. |
| Build flags | whole slice | C++20, `/utf-8`, NOMINMAX, warning C4068 off. |

## What the Windows version must supply natively

- The panel window, painting and input. It maps mouse, wheel and modifier keys to the values that WheelRoute.h, SourceWalk.h and TagEditRules.h take.
- Text measuring. The core gets widths and never measures.
- A timer and a clock in milliseconds for SearchSession, InstantSettle and the status line Coalescer.
- A main-thread hop and an observer list.
- OLE drag and drop, with a capture object in place of `SimPlaylistDragCapture`. The Mac rules on promised files and mounted volumes exist because AppKit reads the file on the main thread; Windows needs its own decision.
- Panel parameters from the Default UI element's own configuration. The Mac layout-line words have no equivalent there; the typed `PanelHostParams` can still carry the result.
- Preferences dialogs, driven by PrefsControls.h, with Windows wording for the texts that name Finder, the Option key and Mac menus.
- Tests in the real player for selection holders. SelectionHolderPolicy.h describes the Mac core only.

**Decision for the user:** should Windows have the "Try JL Shell" card? It edits the Mac `UI-Layout.txt`, installs Mac releases and draws a Mac window. Recommendation: leave ShellTrial*, ShellDependencyRules.h and ShellPreviewLayout.h on the Mac, as Default UI has its own layout editor.

## Suggested order of extraction

Each step leaves the Mac component building and its tests passing. Any added, moved or renamed file needs `--regenerate`. Update these in the same commit as a move:

- `TEST_DEPS`: 55 lines name source files of this slice, 37 of them a `.mm` that would become `.cpp`.
- `Scripts/generate_xcode_project.rb` globs only `src/Core`, `src/UI` and `src/Integration`. It has to learn `shared/simplaylist` before the first file moves there.
- `Scripts/check_sdk_free.sh` names 13 headers of this slice, PlaylistFind.cpp and PlaylistCommands.mm by path. It already compiles the headers and PlaylistFind.cpp as plain C++ on every build, so extend it to each file that moves. It is not proof of portability: it accepts CoreFoundation and `<strings.h>`.
- `Scripts/run_benchmark.sh` compiles PlaylistLayoutModel.mm by path, as C++17. It needs the new name and C++20.
- `Scripts/check_list_paths.sh` records blob ids of the layout, selection, session and anchor files. It runs by hand only and is a record of an old phase, so leave it.

1. **Fixtures first.** Record today's results for folding, NFC, anchor JSON and invalid UTF-8. SearchFoldTests (60 lines) and TrackPathKeyTests (42) are too thin to guard a replacement.
2. **Portability of the plain headers.** Replace `long` with `int64_t` in SimPlaylistSettings, StylePreview, WelcomeSheetPolicy, PlaylistFind, SourceWalk and `headerAccent`. Remove `<strings.h>`. Limit the 200-byte assert to the Mac. DisplayStyle headers (part 1) change with it. No file moves yet.
3. **Move the plain headers and .cpp files** that have no blocked include, with their part 1 headers. Add an MSVC compile check for them if a runner is available.
4. **Small splits.** String-pair parsing in PanelHostParams and SearchHostParams; the JSON reader in ScrollAnchorCodec, then SchemaRunner as .cpp; the text port under SearchFold and TrackPathKey, which frees SearchNavigation and PlaylistFind.
5. **Layout model.** Write the C++ class and keep the ObjC class as a thin facade over it, so views and tests do not change. Then rework RowMappingBudgetTests.
6. **GroupLayout to standard types** (part 1), together with SubgroupDetector, PlaylistDelta, PlaylistChangeFlush and SimPlaylistSettings.mm. Views convert at the edge. Measure an edit on a large list before and after.
7. **Viewport session.** Rename to .cpp. Its 7,241 lines of tests are the main check on step 6.
8. **Index set and selection model.** Add the set with its own tests. Then route the view's and controller's direct writes through the model, and only then replace the NSMutableIndexSet.
9. **Playlist commands.** Move the logic to `PlaylistCommandsCore` with a hop and a log callback. Keep the ObjC selectors as a wrapper. Do it after step 8, as both use the index set.
10. **Platform edges.** Split VolumeLocality.h. Give TitleFormatHelper the Cocoa-free SDK header and a first test. Move ShellTrialFiles only if the user wants the feature on Windows.
