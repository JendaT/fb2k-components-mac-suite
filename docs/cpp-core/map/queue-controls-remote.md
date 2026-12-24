# Queue Manager, Playback Controls and LAN Remote: extraction map

Slice: `extensions/foo_jl_queue_manager_mac`, `extensions/foo_jl_playback_controls_ext`, `extensions/foo_jl_remote_mac` at `492ccaa1` (`dev/cpp-core`). Every source file was read in full. Nothing was compiled and none of the components was run for this map. "Plain C++" means that no Apple, Windows or SDK include and no compiler extension was seen.

Classes: **P** already plain C++, **M** mechanical conversion, **S** split needed, **F** SDK layer usable on both platforms, **N** native only.

## Result in short

- **LAN Remote is the easiest of the three and a good early Windows component.** Parsing, routing, access checks and the web page are already portable. What is missing on Windows is a listener, a list of network addresses, a QR encoder and a small Preferences page. It has no panel.
- **Queue Manager has a good core already** (622 lines). Most of its remaining value is the SDK layer: queue operations, restore and Stop After Queue only need to stop being `.mm`. The panel is a standard table and needs a native list on Windows.
- **Playback Controls has the most logic trapped in views:** volume mapping, mute state, button order, drop position and layout. None of it has tests except the stepper rules and the shell parameters.
- Two suite-wide decisions block parts of this slice: the **drag format between components on Windows** (Queue Manager) and the **way the shell passes `jl_slot`** (Playback Controls).
- The reading found six probable defects in the Mac code. They are listed under "Probable defects found while reading". An extraction must keep or fix each one on purpose.

Line estimates, in today's lines. Tests, scripts and the web page (1,096 lines, portable as it is) are not counted.

| Component | Total `src/` | core | fb2k | platform |
|---|---:|---:|---:|---:|
| Queue Manager | 2,931 | 830 (622 today) | 980 | 1,121 |
| Playback Controls | 2,940 | 545 (about 210 today, mixed with SDK or Objective-C in two of three files) | 615 | 1,780 |
| LAN Remote | 2,012 | 1,150 (839 today) | 395 | 467 |
| **Together** | **7,883** | **2,525** | **1,990** | **3,368** |

## Files

Targets `core/`, `fb2k/` and `mac/` are layer names; the common folder layout is decided for the whole suite. "None" under tests means no automated test reaches the file.

### Queue Manager (`foo_jl_queue_manager_mac/src/`)

| File | Lines | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|
| Core/ConfigHelper.h | 57 | F | fb2k/ | Nothing. `configStore` is cross-platform. Same helper exists in all three components with different error handling, see "Facilities". | None |
| Core/QueueConfig.h | 86 | P | core/ | Nothing. Keys, defaults, column table. `kMinWidth`, `kMinHeight`, `kStatusBarHeight` and the two column keys have no reader. | None |
| Core/QueueDropParser.h | 40 | S | core/QueueDropRequest, mac/ decoder | Objective-C class with `NSNumber` list | QueueDropParserTests.mm |
| Core/QueueDropParser.mm | 59 | S, moves about 25 | core/QueueDropRequest (validated struct, `indicesBelowItemCount`), mac/ (keyed archive to struct) | `NSKeyedUnarchiver` is an Apple format | QueueDropParserTests.mm |
| Core/QueueFormatting.cpp | 51 | P | core/ | Nothing | QueueFormattingTests.cpp |
| Core/QueueFormatting.h | 26 | P | core/ | Nothing | QueueFormattingTests.cpp |
| Core/QueueOperations.cpp | 259 | F | fb2k/ | Nothing platform-specific. Lives in Core today although it uses the SDK. | None directly; its planner is tested |
| Core/QueueOperations.h | 97 | F | fb2k/ | As above | None |
| Core/QueuePersistence.cpp | 155 | P | core/ | Nothing. `UINT32_MAX`, `strtoull` are standard. | QueuePersistenceTests.cpp |
| Core/QueuePersistence.h | 40 | P | core/ | Nothing | QueuePersistenceTests.cpp |
| Core/QueueReorderPlanner.cpp | 72 | P | core/ | Nothing | QueueReorderPlannerTests.cpp |
| Core/QueueReorderPlanner.h | 50 | P | core/ | Nothing | QueueReorderPlannerTests.cpp |
| Core/StopAfterQueuePolicy.cpp | 76 | P | core/ | Nothing | StopAfterQueuePolicyTests.cpp |
| Core/StopAfterQueuePolicy.h | 66 | P | core/ | Nothing | StopAfterQueuePolicyTests.cpp |
| Integration/ComponentInfo.h | 20 | F | fb2k/ | File name differs per platform. Layout names and aliases mean nothing to Default UI. | None |
| Integration/Main.mm | 68 | S, about 35 stay shared | fb2k/ (About, GUID), mac/ (`ui_element_mac`) | `ui_element_mac` exists only under `__APPLE__`. About text says "macOS" and names a layout element. | None |
| Integration/QueueCallback.mm | 92 | F | fb2k/QueueCallback.cpp | Only the extension and `#import`; includes a header with `__OBJC__` branches | None |
| Integration/QueueCallbackManager.h | 50 | S | fb2k/QueueObservers, mac/ | `NSPointerArray` member, `__OBJC__` switch with a `typedef void` stand-in | None |
| Integration/QueueCallbackManager.mm | 93 | S, moves about 60 | core/ReloadCoalescer, fb2k/QueueObservers | `performSelector:afterDelay:`, weak Objective-C references | None |
| Integration/StopAfterQueue.h | 31 | F | fb2k/ | Nothing | None |
| Integration/StopAfterQueue.mm | 188 | F | fb2k/StopAfterQueue.cpp | Only the extension and `#import`. No Objective-C in the body. | Policy only |
| Prefix.pch | 33 | N | mac/ | Build convenience; imports Cocoa for `.mm` | None |
| fb2k_sdk.h | 19 | F | fb2k/ | Nothing. Legacy `cfg_var` macro is not used by this component's code. | None |
| UI/QueueItemWrapper.h | 51 | S | fb2k/QueueRow | Objective-C object around a `metadb_handle_ptr` | None |
| UI/QueueItemWrapper.mm | 77 | S, moves about 40 | fb2k/QueueRow (handle, position, two texts) | `NSString` caches; `NSNotFound` as sentinel | None |
| UI/QueueManagerController.h | 37 | N | mac/ | View controller interface | None |
| UI/QueueManagerController.mm | 741 | S, moves about 120 core + 130 fb2k | core/QueueDrop, core/QueueMenu, core/QueueColumns; fb2k/QueueDropActions | Decisions mixed with `NSPasteboard`, `NSTableView` and `NSMenu` | Planner and parser only |
| UI/QueueManagerPreferences.h | 14 | N | mac/ | View controller interface | None |
| UI/QueueManagerPreferences.mm | 203 | S, moves about 30 core + 10 fb2k | core/QueuePrefsModel, fb2k (page GUID and name) | Frames and `NSButton` state | None |
| UI/QueueRowView.h | 16 | N | mac/ | `NSTableRowView` subclass | None |
| UI/QueueRowView.mm | 64 | N | mac/ | Works around AppKit's selection drawing and finds glass mode by walking superviews. No rule worth moving. | None |

