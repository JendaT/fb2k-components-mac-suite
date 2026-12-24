# Map: Last.fm Scrobbler (`extensions/foo_jl_scrobble_mac`)

Read from branch `dev/cpp-core` at `492ccaa1`. Nothing was built or run. Foundation facts marked *probed* were checked by calling Foundation from `osascript` on macOS 27.3; the component supports macOS 12 and later, where they may differ.

Target paths follow the layout proposed for Vectorscope:

- `core/` = `shared/scrobble/core/` (plain C++20)
- `fb2k/` = `shared/scrobble/fb2k/` (cross-platform SDK)
- `common/` = the library shared by all components (JSON, URL, MD5, and so on)
- `mac:` = stays in `extensions/foo_jl_scrobble_mac/src/`

Classes: **P** already plain C++, **M** mechanical conversion, **S** split, **F** SDK layer for both platforms, **N** native only.

"C/F/N" is an estimate of how many of today's lines end up in core, in fb2k, and in platform code. It counts existing lines, not lines to be written, and ignores new adapters.

## Files

### Core

| File | Lines | C/F/N | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|---|
| `Core/KeychainHelper.h` | 37 | 0/0/37 | N | `mac:Core/KeychainHelper.h` behind `core/SecretStore.h` | Keychain. Only `savePassword`, `loadPassword` and `deletePassword` are used from outside; the other four methods have no outside caller. | none |
| `Core/KeychainHelper.mm` | 138 | 0/0/138 | N | same | Security.framework | none |
| `Core/MD5.h` | 33 | 33/0/0 | M | `common/Md5.h` | CommonCrypto, NSString. Needs its own MD5: core may not call the SDK's `hasher_md5`. | signature golden vector in LastFmProtocolTests |
| `Core/PlaybackTracker.h` | 154 | 154/0/0 | P | `core/PlaybackTracker.h` | nothing | PlaybackTrackerTests (15 cases) |
| `Core/RecentTrack.h` | 40 | 40/0/0 | M | `core/RecentTrack.h` | NSURL, NSDate, NSDictionary input | ModelParsingTests |
| `Core/RecentTrack.mm` | 110 | 110/0/0 | M | `core/RecentTrack.cpp` | JSON value type, `doubleValue` semantics. `relativeTimeString` reads the clock; keep only the variant that takes `now`. | ModelParsingTests |
| `Core/ScrobbleConfig.h` | 311 | 60/251/0 | S | `core/ScrobbleSettings.h` (keys, defaults, ranges, typed snapshot) + `fb2k/ScrobbleConfigStore.h` | `configStore`. Already free of Apple code, so the accessors are F as they stand. | none |
| `Core/ScrobbleNotifications.h` | 34 | 12/0/22 | S | `core/ScrobbleEvents.h` (event enum, payload structs, listener) + `mac:` adapter that posts the NSNotifications | NSNotificationCenter. Not every name is live: `LastFmAuthDidSignIn`, `LastFmAuthDidSignOut` and `ScrobbleStatsDidUpdate` are neither posted nor observed; `ScrobbleDidSubmit` and `ScrobbleServiceDidFail` are posted but nobody listens; `ScrobbleDidChangeAccount` is observed but never posted. | none |
| `Core/ScrobbleNotifications.mm` | 32 | 0/0/32 | N | `mac:` until the Mac UI listens to core events directly | names are NSString constants | none |
| `Core/ScrobbleQueueModel.h` | 54 | 54/0/0 | M | `core/ScrobbleQueue.h` | NSArray, NSSet | QueueAndStreakTests |
| `Core/ScrobbleQueueModel.mm` | 137 | 137/0/0 | M | `core/ScrobbleQueue.cpp` | Object identity: see "Behaviour that must not change" | QueueAndStreakTests |
| `Core/ScrobbleRules.h` | 75 | 75/0/0 | P | `core/ScrobbleRules.h` | Uses `int64_t` and `size_t` without including `<cstdint>` and `<cstddef>`; add them for MSVC. The one-argument `isValidTimestamp` reads the wall clock. | ScrobbleRulesTests |
| `Core/ScrobbleStreakCache.h` | 53 | 53/0/0 | M | `core/StreakCache.h` | NSUUID token, NSDate, NSTimeZone | none for the class |
| `Core/ScrobbleStreakCache.mm` | 94 | 94/0/0 | M | `core/StreakCache.cpp` | Reads configStore, clock, calendar and time zone itself; all four become parameters | only the predicate it calls |
| `Core/ScrobbleTrack.h` | 60 | 48/0/12 | S | `core/ScrobbleTrack.h` + `mac:Core/ScrobbleTrackArchive.h` | NSSecureCoding in the public interface | ModelParsingTests |
| `Core/ScrobbleTrack.mm` | 147 | 92/0/55 | S | `core/ScrobbleTrack.cpp` + `mac:Core/ScrobbleTrackArchive.mm` | Archive format, UUID, UTF-16 length limits, clock in `init` and `isValid` | ModelParsingTests, including the archive round trip |
| `Core/StreakValidity.h` | 53 | 49/0/4 | S | `core/StreakValidity.h` + local-day service | `NSCalendar startOfDayForDate:`; the predicate itself is mechanical | QueueAndStreakTests |
| `Core/StreakWalker.h` | 87 | 87/0/0 | P | `core/StreakWalker.h` | nothing. Counters are `long`, 32-bit on Windows; harmless here. | StreakWalkerTests |
| `Core/TopAlbum.h` | 33 | 33/0/0 | M | `core/ChartItem.h` | NSURL, NSDictionary | ModelParsingTests |
| `Core/TopAlbum.mm` | 124 | 124/0/0 | M | `core/ChartItem.cpp` | JSON value type, `integerValue` semantics | ModelParsingTests |
| `Core/WidgetLayoutMath.h` | 350 | 350/0/0 | M | `core/WidgetLayout.h` | CGFloat, NSRect, NSSize, `MIN`/`MAX`; two NSString functions at the end (308-350) | WidgetLayoutTests |
| `Core/WidgetSlideshow.h` | 100 | 100/0/0 | M | `core/WidgetSlideshow.h` | Only `intervalLabel` (89-98) uses NSString | WidgetLayoutTests |

