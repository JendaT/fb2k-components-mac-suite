# MilkVanced Changelog

## [0.1.0] - Unreleased

### Added
- **MilkVanced**: New component; bundles projectM 4.1.8.
- **Panel element**: "MilkVanced" layout element; only the most recently shown panel renders, others offer "Show Here".
- **Preferences**: "MilkVanced" page with preset folder, auto-advance (5-300 s) and shuffle.
- **Visualizer window**: View → "Visualizer Window" or ShellVanced ⇧⌥⌘V opens a standalone, full-screen capable window (Esc leaves full screen, ⌘W closes); panels show "Open in Window" on hover and "Bring Back" while it is open.
- **Beat changes**: Once the auto-advance interval is up, the next strong beat starts the (always blended) change; 5 s later it changes anyway. Toggle in Preferences.
- **Blend length**: Preset blends last 5 s by default, adjustable 1-10 s in Preferences.
- **Similar presets**: Changes stay within the current style folder until all of it has been shown, then a sibling style, then another category; toggle "Keep to similar presets" in Preferences (on by default).
- **Similar by settings (experimental)**: "Similar by: Preset settings" in Preferences picks the next preset among the 5 whose base settings (motion, echo, colour, waves, shapes, shaders) are closest to the current one.
- **Shown presets remembered**: Similar and shuffle changes skip presets already shown in earlier sessions until the whole pack has been seen (kept in milkvanced-shown.bin; starts fresh when the preset folder changes).
- **Missing textures**: Presets whose shaders use image textures that aren't installed are skipped; the console reports how many, and adding the textures brings them back after a restart.
- **MilkDrop timing**: Auto-advance defaults to 16 s plus a random 0-10 s per preset ("Random extra" in Preferences, 0-30 s); → ← R changes blend over 1.7 s.

### Changed
- **Transitions**: Only soft blend, warp and zoom-blur transitions; the circle, plasma and sweep wipes are gone.

### Fixed
- **Preset loading crash**: No crash when presets finish loading after start or after a preset-folder change.
- **Display changes**: Moving the visualizer between Retina and non-Retina displays resizes the visuals.
- **ProMotion**: Rendering is capped at 60 frames per second on 120 Hz displays.
- **Hidden views**: Views that are not rendering show black instead of leftover frames when resized.
- **Preset keys**: Arrow/R/L keys only act on the visualizer that is rendering; activating a panel no longer steals keyboard focus, opening the window focuses it.
- **Preset folder**: The folder is no longer re-checked on every preset switch; only the default folder is created automatically.
- **Preset handover**: The page or panel taking over from the window (or another view) continues from the preset that was showing, with the same lock state.
