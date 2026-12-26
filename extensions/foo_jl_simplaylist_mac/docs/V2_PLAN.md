# SimPlaylist v2 — adoption plan

**Status:** draft for discussion, 2026-11-05; revised the same day after the worker's review (GUID probe first, M5 in the fixes, review steps 9–10 and M14 scheduled, browsing prerequisite named, visual check defined). Updated 2026-11-06 with phase 1's results and the implementation plan's decisions (§6). **Branch:** `dev/simplaylist`.

**Inputs:**
- Master design `docs/design/2026-10-30-sources-search-playlists.md` (§4 roles, §5 verbs, §10 what v2 must become, §12 phases).
- Architecture review of 2026-09-25, kept outside the repo (§5 target shape and ordered steps).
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

Measured 2026-11-06. The table and what its columns mean are in `docs/DEVLOG.md`, "Open-path baseline".

- **The 2 s reproduces on first contact with a playlist, and two loops on main are nearly all of it.**
- **Durations, when they are on.** `recomputeGroupDurations` walks all N handles on main, calling `get_length`. At 50k with a saved position it is nearly everything: 3,169 of a 3,233 ms rebuild OS-cold, 551 of 588 after a foobar2000 restart, 1,305 of 1,370 on a first visit. At 10k it is half to three quarters: 1,041 to 1,476 ms OS-cold, 79 to 124 after a restart.
- **`format_title` over the prefix.** A miss with a saved position takes the synchronous fast restore, which runs it over `[0, min(anchor + 200, 5000))` on main. Over 5,000 tracks at 10k: 1,119 ms OS-cold, 93 after a restart. The same count at 50k took 60 and 35, as its first tracks are other ones, so the cost isn't uniform per track.
- **The group cache** is off above 500 groups (`kMaxCacheableGroups`), so large playlists always miss it and pay for both.
- **Launch to `loadView`** is 1.1 to 1.2 s OS-cold and about 250 ms after a restart. It belongs to the host and other components, and the panel can't change it.
- **Revisits are already fast:** under 60 ms to grouped paint, because the tags are warm.

Not part of the first paint, but still costs from the review (M10, L10, M17): any add or remove changes the count, so the cache misses again; every playlist callback is an uncoalesced full rebuild that restarts detection at 0 (489 rebuilds over 3.8 days, peak 128 in one minute); art loading ignores visibility. A first visit's visible art took 765 to 2,933 ms in the baseline. Rows past the detected prefix draw without headers or art until the background continuation merges and reflows.

## 3. Goals

### 3.1 Instant first paint for large playlists

**Targets**, on a 10k and a 50k grouped playlist, cold start and switch-in:
- first paint at the saved position, grouped, with headers: under 100 ms;
- art for the visible groups: under 300 ms;
- full detection off the main thread, with no visible movement of the anchored rows.

**"Cold" (D10, D28).** Timed from `loadView`, with launch reported beside it, because launch to `loadView` belongs to the host and other components. Two rows per sample, from two consecutive launches on one copy of the profile: OS-cold, with a cold page cache for it, and app-cold, a foobar2000 restart with a warm OS cache. The target is judged on app-cold; OS-cold is reported. A true boot-cold start isn't reproducible without `purge` and sudo.

**Baseline against these targets:** app-cold first paint at the saved position is 241 to 270 ms at 10k and 629 to 677 ms at 50k. A first visit's grouped paint at 50k is about 1,340 to 1,400 ms, and 3,180 with no saved position. Visible art on a first visit is 765 to 2,933 ms. Revisits meet the 100 ms today: 15 to 55 ms. In the baseline's setup a cold row stops at a switch of the host's own, and samples only launches where that switch came after `loadView` (D46, D47), so its full detection and art come from a first visit (`docs/DEVLOG.md`).