### Integration

| File | Lines | C/F/N | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|---|
| `Integration/ComponentInfo.h` | 19 | 0/19/0 | F | `fb2k/ComponentInfo.h` | `shared/component_info.h` already guards its Objective-C part. File name and preferences wording may differ on Windows. | none |
| `Integration/Main.mm` | 161 | 0/92/69 | S | `fb2k/ScrobbleInit.cpp` (About text, initquit, 18-88) + `mac:Integration/Main.mm` (preferences page and `ui_element_mac`, 90-161) | `instantiate()` and `ui_element_mac` exist only on Mac. `VALIDATE_COMPONENT_FILENAME("foo_jl_scrobble.component")` (39) needs the DLL name on Windows. | none |
| `Integration/PlaybackCallbacks.mm` | 271 | 25/246/0 | S | `fb2k/PlaybackCallbacks.cpp`; field cleanup in `core/TrackFields.h` | NSString, `@autoreleasepool`, `dispatch_async` (use `fb2k::inMainThread`), NSDate | only through PlaybackTracker |

### LastFm

| File | Lines | C/F/N | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|---|
| `LastFm/LastFmAuth.h` | 78 | 60/0/18 | S | `core/AuthFlow.h` + `mac:LastFm/LastFmAuth.h` | NSImage in the interface (header relies on the PCH for it) | none |
| `LastFm/LastFmAuth.mm` | 312 | 200/0/112 | S | `core/AuthFlow.cpp` + `mac:LastFm/LastFmAuth.mm` | NSTimer, NSWorkspace, Keychain, NSImage | none |
| `LastFm/LastFmClient+Private.h` | 69 | 60/0/9 | S | `core/StreakDiscovery.h` | NSUUID, NSCache, blocks | none |
| `LastFm/LastFmClient.h` | 206 | 190/0/16 | S | `core/LastFmApi.h` | block typedefs with NSError, NSURL | none |
| `LastFm/LastFmClient.mm` | 958 | 760/0/198 | S | `core/LastFmApi.cpp`, `core/StreakDiscovery.cpp`, `core/ArtistImageScraper.cpp` + `mac:LastFm/UrlSessionTransport.mm` | NSURLSession, NSCalendar, NSRegularExpression, `dispatch_after`, NSCache, configStore | only builder, parser and walker |
| `LastFm/LastFmConstants.h` | 48 | 48/0/0 | P | `core/LastFmConstants.h` | Includes the untracked `SecretConfig.h`. Take the two credentials out so that core and its tests compile without them. | none |
| `LastFm/LastFmErrors.h` | 68 | 60/0/8 | M | `core/LastFmErrors.h` | `NS_ENUM` and `LastFmMakeError` (NSError) | via the policy tests |
| `LastFm/LastFmRequestBuilder.h` | 45 | 45/0/0 | M | `core/LastFmRequestBuilder.h` | NSDictionary | LastFmProtocolTests |
| `LastFm/LastFmRequestBuilder.mm` | 109 | 109/0/0 | M | `core/LastFmRequestBuilder.cpp` | percent encoding, MD5, key order | LastFmProtocolTests |
| `LastFm/LastFmResponseParser.h` | 71 | 71/0/0 | M | `core/LastFmResponseParser.h` | NSDictionary input | LastFmProtocolTests |
| `LastFm/LastFmResponseParser.mm` | 169 | 169/0/0 | M | `core/LastFmResponseParser.cpp` | JSON value type | LastFmProtocolTests |
| `LastFm/LastFmSession.h` | 40 | 40/0/0 | M | `core/LastFmSession.h` | NSString | none |
| `LastFm/LastFmSession.mm` | 106 | 106/0/0 | M | `core/LastFmSession.cpp` | The NSSecureCoding part (55-77) has no caller, nor do `isEqual:` and `hash` (94-104); the session is stored as two Keychain strings | none |
| `LastFm/SecretConfig.h.template` | 14 | 14/0/0 | P | `shared/scrobble/SecretConfig.h.template` | Two `#define`s. The real file is ignored by git and has to exist on every build machine. | none |

### Services

