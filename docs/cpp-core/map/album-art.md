# Album Art (Extended): portability map

Slice: `extensions/foo_jl_album_art_mac` at version 1.2.0, branch `dev/cpp-core`. Every file under `src/` was read. Nothing was built.

Classes: **P** already plain C++, **M** mechanical conversion, **S** split needed, **F** foobar2000 SDK layer for both platforms, **N** native only.

Target folders are proposals: `core/` = `shared/album_art/core/`, `fb2k/` = `shared/album_art/fb2k/`, `common/` = the suite-wide common library, `mac/` = stays in this component. Line numbers are those of the file named in the row.

## Summary

| Layer | Lines, estimated | Share |
|---|---:|---:|
| core | about 5,480 | 46% |
| fb2k | about 1,120 | 10% |
| platform | about 5,200 | 44% |
| total in `src/` | 11,794 | |

The total is counted. The split is an estimate: it adds up the line ranges named below (whole methods, including their Cocoa calls), whole files for P and M, and a guess for four split headers. Platform is the remainder. It is an upper bound for core. Expect the C++ to be shorter than the Objective-C++ it replaces. A second reading added small ranges (about 150 lines, mostly fetch policy) that are not in these figures.

- The Hero view's rules (layout, palette, image set, settings, slideshow gate, shutdown gate) are already C++ headers with tests. They need moving, not rewriting.
- The most valuable code still locked in Objective-C++: the Hero image-set state machine in `AlbumArtController.mm`, the search state machine, the provider parsers and request builders, the footer in `AlbumArtView.mm`, the selection logic in `ArtworkLightboxController.mm`, and the save decisions.
- Four UI classes hold 5,153 lines (44%). The ranges first listed covered about 1,820 of those; about 150 more were added on review.

## File table

### Core

