# Shell Readiness — the hosting contract for JL components

**Revision:** 0.6 (draft)
**Last Updated:** 2026-12-01 (P13 fix round: the Now Playing Hero follows the playing track, `type=` keeps Album Art Classic, a controls side regains its minimum as the window grows; Album Art honours `jl_host` and `jl_slot`, Playback Controls in a column footer and the Compact titlebar, from JL Shell P13; the `drawer` slot and hidden-created visualisers from P12; slot contract v1 from the 0.2.0 preview, P11; SimPlaylist audit 2026-11-15)
**Design context:** `docs/design/2026-10-30-jl-shell.md`

Every JL UI element must work in two hosts: the foobar2000 layout editor **and** the JL Shell, which instantiates components itself and owns all geometry. A component that follows this contract looks and behaves right in both. None of these rules change behaviour in the Default UI; they remove assumptions.

---

## 1. Sizing: fill, never push

Already mandatory (KB 10). Restated because the shell depends on it:

- `intrinsicContentSize` returns `NSViewNoIntrinsicMetric` on both axes.
- Hugging and compression resistance = 1 on both axes for the root view (`JL_MAKE_VIEW_FLEXIBLE`).
- No `NSLayoutPriorityRequired` constraints on the root view's size. User-toggled locks (waveform pattern) are allowed but must be ignored when `jl_host=shell` — the shell owns geometry.
- A component may *declare* a sensible minimum via a params-independent class method in the future (`+jl_minimumSize`); until then the shell's slot minimums apply.
- **Drawn inside the page area (JL Shell P12, 3f8026ab):** a page, a side's element, a drawer tab and the Spectrogram over the pages sit in a page area that clips to its bounds, below the shell's 36 pt header. Album Art and Scrobble's widget fill their `dirtyRect`, which from macOS 14 can reach past the view; on the Now Playing page that fill covered the page switcher. Focus rings drawn at the edge are clipped too.
- **`drawer` slots (P12)** pin more loosely than the others (§4.1): nothing inside a tab moves its drawer, side or window, and what doesn't fit is clipped at the right and bottom.
- **Audit, SimPlaylist (2026-11-15):** `SimPlaylistView` sets hugging and compression resistance to 1 on both axes in its init, and its `intrinsicContentSize` returns `NSViewNoIntrinsicMetric` on both. The root is a plain `NSView` with an autoresizing mask (width and height sizable) and no constraints.

## 2. Live resize must be cheap

The shell resizes several components at once while the user drags a divider or the window edge. Target: the whole window stays ≥ 55 fps.

- No model rebuilds per frame. Expensive work keyed on width (group re-layout, text wrapping, waveform bitmap regeneration) is deferred while `self.inLiveResize` is true and done once in `viewDidEndLiveResize`; draw a stretched/cached version meanwhile.
- Prefer layer-backed drawing with cached bitmaps/`CALayer` contents over full `drawRect:` repaints of large areas.
- **Audit (2026-10-30)**: no component currently handles `inLiveResize`. Highest risk: SimPlaylist (frame-based, ~13.6k LOC), waveform-seekbar (bitmap per size), biography (autoresizing-mask layout). Measure in the Phase 0 spike before optimising.
- **Measured (2026-11-04, JL Shell run 2):** waveform-seekbar confirmed. With a track loaded, window live resize drops to 37–41 fps (11–33 fps full-bleed) because every size change rebuilds its waveform masks; divider drags, which leave its width alone, stay at 59 fps. Fix: draw the cached composite stretched while `inLiveResize`, rebuild in `viewDidEndLiveResize`.
- **Built (2026-11-27, f0cc99a8 on dev/waveform-seekbar, not merged):** that fix, in every layout, not only the shell. While `inLiveResize`, with masks that cover what is in view, the cached composite is drawn stretched; `viewDidEndLiveResize` asks for one redraw, which rebuilds once. Not yet measured in the app.

