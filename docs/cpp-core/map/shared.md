# Map: shared/

Slice: `shared/`, branch `dev/cpp-core`. All 38 files were read. Nothing was built or run. Core, fb2k and platform line counts are estimates from line ranges; file totals are counted.

Classes: **P** already plain C++; **M** mechanical conversion; **S** split needed; **F** SDK layer usable on both platforms; **N** native only.

| Layer | Lines | Share of C++/Objective-C++ |
|---|---|---|
| core | 3571 | 43% |
| fb2k | 1963 | 24% |
| platform | 2776 | 33% |
| C++/Objective-C++ total | 8310 | |
| build tooling (`sdk_config.rb`, `scripts/lib.sh`) | 449 | |

## Main findings

- The inter-component APIs, the play router core and the source contract are already plain or SDK-only C++. `JLPlayRouter.h` is the only one of them with Apple calls (a main queue hop and a random number).
- The remaining portable logic is in link paths, drag entities, the dependency installer and gate, and the token bucket.
- 927 lines have no user: `SearchableBrowserController` and `JLConstraintDebugger`. Deleting them is the user's decision. They are still compiled into Album Art and Cloud Streamer by the globs below, so regenerate both projects after a deletion.
- **SDK-free value types are missing.** `jl_source_api.h` and `jl_decorator_api.h` include the SDK, so component cores keep hand copies of their enums (see their rows).
- **Folder name to settle:** this map uses `shared/common/{core,fb2k,mac,win}`. Other maps call the common library `common/`, `shared/common` or `shared/core/`. One name must be chosen before extraction.
- **New sources go in subfolders of `shared/`.** Album Art and Cloud Streamer compile every top-level `shared/*.{cpp,mm}`, so a new top-level `.cpp` would enter both (`src/shared` in Cloud Streamer is a link to `shared/`).
- **API headers keep their paths.** Components include them by relative path.

## Files

The split column is core/fb2k/platform lines.

### Plain C++ and SDK interfaces

| File | Lines | Class | Split | Target | What blocks it, what moves | Tests (CHECK lines) |
|---|---|---|---|---|---|---|
| `JLPlayRouterCore.h` | 1058 | P | 1058/0/0 | stays; helpers to `shared/common/core/` (`utf8.h`, `json.h`, `guid_text.h`, `fnv.h`) | Nothing. Role resolution, origin codec, order hash, fork plan, echo index, Play Next plan, `Router<Host>`. `validUtf8`, `utf8Cut`, the JSON writer and strict reader, `idText`/`parseId` and FNV are reusable elsewhere. | SimPlaylist `JLPlayRouterCoreTests.cpp` (164 checks), `JLPlayRouterTests.cpp` (194, with `FakeRouterHost.h`), shared_versions suite |
| `JLPlayRouter.h` | 708 | F | 0/690/18 | stays; hop and random to `shared/common/platform_hop.h` | `<dispatch/dispatch.h>`, `dispatch_async_f` in `detail::onMainQueue` (152-161), `arc4random_buf` in `random64` (324-328). The header forbids `fb2k::inMainThread` for hops, so the Mac keeps GCD behind a small platform function. | None standalone; SimPlaylist's in-app `OpenPathProbe` |
| `jl_playlist_kinds.h` | 254 | P | 254/0/0 | stays | Nothing. | SimPlaylist `PlaylistKindsTests.cpp` (93) |
| `jl_source_api.h` | 175 | F | 0/175/0 | stays (frozen v1) | Nothing found. static_asserts on struct sizes (104/32/24) need only 8-byte pointers; not compiled for Windows. The enums, `jl_kind_bit`, `jl_kind_name` and `jl_total_unknown` need no SDK; TIDAL `TidalSourceMapping.h` and SimPlaylist `SearchSession.h` copy them. An SDK-free `jl_source_types.h` included by this header would remove the copies without changing the layout. | Through Cloud and TIDAL source engine tests |
| `jl_source_contract.h` | 169 | P | 169/0/0 | stays | Nothing. | SimPlaylist `JLSourceContractTests.cpp` (41); used by Cloud `CloudSourceEngineTests.mm`, TIDAL `SourceEngineTests.mm` |
| `jl_decorator_api.h` | 179 | F | 30/149/0 | stays; colour helpers and `jl_icon_id` (64-88) to `jl_decorator_types.h` | Nothing. Intake and SimPlaylist Core copy the icon numbers because the header needs the SDK; an SDK-free types header removes the copies. | Intake `IntakeDecorationMapTests`, SimPlaylist `SimPlaylistViewRowsTests` (indirect) |
| `jl_status_api.h` | 143 | F | 0/143/0 | stays | Nothing. | None direct |
| `jl_tidal_api.h` | 132 | F | 0/132/0 | stays | Nothing. | None direct |
| `jl_beatgrid_types.h` | 212 | P | 212/0/0 | stays | `std::min`/`std::max` need NOMINMAX. `long` beat indexes are 32-bit on Windows (function signatures only, not the frozen structs). | BPM `BeatGridAnalyzerTests.cpp`; Waveform Seekbar `PhraseMarkersTests.cpp` |
| `jl_beatgrid_api.h` | 132 | F | 0/132/0 | stays | Nothing. | None direct |
| `jl_beatgrid_fake.h` | 174 | F | 0/174/0 | stays (debug only) | Nothing; `std::thread` and `fb2k::inMainThread`. | It is a test aid itself |
| `jl_search_page.h` | 18 | P | 18/0/0 | Mac: stays; Windows: new service | Only the notification name. The mechanism is NSNotificationCenter with the NSWindow as object, posted by SimPlaylist, observed by JL Shell. | None |
| `common_about.h` | 38 | F | 0/38/0 | stays | Nothing. The repository URL names the Mac suite. | None |
| `version.h` | 82 | P | 82/0/0 | stays; add Windows version entries | Nothing. Parsed by a regex in `sdk_config.rb` and by the release scripts, so the macro format must stay. `_INT` values with a leading zero are octal; nothing reads `_VERSION_INT`; `Scripts/new-component.sh` appends one for each new component. | None |

