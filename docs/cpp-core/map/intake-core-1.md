# Intake `src/Core`, first half (IntakeActionTable to IntakeMutationResult)

Slice: the first 67 of the 134 files in `extensions/foo_jl_intake_mac/src/Core`, in byte order, 13,909 lines, read at `492ccaa1`.

No file of the component was built or run for this map: "plain C++" below means it reads as plain C++. Line splits are estimates; comments and blank lines are counted with the code they belong to. Facts marked *probed* come from a small script against Foundation on macOS 27.3.1, not from the component.

| | Lines |
|---|---:|
| To core (plain C++20) | about 13,430 |
| To fb2k (SDK, both platforms) | 0 |
| Stays native | about 480 |

**Main finding.** The logic is already separated from AppKit and the foobar2000 SDK; nothing in this slice includes either. Four shared headers hold it in Objective-C++:

1. `EnvelopeResult::data` in `IntakeEnvelope.h` is an Objective-C `id`. It blocks the reply parsers directly, and most of the other files through includes.
2. `IntakePath` (other half of the folder) normalizes with CoreFoundation.
3. `IntakeProcess.h` (other half) exposes `dispatch_queue_t` and `pid_t`. `IntakeEnvelope.h` includes it, so everything that includes the envelope is blocked by it too.
4. `IntakeStatusModel.h` (other half) imports Foundation for `parseStatusRows(id)`. It blocks `IntakeDecorationMap`, `IntakeGroupBadge`, `IntakeFields`, `IntakeFieldState`, `IntakeActionTable`, `IntakeMutationResult` and everything above them.

Only four modules contain real platform work: `IntakeCliChoice`, `IntakeCliRunner`, `IntakeExecuteTracker`, `IntakeLoader`. `IntakeCommandArgs` adds one environment read.

## Files

Classes: P plain C++ already, M mechanical, S split, F SDK layer, N native only. In this slice: 42 files P (6,701 lines), 17 M (3,309), 8 S (3,899), none F or N. A file marked P can still be blocked by a header it includes; the table says so. "Nothing of its own" means no platform call in the file; path normalization through `IntakePath` is not repeated in every row.

Targets are proposals. All stay in `src/Core`: a `.cpp` there is core, and a native half gets the suffix `Mac.mm`. The project generator already picks up both, so no generator change is needed. If the shared code gets another root, only the prefix changes. Tests: file lines, then check count.