| File | Lines | C/F/N | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|---|
| `Services/RateLimiter.h` | 44 | 44/0/0 | M | `common/RateLimiter.h` | block clock | RateLimiterTests |
| `Services/RateLimiter.mm` | 80 | 80/0/0 | M | `common/RateLimiter.cpp` | `@synchronized`, `CFAbsoluteTimeGetCurrent` | RateLimiterTests |
| `Services/ScrobbleCache.h` | 70 | 60/0/10 | S | `core/ScrobbleStore.h` | NSArray, NSSet | none |
| `Services/ScrobbleCache.mm` | 254 | 150/0/104 | S | `core/ScrobbleStore.cpp` + `mac:Services/QueueFileMac.mm` | dispatch queues, NSTimer, NSKeyedArchiver, `~/Library` path | only the queue model |
| `Services/ScrobblePolicy.h` | 38 | 38/0/0 | M | `core/ScrobblePolicy.h` | `NS_ENUM`, NSTimeInterval | LastFmProtocolTests |
| `Services/ScrobbleService.h` | 82 | 82/0/0 | M | `core/ScrobbleService.h` | NSUInteger, block types | none |
| `Services/ScrobbleService.mm` | 334 | 290/0/44 | S | `core/ScrobbleService.cpp` + `mac:` facade | singletons, NSTimer, notifications, SDK console and configStore calls | only policy and rate limiter |

### UI

| File | Lines | C/F/N | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|---|
| `UI/ScrobbleColorUtils.h` | 42 | 14/0/28 | S | `core/Argb.h` + `mac:` NSColor part | NSColor | none |
| `UI/ScrobblePreferencesController.h` | 14 | 0/0/14 | N | `mac:` | NSViewController | none |
| `UI/ScrobblePreferencesController.mm` | 779 | 175/0/604 | S | `core/PreferencesModel.h/.cpp` + `mac:` | AppKit controls and constraints | none |
| `UI/ScrobbleStatusController.h` | 14 | 0/0/14 | N | delete, or `mac:` | Nothing instantiates this class | none |
| `UI/ScrobbleStatusController.mm` | 152 | 25/0/127 | S | `core/StatusText.h`, only if the class is kept | AppKit | none |
| `UI/ScrobbleWidgetController.h` | 26 | 0/0/26 | N | `mac:` | NSViewController | none |
| `UI/ScrobbleWidgetController.mm` | 1436 | 850/0/586 | S | `core/WidgetModel.h/.cpp`, `core/ChartCache.h`, `core/LastFmLinks.h`, `core/WidgetMenus.h` + `mac:` | NSImage dictionaries, NSTimer, NSMenu, notifications, singletons | only the slideshow rules |
| `UI/ScrobbleWidgetView.h` | 178 | 75/0/103 | S | `core/WidgetTypes.h`, `core/WidgetViewState.h` + `mac:` | NSImage, NSColor, delegate protocol | none |
| `UI/ScrobbleWidgetView.mm` | 1864 | 610/0/1254 | S | `core/WidgetHitTest.h`, `core/WidgetViewState.cpp`, `core/WidgetLayout.h`, `core/WidgetMenus.h` + `mac:` | AppKit drawing, events, Core Animation, text measurement | only WidgetLayoutMath |

### Other

| File | Lines | C/F/N | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|---|
| `Prefix.pch` | 35 | 0/0/35 | N | `mac:` | Cocoa. It is force-included in every file, so it hides missing includes; core must also compile without it. | none |
| `fb2k_sdk.h` | 20 | 0/20/0 | F | `fb2k/fb2k_sdk.h` | nothing. Drop the `helpers/input_helpers.h` include and the legacy `cfg_var` define: no source file here uses either. | none |

**Total: 10462 lines in 57 files.** Estimated 6155 core, 628 fb2k, 3679 platform. By class: 5 P, 22 M, 21 S, 2 F, 7 N.

Not counted: `Resources/Info.plist` (37 lines, N) and `Scripts/` (Mac build). Two of the scripts have to change, see step 0.

## What moves out of the split files

Line numbers refer to the current files.

### `UI/ScrobbleWidgetView.mm`

