# SimPlaylist `src/UI`, files A to R

Slice: `extensions/foo_jl_simplaylist_mac/src/UI/[A-R]*`, 16 files, 4,736 lines, read in full at `492ccaa1`. In practice: the
`jl_search` element, the `jl_fileinfo` element and three small helpers. Files starting `SimPlaylist` are in other slices.

Nothing was built or run for this map. Line splits are estimates from reading; comments and blank lines are counted with
the code they belong to.

| | Lines |
|---|---:|
| To core (plain C++20) | about 1,725 |
| To fb2k (SDK, both platforms) | about 185 |
| Stays native | about 2,830 |

**Main finding.** The views are mostly thin already and their rules are half extracted (`SearchSession.h`,
`SearchElementPolicy.h`, `SourceWalk.h`, `SearchRowVerbs.h`, `FileInfoModel.cpp`). What is left is the glue that puts those
rules in order: `JLSearchController.mm` holds about 900 lines of state machine with no unit test, covered only by the in-app
probe. That file is most of the value and most of the risk in this slice.

## Files

Classes: P plain C++ already, M mechanical, S split, F SDK layer, N native only. Target names are proposals, written as today's
folders: `src/Core` for core, `src/Integration` for fb2k. If the shared tree gets another root, only the prefix changes.

| File | Lines | Class | Target | What blocks it, what moves | Existing tests |
|---|---:|:-:|---|---|---|
| `AlbumArtPlaceholder.h` | 24 | N | stays | `NSImage`. One process-wide image; the probe counts placeholders by identity. | Used by `SimPlaylistView*Tests.mm`. Also imported from Core: `Core/AlbumArtCache.mm` hands the same image out. |
| `AlbumArtPlaceholder.mm` | 38 | N | stays | All drawing, no logic. The recipe to repeat on Windows: 128 x 128, control background blended 13% to the label colour, U+266B at 48 pt light in the tertiary label colour, centred. | As above |
| `IconGlyphs.h` | 32 | M | `src/Core/IconGlyphs.h` | `NSString` table. Becomes UTF-8 `const char *`, null for id 0 and ids past the table. `Core/StatusLineModel.h` mirrors the ids (`Icon`, `kKnownIconCount` = 9): use it and `static_assert` the table's size. Callers: `SimPlaylistView.mm` (2), `+Rows.mm`, `StatusPill.mm`, `StatusPopover.mm`, `OpenPathProbe.mm`; keep an `NSString` wrapper for them. | None direct; drawn in the view and pill tests |
| `PreferencesMenu.h` | 37 | N | stays; title to `src/Core/PrefsText.h` | `menuWithPreferences` copies the nearest `NSMenu` up the view chain. Only `kPreferencesMenuTitle` is portable. | None; the probe reads the menu |
| `JLFileInfoView.h` | 88 | S | stays; document types to `src/Core/FileInfoDocument.h` | View interface. The rule "a cut value copies whole" is portable. | `JLFileInfoViewTests.mm` (180) |
| `JLFileInfoView.mm` | 453 | S | `src/Core/FileInfoDocument.{h,cpp}` | About 130 lines move. `shownText` 40-45; `copyTextForSelection` 63-90; menu items and enabling 112-131; `layoutParts` 253-275 (needs the caption and empty-label heights as inputs); empty/filled part states 335-369; the run list, name column width (48 to 160, plus 12) and spacings in `attributedTextFor:` 371-450. Fonts, colours, `NSTextView`, glass and drawing stay. | As above |
| `JLFileInfoController.h` | 52 | N | stays | `NSViewController` declaration. | Probe trial `fileinfo` only |
| `JLFileInfoController.mm` | 322 | S | `src/Core/FileInfoPanelState.h`, `src/Integration/FileInfoPanel.{h,cpp}` | Core, about 60: which events queue a pass 142-172, one pass per turn, dirty while hidden, caption only when nothing changed 201-256. fb2k, about 75: finding the focus in the selection, playing track, facts, model 226-268, the settings read 179-194, the test for the shown track in a change list 159-164, asking the resolver again for a `mac-volume` path at Show in Finder 281-289 (Mac only in effect). Native: pasteboard, Finder, notifications, date text. | `FileInfoModelTests.cpp` for the model; none for the pass rules |
| `JLSearchBar.h` | 76 | N | stays | `NSSearchField` view interface; already uses `SourceKey` from core. | `JLSearchBarTests.mm` (245) |
| `JLSearchBar.mm` | 256 | S | `src/Core/SearchFieldState.h` | About 55 lines move. `hasComposedCharacters` 170-180 (needs grapheme clusters); report each change once and tell composition changes 157-163, 183-209; the key decisions 224-254, with the key and caret facts as inputs. Field editor, marked text, focus and placement stay. | As above |
| `JLSearchController.h` | 168 | S | stays; rules text to `src/Core/SearchElementModel.h` | The comment is the element's specification and should move with the model (about 70 lines, with the result line of `JLSearchProbeRows`). | Probe trial `search_flow` only |
| `JLSearchController.mm` | 1694 | S | `src/Core/SearchElementModel.{h,cpp}`, `src/Integration/SearchElementHost.{h,cpp}` | About 910 lines to core, 110 to fb2k. See "The search controller". | None. Probe `search_flow` (with its `instant_*` steps) |
| `JLSearchResultsView.h` | 127 | S | types to `SearchSession.h` and `src/Core/SearchResultsModel.h` | Item type, row state and `usable` repeat `SearchSession`'s; `JLSearchResultVerb` repeats `SearchRowVerbs::Verb`. | `JLSearchResultsViewTests.mm` (680) |
| `JLSearchResultsView.mm` | 805 | S | `src/Core/SearchResultsModel.{h,cpp}` | About 255 lines move. See "The results view". | As above |
| `JLSearchStripView.h` | 109 | S | `src/Core/SearchStripLayout.h` | `JLSearchStripLine` and `JLSearchStripMenuItem` are plain structs in class form. | `JLSearchStripViewTests.mm` (267) |
| `JLSearchStripView.mm` | 455 | S | `src/Core/SearchStripLayout.{h,cpp}` | About 140 lines move. What each line shows (text, lit, wrapped, which buttons) 215-234; the menu's items 419-437; icon room 179-182; prompt and line heights 258-279; spoken text 287-295; button placement 320-330; tooltip rects 333-345; the whole of `placeLines` 354-386; `lineIndexAtPoint` 392-402; which click counts 411-417; style range 168-171; icon names. Text and control sizes come in as measurements. | As above |

