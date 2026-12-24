# SimPlaylist: src/Integration

What each file in `extensions/foo_jl_simplaylist_mac/src/Integration` becomes when the portable code moves out of Objective-C++. Written 2026-12-24 from the source on `dev/cpp-core`. Checked against the source and corrected the same day. No builds or tests were run for it.

## Result

The slice has 68 files and 45,302 lines, but 34,100 of those lines count as platform code mainly because of the probe, a Mac test harness that normal builds leave out. Without the four probe files:

| | Lines | Core | fb2k | Platform |
|---|---:|---:|---:|---:|
| Product code | 13,545 | 2,523 | 8,679 | 2,343 |
| With the probe | 45,302 | 2,523 | 8,679 | 34,100 |

The file lengths are counted; the split between layers is an estimate.

- Most of the product code is SDK code that already uses standard types. What holds it on Mac is libdispatch, blocks, NSException handling and NSNotification posts.
- The largest gains for core are `LocalSourceProvider.mm` and `SourceHost.mm`: about 1,350 lines of search state that only the probe tests today.
- Core headers must lose their Apple types before much of this slice can compile as C++:
  - Foundation in the header: `GroupLayout.h`, `DetectionCore.h`, `GroupCacheStore.h`, `GroupCacheCodec.h`, `ArtStore.h`, `DecorationStore.h`, `GroupPreset.h`, `GroupPresetStore.h`, `ImportURLString.h`, `PlaylistCommands.h`, `SimPlaylistNotifications.h`, `AlbumArtCache.h`.
  - Through GroupLayout.h or DetectionCore.h: `PlaylistViewportSession.h`, `PlaylistDelta.h`, `PlaylistChangeFlush.h`, `BackgroundBuildPolicy.h`.
  - CoreFoundation: `TrackPathKey.h`, and `SearchFold.mm` behind its header. They need a Unicode facility.
- Two Core headers look portable but use POSIX: `VolumeLocality.h` (mount table, `fstatat`, `strncasecmp`, `__int128`) and `SearchSession.h` (`strcasecmp`). `SourceHost.h` includes both.
- No test compiles a `.mm` file of this slice. Only `PanelTargets.h` is compiled by tests.

## Files

Classes: P = already plain C++; M = mechanical conversion; S = split; F = SDK layer for both platforms; N = native only. Count: 2 P, 0 M, 21 S, 29 F, 16 N. No file is a pure M: the mechanical conversions in this slice are all in files that use the SDK, so they are F.

"C/F/N" is the estimated number of lines for core, fb2k and platform. `core/` stands for `shared/simplaylist/core/` and `fb2k/` for `shared/simplaylist/fb2k/`, the layout the Vectorscope design uses. "Stays" means the file remains where it is. In the tests column, "probe only" means the behaviour is checked only by the probe inside a sandboxed foobar2000.

