# PlayVanced Changelog

## [Unreleased]

### Added
- **Background spectrum**: Winamp-style 75-band analyser behind the bar while playing, in colours from the album art; off by default, enable and set its opacity in Preferences > Display > PlayVanced (or right-click empty bar space).
- **Visualizer button**: Waveform button between Now Playing and Full Screen opens or closes the Visualizer page; lit while shown; hidden when ShellVanced or MilkVanced is missing; hides before Now Playing on narrow bars.
- **Full screen button**: Last button at the right end of the bar toggles Now Playing full screen; lit while active; hidden when ShellVanced isn't in the layout.
- **Now Playing view button**: Button at the right end of the bar opens or closes the Now Playing view; lit while it is shown; hidden when ShellVanced isn't in the layout.
- **Up Next popover**: List button in the bar shows Now playing, Queued and "Next from" sections; reorder, remove, clear.
- **Keyboard shortcuts**: Space play/pause, ⌘←/→ prev/next, ⌘↑/↓ volume, ⌘S shuffle, ⌘R repeat, ⌥⌘U Up Next.
- **Shortcut hints**: Holding ⌘ for half a second shows each button's shortcut (⌘S, ⌘←, ⌘→, ⌘R, ⌥⌘U, ⌥⌘V) under it, only when the key would work; fades in 0.12 s (none with Reduce Motion).
- **Loading state**: While a streamed song opens, the bar shows its cover with a spinner, title and artist instead of "Nothing queued".
- **Queue feedback**: Adding to the queue pulses Up Next and shows "Added N tracks to queue".

### Changed
- **Transport spacing**: More room between the play controls and the progress bar.
- **Track info click**: Title opens the album page and artist the artist page in ShellVanced; hover accents only the line under the pointer.
- **Spotify-style bar**: Shuffle, prev, round Play, next, repeat centred above the progress bar with times at its ends; rating moved under the artist; right icons centred on the bar.
- **Drop on bar**: Dropped tracks are added to the up-next queue (or play immediately when idle) instead of the active playlist.
- **Stopped bar**: All controls stay visible when stopped; Play/Space starts what you queued.
- **Stop button**: Removed from the bar (Pause covers it; Stop stays in the Playback menu).
- **Play keeps the queue**: Playing a track from Up Next no longer flushes queued items.

### Fixed
- **Rating click**: Clicking or hovering the 5th star now gives 5 stars instead of 4; the hit area matches the drawn stars.
- **Rating stars after a light/dark switch**: Empty stars no longer keep the old mode's colour (white on a light bar).
- **Track info release**: Pressing the title and releasing on the artist (or the reverse) no longer opens a page.

## [1.0.0] - 2026-03-20

### Added
- Initial release
- Large album art display with rounded corners
- Track metadata: title, artist, album, date, genre
- Technical info: codec, bitrate, sample rate, channels
- Progress bar with elapsed/remaining time
- Selection-aware: shows selected track info when nothing is playing
- Dark mode and vibrancy support
- Scrollable layout for smaller panel sizes
