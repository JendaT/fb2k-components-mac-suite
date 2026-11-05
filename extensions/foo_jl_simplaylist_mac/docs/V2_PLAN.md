# SimPlaylist v2 — adoption plan

**Status:** draft for discussion, 2026-11-05; revised the same day after the worker's review (GUID probe first, M5 in the fixes, review steps 9–10 and M14 scheduled, browsing prerequisite named, visual check defined). **Branch:** `dev/simplaylist`.

**Inputs:**
- Master design `docs/design/2026-10-30-sources-search-playlists.md` (§4 roles, §5 verbs, §10 what v2 must become, §12 phases).
- Architecture review `code-reviews/2026-09-25-simplaylist-architecture.md` (§5 target shape and ordered steps).
- Hosting contract `knowledge_base/15_SHELL_READINESS.md`.
- JL Shell design `docs/design/2026-10-30-jl-shell.md` (§10 run results).

## 1. Principles

1. **Evolve, don't rewrite.** v2 arrives as a series of 1.x releases on the current codebase (about 13.9k lines in `src/`). The architecture review's roadmap is the structural plan. v2 adds goals and an order on top of it, not a second decomposition.
2. **Classic stays classic.** An updated install looks and behaves as before: same list, same double-click, same columns, groups and scroll positions. Everyone gets the formatting updates (§3.2).
3. **Everything new is opt-in.** Display styles, browsing and source badges are switched on by the user, in the welcome sheet or in Preferences.
4. **Speed is a feature.** The bar, in Jenda's words: the old SimPlaylist on Windows "loaded almost immediately, including remembering a position scroll and rendering the content there". Nothing new may regress the benchmark gate in `docs/DEVLOG.md`.
5. **Never touch playlists unasked.** Migration changes settings only.

## 2. Where the code is (2026-11-05)

- A custom `NSView` draws over a sparse layout model (`PlaylistLayoutModel`): variable row heights, binary search for the visible rows. The benchmark harness and checksum gate are described in `docs/DEVLOG.md`.
- `SimPlaylistController.mm` (3,759 lines) owns detection, caching, scroll anchors, selection sync, drag, menus and the Finder-open override (review M21).
- Grouping is `GroupBuilder` + `SubgroupDetector`, with one or two `format_title` calls per track. Detection runs off the main thread except for the synchronous "fast restore".
- Persistence: per-playlist `group_cache.<name>` JSON (v1) and `scroll_anchor.<name>`, keyed by the sanitised playlist name (review M1, M10).

### Why a 10k+ playlist takes about 2 s to open

From the code and the review (M10, M11, M12, L10):
- The group cache is off above 500 groups (`kMaxCacheableGroups`), so large playlists always miss it.
- A miss with a saved scroll position takes the synchronous fast restore. It copies all N handles on main, runs `format_title` over `[0, min(anchor + 200, 5000))`, then `recomputeGroupDurations` walks all N handles on main. Rows past the detected prefix draw without headers or art until the background continuation merges and reflows.
- Any add or remove changes the count, so the cache misses again. Every playlist callback is an uncoalesced full rebuild that restarts detection at 0 (measured: 489 rebuilds over 3.8 days, peak 128 in one minute).
- Art loading ignores visibility (M17).

How the 2 s splits between these is unmeasured. Phase 1 measures it before the load path changes.

## 3. Goals

### 3.1 Instant first paint for large playlists

**Targets**, on a 10k and a 50k grouped playlist, cold start and switch-in:
- first paint at the saved position, grouped, with headers: under 100 ms;
- art for the visible groups: under 300 ms;
- full detection off the main thread, with no visible movement of the anchored rows.