| File | Lines | Class | C/F/N | Target | What moves, what blocks it | Existing tests |
|---|---:|---|---:|---|---|---|
| BackgroundLayoutBuilder.h | 73 | F | 0/73/0 | fb2k/BackgroundLayoutBuilder.h | Nothing in the signatures; follows its `.mm` | as below |
| BackgroundLayoutBuilder.mm | 432 | S | 150/270/12 | core/BackgroundBuilder.{h,cpp} + fb2k/BackgroundLayoutBuilder.cpp | Moves to core: pacing and pause between chunks in `runBuild` (153-213), `buildDidFinish` outcome and requeue (223-261), `startTurn` candidate loop (307-346), the state `look` fills (348-379), the builder state (47-73). Blockers: libdispatch, `CLOCK_THREAD_CPUTIME_ID`, controllers walked for `panelsSpec`, `[AlbumArtCache sharedCache]` | Policy only: BackgroundBuildPolicyTests.mm. The builder itself: probe only |
| ComponentInfo.h | 31 | P | 31/0/0 | core/ComponentInfo.h | Declares `componentGuidText()`, which Main.mm defines from the Mac element's GUID with `pfc::print_guid`; Windows needs its own definition, as the text is the drag writer id. `JL_PREFERENCES_PATH` has Mac wording. `shared/component_info.h` keeps `JLComponentInfoRows` (NSArray) under `__OBJC__` | none |
| ConfigAnchorStore.h | 25 | F | 0/25/0 | fb2k/ConfigAnchorStore.h | Includes ScrollAnchorCodec and PlaylistViewportSession, which reach Foundation through GroupLayout.h and DetectionCore.h | as below |
| ConfigAnchorStore.mm | 77 | F | 0/77/0 | fb2k/ConfigAnchorStore.cpp | The `runGuarded` block; the headers above; ScrollAnchorCodec.mm is Foundation | Logic behind it: SchemaRunnerTests.mm, ScrollAnchorCodecTests.mm |
| DebugDummyDecorator.mm | 181 | F | 0/181/0 | fb2k/DebugDummyDecorator.cpp | Nothing found; Debug builds only. Rename and include `<algorithm>` | none |
| DebugSupport.mm | 29 | N | 0/0/29 | stays | Weak `pfc::myassert` so a Debug component links against Release SDK libraries on Mac. Not a Windows need if configurations match | none |
| DecorationCoordinator.h | 75 | S | 0/45/30 | fb2k/DecorationCache.h; class stays as a Mac adapter | Objective-C class with NSIndexSet, NSRange, NSMenu in its API | as below |
| DecorationCoordinator.mm | 488 | S | 200/200/88 | core/DecorationCache.{h,cpp} + fb2k/DecorationProviders.cpp + Mac adapter | Moves to core: safety valve and cache reset in `prepareTrackIndices:` (from 163), generation, in-flight and retained keys, merge that takes the first non-empty, non-pending provider (247-254), commit rules (260-279, 348-361), invalidation (367-411), 64-member group cap. To F: provider calls, context action collection as plain structs. Blockers: Core/DecorationStore.mm is Objective-C, `__block`, weak self, serial queue. NSMenuItem building stays | DecorationStoreTests.mm (store only) |
| DragNativePath.h | 81 | S | 0/45/36 | fb2k/DragNativePath.h + Mac remainder | `dragNativePath` is F (its `mac-volume` case matters on Mac only). `dragPathAtRead` and `dragPromise` need SimPlaylistDragItem and stay. Blockers: the header imports UI/SimPlaylistDragItem.h (AppKit), so FileInfoReader.mm gets it too; VolumeLocality.h is POSIX and its rules are Mac paths (`/Volumes`, `/System/Volumes/Data`); an absolute path is tested as `native[0] == '/'` (39, 52), which is false for `C:\` and UNC paths | VolumeLocalityTests.cpp (rules), DragItemTests.mm (item) |
| DragSourceBuilder.h | 50 | S | 10/0/40 | core/DragPlan.h + Mac remainder | NSArray and pasteboard types in the API | as below |
| DragSourceBuilder.mm | 167 | S | 70/0/97 | core/DragPlan.{h,cpp} + Mac remainder | Moves to core: `dragPathsOf` with its valid-UTF-8 filter (30-59), entity list assembly (71-87), per-path offer loop (121-145). Writers, archive and plist stay. Blockers for the core part: VolumeLocality.h (POSIX), PlaylistCommands.h (Foundation) | VolumeLocalityTests.cpp, DragItemTests.mm, JLPasteboardTests.mm, SimPlaylistDropPayloadTests.mm; the builder: none |
| FileInfoElement.mm | 47 | N | 0/0/47 | stays | `ui_element_mac` registration. Windows registers a `ui_element` of its own | none |
| FileInfoReader.h | 72 | F | 0/72/0 | fb2k/FileInfoReader.h | Nothing | as below |
| FileInfoReader.mm | 201 | F | 0/201/0 | fb2k/FileInfoReader.cpp | NSException catch in `guarded` (31-44, already a template over a callable, the form SDKGuard can take); the DragNativePath.h include, which brings AppKit; `native[0] == '/'` at line 79, with which a Windows file would never get a native path | FileInfoModelTests.cpp (model only) |
| FinderOpenPolicy.h | 23 | F | 0/23/0 | fb2k/OpenPolicy.h | Nothing | as below |
| FinderOpenPolicy.mm | 268 | S | 60/208/0 | core/FinderOpenPlan.h + fb2k/OpenPolicy.cpp | Moves to core: the decision ladder of `applyFinderOpenOverride` (74-169) as a function from facts (undo available, locks, target found, behaviour) to a plan. Blockers: `dispatch_async` and `dispatch_after` | FinderOpenDetectorTests.cpp, PlaylistActionPlanTests.cpp; the ladder: probe only |
| GroupDetectionService.h | 84 | F | 0/84/0 | fb2k/GroupDetectionService.h | `dispatch_queue_t` members; DetectionCore.h | as below |
| GroupDetectionService.mm | 550 | F | 0/550/0 | fb2k/GroupDetectionService.cpp | libdispatch (12 uses), with `dispatch_assert_queue` for main and queue QoS attributes; DetectionCore.h and GroupLayout.h carry NSArray and must be converted first | DetectionCoreTests.mm with FakeTrackSource.h; the service: probe only |
| JLComponentInstallerUnit.mm | 31 | N | 0/0/31 | stays | Compiles the shared Objective-C installer with hidden visibility | none |
| JLDependencyGateUnit.mm | 30 | N | 0/0/30 | stays | Same, for the dependency gate | none |
| JLDependencyPrefix.h | 17 | N | 0/0/17 | stays | Objective-C class prefix, to avoid clashes between components in one process | none |
| LayoutCache.h | 84 | F | 0/84/0 | fb2k/LayoutCache.h | GroupCacheStore.h and ArtStore.h import Foundation | as below |
| LayoutCache.mm | 241 | F | 15/226/0 | fb2k/LayoutCache.cpp; `core/ProfilePath.h` for the `file://` strip | `[AlbumArtCache sweepArtStore]`, one `dispatch_after`, `runGuarded` blocks. Behind it: GroupCacheStore.mm and AtomicFile.h (`fcntl`, `unistd`), ArtStore.mm (CommonCrypto, `dirent`, `sys/mount`). Paths are joined with `/`, which has to work for a Windows profile path. The `file://` strip is also in ShellTrialService: make it one helper | GroupCacheStoreTests.mm, GroupCacheCodecTests.mm, ArtStoreTests.mm, SchemaRunnerTests.mm (behind it) |
| LibrarySelectionSort.h | 27 | F | 0/27/0 | fb2k/LibrarySelectionSort.h | Nothing | none |
| LibrarySelectionSort.mm | 115 | F | 0/115/0 | fb2k/LibrarySelectionSort.cpp | One `dispatch_async`. The hidden playlist name "Library Viewer Selection" is what the Mac host uses; the Windows name needs checking in the app | none |
| LocalSearch.h | 129 | F | 0/129/0 | fb2k/LocalSearch.h | Nothing | as below |
| LocalSourceProvider.mm | 1824 | S | 750/1074/0 | core/LocalCorpusState.{h,cpp}, core/LocalHits.{h,cpp} + fb2k/LocalSourceProvider.cpp | Moves to core: build lifecycle (`State`, `Build` flags, `markDirty` 365, `maybeTakeOver` 785, `engineReady`/`engineFailed` 802-815, `startRebuild` 816, `flushPending` 826, engine choice in `submit` 1515-1581); reuse and narrowing of the last hits in `searchOnQueue` (1053-1128); `inBpmRanges`, `bpmHits`, `filterByBpm`, `scopeHits`, `bpmAlone` (973-1041); reference parsing; the snapshot slicing plan (`snapshotStep`, 468-518); the album or artist filter (`containerOnQueue`, 1217-1253), tag row selection (`tagOnQueue`, 1257-1294) and grouping assembly (`groupOnQueue`, 1164-1211); the rule for when a two-part answer is complete (`grouping`, `doneSent`, in 1332-1512); the refold and refacet hand-off (898-959, 1305-1315); the state rule in `get_state` (1682-1706). The hit logic needs a track-index type in place of `metadb_handle_ptr`. Blockers: libdispatch (20 uses), blocks that rely on capture rules lambdas don't share (see Order and timing), `clock_gettime_nsec_np`, SearchFold and TrackPathKey on CoreFoundation | LocalQueryTests.cpp, LocalGroupsTests.cpp, LocalScopeTests.cpp, CorpusDedupTests.mm, TextIndexTests.cpp, TrackFacetsTests.cpp, TagValuesTests.cpp (parts); the lifecycle: probe only |
| Main.mm | 123 | S | 0/45/78 | fb2k/ComponentMain.cpp + Mac element | `initquit` is F. `ui_element_mac`, `@autoreleasepool` and `[GroupPreset addAlbumArtistPresetOnce]` are not | AlbumArtistPresetTests.mm (the preset call) |
| OpenPathProbe.h | 93 | N | 0/0/93 | stays | Mac test harness, never in normal builds | n/a |
| OpenPathProbe.mm | 31152 | N | 0/0/31152 | stays | Mac test harness under `SIMPLAYLIST_PROBE`: Objective-C runtime swizzling, mach, spawn, offscreen AppKit drawing. Its portable part is already Core/OpenPathProbeCore.h. Read by section headings and includes only, not line by line | OpenPathProbeCoreTests.cpp, Tests/probe_report_check.py |
| PanelTargets.h | 77 | P | 77/0/0 | core/PanelTargets.h | Nothing | RolePanelPlanTests.cpp, PlaylistViewportSessionTests.mm (both compile it) |
| PlayingPlaylistGuard.h | 25 | F | 0/25/0 | fb2k/PlayingPlaylistGuard.h | Nothing | as below |
| PlayingPlaylistGuard.mm | 156 | F | 0/156/0 | fb2k/PlayingPlaylistGuard.cpp | NSTimer (2 s, tolerance 0.5 s), one dispatch call | PlayingGuardDecisionTests.cpp (decision) |
| PlaylistCallbacks.h | 101 | F | 0/90/11 | fb2k/PlaylistCallbacks.h | Forward-declared SimPlaylistController and NSHashTable; replace with an `IPlaylistPanel` interface | as below |
| PlaylistCallbacks.mm | 748 | S | 40/688/20 | core/WatchedPlaylists.h + fb2k/PlaylistCallbacks.cpp | Moves to core: reference counts in `setWatched` and `isWatched` (554-581). Everything else is SDK callbacks and the quit order (640-704). Blockers: weak NSHashTable of controllers, blocks, libdispatch. The Mac adapter keeps the weak table | PlaylistChangeFlushTests.mm (accumulator); watching and quit order: none |
| PlaylistFindIndex.h | 29 | F | 0/29/0 | fb2k/PlaylistFindIndex.h | Block type `IndexReady` | as below |
| PlaylistFindIndex.mm | 65 | F | 0/65/0 | fb2k/PlaylistFindIndex.cpp | libdispatch | TextIndexTests.cpp, PlaylistFindTests.mm (index and find) |
| PlaylistImport.h | 34 | S | 0/34/0 | fb2k/PlaylistImport.h | NSURL arrays in the API | as below |
| PlaylistImport.mm | 187 | S | 40/100/47 | core/ImportPaths.{h,cpp} + fb2k/PlaylistImport.cpp + NSURL edge | Moves to core: the URL-to-path rule (142-161) and the pre-sort by last path component. Completion (35-105) is F. Blockers: NSURL, `localizedStandardCompare:` (137, 172), `hasPrefix:@"/"` as the absolute-path test (144) | ImportSorterTests.cpp, ImportURLStringTests.mm, PlaylistActionPlanTests.cpp; path rule and pre-sort: none |
| PlaylistKindsService.h | 75 | F | 0/75/0 | fb2k/PlaylistKindsService.h | Nothing | as below |
| PlaylistKindsService.mm | 164 | F | 0/164/0 | fb2k/PlaylistKindsService.cpp | libdispatch, one NSNotification post, SimPlaylistNotifications.h (Foundation) | PlaylistKindsTests.cpp, KindStyleTests.cpp (rules) |
| PlayRouterService.h | 211 | F | 0/211/0 | fb2k/PlayRouterService.h | shared/JLPlayRouter.h includes `<dispatch/dispatch.h>` for one hop (line 154) | as below |
| PlayRouterService.mm | 520 | F | 0/520/0 | fb2k/PlayRouterService.cpp | Foundation import, one notification post, SimPlaylistNotifications.h (Foundation), `strcasecmp` through SearchSession.h. The clock is probe only | JLPlayRouterCoreTests.cpp, JLPlayRouterTests.cpp, RoleReadsTests.cpp, RoleListMemoTests.cpp, BrowsingPrefsTests.cpp (behind it) |
| SDKGuard.h | 50 | S | 0/40/10 | fb2k/SDKGuard.h + Mac hook | `@try`/`@catch` and block parameter. Becomes a template over a callable, as FileInfoReader.mm already has; the Mac build adds the NSException hook. `dispatchAsyncGuarded` needs the main hop or worker facility too | none |
| SdkPlaylistHost.h | 155 | F | 0/155/0 | fb2k/SdkPlaylistHost.h | DetectionCore.h (NSArray) | as below |
| SdkPlaylistHost.mm | 813 | S | 80/693/40 | core/PlaylistOrder.h + fb2k/SdkPlaylistHost.cpp + NSURL edge | Moves to core: `TakenPlaces`, `isPermutation`, `markRuns`, runs from a mask, the sort-job registry. Blockers: libdispatch, `__atomic_*` builtins (use `std::atomic_ref`), NSURL and NSString in `importURLs`, `importPaths`, `stringFrom`; ImportURLString.h (Foundation) | PlaylistHostTests.mm, PlaylistCommandsTests.mm with FakePlaylistHost.h (the interface, not this class) |
| SearchElement.mm | 47 | N | 0/0/47 | stays | `ui_element_mac` registration | SearchHostParamsTests.mm (parameters) |
| SearchPageShortcut.h | 45 | N | 0/0/45 | stays | NSEvent and responder types | as below |
| SearchPageShortcut.mm | 108 | N | 0/0/108 | stays | NSEvent monitor and responder chain. Its step rules are in UI/SimPlaylistMenuSearch.h, another slice | SimPlaylistMenuSearchTests.mm |
| SearchProbeFake.h | 109 | N | 0/0/109 | stays | Probe only. The code would fit F, but nothing on Windows runs the probe | n/a |
| SearchProbeFake.mm | 403 | N | 0/0/403 | stays | Same | n/a |
| ShellDependency.h | 57 | N | 0/0/57 | stays | Mac component installer | as below |
| ShellDependency.mm | 572 | N | 0/0/572 | stays | NSAlert, installer, Mac bundles. Rules are already in Core/ShellDependencyRules.h | ShellDependencyTests.mm, SimPlaylistShellSetConfirmViewTests.mm |
| ShellTrialService.h | 88 | N | 0/0/88 | stays | JL Shell is a Mac component, so there is nothing to try on Windows | as below |
| ShellTrialService.mm | 140 | N | 0/0/140 | stays | Same. Its profile path, component list and restart calls are SDK code if they are ever needed | ShellTrialTests.cpp, ShellTrialFilesTests.mm (rules) |
| SimPlaylistSettingsLoader.h | 56 | F | 0/56/0 | fb2k/SettingsLoader.h | Nothing | as below |
| SimPlaylistSettingsLoader.mm | 143 | S | 60/80/3 | core/SettingsSchema.{h,cpp} + fb2k/SettingsLoader.cpp | Moves to core: `loadSettings` (96-137), `configKeyFor` and the accepted range in `saveAlbumArtSize` (88-94) as one table over an injected reader. Blockers: GroupPreset (Objective-C), `fb2k_ui::rowHeight` in shared/UIStyles.h, NSNotification | SimPlaylistSettingsTests.mm; DisplayStyleOptionsTests.mm repeats the loader for its keys and could use the real one |
| SourceHost.h | 257 | S | 120/137/0 | core/SearchHostTypes.h + fb2k/SourceHost.h | VolumeLocality.h (POSIX), of which only `HostFileStats` is needed, and SearchSession.h (`strcasecmp`, 957, which orders the sources) | as below |
| SourceHost.mm | 1423 | S | 600/823/0 | core/SearchHostLogic.{h,cpp} + fb2k/SourceHost.cpp | Moves to core: `showKey` (421), play-start choice in `act` (455-468), `pump`/`setTimer`/`onTimer` wake logic (579-616), source list with the Local split (782-810), Return, takeover and settle rules (900-980), `rowVerb` (1000-1114), `navigationStep` (1163-1231) with the gate in `navigate` (1116-1161), `textOfGuid` (51), `takePage` with the handles kept beside the rows (346-392, needs an opaque handle type), state reading and poll (548-576), `HostResolveNotify` (703-731), resolve deadline and generation (853-898). Blockers: `dispatch_async` and `dispatch_after`, the clock (`CLOCK_UPTIME_RAW` in `nowMs`), the two headers above. `guarded` is a plain `catch (...)`: its comment says that also catches Objective-C exceptions in 64-bit Objective-C++. That it still does from a `.cpp` file is untested; the probe's throwing fake source can check it | SearchSessionTests.cpp, SearchNavigationTests.mm, SearchRowVerbsTests.cpp, ShowHoldTests.cpp, SourceWalkTests.cpp, JLSourceContractTests.cpp (parts); the host: probe only |
| StatusHost.h | 94 | S | 0/60/34 | fb2k/StatusHost.h + Mac panel adapter | Pill type and `dispatch` type in the API | as below |
| StatusHost.mm | 497 | S | 40/377/80 | fb2k/StatusHost.cpp + Mac panel adapter | Coalescing flags, the panel lookup and the first-draw claim (345-392) to core. Provider enumeration, `readLine`, `readItems` are F behind a `StatusPanels` interface. Pill calls and the reveal notification stay | StatusLineModelTests.cpp, SimPlaylistStatusPillTests.mm; the host: probe only |
| TagRead.h | 36 | F | 0/36/0 | fb2k/TagRead.h | Nothing | as below |
| TagRead.mm | 60 | F | 0/60/0 | fb2k/TagRead.cpp | Only that Core/SearchFold is CoreFoundation | TagValuesTests.cpp, SearchFoldTests.mm (helpers) |
| TagWriter.h | 46 | F | 0/46/0 | fb2k/TagWriter.h | Nothing | as below |
| TagWriter.mm | 145 | F | 0/145/0 | fb2k/TagWriter.cpp | The `runGuarded` block. `realpath` is probe only | TagEditRulesTests.cpp (rules); writing: probe only |
| WelcomeCoordinator.h | 86 | S | 30/0/56 | core/WelcomeFlow.h + Mac class | Objective-C class | as below |
| WelcomeCoordinator.mm | 660 | S | 150/60/450 | core/WelcomeFlow.{h,cpp} + fb2k/WelcomeStore.cpp + Mac class | Moves to core: the phase machine with check serials, outcome handling after the sheet ends, the write rule that stops at the first value that does not read back (`runWrites`, 261-304). `readStored` is F. Window observers, sheet and full-screen handling stay | WelcomeSheetPolicyTests.mm, SimPlaylistWelcomeSheetTests.mm; the phase machine: probe only |

