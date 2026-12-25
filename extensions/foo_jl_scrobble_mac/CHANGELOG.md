# Changelog

All notable changes to foo_jl_scrobble (Last.fm Scrobbler) will be documented in this file.

## [1.5.0] - 2026-12-25

### Added
- **More services**: Scrobbles to Libre.fm, ListenBrainz, Rocksky, teal.fm, Maloja, Koito, Pleroma, and one other GNU FM and one other ListenBrainz server; use any number at once, each with its own queue.
- **Not yet tested with a real account**: Libre.fm, ListenBrainz, Rocksky and Pleroma; please report problems.
- **Slideshow**: New header button cycles through Recent Tracks, Top Albums, Top Artists and Top Tracks; right-click sets the interval (5 s to 1 hour) and which screens are included.
- **Suite popover**: The download button beside "?" installs or updates the suite's other components.
- **Chart Type**: New submenu in the widget's context menu, for widgets too narrow for the header button.
- **Component details**: A "?" button next to the preferences title shows the component file, version and layout element names, ready to copy.

### Changed
- **Preferences**: A services list with status replaces the Last.fm account section and the session counter; the queue table shows the service.
- **Preferences scroll**: The page scrolls when the window is too short for it.
- **Reload icon**: Now the standard macOS refresh symbol.
- **Chart arrows**: Soft radial shade around each chevron instead of full-height bands.
- **Empty and error screens**: The header row stays visible above the message.
- **Narrow widgets**: Header pills no longer cover the profile image.
- **Show Stats in Tracks view**: Turning it off no longer replaces the recent tracks with "No listening data yet".
- **About**: Shows the layout element name (`lastfm_scrobbler`) and the preferences path; the copyright notice is replaced by the MIT license line.
- **Preferences title**: Same size as foobar2000's own page titles.

### Fixed
- **Lost scrobbles**: Scrobbles made while offline, or being sent when foobar2000 quits or crashes, are kept and sent later instead of discarded.
- **Rejected batch**: One scrobble that Last.fm rejects no longer takes the rest of its batch with it.
- **Queue selection**: Stays on the selected scrobbles when the queue changes.
- **Failed chart refresh**: No longer shows the previous chart under the new title.
- **Glass background**: The widget no longer goes blank once the style-switch animation ends.
- **Fast switching**: A late reply no longer overwrites the screen now shown.
- **Refresh in Tracks view**: Refresh Now and Chart Period no longer load charts while Recent Tracks is shown.
- **Reload hover**: No longer stays highlighted after the pointer leaves the widget.

## [1.4.1] - 2026-10-12

### Changed
- **Scrobble timing**: Submitted at the next track change, pause, stop or quit instead of mid-play, so a scrobble no longer shows on the profile next to its own Now Playing entry — contributed by [@Scannou](https://github.com/Scannou) (#29)
- **Widget layout**: Computed in one geometry pass shared by drawing and click handling; style switches no longer force a redraw.
- **Requirements**: macOS 12 or later (was 11); current Xcode can no longer build for macOS 11.

### Fixed
- **Quit mid-track**: The last scrobble is saved at shutdown and submitted on next launch with its original start time.
- **Listening streak**: No longer one day too high when nothing has been scrobbled today.
- **Stop after scrobble**: A track already scrobbled is no longer queued a second time on stop.

### Technical
- **Testable core**: Playback tracking, Last.fm signing/parsing, error policy, queue/dedup, streak logic and widget layout moved into pure modules; unit tests (`Scripts/run_tests.sh`) gate every build.
- **Queue persistence**: Queue writes go through one serial queue; shutdown saves synchronously.

## [1.4.0] - 2026-05-17

### Added
- Scrobble Queue table in preferences with multi-select delete and confirmation

### Fixed
- Scrobbles lost for artists with `&`, `=`, `+`, `#` in name (e.g. Simon & Garfunkel) — contributed by [@Scannou](https://github.com/Scannou)
- Album art not appearing in Recent Tracks until view switch
- UI freeze during cache save (blocking disk I/O on main thread)
- Nil pointer crashes in image loading paths
- Double-scrobble on rapid track changes

### Changed
- Async album art downloads with NSCache (previously synchronous and unbounded)
- Hardened auth flow, keychain storage, and notification observers

## [1.3.0] - 2026-02-13

### Added
- Recent Tracks view mode showing scrobbled tracks list with album art and relative timestamps
- View mode switcher pill (Charts / Tracks) in widget header
- Track count selector (10 / 30 / 50) for recent tracks list
- Left/right arrow navigation to cycle between view modes
- Scrollable content area (trackpad/mouse wheel) for both tracks list and album grid
- Live Now Playing indicator: currently playing track appears instantly at top of tracks list (zero API calls)
- Auto-refresh on scrobble: tracks list refreshes 15 seconds after a scrobble, with debouncing for rapid skips

### Changed
- Content area now clips and scrolls when items exceed available space
- Scroll position resets automatically when switching view mode, period, type, or data

## [1.2.0] - 2026-02-01

### Added
- Artist image scraping from Last.fm website (API deprecated artist images in 2019)
- Track images via album artwork lookup using track.getInfo API
- Widget background customization in preferences (color picker)
- Glass background effect option (NSVisualEffectView)
- Reload button in widget header for manual refresh
- Rank display in tooltip for bubble view (#1, #2, etc.)

### Changed
- Footer is now sticky at bottom of widget
- Bubble view is vertically centered between header and footer
- Removed rank badges from bubble view (cleaner look, rank shown in tooltip)
- Scrobbled today count updates after each successful scrobble
- Error handling improved: partial failures show in footer instead of full-screen error

### Fixed
- Animation duplicate issue where items appeared both animated and at final positions
- Layout transitions now properly suppress drawing during animation

## [1.1.0] - 2025-12-30

### Added
- Stats widget for foobar2000 layout system
- Top albums grid display (weekly/monthly/all time)
- Top artists and tracks navigation (UI ready, API pending)
- Profile image and username display
- Scrobbled today counter
- Queue status indicator
- Album artwork loading with caching
- Click albums to open on Last.fm
- Click profile link to open user library on Last.fm
- Context menu for period selection and refresh

### Fixed
- Widget properly supports container column resizing

## [1.0.0] - 2025-12-26

### Added
- Initial release
- Last.fm authentication via web browser
- Automatic scrobbling after 50% or 4 minutes played
- Now Playing notifications
- Offline queue with automatic retry
- Preferences page for configuration
