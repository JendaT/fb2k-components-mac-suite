# Playlist Organizer: src/Core

Slice: `extensions/foo_jl_plorg_mac/src/Core`, 35 files, 10,719 lines, read in full at `492ccaa1`. Nothing was built. Line splits for S files are estimates.

**Result.** About 7,420 lines can end as plain C++, 350 as shared SDK code, 2,950 stay native. The playlist-link code (planner, policy, NML parser and editor, path map, track index) is already C++ in `.mm` files, with small Foundation or CoreFoundation helpers. The tree (TreeNode, TreeOps, YAML, path codec) is small but Objective-C, and the UI uses its objects by identity. Volume sync exists only because of how macOS foobar2000 stores network paths; it has no Windows counterpart.

Classes: P already plain C++; M mechanical; S split; F shared SDK layer; N native only.
Target folders follow the Vectorscope pilot plan and are a proposal: `shared/plorg/core/` (C++20, standard library), `shared/plorg/fb2k/` (SDK), `shared/core/` (facilities used by several components). "stays" means the current folder.

## Files

| File | Lines | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|
| LinkPlanner.h | 93 | P | shared/plorg/core/LinkPlanner.h | Nothing | LinkPlannerTests (1,229 lines) |
| LinkPlanner.mm | 473 | P | shared/plorg/core/LinkPlanner.cpp | File suffix only | LinkPlannerTests, already Foundation-free |
| LinkPolicy.h | 121 | P | shared/plorg/core/LinkPolicy.h | Nothing (includes LinkStore.h for the record types) | LinkPolicyTests (563) |
| LinkPolicy.mm | 265 | P | shared/plorg/core/LinkPolicy.cpp | File suffix only | LinkPolicyTests, already Foundation-free |
| LinkStore.h | 75 | P | shared/plorg/core/LinkStore.h | Nothing | LinkStoreTests (434) |
| LinkStore.mm | 463 | S | shared/plorg/core/LinkStore.cpp; file part in shared file facility | NSJSONSerialization, NSData, POSIX. Moves (~330): `FieldReader`, `readLink`, `readMatches`, `parseDocument`, `readDocument`, `JSONWriter`, `linksById`, the decisions in `loadLinks`/`saveLinks`, name choice in `moveAside`. Stays native (~130): `readWholeFile`, `writeAndFlush` (F_FULLFSYNC), `replaceFile`, lstat/rename | LinkStoreTests |
| LocalTrackIndex.h | 61 | P | shared/plorg/core/LocalTrackIndex.h | Nothing | LocalTrackIndexTests (256) |
| LocalTrackIndex.mm | 258 | M | shared/plorg/core/LocalTrackIndex.cpp | Only `folded()`: `stringByFoldingWithOptions` (case, diacritics, width), quote and white-space replacement | LocalTrackIndexTests |
| MirrorIndex.h | 129 | S | shared/plorg/core/MirrorIndex.h; walk declaration to platform | `RootCheck` takes `struct statfs`. Moves ~110 | MirrorIndexTests (453) |
| MirrorIndex.mm | 468 | S | shared/plorg/core/MirrorIndex.cpp; stays: MirrorWalk.mm | CoreFoundation normalize/fold; `fts`, `statfs`. Moves (~260): `normalizeFolderSetting`, `makePrefix`, `resolveLinkTarget`, `pathIsAtOrBelow`, `normalizeSubfolder`, `keyForRelativePath`, `keyForTrackPath`, exclusions, `mirrorValueForPath`, `mirrorSnapshotsEquivalent`, final sort/unique. Native (~210): `walkMirrorTree`, `describeFtsError`, `nfcUTF8`/`withUTF8` (replaced by the text facility) | MirrorIndexTests (walk tests use real temp folders) |
| MirrorStatusService.h | 65 | S | stays; state enum/status model to core | DiskArbitration service interface, NSNotification. Moves ~15 | None |
| MirrorStatusService.mm | 703 | S | shared/plorg/core/MirrorController.cpp; shared/plorg/fb2k/MirrorSettings.cpp; rest stays | See "Hidden logic". Moves ~230 to core, ~40 to fb2k (`loadSettings`, one-time `mirror_enabled` migration). Native ~430: DiskArbitration, `getmntinfo`, `readlink`, home folder (`getpwuid`), snapshot mutex, dispatch timer/queue, localized status numbers and times | None. `MirrorSelfTest` hooks in it are marked temporary |
| PlorgPathCodec.h | 35 | M | shared/plorg/core/PathCodec.h | NSString API | PathCodecTests (119) |
| PlorgPathCodec.mm | 71 | M | shared/plorg/core/PathCodec.cpp | NSString replace/split | PathCodecTests |
| PlorgTreeOps.h | 63 | M | shared/plorg/core/TreeOps.h | NSArray of TreeNode | TreeOpsTests (424) |
| PlorgTreeOps.mm | 255 | M | shared/plorg/core/TreeOps.cpp | Same; needs the C++ node type | TreeOpsTests |
| PlorgTreeYamlCodec.h | 39 | M | shared/plorg/core/TreeYaml.h | NSString API, out-parameters | TreeYamlCodecTests (225) |
| PlorgTreeYamlCodec.mm | 252 | M | shared/plorg/core/TreeYaml.cpp | NSCharacterSet trimming and line splitting. Keep it hand-written: a real YAML library would read and write different files | TreeYamlCodecTests |
| PlorgVolumeSyncLogic.h | 167 | M | shared/plorg/core/VolumeSyncLogic.h, or stays | Foundation dictionaries and blocks. Mac-only feature: low value | VolumeSyncLogicTests (758) |
| PlorgVolumeSyncLogic.mm | 512 | M | shared/plorg/core/VolumeSyncLogic.cpp, or stays | Same, and `stringByStandardizingPath`, which can look at the disk. Convert last or never | VolumeSyncLogicTests |
| TraktorCollectionFile.h | 48 | P | shared/plorg/core/TraktorCollectionFile.h | Nothing | TraktorCollectionFileTests (478) |
| TraktorCollectionFile.mm | 285 | S | shared/plorg/core/TraktorCollectionFile.cpp + native file operations | POSIX, `copyfile` clone, F_FULLFSYNC, inode/birth time, `realpath`, `fchmod`, `futimens`, `opendir`. Moves (~130): `traktorVersion`, version order in `findCollections`, `endsWithEndTag`, the checks and order of `swapCollection`, backup rotation rule. Native ~155: stamp, clone, flush, rename, folder listing | TraktorCollectionFileTests |
| TraktorNml.h | 121 | P | shared/plorg/core/TraktorNml.h | Nothing; add an injected XML check to `verifyEdit` | TraktorNmlTests (811) |
| TraktorNml.mm | 1,479 | S | shared/plorg/core/TraktorNml.cpp + native part | Moves ~1,415: scanner, parser, editor, verifier, `isValidXML` piece splitting. Native ~65: `NmlBytes::readFile` (POSIX), `acceptedByXMLParser` (NSXMLParser), `newPlaylistUUID` (`uuid_generate_random`) | TraktorNmlTests |
| TraktorPathMap.h | 87 | P | shared/plorg/core/TraktorPathMap.h | Nothing | TraktorPathMapTests (273) |
| TraktorPathMap.mm | 325 | M | shared/plorg/core/TraktorPathMap.cpp | ~35 lines of CoreFoundation in `copyMutable`, `takeUTF8`, `nfc`, `foldPath`. Windows also needs new path rules, see below | TraktorPathMapTests |
| TraktorSync.h | 164 | P | shared/plorg/core/TraktorSync.h | Nothing | TraktorSyncTests (546) |
| TraktorSync.mm | 612 | M | shared/plorg/core/TraktorSync.cpp | NSString UTF-8 check in `isWritable` (use the one in TraktorNml), JSON in `rulesFromJSON`/`rulesToJSON`. `isTraktorExecutable` (~15) knows app bundles: native | TraktorSyncTests |
| TreeNode.h | 62 | M | shared/plorg/core/TreeNode.h; facade stays | NSObject used by identity in the outline view | TreeNodeFormatTests (203), TreeOpsTests |
| TreeNode.mm | 269 | M | shared/plorg/core/TreeNode.cpp | Same; NSDictionary import | TreeNodeFormatTests |
| TreeModel.h | 88 | S | core TreeModel.h, fb2k TreeModelHost.h, facade stays | Singleton, notifications | None |
| TreeModel.mm | 754 | S | shared/plorg/core/TreeModel.cpp; shared/plorg/fb2k/TreeModelHost.cpp; facade stays | See "Hidden logic". ~440 core, ~190 fb2k, ~125 native | None |
| ConfigHelper.h | 183 | S | core PlorgSettings.h (~75: keys, defaults); fb2k PlorgConfig.h (~75: get/set, `mirrorEnabled`); native ~33 (tree file path, load, save) | NSString in the string getters, hard-coded profile path | None |
| VolumeSyncService.h | 112 | N | stays | Service for mac-volume bookmarks | None |
| VolumeSyncService.mm | 1,562 | N | stays | macOS bookmarks, `/Volumes`, DiskArbitration, foobar2000's Mac sqlite files, a `/bin/sh` migrator, app relaunch, alerts. The planning part is already in PlorgVolumeSyncLogic | `Scripts/tests/test_migrator.sh` renders the shell script from this file's text |