## Behaviour that must not change

### Text

- **Case and accent folding:** search uses `CFStringFold` without a locale, ignoring case, accents and width. The result is not normalized. ASCII text takes a separate path that only lowers A-Z. Genre comparison (`tagKey`) trims, ignores case only, and normalizes to NFC.
- **Track identity:** hashes use the path bytes and the subsong. Deduplication compares handles first; paths with non-ASCII characters are also compared in NFC.
- **Import order:** `localizedStandardCompare:` on the last path component, which follows the user's locale and sorts digits by value. The sort is stable, and `keepOrder` skips it.
- **Import paths:** a file URL, or an absolute path without a scheme, becomes a plain path. Anything else keeps its `absoluteString`, percent-encoding included. A file reference URL resolves to the file's path when read.
- **Invalid UTF-8:** such strings are dropped, in drag paths and in menu titles from providers.
- **Source order:** Local comes first, then the known sources in a fixed order, then the others by name with `strcasecmp`. The replacement must stay a plain ASCII compare, and the sort stable.
- **Indexing:** no UTF-16 text indexing was found in this slice. NSIndexSet and NSRange carry playlist positions here.

### Stored keys and formats

- SimPlaylist's own keys have the prefix `foo_simplaylist_mac.` and are listed in `Core/ConfigHelper.h`. Keep the prefix on Windows too, unless the user decides otherwise.
- A stored empty string reads as missing. `-1` in a display style by kind means "Same as Playlists". Nothing writes a default value.
- Keys without the prefix, shared with other components: `jl.browsing.enabled`, `jl.browsing.owner.browser`, `jl.browsing.owner.nowplaying`, `jl.playlist.kinds`, `jl.dependency.simplaylist_set`.
- Scroll anchors are JSON, one per playlist GUID. The decoder's treatment of booleans, fractional numbers, overflow and bad offsets must stay.
- The router's origin is a binary playlist property.
- Caches are in `<profile>/simplaylist_layout/` and its `art/` folder. The profile path arrives as `file://` and the prefix is stripped.
- GUIDs: layout `{8FE5C4B4-619D-4D89-8567-1D96C32E2162}`, File Info `{4B18CCBD-9078-458B-8622-AC21AD27B8D6}`, search `{27278802-A1B0-41B6-92EA-49B477F2474A}`, Local source `{0732080C-3AC9-4082-8CA7-0A7C7109481F}`. Source GUID text is upper case with braces; the component's GUID text has no braces.
- Every layout name and alias in `ComponentInfo.h`. Matching is case-sensitive.

