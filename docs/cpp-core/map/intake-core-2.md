# Intake Core, second half: IntakePath to IntakeWatcher

Scope: the last 67 of the 134 files in `extensions/foo_jl_intake_mac/src/Core`, sorted by name. All were read in full. Nothing was compiled or run for this map, so every statement about what will compile is from reading.

**Almost all of this slice can become shared C++: about 13081 of 14838 lines, comments included.** About 1757 lines stay native: starting processes, watching folders, small file helpers, and two unused Objective-C classes. No file here uses the foobar2000 SDK, so there is no F class.

Two things hold back most of it:

- **JSON values passed as `id`.** `EnvelopeResult::data` (`IntakeEnvelope.h`, first half) and the parsers built on it bring Foundation into otherwise plain files.
- **`dispatch_queue_t` in `IntakeProcess.h`.** Headers that only need `ProcessLimits` or `ProcessResult` pull in libdispatch.

**The bigger question is the CLI.** The component is a front end for `tools/intake`, which has no Windows build and assumes Unix paths and tools. See "What the Windows version must supply natively".

| Class | Files | Lines |
|---|---:|---:|
| P | 37 | 4702 |
| M | 12 | 4410 |
| S | 16 | 5527 |
| N | 2 | 199 |

P: already plain C++ in its own code (an Objective-C include may still block it). M: mechanical conversion. S: split needed. N: native only.

## Files

Target paths are a proposal. They follow the layout in the Vectorscope Windows plan (`shared/<component>/core`). Mac-only parts go to a new `src/Platform` folder in the component. "Tests" gives the number of `CHECK` lines in the module's own suite; loops run some of them many times.