| Lines | Method | Moves to | Notes |
|---|---|---|---|
| 16-26 | layout constants | `WidgetLayout.h` | `kProfileHeight` is unused |
| 202-244 | `apiPeriodForPeriod`, `titleFor...` | `WidgetTypes.h` | API period strings are protocol, titles are UI text |
| 331-351 | `mouseEntered:`, `mouseExited:` | `WidgetHitTest.h`: reset of the hover state | Native code only reports enter and leave |
| 353-439 | `mouseMoved:` | `WidgetHitTest.h`: `HoverState hoverAt(point, geometry, mode, state)` | View redraws when the returned value differs from the last one |
| 441-531 | `mouseDown:` | `WidgetHitTest.h`: `Command clickAt(...)` | Order of tests matters, see below |
| 533-560 | `scrollWheel:` | `WidgetViewState::scrollBy(delta, precise)` | 20 units per line for non-precise wheels |
| 562-582, 584-604, 642-657, 671-685, 693-744 | period, type, view mode, count and slideshow menus | `WidgetMenus.h`: list of {command id, title, checked, enabled, separator, header} | Mac builds an NSMenu from it, Windows an HMENU |
| 758-769 | `rightMouseDown:` | `WidgetHitTest.h`: `rightClickAt(...)` | Slideshow button opens the slideshow menu, everything else the context menu |
| 773-802 | arrow fade | easing function only | 0.15 s, `1-(1-t)^2` |
| 839-871 | state dispatch and messages | `WidgetViewState`: which screen, which text | Five message strings here; a sixth, "No recent tracks", is in 1461-1472 |
| 884-901 | refresh dots | positions and alphas | 8 dots. `M_PI` is not defined by MSVC by default; use `std::numbers`. |
| 907-996 | `computeGeometry`, `clearGeometry`, the logic of `drawMessageState` | `WidgetViewState::layout(size, TextMeasurer&)` | Text widths are the only native input |
| 1108-1127, 1178-1206 | pill text and chevron, link icon points | `WidgetLayout.h` | |
| 1217-1263, 1300-1334 | placeholder text rects, rank badge rect | `WidgetLayout.h` | Badge needs measured text |
| 1372-1397 | footer text and rects | `WidgetLayout.h` | Time formatting stays native |
| 1404-1449 | arrow strips and chevron points | `WidgetLayout.h` | |
| 1502-1581 | track row layout and visible-row test | `WidgetLayout.h`: `TrackRowGeometry` | Art, text, time and separator rects |
| 1593-1642 | tooltip text, size and placement | `WidgetLayout.h`: `tooltipGeometry` | Clamp 100-250, flip above when it does not fit |
| 1683-1707 | centred message position | `WidgetLayout.h` | Needs measured text |
| 1711-1740, 1748-1812 | style transition | pairs of from/to rect and radius | Animation itself is native |
| 1833-1862 | scroll reset in setters | `WidgetViewState` setters | |

Stays native: tracking area, canvas subview, glass view, all drawing, SF Symbols, Core Animation, `refreshDisplay`.

### `UI/ScrobbleWidgetController.mm`

Today the controller keeps its state partly in itself and partly in the view (`topAlbums`, `recentTracks`, `scrobbledToday`, `state`, `errorMessage`). In core all of it belongs to one `WidgetModel`; the view only receives a snapshot.

| Lines | Method | Moves to |
|---|---|---|
| 23-105 | image cache | Policy moves (http/https only, 100 entries, cache checked first). Download goes through `HttpTransport`, decoding is native. |
| 108-116, 583-623 | cache entry, key, expiry, `isShowingChartPeriod` | `ChartCache` |
| 178-218 | settings to view state | `WidgetModel::applySettings` |
| 267-335 | appear, disappear, refresh timer | `WidgetModel::setVisible`, `onRefreshTimer` |
| 339-407 | slideshow scheduling and advance | `WidgetModel` with an injected timer |
| 411-450 | auth and queue handlers | `WidgetModel` event handlers |
| 454-551 | period, type, mode and count switches, `fetchRecentTracks` | `WidgetModel` |
| 553-579 | recent track images | `WidgetModel` (which URLs to load); images by URL string |
| 627-787 | `refreshStats...`, `fetchScrobbledTodayCount` | `WidgetModel`. The most valuable block here: stale-reply, keep-content and error rules, untested today. |
| 791-911 | chart images, scraping, track info | `WidgetModel::planImages` |
| 915-1081 | delegate methods | `WidgetModel` commands. The links (964-1027) become `LastFmLinks.h`. |
| 1083-1161 | context menu | `WidgetMenus.h` |
| 1165-1199 | menu actions | `WidgetModel` commands |
| 1203-1389 | streak start, progress, completion, optimistic updates, Now Playing row | `WidgetModel` and `StreakCache` |
| 1391-1428 | settings changes, `isWebURL` | `WidgetModel`, `common/Url.h` |

### `LastFm/LastFmClient.mm`

| Lines | Method | Moves to |
|---|---|---|
| 59-79, 122-138 | parameters, signature, form body, GET query | `LastFmApi` builds an `HttpRequest` struct |
| 82-119, 140-175 | reply handling (written twice) | one `decodeReply(bytes)` in core; NSURLSession in the transport |
| 180-279, 429-661 | endpoints | `LastFmApi`. `fetchAlbumInfo` (608-631) has no caller; do not port it (its parser method is only used by a test). |
| 283-301 | recent tracks | `LastFmApi` |
| 305-425 | artist page scraping | `ArtistImageScraper`: page URL, `extractImageUrl(html)`, result cache |
| 665-939 | rate estimate, day check, discovery, cancel, retry | `StreakDiscovery` with injected API, scheduler and calendar |
| 943-956 | `cancelAllRequests` | no caller; do not port |

### Other splits

- **`LastFmAuth.mm`**: 64-70, 74-98 and 102-293 become `AuthFlow`, which takes `SecretStore`, `Scheduler`, `openUrl` and `LastFmApi`. `downloadProfileImage` (212-233) and `profileImage` stay native. 297-310 (validation) moves.
- **`ScrobbleService.mm`**: 67-331 move whole. Settings arrive as a struct, console lines go through a log callback. The Mac class remains as a thin facade that posts the notifications, so the UI does not change in the same step.
- **`ScrobbleCache.mm`**: 67-157 and the 2-second save delay move. 25-42 (write), 161-175 (path) and 177-205 (load) stay native on Mac.
- **`PlaybackCallbacks.mm`**: 209-266 `extractTrackInfo` splits into reading the SDK (fb2k) and `makeTrack(artist, title, album, albumArtist, trackNumber, length)` in core.
- **`ScrobblePreferencesController.mm`**: cache duration table (226-229, 411-441, 479-496), style mapping (445-450, 501-506), account panel state per auth state (576-621), button action (624-643), status texts (654-669), delete question (702-714), row text (753-766).
- **`ScrobbleTrack.mm`**: 13-72 and 120-145 move; 74-116 (archive) stays on Mac.

