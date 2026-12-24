# Tidal host side: Integration, Services, UI

Slice: `extensions/foo_jl_tidal_mac/src/Integration`, `src/Services`, `src/UI`. 48 files, 13,225 lines, all read in full at `492ccaa1`. Nothing was built or run. The `src/Core` and `src/API` files this code calls belong to another slice.

Classes: P already plain C++, M mechanical conversion, S split, F SDK layer for both platforms, N native only.

Target paths follow the layout proposed in the Vectorscope Windows plan: `T/core` = `shared/tidal/core`, `T/fb2k` = `shared/tidal/fb2k`, `mac` = stays in `extensions/foo_jl_tidal_mac/src`. Only the split matters here; the folder names can change.

No file in the slice is class P. The `.mm` files that look like plain SDK code still take `NSString`, `NSData`, `JLTidalTrack` or GCD types.

Line numbers refer to the `.mm` file unless noted. "Moves" is an estimate of source lines, not a measurement.

## Files

### Integration

| File | Lines | Class | Target file | What blocks it | Tests |
|---|---:|---|---|---|---|
| ComponentInfo.h | 19 | F | `T/fb2k/TidalComponentInfo.h` | Macros only. `shared/component_info.h` has an `__OBJC__` part for the Mac popover, already guarded | none |
| Main.mm | 194 | S | `T/fb2k/TidalInit.cpp`; prefs page and layout element stay in `mac/Integration/Main.mm` | F: About text 40-65, `TidalInit` 72-133 (order of the quit calls is the content). N: `preferences_page` 137-166 and `ui_element_mac` 168-194, both use `wrapNSObject`. GUIDs move to a shared header | none |
| TidalAlbumArtExtractor.mm | 206 | S | `T/fb2k/TidalAlbumArtExtractor.cpp` | F: extractor and instance. To core: byte-bounded cover cache 19-31, the "metadata, then cover, then cache" steps 57-157. Blocks: `NSCache`, semaphores, own `NSURLSession`, and `coverURLForCoverID:` from `UI/TidalAlbumArtCache`, so `ArtUrls` must move first | none |
| TidalDashCache.h | 97 | M | `T/core/DashCache.h` | `NSData`, blocks | none |
| TidalDashCache.mm | 523 | S | `T/core/DashCache.cpp`; HTTP GET behind the shared HTTP interface | Core, about 430: retry rule and backoff 20-43 and 89-116, op state and waiter counting 118-157, all public methods 185-308, eviction 312-378, parallel in-order assembly 380-474, stream handle 479-523. Platform: `dashSyncGETOnce` 47-87 | Policy only: `DashCachePolicyTests` (URLs, eviction). Coalescing, abandonment and assembly have none |
| TidalDashFlacFile.h | 51 | F | `T/fb2k/DashFlacFile.h` | `__strong JLTidalDashStream *` | see .mm |
| TidalDashFlacFile.mm | 111 | F | `T/fb2k/DashFlacFile.cpp` | Block passed to `withBytes:`, `usleep`/`unistd.h` | `FlacFromFmp4Tests` covers the remux, not this file |
| TidalInputDecoder.h | 157 | F | `T/fb2k/TidalInputDecoder.h` | `NSString`, `JLTidalPlaybackInfo`, `JLTidalTrack`, resolver block type | none |
| TidalInputDecoder.mm | 1146 | S | `T/fb2k/TidalInputDecoder.cpp` + `T/core/PlaybackOpenPolicy.*`, `T/core/TrackTags.*` | Mostly F. To core, about 190: date format 25-37, `pathWithoutQuery` 50-53, extension and MIME hints from 76-92, tag list in `applyTrackMeta` 149-224 as an ordered list of (field, values), delivery choice and logical URL 382-400, content type 471-477, "too small" limit 531-537, stream ReplayGain precedence 779-798, premature EOF 842-850, 403 text test 862 and 898, placeholder title and artist 1021-1028, link rules 1127-1141. Stays F: the candidate loop 116-144, `openProgressive` 569-628, `stripStoredTidalReplayGain` 233-262 (walks every playlist, called by the preferences page). Blocks: semaphores, blocks, `CFAbsoluteTime`, `MAX`. Calls `JLTidalStreamResolver` and `JLTidalDashCache` singletons directly | none |
| TidalLibrarySaver.h | 133 | S | `T/core/LibrarySaver.h` | Observer protocol, options and swap context are value types. The playlist GUID is already 16 raw bytes, so core needs no SDK type | none |
| TidalLibrarySaver.mm | 1203 | S | `T/core/LibrarySaver.cpp`, `T/core/SaveTags.cpp`; `T/fb2k/SavedFileActions.cpp`; `mac/Integration/SaverPlatform.mm` | Core, about 700: batch queue and gates 273-341, batch loop and counts 343-437, per-track steps 447-505, path, extension and fallback decisions 509-690, `relPath` 704-707, `splitPinnedTrackKey` 244-258, collection order 820-850, genre map load/save 899-931, tag map 937-975, once-per-batch album cache 1113-1146, cover choice 1079-1093. F, about 190: `handleForNativePath` 70-79, `swapRowsInPlaylist` 84-146, tag writer 719-795, swap hand-off 801-815. Platform, about 310: genre prompt 857-897 (its trimming and `[name]` rule 881-890 is core, shared with 914-919), ffmpeg search and process 981-1075, temp file with a unique name 1009-1012, file operations, download session 1169-1201 | Parts it calls: `LibraryLayoutTests`, `SaveCancelStateTests`, `DownloadLinkTests`. The saver itself: none |
| TidalLookupService.h | 17 | F | `T/fb2k/TidalLookupService.h` | nothing | none |
| TidalLookupService.mm | 445 | S | `T/core/LookupEngine.*` + `T/fb2k/TidalLookupService.cpp` | Core, about 290: record codec and expiry 86-111, resolve order (id, ISRC, search, then metadata) 121-188, queue, cancel, one-at-a-time pump, delayed save 207-409 with an opaque item token. F: `describe` 49-74, service class 411-437. Blocks: property list file, GCD, Obj-C models | `TrackMatcherTests` for matching and keys. Engine: none |
| TidalMainMenu.mm | 87 | S | `T/fb2k/TidalMainMenu.cpp` | F apart from the refusal alert 72-80. Needs `hasSession` and the sync runner's `running` for the greyed state. `popup_message` could show it but would look different on Mac, so pass a "show message" callback | none |
| TidalMemoryFile.h | 43 | F | `T/fb2k/MemoryFile.h` | `NSData` | none |
| TidalMemoryFile.mm | 73 | F | `T/fb2k/MemoryFile.cpp` | `NSData`; use a shared pointer to immutable bytes | none |
| TidalPlaylistLock.h | 49 | F | `T/fb2k/TidalPlaylistLock.h` | nothing; SDK only | none |
| TidalPlaylistLock.mm | 126 | F | `T/fb2k/TidalPlaylistLock.cpp` | Nothing in the file. `<map>` comes only from the prefix header; `TidalConfig.h` still drags in Foundation | none |
| TidalPrefetch.mm | 162 | F | `T/fb2k/TidalPrefetch.cpp` | Resolver blocks, `NSString`, resolver and DASH cache singletons. Next-track choice 35-63 is SDK code. "Prefetch when DASH data is present, keyed by the resolved quality" is a small rule for `PlaybackOpenPolicy` | none |
| TidalPrefsGuid.h | 19 | F | `T/fb2k/TidalGuids.h` | nothing. Collect the layout, menu and input GUIDs here too | none |
| TidalSaveMenu.h | 28 | F | `T/fb2k/TidalSaveMenu.h` | `NSArray`, `JLTidalSwapContext` | none |
| TidalSaveMenu.mm | 271 | S | `T/fb2k/TidalSaveMenu.cpp` + `mac/Integration/SaveFolderPicker.mm` | F: key capture 51-105, menu class 167-269. Core, about 30: picker message wording 36-48, command visibility 210-216, item text 218-227, start folder (last used, else library root) and what is remembered 148-163. N: `JLTidalFlatToggle`, `NSOpenPanel` 124-165 | `DownloadLinkTests` for save keys |
| TidalShareMenu.mm | 99 | S | `T/fb2k/TidalShareMenu.cpp` | F except the pasteboard write 36-40 and its main-thread hop 88-92; needs a clipboard callback | `URLUtilsTests` for the links |
| TidalSourceProvider.h | 18 | F | `T/fb2k/TidalSourceProvider.h` | nothing | none |
| TidalSourceProvider.mm | 335 | F | `T/fb2k/TidalSourceProvider.cpp` | `guarded` 50-69 also catches `NSException`; keep that as a Mac hook until no Obj-C runs underneath. `NSString` conversions, `JLTidalResolveRef`, `dispatch_async` | `SourceEngineTests` covers the engine and `SourceDelivery`, not this shell |

