# Changelog

All notable changes to Playback Controls will be documented in this file.

## [0.2.0] - 2026-12-05

The first published release: it also contains 0.1.0 (listed in the changelog), which was not released on its own.

### Added
- **JL Shell**: Stacked layout in the shell's player bar, track name above the controls.

### Changed
- **Title click**: Makes the playing playlist active before showing the playing track, so playlist lists that follow the active playlist (Playlist Organizer) switch to it.
- **Requires macOS 12**: Built with Xcode 27, which cannot target macOS 11, against foobar2000 SDK 2026-10-01.

### Fixed
- **Device volume**: Outputs with their own volume steps, such as UPnP renderers, show "-", the value and "+" in place of the dB slider, which did nothing there (untested in the app).

### Technical
- **Tests**: SDK-free unit tests (`Scripts/run_tests.sh`) run before every build.

## [0.1.0] - 2025-12-30

Initial release.

### Added
- Transport buttons: Play/Pause (state-aware), Stop, Previous, Next
- Volume slider with dB display
- Customizable track info rows using titleformat expressions
- Click track info to navigate to playing track in playlist
- Drag-to-reorder buttons in editing mode
- Compact and normal display modes
- Per-instance configuration
- Universal binary (arm64 + x86_64)