## Behaviour that must not change

### Strings

- **Length limits** in `ScrobbleTrack isValid` (1024 for artist and title) count UTF-16 units, not bytes. A byte count would reject long Cyrillic or Japanese names that pass today.
- **Error footer** cuts at 57 UTF-16 units and appends `...` when the text is longer than 60. It can cut a surrogate pair in half today; cut before the pair instead.
- **Equality** is literal: precomposed and decomposed forms are different (*probed*). Compare UTF-8 bytes. Nothing in this component normalizes or collates.
- **Invalid UTF-8 tags**: `stringWithUTF8String:` returns nil. An invalid artist or title means the track is not scrobbled; an invalid album or album artist becomes empty and the track is still scrobbled. A `std::string` would pass the bytes on. Validate in `makeTrack`.
- **Only the first value** of a multi-value artist field is used (`meta_get(field, 0)`). Track number is `atoi`; duration is truncated to whole seconds.
- `lowercaseString` is used for the artist image cache key and for URL schemes only. ASCII lowercase is enough for schemes; for the key it costs at most a second lookup.

### Requests

- **Signature**: keys sorted, `format` and `callback` left out, key and value concatenated, secret appended, MD5 as lowercase hex. All keys are ASCII, so byte order matches `compare:`. `artist[10]` sorts before `artist[2]`, and `trackNumber[0]` before `track[0]` (*probed*).
- **Form body** keeps `A-Z a-z 0-9 ! $ ' ( ) * , - . / : ; ? @ _ ~` and escapes everything else with uppercase hex (*probed*, minus `& = + #` removed by the code). Pair order is undefined today.
- **GET queries** use NSURLQueryItem, which has a different set: `+` and `;` stay unescaped, `& = #` are escaped (*probed*). A server that reads `+` as a space would look up the wrong title. Keep it first, then decide.
- **Page links** use the path set: `? # % [ ] "` and space are escaped, `/ & + = @ :` handling differs (`/` kept, `:` escaped) (*probed*). An artist called `AC/DC` therefore gives a path with a real slash.
- Empty optional fields, zero duration and zero track number are left out.
- User-Agent is `foo_scrobble_mac/1.0`; the artist page uses a Mac browser string. Timeouts: 30 s per request, 60 s in total, 10 s for the artist page, 15 s for images with 4 connections per host.
- **The HTTP status is never looked at.** Any reply with a body goes to the JSON parser, and Last.fm's `error` code decides. A transport that turns 4xx or 5xx into its own error and drops the body would hide codes such as 9 (sign out) or 29 (retry). The artist scraper also reads the body of an error page and caches "no image" for that artist.
- NSURLSession with the default configuration also supplies redirects, decompression, the system proxy, cookies and an HTTP cache. The Windows transport has to provide or deliberately omit each of these.
- The rate limiter covers only scrobble batches. Charts, streak checks, `track.getInfo` and artist pages are not limited: an artist chart starts one page request per artist at once.
- `limit` is capped at 50 for charts and 200 for recent tracks.
- Timestamps in `from` and `to` are formatted with `%.0f`; `timestamp[n]` is an integer.

### JSON

- Counts arrive as strings or numbers. `integerValue` skips leading spaces, stops at the first non-digit, gives 0 for text and saturates at the int64 limits (*probed*). `strtoll` in the C locale matches; `std::stoll` throws and `std::from_chars` skips neither spaces nor `+`.
- `date.uts` goes through `doubleValue`; only values above 0 count, and only if they are strings.
- `nowplaying` and `error` are tested for presence. An explicit `null` counts as present.
- One recent track arrives as an object instead of an array. Top lists do **not** get this treatment: a single chart item gives an empty list today.
- NSJSONSerialization keeps the **first** of two equal keys, accepts a trailing comma, and rejects top-level strings, a lone surrogate escape, trailing text and out-of-range numbers (*probed*). Real replies should contain none of these, but the parser choice should be tested against them.
- Some paths call string methods without a type check, for example `artist.#text` or `@attr.accepted` being `null`. Those would raise an exception today; returning empty or 0 is an improvement.
- The placeholder image hash `2a96cbd8b46e442fc41c2b86b821562f` stops the search at once in `bestImageURLFromArray`, but the scraper continues with its next pattern.
- The profile image has its own selection rule: the first `extralarge` entry, otherwise the last `large` one, with no placeholder check.
- `URLWithString:` escapes illegal characters on current macOS (*probed*) and returns nil on older ones. Core keeps the URL as a string; the platform converts it.

### Scraping

Five case-insensitive patterns, tried in order over the whole page; `[^>]*` crosses line breaks. `std::regex` is a poor replacement: it is recursive in common implementations and can overflow the stack on a large page. Write a small scanner and check it with saved pages.

### Queue and submission

