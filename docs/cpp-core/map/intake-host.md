# Intake host layer and command-line tool: extraction map

Slice: `extensions/foo_jl_intake_mac/src/Integration`, `extensions/foo_jl_intake_mac/src/UI`, and `tools/intake`.
Read at `492ccaa1` on `dev/cpp-core`. Nothing was built or run for this map. `src/Core` is another map; it is named here only where this slice depends on it.

The C++/Objective-C++ part was read in full. The TypeScript part was read in full for the platform-facing files (`archive`'s tool selection, `fflags`, `lock`, `proc`, `publish`, `python`, `shimdir`, `tierroot`, `util`, `volumes`, `layout`, `journal`) and otherwise by searching every file for paths, spawns, signals, modes and platform names, then reading the hits. Statements about how Bun, Node or Python behave on Windows are from knowledge of those runtimes and are **untested**.

**Second check, same commit.** File lists and line counts were compared with git. All class N files, all files over 400 lines and a good part of the others in Integration and UI were read again. In the tool, most of `src` was read again; `hints`, `zipnames`, `types`, `tagsources`, `rarheaders` and `shim/tag_io.py` only by imports, exports and a search for platform terms. The corrections are worked in below. Line numbers are of this commit; line estimates per layer were not measured again.

## Result

| | Lines |
|---|---:|
| Integration + UI, total | 18,196 |
| of which can become core (std only) | about 7,670 |
| of which SDK layer, both platforms | about 3,230 |
| of which stays native | about 7,295 |
| `tools/intake/src` (TypeScript, not converted) | 16,091 |
| `tools/intake/shim` (Python, not converted) | 1,236 |

- Integration is mostly C++ already. What ties it to the Mac is Grand Central Dispatch (blocks, `dispatch_after`), run-loop callouts for modal prompts, a few notifications, the log file and the sheets in `IntakeActions.mm`.
- The biggest move is `IntakeActions.mm` (about 2,600 of 3,653 lines). It needs one new facility, an executor with timers, and one interface for dialogs. That interface is larger than title, text and buttons (see "Prompts" below).
- The tag review session (`IntakeTagSession.mm`) is a full state machine that touches AppKit only through its window. It moves almost whole, once the `TagReviewModel` and the clock, which the window owns today, move with it.
- The command-line tool does not work on Windows today. It refuses every Windows path at setup, and `execute` refuses every target. Several other checks do the opposite and silently pass on Windows paths (see "Checks that fail open"). It needs its own piece of work before a Windows Intake can do anything beyond showing status.

## Classes and target names

**P** already plain C++; **M** mechanical conversion; **S** split needed; **F** SDK layer usable on both; **N** native only.
In the class column, `core/fb2k/native` gives estimated lines per layer. Estimates, not measurements.

Target names are proposals: core in `src/Core/*.cpp`, SDK layer in `src/Integration/*.cpp`, Mac-only in the existing `.mm`, Windows-only in `src/Win/`.

"SDK, none" in the tests column means: no test includes the file, because it needs the SDK. No test includes any file of `src/Integration` (checked by grep). Tests named after it cover the Core module it calls.

## Table: Integration

| File | Lines | Class | Target file | What blocks it | Existing tests |
|---|---:|---|---|---|---|
| `Integration/ComponentInfo.h` | 20 | P 0/20/0 | same | nothing; component file name differs (`.component` / `.dll`) | none |
| `Integration/Main.mm` | 70 | S 0/45/25 | `Integration/Main.cpp` + `Main.mm` (prefs page) | `preferences_page` returns an `NSViewController` through `wrapNSObject`; Windows needs `preferences_page_v3`. `VALIDATE_COMPONENT_FILENAME` differs. About text says "Apple silicon Mac" | SDK, none |
| `Integration/IntakeActions.h` | 469 | S 330/99/40 | `Core/IntakeActionsController.h` + `Integration/IntakeActions.h` | mostly contract text for the flows; `NSWindow` in the sheet functions | SDK, none |
| `Integration/IntakeActions.mm` | 3653 | S 2600/450/603 | `Core/IntakeActionsController.cpp`, `Integration/IntakeActions.cpp`, `UI/IntakeActionSheets.mm` | 44 `dispatch_*` lines, 3 `CFRunLoopPerformBlock` + `CFRunLoopWakeUp` (modal prompts), blocks as callbacks, `__weak NSWindow`, window under the pointer, `NSAlert` in flow structs, `pid_t`, `@autoreleasepool` | SDK, none. Core parts: ProposeChain, GcPlan, ExecutePlan, ExecuteFollowUp, ExecuteTracker, MutationLane, MutationResult, RunProgress, AutoScan, AutoScanResult, CollectionSearch, RejectReason, ActionTable; mock CLI: MockScan, MockExecuteModes, MockCli05 |
| `Integration/IntakeActivityHub.h` | 134 | S 134/0/0 | `Core/IntakeActivityHub.h` | nothing in the header | ActivityTests, ActivityStatusTests (Core model) |
| `Integration/IntakeActivityHub.mm` | 214 | S 214/0/0 | `Core/IntakeActivityHub.cpp` | `dispatch_after(dispatch_walltime)` in `scheduleExpiry`, `dispatch_async` to main; calls `providerCurrentView()` (SDK layer) in `labelIn`, `activityBeginRun`, `activityLabelFor`, so the view getter must be injected. `runsTracked` is atomic (read on the loader queue) | SDK, none |
| `Integration/IntakeAutoScanDriver.h` | 128 | S 128/0/0 | `Core/IntakeAutoScanDriver.h` | FSEvents event ids in the interface | AutoScanTests, AutoScanResultTests (Core) |
| `Integration/IntakeAutoScanDriver.mm` | 413 | S 393/0/20 | `Core/IntakeAutoScanDriver.cpp` | GCD with `dispatch_walltime` (239, 395), `FSEventsGetCurrentEventId`, `lstat` in `checkPresence`, `readMountTable()`. Needs `actionsLaneFree`, `actionsStartAutoScan`, `actionsAfterRunScan` as injected functions | SDK, none |
| `Integration/IntakeConfig.h` | 141 | F 40/101/0 | same; settings struct to `Core/IntakeSettings.h` | nothing | SettingsParseTests, TintTests (Core parsing) |
| `Integration/IntakeConfig.mm` | 117 | F 0/117/0 | `Integration/IntakeConfig.cpp` | `#import` only | SDK, none |
| `Integration/IntakeDecoratorProvider.h` | 39 | F 0/39/0 | same | nothing | DecorationMapTests (Core) |
| `Integration/IntakeDecoratorProvider.mm` | 288 | F 0/288/0 | `Integration/IntakeDecoratorProvider.cpp` | two `@autoreleasepool`, one background `dispatch_async` | SDK, none; DecorationMapTests, GroupBadgeTests |
| `Integration/IntakeFieldProvider.h` | 94 | F 20/74/0 | same | nothing | FieldsTests, FieldStateTests (Core) |
| `Integration/IntakeFieldProvider.mm` | 472 | F 40/432/0 | `Integration/IntakeFieldProvider.cpp`; throttle to `Core/IntakeRefreshThrottle.h` | 16 `dispatch_*` lines, `strncasecmp`, `/Volumes/` and `mac-volume` handling | SDK, none; FieldsTests, FieldStateTests, VolumeTableTests |
| `Integration/IntakeMounts.h` | 38 | P 38/0/0 | same | nothing | MountAliasesTests uses the entry type |
| `Integration/IntakeMounts.mm` | 47 | N 0/0/47 | `IntakeMounts.mm` + `Win/IntakeMounts.cpp` | `getmntinfo_r_np` and `statfs` are macOS calls | none |
| `Integration/IntakeNativePath.h` | 55 | F 30/25/0 | same | nothing | SlowVolumeGuardTests (Core) |
| `Integration/IntakeNativePath.mm` | 96 | F 0/96/0 | `Integration/IntakeNativePath.cpp` | `strncasecmp`; "absolute means a leading `/`" | SDK, none |
| `Integration/IntakeService.h` | 206 | S 100/71/35 | `Core/IntakeServiceCore.h` + `Integration/IntakeService.h` | Foundation, for two notification names | SDK, none |
| `Integration/IntakeService.mm` | 715 | S 400/150/165 | `Core/IntakeServiceCore.cpp`, `Integration/IntakeService.cpp`, `Integration/IntakeServiceMac.mm` | `NSNotificationCenter`, `NSWorkspace` mount events, `NSBundle`, `~/Library/Logs` path, FSEvents id, GCD (a `dispatch_queue_t` goes to `startCliCommand`), `gettimeofday`/`localtime_r`/`strftime` and `fopen` append for the log, `lstat` of the bundled tool, `processEnvironmentSnapshot()` (main thread only) | SDK, none; LoaderTests, LiveUpdateTests, WatcherTests, SetupStateTests (Core) |
| `Integration/IntakeSetupFlow.h` | 85 | S 45/0/40 | `Core/IntakeSetupHost.h` + same | Cocoa types in the interface | MockSetupTests, SetupModelTests (Core) |
| `Integration/IntakeSetupFlow.mm` | 244 | S 120/0/124 | `Core/IntakeSetupHost.cpp` + `UI/IntakeSetupFlow.mm` | sheet delegate forwarder, `NSNotification` observers (the notice carries its sender, `setupFlowNotificationObject()`), `NSWindow` | SDK, none; MockSetupTests |
| `Integration/IntakeStatusProvider.h` | 25 | F 0/25/0 | same | nothing | ActivityStatusTests (Core) |
| `Integration/IntakeStatusProvider.mm` | 199 | F 0/199/0 | `Integration/IntakeStatusProvider.cpp` | `#import` only (its one `dispatch_async` is in a comment) | SDK, none |
| `Integration/IntakeSwap.h` | 182 | F 100/82/0 | same; result types to Core | nothing | SwapPlannerTests (Core) |
| `Integration/IntakeSwap.mm` | 770 | S 230/520/20 | `Core/IntakeSwapRun.cpp` + `Integration/IntakeSwap.cpp` | GCD, two `@autoreleasepool`, `stat`/`errno`, `strncasecmp`, `file://` canonical form with a round trip through `g_get_native_path`. The NFC/NFD re-spelling is already in Core | SDK, none; SwapPlannerTests, MountAliasesTests, SidecarMembersTests |
| `Integration/IntakeTagFlow.h` | 82 | F 0/82/0 | same | session type is Objective-C | TagFlowRulesTests (Core) |
| `Integration/IntakeTagFlow.mm` | 596 | S 260/316/20 | `Core/IntakeTagWriteFlow.cpp` + `Integration/IntakeTagFlow.cpp` | `IntakeTagSession *`, GCD, `unlink`, `pid_t`, `/`-based `lastComponent`, `file://` canonical form. Calls on the session to keep in its new interface: `shows:`, `busy`, `anotherAlbumAsked`, `closeWithoutAsking`, `closeForQuit`, `statusChanged:`, `address`, `window.showAndFocus` | SDK, none; TagRereadTests, TagWriteRunTests, TagFlowRulesTests, MockTagsTests |

Not in the table: `src/Prefix.pch` (23 lines) and `src/fb2k_sdk.h` (15), directly under `src`. Both belong to the build set-up; the Windows project needs its own precompiled header.

## Table: UI

| File | Lines | Class | Target file | What blocks it | Existing tests |
|---|---:|---|---|---|---|
| `UI/IntakePreferencesController.h` | 14 | N 0/0/14 | same | view controller declaration | none |
| `UI/IntakePreferencesController.mm` | 1736 | S 450/0/1286 | `Core/IntakePrefsModel.cpp` + same | AppKit controls, colour wells, open panels, `NSString` ranges, a private serial check queue, `lstat`, `NSNotificationCenter`, `performSelector:afterDelay:` 0.25 s for tint writes, `NSHomeDirectory`, main-thread environment snapshot, `NSWorkspace` reveal | none directly; the page and cards under it are tested |
| `UI/IntakePrefsCards.h` | 210 | N 0/0/210 | same | Auto Layout card views; page layout constants are already in Core, the card style constants are in the `.mm` | PrefsCardsTests |
| `UI/IntakePrefsCards.mm` | 458 | N 0/0/458 | same | as above, plus U+2060 word joiners for AppKit line breaking and the card style constants (18-30: corner 8, border 1, fill 0.035, gaps) | PrefsCardsTests |
| `UI/IntakePrefsPage.h` | 192 | N 0/0/192 | same | scroll view and key-view loop | PrefsPageTests |
| `UI/IntakePrefsPage.mm` | 388 | N 0/0/388 | same | placement is already `Core/IntakePrefsLayout`; the rest is AppKit. Its hold on the key-view loop works around the Mac Preferences window; the acceptance test kit searches for its debug lines | PrefsPageTests, PrefsLayoutTests |
| `UI/IntakePrefsSetup.h` | 110 | N 0/0/110 | same | AppKit views | PrefsPageTests |
| `UI/IntakePrefsSetup.mm` | 271 | S 60/0/211 | `Core/IntakePrefsModel.cpp` + same | labels; `IntakePrefsSettingsWatch` is an `NSNotificationCenter` observer (no timer) that filters by sender and holds a re-read until the page is shown | PrefsPageTests |
| `UI/IntakeSetupSheet.h` | 167 | S 30/0/137 | `Core/IntakeSetupPresenter.h` + same | window controller; delegate protocol | SetupSheetTests |
| `UI/IntakeSetupSheet.mm` | 1636 | S 350/0/1286 | `Core/IntakeSetupPresenter.cpp` + same | AppKit pages, table editing, focus loop, `CFAbsoluteTimeGetCurrent` for the build line (same clock as Core's `startedAt`), one `dispatch_async`, `NSWindowWillCloseNotification` of the host, `NSWorkspace` reveal, `/Volumes/...` example paths | SetupSheetTests |
| `UI/IntakeTagReviewWindow.h` | 274 | S 60/0/214 | `Core/IntakeTagReviewPresenter.h` + same | request, control, notice and prompt types are Objective-C | TagReviewWindowTests |
| `UI/IntakeTagReviewWindow.mm` | 2034 | S 500/0/1534 | `Core/IntakeTagReviewPresenter.cpp` + same | `NSOutlineView` items, field editor, cells, a 1 s `NSTimer` in common modes, `systemUptime` clock, 2 `dispatch_async`, `runModal` when the window is not visible | TagReviewWindowTests, TagReviewTests (Core) |
| `UI/IntakeTagSession.h` | 185 | S 160/0/25 | `Core/IntakeTagSession.h` | Objective-C class; `NSTimeInterval` | TagSessionTests |
| `UI/IntakeTagSession.mm` | 929 | S 840/0/89 | `Core/IntakeTagSession.cpp` | window calls, GCD (serial queue + main), `NSString`, weak references, `getpid`, `unlink`; model and clock are owned by the window (`_window.model`, `_window.clock()`, `hasRelease`) | TagSessionTests, MockTagsTests |

### What moves in each split

| File | Functions or parts | Lines |
|---|---|---:|
| `IntakeActions.mm` | `ActionsState` 436-579; `liveContext`, `whyNotStartable` 581-618; `LaneRun`, `onBudget`, `onFinished`, `onRefused` 750-901; `startOnQueue` 905-931 | 350 |
| | chunked propose 933-1279: `chainLaneFree`, `chainRefreshThenNext`, `runNextChunk`, `chainJoin`, `onChunk*`, the 2 s retry | 345 |
| | auto-scan results 1281-1454; `runMutation` 1468-1553 | 260 |
| | collections flow 1660-1900, without `showPicker` | 130 |
| | execute, resume and detached runs 1902-2368, without `showExecuteSheet` | 420 |
| | delete flow 2388-2845, without `showDeleteSheet` and the playlist row count | 360 |
| | follow-ups 2847-2992; leftover-run scan 2994-3089; entry points 3093-3344; exported functions 3348-3651, without the menu glue | 700 |
| | picker rules: `moveHighlightBy` (skips header rows), `chosenName`, `rootCountText`, `idList` | 35 |
| `IntakeActions.mm`, SDK part | `countIncomeRows`, `activePlaylist` 2378-2433; `menuTableFor`, `actionsBuildMenu`, `actionsExecute` 3508-3607; the swap calls | 450 |
| `IntakeActivityHub.mm` | everything, on an executor with a wall-clock timer | 214 |
| `IntakeAutoScanDriver.mm` | everything but the event id source and the presence check | 393 |
| `IntakeFieldProvider.mm` | `scheduleRefresh` throttle 172-186, `containsId`, the volume-learning rule | 40 |
| `IntakeService.mm` | `applySettings` 316-359, `testCli` 362, `setupConfig` 406, `doctor` 432, `actionInfo` 495, `mutationConfig` 515, `chooseCli`, the relink schedule 568-594 | 400 |
| `IntakeSetupFlow.mm` | `makeHost` 107-157, `savedSettings`, `firstSentence`, the busy state | 120 |
| `IntakeSwap.mm` | `planOnQueue` 97-212 with injected `stat` and mounts, the counting and wording of results | 230 |
| `IntakeTagFlow.mm` | `RunningWrite`, `FlowState`, `writeEnded` 233, `startWrite` 314-397, adoption 441-549 | 260 |
| `IntakePreferencesController.mm` | `ComputeSetupProbes`, `ComputePathHints` 222-249; `LineRanges` 253-271; `ComputeShareLinkFlags` 293-327; change detection in `saveAllFields` 981-1016; `refreshSetupSection` input 1116-1135; `refreshRequirements` policy 1140-1162; `rulesSetupPressed` 1186-1220; `applyPathHints` texts 1222-1309; folder and link problem lists 1312-1434; tint save rules 1543-1625; income rows 1688-1696 | 450 |
| `IntakePrefsSetup.mm` | `titleForButton` 52-60; pending rule of `IntakePrefsSettingsWatch` 221-271 | 60 |
| `IntakeSetupSheet.mm` | fixed texts 21-36; `SameIncome`, `SameFindings` 206-223; `FooterFor` 226-301; `titleForPage` 393-406; problem, income, rules and maps states 1059-1239; `specFromPage` rules 1243; requirements state 1033-1057; summary text 1115-1142; finding icon and colour roles 794-808; journal default path 1385; `addIncomeFolders`, `removePressed` 1404-1430 | 350 |
| `IntakeTagReviewWindow.mm` | row and group keys, expansion memory and the row tree 805-917; `fitColumnsIfShownChanged` 923-937; header lines 976-1032; `updateControls`, `updateFooter` 1036-1113; discard prompt 1267-1284; pick change test 1411-1430; typing start and end rules 1505-1589; column prompt 1643-1674; cell text, colour role, tooltip and accessibility text 1744-1937; preview text 1199-1210; progress text; focus stepping | 500 |
| `IntakeTagSession.mm` | the whole session behind a `TagReviewView` interface; `TagSessionHost` is already plain C++. `TagReviewModel` and the clock move from the window to the session | 840 |

## Table: `tools/intake`

The tool stays TypeScript and Python. For these rows the classes mean: **P** no Windows obstacle seen; **M** path or name edits in place; **S** the platform part goes behind one interface (`src/platform.ts`, proposed) with a Mac and a Windows version; **N** macOS only.
"path separators" means the file compares or splits paths with `/`, while Node's `resolve`, `join` and `realpath` return `\` on Windows. Tests are in `tools/intake/test` (`.test.ts` left out).

| File | Lines | Class | Target file | What blocks it | Existing tests |
|---|---:|---|---|---|---|
| `src/cli.ts` | 370 | P | same | nothing seen | cli, envelope |
| `src/commands.ts` | 425 | M | same | `findArchives` tests `includes(".unpacked/")`, never true with `\`, so archives below an unpacked folder would be unpacked too; `localeCompare` sort (377); `walkDirs` | golden, scan-budget, filter |
| `src/commands-p2.ts` | 538 | P | same | nothing seen | p2-flow, propose-*, identify |
| `src/commands-p3.ts` | 1251 | S | same + `platform.ts` | `targetUnderTierRoot` compares with `root + "/"`, so it **refuses every Windows target**; the same in the gc containment check (line 836); `planFiles` slices native paths; `uchg`; mode bits; rename of a folder with an open file fails on Windows | p3-flow, execute-*, gc-*, security |
| `src/commands-setup.ts` | 240 | M | same | path rule for `--rules-dir`; `holdStopSignals` | init, bootstrap-safe, setup-args |
| `src/commands-tags.ts` | 523 | M | same | `inDiscDir` works on release-relative paths; right once `libraryAudioFiles` returns `/` | tags, tag-sources |
| `src/commands-tagapply.ts` | 734 | P | same | nothing seen; relies on `libwrite` | tag-apply, tag-undo, tag-recovery |
| `src/address.ts` | 444 | M | same | `releaseDirProblem` fails open. `libraryAudioFiles` gives `a\b/file` two or more levels deep, which `isSafeRelPath` refuses, so `writeUndoRecord` throws; its temp-folder filter misses | address |
| `src/align.ts` | 344 | P | same | splits release-relative paths, which are `/` by contract | align |
| `src/archive.ts` | 434 | S | same + `platform.ts` | tools: `unzip`, `bsdtar`, `7zz`/`7z`, `unar`. Windows has `tar.exe` (bsdtar), but the code looks for the name `bsdtar`; no `unzip`, and a zip with ASCII names has no 7-Zip fallback (`tool_missing`); `uchg`, chmod | archive*, archive-rar, archive-unar, archive-tools |
| `src/assign.ts` | 402 | M | same | builds `target_path` with `/`; on Windows that mixes separators | assign, ranked |
| `src/audioHash.ts` | 250 | P | same | needs `flac` on PATH | audioHash, flac-unset-md5 |
| `src/bootstrap.ts` | 229 | P | same | nothing seen | bootstrap, bootstrap-safe |
| `src/config.ts` | 297 | M | same | `~/` expansion only with `/`; `incomeFor` matches with `root + "/"` and finds no income folder | bad-rules, map-shapes |
| `src/discogs.ts` | 640 | S | same + `platform.ts` | token file refused when `mode & 0o044`; Windows reports readable files as 0666 or 0444, so the token file would always be refused. `atomicWrite` (also used by `undo.ts`) renames over the existing file, which can fail while another program has it open | discogs |
| `src/doctor.ts` | 160 | S | same + `platform.ts` | `/usr/bin/python3` placeholder, `xcode-select`; "contains `/`" means a path. Windows has its own placeholder, the Store alias of `python.exe` | doctor |
| `src/fflags.ts` | 89 | N | same (does nothing elsewhere) | `/usr/bin/stat`, `/usr/bin/chflags`. Off macOS the functions do nothing and report success. On Windows the read-only attribute blocks deleting or replacing a file, not renaming it (from knowledge, untested), so a Windows version is needed | gc-uchg, tag-library, archive-readonly |
| `src/fold.ts` | 85 | P | same | nothing | fold |
| `src/hints.ts` | 585 | P | same | nothing | hints |
| `src/identify.ts` | 242 | P | same | `localeCompare` sort (101) | identify |
| `src/initspec.ts` | 227 | M | same | absolute path means a leading `/`, so **every Windows path is refused**; `pathInside` compares with `root + "/"` and misses overlaps | init |
| `src/journal.ts` | 107 | P | same | file format is LF only and must stay so | journal |
| `src/layout.ts` | 124 | M | same | `sanitizeComponent` replaces only `/ \ :`; Windows also forbids `< > " \| ? *` and names such as `CON` | layout, layout-flow |
| `src/libwrite.ts` | 660 | S | same + `platform.ts` | `/usr/bin/touch` for nanosecond times (falls back to `utimesSync`, milliseconds), `uchg`, rename while foobar2000 has the file open | tag-library, tag-live-write, tag-mtime, tag-recovery |
| `src/lock.ts` | 464 | S | same + `platform.ts` | process start time from `/bin/ps`, machine id from `ioreg`; without them stale-lock detection falls back to host name and pid, and a lock whose pid was reused by a live process is never stale. `tryCreate` needs `linkSync` with no fallback, so the cache folder must support hard links | lock, lock-machine, lock-commands |
| `src/naming.ts` | 190 | P | same | nothing | unit |
| `src/proc.ts` | 160 | S | same + `platform.ts` | own process group and `kill(-pid)`; a failed kill is swallowed and `runTool` waits for the tool's own exit, so a Windows time limit would wait without end. A stop on Windows is a hard end, so no clean-up runs | archive-timeout, shim-timeout, tagio-stop |
| `src/provenance.ts` | 287 | P | same | needs `metaflac` on PATH | provenance-id3 |
| `src/providers.ts` | 244 | M | same | `INTAKE_BEETS_SHIM` split on spaces breaks `C:\Program Files`; file list in the command line (Windows limit 32,767 characters) | beets-shim, shim-* |
| `src/publish.ts` | 121 | P | same | hard link with a fallback; error codes to check on Windows | bootstrap-safe, init |
| `src/python.ts` | 118 | S | same + `platform.ts` | PATH split on `:` breaks `C:\`; finds Python from `beet`'s `#!` line, but `beet.exe` has none; Homebrew folders; `python3` is rarely a Windows name | interpreter, shim-command |
| `src/rarheaders.ts` | 566 | P | same | entry names are normalized to `/` | archive-rar, archive-unar |
| `src/resolver.ts` | 809 | M | same | `archiveFor` splits on `/`. The sidecar **id** is a hash that includes `relative(income root, dir)`, and `source.archive` comes from `relative()`: with `\` a nested folder gets another id than on a Mac. Normalize to `/` before hashing. `localeCompare` orders files (518) and discs (620) | golden, idempotency, titled-discs |
| `src/rules.ts` | 363 | P | same | chmod keeps the mode; harmless | assign, map-shapes, artist-spelling |
| `src/setupargs.ts` | 95 | P | same | nothing seen | setup-args |
| `src/shimdir.ts` | 77 | M | same | bundle folder `../Resources/intake/shim`; the fallback `<exe dir>/shim` already fits Windows | shimdir, compiled |
| `src/sidecar.ts` | 315 | P | same | nothing seen | status-summary, needs-review |
| `src/summary.ts` | 167 | P | same | nothing | status-summary |
| `src/tagchoices.ts` | 319 | P | same | nothing | tag-folder, tag-apply |
| `src/tagio.ts` | 253 | P | same | command line length as in `providers.ts` for `read` | tagio, tagio-stop |
| `src/tags.ts` | 82 | P | same | nothing | unit |
| `src/tagsources.ts` | 508 | P | same | nothing seen | tag-sources |
| `src/tierroot.ts` | 111 | S | same + `platform.ts` | `/Volumes` mount check never matches on Windows; `tierOf` uses `root + "/"` and returns null, so `targetTierProblem` reports no problem | tier-root |
| `src/types.ts` | 410 | P | same | nothing | version |
| `src/undo.ts` | 208 | P | same | writes through `atomicWrite` in `discogs.ts` | tag-undo |
| `src/util.ts` | 319 | M | same | `walkDirs` splits its root on `/`, so the root entry's name is the whole path; `isSafeRelPath` refuses `\`, which is right only if stored paths stay `/` | unit, security |
| `src/volumes.ts` | 77 | S | same + `platform.ts` | walks from `/` through `/Volumes`; `unmountedVolume` always says "mounted" on Windows | volumes |
| `src/zipnames.ts` | 428 | P | same | nothing | archive-codepage |
| `shim/beets_identify.py` | 350 | M | same | `".." in rel.split("/")` misses `\`; the `realpath` check after it still holds. Needs beets on Windows | beets-shim, beets-release |
| `shim/tag_io.py` | 886 | M | same | the same path check. Its JSON output is pure ASCII, so the console code page does not matter. Needs mutagen on Windows | tagio |
| `scripts/compile.ts` | 29 | M | same | targets are only `bun-darwin-*`; add `bun-windows-x64` and `.exe` | compiled |
| `scripts/smoke_compiled.sh` | 106 | S | + `smoke_compiled.ps1` | bash, fake interpreter with `#!`, Mac PATH | is a test |
| `scripts/gen-fixtures.ts` | 342 | P | same | development only | n/a |
| `scripts/bless-golden.ts` | 23 | P | same | development only | n/a |
| `templates/rules/income.yaml` | 4 | P | same | nothing | init |
| `templates/rules/structure.yaml` | 58 | P | same | tier roots are filled in by the setup | init |
| `templates/rules/styles.yaml` | 7 | P | same | nothing | init |
| `package.json`, `tsconfig.json`, `bunfig.toml`, `bun.lock` | 93 | P | same | one runtime dependency, `music-metadata`, which is JavaScript | n/a |

Not in the table: `README.md` (802 lines), `.gitignore` (6) and `fixtures/` (test data). Tests not named above: album-from-tags, grown-root, income-root, va-release (`resolver`, `commands`); isolation (`discogs`, `providers`); user-agent (`providers`); legal-status, no-target (`commands-p3`); no-rules, tag-surface, surface-v12 (the command line as a whole).

Component build scripts that ship the tool: `Scripts/build_cli.sh` checks `lipo`, `otool`, the minimum macOS version and arm64. The Windows build needs its own version of that script. `Scripts/generate_xcode_project.rb` places the tool in `Contents/Helpers`, the Python helpers in `Resources/intake/shim`.

### A Windows build of the tool

**Runtime.** `bun build --compile` makes one program with Bun inside (63 MB on arm64 Mac). Bun offers `bun-windows-x64` as a target and can cross-compile, so the program can be made on the Mac, but it can only be smoke-tested on Windows. Untested here.

**What must be true before it is useful**, in order:

1. One path module that decides "absolute", "inside" and "relative, stored with `/`". It replaces the comparisons marked "path separators" above.
2. The setup and the target check accept `C:\...` and `\\server\share\...`.
3. `src/platform.ts` with: stop a process tree, process start time, machine id, read-only flag, copy file times, mounted-volume check, token file privacy, Python lookup.
4. A polite stop. The Mac component sends SIGTERM and the tool cleans up. On Windows a terminate ends it at once, also inside `holdStopSignals`. A closed stdin or a named event would do.
5. External tools: `7z.exe`, `tar.exe`, `flac.exe`, `metaflac.exe`, Python with beets and mutagen. On the Mac these come from Homebrew. Which of them the Windows component should bring along is open.
6. Names valid on Windows for new library folders.

**Checks that fail open.** With `\` paths these safety checks pass without checking: `releaseDirProblem` (a folder inside an income folder would be accepted as a library release), `tierOf` and so `targetTierProblem` (the mounted-share check is skipped), `unmountedVolume`, `incomeFor`, `pathInside`. `targetUnderTierRoot`, `insideDir` and `isNormalizedPath` fail closed, and today they hide the others. So the path module comes first; loosening the refusals before it would open the unsafe paths.

**Folders.** The defaults `~/.config/intake` and `~/.cache/intake` would land under the user profile. Whether to keep them on Windows is open.

**Shared state is the hard question.** `income.yaml`, the tier roots in `structure.yaml`, `target_path` in sidecars and the journal are absolute paths, and the journal finds an album by its absolute path (`recordByPath`). A Mac writes `/Volumes/share/...`, Windows would write `\\server\share\...`. Two computers with one rules folder and one journal cannot work together without a mapping or tier-relative paths. Locks do not help either: they live in the local cache (`INTAKE_CACHE_DIR` or `~/.cache/intake/locks`), so two computers do not see each other's locks. That changes the file contract, which needs a numbered amendment to the Intake specification.

**Recommendation.** Port the tool, separately from the C++ work, and support a Windows computer with its own rules folder first. Leave a shared journal out until it is specified. The C++ extraction does not depend on any of this.

## Behaviour that must not change

**Stored settings.** `configStore` keys with prefix `foo_jl_intake.`: `cli_path`, `use_bundled_cli` (0), `bun_path`, `rules_dir`, `log_level` (0-2, default 1; 2 in debug builds), `decor_stats` (0), `log_file` (0), `watch_folders` (one per line), `share_links`, `confirm_reject` (1), `confirm_gc` (1), `auto_scan` (1), `recent_collections` (one per line, at most 5), `execute_swap_after` (1), and `tint_new`, `tint_review`, `tint_proposed`, `tint_approved`, `tint_placed`, `tint_rejected`. A tint is `0xRRGGBBAA` in sRGB; 0 means no tint; a missing key means the default colour.

**Text and Unicode.**
- `LineRanges` in the preferences gives UTF-16 ranges to an `NSTextView`, splitting at `\r\n`, `\n` and `\r`. A core version should return UTF-8 offsets; each platform converts. Windows edit controls also count UTF-16.
- `NS()` turns invalid UTF-8 into an empty string, in the tag window and elsewhere. A std version must decide the same way.
- Typed text is compared with the start text by exact UTF-16 units (`isEqualToString:`), without normalization. Exact UTF-8 bytes give the same answer for valid text.
- `otherNormalizationForm` (already in Core, `IntakeSwapPlanner.mm`; also used by `IntakeTagReread.mm`), called by the swap, tries the NFC and the NFD spelling of a missing file. This matters for SMB shares seen from a Mac. NTFS keeps names as given, so on Windows the retry is harmless.
- Path prefixes compare ASCII letters without case (`strncasecmp`), never other letters.
- The C++ side has no locale-aware sorting; lists keep the order Core or the tool gives. The tool has: `localeCompare` at `commands.ts:377`, `identify.ts:101`, `resolver.ts:518` (file order stored in sidecars) and `resolver.ts:620` (disc order). That order must not change with the computer's language.

**Order and time.**
- Late answers are dropped by serial, token or generation number. Moving code must keep each check where it is, before any state change.
- `dispatch_async` to main always runs on a later turn, also when called from the main thread. The executor must keep that and must never run a task inside the call that posts it.
- Wall clock, right after sleep: the activity line's expiry, and in the auto-scan driver the scan wakeup and the 10 min mute removal (its scheduler's `steady_clock` counts sleep on the Mac; check the clock chosen on Windows). Uptime: chunk retry, delete read, relink, field refresh and retirement, the stuck-write timer, the 60 s report. Fixed values: 0.25 s and 1 s field refresh, 10 s retirement of field data, 2 s chunk retry, 2 s and 10 s relink, 10 min mute after a delete, 10 s delete read, 200 ms conversion slices, 60 s report line, 30 min tag write limit, auto-scan 60 s quiet time and 5 s lane retry, 10 s report and 15 min cap for changing calls, propose chunks of 4, slow volume after 3 calls over 20 ms, tint write 0.25 s after the last change, 1 s progress tick, 5 min tag read budget, at most 6 listed path problems.
- Quitting: `stopped` is set before anything else in `on_quit`; singletons are never destroyed; detached runs outlive the player and are adopted at the next start by process id plus start time.
- `on_init` order: log backend, status provider, fields, auto-scan, service, run scan. `on_quit` order: actions, auto-scan, fields, service, log backend last. `stop()` stops the watcher before the loader pointer is cleared and the loader shut down.
- Status notices are coalesced (`g_statusPostQueued`).

**Prompts.**
- With no window for a sheet, `runModal` runs from a run-loop callout (`IntakeActions.mm` about 1805, 2267, 2638), never inside a main-queue block. libdispatch does not drain the main queue from a loop nested in one of its blocks, so all queued main work would wait until the alert closes. The executor contract must say: posted main tasks keep running during a modal loop. Each callout checks `stopped` first. Reject calls `runModal` straight from the menu click (about 1656).
- The window is chosen at the click, kept weak, and checked again when the prompt opens, up to 10 s later.
- A prompt object is released on a later main turn, never in its own completion.
- An open prompt that asks before a change blocks the auto-scan. Lane, configuration and roots are checked again after each answer.
- The delete prompt's text can change while it is open: a late `gc --dry-run` list is the one late reply that is used.

**Changing calls and detached runs** (`IntakeActions.mm`).
- The run file is written before the spawn; if that fails nothing is spawned. It is written again with process id and start time.
- Changing calls are never stopped at quit; the picker's read call is. No changing call starts before the leftover-run scan ends.
- The execute dry run gives the lane back at 10 s. Between propose chunks the lane is free and the view is refreshed.
- Rows are copied before `context_actions` or `execute_context_action` returns. The menu serial rejects clicks from an older menu.
- "Swap, then delete" deletes only when no row in any playlist still points at the income paths and none is unchecked.
- The auto-scan mute takes its start id before the delete is started and its end id after it exits.

**Swap and tag flow.**
- A swap uses only a volume or link form the playlist already uses, or one that maps back to its mount. A second spelling would add duplicate library entries. The re-read after a tag write creates no entries for unknown forms.
- `playlist_undo_backup` comes before the replacement, after the lock check. Tags of unread files load in the background without UI.
- At most one tag write runs. It goes on after quit and is adopted later; a second adopted one is left alone.

**Threads in the SDK layer.**
- `decorate` runs off the main thread, possibly at once for several panels, and does no I/O. The view is copied under a short lock and callbacks fire outside it. The answer before the first load is empty, never "pending". A panel that registers late gets its own invalidate-all from a background queue.
- `process_field` runs on any thread. `g_used` and `g_state` rely on sequentially consistent order; replaced state is deleted after 10 s and leaked at quit. Row handles are released on the refresh queue.

**Preferences and setup.**
- Five generation counters drop late answers (hints, probes, doctor, link flags, reload).
- Fields are saved when editing ends and when the page goes away. Set Up saves first; if the rules folder or tool path changed, it refreshes the card and opens nothing.
- Share links are read from the mount table first, with no `stat` inside a network mount.
- A colour that cannot be converted to sRGB keeps the stored value. Fully transparent black packs to 0, which means no tint.
- The setup sheet reports each keystroke, does not reload the income table while a cell is edited, shows problems only once a field holds text, and gives Return and Escape only to visible buttons.

**Tag window.**
- Expanded groups, expanded mixed rows and the selection survive a reload by key (`album`, `ids`, `track:<path>`, `row:<path>\n<field>`). A group collapsing does not forget its expanded rows.
- A reload during typing waits. The start text alone picks nothing. An empty text removes the field.
- Column widths change only when a column appears or disappears.
- A column pick is planned again after its prompt, since an answer may have arrived meanwhile.
- Session: an offline read replaces every running file read. A write drops the audio lookup, which runs again only if no re-read follows. While Apply waits, every notice carries Reopen. Block reasons are set in order, the most telling last.
- Close kills reads and deletes their choices files; `closeForQuit` keeps the session alive. The choices file has mode 0600 and is deleted after the call.
- The progress line ticks during menu tracking and modal loops too.

**Files and process contract.** Tool output goes to files, not pipes, in `~/Library/Caches/foo_jl_intake`; run names keep their stems (`tagwrite-` and the execute ones), since the leftover scan reads them. The tag choices file name is a serial plus process id times 1,000,000. The journal default name is `intake-journal.ndjson`.

**Public API.** Decorations, status line and context actions go through `shared/jl_decorator_api.h` and `shared/jl_status_api.h`. GUIDs, icon numbers (static asserts) and field names `%intake_status%`, `%intake_target%`, `%intake_collection%` stay. `g_lastRejectChoice` and the window frame live for the session only.

**Command-line tool.** JSON envelope with schema 1, exit codes, sidecar and journal files byte for byte (LF, `/` in relative paths, NFC lock names), and the folder names that `sanitizeComponent` gives on the Mac. Extra Windows name rules must not change names made on a Mac.

## Dependencies on other components

- **SimPlaylist** shows the decorations, the status line and the context actions. Without a Windows SimPlaylist that offers the same two APIs, a Windows Intake has only its title-format fields and its preferences page.
- **`shared/`**: `jl_decorator_api.h`, `jl_status_api.h`, `version.h`, `common_about.h` are usable on both. `PreferencesCommon.h` is AppKit.
- **Intake Core** (other map): this slice cannot compile for Windows before these are portable or have a Windows version: `IntakeProcess` (`posix_spawn`, process groups, `libproc`), `IntakeExecuteTracker` (`libproc`, open-file lookup), `IntakeWatcher` (FSEvents), `IntakeLoader` (GCD), `IntakeWatchSet` and `IntakeSetupSpec` (file facts, `/Volumes`), `IntakeEnvelope`, `IntakeStatusModel`, `IntakeTagReview` (Foundation JSON), `IntakePath`, `IntakeTargetPath` (Unicode through CoreFoundation).
- `IntakeTagReviewWindow` and `IntakeSetupSheet` depend only on Core and AppKit.

## Facilities needed

| Facility | Used by |
|---|---|
| Executor: main thread, serial queue, background pool, priority classes (user-initiated, utility), cancellable delay on uptime and on wall clock, safe after quit; main tasks keep running during a modal loop; "release on the next main turn" | Actions, ActivityHub, AutoScanDriver, DecoratorProvider, FieldProvider, Service, Swap, TagFlow, TagSession, preferences, setup sheet, tag window |
| Repeating 1 s timer that also runs during modal and tracking loops; coalesced delayed write | tag window; preferences (tints) |
| Clocks: monotonic with and without sleep time, wall clock, local time with milliseconds | AutoScanDriver, tag window, setup sheet, log |
| Process runner: argument list, environment, output to files, time limits, stop the whole tree, detached runs, exit notice | Actions, TagFlow, TagSession, Service (in Core) |
| Environment snapshot, taken on the main thread | Service, preferences |
| Process identity: id type, start time, "is it alive", which process writes this file | Actions leftover scan, TagFlow adoption |
| Folder watcher with an order number for "before or after my own change" | AutoScanDriver, Service |
| Mounts and volume events | Mounts, Service, FieldProvider, Swap, AutoScanDriver, preferences |
| File facts: exists, type, size, time, link target, "share is gone" versus "file is missing", delete | Swap, AutoScanDriver, TagFlow, TagSession, Service, preferences |
| Symbolic link reading | AutoScanDriver, preferences (share links) |
| Atomic file write, private file (0600), append to a log file | Actions, TagFlow, TagSession, Service |
| Path rules: absolute, inside, join, prefix match without ASCII case, for `/`, `C:\` and `\\server\share` | NativePath, Swap, preferences, setup |
| foobar2000 path to native path and back to the canonical form | NativePath, FieldProvider, Swap, TagFlow (SDK layer) |
| JSON reader and writer | through Core |
| Unicode: NFC, NFD, UTF-8 to UTF-16 and back, valid UTF-8 check | Swap, preferences, setup |
| Standard folders: home, cache, logs; place of the bundled tool and its resources | Service, process output, preferences |
| Show a file in Finder or Explorer; folder and file chooser | preferences, setup sheet |
| Settings-changed and status-changed notices without `NSNotificationCenter`, with an origin and coalescing | Service, preferences, SetupFlow |
| Colour as RGBA in sRGB | tints, preferences |
| Prompt interface: title, text, list, up to three buttons, one marked destructive, default and cancel keys, initial focus, answer later; text replaceable while open; pop-up with free text (reject); two linked checkboxes (execute); filter with list (picker); "is one open" | Actions, TagSession, TagReviewWindow |
| Host window for a prompt: chosen at the click, checked again when shown | Actions, SetupFlow |
| Test doubles: hand-driven executor and clock | tests of everything moved |
| Tool: path module (absolute, inside, relative with `/`) | `tools/intake` |
| Tool: `platform.ts` (stop a process tree, process start time, machine id, read-only flag, file times, mounted-share check, token file privacy, Python lookup) and a polite stop | `tools/intake` |

No HTTP, regular expression or locale-aware sorting is needed on the C++ side of this slice. The tool does its own HTTP and its own sorting.

## What the Windows version must supply natively

- A preferences page (`preferences_page_v3`) with the eight cards' content, colour choice with transparency, folder dialogs.
- The setup dialog and its nine pages, with an editable income table.
- The tag review window: a tree with six columns, in-place editing, coloured hint words, keyboard as on the Mac (Space picks, Return types, Escape closes). Direct2D drawing or an owner-drawn list; a plain list view has no tree.
- The reject prompt (pop-up and free text), the collection picker with a filter field, the execute prompt (two linked checkboxes) and the delete prompt (optional third button, text that can change while open). On the Mac these are sheets that answer through a callback, with a blocking alert only when there is no window to attach to. On Windows a blocking dialog would keep running the player's message loop, so late answers can arrive while it is open; the flows' checks after a prompt must stay.
- Process start with a Job object for the tool's tree, and detached runs outside that job.
- Folder watching with `ReadDirectoryChangesW`. It has no counterpart to FSEvents ids, so muting our own changes needs a counter taken when events arrive. Notices on network shares can be lost, so a periodic check may be needed.
- Drive and share listing, and device arrival messages for the relink. The `mac-volume` table in FieldProvider is Mac-only and can stay empty.
- Own wording for Mac-only texts: "Show in Finder", the `~/.bun/bin`, `/opt/homebrew/bin` list, the `/Volumes/...` examples.
- Log and cache folders in the player's profile folder or `%LOCALAPPDATA%`.
- `intake.exe`, the two Python helpers and the licences beside the component `.dll`.

## Suggested order of extraction

Each step leaves the Mac component building and its tests passing. Steps 1 to 3 need nothing from the tool.

1. **Rename what is already C++.** `IntakeConfig`, `IntakeStatusProvider`, `IntakeNativePath` to `.cpp` (the last needs a replacement for `strncasecmp` on Windows). Update the project generator. Smallest check that the SDK layer builds with the new Windows toolchain.
2. **Executor.** Add the interface, a GCD version and a hand-driven test version. Tests first for order, cancel, wall clock, quit and tasks posted during a modal loop.
3. **ActivityHub, then AutoScanDriver** onto the executor and into Core. Small, and they get their first unit tests. Event numbers and presence come in as functions.
4. **DecoratorProvider and FieldProvider** onto the executor, as `.cpp`. The SDK layer is then complete except for playlists.
5. **TagSession** into Core behind `TagReviewView`, with the model and the clock; the Mac window implements it. `IntakeTagSessionTests` runs against the real window today: keep it, and add a version with a fake view.
6. **TagFlow and Swap**: portable half to Core, the rest to `.cpp`.
7. **Service**: settings, doctor and tool choice to Core; workspace events, bundle and log path to a Mac file.
8. **Actions**, in four parts, each its own change: lane and propose chain; collections and reject; execute and resume; delete and follow-ups. Before each part, write tests of the present behaviour against the mock tool, since none covers this file directly.
9. **Presenters**: tag review window, setup sheet, preferences. Texts, enabled states and rows from Core; the views only show them. The existing offscreen AppKit tests guard the result.
10. **Windows views** on the same Core.

The tool is a separate line of work: path module, `platform.ts`, Windows compile and smoke test, then the Python helpers. It can run beside steps 1 to 9, and step 10 needs it for anything but display.

## Risks

- `IntakeActions.mm` has no direct test. Its order-dependent rules (lane, chain, late answers, quit) can break without a failing test.
- The executor decides the order of callbacks for the whole component. A small difference from GCD would show as rare faults.
- Deletes and tag writes change the user's library. The tool's safety checks were written for macOS file rules; on Windows open files block renames, stopping is abrupt, and some checks pass without checking (see "Checks that fail open").
- Foobar2000 on Windows may hold a playing file open, so the tag write's rename can fail where it succeeds on the Mac.
- The Windows tool depends on Python, beets and mutagen, which few Windows users have.