No file is F as a whole: the SDK calls sit inside mixed files.

## Hidden logic

### TreeModel.mm

Every decision here reaches foobar2000 through a few calls. A host interface makes the whole file testable:

```cpp
struct PlaylistHost {                     // implemented once in fb2k/
    virtual size_t count() = 0;
    virtual std::string name(size_t index) = 0;
    virtual std::optional<size_t> find(std::string_view name) = 0;
    virtual bool rename(size_t index, std::string_view name) = 0;   // sets ownRenameInProgress
};
```

Also injected: encoding setting, "repair done" flag, load/save of the text, log line, change event.

| Methods | Lines | Goes to |
|---|---:|---|
| `addRootNode`, `insertRootNode`, `removeRootNode`, `moveNode` (index clamping, change event) | 65 | core |
| `encodedFoobarNameForNode`, `foobarNameForNode`, `findPlaylistForFoobarName` | 45 | core |
| `migrateNodeToEncoded`, `migrateNodeFromEncoded`, `makeUniquePlaylistName`, `repairCorruptedNamesInNodes` | 130 | core over PlaylistHost |
| `countPathEncodingCollisions`, `collectLeafNames` | 27 | core |
| `handlePlaylistCreated`, `addPlaylistFromFoobarName`, `handlePlaylistRenamed`, `handlePlaylistDeleted` | 95 | core |
| `cleanupEncodedNamesInTree`, `collectMisplacedNodes` | 80 | core |
| Sync loop, default tree, load order (file, old config YAML, old config JSON, default) | the rest | core decision, fb2k calls |
| `OwnRenameScope`, `renameFoobarPlaylistAtIndex`, console lines, exception guards | | fb2k |
| `shared`, NSNotification, `dispatch_async` | | Mac facade; Windows observer list |