### Services

| File | Lines | Class | Target file | What blocks it | Tests |
|---|---:|---|---|---|---|
| TidalAlbumTrackStore.h | 43 | M | `T/core/AlbumTrackStore.h` | Foundation types | none |
| TidalAlbumTrackStore.mm | 101 | M | `T/core/AlbumTrackStore.cpp` | `NSCache`, `dispatch_group`, `@synchronized` → mutex, condition variable, bounded map. Direct calls to the shared API and resolver need injecting | none |
| TidalAuthService.h | 139 | M | `T/core/AuthFlow.h` | Foundation types, notification name | none |
| TidalAuthService.mm | 868 | S | `T/core/AuthFlow.cpp`; `mac/Services/AuthPlatform.mm` | Core, about 740: state machine 364-606, session install and storage order 134-293, refresh timing 306-326, browser sign-in 616-739, single-flight refresh with generation 751-827, `ensureValidToken` 829-866. Platform: `NSWorkspace openURL`, `NSTimer`, Keychain (tokens) and `NSUserDefaults` (expiry, user id, username, email, country) through `KeychainHelper`, notification, system country 146-152. Also clears `StreamCache` and pushes the session into the API | `PKCEAuthTests`, `KeychainCodecTests`, `TidalSessionTests` for its parts. State machine and refresh: none |
| TidalResolveService.h | 78 | M | `T/core/ResolveService.h` | Foundation types | `SearchServiceTests` |
| TidalResolveService.mm | 231 | M | `T/core/ResolveService.cpp` | GCD group and serial queue, blocks, `NSError` in a mixed array → variant | `SearchServiceTests`, `SourceEngineTests` |
| TidalSearchService.h | 77 | M | `T/core/SearchService.h` | Foundation types | `SearchServiceTests` |
| TidalSearchService.mm | 142 | M | `T/core/SearchService.cpp` | GCD, blocks, `NSError` domain test | `SearchServiceTests`, `SourceEngineTests` |
| TidalSharedServices.mm | 70 | M | `T/fb2k/TidalServices.cpp` | Wiring only. One place that builds the services and hands them their dependencies; replaces the `+shared` singletons | none |
| TidalSourceEngine.h | 130 | M | `T/core/SourceEngine.h` | `NSString`, `NSArray`, `NSDictionary` in the API; `SourceDelivery` 78-107 is already plain | `SourceEngineTests` |
| TidalSourceEngine.mm | 380 | M | `T/core/SourceEngine.cpp` | Structure is already C++. GCD queues and delays, `dispatch_sync` to drain the worker at shutdown 310, `NSDictionary` snapshots, Obj-C services | `SourceEngineTests` over `shared/jl_source_contract.h` |
| TidalStreamResolver.h | 72 | M | `T/core/StreamResolver.h` | Foundation types | none |
| TidalStreamResolver.mm | 323 | M | `T/core/StreamResolver.cpp` | Serial queue as lock, blocks, `TidalConfig` reads 78 and 144 (inject settings), direct calls to the shared API, auth service and `StreamCache` (inject). The log dump 19-30 needs a UTF-8 safe cut | `StreamResolutionPolicyTests`, `StreamCacheTests`, `MetadataSeedTests` for its parts. The cascade itself: none |