| File | Lines | Class | Target file | What blocks it, what moves | Existing tests |
|---|---:|---|---|---|---|
| IntakePath.h | 117 | S | `shared/intake/core/IntakePath.h`; `extensions/foo_jl_intake_mac/src/Platform/IntakePathNS.h` | The `__OBJC__` block at the end (`copyUTF8`, `IntakeNormalizedPath`) stays on Mac; `_Nonnull` | IntakePathTests (40) |
| IntakePath.mm | 255 | S | `shared/intake/core/IntakePath.cpp`; `extensions/foo_jl_intake_mac/src/Platform/IntakePathNS.mm` | Move about 190 lines: `isScheme`, `isNormalASCII`, `normalizeLexically`, both `normalizePath`, `asciiFolderOf`. `toNFC` (CFStringNormalize) becomes the common NFC function. `copyUTF8` and `IntakeNormalizedPath` stay | IntakePathTests (40) |
| IntakePathMap.h | 98 | P | `shared/intake/core/IntakePathMap.h` | Nothing | No own suite; through IntakeSnapshotTests, IntakeRootIndexTests |
| IntakePrefsLayout.h | 156 | P | `shared/intake/core/IntakePrefsLayout.h` | Nothing. The card sizes are the Mac design; Windows may pass other constants | IntakePrefsLayoutTests (55); also PrefsCards, PrefsPage |
| IntakePrefsLayout.mm | 52 | P | `shared/intake/core/IntakePrefsLayout.cpp` | Nothing (rename) | IntakePrefsLayoutTests (55) |
| IntakeProcess.h | 279 | S | `shared/intake/core/IntakeProcessTypes.h`; `extensions/foo_jl_intake_mac/src/Platform/IntakeProcess.h` | `dispatch_queue_t` in `ProcessRunner::start`, `pid_t`. Move about 170 lines: `OutputTarget`, `BudgetPolicy`, `ProcessLimits`, `ProcessSpec`, `ProcessStartTime`, `ProcessSpawnInfo`, `ProcessEnd`, `ProcessResult`. This one split frees `IntakeEnvelope.h` and `IntakeTagAddress.h` from libdispatch | IntakeProcessTests (201) |
| IntakeProcess.mm | 829 | S | `shared/intake/core/IntakeProcessPolicy.cpp`; `extensions/foo_jl_intake_mac/src/Platform/IntakeProcess.mm` | posix_spawn, process groups, GCD sources, waitid, proc_pidinfo. Move about 250 lines: `outputFileOwner`, `readDigits`, `isPlainFileName`, `hasNul`, the spec checks and file naming in `spawn`, the cap arithmetic in `drain`, and the decisions in `budgetElapsed`, `beginKill`, `abandon`, `exitObserved`, `tryFinish`, `deliver`, `cancelReads` as an event-in, action-out state machine | IntakeProcessTests (201) |
| IntakeProposeChain.h | 245 | P | `shared/intake/core/IntakeProposeChain.h` | Own code is plain; includes `IntakeEnvelope.h` (`id data`), `IntakeStatusModel.h`, `IntakeActivity.h` and `IntakeMutationResult.h` | IntakeProposeChainTests (126) |
| IntakeProposeChain.mm | 272 | P | `shared/intake/core/IntakeProposeChain.cpp` | As the header | IntakeProposeChainTests (126) |
| IntakeRejectReason.h | 49 | P | `shared/intake/core/IntakeRejectReason.h` | Nothing | IntakeRejectReasonTests (17) |
| IntakeRejectReason.mm | 49 | P | `shared/intake/core/IntakeRejectReason.cpp` | Nothing (rename) | IntakeRejectReasonTests (17) |
| IntakeReviewRule.h | 34 | P | `shared/intake/core/IntakeReviewRule.h` | Nothing | IntakeReviewRuleTests (15) |
| IntakeReviewRule.mm | 17 | P | `shared/intake/core/IntakeReviewRule.cpp` | `IntakeStatusModel.h` imports Foundation | IntakeReviewRuleTests (15) |
| IntakeRootErrors.h | 108 | P | `shared/intake/core/IntakeRootErrors.h` | `IntakeStatusModel.h` imports Foundation | No own suite; IntakeMutationResultTests, IntakeLoaderTests, IntakeProposeChainTests |
| IntakeRootErrors.mm | 118 | P | `shared/intake/core/IntakeRootErrors.cpp` | `IntakeStatusModel.h` imports Foundation | As the header |
| IntakeRootIndex.h | 93 | N | none: stays, or is retired | Objective-C classes `IntakeRoot`, `IntakeRootIndex`. No file in `src` includes it apart from its own .mm; only its test uses it. The portable part is already `IntakePathMap.h`, used by `IntakeSnapshot` | IntakeRootIndexTests (72) |
| IntakeRootIndex.mm | 106 | N | none: stays, or is retired | As the header | IntakeRootIndexTests (72) |
| IntakeRunProgress.h | 71 | P | `shared/intake/core/IntakeRunProgress.h` | `IntakeStatusModel.h` imports Foundation | IntakeRunProgressTests (39) |
| IntakeRunProgress.mm | 53 | P | `shared/intake/core/IntakeRunProgress.cpp` | `IntakeStatusModel.h` imports Foundation | IntakeRunProgressTests (39) |
| IntakeSemver.h | 50 | P | `shared/intake/core/IntakeSemver.h` | Nothing | IntakeSemverTests (26) |
| IntakeSemver.mm | 51 | P | `shared/intake/core/IntakeSemver.cpp` | Nothing (rename) | IntakeSemverTests (26) |
| IntakeSettingsParse.h | 164 | P | `shared/intake/core/IntakeSettingsParse.h` | Nothing to compile; "absolute" means a leading "/" | IntakeSettingsParseTests (65) |
| IntakeSettingsParse.mm | 253 | S | `shared/intake/core/IntakeSettingsParse.cpp`; `extensions/foo_jl_intake_mac/src/Platform/IntakePathChecks.cpp` | `statPath`, `checkExecutable`, `checkReadableFile`, `checkDirectory` call stat/access; `defaultBunSearchDirs` holds Mac folders. Move about 200 lines: `lexicalAbsolutePath`, `parseFolderLines`, `parseWatchFolders`, `parseShareLinks`, all texts, `environmentValue`, `bunCandidates`, `isScriptCliPath`. `isExecutableFile`, `isReadableFile`, `checkCliPath` and `findBun` call the disk checks, so they need the file interface or stay with them; `IntakeCommandArgs` calls them when it builds a command | IntakeSettingsParseTests (65) |
| IntakeSetupController.h | 246 | S | `shared/intake/core/IntakeSetupController.h` | Foundation import, `dispatch_queue_t queue_`, `ProcessRunner` (also returned by the test accessor `runner()`), `IntakeCliRunner.h`. Replace with an executor and a CLI-launch interface that also has `cancelReadLane` and `closeReadLane` | No own suite; IntakeMockSetupTests drives it against the mock CLI |
| IntakeSetupController.mm | 894 | S | `shared/intake/core/IntakeSetupController.cpp` | Move about 840 lines, the whole flow. Behind interfaces: `launch` (serial queue, `getpid`), dispatch in `startDiskCheck`, `scheduleDryRun`, `readLayout`, `armBlockedRecheck`, `armElapsedRender`, `buildCompleted`; `entryExists`/`mapsIn` (lstat); `CFAbsoluteTimeGetCurrent` in `buildPressed`; `cancelReadLane` in `settingsChanged`, `closeReadLane` in `shutdown`. Needs `IntakeCliRunner` and `IntakeCliChoice` converted first | As the header |
| IntakeSetupModel.h | 350 | M | `shared/intake/core/IntakeSetupModel.h` | `parseInitData`, `parseBootstrapData` take `id`; includes `IntakeDoctor.h`, `IntakeCapabilities.h` and `IntakeEnvelope.h` (all Foundation). `startedAt` is documented as CFAbsoluteTime; `IntakeSetupSheet.mm` subtracts it from its own `CFAbsoluteTimeGetCurrent` clock, so both must change clock together | IntakeSetupModelTests (135); also SetupSheet |
| IntakeSetupModel.mm | 579 | M | `shared/intake/core/IntakeSetupModel.cpp` | JSON access in the two parsers and four helpers (about 110 lines); the other 470 are plain | IntakeSetupModelTests (135) |
| IntakeSetupSpec.h | 220 | S | `shared/intake/core/IntakeSetupSpec.h`; `extensions/foo_jl_intake_mac/src/Platform/IntakeSetupFiles.h` | `pid_t`; the disk functions move out of the header | IntakeSetupSpecTests (130) |
| IntakeSetupSpec.mm | 446 | S | `shared/intake/core/IntakeSetupSpec.cpp`; `extensions/foo_jl_intake_mac/src/Platform/IntakeSetupFiles.cpp` | Move about 325 lines: `setupSpecJson`, defaults, both lexical checks, `unmountedVolumeOf`, `diskProblemText`, file naming, the skip list and sort of `listTopLevelFolders`. Behind the file interface: `diskFactFor`, `listTopLevelFolders`, `writeSetupSpecFile`, `removeSetupSpecFile`, `sweepSetupSpecFiles`. `nfc` uses NSString | IntakeSetupSpecTests (130) |
| IntakeSetupState.h | 113 | P | `shared/intake/core/IntakeSetupState.h` | Includes `IntakeEnvelope.h` and `IntakeCapabilities.h` (`id`), and `IntakeLoadPolicy.h` (for `LoaderState`), which pulls in AutoScan, Snapshot, StatusModel and VersionGate | IntakeSetupStateTests (46) |
| IntakeSetupState.mm | 155 | P | `shared/intake/core/IntakeSetupState.cpp` | As the header. Texts speak of shares to mount, and one button is Show in Finder | IntakeSetupStateTests (46) |
| IntakeSidecarMembers.h | 215 | P | `shared/intake/core/IntakeSidecarMembers.h` | Plain; `int error` is an errno. `posixSidecarFileAccess` is declared here and moves | IntakeSidecarMembersTests (118) |
| IntakeSidecarMembers.mm | 441 | S | `shared/intake/core/IntakeSidecarMembers.cpp`; `extensions/foo_jl_intake_mac/src/Platform/IntakeSidecarFiles.cpp` | Move about 373 lines: `loadMembers` (grouping, reuse, stop rules, retry), `isSafeRelativePath`, `parseSidecarMemberPaths` (on the JSON value). `PosixSidecarFileAccess` stays. `isShareUnreachableError` and `errnoSuffix` need a neutral error type | IntakeSidecarMembersTests (118) |
| IntakeSlowVolumeGuard.h | 131 | P | `shared/intake/core/IntakeSlowVolumeGuard.h` | Nothing | IntakeSlowVolumeGuardTests (56) |
| IntakeSlowVolumeGuard.mm | 121 | M | `shared/intake/core/IntakeSlowVolumeGuard.cpp` | `strncasecmp` from strings.h: use the common ASCII compare | IntakeSlowVolumeGuardTests (56) |
| IntakeSnapshot.h | 140 | P | `shared/intake/core/IntakeSnapshot.h` | `IntakeStatusModel.h` imports Foundation | IntakeSnapshotTests (129) |
| IntakeSnapshot.mm | 144 | P | `shared/intake/core/IntakeSnapshot.cpp` | `IntakeStatusModel.h` imports Foundation | IntakeSnapshotTests (129) |
| IntakeStatusModel.h | 177 | M | `shared/intake/core/IntakeStatusModel.h` | `parseStatusRows(id)` and the Foundation import. `IntakeRecord` itself is plain. Freeing this header frees 9 files of this slice | IntakeStatusModelTests (104) |
| IntakeStatusModel.mm | 239 | M | `shared/intake/core/IntakeStatusModel.cpp` | JSON access (about 150 lines), CFBoolean checks | IntakeStatusModelTests (104) |
| IntakeSwapPlanner.h | 320 | P | `shared/intake/core/IntakeSwapPlanner.h` | Nothing | IntakeSwapPlannerTests (142) |
| IntakeSwapPlanner.mm | 501 | M | `shared/intake/core/IntakeSwapPlanner.cpp` | `parseSidecarFiles` (JSON), `otherNormalizationForm` (needs NFD as well as NFC), errno values and `strerror` | IntakeSwapPlannerTests (142) |
| IntakeTagAddress.h | 132 | P | `shared/intake/core/IntakeTagAddress.h` | Includes `IntakeProcess.h` only for `ProcessLimits`, and `IntakeCommandArgs.h` | IntakeTagAddressTests (61) |
| IntakeTagAddress.mm | 241 | P | `shared/intake/core/IntakeTagAddress.cpp` | As the header | IntakeTagAddressTests (61) |
| IntakeTagFlowRules.h | 246 | P | `shared/intake/core/IntakeTagFlowRules.h` | Includes `IntakeEnvelope.h`, `IntakeExecuteTracker.h` (dispatch, `pid_t`), `IntakeTagReview.h`, `IntakeActivity.h`, `IntakeCommandArgs.h` | IntakeTagFlowRulesTests (107) |
| IntakeTagFlowRules.mm | 551 | S | `shared/intake/core/IntakeTagFlowRules.cpp`; `extensions/foo_jl_intake_mac/src/Platform/IntakeTagChoicesFiles.cpp` | Move about 503 lines: every request, error, status and end-of-write rule, and the file naming. `writeTagChoicesFile` and `sweepTagChoicesFiles` go to the file interface | IntakeTagFlowRulesTests (107) |
| IntakeTagReread.h | 93 | P | `shared/intake/core/IntakeTagReread.h` | Nothing | IntakeTagRereadTests (30) |
| IntakeTagReread.mm | 89 | P | `shared/intake/core/IntakeTagReread.cpp` | Links `IntakeSwapPlanner` (NFD) | IntakeTagRereadTests (30) |
| IntakeTagReview.h | 485 | M | `shared/intake/core/IntakeTagReview.h` | `parseTagsReply(id)`, `parseTagApplyReply(id)`, `NS_ASSUME_NONNULL` | IntakeTagReviewTests (181); also TagReviewWindow, TagSession, MockTags |
| IntakeTagReview.mm | 1526 | M | `shared/intake/core/IntakeTagReview.cpp` | JSON reading (about 430 lines) and JSON writing in `choicesFile` (about 60). The other 1030 lines (groups, columns, cells, picks, merge, preview, keyboard stepping) are plain | IntakeTagReviewTests (181) |
| IntakeTagWriteRun.h | 61 | S | `shared/intake/core/IntakeTagWriteRun.h` | `dispatch_queue_t`, `pid_t`, `ProcessRunner` | IntakeTagWriteRunTests (20) |
| IntakeTagWriteRun.mm | 69 | S | `shared/intake/core/IntakeTagWriteRun.cpp` | Move `startTagWriteRun` whole once the runner and `writeRunFile`/`deleteRunFiles` (IntakeExecuteTracker) are interfaces | IntakeTagWriteRunTests (20) |
| IntakeTargetPath.h | 53 | P | `shared/intake/core/IntakeTargetPath.h` | Nothing | IntakeTargetPathTests (29) |
| IntakeTargetPath.mm | 105 | M | `shared/intake/core/IntakeTargetPath.cpp` | `nfcText` duplicates `toNFC`: call the common NFC function | IntakeTargetPathTests (29) |
| IntakeTint.h | 138 | P | `shared/intake/core/IntakeTint.h` | Nothing | IntakeTintTests (49) |
| IntakeTint.mm | 146 | P | `shared/intake/core/IntakeTint.cpp` | Nothing (rename) | IntakeTintTests (49) |
| IntakeVersionGate.h | 67 | M | `shared/intake/core/IntakeVersionGate.h` | `checkVersionGate(id)`, `isJsonInteger(id)` | IntakeVersionGateTests (43) |
| IntakeVersionGate.mm | 86 | M | `shared/intake/core/IntakeVersionGate.cpp` | CFNumber type checks; `parseCliVersionInfo` (IntakeCapabilities) | IntakeVersionGateTests (43) |
| IntakeView.h | 133 | P | `shared/intake/core/IntakeView.h` | Through `IntakeSnapshot.h` | No own suite; IntakeMountAliasesTests, IntakeLoaderTests, IntakeLibraryIndexTests, IntakeFieldStateTests |
| IntakeView.mm | 97 | P | `shared/intake/core/IntakeView.cpp` | As the header | As the header |
| IntakeVolumeTable.h | 145 | P | `shared/intake/core/IntakeVolumeTable.h` | Nothing. mac-volume:// is Mac only, so Windows does not call it | IntakeVolumeTableTests (68) |
| IntakeVolumeTable.mm | 174 | M | `shared/intake/core/IntakeVolumeTable.cpp` | `strncasecmp` from strings.h | IntakeVolumeTableTests (68) |
| IntakeWatchFilter.h | 95 | P | `shared/intake/core/IntakeWatchFilter.h` | Nothing. `WatchEventId` is an FSEvents id | IntakeWatchFilterTests (48) |
| IntakeWatchFilter.mm | 90 | P | `shared/intake/core/IntakeWatchFilter.cpp` | Nothing (rename) | IntakeWatchFilterTests (48) |
| IntakeWatchSet.h | 199 | P | `shared/intake/core/IntakeWatchSet.h` | Nothing; `posixLinkReader` is declared here and moves | IntakeWatchSetTests (111) |
| IntakeWatchSet.mm | 353 | S | `shared/intake/core/IntakeWatchSet.cpp`; `extensions/foo_jl_intake_mac/src/Platform/IntakeLinkReader.cpp` | Only `posixLinkReader` (lstat, readlink) stays; about 339 lines move. Reading through `LinkReader` is already injected | IntakeWatchSetTests (111) |
| IntakeWatcher.h | 141 | S | `shared/intake/core/IntakeWatchQueue.h`; `extensions/foo_jl_intake_mac/src/Platform/IntakeWatcher.h` | The class is an FSEvents wrapper. Move `WatcherOptions` and the event classification types. The event sink hands `AutoScanEvent` with raw FSEvents flag bits to `IntakeAutoScan` (first half), which names those bits itself | IntakeWatcherTests (72); real FSEvents; also LiveUpdate |
| IntakeWatcher.mm | 372 | S | `shared/intake/core/IntakeWatchQueue.cpp`; `extensions/foo_jl_intake_mac/src/Platform/IntakeWatcher.mm` | FSEvents stream life cycle, GCD. Move about 92 lines: the per-event decision in `onEvents` (on neutral flags), `arm`, `onTimer`, `deliver`, path sort and compare in `applyPaths` | IntakeWatcherTests (72) |

