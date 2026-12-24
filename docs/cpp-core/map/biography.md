# Artist Biography: extraction map

Slice: `extensions/foo_jl_biography_mac` at `492ccaa1` (`dev/cpp-core`). Paths in the tables are relative to its `src/`. Every source and test file was read. Nothing was built and no test was run for this map. Line splits are estimates from reading.

Statements marked **[checked]** were tested against Foundation on macOS 27.3.1 with a throwaway script. Everything else comes from reading the code. Defects listed below were found by reading and were not reproduced in the app.

A second reader checked the map against every product `.mm` file, the interface headers with logic, and `run_tests.sh`. All 69 files under `src/` (without `SecretConfig.h`) are listed with correct line counts and classes. The corrections are worked into the text below.

Classes: **P** already plain C++, **M** mechanical conversion, **S** split needed, **F** SDK layer usable on both platforms, **N** native only.

## Result in short

- No product code here is plain C++ today. The July refactor did separate the parsers, the matcher, the fetch state and the rate limiter from the SDK and AppKit, so 14 of the 19 `Core` units convert mechanically and 10 test suites exist to hold them in place.
- The larger gain is the untested orchestration: the panel state machine, the fetch and enrichment chain, the gallery coordinator, the caching policy, and the reply classification that five API clients each write out by hand (Deezer has a sixth, simpler version). None of it has a unit test.
- The views are small. About 535 lines of layout, hit testing, navigation and text choice can leave them.
- **Text rules are the main risk.** `containsString:` matches across Unicode normalization forms and respects character boundaries, while `isEqualToString:` does neither **[checked]**. A byte search in C++ would change which artists match.
- **Two panels interfere with each other today** through one shared fetcher (see "Existing defects"). Default UI on Windows makes several panels easy to add, so this needs a decision before the Windows version.

Estimate, in today's lines (8,205 under `src/`, without the untracked `SecretConfig.h`):

| Layer | Today | After extraction |
|---|---:|---:|
| core | 23 (the key template) | about 4,230 |
| fb2k | 0 separable (two small headers and code inside `.mm` files) | about 330 |
| platform | the rest | about 3,645 |

The platform figure still counts about 1,100 lines of API client code. Most of that is one request routine repeated, and it should shrink to one HTTP adapter. About 300 of the core lines use the SQLite C API: portable, but not "standard library only" (see "Decisions").

## Files

Target folders `core/`, `fb2k/` and `mac/` are layer names. The common layout is decided for the whole suite. "Tests" names suites in `Tests/`.

### Core

