# Hidden options (config-store only)

Some settings are deliberately absent from the Preferences UI. They live in
foobar2000 v2's config store, which is a SQLite database:

```
~/Library/foobar2000-v2/config.sqlite
```

Settings are split by type across tables — `configInts` (booleans and integers,
booleans stored as 0/1), `configStrings`, `configReals`, `configBlobs`. The
component's keys all use the `tidal.` prefix, so `SELECT * FROM configStrings
WHERE name LIKE 'tidal.%'` shows the visible settings too.

**foobar2000 must be quit before editing.** It caches configuration in memory
and writes it back on exit, so edits made while it runs are overwritten.

## tidal.TI_download_on

Master gate for the personal library-download feature ("Save to library
(music.hq)", "Save to folder...", "Save to intake folder"). Default off. When
off:

- the Preferences > Tidal > **Library** section (library root and intake
  folder) is not built at all
- the three **Save to ...** playlist context-menu commands stay hidden
- The saver (`core/tidal/LibrarySaver.cpp`) refuses to run even if invoked some other way

The configured folders (`tidal.library_root`, `tidal.income_folder`) are left
untouched while the gate is off, so turning it back on restores them.

Enable:

```bash
# quit foobar2000 first
sqlite3 ~/Library/foobar2000-v2/config.sqlite \
  "INSERT INTO configInts(name,value) VALUES('tidal.TI_download_on',1)
   ON CONFLICT(name) DO UPDATE SET value=1;"
```

Disable (set to 0, or delete the row to fall back to the default):

```bash
sqlite3 ~/Library/foobar2000-v2/config.sqlite \
  "UPDATE configInts SET value=0 WHERE name='tidal.TI_download_on';"
```

Check the current state:

```bash
sqlite3 ~/Library/foobar2000-v2/config.sqlite \
  "SELECT name,value FROM configInts WHERE name='tidal.TI_download_on';"
```

An empty result means the key was never written — the default (off) applies.

## tidal.income_folder

Intake's income folder, a path string in `configStrings`. Set from the hidden
**Library** section ("Intake folder: Choose... / Clear"); empty hides **Save to
intake folder**. That command saves into it with the same album-folder layout
as Save to folder and points the active playlist's entries at the saved files.

Album folders ("Artist [YYYY] Album", "VA [YYYY] Album" for a compilation)
take the artist, year and title from the album, never the track artist, so a
compilation stays in one folder. A track whose album cannot be looked up
fails. Saved files carry `TIDAL_TRACK_ID`, which Pull and Push read, and for
intake `ALBUMARTIST`, `TIDAL_ALBUM_ID` and `INTAKE_SOURCE=tidal`; an `.m4a`
gets them through foobar2000's tag writer after the save. A FLAC saved
without ffmpeg has no tags.

## tidal.save_flat

Integer 0/1 in `configInts`, default 0. The **Save to folder...** picker's
"Put all tracks directly in this folder (no album folders)" checkbox; the
picker writes it every time it closes.

## tidal.signin_display

Also settable from Preferences ("Browser status line"), listed here because it
is an integer enum: `0` = show nothing, `1` = show email (default), `2` = show
username. Stored in `configInts`.
