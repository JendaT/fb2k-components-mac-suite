# The view boundary

What sits on each side of `SimPlaylistView`, and what crosses: the view draws the rows, takes the mouse, the keys and the
drags, sizes its own document and places its viewport, with no foobar2000 SDK. It asks a data source for what the rows show,
and tells a delegate what the user did. What the user did to the playlist goes through `PlaylistCommands` to the host, behind
`PlaylistEditHost`. This describes the code as it is; how it got here is in `docs/DEVLOG.md`, "Phase 4: the view boundary", and
the design in `code-reviews/2026-11-05-v2/p4-design.md`.

Elsewhere:

- `docs/LARGE_LIST_RENDERING.md`: the row model, the draw, opening a playlist, and the frame and viewport from the session's side.
- `docs/ART_LOADING.md`: what the data source's art methods do behind the view.
- `docs/OPEN_PATH_PROBE.md`: the trials that drive the view, the list-operations trial among them.
- `docs/DISPLAY_STYLES.md`: Rows and Grid, the one-line guards that hand List's methods to them, and Grid's geometry.

## Where the code is

| File | SDK | What it does |
|---|---|---|
| `UI/SimPlaylistView.{h,mm}` | no | The rows, the input, drags in and out, the frame, the viewport by playlist index. Declares both protocols |
| `UI/SimPlaylistView+Styles.h` | no | Phase 6: the view's display style state (a class extension) and each style's entry points (a category per style), which `SimPlaylistView.mm`'s one-line guards call |
| `UI/SimPlaylistView+Rows.mm` | no | Phase 6, Y6: the Rows style's draw, art plan and cell column. Linked wherever `SimPlaylistView.mm` is |
| `UI/SimPlaylistView+Grid.mm`, `Core/GridLayout.h` | no | Phase 6, Y9-Y12: the Grid style's geometry, viewport, draw, art plan, input and drops, with its pixels from `GridLayout`. Linked wherever `SimPlaylistView.mm` is |
| `UI/SimPlaylistView+Links.{h,mm}`, `Core/BrowserLinks.h` | no | The Artist, Album, Date, Genre and BPM links (unified-search S43, K6, S48): hover, cursor, clicks and the wait for the double-click interval, by `BrowserLinks`' rules. Linked wherever `SimPlaylistView.mm` is |
| `UI/SimPlaylistView+Edit.{h,mm}`, `UI/SimPlaylistTagEdit.h`, `Core/TagEditRules.h` | no | In-place tag editing (S47): which text a press is on, the request for its tag, the field and its end; what the delegate answers with; the rules. Linked wherever `SimPlaylistView.mm` is. `docs/TAG_EDITING.md` |
| `UI/SimPlaylistController+TagEdit.{h,mm}`, `Integration/TagWriter.h`, `core/simplaylist/fb2k/TagWriter.{h,cpp}` | header no, .mm yes; yes | The delegate's side of an edit: what the file holds and whether it can be edited, the save; the one place that writes a tag |
| `UI/SimPlaylistStyleMenu.{h,mm}` | no | Phase 6, Y13-Y14: the Display Style menus and the live preview's menu delegate; the controller is its host |
| `UI/SimPlaylistView+ListParts.h`, `UI/SimPlaylistViewDrawing.h` | no | Phase 6: List's private methods the style files reuse (declarations only), and copies of the file-static drawing helpers they need. Imported by the style files only |
| `UI/IconGlyphs.h` | no | The text glyph for each `jl_icon_id`, which List's decoration gutter and group badges draw. Foundation only (P9-S, S2) |
| `UI/SimPlaylistStatusPill.{h,mm}`, `UI/SimPlaylistStatusPopover.{h,mm}` | no | The status pill over a panel's list, a sibling of its scroll view in the root, and the popover listing a provider's operations; `Core/StatusLineModel.h` decides what they show (P9-S, S4) |
| `UI/SimPlaylistDropPayload.{h,mm}` | no | What a drop brings, read from its pasteboard; the drag payload and its archive; the pasteboard types |
| `UI/SimPlaylistDragItem.{h,mm}` | no | One track on a drag's pasteboard, its promise, and what a drag start builds (`SimPlaylistDragSource`, `SimPlaylistDragStart`) |
| `UI/AlbumArtPlaceholder.{h,mm}` | no | The cover drawn while one is coming; `Core/AlbumArtCache` hands out the same instance |
| `Core/PlaylistCommands.{h,mm}` | no | What a panel does to the host's playlist when the user acts on the list on screen |
| `Core/PlaylistEditHost.h` | no | What those commands ask of the host and do to it |
| `Core/PlaylistActionPlan.{h,cpp}`, `Core/ReorderPlanner.{h,cpp}` | no | The decisions a command takes before it writes: removal and focus, locks, a local drop, a queue replay, an import's place, a reorder |
| `UI/SimPlaylistController.{h,mm}` | header no, .mm yes | The panel: the delegate, the session's side, the wiring |
| `UI/SimPlaylistController+Status.{h,mm}` | header no, .mm yes | The panel's side of the status line: its draw order at the first draw, its facts for the panel rule, its pill made at the first line, the pill's delegate (P9-S, S5) |
| `Integration/StatusHost.{h,mm}` | yes | The status line host: the `jl_status_provider` services read on main, one pill per process on the panel the rule chooses (P9-S, S5) |
| `UI/SimPlaylistRowProvider.{h,mm}` | yes | The data source: covers and the art plan, decorations, column values |
| `Integration/SdkPlaylistHost.{h,mm}` | yes | `PlaylistHost` and `PlaylistEditHost` on `playlist_manager_v5` |
| `Integration/DragSourceBuilder.{h,mm}` | yes | The delegate's drag source: payload, paths, file writers and promises from a capture |
| `Tests/FakePlaylistHost.h`, `Tests/ViewFixtures.h` | no | The fake host, and the view suites' fake data source, fake delegate, fake drag information and window-less host |