| File | Lines | Class | Target | What blocks it, what moves | Existing tests |
|---|---:|:-:|---|---|---|
| Core/ArtistGalleryCoordinator.h | 80 | S | core/GalleryCoordinator.h | Delegate protocol and `NSURL`. Becomes a class with an event callback. | None |
| Core/ArtistGalleryCoordinator.mm | 249 | S | core/GalleryCoordinator.cpp | About 150 move: the request decisions 42-154 (same artist already loading, cache hit, sources to ask, skipped source, stale result), `cancelCurrentFetch` 156, `finishFetchWithState` 185-213 and the order of its events. Blocks: dispatch group, `dispatch_after`, singletons. Needs a scheduler, a source interface and a cache interface. | None. Its state is covered by GalleryFetchStateTests |
| Core/ArtistGalleryData.h | 81 | M | core/ArtistGallery.h | Foundation types | ArtistGalleryDataTests |
| Core/ArtistGalleryData.mm | 194 | M | core/ArtistGallery.cpp | Foundation types. `NSSecureCoding` 68-98 is dropped or stays on Mac with the file format decision. | ArtistGalleryDataTests (dedup, sort oracle, archive round trip) |
| Core/ArtistImage.h | 73 | M | core/ArtistImage.h | `NSURL`, `CGSize` | Through the gallery suites |
| Core/ArtistImage.mm | 129 | M | core/ArtistImage.cpp | As above; `NSSecureCoding` 87-120. Equality is by URL only. | Through the gallery suites |
| Core/ArtistImageCache.h | 91 | S | core/ImageCachePolicy.h | `NSImage` in the API | None |
| Core/ArtistImageCache.mm | 449 | S | core/ImageCachePolicy.{h,cpp}, mac/ image store | About 130 move: limits 16-20, one download per key with many waiters 175-248, scheme check 206, 24 h rule for gallery data 279-284, cost 150-151. The fitted size 390-403 never applies: the only caller of `cacheImage:` passes an image already decoded to that limit. Clear and size listing 337-387 have no user (see "Code nobody calls"), so less than 130 may be worth moving. `NSCache`, ImageIO, `NSURLSession`, bitmap work and folder lookup stay. | None (keys: GalleryCacheKeysTests) |
| Core/ArtistNameMatcher.h | 33 | M | core/ArtistNameMatcher.h | `NSDictionary` results; use a list of names and return an index | ArtistNameMatcherTests |
| Core/ArtistNameMatcher.mm | 79 | M | core/ArtistNameMatcher.cpp | Lowercasing and `containsString:` semantics, UTF-16 length. Mechanical once the text facility exists. | ArtistNameMatcherTests |
| Core/BiographyCache.h | 50 | S | core/BiographyStore.h | Foundation types | None |
| Core/BiographyCache.mm | 435 | S | core/BiographyStore.{h,cpp} (SQLite), core/BiographyRecordJson.{h,cpp} | About 360 move. Schema 67-91, all statements, staleness 221-223, one-hour touch rule 227-243, size limit loop 313-353, JSON columns 362-433. Stays: the folder 41-58, the serial queue. Clock must be injected (4 reads). The size loop does not do what it looks like (defect 10). | None |
| Core/BiographyCallbackManager.h | 56 | S | fb2k/ArtistFollower.h | ObjC observer protocol; becomes an abstract C++ observer | None |
| Core/BiographyCallbackManager.mm | 209 | S | fb2k/ArtistFollower.cpp | About 145 move: `getCurrentTrack` 125, `getSelectedTrack` 137-169, `extractArtistFromTrack` 171-209, the three events 65-123. The first-selected rule and the tag order can be core functions over callbacks. Uses `std::remove_if` and gets `<algorithm>` only from the precompiled header. Weak ObjC references and GCD stay, or are replaced by explicit registration and the SDK's main-thread callback. | None |
| Core/BiographyData.h | 129 | M | core/BiographyData.h | Imports Cocoa for `artistImage`, an `NSImage` that nothing sets. Remove the field and the import. | LastFmParsingTests |
| Core/BiographyData.mm | 174 | M | core/BiographyData.cpp | Foundation types; default `fetchedAt` reads the clock. A plain struct replaces the builder. | LastFmParsingTests |
| Core/BiographyEmptyMessage.h | 23 | M | core/BiographyText.h | `NSString` | BiographyEmptyMessageTests |
| Core/BiographyEmptyMessage.mm | 19 | M | core/BiographyText.cpp | `NSString`. Good home for the other panel texts. | BiographyEmptyMessageTests |
| Core/BiographyFetcher.h | 63 | S | core/BiographyFetchFlow.h | Blocks, `NSError`, exposed dispatch queue | None |
| Core/BiographyFetcher.mm | 268 | S | core/BiographyFetchFlow.cpp | About 190 move: the whole sequence cache, Last.fm, stale fallback, MusicBrainz, Wikidata, Wikipedia, store 55-209; cancel 211; error mapping 254-266. Queue and main-thread delivery come from the scheduler. | None |
| Core/BiographyRequest.h | 46 | M | core/CancelToken.h | Becomes a shared atomic flag plus artist name | None |
| Core/BiographyRequest.mm | 52 | M | core/CancelToken.h | `@synchronized`, UUID. `requestId`, `elapsedTime`, `hasTimedOut` have no callers. | None |
| Core/BiographySource.h | 21 | M | core/BiographySource.h | `NS_ENUM`. Values are stored: fix them explicitly. | All suites that use images |
| Core/GalleryCacheKeys.h | 26 | M | core/GalleryCacheKeys.h | `NSURL`, `NSString` | GalleryCacheKeysTests (independent vectors) |
| Core/GalleryCacheKeys.mm | 38 | M | core/GalleryCacheKeys.cpp | CommonCrypto SHA-256, Unicode lowercasing, Unicode trim | GalleryCacheKeysTests |
| Core/GalleryFetchState.h | 60 | M | core/GalleryFetchState.h | `NSError`; becomes a typed error | GalleryFetchStateTests |
| Core/GalleryFetchState.mm | 120 | M | core/GalleryFetchState.cpp | `NSLock` to `std::mutex` | GalleryFetchStateTests (with a concurrency race) |
| Core/GalleryImageParsing.h | 40 | M | core/GalleryImageParsing.h | `NSDictionary` input; becomes the shared JSON value | GalleryImageParsingTests |
| Core/GalleryImageParsing.mm | 208 | M | core/GalleryImageParsing.cpp | JSON value, URL acceptance, UUID regex (write by hand) | GalleryImageParsingTests |
| Core/LastFmParsing.h | 36 | M | core/LastFmParsing.h | Dictionary in and out; use a struct for the result | LastFmParsingTests |
| Core/LastFmParsing.mm | 204 | M | core/LastFmParsing.cpp | JSON value, UTF-16 cap, tag regex, case-insensitive backwards search | LastFmParsingTests |
| Core/MusicBrainzParsing.h | 29 | M | core/MusicBrainzParsing.h | JSON value | MusicBrainzParsingTests |
| Core/MusicBrainzParsing.mm | 79 | M | core/MusicBrainzParsing.cpp | JSON value, last path component, Unicode digits | MusicBrainzParsingTests |
| Core/RateLimiter.h | 45 | M | common core library, RateLimiter.h | Block clock to `std::function` | RateLimiterTests |
| Core/RateLimiter.mm | 80 | M | common core library, RateLimiter.cpp | `@synchronized`. Same arithmetic as `shared/RateLimiter.mm` (`JLRateLimiter`), which has no injectable clock. One C++ class should replace both. | RateLimiterTests |
| Core/WikipediaParsing.h | 27 | M | core/WikipediaParsing.h | JSON value | WikipediaParsingTests |
| Core/WikipediaParsing.mm | 51 | M | core/WikipediaParsing.cpp | JSON value, Unicode trim | WikipediaParsingTests |