### UI

| File | Lines | Class | Target file | What blocks it | Tests |
|---|---:|---|---|---|---|
| TidalAlbumArtCache.h | 64 | S | `T/core/ArtUrls.h`, `T/core/ArtLoader.h`; image type stays `mac` | `NSImage` | none |
| TidalAlbumArtCache.mm | 279 | S | same, plus `mac/UI/TidalAlbumArtCache.mm` | Core, about 150: URL, id check, size steps, key 213-277; coalescing and failed-key rules 85-133 and 159-166, generic over the image type. Platform: decode, cost, `NSCache`, session | none |
| TidalBrowserController.h | 32 | N | `mac/UI/TidalBrowserController.h` | `NSViewController`, table and search-field protocols | none |
| TidalBrowserController.mm | 2983 | S | `T/core/BrowserModel.*`, `T/core/BrowserColumns.*`, `T/core/BrowserText.*`, `T/fb2k/PlaylistImport.*`; view stays `mac/UI` | See the next table | `BrowserLogicTests` for mode, paging, badge and pasted-link rules. Navigation, back stack, loading: none |
| TidalDownloadPanel.h | 32 | N | `mac/UI/TidalDownloadPanel.h` | `NSWindowDelegate` | none |
| TidalDownloadPanel.mm | 317 | S | `T/core/DownloadSession.*`; window stays `mac/UI` | Core, about 110: counters and session rules 21-33, 209-216, 236-240, 244-315; texts 182-207; what is visible 171-180. N: window building 56-169 | none |
| TidalPreferencesController.h | 17 | N | `mac/UI/TidalPreferencesController.h` | AppKit | none |
| TidalPreferencesController.mm | 994 | S | `T/core/PrefsModel.*`; page stays `mac/UI` | Core, about 230: quality list 23-42 with its separate popup titles 340-343, status-line popup order 391-394, side effects of each setting 904-988, the state → texts, colours and enabled/visible table in `updateAuthUI` 540-730, token text and duration 732-777, button action by state 785-801, reconnect decision 820-868. N: layout 118-483, pickers, timers. `replayGainChanged:` calls the SDK layer (`stripStoredTidalReplayGain`), so the model needs a callback for it | none |
| TidalSyncRunner.h | 59 | S | `T/core/SyncRunner.h` | Notifications, `id` origin → opaque token plus listener | none |
| TidalSyncRunner.mm | 182 | S | `T/core/SyncRunner.cpp` + `mac/UI/SyncAlerts.mm` | Core, about 130: single flight, texts, "nothing to do" rule, result routing 38-147, change list text 151-172. N: two `NSAlert`s 67-74 and 173-179 | `SyncPlannerTests` for the plan. Runner: none |