| File | Lines | Class | Target | What blocks it, what moves | Existing tests |
|---|---:|:-:|---|---|---|
| `IntakeActionTable.h` | 298 | P | stays | Only through `IntakeCapabilities.h` and `IntakeStatusModel.h` (Foundation). | `IntakeActionTableTests.mm` (1247, 239 checks); also `IntakeMutationLaneTests`, `IntakeGcPlanTests` |
| `IntakeActionTable.mm` | 470 | P | `IntakeActionTable.cpp` | Nothing of its own. Row building, enabling rules, menu texts and action ids are plain. Has its own `lastComponent` ("/" only). | As above |
| `IntakeActivity.h` | 397 | P | stays | Only through `IntakeMutationResult.h`. | `IntakeActivityTests.mm` (931, 307) |
| `IntakeActivity.mm` | 626 | M | `IntakeActivity.cpp` | `utf16Length`, `utf8Offset`, `composedStart` (145-195) use `CFStringGetRangeOfComposedCharactersAtIndex`. `composedStart` also skips a leading BOM and keeps the cut for invalid UTF-8. All else is plain. | As above |
| `IntakeActivityStatus.h` | 84 | P | stays | Only through `IntakeActivity.h`. | `IntakeActivityStatusTests.mm` (199, 51) |
| `IntakeActivityStatus.mm` | 65 | P | `IntakeActivityStatus.cpp` | Nothing of its own. | As above |
| `IntakeAssignPropose.h` | 55 | P | stays | Only through `IntakeEnvelope.h` and `IntakeMutationResult.h`. | `IntakeAssignProposeTests.mm` (212, 20); also `IntakeProposeChainTests` |
| `IntakeAssignPropose.mm` | 47 | P | `IntakeAssignPropose.cpp` | Nothing of its own. | As above |
| `IntakeAutoScan.h` | 383 | P | stays | Only through `IntakeIncome.h`. The `fsevent::` constants are already plain numbers. | `IntakeAutoScanTests.mm` (1309, 277) |
| `IntakeAutoScan.mm` | 611 | S | `IntakeAutoScan.cpp`; asserts to `IntakeAutoScanMac.mm` | The CoreServices include and 14 `static_assert`s (11-30) go to the Mac file; the rest (about 595) moves unchanged, once `IntakePath.h` no longer imports Foundation. Uses `long` indexes (32-bit on Windows). | As above |
| `IntakeAutoScanResult.h` | 200 | M | stays | `readScanReply(id)`; includes `IntakeCliRunner.h` for `CliResult`. | `IntakeAutoScanResultTests.mm` (667, 123); also `IntakeMockCli05Tests` |
| `IntakeAutoScanResult.mm` | 244 | M | `IntakeAutoScanResult.cpp` | `utf8(id)` 17-21 and `readScanReply` 66-101 read Foundation types. Outcome, follow-up and texts are plain. | As above |
| `IntakeCallbackList.h` | 95 | P | stays | Nothing. | `IntakeCallbackListTests.mm` (168, 34) |
| `IntakeCapabilities.h` | 89 | M | stays | `parseCliVersionInfo(id)`; imports Foundation; `_Nonnull`. | `IntakeCapabilitiesTests.mm` (220, 57); also `IntakeVersionGateTests` |
| `IntakeCapabilities.mm` | 103 | M | `IntakeCapabilities.cpp` | `utf8` and `parseCliVersionInfo` 16-46. The feature and version rules are plain. | As above |
| `IntakeCliChoice.h` | 89 | P | stays | Nothing; some texts are Mac wording, with raw "›" and "…" in a literal (37), so MSVC needs `/utf-8`. | `IntakeCliChoiceTests.mm` (234, 41) |
| `IntakeCliChoice.mm` | 103 | S | `IntakeCliChoice.cpp`; `IntakeCliChoiceMac.mm` | Core, about 50: the version rule inside `versionInFile` 26-38, the `chooseCli` decision (with the executable check passed in), texts. Native, about 50: the file read in `versionInFile` (`fopen` with the non-standard mode `"re"` and a UTF-8 path), the bundle layout in `bundledCliIn` 57-63 (`Contents/Helpers/intake`, `Contents/Resources/intake/cli-version`), `makeExecutable` 41-49 (stat, chmod), `isQuarantined` 51-53 (getxattr), `bundledFailureText` 88-101 (EBADARCH, SIGKILL). | As above |
| `IntakeCliRunner.h` | 140 | S | stays | Imports Foundation; `dispatch_queue_t` parameter. | `IntakeCliRunnerTests.mm` (986, 165) |
| `IntakeCliRunner.mm` | 192 | S | `IntakeCliRunner.cpp`; `IntakeCliRunnerMac.mm` | Core, about 150: `logCliResult`, `budgetEventFor`, `bootstrapLimits`, `commandClassUsesFiles`, and in `startCliCommand` (86-190) the refusals and the class to output, limits and policy switch. Native, about 45: `defaultCliOutputDirectory` 51-59 (Caches folder), the dispatch hop, `pid_t`. | As above |
| `IntakeCollectionSearch.h` | 103 | P | stays | Nothing. | `IntakeCollectionSearchTests.mm` (183, 50) |
| `IntakeCollectionSearch.mm` | 223 | M | `IntakeCollectionSearch.cpp` | `foldWithCF` 29-50 (`CFStringFold`). Includes `IntakeCollections.h` (Foundation) and uses `listedCollectionFor` (NFC). Ranking, recents and picker rows are plain. `pickerHighlight` returns `long`. | As above |
| `IntakeCollections.h` | 91 | M | stays | `parseCollections(id)`; imports Foundation; `_Nullable` on a pointer result. | `IntakeCollectionsTests.mm` (262, 71) |
| `IntakeCollections.mm` | 136 | M | `IntakeCollections.cpp` | `isBoolean`, `countValue`, `utf8Name`, `precomposed`, `parseCollections` 20-98; `listedCollectionFor` 107-123 compares in NFC. | As above |
| `IntakeCommandArgs.h` | 298 | P | stays | Nothing. | `IntakeCommandArgsTests.mm` (916, 239) |
| `IntakeCommandArgs.mm` | 605 | S | `IntakeCommandArgs.cpp`; environment read to `IntakeEnvironmentMac.mm` | Native: `processEnvironmentSnapshot` 370-374 (`environ`). Platform inputs for the rest: standard PATH and ":" in `buildPath` 47-72, case-sensitive names in `setEnv` 28-38, "/" as the mark of an absolute path and as separator (`dirName`, `isLexicallyCleanAbsolute`, `pathAtOrUnder`, the spec file and choices file checks), file probes through `IntakeSettingsParse`. | As above |
| `IntakeDebounce.h` | 65 | P | stays | Nothing. | `IntakeDebounceTests.mm` (92, 26) |
| `IntakeDebounce.mm` | 48 | P | `IntakeDebounce.cpp` | Nothing. | As above |
| `IntakeDecorStats.h` | 69 | P | stays | Nothing. | None of its own; covered in `IntakeLoadPolicyTests.mm` |
| `IntakeDecorStats.mm` | 58 | P | `IntakeDecorStats.cpp` | Nothing. | As above |
| `IntakeDecorationMap.h` | 196 | P | stays | `_Nullable`/`_Nonnull` (8 lines). `IntakeIcon` repeats the numbers of `jl_icon_id`. | `IntakeDecorationMapTests.mm` (532, 93); also `IntakeTintTests` |
| `IntakeDecorationMap.mm` | 266 | P | `IntakeDecorationMap.cpp` | Only through `IntakeStatusModel.h` (Foundation); links `IntakeTargetPath`. | As above |
| `IntakeDoctor.h` | 107 | M | stays | `parseDoctorData(id)`; imports Foundation; `_Nonnull`; a raw "…" in a literal (99), so MSVC needs `/utf-8`. | `IntakeDoctorTests.mm` (275, 67; inputs are Foundation literals) |
| `IntakeDoctor.mm` | 266 | M | `IntakeDoctor.cpp` | `str` to `getObject` 16-59 and `parseDoctorData` 132-194. The findings (66-128, 196-264) are plain, but their advice is for macOS (brew, `chmod 600`, the placeholder Python). | As above |
| `IntakeEnvelope.h` | 128 | M | stays | `EnvelopeResult::data` is an `id`; `parseJsonValue` returns one, `idsInData` takes one. Includes `IntakeProcess.h` (dispatch, `pid_t`) for `ProcessResult`. **Blocks most of the folder.** | `IntakeEnvelopeTests.mm` (301, 86) |
| `IntakeEnvelope.mm` | 281 | M | `IntakeEnvelope.cpp` | `parseJsonValue`, `noRulesMembers`, `parseEnvelope`, `idsInData`. `replaceLoneSurrogates` 61-101 is plain. `interpretProcessResult` 236-268 uses `strerror` and signal numbers. | As above |
| `IntakeErrorMap.h` | 59 | P | stays | Only through `IntakeEnvelope.h` (Foundation, and dispatch through `IntakeProcess.h`). | `IntakeErrorMapTests.mm` (187, 30) |
| `IntakeErrorMap.mm` | 95 | P | `IntakeErrorMap.cpp` | Nothing of its own. | As above |
| `IntakeExecuteFollowUp.h` | 143 | P | stays | Only through `IntakeExecuteTracker.h` (dispatch), `IntakeActionTable.h` and `IntakeStatusModel.h` (Foundation). | `IntakeExecuteFollowUpTests.mm` (245, 45) |
| `IntakeExecuteFollowUp.mm` | 137 | P | `IntakeExecuteFollowUp.cpp` | Nothing of its own. | As above |
| `IntakeExecutePlan.h` | 130 | M | stays | `parseDryRunRows(id)`; imports Foundation. | `IntakeExecutePlanTests.mm` (450, 70) |
| `IntakeExecutePlan.mm` | 269 | M | `IntakeExecutePlan.cpp` | `fromNS`, `readString`, `readCount`, `parseDryRunRows` 23-44, 61-85. Planning, recheck and sheet texts are plain. | As above |
| `IntakeExecuteTracker.h` | 337 | S | stays | `<dispatch/dispatch.h>`; `pid_t` in public structs; `ProcessExitWatch`. | `IntakeExecuteTrackerTests.mm` (1011, 216); also `IntakeTagWriteRunTests` |
| `IntakeExecuteTracker.mm` | 817 | S | `IntakeExecuteTracker.cpp`; `IntakeRunFilesMac.mm`, `IntakeProcessWatchMac.mm` | See "The run tracker" below. About 510 to core, 310 native. | As above |
| `IntakeFieldState.h` | 168 | P | stays | Only through `IntakeView.h`, `IntakeSnapshot.h` and `IntakeStatusModel.h` (Foundation). | `IntakeFieldStateTests.mm` (753, 84) |
| `IntakeFieldState.mm` | 238 | P | `IntakeFieldState.cpp` | Nothing of its own. Knows the `mac-volume://<UUID>/` form, which is Mac only. | As above |
| `IntakeFields.h` | 68 | P | stays | Nothing. | `IntakeFieldsTests.mm` (188, 37) |
| `IntakeFields.mm` | 51 | P | `IntakeFields.cpp` | Only through `IntakeStatusModel.h` (Foundation); links `IntakeTargetPath`, which uses CoreFoundation. | As above |
| `IntakeGcPlan.h` | 182 | P | stays | Only through `IntakeEnvelope.h`, `IntakeActionTable.h` and `IntakeMutationResult.h`. | `IntakeGcPlanTests.mm` (433, 77) |
| `IntakeGcPlan.mm` | 315 | M | `IntakeGcPlan.cpp` | `fromNS` and `parseGcDryRun` 17-62. Confirmation, recheck and texts are plain. | As above |
| `IntakeGroupBadge.h` | 94 | P | stays | Nothing. | `IntakeGroupBadgeTests.mm` (292, 63) |
| `IntakeGroupBadge.mm` | 104 | P | `IntakeGroupBadge.cpp` | Only through `IntakeStatusModel.h` (Foundation). | As above |
| `IntakeIncome.h` | 46 | M | stays | `parseIncomeFolders(id)`; imports Foundation. | `IntakeIncomeTests.mm` (84, 15) |
| `IntakeIncome.mm` | 55 | M | `IntakeIncome.cpp` | The whole file is one reader of Foundation values. Uses `copyUTF8` from `IntakePath`, and "/" as the mark of an absolute path. | As above |
| `IntakeLibraryIndex.h` | 77 | P | stays | Nothing. | `IntakeLibraryIndexTests.mm` (221, 31) |
| `IntakeLibraryIndex.mm` | 56 | P | `IntakeLibraryIndex.cpp` | Nothing of its own; links `IntakePath` (NFC) and `IntakeSwapPlanner` (`libraryPathFor`), whose `.mm` reads Foundation values. | As above |
| `IntakeLoadPolicy.h` | 237 | P | stays | Through `IntakeEnvelope.h`, `IntakeIncome.h`, `IntakeStatusModel.h` and `IntakeVersionGate.h` (Foundation); one `_Nonnull`. | `IntakeLoadPolicyTests.mm` (698, 134) |
| `IntakeLoadPolicy.mm` | 354 | P | `IntakeLoadPolicy.cpp` | Nothing of its own. Holds the status and income display models of the preferences page. | As above |
| `IntakeLoader.h` | 322 | P | stays | Only through `IntakeProcess.h` (`dispatch_queue_t`, `pid_t`) and `IntakeLoadPolicy.h` (Foundation). | `IntakeLoaderTests.mm` (2074, 447); also `IntakeLiveUpdateTests` |
| `IntakeLoader.mm` | 1094 | S | `IntakeLoader.cpp`; `IntakeSerialQueueMac.mm` | See "The loader" below. About 1,035 to core, 60 native. | As above |
| `IntakeLog.h` | 63 | P | stays | Nothing. | `IntakeLogTests.mm` (133, 21) |
| `IntakeLog.mm` | 65 | P | `IntakeLog.cpp` | Nothing. The default level depends on the `DEBUG` macro (18-22). Already compiled and run as plain C++ in `docs/research/2026-12-16-portable-cpp.md`. | As above |
| `IntakeMountAliases.h` | 222 | P | stays | Nothing. The meaning is macOS (smbfs, `/Volumes`, share links). | `IntakeMountAliasesTests.mm` (796, 209) |
| `IntakeMountAliases.mm` | 377 | P | `IntakeMountAliases.cpp` | Nothing of its own; links `IntakePath` (NFC). | As above |
| `IntakeMutationLane.h` | 109 | P | stays | Nothing. | `IntakeMutationLaneTests.mm` (252, 78) |
| `IntakeMutationLane.mm` | 47 | P | `IntakeMutationLane.cpp` | Nothing. | As above |
| `IntakeMutationResult.h` | 97 | P | stays | Only through `IntakeEnvelope.h` and `IntakeStatusModel.h` (Foundation). | `IntakeMutationResultTests.mm` (949, 155) |
| `IntakeMutationResult.mm` | 250 | P | `IntakeMutationResult.cpp` | Nothing of its own; reads `envelope.data` only through `idsInData`. | As above |