### MirrorStatusService.mm

A state machine with no test. Move to a `MirrorController` that takes events (settings, mount found or lost, disk event, scan finished with its generation, timer) and returns commands (start scan, start/stop timer, publish, save name):

- `settingsChanged`: which change drops the connection, which only the index, which clears the error.
- `diskEvent` and `setMountPath`: match by volume id, else by device name; same mount is a no-op.
- `requestScan`, `startScan`, `scanFinished`: one running scan plus one pending; each scan reads the link target again first; results of an older generation are dropped; a failed rescan keeps the old index. Without an index a failure publishes ScanFailed, which stays during retries.
- `publish`: the order Off, NotConnected, Ready, ScanFailed, Indexing.
- `statusText`: choice of sentence. The platform supplies the formatted count and time.
- `samePrefixes`, `rebuildPrefixes` (link target injected), `featureUsable`.

### Others

- `VolumeSyncService.mm`: `applyRemapping` grouping, backup pruning, self-heal retry rules are portable in form but useless on Windows. Leave them.
- `TraktorCollectionFile.mm` `swapCollection`: the safety order (check, back up, write temp, flush, check again, rename) is the valuable part. Keep it once, over a small `FileOps` interface.

## Behaviour that must not change

Items marked * were checked with Foundation on this Mac (macOS 27.3) through osascript. The rest comes from reading the code.