### Where the browser controller's logic goes

About 1,150 lines can move to core, 180 to the SDK layer. About 1,650 stay native.

| Part | Lines | Goes to |
|---|---|---|
| URL builders, quality pin, "no pin" value | 66-69, 87-109 | core, URL helpers |
| `TidalPlayNotify`: import, target by GUID, insert, play, queue | 126-205 | fb2k |
| Return point (one saved level) | 212-233 | core: rows, offset, breadcrumb, selection; scroll position as a number the view supplies |
| Saved-search validation | 307-315 | core |
| Column sets: ids, titles, widths, limits, order per mode | 677-832 | core, a table of plain structs |
| Panel mode, section and type changes | 866-1033 | core, `BrowserModel` |
| Drill-down, breadcrumb, Back destination and label | 1037-1125 | core |
| "Go to Album" row choice and album stub | 1131-1169 | core |
| Back stack: snapshot, push, restore | 1174-1251 | core |
| Search, paging, stale-answer guard, section loads | 906-1007, 1255-1523 | core. The three search methods and the section loads are the same code per kind; one function each |
| Pasted links and row to highlight | 1530-1625 | core, except focus handling |
| Album, artist, top-track and playlist loads | 1633-1825 | core |
| Status texts and signed-in identity | 1830-1884, 2722-2731 | core |
| Search box timing: trim, 400 ms, leave drill-down first | 1897-1955 | core rule, native timer |
| Cell texts, year, art kind, quality label and colour role | 2000-2150, 2252-2270 | core `cellText(row, column)`; colours as roles |
| Drag planning: which rows, URL order, missing albums, prefetch limit | 2293-2308, 2351-2414, 2442-2452 | core |
| Pasteboard item, data provider, archive | 72-84, 2310-2345, 2416-2436 | native |
| Target playlist choice, new playlist, import calls | 2490-2526, 2877-2895 | fb2k |
| Which command applies, play/add/queue flow | 2530-2720, 2733-2739, 2825-2875, 2897-2922 | core decides, fb2k executes |
| Double click: play or drill down, push the level first | 2456-2488 | core decides |
| Copy URL and share link: list and status text | 2741-2780 | core text, native clipboard |
| Add and remove favourites, status text, reload after 0.5 s | 2782-2823 | core with a delayed timer |
| Auth change, sync start, status and finish; which panel shows them | 1886-1893, 2926-2972 | core state, native controls |
| Row count per mode, load-more trigger, restored search at launch | 599-634, 1959-1970 | core; the view supplies scroll numbers |
| Quality menu titles and tiers, menu order | 638-671 | core list, native menu |
| Row views, cells, image views, menu, layout | 341-594, 636-673, 1974-1996, 2154-2250 | native |
| Duration text | 2976-2981 | core |

## Behaviour that must not change

### Strings

- Track IDs are ASCII digits only (`isTrackID`, resolve service 52-59). Cache and save keys rely on this: `<id>` or `<id>|<QUALITY>`.
- Playlist swaps match paths byte for byte, with every selected spelling kept. No normalization, no case folding (`TidalSaveMenu.mm` 66-98, `TidalLibrarySaver.mm` 103-107).
- Search text is trimmed with `whitespaceAndNewlineCharacterSet`, which includes Unicode spaces. The genre box uses `whitespaceCharacterSet`, then trims `[` and `]`, then sanitizes.
- `isValidCoverID:` allows any Unicode letter or digit plus `-`, although its comment says hex. TIDAL sends hex ids. Narrowing it to ASCII is safe in practice but is a change.
- Log cut-offs count UTF-16 units: 4,096 for the DASH manifest, last 500 for ffmpeg errors. A UTF-8 version must not cut inside a character.
- `stringWithUTF8String:` returns nil for invalid UTF-8, and several callers then skip the item. The C++ version needs an explicit validity check at the SDK boundary.
- Artist matching folds case, diacritics and width (`TrackMatcher`, other slice), and those folded names are inside stored lookup keys. A different folding makes cached answers unreachable.

