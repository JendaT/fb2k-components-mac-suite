# Bandcamp Changelog

## [0.1.0] - Unreleased

### Added
- **Scaffold**: Initial component with version and about page.
- **Matching core**: Folded album and song keys; matches a Bandcamp album to a local one by title, artist and songs.
- **Link core**: `bandcamp://track/<id>` paths, bcbits.com-only redirects and signed-link expiry and renewal.
- **Block core**: 256 KB block ranges, read-ahead and a thread-safe LRU block cache.
- **Streaming**: Songs open from memory (shared 256 KB blocks, read-ahead, preload of the next song, link renewal, retries); aborts never mark a song as broken.
- **Covers**: Album art for Bandcamp songs, cached on disk by cover id.
- **Metadata hints**: Keep the bitrate and codec foobar2000 already holds; unchanged songs are skipped.
- **Library matching**: Each purchased song plays the local file when the library has it, else the stream; shared service `jl_remote_albums` publishes the albums (rematch 2 s after library changes).
