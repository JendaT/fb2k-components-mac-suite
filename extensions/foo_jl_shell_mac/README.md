# foo_jl_shell (prototype)

> Part of [foobar2000 macOS Components Suite](../../README.md) · Design: [docs/design/2026-10-30-jl-shell.md](../../docs/design/2026-10-30-jl-shell.md) · Contract: [knowledge_base/15_SHELL_READINESS.md](../../knowledge_base/15_SHELL_READINESS.md)

Phase 0 spike of the JL Shell: one layout element that owns the whole window and hosts the other JL components in a fixed geometry. It exists to answer one question with numbers: **can our components be hosted smoothly in a shell that holds its shape?**

```
┌ sidebar (plorg) ┐┌ pages: Playlist | Now Playing | Spectrum ┐┌ inspector (biography) ┐
│ glass sidebar   ││ simplaylist / albumart_ext / spectrum    ││ collapsible           │
└─────────────────┘└──────────────────────────────────────────┘└───────────────────────┘
 ( playback_controls │ waveform-seekbar ................................ )  glass capsule
```

## Try it

1. Build and install: `./Scripts/build.sh --install`, then restart foobar2000.
2. Save a copy of your current layout text.
3. In the layout editor, replace the layout with one line:

   ```
   jl_shell
   ```

4. Open **View › Console**. Every hosted element logs one `[JL Shell]` line. Each line is also appended to `~/Library/Logs/foobar2000/jl_shell.log`, and at every startup a census lists which layout names a shell slot can host.

Back out: restore your saved layout text. Uninstall: delete `~/Library/foobar2000-v2/user-components/foo_jl_shell`.

## Parameters

All optional; element names are the ones a layout uses.

| Parameter | Default | Meaning |
|---|---|---|
| `mode` | `window` | `tabs`: a tab manager inside a classic layout. Pages only by default, no meter, never changes the window |
| `titles` | short or element names | page labels in page order, comma-separated |
| `sidebar` | `plorg` | sidebar element, or `none` |
| `pages` | `simplaylist,albumart_ext,spectrum` | content pages, switched with the segmented control |
| `inspector` | `biography` | inspector element, or `none` |
| `controls` | `playback_controls` | left part of the transport capsule, or `none` |
| `seekbar` | `waveform-seekbar` | rest of the transport capsule, or `none` |
| `chrome` | `standard` | `fullbleed` hides the title and extends content under the titlebar; restored when the shell leaves the window |
| `meter` | `1` | `0` turns the resize frame meter off |

Examples:

- `jl_shell inspector=queue_manager chrome=fullbleed`
- `jl_shell mode=tabs pages=albumlist,playlist-picker,plorg titles=Library,Playlists,Organizer` as one element inside a classic layout

Any element the startup census lists as hostable works, foobar2000's own panes included (playlist, albumlist, playlist-picker, selection-properties, console, audiounit, albumart). Containers (`splitter`, `tabs`) are not elements.

## What to check (Phase 0 exit criteria)

| Check | How |
|---|---|
| Live resize stays at or above 55 fps with everything visible | Drag the window edge and both dividers. The console logs one line per drag, e.g. `window resize: 2.41 s, 279 frames, 115.8 fps on a 120 Hz display; p95 9.6 ms, worst 33.1 ms, 4 slow (> 12.5 ms)`. Confirm with Instruments › Core Animation FPS. |
| No divider snap-back | Dividers stop at their limits (sidebar 200–320, inspector 220–380, content ≥ 320) and never jump back. |
| Window resizing goes to the content only | Sidebar and inspector keep their width (holding priority 260 vs 250). |
| Hidden pages cost nothing | Play a track and switch pages. After each switch the log prints process CPU three times (`cpu on page Spectrum: … of one core over 5.0 s (playing)`); the Playlist page should cost no more than without the Spectrum page. |
| Glass never covers a component | The console logs the content's safe-area insets once. A left inset near the sidebar width means the pages extend beneath the floating sidebar; every component must still be fully visible. With `chrome=fullbleed`, nothing sits under the traffic lights. |
| Components get the parameters | Console lines name each slot; components that read parameters see `jl_host=shell`, `jl_slot=…`. |
| Full-bleed chrome is reversible | Use `chrome=fullbleed`, then switch back to your old layout: the title and titlebar return. |

The frame meter measures display-link callbacks that follow a resize step: a main thread busy with layout or drawing delays them, so stalls show as long intervals. It is a proxy; Instruments is the reference.

## Not in the spike

Saved divider positions, the theme palette, shell-native views (Now Playing hero, library grid), the `user_interface` probe. See the design doc, sections 6 and 8.

## Building

```bash
./Scripts/build.sh            # runs the unit tests, then builds
./Scripts/build.sh --install  # also copies into foobar2000's user-components
```
