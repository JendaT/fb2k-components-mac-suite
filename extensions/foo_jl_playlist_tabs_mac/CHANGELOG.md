# Changelog

All notable changes to Playlist Tabs will be documented in this file.

## [Unreleased]

First version, 0.1.0.

### Added
- **Tabs**: One per playlist with the active one marked; follows playlists being made, renamed, moved, locked and deleted.
- **Switch and rename**: A click switches to the playlist, a double-click renames it.
- **Right-click menu**: New Playlist, Rename and Delete; deleting asks first if the playlist has tracks, and locked playlists are left alone.
- **Scrolling**: The row scrolls sideways, also with a mouse wheel, and brings the active tab into view.
- **New playlist button**: "+" after the last tab.
- **Restore Playlist**: The right-click menu lists the deleted playlists that foobar2000 still has and brings one back.
- **Duplicate**: The right-click menu copies a playlist next to it; the copy of an autoplaylist is a normal playlist with its current tracks.
- **Autoplaylists**: New Autoplaylist takes a query and a sort pattern, and says what is wrong with one; Autoplaylist Properties opens an existing one.
- **Load and Save**: foobar2000's own dialogs from the right-click menu; Save switches to the playlist first.
- **Middle click**: Deletes a playlist, with the same question as in the menu if it has tracks.
- **Playing mark**: "▶" before the name of the playlist that is playing.
- **Reorder**: Drag a tab to move its playlist; a line shows where it goes, and the row scrolls at its ends.
- **Drop on a tab**: Tracks from SimPlaylist, Album List, ReFacets or another component of the suite, and files and folders from Finder, are added to the end of the playlist; autoplaylists take none.