Line splits for S files are estimates from reading.

## Behaviour that must not change

### Strings and paths

- **Everything is UTF-8 bytes.** No code in this slice indexes by UTF-16. The one character count is the 64-character limit on income names, which counts code points (`codePoints`).
- **Match keys and I/O paths are different things.** `rootKey` is lexically cleaned and NFC, and is never used for file access. `rootPath` keeps the CLI's spelling. Mixing them breaks files with NFD names on SMB shares.
- **`normalizePath`** strips `file://` in any case, resolves `.` and `..` without touching the disk, keeps `/private`, then applies NFC to non-ASCII text only. Invalid UTF-8 is cleaned lexically and kept. The result is idempotent, and normal ASCII input returns a view of the input with no allocation.
- **Input and buffer may overlap** in `normalizePath`; the overlap check must survive the move.
- **`asciiFolderOf` and `IntakeView::mayHaveRecord`** let the drawing path skip NFC. They must give the same answer as a full lookup.
- **NFC must match CoreFoundation**, or a release silently loses its row colour. `otherNormalizationForm` also needs full NFD.
- **`tagMacReleaseDir` is an exception:** it returns an NFC path, and `macFiles` built from it are used to re-read files. Keep this as it is.
- **Case rules differ by purpose.** Root matching is case-sensitive. Mount points and share names mostly ignore ASCII case only, but `unmountedVolumeOf` compares the volume name exactly after a case-insensitive `/Volumes`, and `toFirstMount` compares share keys exactly. Volume ids ignore case in `VolumeTable`, but `SlowVolumeGuard` and `NativePathMenuBudget` compare them byte for byte. `WatchSet::mapEventDirectory` ignores case. The sidecar name `.intake.json` is case-sensitive, while `.intake.<id>.json` ignores case.
- **Two relative-path checks are not the same.** `isSafeRelativePath` refuses a backslash; `tagRelativePathUsable` accepts it. Do not merge them.
- **Cleaning differs too.** `cleanTypedPath` drops one trailing `/` and nothing else. `lexicalAbsolutePath` cleans fully but never applies NFC.
- **Sorting is by bytes** (`std::sort`, `<`), with the lowest id winning ties in `IntakeSnapshot`. Only the unused `IntakeRootIndex` compares with NSString.