### Mixed files

| File | Lines | Class | Split | Target | What blocks it, what moves | Tests (CHECK lines) |
|---|---|---|---|---|---|---|
| `jl_link_paths_core.h` | 596 | S | 500/0/96 | `shared/common/core/link_paths.h` | Moves: keys and `effectiveEnabled`, component compare, `percentDecoded`, `lexicalAbsolute`, `normalizeFolderSetting`, `resolveLinkTarget`, `aliases` (392-427), `translatePOSIX`, `splitMacVolume`, `translateNativeRoot`, `translateLocation` (527-591), texts. Behind ports: `nfc`/`utf8Of` (164-186), `sameSharePart` (256-271, CFStringCompare), `currentMounts` (359-374, `getmntinfo_r_np`), `lstat`/`readlink` in `linkTarget` (449-472), `statusText` (480-496). | plorg `LinkPathsCoreTests.mm` (199), `LinkPathsHeaderCheck.mm` |
| `jl_link_paths.h` | 286 | S | 0/260/26 | `shared/common/fb2k/link_paths_store.h` | configStore settings and `Resolver` (173-281; `g_get_native_path` is its SDK call). Blocked by `postChanged` (85-94, NSNotificationCenter), `NSHomeDirectory` in `setFolder` (152-161), the dispatch serial queue and blocks. The resolver's cache and generations are pure once lookup and executor are injected. | None for the resolver |
| `jl_pasteboard.h` | 424 | S | 220/0/204 | `shared/common/core/drag_entities.h` | Moves: scheme rules (119-136), entity model, writer shape (149-165), `readEntities` steps 1-4 (242-381: first drag id, dedupe, stable sort, container expansion, caps, rejected count), `hoverHasOrderedTypes`, TIDAL URL validation. Native: NSPasteboard, plist, `itemURLLocation` (219-228), NSKeyedUnarchiver for old TIDAL rows, NSUUID. | SimPlaylist `JLPasteboardTests.mm` (96), `DragItemTests`, `SimPlaylistDropPayloadTests` |
| `RateLimiter.h` | 52 | M | 20/0/32 | `shared/common/core/token_bucket.h` | Objective-C interface; becomes a thin wrapper. | None direct |
| `RateLimiter.mm` | 113 | M | 110/0/3 | `shared/common/core/token_bucket.h` | CFAbsoluteTime, os_unfair_lock, NSDate, NSThread sleep. No clock injection. Biography and Scrobble carry their own copies of the same algorithm, both with an injectable clock already. TIDAL's `src/API/RateLimiter.h` is a different algorithm (exponential backoff), not a copy. | None direct; copies tested by Biography (15) and Scrobble (22) `RateLimiterTests.mm` |
| `NetworkReachability.h` | 49 | S | 5/0/44 | `shared/common/core/reachability_state.h` | Objective-C interface over the state below. | None |
| `NetworkReachability.mm` | 137 | S | 20/0/117 | `shared/common/core/reachability_state.h` | Moves: fail-open state and change detection. Native: NWPathMonitor. Only `isReachable` has users (Album Art, Cloud Streamer). | None |
| `component_info.h` | 54 | S | 48/0/6 | `shared/common/core/component_info.h` | Moves: `JLMatchesLayoutName` (27-33), info rows (35-54) as string pairs. Blocked by NSString/NSArray. | None |
| `UIStyles.h` | 233 | S | 55/0/178 | `shared/common/core/ui_metrics.h` | Moves: `SizeVariant`, `AccentMode`, heights and font sizes (17-74), blend formula (88-96), colour role rules (109-142). Native: NSColor, NSFont. | SimPlaylist view tests (row and header heights, colour roles) |
| `ThemeColor.h` | 39 | S | 8/0/31 | `shared/common/core/argb.h` | Moves: ARGB pack/unpack. Native: NSColor in Display P3. | None direct |
| `PixelSnap.h` | 50 | S | 12/0/38 | `shared/common/core/pixel_snap.h` | Moves: inward rounding (eps 0.01), fallback, 0.001 aligned check. Native: NSView conversion. Probably not needed on Windows, where child windows sit on whole pixels. | None |

