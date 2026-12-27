# Changelog

All notable changes to Album Art (Extended) will be documented in this file.

## [Unreleased]

### Added
- **Automatic covers**: off by default; when the album that plays has no cover, one proved by the track list or a MusicBrainz id is saved to its folder, never over a file. Untested in the app.
- **Find Covers for Selected Albums**: in the right-click menu of tracks in any list; up to 200 albums one after another by the rules of automatic covers, also while those are off, with progress, Stop and a result. Untested in the app.
- **Covers without saving**: automatic covers can also only be shown, from a cache with a Clear button, in every panel that asks foobar2000 for the cover; one that can't be saved, as on a read-only drive, is shown too. Untested in the app.
- **Never save in**: folders that automatic covers leave alone; folders Intake works on are left alone too.
- **Undo**: takes back any picture saved to an album folder and restores the one it replaced, from the panel's menu or the new "Saved covers" list in the preferences. Untested in the app.
- **TIDAL**: Find covers through the Tidal component when it is installed and signed in, up to the original size; no developer account needed. Existing developer credentials are used only without that component. Untested in the app.
- **Preferences page**: Display > Album Art now has switches for the four sources, the file name for front covers, where a saved cover goes, the view and the slideshow; a remembered save choice and the view settings are kept.
- **Keyboard and VoiceOver**: Tab, the arrow keys, Return and Escape work in the search results; VoiceOver finds the picture, the arrows and each result with its source and size. Untested in the app.

### Fixed
- **Search results**: the row scrolls instead of being cut off, long messages wrap, and a close button or Escape closes it; nothing brings it back after that.
- **Classic view menu**: also opens with Control-click.
- **Classic view in JL Shell**: draws no background of its own.
- **Viewer window**: can be resized from 480 x 420, marks the chosen filter, has one for icons, and follows a change between light and dark.
- **Save, right album**: covers go to the album that was searched for, also when the track changes while the viewer is open.
- **Save, right picture**: "Save Selected" saves the picture on screen or ticked by hand, never the one shown before it.
- **Network and external drives**: covers are saved to the album folder and embedded there too.
- **Folders with accents on a network drive**: a cover is saved there also when macOS knows the folder under two spellings.
- **Tracks without a folder**: the question says so and offers Save As.
- **Replacing pictures**: always asks, also with "Remember my choice", and names every cover, front and folder picture that goes, whatever its kind.
- **Old picture**: goes to the Trash; on a drive without one it stays as `old-cover.jpg`, and the question says so.
- **Interrupted saves**: a full disk or a lost share no longer leaves a broken cover or takes the old one; untested in the app.
- **Saving and embedding**: no longer block the window, wait for foobar2000 to release the file, and what has begun is finished before it quits.
- **Booklet and other pictures**: no longer embedded, as they went over the front cover.
- **Remember my choice**: with nothing ticked, nothing is remembered.
- **Viewer**: closing it by its window button ends it like Cancel, and ends its download.
- **Search**: a save ends it; results already shown stay while it goes on. The footer doesn't reopen after several pictures are saved.
- **Cover Art Archive**: pictures with `http://` links load; up to three matching releases are asked until two have a cover, then their release group, not only the first; pictures of an unknown kind are no longer called front covers.
- **Several panels**: cancelling a search in one no longer stops the search in another.
- **Busy servers**: a source that is busy or doesn't answer is asked again until its time is up, with longer pauses each time. Deezer's quota counts as busy too.
- **Slow sources**: each has 35 seconds, and a server that says nothing for 10 is asked again; what the others found stays.
- **Deezer**: finds many albums that it missed, such as those by Björk, U2 and Czech artists.
- **Same album first**: results are compared with the folder's artist, title and tracks, and the best match comes first. The viewer says why it fits; other albums are behind "Show other albums". The `._` files of macOS don't count as tracks.
- **Search messages**: say which source is busy or didn't answer, and when you're offline.
- **Names with `+`**: found at iTunes, Deezer and MusicBrainz.
- **Tracks with only an album artist**: can be searched for.
- **Original pictures**: saved and embedded as the service sent them, no longer recompressed; a PNG is saved as `.png`.
- **Error pages and broken downloads**: no longer taken for a picture; the next smaller size is tried.
- **Ticked picture**: stays the full-size one when you come back to it, also if only the thumbnail loads by then.
- **Refresh after a save**: every panel showing the album, and other components such as SimPlaylist, show the new cover at once; untested in the app.
- **Another picture wins**: if foobar2000 goes on showing the picture in the file's tags or another file, the panel says so after the save; untested in the app.
- **Slow drives**: after a second without an answer the previous album's cover goes away.
- **Drive not available**: said in place of the picture when the track's drive is gone; the cover comes back when the drive is mounted or the Mac wakes; untested in the app.
- **Classic view**: decodes pictures in the background, and loads nothing while hidden.
- **Quitting**: foobar2000 quitting while the component is still at work no longer risks a crash.

### Changed
- **Find Cover...**: the new name of "Fetch Missing...", as it also works for albums that have a cover.
- **Right-click menu**: "Album Art Preferences..." opens the page and replaces "Reset Artwork Save Options"; choose "Ask every time" there.
- **Cover name**: a new front cover is saved as `cover.jpg` instead of `front.jpg`.
- **Embedding**: offered for every format that foobar2000 can write pictures to, WAV included.
- **After saving**: folder and tags are reported separately, with the reason for what failed; one picture saved as asked says nothing.
- **Larger covers**: up to 3000 px from iTunes and 1400 px from Deezer, where they have them.
- **Viewer**: shows the picture's true size, and says so when only a small preview could be loaded.