No file in the slice is class P, and none is wholly F.

### The search controller

`JLSearchController.mm`, by what each part becomes.

**Core, `SearchElementModel`:**

| Methods | Lines | Content |
|---|---|---|
| `PendingAction`, `ShowOrigin`, tags, `sameItem`, ivars | 58-130, 217-265 | The state. `rowVerbOf`, `itemTypeOf`, `rowStateOf` go away with the duplicate enums. |
| `readSearchSettings`, `reopenSession` | 465-535 | Menu model; what a changed split resets, and in which order |
| `placeSubviews` | 555-569 | Field, strip, rest |
| `scheduleRefresh`, `focusMoved` | 579-622 | One refresh a turn; focus read again a hop later |
| `applyCover`, `refreshResults`, `refreshStrip`, `refresh` | 624-686, 1199-1246 | Cover rule, item list, kept selection, strip lines, order of the four steps |
| `instantConditions` to `leaveBrowserToUser` | 688-825 | Instant mode: settle scheduling, owed settles, typing pause |
| `stopWatchingInput`, `inputSeen:`, end of `countBrowserInput:` | 841-850, 862-865 | When input is watched; which input drops a navigation; the count. The host answers "was it in a Browser panel" |
| `pageUnanswered` | 947-951, 421-424 | Set when a navigation found no panel, cleared when the element is seen again |
| `stepBy:key:` to `tracksFromField:` | 867-943 | Down, Up and Tab in the field |
| `navigateTo:` to `navigationEnded:` | 953-1036 | Navigation tokens and when input drops one |
| `resultsToField` to `textChanged:` | 1052-1190 | Marks, clicks, arrows between sources, edits |
| `returnPressed` to `usableIndexOf:rowId:` | 1248-1509, less the drag writer | Return, verbs, outcomes, notices, the Browsing prompt and its replay |
| `backFromBrowser`, repeat rule | 1511-1535 | Where Back lands |

**fb2k, `SearchElementHost`:** `selectInBrowser:` 1039-1050, `browserHasFocusItem`, `browserHasTracks` and
`putBrowserFocusItemFirst` 1569-1591, `browsingOn`, the settings reads and writes, and the source of a drag's track facts.

