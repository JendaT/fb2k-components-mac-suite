# Tidal: src/Core and src/API

Slice: `extensions/foo_jl_tidal_mac/src/Core` (54 files) and `src/API` (11 files), 11,658 lines, all read in full at `492ccaa1`.
Nothing was built. Statements marked **[probed]** were checked on macOS 27.3.1 by calling Foundation from `osascript`; everything else comes from reading the code. The component targets macOS 12, so probed URL and date results still need a fixture on the oldest supported system.

## Result

| Layer | Lines | Share |
|---|---:|---:|
| Core (plain C++20) | about 9,910 | 85% |
| fb2k (SDK, both platforms) | about 980 | 8% |
| Platform | about 770 | 7% |

These are gross lines of today's source, headers and comments included. Lines for split files are estimates.

The logic is already separated from the UI and mostly tested. The work is replacing Foundation types and pinning down the Foundation behaviour behind them. Three files need a real split: `TidalAPI.mm`, `TidalPlaylistSync.mm`, `KeychainHelper.mm`.

## File table

Class: P plain C++ already, M mechanical, S split, F SDK layer, N native only.
Targets are relative to `extensions/foo_jl_tidal_mac/`. `src/Core` stays the plain C++ folder; `src/Fb2k` and `src/Mac` are new. Test counts are `CHECK` lines in the file, not executed checks.

### src/Core