| File (`src/Core/`) | Lines | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|
| `AlbumArtConfig.h` | 142 | S | `core/ArtworkType.h`, `fb2k/ArtworkTypeIds.h`, `fb2k/AlbumArtStore.h` | Includes the SDK at the top. Core: the enum (16-23), `artworkTypeName` (51-60), `parseTypeFromString` (64-88), the key prefix. fb2k: GUID mapping (29-48), configStore helpers (91-140). `strcasecmp` is POSIX: use the ASCII compare from `ShellHostParams.h`. `guidToArtworkType` (41-48) has no caller | None. `HeroArtSetTests` repeats the enum values |
| `AlbumArtFetcher.h` | 148 | S | `fb2k/ArtTrackSource.h`, `fb2k/ArtFetch.h`, `fb2k/ArtFetchTicket.h` | `__OBJC__` blocks, `AlbumArtController*` as the listener type, NSImage/NSData/NSArray in signatures | None directly |
| `AlbumArtFetcher.mm` | 535 | F | same, `.cpp` | `__weak` controller list (16-63): use a listener interface with explicit register/unregister. `dispatch_async` main (65-69): `fb2k::inMainThread`. Global queue for aborts (214-225): `fb2k::splitTask` or an injected executor. `NSData*` as the byte type (380-409, 411-519): `shared_ptr<const vector<uint8_t>>`. `fetchArtworkForTrack:` (248-313) returns a decoded NSImage: make it return bytes and let the panel decode off main. Only `imageFromAlbumArtData:` (521-533) is native. The "report the rest as missing" step (500-517) is pure: move it into `heroFetchInOrder`'s header | Order rule: `HeroArtSetTests`. Ticket model: `ShutdownGateTests`. SDK calls untested |
| `ArtPalette.h` | 521 | S | `common/ArtPalette.h`, `mac/ArtPaletteCG.h` | Only `paletteFromImage` (503-519) and the CoreGraphics include | `ArtPaletteTests` (808 lines, with a drift table on raw pixels) |
| `ArtworkEmbedController.h` | 46 | S | `core/EmbedRules.h`, `fb2k/ArtworkEmbed.h` | NSImage, NSError, NS_ENUM | None |
| `ArtworkEmbedController.mm` | 206 | S | `core/EmbedRules.cpp`, `fb2k/ArtworkEmbed.cpp`, `mac/JpegEncode.mm` | Core: `RemoteToLocalArtworkType` (18-28), the format rule in `formatSupportsEmbedding:` (32-46), the messages. fb2k: editor open/set/commit and exception mapping (86-160), taking JPEG bytes and the host path. Native: writability (50-57), JPEG encoding (165-204) | None |
| `ArtworkResult.h` | 84 | M | `core/ArtworkResult.h` | NSObject, NSURL, CGSize | `ArtworkResultTests` |
| `ArtworkResult.mm` | 132 | M | `core/ArtworkResult.cpp` | Same. `ArtworkImageHash` (118-132) and `resultWithImageHash:` (53-62) have no caller in `src/`, only tests; `typeDescription` (72-81) likewise. `isEqual:` (91-112) compares the full-size URL only and is used by the thumbnail, click and lightbox code: keep it as `operator==` | `ArtworkResultTests` |
| `ArtworkSaveController.h` | 105 | S | `core/SavePlan.h`, `mac/` | Cocoa types, delegate protocol | None |
| `ArtworkSaveController.mm` | 428 | S | `core/SavePlan.cpp`, `mac/ArtworkSaveController.mm` | Core: target name (39-49), show-dialog decision (76-90), dialog texts (98-110, 154-161), option flags (183-206), the outcome sequence in `saveDirectlyWithOptions:` (212-247), embed result to save result (256-276), preference defaults (400-425). `canSaveToFolder` (55-63) has no caller. Native: NSAlert, NSSavePanel, file-exists check, atomic write, JPEG encoding, NSUserDefaults | None |
| `ArtworkSourceProvider.h` | 108 | S | `core/ArtworkSource.h`, `mac/` | Protocol with blocks, NSURLSession in the base class | Through the search tests |
| `ArtworkSourceProvider.mm` | 182 | S | `core/ArtworkSource.cpp`, `common/` HTTP client | Core: transport error mapping (85-104) once the HTTP layer returns an error enum. `sharedSession`, `userAgentString`, `executeRequest:` and `performRequest:` (20-31, 108-180) have no caller: do not port them | None |
| `CoverArtArchiveProvider.h` | 35 | M | `core/CoverArtArchive.h` | Foundation types, singleton | See next row |
| `CoverArtArchiveProvider.mm` | 265 | S | `core/CoverArtArchive.cpp`, `mac/` or common HTTP | Core: UUID check and URL (101-117), status mapping (133-145), `parseArtworkFromData:` and `artworkResultFromDict:` (166-263). Remaining: session, task, cancel | `ProviderParsingTests` |
| `DeezerProvider.h` | 28 | M | `core/Deezer.h` | Foundation types | See next row |
| `DeezerProvider.mm` | 195 | S | `core/Deezer.cpp` | Core: query text (77-80), escaping (118-124), URL (128-135), status (98-104), parser (139-193). Remaining: session, task | `ProviderParsingTests` |
| `HeroArtSet.h` | 157 | P | `core/HeroArtSet.h` | Nothing | `HeroArtSetTests` |
| `HeroBackdrop.h` | 159 | S | `core/HeroBackdrop.h`, `mac/HeroBackdropCG.h` | Core: fade, blur, tone map and premultiply (43-86, 114-151) on a 64x64 RGBA buffer, plus the aspect-fill rectangle (110-112). Native: draw the image into the buffer, wrap the buffer as an image | `HeroBackdropTests` (needs CoreGraphics today) |
| `HeroImage.h` | 58 | N | `mac/HeroImage.h`; constants to `core/` | ImageIO decode, size cap and EXIF orientation. Windows does the same with WIC. The two pixel limits (25-26) are shared. Rules to repeat: frame 0 only, never enlarged, never the file's embedded thumbnail, decoded at once | `HeroImageTests` |
| `HeroLayout.h` | 451 | P | `core/HeroLayout.h` | Nothing | `HeroLayoutTests` (with a sweep) |
| `HeroSettings.h` | 120 | P | `core/HeroSettings.h` | Nothing; includes the pure half of `ShellHostParams.h` | `HeroSettingsTests` |
| `MusicBrainzProvider.h` | 41 | M | `core/MusicBrainz.h` | Foundation types, singleton | See next row |
| `MusicBrainzProvider.mm` | 283 | S | `core/MusicBrainz.cpp` | Core: tag shortcut and validation order (76-101), URL (183-199), `escapeLucene:` (201-221), score rule and parser (225-258), status mapping (131-151). Remaining: session, serial queue, user agent, rate limiter wait | `ProviderParsingTests` |
| `RemoteArtworkSearchController.h` | 80 | M | `core/ArtworkSearch.h` | Delegate protocol: use a callback struct | `RemoteArtworkSearchControllerTests` |
| `RemoteArtworkSearchController.mm` | 333 | S | `core/ArtworkSearch.cpp` | A complete state machine: generation, pending names, dedup, sort, timeout, messages (91-331). Blocked by GCD queues, `dispatch_after`, the reachability singleton and provider singletons (54-62): inject executor, timer, reachability and provider list | `RemoteArtworkSearchControllerTests` (mock providers, real queues) |
| `RemoteArtworkTypes.h` | 94 | M | `core/ArtworkType.h`, `core/ArtworkError.h` | NSString returns, NS_ENUM, error domain | Indirect |
| `ShellHostParams.h` | 110 | S | `common/ShellHostParams.h`, `mac/` | `fromParameters` (93-107) needs Foundation and is already behind `__OBJC__` | `ShellHostParamsTests` |
| `ShutdownGate.h` | 163 | P | `common/ShutdownGate.h` | Nothing | `ShutdownGateTests` (a few cases use GCD) |
| `SlideshowGate.h` | 43 | P | `core/SlideshowGate.h` | Nothing | `SlideshowGateTests` (full truth table) |
| `TidalProvider.h` | 32 | M | `core/TidalArt.h` | Foundation types | See next row |
| `TidalProvider.mm` | 573 | S | `core/TidalArt.cpp` | Core: token character check (29-43), redirect header rule (108-126), token request and expiry (182-200, 240-259), search URL (299-311), ID parser (315-357), albums URL (365-371), albums parser (401-461), file choice (463-531), status mapping (549-571). Remaining: session, NSUserDefaults credentials, locale country, wall-clock token expiry (183-185, 227: inject a clock) | `ProviderParsingTests` |
| `iTunesProvider.h` | 28 | M | `core/ITunes.h` | Foundation types | See next row |
| `iTunesProvider.mm` | 202 | S | `core/ITunes.cpp` | Core: URL (77-78, 115-124), status (96-102), parser (128-188), size replacement (190-200) | `ProviderParsingTests` |
| `TrackMetadata.h` | 80 | M | `core/TrackMetadata.h` | NSString, NSURL | `TrackMetadataTests` |
| `TrackMetadata.mm` | 77 | M | `core/TrackMetadata.cpp` | Path rule assumes `/` (35-59): Windows needs drive and UNC paths. It returns nothing for `mac-volume://` (defect 9) | `TrackMetadataTests` |
| `TrackMetadata+FB2K.h` | 28 | F | `fb2k/TrackMetadataReader.h` | Category syntax only | None |
| `TrackMetadataFB2K.mm` | 72 | F | `fb2k/TrackMetadataReader.cpp` | NSString construction. `stringWithUTF8String:` returns nil for invalid UTF-8, which then counts as an empty field; a plain `std::string` would keep the bad bytes, so validate. Only the first value of a field is read |
| `cfg_var_legacy_stubs.cpp` | 9 | F | drop or keep in `mac/` | An include and nothing else | None |
| `pfc_debug.cpp` | 14 | F | per platform build | Check whether the Windows pfc library already defines the symbol | None |

