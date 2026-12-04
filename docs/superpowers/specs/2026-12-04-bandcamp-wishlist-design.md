# Bandcamp wishlist in foobar2000: design

## Intent
The user wants to browse their Bandcamp wishlist in their own player and, from an artist or label, see what
else of theirs is on the wishlist, to decide what to buy. Bandcamp's site can't do that.
Extends `2026-12-03-bandcamp-design.md`, whose wishlist non-goal is dropped (user's decision).

## Goals
- A **Wishlist** row under **Bandcamp** in the ShellVanced sidebar, with the same grid, search and playback.
- Artist and label pages list that artist's or label's wishlist albums in a **Wishlist** section of their own
  (user's decision). Pages also open for artists and labels known only from the wishlist.
- The user enters their Bandcamp profile in Preferences > Tools > Bandcamp (user's decision).

## Non-goals
Adding or removing wishlist items (done on Bandcamp), buying, downloading, better quality than 128 kbps.

## Anti-goals
- Wishlist songs in Play / Shuffle of an artist or in album counts. (The artist list shows wishlist-only artists with a heart: user's decision, 2026-12-04.)
- A wishlist failure breaking the purchases.

## Measured facts (2026-12-04, no login, public pages)
- `https://bandcamp.com/<profile>` holds the fan id: attribute `data-blob` of the element `id="pagedata"` is
  HTML-escaped JSON; `fan_data.fan_id` (number), `wishlist_data.item_count`, `wishlist_data.hidden`. About 410 KB.
- `POST https://bandcamp.com/api/fancollection/1/wishlist_items`, JSON `{"fan_id":n,"older_than_token":"<unix time>::a::","count":100}`
  -> `items`, `more_available`, `last_token` (the next token). 228 items in 3 calls, about 6 s.
  Item fields used: `tralbum_type` ("a"/"t"), `tralbum_id`, `item_title`, `band_name`, `item_url`, `num_streamable_tracks`.
- `https://bandcamp.com/api/mobile/24/tralbum_details?band_id=1&tralbum_type=a|t&tralbum_id=<digits>`, about 0.7 s, 9 KB:
  `title`, `tralbum_artist`, `band.name` (the seller), `bandcamp_url`, `art_id`, `release_date` (unix), `tracks[]` with
  `track_id`, `title`, `track_num`, `duration`, `band_name`, `streaming_url["mp3-128"]`. Works for single tracks and for a
  track of an album (`t`). All 138 songs of 20 random albums were streamable.
- `streaming_url` is `https://bandcamp.com/stream_redirect?enc=..&track_id=..&ts=..&t=..`; it answers 302 to `*.bcbits.com`,
  which supports ranges (206).
- Cover: `https://f4.bcbits.com/img/a<art_id>_16.jpg` (700 px, 158 KB) or `_10` (1200 px, 718 KB).

## Approaches
1. **A second service, same album dictionaries (chosen).** `jl_remote_wishlist` in `shared/jl_remote_albums_api.h`. Code that
   reads the purchases never sees wishlist albums unless it asks. Trade-off: each place that should show them opts in.
2. A `wishlist` flag on the purchases list. Every existing reader would have to filter, and one miss leaks songs into Play.

## Design
**Bandcamp component.** Profile setting (accepts a name or any bandcamp.com link to it). Catalogue of its own, cached in
`~/Library/Application Support/foo_jl_bandcamp/wishlist.json`: list calls plus one details call per new item, one at a time,
published as they arrive. Refreshed at startup, when the page opens if older than 10 minutes, and when the profile changes.
Albums bought since are left out. Songs keep `bandcamp://track/<digits>`; a purchased song streams through the login, any other
through the public link. Wishlist albums are matched with the library too, so a copy on the Mac plays.

**AlbumViewVanced.** `setWishlistSource:` shows the wishlist. With an artist filter, a "Wishlist" section follows the others:
albums whose artist, a track artist or seller is that name, without the ones already on the Mac.

**ShellVanced.** Row, page, history and restore like Bandcamp's. Album pages name the seller (label) as a link next to the artist.

## Errors
No profile, unknown profile, private wishlist and offline each have their own status text; cached albums stay visible.

## Left to the builder
Names, file split, placement of the label link.