### Tags and metadata

- Fields written, in this order: TITLE (`displayTitle`), ARTIST (one value per credited artist), ALBUM, ALBUM ARTIST, TRACKNUMBER, DISCNUMBER, TOTALTRACKS, ISRC, BPM (`llround`), DATE, COPYRIGHT, EXPLICIT `1`; info fields `TIDAL_QUALITY` and `TIDAL_TRACK_ID`. Only the decoder writes `TIDAL_QUALITY`; the info reader does not.
- Catalogue length is used only when the decoder gave none.
- DATE is a calendar day in UTC. Model it as year, month, day rather than an instant.
- ReplayGain: stream values beat catalogue values. With the setting off, all ReplayGain is removed, including the inner decoder's.
- The info reader throws on timeout, abort and API error. If it returned normally, foobar2000 would store placeholder tags over good ones. Only an unparsable URL takes the placeholder path.
- Files get `TIDAL_TRACK_ID`, `TIDAL_ALBUM_ID` and `INTAKE_SOURCE=tidal`. Intake and Pull depend on these names.
- The saver's tags are a **different set** from the playlist tags (`tagsForTrack:album:` 937-977). ARTIST is the single `track.artist`, `track` is `n/total` in one field, album, album artist and date come from the album lookup (date falls back to the track), and there is no EXPLICIT and no quality. Do not merge the two builders. ffmpeg gets the keys sorted, with control characters removed.
- An `.m4a` gets its ids through foobar2000's tag writer after ffmpeg, also when the file already existed; only fields that differ are written.
- Codec names are compared exactly in the decoder and case-insensitively in the saver (578).

### Stored keys and formats

- configStore keys, prefix `tidal.`: `preferred_quality`, `debug_logging`, `cache_stream_urls`, `dash_enabled`, `library_root`, `last_save_folder`, `income_folder`, `save_flat`, `genre_map`, `signin_display`, `use_replaygain`, `TI_download_on`.
- Quality numbers 0-4 are stored. The popup order is a separate list. Stored 3 (`HI_RES`) reads as 2.
- `genre_map` is a JSON object string. `NSJSONSerialization` writes `/` as `\/` and keys in no fixed order; both must still parse. Non-string values are skipped, and values are sanitized again on load.
- `tidal_lookup_cache.plist` in the profile is a **binary property list**: cache key → `{s, m, b, k, id, t}`. Found answers never expire; "not found" lasts 30 days. The Mac component must keep reading existing files.
- `JLTidalSearchType` and `JLTidalLastSearch` live in `NSUserDefaults`, not configStore. The Mac side must keep reading them there. So do token expiry, user id, username, email and country (`com.foobar2000.tidal.*`, written by `KeychainHelper`); only the two tokens are in the Keychain. Expiry is a stored `NSDate`, and `distantPast` means "refresh first".
- GUIDs of the input, layout element, preferences page, menu group and all commands. The input and the art extractor share one GUID on purpose.
- Layout aliases in `ComponentInfo.h`; none may be dropped.
- `save_flat` is stored even when the folder picker is cancelled; `last_save_folder` only when a folder was chosen.

### Timing and threads

