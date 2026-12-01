# MilkDrop visualizer ("MilkVanced") — design

## Intent
The user wants Winamp's MilkDrop visuals (swirling, beat-reactive presets) in the Spotify-like
foobar2000 macOS setup, as foobar2000 on Windows has through a third-party plugin. For watching while
a set plays: first as its own page in the main area with its own shortcut, then in a separate window
that can sit on another display while the main window is used to browse albums.

## Goals
- Real MilkDrop presets (`.milk`), reacting to what foobar2000 is playing, in real time.
- **Phase 1:** a panel provided by a new component, shown as a ShellVanced page (separate from Now
  Playing) opened by its own keyboard shortcut; Back/Forward work like other pages. The same panel
  can also be placed directly in a layout.
- **Phase 2:** a standalone visualizer window, opened by a menu item + shortcut, that can be moved to
  another display and made full screen, while the main window stays fully usable.
- Basic preset control: next / previous / random preset, auto-advance on a timer, and lock the
  current preset.

## Non-goals
- No MilkDrop preset editor, no preset browser UI beyond next/prev/random/lock (a name overlay is fine).
- Not part of the Now Playing page (that stays cover art).
- No Windows-plugin compatibility; no shipping of preset packs inside the component.

## Anti-goals
- Stuttering playback or a hot laptop because the visualizer renders when nobody can see it:
  rendering stops when the panel/window is hidden, minimised, occluded or the app is in the background
  without the window visible.
- Two copies rendering at once (page and window) — only one renderer is active at a time.
- Breaking the existing pages, the bar, or the user's layout file.

## Constraints
- Suite rules (repo CLAUDE.md): new component via `./Scripts/new-component.sh`, build only via the
  component's `./Scripts/build.sh`, changelogs in the extension and root, fast-forward-only git.
- Audio comes from the foobar2000 SDK's visualisation stream (`SDK-2025-03-07/foobar2000/SDK/vis.h`,
  `visualisation_manager::get()->create_stream(...)`, `visualisation_stream_v3`), not by decoding files.
- projectM is LGPL-2.1-or-later: link it as a dynamic library bundled inside the component (no static
  linking), keep its licence text in the component, don't modify it (or publish changes if we must).
