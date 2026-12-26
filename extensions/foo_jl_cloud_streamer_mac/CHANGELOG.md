# Changelog

All notable changes to Cloud Streamer will be documented in this file.

## [Unreleased]

### Added
- **Search sources**: SimPlaylist's search can search Mixcloud while you type and SoundCloud on Return; Return shows up to 50 results in the Browser.
- **YouTube**: Plays video, YouTube Music, Shorts and youtu.be links as audio (Opus, about 130 kbps) with title, artist, cover and chapters.
- **YouTube search**: Third service in the Cloud Browser panel.

### Fixed
- **Search**: A new search stops the SoundCloud search still running instead of waiting for it.
- **Several Cloud Browser panels**: Two Cloud Browser panels no longer cancel each other's search.
- **Mixcloud search text**: Searches with a space, "&" or a quote now find what was typed.
- **yt-dlp**: Safe when a search, playback and the preferences page use it at once; a running yt-dlp stops when foobar2000 quits.
- **yt-dlp and Homebrew**: yt-dlp finds deno and other Homebrew tools when foobar2000 is opened from Finder.
- **Missing metadata**: A field yt-dlp leaves empty (null) no longer crashes the component.
- **Chapters**: Mixcloud tracklists and YouTube chapters stay when a track is played again from the cache.
- **Stop while loading**: Stop or Next during a lookup is answered at once.
- **Stream addresses**: Error messages and the console no longer show the private part of a stream's address.

### Technical
- **Search jobs**: Each search has its own cancel flag and runs on one queue per client and service; results arrive once on the main thread, never after quit, and quit cancels every search.
- **Mixcloud search errors**: Rate limit, timeout, cancel and "network down" now arrive as error codes; result ids are `username/slug` instead of the slug alone.
- **Source engine**: Both sources implement `jl_source_api.h` v1 on one engine, tested on the real search queues against `jl_source_contract.h`; a search and its resolve share one job.
- **yt-dlp process**: One tested runner for every yt-dlp run, with abort, timeout, kill after 1 s and quit; the validated path has a lock and must match the configured one.
- **Mixcloud time limit**: A search ends at its timeout even while data still arrives.
- **Ranged streams**: YouTube is read in 512 KB ranges with one piece of read-ahead, since a plain download is held to 30 KB/s; a link that runs out is replaced without leaving the position. See `docs/youtube-streams.md`.
- **WebM seeking**: The file's own index is used, which foobar2000's reader ignores; a far seek in a two-hour mix takes 0.2 s instead of 18 s.

## [0.2.0] - 2026-02-18

### Features
- Cloud Browser panel with search UI for browsing SoundCloud and Mixcloud
- SoundCloud search via yt-dlp (`scsearch`)
- Mixcloud search via native GraphQL API
- Service selector (segmented control) to switch between SoundCloud and Mixcloud
- Track artwork thumbnails with async loading
- Double-click or Enter to add and play tracks
- Drag-and-drop tracks to playlists
- Mixcloud tracklist fetching from GraphQL API (yt-dlp does not extract these)
- Embedded CUE sheet generation from Mixcloud tracklist sections
- Persisted search query and selected service across sessions

### Fixes
- Artist field for Mixcloud now shows uploader name, not tracklist artists
- Use internal URL scheme for drag-drop (routes correctly to input decoder)

## [0.1.0] - 2025-12-30

Initial experimental release.

### Features
- Stream Mixcloud and SoundCloud content directly in foobar2000
- Support for internal URL schemes (`mixcloud://`, `soundcloud://`)
- Support for web URLs (`https://mixcloud.com/...`, `https://soundcloud.com/...`)
- Automatic metadata extraction (title, artist, duration, thumbnail)
- Chapter/tracklist support for DJ sets (embedded CUE sheet)
- Stream URL caching with automatic expiry refresh
- Album art extraction and display
- Preferences page for yt-dlp path configuration

### Technical
- Uses yt-dlp for stream resolution and metadata extraction
- Async pipe reading to prevent deadlocks with large JSON output
- Robust URL parsing with malformed URL correction
- Metadata and thumbnail caching for fast playlist operations

### Requirements
- foobar2000 v2 for macOS
- yt-dlp installed (auto-detected from Homebrew or configurable path)