### Dependency installer (`shared/jl_dependency/`)

| File | Lines | Class | Split | Target | What blocks it, what moves | Tests (CHECK lines) |
|---|---|---|---|---|---|---|
| `jl_dependency/jl_dependency_core.h` | 350 | P | 350/0/0 | stays | Nothing. `checkArchiveListing` (208-279) checks macOS packages only (zipinfo text, `mac/<bundle>/Contents/MacOS`). | Waveform Seekbar `DependencyCoreTests.cpp` (68), SimPlaylist `ShellDependencyTests.mm` (168) |
| `jl_dependency/JLComponentInstaller.h` | 102 | S | 35/0/67 | `shared/jl_dependency/installer_flow.h` | Descriptor and result types move; the class stays. | See next row |
| `jl_dependency/JLComponentInstaller.mm` | 693 | S | 200/0/493 | `shared/jl_dependency/installer_flow.h` | Moves: `releasesPageURL` (96-101), `releasesFromJSON`/`refNamesFromJSON` (182-224), HTTP status messages (253-280), size guards and progress text (336-352), `findRelease` flow (418-461), pipeline order and texts (529-663), tree check rule (563-591), clean-up decisions (665-691). Native: NSURLSession, CommonCrypto, NSTask (zipinfo, ditto, codesign), flock, rename, Info.plist. | Waveform Seekbar `DependencyReleaseTests.mm` (19, JSON only). Download and install steps have none |
| `jl_dependency/JLDependencyGate.h` | 76 | S | 15/0/61 | `shared/jl_dependency/gate_model.h` | Gate states move; the view and manager classes stay. | None direct |
| `jl_dependency/JLDependencyGate.mm` | 483 | S | 150/70/263 | `shared/jl_dependency/gate_model.h`, `gate_store.h` | Moves: `refresh` messages (104-135), install flow (145-224) as a state machine, resume rules (290-319), button and progress model (399-481). SDK part: resume note in configStore, `user-components` path, restart, show preferences. Native: NSAlert, views, posix_spawn restart helper. | None direct; SimPlaylist's `ShellDependencyRules.h` holds a tested reducer for a set install that could be the model |
| `jl_dependency/jl_dependency_names.h` | 25 | N | 0/0/25 | stays | Objective-C class name prefixes. Not needed on Windows. | None |

### Native only and build tooling