**How.** These are review steps 5–8, with these targets as their exit criteria:
1. **A layout cache for every size.** Drop the 500-group cap. Store a compact per-playlist file in the profile directory (`GroupCacheCodec`, schema v2): raw group starts, header strings, subgroup starts, the inputs to row heights, and a cheap fingerprint (item count plus a hash of the group-start paths). Key it by `PlaylistRef` (the playlist GUID, §3.6).
2. **Paint from the cache, validate later.** On a hit, build the layout from the cache and paint at the anchor with no detection on the main thread. Validate off main and apply differences with capture and re-anchor (the M2 sequence).
3. **Anchor-first detection on a miss.** Detect a window around the anchor first: walk back to its group start, then forward one screenful. Mark the rest as an *undetected region* in `PlaylistLayoutModel` with estimated heights, and detect it off main. Corrections never move the anchored rows. This replaces the depth-dependent 5,000 prefix (M12).
4. **An in-memory model per playlist** (LRU by `PlaylistRef`): switching back is free, and same-playlist refreshes keep the correct layout on screen (the M10 "now" fix).
5. **Coalesced, incremental updates.** One rebuild per burst of callbacks; add, remove and reorder update the model in proportion to the change (`GroupDetectionService`, step 8).
6. **Visible-first art**, with cancellation and decode sized to the display (M17).
7. **Group durations summed inside detection**, off main (L10).

This also delivers the master design's fast full replace (§10.4: 10k items replaced and regrouped in under 50 ms).

### 3.2 Formatting updates for everyone

- Colours through roles (UIStyles and the `jl_theme` palette) once Scannou's colours PR is merged, plus "Follow theme".
- Columns that fill the width. The shell runs showed an empty band to the right of the last column.
- Shell readiness (KB 15):
  - honour `jl_host` and `jl_slot`;
  - a transparent background option, with glass as a background subview (M7);
  - multi-instance safety: the Finder-open override runs once per panel (M4);
  - read the current state when created mid-playback.
  - Live resize is already fine: divider drags held 59 fps with SimPlaylist resizing (shell run 2).

### 3.3 Display styles (opt-in)

A style is a `DisplayPolicy` variant feeding the review's `deriveDisplayLayout` (step 5): one raw group model, several derived layouts and renderers. Switching styles never re-detects.

