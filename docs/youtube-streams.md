# YouTube streams

**Created**: 2026-12-24 (measured that day, yt-dlp 2026.12.12, on a home connection in Prague)
**Component**: Cloud Streamer (`Core/RangeReader`, `Core/YouTubeLink.h`, `Integration/RangedStreamFile`, `CloudInputDecoder.mm`)

A YouTube item is `youtube://<video id>`. yt-dlp turns it into a googlevideo.com link to an Opus stream in WebM (format 251). Four things make these links different from SoundCloud's.

| Fact | Measured | What the component does |
|---|---|---|
| A plain download is throttled | 30 KB/s, twice the playing speed; a range request gets 2 to 9 MB/s | `RangeReader` reads 512 KB ranges, one ahead |
| Some links work only later | 403 for the first 4 to 6 s after the lookup, then fine. yt-dlp gives the time as `available_at` | The decoder waits until then; an abort ends the wait |
| Links end | `expire=` in the link, about 6 h | Cached until 5 minutes before. A 403 while playing looks the video up again and goes on at the same byte, if the size is the same |
| No file extension | `/videoplayback?...` | foobar2000's inputs get the file as `stream.mka` (or `stream.m4a`, by the link's `mime=`); each one is tried, as TIDAL does |

Also:
- `formats[0]` is a storyboard image, so yt-dlp is given `-f` and only the top-level `url` is used.
- yt-dlp needs deno for YouTube and looks for it in PATH, which has no Homebrew folder in an app opened from Finder. `YtDlpProcess` adds it.
- `embed/videoseries` and `embed/live_stream` look like video ids (11 characters) and aren't.
- Live streams have only HLS manifests, so yt-dlp answers "Requested format is not available".

## Which client yt-dlp uses

yt-dlp asks YouTube as several clients and picks the audio from its TV client, whose links are the ones that start late.

| | Lookup | Wait | Sum |
|---|---|---|---|
| yt-dlp's default | 2.4 s | 0 to 6 s | 2.4 to 8.4 s |
| `player_client=visionos` | 1.3 s | none in 24 of 24 lookups | 1.3 s |

The default is used: it is what yt-dlp keeps working as YouTube changes. Naming a client is faster, but client names come and go.

## Opus, not AAC

Measured inside foobar2000 2.26 on a mix of 2 h (110 MB):

| | Start from a cached link | Far seek |
|---|---|---|
| AAC in MP4 (format 140) | 25 s, 225 requests | 0.04 s |
| Opus in WebM (251) | 0.03 s, 2 requests | 18 s |
| Opus with `WebMIndex` | 0.03 s, 2 requests | under 0.2 s |

- The MP4 is in 10 s fragments, and foobar2000 visits every one before it plays.
- foobar2000's WebM reader ignores the index (Cues) at the start of the file: a seek walks every cluster from the first.
- So a seek opens a new decoder on the same stream, with the clusters before the wanted one shown as one empty element (Void), which readers skip (`RangedStreamFile::skipTo`).
- The reader counts packets and ignores the times in the file. After a skip its time starts at the cluster, so the seek is relative to it. Packets are 20 ms; the file's times are rounded to 1 ms, hence `opusPacketStart`.
- Checked: the audio after a seek equals straight playback, sample for sample, at 7 places in 3 videos (one was a sample off).
- AAC is left as the fallback for a video without Opus. A long one starts slowly.

WebP covers work. The Cloud Browser panel's third segment hasn't been looked at on screen.
