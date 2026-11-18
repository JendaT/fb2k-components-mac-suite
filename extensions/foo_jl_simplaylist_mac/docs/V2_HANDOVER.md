# Handover: SimPlaylist v2 — 2026-11-05

**From:** the planning session (JL Shell spike, master design). **To:** the worker in this worktree.

## What's new in this worktree

All uncommitted. Please commit them as one docs-only commit, separate from your in-progress work:

- `extensions/foo_jl_simplaylist_mac/docs/V2_PLAN.md` — the v2 adoption plan. **Start here.**
- `extensions/foo_jl_simplaylist_mac/docs/V2_HANDOVER.md` — this file.
- `docs/design/2026-10-30-sources-search-playlists.md` — master design: playlist roles, verbs, unified search, workspaces. §10 is what v2 must become.
- `docs/design/2026-10-30-jl-shell.md` — JL Shell design and Phase 0 log: §10 results; §11 editing, right panel and transport layouts.
- `knowledge_base/15_SHELL_READINESS.md` and its entry in `knowledge_base/README.md` — the hosting contract.
- `docs/research/custom-tab-switcher-feasibility.md` — January research, with a correction: built-in panes are hostable.

They were moved here from the main repo's working tree, where they had never been committed. Backup: `~/Projects/Foobar2000-worktrees/moved-docs-2026-11-05.tgz`.

Stage them by path (`git add <paths>`), never `git add -A`.

## Order of work

1. Finish what's in progress (1.6.x).
2. Phase 0 (V2_PLAN §4): the review's Step 0 list plus M5 and M4. Playlist GUIDs are settled: they hold, with caveats (V2_PLAN §3.6), so `PlaylistRef` work can go ahead in phase 3.
3. Phase 1: measure the open path on a 10k and a 50k grouped playlist, cold and warm, and capture the reference screenshot set (V2_PLAN §4.1). Share the numbers with Jenda before changing the load path.
4. Then phases 2–8 in order. The review's ordering constraints still hold: `PlaylistRef` lands before any playlist-keyed extraction. Browsing (phase 7) waits for master design phase A, which this worktree doesn't own. (Since built, and hidden until unified search: D250, P9-1, V2_PLAN §3.4.)

## Your review, answered (2026-11-05)

1. **Playlist GUIDs:** settled by the TIDAL worker's probe (`dev/tidal-integration` @ 8f9d0c0, `extensions/foo_jl_tidal_mac/docs/research/2026-11-05-playlist-guid-identity.md`) and confirmed by the JL Shell census. Yes, with caveats:
   - recycler restore and duplicates get new GUIDs;
   - side-info duplicates copy properties;
   - not found is `SIZE_MAX`;
   - main thread only.

   The policy is in V2_PLAN §3.6. The review's step 6 prerequisite is met for this host.
2. **M5:** now in phase 0.
3. **Steps 9, 10 and M14:** step 9 joins phase 3 (Speed). Step 10 and M14 form phase 4 (View boundary), which the live preview needs.
4. **Browsing prerequisite:** master design phase A (play router and drag contract in `shared/`, TIDAL and Cloud adoption) is named in V2_PLAN §3.4. It isn't yours; who owns it is still Jenda's open decision. Browsing (phase 7) waits for it.
5. **"Pixel-identical":** replaced by the benchmark checksum plus a scripted reference screenshot set with a pixel diff (V2_PLAN §4.1). It becomes a real snapshot test after phase 4.

## Decided by Jenda

- Classic behaviour stays the default for existing users. All advanced browsing is opt-in, offered by a welcome sheet on the first 2.0 launch.
- Display styles to try: Rows (wide rows with art in each, Tidal-style; experimental) and Grid. Styles are picked in context, with a live preview drawn from the selected track's surroundings.
- Large playlists must open as fast as the old Windows SimPlaylist: the surroundings of the saved position first, the rest later. Layout values and offsets are cached and updated with playlist changes.
- From the master design: fork-on-play, Now Playing replaced on Play, our own Browser playlist.

## Constraints

- `CLAUDE.md`: worktree safety, `fb2k::configStore` (not `cfg_var`), UI on the main thread, content hugging 1, fast-forward merges only.
- The DEVLOG benchmark checksum must stay identical for the classic path.
- No display styles or browsing before review step 5 (`deriveDisplayLayout`) exists.
- Don't raise the 5,000-track sync cap or the 500-group cache cap as a quick fix. Replace them (V2_PLAN §3.1).

## Testing inside the JL Shell

- The prototype lives on `dev/shell` (`~/Projects/Foobar2000-worktrees/shell`, uncommitted). Build 0.1.2 is installed.
- Layout lines: `jl_shell` for the whole window, or `jl_shell mode=tabs pages=simplaylist,albumlist` as one element in a classic layout.
- Log: `~/Library/Logs/foobar2000/jl_shell.log` (hosting, resize fps, per-page CPU).
- Findings so far for SimPlaylist:
  - hosted fine;
  - divider drags at 59 fps with SimPlaylist resizing;
  - columns leave an empty band on the right;
  - the window-resize stutter comes from the waveform seekbar, not SimPlaylist.

## Open questions for Jenda

See V2_PLAN §5.
