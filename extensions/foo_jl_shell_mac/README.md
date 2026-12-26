# foo_jl_shell (preview)

> Part of [foobar2000 macOS Components Suite](../../README.md) · Design: [docs/design/2026-10-30-jl-shell.md](../../docs/design/2026-10-30-jl-shell.md)

**[Changelog](CHANGELOG.md)**

---

JL Shell is one layout element, `jl_shell`, that takes the whole window and places the other JL components in fixed regions: a sidebar, pages, an inspector, a player bar, a visualisation pane that folds open below the pages, and a drawer with tabs that folds open below the sidebar and below the inspector. The regions keep their shape while the window or a divider moves. The shell's own Preferences page picks the layout, the sidebar's and the Playlist page's components, the drawers' tabs and the look.

This is a preview: the layout comes from presets and cannot be edited freely yet.

```
┌ Sidebar ─────── [_] ┐ ┌ Playlist | Now Playing ── [_] ┐ ┌ Inspector ───── [_] ┐
│ Playlist Organizer  │ │ SimPlaylist, or Album Art     │ │ Biography, or       │
│                     │ │                               │ │ File Info           │
├── Queue | Library ──┤ ├───────────────┬───────────────┤ ├ Last.fm|Tidal|Cloud ┤
│ Queue Manager,      │ │ Spectrum      │ Vectorscope   │ │ Last.fm Scrobbler,  │
│ or Album List       │ │               │               │ │ Tidal or Cloud      │
└─────────────────────┘ └───────────────┴───────────────┘ └─────────────────────┘
┌ track name ......................  │                                          ┐
│ |< [] > >|  1:23 / 4:56  volume    │ waveform ............................... │
└───────────────────────────────────────────────────────────────────────────────┘
  Player bar at the bottom; [_] folds open the part below it: the visualisation
  pane under the pages, a drawer with tabs under the sidebar and the inspector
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
| **Player bar at the bottom** (default) | A 76 pt bar along the bottom. Playback Controls takes 320 pt, or more if you set it ([Preferences](#preferences), Controls width), with the track name above the buttons; a compact waveform without a time ruler fills the rest. |
| **Waveform on top** | A 136 pt band shows the waveform and time ruler while playing or paused. When stopped, it shrinks to 46 pt or enough to accommodate a taller Compact titlebar. Playback Controls spans the bar at the bottom, so the track name gets the window's width, or sits at the bottom of a column instead ([Preferences](#preferences), Playback controls). While playing with the bottom bar, the middle column is 144 pt shorter than in the default preset. |
| **From the layout line** | The `jl_shell` line sets the regions (see [Parameters](#parameters)). The bar is at the bottom. |

Switching between the first two presets rebuilds only the bars; the pages, sidebar, inspector, drawers and pane stay as they are. Switching to or from "From the layout line" also rebuilds each region the line sets differently, and the sidebar and inspector follow the line instead of their checkboxes, or the other way round.

The regions under the first two presets:

| Region | Component | Layout name |
|---|---|---|
| Sidebar | Playlist Organizer, or foobar2000's playlist list ([Preferences](#preferences)) | `plorg` (`playlist-picker`) |
| Sidebar drawer | Queue Manager, Album List | `queue_manager`, `albumlist` |
| Pages | Playlist (SimPlaylist, or foobar2000's playlist view), Browser (a Preferences choice), Now Playing | `simplaylist` (`playlist`), `jl_search`, `albumart_ext` |
| Inspector | Biography and File Info (SimPlaylist), as two pages | `biography`, `jl_fileinfo` |
| Inspector drawer | Last.fm Scrobbler, Tidal, Cloud Streamer | `lastfm_scrobbler`, `tidal-browser`, `cloud_browser` |
| Player bar, controls | Playback Controls | `playback_controls` |
| Player bar or top band, seekbar | Waveform Seekbar | `waveform-seekbar` |
| Visualisation pane | Spectrum, Vectorscope; Spectrogram in the other [modes](#visualisation-modes) | `spectrum`, `vectorscope`, `spectrogram` |

The drawers' tabs are the defaults; Preferences change them in every preset. A component that isn't installed is left out, and one console line names it.

## Preferences

Display › JL Shell. A change applies at once to every open shell (tabs mode reads only the Playlist page), and only the part that changed is rebuilt.

- **Layout**:
  - **Layout**: the preset.
  - **Playback controls** (Waveform on top only): Bar along the bottom (default), or the bottom of the sidebar, the middle column or the inspector. There the controls get a 76 pt footer under the column's panels, and a drawer or the visualisation pane opens above it. A side holding them is 320 pt wide (less in a window too narrow for that; the controls are then clipped) and gets its own width back when they leave. A hidden side puts them back in the bar. Disabled under the other presets, which keep the stored choice.
  - **Controls width**: the room for the playback controls beside the seekbar, 320 (default) to 640 pt, for "Player bar at the bottom" and for a layout line that puts both in one bar. The seekbar keeps at least 240 pt, or what it has beside 320 pt if that is less. Disabled under Waveform on top, where they never share a bar.
  - **Sidebar**: Playlist Organizer (default) or Playlists (foobar2000), foobar2000's own playlist list (`playlist-picker`). A change rebuilds the sidebar at its width. Its drawer keeps its tabs (less one that is now the sidebar's component, see One of each), open state, height and selected tab, but each tab's component is created again when it next shows. The pop-up stays enabled with the sidebar off, so it can be set ahead.
  - **Playlist page**: SimPlaylist (default) or Playlist (foobar2000), foobar2000's own playlist view (`playlist`), as the first page; the page is still titled Playlist. SimPlaylist with Browser (`jl_search`, SimPlaylist 2.1 or later) keeps SimPlaylist there and adds a Browser page after it: SimPlaylist's search field over its own Browser. A change rebuilds the pages.
  - Sidebar and Playlist page count in both presets. Under "From the layout line" the line's `sidebar=` and `pages=` come first, and a choice fills in only what the line leaves out. A component that isn't installed is disabled and marked "(not installed)".
  - foobar2000's own playlist view and playlist list are hosted as the core elements the census lists as hostable (`meter=1`, see [Diagnostics](#diagnostics-meter1)), with foobar2000's own look. They haven't been tried in the app yet.
- **Panels**: the sidebar (the component chosen under Layout) and the inspector (Biography and File Info, or the one installed), each on or off. Off folds the panel away, its drawer with it; the components inside keep their state. Under "From the layout line" the line decides and both checkboxes are disabled. A component that isn't installed gets a disabled checkbox marked "(not installed)"; the inspector's is disabled only when neither Biography nor File Info is.
- **Drawers**: each drawer's tabs from left to right, in three pop-ups per row: None, Queue, Library, Last.fm, Tidal or Cloud.
  - Picking a tab that is already in the row swaps the two, which is how the order changes; a None moves to the end.
  - A tab used by the other drawer is disabled, and one that isn't installed is disabled and marked "(not installed)".
  - None in all three means no drawer and no button.
  - The rows stay enabled in every preset and with a side off, so the tabs can be set ahead. Under "From the layout line" the line's `sidebar_drawer=` and `inspector_drawer=` come first.
- **Visualisation pane**: Spectrum and Vectorscope, each on or off. With neither, the first mode has no pane and no button; the shell menu still switches to a Spectrogram mode when Spectrogram is installed.
- **Appearance**:
  - **Style** offers Refined (default) and Glass. Existing Solid selections now appear as Refined; a setup that never picked a Style opens in Refined, also where 0.2.1 showed Glass.
  - **Glass**: Frosted (default) or Clear, see [Look variants](#look-variants). Disabled under Refined and while Reduce Transparency is on. With Increase Contrast on, Frosted is used, and a note says so.
  - **Corners**: Standard (default, 12 pt) or Large (18 pt).
  - **Titlebar**:
    - **Standard**: foobar2000's title bar and toolbar; the panels start below them.
    - **Full-bleed** (default): the shell's background runs up under the titlebar, so the window buttons sit on it, and the window title is hidden. The panels start just below the titlebar.
    - **Compact**: Full-bleed with foobar2000's toolbar hidden. The panels reach the window top: the window buttons sit over the first column's top-left corner, whose header keeps room for them, and the last column's header gets a button at its top right with the Output Device and DSP Preset lists of the hidden toolbar. Under "Waveform on top" the waveform band gets a strip at its top that holds the window buttons and that button. Drag the window by the gaps between the panels, the panels' top headers or the band's strip; a double-click there does what System Settings says for a title bar. The toolbar comes back when you leave Compact, when the shell leaves the window, and when foobar2000 quits, and its own saved shown state is never changed.

The sidebar and inspector widths are remembered after you drag a divider (sidebar 200 to 320 pt, inspector 220 to 380 pt). Resizing the window changes the middle column only, except that a side holding the playback controls narrower than 320 pt widens to 320 pt as the window makes room.

## Browser page

With SimPlaylist with Browser, or `jl_search` in `pages=`, the shell follows SimPlaylist 2.1's Browser:

- **Cmd+Shift+F** (SimPlaylist's shortcut): shows the Browser page in that window at once, as a click on its tab would (Spectrogram over the Playlist folds away), and SimPlaylist then focuses its search field.
- **Choosing a playlist**, in Playlist Organizer or elsewhere: the Browser playlist shows the Browser page; any other playlist, while the Browser page shows, shows the Playlist page (the first `simplaylist` or `playlist` page). Only while SimPlaylist's Browsing is on.
- **While a mouse button is down** nothing moves: Playlist Organizer makes a playlist active while a drag hovers it. When the button comes up, the page follows the playlist active then, unless it is the one that was active before.
- **Visualisation pane**: open or folded per page, see [Visualisation pane](#visualisation-pane).

Without a Browser page none of this runs: the shell watches playlist changes only while a shell window has one.

## Look

The sidebar and inspector headers identify the component below them. With both Biography and File Info installed, the inspector's header switches between them, as the pages' does, and opens on the first page, Biography. The Playlist and Now Playing tabs include icons when space allows (two pages only; with the Browser page the switcher shows titles). Open drawers and the visualisation pane highlight their buttons in the system accent colour.

- **Refined** uses opaque panels and bars on a neutral background with a fine divider under each header.
- **Glass** adds a soft tint over the window blur, translucent panels and brighter header highlights. On macOS 26 and later the player bar and the top band are Liquid Glass; nothing else is, so glass never sits on glass. Before macOS 26 the bars get the translucent panel fill.
- **System settings**: light and dark follow the system, and the shell never forces an appearance on itself or on a component. Reduce Transparency switches to Refined whatever the style says, Increase Contrast draws stronger panel outlines, and Reduce Motion turns off the fold animations.

### Look variants

- **Clear glass**: the panels' fill goes from 62 % to 40 % opacity and their outlines get a little firmer; on macOS 26 and later the player bar and the top band use Liquid Glass's Clear style, and before macOS 26 they get the lighter panel fill. The window's blurred background is the same as in Frosted: macOS offers no less blurred background, so the gaps between the panels look the same in both. Refined ignores the choice, and Increase Contrast keeps Frosted.
- **Large corners**: 18 pt instead of 12 pt on every panel and bar, in Glass and in Refined.
- Both apply at once to every open shell. Tabs mode keeps Standard corners and Frosted glass.

## Visualisation pane

The button at the top right of the pages panel, or Show Visualisations in the shell menu (right-click a gap between the panels), folds a pane open below the pages.

- It opens at half the column's height. Drag the gap above it to resize. The open state and the height are remembered.
- **Per page** (with a [Browser page](#browser-page) only): each page keeps its own open state, set by the button while it shows, and selecting a page opens or folds the pane to match. The Browser page starts folded; until the button is first used in the layout, the other pages show the state the pane was left in, and from then on each keeps the state it showed. Without a Browser page, and in Spectrogram over the Playlist, one open state serves every page, as before.
- Opening it never changes the window's size: a remembered height too tall for the column is fitted to it.
- Spectrum and Vectorscope sit side by side: Spectrum first, taking the spare width, Vectorscope square. Spectrogram takes the full width.
- The current mode's visualisations are created with the shell and stay loaded, paused, while the pane is folded. With a Spectrum, Vectorscope or Spectrogram recent enough (below) the pane moves as soon as it opens.

## Visualisation modes

| Mode (menu title) | In the pane | Over the pages |
|---|---|---|
| **Spectrum and Vectorscope** (default) | Spectrum and Vectorscope | |
| **Spectrogram** | Spectrogram | |
| **Spectrogram over the Playlist** | Spectrum and Vectorscope | Spectrogram |

- **Choosing**: right-click the pane's button (or use VoiceOver's show menu on it), or open the shell menu, where the modes sit below Show or Hide Visualisations. The current mode is checked. Choosing a mode opens the pane in it; a click on the button opens or closes the pane in the remembered mode. The mode is remembered and applies to every open shell.
- **Over the playlist**: while the pane is open, the Spectrogram covers the page area below the page switcher, whichever page is selected, and no page is selected meanwhile. Clicking a page in the switcher folds the pane and shows that page; the button brings the Spectrogram back. With neither Spectrum nor Vectorscope on, the button shows and hides the Spectrogram alone.
- **Spectrogram missing**: the Spectrogram modes need Spectrogram (`spectrogram`). Without it they are disabled and marked "(not installed)", and a stored Spectrogram mode shows the first mode. With neither Spectrum nor Vectorscope on, the first mode reads "Spectrum and Vectorscope (none available)" and is disabled.
- **Kept loaded**: once created, a mode's visualisations stay loaded, hidden and paused, until the shell closes, so switching back to a mode is instant. Two exceptions: a visualisation older than the [versions table](#components-and-the-versions-they-need) asks for drops its stream while hidden, so it waits about 3 s on each switch back; and with neither Spectrum nor Vectorscope on, a mode that puts nothing in the pane removes the pane, and the pane's Spectrogram with it, so each switch back to Spectrogram in the pane creates it again. The first switch to a mode whose visualisation isn't loaded yet waits about 3 s before it moves (see [Known limits](#known-limits)).

## Drawers

The sidebar and the inspector each have a drawer with tabs that folds open below their component.

- **Drawer buttons** sit at the right of the 36 pt side headers. A list icon opens Queue or Library, and a grid opens drawers that include services. The waveform button opens the visualisation pane. Show or Hide with the tab names ("Show Queue and Library") in the shell menu does the same. The header and the button are there only while the drawer has a tab that is installed.
- **Tabs**: switched with a control at the top of the drawer, as the pages are; with one tab there is no control. Defaults: Queue (Queue Manager) and Library (foobar2000's Album List) in the sidebar; Last.fm (Last.fm Scrobbler), Tidal and Cloud (Cloud Streamer) in the inspector. Preferences pick up to 3 per drawer from these five; under "From the layout line" the line can list any hostable elements, with no cap (see [Parameters](#parameters)).
- **One of each**: a tab is left out when its component is already shown as the sidebar's component, an inspector page, a page, or (in the inspector's drawer) a sidebar tab, under any name the component answers to. A tab that isn't installed is left out too. The console names both, at start and whenever a Preferences change alters the list.
- **Created when first shown**: a tab's component is created only when the drawer is open, that tab is selected and the side is on, so Tidal and Cloud start their saved search, and Last.fm its fetch, only once their tab shows. A created tab stays loaded, hidden, while the drawer is folded, another tab is selected or the side is off. Changing the drawer's tabs or the side's component, or closing the shell, removes them.
- **Remembered**: the open state, the height and the selected tab, per drawer.
- **Size**: it opens at half the column, or at its dragged height fitted to the column; drag the gap above it to resize. Opening never changes the window's size, as with the pane, and neither does turning a side back on with its drawer left open. A tab never resizes the drawer, the side or the window: one bigger than the drawer is clipped at its right and bottom, and one that keeps a smaller size of its own sits at the drawer's top left.
- A side with no component (`sidebar=none` under "From the layout line") has no drawer.

## Components and the versions they need

The shell hosts whatever is installed. An older version still works, but looks as it does in a classic layout.

| Where | Component | For the full preview | With an older version |
|---|---|---|---|
| Pages | SimPlaylist | the release after 1.6.1 | draws its own background; the columns don't fill the panel |
| Pages | SimPlaylist with Browser | 2.1 or later | the choice is shown but can't be picked, marked "(not installed)" |
| Pages | Album Art (Extended) | 1.2.0 or later: the Hero view on Now Playing | its Classic view (draws its own background, see [Known limits](#known-limits)) |
| Pages, sidebar | foobar2000's playlist view and playlist list (Preferences choices) | any (not tried in the app yet) | |
| Sidebar | Playlist Organizer | any | |
| Inspector | Biography | any | |
| Inspector | File Info (SimPlaylist's `jl_fileinfo`) | SimPlaylist 2.1 or later | not shown: the inspector is Biography alone |
| Player bar | Playback Controls | 0.2.0 or later | its classic layout, the track name beside the buttons |
| Player bar or top band | Waveform Seekbar | 2.1.1 or later | its classic look, with its own background |
| Pane | Spectrum | 1.1.2 or later | starts moving about 3 s after the pane opens; draws its own background |
| Pane | Vectorscope | 1.1.2 or later moves at once; no version has slot support yet, so it always draws its own background | starts moving about 3 s after the pane opens |
| Pane, or over the pages | Spectrogram | 0.1.1 or later | starts moving about 3 s after each show; draws its own background and rounded corners |
| Drawers | Queue Manager, Last.fm Scrobbler, Tidal, Cloud Streamer | any | (their own backgrounds, see [Known limits](#known-limits)) |
| Drawers | Album List (foobar2000's own) | any | (its own background, see [Known limits](#known-limits)) |

Also needed: foobar2000 v2 for Mac and macOS 12 or later. Liquid Glass needs macOS 26 or later.

## Parameters

Most setups need none: Preferences pick the layout. The layout line still takes these:

| Parameter | Default | Meaning |
|---|---|---|
| `meter` | `0` | `1` turns the [diagnostics](#diagnostics-meter1) on |
| `mode` | `window` | `tabs`: the shell as one element inside a classic layout, see [Tabs mode](#tabs-mode) |
| `sidebar` | `plorg`, or the Preferences choice | sidebar element, or `none` |
| `pages` | `simplaylist,albumart_ext`, with the Preferences choice first (`simplaylist,jl_search,albumart_ext` with SimPlaylist with Browser) | pages, comma-separated, switched with the control above them |
| `titles` | built-in labels | page labels in page order, comma-separated |
| `inspector` | `biography,jl_fileinfo` | inspector pages, comma-separated, switched with the control above them, or `none`; one name is one page with no control |
| `controls` | `playback_controls` | left part of the bar, or `none` |
| `seekbar` | `waveform-seekbar` | rest of the bar, or `none` |
| `sidebar_drawer` | the Preferences tabs | sidebar drawer tabs, comma-separated in tab order, or `none` |
| `inspector_drawer` | the Preferences tabs | inspector drawer tabs, comma-separated in tab order, or `none` |

- **Region keys** (`sidebar`, `pages`, `titles`, `inspector`, `controls`, `seekbar`, `sidebar_drawer`, `inspector_drawer`) count only under the preset "From the layout line". Under the other two they are ignored, and the console says so once.
- **Under "From the layout line"**: a key the line leaves out gets its default if that component is installed (`sidebar` and the first page: the components chosen in Preferences, and with SimPlaylist with Browser the Browser page too, `titles=` then giving it no title of its own; a drawer key: the tabs chosen in Preferences); `none` or an empty value means no region or no drawer; a name that isn't installed shows a placeholder that names it.
- **`inspector=`** is a list. Its default keeps the pages that are installed, so without File Info the inspector is Biography alone; a name the line gives that isn't installed shows a placeholder page. A component named twice, under any of its names, is shown once.
- **Drawer lists** differ in two ways: a name that isn't installed, or that is shown elsewhere, is left out instead of getting a placeholder; and there is no cap on the number of tabs. A tab's label is its Preferences title (Queue, Library, Last.fm, Tidal, Cloud), otherwise the page label rules.
- **`chrome=`** from the prototype is ignored: the titlebar is in Preferences.

Examples, with "From the layout line":

- `jl_shell inspector=queue_manager pages=simplaylist,albumlist titles=Playlist,Library`: Queue Manager and Album List are now shown elsewhere, so the default sidebar drawer has no tab left and no button.
- `jl_shell sidebar_drawer=queue_manager,playlist-picker inspector_drawer=none`
- `jl_shell inspector=jl_fileinfo,biography`: File Info first, then Biography. `inspector=biography` is Biography alone, as before.

Any element the census lists as hostable works (`meter=1`, below), foobar2000's own panes included: playlist, albumlist, playlist-picker, selection-properties, console, audiounit, albumart. Containers (`splitter`, `tabs`) are not elements.

### Tabs mode

`jl_shell mode=tabs` is the shell as a tab manager inside a classic layout. It reads the layout line as the 0.1 prototype did and, of the Preferences, only the Playlist page:

- pages default to `simplaylist,albumart_ext,spectrum`, with the Playlist page chosen in Preferences in place of `simplaylist` (SimPlaylist with Browser: `jl_search` after it; applied at once; `pages=` comes first); sidebar, inspector, controls and seekbar to none; `meter` to 0;
- no background, panels, pane, drawers, pane modes or look variants, and it never changes the window; `sidebar_drawer=` and `inspector_drawer=` are ignored;
- a bar along its bottom when `controls=` or `seekbar=` is given;
- an `inspector=` list of two or more names gives pages with a switcher, as `pages=` does.

Example: `jl_shell mode=tabs pages=albumlist,playlist-picker,plorg titles=Library,Playlists,Organizer`

## Slots, for component authors

The shell creates each hosted component with an `NSDictionary` of exactly two layout parameters, both strings: `jl_host` = `shell`, and `jl_slot`:

| `jl_slot` | Sent for |
|---|---|
| `bar` | the controls and seekbar in the bottom bar, the controls at the bottom of a column (Waveform on top), and tabs mode's bar |
| `top` | the waveform in the top band ("Waveform on top") |
| `pane` | each visualisation in the pane, Spectrogram included |
| `page` | each page, and the Spectrogram over the playlist |
| `sidebar` | the sidebar |
| `inspector` | each inspector page |
| `drawer` | each drawer tab |

Reading them:

- Anything other than an `NSDictionary`, or one without `jl_host=shell`, means a classic layout; every other key is then ignored.
- Keys match exactly; values compare ASCII case-insensitively. A key or value that isn't an `NSString` is skipped.
- `jl_host=shell` with `jl_slot` missing or unknown is a generic shell slot. The prototype's `transport` slot is gone and has no alias.

In any shell slot a component:

- draws no background, blur or rounded corners of its own and sets no appearance, so it follows the window's light or dark;
- puts no required minimum or fixed size on its root view, ignores stored size locks, and hides menu items that would change them;
- never saves these overrides, and knows its slot from creation, before its view loads;
- pauses while hidden, but keeps what it needs to move again at once (Spectrum, Spectrogram and, from 1.1.2, Vectorscope keep their visualisation stream while they are in a window);
- stays as it was in a classic layout.

Playback Controls stacks its rows in `bar` and `top`, until its user arranges them otherwise. It has no menu there: if its controller answers to `playbackControlsCustomize:` (0.3.0), the shell's menu has Customize Playback Controls…, which calls it. Waveform Seekbar is compact in `bar` and large in `top`.

A `drawer` tab is pinned at its top and leading edges; its trailing and bottom edges are held at priority 259 across and 250.5 down, just below what holds the side and the drawer. Default hugging fills the drawer; content that resists compression above those priorities extends past the right and bottom edges and is clipped, and content that hugs above them keeps its own size at the top left. Every other slot pins all four edges at 999.

## Diagnostics (`meter=1`)

- **Frame meter**: one console line per window resize or divider drag, e.g. `window resize: 2.41 s, 279 frames, 115.8 fps on a 120 Hz display; p95 9.6 ms, worst 33.1 ms, 4 slow (> 12.5 ms)`. It times the display-link callbacks after each resize step, which a busy main thread delays: a proxy, with Instruments' Core Animation FPS as the reference.
- **Page CPU**: process CPU three times after each page switch.
- **Census**: once per session, every `ui_element_mac` and which layout names a slot can host.
- **Startup**: the layout parameters the core passed, and the content's safe-area insets.
- **Log file**: every `[JL Shell]` line also goes to `~/Library/Logs/foobar2000/jl_shell.log`, started afresh above 1 MB.

Without `meter=1` the console still gets the start line (with the pane mode and the drawers' tabs), one line per hosted slot, one `apply:` line per Preferences change, and the left-out, pane, pane mode and drawer lines.

## Stored settings

Stored in foobar2000's configuration under `foo_jl_shell.`. Settings, written by Preferences (and `pane_mode` by the mode menus), apply to every open shell (tabs mode reads only `playlist_element`):

| Key | Values | Default |
|---|---|---|
| `layout_preset` | `bar_bottom`, `wave_top`, `layout_line` | `bar_bottom` |
| `show_sidebar`, `show_inspector` | `0` or `1` | `1` |
| `controls_width` | whole points, 320 to 640; outside of that the nearer end | `320` |
| `sidebar_element` | `plorg`, `playlist-picker` | `plorg` |
| `playlist_element` | `simplaylist`, `playlist`, `jl_search` | `simplaylist` |
| `sidebar_drawer` | up to 3 of `queue_manager`, `albumlist`, `lastfm_scrobbler`, `tidal-browser`, `cloud_browser`, comma-separated in tab order, or `none` | `queue_manager,albumlist` |
| `inspector_drawer` | the same | `lastfm_scrobbler,tidal-browser,cloud_browser` |
| `vis_elements` | `spectrum`, `vectorscope`, comma-separated, or `none` | `spectrum,vectorscope` |
| `pane_mode` | `vis`, `spectrogram`, `spectrogram_over_pages` | `vis` |
| `appearance` | `solid` (Refined), `glass` | `solid` |
| `glass` | `frosted`, `clear` | `frosted` |
| `corner_radius` | `standard`, `large` | `standard` |
| `titlebar` | `standard`, `full_bleed`, `compact` | `full_bleed` |
| `full_bleed` | `0` or `1`: read only when `titlebar` is absent or unknown (`0` is `standard`); Preferences writes it beside `titlebar` | `1` |

A value is trimmed and must match exactly; anything else reads as the default. In a list, names that aren't candidates are dropped, `none` may be in any case, and a list with no candidate left reads as the default.

State the shell writes itself, with no notification:

| Key | Meaning |
|---|---|
| `sidebar_width`, `inspector_width` | width in pt after a divider drag; `0` = the initial width |
| `pane_open`, `pane_height` | the pane is open (`0` or `1`), as the button last left it; its dragged height in pt, `0` = half the column |
| `pane_open_pages` | with a Browser page: each page's own open state, `element=0` or `element=1`, comma-separated (`jl_search=0,simplaylist=1`); a toggle first lists every page of the layout with the state it showed; a page not listed uses `pane_open`, the Browser page `0` |
| `sidebar_drawer_open`, `sidebar_drawer_height` | the same for the sidebar drawer |
| `sidebar_drawer_tab` | the element of the tab last clicked; empty = the first tab |
| `inspector_drawer_open`, `inspector_drawer_height`, `inspector_drawer_tab` | the same for the inspector drawer |

## Known limits

- **Opaque panels**: Album Art draws its own background, so in Glass the Now Playing page is a solid card. So is Playlist Organizer with its Transparent Background option off (it is on by default). In the drawers, Queue Manager and Album List draw their own frosted surface, Last.fm and Cloud are opaque, and Tidal's table is opaque, with a bezel. Spectrogram's plot is opaque (its colour map's lowest colour); only the margins around it show the panel.
- **Clipped tabs**: Album List needs 250 pt of width, so about 10 pt of it is clipped in a 240 pt sidebar. A tab whose labels resist compression is clipped at the edge rather than truncated. Tidal shows rows from about 180 pt of drawer height.
- **Album List and Biography**: Album List passes its selection to foobar2000, so a Biography set to follow the selection follows clicks in the Library tab.
- **Mode switch wait**: the first switch to a pane mode whose visualisation isn't loaded yet waits about 3 s before it moves (a new visualisation stream gets no audio for one output buffer); later switches are instant, except each switch back to a visualisation older than the [table above](#components-and-the-versions-they-need) asks for, which drops its stream while hidden (next bullet), and each switch back to Spectrogram in the pane with neither Spectrum nor Vectorscope on, which creates it again (see [Kept loaded](#visualisation-modes)). When the pages are rebuilt (switching to or from "From the layout line", another `pages=` or `titles=`, or another Playlist page in Preferences), the Spectrogram over the playlist waits again on its next show.
- **Kept visualisations**: once created, each stays loaded, hidden, until the shell closes (the pane's Spectrogram only while the pane has something in it, see [Kept loaded](#visualisation-modes)): up to four (Spectrum, Vectorscope, the pane's Spectrogram and the one over the playlist). Those recent enough for the [table above](#components-and-the-versions-they-need) keep their stream meanwhile; an older one drops it at each hide and waits about 3 s on its next show. The CPU cost of the kept streams hasn't been measured.
- **Spectrogram over the playlist** answers a right-click with its own menu; the page switcher's header and the gaps still give the shell menu.
- **Vectorscope** has no slot support yet: it draws its own background, an opaque tile beside a transparent Spectrum. Before 1.1.2 it is also blank for about 3 s each time the pane opens.
- **Biography** turned on mid-track shows no track until the next one starts.
- **Side headers**: while a drawer has tabs, or the inspector has two pages, the side's component is 36 pt shorter, for the header that holds the button or the switcher.
- **Narrow window**: turning the sidebar or inspector on can make the window wider when the other regions are already at their minimum widths (AppKit's rule).
- **Very short window**: in a column under 288 pt, the pane or a drawer opens at half of it and the part above gets the rest, both under their usual minimum heights (160 and 120 pt); so does a drawer left open when its side is turned back on.
- **A fold already open**: with the pane or a drawer open, a preset switch, a titlebar change or leaving full screen may still grow a short window (not checked).
- **Corners**: panels have no inset, so their rounded corners cut into the hosted component's corners, about 5 pt deep with Large corners (3.5 pt with Standard).
- **Full-bleed** hides the window title. In full screen the panels start 8 pt from the top.
- **Compact** (not tried in the app yet):
  - The window buttons stay where macOS puts them, so they sit higher than the header's own controls, over the first panel's corner (or across the waveform band's top edge under "Waveform on top").
  - Hosted components take clicks at the top edge, so the window drags only from the gaps, the panels' top headers and the band's strip.
  - Showing foobar2000's toolbar again (its View menu) is respected: Compact then acts as Full-bleed, without the button, until Compact is chosen again in Preferences or a new shell opens.
  - Any other items added to foobar2000's toolbar aren't in the button while Compact is on.
  - Full screen follows macOS: the toolbar stays hidden and the waveform band's strip keeps its height.
- **Before macOS 26**: Glass has no Liquid Glass. Nothing before macOS 26 has been tested.
- **Browser page** (not tried in the app yet): the pages follow every change of the active playlist, whoever makes it, not only a click in Playlist Organizer.
- **Not in the preview**: editing the regions (edit mode, page templates), a theme palette, remembering the selected page or inspector page (drawer tabs are remembered), more than 3 tabs per drawer in Preferences, a resizable top band, a main-menu command or shortcut for the pane or the drawers, cover art in the bar.

## Building

```bash
./Scripts/build.sh            # runs the unit tests, then builds
./Scripts/build.sh --install  # also copies into foobar2000's user-components
```