### UI

| File (`src/UI/`) | Lines | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|
| `AlbumArtController.h` | 75 | N | `mac/` | NSViewController and five delegate protocols | None |
| `AlbumArtController.mm` | 1,844 | S | `core/PanelOptions`, `core/HeroImageSet`, `core/ClassicNavigation`, `core/ArtMenu`, `core/ThumbnailStrip`, `core/SaveBatch`, `fb2k/HeroText`, `mac/` | See "Logic to pull out of the UI" | None for its own logic |
| `AlbumArtHeroView.h` | 135 | N | `mac/` | NSView API. The transition kinds (enum) go to `core/HeroTransition` | None |
| `AlbumArtHeroView.mm` | 1,136 | S | `core/HeroLayout` (measure hook), `core/HeroGestures`, `core/HeroViewState`, `mac/` | Core Animation layers, NSButton, NSTextField, tracking areas | `Tests/Render/HeroRenderTests.mm`: images for review, not part of the build gate |
| `AlbumArtView.h` | 111 | N | `mac/` | NSView API. The footer states (enum) go to `core/FooterModel` | None |
| `AlbumArtView.mm` | 969 | S | `core/ClassicLayout`, `core/FooterModel`, `mac/` | Drawing mixed with geometry, hit testing and footer state | None |
| `ArtworkLightboxController.h` | 77 | N | `mac/` | NSViewController API | None |
| `ArtworkLightboxController.mm` | 806 | S | `core/LightboxModel`, `mac/` | Selection, filter and load decisions mixed with controls and downloads | None |

### Integration and prefix

| File | Lines | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|
| `src/Integration/ComponentInfo.h` | 19 | F | per platform values, shared shape | Layout parameters and the preferences path text differ on Windows | None |
| `src/Integration/Main.mm` | 202 | S | `fb2k/ArtCallbacks.cpp`, `mac/Main.mm` | fb2k: playback, metadb and playlist callbacks, init and quit (84-201). Native: `ui_element_mac`, the About text, the component filename (18-81) | None |
| `src/Prefix.pch` | 33 | N | `mac/` | Precompiled header with Cocoa. Shared sources must not rely on it | None |
| `src/fb2k_sdk.h` | 20 | F | suite-wide SDK header | Defines `FOOBAR2000_HAVE_CFG_VAR_LEGACY`, which this component does not use | None |

## Logic to pull out of the UI

### `AlbumArtController.mm`

| Methods and lines | Core unit | Notes |
|---|---|---|
| `initWithParameters:` 205-229, `readSlideshowSettings` 300-307, view choice 239, 313-322, 1181-1200 | `PanelOptions` | Input: `map<string,string>` plus stored values. `square` and `zoomable` count when the key is present, whatever its value. Includes the session-only menu choice |
| `switchToView:` 362-382, `trackSourceChanged` 390-399, `handleNewTrack:` 420-438, `startFetchForTrack:` 450-483, `handlePlaybackStop` 494-515, `heroShowsCurrentTrack` 519-522, `heroShowTrack:` 544-569, `heroStartFetchKeepingType:` 571-591, `heroViewVisibilityChanged` 902-906, `refreshArtwork` 973-991 | `PanelFetchPolicy` | Same-track early return, forced refetch, wait while hidden, keep-type flag, generation. Returns actions: abort, fetch, show text, wait |
| `heroClearTrackState` 524-535, `heroApplyArt:` 661-704, `heroReceivedBytes:` 707-724, `heroRemoveType:` 726-738, `heroIndexOfType:` and `heroPageNames` 740-751, `heroNextType` and `heroDecodeAhead` 754-763, `heroPruneDecoded` 766-776, `heroRequestDecodeOfType:` 778-804, `heroDecoded:` 806-829, `heroGoToType:` 833-849, `heroShowType:` 853-861, `heroManualStep:` 865-871, `heroViewShowIndex:` 890-894, `heroViewSlideshowTick` 896-900 | `HeroImageSet` | The most valuable extraction. Template it on the byte handle and the decoded-image handle. It returns actions: decode type, show type with a transition, update pages, restart the slideshow |
| `indexOfCurrentType`, `navigateToPreviousType`, `navigateToNextType` 911-960 | `ClassicNavigation` | A current type that is not available steps to the last going back and to the first going forward. `heroStep` does not have this rule |
| `addViewItemsToMenu:` to `contextMenu` 995-1137 | `ArtMenu` | A list of items: id, title, enabled, checked, submenu. Both platforms render it |
| `thumbnailKeyForResult:` 1313, `downloadThumbnailsForResults:` 1318-1370, `updateThumbnailDisplay` 1372-1393, `didSelectThumbnailAtIndex:` 1433-1447 | `ThumbnailStrip` | First 10 results, key by thumbnail URL, in-flight set, loaded ones only, click resolved to the full result list |
| `didSelectResults:` 1524-1541, `saveMultipleResults:` 1543-1663, `saveFailedResults:` 1665-1731, `showMultiSaveResult:` 1733-1751 | `SaveBatch` | Options, per-item results, counts and all messages. Dialogs and writes stay native |
| `didCompleteWithResult:` 1778-1822, `scheduleErrorAutoHide` 1830-1842 | `FooterModel` | 3 s auto-hide with a generation |
| `HeroFormatText` 77-105, `trackToShow` 386-388, `tracksDidChange:` 413-418 | `fb2k/HeroText` | Title formatting through `playback_format_title_ex`, so stream titles show |

