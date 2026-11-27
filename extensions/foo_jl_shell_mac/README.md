# foo_jl_shell (preview)

> Part of [foobar2000 macOS Components Suite](../../README.md) · Design: [docs/design/2026-10-30-jl-shell.md](../../docs/design/2026-10-30-jl-shell.md)

**[Changelog](CHANGELOG.md)**

---

JL Shell is one layout element, `jl_shell`, that takes the whole window and places the other JL components in fixed regions: a sidebar, pages, an inspector, a player bar, and a visualisation pane that folds open below the pages. The regions keep their shape while the window or a divider moves. The shell's own Preferences page picks the layout and the look.

This is a preview: the layout comes from presets and cannot be edited freely yet.

```
┌ Sidebar ──────┐ ┌ Playlist | Now Playing ──────── (vis) ┐ ┌ Inspector ────┐
│ Playlist      │ │ SimPlaylist, or Album Art             │ │ Biography     │
│ Organizer     │ │                                       │ │               │
│               │ ├───────────────────────┬───────────────┤ │               │
│               │ │ Spectrum              │ Vectorscope   │ │               │
└───────────────┘ └───────────────────────┴───────────────┘ └───────────────┘
┌ track name ......................  │                                         ┐
│ |< [] > >|  1:23 / 4:56  volume    │ waveform .............................. │
└──────────────────────────────────────────────────────────────────────────────┘
  Player bar at the bottom; the pane below the pages is folded open
```

## Try it

1. Install it, either way:
   - SimPlaylist's Preferences › Try JL Shell › Install (needs a SimPlaylist release with that card and a published JL Shell release);
   - or build it here: `./Scripts/build.sh --install`, then restart foobar2000.
2. Switch to it, either way:
   - Try JL Shell › Switch to JL Shell saves your layout file and restarts foobar2000 with a layout of `jl_shell` alone;
   - or save a copy of your layout text, then replace the whole layout with the line `jl_shell` in the layout editor.
3. Open Preferences › Display › JL Shell, or right-click a gap between the panels and choose JL Shell Preferences….

Back out: Try JL Shell › Back to My Layout, or restore your saved layout text. The window gets its title back when the shell leaves it. Uninstall: delete `~/Library/foobar2000-v2/user-components/foo_jl_shell`.

## Layout presets

