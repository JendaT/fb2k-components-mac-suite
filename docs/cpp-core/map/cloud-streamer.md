# Cloud Streamer

Slice: `extensions/foo_jl_cloud_streamer_mac`, all 63 non-test source files under `src/` (9,145 lines), read in full at `492ccaa1`. `src/shared` is a link to the repo's `shared/` and is not counted. Nothing was built or run, except one read-only script that asked Foundation how it treats some addresses and JSON (macOS 27.3.1, marked "probed" below).

Classes: P already plain C++, M mechanical conversion, S split, F SDK layer for both platforms, N native only.

Target paths are a proposal in the Vectorscope plan's layout: `C/core` = `shared/cloud_streamer/core`, `C/fb2k` = `shared/cloud_streamer/fb2k`, `common` = the suite-wide library, `mac` = stays in the component's `src`.

"C/F/N" is the estimated number of today's lines that end up in core, fb2k and platform. Totals: **core 5,766, fb2k 1,989, platform 1,390**. Code replaced by a common facility (dispatch queues, locks, JSON navigation) is counted with the logic it serves. Line numbers refer to the file in the row. "Tests" counts the `CHECK` calls in the suite, without the macro's own definition. All eleven suites are `.mm` files; those that move to core need a `.cpp` form to run on Windows.

## Files

### Core

| File | Lines | Class | C/F/N | Target file | What blocks it | Tests |
|---|---:|---|---|---|---|---|
| CloudConfig.h | 100 | S | 30/70/0 | `C/core/CloudSettings.h`, `C/fb2k/CloudConfig.h` | Key names, enums and defaults 16-40 are core. The accessors and `logDebug` need the SDK. Core files call `logDebug`, so they need a log callback | none |
| CloudConfig.mm | 172 | S | 15/130/27 | `C/fb2k/CloudConfig.cpp`, `mac/Platform/YtDlpLocations.mm` | Key, `getConfig*`/`setConfig*` and accessors 13-147 are SDK only. `getYtDlpPath` 85-95 looks for yt-dlp whenever the setting is empty, and stores what it finds. `detectYtDlpPath` 149-170: the "first existing executable of a list" rule is core, the list and file checks are platform | none |
| CloudErrors.h | 86 | P | 86/0/0 | `C/core/CloudErrors.h` | nothing | through others |
| CloudRowMapper.h | 21 | M | 21/0/0 | merged into `C/core/CloudSourcePolicy.h` | Exists only to turn `CloudTrack` into strings. Goes away once `CloudTrack` is a struct | CloudSourceEngineTests |
| CloudRowMapper.mm | 31 | M | 31/0/0 | merged, as above | the same | CloudSourceEngineTests |
| CloudSourcePolicy.h | 219 | M | 219/0/0 | `C/core/CloudSourcePolicy.h` | Code is plain C++, but it includes `jl_source_api.h`, which includes the SDK. Only its enums and `jl_kind_bit` are used: move them to an SDK-free `shared/jl_source_types.h` that the API header includes | CloudSourcePolicyTests (80) |
| CloudTrack.h | 38 | M | 38/0/0 | `C/core/CloudTrack.h` | `NSString`, Obj-C class | none of its own |
| CloudTrack.mm | 68 | M | 68/0/0 | `C/core/CloudTrack.cpp` | `NSString`. `formattedDuration` prints with `long`, 32 bits on Windows | `formattedDuration`: none |
| MetadataCache.h | 97 | M | 97/0/0 | `C/core/MetadataCache.h` | `NSDictionary`, `dispatch_queue_t` | none |
| MetadataCache.mm | 393 | S | 373/0/20 | `C/core/MetadataCache.cpp`, `C/core/MetadataCodec.cpp`; path from the platform | Core: load and version check 88-118 and 158-174, save 120-156, prune 176-197, codec 199-271, touch 273-279, public methods 281-391. Platform: folder 70-86. Blocks: JSON, serial queue with a delayed job, atomic file write, clock | none |
| MixcloudParser.h | 72 | M | 72/0/0 | `C/core/MixcloudParser.h` | `NSData` arguments only | MixcloudParserTests (44) |
| MixcloudParser.mm | 236 | M | 236/0/0 | `C/core/MixcloudParser.cpp` | JSON, percent encoding, UTF-8 check | MixcloudParserTests (44) |
| RangeReader.h | 88 | M | 88/0/0 | `C/core/RangeReader.h` | `NSData` in `RangeResponse` and `load`; use a shared pointer to immutable bytes | RangeReaderTests (43) |
| RangeReader.mm | 191 | M | 191/0/0 | `C/core/RangeReader.cpp` | The same. Threads, locks and clock are already `std` | RangeReaderTests (43) |
| SearchJobCore.h | 82 | P | 82/0/0 | `C/core/SearchJobCore.h` | nothing | SearchJobCoreTests (23) |
| StreamCache.h | 95 | M | 95/0/0 | `C/core/StreamCache.h` | `NSMutableDictionary`, GCD | none |
| StreamCache.mm | 211 | M | 211/0/0 | `C/core/StreamCache.cpp` | An Obj-C wrapper object and a serial queue; a map under a mutex does the same. Take the clock as an argument | none; `youTubeLinkTTL` is in URLUtilsTests |
| ThumbnailCache.h | 97 | M | 97/0/0 | `C/core/ThumbnailCache.h` | `NSData`, `NSURLSession`, GCD | none |
| ThumbnailCache.mm | 391 | S | 346/0/45 | `C/core/ThumbnailCache.cpp`, `C/core/ThumbnailPolicy.cpp` | Core: file name 73-98, age rule 106-129, fetch rules 131-180, one download per address, answer check and fan-out 182-277, remove and clear 279-302, prune plan 304-361, counts 363-389. Platform: session setup 24-41, folder 56-71. Blocks: HTTP, SHA-256, directory listing with times, atomic write, main-thread post | none |
| TrackInfo.h | 198 | P | 198/0/0 | `C/core/TrackInfo.h` | nothing | CueSheetTests (17) |
| TrackTagMapper.h | 59 | P | 59/0/0 | `C/core/TrackTagMapper.h` | nothing | TrackTagMapperTests (32) |
| TrackTagMapper.mm | 94 | P | 94/0/0 | `C/core/TrackTagMapper.cpp` | `#import` and the suffix | TrackTagMapperTests (32) |
| URLUtils.h | 93 | P | 93/0/0 | `C/core/URLUtils.h` | nothing | URLUtilsTests (46) |
| URLUtils.mm | 436 | M | 436/0/0 | `C/core/URLUtils.cpp`, `common` URL reader | Four functions at the end use `NSURL`: `extractHost`, `extractPath`, `extractQueryValue`, `decodeURLComponent` (392-434). The rest is plain; `<cstring>` is missing | URLUtilsTests (46), little on odd addresses |
| YouTubeLink.h | 35 | P | 35/0/0 | `C/core/YouTubeLink.h` | nothing | URLUtilsTests |
| YtDlpParser.h | 48 | P | 48/0/0 | `C/core/YtDlpParser.h` | nothing | YtDlpParserTests (75) |
| YtDlpParser.mm | 337 | M | 337/0/0 | `C/core/YtDlpParser.cpp` | JSON reading 16-263. `parseErrorOutput` 266-335 is plain already | YtDlpParserTests (75) |