The palette and backdrop pipeline (621-654) is a sequence of core steps around two native decodes. Keep the sequence in core and pass in `decode(bytes, maxPixels)`.

### `AlbumArtHeroView.mm`

| Methods and lines | Core unit | Notes |
|---|---|---|
| `applyLayout` 680-699 | `heroLayoutMeasured` | Runs the layout twice when a Large title does not fit. Pass a text-width callback |
| `applyLayout` 709-724 | `HeroLayout` | Corner radius clamp and placeholder symbol rectangle (0.36 of the shorter side) |
| `applyAppearance` 485-527 | `HeroColours` | Colour role per element, shadow opacity (0.45 dark, 0.22 light), hairline alpha (0.10, or 0.25 with increased contrast) |
| `addTransition:` 642-663 | `HeroTransition` | Durations 0.30, 0.25 and 0.60 s, which layers fade, none with reduced motion |
| `keyDown:` 932-946, `scrollWheel:` 951-986, `swipeWithEvent:` 988-996 | `HeroGestures` | One step per gesture at 40 pt when sideways movement is at least 1.5 times vertical; a gesture that turns vertical (over 2 pt and more than sideways) stays vertical to its end and goes to the parent; momentum never steps; a wheel steps at most every 0.4 s. Arrow keys only without modifiers |
| `updateArrowsAnimated:` 821-824, `setPageNames:` 568-593, `heroFocusRingRect` 889-892 | `HeroViewState` | Visibility and focus rectangle |
| `slideshowGateOpen`, `evaluateSlideshow`, `startTimer` 1078-1128 | `SlideshowTimer` | Start and stop decisions, interval at least 1 s, gate checked again on each tick. Opening the gate starts a full interval. The timer itself is native |

### `AlbumArtView.mm`

| Methods and lines | Core unit | Notes |
|---|---|---|
| `currentFooterRect`, `arrowStripRectForDirection:` 218-232, `drawImage:` 234-273, `layoutHeroView` 554-561 | `ClassicLayout` | Fit rectangle with the `square` option, 40 pt arrow zones, art area above the footer |
| `mouseMoved:` 407-440, `mouseDown:` 442-478 | `ClassicHitTest` | Click priority: Cancel, thumbnail, left arrow, right arrow. Arrow clicks need the pointer to have entered the view. The arrow click zones run the full height, footer included, while the drawn strips stop above the footer. Returns which regions to redraw |
| `cancelButtonRectInFooter:`, `thumbnailRectAtIndex:` 662-687, `isCancelButtonAtPoint:`, `thumbnailIndexAtPoint:` 934-967, `drawThumbnail:` 757-765, label rectangles 711-742 | `FooterLayout` | The Cancel text size comes from the platform |
| Footer state changes 821-892, animation frame 614-622 and 896-930 | `FooterModel` | Idle, Searching, Thumbnails, Error; dots cycle through 0 to 3 every 0.4 s. By reading, the "animated" footer height (829-835) and arrow opacity (490-504) change at once: the code sets plain properties, not animatable ones. Copying the 0.25 s and 0.2 s as real animations on Windows would be a visible difference |

### `ArtworkLightboxController.mm`

| Methods and lines | Core unit | Notes |
|---|---|---|
| `autoSelectFirstOfEachType` 132-145, `toggleSelection:` 399-417, `updateConfirmButton` 419-428, `updateCheckboxState` 430-447, `handleLoadedImage:` 616-627, prune in `confirmSelection` 710-722 | `LightboxModel` | One selection per artwork type. Only the first shown image is preselected |
| `updateTypeFilterButtons` 321-353, `filterByType:` 380-395 | `LightboxModel` | Button order: All, Front, Back, Disc, Booklet, Artist, Other. Icon has no button |
| `navigateToPrevious`, `navigateToNext`, `updateDisplay` 451-509, `updateInfoLabel` 511-538 | `LightboxModel` | Wrap, clamp, information text |
| `loadFullResolutionImageWithFallback:` 540-555, 585-605 | `LightboxModel` | Full image, then thumbnail, then an error with Retry. The HTTP status is not checked here or for the footer thumbnails: only undecodable bytes count as a failure |
| `ArtworkImageCacheCost` 21-40 and limits 101-106 | `common/` LRU cache | 96 MiB or 10 images |
| `keyDown:` 753-793 | `LightboxModel` | Arrows, Space, and 1 to 9 for the visible filter buttons |

## Behaviour that must not change

### Stored settings