## The data source

`SimPlaylistViewDataSource`, eight methods, all `@required`. Asked while drawing, so each answer comes from memory. Every index
is a playlist index unless it says otherwise. With no data source, rows draw with no text, covers as the placeholder, and no
decorations. In the app it's the panel's `SimPlaylistRowProvider`, which the controller sets in `-loadView`.

| Method | Asked | Answers |
|---|---|---|
| `playlistView:columnValuesForIndex:` | When a draw first needs a row's text. The view caches it in an `NSCache` (count limit, evicts under pressure) and may ask again at any time; `-clearFormattedValuesCache` makes it ask again for every row | One string a column, or nil: no text, asked again at the next draw |
| `playlistView:rowsTextForIndex:` | Only by a Rows draw (p6-design Y5, drawn since Y6), for the track rows the draw's rect meets and not in a draw that stays inside the covers' cell column, never by List's. Cached as the column values are, in the view's own `rowsTextCache`, which `-clearFormattedValuesCache` empties too | Title and artist, then a value for each of Rows' columns (K3, unified-search S44; the length alone with nothing stored), each but the title possibly empty; or nil: no text, asked again at the next draw |
| `playlistView:albumArtForGroupAtIndex:` | For each group whose cover a draw shows, by its first track's index: in Rows once per group a draw, however many of its track rows show it; in Grid once per detected tile whose cover the draw meets; never for an estimated group | The image, the placeholder while it's coming, or nil for none |
| `playlistView:prepareArtForGroupRange:visibleGroupRange:layoutGeneration:` | Every draw, before any art is looked up. Group indices, detected groups only: what's in view and a screen each way, and the part in view. `layoutGeneration` moves on with every reload | Nothing: the provider plans the art cache's loads from it |
| `playlistView:rowDecorationForIndex:` | Only while `decorationsEnabled` | A cached row decoration, or nil |
| `playlistView:groupDecorationForGroup:` | Only while `decorationsEnabled`, by group index | A cached header badge, or nil |
| `playlistView:prepareDecorationsForRowRange:` | Only while `decorationsEnabled`, once a draw, display rows in view plus an overscan | Nothing: the provider queries its providers off main for what isn't cached |
| `playlistView:prepareDecorationsForGroupRange:` | Only by a Grid draw (phase 6, D194) while `decorationsEnabled`: the detected groups of the tile rows the draw meets and one tile row each way, and the open group when the draw meets its header. Grid's model has no header rows, so no row range names a group. Never by List or Rows | Nothing: the provider prepares each group's decorations as for a header row, for the badge `groupDecorationForGroup:` then gives |

## The delegate

`SimPlaylistViewDelegate`, 26 methods `@required` (S47) and three `@optional`. Every index is a playlist
index. With no delegate the view still selects, focuses and scrolls, starts no drag, and passes Space and the key
equivalents it would take to super. In the app it's the controller, which sets it in `-loadView`.

| Method | Sent | The controller |
|---|---|---|
| `playlistView:selectionDidChange:` | The user changed the selection; never for `-applySelection:` | `-pushSelection:focusAfterHop:`, focus read after the hop |
| `playlistView:activateIndex:` | A double-click on the track the second press was on, Return or keypad Enter on the focus; no key repeat | `-activateIndex:preserveQueue:` with the setting |
| `playlistView:pressedTrackAtIndex:` | At a press, and again after the playlist changes (`-tracksMayHaveChanged`) | `-pressedTrackAt:`: a token equal under `isEqual:` while it's the same playlist and track |
| `playlistView:contextMenuForIndices:atPoint:` | A right-click or Ctrl+click, after the row under it is selected | The context menu, for the handles at those indices in the active playlist |
| `playlistView:removeIndices:` | Delete, Backspace, forward delete, with the view's own selection set | `-removeIndices:` |
| `playlistView:queueIndices:` | Q, once a press, with something selected | `-queueIndices:` |
| `playlistView:didReceiveDrop:atInsertionIndex:` | Every drop the view reads, as `SimPlaylistDropPayload` read it, a Refused one too (the view then returns NO); -1 for the end | Prints the drop's notes, then the command for its kind (below) |
| `playlistView:dragSourceForIndices:` | A drag start past its threshold, before any session or event; nil, no drag | `-captureIndices:`, then `buildDragSource` from that capture (`DragSourceBuilder.h`) |
| `playlistView:didChangeGroupColumnWidth:` | Ctrl+scroll asks for a width | The columns controller, which writes `groupColumnWidth` back |
| `playlistViewRequestsUndo:`, `playlistViewRequestsRedo:` | Cmd+Z, Cmd+Shift+Z, while the view is first responder | `-undoPanelPlaylist`, `-redoPanelPlaylist` |
| `playlistViewRequestsPlayPause:` | Space, once a press | `SdkPlaylistHost::togglePlayPause` |
| `playlistView:handleReturnWithModifiers:focusIndex:` | Option+Return or Option+keypad Enter (Option alone of Cmd, Shift, Option and Control), once a press, before the view's Return; never for another modifier (phase 7, W16, K14) | `-mayShowInBrowser`, then `-showIndices:` with the view's selection and YES (Show in Browser); NO with Browsing off or in the Browser, and the view goes on as for Return, which is all the key did before |
| `playlistViewRequestsFind:` | Cmd+F, while the view is first responder | The panel's find bar (`SimPlaylistController+Find.h`, H4) |
| `playlistView:requestsFindNextBackward:` | Cmd+G, Cmd+Shift+G, while the view is first responder | The find bar's next or previous match; NO while it's closed lets the menu bar try |
| `playlistView:visibleWidthDidChange:` | The clip shows a new width, once a change, never for height alone (below) | The columns' `-refitIfClipWidthChanged` |
| `playlistView:prepareTagEditOfColumnId:pattern:atPlaylistIndex:completion:` | A click on a text has waited out the double-click interval and is to edit its tag (S47). The view takes one answer, within two seconds; nil, not editable | `-prepareTagEditOfColumnId:pattern:atIndex:completion:`: the stored tag, read on a worker |
| `playlistView:tagEdit:isAtPlaylistIndex:` | With a field open, after the playlist may have changed (`-tracksMayHaveChanged`); NO closes it unsaved | `-tagEdit:isAtIndex:`, by the track's handle |
| `playlistView:saveTagEdit:text:` | Return, or the user has left the field; NO, the text is refused, and Return leaves the field open | `-saveTagEdit:text:`, which writes by the track, never by an index |
| `playlistViewDidBecomeFirstResponder:` | Once each time `-becomeFirstResponder` accepts, before the window holds the view as its first responder; never for a resign (phase 7, W6) | The panel side's `followSelection`: Selection Properties follows the first responder (`Core/SelectionHolderPolicy.h`, D209, K10) |
| `playlistViewMovesUpToField:` (`@optional`) | A fresh Up with no modifier and the focus on the first track, in List and Rows (S49); NO, Up as ever | `toField`, which only a `jl_search` element's own Browser has |
| `playlistViewDidFirstDraw:` (`@optional`) | Once in the view's life, at the end of its first `-drawRect:`, an empty list's included; nothing drawn differs (P9-S, S5) | The status category's draw order, and, when the status host wants it, one hop to `simplaylistStatusPanelDrew`: the process's first draw, which enumerates the providers, and every panel once there are any (C7) |