**Native:** `JLSearchRootView` 134-211, `loadView` wiring 318-435, the two `NSEvent` monitors (installing, removing and hit testing in
829-865 and 1540-1567; their decisions are core), the drag
item 1344-1369, pasteboard, beep, first responder, alpha and accessibility hiding, notifications, probe accessors.

**Shape.** Give the model a host interface that it calls synchronously. Don't make it return a list of effects:

- The code reads results in the middle of a step: `focusFirstRow` uses what `makeFirstResponder:` returned, and `_bar.hasFocus` is
  read right after a focus change.
- Focus calls re-enter through `onFocusChanged` before they return. `SetFocus` on Windows does the same.

Suggested interface: `after(ms, fn)`, `nextTurn(fn)`, `focusField(keepText)`, `focusRows()`, `focusBrowser()`, `fieldHasFocus()`,
`rowsHaveFocus()`, `fieldText()`, `composing()`, `setCovered(bool)`, `browserVisible()`, `elementVisible()`, `beep()`,
`announce(text)`, `watchBrowserInput(bool)`, `watchDeleteRepeats(bool)`, `askForPage()`.
The session goes behind a second interface with `HostSession`'s methods, so tests can script outcomes.

**Lifetime.** Every deferred call and session callback holds the controller weakly and does nothing once it is gone. The model
needs the same: a liveness token checked by `after`, `nextTurn` and the session's callbacks. A raw `this` in them would crash when
a layout closes the element with a timer out.

### The results view

| Methods | Lines | Moves as |
|---|---|---|
| `setItems:`, `selectIndex:notify:` | 179-221 | Selection rules; the model returns "changed" and "tell", the view posts accessibility and scrolls |
| `contentHeight`, `frameOfItemAtIndex:`, `itemIndexAtPoint:` | 223-236 | Row geometry and hit testing |
| `rightPartsOf:`, second text, placeholder bars | 250-270, 303-304, 315-324 | Row layout from measured text widths |
| `placeParts` height rule, `placeToolTips` choice | 657-664, 381-390 | Rows as tall as the clip at least; a tooltip only on a row's badge that has a note |
| `rowElements` choice | 561-578 | The accessible items: usable ones only, with label and frame |
| `drawRect:` choices | 326-377 | A paint plan per line: text role, inset, dimmed, selected |
| `moveSelection:`, `moveToSource:` | 410-441 | Arrow keys |
| `keyDown:`, `mouseDown:`, `mouseDragged:` | 443-523 | A neutral key and press in, an action out; 4-point drag start |
| `selectFirstUsable`, `selectFirstUsableOfSource:` | 683-698 | First usable item |
| `durationText:`, `accessibilityLabelOf:` | 787-803 | Text |

`SearchSession::firstUsable` and `nextUsable` already implement the first-usable search and the up/down step. They are tested, but
nothing in `src` calls them: the view has its own loops. The model should use those two and the loops should go.

## Behaviour that must not change

**Strings**

- **Selection offsets are UTF-16.** `copyTextForSelection`, the caret-at-end test (`caret.location == string.length`) and the
  strip's suffix cut use `NSString` units. The File Info document should record run offsets in UTF-16 units: both `NSTextView`
  and Windows text controls use them. UTF-8 offsets would break copying after any non-ASCII character.
- **Three ways to count characters.** The 4,000 limit of a File Info value is UTF-8 code points. Instant's two-character minimum
  is composed character sequences: one CJK character, `e` plus U+0301, or U+1D11E each count as one. Offsets are UTF-16.
- **Two trims.** `returnPressed` and `hasComposedCharacters` trim Unicode white space and newlines (`NSCharacterSet`).
  `LocalQuery::normalize` trims and collapses ASCII white space only. So Return does nothing for a field holding only U+00A0 or
  U+3000, though the session has a non-empty text. Don't replace one with the other.
- **Two UTF-8 conversions.** The search controller's `stringOf` stops at a NUL byte; the File Info ones keep it. Both give an
  empty string for invalid UTF-8. In the other direction, text `UTF8String` can't convert becomes `""`.
- **No normalization and no collation** in this slice. Row ids and texts compare byte for byte. Folding and NFC live in
  `SearchFold.mm` and `TrackPathKey.h`.
- **Copying a selection in File Info gives two kinds of text.** A cut value is copied as stored, its `\r\n` and tabs included, once
  however little of it is selected. A value shown whole is copied as shown: line breaks as `\n`, tabs already turned into spaces.
  Several selected ranges are joined by `\n`.