| Key | Store | Values |
|---|---|---|
| `foo_jl_album_art.view.layout` | configStore string | `hero` or `classic`; anything else means no choice |
| `foo_jl_album_art.view.shell.<slot>` | configStore string | slot: `bar`, `top`, `pane`, `page`, `sidebar`, `inspector`, `drawer`, `shell` |
| `foo_jl_album_art.hero.slideshow` | configStore int | 0 is off, everything else on, absent is on |
| `foo_jl_album_art.hero.slideshow_seconds` | configStore int | 5, 10, 20, 30; anything else is 10 |
| `ArtworkDefaultSaveOptions` | NSUserDefaults integer | Flags: 1 folder, 2 embed, 4 remember (removed before storing) |
| `ArtworkShowSaveConfirmation` | NSUserDefaults bool | Absent means yes |
| `JLAlbumArtTidalClientID`, `JLAlbumArtTidalClientSecret` | NSUserDefaults string | Both non-empty turns TIDAL on |

- The NSUserDefaults values sit in the host application's own domain, not in configStore. Moving them needs a one-time migration, so keep them where they are on the Mac and put a small settings interface in front.
- "Absent" for the integers is detected by passing `INT64_MIN` as the default. Keep that in the store adapter.
- Layout name `albumart_ext` and its five aliases, the element GUID, and the parameters `type`, `square`, `zoomable`, `view`. `zoomable` is read and has no effect.
- An unknown `type=` value means Front but still counts as given, so the panel stays Classic.
- `jl_host` and `jl_slot` values and `view=` compare ASCII case-insensitively; the parameter keys and the layout names compare exactly.
- A write to a setting is announced to every open panel (`JLAlbumArtSettingsChangedNotification`), and each one reads its settings again. A panel whose view the layout decides, or whose view was picked for the session, keeps its view.
- "Remember my choice" with neither folder nor embed ticked stores 0 and turns the confirmation off. The next single save then still shows the dialog, but a multi-image save writes to the folder without asking.

### Strings

- Convert to UTF-8 `std::string`. No code here depends on UTF-16 indexes: `escapeLucene:` walks UTF-16 units but escapes only ASCII characters, so a byte walk gives the same output.
- Host and tag strings that are not valid UTF-8 become empty (`stringWithUTF8String:` returns nil). Keep that check at the SDK boundary, or bad bytes reach the URLs.
- No normalization anywhere. `é` composed and decomposed are different strings here, in search queries and in deduplication. File paths go to the file system as they came.
- No collation anywhere. Sorting is numeric.
- `stringByReplacingOccurrencesOfString:` works on composed characters. Checked on macOS 27.3.1: a `"` followed by U+0301 is left in place, and so is `100x100bb` followed by U+0301. A byte-wise replacement removes or replaces them. For Deezer quotes the byte-wise result is safer. Accept the difference and add a test that records it.
- `lowercaseString` is used on CAA type names and file extensions, always compared with ASCII words. ASCII lowercasing is enough apart from oddities such as U+212A (Kelvin sign).
- Resolution text uses `%.0f`, which rounds halves to even. Values in practice are whole numbers.

### URLs

Checked with NSURLComponents and NSURL on macOS 27.3.1 through a script, so the URL parser's behaviour for an app linked to an older SDK is still to be confirmed:

- Query values keep `+ ; / ? : @ ! $ ' ( ) * ,` and `~` as they are, and encode space, quotes, `& = # % [ ] { } | \ ^`, backtick, `<`, `>` and all non-ASCII bytes. **`+` is not encoded**, so servers read it as a space. This is today's behaviour; changing it changes search results.
- Query names are encoded too: `filter[id]` becomes `filter%5Bid%5D`, and the comma between IDs stays.
- TIDAL puts the query in the path, encoded with only ASCII letters and digits kept. `-`, `_` and `.` are encoded, so a general encoder that leaves unreserved characters alone gives a different URL.
- `URLWithString:` encodes invalid characters (space, `é`, `[`, `|`, a stray `%`) instead of returning nil. Results are deduplicated by the encoded URL in the search and by the raw string inside each provider. The thumbnail key is the encoded form. An empty string gives a URL with an empty `absoluteString`.
- The UUID check accepts only the 36-character form with hyphens, in either case. Braces, a missing hyphen or a trailing space are refused. This check guards the CAA request against a crafted tag; it must stay in core with its test.

### JSON

`NSJSONSerialization` as checked on macOS 27.3.1, against what a replacement parser is likely to do:

| Input | Today | Watch for |
|---|---|---|
| Duplicate keys | First one wins | Most C++ parsers keep the last |
| Trailing comma in an object or an array | Accepted | Usually rejected |
| UTF-8 byte order mark | Accepted | Often rejected |
| Text after the document, `01`, `NaN`, `1e400`, a lone surrogate, a bare string, invalid UTF-8 | Rejected | `1e400`, lone surrogates and invalid UTF-8 vary |
| `true` where a number is expected | A number, value 1 | MusicBrainz `score: true` counts as 1 and is skipped |
| A score given as a string | Type check fails, so the release is accepted | Keep: only a numeric score under 80 skips a release |
| `79.9` as a score | Truncated to 79, skipped | Truncate, do not round |

- CAA thumbnails: the order is `500`, `250`, `large`, chosen by presence. If `500` is present but `null`, the code does not try `250`; it uses the full image.
- CAA types: the last matching type wins, and `disc` or `cd` match anywhere in the word. An image whose types are all unknown (for example `Tray` or `Spine`) or missing counts as Front. The comment is added to the variants. Resolution is unknown (0x0).
- iTunes: when `100x100bb` is not in the URL, the original is used and the resolution is 100x100. Every occurrence of the pattern is replaced, not only the first.
- TIDAL: at most 5 albums, relationship order before `included`. Largest area wins, first one on a tie. The thumbnail is the file nearest 500 px wide. A file without sizes still counts (area 0). A token without `expires_in` lasts 300 s, and a token is renewed 60 s before it ends. A 401 drops the token but the search is not retried.
- TIDAL redirects: `Authorization` is kept only when the new host equals the host of the original request, not of the previous hop. The scheme is not compared.

