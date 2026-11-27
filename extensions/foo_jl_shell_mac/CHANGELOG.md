# Changelog

All notable changes to JL Shell will be documented in this file.

## [0.2.0] - 2026-11-25

### Added
- **First public release** (experimental): try it from SimPlaylist's Preferences › Try JL Shell. Same code as 0.1.3, version bumped only.
- **Preferences** (Display › JL Shell): layout preset, sidebar and inspector, full-bleed titlebar, applied live to open shells; the layout line's regions count only under "From the layout line", and diagnostics (frame meter, log file) need `meter=1`.
- **Layout presets**: "Player bar at the bottom" (taller bar, track name above the controls, slim waveform) or "Waveform on top" (full-width waveform with its ruler, controls in the bar below), switched live; panels sit 8 pt apart and sidebar and inspector widths are remembered.
- **Look**: Glass (default) or Solid in Preferences, switched live; regions are rounded panels on a blurred window background, Liquid Glass only on the player bar and waveform band (macOS 26 and later); Reduce Transparency uses Solid.
- **Visualisation pane**: the button at the top right of the playlist folds Spectrum and Vectorscope open below it, at half the column; drag the gap to resize; open state and height are remembered, a height too tall for a shorter window is fitted when the pane opens (the window keeps its size), and Preferences picks which visualisations it shows.

## [0.1.3] - 2026-11-05

### Added
- **Playlist identity probe** (census): whether the host serves `playlist_manager_v5`, and whether its playlist GUIDs match the persistent `playlists-v2.0/index.txt` and round-trip through `find_playlist_by_guid`. Prerequisite check for SimPlaylist v2's `PlaylistRef`.

## [0.1.2] - 2026-11-04

### Added
- **Tabs mode** (`mode=tabs`): the shell as a tab manager inside a classic layout. Pages only by default, no meter, never changes the window.
- **Page labels**: `titles=` sets them in page order; otherwise a short built-in label or the element's own name ("Album List" rather than `albumlist`).
- **Census**: also probes likely layout names of the core visualisers (Oscilloscope, Peak Meter, VU Meter, Spectrum Analyzer) and projectM.

## [0.1.1] - 2026-11-04

Run 2: census shows the core's own panes are `ui_element_mac` services; only containers are not.

Research instruments for Phase 0 run 2.

### Added
- **Census**: at startup, logs every registered `ui_element_mac` and which layout names (core panes from a real `UI-Layout.txt` included) a shell slot can host. Runs whether or not the shell is in the layout.
- **Log file**: every `[JL Shell]` line is also appended to `~/Library/Logs/foobar2000/jl_shell.log`.
- **Page CPU**: process CPU over three 5-second windows after each page switch.
- **Parameters**: logs the layout parameters the core passes to the shell.

## [0.1.0] - 2026-11-04

Run 1: all seven elements hosted, glass capsule live, initial widths applied (macOS 27.0.1).

Phase 0 spike (docs/design/2026-10-30-jl-shell.md).

### Added
- **Shell element** `jl_shell`: sidebar | pages | inspector in one split view, fixed-height transport capsule below.
- **Hosting**: finds components by layout name through `ui_element_mac`, passes `jl_host=shell` and `jl_slot=<slot>`; shows a placeholder when one is missing or throws, including while loading its view.
- **Geometry**: sidebar and inspector hold their width (260 vs 250), min/max widths per region, slots pin hosted views to their safe area at 999, so nothing hides under a floating sidebar or a full-bleed titlebar.
- **Pages**: segmented control switches pages by hiding them.
- **Frame meter**: one console line per window resize or divider drag (mouse down only) with fps, p95 and worst frame time; the content's safe-area insets logged once.
- **Full-bleed chrome**: opt-in `chrome=fullbleed`, undone when the shell leaves the window.