### API

| File | Lines | Class | Target | What blocks it, what moves | Existing tests |
|---|---:|:-:|---|---|---|
| API/AudioDbClient.h | 58 | S | core/ArtistSources.h | Blocks, `NSError` codes | None |
| API/AudioDbClient.mm | 245 | S | core/ArtistSources.cpp | About 85 move: status and body classification 122-192, URL 211-220, limiter wait 224-237. Session and queue go to the HTTP adapter. | Parsing only |
| API/BiographyAPIConstants.h | 72 | M | core/ApiConstants.h | `NSString`. `kImageCacheTTL`, `kMaxImageCacheSizeBytes`, `kMbidCacheTTL` have no users. User agent repeats the version by hand and names macOS. | Placeholder hash used by two suites |
| API/DeezerClient.h | 38 | S | core/ArtistSources.h | Blocks | None |
| API/DeezerClient.mm | 142 | S | core/ArtistSources.cpp | About 50 move: URL 61-68, classification 74-127. No limiter and no typed errors: anything but a network error is an empty result. | Matching and parsing only |
| API/FanartTvClient.h | 58 | S | core/ArtistSources.h | Blocks, `NSError` codes | None |
| API/FanartTvClient.mm | 233 | S | core/ArtistSources.cpp | About 75 move: classification 118-178, URL 196-208, wait 212-225 | Parsing only |
| API/LastFmBioClient.h | 63 | S | core/ArtistSources.h | Blocks, `NSError` codes | None |
| API/LastFmBioClient.mm | 267 | S | core/ArtistSources.cpp | About 80 move: classification with Last.fm error numbers 92-154, URL 219-230, wait 246-259. `fetchSimilarArtists` 161-207 and its URL 232-242 have no caller. | Parsing only |
| API/MusicBrainzClient.h | 55 | S | core/ArtistSources.h | Blocks, `NSError` codes | None |
| API/MusicBrainzClient.mm | 217 | S | core/ArtistSources.cpp | About 90 move: query escaping and URLs 66-83, 100-111; classification 152-187; wait 196-209 | Parsing only |
| API/SecretConfig.h.template | 23 | P | core/SecretConfig.h.template | Nothing. Macros only. Inject the keys: tests must build without them. `LASTFM_API_SECRET` is not used. | None |
| API/WikipediaBioClient.h | 47 | S | core/ArtistSources.h | Blocks, `NSError` codes | None |
| API/WikipediaBioClient.mm | 229 | S | core/ArtistSources.cpp | About 90 move: two-step lookup 61-136, title path 108-113, classification 168-199, wait 208-221 | Parsing only |

### Integration and top level

| File | Lines | Class | Target | What blocks it, what moves | Existing tests |
|---|---:|:-:|---|---|---|
| Integration/ComponentInfo.h | 19 | F | fb2k/ComponentInfo.h | Nothing. Macros plus the shared header, whose ObjC part is already guarded. Uses no SDK type, so it could equally be P. | None |
| Integration/Main.mm | 162 | S | fb2k/BiographyCallbacks.cpp, mac/Main.mm | About 90 move: play callback 78-104, playlist callback 107-148, `initquit` 151-162. `ui_element_mac` 35-75 and object wrapping stay. The About text 17-30 says "foobar2000 macOS" and gives Mac layout instructions, and `VALIDATE_COMPONENT_FILENAME` 32 names a `.component`: both need a value per platform. | None |
| Prefix.pch | 33 | N | stays | Mac precompiled header. Shared files must include what they use. | None |
| fb2k_sdk.h | 20 | F | fb2k/fb2k_sdk.h | Mac naming in comments. Includes `helpers/input_helpers.h`, which nothing here uses: drop it, so Windows does not need the helpers library for it. Whether `FOOBAR2000_HAVE_CFG_VAR_LEGACY` is needed at all: the component stores no `cfg_var`. | None |

### UI

