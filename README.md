# foobar2000 macOS Components

A collection of macOS components for foobar2000 v2 – mostly remakes of the components, which I used to love back then on windows.

**[Documentation and demos](https://jendat.github.io/fb2k-components-mac-suite/)** · [Installation guide](https://jendat.github.io/fb2k-components-mac-suite/#install) · [Layout gallery](https://jendat.github.io/fb2k-components-mac-suite/#layout)

DISCLAIMER: All of this is a WIP, actively tested on my foobar2000 instance, but WIP nonetheless, it may crash your foobar.

## Extensions

| Extension | Description | Version | Docs |
|-----------|-------------|---------|------|
| [SimPlaylist](#simplaylist) | Lightweight playlist viewer with album art and grouping | 2.0.1 | [📖](docs/simplaylist.md) |
| [Playlist Organizer](#playlist-organizer) | Tree-based playlist management | 1.5.2 | [📖](docs/plorg.md) |
| [Playlist Tabs](extensions/foo_jl_playlist_tabs_mac/README.md) | One tab per playlist, to put above a playlist view | 0.1.0 | [Guide](extensions/foo_jl_playlist_tabs_mac/README.md) |
| [Waveform Seekbar](#waveform-seekbar) | Waveform seekbar with loudness analysis | 2.3.0 | [📖](docs/waveform.md) |
| [Spectrum Analyzer](#spectrum-analyzer) | Real-time frequency spectrum with bars or curve display | 1.1.2 | [📖](docs/spectrum.md) |
| [Vectorscope](#vectorscope) | Stereo goniometer with afterglow and phase correlation meter | 1.1.2 | [📖](docs/vectorscope.md) |
| [Spectrogram](#spectrogram) | Scrolling spectrogram with sharp bass lines and transients | 0.1.1 | [📖](docs/spectrogram.md) |
| [Level Meter](#level-meter) | Peak, RMS, loudness (LUFS) and analog VU meter | 0.1.1 | [📖](docs/levelmeter.md) |
| [BPM Analyzer](#bpm-analyzer) | Tempo analysis and BPM tagging, with TIDAL lookup | 0.1.0 | [📖](docs/bpm.md) |
| [Album Art (Extended)](#album-art-extended) | Multi-type album art viewer with selection support | 1.2.0 | [📖](docs/albumart.md) |
| [Queue Manager](#queue-manager) | Visual playback queue management | 1.2.1 | [📖](docs/queuemanager.md) |
| [Last.fm Scrobbler](#lastfm-scrobbler) | Scrobbles to Last.fm, ListenBrainz, Libre.fm and more, with a Last.fm stats widget | 1.5.0 | [📖](docs/scrobbler.md) |
| [Effects DSP](#effects-dsp) | 11 audio effects (echo, reverb, pitch shift, etc.) | 1.0.0 | [Guide](https://jendat.github.io/fb2k-components-mac-suite/#effects_dsp) |
| [Playback Controls](extensions/foo_jl_playback_controls_ext/README.md) | Transport buttons, volume and track info in one panel | 0.2.0 | [Guide](https://jendat.github.io/fb2k-components-mac-suite/#playback-controls) |
| [LAN Remote](#lan-remote) | Phone web remote: playback, playlists and fine dB volume over your local network | 0.1.0 | [Guide](docs/remote.md) |
| [JL Shell](extensions/foo_jl_shell_mac/README.md) | Experimental: one window hosting JL components in a fixed sidebar, pages and inspector layout | 0.2.2 | [Guide](https://jendat.github.io/fb2k-components-mac-suite/#shell) |

---

### SimPlaylist

A flat playlist view with album grouping, embedded album art, and metadata display. The one plugin, which makes playlists nicer.

| Overview | Settings |
|----------|----------|
| ![SimPlaylist Overview](docs/images/simplaylist-overview.png) | ![SimPlaylist Settings](docs/images/simplaylist-settings.png) |

**Features:**
- Album-based grouping with customizable patterns
- Three display styles: List, Rows (experimental) and Grid (prototype), with a live preview from the right-click menu
- Try JL Shell (experimental): installs the suite's full-window layout from Preferences and switches to it and back
- Embedded album art thumbnails
- Multi-column track display
- Selection sync with foobar2000 playlist manager
- Virtual scrolling for large playlists

---

### Playlist Organizer

Tree-based playlist management with folder organization and smart import. Necesity to manage playlists more managable. No nice screenshots of hyper-organized playlists yet, they are scattered, but there are some import tools to import either from old windows thheme.fth or from Strawberry, which became an alternative for a time being.

| Overview | Import Menu |
|----------|-------------|
| ![Playlist Organizer](docs/images/plorg-overview.png) | ![Import Menu](docs/images/plorg-import-menu.png) |

| Path Mapping | Settings |
|--------------|----------|
| ![Path Mapping](docs/images/plorg-path-mapping.png) | ![Settings](docs/images/plorg-settings.png) |

**Features:**
- Hierarchical folder organization
- Drag-and-drop playlist reordering
- Import from a YAML file, Strawberry, DeaDBeeF, Vox, or Windows foo_plorg (theme.fth, with drive-letter path mapping)

---

### Waveform Seekbar

Waveform seekbar with per-track loudness analysis. This one was my favorite, a neat way to navigate through tracks.

| Overview | Settings |
|----------|----------|
| ![Waveform Seekbar in the Layered style with Split channels, the hover readout and the loudness summary](docs/images/waveform-layered-split.png)<br>![Waveform Seekbar in the Two-tone style (P31 green) with Split channels](docs/images/waveform-twotone-split.png)<br>![Waveform Seekbar in the Glow style with Split channels](docs/images/waveform-glow-split.png)<br>![Waveform Seekbar in the Heat style with Split channels](docs/images/waveform-heat-split.png)<br>![Waveform Seekbar in the Classic Solid style](docs/images/waveform-classic-solid.png) | ![Waveform Settings](docs/images/waveform-settings-v3.png) |

**GPU designs** (7 of 24):

| | |
|---|---|
| Canyon Sun<br>(Light) | ![Canyon Sun](docs/images/waveform-designs/canyon-sun.webp) |
| Towfish<br>(Signal) | ![Towfish](docs/images/waveform-designs/towfish.webp) |
| Hysteresis<br>(Matter) | ![Hysteresis](docs/images/waveform-designs/hysteresis.webp) |
| Light Cone<br>(Structure) | ![Light Cone](docs/images/waveform-designs/light-cone.webp) |
| One Wind<br>(Arcade) | ![One Wind](docs/images/waveform-designs/one-wind.webp) |
| Raked Ink<br>(Craft) | ![Raked Ink](docs/images/waveform-designs/raked-ink.webp) |
| Daybreak<br>(Cosmos) | ![Daybreak](docs/images/waveform-designs/daybreak.webp) |

[All 24 designs](docs/waveform.md#gpu-designs)

**Features:**
- Layered style: peak envelope around a momentary loudness body on a dBFS axis, tinted by the spectral balance
- 24 animated GPU designs in seven categories, each with its own settings; High or Normal quality
- Simple (Two-tone, Glow, Heat) and Classic (Heat map, Rainbow, Solid) styles; stereo, mono or split (L up, R down)
- Hover readout (LUFS-S, peak, crest, correlation, Lo/Mid/Hi) and click-to-seek
- Loudness summary: integrated, LRA, true peak, PLR, clip count; clip markers
- Played part dimming with cursor effects (Gradient, Glow, Scanline, Pulse, Shimmer, plus experimental ones), synced to the beat grid or the track's BPM
- Zoom with pinch or scroll; the view can follow the cursor
- With BPM Analyzer: phrase markers every 16 or 32 beats, and a mixer with beat jumps and gapless beat loops that keep the beat
- Optional time ruler and level scale; themes shared with Spectrum Analyzer

---

### Spectrum Analyzer

Real-time spectrum analyzer panel, running its own FFT on the audio from foobar2000's visualisation stream.

| Curve and bars | Settings |
|----------------|----------|
| ![Spectrum Analyzer in curve mode with color bars](docs/images/spectrum-curve.png)<br>![Spectrum Analyzer in bars mode](docs/images/spectrum-bars.png)<br>![Spectrum Analyzer in bars mode with dense bars](docs/images/spectrum-bars-dense.png) | ![Spectrum Settings](docs/images/spectrum-settings.png) |

**Features:**
- Curve or bars, horizontal or vertical, edge to edge in the panel
- Curve styles: filled, line, color bars (stripes that brighten where a frequency is louder), or line + color bars; a strong live line with a fainter peak line
- Curve detail from every FFT bin to 1/24-1/3 octave smoothing; Hann or Blackman-Harris window, FFT size 1024-32768
- Mid + side mode draws the stereo difference as a second line
- Logarithmic, compact-bass logarithmic or linear frequency scale with adjustable range (default 20 Hz - 20 kHz)
- Fixed dB window (Top and Range), optional spectral slope (0-6 dB/octave)
- RMS-average or attack/decay smoothing; peak line that holds, then falls at a steady dB/s rate; slow-falling shadow fill
- Hover readout with frequency, nearest note and level
- Color themes, including P31 green, P3 amber, P4 white and P7 blue phosphors, with separate light/dark colors and optional glass background
- Factory presets (Classic bars, RTA 1/3 octave, Fine detail, Mid + side) and a settings page that shows only what applies
- Full-screen view via double-click or the context menu

---

### Vectorscope

Stereo vectorscope (goniometer) panel with an oscilloscope-style afterglow and a phase correlation meter, fed by foobar2000's visualisation stream.

| Overview | Settings |
|----------|----------|
| ![Vectorscope with band colors and the three-band correlation meter](docs/images/vectorscope-scope.png) | ![Vectorscope Settings](docs/images/vectorscope-settings.png) |

**Features:**
- Goniometer display (mono is a vertical line, out-of-phase material spreads horizontally) or Lissajous display (left against right)
- Afterglow trace drawn as lines or dots, with adjustable persistence, brightness and dot size
- Optional band colors: low / mid / high drawn in their own colors
- Auto gain so quiet and loud tracks both fill the scope, or a fixed gain
- Phase correlation meter, broadband or split into low / mid / high bands with adjustable crossovers
- Meter below, above, left or right of the scope, with adjustable bar thickness and a band showing its recent range
- Grid with level guides, L / R / M / S labels and adjustable opacity
- Color presets (P31 green, P3 amber, P4 white and P7 blue phosphors, Nord, Dracula, Gruvbox, ...) with separate light/dark colors, band colors and optional glass background

---

### Spectrogram

Scrolling spectrogram panel: frequency over time, level as color.

| Colormaps | Settings |
|-----------|----------|
| ![Spectrogram with the Inferno colormap](docs/images/spectrogram-inferno.png)<br>![Spectrogram with the Viridis colormap](docs/images/spectrogram-viridis.png)<br>![Spectrogram with the P3 amber theme ramp](docs/images/spectrogram-p3-amber.png) | ![Spectrogram Settings](docs/images/spectrogram-settings.png) |

**Features:**
- Reassigned analysis: thin tonal lines (bass notes included) and short kicks at the same time; multi-resolution and standard modes too
- Logarithmic, mel, or linear frequency scale with adjustable range (default 20 Hz – 20 kHz)
- Colormaps (Inferno, Magma, Classic, Viridis, Turbo, ...) plus ramps matching the Spectrum Analyzer themes, with a dB color scale
- Adjustable top level, dB range, slope and scroll speed; levels calibrated in dBFS
- Mid, left, right, or side channel
- Horizontal or vertical orientation (same meaning as in the Spectrum Analyzer, so the two line up), either scroll direction
- Frequency axis and gridlines; click and hold to read the frequency and note under the cursor
- Double-click for full screen, with its own orientation setting; freeze and clear from the context menu

---

### Level Meter

Peak, RMS and loudness meter with an optional analog VU look, fed by foobar2000's visualisation stream.

| Digital | Levels only | Analog VU | Settings |
|---------|-------------|-----------|----------|
| ![Level Meter with peak / RMS bars, loudness bars and figures](docs/images/levelmeter-digital.png) | ![Level Meter showing only the level bars](docs/images/levelmeter-levels.png) | ![Level Meter as two analog VU faces](docs/images/levelmeter-analog.png) | ![Level Meter Settings](docs/images/levelmeter-settings.png) |

**Features:**
- Level bars: RMS as the wide bar with the peak as a slim column above it, peak hold, latching clip lights and max peak readouts (click to reset)
- True peak (4x oversampled) or sample peak, dBFS or K-20 / K-14 / K-12 scales, range from -24 to -120 dB, optional LED segments
- Loudness after BS.1770 / EBU R128: momentary and short-term bars, integrated loudness, loudness range, true peak max and PLR, with a target marker (-9 to -24 LUFS)
- Phase correlation and balance bars, each with its own switch
- Analog VU faces (vintage, dark or theme colors) with VU or PPM ballistics, adjustable reference level and a peak LED
- Vertical, horizontal or automatic layout; peaks and loudness can reset on each new track
- Color themes matching the other visualisers, light/dark colors, text size and optional glass background
- A settings page that shows only what applies to the chosen style

---

### BPM Analyzer

Finds the tempo of tracks and writes the `BPM` tag, from the track context menu (**BPM > Analyze BPM...**).

**Features:**
- Uses TIDAL's tempo for tracks it matches exactly by ISRC when the Tidal component is installed
- Analyzes everything else locally with the Beat This! beat-tracking network, several tracks at a time
- Review window before anything is written: current tag, new value, source, and whether they agree
- Double BPM and Halve BPM for half/double tempo tags

---

### Album Art (Extended)

Extended album art viewer with support for multiple artwork types and selection-based display. Unlike the built-in album art element, this one can show back covers, disc art, and more.

**Features:**
- Display front, back, disc, icon, or artist artwork
- Shows artwork for selected track (falls back to now playing)
- Right-click context menu to switch artwork type
- Navigation arrows on hover to cycle through available types
- Layout parameter for the panel's artwork type (a type picked from the menu lasts until foobar2000 restarts)

**Layout Usage:**
```
albumart_ext                    # Front cover (default)
albumart_ext type=back          # Back cover
albumart_ext type=disc          # Disc art

# Dual panel layout (front + back side by side)
splitter vertical
  albumart_ext type=front
  albumart_ext type=back
```

---

### Queue Manager

Visual playback queue manager - functionality that exists in Windows foobar2000 but was missing on macOS. See all queued tracks and manage playback order.

![Queue Manager](docs/images/queuemanager-overview.png)

**Features:**
- Visual queue display with item count
- Drag & drop reordering (multiple rows at once) and drops from SimPlaylist
- Live updates when queue changes
- Double-click or Enter to play, Delete to remove
- Queue restored after restart
- Stop After Queue: stop playback when the queue runs out (Playback menu, context menu, preferences)

---

### Last.fm Scrobbler

Scrobbles what you play to Last.fm and other services, any number at once. An absolute necessity for us, who celebrated 20 years of last.fm scrobbling this year.

![Last.fm Scrobbler Settings](docs/images/scrobbler-settings.png)

**Features:**
- Last.fm, Libre.fm, ListenBrainz, Rocksky, teal.fm, Maloja, Koito and Pleroma, plus other GNU FM and ListenBrainz servers
- Automatic track scrobbling after 50% or 4 minutes
- Now Playing notifications
- A separate offline queue for each service, with automatic retry
- Tokens and sessions stored in the macOS Keychain
- Optional stats widget: Last.fm charts, recent tracks, listening streak and a slideshow

📖 **[Full Documentation](docs/scrobbler.md)**

---

### Effects DSP

A collection of 11 real-time audio effects -- a macOS port of [foo_dsp_effect](https://github.com/mudlord/foo_dsp_effect) by mudlord. The original Windows component provides standard audio effects that were missing from foobar2000's default installation; this brings them to macOS.

**Effects:**
- Echo, Tremolo, IIR Filter (12 biquad types)
- Reverb (Freeverb), Phaser, WahWah
- Chorus, Vibrato
- Pitch Shift, Tempo Shift, Rate Shift (SoundTouch)

Each effect registers as a separate DSP in foobar2000's chain (Preferences > Playback > DSP Manager), with its own native config popup.

---

### LAN Remote

Control foobar2000 from your phone's browser. The component runs a small web server on your Mac; open its address on any phone, tablet or computer on the same Wi-Fi. No app to install.

| Now Playing | Playlists | Now Playing (Light) | Playlists (Light) |
|-------------|-----------|---------------------|-------------------|
| ![LAN Remote Now Playing screen, dark theme](docs/images/remote-now-playing-dark.png) | ![LAN Remote playlist list, dark theme](docs/images/remote-playlists-dark.png) | ![LAN Remote Now Playing screen, light theme](docs/images/remote-now-playing-light.png) | ![LAN Remote playlist list, light theme](docs/images/remote-playlists-light.png) |

**Features:**
- Now playing (title, artist, album) with a progress bar; tap it to seek
- Play/pause, stop, previous and next
- Fine volume control in dB: a slider that follows perceived loudness over an adjustable range, and −/+ buttons with a selectable step (0.1 to 2 dB) that repeat when held
- Volume ceiling: + never goes above the slider's top, so a quiet setting can't jump loud by accident
- The playing playlist under the controls: tap a track to play it
- Current List: the whole playing playlist, opened at the playing track, with a drag handle for long lists
- Playlist browser: all playlists, their tracks, tap to play; the playing one is highlighted
- Playlist Organizer folders, from its path-encoded playlist names
- Themes: System, Dark, Light, High contrast, plus Dim and Red for use at night
- Local network only, off until you turn it on; phones pair with a code in the QR link

**Setup:**
1. Open Preferences > Tools > LAN Remote, turn on **Enable remote control** and check that it says "Listening on port 8890"
2. Scan the QR code with your phone, or type the link shown. The link carries the pairing code
3. Add the page to your home screen so the remote is one tap away, like an app:
   - **Android (Chrome):** ⋮ menu > **Add to Home screen**
   - **iPhone / iPad (Safari):** Share button > **Add to Home Screen**

The first time it starts, macOS may ask whether foobar2000 may accept incoming network connections. Click Allow.

> **Tip:** Give your Mac a fixed address on your router (a DHCP reservation). The home screen shortcut stores the address, so it stops working if the Mac's address changes.

---

## Downloads

| Component | Download | Forum |
|-----------|----------|-------|
| SimPlaylist | [All Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=simplaylist) | TBD |
| Playlist Organizer | [All Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=plorg) | TBD |
| Waveform Seekbar | [All Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=waveform) | [Hydrogenaudio](https://hydrogenaudio.org/index.php/topic,130123.0.html) |
| Spectrum Analyzer | [All Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=spectrum) | TBD |
| Vectorscope | [All Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=vectorscope) | TBD |
| Spectrogram | [All Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=spectrogram) | TBD |
| Level Meter | [All Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=levelmeter) | TBD |
| BPM Analyzer | [All Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=bpm) | TBD |
| Album Art (Extended) | [1.0.1](https://github.com/JendaT/fb2k-components-mac-suite/releases/tag/albumart-v1.0.1) | TBD |
| Queue Manager | [All Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=Queue+Manager) | [Hydrogenaudio](https://hydrogenaudio.org/index.php/topic,129975.new.html) |
| Last.fm Scrobbler | [All Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=scrobble) | TBD |
| Effects DSP | [All Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=effects-dsp) | TBD |
| LAN Remote | [All Releases](https://github.com/JendaT/fb2k-components-mac-suite/releases?q=remote) | TBD |

## Installation

1. Download the `.fb2k-component` file from the links above
2. In foobar2000, open **Preferences** (⌘,) **→ Components**, click **+** and choose the downloaded file
3. Restart foobar2000 when it asks

Double-clicking a `.fb2k-component` file does not install it, and copying it into the components folder doesn't either. Panels then go into your layout by name (see [Layout Editor](#layout-editor)); Effects DSP goes into the DSP chain instead.

## Requirements

- foobar2000 v2 for macOS (tested on 2.25 and 2.26)
- macOS 12 "Monterey" or newer
- Intel or Apple Silicon processor

## Building from Source

### Prerequisites

- Xcode (install from the App Store, then run `xcode-select --install`)
- Ruby (bundled with macOS)

### 1. Download and build the SDK

The foobar2000 SDK is not included in this repository. Download it from
[foobar2000.org/SDK](https://www.foobar2000.org/SDK) and extract it so the
directory layout looks like this:

```
fb2k-components-mac-suite/
└── SDK-2026-10-01/          # this exact name, or set FB2K_SDK_PATH
    ├── pfc/
    ├── foobar2000/
    │   ├── SDK/
    │   ├── helpers/
    │   ├── shared/
    │   └── foobar2000_component_client/
    └── ...
```

Then build the SDK libraries **in this order** (each must succeed before the next).
The SDK's own projects target macOS 11, which Xcode 27 rejects, so the deployment
target is overridden on the command line:

```bash
SDK=SDK-2026-10-01

xcodebuild -project $SDK/pfc/pfc.xcodeproj                                                         -configuration Release MACOSX_DEPLOYMENT_TARGET=12.0
xcodebuild -project $SDK/foobar2000/SDK/foobar2000_SDK.xcodeproj                                   -configuration Release MACOSX_DEPLOYMENT_TARGET=12.0
xcodebuild -project $SDK/foobar2000/shared/shared.xcodeproj                                        -configuration Release MACOSX_DEPLOYMENT_TARGET=12.0
xcodebuild -project $SDK/foobar2000/helpers/foobar2000_SDK_helpers.xcodeproj                       -configuration Release MACOSX_DEPLOYMENT_TARGET=12.0
xcodebuild -project $SDK/foobar2000/foobar2000_component_client/foobar2000_component_client.xcodeproj -configuration Release MACOSX_DEPLOYMENT_TARGET=12.0
```

This only needs to be done once (or when the SDK version changes). Components build as C++20,
which the SDK requires since 2026-09-16.

### 2. Build a component

```bash
cd extensions/foo_jl_<name>_mac  # e.g., foo_jl_simplaylist_mac
./Scripts/build.sh --install   # Release by default; add --debug for a debug build
```

`build.sh` generates the Xcode project on the first run (`--regenerate` after adding or removing source files) and keeps its output in the component's `build/` folder, which `--install` copies into foobar2000. Restart foobar2000 afterwards.

`./Scripts/build_all.sh [--clean] [--install]` builds SimPlaylist, Playlist Organizer, Waveform Seekbar and Last.fm Scrobbler in one go.

## Documentation

### Component Documentation
- [SimPlaylist](docs/simplaylist.md) - Features, configuration, and usage
- [Playlist Organizer](docs/plorg.md) - Features, configuration, and usage
- [Waveform Seekbar](docs/waveform.md) - Features, configuration, and usage
- [Album Art (Extended)](docs/albumart.md) - Features, configuration, and usage
- [Queue Manager](docs/queuemanager.md) - Features, configuration, and usage
- [Spectrum Analyzer](docs/spectrum.md) - Features, configuration, and usage
- [Vectorscope](docs/vectorscope.md) - Features, configuration, and usage
- [Spectrogram](docs/spectrogram.md) - Features, configuration, and usage
- [Level Meter](docs/levelmeter.md) - Features, configuration, and usage
- [BPM Analyzer](docs/bpm.md) - Commands, sources, and how the analysis works
- [LAN Remote](docs/remote.md) - Setup, features, security and API

### Development
- [Knowledge Base](knowledge_base/) - SDK patterns and best practices
- [Contributing](CONTRIBUTING.md) - Code standards and conventions
- [Troubleshooting](docs/TROUBLESHOOTING.md) - Debug tools and common issues
- [Changelog](CHANGELOG.md) - Version history

## Author

Hi there, I'm a random long-term foobar2000 enjoyer, who had to migrate to MacOS a few years back and have been waiting for some movement on the components field for quite some time. Now after some experience with Claude I put together what was necessary for it to start building the tools which I loved so much when I used foobar on windows.

If you like this project, you can support it here.

[![Ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/jendalegenda)

## Layout Editor

foobar2000 for Mac builds its window from a text layout; there is no drag-and-drop or right-click layout editing. To add a panel, open **View → Layout → Edit Layout...**, type its name into the layout text where you want it, and click **Apply**.

In the layout text, `splitter horizontal` stacks its children top to bottom and `splitter vertical` places them side by side.

### Component Names for Layout

Use these names in the layout text:

| Component | Recommended | Also Accepted |
|-----------|-------------|---------------|
| SimPlaylist | `simplaylist` | `SimPlaylist`, `sim_playlist`, `foo_jl_simplaylist`, `jl_simplaylist` |
| Playlist Organizer | `plorg` | `playlist-organizer`, `playlist_organizer`, `foo_jl_plorg`, `jl_plorg` |
| Playlist Tabs | `playlist-tabs` | `playlist_tabs`, `Playlist Tabs`, `foo_jl_playlist_tabs`, `jl_playlist_tabs` |
| Waveform Seekbar | `waveform-seekbar` | `waveform_seekbar`, `foo_jl_wave_seekbar`, `jl_wave_seekbar` |
| Spectrum Analyzer | `spectrum` | `Spectrum Analyzer`, `spectrum_analyzer`, `foo_jl_spectrum`, `jl_spectrum` |
| Vectorscope | `vectorscope` | `Vectorscope`, `vector_scope`, `goniometer`, `foo_jl_vectorscope`, `jl_vectorscope` |
| Level Meter | `level_meter` | `Level Meter`, `levelmeter`, `vu_meter`, `VU Meter`, `vumeter`, `peak_meter`, `loudness_meter`, `foo_jl_levelmeter`, `jl_levelmeter` |
| Album Art (Extended) | `albumart_ext` | `foo_jl_album_art`, `jl_album_art`, `jl_albumart`, `jl_albumart_ext` |
| Queue Manager | `queue_manager` | `Queue Manager`, `QueueManager`, `Queue`, `foo_jl_queue_manager`, `jl_queue_manager` |
| Last.fm Scrobbler (stats widget) | `lastfm_scrobbler` | `lastfm-scrobbler`, `scrobbler`, `foo_jl_scrobble`, `jl_scrobble` |
| Spectrogram | `spectrogram` | `Spectrogram`, `foo_jl_spectrogram`, `jl_spectrogram` |

### Example Layout

Here's a complete layout configuration featuring the UI components:

```
splitter horizontal style=thin
  waveform-seekbar
  spectrum
  splitter vertical style=thin
    splitter horizontal style=thin
      plorg
    splitter horizontal style=thin
      simplaylist
    splitter horizontal style=thin
      tabs
        splitter horizontal style=thin tab-name="Now Playing"
          albumart_ext type=front
          selection-properties sections=metadata
        audiounit mode=visualization name=AUGraphicEQ vendor=Apple tab-name="EQ"
      playback-controls
```

This creates a layout with:
- Waveform seekbar at the top
- Spectrum analyzer below it
- Three columns underneath: Playlist Organizer, SimPlaylist, and a tabbed panel (Now Playing with Album Art and track info, EQ visualization) above playback controls

`selection-properties`, `audiounit` and `playback-controls` are foobar2000's built-in elements.

---

## License

MIT License - see [LICENSE](LICENSE)
