# ShellVanced Playlist Page (Spotify-style) — Design

Date: 2026-11-27 · Component: `extensions/foo_jl_shellvanced_mac` · Status: draft for approval

## Intent

The playlist page in the shell is SimPlaylist's classic grouped grid (album group headers, big per-album cover column, column headers). The user finds it dated and wants it to look and behave like Spotify's current playlist page. Album pages already have a Spotify-style layout (`SVAlbumPageViewController`); playlists should match it.

## Goals

- A flat, Spotify-style playlist page inside ShellVanced: big header + flat track list.
- Sidebar playlist rows with a cover mosaic thumbnail and "N songs" subtitle.
- The playlist actions the user relies on keep working on the new page: play, queue, edit order, add, remove, undo. The Behaviour section is the exhaustive list; anything else SimPlaylist offers (copy/cut/paste, column customisation, grouping) is intentionally not carried over.

## Non-goals

- Changing SimPlaylist. It stays exactly as is for classic layouts (`vanced=1` shell mode is simply no longer hosted by the shell's playlist page).
- Spotify's right-hand "Now playing" panel (separate later project).
- Forcing a dark theme. The page follows macOS light/dark appearance like the rest of the shell.
- Album grouping on playlist pages (album pages keep album context).
- Sorting modes ("Custom order" menu), recommendations, collaborative/remote features.

## Anti-goals

- Losing the queue or changing playback semantics: playing from the page must behave exactly like the current shell double-click (`upnext::fb::playPlaylistIntoNowPlaying(pl, idx, preserveQueue)` with SimPlaylist's `kDoubleClickPreservesQueue` setting value, default true).
- Editing the wrong playlist (e.g. after a rename, a reorder from another panel, or the playlist being deleted while shown).
- Jank on big playlists: pages must stay smooth at 10,000+ items.

## Approaches considered

1. **New ShellVanced playlist page built on the album page's parts** — chosen by the user. SimPlaylist stays untouched; playlist editing is re-implemented on the new page.
2. Flat "Spotify mode" inside SimPlaylist — keeps every SimPlaylist feature, but adds a second rendering path to a ~6,000-line custom grid shared with classic layouts. Rejected: slower and riskier.

## The page

```
┌──────────────────────────────────────────────────────────────┐
│ ┌────┬────┐  Playlist                                        │
│ │ ▣  │ ▣  │  Tek                                  (big bold)  │
│ ├────┼────┤  28 songs · 3 h 12 min                           │
│ │ ▣  │ ▣  │                                                  │
│ └────┴────┘  (▶)  ⤨  ⋯                         🔍            │
├──────────────────────────────────────────────────────────────┤
│  #   Title                      Album              ☆☆☆  ⏱    │
│  1   ▣ Pipeline                 Violent            ☆☆☆  6:50 │
│        Pneumatix                                             │
│  ▶   ▣ Synthetic   (hover row)  Violent            ☆☆☆  6:32 │
│        Pneumatix                                             │
│  ♫   ▣ Knidos      (playing: accent-coloured title)     8:30 │
└──────────────────────────────────────────────────────────────┘
```

- **Header** (same metrics/style family as the album page header): cover mosaic (2×2 of the first four distinct album covers in playlist order; one cover fills the square if only one album; a placeholder if none), small caption "Playlist", playlist name (large, bold, truncates), meta line "N songs · total duration" (durations summed; "about" not needed), round accent Play button (plays from the first track), Shuffle button (same as the album page: plays a shuffled copy of this playlist into Now Playing; does NOT change foobar's global playback order), ⋯ menu (Rename, Delete playlist, Play Next, Add to Queue), 🔍 filter toggle on the right.
- **Track rows** (two-line, ~52 pt): index column (shows ▶ on hover; an animated/♫ indicator or accent colour for the playing track), 40 pt rounded cover thumbnail, title (primary) over artist (secondary), Album column, rating stars (the user rates tracks; compact 5-star display from `%rating%`, click runs the same rating context-menu command AlbumViewVanced uses; if no rating component/command is present the column is hidden), duration right-aligned. Column header row: `#`, `Title`, `Album`, rating, ⏱ — non-sortable.
- **Hover/selection**: rounded full-width hover tint; native selection; playing track title in the accent colour.
- **Empty playlist**: centered "This playlist is empty — drag tracks here or use Add to playlist".

## Behaviour

- Double-click / Return on a row: play into Now Playing from that track (queue preserved per setting). Clicking the hover ▶ in the index column does the same.
- Multi-select (click, ⇧-click, ⌘-click, ⌘A); Delete/Backspace removes the selected items from the playlist.
- Undo/redo: every mutation (remove, reorder, drop-in) first calls foobar's playlist undo backup for that playlist; ⌘Z / ⇧⌘Z undo/redo while the page has focus.
- Drag rows within the page to reorder (single or multiple, contiguous or not). Drop tracks from other elements (AlbumViewVanced/SimPlaylist row pasteboard `com.foobar2000.simplaylist.rows`) or files/folders (`NSPasteboardTypeFileURL`) to insert at the drop position. Rows dragged out of the page use the same pasteboard type so the sidebar's playlist drop targets accept them.
- Context menu on rows: Play, Play Next, Add to Queue (existing `upnext::fb` helpers), Remove from playlist, Go to album (opens the shell Album page), Go to artist (opens the Artist page), Add to playlist ▸ (other playlists + New playlist…, copies), and a final "More" submenu with foobar's full context menu for the selection (Properties, third-party entries); multiple selection applies to all.
- ⌘F (while the playlist page is shown) opens the in-page filter; filtering matches title/artist/album case- and accent-insensitively; Esc clears and closes. Editing actions (reorder) are disabled while filtered; play/queue/remove act on the visible selection.
- Keyboard: ↑/↓ move, Space keeps its global play/pause meaning (passed up), Q adds selection to queue (consistent with other pages).
- Playing indicator: a row is marked playing when its track handle equals the playing track AND the Now Playing source label equals this playlist's name; if the track appears more than once, only the first match is marked.
- Active playlist: showing a playlist page still makes it foobar's active playlist, and the shell still follows the active playlist when it changes elsewhere (other panels' "add to playlist" keeps landing there).
- Live updates: the page follows playlist changes made elsewhere (items added/removed/reordered/modified, rename, delete). If the shown playlist is deleted, the shell falls back as it does today. The playing-track indicator follows playback.
- Scroll position and selection survive data-only updates (metadata/rating changes), like the album grid.

## Sidebar

- Playlist rows: 40 pt rounded mosaic thumbnail (same mosaic logic, small), name (primary) and "N songs" (secondary) instead of the trailing count. Row height matches artist rows. Rename-inline, drag-drop targets and context menu keep working.

## Constraints

- macOS 12 deployment target; ObjC++ with the foobar2000 Mac SDK; all ObjC classes `SV`-prefixed (process-global class names).
- Build only with `./Scripts/build.sh` (`--regenerate` after adding files); pure logic in headers under `src/Core` with tests in `Tests/` (existing harness).
- Album art via `album_art_manager_v2` off the main thread, cached; thumbnails decoded at display size. Mosaic generation must not block the main thread.
- Playlist mutations through `playlist_manager` on the main thread, addressed by playlist index re-resolved by name/handle immediately before each mutation (indices can shift).
- Now Playing playlist is never shown as a page (unchanged).

## Decided by the user

- Approach 1 (new page in ShellVanced), flat list (no album grouping).
- Feature list above (double-click/Return play keeping queue, multi-select, Delete, drag reorder, drop to add, context menu, ⌘F filter, follows light/dark).

## My calls (user may override)

- Rating column kept (user rates tracks everywhere else).
- Shuffle button matches the album page (shuffled copy into Now Playing, global order untouched).
- Undo/redo via foobar's playlist undo; full foobar context menu under "More"; "Add to playlist ▸" added.
- Playing indicator rule and keeping the active-playlist sync (see Behaviour).
- Rating column via `%rating%` + the existing rating command, hidden when unavailable.
- Album column shown; hidden automatically when the page is narrow (< ~600 pt).
- SimPlaylist's `vanced=1` mode remains in its code (no removal) but the shell no longer hosts it.

## Left to the builder

- Exact spacing/typography within the stated style family; animations (subtle or none).
- Internal structure (one controller + views vs. shared base with the album page), caching strategy, mosaic rendering details.
