# The view boundary

A panel is two halves. `core/simplaylist/fb2k/PanelController` decides everything: it owns the models, the playlist session, the
selection holder, the playlist callbacks and what is saved, and it holds no platform type. The window draws, has the controls and
passes on what the user does. What each asks of the other is `core/simplaylist/fb2k/PanelView.h`, and nothing else crosses:
`PanelView` is what the controller asks of the window, `PanelInput` what the window tells and asks the controller. Read that
header first; its comments say when each call comes and what may be called inside it. How the code got here is in
`docs/DEVLOG.md`.

Elsewhere:

- `docs/LARGE_LIST_RENDERING.md`: the row model, the draw and opening a playlist.
- `docs/ART_LOADING.md`: covers.
- `docs/DISPLAY_STYLES.md`: Rows and Grid.
- `docs/TAG_EDITING.md`: editing a tag in its cell.
- `docs/OPEN_PATH_PROBE.md`: the probe's trials.

## Where the code is

| File | What it does |
|---|---|
| `core/simplaylist/fb2k/PanelController*.{h,cpp}` | The panel: opening and closing, the list, the band, find, links, menus, styles, the status pill, tag editing, notes |
| `core/simplaylist/ListInput.h`, `ListGeometry.h`, `RowsViewModel.h`, `GridViewModel.h` | Presses, keys, geometry and what is drawn, by style |
| `core/simplaylist/PanelCommands.{h,cpp}` | What a panel does to the host's playlist when the user acts on the list |
| `core/simplaylist/fb2k/PanelAccess.h` | The controller's models, for the tests and the probe |
| `UI/SimPlaylistPanelController.{h,mm}` | The `NSViewController` foobar2000 gets: makes the window and its controller |
| `UI/SimPlaylistPanelWindow.{h,mm}` | `PanelView` on AppKit: the scroll view, the parts' places, focus, tag field, drags, alerts |
| `UI/SimPlaylistPanelList.{h,mm}` | The list, and the header, band and pill: AppKit events to `PanelInput`, plans to drawing |
| `UI/SimPlaylistPanelMenu.{h,mm}` | Core's menu items as an `NSMenu`, with the host's commands in it |
| `UI/SimPlaylistNoteDialogs.{h,mm}`, `UI/SimPlaylistNoteEditor.{h,mm}` | The dialogs of note rows (`docs/NOTES.md`), which belong to no panel: `NoteDialogs` in `core/simplaylist/NoteMenu.h` |
| `UI/SimPlaylistPlanPainter.h`, `UI/SimPlaylistHeaderBar.mm`, `UI/SimPlaylistRoleBand.mm`, `UI/SimPlaylistStatusPill.mm` | Drawing a plan |
| `UI/SimPlaylistDropPayload.{h,mm}`, `UI/SimPlaylistDragItem.{h,mm}`, `Integration/DragSourceBuilder.{h,mm}` | What lies on a pasteboard, in and out |
| `Integration/PanelPartsService.{h,mm}` | The component's other parts, handed to each controller |

## Points

y goes down. What scrolls with the list (`setDocument`, `redraw`, `listPlan`, the tag field) is in the document's points. What
the pointer does is from the corner of the list's visible part. The document's point is that plus the offset.

## The frame

The controller is the only writer of the document's size and position: `setDocument` sets both at once, with no paint between. A
scroller that comes or goes changes the visible size, and `resized()` comes inside the call then. The list's own scrolling
comes back through `scrolled()`.

In List and Rows the height is the rows' alone. In Grid a new width can change the number of columns, and a group that opens
adds its tracks; both keep the item at the top in its place.

## PanelCommands and its gate

Everything a panel does to the host's playlist goes through `PanelCommands`: the selection push and its focus echo, the press's
token, undo and redo, the double click, the queue, the remove, the sorts, a drag's capture and every drop. Main thread only.

**The gate:** the playlist on screen, while it's the panel's playlist (a bound panel's own, otherwise the active one); nothing
otherwise. A user action can land between the active playlist changing and the panel hearing of it, and then the rows on screen
aren't the active playlist's. The push checks it again after its hop, with the count; remove after committing the selection;
the drops when they land.

What doesn't pass the gate: undo and redo act on the panel's playlist whatever is on screen (M8, D45); a queue replay needs no
panel, as an entry goes back at its saved place only while that holds the same track (`decideQueueReplay`).

## PlaylistEditHost

`core/simplaylist/PlaylistEditHost.h` is a sibling of `PlaylistHost`, not more of it, so what only reads a playlist (the viewport session and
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

`SdkPlaylists` (`core/simplaylist/fb2k/`) is both hosts on `playlist_manager_v5`; `FakePlaylistHost`
(`core/simplaylist/tests/FakePlaylistHost.h`) is both with no SDK, and writes down each write in order.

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
controller prints before it acts. The hover (`-dragOperationForInfo:`) offers Copy for the entity type from the types alone.

## Tests

- `core/simplaylist/tests`: each model by itself.
- `core/simplaylist/fb2k/tests/PanelControllerTests.cpp`: the whole controller with a window that writes down what it is asked.
- `Tests/SimPlaylistPanelInputTests.mm`: AppKit events to `PanelInput`. `Tests/PanelWindowTests.mm`: `PanelView` on real views.
- `Tests/SimPlaylistPanelTests.mm` and `Tests/SimPlaylistView*Tests.mm`: both halves together against `Tests/FakeSdkHost`, by
  `Tests/PanelFixture.h` and `Tests/HostedView.h`, and their pixels. None shows a window.

## How the probe reaches a panel

`Integration/PanelProbe.h`, compiled only by `build_probe.sh`, reads and sets the controller's models by `PanelAccess` and sends
real `NSEvent`s to the list. A normal binary has no `spl_probe` symbol.