### Text

- **Path fold keys are stored.** `foldPath` (NFD, `CFStringFold` case-insensitive without locale, NFC) produces the shared ids in `baseHub`, `baseRemote` and `approvedRemovals` of `plorg_links.json`. If the replacement folds one character differently, an old base no longer matches a newly resolved track. `keyForRelativePath` uses the same fold but its hashes live only in memory.
- **Apple's fold is not Unicode CaseFolding.txt.** * Cherokee U+13A0 folds to U+AB70 (Unicode does the opposite). U+1C80 stays as it is. U+0130 becomes `i` + U+0307. Sharp s becomes `ss`, the fi ligature `fi`, final sigma a normal sigma. A generated table must come from Apple's results, or the Mac must keep calling CoreFoundation behind the shared function.
- **LocalTrackIndex folds more.** * Diacritics and width too: U+0439 becomes U+0438 and halfwidth katakana becomes fullwidth, but o-slash, l-stroke, d-stroke, precomposed U+30AC and Devanagari nukta stay. "Remove all combining marks" is wrong.
- **ASCII fast paths** skip normalization, and invalid UTF-8 falls back to raw bytes with ASCII lower case. Keep both.
- **Names compare literally** in the tree (`isEqualToString:`): NFC and NFD names are different playlists. * Do not normalize tree names.
- **Search and split differ in Foundation.** * `containsString:` treats NFC and NFD as equal and does not match inside a combining sequence; `componentsSeparatedByString:` split ` » ` even with a combining mark after it, while `containsString:` said there was no separator. Replacing a guillemet or quote followed by a combining mark does nothing, so it is not escaped. Byte operations differ from this only for a separator, guillemet, quote or backslash followed by a combining mark. Recommendation: accept the byte behaviour, list it as a deliberate change, add a fixture.
- **UTF-16 indexing** in TreeNode's `$if()` parser only stops at ASCII characters, so UTF-8 byte offsets give the same text. The same holds for the YAML and fplite parsers.
- **White space sets.** * Lines split at LF, VT, FF, CR, U+0085, U+2028 and U+2029. Trimming takes tab and Unicode spaces including U+00A0, U+200B and U+3000. A playlist name with one of those line characters breaks its YAML line today.
- **Sorting.** The slice sorts with `compare:` only in volume sync (paths, backup folder names). No locale collation here.

### Tree and names

- Separator ` » ` (U+00BB with spaces). Escape doubles the guillemet; empty components are skipped when encoding but kept when splitting.
- `%node_name%`, `%is_folder%`, `%count%` are replaced before `$if()` is evaluated, so quotes, commas or parentheses in a playlist name influence the condition. At most 10 `$if()` passes; a malformed one is left as text and uses up a pass; a nested condition gets its own 10. Any non-empty condition is true, also `0`. An empty format returns `name`, not `displayName`.
- There are two `findPlaylistForFoobarName`. TreeModel's takes the first leaf anywhere for a one-part name and never tries the whole string. PlorgTreeOps prefers a root leaf and then falls back to the whole string. Keep both until someone decides.
- `findPlaylistForComponents` and `findFolderForComponents` change the tree: they fold duplicate sibling folders into the first one and leave the others empty.
- `handlePlaylistCreated` neither saves nor posts a change. Sync, rename and delete do.
- `migrateNodeFromEncoded` renames a node on a name collision without saving or posting; the preferences page calls `saveToConfig` afterwards.
- TreeModel's lookup alone never tries the whole string, but sync and `handlePlaylistCreated` then try `findPlaylistWithName` with it. Move both steps together.
- A name containing ` » ` is decoded into folders even with path encoding off.
- `followRenameFrom` removes the renamed node from the tree when another node already stands for the new name.
- `displayName` cuts at the last separator only for a playlist inside a folder, and does not undouble guillemets.
- `cleanupEncodedNamesInTree` drops a misplaced node when the right one exists.
- `moveNode` applies the index after removal and has no guard against moving a folder into itself; the controller's drop code checks that. With a playlist as the new parent the node is removed and then not inserted, so it is lost.
- Change events arrive later on the main queue, never inside the call. `fb2k::inMainThread` is the shared candidate; its order against other `dispatch_async` blocks needs a check on Mac.
- Exception guards differ: the migrations and the repair use `@catch (...)`, which also stops C++ exceptions from the SDK. Sync, load, save and the default tree catch only `NSException`, so a C++ exception passes through.
- The tree is main thread only. `migrationGeneration` cancels callbacks queued before a batch rename.