| File | Lines | Class | Target | What blocks it, what moves | Existing tests |
|---|---:|:-:|---|---|---|
| UI/ArtistGalleryView.h | 57 | N | stays | View interface | None |
| UI/ArtistGalleryView.mm | 440 | S | core/GalleryStripLayout.{h,cpp} | About 110 move: sizes 14-19, aspect-fill crop 111-129, click against drag 182-197, height 247-252, item frames and content width 280-292, which items to load 359-376, item state. Layers, shimmer, tracking areas and scrolling stay. | None |
| UI/BiographyContentView.h | 52 | N | stays | View interface | None |
| UI/BiographyContentView.mm | 330 | S | core/BiographyPanelLayout.{h,cpp}, core/BiographyText | About 75 move: vertical split 123-138, bottom bar 148-180, the text runs 191-222, source line 228-233, ten tags 254-261, gallery visibility 291-311. Label heights and tag widths come in as measurements. | None |
| UI/BiographyController.h | 54 | S | core/BiographyPanelModel.h | View state enum | None |
| UI/BiographyController.mm | 387 | S | core/BiographyPanelModel.{h,cpp} | About 150 move: states 135-177, artist change and debounce 181-225, stop 227-240, result handling and error texts 244-300, gallery start 302-318, refresh 320-328, lightbox guard 367-374. View creation, timer and window stay. | None (empty text only) |
| UI/BiographyEmptyView.h | 21 | N | stays | View interface | None |
| UI/BiographyEmptyView.mm | 86 | S | core/CenteredStackLayout.h | About 20 move: layout 53-75. One stack function serves the empty, loading and error views. | None |
| UI/BiographyErrorView.h | 32 | N | stays | View interface | None |
| UI/BiographyErrorView.mm | 129 | S | core/CenteredStackLayout.h | About 35 move: layout 64-107 with the optional detail line and 85% width; default title | None |
| UI/BiographyLoadingView.h | 27 | N | stays | View interface | None |
| UI/BiographyLoadingView.mm | 96 | S | core/CenteredStackLayout.h, core/BiographyText | About 25 move: layout 54-75, message 77-84 | None |
| UI/LightboxWindowController.h | 50 | N | stays | Window controller interface | None |
| UI/LightboxWindowController.mm | 417 | S | core/LightboxModel.{h,cpp} | About 120 move: geometry 84-97 and 117-122, arrow points 153-166, hover 181-184, what a click means 196-207, key meaning 212-221, index clamp 261, navigation 298-314, arrows and counter 333-338, late image check 373, neighbours to preload 381-396. Panel window, drawing and screen choice stay. | None |

## Main extractions

### One request routine for the six clients

Last.fm, Fanart.tv, TheAudioDB, MusicBrainz and Wikipedia repeat the same steps: check cancel, wait for the limiter, check cancel, send, check cancel, map error, map status, decode JSON, check that the root is an object. Core gets a description of each source (host, timeout, limiter values, status rules, extra headers) and one routine that turns a transport result into a value or a typed error.

| Source | Timeout | Rate, burst | Status rules besides "not 200 is an error" |
|---|---:|---|---|
| Last.fm | 30 s | 1/s, 5 | JSON `error` 6 not found, 29 rate limited; only read when the status is 200 |
| MusicBrainz | 10 s | 1/s, 1 | 404 not found; 429 and 503 rate limited |
| Wikidata and Wikipedia | 10 s | 2/s, 10, one shared limiter | 404 no article |
| Fanart.tv | 10 s | 2/s, 5 | 404 not found; 429 rate limited |
| TheAudioDB | 10 s | 0.5/s, 5 | 429 rate limited |
| Deezer | 10 s | none | Not 200 is an empty result without an error |
| Image download | 60 s | none | Status is not checked; the bytes only have to decode |

The wait sleeps at most 0.1 s at a time and gives up after 5 s, **then sends anyway**. Waits block that source's serial queue. TheAudioDB refills in 2 s, so the limit is reached only with several requests queued.

- MusicBrainz, Wikidata and Wikipedia also send `Accept: application/json`; the others do not.
- Fanart.tv and TheAudioDB have a separate timeout error; the others report a timeout as a network error.
- Deezer returns an empty list without an error when cancelled; the others return a "cancelled" error.
- The limiter runs on the wall clock (`CFAbsoluteTime`). If the clock is set back, nothing refills until it catches up. A steady clock removes this; record it as a deliberate change.

### The panel model

Inputs: artist changed, playback stopped, debounce fired, fetch finished, retry, gallery events. Outputs: which view to show, its texts, timer start and stop, fetch and gallery commands. Rules to carry over:

- Debounce 0.3 s, restarted by each change. An empty artist acts as a stop.
- The first transition always applies: the state starts as "none", not as Empty.
- The fetch result is ignored unless its token is the panel's current one. A cancelled result changes nothing.
- There are **two token objects** per fetch. The panel makes its own and nobody ever cancels it; the fetcher makes another, which is the one cancelled. The panel's `isCancelled` check is therefore always false, and only the identity check and the "cancelled" error code protect it.
- An artist equal to the current one is ignored, also after an error, an empty result or a lost request. Only Retry (error view), a stop or another artist starts a new fetch.
- Retry skips the cache at first, but when Last.fm fails it returns **any** cached row, fresh or stale. A fresh row then shows as Content.
- `updateWithBiographyData` takes the summary only when the full text is **nil**, not when it is empty (see "Nil and empty").
- No biography text is Empty with the artist's name, and no gallery is requested.
- Stale data shows the Offline state, which looks the same as Content today.
- The gallery is requested with the corrected name from the reply, not with the name in the tag.

### Gallery

- Order of events matters to the view. On success: finished, then images. `setIsLoading:NO` rebuilds the items from the view's **old** image list first, so both events must reach the view in the same pass, as they do today through the main queue.
- 15 s limit for the whole set. Whoever wins `tryComplete` finishes. Later results are dropped. The requests themselves are not cancelled.
- On a cache hit there is no start or finish event, only images. The panel has already switched the strip to loading itself.
- A second request for the artist already loading is ignored, even with a different MBID. Retry does not bypass the 24 h gallery list.
- An empty result is not stored, so it is asked for again each time. Any non-empty result is stored for 24 h, also when a source failed or the 15 s limit cut it short.
- Sources are merged in the order they answer. That order decides which duplicate survives and how ties are ordered.
- Failure is reported only when every source that reported had an error and there is no fallback image.