- Search, resolve and source answers arrive on the main thread, at least one hop after the call, once, and never after quitting starts.
- Wait limits: stream resolve 45 s, metadata 8 s (decoder) or 5 s (info reader), re-resolve 10 s, art 10 s + 15 s, album drop 10 s, album lookup 60 s, tag write 30 s, saver download 300 s, saver metadata 30 s, saver stream resolve 60 s, ffmpeg 5 s between terminate and kill.
- Not every wait polls for abort. The saver's metadata (1105) and stream resolve (1164) waits do not, so Cancel can take up to 30 or 60 s there; the album drop blocks the main thread with no way out before 10 s; the tag write reacts to quit but not to Cancel. The wait for a whole DASH track polls for abort but has no limit of its own.
- The decoder treats a metadata timeout or error as "no metadata" and plays on. The info reader must throw (see Tags).
- `JLTidalStreamResolver` answers **inside the call, on the caller's thread**, on a cache hit or for a track known not to be streamable, otherwise on a network thread, never through main. Callers block on it, some possibly on main. Delivering through main in the C++ version would deadlock them.
- The resolver reads `dash_enabled` before each request, because configStore may be gone when the answer comes. A fall-back to a lower quality still reads it again inside the previous answer (144, called from 159 and 197); passing settings in once per resolve closes that gap. It takes the stream cache epoch before the request, so an answer from before a new sign-in is not cached.
- An abort must leave the decoder as `exception_aborted`. Any other exception makes foobar2000 skip to the next track.
- DASH data: 320 MB cache, 4 segments at a time, 3 attempts at 500/1000 ms, keyed by the **resolved** quality. The stream cache is keyed by the **requested** quality. One assembly per key serves all callers. It stops when no one waits and no prefetch wants it; an abandoned one is never joined, a new one starts. Opening an uncached track abandons other prefetches, unless that track is already being fetched (the waveform seekbar opens it too).
- An assembled track is 50-75 MB. Readers share one buffer; conversion must not add a copy. The progressive reader copies out under the same lock the appending workers take, because the buffer can move when it grows. The reserve is capped at 512 MB and the total at 1 GB.
- Album track lists complete off the main thread, because a drop blocks the main thread while waiting for them. `NSCache` may also evict under memory pressure; a plain bounded map will not.
- The quit order in `TidalInit::on_quit` is deliberate and documented there.
- Tag write, then swap, then batch end, in that order through the main queue.
- Token storage writes the refresh token first and changes nothing else if that fails. A refresh result from before a sign-out or new sign-in is dropped. The "changes nothing if storing fails" rule holds for a new sign-in only: a refresh switches the live session first and ignores a failed store (806-809).
- Refresh: 5 minutes before expiry, at least 60 s from now; 300 s after a transient failure; never again after a rejected grant. A transient failure keeps the session, also at launch and on Reconnect.
- Device code polling runs one request at a time, and an answer for an older code is ignored.

### Playback

- Every input that claims the stream is tried, in this order: extension from the URL, content type, `.m4a`, `.mp4`, `.flac`. The first failure is the one rethrown. Picking only the first claimer made playback fail at random between launches.
- The query string is cut from the URL before any SDK path call; the file itself is opened with the full URL.
- Content types differ on purpose or by history: lookup uses `audio/flac`, the progressive file reports `audio/flac`, the assembled MP4 blob reports `audio/x-flac`. The memory file is local and seekable; the progressive file is remote, has no size and says it cannot seek. Keep each value.
- A seek during a progressive start waits for the whole track, then switches to the MP4 demuxer. `can_seek` stays true.
- After a 403 re-open the decoder must seek back to the decoded position, because `initialize` rewinds. One retry per open, direct URLs only.
- The 403 test reads the exception **text** ("403" or "Forbidden") from foobar2000's HTTP reader.

### Browser

- Ending an edit in the search box runs the search and leaves a drill-down, on loss of focus as well as on Return. `movingFocusFromSearchField` exists only to stop this when a pasted link moves the focus.
- Play, Add and Queue act on the selection for tracks and albums, but on the clicked row first for playlists. Import always uses the selection; Go to Album uses the clicked row first. No command is enabled with an empty selection.
- For albums and playlists the target playlist is chosen when the tracks arrive, not at the click. The import then follows the playlist by GUID, with the insert position taken before it started.
- An active playlist that refuses added items is replaced by one named "Tidal".
- Text dragged from album rows is album links, so a text target never waits for a fetch.

### File operations

- `moveItemAtPath:` fails when the target exists. `std::filesystem::rename` replaces it on POSIX, so the C++ version needs an explicit no-replace move on both platforms. Paths are joined and shortened with `/` (`relPath` 704-707).
- Part files start with a dot, which hides them on the Mac and makes intake skip them. Windows does not hide dot names.

### Oddities found while reading

None was reproduced in the app. Keep each one during extraction, or fix it in a separate commit with a test.

