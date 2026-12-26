# Note rows

A note is a line of the user's own between the tracks of a playlist, in List and Rows. It isn't a playlist item: foobar2000,
other components, playback, counts, exports and drags never see it. Unit tests cover the places, the format, the store, the
rows, the view and the dialog. What foobar2000 itself does, below, is untested in the app.

## The parts

| Part | Where |
|---|---|
| Where a note stands after each change of the playlist | `core/simplaylist/PlaylistNotes.{h,cpp}` |
| The stored bytes | `core/simplaylist/PlaylistNotesCodec.{h,cpp}` |
| Every playlist's notes: load, events, snapshots, saving | `core/simplaylist/PlaylistNotesStore.{h,cpp}`, on an interface |
| The same on `playlist_manager` | `core/simplaylist/fb2k/PlaylistNotesService.{h,cpp}`, told by `PanelCallbacks.cpp` |
| Notes as rows | `core/simplaylist/LayoutModel.h`, `LayoutModelCode.h`, an overlay on the finished rows |
| What a note looks like | `core/simplaylist/NoteLook.{h,cpp}`, planned by `RowPaintPlan.cpp`, drawn on the Mac by `UI/SimPlaylistPlanPainter.h` |
| Where the sticky notes' papers are, and what a press on one does | `core/simplaylist/NotePapers.{h,cpp}` |
| The menus, the questions, what the dialog shows | `core/simplaylist/NoteMenu.{h,cpp}` |
| The mouse, the refresh, what a menu item does | `core/simplaylist/fb2k/PanelControllerNotes.cpp`, `ListInput.h` |
| The dialog itself | `UI/SimPlaylistNoteEditor.{h,mm}`, `UI/SimPlaylistNoteDialogs.{h,mm}` |

## A row number is not a playlist index

It never was, with headers above it, and notes are one more reason. `playlistIndexForRow` answers -1 for a note. A note takes
no selection, focus, drag or play. In Grid a model row is a track's index (`docs/DISPLAY_STYLES.md`), so the view gives the
model no notes there; they are kept and tracked all the same.

## Where a note stands

`at`, from 0 to the track count: above that track, or at the end. If the track has an album or disc header, `underHeader` says
which side of it: directly above the track, or above the header. Of the notes at one track those under the header come last.
The core doesn't know where headers are, so Move Up and Move Down ask the view. A note whose own track is removed goes above
the next track's header, as that album isn't the note's. With header style 3 and no inset there is no header row: a note under
the header is then the first row of its group, beside the cover.

- **Events do arithmetic.** The callback `Every` in `PanelCallbacks.cpp` hears every playlist, shown or not. Adds and removes shift the
  number, a reorder takes the note along with the track below it, and an end note stays at the end.
- **An emptied and refilled list** is what the host's undo and redo do. The store keeps the last 64 track orders of a playlist
  that has notes, as a hash with every note's place, taken once a main-queue turn. The same order again gives the same places.
- **Any other order** goes by the tracks: an end note to the end, else above the track that was below it, else below the one that
  was above it. Of a track that is there more than once, the one with the right neighbour, then the nearest.
- **Neither track there:** the note keeps its old number and is marked lost. It looks again among the tracks each later add
  brings, until the user moves or edits it.
- **At load**, or at the first event if that comes before a show, the stored count and keys are checked first. With the count right and none of the keys found, the paths have changed
  as a whole, and the numbers are trusted.

## Storage

One playlist property, JSON with a version and the track count. Its bytes are the ones `NSJSONSerialization` with sorted keys
wrote in the first builds; `core/simplaylist/tests/fixtures/notes-written.tsv` and `notes-read.tsv` were recorded with that
codec and hold every later one to it. A property survives a restart, a rename and a delete with a
restore, which gives the playlist another GUID (`docs/V2_PLAN.md` 3.6).

- `lines`, `width`, `collapsed` and `over` are stored only for a sticky note that isn't as a new one is.
- `under` is stored only for a note under the header. One stored without it, by the first builds, stands above.
- A playlist that never had a note gets no property. With the last note the property goes.
- The user's own changes are saved at once and read back. If that fails, nothing has changed and the dialog keeps the text.
- Places are saved a second after the last change, never inside a callback, and at quit.
- Bytes this version can't read, or with ten times the notes the limits allow, are never overwritten. The menu says so in place of its items.
- The Browser and Now Playing take no notes: the router replaces their contents. Notes added while Browsing was
  off stay in the property as last saved, and don't follow what the router does.

## Sticky notes

Only this style has a look (`NoteLook`): lines, two at first, a width, 250 points at first, and whether it's folded away. The
turned-up corner resizes it, the height by whole lines; the panel shows that at once and saves it when the mouse is let go.
The button at the top right folds it to one row, and a click anywhere on that brings it back.

`over`: it takes no row and lies over its track, at the right and clear of the durations, down over what follows or up from
the list's bottom. The layout model never hears of it: the controller keeps such notes apart (`m_overNotes`), and the plan has
them last (`RowPaintPlan::notesOver`). Folded away it's a tag in the track's row. A press on it is the note's, and there is no
link under it. Another style takes it back to a row above the track, and at the list's end, where there's no track, it has a
row.

## Heights

A note is one row high, a sticky note its lines whatever it holds, so no text is measured for the layout.

## Known limits

- A note above an album stands above the track that was the album's first. Tracks put before that one leave it inside the album.
- A playlist not shown since launch, whose first event is a removal that is then undone, has no earlier order to go by, so the
  tracks decide. The note can land one track off, below the restored track instead of above it.
- Notes don't go along with tracks moved or copied to another playlist.
- When foobar2000 writes a property to disk is its own affair, and untested here.
