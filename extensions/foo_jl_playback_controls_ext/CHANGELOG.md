# Changelog

All notable changes to Playback Controls will be documented in this file.

## [Unreleased]

### Added
- **Customize Controls**: add, remove, move, group and size the controls in up to three rows, by dragging, by keyboard or with VoiceOver, with undo; in the panel's menu, or hold the mouse on an empty spot.
- **New controls**: playback order, random track, stop after current, jump back and forward, mute, seek slider, elapsed, remaining or total time, your own text, cover.
- **Lists**: output device, ReplayGain, DSP preset, playlist and stream as controls.
- **Menu commands**: any main menu or context menu command as a button, with a symbol you choose.
- **Arrangements**: saved under names and chosen per panel, six built in; `instance_id=` in the layout line gives a panel its own.
- **Preferences page**: arrangements with a live preview, which panel uses which, volume scrolling and holding to customize on or off.
- **Slider color**: the system's accent, grey or your own, for the volume and seek sliders. Idea by Scannou (#67).
- **Volume by scrolling**: the wheel or two fingers over the volume control, in foobar2000's own step.
- **JL Shell**: the player bar can be customized too, from JL Shell's menu (needs a JL Shell newer than 0.2.2).

### Changed
- **Your button order**: taken over from 0.2.0 as "My Controls"; the old settings stay.
- **Edit Layout and Display Mode**: replaced by Customize Controls and the arrangements Classic and Compact.
- **Little room**: controls that don't fit move into a "..." menu instead of being cut off.
- **Volume slider**: follows how loud things sound (the middle is -18 dB, a quarter -36 dB), with silence at the left end; Option slows it down. The curve is by Scannou (#67).
- **Slow tracks**: show "Opening..." until they play.

### Fixed
- **Unmuting**: returns to the last volume you could hear, never to full volume by surprise.
- **Several panels**: all of them follow the player, not only the last one shown.
- **Changes**: show at once, without a restart.
- **Compact**: moving a button there no longer loses Stop and the track's text.
- **Element id**: no longer the same as Playlist Organizer's, which could make JL Shell leave one of the two out.

### Technical
- **Shared core**: models, layout and settings are plain C++ in `core/playback_controls`, with tests for macOS and Windows.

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
