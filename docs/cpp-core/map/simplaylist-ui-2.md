# SimPlaylist UI, files S to Z: map to the portable core

Slice: `extensions/foo_jl_simplaylist_mac/src/UI`, files whose name starts with S to Z. All 77 start with `SimPlaylist`; the table leaves that prefix out. Read at `492ccaa1`.

Every source file was read. A second reader checked the file list, every line count and sum by script, all files then classed N, all files over 400 lines, and the F files `Controller+TagEdit.mm`, `Controller+Links.mm` and `PanelSide.*`. Nothing was compiled for this map, so the line splits are estimates from reading (expect them to be off by 20 % or more per file) and no class has been checked by a build. Line numbers are those of that commit.

## Result

77 files, 25,874 lines. Estimate of where the lines end up: core 8,675, shared SDK layer 2,580, Mac only 14,619. The Mac share includes comments, about 1,600 lines of probe code, preferences pages, and JL Shell promotion.

| Class | Files | Lines |
|---|---|---|
| M | 1 | 23 |
| S | 59 | 23,312 |
| F | 6 | 1,280 |
| N | 11 | 1,259 |

No file is class P (already plain C++). `Core/` below the slice already has many plain headers this code uses (`GridLayout`, `RowsBand`, `BrowserLinks`, `StylePreview`, `StatusLineModel`, `WheelRoute`, `SourceWalk`, `TagEditRules`). The value left in this slice is the state machines between those rules and AppKit.

Classes: P plain C++ already; M mechanical conversion; S split needed; F SDK layer usable on both platforms; N native only (no line of it moves). F names the goal: none of the six F files compiles on Windows as it is. An S file can be almost all Mac code; the estimate says how much moves. "Core / fb2k / Mac" is the estimated split of the lines. Targets are under the component's `src/`; `Fb2k/` is a proposed folder for code that includes only the cross-platform SDK. Test names without a prefix (`ViewDraw`) mean `SimPlaylistViewDrawTests`.

## Files

