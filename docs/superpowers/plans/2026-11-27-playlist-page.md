# ShellVanced Spotify-style Playlist Page Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the hosted SimPlaylist on ShellVanced's playlist page with a native, flat, Spotify-style playlist page, and give sidebar playlist rows mosaic thumbnails.

**Architecture:** A new `SVPlaylistPageViewController` (header + view-based NSTableView with two-line rows) shows one playlist addressed by name, observes it with its own `playlist_callback_impl_base`, and mutates it through `playlist_manager` with undo backups. Pure logic (mosaic pick, durations, reorder planning, filtering, playing-row rule) lives in a header-only `src/Core/PlaylistPageCore.h` with unit tests. A shared `SVCoverMosaic` renders and caches 2×2 cover mosaics for the page header and the sidebar.

**Tech Stack:** Objective-C++ (AppKit), foobar2000 Mac SDK, macOS 12 target; tests are standalone C++ under ASan/UBSan via `Scripts/run_tests.sh`.

**Spec:** `docs/superpowers/specs/2026-11-27-playlist-page-design.md`

## Global Constraints

- Component dir: `extensions/foo_jl_shellvanced_mac`. Build ONLY with `./Scripts/build.sh` (add `--regenerate` after adding files; `--install` only when the task says so). Success = all `TESTS PASSED` lines + `BUILD SUCCEEDED`. Never call xcodebuild.
- Every ObjC class name `SV`-prefixed (class names are process-global across foobar components).
- Do not modify SimPlaylist, AlbumViewVanced or PlayVanced. Shared headers (`shared/`) only if a task says so.
- Playback from the page = `upnext::fb::playPlaylistIntoNowPlaying(playlistIndex, row, preserveQueue)` where `preserveQueue` = `fb2k::configStore` bool `foo_simplaylist_mac.doubleclick_preserves_queue` (default true). Play/Play Next/Add to Queue use `upnext::fb::playNow / playNext / addToQueue` (`shared/UpNext.h`).
- Shuffle = same as the album page's `shuffleClicked:` (shuffled copy into Now Playing via `playNow`; never change foobar's playback order).
- Every mutation (remove, reorder, insert) calls `playlist_manager::playlist_undo_backup(p)` first; ⌘Z/⇧⌘Z call `playlist_undo_restore(p)` / `playlist_redo_restore(p)`.
- Re-resolve the playlist index by exact name (`SVFindPlaylistExact`) immediately before every mutation or play; if it's gone, do nothing.
- Now Playing (`shellcore::kNowPlayingPlaylistName`) is never shown as a page.
- Showing a playlist page still calls `set_active_playlist` (existing behaviour in `ShellVancedController showCurrent`).
- Drag payload type `com.foobar2000.simplaylist.rows`: NSKeyedArchiver dictionary `{sourcePlaylist: NSNumber, indices: [NSNumber], paths: [NSString]}` (see `SVReadRowsPayload` in `src/UI/ShellSidebarController.mm`).
- Album art off the main thread (`album_art_manager_v2`), decoded at display size; never block the main thread on art or titleformat for whole playlists > 500 items.
- Light/dark: system colours only (`labelColor`, `secondaryLabelColor`, `controlAccentColor`, …).
- No network, no new dependencies.

## Review Focus

1. **Index drift:** the playlist is edited elsewhere (SimPlaylist, AVV "add", undo) while the page is open → rows, selection and the next mutation must target the right items (re-resolve by name; rebuild rows from the callback).
2. **Large playlists (10,000 items):** opening, scrolling, filtering and reordering stay smooth; titleformat runs per visible row or in a background pass, not for all rows on the main thread per keystroke.
3. **Drag reorder with non-contiguous selections and drops at the very end / onto itself** → the resulting order equals the user's intent and is undoable in one ⌘Z.
4. **Playlist renamed or deleted while shown** → page title follows a rename; deletion falls back to Albums (existing shell logic) with no crash from late callbacks.
5. **Filter active + edit** → reorder disabled; remove/play/queue act on the right underlying items.