| File | Lines | Class | Target | What blocks it | Existing tests |
|---|---:|:-:|---|---|---|
| BrowserLogic.h | 128 | M | src/Core/BrowserLogic.h | NSString, NSArray, `CGFloat`, class methods | BrowserLogicTests (61) |
| BrowserLogic.mm | 232 | M | src/Core/BrowserLogic.cpp | NSURL path split in `trackIDAfterAlbumInLink`, Unicode trim, case-insensitive prefix. Needs URLUtils first | same |
| BrowserState.h | 42 | M | src/Core/BrowserState.h | `NS_ENUM` only. Keep the numeric values | through BrowserLogicTests |
| DashCachePolicy.h | 36 | M | src/Core/DashCachePolicy.h | NSArray, NSDictionary | DashCachePolicyTests (19) |
| DashCachePolicy.mm | 46 | M | src/Core/DashCachePolicy.cpp | none beyond types | same |
| DownloadLink.h | 48 | M | src/Core/DownloadLink.h | NSString; `NSNotFound` becomes `std::optional<size_t>` | DownloadLinkTests (42) |
| DownloadLink.mm | 66 | M | src/Core/DownloadLink.cpp | URLUtils, Unicode trim of the tag value | same |
| FlacFromFmp4.h | 69 | P | src/Core/FlacFromFmp4.h | nothing | FlacFromFmp4Tests (15), links without Foundation today |
| FlacFromFmp4.mm | 214 | P | src/Core/FlacFromFmp4.cpp | rename only. Uses `std::pair` without `<utility>`; `long double` rescale, see Behaviour | same |
| FolderTreeWalker.h | 69 | M | src/Core/FolderTreeWalker.h | blocks become `std::function`, NSError becomes `tidal::Error` | FolderTreeWalkerTests (43) |
| FolderTreeWalker.mm | 239 | M | src/Core/FolderTreeWalker.cpp | the walk is kept alive by its blocks; use `shared_ptr` / `enable_shared_from_this`. Needs models, ResponseParser | same |
| HTTPResponsePolicy.h | 86 | M | src/Core/HTTPResponsePolicy.h | value class, NSTimeInterval | HTTPResponsePolicyTests (51) |
| HTTPResponsePolicy.mm | 148 | M | src/Core/HTTPResponsePolicy.cpp | `-doubleValue` of `Retry-After` | same |
| KeychainHelper.h | 90 | S | src/Core/RefreshValueCodec.h, src/Core/CredentialStore.h (interface), src/Mac/KeychainHelper.h | see split 3 | KeychainCodecTests (20), codec only |
| KeychainHelper.mm | 275 | S | src/Core/RefreshValueCodec.cpp (about 55 lines), rest src/Mac/KeychainHelper.mm | Security.framework, NSUserDefaults | same; storage itself untested |
| LibraryLayout.h | 161 | M | src/Core/LibraryLayout.h | NSString, NSDate | LibraryLayoutTests (104) |
| LibraryLayout.mm | 288 | M | src/Core/LibraryLayout.cpp | grapheme clusters, character sets, UTF-16 cap, `lowercaseString`, locale sort, `pathExtension`, path joining with `/` | same |
| ManifestParser.h | 65 | M | src/Core/ManifestParser.h | NSURL and NSString fields | ManifestParserTests (47) |
| ManifestParser.mm | 349 | M | src/Core/ManifestParser.cpp | NSRegularExpression (3 patterns), base64, JSON, NSURL, `lowercaseString` | same |
| MetadataSeed.h | 30 | M | src/Core/MetadataSeed.h | NSMutableDictionary of tracks | MetadataSeedTests (18) |
| MetadataSeed.mm | 33 | M | src/Core/MetadataSeed.cpp | evicts in dictionary order, which is arbitrary; any order is acceptable | same |
| PaginationPolicy.h | 36 | M | src/Core/PaginationPolicy.h | `NS_ENUM`, class method | PaginationPolicyTests (11) |
| PaginationPolicy.mm | 22 | M | src/Core/PaginationPolicy.cpp | none | same |
| PKCEAuth.h | 106 | S | src/Core/PKCEAuth.h | NSDate, NSURL, NSData | PKCEAuthTests (72) |
| PKCEAuth.mm | 259 | S | src/Core/PKCEAuth.cpp (about 245 lines), random source in src/Mac | `SecRandomCopyBytes`, `CC_SHA256`, NSURLComponents, percent decoding, Unicode trim, control characters. See split 4 | same |
| ResponseParser.h | 107 | M | src/Core/ResponseParser.h | `NSDictionary` in every signature | ResponseParserTests (106) |
| ResponseParser.mm | 315 | M | src/Core/ResponseParser.cpp | JSON value type; NSNumber `-description` for ids | same |
| SaveCancelState.h | 47 | P | src/Core/SaveCancelState.h | nothing | SaveCancelStateTests (17), no Foundation needed |
| StreamCache.h | 83 | M | src/Core/StreamCache.h | stores an ObjC object; becomes `shared_ptr<const PlaybackInfo>` | StreamCacheTests (23) |
| StreamCache.mm | 178 | M | src/Core/StreamCache.cpp | serial dispatch queue becomes `std::mutex`; inject the clock | same |
| StreamResolutionPolicy.h | 65 | M | src/Core/StreamResolutionPolicy.h | value class, NSError argument | StreamResolutionPolicyTests (31) |
| StreamResolutionPolicy.mm | 125 | M | src/Core/StreamResolutionPolicy.cpp | none beyond types | same |
| SyncPlanner.h | 159 | M | src/Core/SyncPlanner.h | snapshot of dictionaries and sets; imports TidalPlaylistSync.h for the change types | SyncPlannerTests (116) |
| SyncPlanner.mm | 504 | M | src/Core/SyncPlanner.cpp | NSCountedSet, `valueForKey:`, `-compare:` sort | same |
| TidalConfig.h | 142 | F | src/Fb2k/TidalConfig.h; key names, defaults and `SignInDisplay` to src/Core/TidalSettings.h | only `JLTidalQuality` from TidalConstants.h | none |
| TidalConfig.mm | 199 | F | src/Fb2k/TidalConfig.cpp | an unused Foundation import. Two rules can move to core: HI_RES reads as LOSSLESS; out-of-range sign-in display reads as the default (about 10 lines) | none |
| TidalErrors.h | 114 | M | src/Core/TidalErrors.h | NSError becomes `tidal::Error {code, message, transport cause}`; keep the numeric codes | through HTTP and source mapping tests |
| TidalErrors.mm | 10 | M | src/Mac/TidalBridge.mm, until the last NSError user is gone | domain string only | none |
| TidalLog.h | 55 | P | src/Core/TidalLog.h | nothing | linked by most suites, no test of its own |
| TidalLog.mm | 37 | P | src/Core/TidalLog.cpp | rename. `g_backend` and the debug flag are unsynchronised globals read from many threads; make them atomic | none |
| TidalModels.h | 208 | M | src/Core/TidalModels.h | 7 ObjC value classes | ResponseParserTests, SourceMappingTests, StreamCacheTests |
| TidalModels.mm | 515 | M | src/Core/TidalModels.cpp | JSON value type, two date formatters, number formatting, NSURL for the cover address. Calls ManifestParser. `JLTidalStreamCacheEntry` reads the clock itself; fold it into StreamCache | same; `JLTidalPlaybackInfo` fields have little direct coverage |
| TidalPlaylistSync.h | 111 | S | change and report types to src/Core/SyncPlanner.h (about 60 lines), rest src/Core/PlaylistSync.h | see split 2 | types through SyncPlannerTests |
| TidalPlaylistSync.mm | 1235 | S | src/Core/PlaylistSync.cpp (about 530), src/Fb2k/PlaylistSyncHost.cpp (about 620), src/Mac/SyncMapStore.mm (about 110) | see split 2 | **none** |
| TidalQuit.h | 30 | P | src/Core/TidalQuit.h | nothing | SearchServiceTests, SourceEngineTests |
| TidalSearchResults.h | 90 | M | src/Core/TidalSearchResults.h | `NS_OPTIONS`, NSArray | SearchResultsTests (53) |
| TidalSearchResults.mm | 152 | M | src/Core/TidalSearchResults.cpp | JSON value type | same |
| TidalSourceGuid.h | 19 | F | src/Fb2k/TidalSourceGuid.h | `GUID` from the SDK. Never change the value | none |
| TidalSourceMapping.h | 132 | M | src/Core/TidalSourceMapping.h | output is already plain C++; inputs are ObjC models and NSError | SourceMappingTests (116) |
| TidalSourceMapping.mm | 211 | M | src/Core/TidalSourceMapping.cpp | BrowserLogic and URLUtils, NSCalendar year, `NSURLErrorTimedOut` check becomes the transport cause in `tidal::Error` | same |
| TrackMatcher.h | 65 | M | src/Core/TrackMatcher.h | NSString, NSArray | TrackMatcherTests (34) |
| TrackMatcher.mm | 167 | M | src/Core/TrackMatcher.cpp | Unicode folding, 3 regular expressions, `uppercaseString`, `capitalizedString`. Highest text risk in the slice | same |
| URLUtils.h | 82 | M | src/Core/URLUtils.h | only `JLTidalQuality` through TidalConstants.h | URLUtilsTests (73) |
| URLUtils.mm | 248 | M | src/Core/URLUtils.cpp | NSURL, NSURLComponents. The interface is already `std::string` | same |