| File | Lines | Class | Core / fb2k / Mac | Target | What moves, what blocks it | Existing tests |
|---|---|---|---|---|---|---|
| `BehaviorPreferences.h` | 30 | N | 0 / 0 / 30 | stays | Preferences view controller and page declarations. | none |
| `BehaviorPreferences.mm` | 413 | S | 70 / 25 / 318 | `Core/LibrarySortPatternEdit.h`; page registration stays per platform | Moves: control/key mapping of `loadSettings` (102-152), field text to stored pattern, typo replacement and end of editing (241-283), choice of note (289-300). `fb2k::wrapNSObject` pages, the clipboard text of the shell layout and the controls stay. Also moves: the handlers' control to key mapping (306-354). Uses `LocalScope`, the router's browsing mode and the library sort from `Integration`. | none direct; texts in PrefsTextsTests, PatternWarningsTests |
| `ColumnsController.h` | 169 | S | 90 / 30 / 49 | `Core/ColumnsModel.h`, `Fb2k/ColumnValues.h` | Interface follows the `.mm`; ObjC `ColumnDefinition`, `NSArray`. Also the interface of the preview holds (column widths, horizontal scroll). | none |
| `ColumnsController.mm` | 888 | S | 470 / 170 / 248 | Core: `ColumnsModel`, `ColumnMenuModel`. fb2k: `ColumnValues`, `QueuePositions` | Moves to core: `rowsDrawAlike` (40-48), room and refit arithmetic (172-196), `queueTextForIndex` (393-397), resize, reorder, toggle, stretch and group column gesture (582-832), menu sections and index offsets (685-790). Moves to fb2k: queue map (318-372), title-format values (407-462). Blocked by ObjC `ColumnDefinition` and `ColumnFitter`, `NSMenu`. Also moves: Rows text values with the `kRowsTextPatterns` pair (34, 424-463; `View+Edit.mm` 168-169 repeats the two patterns), the load and repair rules (285-314, 616-622), the preview holds (198-250) and the change notice that skips its own sender (138-149). Also blocked by the settings notifications, `performSelector:afterDelay:` and the main-screen scale fallback (164-168). | no direct test; ColumnFitterTests, ColumnDefinitionTests, GroupColumnShownTests cover the parts below it |
| `ColumnsPage.h` | 56 | S | 20 / 0 / 36 | `Core/ColumnsPageModel.h` | Interface follows the `.mm`. | SimPlaylistColumnsPageTests |
| `ColumnsPage.mm` | 635 | S | 290 / 0 / 345 | `Core/ColumnsPageModel.h` | Moves: list row model and shown range (225-247), change transaction with refused state (274-289, 390-404), check toggle (407-427), width parse and clamp (435-457), drag range and move (462-504), last-shown rule (549), defaults of a new column. `NSTableView`, cells and pasteboard stay. Also moves: the reload that waits for the end of an edit (139-170), add and remove, rename and alignment of custom columns (292-361), drop acceptance (484-505), which cells are enabled and what they say (540-581). Blocked by ObjC `ColumnDefinition`, `ColumnCatalogueEdit` and `ColumnLayoutLoad`, the localized number scanner and the UUID. | SimPlaylistColumnsPageTests |
| `ContextMenu.h` | 74 | S | 15 / 35 / 24 | `Fb2k/HostContextMenu.h` | Interface follows the `.mm`. | none |
| `ContextMenu.mm` | 463 | S | 90 / 230 / 143 | core: `ReloadProgress`, sort action dispatch. fb2k: `HostContextMenu` returning a neutral menu tree | Moves to fb2k: v2 menu walk (300-339), v1 walk (345-384), `focusPlayingNow` (277-297), info reload (418-460). Moves to core: sort action decision (241-272), progress text. `NSMenu`, `NSAlert` stay. Also blocked by `DecorationCoordinator appendContextActionsToMenu:`, which fills an `NSMenu` itself and needs a neutral menu form, and by the modal sort prompt (219-239). | none |
| `Controller.h` | 234 | S | 40 / 60 / 134 | `Fb2k/PanelController.h` | Interface of the panel class; 124 of 234 lines are probe declarations. | none |
| `Controller.mm` | 1441 | S | 350 / 480 / 611 | core: `PanelRules`. fb2k: `PanelController` over a C++ view interface | Moves: `bindTarget` (176-201), settings fold (461-470), kind pin (476-553), `applySettings` and style switch (556-609), `columnHeaderTopFor` (629-633), playlist resolution (765-778), change fan-out (798-836), selection and focus echo (843-887), menu handles (1049-1101), delete, source and field key decisions (1107-1148), play/pause and Return (1187-1216), centring (1274-1293), drop dispatch (1354-1382), drag source (1391-1402). `loadView`, scroll views, glass, notifications stay. Also moves: background and glass decision (397-406), appearance changes (647-671), playlist switch and set changes (736-755), playback, queue and browsing events (895-943), the quit and teardown order (682-717). Blocked by `NSNotificationCenter`, `runGuarded` (it catches `NSException`), ObjC `PlaylistCommands` and `SimPlaylistDropPayload`. | none direct; the in-app probe only |
| `Controller+Binding.h` | 70 | S | 35 / 20 / 15 | `Fb2k/PanelBinding.h` | Interface follows the `.mm`. | none |
| `Controller+Binding.mm` | 285 | S | 120 / 90 / 75 | core: `RoleBandState`. fb2k: `PanelBinding` | Moves: plan facts (70-86), band refresh state machine (93-127), 3 s save note with serial (166-183), role creation and change refresh. Button closure and window visibility test (262-267) stay. | none direct; RoleBandTextTests, RolePanelPlanTests, RoleListMemoTests below it |
| `Controller+Find.h` | 65 | S | 40 / 0 / 25 | `Core/FindSession.h` | Interface follows the `.mm`. | none |
| `Controller+Find.mm` | 229 | S | 150 / 10 / 69 | `Core/FindSession.h` | Moves: open, step, close, rebuild serial and 250 ms delay, reveal when ready (43-200). Bar, beep and first responder stay. | none direct; PlaylistFindTests |
| `Controller+HeaderSort.h` | 113 | S | 35 / 40 / 38 | `Fb2k/HeaderSortFlow.h` | Interface follows the `.mm`; 26 probe lines. | none |
| `Controller+HeaderSort.mm` | 329 | S | 90 / 100 / 139 | core: `HeaderSortState`. fb2k: `HeaderSortFlow` | Moves: pattern input and items (59-85), sort flow with `OwnReorderScope` (90-154), undo with mark (163-189), mark notes (196-229). 104 probe lines stay. Blocked by ObjC `ColumnDefinition`. | none direct; ColumnSortTests, ReorderPlannerTests |
| `Controller+Links.h` | 57 | F | 10 / 45 / 2 | `Fb2k/PanelLinks.h` | `NSString` parameters only. Class F holds after `NSString` becomes `std::string`. | none |
| `Controller+Links.mm` | 196 | F | 40 / 140 / 16 | `Fb2k/PanelLinks.cpp` | Moves: tag reads (32-53), link kind of a range (126-139), tag de-duplication (157-176), navigation (179-192). Search owner lookup stays behind an interface. Also moves: when links are offered and live (60-95) and the list serial that cancels a wait (66-85). Also blocked by `Core/SearchFold.mm` (`tagKey` folds with CoreFoundation), `Integration/TagRead`, the callback manager's flush and the beep. | none direct; BrowserLinksTests, TagValuesTests |
| `Controller+Private.h` | 129 | S | 30 / 70 / 29 | dissolves into the C++ classes above | Ivars and private methods of the controller; each moves with its owner. | none |
| `Controller+Probe.mm` | 382 | N | 0 / 0 / 382 | stays | In-app test harness of the Mac component, compiled with `SIMPLAYLIST_PROBE` only. | is a test tool; probe_report_check.py |
| `Controller+Status.h` | 49 | S | 25 / 0 / 24 | `Core/StatusLineFacts.h` | Interface follows the `.mm`. | none |
| `Controller+Status.mm` | 101 | S | 45 / 15 / 41 | `Core/StatusLineFacts.h` | Moves: facts (48-58), draw order counter. Pill attachment stays. | none direct; StatusLineModelTests |
| `Controller+Styles.h` | 131 | S | 100 / 0 / 31 | `Core/StylePreviewSession.h` | `StylePinFrom` and the interface are nearly plain. | none |
| `Controller+Styles.mm` | 422 | S | 260 / 50 / 112 | `Core/StylePreviewSession.h` | Moves: commit (92-111), welcome preview show, end, follow (181-245), begin and revert, `stylePreviewPin` (339-389), step application (401-419). `displayIfNeeded` and `CATransaction` flush stay. Also moves: the pin at a clicked point (278-290), the pin through edits (301-311), end of preview (323-333), the panel facts for the welcome preview (158-173, window visibility from the shell). | StylePreviewTests covers the core below it |
| `Controller+TagEdit.h` | 32 | F | 0 / 25 / 7 | `Fb2k/TagEditRequests.h` | ObjC interface only. | none |
| `Controller+TagEdit.mm` | 257 | F | 70 / 135 / 52 | core: request state. fb2k: `TagEditRequests.cpp` | Moves: `checkedValues` (75-88), `mayBeTaggedFile` (92-98), request and token state (136-254), placeholder rule. Needs a writable-file check in place of `access(W_OK)`, a volume rule for Windows paths, a background queue. Also needs the shutdown gate ticket, an abort sent off the main thread (it can wait on its listeners), the callback flush before and after the read, and the beep. `isMacVolumePath` (96) is a Mac-only rule. | none direct; TagEditRulesTests |
| `CustomColumnsPreferences.h` | 16 | N | 0 / 0 / 16 | stays | Page declaration. | none |
| `CustomColumnsPreferences.mm` | 116 | S | 0 / 25 / 91 | store adapter to `Fb2k/`; pages stay | The store adapter over the column store and the SDK providers moves; the `NSViewController` pages stay. Three GUIDs: the parent page, repeated in `Preferences.mm` and `BehaviorPreferences.mm`, and the two pages. `ColumnsController.mm` 836 repeats the custom columns page's. Windows pages need their own registration. | none |
| `DragItem.h` | 169 | S | 20 / 0 / 149 | `Core/DragPromiseTiming.h` | `dragPromiseRetractWait` (24-31) is portable but serves only pasteboard promises. | DragItemTests, JLSearchResultsViewTests, ViewDraw |
| `DragItem.mm` | 218 | S | 45 / 0 / 173 | `Core/DragPromiseTiming.h`, `Core/DragContent.h` | Moves: the 0.5 s slow-read rule, and what a search result's drag carries (`trackDragItem`, 197-218): file or promise plus entity list; with no file the entity list, and the location as URL and text only when its scheme is allowed and it is not local; nothing with neither. Windows needs the second rule too. `NSPasteboardWriting` with lazily provided file URLs stays; Windows uses `IDataObject` with `CF_HDROP`. The file check depends on `Core/VolumeLocality.h`. | DragItemTests, JLSearchResultsViewTests, ViewDraw |
| `DropPayload.h` | 112 | S | 60 / 0 / 52 | `Core/DropPlan.h` | Kinds and notes are plain in content, ObjC in form. | SimPlaylistDropPayloadTests |
| `DropPayload.mm` | 332 | S | 190 / 0 / 142 | `Core/DropPlan.h` | Moves: decision order, schemes, `validatedInternalData` limits, note texts. Core takes decoded clipboard facts. `NSPasteboard` and `NSKeyedArchiver` readers stay. | SimPlaylistDropPayloadTests, DragItemTests |
| `FindBar.h` | 52 | N | 0 / 0 / 52 | stays | `NSView` interface. | none |
| `FindBar.mm` | 263 | S | 25 / 0 / 238 | key map to `Core/FindSession.h` | Search field and buttons are native. Only the key mapping and `placeSubviews` arithmetic (101-128) are portable. | none |
| `HeaderBar.h` | 84 | S | 35 / 0 / 49 | `Core/HeaderBarModel.h` | Interface follows the `.mm`; delegate becomes C++ results. | SimPlaylistHeaderBarTests, SimPlaylistViewFrameTests |
| `HeaderBar.mm` | 614 | S | 320 / 0 / 294 | `Core/HeaderBarModel.h` | Moves: `xOffset`, `columnAtX`, `resizeHandleAtX` (133-188), title and sort mark layout (301-395), press, drag, resize, drop target (400-555). Needs text measurement. Drawing, cursor and tracking areas stay. Also moves: what a new column array does to a gesture (78-96), hover, tooltip and cursor decisions (571-612). | SimPlaylistHeaderBarTests, SimPlaylistViewFrameTests |
| `HeaderSortMenu.h` | 41 | N | 0 / 0 / 41 | stays | Thin `NSMenuItem` builder; its model is already in `Core/ColumnSort.h`. | SimPlaylistHeaderSortMenuTests |
| `HeaderSortMenu.mm` | 43 | N | 0 / 0 / 43 | stays | As above. | SimPlaylistHeaderSortMenuTests |
| `MenuSearch.h` | 245 | S | 90 / 0 / 155 | `Core/SearchMenuStep.h` | Moves: `searchPageStep` (66-74), `backStep` (188-197), key tests after a neutral key type. Owner registry of views stays. | SimPlaylistMenuSearchTests |
| `PanelSide.h` | 165 | F | 50 / 90 / 25 | `Fb2k/PanelSide.h` | ObjC class that implements C++ ports. Class F holds only once the view, the row provider, `PlaylistCommands` and `GroupLayout` are C++; `SimPlaylistKnobWatcher` (40-61) stays on the Mac. | none |
| `PanelSide.mm` | 573 | F | 120 / 330 / 123 | core: indicators, probe adapter. fb2k: `PanelSide.cpp` | Implements `ViewportProbe`, `LayoutSink`, `PanelHooks`, `SelectionHolderPort`. Moves once the view has a C++ interface: indicators (444-469), selection holder calls (473-573). The 0.1 s watcher needs a timer port. The knob watcher (36-153) stays: it needs `NSScrollView` live-scroll notices and the button state. Also moves: the lists of bound and active panels (159-209), `showing` and `landed` order (329-371). Also blocked by ObjC `GroupLayout` and `PlaylistCommands`, the main screen's height (231), first-responder state (550-553), the callback manager and the welcome coordinator. | none direct; PlaylistViewportSessionTests, SelectionHolderPolicyTests |
| `Preferences.h` | 60 | S | 0 / 10 / 50 | stays | Page declaration, pattern texts over `Core/PatternWarnings.h` and the call that opens the page (`ui_control`). Half of the file is probe declarations. | none |
| `Preferences.mm` | 1264 | S | 370 / 190 / 704 | core: `PresetEditSession`, `SettingsForm`. fb2k: `PatternPreview` | Moves: settings load and save map (223-343), preset editing state (417-431, 591-741), pattern preview (471-510). JL Shell trial card (971-1186) is Mac only. Blocked by ObjC `GroupPreset`. Also moves: the handlers' writes and which notice each one posts (771-965), pattern line, typo and replace flow (518-580, 687-755), the layout line's playlist list (385-415, SDK), the group column width held through a drag of the art size slider (771-790). | none direct; GroupPresetTests, PrefsRulesTests, ShellTrialTests |
| `PrefsCards.h` | 159 | S | 50 / 0 / 109 | `Core/PrefsCardGrid.h` | Moves: `pageWidth`, `columnsForWidth` (33-57), already constexpr apart from `CGFloat`. | SimPlaylistPrefsCardsTests, SimPlaylistPrefsPageTests |
| `PrefsCards.mm` | 367 | S | 45 / 0 / 322 | column flow to `Core/PrefsCardGrid.h` | Column flow and the paragraph spacing rules of the help text over `Core/HelpMarkup.h` (285-331) move. AppKit cards and text drawing stay. | SimPlaylistPrefsCardsTests, SimPlaylistPrefsPageTests |
| `PrefsPage.h` | 449 | S | 40 / 0 / 409 | control identifiers to `Core/PrefsControls.h` | AppKit form builder interface. | SimPlaylistPrefsPageTests, SimPlaylistColumnsPageTests |
| `PrefsPage.mm` | 1765 | S | 205 / 0 / 1560 | card placement to `Core/PrefsCardGrid.h`; enabling to `Core/SettingsForm.h` | Builds the AppKit form. Useful to any Windows page: which settings are enabled for the styles in use (802-830, over `Core/DisplayStyleOptions.h`). Useful only with the same card layout: `kCardColumn` and its check (93-123), card placement (612-634), note row delta (832-851), height kept for the longest pattern warning (1001-1022). The art size limits 40 to 300 (1410-1411) and some labels ("Name", "Align", "Pattern", "Column", "Width") are written here, not in `Core/`. | SimPlaylistPrefsPageTests, SimPlaylistColumnsPageTests |
| `RoleBand.h` | 55 | N | 0 / 0 / 55 | stays | View interface. | SimPlaylistViewFrameTests |
| `RoleBand.mm` | 169 | S | 12 / 0 / 157 | stack arithmetic to `Core/PanelStack.h` | Drawing and button are native; `SimPlaylistLayoutPanelStack` (158-168) is portable but uses bottom-up coordinates. | SimPlaylistViewFrameTests |
| `RowProvider.h` | 101 | S | 40 / 25 / 36 | `Core/ArtPlan.h`, `Fb2k/RowProvider.h` | Interface follows the `.mm`; 14 probe lines. | none |
| `RowProvider.mm` | 573 | S | 260 / 140 / 173 | core: `ArtPlan`, `DecorationRanges`. fb2k: `RowProvider` | Moves: input memo (35-46), remote path test (199-206), lookup policy (216-270), plan order (274-330), size hold, 16 ms redraw batch, decoration ranges (452-523). Blocked by `NSImage` in `AlbumArtCache`; needs an opaque image handle. 48 probe lines stay. Also moves: what each change invalidates (148-194), column and Rows text with the throw rule (397-435). Also blocked by the art and settings notifications, `performSelector` in common modes and ObjC `DecorationCoordinator`. | none direct; ArtRequestQueueTests, ArtBudgetTests, ArtNegativesTests, DecorationStoreTests |
| `ShellPreview.h` | 59 | N | 0 / 0 / 59 | stays | Preview of the Mac component JL Shell. | SimPlaylistShellPreviewTests, SimPlaylistPrefsPageTests |
| `ShellPreview.mm` | 390 | N | 0 / 0 / 390 | stays | As above; layout is already in `Core/ShellPreviewLayout.h`. | SimPlaylistShellPreviewTests, SimPlaylistColumnsPageTests, SimPlaylistPrefsPageTests |
| `ShellSetConfirmView.h` | 51 | N | 0 / 0 / 51 | stays | Confirmation for the JL Shell set, Mac only. | SimPlaylistShellSetConfirmViewTests |
| `ShellSetConfirmView.mm` | 140 | N | 0 / 0 / 140 | stays | As above; rules are in `Core/ShellDependencyRules.h`. | SimPlaylistShellSetConfirmViewTests |
| `StatusPill.h` | 108 | S | 10 / 0 / 98 | `Core/StatusPillModel.h` | View interface. | SimPlaylistStatusPillTests |
| `StatusPill.mm` | 519 | S | 70 / 0 / 449 | `Core/StatusPillModel.h` | Moves: capsule hit test (100-107), natural width (226-234), bar fill, press-closes-popover rule, gone-reported state. Drawing, animation, accessibility stay. Also moves: text, glyph and bar placement (299-331) and the hide, open and close rules (183-213, 434-455). `pillFrame` in `Core/StatusLineModel.h` counts y upward; the Mac file mirrors it (260-264), and Windows must too. | SimPlaylistStatusPillTests, SimPlaylistStatusPopoverTests |
| `StatusPopover.h` | 85 | S | 20 / 0 / 65 | `Core/StatusListModel.h` | Interface follows the `.mm`. | SimPlaylistStatusPopoverTests, SimPlaylistStatusPillTests |
| `StatusPopover.mm` | 497 | S | 100 / 0 / 397 | `Core/StatusListModel.h` | Moves: row text and accessibility text (up to 363), content size, column split. Clock text (374-417) needs a locale date service. `NSPopover`, `NSTableView` stay. | SimPlaylistStatusPopoverTests, SimPlaylistStatusPillTests |
| `StyleMenu.h` | 116 | S | 45 / 0 / 71 | `Core/StyleMenuModel.h` | Host protocol becomes a C++ interface. | SimPlaylistStyleMenuTests |
| `StyleMenu.mm` | 243 | S | 130 / 0 / 113 | `Core/StyleMenuModel.h` | Moves: menu model (48-132), choice check (146-160), preview sequence: 80 ms wait, highlight, close, revert, end (172-240). Timers come from the shell. Windows gets highlight from `WM_MENUSELECT`. | SimPlaylistStyleMenuTests, StylePreviewTests |
| `TagEdit.h` | 23 | M | 23 / 0 / 0 | `Core/TagEditRequest.h` | Value object: three strings, an optional string and an opaque token. | through SimPlaylistViewEditTests |
| `TrackMenu.h` | 97 | S | 65 / 0 / 32 | `Core/TrackMenuModel.h` | Action numbers, selection flag and the tag item are plain in content; source protocol becomes facts. | SimPlaylistTrackMenuTests |
| `TrackMenu.mm` | 249 | S | 170 / 0 / 79 | `Core/TrackMenuModel.h` | Moves: all sections, order, separators, titles, sort patterns (26-246). Host commands go in at a marked place. `NSMenu` building stays. Depends on `PlaylistSortMenu` from `Core/PlaylistCommands.h` (ObjC). | SimPlaylistTrackMenuTests |
| `View.h` | 526 | S | 250 / 0 / 276 | `Core/ListViewModel.h`, `Core/ListViewPorts.h` | Data source and delegate protocols (256-436) become C++ interfaces. `NSIndexSet`, `NSArray`, `NSImage`, `NSEvent` in signatures. 85 probe lines stay. | ViewDraw, ViewListGolden, ViewFrame, ViewKey, ViewNavigate, ViewEdit, ViewLink, ViewRows, ViewGrid, ViewAlbumColors, StylePreview |
| `View.mm` | 3123 | S | 1350 / 0 / 1773 | Core: `ListViewModel`, `ListGeometry`, `RowPaintPlan`, `HeadingText`, `ListInput`, `DropPlan` | See the breakdown below the table. Blocked by ObjC layout, selection, column and decoration types, and by text measurement. 197 probe lines stay. | ViewDraw, ViewListGolden, ViewFrame, ViewKey, ViewNavigate, ViewEdit, ViewLink, ViewRows, ViewGrid, ViewAlbumColors, StylePreview |
| `View+Edit.h` | 99 | S | 45 / 0 / 54 | `Core/TagEditSession.h` | `EditState` (36-54) is plain except for the field, the request object and the track. | SimPlaylistViewEditTests |
| `View+Edit.mm` | 460 | S | 215 / 0 / 245 | `Core/TagEditSession.h` | Moves: `sameColumns` (46-53), column of a place (166-174), `edit_placeAt` (182-210), press record (231-241), request serial and 2 s timeout (246-284), field frame (326-345), track and column checks (348-367), key decisions (444-457). Native field, its own undo and focus stay. Also moves: how an edit ends: Return, Escape, focus lost, view gone (381-434). | SimPlaylistViewEditTests |
| `View+Grid.mm` | 1136 | S | 590 / 0 / 546 | `Core/GridViewModel.h` | `Core/GridLayout.h` is already plain. Moves: metrics, layout cache, anchor hint, resize anchoring (173-373), art window (378-401), paint plan (429-622), drop caret (714-738), open group (754-817), mouse (822-933), keys (940-1003). Drawing calls and 132 probe lines stay. Also moves: badge and pointer geometry (589-598, 636-675), the area redrawn for a cover (403-425), detection window points (358-374; it reads the main screen's height). Also blocked by the caption line height, which is text measurement. | SimPlaylistViewGridTests, GridLayoutTests |
| `View+Links.h` | 149 | S | 80 / 0 / 69 | `Core/LinkSession.h` | `TextPlace`, `GenreCell`, `LinkState` are plain except rectangles, timer, monitor, tracking area. | SimPlaylistViewLinkTests, SimPlaylistViewNavigateTests |
| `View+Links.mm` | 505 | S | 320 / 0 / 185 | `Core/LinkSession.h` | Moves: hover state (94-108), link at a point (203-240), genre parts (245-295), header links with memo (298-328), click decision (354-376), wait, scroll and fire rules (379-500). Event monitor, cursor, tracking area, timer stay. Needs three input facts the portable part cannot get: every press, key and modifier of the application during the wait (411-421), whether a press or key is queued (467-473), and what the window hits at the point (123-128). | SimPlaylistViewLinkTests, SimPlaylistViewNavigateTests, BrowserLinksTests, TagValuesTests |
| `View+ListParts.h` | 90 | S | 45 / 0 / 45 | splits into `Core/ListGeometry.h` and the Mac painter | Declares both geometry and drawing helpers. | SimPlaylistViewEditTests, ViewGrid, ViewLink, ViewNavigate |
| `View+Rows.mm` | 772 | S | 330 / 0 / 442 | `Core/RowsViewModel.h` | `Core/RowsBand.h` is already plain. Moves: cell and text offsets (62-76), column text plan (114-213), band choice (217-238), two-line placement (271-284), mark and accent rules (292-349), draw plan (357-491), wash bands (499-528), heading rects (559-570), cell and hit tests (573-648), art window and marks (661-709). Painting, fonts, colours and 62 probe lines stay. `Duration` alone measures its text for every row (223-228). | SimPlaylistViewRowsTests, RowsBandTests |
| `View+Styles.h` | 316 | S | 200 / 0 / 116 | `Core/GridViewModel.h`, `Core/RowsViewModel.h` | `GridViewState` (46-116) is plain except the caret rectangle and two track objects. `TextCell` needs a neutral font role. 30 probe lines stay. | ViewGrid, ViewRows, ViewAlbumColors, ViewEdit, ViewDraw, ViewLink, ViewNavigate |
| `ViewDrawing.h` | 259 | S | 45 / 0 / 214 | `Core/ListPaintRules.h` | Moves: `textRectInCell` (107-112), clipping rule of `partRects` (150-173), `coverRadius` (207), `headingTextRect` (236-239), selection corner rule (181-196), alpha constants. AppKit and CoreText drawing stays. | no direct test; pixel checks in ViewDraw, ViewListGolden, SimPlaylistColourRolesTests |
| `WelcomeSheet.h` | 114 | S | 25 / 0 / 89 | `Core/WelcomeSheetPolicy.h` (extend) | `SimPlaylistWelcomeVia` and the callbacks are plain in content. | SimPlaylistWelcomeSheetTests, WelcomeSheetPolicyTests |
| `WelcomeSheet.mm` | 493 | S | 85 / 0 / 408 | `Core/WelcomeSheetPolicy.h` (extend) | Moves: style item (48-52), style and size changes (279-298), one-time end and delivery (340-370). Window, layout and 129 probe lines stay. | SimPlaylistWelcomeSheetTests, WelcomeSheetPolicyTests |

### `View.mm` in detail

About 1,350 of 3,123 lines are portable. The wheel already goes through `Core/WheelRoute.h` (Ctrl resize steps 0.5 per precise point, 10 per line), Up from the first row through `Core/SourceWalk.h`, and the art column marks through `Core/ArtColumnMarks.h`.

| Part | Lines in the file | About | Target |
|---|---|---|---|
| Duration text, caption text, header text composition, badge text | 54-67, 429-443, 1220-1282 | 75 | `Core/HeadingText.h` |
| Settings to geometry (`takeSettings`, what a settings change invalidates or cancels; what a queue change drops) | 308-351, 686-692 | 45 | `Core/ListViewModel.h` |
| Layout push, content size, row and column rectangles, hit tests | 571-593, 714-763, 1423-1507 | 150 | `Core/ListGeometry.h` |
| Viewport: anchor, offset, scroll to index, centre, clamp, reveal | 772-864, 2232-2282 | 110 | `Core/ListGeometry.h` |
| Draw plan: row range, 32-row overscan, order of layers, mark, colour and font role of each cell | 912-1106, 1118-1216, 1511-1642 | 320 | `Core/RowPaintPlan.h` |
| Dimmed runs inside () and [] | 1296-1374 | 70 | `Core/HeadingText.h` |
| Art: column size, whole-pixel rectangle, place in the group, plan of groups to load, wash bands and glow mask | 1650-1762, 1774-1842, 1893-1956, 2021-2045 | 230 | `Core/ListGeometry.h`, `Core/ArtPlan.h` |
| Selection, focus, playing and echo rows, what a playlist change drops | 2111-2258 | 120 | `Core/ListViewModel.h` |
| Mouse: press, held click, drag threshold, double-click, right-click, clicked index, wheel resize | 2303-2414, 2486-2583 | 130 | `Core/ListInput.h` |
| Keys | 2590-2766 | 70 | `Core/ListInput.h` |
| Drop: operation, target row, move or copy | 2822-2897 | 35 | `Core/DropPlan.h` |

The model should return results (`selection changed`, `redraw`, `activate index`, `start drag`) rather than call the platform. The delegate methods that ask a question in the middle of a decision (`pressedTrackAtIndex`, `showsSourceBy`, `handlesDeleteKey`) stay calls through a C++ interface.

## Behaviour that must not change

### Text
- **Units**: ranges for genre links, the hover underline, dimmed runs and the pattern preview cut count UTF-16 units. The cut at 200 units grows outward to whole composed characters, so the text can be longer than 200, and then gets "...". `TagValues::parts` counts UTF-8 bytes, and `links_readGenresOf` converts. DirectWrite text ranges are UTF-16 as well, so keep UTF-16 at the text layout border and UTF-8 elsewhere.
- **Invalid UTF-8**: `stringWithUTF8String` gives nil and callers fall back to an empty string or drop the item. A `std::string` passes the bytes on. The conversion helper must be able to report failure.
- **Comparison**: `isEqualToString` is literal, with no normalization. "é" composed and decomposed differ. Column identifiers, playlist tokens and URL schemes compare literally, schemes case-sensitively.
- **Binding text** is cut at 64 bytes without splitting a UTF-8 sequence. Tag saves use an explicit length, so an embedded NUL is kept.
- **Genre keys**: `tagKey` (`Core/SearchFold.mm`) trims, folds case and composes with CoreFoundation. Links, menu entries and Local search compare by it, so the Windows folding must give the same keys.
- **Values**: a nil answer is asked for again at the next draw; an empty list is cached. A row whose formatting throws answers an empty list, so it is not formatted again each frame. Texts that are not UTF-8 show as empty; a path that is not UTF-8 gets no cover.
- **Dimming** counts () and [] separately and dims an unmatched closing bracket too. A group duration of 0 or less is not shown.
- **Localized numbers**: the column width field reads with a localized scanner and shows `%.0f`. A comma locale must keep working.
- **Dates** in the status popover: short time today, short date and time otherwise, in the user's locale and time zone.
- **Marks**: playing row U+25B6 and a space, echo row U+25B7 and a space, added to the first List column and to the Rows title. The heading separator is two spaces, U+2022, two spaces; in a Grid tile it is a newline.
- **Duration**: rounded to the nearest second; NaN and negative values are 0; capped below `INT_MAX`; `h:mm:ss` or `m:ss`.

### Geometry
- Coordinates are top-down doubles. Text is centred with `round` (half away from zero). Covers go on whole device pixels through `ArtColumnMarks`. Direct2D takes floats: keep doubles in the core and convert at the draw call.
- Group column width: 40 to 300 in both the header drag and the wheel, stored truncated to an integer. A header drag gives a column at least 40, with no maximum; the Columns page rounds and clamps to 20 to 400 (`Core/RowsBand.h`). The two limits differ today and must stay so. A header click must stay under 4 points at its farthest, not only at release.
- Row prefetch overscan is 32 rows; covers load one screen each way in List and Rows, half a screen in Grid, capped at 48 MiB; the List anchor scan stops after 50 rows; drop snapping radius is 32.
- An estimated group (outside `detectedGroupRange`) draws no heading or cover, and does not select a group on a click.
- Grid keeps a hint of the last applied anchor and uses it only while index, top, width, open group and item position all match. This prevents drift on resize.
- Covers are asked for in view first, then below, then above from the nearest. No cover is asked for on `http`, `https`, `ftp`, `cdda`, `mms` or `rtsp` paths (case-sensitive prefix). While the cover size changes nothing is asked for 150 ms, and another size stands in.
- `applyDisplayLayout` works in a fixed order: padding cache, then subgroup cache, then one sizing of the document at the end. A change of clip width goes to the columns before the document is sized, and can come again inside itself (a scroller appearing); only the outermost call restores Grid's anchor.
- In List and Rows a redraw for a cover touches the art column only and must not lay out track text. In Grid, and with album colours on, it is the whole visible area. Rows outside the view are marked again, so they draw when they come back.
- An open Grid group closes when its first track is no longer the one it was opened on. Opening or closing keeps the clicked tile row at its place on screen. The second press of a double-click goes to the tile the first press toggled, even when it has moved.
- A hidden group column shows width 0, which is never stored. A gesture still running is stored when the column hides and at quit.
- Text caches hold up to 1,000 rows. `NSCache` treats that as advice and also evicts under memory pressure. A nil answer is not cached and is asked for again at the next draw.

### Input
- Clicking a selected row of a multiple selection waits until mouse-up. A drag cancels it. Drag threshold is 5 points (squared distance 25).
- A double-click activates the track pressed, not the row now under the pointer. `tracksMayHaveChanged` drops a press whose track moved.
- Cmd-click on a header or the group column selects or deselects the group; a click on a subgroup row outside the group column changes no selection.
- Key repeat is ignored for Space, Return and Q. Home and End move the focus by the row count. Option+Return alone means Show in Browser.
- A link opens only after the double-click interval counted from the mouse-up event's own time, which must be on the same clock as the timer. A press or key anywhere in the application, Command, Shift, Option or Control going down, or more than 5 points of scrolling (a wheel line counts 10) cancels it. When the time is up, a button still down or a press or key still queued also cancels. A tag edit waits at most 2 s for its answer.
- A click that only gave the list its focus does not count as a click on an already selected track, so it opens no tag edit.
- The tag field: Return saves and stays open when the text is refused; Escape closes; Tab does nothing; losing focus saves one main-queue turn later, but not when the view has left its window. Other ends save nothing.
- Header kinds for links are worked out once a group, from a mouse move only, never from a scroll or a draw. Grid has no links.
- Replacing the column array during a header gesture cancels a column resize or move, but not the group column resize. The second release of a double-click does not sort again.
- In a panel showing the Browser, Delete is taken and removes nothing, repeats included. The view asks this before it asks for a removal.
- A selection change is pushed to the host one main-queue turn later, with the focus read then. The panel ignores the echo of its own focus push and must not scroll for it; an index from outside is revealed.
- Column menu numbers index the list built when the menu opened (templates, components, custom), not the current one. The sort prompt runs before the playlist is looked up, as the active playlist can change meanwhile. The host's menu tree is kept until its menu has closed.
- Undo inside the tag field is the field's own, never the playlist's.
- `BrowserLinks` modifier and event numbers equal the `NSEvent` values, checked by `static_assert` in `View+Links.mm`. Windows must translate its input to them, or the core gets its own numbers and both shells translate.

### Timing
80 ms style menu preview; 16 ms redraw batch; 0.1 s focus ring pause after a drag and knob watcher (its timer must not fire while the scroller tracks, unlike the link, cover size and redraw timers, which must); 150 ms cover size hold; 250 ms find rebuild; 0.3 s group column gesture end; 0.4 s pattern preview; 0.5 s settings save and slow-read limit; 2 s tag request; 3 s binding note; 5 s and 120 s promise limits.

### Stored data and formats
- Preference control identifiers are the config key names, for example `preset`, `header_pattern`, `grouping_pattern`, `subgroup_pattern`, `display_style`, `rows_group_headers`, `grid_tile_size`, `header_display_style`, `group_header_spacing`, `album_art_size`, `link_click`, `drag_to_finder_move`. Keys, value ranges and defaults stay in `Core/`.
- An empty library sort field deletes the stored key, and the default pattern then applies. The library is sorted again only when the pattern was saved or differs from the last one applied. Custom column identifiers are a prefix and a UUID.
- Preferences page GUIDs stay on the Mac. `kLastSortPattern` keeps the last prompt text; it is empty until first used, and the prompt then shows `%artist%`. An empty answer is not stored.
- Mac drag archive: type `com.foobar2000.simplaylist.rows`, keyed archive with `sourcePlaylist`, `sourceRef`, `indices`, `paths`; at most 1,000,000 entries; indices need a source playlist; numbers must be numbers. It is a Mac format and does not go to the core, but the validation rules do.
- Drop decision order: local capture, JL entity list, internal rows, legacy Tidal rows, foobar2000 locations, file URLs, URL, text lines. Schemes: http, https, tidal, soundcloud, mixcloud.

### Preferences and order
- Opening a page writes nothing. A field saves at the end of editing only when its text differs from what is stored.
- Changing the preset first saves the pending edit to the preset being left and cancels its delayed save. Closing the page cancels delayed saves. A preset index out of range becomes 0.
- Each setting posts one of two notices or none: a redraw (now playing shading, dim parentheses, group duration, queue style, debug, drag to Finder, link click), a settings change (sizes, spacing, header style, subgroups, glass, album colours, display styles, presets), or none (preserve queue, keep playing, search engine, Finder choice). A page and a panel skip the column notice they posted themselves.
- While the art size slider is dragged, the group column is computed from its width before the drag, so it does not grow step by step.
- At quit, tracks held by a press, a link wait, a tag edit and the lists are released before the host goes. At teardown the panel side is detached first, then the rows, then the watcher and detection.
- A request, timer or queued block that comes back after its panel closed must find nothing (weak reference, alive token or serial).

## Dependencies on other components

| Dependency | Used by | Note |
|---|---|---|
| SimPlaylist `src/Core` (other slice) | everything | First: `ColumnDefinition`, `ColumnFitter`, `PlaylistLayoutModel`, `PlaylistSelectionModel`, `GroupLayout`, `GroupPreset`, `DecorationStore`, `PlaylistCommands`, `SimPlaylistSettings.mm`, `PanelHostParams`, `AlbumArtCache`, `ArtStore`, `SearchFold` (CoreFoundation folding). They still use Foundation or AppKit and block this slice. |
| SimPlaylist `src/Integration` and UI files before S | controller, row provider, context menu | `SdkPlaylistHost`, `PlaylistCallbacks` (flush of noted edits), `PlayRouterService`, `PlaylistKindsService`, `PanelTargets`, `TagRead`, `SDKGuard`, `WelcomeCoordinator`, `BackgroundLayoutBuilder`, `DragSourceBuilder`, `TagWriter`, `StatusHost`, `DecorationCoordinator`, `AlbumArtPlaceholder`, `IconGlyphs` |
| `shared/UIStyles.h` | view, header, bands, preferences | Row sizes are portable numbers; colours and fonts are AppKit. The numbers should move out. |
| `shared/PreferencesCommon.h` | preferences | AppKit only |
| `shared/jl_pasteboard.h` | view, drop payload | Pasteboard names and plist format; Windows needs its own clipboard format |
| `shared/JLPlayRouterCore.h`, `JLPlayRouter.h` | behaviour page, controller | Browsing switch and router mode key |
| `shared/jl_status_api.h`, `jl_decorator_api.h`, `jl_source_api.h`, `jl_playlist_kinds.h`, `jl_search_page.h` | status pill, row provider, controller, menus | Service interfaces between components. `jl_search_page.h` is only the name of an `NSNotificationCenter` notification, so Windows needs another way to ask for the search page |
| `shared/jl_dependency`, JL Shell | preferences, `ShellPreview`, `ShellSetConfirmView` | Mac only; no Windows counterpart planned in the material read |
| Tidal | drop payload | Legacy drag type `com.foobar2000.tidal.browser.rows` |

## Facilities needed

From the common core library:
- UTF-8 and UTF-16 conversion with failure reported, composed character boundary, trim, split into lines
- Geometry types (point, size, rectangle) in doubles, with the same empty and intersect rules as `NSRect`
- Index set with ranges, in place of `NSIndexSet`, fast at 100,000 and more rows
- Opaque, comparable track token and opaque image handle
- Bounded cache with a clear call
- JSON read and write, through the column and preset stores
- UUID text
- Case, accent and width folding and composed form with the same results on both platforms (`tagKey`, `searchFold`)
- Change notices inside the process: post and subscribe on the main thread, with the sender and which part changed (settings, redraw, columns, art, browsing)
- Delayed action that replaces the one before it, and a serial or alive token for answers that come late
- Typed settings access with defaults: integer, yes/no, text, "empty text removes the key", and a read that tells "missing" from "failed"
- Guarded call that logs and swallows an exception (`runGuarded` on the Mac also catches `NSException`)
- Shutdown gate for work off the main thread, with abort

Ports each platform implements:
- Main-thread post that keeps order, cancellable timer that also runs while a menu, a scroller or a slider tracks, monotonic clock shared with input event times, background task with cancel
- Text measurement: size, ascent, descent, cap height, line height, width of a range, truncated line, wrapped height
- Neutral menu tree (item, separator, submenu, checked, disabled, command number)
- Neutral key and mouse input with modifiers, click count, repeat, event time and precise or line scrolling
- Input watch: presses, keys and modifiers anywhere in the application while a click waits, a look at queued input without taking it, and the double-click interval
- Window facts: focus holder, window and panel visibility, what is hit at a point, screen height and pixel scale
- Clipboard and drag facts, and writing plain text to the clipboard
- Appearance facts: dark mode, reduced transparency or high contrast, with a notice on change
- Colour and font roles by name, so a paint plan carries no `NSColor` or `NSFont`
- Cover store: look up by key and size, wanted lists for each panel, stand-in, size and clearing of the disk store
- Beep, console line, opening a preferences page
- Locale services: number parsing, date and time text, "same day" in the local time zone, case-insensitive search in a menu title
- File checks: writable, local or remote volume, size and time against what the host last saw

## What the Windows version must supply natively

- The list window: Direct2D painting of the core's paint plan, DirectWrite text, scroll bars, per-monitor DPI, device loss. Default UI colours and fonts through the element callback, and dark mode.
- The header: custom-drawn over `HeaderBarModel`, or the system header control. The system control does not give the locked fill column and group column as they are now.
- `ui_element_instance` with its configuration blob, and `ui_selection_manager` for the selection holder.
- Input translation. Control-click as right-click is Mac only. Cmd becomes Ctrl. Option+Return is Alt+Enter, which foobar2000 for Windows uses for Properties, and Ctrl+wheel is commonly zoom. Both need a decision by the user.
- Drag and drop with OLE: `IDropTarget`, `IDataObject`, `CF_HDROP`, the SDK's data object helpers. No file promises.
- Menus with `HMENU` and `contextmenu_manager`; live style preview from `WM_MENUSELECT`.
- In-place tag editor as a child edit control with its own undo.
- Find bar, status pill and popover, role band, tooltips, UI Automation text.
- Preferences as native dialog pages with `preferences_page_v3`, using the strings in `Core/PrefsText.h` after the texts that name Finder, glass and JL Shell are separated.
- Images decoded through the SDK or WIC. The album wash and glow need a radial mask and a gradient brush.

Not needed on Windows: JL Shell card, preview and confirmation, glass, drag promises, the Mac probe.

## Suggested order of extraction

Each step ends with the Mac component built through `Scripts/build.sh` and its tests passing. A step counts only when the Mac view runs on the new code and the old copy is gone. New files need `--regenerate`.

1. **Finish the types below the slice** (Core slice): C++ versions of `PlaylistLayoutModel`, `PlaylistSelectionModel`, `ColumnDefinition`, `ColumnFitter`. Agree the geometry, index set and string types first; every later step uses them.
2. **Small pure models with tests in place**: `TagEdit.h`, `TrackMenuModel`, `StyleMenuModel`, `StatusPillModel`, `StatusListModel`, `SearchMenuStep`, welcome sheet state, `PrefsCardGrid`. This proves the neutral menu tree and the timer port.
3. **`DropPlan` and `HeaderBarModel`**: both have large tests that can run against the model.
4. **Text and paint rules**: `HeadingText`, `ListPaintRules`, the text measurement port. Check with the List golden, draw and album colour tests.
5. **`ListGeometry`**: rectangles, hit tests, viewport anchor, art places. No input changes in this step.
6. **`RowsViewModel`, then `GridViewModel`**, one style at a time.
7. **Input**: `ListInput`, then `LinkSession` and `TagEditSession`, which share one wait and must move together. Selection order, link wait and edit wait are the riskiest part of the slice.
8. **Paint plan**: `RowPaintPlan` for List, then Rows and Grid. The Mac view then only paints. Measure with the scroll benchmark before and after.
9. **Panel models without the SDK**: `FindSession`, `StylePreviewSession`, `RoleBandState`, `ColumnsModel`, `ColumnsPageModel`, `PresetEditSession`, `ArtPlan`. The controller parts have no direct tests: write tests for the present behaviour first.
10. **Shared SDK layer**: `ColumnValues`, `QueuePositions`, `HostContextMenu`, `PanelLinks`, `TagEditRequests`, `RowProvider`, `PanelSide`, last `PanelController` over the C++ view interface. Compile for both platforms from the first file.

## Risks

- **`long` is 32 bits on Windows x64.** The view passes `long` to `GridLayout`, and 30 headers in `Core/` contain the word. Playlist indexes fit, but bit masks, times and stored 64-bit settings may not. Use `int64_t` or `ptrdiff_t` in the new interfaces and check the existing ones.
- **Untested controllers.** `Controller*`, `ColumnsController`, `ContextMenu`, `PanelSide`, `RowProvider` and both preferences controllers have no direct unit test.
- **Test volume.** The view tests drive an `NSView`. Keep them as integration tests while adding model tests; do not convert and move code in the same commit.
- **Text measurement differs** between CoreText and DirectWrite, so golden images cannot be shared between platforms. The plan can be.
- **Drawing speed.** A paint plan adds allocation per draw. Rows are drawn while scrolling, so the plan should reuse its buffers.
- **Main-queue ordering.** Several fixes depend on "the next main-queue turn" (field focus, monitor removal, hover recheck). A Windows post must run in the same order relative to input.
- **Preferences reuse may be low.** Most of the roughly 340 lines counted as core in `PrefsPage` and `PrefsCards` help Windows only if its pages use the same cards. The rule for which settings are enabled helps either way.
