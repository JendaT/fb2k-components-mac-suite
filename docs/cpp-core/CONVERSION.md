# The move to portable C++: what was converted

State: commit `bf387ac17`, 26 December 2026, merged into main that day. Not released yet.

The logic of all 19 components was moved out of Mac-only code into C++ that knows neither the Mac nor Windows. The Mac components
run on it, and the Windows versions are written on the same code. C++ went from 19 % to 74 % of the component code, and the
Mac-only code from 221,568 to 79,806 lines.

- [PLAN.md](PLAN.md): the rules and the order of the work
- [COMMON-NOTES.md](COMMON-NOTES.md): how the common library behaves
- [DEFECTS.md](DEFECTS.md): the defects found on the way
- [map/](map): what each component held before, and where it was to go

## Layers

| Layer | Folder | Holds |
|---|---|---|
| Mac side | `extensions/foo_jl_<name>_mac/src`, `shared/mac` | Windows, controls, painting, menus on screen, system services |
| foobar2000 layer | `core/<name>/fb2k`, `core/fb2k` | Playback, playlists, tags and settings through the parts of the SDK that both systems have |
| Component logic | `core/<name>` | State, rules, file formats, texts, menu contents, layout numbers |
| Common library | `core/common` | Text, files, network, settings, colours, dates, drawing commands |

A layer knows only those below it. `core/check_layers.sh` refuses Mac or Windows code in the C++ layers, apart from the files it
names in `core/common`.

## Before and now, in lines

| Component | Before: total | Mac-only | C++ | Now: total | Mac-only | foobar2000 layer | C++ logic | C++ share |
|---|--:|--:|--:|--:|--:|--:|--:|--:|
| SimPlaylist | 72,440 | 55,627 | 16,813 | 80,580 | 21,758 | 14,186 | 44,636 | 23 → 73 % |
| Intake | 46,991 | 38,942 | 8,049 | 51,519 | 9,405 | 2,864 | 39,250 | 17 → 82 % |
| Tidal | 24,907 | 24,399 | 508 | 26,250 | 5,105 | 3,281 | 17,864 | 2 → 81 % |
| Waveform Seekbar | 19,363 | 12,170 | 7,193 | 21,401 | 3,518 | 2,407 | 15,476 | 37 → 84 % |
| Playlist Organizer | 25,296 | 24,332 | 964 | 26,574 | 10,612 | 788 | 15,174 | 4 → 60 % |
| Scrobbler | 12,281 | 11,555 | 726 | 9,540 | 1,797 | 112 | 7,631 | 6 → 81 % |
| Album Art | 11,881 | 10,731 | 1,150 | 13,024 | 3,887 | 1,561 | 7,576 | 10 → 70 % |
| Cloud Streamer | 9,110 | 7,701 | 1,409 | 8,674 | 1,157 | 1,244 | 6,273 | 15 → 87 % |
| JL Shell | 11,265 | 8,689 | 2,576 | 13,631 | 6,735 | 426 | 6,470 | 23 → 51 % |
| Biography | 8,152 | 8,101 | 51 | 9,120 | 3,475 | 228 | 5,417 | 1 → 62 % |
| Playback Controls | 2,989 | 2,679 | 310 | 10,071 | 4,869 | 919 | 4,283 | 10 → 52 % |
| BPM | 4,662 | 2,274 | 2,388 | 5,912 | 928 | 808 | 4,176 | 51 → 84 % |
| Spectrum | 4,920 | 3,811 | 1,109 | 5,026 | 1,296 | 186 | 3,544 | 23 → 74 % |
| Level Meter | 4,561 | 2,284 | 2,277 | 4,752 | 983 | 330 | 3,439 | 50 → 79 % |
| Spectrogram | 3,619 | 2,599 | 1,020 | 3,971 | 1,395 | 175 | 2,401 | 28 → 65 % |
| Vectorscope | 3,472 | 1,903 | 1,569 | 3,305 | 901 | 259 | 2,145 | 45 → 73 % |
| Effects DSP | 3,285 | 943 | 2,342 | 2,406 | 490 | 241 | 1,675 | 71 → 80 % |
| LAN Remote | 2,055 | 1,035 | 1,020 | 2,725 | 541 | 226 | 1,958 | 50 → 80 % |
| Queue Manager | 2,898 | 1,793 | 1,105 | 2,865 | 954 | 923 | 988 | 38 → 67 % |
| **All 19** | 274,147 | 221,568 | 52,579 | 301,346 | 79,806 | 31,164 | 190,376 | 19 → 74 % |