| Preset | What you get |
|---|---|
| **Player bar at the bottom** (default) | A 76 pt bar along the bottom. Playback Controls takes 320 pt, with the track name above the buttons; a compact waveform without a time ruler fills the rest. |
| **Waveform on top** | A 136 pt band across the top holds a large waveform with its time ruler. Playback Controls spans the bar at the bottom, so the track name gets the window's width. The middle column is 144 pt shorter than in the default preset. |
| **From the layout line** | The `jl_shell` line sets the regions (see [Parameters](#parameters)). The bar is at the bottom. |

Switching between the first two presets rebuilds only the bars; the pages, sidebar, inspector and pane stay as they are. Switching to or from "From the layout line" also rebuilds each region the line sets differently, and the sidebar and inspector follow the line instead of their checkboxes, or the other way round.

The regions under the first two presets:

| Region | Component | Layout name |
|---|---|---|
| Sidebar | Playlist Organizer | `plorg` |
| Pages | Playlist, Now Playing | `simplaylist`, `albumart_ext` |
| Inspector | Biography | `biography` |
| Player bar, controls | Playback Controls | `playback_controls` |
| Player bar or top band, seekbar | Waveform Seekbar | `waveform-seekbar` |
| Visualisation pane | Spectrum, Vectorscope | `spectrum`, `vectorscope` |

A component that isn't installed is left out, and one console line names it.

## Preferences

Display › JL Shell. A change applies at once to every open shell (tabs mode reads none of them), and only the part that changed is rebuilt.

- **Layout**: the preset.
- **Panels**: the sidebar (Playlist Organizer) and the inspector (Biography), each on or off. Off folds the panel away; the component inside keeps its state. Under "From the layout line" the line decides and both checkboxes are disabled. A component that isn't installed gets a disabled checkbox marked "(not installed)".
- **Visualisation pane**: Spectrum and Vectorscope, each on or off. With neither, the pane and its button go.
- **Appearance**:
  - **Style**: Glass (default) or Solid.
  - **Full-bleed titlebar** (default on): the shell's background runs up under the titlebar, so the window buttons sit on it, and the window title is hidden. The panels start just below the titlebar.

The sidebar and inspector widths are remembered after you drag a divider (sidebar 200 to 320 pt, inspector 220 to 380 pt). Resizing the window changes the middle column only.

## Look

- **Glass**: the window background blurs what lies behind the window, and the regions are rounded panels (12 pt corners, 8 pt apart) with a translucent fill. On macOS 26 and later the player bar and the top band are Liquid Glass; nothing else is, so glass never sits on glass. Before macOS 26 the bars get the translucent panel fill.
- **Solid**: an opaque background with opaque panels and bars.
- **System settings**: light and dark follow the system, and the shell never forces an appearance on itself or on a component. Reduce Transparency switches to Solid whatever the style says, Increase Contrast draws stronger panel outlines, and Reduce Motion turns off the fold animations.

## Visualisation pane

The button at the top right of the pages panel, or Show Visualisations in the shell's right-click menu, folds a pane open below the pages.

- It opens at half the column's height. Drag the gap above it to resize. The open state and the height are remembered.
- Opening it never changes the window's size: a remembered height too tall for the column is fitted to it.
- Spectrum and Vectorscope sit side by side: Spectrum first, taking the spare width, Vectorscope square.
- The visualisations are created with the shell and stay loaded, paused, while the pane is folded. With a Spectrum that supports the shell (below) the pane moves as soon as it opens.

## Components and the versions they need

The shell hosts whatever is installed. An older version still works, but looks as it does in a classic layout.

| Where | Component | For the full preview | With an older version |
|---|---|---|---|
| Pages | SimPlaylist | the release after 1.6.1 | draws its own background; the columns don't fill the panel |
| Pages | Album Art (Extended) | any | (draws its own background, see [Known limits](#known-limits)) |
| Sidebar | Playlist Organizer | any | |
| Inspector | Biography | any | |
| Player bar | Playback Controls | the release after 0.1.0 | its classic layout, the track name beside the buttons |
| Player bar or top band | Waveform Seekbar | the release after 2.1.1 | its classic look, with its own background |
| Pane | Spectrum | the release after 1.1.2 | starts moving about 3 s after the pane opens; draws its own background |
| Pane | Vectorscope | no shell support yet | starts moving about 3 s after the pane opens; draws its own background |

Also needed: foobar2000 v2 for Mac and macOS 12 or later. Liquid Glass needs macOS 26 or later.

## Parameters

Most setups need none: Preferences pick the layout. The layout line still takes these:

| Parameter | Default | Meaning |
|---|---|---|
| `meter` | `0` | `1` turns the [diagnostics](#diagnostics-meter1) on |
| `mode` | `window` | `tabs`: the shell as one element inside a classic layout, see [Tabs mode](#tabs-mode) |
| `sidebar` | `plorg` | sidebar element, or `none` |
| `pages` | `simplaylist,albumart_ext` | pages, comma-separated, switched with the control above them |
| `titles` | built-in labels | page labels in page order, comma-separated |
| `inspector` | `biography` | inspector element, or `none` |
| `controls` | `playback_controls` | left part of the bar, or `none` |
| `seekbar` | `waveform-seekbar` | rest of the bar, or `none` |

- **Region keys** (`sidebar`, `pages`, `titles`, `inspector`, `controls`, `seekbar`) count only under the preset "From the layout line". Under the other two they are ignored, and the console says so once.
- **Under "From the layout line"**: a key the line leaves out gets its default if that component is installed; `none` or an empty value means no region; a name that isn't installed shows a placeholder that names it.
- **`chrome=`** from the prototype is ignored: full-bleed is in Preferences.

Example, with "From the layout line": `jl_shell inspector=queue_manager pages=simplaylist,albumlist titles=Playlist,Library`

Any element the census lists as hostable works (`meter=1`, below), foobar2000's own panes included: playlist, albumlist, playlist-picker, selection-properties, console, audiounit, albumart. Containers (`splitter`, `tabs`) are not elements.

### Tabs mode

`jl_shell mode=tabs` is the shell as a tab manager inside a classic layout. It reads the layout line as the 0.1 prototype did and reads no Preferences:

- pages default to `simplaylist,albumart_ext,spectrum`; sidebar, inspector, controls and seekbar to none; `meter` to 0;
- no background, panels or pane, and it never changes the window;
- a bar along its bottom when `controls=` or `seekbar=` is given.

Example: `jl_shell mode=tabs pages=albumlist,playlist-picker,plorg titles=Library,Playlists,Organizer`

## Slots, for component authors

The shell creates each hosted component with an `NSDictionary` of exactly two layout parameters, both strings: `jl_host` = `shell`, and `jl_slot`:

| `jl_slot` | Sent for |
|---|---|
| `bar` | the controls and seekbar in the bottom bar, and tabs mode's bar |
| `top` | the waveform in the top band ("Waveform on top") |
| `pane` | each visualisation in the pane |
| `page` | each page |
| `sidebar` | the sidebar |
| `inspector` | the inspector |

Reading them:

- Anything other than an `NSDictionary`, or one without `jl_host=shell`, means a classic layout; every other key is then ignored.
- Keys match exactly; values compare ASCII case-insensitively. A key or value that isn't an `NSString` is skipped.
- `jl_host=shell` with `jl_slot` missing or unknown is a generic shell slot. The prototype's `transport` slot is gone and has no alias.

In any shell slot a component:

- draws no background, blur or rounded corners of its own and sets no appearance, so it follows the window's light or dark;
- puts no required minimum or fixed size on its root view, ignores stored size locks, and hides menu items that would change them;
- never saves these overrides, and knows its slot from creation, before its view loads;
- pauses while hidden, but keeps what it needs to move again at once (Spectrum keeps its visualisation stream while it is in a window);
- stays as it was in a classic layout.

Playback Controls stacks its rows in `bar` and `top`; Waveform Seekbar is compact in `bar` and large in `top`.

## Diagnostics (`meter=1`)

- **Frame meter**: one console line per window resize or divider drag, e.g. `window resize: 2.41 s, 279 frames, 115.8 fps on a 120 Hz display; p95 9.6 ms, worst 33.1 ms, 4 slow (> 12.5 ms)`. It times the display-link callbacks after each resize step, which a busy main thread delays: a proxy, with Instruments' Core Animation FPS as the reference.
- **Page CPU**: process CPU three times after each page switch.
- **Census**: once per session, every `ui_element_mac` and which layout names a slot can host.
- **Startup**: the layout parameters the core passed, and the content's safe-area insets.
- **Log file**: every `[JL Shell]` line also goes to `~/Library/Logs/foobar2000/jl_shell.log`, started afresh above 1 MB.

Without `meter=1` the console still gets the start line, one line per hosted slot, one `apply:` line per Preferences change and the pane lines.

## Known limits

- **Opaque panels**: Album Art draws its own background, so in Glass the Now Playing page is a solid card. So is Playlist Organizer with its Transparent Background option off (it is on by default).
- **Vectorscope** has no shell support yet: an opaque tile beside a transparent Spectrum, blank for about 3 s each time the pane opens.
- **Biography** turned on mid-track shows no track until the next one starts.
- **Narrow window**: turning the sidebar or inspector on can make the window wider when the other regions are already at their minimum widths (AppKit's rule).
- **Very short window**: with the middle column under 288 pt, the pane opens at half of it and the pages get the rest, both under their usual minimum heights (160 and 120 pt).
- **Full-bleed** hides the window title. In full screen the panels start 8 pt from the top.
- **Before macOS 26**: Glass has no Liquid Glass. Nothing before macOS 26 has been tested.
- **Not in the preview**: editing the regions (edit mode, page templates), a theme palette, remembering the selected page, a resizable top band, a menu command or shortcut for the pane, cover art in the bar.

Preferences, the remembered widths and the pane's state are stored in foobar2000's configuration under `foo_jl_shell.*`.

## Building

```bash
./Scripts/build.sh            # runs the unit tests, then builds
./Scripts/build.sh --install  # also copies into foobar2000's user-components
```