### Services

| File | Lines | Class | C/F/N | Target file | What blocks it | Tests |
|---|---:|---|---|---|---|---|
| CloudSearchDispatcher.h | 104 | M | 104/0/0 | `C/core/CloudSearchDispatcher.h` | Blocks, `NSError`, `NSArray`. The error needs a struct: mapped code, raw code, network down, message | CloudSearchDispatcherTests (51) |
| CloudSearchDispatcher.mm | 186 | M | 186/0/0 | `C/core/CloudSearchDispatcher.cpp` | Six serial queues and a main-thread post, both behind a common executor | CloudSearchDispatcherTests (51) |
| CloudSearchService.h | 37 | M | 37/0/0 | `C/core/CloudSearchService.h` | Foundation types | none |
| CloudSearchService.mm | 127 | M | 127/0/0 | `C/core/CloudSearchService.cpp` | Turns backend results into `CloudTrack`s 19-83; the rest wires the dispatcher | none |
| CloudSourceEngine.h | 104 | F | 0/104/0 | `C/fb2k/CloudSourceEngine.h` | `CloudSearchJob`, `NSArray`, blocks. Uses `metadb_handle_list` and the source API's service classes | CloudSourceEngineTests (137) |
| CloudSourceEngine.mm | 331 | F | 0/331/0 | `C/fb2k/CloudSourceEngine.cpp` | The same, and `dispatch_async` in `hop` 56-60. Already runs against a fake SDK, so it is testable without a host | CloudSourceEngineTests (137) |
| CloudTrackSeeder.h | 22 | M | 22/0/0 | `C/core/CloudTrackSeeder.h` | `CloudTrack` | none |
| CloudTrackSeeder.mm | 37 | M | 37/0/0 | `C/core/CloudTrackSeeder.cpp` | Follows the two caches | none; `seedInfoFor` is in CloudSourcePolicyTests |
| MixcloudAPI.h | 71 | M | 71/0/0 | `C/core/MixcloudAPI.h` | an unneeded Foundation import | none |
| MixcloudAPI.mm | 240 | S | 155/0/85 | `C/core/MixcloudAPI.cpp` on the common HTTP interface | Core: checks, request text and headers 38-75 and 158-190, deadline and abort rule 97-113 and 212-219, error mapping 115-150 and 221-237. Platform: `isNetworkDownError` 20-30, `NSURLSession` and semaphore blocks 77-95 and 192-210 | none; its parser is tested |
| RangeFetch.h | 17 | M | 17/0/0 | `C/core/RangeFetch.h` | nothing itself | none |
| RangeFetch.mm | 60 | S | 22/0/38 | `C/core/RangeFetch.cpp` on the common HTTP interface | Core: range and encoding headers, filling the response. Platform: a session without cookies or disk cache, 15 s idle and 30 s total | none |
| StreamResolver.h | 90 | M | 90/0/0 | `C/core/StreamResolver.h` | `NSMutableSet`, GCD | none |
| StreamResolver.mm | 337 | M | 337/0/0 | `C/core/StreamResolver.cpp`, `C/core/MixcloudChapters.cpp` | Set and serial queue become a set under a mutex; background jobs need the executor. Singletons (yt-dlp, Mixcloud, caches) should become interfaces, so it can be tested. The tracklist merge 192-233 is a pure function | none |
| YtDlpProcess.h | 42 | P | 42/0/0 | `C/core/YtDlpProcess.h` (the interface) | nothing | YtDlpProcessTests (33) |
| YtDlpProcess.mm | 205 | S | 30/0/175 | `common` child process, one per platform; `C/core/YtDlpEnvironment.cpp` | Core: PATH list 67-77 with separator and folders passed in, "not UTF-8 gives empty text" 58-62. Platform: `NSTask`, pipes, `kill`, the table of running processes | YtDlpProcessTests (33), run shell scripts, so Mac only |
| YtDlpWrapper.h | 144 | P | 144/0/0 | `C/core/YtDlpWrapper.h` | `<vector>` arrives through other headers | none |
| YtDlpWrapper.mm | 349 | S | 324/0/25 | `C/core/YtDlpWrapper.cpp`; path rule from the platform | Core: validation and its stored result 67-156, argument lists 158-229, end and exit code to error 231-290, search 292-347. Platform: allowed folders and file checks 29-63. Also blocked by `CloudConfig::getYtDlpPath`/`setYtDlpPath` (SDK): pass the setting in. `std::min`/`max` without `<algorithm>` | none |