Beside these: `core/common` 16,325 lines (about 5,000 of them generated character tables), `shared/mac` 2,660,
`core/fb2k` 326, and 222,591 lines of tests in `core`.

How it was counted:

- All lines of source files, comments and blank lines included. Without tests, the probe and self-tests, and other people's
  libraries (SoundTouch, SQLite, zlib).
- Before is `492ccaa1`, where the branch began. Intake, Waveform Seekbar, Scrobbler, Album Art, Biography, Playback Controls and
  LAN Remote were converted from newer code and are counted at `0c4bc3595` (main).
- Before, a file counts as Mac-only as soon as it uses anything from Apple, even in one place. The share before is therefore a
  little low.
- The share says how much of today's code is C++, not how much of the old code moved. The totals grew because code was split into
  more files, because things Apple's libraries did had to be written, and because of rules for Windows. Playback Controls, Album
  Art and Biography also gained features meanwhile.

## Component by component

### SimPlaylist

The playlist view with grouping, covers, search and the Browser. Code: `core/simplaylist`.

In C++:

- **The panel**: The controller behind every playlist panel: what it shows, when it loads, and how it answers clicks, keys, drags and playback.
- **The list itself**: Grouping and subgroups, row layout for very large lists, scrolling, selection, sorting, columns, header, keyboard and mouse rules, and the plan of what each row paints.
- **Notes**: Notes between tracks and sticky notes: where they stand as the playlist changes, their size and place, and how they are saved.
- **Covers**: Finding, sizing, caching and storing them, and in which order they load.
- **Display styles and File Info**: The list and grid styles, colours by kind of playlist, and the File Info panel's contents.
- **Search and Browser**: Search field, results, navigation, the local library index, links to related music, and the play and queue commands.
- **Editing**: Tag editing in the list, drag and drop, reordering, menus, and opening files from Finder.
- **Settings**: All four preferences pages, the group presets, column documents and the welcome sheet.

Still Mac code:

- Table, grid and header views, and their painting
- Search and results views
- The window that carries out what the C++ controller asks for
- The welcome sheet's window and JL Shell's installer card

### Intake

Sorts new music into the library, through its command line tool. Code: `core/intake`.

In C++:

- **Talking to the tool**: Building commands, reading replies, versions, error messages, running and resuming jobs, one change at a time.
- **What it knows**: The list of incoming albums, their state, target paths, share links, watched folders and the automatic scan.
- **Actions**: Propose, assign, reject, Execute, Resume, Delete, collections, swapping to library paths, and the whole context menu.
- **Tag review**: Choices, rules, writing and re-reading tags, and the behaviour of the tag window.
- **Setup and preferences**: Every setup page and the preferences page as data, with their checks.

Still Mac code:

- Tag window, setup window, preferences controls
- Starting programs that must outlive foobar2000
- Folder watching and the mount table

### Tidal

TIDAL playback, browser, playlist sync and saving. Code: `core/tidal`.

In C++:

- **Account**: Both ways of signing in, token renewal and the stored session.
- **Playback**: Choosing the quality, reading stream manifests, downloading segments, unpacking FLAC, prefetch and foobar2000's decoder.
- **Browser**: Searches, favourites, albums, artists, playlists, menus and drags.
- **Playlist sync**: Comparing, planning, preview and carrying out Pull and Push.
- **Saving and lookups**: File names, folders, tags, covers, download queue, and tempo and key lookups.

Still Mac code:

- Browser, download panel and preferences windows
- The link to SimPlaylist's search
- Mac password storage, and two saved files in Apple's format

### Waveform Seekbar

The waveform with designs, beat grid and loops. Code: `core/wave_seekbar`.

In C++:

- **Waveform**: Scanning tracks, the waveform database and cache, column calculation, zoom and following playback.
- **Track analysis**: Tempo, beats, sections and levels that drive the designs, and their stored format.
- **Beats and loops**: Beat jumps, loop engine, phrase markers and the loop panel.
- **Designs**: Which design shows, its settings, all values handed to the graphics card, colours, themes and cursor effects.
- **Panel and preferences**: Layout, overlay texts, mouse behaviour and the settings page.

Still Mac code:

- The Metal engine and 24 shader designs
- Painting of the classic waveform
- Window, controls and preferences page

### Playlist Organizer

Folders for playlists, imports, links to Traktor. Code: `core/plorg`.

In C++:

- **The tree**: Folders and playlists, sorting, moving, renaming, search, menus, drags, lines and its saved file.
- **Imports and exports**: Old foo_plorg, foobar2000 for Windows, DeaDBeeF, Strawberry and Vox.
- **Linked playlists**: The link engine, Traktor's collection file, matching tracks, conflict review and path mapping.
- **Mirror status**: Which files are on the mirror drive, and the column that shows it.
- **Preferences**: The page as data, and the folder rule editor.

Still Mac code:

- Outline view and dialogs
- Volume sync and volume ID repair, which exist only on the Mac
- Detecting whether Traktor runs

### Scrobbler

Sends plays to ten services and shows statistics. Code: `core/scrobble`.

In C++:

- **Scrobbling**: When a play counts, the queue, retries and duplicates.
- **Services**: Last.fm, GNU FM, ListenBrainz and its relatives, and teal.fm, with sign-in and error handling.
- **Statistics widget**: What it asks for, streaks, slideshow, layout, menus and a drawing plan of each screen.
- **Preferences**: The page and the connect dialogs as data.

Still Mac code:

- Widget view and preferences controls
- Reading the existing queue file in Apple's format

### Album Art

Shows, finds and saves covers. Code: `core/album_art`.

In C++:

- **Finding covers**: Cover Art Archive, MusicBrainz, iTunes, Deezer and TIDAL, retries, and proof that an album really matches.
- **Saving**: Folder and tag writing, names, the questions before replacing, and finishing a write before quitting.
- **Panels**: Hero and Classic view, their layout, colours, blurred backdrop, slideshow, results bar and viewer.
- **Preferences and menu**: Sources, saving and view settings.

Still Mac code:

- Drawing of both views
- The viewer window
- Save dialogs and the Trash

### Cloud Streamer

SoundCloud, Mixcloud and YouTube streams. Code: `core/cloud_streamer`.

In C++:

- **Streams**: yt-dlp calls and replies, link renewal, range downloads, and seeking in WebM.
- **Search and links**: All search sources, web links, metadata and picture caches.
- **Browser and preferences**: Their contents and behaviour.
- **foobar2000 side**: Decoder, album art, link resolver and playlists.

Still Mac code:

- Browser and preferences controls
- The link to SimPlaylist's search

### JL Shell

The player window around the panels. Code: `core/shell`.

In C++:

- **Layout**: Every measurement, side widths, bands, slots, notched outlines and folding columns.
- **What is shown**: The plan built from settings and layout, and the ordered steps of a live change.
- **Pages and drawers**: Which page or panel shows, tabs, headers and hosted elements.
- **Settings and menus**: Preferences, both context menus, the output device and DSP menu, colours.

Still Mac code:

- Window frame, titlebar and glass surfaces
- Resizing and animation of real views
- Hosting other components' panels

### Biography

Artist texts and pictures. Code: `core/biography`.

In C++:

- **Finding the artist**: Identity, corrections by hand, names and aliases.
- **Sources**: Last.fm, Wikipedia and Wikimedia, MusicBrainz, TheAudioDB, Fanart.tv and Deezer, with waiting rules.
- **Storage**: The database, saved galleries and image cache.
- **Panel**: Page contents, credits, picture strip, viewer, menus and layout numbers.

Still Mac code:

- Text and gallery views
- The full size viewer and artist chooser
- Picture decoding

### Playback Controls

Transport buttons, volume and track info. Code: `core/playback_controls`.

In C++:

- **Arrangements**: Rows, zones and groups of buttons, built-in sets, storage per panel, and how they shrink.
- **Editing**: The editor with undo, drag targets, palette and inspector.
- **Player state**: Seeking, volume including dB steps, unmute memory, ReplayGain and DSP selectors, track info.
- **Preferences and menus**: The new page and the panel's menu.

Still Mac code:

- All buttons, sliders and their animation
- The editing overlay, palette and pickers

### BPM

Tempo analysis and beat grids. Code: `core/bpm`.

In C++:

- **Analysis**: Tempo estimation, beat grid and downbeats, the input for the neural network, and resampling.
- **Storage**: The saved beat grid and the queue that analyses tracks.
- **Review**: The results list with old value, new value, double and half, and sorting.
- **foobar2000 side**: Decoding, tag writing and the beat grid service for other components.

Still Mac code:

- The results window
- Running the Beat This! network through Apple's machine learning

### Spectrum

Frequency spectrum. Code: `core/spectrum`.

In C++:

- **Measuring**: Fourier transform, octave filter bank, smoothing and peak hold.
- **Picture**: Scales, bars, curve, grid, readout under the mouse, themes.
- **Settings**: The preferences page and menu as data.

Still Mac code:

- View, timer and preferences controls
- Apple's faster Fourier transform, behind a C++ interface

### Level Meter

Level, loudness and VU meters. Code: `core/levelmeter`.

In C++:

- **Measuring**: RMS, VU and PPM movement, true peak, loudness by EBU R128, stereo balance and phase.
- **Picture**: The bar meter and the analog faces, drawn step by step in C++.
- **Settings**: Themes, scales and the preferences page.

Still Mac code:

- View, timer and preferences controls

### Spectrogram

Scrolling frequency picture. Code: `core/spectrogram`.

In C++:

- **Measuring**: Turning sound into columns, and timing them to playback.
- **Picture**: The scrolling tiles, colour maps, axes and labels.
- **Settings**: Themes, menu and preferences page.

Still Mac code:

- View, timer and preferences controls
- Apple's faster Fourier transform

### Vectorscope

Stereo image. Code: `core/vectorscope`.

In C++:

- **Measuring**: Stereo analysis, phase and balance.
- **Picture**: The afterglow trace as pixels, grid, bars and layout.
- **Settings**: Themes and the preferences page.

Still Mac code:

- View, timer and preferences controls

### Effects DSP

Eleven audio effects. Code: `core/effects_dsp`.

In C++:

- **The effects**: Echo, Reverb, Chorus, Phaser, Tremolo, Vibrato, WahWah, IIR filter, and Pitch, Tempo and Rate Shift through SoundTouch.
- **Settings**: Stored presets, sliders, choices and their ranges.
- **foobar2000 side**: Effect registration and values from a track's tags.

Still Mac code:

- One settings view for all effects

### LAN Remote

Remote control from a phone. Code: `core/remote`.

In C++:

- **Server**: Requests, replies, sessions, and who may connect.
- **Remote control**: All player and playlist commands of the web page.
- **Preferences**: Settings, links and server status.

Still Mac code:

- Network listener and address list
- Preferences controls

### Queue Manager

Shows and edits the playback queue. Code: `core/queue_manager`.

In C++:

- **Queue**: Reordering, saving across restarts, and Stop After Queue.
- **Panel**: Texts, colours, keys, menu and accepted drops.
- **Preferences**: The page as data.

Still Mac code:

- Table view and preferences controls
- Reading Mac drags

## The common library

It replaces what the Mac's own libraries did for the old code.