### src/API

| File | Lines | Class | Target | What blocks it | Existing tests |
|---|---:|:-:|---|---|---|
| RateLimiter.h | 37 | M | src/Core/RateLimiter.h | ObjC class, shared instance | none |
| RateLimiter.mm | 94 | M | src/Core/RateLimiter.cpp | dispatch queue becomes mutex; take `now` as an argument | none |
| TidalAPI.h | 323 | S | src/Core/TidalAPI.h, src/Core/HttpTransport.h (interface) | blocks, NSError, NSURL, NSIndexSet | RequestCancelTests (125), SearchServiceTests, SourceEngineTests |
| TidalAPI.mm | 1939 | S | src/Core/TidalRequests.cpp, TidalOAuth.cpp, RequestPipeline.cpp, TidalAPI.cpp (about 1,730 together); src/Mac/HttpTransportMac.mm | see split 1 | same; OAuth, favourites, playlist mutations and the folder URL have no request test |
| TidalAPIPrivate.h | 23 | S | folded into src/Core/TidalAPI.h as a session-owner interface | ObjC category | none |
| TidalAPITesting.h | 31 | S | replaced by constructor injection of transport, executor and clock | NSURLSessionConfiguration | used by RequestCancelTests |
| TidalConstants.h | 171 | M | src/Core/TidalConstants.h | NSString constants, format strings with `%@`, `NS_ENUM`. **Convert first:** 18 files include it directly | none direct |
| TidalRequestHandle.h | 109 | M | src/Core/TidalRequestHandle.h | ObjC protocols become an abstract class; `weak`/`shared_ptr` ownership must be chosen | RequestHandleTests (38) |
| TidalRequestHandle.mm | 172 | M | src/Core/TidalRequestHandle.cpp | `os_unfair_lock` becomes `std::mutex` | same |
| TidalSession.h | 98 | M | src/Core/TidalSession.h | NSDate, six initializers become one aggregate | TidalSessionTests (23) |
| TidalSession.mm | 119 | M | src/Core/TidalSession.cpp | `[NSDate date]` inside the getters; take `now` | same |

No file here is N as a whole. The native parts are the platform halves of the split files.

## Splits

### 1. TidalAPI.mm (2,316 lines with its three headers; about 1,990 to core, about 325 native)

| Portable part | Methods today | Lines |
|---|---|---:|
| Request building | `JLTidalFormEncode`, `JLTidalQueryValueEncode`, `JLTidalOAuthFormBody`, every URL string, playlist mutation bodies and `If-None-Match`, `countryCode` insertion in `performRequestWithURL:` | 400 |
| Request pipeline | `enqueueRequestWithURL:`, `performRequestWithURL:`, `beginWait`, both request gates, 401 refresh and replay, retry ladder, sub-status reading, body rules | 430 |
| Paging | `fetchAllPagesWithLimit:`, `fetchPagesWithLimit:`, ceiling 10,000, page sizes 50/100/200 | 130 |
| OAuth flows | device code answer and `absoluteURL`, poll error mapping, refresh with one fallback to the other client, terminal error set, `JLTidalExchangeError`, `/v1/sessions` fill | 330 |
| Endpoint methods | search, album, artist, favourites, playlists, folder tree, ISRC lookup with search fallback, artist album merge of three listings | 700 |

Native part: one asynchronous HTTP call with cancel, session invalidation on quit, 30 s request and 60 s resource timeouts. The core should see:

```cpp
struct HttpRequest  { std::string method, url; Headers headers; std::string body; };
struct HttpResponse { int status = 0; Headers headers; std::string body; TransportError error; };
class HttpTransport { public: virtual std::unique_ptr<HttpCall> start(HttpRequest, std::function<void(HttpResponse)>) = 0;
                               virtual void shutdown() = 0; };
class Executor      { public: virtual void post(std::function<void()>) = 0;
                               virtual void postAfter(double seconds, std::function<void()>) = 0; };
```