### Integration

| File | Lines | Class | C/F/N | Target file | What blocks it | Tests |
|---|---:|---|---|---|---|---|
| CloudAlbumArt.h | 37 | F | 0/37/0 | `C/fb2k/CloudAlbumArt.h` | nothing | none |
| CloudAlbumArt.mm | 166 | F | 0/166/0 | `C/fb2k/CloudAlbumArt.cpp` | Semaphore wait 93-116, file path as `NSString` and reading the file into `NSData` 85-88 and 115-124 | none |
| CloudInputDecoder.h | 113 | F | 0/113/0 | `C/fb2k/CloudInputDecoder.h` | nothing | none |
| CloudInputDecoder.mm | 484 | S | 60/424/0 | `C/fb2k/CloudInputDecoder.cpp`, `C/core/PlaybackPolicy.cpp` | Core: `freshLink` with a lookup and a clock passed in 38-71, "403 or Forbidden means expired" 304-309, address to internal address 150-164 and 362-369, which links are ours 403-423. Blocks: GCD, `NSDate`, `NSThread`; `<cstring>` is missing | `youTubeLinkWait` and the mapper only |
| CloudLinkResolver.h | 17 | F | 0/17/0 | `C/fb2k/CloudLinkResolver.h` | nothing | none |
| CloudLinkResolver.mm | 93 | S | 20/73/0 | `C/fb2k/CloudLinkResolver.cpp` | No Obj-C in it. The accept rule 23-49 is **not** the input's: the resolver refuses an internal address that is no track, `CloudInputEntry::is_our_path` takes every internal address (`CloudInputDecoder.mm` 409). They agree on web addresses only. Keep two core functions, or one with a flag | URLUtilsTests for the parser |
| CloudSourceProvider.h | 25 | F | 0/25/0 | `C/fb2k/CloudSourceProvider.h` | nothing | none |
| CloudSourceProvider.mm | 149 | F | 0/149/0 | `C/fb2k/CloudSourceProvider.cpp` | `JLNetworkReachability`, `NSString` in one hook | Engine and policy tests cover what it calls |
| ComponentInfo.h | 26 | F | 0/26/0 | `C/fb2k/CloudComponentInfo.h` | nothing; put all GUIDs here | none |
| Main.mm | 179 | S | 0/112/67 | `C/fb2k/CloudInit.cpp`, `mac/Integration/Main.mm` | F: About text 34-54, start and quit order 59-111, and a line on stderr when the binary loads 23-32. N: `preferences_page` 114-140 and `ui_element_mac` 142-179, both return an `NSViewController` | none |
| RangedStreamFile.h | 44 | F | 0/44/0 | `C/fb2k/RangedStreamFile.h` | nothing | none |
| RangedStreamFile.mm | 57 | F | 0/57/0 | `C/fb2k/RangedStreamFile.cpp` | only the suffix, once `RangeReader` has no `NSData` | none; the reader is tested |