## [1.2.0] - 2026-12-05

Also contains 1.1.0 and 1.0.2 below, which were not released on their own.

### Added
- **Hero view**: the cover fitted on a background made from it, with title, artist and album; switch images with arrows, dots, a swipe or the arrow keys (Tab to the panel, which then shows a focus ring around the cover; a click leaves keyboard focus in the playlist); Slideshow on by default.
- **Text**: title, artist and album update on tag edits and radio stream titles.
- **Now Playing**: in JL Shell's Now Playing page the Hero view follows the playing track.

### Changed
- **Requires macOS 12**: 1.0.1 ran on macOS 11.
- **Default view**: Hero for every panel without parameters that hasn't chosen one; a panel with `type=` keeps Classic unless `view=hero` is given; Classic View is in the right-click menu.

### Fixed
- **Quit**: no crash when foobar2000 quits right after a track change.
- **Stop**: after playback stops with nothing selected, Refresh no longer brings back the stopped track's art.
- **Settings**: picking an artwork type in Classic no longer leaves a configuration entry behind that was never read back.

## [1.1.0] - 2026-07-09

### Added
- **Fetch Missing Artwork**: right-click > "Fetch Missing..." searches online sources for album art
  - Sources: Cover Art Archive (via MusicBrainz), iTunes, Deezer, and TIDAL (optional, requires free developer credentials)
  - Footer shows live search progress with cancel, then thumbnail previews of the results
  - Lightbox preview with type filter tabs (Front/Back/Disc/...), keyboard navigation, and multi-type selection
  - Save selected images to the album folder (front.jpg, back.jpg, ...) with save-panel fallback for read-only folders
  - Embed artwork into the audio file tags via the foobar2000 SDK (MP3, FLAC, M4A, ...)
- Unit test suite for the remote-search core, gating every build (Scripts/run_tests.sh)

### Fixed
- Track paths containing spaces broke save-to-folder (foobar2000 "file://" paths are unencoded and were parsed with NSURL string parsing)
- Restarting a search could complete instantly with stale or missing results (provider completions from a cancelled search corrupted the new search)
- Thumbnails could be attached to the wrong search results while sources were still responding (cache was keyed by index into a re-sorted array)
- Clicking a footer thumbnail could open the wrong image in the lightbox
- First search after startup could falsely report "Network unavailable" (reachability now fails open until the first path update)
- "Fetch Missing..." was not actually disabled when offline (menu used automatic item enabling)
- Changing tracks now cancels an in-flight search and clears results from the previous album
- "Save Selected" could claim more images than it saved: every artwork type was pre-selected before its image data loaded, and unloaded ones were silently dropped (now only the viewed image is pre-selected and unloaded selections are pruned)
- The lightbox window leaked on every sheet presentation (endSheet without orderOut) and risked over-release on the modal path (releasedWhenClosed)
- Data race on MusicBrainz provider task cancellation when switching tracks rapidly
- Remembered "embed" save preference was silently ignored when saving multiple images at once
- Embed checkbox said "format not supported" when the actual problem was a read-only file
- "Reset Artwork Save Options" context-menu item added; previously a remembered save choice could never be reset from the UI
- Malformed MusicBrainz release-ID tags could crash the host (nil-URL exception) or inject a request path; the ID is now validated as a UUID before the Cover Art Archive request
- A remote result with a valid full-resolution URL but a nil thumbnail URL could crash thumbnail download and the lightbox (nil-URL exception)
- Non-UTF-8 text in an SDK embed exception could crash the error path; the message is now nil-safe
- Search-animation timer leaked the view (and its full-resolution image) if the panel was closed mid-search; the timer no longer retains the view and stops when the panel detaches
- Lightbox full-resolution image cache is now bounded (NSCache), so browsing many large covers no longer grows memory without limit
- Album-art view no longer rescales the full-resolution image on every search-animation tick and hover change (only redraws the actually-invalidated region)

### Technical
- Core split refactor for testability (matches SimPlaylist): SDK-dependent metadata extraction isolated in TrackMetadata+FB2K, remote-search Core is Foundation-only and compiles standalone
- RemoteArtworkSearchController now takes injected providers (default: CAA, iTunes, Deezer, TIDAL) and drops stale completions via a search generation counter
- Thumbnail downloads reuse a single NSURLSession instead of leaking one session per batch

## [1.0.2] - 2025-12-30

### Fixed
- Fixed layout compression when no album art is available by setting low content hugging and compression resistance priorities

## [1.0.1] - 2025-12-29

### Fixed
- Fixed layout issue where album art images could affect parent container width, causing column resizing when navigating between tracks

## [1.0.0] - 2025-12-28

### Initial Release
- **Multiple Artwork Types**: Support for all 5 artwork types
  - Front cover (default)
  - Back cover
  - Disc art
  - Icon/thumbnail
  - Artist photo
- **Selection-Based Display**: Shows artwork for selected track, falls back to now playing
- **Interactive Navigation**: Arrows on hover to cycle through available artwork types
- **Context Menu**: Right-click to quickly switch artwork type
- **Per-Instance Configuration**: Each panel remembers its selected type
- **Layout Parameters**: Set default type via layout config (e.g., `albumart_ext type=back`)
- **Dual Panel Support**: Display multiple artwork types side by side
- Native macOS rendering with proper scaling
- Dark mode support
