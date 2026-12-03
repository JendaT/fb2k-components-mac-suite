# Bandcamp Changelog

## [0.1.0] - Unreleased

### Added
- **Scaffold**: Initial component with version and about page.
- **Matching core**: Folded album and song keys; matches a Bandcamp album to a local one by title, artist and songs.
- **Link core**: `bandcamp://track/<id>` paths, bcbits.com-only redirects and signed-link expiry and renewal.
- **Block core**: 256 KB block ranges, read-ahead and a thread-safe LRU block cache.
