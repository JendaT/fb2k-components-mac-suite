# JL Shell

One layout element that fills the whole foobar2000 window and places the other JL components for you: a sidebar, pages, an inspector, a player bar, and parts that fold open when you need them. You choose the layout and the look in preferences instead of writing a layout by hand.

JL Shell is a preview. The regions come from presets and cannot be edited freely yet.

## Features

### Regions

| Region | Shows by default |
|--------|------------------|
| **Sidebar** | Playlist Organizer |
| **Sidebar drawer** | Queue (Queue Manager), Library (foobar2000's Album List) |
| **Pages** | Playlist (SimPlaylist), Now Playing (Album Art) |
| **Visualisation pane** | Spectrum and Vectorscope |
| **Inspector** | Biography |
| **Inspector drawer** | Last.fm (Last.fm Scrobbler), Tidal, Cloud (Cloud Streamer) |
| **Player bar** | Playback Controls and Waveform Seekbar |

JL Shell only arranges components; each one is installed separately. A component that is missing is left out, and preferences mark it "(not installed)".

Drag the gap beside the sidebar or the inspector to change its width. The widths are remembered. Resizing the window normally changes only the middle column.

### Layout Presets

| Preset | What you get |
|--------|--------------|
| **Player bar at the bottom** | Playback controls and a slim waveform in one bar along the bottom |
| **Waveform on top** | A large waveform with its time ruler across the top. The controls go in a bar along the bottom, or at the bottom of a column |
| **From the layout line** | The `jl_shell` line in the layout editor sets the regions |

### Visualisation Pane

The button at the top right of the pages folds a pane open below them. It opens at half the height of the column; drag the gap above it to resize. The height, and whether it is open, are remembered.

Right-click the button to choose what the pane shows:

| Mode | Result |
|------|--------|
| **Spectrum and Vectorscope** | Both side by side in the pane (default) |
| **Spectrogram** | Spectrogram across the full width of the pane |
| **Spectrogram over the Playlist** | Spectrogram covers the page, with Spectrum and Vectorscope in the pane below |

The first item names only the visualisations that are enabled and installed. The two Spectrogram modes need the Spectrogram component. While the Spectrogram covers the page, click a page name to fold the pane and return to that page.

The first time you switch to a mode, its picture can take about three seconds to start moving.

### Drawers

The sidebar and the inspector each have a drawer with up to three tabs. The button at the top right of the column opens it, and the gap above it resizes it. The height, the selected tab, and whether the drawer is open are remembered.

A tab starts only when you first show it, so Tidal, for example, does not search until you open its tab. A component that is already shown elsewhere in the window is left out of the drawers.

### Shell Menu

Right-click a gap between the panels for:
- **Show Visualisations** / **Hide Visualisations**, and the three modes
- **Show** or **Hide** for each drawer, named after its tabs, for example **Show Queue and Library**
- **Customize Playback Controls…**, with Playback Controls 0.3.0 or later
- **JL Shell Preferences…**

### Look

**Glass** blurs what lies behind the window and draws the regions as translucent rounded panels. On macOS 26 and later the player bar and the waveform band use Liquid Glass. **Solid** uses opaque panels.

Light and dark follow the system. With Reduce Transparency on in System Settings, Solid is used. With Increase Contrast on, Clear glass is drawn as Frosted.

## Switching to JL Shell

From SimPlaylist 2.0.0 or later:

1. Open **Preferences > Display > SimPlaylist** and find the **Try JL Shell** card.
2. Click **Switch to JL Shell…**. Your layout is saved, and foobar2000 restarts with JL Shell.
3. To return, click **Back to My Layout…** on the same card. foobar2000 restores the saved layout and restarts.

By hand: copy your layout text to a safe place, then replace the whole layout with the line `jl_shell` (see [Layout Editor](#layout-editor)). To return, paste your saved text back.

## Configuration

Access settings via **Preferences > Display > JL Shell**, or right-click a gap between the panels and choose **JL Shell Preferences…**. Changes apply at once.

### Layout

| Setting | Description | Default |
|---------|-------------|---------|
| Layout | The preset | Player bar at the bottom |
| Playback controls | Where the controls sit under Waveform on top: Bar along the bottom, or Bottom of the sidebar, middle column or inspector | Bar along the bottom |
| Controls width | Room for the controls beside the waveform, 320 to 640 pt; not used under Waveform on top | 320 pt |
| Sidebar | Playlist Organizer, or Playlists (foobar2000) | Playlist Organizer |
| Playlist page | SimPlaylist, or Playlist (foobar2000) | SimPlaylist |

A side column that holds the controls is 320 pt wide. If that column is hidden, the controls return to the bar.

### Panels, Drawers and Visualisation Pane

| Setting | Description | Default |
|---------|-------------|---------|
| Sidebar: … | Show the sidebar; the label names its component | On |
| Inspector: Biography | Show the inspector | On |
| Drawers: Sidebar | Tabs from left to right | Queue, Library, None |
| Drawers: Inspector | Tabs from left to right | Last.fm, Tidal, Cloud |
| Spectrum | Show it in the pane | On |
| Vectorscope | Show it in the pane | On |

Hiding a side hides its drawer too. Each drawer position offers None, Queue, Library, Last.fm, Tidal and Cloud. Choosing a tab that is already in the same drawer swaps the two. A tab used by the other drawer is disabled. A drawer with no tabs has no button.

### Appearance

| Setting | Description | Default |
|---------|-------------|---------|
| Style | Glass or Solid | Glass |
| Glass | Frosted, or Clear for more see-through panels | Frosted |
| Corners | Standard (12 pt) or Large (18 pt) | Standard |
| Titlebar | Standard, Full-bleed or Compact | Full-bleed |

| Titlebar | Result |
|----------|--------|
| **Standard** | The panels start below foobar2000's title bar and toolbar |
| **Full-bleed** | The background runs under the title bar, and the window title is hidden |
| **Compact** | The panels reach the top of the window and foobar2000's toolbar is hidden. Output Device and DSP Preset move to a button at the top right |

In Compact, drag the window by the gaps between the panels or by the empty space in the top headers.

## Layout Editor

Open **View → Layout → Edit Layout...**, replace the layout with one of these names, and click **Apply**:
- `jl_shell` (recommended)
- `JL Shell`
- `jl-shell`
- `foo_jl_shell`

The whole layout is one line:
```
jl_shell
```

### Layout Parameters

Most setups need none. The parameters that set regions count only when **Layout** is **From the layout line**.

| Parameter | Meaning |
|-----------|---------|
| `sidebar=` | Sidebar element, or `none` |
| `pages=` | Pages, separated by commas |
| `titles=` | Page labels, in the same order |
| `inspector=` | Inspector element, or `none` |
| `controls=` | Left part of the player bar, or `none` |
| `seekbar=` | Rest of the player bar, or `none` |
| `sidebar_drawer=` | Sidebar drawer tabs, or `none` |
| `inspector_drawer=` | Inspector drawer tabs, or `none` |
| `mode=tabs` | Use the shell as a tab panel inside a normal layout |
| `meter=1` | Write diagnostics to the console and a log file |

Anything you leave out keeps its default. While this preset is on, the line decides whether the sidebar and inspector show, so their checkboxes are disabled.

Example with Queue Manager in the inspector and foobar2000's Album List as the second page:
```
jl_shell inspector=queue_manager pages=simplaylist,albumlist
```

With `mode=tabs` the shell shows only its pages by default, draws no panels of its own, and does not change the window. Of the preferences, only **Playlist page** applies.

## Known Limits

- Some components, such as Vectorscope, draw their own background, so the glass does not show through them.
- A drawer tab that needs more room than the drawer has is cut off at the right and bottom.
- The selected page is not remembered after a restart.

## Requirements

- foobar2000 v2.x for macOS
- macOS 12.0 (Monterey) or later; Liquid Glass needs macOS 26 or later
- The components you want to see in the window

Older versions of the components work too, but keep their usual look. For the full look, use at least SimPlaylist 2.0.0, Album Art 1.2.0, Playback Controls 0.2.0, Waveform Seekbar 2.1.1, Spectrum 1.1.2, Vectorscope 1.1.2 and Spectrogram 0.1.1.

## Links

- [Main Project](../README.md)
- [Changelog](../extensions/foo_jl_shell_mac/CHANGELOG.md)
- [Technical details and build instructions](../extensions/foo_jl_shell_mac/README.md)