### Code nobody calls

Found by searching the component. Do not port these without a reason; several are counted in the line estimates above.

- `prefetchBiographyForArtist`, `isFetching`, error code `Offline`, `fetchSimilarArtists`
- `BiographyCache`: `hasFreshCacheForArtist`, `clearCacheForArtist`, `clearAllCache`, `totalCacheSize`
- `ArtistImageCache`: `cancelPendingDownloads`, the clear functions, `diskCacheSize`, `memoryCacheCount` (always 0). `ArtistGalleryCoordinator`: `clearCache`, `clearAllCaches`
- `cancelAllRequests` of the Fanart.tv, TheAudioDB and Deezer clients
- Gallery view `scrollToIndex`, content view `clear`, `imagesOfType`, `imagesFromSource`, `hasImage`, `imageSourceDisplayName`, `displayMode`
- Data that is stored but never shown: similar artists, listeners, playcount, genre, country (the last two are never filled either). Keep the columns.

## Behaviour that must not change

### Nil and empty

`NSString` separates nil from empty, and `?:` tests only for nil. A plain `std::string` loses this, so use `std::optional` where it matters:

- A Last.fm text that holds only markup or the "Read more" link becomes an **empty** biography, not a missing one. If the summary has text, the panel still shows "No biography available."
- An empty Deezer `picture_xl` gives no image, even when `picture_big` is filled.
- SQLite stores an empty text as empty and nil as NULL, and reads both back unchanged.

### Text

- **Lowercase** is Unicode without a locale: `İ` becomes `i` plus U+0307, a final `Σ` becomes `ς` (U+03C2) **[checked]**. The biography key, the gallery key and the matcher all depend on it. ASCII lowercasing would orphan cached rows and files.
- **Equality** compares code units. Composed and decomposed `é` are different **[checked]**, so the same artist tagged both ways has two cache rows and two gallery files. Do not normalize keys without a decision.
- **`containsString:`** treats composed and decomposed forms as equal and does not match inside a character: `cafe` is not found in either form of `café`. An empty needle is not found **[checked]**. `hasPrefix:` was literal in the cases tried.
- **There are two matching rules.** `name:matchesRequested:` (TheAudioDB, MusicBrainz) accepts containment both ways and strips prefixes. `bestMatchInResults:` (Deezer) takes an exact match anywhere in the list, else only the **first** result, only if it contains the requested name, and strips nothing. There, only the requested name must have 4 units.
- **MusicBrainz** takes the first result with a score of at least 90, a matching name and a valid MBID.
- **"At least 4 characters"** in the matcher counts UTF-16 units of the lowercased names. Four units may be two emoji.
- **Prefix stripping** runs `the `, `a `, `an ` once each in that order, so `the a x` loses both and `a the x` only the first.
- **Trim** uses this set **[checked]**: U+0009 to U+000D, U+0020, U+0085, U+00A0, U+1680, U+2000 to U+200B, U+2028, U+2029, U+202F, U+205F, U+3000. It includes zero width space U+200B, which many C++ libraries leave out.
- **Biography cleaning, in order:** cut to 50,000 UTF-16 units; decode `&amp;` first, then `&lt; &gt; &quot; &#39; &nbsp;` (so `&amp;lt;b&amp;gt;` is decoded twice and stripped); remove `<[^>]+>`, which also runs across line breaks, so `I <3 this ... and > that` loses the middle **[checked]**; trim; cut at the **last** "Read more on Last.fm", ignoring case, which also drops any licence text after it; trim. `&nbsp;` becomes an ordinary space.
- A cut through a surrogate pair leaves a string without a UTF-8 form **[checked: no UTF-8 pointer]**, so the row is stored with a NULL biography. UTF-8 core cannot hold such a string. Cut one unit earlier; this is a deliberate, tiny difference.

### JSON

Behaviour of `NSJSONSerialization` with the options used here **[checked]**:

| Input | Result |
|---|---|
| Repeated key | First one wins |
| Trailing comma in an object or array | Accepted |
| Leading byte order mark | Accepted |
| Scalar at the root, text after the root, `NaN`, empty input | Rejected |
| Lone surrogate escape `\ud800` | Whole document rejected |
| Written text | `/` is written as `\/` |

- `integerValue` on text **[checked]**: leading space, sign and digits are read, the rest ignored; `"12abc"` 12, `"1.9"` 1, `"1e3"` 1, `"1,234"` 1, empty 0, too large gives the 64-bit maximum. Used for Fanart.tv likes, MusicBrainz score, Last.fm counts. JSON booleans also answer it.
- Last.fm sends an object in place of a one-element list for `tag` and `artist`. Today that yields no tags and no similar artists. Keep, and list it as a later fix.
- Some reads in `LastFmParsing` do not check types: `mbid`, `name`, `bio`, `stats` or the text fields as `null` would raise an ObjC exception. So would `artist` as `null` in the Last.fm reply (the client checks only that it is there), an `image` element or similar artist that is not an object, and TheAudioDB's `strArtist` as `null`. Tag names are not checked either: a tag whose `name` is `null` reaches the label. Core should treat them as missing. This turns a crash into missing data.

