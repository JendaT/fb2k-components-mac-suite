# SimPlaylist `src/Core`, files A to M

Slice: `extensions/foo_jl_simplaylist_mac/src/Core/[A-M]*`, 65 files, 14,370 lines (`AlbumArtCache.h` to `LocalScope.h`; no file
starts with M). All were read in full at `492ccaa1`. No tests and no builds were run. Compile statements marked "checked" come from
syntax-only compiler runs, described under [Compile check](#compile-check). Line splits are estimates; comments count with their code.

| | Lines |
|---|---:|
| To core (plain C++20) | about 11,771 |
| To fb2k (SDK, both platforms) | about 1,034 |
| Stays native | about 1,565 |

**Main findings**

- 29 of the 65 files are plain C++ already, and 28 of them pass a Windows syntax check as they are. The exception is `FileInfoModel.cpp` (`gmtime_r`).
- `GroupLayout.h` is the keystone. Its `NSArray` fields keep detection, the layout cache, the codec and the background builder in Objective-C++.
- JSON is the main fidelity risk. Three formats use `NSJSONSerialization`; its measured quirks are listed below.
- `AlbumArtCache.mm` (1,286 lines) has no direct tests and holds about 510 lines of portable state machine and about 225 lines of SDK fetch code that both platforms can share. It should go last, with tests written first.

## Files

Classes: P plain C++ already, M mechanical, S split, F SDK layer, N native only. Targets are proposals in today's folder names:
`src/Core` for core, `src/Integration` for fb2k, `src/Mac` for native Mac code. If the shared tree gets another root, only the prefix changes.
"Same" means the same name in `src/Core`. Tests are in `Tests/`.

### Art

| File | Lines | Class | Target | What blocks it, what moves | Existing tests |
|---|---:|:-:|---|---|---|
| `AlbumArtCache.h` | 147 | S | facade stays in `src/Mac`; types to `src/Core/ArtCacheEngine.h` | `NSImage` results, `metadb_handle` in the API, blocks. Panel numbers, wants and generation rules are portable. | None direct |
| `AlbumArtCache.mm` | 1286 | S | `src/Core/ArtCacheEngine.h/.cpp`, `src/Integration/ArtFetcher.cpp`, rest `src/Mac` | Cocoa, SDK, dispatch, `NSOperationQueue`, notifications. **Core, about 510:** `setWantedVisible`, `pumpLoads`, `startRead`, `laneReadKey`, `readOfKey`, `startLoad`, `laneStoredForCover`, `laneApplyAnswer`, `loadOfKey` (625-965), `laneQueueRecheckOfCover`, `laneRecheckCoverAgain`, `recheckCover`, `recheckOfCover:decided:`, `laneTracksDidChange` (967-1121), what `volumeDidMount` and `clearCache` reset, `standInImageForCover`, `isFromBeforeAClear`, the constants. **fb2k, about 225:** `fetchArtFromManager` (276), `trackIsReachable` (358), `askHostForArt` (381), `ArtTicket`, `fetchArtFromHost` (340, which source's answer wins) and `fetchCoverFileBesideTrack` (192): its search order and its not-found or failed rules are portable, over the file facility and the image interface. **Native, about 698:** images, queues, mount notice, settings observer, probe code. `isFirstMentionOfCoverFile` (178) goes by device and inode; Windows needs a file id. Also includes `Integration/LayoutCache.h` and `UI/AlbumArtPlaceholder.h`, a layering violation to remove. | None direct; parts through `ArtRequestQueueTests.cpp`, `ShutdownGateTests.mm` |
| `ArtBudget.h` | 113 | P | same | Nothing (checked). | `ArtBudgetTests.cpp` |
| `ArtColumnMarks.h` | 101 | P | same | Nothing (checked). | `ArtColumnMarksTests.cpp`, `SimPlaylistViewAlbumColorsTests.mm` |
| `ArtImage.h` | 48 | N | `src/Mac` | `NSImage`/`NSData` signatures. Windows needs the same five operations over WIC. | `ArtImageTests.mm` |
| `ArtImage.mm` | 194 | N, small split | `src/Mac`; about 45 lines to `src/Core/ArtImageRules.h` | AppKit decode, resample, encode. Portable: target-size rules in `artResize` (121) and `artForStore` (132), the pixel tests in `DrewAnything` (47) and `IsOpaque` (105), JPEG or PNG choice in `artEncode` (143). | `ArtImageTests.mm` |
| `ArtNegatives.h` | 149 | P | same | Nothing (checked). | `ArtNegativesTests.cpp` |
| `ArtPalette.h` | 522 | S | common library, one copy with Album Art | Only `paletteFromImage` (504-520) and the CoreGraphics include (102) are native. About 500 lines move. Fails on Windows today for that include alone (checked). | `ArtPaletteTests.mm`, `SimPlaylistViewAlbumColorsTests.mm` |
| `ArtPathPolicy.h` | 185 | P | same, path rules extended | Compiles (checked) but knows only `/`. Windows needs `\`, reserved characters in names made from tags, and drive and UNC roots. `sharesTrackDirectory` (108) compares bytes, so on Windows a difference in case or slash would reject the track's own art. | `ArtPathPolicyTests.cpp` |
| `ArtRequestQueue.h` | 318 | P | same | Nothing (checked). | `ArtRequestQueueTests.cpp`, `ShutdownGateTests.mm` |
| `ArtSize.h` | 150 | P | same | Nothing (checked); add the missing `<iterator>`. | `ArtSizeTests.cpp`, `ArtImageTests.mm`, `GridLayoutTests.cpp` |
| `ArtStore.h` | 147 | S | same; file calls behind the file facility | `NSData` payload, `dispatch_group_t` member. | `ArtStoreTests.mm`, `ArtImageTests.mm` |
| `ArtStore.mm` | 481 | S | `src/Core/ArtStore.cpp` | CommonCrypto, POSIX descriptors, `statfs`, dispatch, Time Machine exclusion, `getpid` in trash names. Core: `hexName` (57), `headerIsSound` (81), `artStoreKey` (149), header build and parse, `artStoreCap`, `decideArtAction`, the order of eviction in `sweep` (327-408). About 298 lines of the pair are file and thread code. | `ArtStoreTests.mm`, `ArtImageTests.mm` |
| `ArtWash.h` | 289 | S | same; tail to `src/Mac/ArtWashImage.h` | `CGImage`, associated objects. Core, about 200: `coverCellsFromPixels` (86) to `washFromPalette` (191), the wanted flag (182, 274-289), glow bytes. Native: `washFromImage` (200), `attachWash`, `washOf`, `glowImageOf`. `CGFloat` becomes `double`. | `ArtWashTests.mm`, `ArtImageTests.mm`, `SimPlaylistViewAlbumColorsTests.mm` |
| `AtomicFile.h` | 61 | N | common file facility, one implementation per platform | `NSData`, `NSFileManager`, POSIX, `futimes`. | `GroupCacheStoreTests.mm` |

### Browsing, columns and config

| File | Lines | Class | Target | What blocks it, what moves | Existing tests |
|---|---:|:-:|---|---|---|
| `BackgroundBuildPolicy.h` | 306 | M | same | Only its include of `GroupLayout.h`. Plain C++ once that is. | `BackgroundBuildPolicyTests.mm` |
| `BrowserLinks.h` | 287 | P | same | Compiles alone; fails after `<windows.h>`, which defines `near` as a macro (lines 276 and 282, checked). Rename the variable. Event and modifier constants are AppKit's values; Windows maps its messages to them. | `BrowserLinksTests.cpp`, `SimPlaylistTrackMenuTests.mm` |
| `BrowsingOffered.h` | 21 | P | same | Nothing (checked). | `BrowsingPrefsTests.cpp` |
| `BrowsingPrefs.h` | 137 | P | same, texts per platform | Compiles (checked). Includes `RolePanelPlan.h`. Texts name Command-Z, View › Layout and JL Shell. | `BrowsingPrefsTests.cpp`, `PanelHostParamsTests.mm`, `SimPlaylistPrefsPageTests.mm` |
| `ColumnDefinition.h` | 247 | M | same | `NSObject` model shared by pointer, `NSString`. | `ColumnDefinitionTests.mm`, most view tests |
| `ColumnDefinition.mm` | 608 | M | `src/Core/ColumnDefinition.cpp` | `NSJSONSerialization`, `NSNumber`, mutable dictionaries that keep unknown fields. | `ColumnDefinitionTests.mm` |
| `ColumnDefinitionStore.h` | 91 | F | `src/Integration` | `NSString`, `NSArray` and an Objective-C category in the signatures. | None direct |
| `ColumnDefinitionStore.mm` | 274 | F | `src/Integration/ColumnDefinitionStore.cpp`; about 45 lines to core | `configStore`, `playlistColumnProvider`, `dispatch_once`, a block in `runGuarded` (`Integration/SDKGuard.h`), `NSUUID`. The default column list goes to `src/Core/ColumnDefaults.h`. | None direct |
| `ColumnFitter.h` | 80 | M | same | `NSArray` of shared, mutable column objects. | `ColumnFitterTests.mm`, `SimPlaylistViewFrameTests.mm` |
| `ColumnFitter.mm` | 168 | M | `src/Core/ColumnFitter.cpp` | As above; object identity matters. | `ColumnFitterTests.mm` |
| `ColumnMigration.h` | 270 | M | same | Foundation collections. I/O is already injected with `std::function`. | `ColumnMigrationTests.mm`, `SimPlaylistColumnsPageTests.mm` |
| `ColumnMigration.mm` | 701 | M | `src/Core/ColumnMigration.cpp` | `NSSet`, `NSIndexSet`, `NSPredicate`, `NSUUID`, JSON. | `ColumnMigrationTests.mm` |
| `ColumnSort.h` | 213 | P | same | Compiles (checked). `tolower` and `isspace` (45, 51) depend on the C locale; use ASCII versions. | `ColumnSortTests.cpp`, `PlaylistViewportSessionTests.mm`, `SimPlaylistHeaderSortMenuTests.mm` |
| `ConfigDefaults.h` | 54 | P | same | Nothing (checked). | `PatternWarningsTests.cpp`, `PrefsControlsTests.cpp`, `SimPlaylistPrefsPageTests.mm` |
| `ConfigHelper.h` | 558 | F, with split | about 228 lines to `src/Core/ConfigKeys.h`, rest `src/Integration` | SDK `configStore` calls and probe hooks. Key names (34-174) and the default preset and column JSON (478-556) are core. | None direct; used by `AlbumArtistPresetTests.mm`, `GroupPresetTests.mm` |
| `ConfigRead.h` | 18 | P | same | Nothing (checked). | None direct |
| `CorpusDedup.h` | 70 | M | same | Through `TrackPathKey.h`, which normalizes with CoreFoundation. | `CorpusDedupTests.mm` |

### Decorations, detection, styles

| File | Lines | Class | Target | What blocks it, what moves | Existing tests |
|---|---:|:-:|---|---|---|
| `DecorationStore.h` | 83 | M | same | Objective-C value objects. | `DecorationStoreTests.mm`, view tests |
| `DecorationStore.mm` | 111 | M | `src/Core/DecorationStore.cpp` | Only the Objective-C class and its value objects. The maps are `std::unordered_map` with plain keys already; a nil group value means resolved and empty. | `DecorationStoreTests.mm`, `ScrollFillBenchmark.mm` |
| `DetectionCore.h` | 196 | M | same | `GroupLayout` fields and `NSArray` in `layoutFingerprint`. Callbacks are `std::function` already. | `DetectionCoreTests.mm`, `EstimatedLayoutTests.mm`, `AlbumArtistPresetTests.mm` |
| `DetectionCore.mm` | 378 | M | `src/Core/DetectionCore.cpp` | Boxed-number arrays, `NSRange`, `spliced`. | As above |
| `DisplayStyle.h` | 173 | P | same | Nothing (checked); `enum : long`, see Numbers. | `DisplayStyleTests.cpp`, `GridLayoutTests.cpp` |
| `DisplayStyleOptions.h` | 314 | P | same | Nothing (checked). | `DisplayStyleOptionsTests.mm`, `SimPlaylistStyleMenuTests.mm` |
| `DragSourceCheck.h` | 31 | P | same | Nothing (checked). | `ReorderPlannerTests.cpp` |
| `FileInfoModel.cpp` | 334 | P | same | `gmtime_r` (190) does not exist on Windows (checked; the only compile error). Path splitting knows only `/`; `tolower` (26, 33); "POSIX path" and "Finder" wording. | `FileInfoModelTests.cpp`, `JLFileInfoViewTests.mm` |
| `FileInfoModel.h` | 162 | P | same | Nothing (checked). The date formatter is injected. | `FileInfoModelTests.cpp`, `BrowsingPrefsTests.cpp` |
| `FinderOpenDetector.h` | 73 | P | same | Nothing (checked). Whether Explorer opens produce the same callbacks is unverified. | `FinderOpenDetectorTests.cpp`, `PlaylistViewportSessionTests.mm` |
| `FocusEcho.h` | 79 | P | same | Nothing (checked). | `FocusEchoTests.cpp` |

### Layout, groups, presets

| File | Lines | Class | Target | What blocks it, what moves | Existing tests |
|---|---:|:-:|---|---|---|
| `GridLayout.h` | 726 | P | same | Nothing (checked); uses `long` on 116 lines; add `<utility>`. | `GridLayoutTests.cpp`, `SimPlaylistViewGridTests.mm` |
| `GroupBuilder.h` | 91 | M | same | `NSMutableArray` outputs, autorelease pool, `SubgroupDetector.h` (other slice). | `GroupBuilderTests.mm`, `DetectionCoreTests.mm`, `GroupLayoutTests.mm` |
| `GroupCacheCodec.h` | 43 | M | same | `NSData`, `GroupLayout`. | `GroupCacheCodecTests.mm` (with fuzzing) |
| `GroupCacheCodec.mm` | 197 | M | `src/Core/GroupCacheCodec.cpp` | `NSJSONSerialization`, `CFBoolean` check, `NSDecimalNumber`. | `GroupCacheCodecTests.mm`, `GroupCacheStoreTests.mm` |
| `GroupCacheStore.h` | 221 | S | same | Dispatch queue and group members. | `GroupCacheStoreTests.mm`, `PlaylistViewportSessionTests.mm` |
| `GroupCacheStore.mm` | 479 | S | `src/Core/GroupCacheStore.cpp` | Core, about 540 of the pair: `find`, `touch`, `insert`, `evictOverBudget` (108-146), staleness, epochs and marks, `put` (261), the sweep and built-file budgets (316-366, 413-463). Native, about 160: file calls, `dispatch_group_async`, probe timers. | `GroupCacheStoreTests.mm` |
| `GroupColumnShown.h` | 72 | P | same | Nothing (checked). | `GroupColumnShownTests.cpp` |
| `GroupLayout.h` | 147 | M | same | `NSArray` of boxed numbers and strings. Eleven source files include it directly. | `GroupLayoutTests.mm`, `EstimatedLayoutTests.mm`, about 20 others |
| `GroupLayout.mm` | 223 | M | `src/Core/GroupLayout.cpp` | As above. | As above |
| `GroupPadding.h` | 56 | P | same | Nothing (checked). | `GroupPaddingTests.cpp` |
| `GroupPreset.h` | 167 | M | same | `NSObject` model. | `GroupPresetTests.mm`, `AlbumArtistPresetTests.mm` |
| `GroupPreset.mm` | 332 | M | `src/Core/GroupPreset.cpp` | JSON that keeps unknown fields. | As above |
| `GroupPresetStore.h` | 56 | F | `src/Integration` | `NSString`, `NSArray` signatures. | None direct |
| `GroupPresetStore.mm` | 123 | F | `src/Integration/GroupPresetStore.cpp`; about 20 lines to core | `configStore`. The fallback preset is core. `copyPresetsAsideIfDamaged` (11) and the save rule (82) are portable too once their reads and writes are injected, as `ColumnMigration` does. | None direct |

### Text, import, kinds, Local search

| File | Lines | Class | Target | What blocks it, what moves | Existing tests |
|---|---:|:-:|---|---|---|
| `HelpMarkup.h` | 205 | P | same | Nothing (checked). | `HelpMarkupTests.cpp`, `PrefsTextsTests.cpp` |
| `ImportSorter.cpp` | 96 | P | same | Nothing (checked). | `ImportSorterTests.cpp` |
| `ImportSorter.h` | 55 | P | same | Nothing (checked). | `ImportSorterTests.cpp` |
| `ImportURLString.h` | 40 | N | `src/Mac` | `NSURL` round trip, including file reference URLs. Windows drops give paths. | `ImportURLStringTests.mm` |
| `KindStyle.h` | 337 | P | same | Nothing (checked). Includes `shared/jl_playlist_kinds.h`. | `KindStyleTests.cpp`, `DisplayStyleOptionsTests.mm`, `WelcomeSheetPolicyTests.mm` |
| `LocalGroups.h` | 110 | P | same | Nothing (checked). | `LocalGroupsTests.cpp` |
| `LocalQuery.h` | 291 | P | same | Nothing (checked). | `LocalQueryTests.cpp`, `OpenPathProbeCoreTests.cpp` |
| `LocalScope.h` | 75 | P | same | Nothing (checked). | `LocalScopeTests.cpp`, `SimPlaylistPrefsPageTests.mm` |

### Compile check

Each plain file was compiled with `clang-cl /Zs` (syntax only, no output) for `x86_64-pc-windows-msvc`, C++20, against the xwin
headers that `cmake/win-x64-clang-cl.cmake` uses: once alone, once after `<windows.h>` with `NOMINMAX`. Both runs are clean except
for `ArtPalette.h`, `CorpusDedup.h` (Apple includes), `FileInfoModel.cpp` (`gmtime_r`) and, in the second run only, `BrowserLinks.h` (`near`).
Microsoft's own compiler was not tried, and nothing was linked or run.

## Behaviour that must not change

### Stored config

- Keys have the prefix `foo_simplaylist_mac.`. JSON keys: `group_presets`, `columns`, `custom_columns`, `rows_columns`, each with a
  `.corrupt` copy, and `columns.pre_ids`. The `.corrupt` copies are byte copies of what was stored.
- Suite keys such as `jl.browsing.enabled` have no component prefix.
- An empty stored string means missing. Missing, unreadable and value are three different results, and unreadable must never be
  overwritten by defaults. Column documents, every `.corrupt` copy and the few `...Confirmed` settings are read back before they
  count as done. Other settings and the main preset save (`savePresets`) are not.
- The two `.corrupt` rules differ. Presets keep the first damaged copy; columns replace it with a newer damaged document.
- `preset_album_artist_added` makes the third preset appear once, so a user who removes it never gets it back. It must carry over.
- Suite GUIDs are stored as text, 36 characters with no braces; the null GUID reads as none.
- `linked_display_style` defaults to 1, `search_display_style` to -1; `inline_album_spacing` 3 means Inset.

### Column ids and migration

- Ids are permanent: `builtin.<name>`, `sdk.<GUID as pfc prints it>`, `custom.<upper-case UUID>`, `legacy.<name>`, and `__queue_position__`.
- The resolver's claim order, the Genre exception and the old Key and Playing pattern migrations decide which id an old column gets.
- An empty List layout is refused; an empty Rows layout is allowed. Write order is catalogue, backup, layout.
- Provider columns: the first of a name wins, a null GUID leaves the column without an id, and a provider that throws makes the
  whole list incomplete, which stops the migration. `hidden` is worked out at load and never stored.
- Saving a catalogue edit writes the new ids back into the edit's own objects.

### JSON

Measured on this Mac (macOS 27.3) with a small script over `NSJSONSerialization`; turn these into fixtures before replacing it:

| Input or option | Result |
|---|---|
| Doubles | 17 significant digits: `0.1` is written `0.10000000000000001`, `2412.3` as `2412.3000000000002`, `1e300` as `1.0000000000000001e+300` |
| Whole doubles | `32.0` is written `32`, `1e2` as `100`, `-0.0` as `-0` |
| Large integers | `18446744073709551616` survives unchanged |
| Sorted keys | **Not byte order.** Case is ignored and digit runs compare as numbers: `_x, a, á, a2, a10, b, C, Z` |
| Pretty print | `"key" : value`, two spaces; an empty array or object is written with a blank line inside |
| `/` | Written `\/` unless the no-escape option is set |
| Escapes | Control characters as `\u0001`; U+007F and U+2028 as they are |
| Accepted | A trailing comma, a leading BOM, duplicate keys (the first wins) |
| Refused | Leading zeros, a lone surrogate, `NaN`, `1e400`, raw control characters in strings, text after the value, 600 nested arrays |

- Columns are written pretty with sorted keys. Presets are written pretty without sorting, so their key order was never defined.
- Unknown fields at every level must survive a save, with numbers, null and booleans kept as they were.
- A higher `schema` than this build's 1 is kept.
- `NSNumber` checks accept booleans: `"width": true` gives 1. The group cache codec rejects them instead.
- Column width: NaN, infinite or not above 0 gives 100; the cap is 10000.
- Entries of the wrong type are skipped and counted. If all were skipped, the list is corrupt; `[]` is a real empty list. An empty preset list is not valid.
- Presets: a missing or non-numeric `grouping_pattern_enabled` means on when there is a pattern. An empty pattern removes both keys
  from the stored entry, or the merge would bring the old pattern back.

### Group cache files

- Version 2, keys `v spec n fp gs gh gd ss sh`, sorted, compact, slashes not escaped. `spec` contains `\u0000`; `fp` is 16 lower-case hex digits.
- Durations are whole or have one decimal, and are rounded again on read.
- Reading validates strictly and must not crash on any bytes; the fuzz test covers this.
- File name `<GUID>.json`, temporary `.json.tmp`. A modification time of 1 marks a file made by the background builder.
- Limits: 8 entries and 64 MB in memory; no file above 32 MB; a file above 8 MB is not decoded on opening; the sweep keeps the folder under 128 MB. The background builder stops at 64 MB.
- The fingerprint is 64-bit FNV-1a, low byte first, over the item count and the location hash (path and subsong,
  `hashTrackLocation`) of the first track of each sampled group, not over the start indices. Every group up to 4,096, then every
  ceil(G/4096)th and the last. A change is a format change.
- A built file that a lookup reads stays unsaved, so its next save gives it today's date. An entry with a write queued is never
  evicted. A sweep with an empty playlist list does nothing. A flush whose wait runs out writes nothing.
- The 64 MB limit goes by `estimatedBytes`: 80 and 64 bytes a start plus UTF-16 lengths. With plain vectors, keep the formula or accept other evictions.

### Art store files

- 24-byte header: `SPA1`, kind, flags (bit 0: no art seen), zeros, source hash, payload hash (first 8 bytes of SHA-256, copied from memory; both targets are little-endian).
- File name: hex of the first 16 bytes of SHA-256 of the key, then `.art`. Path bytes in a key are never normalized. The key is
  `v:<path without the volume UUID>#<subsong>` for `mac-volume://`, `f:<rest>#<subsong>` for `file://`, `o:<path>#<subsong>` otherwise.
- A stored image is given up only after a not-found in two launches, with the track reachable. With nothing stored, one reachable
  not-found writes "no art" at once. Unreachable or failed never writes.
- Limits: the smaller of 1 GiB and 10% of free space plus the store, at least 128 MiB; 100,000 files; 16 MiB a file; no writes under
  2 GiB free or when free space can't be read. Over the cap, eviction goes to 90%, oldest first; a read renews the date at most once a day.
- The "no art seen" flag is one byte written in place. Clearing renames the folder and deletes it off the lane; on Windows a
  folder with an open file in it may refuse the rename (untested).
- Resize caps each side separately; the stored copy caps the longer side at 512 and keeps the shape. JPEG 0.9 when opaque, otherwise PNG.
- Source size is the largest representation in pixels, never the DPI-scaled size. A draw that leaves every pixel clear is a failure, and
  a failure never returns the full-size source.

### Art loading

- Two counters. The generation moves on a mount and on a clear; the clear epoch only on a clear, first of all, before cancels and
  aborts. A load goes by the generation, a read by both, and a recheck by the epoch plus the generation it takes when it starts.
- The store is asked first. Limits: 8 reads out, 8 loads of which overscan starts only under 4 background ones, 1 recheck at a time and
  none while a load runs, 64 rechecks queued (128 for a tag change), 2,000 changed tracks looked at, 128 MiB for a cover file.
- What is shown is always the decode of the stored bytes, so a hit and a miss look the same.
- Apart from eviction and a clear, only a recheck takes an image away. One that finds other bytes marks every size out of date and keeps drawing the old one until the new one lands.
- A cover file beside the track wins over the manager. The manager's not-found does not outweigh a cover file that is there but unusable. Art outside the
  track's folder is refused; an aborted call is never "no art"; a scheme with no filesystem counts as reachable.
- Retry waits use `systemUptime`, which stops while the Mac sleeps. Another clock changes when a failed cover is tried again.

### Strings

- `isEqualToString:` and Foundation collections compare literally, so byte comparison of valid UTF-8 is equivalent. Do not add normalization.
- Invalid UTF-8 becomes an empty header text while the group key comparison still uses the raw bytes. Keep both halves.
- NFC is needed only for non-ASCII paths in `CorpusDedup.h`; a path that is not valid UTF-8 keeps its bytes.
- The sample rate display trims without rounding and turns `?` into an en dash. Rows shows an empty text for `?` in built-in columns.
- The Mac host sorts localized and numeric. Windows sorts by its host's rule, so sort order may differ between platforms.

### Identity and speed

- `ColumnFitter` works on shared column objects: in the classic case the display list is the stored list. Copying the columns would lose edits. Use `std::shared_ptr<Column>`.
- The fitter's hold compares the list itself by identity (`_heldFrom != _stored`), and column moves and toggles find columns by
  identity. The list needs a shared pointer too, not only its columns.
- `spliced` returns the same array when nothing changed, and `sameEstimate` compares array pointers. The view's copies are retains, not deep copies. Use `std::shared_ptr<const std::vector<...>>`.

### Numbers

- `long` is 32 bits on Windows x64 and 64 on the Mac. The stored ranges fit, but casts of 64-bit values and templates mixing `long` with `ptrdiff_t` need a look. `NSInteger` becomes `std::ptrdiff_t` or `int64_t`.
- Keep the 1 pt threshold when stretching columns, flooring to device pixels, and the 0.1 s floor for durations.
- Group durations are summed as doubles in list order, then cut to 0.1 s, not rounded. A float sum gives other files.
- `snprintf` and `strftime` in `FileInfoModel.cpp` follow the C locale of the host process.
- Palette results are exact only within one binary; tests on Windows need a tolerance.
- `gmtime_s` refuses times well before 1970, which `gmtime_r` accepts. `utcDateText` should compute the date itself.

### Threads and quitting

- Public calls are on the main thread; store work is on one serial lane.
- Queued work holds its place in `ShutdownGate` until its captures are released. No hop to main may hold a ticket, or quitting waits for itself.
- After a timed-out wait `GateHeld` leaks its value on purpose, and `abort()` calls go out off the main thread.
- A `TrackSource` string is valid only until the next call, and a track only inside the last prepared range; `WindowReads` copies for that reason.

## Dependencies on other components

- **Album Art:** `ArtPalette.h` is a copy of `foo_jl_album_art_mac/src/Core/ArtPalette.h`; only the comment and the namespace differ. Make it one file.
- **Shared headers:** `shared/jl_playlist_kinds.h`; the play router reads the unprefixed browsing keys.
- **Other half of this Core:** `PlaylistHost.h`, `PlaylistRef.h`, `TagValues.h`, `TagEditRules.h` (which includes `BrowserLinks.h`) and `RolePanelPlan.h` with `RoleBandText.h` (plain);
  `ScrollAnchorCodec` and `SimPlaylistSettings` (plain headers, `.mm` sources), `SubgroupDetector.h` (Foundation) and `TrackPathKey.h` (CoreFoundation) must be converted; `SimPlaylistNotifications.h` (native notification names) is used by the art cache;
  `ShutdownGate.h` and `OpenPathTimers.h` are plain outside the probe build.
- **Wrong direction:** `AlbumArtCache.mm` includes `Integration/LayoutCache.h` for the store and `UI/AlbumArtPlaceholder.h`; `ColumnDefinitionStore.mm` includes `Integration/SDKGuard.h`.
- Plorg, Queue Manager and Waveform have their own `ConfigHelper.h`; a common typed config wrapper could serve all four.

## Facilities needed

- JSON value, parser and writer: keeps unknown fields and number text, matches the table above, limits depth.
- UTF-8 validation, UTF-16 length of UTF-8 text, ASCII case folding, NFC, SHA-256, upper-case UUIDs.
- Files: atomic replace with an optional date set before the rename, read whole with a size limit, write one byte in place, delete,
  create a folder with its parents, list a folder, size, allocated size and date, set the date, free space, rename a folder, delete a
  folder without following links, exclude from backup, a file id, error texts, UTF-8 paths on Windows.
- Path rules per platform: separators, roots, case, reserved names, native path from a host path.
- A serial lane and a worker pool with cancel, suspend, wait with timeout and post to main; run once.
- A monotonic clock, with its behaviour in sleep decided, and a wall clock.
- Typed config access over `configStore`, with the three-way read result, checked and confirmed writes, delete, key listing, GUIDs as text, and the probe overlay hook.
- An SDK call guard that catches C++ exceptions everywhere and Objective-C ones on the Mac (`runGuarded`).
- Image interface: pixel size, decode, scale, encode JPEG and PNG, RGBA pixel access, 32 x 32 RGBA sample in sRGB, and a place for a cover's wash and glow beside its image.
- Shared immutable byte buffer, observer list, log callback, date formatting, volume-arrival notice, probe timers that compile to nothing.

## What the Windows version must supply natively

- WIC decode, scale and encode; Direct2D drawing of covers, the wash and the glow.
- Posting to the UI thread, the thread pool, `WM_DEVICECHANGE` for volumes that arrive.
- File replace, times and attributes, and the cache folder inside the foobar2000 profile.
- Dark mode and DPI scale; mouse and key messages mapped to the values `BrowserLinks.h` expects.
- Drops through `IDataObject`; date texts in the user's locale; wording for Explorer, Ctrl+Z and Layout Edit Mode.

The SDK side looks shared: `configStore.h` and `playlistColumnProvider.h` are included by `foobar2000.h` without a platform condition
and are in the SDK's Windows project. Whether Default UI on Windows publishes columns through `playlistColumnProvider` is unverified.

**Open decision:** whether Windows stores its settings under `foo_simplaylist_mac.` too. The same prefix keeps one key table; a new
one reads better but needs a prefix parameter.

## Suggested order of extraction

Each step keeps the Objective-C names as thin wrappers, so callers change later, and ends with the Mac build and all suites passing.
A `.cpp` test is added per converted file while the old `.mm` test still runs against the wrapper.

1. **Portable headers.** Fix `near`, `gmtime_r`, `tolower`, `isspace` and missing includes. Add the Windows syntax check to the test script. Split the native tail off `ArtPalette.h` and unify it with Album Art.
2. **Facilities.** JSON with fixtures recorded from `NSJSONSerialization`, then SHA-256, NFC, files and the serial lane.
3. **Groups.** `GroupLayout`, `SubgroupDetector`, `GroupBuilder`, `DetectionCore`, `BackgroundBuildPolicy`, with a bridge for the view. Run `ScrollFillBenchmark.mm` before and after.
4. **Group cache.** `GroupCacheCodec`, then `GroupCacheStore`. Existing cache files must read back and be written byte for byte the same.
5. **Presets.** Split `ConfigHelper.h`; convert `GroupPreset`, then its store. Write store tests first, there are none.
6. **Columns.** `ColumnDefinition`, `ColumnFitter`, `ColumnMigration`, then the store, also with tests first.
7. **Small ones.** `DecorationStore`, `CorpusDedup`.
8. **Art files.** `ArtStore`, `ArtWash`, the rules in `ArtImage.mm`.
9. **Art engine.** Write tests for `AlbumArtCache` behaviour against a fake host and lane, then extract the engine.