`TransportError` needs at least none, cancelled, timed out and other, plus the message. `Headers` must look names up without regard to case.

The gate wait blocks a dispatch worker on a semaphore today. In core, use a queue of waiting requests instead of a blocked thread. A cancelled waiting request must still end only when its turn comes, or the documented contract in `TidalAPI.h` changes.

### 2. TidalPlaylistSync (1,346 lines with its header; about 590 core, 620 fb2k, 136 native)

- **Core:** the four collection fetches and their failure rules; at most 4 track fetches at once; abort when every fetch failed; names per UUID and the set of local names to read; preview cache (failed fetches excluded); push preview loop; push apply order (create, record the mapping, resolve ids, ETag, add); ISRC collection, deduplication and fan-out; filtering placeholders; the two-way map and its updates for Create, Delete and Move; "`tidal://track/<id>`" list building.
- **fb2k:** `downloadedTrackTag`, `entryTrackID`, `collectDownloadedRows`, the playlist snapshot, the apply loop, `applyMove`, `capturePlaylistGUID`, `resolvePlaylistIndex`, `TidalSyncImportNotify`, `process_locations_async`. These use `playlist_manager`, `playlist_manager_v5`, `metadb` and `fb2k::inMainThread`, which the SDK declares for both platforms. `../Integration/TidalPlaylistLock.mm` contains no Apple API and belongs beside them.
- **Dependency on another slice:** `addTracks:` calls `JLTidalStreamResolver seedMetadataForTracks:` (`../Services/TidalStreamResolver.h`) before each import, so that foobar2000 does not send one metadata request per track. Pass it in as an interface; keep the call before `process_locations_async`.
- **Threads:** the pull preview, the pull apply and the push preview normally complete on a background queue, the push apply on the main queue. Early errors arrive on the network queue. The caller (`UI/TidalSyncRunner.mm`) must not start to rely on one of them.
- **Native:** the sync map file, its path and its migration.
- `NSString *` members and `NSMutableArray` inside `LocalRows` and `TidalSyncImportNotify` become `std::vector<std::string>`; `dispatch_group_t` becomes a small completion counter that fires once at zero.

This is the largest untested file in the slice. Write a fake playlist host and tests for the core half before moving it.

### 3. KeychainHelper (365 lines; about 75 core, 290 native)

Core: `encodedRefreshValueForToken:`, `decodeRefreshValue:`, the 300 s expiry rule. Also the `CredentialStore` interface: access token, refresh value, expiry, user id, user name, email, country, delete all. `isAccessTokenExpired` and `hasStoredCredentials` have no caller outside this file.

### 4. PKCEAuth (365 lines; about 350 core, 15 native)

Inject `bool randomBytes(uint8_t*, size_t)`. SHA-256 goes to the common library. Everything else is parsing and formatting. `freshState` must also take the current time.

## Behaviour that must not change

### Text

- **Equality is by UTF-16 code units.** `isEqualToString:`, set membership and dictionary keys treat composed and decomposed `é` as different; `compare:` treats them as equal **[probed]**. Comparing UTF-8 bytes reproduces equality exactly. Do not normalize playlist names, titles or map keys.
- **Search functions are not byte searches.** `containsString:`, `hasPrefix:` and `rangeOfString:` respect composed characters: `"a/" + U+0301` does not contain `"/"` **[probed]**. This matters only for a combining mark right after ` » `, the `TIDAL » ` prefix or a version string. Byte search is the sensible replacement; record it as an accepted difference.
- **Delimiter** is space, U+00BB, space. Source files need UTF-8 on both compilers (`/utf-8` on Windows).
- **`displayTitle`** hides the version when the title contains it, ignoring case. Needs the same Unicode case rule.
- **`lowercaseString`** is full Unicode, with a final sigma rule and `İ` becoming two characters **[probed]**. `genreKeyForSaveAlbum:` uses it for keys stored in `tidal.genre_map`; a different rule loses remembered genres.
- **`TrackMatcher` folding** is case, diacritics and width with no locale. Observed **[probed]**: `Björk` to `bjork`, `Straße` to `strasse`, `Łódź` to `łodz`, `Ø`, `Æ`, `đ` keep their base letter, `Й` to `и`, `が` keeps its mark, final sigma becomes `σ`, `ﬁ` to `fi`. "Decompose and drop all marks" is therefore wrong. The folded text is part of keys saved in `tidal_lookup_cache.plist`, so a change also causes repeat lookups.
- **Whitespace sets differ.** Observed members of `whitespaceAndNewlineCharacterSet` include U+0085, U+00A0, U+200B, U+2028, U+3000; not U+180E or U+FEFF **[probed]**. `whitespaceCharacterSet` includes tab but not line feed. Both are used, sometimes in one function.
- **Control characters** include format characters: U+00AD, U+200B, U+200D, U+200E, U+FEFF **[probed]**.
- **ISRC cleaning** keeps every "alphanumeric" UTF-16 unit, which includes combining marks and non-ASCII digits, and then rejects by an ASCII pattern. ASCII-only filtering would accept strings that are rejected today.
  Upper-casing comes between the two steps and is Unicode too (`ı` becomes `I`, `ß` becomes `SS` **[probed]**).