1. **Playlist lock map**: `on_playlist_index_change` writes `g_installedLocks[new]` over whatever is there. When two synced playlists swap places, or neighbouring ones shift up and are notified in ascending order, the first notification drops the second lock's entry, and `removeSyncLock` can no longer remove it. Keying by lock object avoids this.
2. **Abort during a 403 retry**: `tryReopen` ends in `catch (...)`, so an abort inside it returns false and `run` rethrows the original I/O error instead of the abort. In `seek` the same case becomes "Stream expired" (`exception_io_data`).
3. **Art cache**: a request for a key that already failed returns without calling its completion (91 and 124), though the header promises nil. The browser does not notice, because the placeholder stays.
4. **Invalid cover id in the art extractor**: `coverURLForCoverID:` returns nil, and line 101 adds the resulting null pointer to a `std::string`.
5. **Premature-end warning after a seek**: `seek` resets the sample count, so a normal end after seeking can log "Premature EOF". Log only.
6. **Lookup cache**: a record whose `s` or `m` is a string would raise an exception, since `NSString` has no `unsignedIntValue`. A C++ reader should reject the record.
7. **Auth state from a network thread**: the device-code answer (383-405) sets state and codes off the main thread. A C++ version should deliver on main.
8. `JLTidalAuthStateExchangingToken` is handled in the UI but never set.
9. **Refresh timer**: a refresh answer runs `cancelRefreshTimer` on the network thread (810, 307), although the timer belongs to the main run loop.
10. **Device code after a cancel**: the answer at 380-406 is not checked against a cancelled or restarted flow, so it would open the browser and start polling. The current UI disables Cancel in that state, so no way to trigger it was found.
11. **Art failures last for the session**: any failure, also a dropped connection, marks the key failed (164). Only `clearCache` resets it, and nothing calls it.
12. **Artist art sizes**: `coverURLForCoverID:` and the cache key normalize again with the album steps, so artist size 480 would become 640. The browser only asks for 80, which becomes 160, so it does not show.
13. **Favourites**: the status says "Added" or "Removed" before TIDAL answers; a failure is only logged.
14. **Lookup when the token has expired**: the engine tests `isAuthenticated` (313), not `hasSession`, so it answers "unavailable" and does not refresh.

## Dependencies on other components

| Direction | What | Note |
|---|---|---|
| SimPlaylist uses Tidal | `jl_source_provider` (`shared/jl_source_api.h`) | SDK types only; can work on Windows as it is |
| SimPlaylist reads Tidal drags | Pasteboard type `com.foobar2000.tidal.browser.rows`, a keyed archive `{type, urls}` | Mac only. Must stay byte-compatible |
| BPM uses Tidal | `jl_tidal_lookup` (`shared/jl_tidal_api.h`) | The facts struct layout is frozen for v1 |
| Intake reads Tidal's files | Folder layout, dot-prefixed part names, the three tags | Naming rules are in `LibraryLayout`, other slice |
| Playlist Organizer | Playlist name delimiter ` » ` | In `TidalPlaylistSync`, other slice |
| Tidal uses shared | `UIStyles.h`, `PreferencesCommon.h` (AppKit); `component_info.h`, `common_about.h`, `version.h` | Only the last three are usable on Windows |
| Tidal uses its own Core and API | Models, errors, `ResponseParser`, `URLUtils`, `BrowserLogic`, `TrackMatcher`, `LibraryLayout`, `TidalPlaylistSync`, `TidalAPI`, request handles, rate limiter | **Hard prerequisite.** Almost every file here takes `JLTidalTrack` or `NSError` |

`Core/TidalPlaylistSync.mm` calls `installSyncLock`/`removeSyncLock` in Integration, so a Core file depends on this slice. It needs a callback when it moves.

## Facilities needed

| Facility | Used by |
|---|---|
| HTTP client: async, cancellable, timeouts per request and in total, connections per host, status separate from transport error | DASH segments, art, covers, direct downloads, API |
| Main-thread post, serial and concurrent queues, delayed and cancellable timers; fake versions for tests | Nearly everything; the auth flow and source engine most |
| Clock passed in, wall and monotonic | Auth, lookup expiry, timings |
| Cancel token and blocking wait that polls an abort | Decoder, art, DASH, saver |
| Wait for several tasks, with a deadline; drain a worker at shutdown | Album drop, resolve and search per kind, DASH workers, source engine |
| Bounded cache by count and by bytes | Art data, images, album lists, stream resolver metadata |
| Shared immutable byte buffer, and one that grows while read | DASH, memory file |
| JSON read/write | Genre map, API answers passed as dictionaries (resolver, lookup, browser) |
| Property list reader for the old lookup cache | Lookup, Mac only |
| UTC calendar date type and formatting | Tags, album year |
| UTF-8 checks, Unicode trimming, folding | Browser, matcher, saver |
| File system interface: list, exists, make folders, no-replace move, atomic write, UTF-8 paths | Saver |
| Child process: arguments, stderr, terminate then kill | ffmpeg |
| Temp folder and unique file names | ffmpeg input |
| Secure token store, reporting failed writes | Auth |
| Small settings store outside configStore (`NSUserDefaults` on the Mac) | Session details, last search |
| Settings passed in as values | Resolver, decoder, prefetch, saver, preferences |
| Log callback, with a cheap "debug on" test | Everything |
| Cryptographic random bytes and SHA-256 | Browser sign-in (PKCE, Core slice) |
| System country | Auth |
| Error type: domain, code, text, retryable, terminal | Everything that calls TIDAL |
| Open URL, reveal folder, folder picker, clipboard, message box, choice prompt with a text list | Auth, menus, panels |
| Observer list replacing `NSNotificationCenter` | Auth state, sync runner, saver |