### UI and top level

| File | Lines | Class | C/F/N | Target file | What blocks it | Tests |
|---|---:|---|---|---|---|---|
| UI/CloudBrowserController.h | 52 | S | 10/0/42 | `C/core/CloudBrowserModel.h`, header stays | The state enum | none |
| UI/CloudBrowserController.mm | 815 | S | 190/87/538 | `C/core/CloudBrowserModel.*`, `C/fb2k/AddToPlaylist.cpp`, view stays | Core: see "Browser model" below. F: `CloudTrackImportNotify` and `addTrackToPlaylist:` 508-594. N: table, cells, constraints, drag image, pasteboard | none |
| UI/CloudPreferencesController.h | 14 | N | 0/0/14 | stays | AppKit header | none |
| UI/CloudPreferencesController.mm | 324 | S | 45/0/279 | `C/core/CloudPrefsModel.*`, view stays | Core: choice lists 139 and 160, load and save rules 209-226, path status 279-306, cache texts 308-318. N: layout, file picker, alert, colours | none |
| Prefix.pch | 35 | N | 0/0/35 | stays | Mac build only. It hides missing includes | none |
| fb2k_sdk.h | 24 | F | 0/24/0 | `C/fb2k/` or the common SDK header | Sets `FOOBAR2000_HAVE_CFG_VAR_LEGACY`. No `cfg_var` is used here; check that it can go | none |

### Browser model (from CloudBrowserController.mm)

One plain struct that takes events and returns the new state plus a list of effects (start search, cancel, reload, save setting, start timer).

| Part | Lines |
|---|---|
| Saved service, valid range, default SoundCloud | 120-122 |
| Restore the last search on open, and run it | 156-160 |
| State changes, status text ("1 result", "2 results"), button text, spinner | 338-374 |
| Placeholder, service change clears and searches again | 376-399 |
| Search start, one job per panel, how each end is handled | 403-462 |
| Search button: search or cancel | 470-482 |
| Row check, internal address first and web address second | 488-506, 545-548, 740-746 |
| "Title - Artist" text, duration text | 690-706 |
| Typing: 0.5 s delay, empty field clears | 760-783 |
| Enter adds, Cmd+Enter and double-click add and play, Esc cancels or clears | 484-486, 787-813 |
| Adding and starting a drag both seed the metadata cache and start the cover download first | 540-542, 717-721, 735-736 |
| Row 44, artwork 40, columns 48 / flexible from 100 / 60, search limits 50 rows and 30 s | 80-89, 277-301 |

What stays on screen is part of the state: a new search, a cancel and an error all keep the old rows; only an empty query, a service change, Esc outside a search and a successful answer replace them. Esc and an empty field don't forget the saved last search, so the next panel runs it again.

## Behaviour that must not change

### Addresses and strings

- Internal addresses are playlist paths and cache keys: `mixcloud://user/slug`, `soundcloud://user/slug`, `youtube://<11 characters>`. Users have them in saved playlists.
- They hold **decoded** UTF-8: `%C5%99` in a web address becomes `ř`. The web address built from one is not encoded again before it goes to yt-dlp.
- No Unicode normalization and no case folding anywhere. `NSDictionary` compares keys literally, so a byte-wise `std::string` key behaves the same. Do not add NFC here.
- The internal schemes and the hosts are compared case-sensitively: `WWW.Mixcloud.com` is not ours, because `NSURL` keeps the host's case (probed). The scheme of a web address is never looked at, so `HTTPS://www.mixcloud.com/a/b` is ours (probed), and so is any other scheme with that host.
- **Decoded twice**: a web address is decoded when it becomes an internal one, and `parseURL` decodes the internal one again. A slug that holds a literal `%41` changes on the way to yt-dlp.
- The input uses an internal address as it was given as the cache key; it doesn't normalize it. `mixcloud://u/s` and `mixcloud://u/s/` are two entries.
- `NSURL` details the replacement must match (probed):
  - `path` is decoded, `%2F` becomes a separator, and one trailing slash is dropped
  - `%23` and `%3F` in the path become `#` and `?` in the slug; a real `#...` or `?...` is cut off, `;...` stays
  - `..` stays, port and user are not part of the host; an encoded host is decoded (`www%2Emixcloud.com` is ours)
  - an address without a scheme has no host
  - a leading space makes the whole address invalid
  - spaces, non-ASCII letters and a broken `%zz` in the path are accepted and kept
  - `%FF` (not UTF-8) gives no path at all, so the link is not a track
  - `+` in a query stays `+`; a `v` without a value counts as empty