### The run tracker

`IntakeExecuteTracker` remembers detached `execute` and tag write runs across restarts.

- **Core, about 510 lines:** form words 140-161; stem and file name rules 163-208; `formatRunFile` and `parseRunFile` 237-393; the decisions of `scanLeftoverRuns` 516-605 (which files belong together, what is adopted, reported or deleted); `parseDetachedOutput` and `summarizeRun` 607-680; the `ExecuteTracker` class 682-756; `readRunOutput` and `deleteRunFiles` 503-514, on the file interface. `formatRunFile`, `parseRunFile`, `parseDetachedOutput` and `summarizeRun` are written with Foundation types today (helpers 106-134), so they need the common JSON value and writer first. `summarizeRun` also builds a filtered copy of the envelope's data array: the value must be editable.
- **Native, about 310 lines:** `isRegularFile`, `removeIfRegular`, `readCappedFile` 54-104; local time in `newRunStem` 210-219; the three `lstat` calls in `uniqueRunStem` 221-233 (its `-2` to `-100` suffix rule is core); `writeRunFile` 395-455; `processIsLive`, `stdoutIs`, `findOutputWriter` 457-501 (libproc); directory listing inside `scanLeftoverRuns`; `ProcessExitWatch` 760-815 (dispatch process source, `waitpid`).
- **Seam:** a small file interface (list, exists, capped read, atomic private write, remove if regular) and a neutral process id (64-bit) with start time. `LivenessCheck` and `OutputWriterLookup` are injected already.