### Stored data

- `foo_plorg.yaml`: comment line, `node_format`, blank line, `tree:`; root items at indent 1, each level 2 more; `expanded: true` only when open; `items:` only when there are children; `tree: []` when empty. LF line ends. Byte-identical output is the test.
- The two YAML readers differ slightly: `parseConfigYaml` takes only exact `items:` and pops folders after reading a node; `parseNodeList` pops first. This matters for hand-edited files.
- A file without any node counts as "not loaded": the old config value is tried, then the default tree is built from foobar2000's playlists and saved. An unreadable file therefore gets overwritten.
- A UTF-8 BOM at the start of `foo_plorg.yaml` is dropped on reading *. A C++ reader must do that itself.
- The old JSON config is accepted even without nodes: it gives an empty tree, not the default one.
- `plorg_volume_uuids.json` also has a fixed path under `~/Library/foobar2000-v2`. Its `__auto_sync_enabled` key is read at startup, so the file is not only diagnostic.
- The Mac path is fixed: `~/Library/foobar2000-v2/foo_plorg.yaml`, whatever the profile. `plorg_links.json` uses the real profile. Moving the tree to `core_api::pathInProfile` changes behaviour for Mac profiles elsewhere.
- configStore: prefix `foo_plorg.`; booleans are ints 0/1; an empty string reads as the default. `mirror_enabled` absent means "on when an SSD is saved". `node_format` is stored in both configStore and the YAML; the preferences read the first, the tree the second. `tree_structure` and `repair_corrupted_names_v1_done` are used without constants.
- `plorg_links.json`: missing fields keep defaults, but `linkId`, `kind`, `hubGuid`, `baseHub`, `baseRemote` are required; a wrong type marks the file damaged and moves it to `.bad`, `.bad2`; unknown fields of the document and of each link are kept, those of matches are not; JSON `null` is a wrong type, not a missing field; a file that cannot be read counts as damaged but stays in place; saving reads the file on disk again and refuses to replace a damaged one; another profile's file is never touched; slashes are not escaped. Key order is not fixed today, so sorted keys are allowed.
- NSNumber: booleans are accepted as numbers and numbers as booleans; 1.9 reads as 1 *; 1e30 clamps to INT64_MAX *; 12345678901234567890 wraps to a negative number *.
- NSJSONSerialization *: accepts a trailing comma and a UTF-8 BOM, keeps the first of duplicate keys, refuses leading zeros, NaN, raw tabs in strings and lone surrogates. A stricter parser would call such a hand-edited links file damaged.
- `remoteStamp` holds `dev:ino:size:mtimeNs:birthNs`; `skipped` holds the FNV-1a fingerprint as 16 hex digits.
- Error texts from strerror and the JSON parser reach the user and will differ per platform.

### Traktor collection

- Edits are splices: every byte outside them stays. `verifyEdit` parses again and asks a second, independent XML parser. Do not drop that check on either platform; a missing checker must refuse the write.
- NML version 20 only; depth limit 200; 2 GB limit; the file goes to NSXMLParser in 4 MB pieces because of its memory use.
- `>` is written raw; LF, CR and tab as `&#xA;`, `&#xD;`, `&#x9;`.
- Volume names compare NFC but case-sensitive; folders compare folded; aliases byte for byte.
- Reading fails when the size or date changes during the read.
- Swap: free space must be three times the larger of the old and new file; Traktor closed, stamp and space are checked before anything is written and again right before the rename; a symlink is followed and its target replaced; the old file's permissions are kept; the temp file is created exclusively and removed on any failure.
- Backup: `.bak` moves to `.bak2` only when `.bak2` is missing or more than a day old. The backup's date is set to the time of the backup, because the rotation goes by it.
- The returned stamp is taken from the open temp file before the rename, on purpose: a change right after the swap is then noticed.