| File | Lines | Class | Split | Target | What blocks it, what moves | Tests (CHECK lines) |
|---|---|---|---|---|---|---|
| `PreferencesCommon.h` | 147 | N | 0/0/147 | `shared/common/mac/` | AppKit controls and popover. Only the spacing constants (65-70) are plain. Windows preferences use dialogs and WTL. | None |
| `SearchableBrowserController.h` | 114 | N | 0/0/114 | none | AppKit view controller with no user in the suite. Do not port; candidate for deletion. | None |
| `SearchableBrowserController.mm` | 471 | N | 0/0/471 | none | As above. Status text (226-257) and key map (430-469) are portable but unused. | None |
| `JLConstraintDebugger.h` | 54 | N | 0/0/54 | none | Auto Layout debugging; no user. Do not port; candidate for deletion. | None |
| `JLConstraintDebugger.mm` | 288 | N | 0/0/288 | none | As above; uses method swizzling. | None |
| `sdk_config.rb` | 150 | N | tooling | none | Xcode project settings for the Mac build. Windows uses `cmake/`. | None |
| `scripts/lib.sh` | 299 | N | tooling | none | Mac build and install shell functions. | None |

## Behaviour that must not change

**Stored keys and formats**
- `jl.browsing.enabled` (only the value 1 is on), `jl.browsing.owner.browser`, `jl.browsing.owner.nowplaying`, `jl.browsing.owner.copies` (comma list, at most 16), `jl.playlist.kinds`.
- `jl.link_paths.enabled`, `jl.link_paths.folder`, `<prefix>link_paths.enabled`, `<prefix>link_paths.sync` (absent means 1).
- `jl.dependency.resume`: `v1|component|pageGuid|dependent|version|timestamp`, `|` is not escaped, valid for 10 minutes.
- Playlist properties: role `{51514913-6B12-403A-ABC7-9BB9BE4F0301}`, origin `{DD853FBA-303E-46A6-86E4-6E6BD2010B53}`.
- Service GUIDs and struct layouts are frozen. A changed layout needs a new GUID.

**Play router**
- `jl.browsing.enabled` other than 1: nothing is created, written, locked or registered beyond the mode's notify.
- A main-thread hop is always posted, never run inline, also when already on main. The Browser's lock answers `execute_default_action` with true and forks one hop later, so nothing is written inside the playlist manager's call. `fb2k::inMainThread2` runs inline and must not be used.
- `stop()` ends all hops first, then removes the lock by pointer, then the notify and the callback. An Instance destroyed without `stop()` detaches its references instead of releasing them.
- A role playlist is never adopted by name. A tagged copy is never written. Only a restore seen in this session, with the owner's old name, is linked again.
- Play Next flushes the queue and adds it back; an entry by position stays by position only if the same track is still there.
- Origin JSON: at most 4096 bytes; label cut to 256 bytes on a UTF-8 boundary; numbers written as decimal strings; NUL refused; unknown string keys ignored.
- The order hash is FNV-1a over the path bytes, a zero byte and the subsong in little endian. It depends on the exact path bytes, so paths must not be normalized first.
- Tests fix the exact order of host calls, including one undo point per show.