- **Text and Unicode**: Comparing, sorting, folding and cutting text by the Mac's rules, so names keep their order and old files stay readable.
- **Files and paths**: Reading, safe replacing and listing, with Mac and Windows paths.
- **Network**: Requests, addresses, encoding and one error format.
- **Settings**: Typed keys, defaults and drafts over foobar2000's settings store.
- **Drawing and colour**: A canvas interface, geometry, colours, palettes from covers and theme colours.
- **Input and pages**: Keys, menus, mouse input and preferences rows as data.
- **Data formats**: JSON, dates, numbers, checksums, gzip and SQLite.
- **Background work**: Main thread and worker queues, cancelling, and an orderly end when foobar2000 quits.
- **Sound mathematics**: One Fourier transform for all visualisers.
- **Rules between components**: Playlist kinds, play routing, beat grid types and dependency checks.

## What stays on the Mac, and why

- **Windows and controls** belong to each system. The C++ says which rows a page has, what they are called and what a change does.
- **Painting** is described in C++ as a list of steps for many panels, and carried out with the system's graphics. The Waveform
  Seekbar's 24 GPU designs are written in Metal and need a translation for Windows.
- **System services** (files, network, passwords, running programs, drives, folder watching) sit behind small interfaces, with
  one Mac implementation in `shared/mac`.
- **Playlist Organizer's volume sync and volume ID repair** exist only because foobar2000 for Mac gives drives internal IDs.
- **The component installer** works with Mac component bundles. Only its rules moved.
- **SimPlaylist's probe**, about 37,000 lines, is a measuring tool for development.

## How it was tested

Each step first recorded what the old code did, in tests, and the same tests then had to pass on the new code. Every step was
reviewed separately, and tests and builds were repeated after each merge. The last runs:

| Parts | Mac | Windows (Wine) |
|---|--:|--:|
| All 19 components and the common library | 733 of 733 | 725 of 725 |

Each number is a test program with many checks inside. The Windows tests ran under Wine on a Mac, not on a real Windows PC. Beside them, all 19 components were built in full for the Mac, each with its own Mac tests.

Afterwards the old and new code of all components were compared: ids and services, stored settings and files, visible texts, and SimPlaylist's panel function by function. What the move had changed by mistake works as before again and has tests now: a scroll under a held mouse button counted as a drag, a click on the column header saved an open tag edit, Control-click on the strip above the list opened no menu, and a new search result was drawn one frame late.

Old defects moved along on purpose, so that the move itself changes nothing. Each is listed in [DEFECTS.md](DEFECTS.md). These are corrected already: what components kept or destroyed while foobar2000 quits, signed stream addresses in Cloud Streamer's messages, and in Effects DSP the Phaser's breakdown and the loud noise of Pitch, Tempo and Rate Shift when a track with more channels follows.

### Speed, old and new code

SimPlaylist, measured in turns in a separate foobar2000 on 26 December 2026:

| | Old | New |
|---|--:|--:|
| New search result in the Browser | 77 ms (70–88) | 79 ms (73–86) |
| Slowest step of Instant search | 35–37 ms | 36–44 ms |

Before the late drawing was corrected, a new search result took 99 to 101 ms.

## Still open

- **Trials in foobar2000.** SimPlaylist, Biography, Playback Controls and Album Art have run in a separate foobar2000. The other 15 are tested outside it only, and so are the corrections for quitting. The newest sticky notes, the volume slider and the Effects DSP fixes haven't been tried by hand yet.
- **Speed.** SimPlaylist's first panel after a start takes about 2 to 8 ms longer, once. The seekbar's track analysis is about 1.5 times slower, in the background. The other components haven't been measured. The analysis results are not identical to the last bit.
- **Old defects.** More than 100 old defects are listed and still to be decided on.
- **Releases.** Each component's next release brings this code.
- **Windows.** Vectorscope and Effects DSP are built on this code, and SimPlaylist's first pieces. Nothing has run on a real Windows PC yet.
