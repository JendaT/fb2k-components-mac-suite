# Playlist Organizer: Integration and UI

Slice: `extensions/foo_jl_plorg_mac/src/Integration` and `src/UI`. `src/Core` is mapped separately.

15090 lines in 41 files: about 4560 core, 1440 fb2k, 9090 platform. Files per class: P 1, M 1, S 21, F 2, N 16.

Line counts per file are exact. The core / fb2k / platform split is an estimate from reading the source; nothing was built or moved. "Platform" includes temporary self-test code that should not be ported.

Classes: P plain C++ already, M mechanical conversion, S split needed, F SDK layer usable on both, N native only. Only one small header is M: almost everything with Foundation types also mixes in AppKit, SDK or dispatch.

Target names are a proposal: `shared/plorg/core` (std only), `shared/plorg/fb2k` (SDK, both platforms), tests in `shared/plorg/tests`. The Mac component stays where it is.

## Files

Line numbers in the "blocks" column refer to the file in that row. The split column is core / fb2k / platform.

| File | Lines | Class | Split | Target | What moves, what blocks it | Tests |
|---|---|---|---|---|---|---|
| `Integration/ComponentInfo.h` | 20 | P | 20 / 0 / 0 | stays (Mac layout names); Windows gets its own | Macros only. `shared/component_info.h` imports Foundation only under `__OBJC__`, so it compiles on Windows as it is. | none |
| `Integration/LinkTypes.h` | 248 | S | 170 / 50 / 28 | `shared/plorg/core/LinkModel.h`, `shared/plorg/fb2k/LinkRemote.h` | Core: the UI value classes (`PlorgLinkInfo`, `PlorgRemoteNode`, `PlorgLinkRow`, `PlorgLinkPreview`, `PlorgLinkReview`, `PlorgLinkChoice`, `PlorgLinkResult`) become structs; `LinkRead`, `LinkWrite`, `LinkWritten` are std already. F: `LinkReadRequest`, `LinkReadJob` (hold `metadb_handle_list`). Blocks: ObjC classes, the `PlorgLinkRemote` protocol, blocks, `id session`. | none |
| `Integration/LinkService.h` | 129 | S | 60 / 0 / 69 | `shared/plorg/core/LinkEngine.h`; ObjC facade stays | The list of operations becomes the engine interface. Blocks: NSString, block completions. | none |
| `Integration/LinkService.mm` | 1681 | S | 950 / 330 / 401 | `shared/plorg/core/LinkEngine.cpp`, `shared/plorg/core/LinkText.cpp`, `shared/plorg/fb2k/LinkHost.cpp` | See "LinkService split" below. Blocks: dispatch timers and queues, NSNotificationCenter, `NSProcessInfo.systemUptime`, NSUUID, SDK calls in the middle of decisions, `TreeModel` / `TreeNode` / `PlorgTreeOps` (`newPlaylistNamed:`, 1505-1532), the configStore write of `jl.playlist.kinds` (61-71). | indirect: LinkPlanner, LinkPolicy, LinkStore tests cover what it calls; the service itself has none |
| `Integration/Main.mm` | 108 | N | 0 / 0 / 108 | stays | Registers the AppKit view and preferences page, About box. Windows has other base classes (`ui_element`, `preferences_page_v3`). | none |
| `Integration/MirrorSelfTest.h` | 22 | N | 0 / 0 / 22 | none | Temporary, marked "revert before merge". Do not port. | none |
| `Integration/MirrorSelfTest.mm` | 148 | N | 0 / 0 / 148 | none | Same. | none |
| `Integration/MirrorStatusField.h` | 15 | F | 0 / 15 / 0 | `shared/plorg/fb2k/MirrorStatusField.h` | Nothing. | none |
| `Integration/MirrorStatusField.mm` | 223 | S | 30 / 130 / 63 | `shared/plorg/core/RefreshCoalescer.h`, `shared/plorg/fb2k/MirrorStatusField.cpp` | Core: running / pending / scheduled state (74-76, 101-180). F: field provider, `collectHandles`, the changed-tracks pass, initquit. Blocks: dispatch, CFAbsoluteTime, `PlorgMirrorStatusService`. The rest is temporary self-test code. | indirect: MirrorIndexTests |
| `Integration/PlaylistCallbacks.h` | 13 | F | 0 / 13 / 0 | `shared/plorg/fb2k/PlaylistCallbacks.h` | Nothing. | none |
| `Integration/PlaylistCallbacks.mm` | 303 | S | 40 / 240 / 23 | `shared/plorg/core/PlaylistNames.h`, `shared/plorg/fb2k/PlaylistCallbacks.cpp` | Core: GUID to name cache and the rename-follow decision (24-68, 193-232). F: both static callbacks, initquit order. Blocks: `dispatch_async`, NSNotificationCenter, `TreeModel`, `@try` / `@catch`. `on_init` also starts the review window controller (UI), the link service, the roles and the temporary Traktor self-test. | indirect: TreeOpsTests (`followRenameFrom`) |
| `Integration/PlorgLinkPaths.h` | 27 | M | 0 / 27 / 0 | `shared/plorg/fb2k/LinkPaths.h` | NSArray of NSString in the signature becomes a vector of strings. | none |
| `Integration/PlorgLinkPaths.mm` | 65 | S | 0 / 40 / 25 | `shared/plorg/fb2k/LinkPaths.cpp`; mount observer stays | Translation loop. Blocks: `shared/jl_link_paths.h` (Foundation, dispatch), AppKit import, `dispatch_once`, NSWorkspace mount notifications (about 25 lines, native). | indirect: LinkPathsCoreTests, LinkPathsHeaderCheck |
| `Integration/PlorgPlaylistRoles.h` | 41 | S | 10 / 31 / 0 | `shared/plorg/core/RolePlacement.h`, `shared/plorg/fb2k/PlaylistRoles.h` | NS_ENUM, NSDictionary. | none |
| `Integration/PlorgPlaylistRoles.mm` | 144 | S | 50 / 94 / 0 | `shared/plorg/core/RolePlacement.cpp`, `shared/plorg/fb2k/PlaylistRoles.cpp` | Core: the plan in `PlorgPlaceRolePlaylists` (49-117). F: owners from configStore, change watchers. Blocks: `TreeModel`, NSDictionary, main-queue hop. | none |
| `Integration/TraktorRemote.h` | 33 | N | 0 / 0 / 33 | stays as facade | ObjC interface over the ported remote. | none |
| `Integration/TraktorRemote.mm` | 977 | S | 480 / 120 / 377 | `shared/plorg/core/TraktorReader.cpp`, `shared/plorg/core/TraktorTree.cpp`, `shared/plorg/fb2k/TraktorTracks.cpp` | See "TraktorRemote split" below. Blocks: POSIX and Foundation file access, NFC/NFD, number and date formatting, queues. | indirect: TraktorSync, TraktorNml, TraktorPathMap, TraktorCollectionFile, LocalTrackIndex tests |
| `Integration/TraktorSelfTest.mm` | 360 | N | 0 / 0 / 360 | none | Temporary live check started by a trigger file. Do not port. Its scenarios are a good list of cases for tests of the link engine. | none |
| `Integration/TraktorWatcher.h` | 37 | N | 0 / 0 / 37 | stays | ObjC interface. | none |
| `Integration/TraktorWatcher.mm` | 135 | S | 30 / 0 / 105 | `shared/plorg/core/TraktorWatchPolicy.h` | Core: the check policy in `checkSoon` / `check` (113-135). Native: sysctl, libproc, NSWorkspace. | indirect: `isTraktorExecutable` in TraktorSyncTests |
| `Integration/VolumeSyncStartup.mm` | 69 | N | 0 / 0 / 69 | stays | Repairs `mac-volume://` UUIDs, a macOS-only problem. | indirect: VolumeSyncLogicTests |
| `UI/LinkFoldersController.h` | 22 | N | 0 / 0 / 22 | stays | AppKit. | none |
| `UI/LinkFoldersController.mm` | 377 | S | 60 / 0 / 317 | `shared/plorg/core/FolderRuleEditor.h` | Core: row list, add, remove and next selection, text changes, the checks in `save:` (215-304). Blocks: tilde handling, `PlorgMirrorStatusService` volume list. | none |
| `UI/LinkPickerController.h` | 33 | N | 0 / 0 / 33 | stays | AppKit. | none |
| `UI/LinkPickerController.mm` | 762 | S | 200 / 0 / 562 | `shared/plorg/core/LinkPickerModel.cpp` | Core: item tree and search (30-61), building from the remote tree (370-412), button states (489-498), target folder (515-519), add (524-554), pick and import decisions (612-680), notes and tooltips (737-755). Blocks: NSString search, number format; `isDead` calls the SDK (362-368). | none |
| `UI/LinkReviewController.h` | 26 | N | 0 / 0 / 26 | stays | AppKit. | none |
| `UI/LinkReviewController.mm` | 831 | S | 230 / 0 / 601 | `shared/plorg/core/LinkReviewModel.cpp` | Core: `PlorgReviewItem` (87-147), merging new reviews into the list (492-525), `whyNothing` (540), button states (570), what the details show (592-631), skip, update, updated (654-727), icon and text choice per row (754-826). Blocks: `PlorgLinkService`, ObjC models. | none |
| `UI/OrganizerPreferencesController.h` | 14 | N | 0 / 0 / 14 | stays | AppKit. | none |
| `UI/OrganizerPreferencesController.mm` | 1183 | S | 230 / 0 / 953 | `shared/plorg/core/Settings.h`, `shared/plorg/core/MirrorSettingsModel.cpp`, `shared/plorg/core/PrefsLayout.h` | Core: keys, defaults and the reset set (614-723), column layout from measured heights (542-610), SSD popup entries (807-844), refusals (897-911, 1019-1034, 1077-1094, 1135-1151), folder relative to the SSD (986-1009). Blocks: AppKit controls hold the state; `ConfigHelper.h` returns NSString. | none |
| `UI/PathMappingWindowController.h` | 33 | N | 0 / 0 / 33 | stays | AppKit. | none |
| `UI/PathMappingWindowController.mm` | 441 | S | 60 / 0 / 381 | `shared/plorg/core/import/DriveScan.cpp` | Core: `scanFpliteFile` key and suggestion rules (279-336), `doImport` map (415-425). Blocks: percent decoding, the view is updated from inside the scan. | none |
| `UI/PlaylistOrganizerController.h` | 31 | N | 0 / 0 / 31 | stays | AppKit. | none |
| `UI/PlaylistOrganizerController.mm` | 4286 | S | 1400 / 350 / 2536 | several, see "PlaylistOrganizerController split" | Blocks: every operation mixes tree, SDK, dialogs and view; `TreeNode` / `TreeModel` are ObjC; sqlite3; pasteboard. | indirect: TreeOps, TreeYamlCodec, TreeNodeFormat, PathCodec tests; the parsers, drag rules and corruption check have none |
| `UI/PlorgNameCellView.h` | 32 | N | 0 / 0 / 32 | stays | AppKit. | none |
| `UI/PlorgNameCellView.mm` | 94 | S | 30 / 0 / 64 | `shared/plorg/core/NameBadge.h` | Core: which badge, tooltip and tint kind (27-77). A link wins over a role. Symbol names stay native. | none |
| `UI/PlorgOutlineView.h` | 24 | N | 0 / 0 / 24 | stays | AppKit. | none |
| `UI/PlorgOutlineView.mm` | 46 | N | 0 / 0 / 46 | stays | Forwards AppKit drag events; must not call super. | none |
| `UI/StrawberryImportPreviewController.h` | 49 | S | 20 / 0 / 29 | `shared/plorg/core/import/StrawberryModel.h` | The two model classes. | none |
| `UI/StrawberryImportPreviewController.mm` | 619 | S | 170 / 0 / 449 | `shared/plorg/core/import/StrawberryModel.cpp`, `shared/plorg/core/import/StrawberryDb.cpp` | Core: selection tree (44-86), SQL and row rules (254-329), folder paths (357-390), status text (346-351, 392-417). Blocks: sqlite3 on Windows, percent decoding; existing names come from the SDK in the same method (237-247). | none |
| `UI/UUIDRemappingWindowController.h` | 91 | S | 20 / 0 / 71 | `shared/plorg/core/VolumeUuidScan.h` | `VolumeUUIDEntry`. | none |
| `UI/UUIDRemappingWindowController.mm` | 1298 | S | 300 / 0 / 998 | `shared/plorg/core/VolumeUuidScan.cpp` | Core: scope filter (376), names from index.txt (660-697), active / orphaned classification, sort and texts (752-913), accumulation (920-954), Apply rule (958), file selection (988-1001), backup pruning (1150-1173). Mac-only feature: Windows does not need it, so do it last. Native: DiskArbitration, volume URLs. | indirect: VolumeSyncLogicTests (line parser, remap) |