- Removing percent encoding from an internal address is all or nothing: one bad sequence leaves the whole text as it was.
- An internal address keeps `?...` as part of its slug. A web address loses it.
- More than two path parts still make a track from the first two. `sets` and `playlists` are playlists; the word lists in `parseMixcloudURL` and `parseSoundCloudURL` differ, and so does their order against the playlist test.
- `stringWithUTF8String:` gives nil for bad UTF-8, which today means "no query", "not launched" or "skipped". C++ needs an explicit check at the same places.
- The search text is trimmed with `whitespaceAndNewlineCharacterSet`, which includes Unicode spaces.
- The Mixcloud query escapes `\` first, then `"`, and encodes everything outside `A-Z a-z 0-9 - . _ ~`.

### JSON

- A value counts only when it has the right type; null gives empty text or 0. Entries without a title and address are dropped.
- `NSJSONSerialization` (probed): rejects `NaN`, `1e400`, half a surrogate pair and trailing text; accepts a byte order mark and a trailing comma. Booleans pass the `NSNumber` test, so `true` reads as 1. The parser chosen may be stricter about the comma, but must reject the rest cleanly, without exceptions getting out.
- With a doubled key the first value wins (probed). Most C++ parsers keep the last. Not relevant for yt-dlp's or Mixcloud's own output.
- An `errors` key in a Mixcloud answer is a failure even when its value is null.
- yt-dlp's output passes through `c_str()`, so it ends at a NUL byte.

### Metadata cache file

- `~/Library/Application Support/foobar2000-v2/CloudStreamer/metadata_cache.json`, which is not the foobar2000 profile folder. Keep it on the Mac.
- Shape: `{"version": 1, "entries": {address: {...}}}` with `internalURL, webURL, service, title, artist, album, uploader, description, duration, thumbnailURL, uploadDate, tags, lastAccess`.
- `service` is the enum's number (Unknown 0, Mixcloud 1, SoundCloud 2, YouTube 3): append only. `lastAccess` is Unix time as a double.
- The present writer indents and escapes `/` as `\/`, in no fixed key order. The new reader must take that, and an older Mac version must be able to read what the new writer makes.
- **Chapters are not stored.** After a restart, or on a stream cache hit, a mix has no CUESHEET until it is looked up again.
- Limits: 5,000 entries; pruning removes the excess plus 100, oldest first. Saves are gathered over 5 s; clearing saves at once; quitting saves when needed. Reading an entry counts as use and also causes a save.
- Entries are kept as whole dictionaries, so a key this version doesn't know survives loading, use and saving. A struct drops it.
- A file with any other version, newer ones too, is taken as it is and saved again as version 1.
- Text that isn't UTF-8 leaves its key out of the entry; in a tag it raises an exception today.
- `setIfAbsent` never waits and never replaces a fuller entry. It runs on the main thread for whole pages.

### Other stored data

- configStore, prefix `foo_jl_cloud_streamer.`: `ytdlp_path`, `mixcloud_format`, `soundcloud_format`, `cache_stream_urls`, `debug_logging`, `stream_cache_ttl_mixcloud`, `stream_cache_ttl_soundcloud`.
- `NSUserDefaults`, not configStore: `CloudBrowserLastSearch` and `CloudBrowserSelectedService` (0 SoundCloud, 1 Mixcloud, 2 YouTube). This numbering differs from `CloudService`; don't merge the two enums.
- Thumbnails: `~/Library/Caches/com.foobar2000.CloudStreamer/thumbnails/<SHA-256 of the address>.<jpg|png|webp|gif>`, 30 days, 100 MB. The extension comes from a text search in the address, not from the data.
- A thumbnail answer is accepted without looking at the HTTP status: anything whose `Content-Type` contains `image`, or that has none, is stored.
- `fetch` and `fetchData` answer **inside the call, on the caller's thread**, when the image is on disk or the cache isn't ready; only a download answers on the main thread. The header says main thread for all.
- GUIDs of the input, both sources, the preferences page and the layout element. The album art extractor must have the input's GUID. Layout aliases may not be dropped.
- The stream cache is memory only: 4 h Mixcloud, 2 h SoundCloud, 1 h otherwise; YouTube until 5 minutes before the link's own end.