- **Identity**: the queue removes tracks by object identity (`ScrobbleTrack` has no `isEqual:`). With value types use `submissionId`, which copies share. Test that a requeued batch keeps its order at the front.
- **Duplicates**: same artist and title and less than 60 s apart, among pending tracks and those submitted with a timestamp in the last 30 minutes. In-flight tracks are not checked.
- `enqueueTrack` does not save. The file is written after submit, requeue or delete (2 s later), and at shutdown.
- Tracks in flight at shutdown are not in the saved file.
- `ScrobbleService stop` and `queueTrackForShutdown` must write before returning, behind any write already queued.
- Tracks loaded from disk are not validated again.
- The queue is guarded by a serial dispatch queue and may be used from any thread (`queueTrackForShutdown` is documented so). Core needs a mutex with the same reach. The change notification always arrives later, on the main thread.
- A reply without an `error` marks the whole batch as submitted, also when Last.fm reports some or all of it as `ignored`.
- The timestamp sent is the start of playback. It is stamped at the boundary (next track, pause, stop), not when the track qualifies.
- Batch size 50, rate 5 per second, burst 750, backoff 5 s doubling to 300 s. An empty queue still uses up a token.
- `RateLimiter` runs on wall time although its comment says monotonic. A steady clock is safe; the tests cover a clock that goes backwards.

### Time

- Day boundaries are local calendar days, stepped by calendar day, not by 86400 s. In zones where midnight does not exist on a clock-change day, `startOfDayForDate:` returns the first valid time; `mktime` may not. Core takes a `LocalCalendar` interface with fixtures for such a day.
- `std::chrono` time zones are not a safe choice yet: check libc++ support for the macOS 12 target before relying on them.
- If the check for today fails, the error is ignored and today counts as "no scrobbles"; only the later days are retried.
- Now Playing entries come back in date-range queries too and must not count as a scrobble (`containsActualScrobbles`).
- A streak is valid only while the time zone name is unchanged. Windows zone names differ, which is fine because the name is never stored.

### Geometry and input

- Origin is top-left. `NSPointInRect` includes the left and top edges and excludes the right and bottom ones.
- Click order: profile link, slideshow, reload, view pill, period, type, count, left arrow, right arrow, items. The first three test the point; the pills and arrows use the flags of the last mouse move.
- The 32-point arrow strips cover the outer tiles, so clicking there changes the view. Below 64 points of content width the left strip wins.
- Bubbles are hit-tested by their square, and the first match wins where squares overlap.
- Item rects are not clipped for hit testing, so an item scrolled under the header still reacts there.
- At narrow widths the pills run under the buttons, and the buttons win.
- Layout uses `double`. Keep it: tests compare to 1e-6. The bubble table is `float` and is widened on use; keep the `f` literals so the results stay the same.
- Chart images are centre-cropped to fill their tile; track-row art and the profile image are stretched to a square.

### Widget state

- **Late replies**: a chart reply for a screen no longer shown is cached with its images but does not touch the view; a recent-tracks reply for another mode or count is dropped. The "scrobbled today" count is applied whatever is shown.
- **Errors with content present** differ by mode: charts keep the content and put "Refresh failed: ..." in the footer; recent tracks keep the content and show nothing.
- **Shared or per widget**: several widgets can exist at once. Image cache, streak cache, client and settings are shared; the chart cache, period, type and timers belong to each widget. `WidgetModel` must not own the shared ones.
- **Lifetime**: chart and recent-track completions hold the controller strongly, so it outlives a request. A core model destroyed with its window needs a weak or alive token in every callback.
- **Timers** are NSTimers in the default run loop mode, so they do not fire while a menu is open. `WM_TIMER` messages are delivered inside `TrackPopupMenu`, so on Windows the slideshow could change the screen under an open menu.
- With a cache duration of 0 an entry has expired by the next read. Images must still reach the view, as `addChartImages` does now.

### Stored data

All keys have the prefix `foo_scrobble.` in configStore.

| Key | Type | Default | Values |
|---|---|---|---|
| `enable_scrobbling`, `enable_now_playing` | bool | true | |
| `submit_only_library` | bool | false | shown in preferences, read by nothing else |
| `submit_dynamic` | bool | true | shown in preferences, read by nothing else |
| `widget_stats_enabled` | bool | true | |
| `widget_max_albums` | int | 10 | request capped at 50; no control for it |
| `widget_refresh_interval` | int | 300 | seconds; 0 or less means no timer; no control for it |
| `widget_cache_duration` | int | 300 | seconds; 14 choices from 0 to 15552000 |
| `widget_display_style` | string | `default` | `default`, `playback2025`; anything else means default |
| `widget_bg_color` | int | 0 | unsigned 0xAARRGGBB |
| `widget_glass_bg` | bool | false | |
| `widget_view_mode` | string | `charts` | `charts`, `tracks` |
| `widget_recent_track_count` | int | 10 | 10, 30, 50; not checked on load |
| `widget_slideshow_enabled` | bool | false | |
| `widget_slideshow_interval` | int | 30 | 12 choices, otherwise 30 |
| `widget_slideshow_screens` | int | 15 | bit mask, 0 means all |
| `streak_display_enabled` | bool | true | |
| `streak_cache_duration` | int | 3600 | seconds |
| `streak_request_interval` | int | 5 | seconds |
| `artist_format`, `title_format`, `album_format`, `album_artist_format`, `track_number_format`, `skip_format` | string | see header | declared, used by nothing |

