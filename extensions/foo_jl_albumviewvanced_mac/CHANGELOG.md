# Changelog

## [Unreleased]

### Added
- **Play / Play Next / Add to Queue**: Unified actions on albums and tracks; all playback goes through the single "Now Playing" up-next list.
- **Artist filter**: `setArtistFilter:` API shows an artist's albums plus an "Appears on" section (used by ShellVanced's artist page).
- **Search shortcuts**: ⌘F / ⌘L focus the search field.
- **Open-album handler**: Hosts (ShellVanced) can open an album page on click; double-click plays, cards stay draggable.
- **Bandcamp albums**: `setRemoteSource:` shows the Bandcamp component's purchases as their own page (search by title and artist, status text when empty, refreshed when shown).
- **Artist pages**: With the Bandcamp component, unmatched purchases are added and missing streamed songs appear in the local album.
- **Faster opening**: In ShellVanced a clicked album opens after 0.25 s instead of the full double-click time.
- **Preload**: Clicking or playing an album preloads its streamed songs.
- **Download icon**: The Bandcamp page marks albums that are on your Mac in green; elsewhere a cloud marks albums with streamed songs.
- **Label pages**: `setArtistFilter:albumPaths:` also lists the albums a label released by other artists.
- **Refresh button**: The Bandcamp and Wishlist pages have a ↻ button (⌘R) that reloads at once, with a spinner while loading.
- **Wishlist sorting**: A menu next to the search field sorts the wishlist by artist or by date added (newest first).
- **Wishlist**: `setWishlistSource:` shows the Bandcamp wishlist (search by title, artist and seller); artist pages get a "Wishlist" section after "Appears on".

### Changed
- **Album stars**: Display-only, showing the average of the rated tracks; rate tracks individually (clicking an album's stars no longer rates every track).
- **Context menu**: Replaces "Add to Now Playing" / "Add to Playback Queue" with the unified actions; duplicate foobar entries hidden.
- **Q key**: Adds the album or track to the end of the up-next list.

### Fixed
- **Missing year**: Albums without a date tag show no year instead of "?".
- **Streamed covers**: A failed `bandcamp://` cover is retried after 60 s; grids that share a cover load all redraw when it arrives.
- **Drag**: Streamed songs no longer write bogus file URLs to the pasteboard.
- **Stale rebuilds**: Older search results can no longer overwrite newer ones.
- **Arrow keys**: Select the first album when nothing is selected instead of jumping to the bottom.
- **Selection on rebuild**: Play-count/rating updates keep the selected and expanded album.

## [1.0.0] - 2026-03-20

### Added
- Album grid view with cover art thumbnails
- Search/filter with foobar2000 library search syntax
- In-place track list expansion on album click
- Drag & drop to SimPlaylist and Queue Manager
- Context menu with playlist/queue actions
- Keyboard shortcuts (Q to queue, Enter to send to playlist)
- Dark mode support
