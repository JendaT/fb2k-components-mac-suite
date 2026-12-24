# YouTube streams

**Created**: 2026-12-24 (measured that day, yt-dlp 2026.12.12, on a home connection in Prague)
**Component**: Cloud Streamer (`Core/RangeReader`, `Core/YouTubeLink.h`, `Integration/RangedStreamFile`, `CloudInputDecoder.mm`)

A YouTube item is `youtube://<video id>`. yt-dlp turns it into a googlevideo.com link to an AAC stream in fragmented MP4 (format 140). Four things make these links different from SoundCloud's.

| Fact | Measured | What the component does |
|---|---|---|
| A plain download is throttled | 30 KB/s, twice the playing speed; a range request gets 2 to 9 MB/s | `RangeReader` reads 512 KB ranges, one ahead |
| Some links work only later | 403 for the first 4 to 6 s after the lookup, then fine. yt-dlp gives the time as `available_at` | The decoder waits until then; an abort ends the wait |
| Links end | `expire=` in the link, about 6 h | Cached until 5 minutes before. A 403 while playing looks the video up again and goes on at the same byte, if the size is the same |
| No file extension | `/videoplayback?...` | The MP4 inputs get the file as `stream.m4a`; each one is tried, as TIDAL does |

Also:
- `formats[0]` is a storyboard image, so yt-dlp is given `-f` and only the top-level `url` is used.
- yt-dlp needs deno for YouTube and looks for it in PATH, which has no Homebrew folder in an app opened from Finder. `YtDlpProcess` adds it.
- `embed/videoseries` and `embed/live_stream` look like video ids (11 characters) and aren't.
- Live streams have only HLS manifests, so yt-dlp answers "Requested format is not available".

## Which client yt-dlp uses

yt-dlp asks YouTube as several clients and picks format 140 from its TV client, whose links are the ones that start late.

| | Lookup | Wait | Sum |
|---|---|---|---|
| yt-dlp's default | 2.4 s | 0 to 6 s | 2.4 to 8.4 s |
| `player_client=visionos` | 1.3 s | none in 24 of 24 lookups | 1.3 s |

The default is used: it is what yt-dlp keeps working as YouTube changes. Naming a client is faster, but client names come and go.

## Not checked in foobar2000 yet

- Which MP4 input takes the stream, and whether it reads the whole file first. A 2 h mix is 135 MB and 16 to 26 s to read in full; if starts take that long, that is why. With debug logging on, the console gives the time and the number of requests: a few is right, hundreds is a full read.
- WebP covers (YouTube's thumbnails). macOS reads them.