### Search

- Order: artwork type ascending, then pixel count descending, then provider order (CAA, iTunes, Deezer, TIDAL). The current sort does not promise an order for complete ties, for example two Deezer results. Use `std::stable_sort`, which gives arrival order.
- 45 s overall timeout, 30 s per request, 15 s per thumbnail, MusicBrainz at one request per second with a wait of up to 30 s. The result of that wait is ignored: after 30 s the request goes out anyway.
- After a caller cancels, no callback arrives. After a timeout, exactly an error and then a completion.
- Results are handed over before the progress text in the same main-thread turn; completion comes in a later turn.
- An error from one source is only logged. The panel shows an error when no source gave a result, always as "No artwork found".
- Searching needs the ARTIST and ALBUM tags. A track with only an album artist is refused; the query itself uses the album artist, else the artist.
- A cancelled request also ends in a completion with an error. The providers drop it through their cancelled flag; the lightbox does not (defect 11). The shared HTTP client needs "cancelled" as an outcome of its own.
- MusicBrainz user agent: application name and version come from the host's bundle, not from the component. Windows needs its own value with a contact URL.

### Files and tags

- `front.jpg`, `back.jpg`, `disc.jpg`, `icon.jpg`, `artist.jpg`, `booklet.jpg`, `artwork.jpg`. JPEG quality 0.9 for files and 0.92 for tags. Written atomically, replacing an existing file.
- No writability check before a write: the write is tried and its failure opens the save panel. The check on the audio file only drives the checkbox text and whether it can be ticked; the one for the folder has no caller.
- Booklet and Other are embedded as Front.
- Embedding is refused by extension: `wav`, `aiff`, `aif`, `pcm`, `raw`.
- Paths from the host are `file://` plus an unencoded path, or `mac-volume://<id>/` for external and network volumes (defect 9). Never parse them as URLs.
- Embedding runs on the main thread with an abort that never fires, outside the shutdown gate. A slow volume blocks the window until the write ends.
- Embedding errors: "not found" means the format does not support the type. The SDK's "unsupported format" and "unsupported entry" are I/O exceptions, so they come out as "file not writable" with the SDK's text.
- With both options ticked, a failed folder write opens the save panel, and cancelling it skips the embedding too. If the file is written and the embedding fails, the user sees only the error and the art is not fetched again.

### Threads and shutdown

- Off main, a track handle lives only in the fetch ticket (on main the callback manager and each panel hold one, released at quit). No block that hops to main may hold one. Bytes are copied out of `album_art_data` before the hop.
- Aborts are sent off the main thread. `on_quit` closes the gate, releases tracks, aborts, and waits at most 1 s. A fetch that outlasts the wait leaks its track on purpose.
- `stop_reason_starting_another` does nothing, so the selection does not flash between tracks.
- Classic's types and image come from two extractor sessions; an error part way keeps the types found so far. Hero uses one session for all.
- `album_art_manager_v2` can return a library-wide stub image for a track with no art (`docs/VOLUME_UUID_ISSUE.md`). SimPlaylist filters it, this component does not: do not merge the two fetchers without deciding.
- Panels are held weakly by the callback list and by every hop to main. The C++ version needs an explicit lifetime token for the same guarantee.
- A decode lands only when both the generation and the art set still match.
- At most two decoded images are kept, plus one a step is waiting for.

### Colours

- The palette from raw pixels is deterministic on one binary. `cbrt`, `pow`, `cos` and `atan2` may differ in the last digits between Apple's and Microsoft's libraries, and Clang on arm64 may fuse a multiply and an add where MSVC on x64 does not. The drift table needs a tolerance on Windows; keep it exact between the two Mac components.
- Palette input from an image depends on the platform's scaler (32x32, high interpolation). WIC and CoreGraphics will not agree exactly, so compare Windows with the raw-pixel fixtures only.

## Defects found while reading

Not fixed. Each needs a decision before the code moves, because an exact port would carry it over.