- **Exact text:** U+2028 for line breaks inside a File Info value, `\r\n` replaced before `\n` and `\r`, tab to a space; three spaces
  before a row's second text and " · " inside it; "↵" (U+21B5) at the end of the marked line, dropped when spoken, and said as
  "Return" elsewhere in the line.
- **Durations differ on purpose.** Result rows round (`lround`, so 59.6 s is "1:00"; NaN, 0 and less give ""). File Info's Length
  floors. Don't merge them.
- **Dates** in File Info use `NSDateFormatter`, medium date and medium time, user's locale, made once per panel.

**Order and timing**

- `applyCover` moves focus to the field before it hides the rows. `backFromBrowser` focuses the field, then covers, then focuses the
  row. `reopenSession` gives the new session its text before the old one closes, so Local's corpus survives.
- `refreshResults` sets the items first, which may keep the old index, and then sets the selection from the focused item. Setting
  the selection from code doesn't tell the element; keys and clicks do.
- Session callbacks arrive a turn later, never inside the call. `_showToken`, `_edits`, `_settle` and `_browserInput` decide what is
  out of date. Timers are never cancelled: 300 ms for the settle, 300 ms for the typing pause, 150 ms for the spinner.
- A settle's or navigation's write is checked again on main immediately before it happens, so a click never lands on a list that
  changed under it.
- New items clear a press waiting to become a drag.
- `selectIndex:notify:` scrolls to the item even when the selection didn't change, so each refresh with a focused row scrolls it back
  into view; and with `notify` it tells the element even when unchanged, so a click on the selected row marks its source again.
- A double-click acts at `clickCount >= 2`, so a third quick press acts again. A Windows class with `CS_DBLCLKS` gets the second press as
  `WM_LBUTTONDBLCLK` in place of a button-down and the third as a plain one: both need a click count of our own.
- A click on a source's header takes no focus by itself. In Instant the focus stays where it was.
- Keys in the rows: Shift+Up and Shift+Down move as without Shift, Shift or Option with Left or Right is passed on, Option+Q is passed
  on, anything with Command or Control is passed on.
- In the field, a held Down does nothing, a held Up only with several sources; Left or Right held never moves the mark.
- Marked text is already in the field's text while composing, but it isn't reported as a change until the commit.
- `browsingOn` is false until the play router's first hop has run, and changes a hop after the key is written.
- File Info: a moved focus queues a pass only with two or more tracks selected, playback only with none. The changed-tracks list is
  searched by binary search and must stay sorted by handle pointer. After `on_quit` a queued pass reads nothing from the host.
- Marking a source by a click on its header doesn't hide the results at once, in Instant either; the settle does later. If the
  click did, the second press of a double-click would reach the Browser underneath and play a track.

**Stored settings and names.** Read or written from here, with no format of their own:

| Key (prefix `foo_simplaylist_mac.`) | Values |
|---|---|
| `search_mode` | 1 is Instant, any other value Preview |
| `search_split_local` | 0 or 1 |
| `search_display_style`, `display_style` | -1 for "Same as Playlists" in the first; styles 0, 1, 2 |
| `glass_background`, `display_size` | bool; 0 to 2, clamped |
| `jl.browsing.enabled` (suite key, no prefix) | on only at 1 |

Layout names `jl_search` and `jl_fileinfo` are exact and case-sensitive. Layout parameters: `jl_host`, `jl_slot`, `jl_chrome`,
`jl_style`, `jl_browser`; a value that isn't a string is skipped. Element GUIDs are in `SearchElement.mm` and `FileInfoElement.mm`.
There is no JSON in this slice.

## Dependencies on other components

- **JL Shell:** hosts `jl_fileinfo` as an inspector tab and `jl_search` as its Browser page, both by layout name, and answers `kJLSearchPageRequest`
  (`shared/jl_search_page.h`), posted with the window as its object.
- **Tidal and Cloud Streamer:** only through `HostSession`, over `shared/jl_source_api.h`.
- **Play router:** `shared/JLPlayRouterCore.h`, through `PlayRouterService`.
- **Drags** into Playlist Organizer and other panels: `shared/jl_pasteboard.h`'s entity list, through `DragSourceBuilder`.
- **Decorations:** `jl_icon_id` in `shared/jl_decorator_api.h` indexes the glyph table and is append-only.
- **Look:** `shared/UIStyles.h`. Its size tables (row, header, font sizes) are portable and belong in core; its colours aren't.