### Playback Controls (`foo_jl_playback_controls_ext/src/`)

| File | Lines | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|
| Core/PlaybackControlsConfig.h | 197 | S, about 45 core + 150 fb2k | core/ControlsSettings (keys, defaults, enums), fb2k/ (accessors) | SDK include at the top; the schema part is plain | None |
| Core/ShellHostParams.h | 123 | S, 15 lines go to mac/ | core/ (parser, `stacked` measures), mac/ (`fromParameters`) | `fromParameters` under `__OBJC__`. The rest is plain C++. | ShellHostParamsTests.mm (90 `CHECK` lines) |
| Core/StepVolume.h | 59 | P | core/ | Nothing | StepVolumeTests.cpp |
| Integration/ComponentInfo.h | 19 | F | fb2k/ | As for Queue Manager | None |
| Integration/Main.mm | 143 | S, about 85 shared | fb2k/ (About, init log), mac/ (`ui_element_mac`) | `NSDictionary` unwrap. Lines 106-143 are a commented-out Preferences page and can be deleted in a separate change. | None |
| Integration/PlaybackCallbacks.h | 10 | F | fb2k/ | Nothing; empty apart from the include | None |
| Integration/PlaybackCallbacks.mm | 129 | F after a small change | fb2k/PlaybackCallbacks.cpp | `dispatch_async` becomes `fb2k::inMainThread`; `dispatch_after` 0.5 s needs a delayed call; the controller becomes a listener interface | None |
| fb2k_sdk.h | 13 | F | fb2k/ | Includes `helpers/input_helpers.h`, which nothing here uses | None |
| UI/PlaybackControlsController.h | 65 | N | mac/ | View controller interface. `PlaybackControlsStateDidChangeNotification` is declared but never posted. | None |
| UI/PlaybackControlsController.mm | 516 | S, moves about 210 fb2k + 65 core | fb2k/PlayerCommands, fb2k/PlayerDisplay; core/ButtonOrder, core/ControlsMenu, core/ControlsState | SDK calls, `NSJSONSerialization`, `NSMenu` and view state in one class | Volume display only: StepVolumeTests |
| UI/PlaybackControlsDisplay.h | 31 | N | mac/ | Objective-C protocol. Its five methods are the shape of the common display interface. | None |
| UI/PlaybackControlsStackedView.h | 33 | N | mac/ | `NSView` interface | None |
| UI/PlaybackControlsStackedView.mm | 233 | S, moves about 50 | core/StackedLayout | Auto Layout constraints; the numbers are already in core | Numbers only: ShellHostParamsTests |
| UI/PlaybackControlsView.h | 67 | N | mac/ | `NSView` interface. `PlaybackButtonType` duplicates `ButtonType` in the config header; use the core one. | None |
| UI/PlaybackControlsView.mm | 514 | S, moves about 90 | core/ClassicLayout, core/ButtonOrder | `NSStackView`, dragging session, Core Animation | None |
| UI/PlaybackPlayButton.h | 27 | N | mac/ | `NSButton` subclass | None |
| UI/PlaybackPlayButton.mm | 112 | S, moves about 15 | core/PlayButtonGeometry | SF Symbols and transparency layers; circle, icon place and alphas are plain | None |
| UI/TrackInfoView.h | 44 | N | mac/ | `NSView` interface | None |
| UI/TrackInfoView.mm | 241 | N | mac/ | Labels, tracking area, cursor stack. Numbers to repeat on Windows: fonts 13 and 10, insets 4 and 2, minimum width 100, hover radius 4, pressed alpha 0.7. | None |
| UI/VolumeSliderView.h | 52 | N | mac/ | `NSView` interface | None |
| UI/VolumeSliderView.mm | 312 | S, moves about 75 | core/VolumeModel, core/StepVolume (frames) | `NSSlider`, SF Symbol names, `BOOL` state | Stepper sizes: StepVolumeTests |