1. **Lightbox can save the wrong image.** When you step to a result that is not cached, `selectedResult` changes at once but `selectedImage` keeps the previous image until the download ends (475-509, 557-575). The checkbox stays enabled, so ticking it (or pressing Space) during loading stores the previous image under the new result (399-409). `handleLoadedImage:` replaces it only for the automatically selected type. Clearing `selectedImage` when loading starts would fix it. Read again and confirmed in the code; not reproduced.
2. **Errors in the multi-image save are hidden at once.** `saveMultipleResults:` calls `showError:` and then `hideFooter` (1640 then 1646; 1684, 1747 and 1749 then 1662).
3. **Some footer errors never go away by themselves.** "Insufficient metadata for search" (1227) and "Cannot save: no track metadata" (1491, 1520) do not schedule the auto-hide.
4. **Two panels share the provider singletons.** By reading, not reproduced: cancelling a search in one panel cancels the providers under the other, whose search then waits for the 45 s timeout.
5. **Thumbnails can disappear when the last source answers.** The search hands over results, then the progress text, in one turn. Results redraw the thumbnails; the progress text (`showSearchProgress:`, `AlbumArtView.mm` 842-849) clears them again. Only a later thumbnail download brings them back. If all are already loaded, the footer stays on "N images found" with moving dots. Found by reading; not reproduced.
6. **A timeout without results reads "No artwork found".** `searchDidFailWithError:` shows "Search timed out", then `searchDidComplete` (1289-1295) replaces it at once. With results, "Search timed out" replaces the thumbnails, and the footer closes after 3 s although results were found.
7. **Order of files in the multi-save messages** follows dictionary order. Use artwork type order in C++.
8. **The lightbox can save into the wrong album.** Both `didSelectResult` handlers (1484-1488, 1513-1517) take the panel's current track, not the track that was searched. A track change does not close the lightbox, so confirming after the next track starts writes the cover into that track's folder or file. The lightbox already holds the right metadata (`initWithResults:metadata:`) and never uses it. Found by reading; not reproduced.
9. **Saving fails on external and network volumes stored as `mac-volume://`.** `fileURLFromFB2KPath:` (`TrackMetadata.mm` 42-47) accepts only `file://`, so there is no folder and no file: the dialog text gets a nil file name, the save goes to the save panel as `cover.jpg`, and embedding is refused. The host resolves such paths with `filesystem::g_get_native_path` (used in `shared/jl_link_paths.h`); put that in the fb2k layer. That code calls it off the main thread, so resolve before the dialog opens. Found by reading; not reproduced.
10. **Multi-image embedding can overwrite the front cover.** Booklet and Other are embedded as Front, one after another, in dictionary order (1585-1604), so the last one wins. When the images are also saved to the folder, failed embeddings are only logged.
11. **Closing the lightbox during a download starts another one.** The cancelled download reports an error for the result still selected, so the thumbnail fallback starts (584-594). The same handler hides the spinner before it checks which result it belongs to (581-585), so stepping quickly hides the spinner of the new download.
12. **A save during a running search ends with a stray footer.** A single save clears the results but does not cancel the search (1782-1788). Later sources bring the thumbnails back, or the end of the search shows "No artwork found".

## Dependencies on other components

| What | Where | Consequence |
|---|---|---|
| `ArtPalette.h` | SimPlaylist has a copy; only the header comment and namespace differ today | One file in `common/`. Convert both components in the same step and drop the "change both copies" rule |
| `ShutdownGate.h` | SimPlaylist has a copy with extra `SIMPLAYLIST_PROBE` timing | One file in `common/`; the probe needs a hook or its own wrapper. `hostShutdownGate()` must stay one gate per component binary |
| `ShellHostParams.h` | Copies in Spectrum, Spectrogram, Waveform Seekbar and Playback Controls, each with its own slots and extra rules | Share the comparison and slot parsing; keep the per-component parts. Settings keys come from the slot name, so names must not change |
| `RateLimiter` | `shared/`, plus separate versions in Biography, Scrobbler and Tidal | One C++ token bucket with an injected clock. The shared one uses wall-clock time today |
| `NetworkReachability` | `shared/` | Interface in core. It must report "reachable" until the first update |
| MusicBrainz | Biography has its own client and parser | Share escaping, UUID check, JSON helpers and the rate limit. The queries and scoring differ |
| `component_info.h`, `common_about.h`, `version.h` | `shared/` | `JLMatchesLayoutName` is plain C++ already. A Windows version number is needed |
| JL Shell | Creates the panel as `albumart_ext` and passes `jl_host` and `jl_slot` | Mac contract, unchanged |
| SimPlaylist | Finds the element by name (`ShellTrialService.mm` 67) and lists the file `foo_jl_album_art` with a minimum version of 1.2.0 | Names and version rules stay |
| Build | `run_tests.sh` compiles tests as `gnu++17`, the product as `gnu++20`. The project generator lists `src/Core`, `src/UI`, `src/Integration` and `shared/` without subfolders | Both need the new source folders, and the tests need C++20, before the first file moves. The tests force `-x objective-c++` on every file, so they do not show that a core file is plain C++: compile core separately as `-x c++ -std=c++20` without frameworks |

## Facilities needed

From a common library:

- JSON reader over UTF-8 bytes with typed lookups that return "missing" on a wrong type, and the behaviour listed above.
- URL building: query encoding, path-segment encoding, and the "encode invalid characters" step for incoming URLs.
- HTTP client interface: GET and POST, headers, timeout, cancel, status, an error enum (timed out, offline, cancelled, other with text) and a redirect callback. TIDAL needs the callback to drop `Authorization` when the host changes.
- Executor and timer interfaces: run on main, run on a worker, run later with cancel, a repeating timer, and a serial worker (decodes run in order). Tests use a manual clock.
- Clock interface: the rate limiter, the TIDAL token expiry and the wheel limit.
- Token-bucket rate limiter on that clock.
- Lifetime token, so a hop to main does nothing once its panel is gone, and an observer list for "settings changed" and the host callbacks.
- Shared, immutable byte buffer (`shared_ptr<const vector<uint8_t>>`) for artwork.
- UTF-8 validation at the SDK boundary.
- Logging interface: today a mix of NSLog and the host console. File names only, never full paths.
- Country code of the system locale (two letters, else `US`).
- Reachability interface.
- Settings interface over configStore, and a separate one for the Mac's NSUserDefaults values.
- Path helpers: host path to native path (including `mac-volume://` through the SDK), folder, extension, file name. Drive letters and UNC on Windows.
- ASCII case-insensitive compare and lowercase, base64, UUID syntax check.
- Rect, Size and Point value types. `HeroRect` can become the shared one.
- A cache limited by cost and count.
- A menu description type, if other components want the same.