### JSON

- **Types are strict.** `true` is not 1, and 1 is not `true`. `needs_review`, `verified`, `singles`, `virtual`, `quality_shadow`, `search`, `stale` and `dry_run` count only as JSON booleans. A track's `writable` is the opposite default: absent or not a boolean means true.
- **The schema must be the integer 1.** `1.0`, `1e0`, `"1"` and `true` fail the version gate. The reader must therefore remember whether a number was written as an integer.
- **Integers beyond 64 bits** arrive as NSDecimalNumber. `isJsonInteger` rejects them; `getInteger` in `IntakeSetupModel.mm` uses a different check. Pin both with a test before converting.
- **Absent, null and wrong type are different** for `ranked` (Absent, Empty, Present) and `target_path` (Unknown, Null, Set).
- **Bad entries are treated differently per parser.** `status` drops the row and logs the first 10. Sidecars reject the whole file. `tags` skips the entry and counts it.
- **Release ids may be numbers.** `idText` uses NSNumber `stringValue`. Discogs ids must print identically. An alternative's `date` goes through the same function.
- **`intValue` truncates** disc, track and change counts. A plain C++ cast is undefined when out of range, so clamp on purpose.
- **Parser limits need fixtures:** duplicate keys, a byte order mark, deep nesting, embedded NUL and invalid UTF-8. `str()` in `IntakeSetupModel.mm` cuts at a NUL; `copyUTF8` may not.
- **Lone surrogate escapes** are read as U+FFFD on a second attempt (`parseJsonValue`, first half).
- **Two writers.** `setupSpecJson` is hand-written, with keys in contract order. `choicesFile` uses NSJSONSerialization with sorted keys and unescaped slashes. Keep the choices file's bytes with golden files. Invalid UTF-8 becomes an empty string there.