---

### Task 1: PlaylistPageCore (pure logic)

**Files:**
- Create: `src/Core/PlaylistPageCore.h`
- Test: `Tests/PlaylistPageCoreTests.cpp` (auto-discovered by `Scripts/run_tests.sh`)

**Interfaces (Produces), namespace `playlistpage`:**
- `std::vector<size_t> mosaicPicks(const std::vector<std::string>& albumKeys, size_t maxTiles = 4)` — indices of the first item of each of the first `maxTiles` distinct non-empty album keys, in order.
- `std::string formatTotalDuration(double seconds)` — `"3 h 12 min"` when ≥ 1 h, `"18 min 40 sec"` when < 1 h, `"0 sec"` for ≤ 0.
- `std::string songsLabel(size_t n)` — `"1 song"`, `"28 songs"`.
- `struct ReorderPlan { std::vector<size_t> order; size_t firstMoved; };` and `ReorderPlan planMove(size_t count, const std::vector<size_t>& selected, size_t dropRow)` — `order` is the permutation for `playlist_manager::playlist_reorder_items` (new position i holds old item `order[i]`), selected items keep their relative order and are inserted at position = (number of non-selected indices < `dropRow`) among the remaining items (dropRow == count → end); `firstMoved` = that position. Selected indices may be unsorted/duplicated/out of range (normalize; drop out-of-range).
- `std::vector<size_t> filterRows(const std::vector<std::string>& foldedHaystacks, const std::string& foldedNeedle)` — indices whose haystack contains every whitespace-separated needle word; empty needle → all.
- `long playingRow(const std::vector<uintptr_t>& handles, uintptr_t playing, bool sourceMatches)` — first index whose handle == playing when `sourceMatches`, else -1.

- [ ] **Step 1: Write the failing tests** — `Tests/PlaylistPageCoreTests.cpp` using `TestHarness.h` (`g_context`, `CHECK(cond, msg)`), at least:
  - `mosaicPicks({"a","a","b","","c","d","e"})` == `{0,2,4,5}`; `mosaicPicks({"a","a"})` == `{0}`; `mosaicPicks({})` empty.
  - `formatTotalDuration(11520)` == `"3 h 12 min"`; `formatTotalDuration(1120)` == `"18 min 40 sec"`; `formatTotalDuration(0)` == `"0 sec"`.
  - `songsLabel(1)` == `"1 song"`, `songsLabel(28)` == `"28 songs"`.
  - `planMove(5, {1,3}, 0).order` == `{1,3,0,2,4}`, `firstMoved == 0`; `planMove(5, {0}, 5).order` == `{1,2,3,4,0}`, `firstMoved == 4`; `planMove(5, {3,1}, 3).order` == `{0,2,1,3,4}`, `firstMoved == 2`; `planMove(5, {2}, 2).order` == identity; `planMove(5, {2}, 3).order` == identity.
  - `filterRows({"pipeline pneumatix violent","synthetic pneumatix"}, "pneu syn")` == `{1}`; empty needle → `{0,1}`.
  - `playingRow({7,9,9}, 9, true)` == 1; `playingRow({7,9}, 9, false)` == -1.
- [ ] **Step 2: Run** `./Scripts/run_tests.sh` — expect compile failure (header missing).
- [ ] **Step 3: Implement** `src/Core/PlaylistPageCore.h` (header-only, `inline`, no SDK includes).
- [ ] **Step 4: Run** `./Scripts/run_tests.sh` — expect every suite `TESTS PASSED`.
- [ ] **Step 5: Commit** (orchestrator commits; implementers leave changes in the working tree).

### Task 2: SVCoverMosaic (art loading + mosaic rendering)

**Files:**
- Create: `src/UI/SVCoverMosaic.h`, `src/UI/SVCoverMosaic.mm`

