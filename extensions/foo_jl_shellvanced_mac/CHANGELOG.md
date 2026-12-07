# ShellVanced Changelog

## [0.1.0] - Unreleased

### Added
- **Wishlist**: A "Wishlist" item under Bandcamp (⌘3) opens your Bandcamp wishlist; its albums open, play and restore like purchases (never in artist Play / Shuffle), album pages name the label as a link, and artist and label pages open for names only your wishlist has.
- **Labels filter**: A "Labels" button next to Playlists and Artists lists the record labels of your Bandcamp purchases and wishlist.
- **Label pages**: A label lists every album you have from it, bought or downloaded, followed by its albums in your wishlist.
- **Wishlist artists**: Artists and labels only your Bandcamp wishlist has are in the sidebar list too, marked with a small heart.
- **Link icons**: Artist pages show a SoundCloud icon (their profile) and a Bandcamp icon (their or their label's page), album pages a Bandcamp icon, next to the name; hidden when unknown.
- **Shortcut hints**: Holding ⌘ for half a second shows a dim ⌘1 / ⌘2 at the right of the Albums and Bandcamp rows; the name never moves, and the hint is left out when the sidebar is too narrow.
- **Bandcamp page**: With the Bandcamp component installed, a "Bandcamp" item under Albums (⌘2) opens your purchases in a second AlbumViewVanced; ⌘F focuses its search; restored at launch.
- **Bandcamp artists**: Streamed-only songs join the artist list, so Bandcamp-only artists get a page and Play / Shuffle include streamed songs.
- **Bandcamp albums**: Album pages open streamed albums, warm up their songs, and find them after a relaunch; the playing streamed song's title and artist open its album and artist page; Show in Finder is off for streamed songs.
- **Bandcamp restore**: A saved Bandcamp-only album page waits for the albums at launch instead of falling back to Albums.
- **Album pages**: Always show the whole album (local plus missing streamed songs), however opened; update when Bandcamp albums arrive.
- **Artist Play**: Library and streamed songs sort together, so albums stay in one piece; Bandcamp-only artists get a cover fallback.
- **Show in Finder**: In the right-click menu of tracks on album and playlist pages.
- **More menu**: No longer repeats Play, Add to Playback Queue and Open Containing Folder.
- **Rating hover**: Track-row stars (album and playlist pages) fill up to the star under the pointer, like the bar; clicking a star now saves the rating (row selection no longer swallows the click) and shows it at once.
- **Visualizer button support**: Answers PlayVanced's `fb2k.toggleVisualizerView`/`fb2k.visualizerViewQuery` and posts `fb2k.visualizerViewDidChange` {visible, available}.
- **Scaffold**: Initial component with the `ShellVanced` layout element.
- **Element hosting**: Embeds AlbumViewVanced via its ui_element; shows a placeholder when it isn't installed.
- **Sidebar**: Source-list sidebar with Albums home, "Your Library" header, Playlists/Artists filter chips and playlist item counts (Now Playing hidden).
- **Playlists**: Select to open the playlist page; + / ⌘N creates and renames inline; context menu Play, Rename, Delete; drop tracks or files to append.
- **Navigation**: Back/forward history, destination title bar, collapsible sidebar; last page, sidebar width and filter persist.
- **Artists**: Sidebar artist list with round photos; artist page with header (photo, counts, Play / Shuffle) over the artist's albums and "Appears on".
- **Artist photos**: Deezer lookup with strict same-name disambiguation; falls back to the newest album cover, then initials; cached on disk.
- **Shortcuts**: ⌘F/⌘L focus Albums search, ⌘[ / ⌘] back/forward, ⌘1 Albums, ⌘N new playlist, ⌃⌘S toggle sidebar.
- **Album page**: Clicking an album opens a Spotify-style page with its tracks; double-click a card to play.
- **Library search**: 🔍 in "Your Library" filters playlists and artists as you type.
- **Pinned Albums**: The Albums item stays above the scrolling library list.
- **Spotify photos**: Optional fallback for artists without a real Deezer photo; Client ID/Secret in Preferences → Display → ShellVanced (Keychain), paced and rate-limit aware.
- **Playlist page**: Spotify-style page replaces SimPlaylist: cover mosaic header, Play / Shuffle, two-line rows with thumbnails, album and rating columns; ⌘F filter; Delete, drag to reorder, drop to add, ⌘Z undo; right-click Play Next, Add to Queue, Add to Playlist, Go to Album/Artist and foobar's full menu.
- **Sidebar playlists**: Cover mosaic thumbnail and song count.
- **SoundCloud photos**: SoundCloud-first artist photos (followed accounts, then name search confirmed locally by your track titles); optional profile URL in Preferences; Spotify search is now opt-in.
- **Followed accounts**: A label or artist you follow on SoundCloud keeps its SoundCloud photo even if it was looked up before your follow list loaded.
- **SoundCloud id map and banners**: Artist id map moved to Application Support (survives cache purges); stored ids refresh photos via /users/{id}; profile banners downloaded for followed/confirmed/probable artists.
- **Artist header**: Shows the artist's SoundCloud banner behind the photo with a readability scrim and a fade into the glass; cross-fades in when it arrives.
- **Now Playing view**: Big rounded cover on a background tinted from the art, album name top left; follows playback with a cross-fade; opened from PlayVanced, closed by the button again, Back or Esc.
- **Now Playing full screen**: Toggled from the full screen button at the end of the PlayVanced bar (opens Now Playing if needed); hides the sidebar and enters full screen; button again, Esc or leaving the page restores it.
- **Album page ratings**: Rating column with clickable stars (click the current rating to clear); updates when a rating changes elsewhere.
- **Library search shortcut**: ⌘⇧F opens and focuses "Search in Your Library" from any page (shows the sidebar if hidden); ⌘F stays page search.
- **Visualizer page**: ⌥⌘V opens the MilkVanced visualizer page (placeholder without MilkVanced); again goes back; never restored at launch.
- **Visualizer window shortcut**: ⇧⌥⌘V opens or closes the MilkVanced standalone visualizer window.

### Fixed
- **Bar title click**: The album page now selects and scrolls to the playing track instead of the first or previously selected one.
- **Sidebar width**: The width you set is kept; it no longer jumps to the maximum after a restart.
- **Album page ratings**: Rating column re-reads when the page shows, the window refocuses and after rating, so it matches the bar.

### Removed
- **Key dump**: Spike logging of foobar's main-menu shortcuts.

### Fixed
- **PlayVanced bar click**: Title opens the playing track's album page, artist its artist page (`fb2k.navigateToTrack` `target`); unresolved falls back to Albums.
- **Bar click from a playlist page**: The playing track's playlist no longer flashes before the album/artist page; Back returns to the page you were on.
- **Quit crash**: ⌘Q no longer crashes (playlist callback unregistered while foobar is still up).
- **Inactive window**: Sidebar, toolbar and pages keep their translucent glass when the window loses focus instead of turning gray.
- **Artist header**: Uses the same glass background as the albums below instead of a lighter band.
- **Spotify photos**: Artist photos from Spotify load again; album lookups follow Spotify's February 2026 limit of 10 per request.
- **Compilation artists**: Artists you only have on a VA compilation get their Spotify photo when that compilation lists their track.
- **Artist photos**: Spotify is now the preferred source, with a decision log (photo-log.txt), a 120/day Spotify request budget, lazy album reads and a photo-check command-line tool.
- **Album editions**: Same-titled releases from different years no longer mix tracks; multi-disc albums play in disc order.
- **Artist names**: Case/accent variants merge (KiLLΔTK, Greek, Cyrillic); "ft"/"feat" and [ ] groups split correctly; names no longer truncate.
- **Artist photos**: Deezer placeholders and album covers posing as photos are rejected; same-name strangers need title or collaborator evidence; cover fallback tries several albums.
- **Search focus**: The library search field keeps focus while typing.
