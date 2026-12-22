# foo_jl_cloud_streamer

A foobar2000 macOS component for streaming Mixcloud and SoundCloud content directly in playlists.

## Features

- Stream Mixcloud mixes and SoundCloud tracks directly in foobar2000
- Add tracks by URL, or search SoundCloud and Mixcloud in the Cloud Browser panel
- Search Mixcloud and SoundCloud from SimPlaylist's search (needs SimPlaylist 2.1 or later)
- Full metadata display (title, artist, duration, album art)
- Seeking support for both services
- Persistent metadata cache
- Automatic stream URL caching with TTL

## Requirements

- foobar2000 v2 for Mac
- macOS 12.0 or later
- **yt-dlp** (required for stream extraction)

## Installing yt-dlp

The component requires yt-dlp to be installed. Install via Homebrew:

```bash
brew install yt-dlp
```

Or download from: https://github.com/yt-dlp/yt-dlp/releases

## Installation

Not released yet. Build it from source (see below); `./Scripts/build.sh --install` installs it into foobar2000.

## Usage

### Adding Tracks

- Open foobar2000's **Add Location...** and enter a Mixcloud or SoundCloud URL, or
- Add the Cloud Browser panel to your layout (**View → Layout → Edit Layout...**, add a line with `cloud_browser`, click **Apply**), search, and add results by double-click, Enter or drag

### Supported URLs

```
https://www.mixcloud.com/username/track-name/
https://soundcloud.com/username/track-name
```

## Audio Quality

| Service    | Format    | Bitrate | Notes |
|------------|-----------|---------|-------|
| Mixcloud   | AAC       | 64 kbps | Service maximum |
| SoundCloud | AAC       | 160 kbps | Without subscription |
| SoundCloud | MP3       | 128 kbps | Fallback |

## Configuration

Access preferences via: foobar2000 > Preferences > Tools > Cloud Streamer

- **yt-dlp path**: Custom path to yt-dlp executable
- **Format preferences**: not applied yet; yt-dlp's default format is used
- **Cache management**: View stats, clear cached data
- **Debug logging**: Enable verbose console output

## Limitations

- Audio quality is limited by service restrictions
- Mixcloud offers only 64kbps AAC
- SoundCloud Go+ quality (320kbps) requires authentication (not yet supported)
- Private or region-restricted tracks may not play

## Building from Source

### Requirements
- Xcode 15+
- foobar2000 macOS SDK (SDK-2026-10-01)

### Build and Install

Build the SDK libraries once, as described in [Building from Source](../../README.md#building-from-source) in the main README, then from this directory:

```bash
./Scripts/build.sh --install
```

## License

MIT License - see [LICENSE](../../LICENSE). Part of the foobar2000 macOS components suite.

## Author

Jenda Legenda

- GitHub: https://github.com/JendaT/fb2k-components-mac-suite
- Support: https://ko-fi.com/jendalegenda