**Interfaces:**
- Consumes: `playlistpage::mosaicPicks`.
- Produces: `@interface SVCoverMosaic : NSObject` with `+ (instancetype)shared;`, `- (void)mosaicForPlaylistNamed:(NSString *)name size:(CGFloat)points completion:(void (^)(NSImage * _Nullable image))completion;` (completion on main; nil → caller shows placeholder), `- (void)thumbnailForHandle:(metadb_handle_ptr)handle size:(CGFloat)points completion:(void (^)(NSImage * _Nullable))completion;` (single track cover, used by rows), `- (void)invalidatePlaylistNamed:(NSString *)name;`.
- Behaviour: album key per item = `%album artist%|%album%` (titleformat compiled once); pick up to 4 handles via `mosaicPicks`; load each cover on a background queue (`album_art_manager_v2`, front cover, try/catch), decode at `points × backingScale`, compose 2×2 (1 cover → full square; 2–3 → fill remaining tiles by repeating in order), rounded corners drawn by caller. Cache: NSCache keyed by `name + count + picked handle paths + size`; thumbnail cache keyed by `path + subsong + size` (bounded, e.g. 400 entries). Main-thread titleformat only for the picks scan, capped to the first 2,000 items.

- [ ] **Step 1:** Implement the class as specified.
- [ ] **Step 2:** `./Scripts/build.sh --regenerate` → `BUILD SUCCEEDED`.
- [ ] **Step 3: Commit.**

### Task 3: SVPlaylistPageViewController — display and play

**Files:**
- Create: `src/UI/SVPlaylistPageViewController.h`, `src/UI/SVPlaylistPageViewController.mm`