### Tags

- Order and rules in `TrackTagMapper::map`: ALBUM falls back to the title, ALBUM ARTIST to the uploader, GENRE never for YouTube, unknown service reads as SoundCloud.
- DATE is copied as it comes (`YYYYMMDD`, or a year for some YouTube songs).
- CUESHEET text: frames are cut, not rounded; quotes are written `\"`; minutes may pass 99.

### Threads and time

- Search and source answers come on the main thread, at least one hop after the call, once, never after quitting starts, in the order they were posted. The Mac executor should keep using the main dispatch queue.
- One serial queue per (client, service), so the browser and SimPlaylist never wait for each other.
- Limits: browser 30 s; Mixcloud source 12 s; SoundCloud source 28 s under a 35 s host limit; metadata 60 s; version check 5 s. An abort is seen within 100 ms.
- Quit order in `CloudStreamerInit::on_quit`: sources, searches, processes, resolver, then caches. `YtDlpWrapper`, the process table and the source engines are never destroyed, on purpose.
- `RangeReader`: 512 KB pieces, one ahead, 32 kept, 3 attempts, one new link per load after a 403, and the same size or failure. Its message for a refused link must not contain "403": the decoder would restart the track.
- `RangeReader` also: an answer is waited for 30 s, breaks of 250 and 500 ms between attempts, no second attempt after 404 or 416.
- yt-dlp arguments, including `-f` for YouTube only. Results are limited to 1-50.
- Ending yt-dlp: SIGTERM, 1 s, SIGKILL, 1 s. After a normal end the pipes get 2 more seconds, since a child of yt-dlp may hold them open.
- The set of running lookups only stops a second **prefetch**. `resolve` never joins a running lookup, so playing a link while it is prefetched runs yt-dlp twice.
- The Mixcloud tracklist request has a 30 s idle limit and no total one, and a prefetch gives it no abort. Today a worker still in it simply dies with the process. An executor that joins its threads at quit would wait for it: end requests at quit, or don't join.
- `m_shutdown` and `m_initialized` in the resolver and the caches are plain `bool`s read from several threads. Make them atomic.

### Oddities found while reading

From reading only; none was reproduced in the app. Keep each during extraction, or fix it in a separate commit with a test.

1. **Uninitialized numbers**: `MixcloudTrackInfo::duration` and `MixcloudSection::startSeconds` have no default, and the parser leaves them alone when the field is missing or not a number. Such a duration goes into the metadata cache, and `NSJSONSerialization` raises an exception on NaN or infinity.
2. **Unchecked JSON types** that would raise an Obj-C exception: `json[@"data"][...]` when `data` is null (`MixcloudParser.mm` 72, 182), a `format_id` that isn't text (`YtDlpParser.mm` 106), and wrong types in the metadata cache file (`dictToTrackInfo`).
3. **Abort doesn't reach the lookup**: `CloudInputDecoder::open` and the album art reader pass their own flag to `resolve`, and nothing sets it when foobar2000's `p_abort` fires. Stopping can wait for yt-dlp, up to 60 s. `freshLink` does it right.
4. **Settings with no effect**: both format choices, `cache_stream_urls` and both cache times are stored but never read by playback. The format popups also offer three choices where the enums have two. The Windows page shouldn't copy them without a decision.
5. **Search goes on after clearing**: emptying the field, or changing the service with an empty field, doesn't cancel the running search. Its results then appear under an empty field.
6. **Wrong cover possible**: the artwork cell captures the track id "for validation" but never compares it, so a late image can land in a reused cell.
7. **Path rule**: allowed folders are tested as a text prefix, so `/usr/local/bin/../x` passes.
8. **Album art on the main thread**: a first download answers through the main queue. If foobar2000 ever asked on the main thread, the wait would not end.
9. **`ThumbnailCache::prune` is never called**, so the 100 MB limit isn't applied. Expired files go only when asked for again.
10. **Retry after a 403**: `tryReopen` catches everything, including an abort, and starts the track from the beginning.
11. **Thumbnail count after "Clear All Caches"** is read before the queued deletion has surely finished.
12. **No results, old rows**: yt-dlp searches report an empty answer as an error, Mixcloud as an empty list. So a SoundCloud or YouTube search without hits goes to the error state and leaves the previous rows under "No results found"; a Mixcloud one clears them.
13. **Cancel can be undone by the typing delay**: the Cancel button and Esc don't stop a waiting delay timer, which then starts the search again.
14. **Tracklist request isn't escaped**: `buildTracklistQuery` puts user and slug into the JSON as they are, so a `"` or `\` in an address breaks the request.
15. **Preferences check**: answers of two checks can arrive in the wrong order, and checking a wrong path also clears the wrapper's stored valid one.
16. **Two path lists**: MacPorts' folder is allowed for yt-dlp but not searched by `detectYtDlpPath`. Clearing the path in Preferences brings the found one back on the next read.
17. **`keyDown:`** reads the first character without checking that there is one (dead keys).