Image functions each platform implements: decode bytes to an image with a size cap and orientation; draw an image into an sRGB RGBA buffer; make an image from such a buffer; encode JPEG at a given quality. File functions: atomic write, file exists, is writable.

Not needed: NFC, locale-aware compare, regular expressions (nor a general Unicode case fold), date parsing, SHA-256 (the only user is `ArtworkImageHash`, which the product never calls).

## What the Windows version must supply natively

- **UI element.** `ui_element` with its own window. `ui_element_mac` is compiled only for Apple, and there are no layout parameters on Windows. `type`, `square` and `view` therefore have to come from the element's configuration data, which is stored per panel. That allows a per-panel artwork type that survives a restart, which the Mac cannot do. The host slot is always Classic, so the `view.shell.*` keys are never used.
- **Drawing.** Direct2D and DirectWrite: rounded cover, shadow (an effect or a prepared bitmap, which must respect the shadow-alpha rule used for text contrast), backdrop bitmap, cross-fades, truncated text with a two-line title, arrows, dots, focus ring, footer. Text measurement for the layout callback. The Hero font sizes were chosen for the system font on the Mac; check Segoe UI against the fixed line heights.
- **Images.** WIC for decoding, orientation, scaling and JPEG encoding, with conversion to sRGB. WebP and HEIC depend on installed codecs; the SDK's `fb2k::imageLoaderLite` returns a GDI+ image and is the fallback for WebP.
- **Input.** Hover tracking, `WM_MOUSEHWHEEL` with its high-resolution steps, touchpad gestures, arrow keys, context-menu key. A click must not take focus from the playlist.
- **Visibility.** `ui_element_notify_visibility_changed`, window and minimise state, in place of occlusion notifications. The slideshow gate needs these inputs.
- **System settings.** Dark mode from the host's callback, high contrast, and the "animation effects" setting in place of Reduce Motion. DPI changes in place of the backing scale.
- **Dialogs.** Lightbox, save confirmation with three checkboxes, file and folder pickers, message boxes.
- **Network.** WinHTTP with the redirect rule, connection status, and safe storage for the TIDAL secret (the Mac keeps it in plain preferences).
- **Files.** Atomic replace through a temporary file. Read-only files and long paths.
- **Embedding.** The Mac code passes a plain path to `album_art_editor::g_open`. On Windows pass the handle's canonical path.
- **Accessibility.** UI Automation names for the arrows, the dots and the panel.

Compiler points: define `NOMINMAX`, or `std::min` and `std::max` break in every header here once `windows.h` is included. `wingdi.h` defines `RGB` as a macro with arguments, and `ArtPalette.h` has a type named `RGB`. Its current brace use compiles, but `RGB(...)` would not: rename the type when the header moves.

## Suggested order of extraction

Every step ends with a Mac build and passing tests, and the Mac component runs on the moved code at once.

1. **Build support.** Add the shared folders to the project generator, header paths and `run_tests.sh`. Compile tests as C++20. No behaviour change.
2. **Move the finished headers.** `HeroLayout`, `HeroArtSet`, `HeroSettings`, `SlideshowGate` to core; `ShutdownGate` to common. Rename their tests to `.cpp`, so they also run on Windows. `ShutdownGateTests` needs its GCD cases rewritten with threads or left in a Mac file.
3. **Split the headers with a Mac half.** `ArtPalette` (with SimPlaylist in the same change), `HeroBackdrop`, `ShellHostParams`. The current tests must pass with unchanged values.
4. **Types.** `ArtworkType`, `ArtworkError`, `ArtworkResult`, `TrackMetadata`, `EmbedRules`. Keep the Objective-C classes as thin wrappers holding the C++ value, so the UI does not change yet. Port the tests first.
5. **SDK layer.** Store adapter, GUID mapping, metadata reader, then the fetcher with a listener interface and shared byte buffers, then the callbacks from `Main.mm`. Check in the app: quick track changes, quitting during a fetch, a slow network mount.
6. **Provider parsers and request builders.** Before the change, record fixtures from the current code for every JSON and URL case listed above. Switch one provider at a time. NSURLSession stays.
7. **Search state machine.** Inject executor, timer and reachability. Replace the real-time waits in its tests with a manual clock, and add tests for the timeout and for a cancel from a second panel.
8. **`HeroImageSet` and `PanelFetchPolicy`.** Write tests from the current behaviour first: bytes arriving before the start image, a failed decode, quick steps adding up, a slideshow step dropped when the gate closes, a refetch that keeps the shown image. This step has the most risk and the least coverage.
9. **Footer, Classic geometry and hit testing, thumbnail strip.** Move rectangles first, then state. Decide on defects 3, 5, 6 and 12 before this step.
10. **Lightbox model and save plan.** Decide on defects 1, 2 and 7 to 11 before this step.
11. **Menu, gestures, transitions, colour roles.** Small, and needed for the Windows view.
12. **HTTP and JPEG behind interfaces.** Then the Windows component can start with step 8's code: panel, fetch, Hero drawing, Classic, search, lightbox, save.

The Windows panel does not need steps 6, 7 and 10 for a first version: showing art, the Hero view and Classic work without the online search.

## Open decisions

- Whether online search, save and embed belong in the first Windows version.
- Whether to fix the twelve defects before the move or after it. Recommended: 1, 8, 9 and 10 before, because they put a wrong image in the user's files or block saving.
- Whether to keep `ArtworkImageHash`, `executeRequest:` and the other unused code. Recommended: drop it, together with its tests.
- Whether a Windows panel stores view and type per panel, or shares the view choice as on the Mac.