## 3. Stop the timer, keep the stream while in a window

The shell switches pages by hiding views, not destroying them. Its visualisation pane folds by collapsing a split item, which leaves the visualisers in the window, hidden (P11).

- Every repeating timer / display link checks `!self.view.window || self.view.isHiddenOrHasHiddenAncestor` and skips work; better, stop it in `viewDidHide` / `viewDidDisappear` and restart in `viewDidUnhide` / `viewDidMoveToWindow`.
- Also respect `window.occlusionState`.
- **Keep what it takes to move again at once.** A visualiser keeps its `visualisation_stream` while its view is in a window, hidden or not, and releases it only when the view leaves the window. On hide it stops its timer and resets its levels, so the next show starts from silence instead of an old frame.
  - Why: a new stream returns nothing for the current playback time at first (SDK `vis.h`, `make_fake_chunk_absolute`'s comment). Inferred from code, not measured: the wait lasts until the audio already queued for output when the stream was made has played, about one output buffer (3391 ms on the profile where Spectrum's ~3 s start delay was reported).
  - Cost: the core keeps the visualisation backend running while a hidden visualiser is in a window, classic layouts included. Not measured.
- **Created hidden (JL Shell P12).** The shell now creates visualisers that are hidden from the start: the Spectrogram over the pages (pinned hidden before it reaches the window) and a visualiser a mode switch adds to a folded pane (a new pane is created folded, as in P11). Pane modes then keep a visualiser a switch takes out of the pane hidden, in the window, until the shell closes (while the pane has elements). So no timer may start for a view that is hidden or has no window, `viewDidLoad` included: wait for `viewDidAppear`, `viewDidUnhide` or a window with the view visible.
  - Spectrogram on macOS 12 and 13 breaks this: its fallback 60 Hz `NSTimer` starts in `viewDidLoad` with no window check (the display link on macOS 14 and later waits for a window). On its owner's backlog, Low, with Spectrum to check.