- **`keyNameForKey:`** title-cases modes. The input is ASCII, but keep "Harmonic Minor".
- **Collection sort** uses the user's locale (`localizedCaseInsensitiveCompare:`); it decides the order and the preselected first entry in the genre prompt. The delete list and ffmpeg metadata keys use `compare:`, which is not byte order (`é` sorts before `f` **[probed]**).

### File names (LibraryLayout)

- Replacement works per composed character sequence, so a forbidden character followed by a combining mark or a zero-width joiner is kept **[probed: the sequence has length 2]**. See finding 2.
- The 180 cap counts UTF-16 units and may cut a surrogate pair. Core needs a UTF-16 length helper.
- Dots are stripped, then spaces, once. `"A . ."` therefore still ends in a dot, and so may a name cut at 180.
- `pathExtension` returns nothing when the "extension" contains a space (`x.a b`) or the name is `.hidden` **[probed]**; `partFileNameForFileName:` depends on it.
- `artistFolderInListing:` compares lowercase names by code unit, without normalization: a decomposed name from a file share does not match the composed catalogue name. `sanitizeComponent:` does not normalize either.
- Returned relative paths are joined with `/`. On Windows the platform layer converts the separator; core keeps `/`.
- Track numbers are padded to 2 digits, disc prefix from disc 2, missing year is `[0000]`, year uses UTC.

### URLs

- Observed `NSURL` rules **[probed]**: scheme and host keep their case (the code lowercases them); path is percent-decoded and loses one trailing slash; user, password, port and fragment are ignored; a space is accepted; `%zz` stays literal; a path with `%FF` is nil.
- `isTidalURL` needs a lowercase `tidal://` or `https://`; `parseURL` accepts any case. BrowserLogic and DownloadLink check the scheme without case.
- `parseURL` accepts any https host that ends in `tidal.com`, `isTidalURL` only three exact hosts.
- IDs are validated after decoding. This is a security rule: they go into authenticated request paths.
- The first `q` parameter decides. An unknown value removes the pin but keeps the entry playable. Values are case-sensitive.
- `JLTidalFormEncode` leaves `=` raw; `JLTidalQueryValueEncode` does not; the PKCE encoder leaves only unreserved characters. The base set is ``!$&'()*+,-./0-9:;=?@A-Z_a-z~`` **[probed]**.
  A fourth set, `URLFragmentAllowedCharacterSet`, is used once, to repair a pasted address in `parsePastedText:`.
