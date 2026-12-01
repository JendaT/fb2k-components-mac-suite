# MilkVanced Changelog

## [0.1.0] - Unreleased

### Added
- **MilkVanced**: New component; bundles projectM 4.1.8.
- **Panel element**: "MilkVanced" layout element; only the most recently shown panel renders, others offer "Show Here".
- **Preferences**: "MilkVanced" page with preset folder, auto-advance (5-300 s) and shuffle.
- **Visualizer window**: View → "Visualizer Window" or ShellVanced ⇧⌥⌘V opens a standalone, full-screen capable window (Esc leaves full screen, ⌘W closes); panels show "Open in Window" on hover and "Bring Back" while it is open.

### Fixed
- **Preset loading crash**: No crash when presets finish loading after start or after a preset-folder change.
- **Display changes**: Moving the visualizer between Retina and non-Retina displays resizes the visuals.
- **ProMotion**: Rendering is capped at 60 frames per second on 120 Hz displays.
- **Hidden views**: Views that are not rendering show black instead of leftover frames when resized.
- **Preset keys**: Arrow/R/L keys only act on the visualizer that is rendering; activating a panel no longer steals keyboard focus, opening the window focuses it.
- **Preset folder**: The folder is no longer re-checked on every preset switch; only the default folder is created automatically.