### The loader

`IntakeLoader::Impl` (82-996) is a portable state machine: load generations and coalescing, the version, income and status sequence, failure and inert rules, the one retry after a parse error, reuse of sidecar members, the placed files cache, relink and remount, watch set handover, waiters.

- **Native, about 60 lines:** creating the serial queue (utility QoS, autorelease per work item), `dispatch_async` in the public methods (998-1092), one `dispatch_after` for the retry.
- **Seam:** a serial executor with `post` and `postAfter`, passed in with the process runner and clock. The public methods then move too.
- `errno` values pass through the core: `isShareUnreachableError(err)` ends the sidecar reads, and `stats.stopError` is logged. They need neutral error codes.
- **Lifetime:** queued work and CLI completions keep `Impl` alive after the `IntakeLoader` is gone, so the last reference can be released on the loader's own queue. `shutdown()` never waits for the queue, which may sit in a slow share call. An executor that joins its thread in a destructor would deadlock or hang at quit.
- **Order:** `startCliCommand` always completes later on the queue, never inside the call, also when there is no CLI.
- Default link and file readers come from `IntakeWatchSet` and `IntakeSidecarMembers` in the other half.

## Behaviour that must not change

**JSON reading** (`NSJSONSerialization`, options 0). A replacement parser needs these as fixtures:

- The top level must be an object or array; text after the value fails. The envelope text is first trimmed of space, tab, CR and LF.
- A failed parse is retried once with lone `\uD800`-`\uDFFF` escapes replaced by U+FFFD.
- *Probed:* a trailing comma in an array or an object is accepted; a UTF-8 BOM is accepted; of duplicate keys the **first** wins; canonically equivalent keys (NFC and NFD) stay separate.
- *Probed:* rejected: comments, `NaN`, single quotes, leading zeros, `+1`, raw control characters in strings, `1e400`. 513 nested arrays parse, 1,000 do not; the exact limit was not looked for.
- *Probed:* `1.0` and `1e3` are floating point, `-0` is the integer 0, 2^63 is an unsigned integer, 2^64 a decimal number. The integer readers (`IntakeExecutePlan`, run files) refuse booleans and floats, so `1.0` is not a count there; 2^64 also reads as a float and is refused, and 2^63 turns negative and is refused. `IntakeCollections` differs: `artists` and `releases` take any finite number, `1.0` and `0.5` included.
- Strings with an embedded `\u0000` are cut there by `UTF8String` in most readers; `IntakeCollections` rejects such a name; `IntakeIncome` keeps the NUL inside the path (*probed* with a copy of `copyUTF8`). Keep all three, or decide the change openly.
- `errors` must be an array, each entry an object with a non-empty string `code`; exit code, `ok`, `errors` and `data` must agree, or the reply counts as no CLI.
- Missing `data` is an error, `null` data is accepted. Doctor treats missing as null.