### Stored settings and files

- **Tint keys:** `foo_jl_intake.` plus `tint_new`, `tint_review`, `tint_proposed`, `tint_approved`, `tint_placed`, `tint_rejected`, stored as int64 `0xRRGGBBAA` in sRGB. 0 means no tint, a missing key means the default, and anything out of range gives the default plus one log line.
- **Rounding:** `unitToByte` rounds half away from zero, and NaN gives 0.
- **Other settings interpreted here:** `watch_folders` and `share_links` (one path per line; CR, LF and CRLF all end a line), `confirm_reject`, `confirm_gc`, `auto_scan` (0 is off, anything else on, default on), `cli_path`, `use_bundled_cli`, `rules_dir`. `IntakeConfig` does the storing.
- **Temporary files** are recognised by exact name pattern: `intake-<pid>-<seq>-<ms>.out` and `.err`, `setupspec-<pid>-<serial>.json`, `tagchoices-<serial>.json`, `tagwrite-<token>.json` and `.run`. A wrong pattern could delete the output of a run still going.
- **The sweeps differ.** `intake-*` and `setupspec-*` files go only when their process id is dead. `sweepTagChoicesFiles` deletes every `tagchoices-*.json`, whoever wrote it. `writeTagChoicesFile` first deletes a file of the same name, while `writeSetupSpecFile` refuses to overwrite.
- **Run files protect a tag write that outlives foobar2000.** `startTagWriteRun` writes `<stem>.run` before the start, without a process id, and rewrites it with the id and start time once the child exists. If the first write fails, nothing starts. The next session adopts the run from this file.