- Colours: `ScrobbleARGBFromColor` truncates (`x * 255`), it does not round. The widget treats only the value 0 as unset, preferences treat any colour with alpha 0 as unset.
- The slideshow writes `widget_view_mode` on every change between charts and tracks. Period and chart type are not stored.
- **Queue file**: `~/Library/foobar2000-v2/scrobble_cache.plist`, an NSKeyedArchiver archive of an array of `ScrobbleTrack`, deleted when the queue is empty. The class name is part of the format: if the Objective-C class goes, map the name with `setClass:forClassName:`. Only the Mac needs this format. A file that cannot be read is deleted.
- **Session**: Keychain service `com.foobar2000.foo_scrobble_mac`, accounts `lastfm_session` and `lastfm_username`.
- **Identifiers**: preferences `7A1B2C3D-4E5F-6A7B-8C9D-0E1F2A3B4C5D`, widget `9C3E5B2A-1D4F-6E8A-BCDE-23456789ABCD`, layout name `lastfm_scrobbler` and its five aliases.

### Oddities found while reading

These are existing behaviour. The extraction should reproduce them; whether to fix them is a separate decision.

1. **Scrobbles made offline appear to be dropped.** `handleScrobbleError` casts any NSError code to a Last.fm code. A network failure (for example -1009) or a reply that is not JSON (3840) matches no rule in `ScrobbleActionForErrorCode`, so the result is Drop: the tracks are marked as submitted and leave the queue. README and changelog promise an offline queue with retry. This also hits the saved queue: at startup a network error counts as a valid session, so `processQueue` runs and each batch is dropped in turn until the queue is empty. An HTML error page from the server has the same effect as being offline. Found by reading, not reproduced. A typed error in core has to decide this case explicitly.
2. **Account change keeps old data.** `ScrobbleDidChangeAccountNotification` is never posted and `invalidateCache` and `invalidateForUsername:` are never called, so charts and streak of the previous user can show until they expire.
3. "Only scrobble tracks in Media Library" and "Scrobble from dynamic sources" have no effect.
4. The daily rate request at the start of streak discovery chooses a strategy nobody reads. It costs one request.
5. Every token poll that is not yet approved switches the auth state to Exchanging and back, and any other error during polling ends the sign-in.
6. The final progress callback reports `isComplete = YES` even when retries ran out.
7. **Suspended is permanent**: after error 10 or 26 the service stays suspended until the user signs out and in again, or restarts.
8. A retry timer or a batch reply that arrives after sign-out or after `stop` sets the state back to Idle without checking either.
9. Signing in while the widget is visible does not start streak discovery; only `viewWillAppear` does (the other caller hangs on the notification from oddity 2).
10. Every auth notification while signed in, including the one for the downloaded profile image, calls `refreshStats` without keeping content. If the first reply is not cached yet, the chart is requested twice.
11. `clearGeometry` does not reset the two arrow flags, so a click where an arrow was still changes the view during Loading, until the mouse moves.

## Dependencies on other components

- **No source file of this component includes another component.** From `shared/` it uses `version.h`, `component_info.h`, `common_about.h` (all usable on Windows as far as this component needs) and `PreferencesCommon.h` (AppKit).
- **JL Shell** refers to the layout name `lastfm_scrobbler` (`ShellSettings.cpp` 119 and 139, and its tests). Keep the name on Windows if the shell is ever ported.
- **Biography** has its own Last.fm client, response parsing and rate limiter, and uses the same `LASTFM_API_KEY` macro. The rate limiter exists four times: here, in Biography (`BiographyRateLimiter`), in Tidal (`JLTidalRateLimiter`) and in `shared/RateLimiter` (`JLRateLimiter`). One `common/RateLimiter` may be able to serve all four; the other three were not compared here. JSON helpers and percent encoding should be agreed with the Biography map.
- `Scripts/build_all.sh` and `Scripts/release_component.sh` name the component directory; `package.sh`, `sync-versions.sh`, `worktree-setup.sh` and `shared/sdk_config.rb` name the component or its version macro.

## Facilities needed

From a common core library:

| Facility | Used for |
|---|---|
| JSON reader with tolerant accessors (`asInt` from string or number, `asDouble`, object-or-array, presence including `null`) | all replies |
| UTF-8 validation, UTF-16 length and truncation | validation, error text |
| Percent encoding with a chosen set (form, query, path) | requests, links |
| URL scheme check (http and https only) | images, links |
| ASCII case-insensitive text scanner | artist pages |
| MD5 | signature |
| UUID or other unique id | `submissionId`, cancellation tokens |
| `HttpTransport` interface: GET and POST, headers, timeouts, cancel, connection limit per host, body delivered for any HTTP status, reply on the main thread; typed error (network, decode, API) | everything online |
| `Scheduler` interface: run on the main thread, one-shot and repeating timers, cancel | service, auth, widget, streak |
| `Clock` and `LocalCalendar` interfaces | scrobble time, midnight, streak |
| `SecretStore` interface | session |
| `QueueFile` interface: load, atomic write, delete; serial background writer with a blocking flush | saved queue |
| `openUrl` callback | sign-in, links |
| Image loader returning an opaque native handle, keyed by URL string | charts, rows, profile |
| Local time and date formatting (native) | footer, queue table |
| Alive token or weak callback helper | async replies after the owner is gone |
| `Rect`, `Size`, `Point` with AppKit's containment rule | layout, hit testing |
| `TextMeasurer` interface | pills, badge, tooltip, rows |
| Menu model | five view menus and the context menu |
| Bounded cache | artist image URLs (200), images (100) |
| Rate limiter, listener list, log callback, mutex-guarded queue | service |