### URLs

- `NSURL URLWithString:` escapes invalid characters rather than refusing them **[checked]**: a space becomes `%20`, `ü` becomes `%C3%BC`, a stray `%` becomes `%25`, `[x]` becomes `%5Bx%5D`. The result depends on the macOS version and on the SDK the component links with, so it needs the same test inside the component's own toolchain.
- Image cache keys hash the **escaped** `absoluteString`. Core needs that same text or existing image files are missed once.
- Query items escape `&`, `=`, `#`, `%`, `"`, `[`, `]` and non-ASCII, but leave `+ ; / ? ' ( ) * ! $ , : @` alone **[checked]**. TheAudioDB's address uses a looser set that also leaves `&` and `=`. Titles for Wikipedia use the path set: `/`, `&`, `+`, `;` and `'` stay, `?`, `:` and `%` are escaped **[checked]**. Record these strings as fixtures before replacing the code.
- Only `http` and `https`, compared with case, are downloaded. `NSURL` keeps the case it was given **[checked]**, so `HTTPS://` is refused.

### Identifiers

- The MBID pattern ends in `$`, which in ICU also matches before a final line break, so an MBID with a trailing newline passes **[checked]**. A strict 36-character check is safer. It is a change and should be recorded as one.
- A QID is `Q` and Unicode decimal digits, not only ASCII ones.

### Order

- Sort: Fanart.tv before all others, then background, thumbnail, logo, banner, then likes, highest first. TheAudioDB, Deezer and Last.fm share one rank.
- `sortUsingComparator:` does not promise to keep ties in order. Use `std::stable_sort`; the existing oracle accepts any order of ties. First occurrence wins when a URL repeats.

### Stored data

- **Database:** `~/Library/Application Support/foobar2000-v2/biography_cache/biography.db`, a fixed path that ignores the real profile path. Table `artists`, 18 columns, `artist_name` primary key with `COLLATE NOCASE` (ASCII only, on top of the lowercased key). Times are Unix seconds as `REAL`. Source and image type are stored as integers: Unknown 0, Last.fm 1, Wikipedia 2, TheAudioDB 3, Fanart.tv 4, Deezer 5, Cache 6; thumb 0, background 1, logo 2, banner 3. `ArtistImageType` uses other numbers: background 0, thumbnail 1.
- `tags` is a JSON list of strings, `similar_artists` a JSON list of objects with `name`, `thumbnailURL`, `mbid`. Empty lists are NULL.
- Fresh for 7 days, inclusive. `last_accessed` is rewritten only when older than an hour. Above 100 MB, ten oldest rows go at a time, at most 50 rounds, then `VACUUM`. In effect all 50 rounds run (defect 10).
- **Images:** `~/Library/Caches/foo_jl_biography/images/`, name is SHA-256 in lowercase hex plus `_thumb` or `_full`, no extension, content always PNG, longest edge 200 or 2048. In memory: 50 images and 100 MB, but an image read back from disk is added without a cost, so only the count limits those.
- **Gallery lists:** `.../foo_jl_biography/gallery/`, SHA-256 of the lowercased and trimmed artist plus `_gallery`. Content is an `NSKeyedArchiver` archive with ObjC class names. Valid for 24 h by the file's modification date, not by the stored date.
- **Settings:** none. The component stores no configuration and has no preferences page. The layout parameter `mode` is read and never used.
- **Names:** element GUID `7A3E5B2D-4C6F-8E1A-9BDE-23456789ABCD`, layout name `biography` and its five aliases, display name "Artist Biography".

### Host rules

- The displayed track is the focused item if selected, else the first selected item, else the playing track. With no focused item the selection is not looked at.
- Artist: first value of `ARTIST`, then `ALBUM ARTIST`, `ALBUMARTIST`, `PERFORMER`; empty values are skipped, blank ones are not.
- Events: new track, stop, selection change in the active playlist, playlist activated. Focus changes, tag edits and stream title changes are not followed.
- A stop uses the selection only and does **not** look at the stop reason, so it also runs between two tracks. With nothing selected, each track change first clears the panel, cancels the fetch and forgets the artist, then loads it again, even for the same artist.
- A new track does not change the panel while a track is selected.
- Nothing is loaded when the panel is created. It waits for the first event.

### Layout

- Coordinates are AppKit's, origin at the bottom left. Rectangle tests are half open: the lower edges count, the upper ones do not. Pick one origin for the suite's core layout code and convert at the edge.
- Lightbox: images are never enlarged; 60 points on each side for arrows plus 40 in total; 80 points of height are kept free. While the next image loads, the last image's rectangle still decides what a background click is. Before the first image there is no rectangle, so any click closes.
- Lightbox: a hidden arrow has no hit area. On the first image, a click where the left arrow would be closes the window. A failed download leaves an empty background without a message.
- Lightbox: `images.count - 1` is unsigned. With no images it wraps and "next" would be allowed; only the panel's guard prevents it. The core model must handle an empty list.
- Gallery strip: a click counts below 5 points of movement; images are loaded up to 256 points beyond the visible part.