## The three large splits

### PlaylistOrganizerController.mm (4286 lines)

| Lines | What | Target |
|---|---|---|
| 70-176 | Tree line geometry: input is indent, text x, row height and the "last child" flag per ancestor; output is a list of segments | core `TreeLines.h` |
| 181-256 | Import statistics and their summary text (top 10 missing) | core `import/ImportStats.h` |
| 272-459, 2055-2154 | Adding files, three ways that must stay different (see "Imports" below); dropped track lists and Finder files | fb2k `AddLocations.cpp` |
| 461-481, 1158-1258 | Unique names, where a new folder or playlist goes | core `TreeCommands.cpp` |
| 564-574, 1674-1690 | Leaf name, formatted name | core, next to the ported `TreeNode` |
| 761-785, 832-933 | Select the active playlist, which rows to redraw when the playing playlist, links or roles change | core `TreeViewState.h` |
| 948-1060 | Menu as a table: id, title, separator, when shown, when enabled | core `TreeMenu.h`; showing it is native |
| 1064-1102 | Link menu actions | native calls into the link engine |
| 1271-1454 | Delete plan and its question, sort | core `TreeCommands.cpp`; deleting the playlists is fb2k |
| 1795-1817, 1894-1906 | Selecting a row activates the playlist by name, unless the selection only follows foobar2000 | core guard in `TreeViewState.h`, fb2k call |
| 1692-1777, 3782-3842 | Item count guard, crash marker, known-bad list | core rules, fb2k call, file access injected |
| 1838-2298 | Drag rules: hover timer, accept / refuse, copy / move, internal move | core `TreeDrag.cpp`; pasteboard reading native |
| 2156-2232 | SimPlaylist rows into a playlist | fb2k `MoveTracks.cpp` |
| 2386-2491 | Rename commit, renaming playlists below a folder | core plan (list of old and new names), fb2k execution |
| 2534-2562, 2688-2746 | YAML merge target, folder path creation | core `TreeCommands.cpp` |
| 2612-2682 | Running the Strawberry import: tree nodes, playlists, tracks | core plan, fb2k execution |
| 2750-2763, 2930-2943 | Target folder for DeaDBeeF and Vox | core `TreeCommands.cpp` |
| 2778-2926 | DeaDBeeF config and DBPL parser | core `import/DeadbeefPlaylists.cpp` |
| 2955-3048 | Vox database | core `import/VoxDb.cpp`, needs SQLite |
| 3109-3165 | Finishing or cancelling the drive mapping | native; the pending state is core |
| 3176-3447 | Old Organizer tree from `theme.fth` | core `import/OldOrganizer.cpp` |
| 3449-3595 | `.fplite` lines to paths, drive mapping | core `import/FplitePaths.cpp` |
| 3597-3640 | "Add Missing foobar2000 Playlists" | core, over the ported `TreeModel` |
| 3672-3722 | Finding the `.fplite` file of the clicked playlist | core lookup in `index.txt` |
| 3844-4207 | Corruption check, backup, rewriting `index.txt` | core `PlaylistFileCheck.cpp` over an injected file interface |
| 4209-4286 | Dialog texts | core text, native dialog |