From a common fb2k layer: configStore access with defaults and exception guards (this component has a complete set in `ScrobbleConfig.h` that could be the start), main-thread dispatch, console log.

## What the Windows version must supply natively

- **HTTP.** Two candidates: the SDK's `http_client` (GET and POST, `set_post_data` for a prepared body, `run_ex` to read error replies) on a worker thread with an `abort_callback`, or WinHTTP. `run` throws on any status other than 2xx, so only `run_ex` fits. Outstanding requests have to be aborted and their threads joined before the component quits; the Mac `stop` cancels nothing. The SDK header shows no timeout setting, so one has to be built with the abort. Neither has been tried.
- **Session storage**: Credential Manager or DPAPI.
- **Queue file**: a new format in the profile folder, written to a temporary file and renamed. No Mac archive needs to be read.
- **Preferences page**: WTL dialog with `preferences_page_v3`, Apply and Reset semantics (the Mac page saves at once), dark mode hooks, list view with multi-select and a confirmation box.
- **Widget**: `ui_element` with a child window, Direct2D and DirectWrite drawing, WIC image decoding, DPI scaling, `TrackMouseEvent` for leaving, wheel deltas converted to lines or units, HMENU from the menu model, double buffering.
- **Icons**: reload, slideshow and profile use SF Symbols, so Windows needs its own vector shapes. The link icon and the chevrons are drawn from points that can be shared.
- **Style transition**: draw interpolated rects and radii on a timer instead of Core Animation, or switch without animation at first.
- **Glass background**: no direct equivalent. Hide the setting on Windows.
- **Browser**: `ShellExecute` with http and https only.
- **Time text**: `GetTimeFormatEx` and `GetDateFormatEx` for the footer and the queue table.
- **System colours and font** from the host's `ui_config` instead of `labelColor` and similar. The fixed greys and alphas can be shared.
- **Error text**: network errors use `localizedDescription` on Mac; Windows needs its own messages.
- **Credentials**: `SecretConfig.h` on the Windows build machine, without printing it in CI logs.

## Suggested order of extraction

Each step ends with the Mac component built through its script and all tests passing. Steps 1 to 4 need no UI work.

0. **Build support.** The Xcode generator reads five fixed `src/` folders and keys files by base name; add the shared folders and check that no two names collide. `run_tests.sh` lists each suite by hand and compiles as C++17 while the product is C++20; raise it to C++20 and compile core tests as plain C++ without the prefix header.
1. **Move the plain files**: `PlaybackTracker`, `ScrobbleRules` (add includes), `StreakWalker`, and `LastFmConstants` without the credentials. Update includes and test paths only.
2. **Geometry and small rules**: `WidgetLayoutMath`, `WidgetSlideshow`, `RateLimiter`, `ScrobblePolicy`, `LastFmErrors`, `StreakValidity`. The view converts `Rect` to `NSRect` at one place. Convert the existing tests, keeping their expected values.
3. **Protocol**: JSON reader, percent encoding, MD5, then request builder, response parser and the two models. First record what the current code does with a set of saved replies, including the JSON cases above, and run old and new side by side in one Objective-C++ test before removing the old one.
4. **Track and queue**: `ScrobbleTrack`, `ScrobbleQueue`, `StreakCache`. Keep an Objective-C `ScrobbleTrack` only for the archive. Add a test that reads an archive written by the released version.
5. **Service**: `ScrobbleStore` and `ScrobbleService` with injected transport, scheduler, clock and settings. Write state machine tests first; there are none. Settle the handling of network errors (oddity 1) here.
6. **Client**: `LastFmApi`, `StreakDiscovery`, `ArtistImageScraper`, then `AuthFlow`. NSURLSession becomes the Mac transport.
7. **fb2k layer**: config store, `PlaybackCallbacks.cpp`, `ScrobbleInit.cpp`. After this step scrobbling itself has no Objective-C above the transport, storage and timers. A Windows build without a widget is possible from here.
8. **View logic**: hit testing, menus, row and tooltip geometry, `WidgetViewState`. Drawing code reads the results.
9. **Widget model**: move the controller's state and rules, in the order chart cache, links, slideshow, refresh, images, streak. Test late replies, errors with and without data, and changes of screen during a request.
10. **Preferences model**: duration table, account panel state, texts.

Steps 1 to 4 carry little risk because tests exist. Steps 5, 6 and 9 hold most of the value and have almost no tests today, so their tests come first.

Decisions needed before the matching step: whether to delete the unused `ScrobbleStatusController` (10), whether to fix the oddities (steps 5, 6, 8 and 9), and how the Windows component should behave when `foo_scrobble` by gix, the Windows component this one is based on, is installed as well, since both would submit the same plays.