The SDK already has `fb2k::inMainThread`, `configStore`, `filesystem`, `completion_notify` and `playlist_manager_v5`; the SDK layer can use them on both platforms. The SDK's `http_client` runs blocking requests for GET and POST and throws `not_implemented` for other types. It has no visible control over timeouts or connections per host, so it does not match what the DASH code needs.

## What the Windows version must supply natively

- Browser panel as a Default UI element: owner-data list, segmented mode controls, search box, breadcrumb, status line, context menu, artwork decoding and drawing.
- Preferences page with the account section, browser sign-in panel and pickers.
- Downloads window that does not take focus, and the sync confirmation dialog. The change list can be long, so it needs a scrollable text area.
- Drag source. The keyed archive does not exist on Windows. Dragging playlist entries needs an OLE data object; whether the target reads TIDAL track paths from it is untested. Promised album lists map to delayed rendering.
- Token storage with DPAPI or Credential Manager. Credential Manager limits the size of one entry; check it against real token lengths.
- HTTP with WinHTTP, timers, thread pool work, `CreateProcess` for ffmpeg, a search for `ffmpeg.exe` (the three Mac paths mean nothing there).
- No-replace moves, hiding part files by attribute, long paths, and names Windows reserves (`CON`, `NUL`). `sanitizeComponent` already replaces the characters Windows forbids, according to its header.
- System country when no country was stored with the session.
- Storage for the last search and search type: configStore is the natural place.

- The 403 retry depends on the wording of foobar2000's HTTP errors; check what the Windows version throws.
- The About text names Keychain; the Windows text must differ.

Untested on Windows: whether foobar2000 passes `tidal://track/...` paths to an input the way the Mac version does, and which MP4 and FLAC inputs accept a memory file or a non-seekable remote file. Test both with a stub input before porting any UI.

## Suggested order of extraction

Each step ends with the Mac component building and its tests passing. Steps 2 and later assume the models, errors and URL helpers from the Core slice are already plain C++. Until then, a thin Obj-C wrapper keeps today's class names for callers.

1. **Rules that need no models.** `ArtUrls`, `PrefsModel` duration and token texts, `DownloadSession`, `SaveMenu` texts, `PlaybackOpenPolicy`, `BrowserText`. Write tests first; most of this has none.
2. **SDK files that are nearly clean.** Playlist lock, GUID header, memory file, share menu, link resolver. This proves the shared `fb2k` folder in the Xcode generator, which globs only `src/*`, and in the Windows CMake build.
3. **Facilities**: HTTP interface, executor and timers with fakes, cancel token, byte buffers. The Mac side implements them on `NSURLSession` and GCD.
4. **DASH cache.** Add tests with a fake HTTP client first: coalescing, abandoned download, retry, in-order append, failure while a reader waits. Then `DashFlacFile`.
5. **Search, resolve, source engine.** Best covered by tests, so convert them as one step: port `SearchServiceTests` and `SourceEngineTests` alongside and keep the contract checks identical.
6. **Stream resolver and album track store.**
7. **Auth flow.** Write tests against the current behaviour first: polling, denial, expiry, single-flight refresh, sign-out during a refresh, failed storage. Losing a session costs the user a new sign-in, so do this alone.
8. **Decoder, info reader, art extractor, prefetch, provider shell.** Needs a hands-on check: gapless change, seek before the download ends, expired link, skip during open.
9. **Lookup engine**, with the property list reader kept on the Mac side and a fixture made from a real cache file.
10. **Library saver**, in three parts: tags and genre map, the batch engine with a fake file system, then the platform pieces.
11. **Sync runner and preferences model.**
12. **Browser model.** First columns and cell texts, then back stack and navigation, then loading and paging, then command and drag planning. The Mac controller shrinks at each part and stays usable.

Steps 1, 2 and 3 do not depend on each other. Steps 9 to 12 are independent once 3, 5 and 6 are done, except that the browser uses the sync runner.