**How.** These are review steps 5–8, with these targets as their exit criteria:
1. **A layout cache for every size.** Drop the 500-group cap. Store one JSON file per playlist in the profile directory (`GroupCacheCodec`, schema v2), not in configStore (D4): raw group starts, header strings, subgroup starts, the inputs to row heights, and a cheap fingerprint (item count plus a hash of the group-start paths). Reading one is about 14 ms at 200k items, typical, and `group_cache` rows are already 43% of `config.sqlite`. A binary layout was only 1.6x faster, so it stays the fallback. Key it by `PlaylistRef` (the playlist GUID, §3.6).
2. **Paint from the cache, validate later.** On a hit, build the layout from the cache and paint at the anchor with no detection on the main thread. Validate off main and apply differences with capture and re-anchor (the M2 sequence).
3. **Anchor-first detection on a miss.** Detect a window around the anchor first: walk back to its group start, then forward one screenful. Mark the rest as an *undetected region* in `PlaylistLayoutModel` with estimated heights, and detect it off main. Corrections never move the anchored rows. This replaces the depth-dependent 5,000 prefix (M12).
4. **An in-memory model per playlist** (LRU by `PlaylistRef`): switching back is free, and same-playlist refreshes keep the correct layout on screen (the M10 "now" fix).
5. **Coalesced, incremental updates.** One rebuild per burst of callbacks; add, remove and reorder update the model in proportion to the change (`GroupDetectionService`, step 8).
6. **Visible-first art**, with cancellation and decode sized to the display (M17).
7. **Group durations summed inside detection**, off main (L10). The baseline makes this the largest single saving on a first contact when durations are on (§2).

This also delivers the master design's fast full replace (§10.4), restated by D11: **the visible region is replaced and regrouped in under 50 ms; the whole list follows without movement.** The master design's 10k items in under 50 ms isn't what to hold it to: full detection took 1,952 ms at 10k and 3,178 ms at 50k on a first visit with no position, and 25 and 63 ms on a revisit, when the tags are warm.

### 3.2 Formatting updates for everyone

