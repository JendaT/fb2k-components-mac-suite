# foo_jl_cloud_streamer

A foobar2000 macOS component for streaming Mixcloud, SoundCloud and YouTube content directly in playlists.

## Features

- Stream Mixcloud mixes, SoundCloud tracks and the sound of YouTube videos directly in foobar2000
- Add tracks by URL, or search SoundCloud, Mixcloud and YouTube in the Cloud Browser panel
- Search Mixcloud and SoundCloud from SimPlaylist's search (needs SimPlaylist 2.1 or later)
- Full metadata display (title, artist, duration, album art)
- Seeking support for all services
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

YouTube also needs [deno](https://deno.com), which Homebrew installs along with yt-dlp, and a current yt-dlp: when YouTube stops working, run `brew upgrade yt-dlp` first.

## Installation

Not released yet. Build it from source (see below); `./Scripts/build.sh --install` installs it into foobar2000.

## Usage

### Adding Tracks

- Open foobar2000's **Add Location...** and enter a Mixcloud, SoundCloud or YouTube URL, or
- Add the Cloud Browser panel to your layout (**View → Layout → Edit Layout...**, add a line with `cloud_browser`, click **Apply**), search, and add results by double-click, Enter or drag

### Supported URLs

```
https://www.mixcloud.com/username/track-name/
https://soundcloud.com/username/track-name
https://www.youtube.com/watch?v=...   (also music.youtube.com, youtu.be, /shorts/ and /live/)
```

## Audio Quality

| Service    | Format    | Bitrate | Notes |
|------------|-----------|---------|-------|
| Mixcloud   | AAC       | 64 kbps | Service maximum |
| SoundCloud | AAC       | 160 kbps | Without subscription |
| SoundCloud | MP3       | 128 kbps | Fallback |
| YouTube    | Opus      | ~130 kbps | AAC (128 kbps) when a video has no Opus |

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
- YouTube: no live streams, playlists, or videos that need an account (age limit, members only). A video opened from a playlist adds that video.
- YouTube turns some links on only about 5 seconds after they are looked up, so a video played right after it is added starts 2 to 8 seconds later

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