### Timing and safety

- **A command that changes files is never killed early.** Read-only calls stop at their budget. `bootstrap` counts as one of them, with a 15-minute budget, and also stops at quit. Other mutating calls run up to 15 minutes. Execute runs, their dry runs and tag writes are never signalled.
- **Mutating commands outlive foobar2000.** Their output goes to files, so they do not fail on a closed pipe, and destroying the runner signals nothing. On Windows, a job object set to kill on close would end them halfway through a write.
- **At the end of a read-only or capped call** the rest of its process group is killed while the leader is still unreaped, so the group id cannot belong to another process.
- **A kill is SIGTERM, 10 s, SIGKILL, 2 s, then "abandoned".** The CLI uses the first 10 s to stop its own helper.
- **An exit that races a timer wins** and keeps its real result.
- **Completion runs exactly once**, after the spawn and budget reports.
- **Nothing touches an unmounted or stalled share.** `diskFactFor`, `resolveLocalPath` and `readShareLink` check the mount table before every disk call.
- **`loadMembers`** stops all I/O on a dead share and keeps the previous member lists.
- **Sidecar reads are tried twice**, because the CLI writes them in place. `readAndParse` in the swap planner does not retry a missing file or a dead share. Files over 16 MB fail.
- **Watcher order:** a new stream starts before the old one stops, and the old one is flushed and released later, so no event is lost between them. After `stop()` returns, neither the handler nor the sink runs again; it waits at most 250 ms for the release. The sink sees every event before the filter.
- **Setup results are matched to their sheet by serial number**, so a closed sheet never receives a late answer.
- **Published views are immutable** and read by several drawing threads.