- **List**, today's style: stays the default.
- **Rows**, experimental, mainly for comparison: streaming-style wide track rows with album art in every row, two-line title and artist, duration on the right, lighter or no group headers.
- **Grid**: album tiles. A single click expands the track list inline under the row of tiles (iTunes 11 style, as PR #17's AlbumViewVanced does). Double-click follows the play-routing rules. How tracks behave inside the grid is open (§5).
- **Picking a style in context.** The context menu (and the header bar) gets a Display Style section, with one subsection per style and its options. Hovering or choosing an option previews it live, drawn from the selected track and its neighbours, not from sample data. Preferences shows the same sections. This needs the renderer to draw from a model slice: review step 10 and M14 (the view becomes delegate-only and the sole frame writer), phase 4.

### 3.4 Browsing (opt-in), from the master design

- Binding modes (`jl_bind`).
- A list-source abstraction: a playlist or an ephemeral handle list.
- Role headers: Now Playing, Browser, target.
- Echo highlight.
- The drag contract (`jl_pasteboard.h`).
- Decorator badges: source, quality, in library.
- Play routing with fork-on-play.

See master design §4, §5 and §10.

**Prerequisite outside this worktree:** master design phase A: `JLPlayRouter.h` (roles, fork-on-play) and `jl_pasteboard.h` (drag contract) in `shared/`, adopted by TIDAL and Cloud. SimPlaylist consumes them but doesn't own them. Owner to be decided (§5).

### 3.5 Welcome sheet and migration

- A run-once migration step with schema versions for the JSON config keys (review L12). It moves settings to v2 and decides whether to show the sheet.
- On first launch of 2.0, one sheet with three choices:
  - **Classic** (preselected for updates) or **Browsing**;
  - what double-click does: play in place, or play in Now Playing;
  - display style and density.
- It says "Change anytime in Preferences", is shown once and never touches playlists. Dismissing it keeps Classic.
- New installs see the same sheet, with the master design's default (play in Now Playing) preselected.

### 3.6 Playlist identity (settled 2026-11-05)

Verified on foobar2000 2.26 preview (build 66) by the TIDAL worker's probe, and independently by the JL Shell census (40 of 40 GUIDs match `playlists-v2.0/index.txt`):
- **`PlaylistRef` is the core playlist GUID** (`playlist_manager_v5::playlist_get_guid`). It is unique, never null, and survives restart, rename and reorder. `find_playlist_by_guid` returns the current index, or `SIZE_MAX` when the playlist is gone. Main thread only.
- **Recycler restore and duplicates get new GUIDs.** SimPlaylist's per-playlist state is a cache, so a restored playlist simply starts cold. Entries whose GUID no longer resolves are deleted at startup (review L11).
- **Where identity must survive a restore** (the master design's role playlists), a playlist property re-links it: properties survive restart, rename and recycler restore. A duplicate made with side info copies the properties, so two live playlists with the same tag are two playlists, and the owner record decides which one keeps the tag.
- **Properties only on playlists SimPlaylist owns** (roles), never on the user's playlists (principle 5).
- **Untested:** autoplaylists and TIDAL-sync playlists (none on the test profile). Re-check when one exists.

## 4. Phases

| Phase | Content | Exit criteria |
|---|---|---|
| 0. Fix-now | Review Step 0 list (H1 launch state, M2 restore ordering, M10 cache on same-playlist refresh, M7 glass, …), plus M5 (cross-playlist Move removes tracks before an import that can fail; side-by-side browsing would make it routine) and M4 (Finder override per panel). **GUID identity: settled 2026-11-05, yes with caveats** (§3.6; findings on `dev/tidal-integration` @ 8f9d0c0: `extensions/foo_jl_tidal_mac/docs/research/2026-11-05-playlist-guid-identity.md`; the JL Shell census agrees) | items closed; 1.6.x released |
| 1. Measure | Signposts on the open path: handle copy, cache read, sync detection, durations, first paint, grouped paint, visible art, full detection. 10k and 50k playlists, cold and warm. Capture the reference screenshot set (§4.1) | baseline table in `docs/DEVLOG.md`, shared with Jenda; reference set stored |
| 2. Seams | Review steps 1–5: extractions, context menu, columns controller, settings snapshot, `GroupLayout` / `GroupSpec` / `deriveDisplayLayout` | benchmark checksum unchanged; reference screenshots unchanged |
| 3. Speed | Review steps 6–9 and §3.1: `PlaylistRef`, `GroupCacheStore` v2 without the cap, anchor-first detection, coalescing, incremental updates, `PlaylistViewportSession` | §3.1 targets met on both playlists; M2 sequence tables pass |
| 4. View boundary | Review step 10 and M14: `PlaylistCommands` and policies, SDK calls out of the view, the view as the sole frame writer | controller at the 600–800 line target; the view draws a model slice with a fake delegate |
| 5. Formatting | §3.2 | shell run: no empty band, glass background, two panels |
| 6. Styles | Rows (experimental), Grid prototype, context picker with live preview | styles switch without re-detection |
| 7. Browsing | §3.4 (master design phase B), once master design phase A has landed | two SimPlaylists bound to different playlists, side by side |
| 8. 2.0 | Welcome sheet, migration, docs | updated installs unchanged until the user opts in |

**Order:** Rows and Grid (phase 6) can start once step 5 has landed; the live preview needs phase 4. Browsing needs phase 3 (fast replace) and master design phase A.

### 4.1 Checking that classic is unchanged

There is no screenshot comparison yet, so "unchanged" means:
1. The DEVLOG benchmark checksum stays identical.
2. A scripted reference set stays the same: a fixed window size, a few fixed playlists and settings (grouped and ungrouped, each header style, art loaded), captured with `screencapture -l <window id>` before phase 2 and after each step. A small pixel-diff script (CoreGraphics) compares the shots; same machine and display, so any difference is real and gets reviewed by eye.

Once phase 4 lands, the view can draw a model slice offscreen with a fake delegate, and the reference set becomes a real snapshot test.

## 5. Open questions

1. **Grid:** what a track-level action means in a tile (play the album from track N? select the whole group?), and whether tiles can be groups other than albums.
2. **Rows:** keep group headers, or art per row only? Decide after the prototype.
3. **Style scope:** per playlist, per panel, or global?
4. **New installs:** Classic or Browsing preselected in the welcome sheet?
5. **Layout cache:** profile file or configStore, and its size budget at 200k items.
6. **Already chosen in the master design:** Now Playing is replaced on Play (with undo); our own Browser playlist rather than the core's Library Viewer Selection.
7. **Owner of master design phase A** (play router and drag contract in `shared/`, TIDAL and Cloud adoption): its own worktree and worker, or sequenced inside the TIDAL branch?
8. **GUID identity:** settled (§3.6). Still open only for autoplaylists and TIDAL-sync playlists, which weren't tested.