Within SimPlaylist, other slices must deliver these first or together:

| Needed | Problem |
|---|---|
| `Integration/SourceHost.h` | `HostSession`, `ShowOutcome`, `HostLine` and `HostNavigation` have no Apple types, but the header includes `VolumeLocality.h`, which includes `sys/mount.h`, `sys/param.h` and `unistd.h`. The plain types need a core header (`SearchHostTypes.h`), with `HostFileStats` split from the volume code. The `.mm` uses `dispatch_async` and `dispatch_after` for its hops and deadlines. |
| `Core/SearchSession.h` | Includes `strings.h` for one `strcasecmp`. |
| `Core/PanelHostParams`, `SearchHostParams` | Logic is C++; only the `NSDictionary` readers aren't. Needs a key/value entry point. |
| `Core/FileInfoModel.cpp` | `gmtime_r`; `folderOf` and `fileNameOf` split at `/` only. |
| `Core/BrowserLinks.h`, `PlaylistCommands.h` | `navigateTo:` takes the first; `forgetPushedFocusIn:` is Objective-C in the second. |
| `UI/SimPlaylistMenuSearch.h` | The registry that finds a window's search element is AppKit; its step rules are plain enums inside it. |
| `SimPlaylistController+Binding.h` | `SimPlaylistVisibleBrowserPanelExists` and `SimPlaylistViewIsInBrowserPanel` walk `NSView`s. Instant, navigation and the input count depend on both; Windows needs a panel registry that answers them. |
| `Integration/FileInfoReader` | `FileInfoWatch` and `readTrackFacts` are cross-platform SDK code in a `.mm`: the guard uses `@try`, and `readTrackFacts` takes a native path only when it starts with `/`, so on Windows every file would lose Folder, File name, Size, Modified and Show in Explorer. `dragNativePath` has the same test for `mac-volume` paths. |
| `Integration/SDKGuard.h` | `runGuarded` takes a block. |
| `Core/ConfigHelper.h`, `Integration/SimPlaylistSettingsLoader` | Settings reads and writes; the stores post `NSNotificationCenter` notifications. |
| `Integration/PlayRouterService`, `SdkPlaylistHost.h` | `browsingOn`, `storeBrowsingMode`, `findRole`, `refAt`. `PlayRouterService.h` has no Apple types. |
| `Integration/DragSourceBuilder.h`, `DragNativePath.h`, `UI/SimPlaylistDragItem.h` | A row's drag: the entity list is an `NSArray`, the promise an `NSPasteboardWriting`. |
| `SimPlaylistController` | The embedded Browser: `backToResults`, `switchSource`, `toField`, and its playlist view for focus. |

## Facilities needed

1. **Main-thread scheduling:** `nextTurn(fn)` and `after(ms, fn)`. The SDK has `fb2k::inMainThread` and `fb2k::callLater`; whether their
   ordering matches `dispatch_async` on Mac is unchecked, so keep the current calls there behind the interface.
2. **UTF-8 to UTF-16** conversion with lengths, and with the invalid-input results above.
3. **Grapheme cluster count** and Unicode white-space trim. Only "at least 2" is asked, so a small interface is enough: native on
   each side, or a shared table checked against the cases in `testCharacters`.
4. **Geometry values:** point, size and rect of `double`, top-left origin. Every view in this slice is flipped already.
5. **Text measurement** passed in as numbers or a callback (width of a string in a role; height at a width).
6. **Neutral input events:** key, character without modifiers, shift/alt/ctrl/command, repeat, down or up; and a mouse press with
   position, button and click count.
7. **Settings access** by key, a settings-changed signal, and a Browsing-changed signal, in place of `NSNotificationCenter`.
8. **Local date text** from Unix seconds (`DateFormatter` in `FileInfoModel.h` is already the hook).
9. **Exception guard** without blocks, in place of `runGuarded`'s `NSException` half.
10. **Liveness token** for deferred calls, in place of `__weak self`.
11. **Browser panel queries:** whether the user can see a Browser panel, and whether an input's target is in one.
12. **Native path helpers:** folder, file name and "is a local file" for both `/a/b` and `C:\a\b` and `\\server\share`.
13. **Portable replacements** for `strcasecmp`, `strncasecmp` (ASCII only) and `gmtime_r`.