## Dependencies on other components

- **No other component's code is used, and no shared header is included.** `jl_decorator_api.h` appears only in a comment in `IntakeRootIndex.h`. `IntakeTint.h` keeps the colour layout of SimPlaylist's `jl_rgba_t`.
- **First half of Intake Core (convert first or together):** Envelope, Capabilities, ErrorMap, MountAliases, CommandArgs, DecorationMap, GroupBadge, Fields, LibraryIndex, MutationResult, MutationLane, Activity, Doctor, Debounce, Log, CliRunner, CliChoice, ExecuteTracker, AutoScan, LoadPolicy. Income comes in through AutoScan and LoadPolicy.
- **Cycle to respect:** `IntakeStatusModel.h` includes DecorationMap, Fields and GroupBadge, whose .mm files include StatusModel back. Convert these four in one step, with ReviewRule and TargetPath, which DecorationMap and GroupBadge call.
- **Second pair:** `IntakeMountAliases.mm` includes `IntakeWatchSet.h`, which includes `IntakeMountAliases.h`. Move both together.
- **External contract:** `tools/intake` defines the command arguments, JSON replies, sidecar names and `sanitizeComponent`. The C++ copies of these rules must follow it.

## Facilities needed

| Facility | Used here by | Notes |
|---|---|---|
| JSON value, strict reader and small writer | StatusModel, VersionGate, SetupModel, SidecarMembers, SwapPlanner, TagReview | Must keep integer versus decimal, and report absent versus null |
| NFC and NFD for UTF-8 | Path, TargetPath, SetupSpec, SwapPlanner | Four separate copies today. pfc's `unicodeNormalizeC_Lite` only joins pairs of 16-bit characters, so it is not a full replacement |
| ASCII-only case compare and fold | Path, SetupSpec, SwapPlanner, TagAddress, VolumeTable, SlowVolumeGuard, WatchFilter, WatchSet, SidecarMembers | One helper replaces about nine |
| Logging | StatusModel, SidecarMembers, Snapshot, Watcher | `IntakeLog` (first half) is already plain C++ with a replaceable backend; it moves early |
| Text helpers: join, plural, trim | ProposeChain, SetupModel, TagReview, RejectReason, SettingsParse | Trim sets differ; pass the set in |
| Executor: serial queue, main thread, delayed call | SetupController, TagWriteRun, Process, Watcher | Core sees only the interface; tests use a manual one |
| Clock | SetupController, SetupModel, SidecarMembers, RootErrors, Process, Watcher | Monotonic, plus wall time for file names. SidecarMembers and RootErrors already use `std::chrono::steady_clock` |
| Small file interface | SetupSpec, TagFlowRules, SidecarMembers, SettingsParse, SetupController | List, read with a cap, create new and private, delete, stat, lstat |
| Neutral file error type | SidecarMembers, SwapPlanner, SetupSpec, TagFlowRules, Process | Not found, share unreachable, too large, other, plus a message text (`strerror` today). The Windows C runtime has no `EHOSTDOWN` or `ESTALE` |
| Process runner interface | SetupController, TagWriteRun | Start with spawn, budget and completion reports; cancel and close the read lane. Process id as a 64-bit integer, not `pid_t` |
| Process facts | Process, SetupSpec, SetupController, TagWriteRun | Own process id, whether an id is alive, start time |
| Run file writer | TagWriteRun | `writeRunFile`, `deleteRunFiles` in ExecuteTracker (first half) |
| Symlink reader | WatchSet | `LinkReader` is already injected; only the implementation is native |
| Mount table | SetupSpec, SetupController, SwapPlanner, TagAddress, TagReread, WatchSet | Passed in as `MountEntry` lists; Integration reads it |
| Folder-change source | Watcher | Neutral event kinds in place of FSEvents bits, a start position, and a "rescan" signal |
| Locale-independent number formatting | TagReview | `snprintf("%.2f")` for the match distance follows the C locale |

`_Nonnull` and `_Nullable` are Clang extensions. The branch's Windows toolchain is clang-cl, which should accept them, but they are better dropped from core headers.

## What the Windows version must supply natively

