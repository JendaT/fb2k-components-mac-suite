# Changelog

All notable changes to LAN Remote will be documented in this file.

## [0.1.0] - 2026-12-25

First release, contributed by @Scannou (#50).

### Added
- **Web remote**: Control foobar2000 from a phone's browser on the local network; open the link or scan the QR code in Preferences > Tools > LAN Remote. No app to install.
- **Pairing**: Off until enabled; phones pair with a code carried in the QR link, and every API request needs it. "New pairing code" signs out every phone.
- **Now Playing**: Title, artist and album with a progress bar (tap to seek); play/pause, stop, previous, next.
- **Volume in dB**: Slider that follows perceived loudness over an adjustable range (default -70 to 0 dB), − / + buttons with a 0.1 to 2 dB step that repeat while held and never go above the slider top; mute. Device-controlled volume uses steps.
- **Playlists**: All playlists and their tracks, tap to play; the playing playlist and track are highlighted. A track is played only if it is still the one the phone showed.
- **Playlist Organizer folders**: Folders from path-encoded playlist names, in foobar2000's playlist order.
- **Up next**: The playing playlist around the playing track, under the controls.
- **Current List**: The whole playing playlist, opened at the playing track; a drag handle reaches any part of a long list.
- **Themes**: System, Dark, Light, High contrast, Dim and Red; per-phone settings kept in the browser.
- **Local network only**: Outside addresses, foreign Host names and other websites are refused; at most 32 open connections.
- **Suite popover**: The download button beside "?" installs or updates the suite's other components.