**Run files on disk.** An update must still read files of runs that are in progress.

- Compact JSON, keys sorted, slashes not escaped, one newline at the end. Keys: `format` (1), `command`, `form`, `release_dir`, `undo_id`, `label`, `pid`, `start_sec`, `start_usec`, `ids`, `root_paths`, `output`, `swap_after`, `delete_after`.
- Names: `execute-` or `tagwrite-`, then `YYYYMMDD-HHMMSS-mmm` in local time; `.run`, `.json`, `.tmp`.
- A value that is not valid UTF-8 is written as an empty string (`toNS`), not as raw bytes. Pid 2 to 2^31-1; `pid`, `start_sec` and `start_usec` all present or all absent (written before the spawn).
- Caps of 64 KB (run file) and 32 MB (output); file mode 0600, folder 0700; no following of symlinks; written to a temporary name, synced, renamed.

**Unicode and text.**

- Paths are compared as UTF-8 bytes after NFC. Invalid UTF-8 passes through unchanged. ASCII case is folded only for mount points and watch paths.
- Collection search folds case, diacritics and width (`CFStringFold`, no locale). *Probed* with the matching `NSString` options: `ß` becomes `ss`, `Ł` becomes `ł` and `Ø` becomes `ø` (the stroke stays), dotless `ı` stays, `й` becomes `и`, Japanese voicing marks stay, half-width kana become full width.
- Label cutting never splits a composed character sequence, by Apple's rules. *Probed* with the `NSString` equivalent: flags, emoji joined by ZWJ, keycaps and Hangul jamo stay whole. Control characters become spaces and an ASCII byte always starts a character, so the CR LF case cannot occur in this code. Three results differ from standard grapheme clusters (UAX #29): CR LF is split, Thai `กำ` is split, and `a` + ZWJ + `b` stays whole. A stock grapheme library is therefore not identical.
- All sorting is by bytes. There is no locale collation and no UTF-16 index in a public function.
- Confidence is clamped to 0 to 1 and truncated to hundredths after adding 1e-9 (0.29 stays 29), not rounded; amber is decided on the shown hundredths, below 60. Times print as `%.1f s` or `%.2f s`.