- **Audit**: spectrum ✅ (hide + occlusion), vectorscope ✅, waveform-seekbar ✅ (position timer guard). Others have no continuous animation (short fades/debounces only). New visualisers (spectrogram PR #45) must follow the spectrum pattern.
- **Audit, Album Art (P13, ec4e560e on dev/albumart, not merged):** the Hero view's Slideshow timer (5 to 30 s, tolerance 10%) runs only while `Core/SlideshowGate.h` allows it: in a window, not hidden, the window not occluded, the pointer not over the cover, no menu or sheet open, the footer idle. It stops when the gate closes, in dealloc and at quit. A track change while the Hero is hidden does no I/O until it shows. Classic has no timer.
- **Audit, the stream (2026-11-28):**
  - *Spectrum* (7eb0461e on dev/spectrum, not merged): `viewDidDisappear` stops the timer and resets the analyser, keeping the stream. Entering a window makes the stream, hidden or not, and starts the timer only when visible; leaving the window stops the timer and releases the stream; `viewDidUnhide` starts the timer if no appearance callback did. Before, every hide released the stream and every show made a new one. Console: `[Spectrum] stream ready after N ms`, once per new stream. Its own full-screen window makes a new controller and stream, so it still waits about one output buffer when opened during playback (by design, 93c21cb8).
  - *Vectorscope*: the same fix, ported (f1d17693, rebased as ba3c67d2 on dev/vectorscope, in its unreleased 1.1.2), not merged. Older versions wait about 3.4 s on every show.
  - *Spectrogram* (2026-11-30; d7ae74dc on dev/spectrogram, in its unreleased 0.1.1, not merged): Spectrum's fix, ported. `viewDidDisappear` stops the timer and keeps the stream and the picture (the next columns join it with a seam); moving into a window makes the stream, hidden or not; leaving the window releases it; `viewDidUnhide` starts the timer if nothing else did. Classic layouts get it too.
- **Audit, SimPlaylist (2026-11-15):** two repeating timers, neither drawing. The knob watch (per panel, 0.1 s) runs only while an answer waits for a held scroller knob, and stops itself once nothing waits. The playing-playlist guard (one per process, 2 s, tolerance 0.5) runs from `on_init` to `on_quit`. All other delayed work is one-shot, armed by an event: debounces, the drag-promise retraction, the orphan sweep, and the background layout builder's paced looks, which end with its one pass. No display link, no animation.

## 4. Know the host, adapt the chrome

### 4.1 Host parameters

The shell passes extra keys in the `instantiate` params dictionary. Components must keep ignoring unknown keys, and *may* react to these:

| Key | Values | Meaning |
|---|---|---|
| `jl_host` | `shell` | Hosted by JL Shell; absent = layout editor |
| `jl_slot` | `bar`, `top`, `pane`, `page`, `sidebar`, `inspector`, `drawer` | Where it sits; lets a component pick a compact presentation (v1, below) |
| `jl_chrome` | `none`, `minimal` | Hide own headers/borders/status bars the shell already provides. JL Shell 0.2.0 doesn't send it |
| `jl_bind` | `active`, `role:browser`, `role:nowplaying`, `guid:{…}` | Playlist views only: which playlist to show (see `docs/design/2026-10-30-sources-search-playlists.md` §10). JL Shell 0.2.0 doesn't send it |

**Slot contract v1 (JL Shell 0.2.0 preview, P11; `drawer` added in P12; dev/shell, not merged).** The shell creates every hosted component with exactly two keys, both strings: `jl_host` = `shell` and `jl_slot` (`JLShellSlot.mm`):

| `jl_slot` | Sent for |
|---|---|
| `bar` | every part of the bottom bar: Playback Controls and Waveform under "Player bar at the bottom" and "From the layout line", Playback Controls under "Waveform on top", and tabs mode's bar; from P13, also Playback Controls in a column footer under "Waveform on top" (below) |
| `top` | everything in the top band: the waveform under "Waveform on top" |
| `pane` | each visualisation in the visualisation pane: Spectrum and Vectorscope, or Spectrogram (P12 pane modes) |
| `page` | each page (the first, Playlist, is SimPlaylist or foobar2000's `playlist`, a Preferences choice from P12), and the Spectrogram over the pages (pane mode `spectrogram_over_pages`) |
| `sidebar` | the sidebar element (Playlist Organizer or foobar2000's `playlist-picker`, a Preferences choice from P12) |
| `inspector` | the inspector element |
| `drawer` | each tab of the sidebar's and inspector's bottom drawers (P12, window mode only) |

The prototype's `transport` (its bar) is gone, with no alias. This table's earlier `main` was never sent: pages have always got `page`.

**The `drawer` slot (P12, 378004c0 and 3a32ec1f).** Defaults: Queue (`queue_manager`) and Library (`albumlist`, foobar2000's Album List) in the sidebar; Last.fm (`lastfm_scrobbler`), Tidal (`tidal-browser`) and Cloud (`cloud_browser`) in the inspector. Preferences pick up to 3 per drawer from these five; the layout line's `sidebar_drawer=` and `inspector_drawer=` take any element.
- **Created late, maybe more than once.** A tab's element is created only when its drawer is open, its tab is selected and its side is shown, so at any moment of playback (§6). It is kept, hidden, while the drawer is folded, another tab is selected or the side is off (§3). It is torn down, leaving the window first, when the drawer's tabs or the side's element change, or the shell closes, and may be created again later.
- **Loose pins.** Leading and top `==` at 999; trailing `==` at 259 and bottom `==` at 250.5, just below the side's (260) and the drawer's (251) holding priorities (`Core/ShellGeometry.h`). Default hugging fills the tab (a label's 251 across, a stack view's 250). Content that resists compression above those priorities runs past the right and bottom edges and is clipped; content that hugs above them keeps its own size at the top left. Nothing inside a tab moves the drawer, the side or the window. Every other slot pins all four edges `==` at 999.
- **So, in a drawer:** a Required minimum wider than the column is clipped, not obeyed. A label resisting compression at 750 is clipped rather than truncated; to truncate, its compression resistance across must be below 259 (inferred from the priorities, not measured).
- **One of each.** The shell leaves a tab out when its element already shows as a side's element, a page or (inspector drawer) a sidebar tab, compared by the element's GUID, so aliases count.
- **Who reads it.** No drawer default reads `jl_host` or `jl_slot` yet (Queue Manager, Scrobble, Tidal and Cloud Streamer on their dev branches, 2026-11-30; Album List is foobar2000's). A component built for v1 before P12 reads `drawer` as an unknown value: a generic shell slot, the table's last column below.

**The column footer (P13b, 56d51d34 and 1565bc8d on dev/shell, not merged).** Under "Waveform on top", Preferences can put Playback Controls at the bottom of the sidebar, the middle column or the inspector (`controls_place`) instead of the full-width bar. No new slot or key: the footer's controls get `jl_slot=bar`.
- **The same slot as the bar.** 60 pt tall, padded 8 pt on every side of a 76 pt footer, pinned Fit (four `==` at 999). Inside a side it is 304 pt wide: a side holding the controls is at least 320 pt wide, Playback Controls' 238 pt fixed row plus 66 pt for its time label plus the padding, where the window has room, and again once a narrow window grows (cbd6ab40). With less room the footer clips its content; it never grows the window. A component in `bar` can't tell a footer from the bar and doesn't need to.
- **At the very bottom.** A drawer or the visualisation pane opens above the footer, never under it.
- **Created and torn down with the place.** The footer's Playback Controls is created when the controls move into a column and torn down, leaving the window first, when they move, when the holding side is hidden (the controls fall back to the bar) or when that side is rebuilt for another element (it is created again on the new side). The old instance always goes before the new one is created (§6).

**Reading them.** Spectrum, Waveform Seekbar and Playback Controls each have an SDK-free `src/Core/ShellHostParams.h`, after SimPlaylist's `Core/PanelHostParams.h`, and Spectrogram has Spectrum's copy (9996230b, namespace `spectrogram_host`, with `-initWithParameters:`): `parse()` on a `std::map`, and `fromParameters()` on the `NSDictionary` under `#ifdef __OBJC__`. Album Art has Spectrum's copy too (da75cc3b, namespace `albumart_host`), with `drawer` in its table, `inShell()`, and `contextName()`, the slot's name in its settings keys (`shell` for an unknown slot).
- Anything that is not an `NSDictionary` is a classic layout. A key or value that is not an `NSString` is skipped, checked before any `UTF8String`.
- Keys match exactly; values compare ASCII case-insensitively.
- `jl_host` absent or not `shell` is classic, and every other key is ignored.
- `jl_host=shell` with `jl_slot` absent or unknown is a generic shell slot. The prototype's `transport` falls here.

**What a component does in any shell slot (G1-G5):**
- **G1, no chrome of its own.**
  - No background fill, and no blur or effect view of its own.
  - Its container's corner radius is 0, so there is no 6 pt clip (Spectrum's full-screen window does the same).
  - No appearance pin: it follows the window's appearance. A stored "Use: Light/Dark" colour pin is ignored in the shell and kept for classic layouts.
  - Colours come from its existing glass or transparent path, by appearance.
  - *Exception, art as content (P13):* Album Art's Hero view, with art, fills its whole rect with a base and a blurred backdrop made from the cover. That is content, like the cover itself or a plot, not chrome. Without art it draws nothing in a slot.
- **G2, no forced size.** No Required (1000) minimum or fixed-size constraints on its root view; stored size locks ignored; menu items that write global size or lock settings hidden.
- **G3, overrides stay local.** Host overrides, the ignored colour pin included, live in ivars that a settings reload never writes, and are never saved. The parsed slot is held from init, before `loadView`, so the first `updateColorMode` and `updateGlassBackground` already see it.
- **G4, pause and resume.** It pauses while hidden (§3) and keeps what it needs to move within one frame when shown again: Spectrum, Spectrogram and Vectorscope keep their visualisation stream while the view is in a window. It may be created hidden (§3, P12).
- **G5, classic unchanged.** Without `jl_host` it behaves as before, except for fixes that apply everywhere: Spectrum's and Spectrogram's stream lifetime, and Waveform's stretched live-resize drawing and owner-keyed decode-ahead reserve (f0cc99a8 applies both to every Waveform, not only in the shell). One deliberate change applies everywhere too: Album Art's Hero view is its default in every host, classic layouts included, for every panel without parameters that hasn't chosen a view (D395); a panel with `type=` keeps Classic (D407).

G1 to G4 apply in every shell slot. Per component (P11 to P13 builds, none merged; Vectorscope's slot support not ported yet):

| | Classic | `bar` | `top` | `pane`, `page`, `sidebar`, `inspector`, `drawer`, other |
|---|---|---|---|---|
| Playback Controls (552a3154) | unchanged | stacked: the track name on a row of its own, the controls below, a 52 pt group tied to the slot at 999 | stacked | classic layout (draws no background) |
| Waveform Seekbar (f0cc99a8) | unchanged | compact: ruler, level gutter and margins off; the waveform fills the height; the scroll wheel goes to the host | large: ruler forced on (its height threshold still applies); gutter, margins and wheel zoom follow settings | ruler, gutter, margins and zoom follow settings |
| Spectrum (191131b6) | unchanged | G1, G2 | G1, G2 | G1, G2 |
| Spectrogram (9996230b, P12) | unchanged | G1, G2 | G1, G2 | G1, G2; the plot itself stays opaque, only its margins show the panel |
| Vectorscope | unchanged | its classic look, opaque | its classic look | its classic look |
| Album Art (da75cc3b, ec4e560e, b748065f, P13) | Hero by default (Classic with `type=`), Classic as before | Hero by size: a row (cover, then the text) when the slot is wide enough | Hero row | Hero by size: Stacked or SideBySide on a page, Stacked or the cover alone in the sides and drawers; no fill without art (G1), the cover's colours with art (G1 exception) |

**Album Art (P13, dev/albumart, not merged)** reads `jl_host` and `jl_slot` once in `-initWithParameters:`, beside its own `type`, `square`, `zoomable` and the new `view`.
- **By size, not by slot name.** The Hero view takes its layout from its rect alone (`Core/HeroLayout.h`): a row when H ≤ 160, W ≥ 2H and W ≥ 220 (a 60 pt bar slot or a 120 pt top slot); the cover alone under 120 pt on either side; otherwise Stacked, or SideBySide (text bottom left, cover right) from 560 pt wide at 1.4:1. The slot decides only two things: no fill without art, and which stored view applies.
- **View per kind of slot.** `view=hero|classic` decides one panel, and so does `type=` without `view=`, as Classic (D407); a menu choice there lasts the session. Otherwise the stored `view.shell.<slot>` (`view.layout` outside the shell), otherwise Hero. Instance GUIDs don't persist, so all panels in one kind of slot share a choice (§6).
- **Classic in a slot** is unchanged: it still fills `controlBackgroundColor`, which the shell's panel fill matches, so Classic's page is seamless in Solid.
- **Track.** Selection first, then the playing track, in every slot and both views, except the Hero in the `page` slot (JL Shell's Now Playing), which follows the playing track, and the selection when stopped (D406, `kPageFollowsPlayback` true).
- **G4.** Slideshow and hidden-view rules: §3's audit.
- **Page header.** On the Now Playing page the hero starts below the shell's 36 pt header, whose strip keeps the panel fill (D408; colours under the header are in the backlog).

**Audit (2026-10-30, corrected 2026-11-15)**: album art, biography and playback controls read the params dictionary (`initWithParameters:`), each for its own keys only (album art `type`, `square` and `zoomable`; biography `mode`; playback controls `instance_id`). Scrobble has `initWithParameters:` but reads no key. Plorg, queue manager, TIDAL, cloud streamer, waveform seekbar, spectrum and vectorscope create their controller with plain `init` and ignore it. Each needs an `initWithParameters:` path before shell params can reach it. **Update (2026-11-28):** on their dev branches (not merged) Spectrum and Waveform Seekbar gained `initWithParameters:` (their `-init` stays classic), and Playback Controls also reads `jl_host` and `jl_slot`. **Update (2026-12-01):** Album Art reads `jl_host` and `jl_slot` (dev/albumart, not merged), and reads `type` only when it is a string.

**SimPlaylist (2026-11-15)** reads all four keys in `initWithParameters:` (`Core/PanelHostParams`), the only component that reads a `jl_` key. `jl_host=shell` makes it transparent (§4.2) and makes its columns fill the width for display only. `jl_chrome`: `none` hides its column header, `minimal` keeps it without the accent tint, `full` (or none given) is as its settings make it. `jl_slot` and `jl_bind` are parsed and act on nothing yet; it follows the active playlist. Details: `extensions/foo_jl_simplaylist_mac/docs/SHELL_HOSTING.md`.

**What the shell sends, measured (2026-11-14, SimPlaylist's sandbox panels run):** the shell's tabs mode instantiates its pages with `jl_host=shell` and `jl_slot=page`. The SimPlaylist page read `jl_chrome` and `jl_bind` as their defaults (`full`, `active`). Window mode sends `page` too (v1 table above).

### 4.2 Backgrounds

- In the shell, the component's own background must be able to be **transparent** so the shell's content background (palette) or glass shows through. Use `fb2k_ui::configureScrollViewForGlass(scrollView, YES)` and don't fill the root view when `jl_host=shell` or when the theme flag `transparent_bg` is set.
- Never put glass *inside* a content component (KB 13: no glass-on-glass, glass is navigation only). The shell owns glass.
- A component's own blur (a glass background option of its own) belongs only outside the shell. **SimPlaylist (2026-11-15):** with `jl_host=shell` the list and scroll view draw no background and its Glass background option adds no blur; the blur stays for classic layouts. Its column header still keeps a translucent fill with its Tinted header accent (accent at 0.15) or with the system's Reduce transparency on (its classic colour at 0.8), through `fb2k_ui::headerBackgroundColorForGlass`.

- **Audit (2026-11-04):** waveform-seekbar draws opaque black inside the glass transport capsule and keeps its time ruler at 40 pt, squeezing the waveform. It already has a glass mode (`glassBackground`): switch it on for `jl_slot=transport` and drop the ruler there. **Built (f0cc99a8, dev/waveform-seekbar, not merged):** transparent in every shell slot (G1), and `bar`, which replaced `transport`, drops the ruler, the level gutter and the margins.

### 4.3 Window assumptions

- Use `self.view.window` only for sheets/panels/first responder. Never `NSApp.mainWindow`/`keyWindow`.
- **Audit**: no component references `mainWindow`/`keyWindow`. plorg uses `self.view.window` for sheets only ✅.
- **Audit, SimPlaylist (2026-11-15):** `mainWindow` appears nowhere in its sources; `keyWindow` only in `OpenPathProbe.mm`, its measurement probe, which is compiled out of normal builds.
- **The Compact titlebar (JL Shell P13c, a9214a80 and bc9b8525 on dev/shell, not merged; window mode only).** The shell hides foobar2000's toolbar and its panels reach the window top. What changes for a hosted component is where it sits, not what it is told:
  - **Never under the titlebar strip.** With columns as the top row, every top-row column shows its 36 pt header even with one page, so a page or side element starts 44 pt below the window top with a top safe-area inset of 0. Under "Waveform on top" the top band gains a strip for the window buttons, and its slots sit below the strip at their Full-bleed size, inset 0.
  - **Pages pin to bounds.** In window mode, in every titlebar, the pages' header and page area pin to the pages view's bounds, not its safe area; the shell keeps the columns clear of the titlebar itself. Slots still pin hosted views to their own safe area, which is 0 there. Tabs mode keeps the safe area.
  - **Corners stay the shell's.** The window buttons sit over the first column's header, which keeps room for them; the shell's Output device and DSP preset button sits in the last column's header (its own accessory moves 36 pt left) or in the band's strip. No hosted view gets an inset or a reserve. The panels' rounded corners cut into a hosted view's corners as in every titlebar.
  - **Moves at any time.** A titlebar change, or foobar2000's View menu showing its toolbar again (Compact then acts as Full-bleed), moves and resizes hosted views, with no notice other than the new frame (§1, §2).
  - **No window dragging from components.** The shell drags the window from its own empty space (the gaps, the top-row headers, the band's strip) with `performWindowDragWithEvent:`. A component must not rely on `mouseDownCanMoveWindow` or on a titlebar above it: under Compact there is none, and a hosted view at the top edge keeps its clicks.

## 5. Colour through roles, not literals

The shell will provide a `jl_theme_provider` service (design doc §5). Since P13 its planned colour source is `ArtPalette.h`: one pure unit, copied under its own namespace into each component that uses it (Album Art, SimPlaylist, and the shell when it builds the provider), whose sRGB roles the provider will convert to Display P3. Album Art's Hero and SimPlaylist's album colours take their colours from it directly: art colours as content, not roles. To be themeable for free:

- Take colours from `shared/UIStyles.h` (`fb2k_ui::backgroundColor()`, `textColor()`, `secondaryTextColor()`, `selectedBackgroundColor()`, `separatorColor()` …). These functions will consult the theme provider first and fall back to system colours.
- Component-specific palettes (waveform, spectrum, vectorscope) keep their own settings but offer a **"Follow theme"** choice that maps their roles to the palette (`accent`, `text_secondary`, `background`).
- Colour values are Display P3 (`shared/ThemeColor.h`, PR #55).
- React to changes: re-read colours on the theme callback **and** in `viewDidChangeEffectiveAppearance`.
- **Audit (literal colour usage)**:

| Component | Through UIStyles | Literals | Notes |
|---|---|---|---|
| simplaylist | yes (2026-11-15) | decorator, debug, drag image, placeholder, prefs (below) | 12 sites moved to roles in phase 5 |
| queue-manager, tidal, cloud-streamer | yes | — | ready |
| spectrum, vectorscope | partial | sRGB (→ P3 in PR #55) | add "Follow theme" |
| waveform-seekbar | no | 10× `colorWithRed` | PR #49 themes → map to roles |
| scrobble | no | 11× `colorWithWhite`, accent | widget restyle needed |
| biography | no | 8× `colorWithWhite` | |
| albumart, plorg, playback-controls | no | system semantic colours | mostly fine, adopt UIStyles |

**SimPlaylist's remaining literals (2026-11-15), and why they stay:**
- Decorator colours (`colorFromRGBA`): chosen by the provider under the decorator ABI and drawn as sRGB; reading them as a role or as P3 would change every badge.
- Debug text (`systemRedColor`, `systemOrangeColor`): diagnostics drawn only with debug rendering on.
- The drag image (white at 0.3 and 0.7, white text): floats over any app, so it keeps its own contrast.
- The album art placeholder (greys 0.2 and 0.5): one image made once for the process and handed to every panel; a role would need it made again per theme.
- Preferences: the host's preferences window, not panel content.

**Notes for the theme owner (2026-11-15):**
- `dropIndicatorColor()` is now `systemBlueColor`, the colour SimPlaylist's drop band always drew (it was the accent, with no caller).
- `blendColors` works in sRGB, so it would clip a P3 accent.
- `isDarkMode()` reads `NSApp`'s appearance, not the view's. SimPlaylist's reference shots in light appearance set it on the window only, so with the system in dark their header top highlight takes the dark value; a shell that forces an appearance on a subtree gets the same.
- The tinted header reads `controlAccentColor` directly, twice (`headerBackgroundColor`, `headerBackgroundColorForGlass`), not through `accentColor()`.
- SimPlaylist's title and subgroup text attribute dictionaries are static, built once for the process. They hold dynamic system colours, so they are correct today, but they need a rebuild, per view, when a palette lands.
- `nowPlayingBackgroundColor()` (yellow at 0.15) has no palette role; accent at 0.15 is the natural mapping. It must never be cached in a static: a derived colour takes the appearance current when it is made.

## 6. Multiple instances, any order

The shell may instantiate a component that is *also* in a user's old layout, or two instances (e.g. albumart in Now Playing page and in the sidebar).

- No singletons holding views or controllers. Registries of controllers use weak storage (SimPlaylist `NSHashTable weakObjectsHashTable`, albumart `std::vector<__weak …>`) ✅.
- Per-instance settings come from params; global settings from `fb2k::configStore`.

- **Created at any time.** A slot can be instantiated mid-playback (pages, edit mode, layout switches): read current state on creation — `playback_control::get()->get_now_playing()`, play/pause state — not only from callbacks. **Audit (2026-11-04):** biography ✗ (shows "No track playing" when created mid-track).
- **Created late, torn down, created again (JL Shell P12).** A drawer tab is created on its first show, not with the shell, and a change to the drawer's tabs or to its side's element tears it down and creates it again on its next show; a Preferences choice of the sidebar or Playlist page element rebuilds that region. Each instance reads current state on creation (above) and releases what it holds when its view leaves the window.
- **One of each in the drawers.** The shell never shows an element twice through its drawers: a tab already shown as a side's element, a page or a sidebar tab is left out, compared by the element's GUID. The reason: Cloud Streamer's search runs through one shared service (`CloudSearchService`).
- **Never two live Playback Controls (JL Shell P13b).** Playback Controls sends its playback callbacks only to `s_activeController`, the last instance to appear, so a second live instance would go stale. When the controls move between the bar and a column footer, the shell tears the old instance down, out of the window, before it creates the new one. Until Playback Controls has a weak multi-instance registry (design note §14, Hero with playback controls), every host must keep to one.
- **Settings per kind of host, not per instance (Album Art, P13).** Album Art's view choice is stored as `view.layout` or `view.shell.<slot>`: its instance GUID is made fresh each time a panel is created, so two layout panels, or two panels in one kind of shell slot, share one choice. `view=` in the layout fixes a single panel, and `type=` without it fixes it as Classic.

## 7. Models stay pure

Shell-native views (library grid, now-playing hero) should reuse component logic, not copy it. Keep following `docs/testable-core-pattern.md`: anything a second UI could want (grouping, formatting, queue planning, scrobble state) lives in `src/Core/`, SDK-free, unit-tested. Expose it to other components only via a header-only service (pattern: `shared/jl_decorator_api.h`), never by linking another component's sources.

---

## Checklist (per component)

- [ ] §1 root view flexible, no required size constraints in shell
- [ ] §2 no per-frame rebuilds during live resize
- [ ] §3 animation stops when hidden / occluded / windowless, and never starts for a view created hidden; a visualiser keeps its stream while in a window
- [ ] §4 ignores unknown params; honours `jl_host`/`jl_slot` (G1-G5), with an unknown slot such as `drawer` as a generic shell slot; transparent background possible
- [ ] §5 colours via UIStyles roles or "Follow theme"
- [ ] §6 multi-instance safe
- [ ] §7 reusable logic in `src/Core/`