## What the Windows version must supply natively

- **Two UI elements** registered with the SDK's Windows `ui_element`, with a per-instance configuration in place of layout parameters.
- **Search field:** an edit control with a clear button, IME composition state (`WM_IME_*`), Esc, Return, Tab and arrow handling, and
  focus reporting.
- **Strip and results:** Direct2D and DirectWrite painting, scrolling, tooltips, segmented style icons, spinner, context menu.
- **File Info text:** a read-only selectable control with a hanging indent at the name column. How it stores U+2028 and paragraph
  ends must be checked against the UTF-16 offsets before choosing it.
- **Covering the Browser.** On Mac its root goes to alpha 0 and stays "visible". On Windows the results window can sit above it, but
  the Browser must still count as visible to the Instant and navigation rules, and be left out of UI Automation.
- **App-wide input watching** in place of `NSEvent` monitors, for example the SDK's `message_filter`. Two uses: counting input in
  Browser panels, and swallowing Backspace repeats after Back.
- **Accessibility:** a UI Automation list with only usable rows, selection and focus events, and an announcement of the marked line.
- **Drags:** an OLE data object with files and the JL entity list. Mac-volume promises have no Windows counterpart.
- **System actions:** clipboard, "Show in Explorer", beep, open Preferences.
- **Looks:** solid backgrounds; no glass option.

Key choices for the user: Option+Return would be Alt+Enter, which arrives as a system key; Cmd+F and Cmd+Shift+F would be Ctrl+F and
Ctrl+Shift+F. Q is matched by the typed character, so it depends on the keyboard layout on both platforms.

## Suggested order of extraction

Each step leaves the Mac component building and its tests passing. Existing view tests keep their cases, as proof that the view
behaves the same, but each new `.cpp` a view needs must be added to its test's `TEST_DEPS` line or the test won't link. Step 2
also has to rename the enums in `JLSearchResultsViewTests.mm` and `OpenPathProbe.mm`; pure cases are added as `.cpp` tests.

1. **Small tables.** `IconGlyphs` to UTF-8 with an `NSString` wrapper; the Preferences title; `UIStyles` size tables. Test: every icon
   id, 0, and one past the end.
2. **One set of item types.** Drop the repeated enums in `JLSearchResultsView.h` for `SearchSession`'s and `SearchRowVerbs`'. Use
   `firstUsable` and `nextUsable` in the view.
3. **`SearchResultsModel`:** geometry, hit test, selection, source steps, key and press actions, durations, labels. Port the
   cases of `testFrames`, `testSelection`, `testKeys`, `testSourceKeys`, `testVerbs`, `testMouse` and `testDurations`.
4. **`SearchStripLayout`:** lines and menu items as structs, layout from measurements, hit test, spoken text.
5. **`FileInfoDocument` and `FileInfoPanelState`:** runs with UTF-16 offsets, copy, column width, pass rules. Then `FileInfoPanel` in
   fb2k. After this `jl_fileinfo` is the smallest complete element to try on Windows.
6. **`SearchFieldState`:** change reporting, composition, key decisions, with the grapheme count injected.
7. **`SearchHostTypes.h`** out of `SourceHost.h`, no change in behaviour. Needs the slice that owns `Integration`.
8. **Tests before the controller moves.** Write down the present order of calls for the cases in "Order and timing", and record a
   `search_flow` probe run as the baseline.
9. **`SearchElementModel`, in four commits:** (a) cover, results and strip refresh; (b) Return, verbs, notices, prompt and replay;
   (c) Instant and the field's walk; (d) navigation and Back. After each one the controller forwards to the model and keeps no
   second copy of the state. Run `search_flow` again after each.
10. **`SearchElementHost`** in fb2k: Browser playlist focus and selection, settings, Browsing.

Steps 1 to 6 don't depend on other slices, except that `IconGlyphs` callers are in the second UI slice. Steps 7 to 10 do.

**Project files.** `generate_xcode_project.rb` globs `src/Core`, `src/UI` and `src/Integration` without subfolders, and `run_tests.sh`
finds a test's module in `src/Core` by name. New files there need only `--regenerate`; a shared folder elsewhere needs both scripts
changed first. Add each new core file to `check_sdk_free.sh`'s plain C++ list. That check runs on Apple's toolchain and doesn't catch
POSIX headers such as `strings.h`, so a Windows compile is needed too (the branch's CMake toolchain, commit `492ccaa1`).