### Mirror and threads

- `%plorg_mirror_status%` reads the snapshot from any thread. The mutex guards only the pointer copy, the old snapshot is released outside it, and the holder is never destroyed because fields may be read during shutdown. The text facility must therefore be thread-safe and fast.
- `stop` sets a cancel flag and does not wait for the walk.
- The walk is all or nothing: one unreadable folder fails it. A file that is listed but cannot be examined still counts. Links are not followed, other disks not entered. The volume is checked by id before and after.
- The share prefix compares NFC but case-sensitive; only the part below it is folded.
- The field texts ("on SSD", "not on SSD", "SSD not connected", "SSD indexing") can be used in users' formatting. Keep them exactly.
- Collection parsing and saving the links file run on background queues, so the JSON, XML and file facilities must work off the main thread.

### Volume sync

- When ported to ordered maps, "first live UUID" becomes predictable; today it follows dictionary order.
- `test_migrator.sh` finds the script in `VolumeSyncService.mm` by exact source text and counts its format arguments. Do not move or reformat it.

## Dependencies on other components

- Nothing outside plorg includes a file of this slice, and the slice includes nothing from `shared/`. `MirrorStatusService.mm` includes `../Integration/MirrorSelfTest.h` (temporary hooks), a dependency from Core up to Integration; remove it before moving the controller.
- Inside plorg: the outline controller, preferences, review window, Strawberry import, playlist roles, callbacks, LinkService and TraktorRemote use these headers. TreeNode and TreeModel have the most callers.
- `shared/jl_link_paths_core.h` holds a copy of MirrorIndex's `lexicalAbsolute`, `normalizeFolderSetting`, `resolveLinkTarget`, `pathIsAtOrBelow`, `isNetworkFsType` and NFC code. One common path module should serve both; SimPlaylist uses the shared header, so test it too.
- Tidal's `TrackMatcher` states the same matching rules as LocalTrackIndex. Its fold and ISRC code should come from the same facility.
- SimPlaylist (`SearchFold`, `TrackPathKey`) and Intake (`IntakePath`, `IntakeTargetPath`, others) also normalize or fold. Agree on the text facility before converting any of them.
- `shared/jl_playlist_kinds.h` is already pure C++ and is written from plorg's Integration folder.

## Facilities needed

1. **Text:** UTF-8 validation, NFC, NFD, Apple-compatible case fold, the diacritic and width fold, Foundation's white-space and newline sets, literal replace and split. UTF-8 `std::string` throughout.
2. **JSON** document that keeps unknown members, distinguishes bool, integer and double, and has the reading rules above.
3. **Files:** read whole file, replace atomically with flush, move aside, stamp, free space, list folder, create folders, exclusive create, copy or clone, keep permissions, set the date, resolve links, home folder. Interface in core, one implementation per platform.
4. **Lexical paths**, shared with `jl_link_paths_core.h`, plus Windows drive and UNC forms.
5. **Hash:** FNV-1a 64 (three copies in this slice: MirrorIndex, LinkPolicy, TraktorNml).
6. **Settings:** typed keys and defaults in core, configStore access in fb2k.
7. **Main-thread dispatch and observers** in place of NSNotification.
8. **Random 128-bit id** as 32 lowercase hex digits.
9. **Second XML parser**, injected.
10. **Log sink** and a clock.
11. **Background work:** serial queue, cancel flag, repeating timer, result back on the main thread; an atomically swapped shared snapshot.
12. **Localized number and short time** for the mirror status line, supplied by the platform.

## What the Windows version must supply natively