The rest is AppKit: view building, cells, panels, alerts, first responder handling. The `[plorg drop log]` blocks (38-54 and in the drag methods) are temporary and marked for removal. The two-argument `parseOldPlorgFromTheme:playlistsDir:` (3168-3174) has no caller. Neither has `formattedNameForNode:` (1674-1690), so `node_format` changes nothing on screen.

### LinkService.mm (1681 lines)

- **Core, `LinkEngine`**: on/off state (430-517), job queue and merging of queued runs (573-624), edit delay (628-669), following replaced items (671-680), link states and sentences (734-774), run and finish (780-914), plan input (916-929), the decision in `handle:` (931-1082), suggestions and notes (1091-1116), end of a write (1118-1150), the wanted list in `changePlaylist` (1156-1195), linking, relinking, unlinking, import (1262-1532), reviews and skipping (1536-1574).
- **Core, `LinkText`**: preview summary and removal warning (240-271), review rows (285-333).
- **fb2k, `LinkHost`**: playlist by GUID, tracks and natives, `whyNotUsable`, library ready, executing a list edit (1197-1225), tag loading (1227), creating a playlist, callbacks and library callback (1616-1681).
- **Platform**: timers, main-thread hop, notifications to views, ObjC facade.

The engine needs one injected host interface: read a playlist, apply an edit, create a playlist, monotonic clock, wall clock, new UUID, timer, "changed" event, and the remote (`whyNotWritable`, `readLinks`, `writeLinks`).