- Presets are community files with mixed licences: the component reads them from a user folder; the
  docs say where to get a pack (e.g. projectM's preset collections). With no presets installed the
  panel shows a short note on where to put them (projectM's built-in idle preset may run meanwhile).
- No network access from the component.

## Approaches
1. **projectM (libprojectM 4.x) — chosen by the user.** The open-source MilkDrop engine; renders
   real `.milk` presets with OpenGL. Trade-off: OpenGL is deprecated on macOS (still works), and it
   is the suite's first bundled third-party library.
2. Own Metal visualizer. Modern graphics, no outside library, but no MilkDrop preset compatibility —
   "MilkDrop-like", a much larger job. Rejected: the user wants actual MilkDrop.
3. Port/wrap the Windows plugin. Not possible (DirectX / Windows-only).

## Decided
- **New component** `foo_jl_milkvanced_mac` (display name "MilkVanced"; name is my call, can change),
  created with `./Scripts/new-component.sh milkvanced "MilkVanced"`.
- **Engine:** libprojectM 4.x (latest stable release, version pinned), built from source with CMake
  as a `.dylib` and bundled in the component; rendered in an OpenGL 3.3 core-profile view
  (`NSOpenGLView` or a CAOpenGLLayer-backed view — builder's choice), driven by a display link.
- **Audio feed:** a `visualisation_stream_v3` created by the component; each frame it reads the latest
  PCM chunk around the current playback time and passes it to projectM
  (`projectm_pcm_add_float`). Paused/stopped → silence (presets idle, not frozen garbage).
- **Panel:** registered as a foobar2000 UI element (same mechanism AlbumViewVanced uses, see
  `extensions/foo_jl_albumviewvanced_mac/src/Integration/Main.mm`), with its own GUID.
- **ShellVanced page:** new `DestKind::Visualizer` appended to the persisted enum (after `NowPlaying`);
  ShellVanced hosts the MilkVanced UI element via `SVInstantiateElement` like it hosts AlbumViewVanced
  (`albumsHostView`, `ShellVancedController.mm`); placeholder "Install MilkVanced to use this section"
  when the component is missing. Title "Visualizer". Not restored at launch (like Now Playing).
  Opening it while Now Playing full screen is on simply leaves full screen first (existing rule:
  leaving the Now Playing page exits focus mode).
- **Page shortcut:** ⌥⌘V in ShellVanced's key handling, toggling like the Now Playing button
  (open; if already current, go Back / Albums). Builder confirms it doesn't clash with foobar2000 menus.
- **Preset control (my call):** in the panel/window, → / ← next/previous preset, R random, L lock;
  auto-advance every 20 s with projectM's soft cut (blend), hard cuts on strong beats off by default;
  current preset name fades in for ~2 s on change. Settings persisted with the component's config:
  preset folder, auto-advance seconds, shuffle on/off, last preset.
- **Preset folder (my call):** default `~/Library/foobar2000-v2/milkvanced-presets/` (created if
  missing), changeable in the component's preferences page.
- **Phase 2 window:** a standalone `NSWindow` ("Visualizer"), resizable, full-screen capable
  (`NSWindowCollectionBehaviorFullScreenPrimary`), remembers its frame and display. Opened from a
  main-menu item (View menu, "Visualizer Window") with shortcut ⇧⌥⌘V, and from a button in the page
  ("Open in Window"). While the window is open the page shows "Visualizer is open in its own window"
  with a "Bring Back" button; closing the window resumes the page if it is current. Esc in the window
  leaves its full screen; ⌘W closes it.
- **Rendering stops** when the view has no window, is hidden, its window is miniaturised or fully
  occluded (`NSWindowOcclusionState`), or a second renderer takes over.

## Settled after the builder check (my calls unless marked)
- **Audience (user's decision):** personal use, not released; anyone else builds it for their own
  architecture. The build compiles libprojectM for the host architecture only, signs ad hoc, and
  `package.sh` / `release_component.sh` are not extended for embedded dylibs. The dylib still gets a
  correct `@loader_path`/rpath install name so foobar2000 loads it from inside the component bundle —
  prove this first with a minimal spike (component that links the dylib and logs projectM's version).
- **Shortcut for the window:** the View-menu item is required; ⇧⌥⌘V is best-effort through the menu.
  If `mainmenu_commands` can't carry a key equivalent, ShellVanced handles ⇧⌥⌘V in its existing key
  handler and posts `fb2k.toggleVisualizerWindow` (no userInfo), which MilkVanced observes — the same
  cross-component notification pattern as `fb2k.toggleNowPlayingView`. ⌥⌘V (page) lives in ShellVanced.
- **Who owns "one renderer":** MilkVanced alone, as a singleton coordinator; ShellVanced only knows
  the element GUID and the notifications. The most recently shown visible view (page, layout panel or
  window) renders; every other instance shows "Visualizer is showing elsewhere" with a "Show Here"
  button. One projectM instance + GL context per view is fine; only the active one draws.
- **Paused / stopped with the view visible:** keep rendering for ~3 s so the visuals settle, then
  freeze on the last frame (dimmed slightly) and stop the display link; resume on playback.
- **Presets:** phase 1 counts as done only when it runs a real pack. Nothing from preset packs is
  committed to the repo; docs give the download step and folder. With no presets: the note, and
  projectM's idle preset if available.
- **Preset keys:** → ← R L act when the visualizer view is first responder; it takes focus on click
  and when its page opens (so they don't fight ShellVanced's or playlists' arrow keys).

## Left to the builder
- NSOpenGLView vs CAOpenGLLayer; display-link API; exact frame pacing and texture size (render at
  backing scale, optionally capped for performance on 4K+ / ProMotion displays).
- How libprojectM is fetched and built (git submodule / pinned tarball + CMake step in the
  component's build script), as long as `./Scripts/build.sh` stays the single build entry point and
  works offline after the first fetch.
- Whether phase 1 and phase 2 are one plan or two; phase 1 must be usable on its own.
- Mesh size / FPS defaults, beat sensitivity.
- How the main-menu command is registered on macOS (`mainmenu_commands`; not yet used elsewhere in
  the suite — check how key equivalents work for menu items in foobar2000 for macOS).