### Order and timing

- Pending playlist changes are flushed before any other handler or any arriving result runs.
- Playlist callbacks only read. Edits happen at least one main-loop turn later, and so do all "done" and delivery calls.
- Quit order: Main.mm's `on_quit` first stops the search page shortcut and the File Info watches. `shutdownCallbacks` then goes: router, kinds, gate, header sorts, search, welcome, status, art, background builder, save, layout flush (at most 0.3 s), playing guard timer, playlist set callback, library sort, Finder policy, own, bound and metadb callbacks, then a wait of at most 1 s for workers.
- Aborts of header sorts and art loads are sent off main, because `abort()` runs callbacks synchronously. At quit they go out before the timed wait.
- A worker's host objects are released before its place in the `ShutdownGate` is given up. If the wait timed out, they are leaked on purpose.
- The `search_index` is created and released on the main thread only. This comes from the Mac host; the rule should be kept on Windows until it is tested there.
- The decorator callback adapter is leaked on purpose, because providers may still be calling it.
- A provider that throws is hidden until foobar2000 restarts, and that is logged once. On Mac this includes NSException.
- **Block captures:** a block keeps a C++ reference as a reference, and copies other captures as const; `__block` variables are shared. A lambda `[=]` copies the referred object and `[&]` dangles after a hop. So a mechanical block-to-lambda rewrite can change lifetimes; `deliver` in LocalSourceProvider.mm (1345-1353) holds its own pointer for this reason. A hop to main must not capture the `GateHeld` work, or its place in the gate waits for main. See `knowledge_base/16_BLOCKS_AND_CPP_REFERENCES.md`.
- **Clocks:** SourceHost and LocalSourceProvider use `CLOCK_UPTIME_RAW`, which stops during sleep; StatusHost and the background builder use `std::chrono::steady_clock`. Don't merge them without checking what happens to deadlines across sleep.
- **Patched snapshots:** `snapshotPatched` and `mergeChangedTracks` change a list in place only when nothing else holds it (`use_count() == 1`). One extra `shared_ptr` copy silently turns the fast path off.
- A Local `Build` is always deleted on main, whoever lets go of it last.
- Local answers in two hops: the track page first, then albums, artists and completion. Sinks are never called inside `search()` or `resolve()`. Local declares no search or resolve deadline of its own.
- Item events of the role playlists never mark the Local corpus dirty. The role is read one hop later, because the router may write its owner record first.
- There is one `jl_router::Instance` per component, in one source file. Templates instantiated with router types stay in that file's anonymous namespace.
- Decorations: a generation mismatch drops the answer, clears the in-flight marks and asks for a redraw. An all-pending or empty answer is stored and not asked again until invalidated. An answer of the wrong length skips that provider.
- The playing guard's NSTimer runs in the default run-loop mode only, so not during menu tracking or a modal, while main-queue hops may still run then. A Windows timer would differ.
- The Finder-open detector stays suppressed during the override and one more hop, and is disarmed one hop after the clear. This depends on hops running in order.
- The welcome writes run in one config store transaction and stop at the first value that doesn't read back.
- Metadb changes marked `fromhook` skip art, fold and File Info work but still advance the metadb epoch.