## Existing defects to decide on

The extraction should keep these as they are, with a test that names the behaviour, then fix them in separate changes.

1. **Second panel stuck.** `BiographyFetcher` is one shared object and every fetch cancels the previous one. With two panels open, both ask for the new artist, the first is cancelled, and it ignores the cancellation, so it stays on "Loading biography", and choosing the same artist again does not help. If the cancellation comes during the MusicBrainz or Wikipedia step, the first panel gets the partial result instead. Closing one panel also cancels the other's fetch.
2. **Incomplete result cached for 7 days.** When the MusicBrainz or Wikipedia step fails or is cancelled, the partial result is stored as fresh. "No biography found" can then stick for a week. The gallery list has the same fault for 24 h.
3. **Unknown artist reads as a network fault.** Every Last.fm error becomes a network error, so "artist not found" shows "Check your internet connection" and Wikipedia is not tried.
4. **Quick return to the shown artist.** Selecting B and then A again within 0.3 s returns early without stopping the timer, and B loads while A is selected.
5. **Thumbnails out of view never load.** `loadVisibleImages` runs only when the image list is set. Nothing calls it on scrolling or resizing.
6. **Late thumbnail in the wrong gallery.** The completion checks only the index, so an image for the previous artist can land in the new artist's strip.
7. **Artist names with `&`** are cut for TheAudioDB, because `&` stays unescaped. Names with `+` are likely read as a space by servers. A Wikipedia title with `/` becomes two path parts.
8. **Image folder grows without limit.** The declared 30 days and 200 MB are not used. `downloadQueue` with its limit of 4 is never given work, and `cancelPendingDownloads` cancels no download but drops the waiters.
9. **Gallery outlives the biography.** Stopping playback cancels the biography fetch, not the gallery fetch.
10. **Size limit deletes too much.** The loop reads `page_count * page_size` after each round, but deleting rows only frees pages inside the file; the number falls first at `VACUUM`, after the loop **[checked with the same query in SQLite 3.55, `auto_vacuum` off]**. Once the file passes 100 MB, all 50 rounds run and the 500 oldest rows go.
11. **Lightbox keys probably do nothing.** The window is a borderless `NSPanel` and nothing overrides `canBecomeKeyWindow`, which returns NO for that style **[checked; a titled panel returns YES]**. Arrow keys and Escape then never reach the view, and arrow hover, which is tracked only in a key window, does not light up. Not tried in the app. The About text promises keyboard navigation, so Windows should have it whatever is decided for Mac.
12. **Cancel can hit the next request.** `cancelAllRequests` asks the session for its tasks asynchronously and cancels all it finds. A new fetch starts right after it, so its task can be caught too. Its token is not cancelled, so the panel shows "Check your internet connection". By reading; the window is short. Core should cancel by request, not by session.
13. **Disk work on the main thread.** `cachedImageForURL:` reads and opens image files, and `cachedGalleryDataForArtist:` reads the gallery list, on the main thread, including full-size images when the lightbox opens and preloads.

## Dependencies on other components

- None on another component's code. No other component includes files from here.
- From `shared/`: `common_about.h`, `component_info.h`, `version.h`, `scripts/lib.sh`, `sdk_config.rb`. The `JLMatchesLayoutName` part of `component_info.h` is already plain C++.
- `shared/RateLimiter` duplicates this component's limiter. `NetworkReachability` is not used here, although the header describes an offline state.
- The Scrobbler talks to Last.fm and Album Art has its own MusicBrainz provider. JSON access, HTTP, URL escaping, MBID checks and the limiter should be common.
- SimPlaylist's shell trial refers to the layout by name, so the layout name and aliases must stay.
- The generator lists only files directly in `src/Core`, `src/UI`, `src/API` and `src/Integration`. `run_tests.sh` names every file by hand and compiles as C++17, while the product uses C++20. Both need changes in the first step that adds a shared folder.

## Facilities needed

From a common core library:

| Facility | Used for |
|---|---|
| JSON value, reader and writer with the rules above; tolerant integer access | All replies, two database columns, a new gallery file format |
| Unicode lowercase, trim, UTF-16 length and cut | Keys, matcher, cleaning |
| Search that ignores normalization form and respects character boundaries | Matcher. Needs NFD data and character segmentation, or a platform hook |
| Case-insensitive backwards search | "Read more" removal. ASCII folding is enough for this phrase, apart from special letters such as the Kelvin sign |
| URL text: escaping sets, `URLWithString`-like clean-up, scheme, last path part | Requests, image addresses, QID |
| SHA-256 | Cache keys |
| Rate limiter with injected clock | Five sources |
| Cancel token, `Scheduler` (worker, main thread, one-shot timer), `Clock` | Fetch flow, coordinator, panel model |
| `HttpClient` interface: GET, headers, timeout, cancel, status and body, typed error | All sources and images |
| `Rect`, `Size` with half-open containment; aspect fit and fill | Strip, lightbox, thumbnails |
| Text measurement passed in as numbers | Labels, tags |
| One waiter list per key | Image downloads |
| Image codec and store as an interface: decode with orientation to a longest edge, write PNG, memory cache with count and cost limits | Image cache policy |
| Files: create folder, read, atomic write, modification time | Gallery lists, image files |
| UTF-8 to UTF-16 conversion, literal text replacement | Cleaning, Wikipedia title, MusicBrainz query |
| Typed error (cancelled, timeout, network, HTTP status, rate limited, not found, bad reply) | Sources, fetch flow, panel texts |
| Log callback | All |

