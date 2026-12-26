# Changelog

All notable changes to JL Shell will be documented in this file.

## [Unreleased]

### Added
- **SimPlaylist with Browser**: a third Playlist page choice adds a Browser page (SimPlaylist's search and Browser) after the Playlist page (needs SimPlaylist 2.1).
- **Cmd+Shift+F**: SimPlaylist's shortcut shows the Browser page in that window.
- **Choosing a playlist**: while Browsing is on, the Browser playlist shows the Browser page and another one, from the Browser page, the Playlist page; nothing moves while a mouse button is down.
- **Visualisation pane per page**: with a Browser page, each page keeps its own open or folded state; the Browser page starts folded.
- **Inspector pages**: Biography and File Info share the inspector, switched at its top (File Info needs SimPlaylist 2.1; without it the inspector stays Biography alone); `inspector=` takes a comma list.
- **Customize Playback Controls**: in the shell's right-click menu (needs Playback Controls 0.3.0).
- **Controls width**: room for the playback controls beside the waveform, 320 to 640 pt, in Preferences.

## [0.2.2] - 2026-12-17

### Changed
- **Default style**: Refined replaces Glass for anyone who never picked a Style; a chosen Glass stays Glass and a chosen Solid shows as Refined.
- **Side headers**: name the panel below them.
- **Page switcher**: the Playlist and Now Playing tabs add icons when space allows.
- **Drawer buttons**: show what they open and highlight while open.
- **Output button**: Compact adds a disclosure arrow; the button highlights while its menu is open.
- **Glass**: a subtle tint over the window blur and a brighter header highlight.
- **Waveform on top**: shrinks to a slim strip when playback stops; pausing keeps the full waveform and time ruler.

## [0.2.1] - 2026-12-08

### Changed
- **Compact titlebar**: The top panel curves around the window buttons and the shell's corner button, which sit on the window background instead of on its corners; on Liquid Glass its inner corners are as round as the Corners setting.

## [0.2.0] - 2026-12-05

### Added
- **Preview release** (experimental): one window hosting JL components in a sidebar, pages, an inspector, a player bar and a fold-open visualisation pane; try it from SimPlaylist's Preferences › Try JL Shell.
- **Preferences** (Display › JL Shell): layout preset, sidebar and inspector, drawer tabs, visualisation pane, Glass or Solid, the titlebar; applied live to open shells, rebuilding only what changed; right-click a gap between the panels to open it.
- **Layout presets**: "Player bar at the bottom" (taller bar, track name above the controls, slim waveform) or "Waveform on top" (full-width waveform with its ruler, controls in the bar below), switched live; panels sit 8 pt apart and sidebar and inspector widths are remembered.
- **Look**: Glass (default) or Solid in Preferences, switched live; regions are rounded panels on a blurred window background, Liquid Glass only on the player bar and waveform band (macOS 26 and later); Reduce Transparency uses Solid.
- **Visualisation pane**: the button at the top right of the playlist folds Spectrum and Vectorscope open below it, at half the column; drag the gap to resize; open state and height are remembered; opening it never changes the window's size, the height is fitted to the column; Preferences picks which visualisations it shows.
- **Drawers**: A button at the top right of the sidebar and inspector opens a bottom drawer with tabs: Queue and Library (Album List) on the left, Last.fm, Tidal and Cloud on the right; tabs chosen and ordered in Preferences; a tab starts only when first shown, never while its side is off; open state, height and tab are remembered; opening it or turning its side back on never changes the window's size, and a tab never resizes the drawer or its side (a larger one is clipped); `sidebar_drawer=` and `inspector_drawer=` set the tabs under "From the layout line".
- **Visualisation modes**: Spectrum and Vectorscope, Spectrogram in the pane, or Spectrogram over the playlist with Spectrum and Vectorscope below; right-click the pane button or a gap between the panels to switch; the mode is remembered, a page switcher click over the Spectrogram folds the pane, and the Spectrogram modes need Spectrogram installed.
- **Look variants**: Large corners and Clear glass in Preferences, switched live; Clear makes the panels and the player bar more see-through, not the window's blurred background; Increase Contrast keeps Frosted.
- **Playlist choices**: Preferences can put foobar2000's own playlist in the Playlist page and its playlist list in the sidebar.
- **Playback controls placement**: in Waveform on top, the controls can sit at the bottom of the sidebar, middle column or inspector instead of the full-width bar, and stay there when Preferences changes the sidebar's element.
- **Compact titlebar**: new Titlebar choice; the panels reach the window top, the window buttons sit over the top-left corner, and Output device and DSP preset move to a button at the top right; foobar2000's toolbar shown from its View menu turns it into Full-bleed until Compact is chosen again; kept when the main window is closed and reopened.

### Changed
- **Layout line**: Region keys (`sidebar=`, `pages=`, `titles=`, `inspector=`, `controls=`, `seekbar=`) count only under "From the layout line"; `chrome=` is ignored, the titlebar is in Preferences; `mode=tabs` reads the line as before and, of the Preferences, only the Playlist page.
- **Default pages**: Playlist and Now Playing; Spectrum moved into the visualisation pane (tabs mode keeps `simplaylist,albumart_ext,spectrum`).
- **Missing components**: A default component that isn't installed is left out, with one console line, instead of showing a placeholder; a name typed in the layout line still shows one.
- **Slot names**: Hosted components get `jl_slot` `bar`, `top`, `pane`, `page`, `sidebar`, `inspector` or `drawer`; the prototype's `transport` is gone.
- **Diagnostics**: Frame meter, page CPU, census and the log file only with `meter=1`, now off by default in both modes.

### Removed
- **Playlist identity probe**: 0.1.3's census check is gone.

### Notes
- **Hosted components**: The full preview needs Playback Controls 0.2.0 (stacked bar layout), Album Art 1.2.0 (Hero view on Now Playing), Waveform Seekbar 2.1.1 (compact and large waveform), Spectrum 1.1.2 (starts at once, transparent), Vectorscope 1.1.2 (starts at once), Spectrogram 0.1.1 (starts at once, no frame of its own) and the SimPlaylist release after 1.6.1 (transparent list); older versions are hosted with their classic look.
- **Requirements**: macOS 12 or later; Liquid Glass on the bars needs macOS 26 or later.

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