**Numbers shared with others.** Action id is a 24-bit menu serial shifted left by 8, plus the row index, never 0. `IntakeIcon` and `StatusFieldState` match the shared headers. Fields: `intake_status`, `intake_target`, `intake_collection`.

**Settings used here** (prefix `foo_jl_intake.`, stored by `Integration/IntakeConfig`): `recent_collections` (one per line, at most 5), `execute_swap_after`, `confirm_reject`, `confirm_gc`, `auto_scan`, `cli_path`, `use_bundled_cli`, `rules_dir`, `watch_folders`, `share_links`, `log_level`, `decor_stats`, the bun path and the tint keys.

**Auto-scan rests on FSEvents semantics.** A file event with Created and none of Modified, Renamed, Removed or Cloned means "still being written" and holds the scan (up to 30 min), because FSEvents reports Modified when the writer closes the file. `AutoScanMute` compares event ids to hide the renames of a clean-up. See "What the Windows version must supply".

**Safety rules.** Changing commands without ids are refused, except `scan` (needs an income), `init`, `bootstrap` and `tag-apply` with a release folder, each with checks of its own; clean-up runs only on placed and verified roots; Resume needs a CLI that lists its commands, or 0.2.1; argument order and the PATH and `INTAKE_RULES_DIR` changes stay as they are.

**Timing.** 10 s budget, 15 min cap, 60 s quiet period, 30 min cap for open files, 5 s lane retry, 1 s and 3 s debounce, 1 s parse retry, 10 s result display.

## Dependencies on other components

- No other extension. `shared/jl_decorator_api.h` and `shared/jl_status_api.h` are mirrored as numbers and checked in `src/Integration`.
- The external `intake` CLI: its JSON envelope, exit codes 0, 1 and 2, and version rules.
- Other half of this folder: `IntakePath`, `IntakeProcess`, `IntakeSettingsParse`, `IntakeWatchSet`, `IntakeView`, `IntakeSnapshot`, `IntakeStatusModel`, `IntakeSidecarMembers`, `IntakeTargetPath`, `IntakeSemver`.
- Outside this slice, these read the Foundation `data` value and must change with the envelope: `IntakeStatusModel`, `IntakeVersionGate`, `IntakeSwapPlanner`, `IntakeSidecarMembers`, `IntakeSetupModel`, `IntakeSetupController`, `IntakeTagReview`, `IntakeTagFlowRules`, `UI/IntakeTagSession`, `Integration/IntakeTagFlow`, `IntakeService`, `IntakeActions`.

## Facilities needed

1. JSON value and parser that keeps boolean, integer and floating point apart, with the rules above; arrays that can be filtered and put back; writer with sorted keys.
2. NFC normalization. Facilities 2 to 4 also need a strict UTF-8 check: on invalid input each caller falls back to the unchanged bytes. Whether CoreFoundation's idea of valid UTF-8 differs at the edges was not probed.
3. Case, diacritic and width folding equal to `CFStringFold`.
4. Composed character boundaries equal to Apple's.
5. Path rules per platform: absolute test, separator, drive letters, UNC.
6. Serial executor with delayed posting.
7. Process runner interface with a neutral process id and start time.
8. Small file layer: capped read, atomic private write, list, exists, regular file test, remove; paths are UTF-8, so Windows opens them as UTF-16.
9. Environment snapshot, known folders, clock and local time.
10. Platform text table for advice that names brew, `chmod` or Gatekeeper.
11. Neutral system error codes and texts, in place of `errno`, `strerror` and signal numbers (spawn failure, share gone, blocked by the system).
12. Logging with levels (`IntakeLog` is that already; its default depends on the `DEBUG` macro, which the core build must set as today).
13. Compiler set-up: `/utf-8` on MSVC, and `_Nullable`/`_Nonnull` removed or defined empty.
14. Test harness without Foundation, and Mac-only tests that compare 1 to 4 with Foundation.

## What the Windows version must supply natively