| Value | Now |
|---|---|
| Change flush | next main-loop turn, no delay |
| Layout flush at quit; wait for workers at quit | at most 0.3 s; at most 1 s |
| Playing playlist guard | every 2 s, tolerance 0.5 s |
| Local search debounce; gap between rebuilds | 0 ms with the own engine, 150 ms with the core one and for query syntax; 2 s |
| Local rows per kind; hits looked at for albums and artists | 10; 2,000 |
| Local snapshot slice; tracks per `add_tracks` | 8,192; 4,096 |
| Default resolve deadline; search deadline | 60 s (at most 300 s); 15 s (at most 60 s) |
| Source state poll | 1 s |
| Orphan sweep | 30 s |
| Welcome checks; full-screen transition limit | 1.0 s and 0.3 s; 5 s |
| Decoration handles; group members | 20,000; 64 |
| Status line coalescing | 250 ms |
| Background builder: start delay; quiet time; art wait | 10 s; 3 s; 60 s |
| Background builder: gap between turns; look; pause poll | 0.25 s; 0.5 s; 0.05 s |
| Background builder: tracks per chunk; pace; directory budget | 64; 0.001 to 0.1 s; 64 MiB |

## Dependencies on other components

- **shared/JLPlayRouter.h and JLPlayRouterCore.h:** the core is plain C++. The SDK half includes `<dispatch/dispatch.h>` for one hop, at line 154. Other components include these headers, so the hop must change without changing its timing.
- **jl_source_api.h, jl_status_api.h, jl_decorator_api.h:** SDK only. They are contracts between separately built components. Changing one breaks older builds, and the source API v1 is frozen.
- **jl_playlist_kinds.h:** plain C++; Plorg writes the data.
- **jl_pasteboard.h:** AppKit. The entity model and its validation can be split from NSPasteboard and property lists. It belongs to every component that drags tracks, so it needs one owner.
- **jl_search_page.h, jl_dependency/, JL Shell:** Mac only.
- **UIStyles.h:** `rowHeight` is needed by the settings loader. Move the number to core and leave the rest.
- **Core slice:** GroupLayout, DetectionCore, GroupCacheStore, GroupCacheCodec, ArtStore, DecorationStore, GroupPreset, GroupPresetStore, ScrollAnchorCodec, SearchFold, TrackPathKey, ImportURLString, PlaylistCommands, SimPlaylistNotifications, AlbumArtCache, AtomicFile, VolumeLocality, SearchSession. VolumeLocality must be split: `HostFileStats` and the path rules to core, mount table and `stat` calls to platform.
- **UI slice:** SimPlaylistController and its categories, the welcome sheet, status pill, drag item and drop payload are called from here. Interfaces have to replace those calls before the callers can be shared.