Not used by any caller: `extractStreamURL`, `getFormatString`, `resolveAsync`, `getMetadata`, `cancelPrefetch`, `purgeExpired`, `expiredCount`, `remove` in all three caches, `MetadataCache::flush` and `diskUsage`, `StreamCacheEntry::isExpired` and `timeRemaining`, `YtDlpWrapper::setYtDlpPath`, `getYtDlpPath` and `clearPath`, `CloudConfig::isCacheEnabled` and `getStreamCacheTTL` with their setters, `ThumbnailResult::mimeType`, the browser's `searchResults` and `transparentBackground` (never set), `errorToString`, `kCloudErrorField`, `TrackInfo::getDisplayTitle` and its stream expiry helpers. Deleting them first saves converting them.

## Dependencies on other components

| Direction | What | Note |
|---|---|---|
| SimPlaylist uses Cloud Streamer | `jl_source_provider` in `shared/jl_source_api.h` | Frozen v1, SDK types only. Moving its enums to another header must not change names, values or layout. Its size checks should also hold on 64-bit Windows; the first build there will tell |
| SimPlaylist knows the sources | Both source GUIDs as text in `Core/SearchSession.h` | Fixes their order |
| SimPlaylist takes drags | URL and plain text on the pasteboard | Its plain text test lists `soundcloud://` and `mixcloud://`, not `youtube://` (`SimPlaylistDropPayload.mm` 68-72). The browser also writes the URL type; whether that is enough was not tested |
| Shell | Layout name `cloud_browser` | In its drawer |
| Cloud Streamer uses shared | `UIStyles.h`, `PreferencesCommon.h`, `NetworkReachability` | Apple only |
| | `common_about.h`, `version.h`, `component_info.h`, `jl_source_api.h` | Usable on Windows |
| Build | `generate_xcode_project.rb` lists only `src/{Core,Services,UI,Integration,shared}` without subfolders; `run_tests.sh` names each file and compiles as `gnu++20` with Foundation | Both must learn the new folders |

Nothing here depends on another component's private code, so this component can be converted on its own once the common library exists. Tidal needs the same HTTP, executor and byte buffer pieces, and its source engine has the same shape.

## Facilities needed

| Facility | Used by |
|---|---|
| JSON read and write: typed lookups, UTF-8 check, no exceptions out | Parsers, metadata cache |
| URL reader with the rules above, percent encoding and decoding | URLUtils, Mixcloud query |
| HTTP: async, cancellable, idle and total time limits, headers both ways, status separate from transport error, "network is down" as its own error, no cookies or cache on request. Also what `NSURLSession` does unasked: redirects, decompression (but not for ranges), system proxy | Mixcloud, ranges, thumbnails |
| Executor: main-thread post in order, serial queues, background jobs, delayed job; a fake one for tests | Dispatcher, engine, resolver, both caches |
| Blocking wait that polls an abort check every 50-100 ms, with an optional deadline | Decoder, album art, Mixcloud, process |
| Clock passed in (steady and Unix) | Caches, resolver, link wait |
| Child process: both pipes, abort, timeout, forced end, end all at quit | yt-dlp |
| Shared immutable byte buffer | RangeReader, thumbnails |
| Files: read whole, atomic write, list with size and time, delete, create folders, "is an executable file", UTF-8 paths, cache and data folders | Both disk caches, album art, yt-dlp path |
| Settings store: configStore behind an interface core can use, and the browser's two `NSUserDefaults` values | yt-dlp wrapper, `logDebug`, browser |
| Environment variables and the PATH separator | yt-dlp |
| SHA-256 | Thumbnail names |
| UTF-8 check and Unicode trimming | Search text, process output |
| Log callback | Everything in core that calls `logDebug` |
| Reachability; says "reachable" until the first real answer (`NetworkReachability.mm` 58) | Source state and errors |
| Image decoding and a UI timer (platform side) | Browser |