From a common fb2k layer: main-thread calls, playing or selected track (focus item and selection mask of the active playlist), first non-empty tag value, registration of play and playlist callbacks with unregistering, console log, profile path, About text and file name check per platform, layout name matching (Mac).

Third party: SQLite.

## What the Windows version must supply natively

- **HTTP.** The SDK's `http_client` takes headers and has `run_ex` for error replies, but its header shows no timeout. WinHTTP gives timeouts and real cancellation. The choice belongs to the suite. Gzip, redirects and proxy come with `NSURLSession` on Mac and have to be checked.
- **SQLite.** Bundle the amalgamation, or link the system's `winsqlite3`. The size query uses `pragma_page_count` as a table, which needs SQLite 3.16 or later.
- **Folders** for the database and images. New locations; no Mac file has to be read.
- **Images.** WIC decoding with orientation applied, scaling to 200 or 2048, PNG writing, a memory cache of 50 images and 100 MB, Direct2D bitmaps that survive device loss. The SDK also offers `fb2k::imageCreator` and `fb2k::image` with resize and PNG output; not evaluated.
- **Panel.** `ui_element` with a child window, four states, DPI scaling, dark mode, colours and fonts from Default UI. Mac's `match_name` and the parameter dictionary have no counterpart there.
- **Biography text.** Selectable, copyable, wrapped and scrolling: a read-only rich edit control is the direct route; DirectWrite would need its own selection and copy.
- **Gallery strip** with horizontal scrolling by wheel, touchpad and touch, hover, the shimmer placeholder, and button roles for UI Automation.
- **Tag row** with horizontal scrolling and rounded labels. **Spinner** and icons for the empty and placeholder states; SF Symbols are Apple's.
- **Lightbox.** Borderless layered window over the panel's monitor, owned by the main window, arrow keys and Escape, focus back to the panel on close.
- **Shutdown.** Mac does nothing in `on_quit`. A Windows component must cancel requests, join workers and close the database there.
- **User agent** that names Windows and takes the version from `version.h`.
- **API keys.** The same untracked `SecretConfig.h`, needed on the Windows build machine too.

## Suggested order of extraction

Each step leaves the Mac component building through `Scripts/build.sh`, with its tests passing and the shipped code running on the new C++. During the change, a thin ObjC class may keep its old name and forward to C++.

1. **Record today's behaviour.** Add fixtures for request URLs of all six sources, lowercase and trim, name matching with composed and decomposed names, JSON oddities, cleaning at the 50,000 limit, and a database written by the current version. No product change.
2. **Build plumbing.** Shared folder in the generator, C++20 in the test runner, first `.cpp` test without Foundation. Convert `BiographySource`, `BiographyEmptyMessage`, the constants and the rate limiter.
3. **Layout and small models.** Centred stack, panel split, gallery strip, lightbox. No dependency on text or network facilities, so this can run beside step 2.
4. **Models.** `ArtistImage`, `ArtistGallery`, `GalleryFetchState`, `BiographyData`, `CancelToken`. Settle nil against empty here. ObjC wrappers convert at the edge. Keep the archive code on Mac until step 7.
5. **Text and parsing**, once the common JSON, text and URL facilities exist: cache keys, matcher, then the five parsers. Run old and new implementations over the same inputs before removing the old one.
6. **Sources.** Request builders and reply classification, then one `HttpClient` on `NSURLSession` in place of six clients. Drop `fetchSimilarArtists`.
7. **Stores.** Biography database with injected clock, tested on a temporary file and on the recorded database; image cache policy; gallery lists in the new format.
8. **Fetch flow and gallery coordinator** on a fake scheduler, clock and HTTP: cancel at each step, stale fallback, 15 s limit, event order.
9. **Panel model.** Debounce, states, texts. The controller keeps views, timer and window.
10. **SDK layer.** Track and artist selection and the callbacks to `fb2k/`, with explicit registration in place of weak references.
11. **Fixes** from the list above, one change each. Then the Windows panel.

Steps 8 and 9 carry the most risk and have no tests today, so their tests come first.

## Decisions needed

1. **Panels and the shared fetcher.** Recommended: one flow object per panel over shared stores and limiters. This also removes defect 1. It changes behaviour, so it should follow the extraction and precede Windows.
2. **SQLite in core.** Recommended: a separate small library compiled on both platforms, so that core tests stay free of dependencies.
3. **Gallery list format.** Recommended: JSON on both platforms under a new file suffix. Old archives are ignored and expire within a day; the cost is one refetch per artist.
4. **Normalization-aware search.** Recommended: implement it in the common text library, since matching decides which artist's images appear. A platform hook would give two implementations.
5. **MBID with a trailing line break.** Recommended: refuse it.
6. **Lightbox keys on Mac (defect 11).** Recommended: confirm in the app first, then fix in a separate change.