- Colours through UIStyles roles, at 12 sites. Scannou's colours PR (#55) is merged. No "Follow theme" preference and no `jl_theme` stub (D6): the service doesn't exist on any committed ref, and SimPlaylist has no palette of its own to choose against. Following it is about 20 lines when it lands.
- Columns that fill the width, narrowed from "for everyone" (D5). The shell runs showed an empty band to the right of the last column, and that band is also what deliberately set widths look like, a drag having cleared the flag. So on update classic is unchanged; a new header menu item, "Stretch 'X' to Fill", opts in; and in the shell the columns always fill, for display only and never persisted.
- Shell readiness (KB 15). State after phase 5's build (2026-11-15); how SimPlaylist behaves in the shell is in `docs/SHELL_HOSTING.md`:
  - Layout parameters: `jl_host`, `jl_slot`, `jl_chrome` and `jl_bind` are read in `-initWithParameters:`. `jl_host=shell` and `jl_chrome` act; `jl_slot` and `jl_bind` are parsed only (bind is phase 7). The shell's tabs mode passes `jl_host=shell` with `jl_slot=page` (measured in the sandbox, 2026-11-14).
  - Background: hosted by the shell, the list and the scroll view draw none and Glass background adds no blur; the column header keeps a translucent fill only with the Tinted accent or Reduce transparency on. Outside the shell, glass stays a blur subview beneath the content (M7).
  - `jl_chrome`: `none` hides the column header (and with it that panel's column menu, resize and reorder); `minimal` keeps it without the accent tint.
  - Multi-instance: the Finder-open override runs at most once per replacement however many panels exist (M4); a second panel's covers arrive as the first's do (shown by the sandbox's panels trial, 2026-11-14).
  - Created mid-playback: every open reads the playing row, the selection and the focus from the host when it lands, a new panel's first open included (read in code; untested in the shell).
  - Live resize: divider drags held 59 fps with SimPlaylist resizing (shell run 2), before the columns filled the width; with the fill it is unmeasured.

### 3.3 Display styles (opt-in)

A style is a `DisplayPolicy` variant feeding the review's `deriveDisplayLayout` (step 5): one raw group model, several derived layouts and renderers. Switching styles never re-detects. State after phase 6's build (2026-11-16), and what was deferred: `docs/DISPLAY_STYLES.md`.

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

**Hidden since D250 (P9-1).** Built in phase 7 and still probe-tested, but no install can turn it on until unified search
fills the Browser: the switch, `jl.browsing.enabled`, counts only when a probe sets it; Preferences has no Browsing box;
role panels say "Browsing isn't available yet"; Show in Browser and Option+Return's Show don't appear.

**Prerequisite:** master design phase A: `JLPlayRouter.h` (roles, fork-on-play) and `jl_pasteboard.h` (drag contract) in `shared/`, adopted by TIDAL and Cloud. Owner decided (§5 question 7, D192): both are built on `dev/simplaylist` in phase 7, with SimPlaylist as their first consumer; TIDAL and Cloud adopt them in their own branches, outside this worktree.

### 3.5 Welcome sheet and migration

- A run-once migration step with schema versions for the JSON config keys (review L12). It moves settings to v2 and decides whether to show the sheet.
- On first launch of 2.0, one sheet with three choices:
  - **Classic** (preselected for updates) or **Browsing**;
  - what double-click does: play in place, or play in Now Playing;
  - display style and density.
- It says "Change anytime in Preferences", is shown once and never touches playlists. Dismissing it keeps Classic.
- New installs see the same sheet, with the master design's default (play in Now Playing) preselected.

**Trimmed in P9-2 (D250).** While Browsing is hidden the sheet asks only about the look (display style, and row or tile
size): no Classic or Browsing choice, and it never reads or writes `jl.browsing.enabled`, so question 4 below waits for
Browsing to come back.

**Previewed live in P9-WP (D310).** While the sheet is up, the panels that follow the global style show each choice as it
is picked, with nothing written; Done writes as before and keeps what they show, Skip (or closing, or quitting) puts them
back (`docs/DISPLAY_STYLES.md`, "The welcome sheet's preview").

### 3.6 Playlist identity (settled 2026-11-05)

Verified on foobar2000 2.26 preview (build 66) by the TIDAL worker's probe, and independently by the JL Shell census (40 of 40 GUIDs match `playlists-v2.0/index.txt`):
- **`PlaylistRef` is the core playlist GUID** (`playlist_manager_v5::playlist_get_guid`). It is unique, never null, and survives restart, rename and reorder. `find_playlist_by_guid` returns the current index, or `SIZE_MAX` when the playlist is gone. Main thread only.
- **Recycler restore and duplicates get new GUIDs.** SimPlaylist's per-playlist state is a cache, so a restored playlist simply starts cold. Entries whose GUID no longer resolves are deleted at startup (review L11).
- **Where identity must survive a restore** (the master design's role playlists), a playlist property re-links it: properties survive restart, rename and recycler restore. A duplicate made with side info copies the properties, so two live playlists with the same tag are two playlists, and the owner record decides which one keeps the tag.
- **Properties only on playlists SimPlaylist owns** (roles), never on the user's playlists (principle 5). One exception: a playlist the user has put a note in keeps its notes in a property (`docs/NOTES.md`); one that never had a note gets none.
- **Untested:** autoplaylists and TIDAL-sync playlists (none on the test profile). Re-check when one exists.

## 4. Phases

| Phase | Content | Exit criteria |
|---|---|---|
| 0. Fix-now | Review Step 0 list (H1 launch state, M2 restore ordering, M10 cache on same-playlist refresh, M7 glass, …), plus M5 (cross-playlist Move removes tracks before an import that can fail; side-by-side browsing would make it routine) and M4 (Finder override per panel). **GUID identity: settled 2026-11-05, yes with caveats** (§3.6; findings on `dev/tidal-integration` @ 8f9d0c0: `extensions/foo_jl_tidal_mac/docs/research/2026-11-05-playlist-guid-identity.md`; the JL Shell census agrees) | items closed; 1.6.x released |
| 1. Measure | Timers on the open path, not signposts (D2), compiled out of normal builds: handle copy, cache read, sync detection, durations, first paint, grouped paint, visible art, full detection. 10k and 50k playlists, cold (OS and app, §3.1), first visit and revisit, in a disposable clone of the profile (D1). Capture the reference screenshot set (§4.1) | baseline table in `docs/DEVLOG.md`, shared with Jenda; reference set stored. **Table done 2026-11-06.** How to run it: `docs/OPEN_PATH_PROBE.md` |
| 2. Seams | Review steps 1–5: extractions, context menu, columns controller, settings snapshot, `GroupLayout` / `GroupSpec` / `deriveDisplayLayout` | benchmark checksum unchanged; reference screenshots unchanged |
| 3. Speed | Review steps 6–9 and §3.1: `PlaylistRef`, `GroupCacheStore` v2 without the cap, anchor-first detection, coalescing, incremental updates, `PlaylistViewportSession` | §3.1 targets met on both playlists; M2 sequence tables pass |
| 4. View boundary | Review step 10 and M14: `PlaylistCommands` and policies, SDK calls out of the view, the view as the sole frame writer | controller at the 600–800 line target; the view draws a model slice with a fake delegate |
| 5. Formatting | §3.2 | shell run: no empty band, transparent background, two panels |
| 6. Styles | Rows (experimental), Grid prototype, context picker with live preview | styles switch without re-detection |
| 7. Browsing | §3.4 (master design phase B), once master design phase A has landed | two SimPlaylists bound to different playlists, side by side |
| 8. 2.0 | Welcome sheet, migration, docs | updated installs unchanged until the user opts in |

**Order:** Rows and Grid (phase 6) can start once step 5 has landed; the live preview needs phase 4. Browsing needs phase 3 (fast replace) and master design phase A.

**Added 2026-11-06.** Measured over SMB, each cover through the host takes about 115 ms median and up to 1.7 s, so art moved ahead of detection inside phase 3 and a local store is no longer conditional (`docs/ART_STORE.md`):

| Id | What | When |
|---|---|---|
| T1 | A timing row with the music volume out of reach for the second process only, so normal minus cut is the remote share | Before the art work |
| N1 | Background layout builder: after launch, at low priority, build the layout file for each playlist that has none, one at a time, through `GroupDetectionService` and `GroupCacheStore`. Yields to any open or scroll, stops at quit through `ShutdownGate`, never activates or changes a playlist. Report what it costs on a full profile | Right after S18, in the detection batch |
| N2 | First-screen text in the layout file: the visible rows' column text saved with the layout, so a cold start paints them before the metadata database is read, then replaced by real text. Optional codec field, so old files still decode | After the phase 3 exit matrix, and only if OS-cold hit paint misses 100 ms. Otherwise report the number and skip |
| N3 | Find the constant 100 ms between panel creation and first draw, which doesn't change with playlist size. Investigation first; a fix only if the cost is ours | Read-only analysis done; extra timers with the next batch |
| N4 | Keep the thumbnail store reusable: Grid (phase 6), the shell's library grid, the Album Art panel. No other component uses it in this plan. The Album Art panel's abort handling goes into the phases 6-8 plan | Checked against the store as built |
| N5 | Generalise the sandbox into a suite tool: timing, reference shots, quit stress for any component | After v2 |

### 4.1 Checking that classic is unchanged

"Unchanged" means:
1. The DEVLOG benchmark checksum stays identical. It covers only the model, so an unchanged checksum alone says nothing about the view and the controller.
2. A scripted reference set stays the same: a private window of a fixed size that is never shown, rendered offscreen at 2x with `cacheDisplayInRect:` rather than `screencapture -l` (D2), so it is independent of the display and of what is behind a glass window. A few fixed playlists and settings: grouped and ungrouped, each header style, the defaults, light appearance, glass, and the states refactors touch (a selected range, a playing row, a queue entry, single subgroups shown; D26), with a shell-mode variant from phase 5's F1 on. A shot is taken once its layout has settled and its art has arrived, and again 500 ms later, and the two must match. `Tests/PixelDiff.mm` (CoreGraphics) compares shots with a reference: same machine, so any difference is real and gets reviewed by eye.

**When.** The set is captured twice from the baseline commit first, and every shot must match (the stability gate). Then it runs per batch, not per commit (D20): each commit that could change what's drawn archives a build, and on a difference at the batch's tip those builds are replayed against the same frozen profile to find the commit. A lost music volume or art that didn't load is a retry, not a difference. Sized art decode (D7) changes art pixels for good, so its commit is compared with art rects masked, reviewed by eye, and becomes a new baseline.

**What it doesn't catch.** No vibrancy: `NSVisualEffectView` doesn't blur offscreen; it paints an opaque grey there, so the glass shot checks content over that grey, not over a transparent background. The bitmap starts cleared, so an alpha-0 pixel is one nothing filled, and the shell's look (no fill, no blur) is checked offscreen too. Phase 5's shell run captures the real window through the probe's panels trial (`docs/OPEN_PATH_PROBE.md`, "Panels"), with no permission prompt. No window-server compositing, so copy-on-scroll stale pixels won't show. An installed, on-screen screenshot stays the rule for UI changes at milestones. An OS or foobar2000 update can change text rendering: re-baseline from the pre-change commit. How to run it, and the current state of each of these: `docs/OPEN_PATH_PROBE.md`, "Reference shots".

Once phase 4 lands, the view can draw a model slice offscreen with a fake delegate, and the reference set becomes a real snapshot test.

## 5. Open questions

1. **Grid:** decided (D167, phase 6): a tile is a group the active preset makes (album, artist, folder…), never a forced album, which would be a grouping change that detects again. A click selects the group (Cmd toggles, Shift extends) and opens or closes its track list under its row of tiles, one group open at a time; a double-click plays from the group's first track in place, as List's double-click does, until phase 7's play routing; inside the open list every track action is List's; a right-click gives the menu for the group's tracks; a drag drags the group. `docs/DISPLAY_STYLES.md` has the result.
2. **Rows:** decided (D168, phase 6): light group headers by default, none as an option (`rows_group_headers`), the group's cover in every track row. Provisional until the hands-on look, so both stay available.
3. **Style scope:** decided (D166, phase 6): global, one configStore key `display_style`, default List. A per-panel override (`jl_style`, a read-only layout parameter) waits for phase 7, with two panels side by side; per playlist, if it ever comes, as configStore rows keyed by GUID, never in the layout file.
4. **New installs:** Classic or Browsing preselected in the welcome sheet?
5. **Layout cache:** decided: one profile file per playlist, JSON v2 (D4). Still open: its size budget at 200k items.
6. **Already chosen in the master design:** Now Playing is replaced on Play (with undo); our own Browser playlist rather than the core's Library Viewer Selection.
7. **Owner of master design phase A** (play router and drag contract in `shared/`, TIDAL and Cloud adoption): decided by the user 2026-11-15 (D192): `shared/JLPlayRouter.h` and `shared/jl_pasteboard.h` are built on `dev/simplaylist` in phase 7, with SimPlaylist as their first consumer. TIDAL and Cloud switching to them is work in those components' own branches; phase 7 records what they need.
8. **GUID identity:** settled (§3.6). Still open only for autoplaylists and TIDAL-sync playlists, which weren't tested.

## 6. Decisions taken for phases 0–5

From the implementation plan, 2026-11-05, for review at the end of those phases. "Reversal cost" is what it takes to go the other way.

| # | Decision | Why | Reversal cost |
|---|---|---|---|
| D1 | Measure in a disposable APFS clone of the profile in a second foobar2000 process (`HOME` and `CFFIXED_USER_HOME` set; `docs/OPEN_PATH_PROBE.md`) | Daily profile and running instance untouched, no global install, no restarts | Low. Otherwise a global install and restarts, with the user's go-ahead |
| D2 | Timers instead of signposts; offscreen capture instead of `screencapture -l` | Compiled out of normal builds; independent of what's behind a glass window | Low |
| D3 | Probe stays compiled out in the tree through phases 6-8, because the shots' settled test is built from its events. It goes at the end of phase 8; reference tooling stays | Phase 3 exit needs the same table, and phases 6-8 need the shots | Low |
| D4 | Layout cache: one profile file per playlist, JSON v2, not configStore | 14 ms at 200k typical; `group_cache` rows already 43% of `config.sqlite`. Binary only 1.6x faster; stays the fallback | Codec only |
| D5 | Column fill narrowed from §3.2 "for everyone": classic unchanged on update; new header menu "Stretch 'X' to Fill"; shell always fills, display-only, never persisted | The band is the deliberate-widths case (flag cleared by a drag). Filling for everyone breaks principle 2 | Low |
| D6 | No "Follow theme" preference, no `jl_theme` stub. Colours go through UIStyles roles (12 sites) | `jl_theme` doesn't exist on any committed ref; SimPlaylist has no palette of its own to choose against. About 20 lines when the service lands | Low |
| D7 | Sized art decode (S26) allowed. That commit's diff is masked to art rects, then the baseline is re-captured from S26 (phase 3, art) | About 16x memory saving; no visible change expected. Art pixels change for good, so later commits need the new baseline | Keep 512 px |
| D8 | Anchor translation on insert and remove: the visible track stays still when items change above the viewport | Today tracks shift. Small classic behaviour change, in the better direction | One line |
| D9 | One focus fallback: first visit with no anchor centres the focused track everywhere | Removing the 500-group cap would make large playlists take the centring path anyway | One line |
| D10 | "Cold" is timed from `loadView`, launch reported beside it | Launch to `loadView` belongs to the host and other components | Report only |
| D11 | The 50 ms replace target becomes "visible region under 50 ms; whole list without movement" | Whole-list 10k on a cold 2.4 GB metadb is likely 100-500 ms. The baseline: 1,952 ms on a first visit, 25 ms on a revisit | Wording |
| D12 | Finder-open override (M4) runs even with no panel open | The preference is global | Small |
| D13 | "Share numbers before changing the load path" becomes: send the table to the user, don't wait | The user's explicit no-stop instruction | None |
| D14 | Phase 0 interims that later phases replace (M2, M3, M10, M6, L7, M13, M8) are still built | Gives a releasable checkpoint with the fixes if the user wants a 1.6.3 before the rest. Accepted churn | Skip them |
| D15 | Policies stay as flat files in `src/Integration/` | `generate_xcode_project.rb` isn't recursive | None |
| D16 | Added to what sub-agents may run, in their briefs only: `Scripts/build_probe.sh`, `Scripts/run_benchmark.sh`, `Scripts/compare_shots.sh --self-test`, `clang++` for `PixelDiff` and B8's compile gate, `Scripts/probe_report.py`, the `nm` and `otool` gates. `git revert` stays orchestrator-only | Deviation from `CLAUDE.md` "What Sub-agents May Run", stated in advance. `CLAUDE.md` itself isn't edited | None |
| D17 | Plan review runs the skill's default loop (up to 3 rounds), although `CLAUDE.md` says one round | The user invoked the skill by name with no flags | None |
| D18 | M5 captures the source playlist's GUID at drag start and resolves it at drop, using it for same-playlist routing and for removal; if the source is gone or the captured items have moved, copy only. Regression case: reordered playlists holding identical tracks | A mid-drag reorder could otherwise remove tracks from the wrong playlist, and identity is settled (§3.6). Brings a small part of S9 forward | Low |
| D19 | Migrations run lazily: A9's ids on the Store's first read, S10 before the first open. The first sandbox launch arms the probe from a constructor with `getenv` and logs the actual `on_init` order to `docs/DEVLOG.md`; A9 doesn't start before that. Table test: resolving against a catalogue with no ids never persists | `on_init` order was assumed, and A9 touches permanent column data | Low |
| D20 | The reference gate runs per batch, not per commit: agents build the probe and archive `<sha>.component` at each commit that could change what's drawn; the orchestrator runs the set on the batch tip with no agent running, and on a diff replays the archived components against the same `base` to find the commit. Missing mount or a `no_image` shot is a retry, not a diff | Launches are orchestrator-only and a batch has several commits | Low |
| D21 | Measurement tooling is owned by the commits that break it | S5, S13, S17-S18, S21, S22 and B1 change what the timers and predicates observe | Low |
| D22 | If offscreen capture fails, use `screencapture -l`. If the stability gate fails after one fix agent, keep only the stable shots. If neither works, or the sandbox is no-go, work narrows to the commits with their own guards until the user answers: A1, A2, A5, S1, S3, S6-S8, S10-S12, S14, S15. The baseline comes from the commit before the first refactor | Refactoring view and controller with no classic guard is the serious blocker here | Low |
| D23 | Phase 0 builds the safe branches: M8 title walk with `isEnabled` only; L13 `on_items_replaced` plus deleting the dead override. Phase 1 step 2b probes L13, M4, M5, M8 and M10 on clone fixtures, and follow-up commits upgrade them if the probe supports it | The sandbox doesn't exist until phase 1 | Low |
| D24 | Prefs diff runs per launch. `NSWindow Frame *` and `NSSplitView Subview Frames *` are logged and restored only if the changed value matches what the sandbox window produces. Any other key stops launches. The before-run export is the recovery copy | The daily and sandbox instances share prefs, so a diff alone can't tell them apart | Low |
| D25 | If the prefs diff shows more than frames, no app copy with its own bundle id, because its TCC prompt would wait on a person. Launches stop; work narrows as in D22; the user is told | An app copy would isolate prefs at the cost of a new TCC identity | Low |
| D26 | The reference set adds a selected range, a fake playing index, a queue entry, and hideSingle off on a playlist with subgroups; a shell-mode variant from F1 on. F2's verification uses B9's probes, or `-AppleAccentColor` if that works | The first set didn't cover the states the refactors touch | Low |
| D27 | B1 keeps its place; its tests land with B9, and the gap is stated in B1's commit. A one-off, view-free `NSBitmapImageRep` draw under ASan goes into A1, so B9's risk is known early | B1's test can't compile before the view is SDK-free | Low |
| D28 | "Cold" gets two rows per sample, from two consecutive launches on one run copy: OS-cold, then app-cold with a warm OS cache. The §3.1 target is judged on app-cold, a foobar2000 restart; OS-cold is reported | A true boot-cold isn't reproducible without `purge` and sudo | Report only |