### TraktorRemote.mm (977 lines)

- **Core**: settings normalisation (58-76), reading the collection with cancel (141-164), tree building (475-494), folder aliases and suggested rules (525-566), most of `readJob` (613-801), TIDAL matching rules (804-839), the order of a write (872-975: prepare, verify, compare the stamp, swap with a backup, read back), state sentences (398-422), waiting for Traktor to finish saving (372-389).
- **fb2k**: `metaText`, `trackFacts` (202-224), native path of a location (226-253), loops over handles.
- **Platform**: disks and mounts (166-198), folder listing and link targets (103-131), file state in either spelling (80-101), number and date format, queues, mount notifications, the wait at quit (345-355), default collection path.

## Behaviour that must not change

**Strings**
- NSString lengths and indexes are UTF-16. The ones that matter here work on ASCII positions (colon at 36 in `index.txt`, drive letter at 1, `file://` at 7, 13-character short UUID), so byte indexes give the same result as long as the text before them is ASCII. Check that before slicing.
- `isEqualToString:` compares code units, so byte equality of valid UTF-8 matches it. Names are never normalized: NFC and NFD spellings stay different playlists.
- `rangeOfString:` and similar searches without a literal option can treat a letter plus combining mark as one unit. A byte search can then find a match that NSString does not. Needs a test on the Mac before the splitters are replaced.
- `newlineCharacterSet` also splits at VT, FF, CR, U+0085, U+2028 and U+2029. The `index.txt`, `.fplite` and mapping parsers depend on it.
- `whitespaceAndNewlineCharacterSet` includes Unicode spaces such as U+00A0. `isspace` does not match. The picker's search uses `whitespaceCharacterSet`, without newlines.
- `stringByRemovingPercentEncoding` returns nil for a bad sequence or invalid UTF-8. Strawberry import then skips the track and the drive scan finds no drive. `.fplite` import first repairs bare `%` signs (3477-3504) and keeps the path undecoded if that fails too. Vox goes through `[NSURL URLWithString:].path` and drops the track on nil. Four different outcomes; keep them apart.
- An undecodable UTF-8 file yields nil, so the whole file is skipped. `theme.fth` names fall back from UTF-8 to windows-1250 to Latin-1.
- Folder sort uses `localizedStandardCompare:` (numbers by value, user's locale). Picker search uses `localizedStandardContainsString:` (ignores case and accents). Names in the UUID window use `caseInsensitiveCompare:`. No std function does any of these.
- Counts in the picker, the status texts and the preferences use the user's thousands separator. Counts in the tree do not.
- NSSet and NSDictionary have no order. Rename order after a folder rename and ties for "fewest entries" in the UUID window are therefore undefined today; std containers would make them fixed, which is allowed. The same holds for network prefixes in the `.fplite` mapping (3537-3546: the first matching key wins, so with overlapping prefixes the result is random today) and the order of the corruption list and the known-bad file.

**Tree and names**
- Three naming schemes, all visible to users. Import from the old Organizer (`theme.fth`) only: `name [1]` to `name [100]`, then `name [unix time]`. New playlists in the tree use `New Playlist`, `New Playlist 1`. Every playlist imported from Traktor, linked or not, uses `name 2`, `name 3`. DeaDBeeF, Vox and Strawberry imports skip a name foobar2000 already has.
- Playlists are found by name, first match. Names are not unique in foobar2000, so a second playlist of the same name is never reached.
- Rename: trimmed, empty restores the old name, unchanged repairs a stale path prefix. An empty name leaves `editingNode` set.
- `migrationGeneration` goes up before a folder rename or an encoded move. The deferred rename callback compares it and skips its own work when it changed.
- Internal drag: nodes are looked up by path one after another, while earlier ones are already moved. When a folder and something inside it are dragged together, the inner item is no longer found and stays in its folder. A version with node IDs must drop descendants of dragged nodes explicitly, or it would pull them out.
- Drop on a folder inserts at 0; each further node goes one position later. A folder can't go into itself or below.
- Priority on hover: SimPlaylist rows, then entities or file URLs, then tree nodes. On drop: SimPlaylist rows, tree nodes, entities, file URLs.
- SimPlaylist rows: the drag shows Move, or Copy with Option, but the tracks are always only copied to the end (2156-2232). Nothing removes them from the source: not this component, and not SimPlaylist's `draggingSession:endedAtPoint:operation:`. Port as a copy; a real move is a separate decision.
- The row archive is a dictionary (`sourcePlaylist`, `indices`, `paths`), or a plain array from old versions. Only `indices` is read. The source is taken to be the active playlist at the first hover, because hovering for 1 second can change it. Indices out of range are ignored.
- Deleting a folder without its contents (1372-1384) moves the children to the end of the parent but does not rename their playlists in foobar2000. With path-encoded names the tree then looks for names that don't exist. Port as it is, with a test that records it; the fix is a separate decision.
- Sort works on a clicked folder, never on the root.
- Selection follows the active playlist, but not during a rename, drag or import, and following never activates a playlist (names can repeat).
- `isImporting` empties the outline while the tree changes, so the view holds no freed nodes.
- Start-up order: load the tree, repair names, build the name cache, review controller, link service, roles. The view then reveals the active playlist after 0.1 s, syncs with foobar2000 and places the roles after 0.5 s, and checks for corruption after 1 s. At quit: links stop, roles stop, tree is saved.
- Playlist callbacks: the old name must be read inside the rename callback, not later. A created playlist that is gone before the deferred block runs gets no row.
- The playing marker ignores the stop reasons "starting another" and "shutting down".
- Roles: a playlist is placed at the top once per GUID, Browser first and Now Playing after it. One already in a folder is recorded, not moved. One not in the tree yet is not recorded, so it is tried again.
- Mirror field: one `dispatch_refresh` for all changed handles, because SimPlaylist rebuilds on each call. Old and new values are each computed from one snapshot. `process_field` does no file access.
- "Reset to Defaults" switches path-encoded names off, although the default is on. Mirror SSD, Traktor and Adding files settings are left alone.
- Tree lines: from the third level on, the ancestor walk (143-147) starts at an item that was already advanced, so it checks the wrong ancestor: lines can be missing or drawn where none belongs. Port as it is, with a test that records it; fixing it is a visible change and a separate decision.

**Imports**
- Adding tracks has three forms. Drops append to the playlist found by name when loading ends, select the new tracks and use the user's incoming filter. DeaDBeeF, Vox and Strawberry insert at 0 of the playlist index taken at the start, without the filter; if playlists move meanwhile, the tracks can land in another one. `theme.fth` creates the handles directly and inserts at 0, keeping missing files as dead entries.
- DeaDBeeF and Vox create the playlist under its plain name even when it goes into a folder. With path-encoded names on (the default) the tree looks for the encoded name, so the row doesn't find its playlist. Strawberry creates the encoded name but checks for the plain one, so a repeated import into a folder isn't noticed. Record both in tests; the fix is a separate decision.
- Target: all four take the clicked row, else the selected one. DeaDBeeF and Vox use a playlist's parent folder; Strawberry and `theme.fth` accept only a folder, otherwise the root.
- `theme.fth`: a marker is at most 500 bytes and ends at CR, LF or the next `<`. Parsing stops when the first folder's name comes a second time, because the theme repeats the tree. Existing folders are reused only at the top level of the import. Playlist names are cut to the last part before the lookup in `index.txt`, so a path-encoded name there isn't found.
- DeaDBeeF: only paths starting with `/` are taken, so Windows would import nothing. Strawberry cuts 7 characters from `file://`, which leaves `/C:/...` for a Windows path. Both need Windows rules.

**Corruption check and UUID repair**
- While the crash marker file exists every playlist count is 0, until a corruption check deletes it. With `check_corrupted_on_startup` off that is only the check started by hand. The marker holds the playlist's name, not its UUID.
- Valid lines start with `mac-volume://`, `file://`, `http://` or `https://`. A playlist with `tidal://` lines is therefore reported as `invalid_format`.
- If a file's backup fails, the file is kept, but its line in `index.txt` and its tree node are removed anyway (4087-4193).
- The UUID scan is recursive (706-714), so `.fplite` files in the `backup_*` folders are counted and rewritten too. A failed copy to the backup is only logged, and that playlist is still rewritten (1119-1127).

**Links**
- Sentences shown to users are part of the behaviour, including `%zu` counts without separators.
- 30 seconds of quiet before an edited playlist is compared. Queued runs merge: any forced run forces, the strongest suggestion wins.
- The playlist is compared with what was read before anything is written; if it changed, nothing is done and the run repeats.
- A review whose outcome differs from what the user saw is refused and shown again. A new removal warning unticks the link. An item being updated keeps its old review.
- `metadb_handle` objects are released on the main thread only, and leaked after quit has begun.
- The link store is saved before Traktor's file is touched; if that save fails, the write is called off. `sessionRunning` in the store marks an unclean quit, after which the saved foobar2000 side is cut down to the tracks still in the playlist (`distrustHub`), so nothing lost in a crash is taken for a removal.
- One job at a time; the next starts on a later main-thread turn. Switching off raises a counter, and late completions with an older one are dropped. Nothing runs before the Media Library is ready.
- A store from another profile, or a damaged one, turns links off with a sentence. A damaged file is moved aside; another profile's file is left alone and never replaced.
- The review window doesn't become the key window when a suggestion opens it: Return would press Update.
- Traktor: if the process list can't be read, Traktor counts as running and nothing is written. After it quits, the file must keep the same stamp 5 times, 0.5 s apart (at most 120 tries), and look complete. The edit is verified, the stamp compared, a backup made, and the file read back. At quit foobar2000 waits up to 5 s for a running swap.
- Traktor: the parsed document can be 200 MB or more and is freed off the main thread. `_LOOPS` and `_RECORDINGS` at the root are hidden. Tracks with a subsong other than 0 are skipped in library matching. The TIDAL match cache is cleared when the library changes.
- Traktor tags: import date is Gregorian `y/m/d`, local, without zero padding. Several artists join with `; ` for matching and `, ` for writing.
- The home folder comes from `getpwuid`, not `NSHomeDirectory`.

**Stored data**
- configStore keys have the prefix `foo_plorg.`: `node_format`, `single_click_activate`, `double_click_play`, `auto_reveal_playing`, `show_icons`, `show_tree_lines`, `transparent_background`, `path_encoded_names`, `check_corrupted_on_startup`, `auto_volume_sync`, `auto_restart_after_volume_sync`, `volume_self_heal`, `mirror_enabled`, `mirror_volume_uuid`, `mirror_volume_name`, `mirror_subfolder`, `mirror_share_folder`, `traktor_enabled`, `traktor_collection`, `traktor_write`, `traktor_suggest`, `traktor_rules`, `roles_placed`, `link_paths.enabled`, `link_paths.sync`. Booleans are ints 0 / 1. An empty string reads as "not set" and gives the default. `expanded_folders` is declared in `ConfigHelper.h` but nothing uses it. `single_click_activate`, `double_click_play` and `auto_reveal_playing` are read and written only by the preferences page, so they have no effect. One more key has no prefix: `jl.playlist.kinds`, shared with SimPlaylist.
- `mirror_enabled` absent means "on when an SSD is saved".
- `roles_placed`: GUIDs separated by spaces.
- `foo_plorg.yaml` in the profile holds the tree; `plorg_links.json` holds the links, with states `ok` and `createPending` (`broken` appears only in a comment in `LinkStore.h`) and first sync `merge`, `remote`, `hub`.
- `index.txt` is `uuid:name` per line, written back with a BOM and `\n`, without empty lines or a final newline. Readers differ. The corruption check requires the colon at 36 and strips the BOM. The `theme.fth` import trims the line, takes the first colon, validates the UUID and strips the BOM. The per-playlist repair (3704-3719) and the UUID window (660-683) take the first colon and validate, but don't strip the BOM, so they miss the first line of a file that has one.
- Backup folders: `backup_corrupted_` and `backup_uuid_remap_` plus `yyyy-MM-dd_HHmmss`, local time, `en_US_POSIX`. Of the second kind the newest 5 are kept.
- Also in the profile: `plorg_crash_marker.txt`, `plorg_bad_playlists.txt` (one UUID per line) and the JSON mapping of the volume sync. Traktor backups are in `~/Library/Application Support/foo_jl_plorg/traktor`.
- `ConfigHelper.h`, the crash marker and the playlists folder hard-code `~/Library/foobar2000-v2`; `LinkService` uses `core_api::pathInProfile`. Shared code must use the profile path everywhere.
- Drag types `com.foobar2000.plorg.node` and `com.foobar2000.simplaylist.rows` are keyed archives. SimPlaylist reads and writes the second one.
- Layout names `Playlist Organizer`, `playlist_organizer`, `playlist-organizer`, `foo_plorg`, `foo_jl_plorg`, `jl_plorg` are stored in users' layouts.

## Dependencies on other components

- **Playlist Organizer Core**: `TreeNode`, `TreeModel`, `PlorgPathCodec`, `ConfigHelper.h` and `MirrorStatusService` are ObjC and used in almost every file here. Most of this slice can't move before they do. The link and Traktor headers have std interfaces already, but some of their `.mm` files use Foundation.
- **SimPlaylist**: the rows drag type; settings `jl.browsing.enabled` and the Browser / Now Playing owner keys, read through `shared/JLPlayRouterCore.h` (std only).
- **Playlist kinds**: `shared/jl_playlist_kinds.h` (std only), family `linked:` plus the kind. Marks stay at quit and are removed when linking is switched off.
- **Link paths**: `shared/jl_link_paths_core.h` is tested; `shared/jl_link_paths.h` needs Foundation and dispatch, and its settings are shared by several components. Port it once, not in this component.
- **Pasteboard**: `shared/jl_pasteboard.h` (AppKit). Windows needs an agreed clipboard format for the same data across all JL components.
- **TIDAL**: `tidal://` locations, and playlists below the `TIDAL` folder, which links refuse.
- **About and versions**: `shared/common_about.h`, `component_info.h`, `version.h`, `PreferencesCommon.h`.

## Facilities needed

1. UTF-8 helpers: Unicode trim, split at all Unicode newlines, BOM, strict decoding, percent decoding with a failure result, ASCII case.
2. NFC and NFD conversion.
3. Locale services by injection: natural compare, search without case and accents, compare without case, thousands separator.
4. windows-1250 and Latin-1 decoding.
5. JSON (link store, folder rules) and the YAML subset of the tree file.
6. Settings store interface with typed keys and defaults, over configStore. Includes change notifications (`configStore::addNotify`) that are released safely at quit.
7. File interface: read, atomic replace, list (flat and recursive), stat, copy, delete, create folders, symlink target, free space, profile path, home and Documents folder. A file's state is "there", "missing", "unknown" or "disk not connected".
8. Read-only SQLite for the Vox and Strawberry imports. The Windows toolchain in `cmake/` has none yet.
9. Timers, monotonic and wall clock, run-on-main, serial background queue, cancellation flag shared with a job, bounded wait at quit. `fb2k::inMainThread` covers run-on-main on both platforms.
10. A small observer list in place of NSNotificationCenter, UUID creation, GUID text.
11. Mounted volumes: path, name, identity, network flag, arrival and removal events.
12. Process watch: is Traktor running, since when, or "can't tell".
13. Unicode upper and lower case (drive letters and UUIDs need only ASCII).
14. Local date and time text: `yyyy-MM-dd_HHmmss` and `y/m/d`.
15. Path helpers: join, split, extension, expand and shorten `~`, Windows drive and network paths.
16. Drag data: a codec for what is now a keyed archive, and an agreed clipboard format on Windows.
17. Little-endian binary reading with bounds checks (DBPL).

Not needed: HTTP, image decoding.

## What the Windows version must supply natively

- `ui_element` panel and tree control: in-place edit, owner-drawn lines, badge, count column, keyboard, dark mode, DPI.
- OLE drag and drop for tree nodes, SimPlaylist rows, foobar2000's own track objects and Explorer files, with a hover timer. Ctrl is copy on Windows; Option has no equivalent. SimPlaylist rows are always copied today, see "Tree and names".
- Preferences page (`preferences_page_v3`), and windows for link review, link picker, folder rules, import mapping and Strawberry preview. `GetLocaleInfoEx`, `CompareStringEx` and `FindNLSStringEx` can stand in for the locale functions; equal results are not guaranteed.
- Traktor: process watch, collection below the user's Documents folder, drive letters in place of `/Volumes`. How Traktor for Windows writes volume names into `collection.nml` was not checked.
- Mirror SSD: volume identity and arrival or removal events. macOS volume UUIDs don't exist there, so `mirror_volume_uuid` holds another kind of value.
- Default paths for Strawberry, DeaDBeeF and the old Organizer. Not checked. Vox is a Mac player, so that import has no use on Windows.
- Left out on Windows: volume UUID repair (`VolumeSyncStartup`, `UUIDRemappingWindowController`), the glass background, the Documents permission hint. The corruption check assumes the Mac profile layout (`playlists-v2.0`, `.fplite`, `index.txt`) and the schemes `mac-volume://`, `file://`, `http://`, `https://`; check it against a Windows profile before offering it.
- The crash marker is written and deleted around every item count, so on every redraw of a count. It answers a Mac crash. Decide separately if Windows needs it.

## Suggested order of extraction

Each step ends with the Mac component built by `./Scripts/build.sh` and its tests passing. For each move, first write tests against the present Mac code, then run the same cases on the C++ version.

0. Remove the temporary code (self-tests, drop log) or agree that it is left out. It needs the owner's word: it is marked "revert before merge" by the work it belongs to.
1. **Parsers with no tree dependency**: DeaDBeeF, `theme.fth`, `.fplite` paths, drive scan, `index.txt`. Pure input to output, no tests today, and needed on Windows. Requires facilities 1 and 4.
2. **Small rules**: badge, tree lines, watch policy, refresh coalescer, unique names, settings schema, import statistics.
3. **Core first**: `TreeNode`, `TreeModel`, `PlorgPathCodec`, `ConfigHelper` in the Core slice. Nodes get stable IDs. A thin ObjC wrapper keeps NSOutlineView working, which needs the same object for the same node.
4. **Tree commands**: create, delete, rename, sort, internal move, role placement, as plans on the ported tree. The fb2k part carries out renames and deletions.
5. **fb2k layer**: adding files, moving rows, playlist callbacks, mirror field, roles. Needs run-on-main and the observer list.
6. **Link models**: `LinkModel.h`, `LinkText`, then the review, picker and folder-rule models. The ObjC classes become wrappers.
7. **LinkEngine**: job queue and delays first, then `handle:`, then linking and import. Test with a fake host and a fake clock.
8. **TraktorReader**: `readJob` and `write:` over an injected disk interface.
9. **Drag rules, menu table, preferences models.**
10. **Corruption check, Strawberry and Vox** with SQLite.
11. **UUID remapping**, only for its tests; no Windows user.

Steps 3 and 7 carry the most risk. Step 3 touches object identity in the outline view, and step 7 changes who writes to playlists and to Traktor's collection. Both need a check in the running app, not only unit tests.