- Tree file and links file in the foobar2000 profile, written atomically. UTF-8 paths converted to UTF-16 at the boundary.
- Collection swap: exclusive temp file, `FlushFileBuffers`, replace, backup copy. Prefer `MoveFileExW` with replace and write-through over `ReplaceFileW`, which keeps the old file's creation time. NTFS name tunnelling can also carry over a creation time, so take creation time out of the Windows stamp. Reading the stamp after the rename instead would lose the check described under Traktor collection.
- Traktor process detection, Documents folder lookup, XmlLite as the second parser.
- **Traktor paths.** The path map assumes absolute POSIX paths, a `/Volumes` folder and volume names such as "Macintosh HD". Windows needs drive letters and UNC, and `parseHubNative` needs foobar2000's Windows `file://` form. `toTraktor` writes the volume name as VOLUMEID; Traktor on Windows probably stores something else there. Check both against a real Windows collection before designing this.
- Mirror SSD, if wanted: volume identity, arrival and removal messages, folder walk without following reparse points. A disk UUID saved on Mac has no meaning on Windows. The feature serves the Mac share-link setup, so ask whether it belongs in the first Windows version.
- Not needed: VolumeSyncService, PlorgVolumeSyncLogic, the metadb migrator, the corrupted-name repair, the JSON and configStore tree migrations.
- Tree view, notifications to panels, preferences.

## Suggested order

Each step ends with the Mac build and all tests passing. Common to all: `run_tests.sh` names every source file and compiles as Objective-C++17, so change it with each rename; also compile core files once as plain C++20 without the prefix header, which otherwise hides missing includes by pulling in Cocoa and the SDK. The project generator already takes `.cpp` in `src/Core` but only there; a shared folder needs a new source group.

1. **LinkPlanner and LinkPolicy to `.cpp`.** Their tests need no Foundation. Proves the shared folder, generator and test runner.
2. **Text facility with fixtures.** Record Apple's NFC, NFD and both folds for every code point plus sequences, before any caller changes. Mac may keep CoreFoundation behind the interface at first.
3. **LocalTrackIndex, TraktorPathMap, pure half of MirrorIndex** onto the text facility. Merge the path helpers with `jl_link_paths_core.h`.
4. **TraktorNml:** move the native 65 lines out, inject the XML check. Compare output bytes on the existing random-edit tests.
5. **JSON facility, then TraktorSync rules and LinkStore.** Fixtures: files written by the current version, unknown fields, wrong types, the NSNumber cases. Load an existing `plorg_links.json` and check that nothing becomes pending.
6. **File interface, then TraktorCollectionFile.** Failure at every step must leave the old collection in place.
7. **Settings keys and configStore access.** NSString wrappers stay for the UI.
8. **PathCodec, TreeNode, TreeOps, YAML together.** C++ nodes with shared ownership of children and weak parent. Keep the Objective-C TreeNode as a facade with exactly one object per node, because the outline view compares items by identity. Run old and new code side by side in a test on random trees and compare YAML bytes.
9. **TreeModel over PlaylistHost.** Write tests with a fake host against the current behaviour first; there are none now.
10. **MirrorController.** Tests from event sequences first. Remove the temporary self-test hooks separately.
11. **PlorgVolumeSyncLogic**, only if wanted.

## Found on the way, not changed

- No callers in `src`: `discoverShareInfo` and `scanForStaleUUIDsInDirectory` (about 100 lines, and with them `shareNameFromMountSource`), `handlePlaylistDeleted`, `findFolderAtPath`, `mergeNodes`, `toDictionary`, `kExpandedFolders`. Removing them first saves conversion work; `mergeNodes`, `toDictionary` and `shareNameFromMountSource` are used by tests, which would go too.
- `VolumeSyncService.h` says self-heal is on by default; `ConfigHelper.h` has it off.
- `MirrorStatusService.mm` still contains blocks marked "temporary, revert before merge".
- An unreadable or empty `foo_plorg.yaml` is replaced by a flat default tree without a backup.

## Not verified

No compile check of the P files was run here; the claim rests on their includes and code. Windows Traktor field values, foobar2000's Windows path form and `fb2k::inMainThread` ordering come from general knowledge or headers and need a test.