- **Process runner:** `CreateProcessW` with a job object in place of process groups and signals; exit wait; process start time and liveness.
- **Writer of an output file:** Restart Manager, or another rule for runs whose process id was never recorded.
- **Folder watching:** `ReadDirectoryChangesW` mapped to the `fsevent::` values. It cannot replay changes since an earlier event id, so the start-up catch-up needs a full rescan. It also has no event ids (the watcher must number events itself, for the mutes) and reports changes while a file is still being written, so "file closed" needs another test, for example opening it without sharing.
- **Network drives:** drive and share table (WNet) in place of `getmntinfo` and smbfs. `mac-volume://` does not apply.
- **Bundled CLI:** its place next to the component and its version file, in place of the bundle paths.
- **Files:** output folder under Local AppData, private file access by ACL. The execute bit and quarantine checks fall away or become a Mark of the Web check.
- **Finding bun:** `bun.exe`, `;` in PATH, variable names without case.

**Paths are the largest gap.** `normalizePath` treats `C:\x` as relative and `file://C:\...` as an unknown scheme, and every absolute-path check looks for a leading `/`. Until facility 5 exists, the core compiles on Windows but refuses every Windows path.

**Open question.** Whether the `intake` CLI and the tools it calls run on Windows was not checked. Without them the Windows component has nothing to drive.

## Suggested order

After each step the Mac component is built and all tests run. Renaming a module also means editing the `TEST_DEPS` line of every test that names it. A `.cpp` linked from an `.mm` test is still compiled as Objective-C++, so a module counts as proven only once a `.cpp` test or the Windows toolchain compiles it.

1. **No blocker:** rename `IntakeLog`, `IntakeDebounce`, `IntakeDecorStats` and `IntakeMutationLane`. The tests of `IntakeLog`, `IntakeDebounce` and `IntakeCallbackList` can become `.cpp` at once; `IntakeMutationLaneTests` links modules from later steps and waits. Drop the clang-only `_Nullable` and `_Nonnull` (ten headers of this slice, `IntakeDecorationMap.h` among them; the `id` ones go with the JSON step). Move the FSEvents asserts out of `IntakeAutoScan`.
2. **Common library:** facilities 1 to 4 with comparison tests against Foundation. Nothing uses them yet.
3. **Paths and process types:** put `IntakePath` on the common NFC and move its two Foundation functions (`copyUTF8`, `IntakeNormalizedPath`) to a Mac header. Then `IntakeMountAliases` and `IntakeLibraryIndex` (it links `IntakeSwapPlanner`, so it runs on Windows only after step 4). Move `ProcessResult`, `ProcessLimits` and the other plain types of `IntakeProcess.h` to a header without dispatch and `pid_t`: `IntakeEnvelope.h` needs them, so this must come before step 4.
4. **Envelope:** switch `data` to the common JSON value, with a temporary conversion to `id` for readers not yet moved. Then `IntakeStatusModel` of the other half first, because most of step 5 includes it. Then `IntakeCapabilities`, `IntakeIncome`, `IntakeCollections`, `IntakeDoctor`, `IntakeExecutePlan`, `IntakeGcPlan`, one commit each. Remove the conversion last. Coordinate with the owner of the other half.
5. **Released by step 4:** `IntakeErrorMap`, `IntakeAutoScan`, `IntakeCollectionSearch`; and, once `IntakeStatusModel` is converted, `IntakeDecorationMap`, `IntakeGroupBadge`, `IntakeFields`, `IntakeFieldState`, `IntakeMutationResult`, `IntakeAssignPropose`, `IntakeActivity`, `IntakeActivityStatus`, `IntakeActionTable`, and `IntakeLoadPolicy` (also needs `IntakeVersionGate`). `IntakeExecutePlan` and `IntakeGcPlan` compile as plain C++ only after `IntakeActionTable` and `IntakeMutationResult`.
6. **Processes:** the runner interface on the executor and the neutral process id; split `IntakeCommandArgs`, `IntakeCliChoice`, `IntakeCliRunner`; then `IntakeAutoScanResult`.
7. **Run tracker:** split as above, then `IntakeExecuteFollowUp`. Keep run files written by the current release as test fixtures.
8. **Loader** last, on the executor interface. `IntakeLoaderTests` and `IntakeLiveUpdateTests` are the check.
