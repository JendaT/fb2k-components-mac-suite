# Bandcamp Changelog

## [0.1.0] - Unreleased

### Added
- **Login**: Preferences > Tools > Bandcamp; stored only in the macOS Keychain.
- **Collection**: Your purchases, cached on disk and refreshed in the background.
- **Page links**: Each album knows its Bandcamp page and seller, so ShellVanced can open them.
- **Compilations**: Shown under the label that sells them instead of "V.A".
- **Streaming**: Songs of a clicked album and the next song are preloaded, so they start without the usual wait.
- **Local files first**: A purchased song plays from your library when you have it, else it streams.
- **Covers**: Album art for streamed songs.
- **Refresh on demand**: Purchases and wishlist can be reloaded at once from the Bandcamp and Wishlist pages (↻ button).
- **Wishlist**: Your public Bandcamp wishlist (profile set in Preferences > Tools > Bandcamp, no login needed), cached, matched with your library and streamable; albums you bought are left out.
- **Labels**: Looks up once whether a selling page is a label on Bandcamp (used by the sidebar's Labels filter).
- **Rate limit**: When Bandcamp answers "too many requests", wishlist loading and previews pause and resume; a song that cannot open says so.
- **Names**: Track numbers, "Artist - Title" credits, "V.A" and double purchases of one release are cleaned up; the raw names stay saved.