**Interfaces:**
- Consumes: Task 1 helpers, `SVCoverMosaic`, `upnext::fb::*`, `SVFindPlaylistExact` / `SVPlaylistName` (`src/Integration/ShellPlaylists.h`).
- Produces (`SVPlaylistPageViewController : NSViewController`):
  - `- (void)showPlaylistNamed:(NSString *)name;` (same name → no reload; different → reload rows, reset scroll)
  - `@property (readonly, copy, nullable) NSString *playlistName;`
  - `@property (copy, nullable) void (^onOpenAlbum)(NSDictionary<NSString*, id> *info);` (keys as AlbumViewVanced's open-album dictionary: `key`, `title`, `artist`, `year`, `paths`)
  - `@property (copy, nullable) void (^onOpenArtist)(NSString *artist);`
  - `@property (copy, nullable) void (^onRenameRequested)(NSString *name);` / `onDeleteRequested` (the shell owns rename/delete UI)
  - `- (void)focusFilter;` (Task 5 implements; stub now)
  - `@property (readonly) NSTableView *tableView;`

- [ ] **Step 1: Header view** — same family as `SVAlbumPageViewController` header (`kCoverSize` 200, `kPad` 24): rounded mosaic (placeholder `music.note.list` symbol until loaded), caption "Playlist", title (bold ~40 pt, single line, truncating), meta line `songsLabel · formatTotalDuration`, round accent Play button (SF Symbol `play.fill` on `controlAccentColor` circle, 48 pt), Shuffle (`shuffle`), ⋯ (`ellipsis`, menu: Rename…, Delete Playlist…, Play Next, Add to Queue), 🔍 (`magnifyingglass`, right-aligned, calls `focusFilter`).
- [ ] **Step 2: Table** — view-based, no grid, `rowHeight` 52, columns `#` (40 pt, right-aligned index; hover shows `play.fill` button; playing row shows `speaker.wave.2.fill` in accent), `Title` (flexible: 40 pt rounded thumbnail via `thumbnailForHandle`, title over artist, artist in `secondaryLabelColor`), `Album` (flexible, hidden when table width < 600), `⏱` (64 pt, right-aligned `m:ss`/`h:mm:ss`). Column header cells non-sortable, small secondary text. Full-width rounded hover tint (custom `NSTableRowView` subclass `SVPlaylistRowView`).
- [ ] **Step 3: Data** — rows hold `metadb_handle_ptr` snapshot of the playlist (`playlist_get_all_items`); per-row strings (title/artist/album/length) formatted lazily on first display and cached per row index (cleared on reload); total duration summed from `get_length()` in a background pass for > 2,000 items, otherwise inline.
- [ ] **Step 4: Live updates** — private C++ `SVPlaylistPageObserver : playlist_callback_impl_base` (flags: items added/removed/reordered/modified, playlist renamed/removed) that forwards to the controller on main (coalesce to one reload per runloop turn); reload preserves selection (by handle) and scroll offset for modify-only changes; a rename updates `playlistName` and the title. `play_callback_impl_base` for track changes → update playing row via `playlistpage::playingRow` with `sourceMatches = (getSourceLabel() == playlistName)`.
- [ ] **Step 5: Play** — double-click / Return / hover ▶ → `playPlaylistIntoNowPlaying(idx, row, preserveQueue)`; Play button → row 0; Shuffle → shuffled copy via `playNow` with source label = playlist name; Space is passed up (`[super keyDown:]` → shell/PlayVanced); `Q` → `addToQueue(selection)`.
- [ ] **Step 6: Empty state** — centered secondary text "This playlist is empty — drag tracks here".
- [ ] **Step 7:** `./Scripts/build.sh --regenerate` → `BUILD SUCCEEDED`. Commit.

### Task 4: Editing — select, remove, reorder, drop, drag out, undo, context menu

**Files:**
- Modify: `src/UI/SVPlaylistPageViewController.mm`

**Interfaces:** Consumes `playlistpage::planMove`; produces no new public API.

- [ ] **Step 1: Multi-select** (`allowsMultipleSelection`), ⌘A selects all; Delete/Backspace → `playlist_undo_backup` then `playlist_remove_items(idx, mask)`.
- [ ] **Step 2: Reorder** — drag source writes the rows payload (`sourcePlaylist` = current index, `indices`, `paths`) plus file URLs; drop validation inside the page = move (`NSDragOperationMove`), using `planMove` → `playlist_undo_backup` → `playlist_reorder_items(idx, order.data(), count)` → select the moved rows starting at `firstMoved`. Disabled while a filter is active.
- [ ] **Step 3: Drop in** — rows payload from another source (`sourcePlaylist` ≠ current or -1) → resolve `paths` to handles (`metadb::handle_create` per path; ignore unknown) → `playlist_undo_backup` → `playlist_insert_items(idx, dropRow, handles, selection)`; file URLs → `playlist_incoming_item_filter_v2::process_locations_async` then insert at drop row on completion (copy the sidebar's `SVProcessLocations` pattern).
- [ ] **Step 4: Undo/redo** — ⌘Z / ⇧⌘Z while the table is first responder → `playlist_undo_restore` / `playlist_redo_restore` on the current index.
- [ ] **Step 5: Context menu** (selection-aware; right-clicked row joins/replaces selection like Finder): Play (plays from the first selected row), Play Next, Add to Queue, separator, Remove from Playlist, Add to Playlist ▸ (all other playlists except Now Playing + "New Playlist…" which creates one named "New Playlist" (unique-suffixed) and inserts), separator, Go to Album (single-row only → `onOpenAlbum` with that track's album info: key = album artist + U+001F + album, plus year from `%date%`, `paths` of all tracks of that album in this playlist), Go to Artist (→ `onOpenArtist` with `%album artist%`), separator, More ▸ (foobar's full context menu for the selection via `contextmenu_manager` — follow the pattern SimPlaylist uses in `extensions/foo_jl_simplaylist_mac/src/UI/SimPlaylistController.mm` ~2600-2700, read-only reference).
- [ ] **Step 6:** `./Scripts/build.sh` → `BUILD SUCCEEDED`. Commit.

### Task 5: Filter and rating column

**Files:**
- Modify: `src/UI/SVPlaylistPageViewController.mm`
- Create: `src/Integration/SVRatingCommand.h`, `src/Integration/SVRatingCommand.mm`

**Interfaces:**
- Produces `BOOL SVRatingAvailable(void);` and `BOOL SVSetRating(metadb_handle_list_cref items, NSInteger rating);` (port of AlbumViewVanced's `ratingCommandMatches` / `executeRatingCommand`, `extensions/foo_jl_albumviewvanced_mac/src/UI/AlbumViewVancedController.mm:56-90`, as SV-prefixed static functions).

- [ ] **Step 1: Filter** — 🔍 or ⌘F (`focusFilter`) reveals a search field under the header; typing filters via `playlistpage::filterRows` on folded `title artist album` haystacks (fold = case + diacritics insensitive, built lazily once per reload in the background for > 2,000 items); Esc clears and hides; displayed rows map to real indices for play/queue/remove/menu; reorder drag disabled while filtered.
- [ ] **Step 2: Rating column** — inserted before `⏱` when `SVRatingAvailable()`; shows 5 small stars from `%rating%`; clicking star N calls `SVSetRating({handle}, N)` (clicking the current value clears to 0); refresh comes through the modify callback.
- [ ] **Step 3:** `./Scripts/build.sh` → `BUILD SUCCEEDED`. Commit.

### Task 6: Shell integration

**Files:**
- Modify: `src/UI/ShellVancedController.mm` (and `.h` only if needed)

**Interfaces:** Consumes `SVPlaylistPageViewController`.

- [ ] **Step 1:** Lazily create one `SVPlaylistPageViewController` (child VC). In `showCurrent` `case DestKind::Playlist`, keep the existing `set_active_playlist` call, then `[_playlistPage showPlaylistNamed:]` and `showHostView:` its view instead of `playlistHostView` (stop instantiating the SimPlaylist host for the shell; keep the method/code path removable later).
- [ ] **Step 2:** Wire `onOpenAlbum` → the same path as AlbumViewVanced's open-album handler (`openAlbumFromGrid:` or equivalent), `onOpenArtist` → navigate to `DestKind::Artist`, `onRenameRequested` / `onDeleteRequested` → the sidebar's existing rename/delete flows (expose minimal methods on `ShellSidebarController` if needed: `- (void)beginRenamePlaylistNamed:(NSString *)name;`, `- (void)confirmDeletePlaylistNamed:(NSString *)name;`).
- [ ] **Step 3:** ⌘F / ⌘L when the playlist page is current → `focusFilter` (Albums/Artist pages keep focusing AVV search). Back/forward and restore-after-relaunch work as before.
- [ ] **Step 4:** `./Scripts/build.sh` → `BUILD SUCCEEDED`. Commit.

### Task 7: Sidebar mosaic rows

**Files:**
- Modify: `src/UI/ShellSidebarController.mm`

- [ ] **Step 1:** `SVPlaylistCellView` becomes two-line: 40 pt rounded mosaic thumbnail (`[SVCoverMosaic shared] mosaicForPlaylistNamed:size:40`, placeholder symbol `music.note.list` on a quaternary-fill rounded square), name (primary), `songsLabel(count)` (secondary, replaces the trailing count). Row height = artist row height (40 + padding as artist rows). Inline rename still edits the name field; drop targets, context menu and search patching unchanged.
- [ ] **Step 2:** On `SVPlaylistsDidChangeNotification` with changed item counts, invalidate that playlist's mosaic (`invalidatePlaylistNamed:`) and refresh only the visible playlist rows (keep the search-focus behaviour).
- [ ] **Step 3:** `./Scripts/build.sh` → `BUILD SUCCEEDED`. Commit.

### Task 8: Docs, changelog, install

**Files:**
- Modify: `docs/shellvanced.md` (Pages table: Playlist row → new page), `extensions/foo_jl_shellvanced_mac/CHANGELOG.md`, root `CHANGELOG.md` (ShellVanced section, concise one-liners).

- [ ] **Step 1:** Update docs and both changelogs (one line per item, bold area name).
- [ ] **Step 2:** `./Scripts/build.sh --install` → `BUILD SUCCEEDED` + "Component installed successfully". Commit.