1. **A Windows intake CLI, or a decision not to have one.** `tools/intake/src/initspec.ts` accepts only paths starting with `/`, `lock.ts` calls `ps` and `ioreg`, and `Scripts/build_cli.sh` builds for arm64 Mac only. Without a CLI the Windows component can show nothing.
2. **A path rule for Windows.** `normalizePath` answers "unhandled scheme" for `file://C:\Music`. The options are a Windows front end that maps drive and UNC paths into the existing `/`-based key form, or a second path grammar. The first keeps all matching code unchanged. Windows names also ignore case, unlike today's root matching.
3. **Process runner:** CreateProcessW with a job object and an explicit handle list (without kill-on-close for mutating commands), overlapped pipes and output files. Windows has no SIGTERM, so the CLI needs an agreed stop signal to clean up its helper within the 10 s.
4. **Folder watcher:** ReadDirectoryChangesW. It has no replay by event id, so start the watch first and load `status` after it. Its events must be translated to the flags `IntakeAutoScan` tests, or those flags made neutral first. A buffer overflow maps to "rescan". Behaviour on SMB shares needs testing.
5. **File access:** UTF-8 to UTF-16 at the boundary, long paths, private temporary files through access rights instead of mode 0600, and process checks by handle and creation time.
6. **Volume facts:** drive and network share detection for `unmountedVolumeOf`, `isNetworkMount` and `aliasMountPaths`. Mac concepts (`/Volumes`, `-1` mount suffixes, `mac-volume://`, share links) should be switched off, not imitated.
7. **CLI and bun locations** in place of `/opt/homebrew/bin` and `/usr/local/bin`; `intake.exe` instead of execute permission.
8. **Windows wording:** some shared texts mention Terminal, mounting a volume or paths starting with "/". Pass platform texts in, and leave the Mac strings as they are because tests compare them.
9. **Windows and dialogs:** tag review, setup sheet, preferences. Their models are already here (`TagReviewModel`, `SetupModel`, `RulesCardState`, `PageLayout`), so the native code only draws and forwards input.

## Suggested order of extraction

Each step leaves the Mac component building, with its tests passing. The build script globs only `src/Core`, `src/UI` and `src/Integration`, so step 1 must teach it (and the test runner) about the shared folder and `src/Platform`. Each renamed file also needs its `TEST_DEPS` lines updated. The test runner compiles `.cpp` dependencies of an `.mm` test as Objective-C++, so add plain `.cpp` tests to prove a module is really portable.

1. **Move the files with nothing to change:** Semver, RejectReason, PrefsLayout, Tint, PathMap, WatchFilter. Tint also needs the plain header `IntakeDecorationMap.h`, which moves with it. Log (first half) can move here too. Convert their tests to `.cpp`. This proves the generator, the test runner and the Windows compile.
2. **Fill the test gaps:** own suites for IntakeView, IntakePathMap and IntakeRootErrors. Add JSON fixtures for the cases listed above, recorded from today's NSJSONSerialization.
3. **Add ASCII helpers and NFC/NFD.** Compare with CoreFoundation over every code point and random sequences. Then move Path, TargetPath, SlowVolumeGuard, VolumeTable, SettingsParse and WatchSet (with MountAliases from the first half), leaving the Foundation helpers of `IntakePath.h` on Mac.
4. **Split `IntakeProcess.h`** into plain types and the runner. Move TagAddress together with CommandArgs (first half), which it calls.
5. **Add the JSON value.** Run old and new parsers side by side in tests. Change `EnvelopeResult::data` with an adapter for callers not yet converted, then convert VersionGate together with Capabilities.
6. **Convert StatusModel with DecorationMap, Fields and GroupBadge.** Then convert SidecarMembers and SwapPlanner, which include it. ReviewRule moves in the same step. RootErrors, RunProgress, Snapshot, View and TagReread follow as moves (View with LibraryIndex), then ProposeChain once ErrorMap, MutationResult and Activity are converted.
7. **Convert TagReview and TagFlowRules.** TagFlowRules also needs the plain types of ExecuteTracker. Golden files protect the choices file. Tag file helpers go behind the file interface.
8. **Convert SetupSpec, SetupModel and SetupState**, with Doctor and LoadPolicy (first half).
9. **Add the executor and clock.** Convert CliRunner and CliChoice (first half), then move SetupController and TagWriteRun, checked by the mock CLI tests.
10. **Extract the process and watcher rules** as state machines, with the Mac runner and FSEvents wrapper calling them. Do this last: these files protect user data, and the gain comes only with the Windows versions.
11. **Decide on `IntakeRootIndex`.** Deleting it removes 199 lines and a 307-line test. That test also covers `IntakePathMap`, so step 2 must come first. That is the owner's call.

Open decisions: whether a Windows CLI will exist, the Windows path rule, and the final location of shared code.