The SDK has `http_client` on both platforms. It would do for the Mixcloud calls, but the headers read here show no control over timeouts or cookies, so keep `NSURLSession` on the Mac and use the common interface.

## What the Windows version must supply natively

- **Browser panel** as a Default UI element: service choice, search field with delay, virtual list with artwork, text and duration, status line, keys, dragging out internal addresses, dark mode, DPI. Ctrl+Enter in place of Cmd+Enter.
- **Preferences page**: path with file picker, status, choices, cache counts, clear button.
- **Running yt-dlp**: `CreateProcessW` with correct quoting of the search text, no console window, both pipes read at once. There is no SIGTERM. The packaged `yt-dlp.exe` starts a second process, so put it in a job object that ends both. This needs a test on Windows.
- **Text encoding of yt-dlp's output** through a pipe may follow the system code page. The code treats anything that isn't UTF-8 as empty, which would lose error messages. Needs a check; asking yt-dlp for UTF-8 is the likely fix.
- **Where yt-dlp may live**: the Mac rule (three package manager folders) is also the security rule. Windows needs its own list, for example winget, Scoop and a chosen file. This is a decision for the user.
- **deno in PATH** for YouTube, with `;` as separator and Windows folders.
- HTTP (WinHTTP), reachability, SHA-256, file and folder functions behind the common interfaces. Suggested places: metadata in the foobar2000 profile, thumbnails in local app data.
- **Settings in `NSUserDefaults`** go to configStore on Windows, for example `foo_jl_cloud_streamer.browser_last_search`.
- **Image decoding** for the list. YouTube covers may be WebP, which Windows decodes only with an extra codec. The SDK marks its own loader (`imageLoaderLite`) as deprecated and points to WIC, so test this on a clean Windows.
- **Stopping threads**: caches and the resolver are function-local statics whose destructors call `shutdown`. In a Windows DLL those run while it unloads, when waiting for a thread can hang. Stop everything in `on_quit` and leave nothing to destructors.
- **Compiler differences to test**: `windows.h` defines `min` and `max` (set `NOMINMAX` before the SDK header; `CloudInputDecoder.mm` 68 uses `std::min`). `^` in `std::regex`, used for the yt-dlp version, may also match after a line break in Microsoft's library.
- **Expired links**: the restart after a 403 depends on "403" or "Forbidden" in the text of foobar2000's own exception. What the Windows version writes there is untested.
- **Playback** through foobar2000's own inputs: which Windows inputs take the MP4 file named `stream.m4a`, and the SoundCloud and Mixcloud links, is untested.

## Suggested order of extraction

Each step leaves the Mac component building with its tests passing.

1. **Pin down behaviour.** Add tests against today's code: the address cases above, `formattedDuration`, the metadata file (read a real old file, write, read again), thumbnail names and prune choice, resolver rules, yt-dlp arguments and error mapping. Give the two uninitialized numbers a default. Delete the unused functions.
2. **Move the plain files** to `C/core`: CloudErrors, SearchJobCore, TrackInfo, TrackTagMapper, YouTubeLink. Teach the generator and `run_tests.sh` the folder. Add the SDK-free enum header and move CloudSourcePolicy.
3. **URLUtils** on the common URL reader. Run old and new code side by side in a test over a list of addresses before removing the old one. TrackInfo, the mapper and the policy become truly free of Foundation here.
4. **JSON**: YtDlpParser and MixcloudParser on the common parser, with the existing fixtures. `NSData` stays at the callers for now.
5. **RangeReader** with a shared byte buffer, then RangedStreamFile as `.cpp`. Its 43 checks run unchanged apart from the fake server's data type.
6. **CloudTrack as a struct**, and with it the row mapper, seeder, dispatcher, service and engine, on the common executor. The largest step; 188 checks cover the dispatcher and engine. The browser keeps a thin Obj-C wrapper around the dispatcher until step 9.
7. **Caches**: StreamCache, then MetadataCache, then ThumbnailCache with its download behind the HTTP interface.
8. **Process, wrapper, Mixcloud calls and resolver** behind interfaces, with new tests using a fake process and fake HTTP. Then the decoder, link resolver, art reader and init as `.cpp` in `C/fb2k`. Pass the abort through here, as its own commit.
9. **Browser and preferences models**, with tests; the views keep only drawing and input.
10. **Windows**: compile core and its tests first, then `C/fb2k`, then the process runner, playback, preferences, browser panel.

Steps 2 to 5 need only the JSON, URL and byte buffer pieces. Steps 6 to 8 need the executor and HTTP, best designed together with Tidal.