What the protocols leave out, on purpose (design section 1, correction 6):

- **No move or duplicate by index.** A Move or an Option-copy inside a playlist acts on the tracks captured at drag start (M5,
  D18); an index-only command would read the indices again at the drop and lose the identity check.
- **No focus on `selectionDidChange:`.** Cmd+click notifies inside `-toggleSelectionAtIndex:` and sets focus after, so the commands
  read focus after their hop, through the block the controller passes.

**Required means required.** The controller, the row provider and `Tests/ViewFixtures.h` turn `-Wprotocol` into an error, so a
method left out of any of them, or added to a protocol without them, fails the build. The view calls each method with no
`respondsToSelector:`; a nil data source or delegate is the only optional case, apart from `playlistViewDidFirstDraw:`, the
delegate's one `@optional` method, which the view asks about first (P9-S, S5: the controller's status category implements it,
the fake delegate counts it).

**One notification, beside the delegate.** The view posts `SimPlaylistViewRevealedNotification` (`Core/SimPlaylistNotifications.h`),
with itself as the object, when it can be seen where it couldn't: from `viewDidUnhide` (a hidden ancestor shown again, as a
shell page is) and from `viewDidMoveToWindow` (put back into a window, as a tab view's tab is), each only with a window and
nothing above it hidden. Neither opens a playlist, so neither reaches the panel's `landed()`. The welcome sheet's coordinator
observes it while the sheet is unanswered (p8-design L8), and the status line host once it has found a provider (P9-S, S5:
the panel rule applied again a hop later); nothing else does, so the controller and the delegate are as they were. Every
suite that links `SimPlaylistView.mm` lists `src/Core/SimPlaylistNotifications.mm` in its `TEST_DEPS`.

**State the controller writes into the view:** `-applyDisplayLayout:` (the rows, once per push), `-applySettings:`, `columns` and
`groupColumnWidth` (the columns controller is their one writer), `-applySelection:` and `focusIndex` from the host,
`playingIndex`, `echoIndex` (W17: the Browser's row Now Playing plays, -1 for none), `playlistToken` (the playlist's ref as text,
opaque to the view, changed only on a switch), `decorationsEnabled`
and `decorationGutterWidth`, and `-tracksMayHaveChanged` and `-dropPress` for the press it holds,
and `-cancelPendingLink` and `-closeTagEdit` (S47: a playlist switch and the quit) for a click that waits and an open field.

**`glassBackground` means no fill of its own** on the view and header bar. The controller passes that decision
separately from `glassFinish`, which controls highlights on selections, artwork and the column header. The shell
can supply a backdrop even with Glass off. Reduce transparency disables both flags. See `docs/SHELL_HOSTING.md`.

**The header and the view hold the display list** (`Core/ColumnFitter.h`): the columns controller hands both the fitter's
`displayColumns`, with the stored list's order and count, so their column indices are indices into the shown columns
(`_columns`; the saved layout may also hold hidden ones). In classic it is the
stored array itself; in the shell only the fill column is a copy, whose width takes the spare room and is never stored.
Neither writes a width: a drag tick goes to the columns controller, which writes the stored object, and the fill column's
resize handle is locked (the header's `lockedColumnIndex`).

## PlaylistCommands and its gate

`PlaylistCommands` (`Core/PlaylistCommands.h`) is one a panel, owned by its controller, main thread only, Foundation and no SDK.
Everything a panel does to the host's playlist when the user acts on the list goes through it: the selection push and its
focus echo, the press's token, the host's selection and focus read for the view, undo and redo, the double click, the queue,
the remove, the context menu's Sort submenu and its sort, reverse and randomize, a drag's capture and its drop in this process,
and the drops from elsewhere. Each moved verbatim from the controller, the menu or the view: the same checks, the same host
calls in the same order, quirks kept.

It's made with:

- **the host**, as `std::shared_ptr<PlaylistEditHost>`, held by the commands; no hop holds it (the selection push's reaches it
  through a weak self);
- **the playlist on screen**, a block that asks the panel's session each time, so there's no second copy to keep in step;
- **a target**, the panel's playlist, a block asked each time, nil for every panel but a bound one: with nil the panel's
  playlist is the active one, and every command reads and does what it did before phase 7's seam (p7-design 3.3, D206);
- **a hop**, one main-queue turn (`dispatch_async` by default). Hop blocks capture by value: a weak self or the saved queue,
  never a C++ reference. The selection push's holds the commands weakly, so it does nothing once they've gone; a queue
  replay's holds only the saved queue (`QueueSnapshot`), so it runs even after the panel has closed;
- **a log**, a console line as written (`console::info` in the app).

**The gate** (`-gatedPlaylist`): the playlist on screen, while it's the panel's playlist (the target, the active one with
none); nothing otherwise. A user action comes from
AppKit, not the host, so it can land between the active playlist changing and the panel hearing of it, and then the rows on
screen aren't the active playlist's. It's the controller's `-resolvePanelPlaylist:` rule: the panel's ref equals the active ref
(a bound panel's, its target's).
The push checks it again after its hop, with the count; remove checks it again after committing the selection; the drops read
it, and the add lock, when they land.

What doesn't pass the gate, kept as it was:

- **Undo and redo** act on the panel's playlist (the active one with no target) whatever is on screen (M8, D45).
- **`-hostSelection` and `-hostFocus`** read the panel's playlist (the active one with no target), for the view after an
  open or an edit and on the host's selection events.
- **A queue replay** needs no panel and no gate: an entry goes back at its saved place only while that holds the same track
  (`decideQueueReplay`).

Where each user action lands:

| From | Command |
|---|---|
| Click, Cmd+click, Shift+click, arrows | `-pushSelection:focusAfterHop:`; a focus the host reports comes back through `-focusEchoFor:` (one push a playlist, D208) |
| Double-click, Return, Enter | `-activateIndex:preserveQueue:` |
| Q | `-queueIndices:` |
| Delete keys, context menu Remove | `-removeIndices:` |
| Context menu Sort submenu | `-sortMenu` as it's built; `-sortPattern:selectionOnly:` (nil randomizes), `-reverseSelectionOnly:` |
| Cmd+Z, Cmd+Shift+Z | `-undoPanelPlaylist`, `-redoPanelPlaylist` |
| Drag start | `-captureIndices:`, a `SimPlaylistDragCapture` the view keeps opaque |
| Drop of a capture | `-receiveCapture:atInsertionIndex:move:`: nothing, a reorder, or an insert then the source's removal (`planLocalDrop`) |
| Drop of a payload with no capture (another process's panel) | `-insertPaths:atInsertionIndex:`, copy only |
| Drop of foobar2000 locations | `-insertLocations:subsongs:atInsertionIndex:` |
| Drop of files, folders, URLs, TIDAL rows | `-importURLs:atInsertionIndex:keepOrder:` |

The context menu holds the commands weakly. It still collects its handles through the controller and the SDK, and Focus
Playing Now still goes through the controller and the session; only Remove and Sort go through the commands. Space and Cmd+F
don't touch the playlist: Space goes to the host, Cmd+F to the panel's find bar, which reads the playlist and selects.

**The quirks it keeps** are in `BACKLOG.md`, "Found in the phase 4 design read": among them the push's count-only check after its
hop, the undo backup before the empty check, no click-time lock check on Sort, and `planRemoval`'s stale-last clamp.

## PlaylistEditHost and the fake

`Core/PlaylistEditHost.h` is a sibling of `PlaylistHost`, not more of it, so what only reads a playlist (the viewport session and
its test rig) needn't carry the rest. `activePlaylist`, `itemCount` and `focusItem` are on both, so a host that is both has one
of each. Standard types only: `const PlaylistRef &`, `std::optional`, selections as `std::vector<IndexRange>` runs, tracks as
`TrackListPtr`. Main thread only. A ref whose playlist is gone isn't an error: reads say it has nothing, writes do nothing and
say so where they return something.

- **Reads:** the active playlist, a count, the lock mask (`LockFilter`'s bits), selection, focus, the playing item, the tracks at
  given places.
- **Writes:** undo backup, undo and redo restore, selection, focus, remove, reorder, insert (at `InsertionPoint`, worked out when
  it writes), sort by a pattern or shuffle.
- **Tracks and imports:** tracks from locations as they are; `importURLs` and `importPaths`, read in the background and inserted
  into the playlist found by ref once the read is done, where `planImportInsert` says.
- **Playback and queue:** the default action, the queue count, `saveQueue` (a `QueueSnapshot` that replays itself), queue an
  item, play/pause.

**Track identity** is `TrackList::identity(i)` (`PlaylistHost.h`): equal exactly when it's the same host track. In the SDK it's the
handle; in the fake, the location, so identical tracks compare equal there as handles do. The press token, M5's checks and the
move read-back compare by it.

**Two implementations.** `SdkPlaylistHost` (`Integration/`) is both hosts on `playlist_manager_v5`; the controller holds it as
`std::shared_ptr<SdkPlaylistHost>`, the session by reference and the commands as `PlaylistEditHost`. `FakePlaylistHost`
(`Tests/FakePlaylistHost.h`) is both with no SDK: playlists with selection, focus, a lock mask and undo and redo stacks, a queue,
default actions, play/pause and imports waiting to be completed. Every edit-host write goes into `calls` in order, with its
playlist, arguments and outcome, so `Tests/PlaylistCommandsTests.mm` holds each command to the order of its host calls. Where the
fake's focus moves on an insert or a removal follows what p4-base's `--listops` read back from the real host; the header says
which cases are measured and which inferred. The import completion itself (`PlaylistImport.mm`) runs in no suite: the fake's
copy of its rule is what's tested (`BACKLOG.md`).

## The drag payload

A drag from a panel carries, besides each file's writer, one archived dictionary under `SimPlaylistPasteboardType`,
`com.foobar2000.simplaylist.rows`. Other components hard-code that string, so `Tests/SimPlaylistDropPayloadTests.mm` pins it.
`+dragDataWithSourcePlaylist:sourceRef:indices:paths:` builds it at drag start (`DragSourceBuilder.mm`), and
`+internalDataForDragData:error:` archives it with secure coding.

| Key | Type | What |
|---|---|---|
| `sourcePlaylist` | NSNumber | The host's number for the playlist on screen at drag start, -1 for none |
| `sourceRef` | NSString | The same playlist by identity (`PlaylistRef` as text), only when there is one |
| `indices` | [NSNumber] | The dragged playlist indices, ascending |
| `paths` | [NSString] | The tracks' paths, only when there are any |

Who reads what:

- **The queue manager** reads `indices` and `sourcePlaylist`; **Playlist Organizer** reads only `indices`, with a fixed class set
  (checked for D134). Nobody reads `paths` from another component, and nobody reads the value of `sourceRef`. Changing a key or
  its type breaks them, so the payload didn't change in phase 4.
- **A SimPlaylist panel** takes a drag from a view in this process by the source view's capture (`localCapture`), opaque,
  never archived, and reads no key. With no capture it reads only `paths`, and copies: from the source view's payload
  (`localDragData`) when its capture failed, otherwise from the archive, another process's, whose indices name that
  process's playlists. The archive is unarchived with the class set NSDictionary, NSArray, NSNumber, NSString, and taken only
  in the shape `+validatedInternalData:` allows: `indices` only with `sourcePlaylist`, no negative numbers, no array over a
  million.
- **The probe's** list-operations trial records the keys and their types, whether the archive reads back as the payload, whether
  `sourcePlaylist` and `indices` are what it expects, and the count of paths, never the paths.

Since W10 the drag's one item also carries the JL entity list (`shared/jl_pasteboard.h`'s `kEntities`,
`com.foobar2000.jl.entities`, D219): the capture's tracks as `[{v, drag, ord, src, kind, loc, sub}]`, `kind` `track`, `loc` the
host's path, `sub` its subsong, `ord` from 0 in the capture's order, `src` SimPlaylist's layout element GUID as text, one drag
id. `DragSourceBuilder.mm` builds it with the payload, from the same walk of the capture; `SimPlaylistDragItem` declares it only
when set, never promises it, and returns it before a promise's `noteRead`, so it neither asks the resolver nor keeps promises on
the pasteboard (K5); with no file to offer, the plain `NSPasteboardItem` carries it beside the internal data. Only item 0 has
it. No other component writes or reads it yet (p7-design section 7 says what each needs).

A drop reads, in this order (`+payloadFromPasteboard:localCapture:localDragData:optionHeld:`, D219): the capture; the JL entity
list (`jl_pb::readEntities`), as Locations, path and subsong, when every location is on this Mac (file, mac-volume), otherwise as
OrderedURLs in its order, and on to the next with nothing read; the source view's payload, else the archived one; TIDAL's legacy
rows (`TidalBrowserPasteboardType`, item 0's through `jl_pb::readLegacyTidal`, in the order it chose); foobar2000 locations
(`Fb2kLocationPasteboardType`, `Fb2kLocationsPasteboardType`, the album list's); file URLs; web URLs; a string. A drag from a view
in this process has entities only with a capture, which goes first, so in-process drops are as they were. Its kind is one of
Nothing, Capture, Paths, OrderedURLs, URLs, Locations and Refused; its `notes` are the console lines the read made, which the
delegate prints before it acts. The hover (`-dragOperationForInfo:`) offers Copy for the entity type from the types alone.

## The frame

**The view is the only writer of its frame** (M14). `-updateDocumentSize` sizes the document to its content, no smaller than
what the clip shows (so an empty or short list still takes clicks and drops in the whole panel), and asks for a redraw only when
the size changed, as the layer redraws only when asked. It runs from:

- `-reloadData`, which `-applyDisplayLayout:` ends with: a push sizes once, with everything in;
- the setters of the three width inputs, `columns`, `groupColumnWidth` and `decorationGutterWidth`, none of which moves the
  vertical scroll;
- the columns controller's `-refit` when the fit changes nothing, so a document left wider than a narrower clip follows it;
- **the view's watch on its clip.** On while the view is an `NSClipView`'s document: put on in `viewDidMoveToSuperview` (with
  `postsFrameChangedNotifications`), taken off in `viewWillMoveToSuperview:`. In the app it goes on in `-loadView`, when the
  controller sets the scroll view's document. `-clipFrameDidChange:` runs, inside `SPL_SCOPE(frame_cb)`: a new width to the
  delegate first (`playlistView:visibleWidthDidChange:`, once a change, never for height alone), so the columns are fitted
  before a stale content width can show a horizontal scroller; then `-updateDocumentSize`, a change in height alone included;
  then `-markArtColumnOutsideView`, as no bounds notification comes for a size the frame brought.

A scroller that shows or hides on the way changes the clip again, and that change comes back into the handler inside the first,
from the width as it is by then. The refit goes by width only: after a column drag, which fits nothing, a change of height alone
leaves the stretch columns as the drag left them until the next change of width.

**No width input changes the height in List and Rows.** The three width inputs and the clip's width size the document across;
its height is the rows'. **Grid has two height triggers** (phase 6, D176, `docs/DISPLAY_STYLES.md`), both inside the view:

- **a clip width that crosses a column threshold.** Grid's tiles take the clip's width, so a new width can change the column
  count and with it the tile rows. `-clipFrameDidChange:` captures the anchor at its top, with the layout still built for the
  old width (the outermost call only, as a scroller showing or hiding comes back in), and after `-updateDocumentSize` scrolls
  the anchor's item back to its screen y if the column count changed. A width within a threshold respaces the tiles and keeps
  the height.
- **a group opening or closing** (a click on a tile, Cmd+Down, Cmd+Up or Escape). The open group's block goes in or out under
  its row of tiles; `-updateDocumentSize` sizes the document, and the clicked tile row keeps its screen y.

Both size through `-updateDocumentSize`, as every other change does, and both keep the anchor. Neither is a settings change:
the session never sees a width or an open group. Grid's height doesn't depend on the three width inputs: its tiles go by the
clip's width, and the open group's rows by List's row height.

The controller observes the clip's bounds only (`scrollViewDidScroll:`: the header bar's offset, the art marks, the background
builder's activity note, `SPL_ON_SCROLL`) and the live scroll's start and end, for the knob. It neither sizes the view nor
watches the clip's frame.

## The viewport by playlist index

How the session places and reads the clip, and how the probe scrolls, all on the view (B1b). While the view is no scroll view's
document the scrolls do nothing, the reads answer NO and the height is 0; a read that answers NO leaves its out-parameters as
they were, which the probe's sentinels rely on.

| View | Session (`SimPlaylistPanelSide`, `UI/SimPlaylistPanelSide.{h,mm}`) | What |
|---|---|---|
| `viewportHeight` | `viewportHeight()` | The clip's height |
| `windowPointsPerTrack` | `rowHeight()` | The points of document the detection window counts for a track (phase 6, D178): the row height in List and Rows; in Grid a tile row's height over its columns times 8, never so few that the window reads more than 1,024 tracks after its target |
| `-anchorIndex:offset:` | `capture()` | The track at the viewport's top, or the first below it within 50 rows, and the viewport's top less its row's top, negative with a header above it in view. In Grid the hint while it holds, else the first item whose top is at or below the viewport's top, at an offset of 0 or less (`docs/DISPLAY_STYLES.md`, "Grid's anchor rule") |
| `-offsetOfPlaylistIndex:offset:` | `offsetOf()` | That track's offset as if it were the first in view, for a correction's drift |
| `-scrollToPlaylistIndex:pixelOffset:` | `apply()` | The track's row top that many points below the viewport's top, clamped |
| `-scrollPlaylistIndexToCenter:` | `center()` | The track's row in the middle, clamped |
| `-scrollViewportToY:` | | The viewport's top at y exactly, clamped to the document, unlike `-scrollRectToVisible:` |

The reads are BOOL with out-parameters, not `std::optional`, so `ScrollAnchor` and the session's types stay out of the view's
header. The panel side turns them into `std::optional` for `ViewportProbe`. `SimPlaylistViewFrameTests` has the clamps at both
ends, a centre, a negative offset showing the header, an anchor round trip, and the cases with no anchor.

## The gates

- **`check_sdk_free`** (`Scripts/check_sdk_free.sh`), a suite `run_tests.sh` runs, so every `build.sh` and `build_probe.sh`. It
  compiles `SimPlaylistView.mm`, `SimPlaylistView+Rows.mm` (phase 6, Y6: the Rows style's category, with
  `SimPlaylistView+ListParts.h` and `SimPlaylistViewDrawing.h`), `SimPlaylistView+Grid.mm` (Y9, with `GridLayout.h`),
  `SimPlaylistView+Links.mm` (K6, the links, with `BrowserLinks.h`), `SimPlaylistView+Edit.mm` (S47, tag editing, with
  `SimPlaylistTagEdit.h` and `TagEditRules.h`, which a one-line file also compiles as plain C++),
  `SimPlaylistDropPayload.mm`, `SimPlaylistDragItem.mm`, `AlbumArtPlaceholder.mm`, `SimPlaylistHeaderBar.mm`,
  `SimPlaylistRoleBand.mm` (W7, the band), `SimPlaylistStyleMenu.mm` (Y13, with `DisplayStyleOptions.h`),
  `SimPlaylistTrackMenu.mm` (W16, with `PlaylistCommands.h`), `SimPlaylistWelcomeSheet.mm` (Z5, the welcome sheet, with
  `WelcomeSheetPolicy.h` as Objective-C++), `SimPlaylistPrefsCards.mm` (P9-3, the Preferences page's card helpers),
  `SimPlaylistPrefsPage.mm` (P9-4, the Preferences pages in cards), (since P9-7) `SimPlaylistHeaderSortMenu.mm`, (since
  P9-S, S4) `SimPlaylistStatusPill.mm` and `SimPlaylistStatusPopover.mm` (with `StatusLineModel.h` as Objective-C++),
  `ColumnFitter.mm`, `PlaylistCommands.mm`, six one-line files importing `SimPlaylistController.h`, (since BX2)
  `SimPlaylistController+Private.h` (since W7 with `RoleBandText.h`), (since Y13) `SimPlaylistController+Styles.h`, (since W7)
  `SimPlaylistController+Binding.h`, (since P9-7) `SimPlaylistController+HeaderSort.h` and (since P9-S, S5)
  `SimPlaylistController+Status.h` (with the pill's header and `StatusLineModel.h`), and (since W9) a one-line file
  including `shared/jl_pasteboard.h` (Foundation and AppKit only; since W10 the view, `SimPlaylistDropPayload.mm` and
  `SimPlaylistDragItem.mm` include it too), `-fsyntax-only` with no `-I` and no prefix header, plain
  and with `-DSIMPLAYLIST_PROBE=1`; and (since W11) a one-line file including `shared/JLPlayRouterCore.h`, (since Z3) one
  including `src/Core/WelcomeSheetPolicy.h` and (since P9-S, S3) one including `src/Core/StatusLineModel.h`, compiled as C++
  (`-x c++`) so Foundation fails them too: 114 compiles. First, in both variants, a negative
  control including `src/fb2k_sdk.h` must fail, or the SDK is reachable some other way and the check fails; for the C++
  compile, that control and a C++ file including Foundation must both fail. `run_tests.sh` prints `PASS check_sdk_free`.
- **`SimPlaylistViewLinkTests`**, the link half: the view and what it draws and drops with, linked with nothing from
  `src/Integration`. Since Y6 it also asks the class for each Rows entry point and each method `SimPlaylistView+ListParts.h`
  declares, since Y9 each Grid entry point, since K6 each Links one and since S47 each Edit one: a category left out of a target compiles and links, then fails at run
  time with an unrecognized selector, so every suite that links `SimPlaylistView.mm` lists `SimPlaylistView+Rows.mm`,
  `SimPlaylistView+Grid.mm`, `SimPlaylistView+Links.mm` and `SimPlaylistView+Edit.mm` in its `TEST_DEPS`.
- **`SimPlaylistViewEditTests`** (S47): which click edits, what cancels the wait, the request and the field, and what saves.
- **`SimPlaylistViewDrawTests`**: a model slice drawn into a bitmap with the fake data source and no window: the group column, a
  selected row and the playing row in light and dark, each header style and glass, an empty playlist's text with no fill, the
  drop indicator, how many rows the data source is asked for, the same bytes twice; the echo (W17): -1 as before it existed,
  a row's half tint and mark unlike a plain or the playing row, which wins on its own row; the first draw's signal (P9-S, S5):
  once in the view's life, an empty list's first draw included, the same bytes drawn with it and without.
- **`SimPlaylistHeaderBarTests`**: the column header bar drawn the same way, in light and dark, glass off and on: a cell's
  interior, the dividers, the bottom border, the first cell's text and a hovered cell; and a table of `-resizeHandleAtX:`.
- **`SimPlaylistStatusPillTests`** (P9-S, S4): the status pill over the real view in a borderless scroll view inside a
  plain root: its place (the clip's bottom right, 6 points in plus the overlay scroller's thickness, after a root resize,
  a clip resize, a scroller style change and in a flipped root; hidden with no room) with the list's frames unchanged; a
  redraw only when its line, its stale flag or its width changes (D5); its draw in light and dark over nothing (the 0.94
  fill, the border, the text, the dimmed stale text, the state's glyph and bar colours); the capsule's hit test, the list
  at its corners; clicks, the popover's open and close and the panel going away (C3) as its delegate hears them, through
  a test popover that opens with no window; no retain of its delegate or by its popover; the wheel and the drags reaching
  the list; accessibility.
- **`SimPlaylistStatusPopoverTests`** (P9-S, S4): the popover's rows from items (glyphs, progress, the time line in
  en_GB and UTC at a fixed now, the bar, VoiceOver's text), the empty message, the cap at 100 rows with "and N more", its
  size, the table's set-up, a reload that keeps the scroll offset, a row's cell drawn in light and dark, and its open and
  close bookkeeping.
- **`SimPlaylistColourRolesTests`**: each `shared/UIStyles.h` colour role SimPlaylist draws with is today's catalog colour, by
  `isEqual:`, and so is the scroll view background `configureScrollViewForGlass` sets, glass off and on. The playing row's fill,
  derived from a catalog colour, is pinned by what it resolves to in light and dark.
- **`SimPlaylistViewFrameTests`**: the frame above (sizing, the clip watch, the redraw on a size change, the width to the delegate
  before the sizing and never for height alone), the viewport API, and the reveal post, in a borderless window never ordered
  in: a hidden page shown, a tab view's tab selected, and none with no window, under a page still hidden, or for a hide.
- **`SimPlaylistViewKeyTests`**: Space with and without a delegate, and the key equivalents stopping at the first-responder gate. A
  view with no window is never first responder, so the modifier rules behind that gate aren't reached. In Rows (Y6), List's
  key code at Rows' metrics: Down moves one track and PageDown the visible height over 48 points. `-becomeFirstResponder`
  called by hand (W6): it accepts and tells the delegate once, a resign tells it nothing, and with no delegate it accepts.
- **`SimPlaylistViewRowsTests`** (phase 6, Y6): the Rows style's draw, window-less, from Rows' styled settings, the group column
  at 0 and the styled derive's layout: the group's cover in each track row's cell for detected groups and none for estimated
  groups or an ungrouped playlist (whose text starts at x 8); covers looked up by group start, once a draw; the title and
  artist bands and the length in the right 60 points; no column values, and Rows text only for the rows a 300-point slice
  meets; a light header 28 points tall with its rule, none at the top; the selection and the playing row from x 0; the art
  plan with no group column to gate it; the cell column a cover's arrival redraws and marks, and a draw inside it that lays
  out no text; List's bytes the same after a round trip through Rows in one process; the echo from x 0 (W17).
- **`SimPlaylistViewGridTests`** (phase 6, Y9-Y12), against `GridLayout`, which `GridLayoutTests` checks on its own: covers in
  the detected tiles' cover rects and an outline for estimated ones, covers looked up only for detected tiles a slice meets,
  captions, the selection ring, the play badge and the echo's outlined badge (W17); the document as tall as `GridLayout` says
  and as wide as the clip; Grid's two
  height triggers (a width across a column threshold keeps the anchor's item at its screen y, one within a threshold keeps the
  height; an open grows the document by the block and keeps the tile row's y); the anchor and the hint; the art plan, its
  arrival rect and marks and the detection window's points per track; the open group and the input; the captions' badges;
  the drops through the fake `NSDraggingInfo`; List's bytes the same after a round trip through Grid in one process.
- **`SimPlaylistViewListGoldenTests`** (phase 6, Y2): List's geometry and input, pinned as two FNV-1a 64 checksums per case,
  recorded on c624231's product code. Real `deriveDisplayLayout` output (flat, grouped with subgroups with hideSingle off and
  on, a window with estimated groups) at header styles 0-3, display sizes 0-2 and art 64 and 154: 96 cases. Geometry: the rows'
  rects and maps, `rowAtPoint`, the document size, the art sizes and column, and at sampled scroll positions the anchor reads,
  the drop rows through the fake `NSDraggingInfo` and the scrolls by index. Input: the delegate's log with the selection,
  focus and scroll after each synthesized key and each mouse event sent to `mouseDown:`/`mouseUp:` with no window (header,
  group column and track rows; Cmd, Shift, double-click, Ctrl). With no window `-artScale` reads 1, so a third checksum per
  case, in a table of its own, takes `artPixels` and `artColumnRectInView` again at a 2x backing scale, from a test-only
  subclass whose `artScale` is 2 (the selector declared in a test-local category), as on a Retina display; also recorded on
  c624231's product code. `SPL_GOLDEN_RECORD=1` prints the tables; re-recording takes a logged decision.
- **`check_list_paths`** (`Scripts/check_list_paths.sh`, phase 6, Y2): List's model files have the blob ids they had at
  c624231, and `SimPlaylistView.{h,mm}`, `GroupLayout.{h,mm}` and `SimPlaylistRowProvider.mm` have no line removed or changed
  against theirs (p6-design D182, C1). Blob ids, not the commit, as the pre-merge rebase rewrites commits. A negative control
  of its diff parser runs first. A `run_tests.sh` suite from Y2 to Y15; phase 6's exit (Y16) took it out, so phases 7-8 can
  edit List's code. The script stays as the record of phase 6's guard and runs by hand (`docs/DISPLAY_STYLES.md`, "The
  L-rule").

The view suites run window-less under ASan and UBSan as ordinary suites (D135): `Tests/ViewFixtures.h` starts `NSApplication`
once, hosts the view in a borderless `NSScrollView` with no scrollers (so the clip is the whole scroll view, whatever the
system's scroller setting), and counts redraw requests and frame sizes in a view subclass (`CountingPlaylistView`), as a view
with no window never reads `needsDisplay` as YES. `Tests/PlaylistCommandsTests.mm`,
`PlaylistActionPlanTests.cpp` and `SimPlaylistDropPayloadTests.mm` cover the commands, the plans and the drop reading.

## How the probe reaches the view

Through the view's own public methods (its mouse, key and `NSDraggingDestination` methods, below) and the `OpenPathProbe`
categories, compiled out of a normal build: `SimPlaylistView (OpenPathProbe)` in
`SimPlaylistView.h`, `SimPlaylistController (OpenPathProbe)` in `SimPlaylistController.h`, and the row provider's for the art.
`Integration/OpenPathProbe.mm` and, since BX2, the controller's category in `UI/SimPlaylistController+Probe.mm` are compiled
only by `build_probe.sh`; `nm` on the normal binary shows no `spl_probe` symbol and no `SimPlaylistController(OpenPathProbe)`
method. The category reads the controller's state through `UI/SimPlaylistController+Private.h`, a class extension with the
ivars it needs, SDK-free and checked by `check_sdk_free`. Since BX1 one of them is the knob watcher (`SimPlaylistKnobWatcher`,
`UI/SimPlaylistPanelSide.h`), which `-probeSetKnobHeld:` forwards to.

- **The view** includes `Integration/OpenPathProbe.h` only under `SIMPLAYLIST_PROBE`. That header has no SDK, which
  `check_sdk_free`'s probe variant holds. Its draw calls `SPL_ON_DRAW`, `SPL_NOTE_ART` and `SPL_NOTE_ART_RECT`, and the probe finds
  the drawing panel in `SimPlaylistCallbackManager_probeControllers()` by `playlistView`, not by the view's delegate.
- **Reads:** rows in a rect, groups and subgroups, estimated groups in view, the selection count, the playing index (and from
  W17 the echo index, which the roles shots set as the playing shots set the playing index), the layout
  generation, art rects, padding rows, and the decorations a draw would take, from where the draw takes them.
- **Drags** (BT3): `-probeBeginDrag:` does what `-mouseDragged:` does past its threshold with no session or event, through
  `-buildDragStart:` and its install; `-probeEndDrag` what the session's end does but for the pasteboard; `-probeSetOptionHeld:`
  holds Option for the drops. The drops themselves go through the view's own `NSDraggingDestination` methods.
- **The viewport:** the controller's `-probeAnchorIndex:offset:`, `-probeScrollToPlaylistIndex:offset:`, `-probeScrollToTop` and
  `-probeScrollBy:` forward to the view's API above.
- **The status pill** (P9-S, S6): the controller's `-probeStatusSummary` (the pill's frame and state, its popover's rows, the
  scroll view's frame, the clip's bounds and the document's frame it sits over) and `-probeStatusPill`, which the status trial
  presses, closes and sends a wheel event to; and the pill's `probeStatusDraws`, its `-drawRect:` count, declared under
  `SIMPLAYLIST_PROBE` in `UI/SimPlaylistStatusPill.h`. With the host's probe-only counts (`simplaylistProbeStatusCounts`) they are
  named to match C5's release gate, `nm <release binary> | grep -cE 'spl_probe|[Pp]robe_?[Ss]tatus|nocoalesce'` = 0.
- **Clicks and keys** are real `NSEvent`s to the view's `mouseDown:`, `mouseUp:`, `keyDown:` and `performKeyEquivalent:`, so they
  reach the delegate as a hand's do. `docs/OPEN_PATH_PROBE.md`, "List operations", has the trial; its record, compared with
  `p4-base` field for field at every phase 4 batch tip, is what shows each move kept what the panel does.