### LAN Remote (`foo_jl_remote_mac/`)

| File | Lines | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|
| src/Core/HttpRequest.cpp | 196 | P | core/ | Nothing. `std::tolower` depends on the C locale; use an ASCII version. | HttpRequestTests.cpp |
| src/Core/HttpRequest.h | 72 | P | core/ | Nothing | HttpRequestTests.cpp |
| src/Core/NetworkPolicy.cpp | 95 | M | core/ | `inet_pton` from `<arpa/inet.h>`. Replace with a small parser that gives the same answers. | NetworkPolicyTests.cpp |
| src/Core/NetworkPolicy.h | 29 | P | core/ | Nothing | NetworkPolicyTests.cpp |
| src/Core/RemoteApi.cpp | 268 | S, 4 lines leave | core/, platform random source | `arc4random_buf` in `generateToken`. `strtod` depends on the C locale. | RemoteApiTests.cpp |
| src/Core/RemoteApi.h | 179 | P | core/ | Nothing; the `generateToken` comment changes with it | RemoteApiTests.cpp |
| src/Core/RemoteConfig.h | 116 | S, about 20 core | core/RemoteSettings (keys, port range, token rule), fb2k/ (accessors, page GUID) | SDK include | Token shape only: RemoteApiTests |
| src/Integration/Main.mm | 49 | F | fb2k/Main.cpp | Autorelease pools; calls `RemoteServer` directly | None |
| src/Integration/PlayerBridge.h | 22 | F | fb2k/ | Nothing | None |
| src/Integration/PlayerBridge.mm | 280 | S, about 90 core + 190 fb2k | core/RemoteJson, fb2k/PlayerBridge.cpp | `NSDictionary`, `NSJSONSerialization`, `NSDecimalNumber`. Every player call in it is cross-platform SDK. | None |
| src/Integration/RemoteServer.h | 53 | S | fb2k/RemoteService (interface), mac/ | Objective-C class, notification name | None |
| src/Integration/RemoteServer.mm | 362 | S, moves about 150 core + 10 fb2k | core/ConnectionSession, core/ServerStatus, core/RemoteLinks; mac/HttpListener | Network.framework, GCD, `getifaddrs`, `NSBundle` | None |
| src/Prefix.pch | 30 | N | mac/ | Imports Cocoa for `.mm` | None |
| src/fb2k_sdk.h | 16 | F | fb2k/ | Nothing | None |
| src/UI/RemotePreferences.h | 18 | N | mac/ | View controller interface | None |
| src/UI/RemotePreferences.mm | 227 | S, moves about 30 core + 12 fb2k | core/RemotePrefsModel, fb2k (page GUID and name) | AppKit controls, `NSNumberFormatter`, Core Image for the QR code | None |
| Resources/web/index.html | 1,096 | P (asset) | shared asset | Nothing. Browser code, same file on both. Only comments mention a Mac. On Windows it is embedded as a resource. | None. Its folder and navigation functions are marked "No DOM" and could be tested with a JavaScript runtime. |

Build scripts are not component source, but moves affect them. `Scripts/generate_xcode_project.rb` globs only `src/Core`, `src/UI` and `src/Integration`. Queue Manager's `run_tests.sh` lists every test by hand; the other two discover them. All three compile tests as C++17, while the components build as `gnu++20`. Queue Manager and Remote force `Prefix.pch`, with the whole SDK, into every file, core included. A core file with a missing include or a hidden SDK use still builds in Xcode, so only a standalone compile proves a P class.

## Portable logic inside views, controllers and integration

Line numbers are those of `492ccaa1`.

### QueueManagerController.mm

| What | Where | Goes to |
|---|---|---|
| Which kind of drop, and move or copy, by priority: own rows, SimPlaylist, files, text with a TIDAL link | `validateDrop` 339-374, `acceptDrop` 377-405 | `QueueDrop::classify(flags, text)`, about 25 lines. One function for both calls; they repeat the order today. |
| Dragged rows to a sorted unique list, negative target to 0 | `handleInternalDropAtRow` 408-423 | `normalizeRows`, about 10 lines |
| Which source playlist, refusal of a missing one, active playlist as fallback, stale rows dropped | `handleSimPlaylistDropAtRow` 456-491 | Resolution in core with counts passed in, about 25 lines; the insert itself in fb2k |
| Drop on a row becomes "insert before that row" | `validateDrop` 343-345 | With `QueueDrop::classify` |
| Text to TIDAL track links: split lines, trim, keep the prefix | `handleTrackURLDropFromPasteboard` 528-542 | `parseTrackLinks`, about 15 lines |
| Import links, add to the active playlist, create "Tidal" when there is none, queue the added items | `QueueDropNotify` 30-72, 544-562 | fb2k/QueueDropActions, about 65 lines. No Objective-C in the logic. |
| Rebuild with updates suppressed, cleared even when an SDK call throws, then one reload | `rebuildQueue:inOrder:` 441-453, 497-506 | fb2k, with a scope guard, about 25 lines |
| Play a row: refuse a stale row, move to front, "next" | `playSelectedItem` 296-315 | fb2k, about 15 lines |
| Rows shown and their texts | `reloadQueueContents` 252-271 | fb2k `std::vector<QueueRow>`, about 15 lines |
| Visible columns, alignment, digit font, primary or secondary colour, per column | `setupColumns` 183-210, `viewForTableColumn` 617-632 | Add alignment and style to `ColumnInfo`, about 25 lines |
| Text colours of a selected row; accessibility text "Playback queue with N items" | `tableViewSelectionDidChange:` 637-658, `accessibilityLabel` 736-739 | Colour role with the column style; text with `statusTextForCount`, about 10 lines |
| Context menu rows, checked and enabled | `setupContextMenu` 662, `menuNeedsUpdate:` 686-697 | `MenuRow` list, about 20 lines |

