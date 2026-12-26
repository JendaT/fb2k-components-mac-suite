# In-place tag editing (S47)

A click on the text of the only selected track, in List or Rows, opens a field over it, and Return or leaving the field writes
the tag to the file. A write can't be undone, so this page is mostly about what isn't written. Unit tests cover the rules and
the view. The controller and the writer ran in one sandbox trial (s47tag, 2026-12-22), before the Key and Rows changes below.

## The path of an edit

| Step | Where |
|---|---|
| The press: which text, and was its row the only one selected, in a view that had the focus | `press` in `core/simplaylist/TagEditSession.h`, from `-edit_pressedAt:event:` |
| The mouse-up: link, edit or nothing, and the wait for the double-click interval | `release` in `core/simplaylist/LinkSession.h`, by `TagEdit::clickAction` and `startsWait` |
| The request: a quick look at the path on main, then the file and its stored tag on a worker | `core/simplaylist/fb2k/PanelControllerTagEdit.cpp` |
| The field, over the cell | `core/simplaylist/TagEditSession.h`, `UI/SimPlaylistTagField.mm` |
| The typed text against the stored one | `TagEdit::changeOf` |
| The write | `writeTag` in `core/simplaylist/fb2k/TagWriter.cpp`, called through `Integration/TagWriter.h`, and nowhere else |

## What keeps the file safe

- **The stored tag, never the shown text.** What foobar2000 formats can be a fallback or padded: a file name for a missing
  title, `03` for `3`. The field starts with the stored values, and what the cell shows is only its grey placeholder.
- **One field.** The filter changes one named field in the info as read from the file (`setField`). What the host keeps of a
  partial info isn't relied on: its flag is unused in 2.0 to 2.25 (`SDK/metadb.h`).
- **No blind overwrite.** On the updater's thread, just before the write, the file's values must be the ones the field started
  from (`TagEdit::filterStep`). Otherwise nothing is written, the user reads both values, and the track is read again.
- **The key's two names.** foobar2000 calls an ID3 tag's TKEY `INITIAL KEY`; FLAC and M4A files have `INITIALKEY`. The Key
  column shows the first of the two a file has, and an edit writes that one, by the file as read just before the write
  (`TagEdit::heldTag`). A key added to a file with neither is `INITIAL KEY` in MP3, AIFF and WAV and `INITIALKEY` elsewhere. With
  the same key under both names both are written; with two different ones only the shown one, and the other stays. A custom
  column with one of the names shows and writes that name only.
- **By the track.** A save goes by the handle the field opened with, so no change of the list can aim it at another file.
- **Only what the user did saves.** Return and leaving the field do. A playlist switch, the track moved or gone, other columns,
  another style or row size, the view hidden or out of its window and the quit close the field with nothing saved.
- **Leaving never removes a tag.** A field left with no value in it saves nothing; Return on it removes the tag
  (`TagEdit::leavingSaves`).
- **Unchanged writes nothing,** by text and by values.

## What can be clicked

The text, at least 24 pt wide. List shows `?` or `–` for a missing value. Rows leaves a built-in column's blank, so there the
column's whole slot takes the click (`TagEditSession::placeAt`). A custom column whose pattern gives nothing, such as `[%mood%]`, has no
place to click in List.

Where the text is a link, `TagEdit::clickAction` says whether a click opens or edits. A Genre cell has a link for each genre
(S48), but its field holds the whole tag. A press on one genre released on another does neither (`BrowserLinks::sameLink`).

## Leaving the field

AppKit ends a field's editing in different orders: before an ancestor is removed from the window, but after one is hidden. So
the end of the editing alone doesn't say whether the user left. The text is taken at once and saved a main-queue turn later,
if the view is still in the same window and visible. A quit in that turn saves nothing. A refused text closes the field with a
beep; on Return it leaves the field open.

A `;` parts several stored values and stays text in a field with one value or none, as a title can have one. In a genre it
always parts: that is how a second genre is added (`changeOf`).

## What isn't editable

| What | Where it is refused |
|---|---|
| A pattern that isn't one field; technical, playback, statistics and component columns | `TagEdit::columnField`, `neverEditable` |
| A stream, a file in an archive, a path ending in `.cue`, a subsong other than 0 | `mayBeTaggedFile`, on main |
| A file that can't be written, or doesn't open | `checkedValues`, on the worker |
| A file with several tracks inside, by the input's own count: a first track can have subsong 0 | `checkedValues` |
| A custom column's name outside `kKnownFields`, unless the track has the tag and the name shows it | `showsItsTag` |
| Values the field can't show and give back: control characters, or several values with a `;`, an empty one or white space at an end | `TagEdit::startText` |

A format foobar2000 reads but can't tag isn't told in advance: the field opens, and the save brings the host's error.

## Handles and the quit

The worker's hop to main carries texts alone. The track stays in the request on main, under a serial, and in the open edit's
token. `-releaseTracksForQuit` closes the field, drops the wait and releases both. The worker's own handle is held through the
shutdown gate, and a newer request or the quit sends its abort.

## The probe build

`writeTag` refuses every file outside the folder given to `setProbeTagFolder`, with links resolved on both sides, and refuses
every file while none is given. The result says `refused`, and the host isn't asked. The function isn't in the product.

## To prove in the sandbox

`measure_open_path.sh --tag-edit` runs the trial ("Tag editing" in `docs/OPEN_PATH_PROBE.md`).

Each rule is in one place. If the trial shows it is wrong, change it there, not in the trial.

| Assumption | Where |
|---|---|
| The tag behind each of foobar2000's own names. Shown for all but the key, whose rule is new since | `kKnownFields`, `heldTag` |
| A component's field that is empty for this track can't be told from a missing tag: shown, a value put into a copy of the info came back for both. So a name outside `kKnownFields` needs its tag stored | `showsItsTag` |
| The filter gets a field's values as the metadb gives them, several values included: shown | `tagValues` |
| What code the host reports when the filter writes nothing: 0, success | `reportOutcome`, which goes by the filter's own step first |
| Every other field, a very long one included, is unchanged after a write: shown | `setField` |