**Drag entities**
- Types `com.foobar2000.jl.entities` and `com.foobar2000.tidal.browser.rows` (item 0 only). Keys: v, drag, ord, src, kind, id, loc, sub, locs. At most 1,000,000 entities.
- The first drag id met wins. Of equal ordinals the first met is kept. Over the cap the whole drag is refused, with no locations.
- Every value of an entity, unknown keys included, must be a string, number, array or dictionary, at most 3 containers deep; a date or data anywhere refuses that entity.
- While a drag hovers only the types are read, never the data (a read can start the source's data provider).
- A plist boolean is an NSNumber and passes `wholeNumber`; 1.0 passes, 1.5 fails. A C++ value tree must keep this.
- No text length is limited. The `length` checks only ask for non-empty text or text longer than an ASCII scheme prefix, so byte counts give the same answer.
- `loc` is taken as it is, raw UTF-8. Only an entity without `loc` and `locs` uses its item's `public.url`, and a `file:` URL there is percent-decoded into foobar2000's `file://` form.

**Link paths**
- Path bytes are returned as given. Components compare in NFC and case-sensitively. Share names compare ignoring case and normalization.
- A mount with the same source string is an alias at once. With another source it needs the same share part and equal, non-zero capacity.
- The code never stats a share: a folder on a network mount is refused before `lstat`, and a target is checked with `lstat` only when it is not on one.
- A path with a `.` or `..` component, or already below the link, stays unchanged.
- Turning sync off copies the shared value into the component's own value. Any non-zero int counts as on here, unlike `jl.browsing.enabled`.
- `translate` never waits: an unresolved volume id returns the location unchanged and is requested for the next add. Answers from before a `reset` are dropped by generation.

**Dependency installer**
- `draft` and `prerelease` count as true unless the JSON value is false or the number 0 (both are NSNumber); a missing or non-number size is 0.
- Asset URLs must match exactly; HTTPS and four GitHub hosts only; 50 MB limit for a package, 1 MB for small answers. The host rule also applies to every redirect.
- A tag whose release answers 404 is skipped; the 5 newest tags are tried. Any other failure stops the lookup.
- Any output from ditto counts as a failure, even with exit code 0.
- Cancel is ignored once the bundle moves into place. An installed bundle is set aside by rename, never rewritten (the process may have it mapped), and put back if the second rename fails or, at the next launch, if the install died between the two.
- The work folder `.jl-install` sits beside `user-components` (after resolving links) so renames stay on one volume. The lock file is never deleted.
- The resume note is read and deleted only by the dependent that wrote it; a timestamp more than 60 s in the future is refused.

**Other**
- Theme colours are 0xAARRGGBB in Display P3; decorator colours are 0xRRGGBBAA. A theme colour that has no P3 form is stored as opaque black.
- `UIStyles.h` sizes in use are the `SizeVariant` functions (Normal: row 22, row font 13, header 28), the paddings, the resize handle width and the status bar font size. The fixed `kDefaultRowHeight`, `kDefaultHeaderHeight`, `kRowFontSize` and `kHeaderFontSize` (22, 22, 12, 11) differ from Normal in part and have no user but the unused browser controller; don't port them by mistake.
- Decorator calls may come from several threads at once, off main. Unregistering a decorator or status callback does not wait for calls in flight, so the host keeps the object alive.
- Playlist kinds: GUIDs are written upper case, sorted by GUID then kind; only the first 10,000 lines are read; a writer keeps other families' marks.
- The token bucket uses the wall clock. If the clock is set back, refills stop until it catches up. Album Art uses 1 request per second, burst 1, 30 s timeout.
- Reachability starts as "reachable" for callers but "not reachable" internally: a first offline update posts no notification, a first online one does.
- Layout names compare case-sensitively. No alias may be dropped, or saved layouts break.
- Hidden visibility and the inline `v1` namespace stay: the Mac loader merges weak symbols across component bundles. New common headers need the same, plus the `nm` check. `jl_dependency_core.h`, `UIStyles.h` and `jl_beatgrid_types.h` have neither; SimPlaylist wraps the first in a hidden-visibility push itself (`ShellDependencyRules.h`), Waveform Seekbar does not.
- `JLRateLimiter` and `JLNetworkReachability` are compiled under the same Objective-C class name into both Album Art and Cloud Streamer. The runtime uses one of them for both, possibly from an older release, so their methods must stay compatible, or the wrappers need a name per component as `jl_dependency_names.h` does.

## Dependencies on other components

| Shared part | Provider or host | Users |
|---|---|---|
| Play router | SimPlaylist `PlayRouterService.mm` | core also in plorg (`PlorgPlaylistRoles`). JL Shell only names it in a comment and reads the mode and Browser owner keys with its own copies (`ShellPages.h`) |
| Playlist kinds | SimPlaylist | plorg `LinkService.mm` |
| Source API and contract | Cloud Streamer, TIDAL | SimPlaylist `SourceHost` |
| Decorator API | Intake | SimPlaylist |
| Status API | Intake (provider), SimPlaylist `StatusHost` (host) | |
| TIDAL API | TIDAL | BPM Analyzer |
| Beat grid API and types | BPM Analyzer | Waveform Seekbar |
| Search page request | SimPlaylist posts | JL Shell observes |
| Drag entities | SimPlaylist | SimPlaylist, plorg |
| Link paths | none | plorg only |
| Dependency installer | none | Waveform Seekbar (BPM Analyzer), SimPlaylist (JL Shell set) |
| Rate limiter | none | Album Art |
| Reachability | none | Album Art, Cloud Streamer |
| ThemeColor, PixelSnap | none | the five visualisers |
| UIStyles | none | SimPlaylist, Queue Manager, Cloud Streamer, TIDAL, Spectrum, Spectrogram, Level Meter, Vectorscope |
| version.h, common_about.h | none | all 19 components |
| component_info | none | 16 components (not BPM, Remote, Effects DSP) |
| PreferencesCommon | none | 14 components |

Every step below that changes a shared header must build and test all users in its row.

## Facilities needed

- JSON reader and writer, with test fixtures recorded from NSJSONSerialization
- Drag payload serialization (plist on Mac; Windows format to be decided)
- NFC, and compare ignoring case and normalization, matching CoreFoundation. `pfc::unicodeNormalizeC` is complete on both platforms (Foundation on Mac, `NormalizeString` on Windows) and can back the port; only its `_Lite` variant uses a limited pair table. Core code gets NFC injected, because it may not include pfc. The compare that ignores case has no such pfc function.
- UTF-8 validation and cut, GUID text, percent coding, URL parsing
- HTTP client with redirect filter, size limit, progress and cancel; SHA-256
- Main-thread hop, serial background executor, timer
- Mutex and a timed wait that can be injected (token bucket)
- Process launch with captured output and time limit; restart of the host (`standard_commands::main_restart` first)
- Open a URL in the browser
- Injected wall and monotonic clock; 64-bit random; UUID
- Mount table and link reading behind a port (link paths)
- Lexical paths (POSIX and Windows), folder walk with file types, atomic rename, lock file, zip listing and unpacking
- Observer list to replace NSNotificationCenter; configStore wrapper
- Reachability; Display P3 to sRGB conversion; system colours, dark mode and reduce-transparency state

## What the Windows version must supply natively

- Main-thread hop and random source for `JLPlayRouter.h`.
- Drag and drop: IDataObject with a registered clipboard format, and drop targets.
- Colours, fonts and dark mode for the `UIStyles.h` roles, and preferences pages in place of `PreferencesCommon.h`.
- A channel for the search page request and settings changes (a small service, or the configStore notification).
- Network state, only if Album Art and Cloud Streamer need it; the state already defaults to reachable.
- Installer: Windows packages have no `mac/` bundle, zipinfo, ditto or codesign. Recommendation: first ship a gate that opens the releases page, and port the self-installer later.
- Compile settings: NOMINMAX and `/utf-8`; neither is set in `cmake/` today.
- One C runtime for all suite DLLs: pfc strings and lists cross DLL boundaries in the decorator, status, TIDAL and beat grid APIs. The toolchain file already sets `/MD`.

Not verified: none of these headers has been compiled with clang-cl, including `#pragma GCC visibility`.

## Suggested order of extraction

Each step keeps the old header names, as wrappers where needed, and ends with the builds and tests of every user.

1. **Test target.** Choose the common folder name. Create the subfolders, a CMake test target and the Mac test hook. Compile the P and F headers for Windows where they are, except `JLPlayRouter.h`.
2. **Token bucket** with an injected clock. Replace the three copies one component at a time: Album Art, Biography, Scrobble.
3. **Small values:** ARGB, pixel snap, UI metrics, component info, decorator types, source types.
4. **Text port:** NFC and compare, with fixtures recorded on the Mac. Then the link paths core, then its store and resolver.
5. **Drag entities:** decode the plist to a plain value tree, then run the reader on that tree. `JLPasteboardTests` already refuses 1.5 and foreign classes; add boolean and 1.0 cases first.
6. **Play router:** move the hop and the random source behind the platform header.
7. **Dependency:** JSON readers, then the gate model and install flow. The Mac download and install code stays native. Add tests for the flow before moving it.
8. **Windows channels and native parts,** after the decisions below.

## Decisions for the user

- Common library folder name. Recommendation: `shared/common`.
- Delete `SearchableBrowserController` and `JLConstraintDebugger`? Recommendation: yes, as a separate change.
- Link paths on Windows? The feature is built on `/Volumes` and `mac-volume://`. Recommendation: leave it out at first.
- Drag payload format on Windows. Recommendation: JSON with the same keys.