- `isTidalHost` in PKCEAuth is stricter than `parseURL`: `tidal.com` or a name ending in `.tidal.com`.
- **An encoded NUL is cut, not rejected.** The decoded path of `tidal://track/123%00abc` holds the NUL **[probed]**, and `UTF8String` into `std::string` stops there, so the id reads as `123`. A C++ decoder keeps the byte and the digit check rejects the link. Rejecting is the better result; record the difference.
- `NSURL` and `NSURLComponents` parse differently by system and by the SDK the program was linked with: since macOS 14 invalid characters are escaped instead of refused (Apple's documentation, not probed here). "A space is accepted" may be false on macOS 12 and 13.
- **Pasted sign-in address:** a pending sign-in is usable for 600 s and with up to 60 s of clock skew backwards; an address encoded as a whole is decoded once; `code` is taken from the query, then from the fragment; a malformed escape leaves the raw text; a code with white space or control characters, or over 4,096 units, is refused.
- `countryCode` is added only when absent, and the existing query must stay encoded (`%2B` must not become `+`).

### JSON and numbers

- Ids arrive as numbers or strings. Integers keep all 64 bits, `1.0` and `true` become `"1"`, `1e3` becomes `"1000"`, values above 2^63 keep their digits **[probed]**. A parser that turns numbers into `double` corrupts ids.
- Booleans pass every "is a number" test. `allowStreaming: 0` means false; a string value is ignored and means true.
- Counts and durations also accept strings: `"212 s"` gives 212 **[probed]**. `expires_in` in a token response accepts a string; in a refresh response it does not and falls back to 86400.
- Parser details **[probed]**: a trailing comma and a leading byte order mark are accepted; the first of duplicate keys wins; NaN, `01`, top-level strings and lone surrogates are rejected. The trailing comma is an implementation detail; rejecting it is an acceptable difference.
- Base64 is strict: line breaks, missing padding and the URL alphabet all fail **[probed]**.
- `Retry-After`: a value that is zero, negative or a date becomes 1 s; absent is -1. The wait before a retry is capped at 8 s, so `Retry-After: 30` waits 8 s.
- Absent `assetPresentation` means preview. Absent `mediaMetadata` and an empty tag list are different states, so use `optional<vector>`.

### Dates and time

- An album date is parsed from the whole string, a track date from its first 10 characters. `2024-01-01T00:00:00` is thus nil for an album **[probed]** and the track fallback applies.
- `yyyy-MM-dd` also accepts `2024/01/01` and a trailing space, and rejects 30 February **[probed]**.
- A null `releaseDate` on the track blocks the `streamStartDate` fallback; an absent one does not.
- `lastUpdated` with fractional seconds is nil **[probed]**. No caller reads it.
- Expiry uses the wall clock with a 300 s margin. The stream cache lives 900 s and drops everything on sign-in through its epoch.

### Manifests

- Segment count is 1 plus the sum of `r + 1`; above 10,000 in total the manifest is invalid. A direct `BaseURL` wins. A DASH manifest with DRM gives neither template nor codec, and one with a direct `BaseURL` gives no codec either. A BTS (JSON) manifest gives its URL and codec even when it is marked as DRM.
- The counter accepts `<SegmentTimeline` with attributes, the duration sum only the bare tag. With attributes the count works and the duration is 0.
- XML entities are not decoded: `&amp;` in `media` or `BaseURL` stays as it is. A real XML parser would change the URLs. The `SegmentTemplate` tag is cut at the first `/>`, which for a template with children lies in the first `<S>`; attributes are searched in that text.
- `FlacFromFmp4` rescales with `long double`, which is 80-bit on Intel Macs but 64-bit on Apple silicon and Windows. Exact integer arithmetic removes the difference; it may change the last sample against today's Intel result.

### Stored data

| What | Where | Rule |
|---|---|---|
| 12 settings, prefix `tidal.` | `fb2k::configStore` | names, types and quality numbers 0 to 4 unchanged; `HI_RES` (3) reads as `LOSSLESS`. The debug default depends on `DEBUG`, which Windows builds may not define |
| Access token, refresh value | Keychain, service `com.foobar2000.tidal`, accounts `access_token` and `refresh_token` | refresh value is `{"kind":...,"rt":...}`, keys sorted, or a legacy plain token (device client). `/` is written as `\/` **[probed]**; reading must accept both. A value is updated in place and added only when absent; delete-then-add lost the sign-in when the add failed |
| Expiry, user id, name, email, country | NSUserDefaults, `com.foobar2000.tidal.*` | expiry is an NSDate |
| Sync map | `~/Library/foobar2000-v2/tidal_sync_map.plist` | NSKeyedArchiver with `uuidToName` and `nameToUUID`; migrated once from Application Support |
| Tags | files | `TIDAL_TRACK_ID`, `TIDAL_ALBUM_ID`, `INTAKE_SOURCE` = `tidal` |

Losing the sync map makes push create duplicates on the account. Keep the Mac format behind `SyncMapStore`; use JSON in the profile folder on Windows.

### Requests and cancellation

- A request's completion runs exactly once and never inside `cancel`. `JLTidalOperationHandle` with a cancel handler is the exception: `cancel` calls the handler at once, on the cancelling thread. The slot is returned once on every path. A cancel before the end turns even an arrived answer into "cancelled".
- Task cancel, child cancel and the cancel handler run outside the lock.
- Only GET and HEAD are retried, 3 attempts, 0.5 s doubling, at most 8 s. A 401 forces one refresh and then starts a new attempt count. An expired session is refreshed before sending, without force; both share the one refresh, so a 401 after it fails.
- Two gates: 4 shared slots, 2 for SimPlaylist's search. The source client reads session and refresh handler from its owner at each request.
- A slot is held for the whole request, waits and retries included. Attempts of one request keep their slot.
- The rate limiter is separate from the retry wait: 1 s doubling to 60 s, shared by both gates, checked once when a request gets its slot, reset by any success. It ignores the server's `Retry-After`.
- Sign-in requests (device code, poll, refresh, exchange, `/v1/sessions`) go around gates, retries and rate limiter, and have no handle. Only `cancelAllRequests` stops them.
- Only the request pipeline carries the transport cause. Sign-in requests report `NetworkFailure` with the message alone.
- 200, 201 and 204 are success; an empty body gives an empty object; a body that is not an object is an error. A 403 means "subscription" without a sub-status or with 4033, 3001 or 3002, otherwise "access denied"; only the first lowers the quality.
- The folder walk runs one request at a time, at most 8 levels and 100 pages per folder. A cursor seen before, or an item without an id, fails the whole walk.
- `NSURLSession`'s default configuration also decompresses answers, follows redirects, keeps cookies and a disk cache, and sends a system `User-Agent`. The code sets none of these. The cache matters for the ETag read before a playlist change.
- Incomplete lists are errors. An empty list may only mean empty; the sync plan deletes on that basis.
- The request pipeline logs host and path only, never the query or tokens. A failed code exchange logs the error name and number, never free text. The token refresh does log the server's `error_description`, and see finding 6.
- Error texts from the transport are the system's localized messages and reach the user. Windows needs its own.

## Findings in today's code

Existing problems seen while reading. None was changed. Decide each one separately from the conversion.

1. **A malformed web link can hang the caller.** `parseURL` loops to `components.count - 1`. For `https://tidal.com/%FF` `NSURL.path` is nil **[probed]**, the count is 0 and the unsigned subtraction wraps, so the loop runs about 2^64 times. `TidalInputDecoder` calls this for its path test. Derived from the code, not run in the component. The C++ version should return "not a TIDAL URL".
2. **`sanitizeComponent:` can let `/` through** when a combining mark or joiner follows it. The title comes from the catalogue and becomes a path. The C++ version should replace by code point and have a test.
3. **JSON null or a wrong type can raise an exception** in `integerValue`/`boolValue` on `NSNull` (`duration`, `trackNumber`, `explicit`, `numberOfTracks`, `bitDepth`), in `keyId`, `encryptionType`, `codec`, `manifest` and `url`, in the device code answer (`deviceCode`, `userCode`, `expiresIn`, `interval`), in the poll's `error`, in `access_token`/`refresh_token` of the first sign-in, and when a BTS manifest is a top-level array. Typed C++ accessors should read these as absent.
4. **Push adds tracks in no defined order**, because `trackIDsToAddFromLocalIDs:` goes through a set. The header says so. A C++ version may keep the local order; that is a visible change.
5. **`find_playlist` ignores case** (`stricmp_utf8_ex` in the SDK), while the planner's snapshot is case-sensitive, although its comment says it mirrors `find_playlist`. Two names that differ only in case can be planned as one and applied to the other. A Move that changes only case always fails: `applyMove:` looks for the new name, finds the playlist itself, and reports that it already exists.
6. **Signed stream URLs reach the log.** With debug logging on, `parseDASHManifest:` logs the whole `BaseURL`, query included. The pipeline avoids exactly this.
7. **A push that fails does not save the sync map.** `applyPushWithReport:` records a new playlist in memory at once, to avoid duplicates, but calls `saveMappings` only when no error occurred. If foobar2000 quits before a later save, the next push creates the playlist again.
8. **A favourite album whose tracks fail to load stays empty.** `fetchAndApplyFavoriteAlbums:` ignores the error and reports success, and the next pull plans "Unchanged" because the playlist exists.
9. **Pull may report completion before the album imports start.** The same method leaves its group before the main-thread block that enters the import group has run. It relies on the order of `fb2k::inMainThread` and the main dispatch queue. The C++ version should enter the import counter first.
10. **A stored quality outside 0 to 4** is cast without a check in `getPreferredQuality`, and the switch in `JLTidalQualityToString` then ends without a return value. Read it as the default.
11. **The timeline duration can overflow** a signed 64-bit integer: `d` in `sumSegmentTimelineDuration` has no upper limit. Check before multiplying.

Findings 5 to 11 are derived from the code, not reproduced.

## Dependencies on other components

- `shared/jl_source_api.h` and `shared/jl_source_contract.h` (SimPlaylist's search): `TidalSourceMapping.h` copies the enum numbers, and `TidalSourceProvider.mm` asserts they match. Keep the assertion on both platforms. The contract header is already plain C++20.
- `shared/jl_tidal_api.h` (tempo and key lookup, used through the SDK's services): fed by `TrackMatcher`. The interface is SDK-only and frozen.
- Playlist Organizer: the ` » ` path delimiter. Intake: the dot-prefixed `.part` names, the folder layout and the three tags.
- `shared/version.h`, `component_info.h`, `common_about.h` are used only outside this slice; `component_info.h` can import Foundation.
- `shared/RateLimiter` is a token bucket and a different algorithm. Do not merge it with `JLTidalRateLimiter`.
- Within the component, 14 files outside this slice include `../fb2k_sdk.h` and 10 include `TidalAPI.h`. Services, Integration and UI all use the ObjC models, so a bridge is needed during the change.
- `TidalConstants.h` holds the OAuth client credentials in source. The Windows build would use the same file; nothing needs copying.

## Facilities needed

| Facility | Used by | Note |
|---|---|---|
| JSON reader and writer | parser, models, search, manifests, API, codec, genre map | keep 64-bit integers and original number text; typed optional getters; sorted keys on write |
| `Error` / `Result` | everywhere | code, message, transport cause |
| URL split, percent encode and decode, query edit | URLUtils, PKCEAuth, API, BrowserLogic | four allowed sets, listed under URLs; decoding that reports a malformed escape |
| Unicode: trim sets, lowercase, uppercase, case-insensitive search, fold, UTF-16 length, grapheme clusters, character classes | LibraryLayout, TrackMatcher, TidalModels (`displayTitle`), PKCEAuth, BrowserLogic, DownloadLink | needs one table-driven implementation for both platforms. The standard library has none, so this is a vendoring decision |
| Locale-aware compare | LibraryLayout collection list | injected function |
| Base64 (strict, standard and URL alphabet), SHA-256 | ManifestParser, PKCEAuth | small; test with RFC vectors |
| Secure random bytes | PKCEAuth | injected |
| Calendar date without time zone | models, LibraryLayout, SourceMapping | `std::chrono::year_month_day`; replaces both formatters and both calendars |
| Number parsing and formatting without locale | HTTP policy, models, ManifestParser, LibraryLayout | parsing takes a numeric prefix, as `integerValue` and `doubleValue` do; `%.1f` must keep the point. Floating-point `std::from_chars` may be missing for a macOS 12 target; check before relying on it |
| HTTP transport, executor with timers, clock | API, sync, rate limiter, cache, session | injected; fakes for tests |
| Completion counter and limited parallel loop | sync, artist albums | replaces dispatch groups and semaphores |
| Credential store, sync map store | auth, sync | injected |
| Playlist host, metadata seeding | sync | injected; the fake host carries the tests of the core half |
| Log sink | everywhere | `TidalLog`, already plain C++; make its globals atomic |
| Text conversion bridge (NSString, NSError, enums) | Mac only | needed until Services, Integration and UI have moved |

Do not use `std::regex`: it has no Unicode classes, and the six patterns are short enough for hand-written scanners. The ICU meaning of `\s` and `\b` in the artist splitter needs fixtures.

## What the Windows version must supply natively

1. **HTTP:** WinHTTP, asynchronous, with cancel, timeouts and proxy settings. The SDK's `http_client` is not enough: it documents only GET and POST, and the API needs DELETE; it also has no timeout setting and blocks. WinHTTP decompresses only when asked. Set a `User-Agent`; keep GET answers out of any cache. The 30 s limit is an idle limit and 60 s the total, which WinHTTP does not offer as one setting. Check redirects: the client avoids `listen.tidal.com` because a redirect across hosts drops the `Authorization` header.
2. **Credentials:** Credential Manager or DPAPI for the two tokens. Check the size limit of Credential Manager entries (2,560 bytes) against real access tokens. Expiry and profile fields can go to `configStore`.
3. **Random bytes:** `BCryptGenRandom`.
4. **Sync map file** in `core_api::get_profile_path()`, written to a temporary file and then renamed.
5. **File name rules** beyond today's: no trailing dot or space, reserved names such as `CON` and `NUL`, and total path length. Add these as a Windows policy so Mac names stay the same.
6. **Locale compare:** `CompareStringEx`. **Browser launch** for sign-in and running ffmpeg belong to the other Tidal slices; `ffmpegArgumentsForInput:` returns a list, so Windows needs correct command line quoting.

## Order of extraction

Each step ends with `./Scripts/build.sh` passing its tests. Preconditions: `run_tests.sh` compiles with C++17, so new core suites need `-std=c++20`; `generate_xcode_project.rb` lists folders by name, so add `src/Fb2k` and `src/Mac` and run `--regenerate`. The precompiled header brings in the SDK, so only a test compiled without it proves that a core file is clean.

1. **Fixtures first.** Record today's behaviour from the section above as tests of the existing code: URL cases, folding table, ids, dates, sanitizing, compare order. Decide findings 1 to 11.
2. **Rename the plain files:** `FlacFromFmp4`, `TidalLog` to `.cpp`; compile `SaveCancelState` and `TidalQuit` tests as C++. No callers change.
3. **Constants and enums:** `TidalConstants`, `BrowserState`, error codes. Add `src/Mac/TidalBridge` with NSString, NSError and enum conversions. Existing ObjC names stay as aliases. `TidalConfig` then becomes F.
4. **Small policies:** Pagination, HTTPResponse, StreamResolution, DashCache, RateLimiter, RequestHandle. Each keeps a thin ObjC front until its callers change.
5. **Text and URL layer** from the common library: `URLUtils` (its interface does not change), then `DownloadLink`, `BrowserLogic`, `PKCEAuth`, `LibraryLayout`, `TrackMatcher`.
6. **JSON and models:** JSON value, `ManifestParser`, `TidalSession`, `TidalModels`, `ResponseParser`, `TidalSearchResults`, `MetadataSeed`, `StreamCache`, `TidalSourceMapping`, refresh value codec. ObjC models become wrappers that hold a `shared_ptr` to the C++ value, so Services and UI keep working. Run old and new parsers over the same recorded answers before deleting the old one.
7. **Planner and walker:** `SyncPlanner`, `FolderTreeWalker`.
8. **API client:** request builders first (string tests), then pipeline and paging against a fake transport, then OAuth. Port RequestCancelTests to the fake, and keep a small NSURLProtocol suite for the Mac transport.
9. **Playlist sync:** add tests with a fake host, then split into core, fb2k and store. Test pull, move and push in the app: this step can delete playlists.
10. **Remove the bridge** as Services, Integration and UI move to the C++ types (other slices).

Steps 2 to 4 are independent of the common library. Steps 5 and 6 wait for its Unicode, URL and JSON parts.
