# Shell Readiness — the hosting contract for JL components

**Revision:** 0.3 (draft)
**Last Updated:** 2026-11-28 (slot contract v1 from the JL Shell 0.2.0 preview, P11; SimPlaylist audit 2026-11-15)
**Design context:** `docs/design/2026-10-30-jl-shell.md`

Every JL UI element must work in two hosts: the foobar2000 layout editor **and** the JL Shell, which instantiates components itself and owns all geometry. A component that follows this contract looks and behaves right in both. None of these rules change behaviour in the Default UI; they remove assumptions.

---

## 1. Sizing: fill, never push

Already mandatory (KB 10). Restated because the shell depends on it:

- `intrinsicContentSize` returns `NSViewNoIntrinsicMetric` on both axes.
- Hugging and compression resistance = 1 on both axes for the root view (`JL_MAKE_VIEW_FLEXIBLE`).
- No `NSLayoutPriorityRequired` constraints on the root view's size. User-toggled locks (waveform pattern) are allowed but must be ignored when `jl_host=shell` — the shell owns geometry.
- A component may *declare* a sensible minimum via a params-independent class method in the future (`+jl_minimumSize`); until then the shell's slot minimums apply.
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
- **Audit**: spectrum ✅ (hide + occlusion), vectorscope ✅, waveform-seekbar ✅ (position timer guard). Others have no continuous animation (short fades/debounces only). New visualisers (spectrogram PR #45) must follow the spectrum pattern.
- **Audit, the stream (2026-11-28):**
  - *Spectrum* (7eb0461e on dev/spectrum, not merged): `viewDidDisappear` stops the timer and resets the analyser, keeping the stream. Entering a window makes the stream, hidden or not, and starts the timer only when visible; leaving the window stops the timer and releases the stream; `viewDidUnhide` starts the timer if no appearance callback did. Before, every hide released the stream and every show made a new one. Console: `[Spectrum] stream ready after N ms`, once per new stream. Its own full-screen window makes a new controller and stream, so it still waits about one output buffer when opened during playback (by design, 93c21cb8).
  - *Vectorscope*: the same fix, ported (f1d17693 on dev/vectorscope), not merged and not installed. Until then every show waits about 3.4 s.
- **Audit, SimPlaylist (2026-11-15):** two repeating timers, neither drawing. The knob watch (per panel, 0.1 s) runs only while an answer waits for a held scroller knob, and stops itself once nothing waits. The playing-playlist guard (one per process, 2 s, tolerance 0.5) runs from `on_init` to `on_quit`. All other delayed work is one-shot, armed by an event: debounces, the drag-promise retraction, the orphan sweep, and the background layout builder's paced looks, which end with its one pass. No display link, no animation.

## 4. Know the host, adapt the chrome

### 4.1 Host parameters

The shell passes extra keys in the `instantiate` params dictionary. Components must keep ignoring unknown keys, and *may* react to these:

| Key | Values | Meaning |
|---|---|---|
| `jl_host` | `shell` | Hosted by JL Shell; absent = layout editor |
| `jl_slot` | `bar`, `top`, `pane`, `page`, `sidebar`, `inspector` | Where it sits; lets a component pick a compact presentation (v1, below) |
| `jl_chrome` | `none`, `minimal` | Hide own headers/borders/status bars the shell already provides. JL Shell 0.2.0 doesn't send it |
| `jl_bind` | `active`, `role:browser`, `role:nowplaying`, `guid:{…}` | Playlist views only: which playlist to show (see `docs/design/2026-10-30-sources-search-playlists.md` §10). JL Shell 0.2.0 doesn't send it |

**Slot contract v1 (JL Shell 0.2.0 preview, P11; dev/shell, not merged).** The shell creates every hosted component with exactly two keys, both strings: `jl_host` = `shell` and `jl_slot` (`JLShellSlot.mm`):

| `jl_slot` | Sent for |
|---|---|
| `bar` | every part of the bottom bar: Playback Controls and Waveform under "Player bar at the bottom" and "From the layout line", Playback Controls under "Waveform on top", and tabs mode's bar |
| `top` | everything in the top band: the waveform under "Waveform on top" |
| `pane` | each visualisation in the visualisation pane |
| `page` | each page |
| `sidebar` | the sidebar element |
| `inspector` | the inspector element |

The prototype's `transport` (its bar) is gone, with no alias. This table's earlier `main` was never sent: pages have always got `page`.

**Reading them.** Spectrum, Waveform Seekbar and Playback Controls each have an SDK-free `src/Core/ShellHostParams.h`, after SimPlaylist's `Core/PanelHostParams.h`: `parse()` on a `std::map`, and `fromParameters()` on the `NSDictionary` under `#ifdef __OBJC__`.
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
- **G2, no forced size.** No Required (1000) minimum or fixed-size constraints on its root view; stored size locks ignored; menu items that write global size or lock settings hidden.
- **G3, overrides stay local.** Host overrides, the ignored colour pin included, live in ivars that a settings reload never writes, and are never saved. The parsed slot is held from init, before `loadView`, so the first `updateColorMode` and `updateGlassBackground` already see it.
- **G4, pause and resume.** It pauses while hidden (§3) and keeps what it needs to move within one frame when shown again: Spectrum and Vectorscope keep their visualisation stream while the view is in a window.
- **G5, classic unchanged.** Without `jl_host` it behaves as before, except for fixes that apply everywhere: Spectrum's stream lifetime, and Waveform's stretched live-resize drawing and owner-keyed decode-ahead reserve (f0cc99a8 applies both to every Waveform, not only in the shell).

G1 to G4 apply in every shell slot. Per component (P11 builds, none merged; Vectorscope not ported yet):

| | Classic | `bar` | `top` | `pane`, `page`, `sidebar`, `inspector`, other |
|---|---|---|---|---|
| Playback Controls (552a3154) | unchanged | stacked: the track name on a row of its own, the controls below, a 52 pt group tied to the slot at 999 | stacked | classic layout (draws no background) |
| Waveform Seekbar (f0cc99a8) | unchanged | compact: ruler, level gutter and margins off; the waveform fills the height; the scroll wheel goes to the host | large: ruler forced on (its height threshold still applies); gutter, margins and wheel zoom follow settings | ruler, gutter, margins and zoom follow settings |
| Spectrum (191131b6) | unchanged | G1, G2 | G1, G2 | G1, G2 |
| Vectorscope | unchanged | its classic look, opaque | its classic look | its classic look |

**Audit (2026-10-30, corrected 2026-11-15)**: album art, biography and playback controls read the params dictionary (`initWithParameters:`), each for its own keys only (album art `type`, `square` and `zoomable`; biography `mode`; playback controls `instance_id`). Scrobble has `initWithParameters:` but reads no key. Plorg, queue manager, TIDAL, cloud streamer, waveform seekbar, spectrum and vectorscope create their controller with plain `init` and ignore it. Each needs an `initWithParameters:` path before shell params can reach it. **Update (2026-11-28):** on their dev branches (not merged) Spectrum and Waveform Seekbar gained `initWithParameters:` (their `-init` stays classic), and Playback Controls also reads `jl_host` and `jl_slot`.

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

## 5. Colour through roles, not literals

The shell will provide a `jl_theme_provider` service (design doc §5). To be themeable for free:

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

## 7. Models stay pure

Shell-native views (library grid, now-playing hero) should reuse component logic, not copy it. Keep following `docs/testable-core-pattern.md`: anything a second UI could want (grouping, formatting, queue planning, scrobble state) lives in `src/Core/`, SDK-free, unit-tested. Expose it to other components only via a header-only service (pattern: `shared/jl_decorator_api.h`), never by linking another component's sources.

---

## Checklist (per component)

- [ ] §1 root view flexible, no required size constraints in shell
- [ ] §2 no per-frame rebuilds during live resize
- [ ] §3 animation stops when hidden / occluded / windowless; a visualiser keeps its stream while in a window
- [ ] §4 ignores unknown params; honours `jl_host`/`jl_slot` (G1-G5); transparent background possible
- [ ] §5 colours via UIStyles roles or "Follow theme"
- [ ] §6 multi-instance safe
- [ ] §7 reusable logic in `src/Core/`
