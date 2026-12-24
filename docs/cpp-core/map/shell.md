# JL Shell: extraction map

Slice: `extensions/foo_jl_shell_mac` at `492ccaa1` (`dev/cpp-core`). Paths in the tables are relative to its `src/`. All source files were read. Nothing was compiled for this map; "plain C++" means no platform or SDK include and no compiler extension was seen in the file.

Classes: **P** already plain C++, **M** mechanical conversion, **S** split needed, **F** SDK layer usable on both platforms, **N** native only.

## Result in short

- The shell already has a real core: 15 files, 2,520 lines of plain C++ with about 1,290 `CHECK` lines in 8 suites. They hold the plan, the settings schema, layout-line parsing, sizes, the look and page rules.
- About 1,780 more lines of rules sit in the UI layer. The largest groups are the controller (top row, side widths, controls' column, menus, apply order), Preferences, the fold state machine and the page switcher.
- About 480 lines become the SDK layer: settings store, active-playlist callback, output and DSP lists, the quit flag, quit and playback callbacks.
- **A gap extraction does not fill:** on Mac, `NSSplitViewController` and Auto Layout compute the final frames of columns, panels and dividers. The core only has the numbers they use. Windows needs a frame solver that does not exist in this repository (see "What the Windows version must supply").
- **A gap in the host:** Mac elements are found by layout name (`ui_element_mac::match_name`) and take a parameter dictionary. The Windows `ui_element` has neither. This needs a decision for the whole suite before a Windows shell can host anything.

Line estimates, in today's lines (11,294 non-test lines under `src/`):

| Layer | Today | After extraction |
|---|---:|---:|
| core | 2,520 | about 4,300 |
| fb2k | 0 (all in `.mm` or behind Foundation) | about 480 |
| platform (AppKit) | 8,774 | about 6,520 |

## Files

Target folders `core/`, `fb2k/` and `mac/` are layer names; the common layout is decided for the whole suite. "Tests" names suites in `Tests/`.

### Core

| File | Lines | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|
| Core/ChromeLedger.h | 97 | P | core/ChromeLedger.h | Nothing. Mac use only unless Windows gets Compact. | ChromeLedgerTests |
| Core/FrameStats.h | 49 | P | core/FrameStats.h | Nothing | FrameStatsTests |
| Core/FrameStats.cpp | 41 | P | core/FrameStats.cpp | Nothing | FrameStatsTests |
| Core/ShellGeometry.h | 372 | P | core/ShellGeometry.h | Nothing to compile. `holding` and `kOverflowPin*` are `NSLayoutPriority` values: move them to mac/ or name them as shrink order once a solver exists. | ShellGeometryTests |
| Core/ShellGeometry.cpp | 331 | P | core/ShellGeometry.cpp | Nothing. `hasBand` is private (line 66) and duplicated by the controller's `JLShellHasTopBand`; export it. | ShellGeometryTests |
| Core/ShellLayoutParams.h | 52 | P | core/ShellLayoutParams.h | Nothing | ShellLayoutParamsTests |
| Core/ShellLayoutParams.cpp | 96 | P | core/ShellLayoutParams.cpp | Nothing | ShellLayoutParamsTests |
| Core/ShellLook.h | 82 | P | core/ShellLook.h | Nothing. System facts are already parameters. | ShellLookTests |
| Core/ShellLook.cpp | 58 | P | core/ShellLook.cpp | Nothing | ShellLookTests |
| Core/ShellPages.h | 120 | P | core/ShellPages.h | Nothing. Repeats two key names of `shared/JLPlayRouterCore.h` (92, 93). | ShellPagesTests |
| Core/ShellPages.cpp | 129 | P | core/ShellPages.cpp | Nothing | ShellPagesTests |
| Core/ShellPlan.h | 185 | P | core/ShellPlan.h | Nothing. `resolves` and `identity` are already callbacks. | ShellPlanTests |
| Core/ShellPlan.cpp | 331 | P | core/ShellPlan.cpp | Nothing | ShellPlanTests |
| Core/ShellSettings.h | 205 | P | core/ShellSettings.h | Nothing | ShellSettingsTests |
| Core/ShellSettings.cpp | 372 | P | core/ShellSettings.cpp | Nothing. Private list splitting is repeated in ShellLayoutParams.cpp and ShellPages.cpp. | ShellSettingsTests |

### Integration and top level

| File | Lines | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|
| Integration/ActivePlaylistWatch.h | 40 | S | fb2k/ActivePlaylistWatch.h + mac/ | Objective-C follower protocol. Becomes a C++ interface or `std::function` with a token; the controller adapts. | None |
| Integration/ActivePlaylistWatch.mm | 164 | S | fb2k/ActivePlaylistWatch.cpp (about 95), core/DeferredActivation (about 25) | Callback class, `guidBytes`, `guidAt`, `activeGuid`, `passOn`: SDK only, but they call `JLShellIsQuitting` (JLShellWindowChrome.mm) and `JLShellLog` (JLShellHost.mm), which must move to fb2k first. The pending/first "before" rule in `activated` and `mouseUpCheck`: pure. Native: `NSEvent.pressedMouseButtons`, `NSTimer` in common modes, `NSHashTable`. | Its decisions only: ShellPagesTests |
| Integration/ComponentInfo.h | 22 | P | core/ComponentInfo.h | Nothing. `shared/component_info.h` guards its Foundation part with `__OBJC__`. The parameters and layout name text is Mac-specific for users. | None |
| Integration/Main.mm | 88 | S | fb2k/ShellService.cpp (about 30), mac/Main.mm | GUID definitions, About and `initquit` are SDK only. `ui_element_mac`, `wrapNSObject` and the parameter dictionary are Mac only. | None |
| Integration/ShellConfig.h | 64 | F | fb2k/ShellConfig.h (about 52) | Two notification names under `__OBJC__`; they stay in mac/. | Parsing only: ShellSettingsTests |
| Integration/ShellConfig.mm | 108 | F | fb2k/ShellConfig.cpp (about 104) | Only `postSettingsChanged` uses Foundation. Replace it with an observer list or let the platform supply the post function. | None |
| Integration/ShellGuids.h | 18 | F | fb2k/ShellGuids.h | Includes the SDK header directly, not `fb2k_sdk.h`, so it gets the `cfg_var` macro only from the PCH. Include `fb2k_sdk.h`. The GUID definitions are in Main.mm. | None |
| Prefix.pch | 29 | N | mac/Prefix.pch | Mac precompiled header; Windows has its own (WTL/ATL). Shared files must not depend on it. Today JLShellOutputButton.mm and JLShellPages.mm use SDK types with no SDK include at all, so code moved out of them needs its own. | None |
| fb2k_sdk.h | 16 | F | fb2k/fb2k_sdk.h | `FOOBAR2000_HAVE_CFG_VAR_LEGACY` must be defined the same way in the CMake build, or dropped if unused. The shell has no `cfg_var`. | None |

### UI headers

All are Objective-C class interfaces, so the headers stay native. Where the `.mm` is class S, the header shrinks a little and forwards to the core type.

| File | Lines | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|
| UI/JLShellColumn.h | 95 | N | mac/ | View controller interface | None |
| UI/JLShellController.h | 78 | N | mac/ | View controller interface. Its comment documents the layout-line defaults; keep it with the core parser too. | None |
| UI/JLShellFold.h | 143 | N | mac/ | View controller interface and optional subclass hooks | None |
| UI/JLShellFrameMeter.h | 36 | N | mac/ | `NSView` owner | None |
| UI/JLShellGapSplitView.h | 41 | N | mac/ | `NSSplitView` subclass | None |
| UI/JLShellHost.h | 65 | N | mac/ | `NSViewController`, `NSDictionary`, Auto Layout helpers | None |
| UI/JLShellMenu.h | 33 | N | mac/ | Responder chain lookup | None |
| UI/JLShellOutputButton.h | 38 | N | mac/ | `NSButton` subclass | None |
| UI/JLShellPages.h | 145 | N | mac/ | View controller interface. `JLShellPageTitles` moves out with its table. | None |
| UI/JLShellPane.h | 55 | N | mac/ | View controller interface | None |
| UI/JLShellPanel.h | 84 | N | mac/ | `NSView` classes | None |
| UI/JLShellPreferences.h | 21 | N | mac/ | View controller interface | None |
| UI/JLShellSide.h | 83 | N | mac/ | View controller interface | None |
| UI/JLShellSlot.h | 59 | N | mac/ | Hosts an `NSViewController`, pins by constraints | None |
| UI/JLShellTheme.h | 49 | N | mac/ | `NSColor`, `NSImage` | None |
| UI/JLShellTransport.h | 106 | N | mac/ | View controller, layout guide | None |
| UI/JLShellWindowChrome.h | 102 | N | mac/ | `NSWindow`, title bar, toolbar | None |

### UI implementations

"Moves" gives approximate lines that leave the file. Function names are in the next section.

| File | Lines | Class | Target | What blocks it | Existing tests |
|---|---:|---|---|---|---|
| UI/JLShellColumn.mm | 244 | S, moves about 60 | core/PaneFoldPolicy, core/PaneContents | `NSArray` lists; settings read inside the rules; overlay is a child controller | Fold rules only: ShellPagesTests |
| UI/JLShellController.mm | 1986 | S, moves about 650 core + 45 fb2k | core/TopRowLayout, core/BandPlan, core/SideWidths, core/ControlsColumn, core/ApplySteps, core/ShellMenus, core/ShellLogText; fb2k/PlaybackState | Decisions interleaved with split items, animations, constraints and run-loop turns | Inputs only: ShellPlanTests, ShellGeometryTests |
| UI/JLShellFold.mm | 602 | S, moves about 190 | core/FoldState | State flags mixed with `NSSplitViewItem` calls, animation completion and settings I/O | Numbers only: ShellGeometryTests |
| UI/JLShellFrameMeter.mm | 113 | S, moves about 35 | core/FrameStats (session class) | `CACurrentMediaTime`, display link; pass time in | Summary only: FrameStatsTests |
| UI/JLShellGapSplitView.mm | 65 | N | mac/ | Works around `NSSplitViewController` behaviour. One rule is worth stating in the solver: a divider is hidden when an item beside it is collapsed. | None |
| UI/JLShellHost.mm | 233 | S, moves about 40 core + 5 fb2k | core/ElementNames (probe list, "not installed" texts), fb2k/ShellLog (console line) | `ui_element_mac` enumeration, Objective-C exceptions, `NSFileHandle` and `NSDateFormatter` | None |
| UI/JLShellMenu.mm | 24 | N | mac/ | Walks the responder chain | None |
| UI/JLShellOutputButton.mm | 299 | S, moves about 90 fb2k + 30 core | fb2k/OutputDspMenu (lists, choose, callbacks), core menu rows | `NSMenuItem.representedObject` holds the GUID pair; button drawing is native | None |
| UI/JLShellPages.mm | 669 | S, moves about 190 core + 5 fb2k | core/PageSwitcher, core/PageTitles, core/PageHeaderLayout | Selection, lazy loading and overlay rules expressed as `hidden` flags; text widths from AppKit; `getrusage` | None |
| UI/JLShellPane.mm | 199 | S, moves about 35 | core/PaneContents | `rebuildPanels` mixes reuse/park/remove with view calls | Frames: ShellGeometryTests |
| UI/JLShellPanel.mm | 409 | S, moves about 85 | core/OutlinePath | `CGPath` and `CGFloat`; emit segments into a plain list instead | Outline vertices: ShellGeometryTests |
| UI/JLShellPreferences.mm | 798 | S, moves about 280 | core/PrefsModel | Choice tables hold `NSString`; state is read from controls. The page's registration (782-798, parent `guid_display`) stays per platform: on Mac `preferences_page::instantiate()` returns a wrapped view controller; that method is declared for Apple only, and Windows uses `preferences_page_v3`. | Stored values and row swap: ShellSettingsTests |
| UI/JLShellSide.mm | 173 | S, moves about 35 | core/DrawerModel | `NSArray`, toggle symbol names are SF Symbols | `drawerTitle`, `joinedTitles`: ShellSettingsTests |
| UI/JLShellSlot.mm | 132 | N | mac/ | Constraint pinning and child controllers. The `jl_host`/`jl_slot` contract it sends belongs in a shared header. | None |
| UI/JLShellTheme.mm | 125 | S, moves about 40 | core/ShellPalette | Tokens are `NSColor` providers; hex and alpha values are plain numbers | None |
| UI/JLShellTransport.mm | 479 | S, moves about 60 | core/BandModel | Glass and vibrancy views, constraints | Slot frames: ShellGeometryTests |
| UI/JLShellWindowChrome.mm | 442 | S, moves about 20 fb2k | fb2k/QuitState | The process-wide quit flag (`g_quitting`, `JLShellIsQuitting` 19-25) and the start of `JLShellBeginQuit` 438 live here, though every service callback in the shell depends on them. Move them, with the toolbar restore as a platform hook. The rest is `NSWindow` style mask, `NSToolbar` autosave, KVO, full screen: the request rules are already in ChromeLedger and nothing else has a Windows counterpart. | Rules only: ChromeLedgerTests |

Scripts are not component source, but the move touches them: `Scripts/generate_xcode_project.rb` globs only `src/Core`, `src/UI` and `src/Integration` (lines 77 to 79), and `Scripts/run_tests.sh` links every `src/Core/*.cpp` into each test. Both need the new folders if files leave `src/Core`.

## Portable logic inside the UI layer

Line numbers are those of `492ccaa1`.

### JLShellController.mm

| What | Where | Goes to |
|---|---|---|
| Compact top row: which columns are visible, first and last, strip or headers, button place, notches, content corners, header reserves, the last windowed measurements | `updateTopRowChromeFor:` 1314-1465, `compactStripFor:` 1261, `columnHeightFor:` 1271 | `TopRowLayout computeTopRow(plan, facts)`: one result struct the controller applies. About 130 lines. Mac use only for now, but it is the least readable method in the component and has no test. |
| Side widths: remembered or initial, minimum while holding the controls, when to retry, when a drag settles them, what a save skips | `rememberedWidthForInspector:` 1631, `saveWidths` 1668-1689, `splitDidResize:` 1691-1727, `applyInitialWidths` 1834-1858 | `SideWidths` state class with "resized", "dragged" and "window ready" inputs. About 75 lines. |
| Controls in a column: capture the width before, raise the minimum, give the width back unless dragged wider | `controlsMinimumForInspector:` 885, `applyControlsSideMetrics:` 903, `refreshControlsSide` 934, `releaseControlsSide:` 959, `detachControlsFor:` 983 | `ControlsColumn` state class. About 80 lines. |
| Apply order | `applySettings` 1038-1110, `applyBandsAndControls:` 1004, `applyTabsPlan:` 1116 | `std::vector<ApplyStep> applySteps(built, target, changes)`. About 60 lines. The order is a tested-by-hand contract today. |
| Bands: which band stays, which is torn down, which is created, and in that order; the regions on an edge | `buildBandsForPlan:` 757-800, `JLShellControlsOnEdge`, `JLShellSeekbarOnEdge` 188-194, `holdsControls:` in Transport | `BandPlan reconcileBands(existing, plan)`, about 25 lines. The constraints stay native. |
| Which folds to fit before the column height changes, and with which footer | `applyBandsAndControls:` 1004-1021, `fitFoldsForPlan:` 1288, `playbackChanged:` 1279 | Part of `applySteps`; the fold about to receive the footer is skipped, because `setFooterBand:column:` fits it |
| Side show/hide/replace decisions | `applySide:` 1506, `setSideItem:` 1574 | Decision part only, about 20 lines |
| Settings used in tabs mode | `settingsForPlan` 550 | `settingsForMode`, about 8 lines |
| Menus: groups, separators, titles, checked and disabled items, "Show"/"Hide" | `paneToggleItem`, `paneModeItemsIndented:` 1875-1911, `paneMenu` 1914, `choosePaneMode:` 1927, `shellMenu` 1937-1980 | `std::vector<MenuRow>` with command ids. About 85 lines. |
| Browser page: whether to follow the active playlist, the Cmd+Shift+F answer, facts for a switch | `syncActivePlaylistFollowing` 1738, `browserPageRequested:` 1749, `activePlaylistChangedToBrowser:` 1772 | Extend ShellPages. About 30 lines. |
| Log and state texts | 134-220, `logStart` 558, `paneModeText` 1135, `paneStateText` 1142, `JLShellNotchText` 1237 | `ShellLogText`. About 130 lines, low value but easy; both platforms' logs then read the same. |
| Playback stopped state, open Preferences | 40-79, first part of `JLShellShowPreferences` 221 | fb2k, about 45 lines. Bringing the Preferences window forward by its title is native. |

### JLShellFold.mm

`FoldState` takes: open flag, prepared, first collapse, lowered minimums and their restore, the toggle counter that ignores a late animation completion, known height, and the "flip remembers or not" rule. Sources: `prepareFold` 268-301, `setOpen:reason:` 306-321, `flipRemembering:` 322-395, `setOpenMinimumsForHeight:` and `fitOpenFoldToColumn:footer:`, `foldDidEnd:` 514, `splitDidResize:` 563-591, `saveFoldHeight`. Drag detection becomes an input. The collapse behaviours, `unfoldAt:` and `fitFoldedAt:` work around AppKit growing the window and stay native.

### JLShellPages.mm

- Titles: `JLShellPageTitle` table and `JLShellPageTitles`, 30-65. The element's own name comes in as a callback.
- `PageSwitcher`: selected index, loaded set, active flag, overlay wanted/pinned, which page is visible, which segment is lit, what a click remembers. Sources: `initialSelection`, `loadPageAtIndex:`, `setActive:`, `overlayCovers`, `applyOverlayShown` 561, `syncSegment` 578, `switchPage:`, `showPageAtIndex:`, `selectPage:` 610.
- `PageHeaderLayout`: header shown or not (`syncHeader`), `accessoryInset`, `updateHeaderRoom`, the label and icon rectangles in `drawRect:` 72-101, the single-panel title and icon rule in `viewDidLoad`, and the "icons fit" test in `viewDidLayout` 416-433 (text widths are inputs). Icons become names such as `Playlist`, `Person`, `Info`; each platform maps them.
- CPU sampling arithmetic (`sampleCPU` 638). `getrusage` stays native.

### JLShellPreferences.mm

- Choice tables with titles and help: 53-123. Texts that name macOS features need a Windows variant.
- `PrefsModel` from settings and `resolves`: control states, titles with " (not installed)", enabled rules, notes. Sources: `loadSettings` 473-535, `updateChoicePopup:` 536, `updateDrawerRows` 552, `updateForPreset:`, `updateStyleHelper` 593, `updateGlassRowForLook:`.
- Edits as pure functions returning the keys to write: `controlsPlaceChanged:`, `storeChoiceOf:`, `visChanged:`, `drawerChanged:` 711, `styleChanged:`, `glassChanged:`, `cornersChanged:`, `titlebarChanged:` 759. "Picking the value in effect writes nothing" is a rule in some of them and not in others; keep each as it is.
- Frames, text measuring and baselines stay native.

### Smaller files

- **Pane:** `rebuildPanels` 128-170 becomes `reconcile(existing, elements, keep)` returning reuse, unpark, create, park and remove lists in order.
- **Column:** `foldFollowsPage`, `followPage:`, `rememberPageFoldWithShared:` 146, the change test in `setPaneElements:` 164, and `hasPane`. The caller must read `pane_open` before the toggle writes it.
- **Side:** `refreshDrawerChrome` 141 (joined titles, library or mixed icon, tips), when the selected tab may be created (`foldWillOpen`, `setSideShown:`), what a new tab list does (`setDrawerElements:` 117).
- **Panel:** `JLShellCreateOutlinePath` 127-194 with the continuous-corner constants above it becomes a list of move, line, cubic and arc segments. `ID2D1GeometrySink` can take the same list. Glass tint stops go to the palette.
- **Transport:** idle label geometry in `drawRect:` 82-103, the idle rule in `setIdleWaveform:`, `bandHeightNow`, the strip rule, `edgeName`, `JLShellBandStyleText`, `holdsControls:`.
- **Host and Slot:** the lookup rules (see "Finding elements" under Behaviour) and the placeholder and log texts in `viewDidLoad` of JLShellSlot.mm 104-122. Few lines; keep them in one place when the Windows lookup is written.
- **Output button:** choosing a preset checks the index against the current count first; an unnamed device or preset is shown as "?"; an empty or failed list shows a disabled "Not available".
- **Theme:** canvas `0x191B20` and `0xE2E4E9`, panel alpha 0.62 and 0.40, hairline alphas by dark, contrast and Clear; button well alphas in `JLShellDrawButtonWell` 77-85; the fit-and-centre rectangle in `JLShellDrawSymbol`. The palette also needs the header sheen alphas from JLShellPages.mm 79 (0.095 Glass, 0.042 Refined) and the three tint stops from JLShellPanel.mm 31-35.
- **Frame meter:** the activity rule in `tick:` (count an interval only when a resize step fell inside it), the 0.35 s end and the 3-frame minimum.

## Behaviour that must not change

**Strings**

- No code indexes characters, so UTF-16 against UTF-8 positions is not an issue. Names pass through as UTF-8 bytes.
- Element names compare exactly and by code unit: `isEqualToString:` does not normalize, and neither does `std::string ==`. Do not add NFC or case folding.
- `trimmed` removes space and tab only. `equalsIgnoringCase` is ASCII only, used for `none`, `tabs`. Stored enum values are trimmed and then case-sensitive.
- Text that is not valid UTF-8 becomes `nil` in `NSString` and then empty or "not resolved" (`JLShellString`, `JLShellResolver`). A plain `std::string` path would pass the bytes on. Reject invalid UTF-8 at the boundary to match, or accept the difference on purpose.
- `titles=none` means built-in labels in window mode; in tabs mode "none" is a label.
- Layout parameters: a key or value that is not a string is skipped, not converted. A number is not a value.
- An empty value means "none" in window mode and "not given" in tabs mode. Empty titles keep their position.
- Collation is used in diagnostics only: `localizedCaseInsensitiveCompare:` in the census and `compare:` for received parameters. A byte sort is enough there, at the cost of a different log order. No user-visible list is sorted.
- No JSON and no `NSNumber` parsing. Numbers reach texts through `%.0f`; keep `printf` semantics if the texts move.

**Stored settings** (`fb2k::configStore`, prefix `foo_jl_shell.`)

- Integers: `show_sidebar`, `show_inspector`, `full_bleed`, `sidebar_width`, `inspector_width`, `pane_open`, `pane_height`, `sidebar_drawer_open`, `sidebar_drawer_height`, `inspector_drawer_open`, `inspector_drawer_height`.
- Strings: `layout_preset`, `titlebar`, `appearance`, `vis_elements`, `sidebar_drawer`, `inspector_drawer`, `pane_mode`, `corner_radius`, `glass`, `sidebar_element`, `playlist_element`, `controls_place`, `pane_open_pages`, `sidebar_drawer_tab`, `inspector_drawer_tab`.
- Keep the type of each key. An absent integer is detected by asking with `INT64_MIN`, an absent string by a null default.
- `appearance=solid` is shown as "Refined". The stored name stays.
- `titlebar` wins over `full_bleed`; Preferences writes both so an older build still reads something close.
- Defaults differ by type: `ShellSettings` starts at Refined (`Look::Solid`) and Full-bleed, a bare `ShellPlan` or `EffectiveLook` at Glass and Standard. Tabs mode uses the plan's own defaults. Do not unify them.
- An empty or unknown-only list reads as the default; only `none` means empty. `vis_elements` is put in candidate order; drawer lists keep the stored order, without duplicates, at most 3.
- Store errors never escape: a failed read is the default, a failed write is dropped.
- Picking the value in effect writes and posts nothing for `controls_place`, `sidebar_element`, `playlist_element`, the drawers and `titlebar` (Compact chosen again posts its own message instead). `layout_preset`, the two side checkboxes, `vis_elements`, `appearance`, `glass`, `corner_radius` and a pane mode from a menu always write and post. A chosen pane mode also opens the pane after the apply.
- Width and height 0 or less mean "initial" and "half the column". Values are rounded with `llround`.
- `pane_open_pages` is `name=0|1` in byte order of the names (`std::map`).
- Suite keys are read only: `jl.browsing.enabled` (on only at exactly 1) and `jl.browsing.owner.browser` (36-character GUID text; the null GUID is none).
- State keys post no change message; settings do.

**Frozen identifiers:** element GUID `F98B565F-C40A-4B98-9EA8-49D1DF21EE65`, Preferences GUID `8127E20B-9CD2-4762-B9E3-0974AF3208F4`, layout name `jl_shell` and its aliases, `jl_host=shell`, and slot names `bar`, `top`, `pane`, `page`, `sidebar`, `inspector`, `drawer`.

**Finding elements**

- The first element in enumeration order that answers to a name wins. `JLShellElementResolves` and `JLShellElementIdentity` skip the shell itself and go on; `JLShellInstantiateElement` stops there with "the shell cannot host itself".
- One-of-each is compared by element GUID, so aliases count as the same element.
- Instantiation and the first view load run inside one exception guard (C++ `std::exception` and Objective-C); a failure becomes a placeholder, never a crash.

**Pages and folds**

- Only a click on the switcher is remembered (`*_drawer_tab`). Selecting from code (Browser page, active playlist) is not.
- A page change that opens or folds the pane writes nothing. A toggle writes `pane_open` and, in a layout with a Browser page and no overlay, `pane_open_pages`, using the `pane_open` value from before the toggle.
- Clicking a page under the overlay folds the pane first, then selects the page, even if it was already selected.

**Order and lifetime**

- Opening a fold, showing a side or moving a band never changes the window's size. Minimums are lowered before the change, not after.
- One instance of each element. The old element leaves the window before its replacement is created; Playback Controls never exists twice.
- A hidden side's elements are not created until its first show. Drawer tabs are created only when the drawer is open, the tab is selected and the side is shown. Content pages and the pane's visualisers are created up front.
- Hidden elements stay in the window so they keep their streams.
- Settings changes are applied once per run-loop turn. Several steps wait one turn so a split is not resized from its own layout. `fb2k::inMainThread` also queues, but its order against window messages differs from `dispatch_async`; check each case.
- After quit begins, no service lookups; callbacks are dropped in `on_quit`. Order there: set the flag, show the toolbars Compact hid (before foobar2000 saves its window state), post the quit message, then release the playlist callback.
- Playback, DSP and output callbacks only queue a main-thread turn; the state is read there, after the callback returned. Stops for "starting another" and "shutting down" are ignored. If playback cannot be asked, it counts as playing, so the waveform stays.
- The Browser page request is answered synchronously and only by the shell in the window it names: SimPlaylist looks for the field again on the next run-loop turn (`shared/jl_search_page.h`). A queued replacement would arrive too late.
- Queued blocks hold the controller weakly and check again when they run. Plain C++ callbacks need a lifetime token for the same effect.
- An active-playlist change under a held mouse button waits for release and applies only if it still holds; the first "before" is kept.
- Widths and heights are saved 0.3 s after the last drag step, and only for a real divider drag: left button down, this app active, no window resize in progress. The save timer runs in the default run-loop mode, so it does not fire while the drag is still held; the 0.05 s mouse-up poll runs in common modes, so it does. `WM_TIMER` makes no such difference: on Windows the save must wait for the end of capture explicitly.
- A side at the minimum the controls gave it does not save its width.

**Geometry:** `bandSlots` and `columnFooterSlot` measure y from the bottom; notches, outlines and glass parts from the top. The slot padding is equal above and below, so only a band with a strip shows an error if this is confused. Frames are in points and are rounded to device pixels at the end (`NSAlignAllEdgesNearest`), outside the core.

## Dependencies on other components

- **`shared/`:** `component_info.h`, `common_about.h`, `version.h` (plain, apart from guarded parts), `jl_search_page.h` (constant is plain; the message is an `NSNotification`), `PreferencesCommon.h` (AppKit).
- **Hosted by name:** `simplaylist`, `jl_search`, `jl_fileinfo`, `plorg`, `albumart_ext`, `biography`, `playback_controls`, `waveform-seekbar`, `spectrum`, `vectorscope`, `spectrogram`, `queue_manager`, `lastfm_scrobbler`, `tidal-browser`, `cloud_browser`; foobar2000's `playlist`, `playlist-picker`, `albumlist`. No link dependency; an absent default is left out. The Windows shell is only useful once several of these exist there.
- **The slot contract is parsed separately** by Album Art, Playback Controls, Spectrogram, Spectrum and Waveform Seekbar (each has its own `src/Core/ShellHostParams.h`) and by SimPlaylist (`PanelHostParams`, `SearchHostParams`). The shell sends literals from `JLShellSlot.mm`. One plain header in `shared/` with the slot names and parser would replace these; that is a cross-component change, not part of this slice.
- **SimPlaylist** writes the `jl.browsing.*` keys, posts the Browser page request and offers the shell trial. `ShellTrial.h` repeats the shell's layout names.
- **Playback Controls:** `kControlsFixedWidth` 238 copies its stacked row width. If its Windows layout differs, this number must follow.

## Facilities needed

From a common library, on both platforms unless noted:

1. String helpers: ASCII trim, ASCII case-insensitive compare, split on a character, UTF-8 validation. UTF-8 to UTF-16 at the Win32 boundary.
2. A settings store interface over `configStore` with "absent" for integers and strings, so rules that read state (page folds, fold height) can be tested with a map.
3. An observer list with tokens, to replace `NSNotificationCenter` for settings changed, playback changed, DSP changed, quit and the Browser page request. Requests between components need an SDK service or another cross-DLL mechanism, not a static list.
4. Main-thread queue and cancellable delayed call (0.05 s polling, 0.3 s save), with injected time, a "not during a drag" option, and lifetime tokens so queued work is dropped when its owner is gone.
5. GUID to text-order bytes and back. `guidBytes` is hand-written here; `JLPlayRouterCore.h` works with the same keys.
6. A menu model (`MenuRow`: title, command, checked, enabled, indent, separator, header) with an AppKit and a Win32 builder.
7. Plain geometry types (rectangle, point, path segments) and one device-pixel snapping function.
8. A log sink taking UTF-8, with an optional file.
9. A Preferences view model pattern usable by both immediate writing (Mac) and Apply/Cancel/Reset (Windows).
10. Icon names mapped by each platform.
11. A process-wide quit flag in the SDK layer, with ordered quit hooks.
12. An element registry interface: resolves, identity, display name, instantiate with an exception guard. Mac on `ui_element_mac`, Windows on a name-to-GUID table.
13. System facts passed in as plain values: reduce transparency, increase contrast, reduce motion, dark mode, mouse buttons, application active, window in live resize.
14. Text measuring passed in as widths (page header, idle label, switcher icons).
15. For diagnostics only: monotonic clock, process CPU time, display refresh rate and a frame ticker, timestamped log file with a 1 MB limit.

## What the Windows version must supply natively

**Open design questions, before any Windows code**

- **Finding elements.** `ui_element` has a GUID, a display name and no `match_name`. The shell needs a table from stable layout names to GUIDs for JL components and for foobar2000's playlist view, playlist manager and Album List. The core elements' GUIDs are not in the SDK headers I searched, so they have to be read from a running player. The SDK does give the subclass GUIDs `ui_element_subclass_playlist_renderers` and `ui_element_subclass_media_library_viewers` (`ui_element.h` 578, 579), but several elements can share one, so they help only as a fallback. `ShellPlan` already takes `resolves` and `identity` as callbacks, so it does not change.
- **Passing `jl_host` and `jl_slot`.** `ui_element_config` is a GUID plus private bytes, so it cannot carry them for a foreign element. Possible carriers: a JL-specific query through the instance callback (`ui_element_instance_callback_v3::notify` with a JL GUID and the child as source), or a small suite service. All hosted components must use the same one. I recommend the callback query, because the answer belongs to one instance; it is untested.
- **Child configuration.** On Windows a container stores its children's `ui_element_config`. The Mac shell stores nothing for its elements. The Windows shell needs a versioned blob of its own keyed by element GUID, or a hosted playlist view loses its columns at every restart.
- **"From the layout line".** Default UI has no text layout. Either drop the preset on Windows (reading `layout_line` as the default) or edit the line in Preferences. Tabs mode has the same problem; Default UI has its own tabs, so I recommend window mode only.
- **Title bar.** The shell is a child window inside foobar2000's main window, which owns the menu, toolbars and status bar. Full-bleed and Compact should not be offered. That leaves ChromeLedger, the notches, the Compact strip and the output button Mac only.

**Layout.** A frame solver replaces what AppKit does: sides keep their width while the window resizes, content is at least 320, each fold is at least 160 + 8 + 120 or lowered, hidden dividers take no room, and the window is never grown. It should take the plan, sizes and state and return every frame plus divider hit areas, in plain C++ with tests. Using it on Mac as well would mean replacing `NSSplitViewController`, which risks changing resize and animation behaviour. I recommend Windows only at first, checked against frames recorded from the Mac shell. This is an exception to "one implementation" and needs the user's agreement.

**Native code**

- `ui_element_v2` and instance, child window creation, `ui_element_instance_callback` per child, forwarding of `notify`, colours, fonts, visibility, focus and minimum sizes; a guard against hosting itself.
- Dividers: hit testing, cursor, capture and live resize; `DeferWindowPos` or equal to keep child windows in step.
- Rounded panels: hosted elements are separate child windows, so a parent's Direct2D drawing cannot round their corners. Options are window regions (hard edges), small corner covers, or an inset. Needs a prototype; do not promise the Mac look.
- Look: Solid only at first. Glass needs translucent child windows, which other components' windows will not support. High contrast and the "reduce transparency" setting map onto the existing `effectiveLook` inputs.
- Page switcher and headers with keyboard and accessibility support, toggles, tooltips, context menus, fold animation that follows the Windows animation setting.
- DPI per monitor; core sizes are device-independent units and convert directly.
- Preferences as `preferences_page_v3` with Apply, Reset and dark mode, on the shared `PrefsModel`.
- Mouse button state and a timer for the deferred playlist change. `GetAsyncKeyState` reports physical buttons; account for swapped ones.
- Replacement for Cmd+Shift+F between two DLLs.

## Suggested order

Each step ends with `./Scripts/run_tests.sh` and a build of the Mac component. Write the test first, against today's behaviour, wherever none exists. Steps 1 to 10 do not need Windows answers.

1. **Baseline on the second compiler.** Build the 8 suites and the core with the toolchain in `cmake/`. No source change expected. It cross-compiles on the Mac and has no test target yet; running the suites needs Windows or an emulator, which is not set up in this repository. Add a check that core files include only the standard library.
2. **fb2k layer, settings.** `ShellConfig.mm` to `.cpp`; `postSettingsChanged` through a function the platform sets. Move the notification names to mac/. Move GUIDs, About, `initquit`, the quit flag and the console line of `JLShellLog`; the later fb2k steps depend on the last two.
3. **Tables and texts.** Page titles, palette numbers, band and look texts, exported `hasBand`. Small, and it settles naming and include paths.
4. **Pane and pages.** `reconcile` for the pane, then `PageSwitcher`, with sequence tests for overlay, lazy tabs and remembered selection.
5. **Preferences model.** Tables, state and edits. Test every "writes nothing" case with a map store.
6. **Menus.** `MenuRow` model, AppKit builder, then the output and DSP lists in fb2k (Mac use only while Compact is not offered on Windows).
7. **Fold state.** `FoldState` with event sequences: toggle twice during an animation, resize under 288 and back, drag, page change before the first sizing. Check in the app that the window never grows; no unit test covers AppKit's part.
8. **Side widths and controls' column.** Two state classes; then `applySteps`. Highest risk in the controller, because timing and geometry meet here. Do it as separate commits, each checked in the app with all four control places.
9. **Active playlist and top row.** Split `ActivePlaylistWatch`; then `computeTopRow` with fixtures for each preset, side visibility, full screen and yield. The top row can wait if time is short, since Windows does not use it.
10. **Outline path and header geometry.** Compare path segments with the current ones numerically before switching.
11. **Slot contract in `shared/`.** Coordinated with the hosted components, after the question of the Windows carrier is settled.
12. **Frame solver**, with recorded Mac frames, then the Windows element with placeholders in its slots, then real hosted elements.

## Risks

- The UI layer has no automated tests. Fold, side widths and the live-apply order were tuned by hand against AppKit, and the comments record the measurements. A careless split can bring back window growth or double instances.
- Extracted state classes can drift from what AppKit did if they predict frames. Feed them measured sizes; do not let them assume a request was honoured.
- The Windows shell depends on other components' Windows versions and on the suite-wide slot contract. It should come late in the Windows order.
- About a third of ShellGeometry and all of ChromeLedger serve the Compact title bar and have no planned Windows use. They cost nothing to keep in core.
- The visual result on Windows (rounded corners, glass) is unproven until a prototype hosts a real child window.