`QueueCallbackManager.mm` becomes an observer list plus a trailing 50 ms delay (each new change restarts it) with a "rebuilding" flag that is checked when the change arrives, not later. The clock is passed in.

### Playback Controls

| What | Where | Goes to |
|---|---|---|
| dB to slider and back, five icon levels, mute and unmute, external volume, tooltip text (today's dynamic text never runs, see defect 6) | `VolumeSliderView.mm` 182-218, 222-248, 262-269, 295-301 | `VolumeModel` class: `setFromPlayer(db)`, `drag(value)`, `toggleMute()`, about 75 lines |
| Button order text to list and back | `loadButtonOrder` 170-184, `saveButtonOrder` 186-198 | `ButtonOrder::parse` and `format`, about 25 lines |
| Which buttons are shown and in what order; compact leaves out Stop and track info | `arrangeViewsInOrder` 166-189 | `ButtonOrder::visible(order, compact)`, about 10 lines |
| Drop position from x, the move itself, the new order, the indicator's x | `draggingUpdated:` 398-409, `performDragOperation:` 434-458, `updateOrderFromStackView` 463-471, `drawRect:` 479-492 | `ClassicLayout::dropIndex`, `ButtonOrder::moved`, `indicatorX`, about 45 lines. Decide defect 5 first. |
| Classic frames: margins 8 and 4, spacing 4, buttons 28, volume 100 or 60 by 24, track info takes the rest and at least 100 | `setupViews`, `createVolumeSlider`, `TrackInfoView.mm` 100-103 | `ClassicLayout::frames(bounds, order, compact)`. New code; `NSStackView` computes this today. See "Order". |
| Stacked frames | `PlaybackControlsStackedView.mm` 98-161 | `StackedLayout::frames(bounds)`, about 50 lines |
| Slider and stepper frames inside the control | `VolumeSliderView.mm` 127-175 | Add to `StepVolume.h`, horizontal only, about 15 lines |
| Play or pause symbol (paused shows play), "Not Playing", and its secondary colour (stacked view only; the classic view keeps the label colour) | `updatePlayPauseState` in both views, `updateTrackInfo` 220-263 | `ControlsState`, about 20 lines |
| Log line only when the volume mode changes | `refreshVolume` 284-293 | `ControlsState`, about 10 lines |
| Context menu | `controlsViewDidRequestContextMenu` 458-494 | `MenuRow` list, about 20 lines |
| Commands, title formatting, volume reading, steps, "show playing track" | 149-166, 202-397 | fb2k, about 210 lines |

Long press (0.5 s), the 5-point drag threshold (measured from the centre of the view, not from where the mouse went down) and the jiggle numbers (0.03 rad, 0.1 s) are constants to share; the gestures stay native.

### LAN Remote

| What | Where | Goes to |
|---|---|---|
| Player state, playlist list and playlist page as JSON; rounding; -1 or null for "none" | `PlayerBridge.mm` 46-82, 119-222, 224-280 | `RemoteJson` with plain structs in and text out, about 90 lines. The fb2k part fills the structs. |
| Bytes in, then need more, answer, or close | `receive` 128-157, `handleRequest` 104-126 | `ConnectionSession`: `onBytes(data, ended)` returns `NeedMore`, `Respond`, `RunRoute` or `Close`, about 60 lines |
| Limits: 32 connections, 15 s from accept, 64 KiB reads, outsiders dropped before reading | 26-32, `acceptConnection` 159-190 | Constants and an `admit(ip, openCount)` rule in core |
| Error and page responses with their security headers | 71-92 | core, page bytes passed in, about 20 lines |
| Restart only when the port changed; status texts; failed listener is forgotten so the next apply retries | `applyConfig` 227-236, `listener:changedState:` 283-311 | `ServerStatus`, about 45 lines. Address-in-use is passed as a flag, the system error as text. |
| Links: skip loopback, down, unreachable and 169.254; preferred first; no duplicates | `localURLs` 332-360, `isUnreachableInterface` 63 | `buildLinks(interfaces, port, token)`, about 30 lines. The platform marks each interface as preferred, normal or unreachable; the BSD name prefixes stay in mac/. |
| Preferences: which text and whether there is a QR code; enabled controls; port check | `RemotePreferences.mm` 145-166, 196-206 | `RemotePrefsModel`, about 30 lines |

## Probable defects found while reading

None was reproduced. Extraction should keep today's behaviour and let the user decide; tests should name the case.

1. **Unmute can jump to full volume (Playback Controls).** `previousVolumeDB` starts at 0 dB and is set only by the mute button. If the volume is already -100 dB at start, was muted elsewhere or was dragged to the bottom, the first click on the speaker sends 0 dB. This is the one worth fixing first, because it is loud. Location: `VolumeSliderView.mm` 34 and 231-248.
2. **Reordering in compact mode loses two buttons.** Stop and track info are not arranged there, and a drop rebuilds the saved order from the arranged views only. Back in full mode both are missing. Location: `PlaybackControlsView.mm` 180-184 and 463-471.
3. **Dragging a button in edit mode probably starts only from gaps.** Drag starts in the container's `mouseDown:`, but `NSButton` and `TrackInfoView` handle that event themselves. Needs a check in the app.
4. **Only one panel is updated.** `s_activeController` is one weak reference, so with two Playback Controls panels only the last shown follows the player. When that one disappears the reference becomes `nil` and the other stays frozen until it is shown again. Windows users can add several, so the shared version needs a listener list.
5. **Edit mode mixes two coordinate systems (Playback Controls).** The mouse point is in the container's coordinates, but `view.frame` of an arranged view is in the stack view's, which starts 8 points right and 4 up. The drop threshold is therefore 8 points left of each view's real centre, the drop line is drawn 8 points too far left, and a press in the 4-point gap picks the view to its right. Location: `PlaybackControlsView.mm` 312-320, 331, 398-408, 482-489; also the drag image at 350. Copying the arithmetic into a layout function that uses one coordinate system changes this silently.
6. **The volume tooltip is stale (Playback Controls).** `viewDidMoveToWindow` sets a fixed text once. The method that would give the current value or "Muted" (`view:stringForToolTip:`) is never registered with a tooltip rectangle, so nothing calls it. Location: `VolumeSliderView.mm` 295-310.

Smaller points in Queue Manager:

- A TIDAL drop shows an insertion line but always adds at the end of the queue; the row is ignored. The playlist index and position are taken at drop time and used when the import finishes. If playlists were moved or removed in between, the tracks can go into another playlist. The result of the insert is not checked: when a locked playlist refuses it or the position has become invalid, the code still queues by the expected positions.
- Delete removes by row number without the staleness check that Play has. An internal drag is checked only for rows past the end. If the queue changed within the 50 ms delay or during the drag, other tracks are removed or moved.
- `restoreSavedQueue` reads `persist_queue` outside its `try`, and the helper lets exceptions through.

Other smaller points: a file drop on the queue is accepted while hovering and then refused with a log line. The display mode chosen in the menu applies only after the view is rebuilt. `show_volume`, `show_track_info` and `volume_orientation` have accessors but no caller, and no interface changes the two row formats.

## Behaviour that must not change

**Strings**

- No code in the slice indexes characters, folds case beyond ASCII, normalizes or sorts by locale. UTF-16 and UTF-8 positions are not an issue. Do not add NFC: track paths, the queue snapshot and the item keys are byte strings.
- Text that is not valid UTF-8 has a different fallback in each place: `[Invalid UTF-8]` for a queue title, `--:--` for a duration, an empty string in the remote's JSON. In Playback Controls the conversion gives `nil`, which the views show as empty. JSON output must stay valid UTF-8, so the shared writer has to detect invalid input and write the empty string.
- TIDAL links: split on line feed only, then trimmed with `whitespaceAndNewlineCharacterSet`, which removes Unicode spaces such as U+00A0 as well as carriage returns. The match `tidal://track/` is case-sensitive. Hover asks whether the text contains it anywhere; the drop needs a line that starts with it.
- Remote paths and queries are decoded bytes. Plus means space in the query only. The first of a repeated query key or header wins.
- The page splits Playlist Organizer names on ` » ` and undoubles `»`, by exact code units. The same rule is in Plorg's `PlorgPathCodec`; change both or neither.

**Numbers and JSON**

- Checked with Foundation on this Mac: `rounded` gives at most two decimals with trailing zeros removed. `5.00` becomes `5`, `5.10` becomes `5.1`, `-0.00` becomes `0`, `-100.00` becomes `-100`. NaN and infinity become `0`.
- `NSJSONSerialization` writes `/` as `\/` and the order of keys is not defined. The page uses `response.json()`, so neither matters to it. The shared writer may use a fixed order and a plain `/`; compare parsed values in tests, not text.
- `muted`, `customVolume` and `canSeek` are JSON booleans. `track` and `playing` are `null` when there is none. `active`, `item` and `playingItem` use -1 for none.
- Volume conversions pass through `float` (`set_volume`, `volumeDB`). Keep the width: -0.92 as `float` prints as `-0.92` only because of the rounding.
- Decimal parsing in `parseNumber` accepts a leading plus or minus, `.5` and `5.`, at most 32 characters, and no exponent, hex or spaces. `std::from_chars` rejects a leading plus, so it needs a step before it. It must not depend on the process locale. Floating-point `std::from_chars` depends on the deployment target in Apple's library; check before using it.
- The button order is read by a full JSON parser. It accepts a trailing comma, reads `1.7` as 1 and `"2"` as 2, reads `true` as 1, and does not show values outside 0 to 5. The list itself is kept as read: leaving edit mode without a drop writes such values and duplicates back, a drop removes them. A duplicate is shown once, at its last position, because `NSStackView` moves a view that is added again (checked on this Mac). A failed parse, or JSON that is not an array, keeps the default order. A `null` or nested array in it would raise an exception today; reading it as invalid is an improvement, not a regression. It is written as `[0,1,2,3,4,5]` without spaces.
- Drag indices are read with `unsignedLongValue`: a negative number becomes huge and is then dropped as past the end, a fraction is cut. Any entry that is not a number rejects the whole drop. Order and duplicates are kept as sent. A `sourcePlaylist` that is not a number counts as missing, so the active playlist is used; a negative one is refused as nonexistent. An empty list is refused; SimPlaylist sends one on purpose for a bound panel whose playlist is not active.
- Durations cut fractions. Zero, negative, NaN and out-of-range give `--:--`.

**Stored settings** (`fb2k::configStore`)

- Queue Manager, prefix `foo_jl_queue_manager.`: integers `transparent_background` (1), `persist_queue` (1), `stop_after_queue` (0), `stop_after_queue_once` (0); string `saved_queue`. `visible_columns` and `column_widths_json` are defined and never read or written.
- `saved_queue` is `QMQ1`, then one line per entry: playlist or `-`, item, subsong, path, separated by tabs, with backslash, tab, CR and LF escaped. Unknown versions give an empty queue; a bad line is skipped alone.
- Playback Controls, prefix `foo_playback_controls.` (without `jl`), or `foo_playback_controls.<instance_id>.` when the layout gives an `instance_id`: strings `button_order`, `top_row_format`, `bottom_row_format`; integers `display_mode`, `volume_orientation`, `show_volume`, `show_track_info`.
- LAN Remote, prefix `foo_jl_remote.`: integers `enabled` (0), `port` (8890, outside 1024-65535 reads as 8890); string `token`.
- Error handling differs. Queue Manager's helper lets exceptions through, the other two return the default. Restore and save have their own `catch` for `std::exception`, except for the first read in restore (see the smaller points above).

**Frozen identifiers**

- Element GUIDs: Queue Manager `8A1B2C3D-4E5F-6A7B-8C9D-0E1F2A3B4C5D`, Playback Controls `A1B2C3D4-E5F6-7890-ABCD-EF1234567890`. Pages: Queue Manager `7F3A2B1C-4D5E-6F78-9ABC-DEF012345678`, LAN Remote `5E0C7A41-93B2-4D6F-A18E-27C45B903D16`. Menu command Stop After Queue `903EB73A-6263-4F77-B8F9-DADF8D5775F7`.
- The first three are hand-typed patterns, and the Playback Controls one is a common placeholder. They must stay on Mac. On Windows, where many authors' components share one player, I recommend new random GUIDs for these three from the first release.
- Layout names and aliases in both `ComponentInfo.h` files. Drag types `com.foobar2000.queue-manager.queue-item`, `com.foobar2000.simplaylist.rows` and `com.foobar2000.playbackcontrols.button`.
- Remote: all paths, parameters, the `X-Fb2k-Remote` header, the `#k=` fragment and the 22-character token (the page accepts exactly 22, the server 1 to 64). Item keys are FNV-1a over the path, a zero byte and the subsong as four little-endian bytes. The page's `localStorage` names.

**Order and timing**

- The queue has no insert or reorder call. A change in the middle flushes and re-adds everything, one callback per step. Entries whose playlist position no longer holds the same track go back by handle, so no track is lost.
- The suppression flag is checked inside the callback. Checking it in a deferred block never suppresses anything. The comment in `QueueCallbackManager.mm` 66-73 explains this; carry it over. It suppresses only the panel being rebuilt: other Queue Manager panels and Stop After Queue still receive every step, so do not make it global.
- `performSelector:afterDelay:` runs in the default run-loop mode, so a queue reload waits while a menu is open or a table drag is tracked. A Win32 timer does not wait. Decide this for Windows on purpose.
- Playing a row moves it to the front and calls "next", because starting a track directly empties the queue.
- Row texts are formatted when the list is reloaded and stay until the next queue change; edited tags do not show at once.
- The queue is saved only in `on_quit`, so a crash keeps the snapshot of the previous session.
- Restore never adds to a queue that already has entries. Turning persistence off clears the snapshot at quit. Stop After Queue's handles are released in `on_quit`.
- Stop After Queue remembers the only remaining entry before each change; an advance to an empty queue arms it with that track. It clears only a stop it set itself.
- Playback callbacks are deferred by one main-thread turn. The volume is read again 0.5 s after an output change, unless the player is closing.
- With custom volume, no path may set an absolute device volume: the panel shows steps and the remote answers 400 to `?db=`. A `?delta=` there is one step whatever its size, and 0 does nothing. `volumeDb` in the state is still sent but means nothing then.
- The panel mutes by setting -100 dB and remembers the old volume itself; the remote uses `volume_mute_toggle()`. The two do not know of each other. Mute with custom volume is read through `playback_control_v4` when it exists.
- Remote: outside addresses are dropped before a byte is read and checked again per request. Order of refusals is 403, 401, 404 or 405. A command answers with the new state. `play_item` answers 409 when the key differs or the playlist or item is gone, and never plays another track; `playlist_items` answers 404 for a missing playlist. A seek while stopped, or in a track that cannot seek, does nothing and still answers 200 with the state. The 15 s limit covers the whole connection, including the wait for the main thread and sending. A new pairing token reaches the server queue in order, without a restart. After quit starts, waiting requests get 503 and do not touch the player.
- `inet_pton` on this Mac accepts leading zeros as decimal (`010.0.0.1` is 10.0.0.1), rejects short forms and hex, and accepts `::ffff:1.2.3.4`. The replacement parser must give the same results, because this check is the security boundary. Compare the two in a Mac test over a large generated set. One difference is intended: `c_str()` ends at a zero byte, so today a `Host` value such as `10.0.0.1`, zero byte, any text passes. Header values are not checked for zero bytes; the new parser should look at the whole string and refuse it.

**Geometry:** the stacked view and the classic view are not flipped (origin at the bottom), `TrackInfoView` is. Everything is centred vertically except the stacked rows, where the track name is on top.

## Dependencies on other components

- **SimPlaylist** writes the `com.foobar2000.simplaylist.rows` payload (`SimPlaylistDropPayload.mm`), a keyed archive with `sourcePlaylist`, `indices`, `sourceRef` and `paths`. Queue Manager reads only the first two and trusts the playlist index. Its newer `sourceRef` and the shared entity list in `shared/jl_pasteboard.h` are not used here. Playlist Organizer has a third reader of the same payload.
- **TIDAL** drags plain text with `tidal://track/` links; importing them needs the TIDAL component's input.
- **JL Shell** passes `jl_host` and `jl_slot` and assumes a stacked width of 238 (`kStackedFixedWidth` here). `ShellHostParams.h` exists separately in Album Art, Playback Controls, Spectrogram, Spectrum and Waveform Seekbar.
- **Playlist Organizer** defines the folder names the remote's page reads.
- **`shared/`:** `UIStyles.h` (sizes are plain numbers inside a Cocoa header), `PreferencesCommon.h` (AppKit), `component_info.h` and `common_about.h` (plain apart from guarded parts), `version.h`. `JLPlayRouterCore.h` has its own plan for rebuilding the queue for Play Next, with the same rule for stale positions as `QueueOperations.cpp`. Queue Manager is not on it; one implementation is worth considering later.
- The queue is global. Any component that queues tracks changes Queue Manager's list and Stop After Queue's state.
- LAN Remote was contributed by Scannou; keep the About attribution and its LICENSE file.

## Facilities needed

From a common library:

1. **Settings access** over `configStore` with a component prefix, string, integer and boolean, plus a map-backed version for tests. One policy for exceptions; all three helpers here can go.
2. **JSON:** a small writer (strings with escaping, integers, booleans, null, two-decimal numbers) and a parser for the button order. A full parser is not required by this slice.
3. **UTF-8:** validation, and conversion to UTF-16 at the Win32 boundary.
4. **String helpers:** ASCII lower case and compare, trim (space and tab; Unicode white space for the link lines), split on a character, decimal parse and `%.1f`/`%.2f` output without locale.
5. **Main-thread call and cancellable delay:** `fb2k::inMainThread` exists and keeps order. A delay (50 ms, 0.5 s) needs a platform timer behind a common interface.
6. **Listener list** with removal tokens, to replace the weak array, the single active controller and `NSNotificationCenter`.
7. **Menu rows** (title, command, checked, enabled, indent, separator, submenu) with an AppKit and a Win32 builder. The shell's map asks for the same.
8. **Rectangles and points** as plain structs.
9. **IP address parser** for IPv4 and IPv6. Only the remote needs it.
10. **Secure random bytes** as a platform function. The SDK's `genrand_service` is a general generator and must not be used for the pairing token.
11. **QR encoder**, byte mode, correction level M. Core Image has no Windows counterpart that I know of. A small library compiled on both would also remove the Core Image use. Adding a dependency and its licence is the user's decision.
12. **Drag contract** between components that does not use Apple's archive format. The payload could be the entity list from `jl_pasteboard.h`, written as JSON.
13. **Icon names** mapped by each platform to SF Symbols or a Windows icon font.
14. **Shell slot contract** in one plain shared header.
15. **HTTP listener and connection interface** (accept, read, send, close, deadline), for the remote only. An HTTP client is not needed.
16. **Network interface list:** address, up, loopback, and preferred, normal or unreachable. Remote only.
17. **Embedded resource access:** bundle file on Mac, resource on Windows, for the web page.
18. **Component identity header:** name, version, layout names, About text per platform. `component_info.h` and `common_about.h` are nearly there.
19. **Style numbers and colour roles** without Cocoa: row and header height, paddings, font sizes, and roles such as text, secondary, selected and accent. Today they are inside `UIStyles.h`.
20. **Scope guard** for the "rebuilding" flag, and one place for "the player is closing" (`core_api::is_shutting_down`, the remote's own atomic flag).
21. **Title-format helper:** compile once, format a handle, a playlist item or the playing track, with a fallback for invalid UTF-8. All three components have their own.

The remote's percent-decoding, base64url, FNV-1a, hexadecimal key and constant-time comparison are already plain C++ and can move to the common library if another component needs them.

## What the Windows version must supply natively

**All three**

- Component file names end in `.dll`; `VALIDATE_COMPONENT_FILENAME` is empty on Mac and active on Windows, so a `.component` name left in the source fails only there.
- `#import` in shared files must become `#include`: in Microsoft's compiler it imports type libraries.
- The SDK brings in `windows.h`: define `NOMINMAX`, or `std::min` and `std::max` in shared code break. `unsigned long` is 32-bit there, so `%lu` casts and `unsignedLongValue` equivalents must use `size_t` or 64-bit types.
- Source files contain `…`, `—`, `⋮` and `»`; compile with `/utf-8`.
- About texts without "macOS", layout elements and "this Mac".
- Preferences as `preferences_page_v3` with Apply, Reset and dark mode. The Mac pages write at once. The remote's "New pairing code" stays an immediate action.

**Queue Manager**

- `ui_element` with a list control: columns with resizing, multiple selection, dark mode and player colours and fonts, header, status line, empty state. The SDK's libPPUI list control is a candidate; it was not evaluated here.
- Keys: Delete and Backspace remove, Enter plays. Double-click plays. Context menu as on Mac.
- OLE drag source and target. For files, the SDK's `process_dropped_files_async` could do what the Mac version does not do yet; that would be a new feature, so ask first.
- The glass background has no counterpart. Leave the setting out.
- Column widths belong in the element's own configuration.
- Check whether foobar2000 v2 on Windows already restores the queue. The restore code is safe either way, because it stops when the queue is not empty, but the setting's text would be wrong.

**Playback Controls**

- `ui_element` drawing with Direct2D or native buttons, slider with keyboard use, hover, tooltips, accessibility names, high contrast.
- Per-panel settings: Windows elements have no `instance_id`. Keep order, mode and formats in `ui_element_config`; the `configStore` keys can serve as defaults.
- Edit mode: capture and drop indicator inside one window; OLE drag is not needed.
- The stacked layout only matters once a Windows shell exists and can pass the slot.
- foobar2000 for Windows has its own playback toolbars. Whether this component is worth an early Windows release is a product question.

**LAN Remote**

- Winsock listener on IPv4 and IPv6 with one worker thread or overlapped I/O behind the same `HttpListener` interface as on Mac. Network.framework can stay on Mac; the protocol logic is common either way.
- Use `SO_EXCLUSIVEADDRUSE`. `SO_REUSEADDR` on Windows lets another program take the port. Report both "in use" and "access denied"; ranges can be reserved by the system.
- On quit, close the listener and connections before waiting for the thread, and never wait for a request that is itself waiting for the main thread. That would deadlock.
- Addresses from `GetAdaptersAddresses`: prefer Wi-Fi and Ethernet that are up and have a gateway; leave out virtual adapters such as Hyper-V, WSL and VPN. The name rules from Mac do not apply.
- Windows Firewall asks on first use, and a phone cannot connect until it is allowed. The Preferences page needs a line about it, and a "Public" network profile may block it.
- `BCryptGenRandom` for the token, the page as a resource, the QR bitmap drawn with whole-number scaling.
- Test that `.local` names resolve to the PC from Android and iPhone; the links use addresses, so this is not blocking.

## Suggested order

Each step ends with `./Scripts/run_tests.sh` and a build of the Mac component. Where no test exists, write it first against today's behaviour. Steps 1 to 9 need no Windows decision.

1. **Baseline.** Compile the plain files and their tests as C++20 with both toolchains: Queue Manager's four core pairs, `StepVolume.h`, `HttpRequest`. Add a check that core files include only the standard library. Let Queue Manager's test script discover tests like the other two.
2. **Remote, core gaps.** Address parser instead of `inet_pton`, with a comparison test on Mac. Random bytes passed into `generateToken`. Locale-free number parsing. Then all of its core is portable.
3. **Remote, JSON.** Plain structs and a writer. Record today's responses as fixtures and compare parsed values. `PlayerBridge.mm` becomes `.cpp`.
4. **Remote, server.** `ConnectionSession`, status, links and the Preferences model, each with tests: split reads, early close, refusal order, link order, port in use. `RemoteServer.mm` keeps only the listener and the interface list. Check pairing, playback and quit with a phone.
5. **Queue Manager, SDK layer.** Move `QueueOperations` and `ConfigHelper` out of Core. Rename `StopAfterQueue.mm` and `QueueCallback.mm` to `.cpp`. No logic changes, so do it alone.
6. **Queue Manager, updates.** Listener list and coalescer. Test bursts, a change during a rebuild, and removal while a reload waits.
7. **Queue Manager, drops, rows and menus.** `QueueDropRequest` as a struct with the archive reader in mac/; drop kinds, link parsing, column styles, menu rows; then the drop actions in fb2k.
8. **Playback Controls, models.** Split the settings header; `VolumeModel`, `ButtonOrder`, `ControlsState`, menu. Write tests for defects 1, 2 and 5 as they are now, then ask whether to fix them. Move commands and callbacks to fb2k with a listener list, which also answers defect 4.
9. **Playback Controls, layout.** `StackedLayout` first: it is fixed arithmetic, and the Mac view can set these frames itself instead of using constraints. Compare frames at widths from 238 to 1000 before switching. For the classic layout, record what `NSStackView` does, including widths too small or too large for compact mode, where the fixed widths cannot fill the panel. If the Mac view then keeps `NSStackView`, the frame function serves only Windows; that is an exception to "one implementation" and needs the user's agreement.
10. **Drag format and shell slot** in `shared/`, together with SimPlaylist, Playlist Organizer, TIDAL and the shell.
11. **Windows:** LAN Remote first (no panel, no drag, no dependency on other components), then Queue Manager, then Playback Controls.

## Risks

- The remote's address check is the only thing that keeps the server local. A parser that differs in one form opens it. Hence the comparison test, and no other change in the same commit.
- Queue rebuilds are not atomic. A failure in the middle loses entries on both platforms. Keep the order of operations and the exception guard exactly.
- Nothing in the user interface code is tested, and the classic layout depends on `NSStackView` behaviour that was not measured.
- Stop After Queue compares handle addresses. That is valid only while the handles are kept alive; do not store raw pointers in core longer than today.
- Firewall prompts and virtual adapters will be the most common support questions for the remote on Windows. Test on a real network, not only in a virtual machine.