## Facilities needed

| Facility | Used by | Notes |
|---|---|---|
| Run on main later, after a delay, repeating with tolerance; cancellable; "am I on main" check | nearly every F file | `fb2k::inMainThread` exists on both platforms. Whether it keeps the order of `dispatch_async` on Mac is untested, so the first Mac version should stay on libdispatch |
| Serial worker queues with priority | Local search, detection, decorations, builder, find index | Two priorities are used: user-initiated and utility. Aborts also need a concurrent queue off main |
| Monotonic clock, thread CPU time | search, builder | Injected into core code. Two monotonic clocks are in use: one stops during sleep, one is `steady_clock` |
| Guarded call | every provider and SDK call | Template over a callable, with a Mac hook for NSException; also a guarded form of the asynchronous hop |
| Notifications | settings, browsing, kinds, status, shell | Replaces NSNotificationCenter posts from shared code. The Mac UI can keep listening to notifications through a bridge |
| Fold and NFC | search, tags, track identity | Output must equal CoreFoundation's |
| Natural compare by locale | import | |
| ASCII compare without case | source order, volume rules | Replaces `strcasecmp` and `strncasecmp` |
| URL and path handling, percent-decoding | import, drag, File Info, caches | Includes "is this an absolute native path", the `file://` strip, join and last component, for `C:\` and UNC paths too |
| UTF-8 validation | drag, decorations | |
| JSON | scroll anchors, dependency note | |
| Config store with read-back | settings, anchors, welcome | `Core/ConfigHelper.h` already uses only the SDK |
| File stats without following links, volume kind, directory listing and size, atomic file write | drag, search rows, caches | |
| Digest | art cache keys | CommonCrypto now; existing file names must still match on Mac |
| Opaque track handle | search logic in core | Stands for `metadb_handle_ptr` |
| Shutdown gate, trace marks | all workers | `ShutdownGate.h` is already portable; the marks are empty in normal builds |
| Interfaces: `IPlaylistPanel`, `StatusPanels`, `ArtCache` | callbacks, status, builder, layout cache | The panel registry holds panels weakly |
| Row height | settings loader | From UIStyles.h |

## What the Windows version must supply natively

- `ui_element` registrations for the playlist, search and File Info panels, with their own saved configuration.
- The other side of the interfaces above: panels, status display, art cache.
- Drag and drop through `IDataObject` and `IDropTarget`. The SDK's `create_dataobject` and `process_dropped_files_async` exist only on Windows and cover the plain track case.
- Context menus from the plain action list, the search page shortcut, the welcome dialog.
- Implementations of the worker, timer, clock and Unicode facilities.
- Checked in foobar2000 for Windows: the name and refill behaviour of the library selection playlist, how files opened from Explorer arrive, `search_index` threading, and whether `sort_by_format_v2` and `playlist_manager_v5` behave the same. The SDK declares these services without a platform guard; none of this has been tested on Windows.
- Not needed: the shell trial, the dependency installer, `DebugSupport.mm`, the probe.

## Suggested order

After each step the Mac component builds, its tests pass and the probe build still compiles. The probe calls most of these classes directly, so a renamed function has to be changed there too.

1. **Facilities.** Add main hop, timers, workers, clock and guard, with Mac versions that use the same libdispatch calls as now. Nothing else changes.
2. **Small SDK files.** First split `VolumeLocality.h` and `DragNativePath.h`, and replace `strcasecmp`. Then, with the guard as a template, rename `FileInfoReader`, `TagWriter` and `DebugDummyDecorator` to `.cpp`. `TagRead` can follow when SearchFold has a portable form. `ConfigAnchorStore` waits for step 5: its headers import Foundation today.
3. **Small core pieces, each with new tests.** Settings schema, `file://` helper, Finder open plan, watched playlists, permutation and run helpers.
4. **Services with few blockers.** `PlaylistKindsService` and `PlayRouterService` need the notification facility and a plain-C++ `SimPlaylistNotifications.h` first. `LibrarySelectionSort`, `PlayingPlaylistGuard`, `FinderOpenPolicy`, `PlaylistKindsService`, `PlayRouterService`, `PlaylistFindIndex`.
5. **After the Core slice has converted GroupLayout, DetectionCore and the stores.** `ConfigAnchorStore`, `GroupDetectionService`, `LayoutCache`, `SdkPlaylistHost`, then `BackgroundLayoutBuilder`.
6. **Import and drag.** Record the current results of `localizedStandardCompare:` and the URL rule as fixtures first, then move `PlaylistImport` and the drag plan.
7. **Decorations.** The cache together with `DecorationStore`.
8. **Panels behind interfaces.** `PlaylistCallbacks`, then `StatusHost`.
9. **Search.** `SourceHost` first, then `LocalSourceProvider`. For each, move the state machine to core with tests against a fake clock and fake sources, then convert the SDK part. Compare the probe's `search_host` and `search_flow` trials before and after.
10. **Welcome.** Move the phase machine. The Windows dialog can come later.

## Open points

- `OpenPathProbe.mm` was classified from its header comment, includes and section headings, not line by line (31,152 lines). The check covered the other files over 400 lines, the N files (the first 181 lines and the headings of the probe; `ShellDependency.h` and `SearchProbeFake.h` by their declarations only) and over a third of the P and F files.
- Quit order and the playlist watch counts have no unit test. Add tests before moving them.
- Whether Windows should use the same config key prefix is the user's choice. A Windows installation has its own profile, so either works.
