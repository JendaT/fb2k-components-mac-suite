# foo_jl_milkvanced

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Changelog](CHANGELOG.md)**

---

MilkDrop visualizer for foobar2000 macOS. It renders MilkDrop presets with the bundled libprojectM 4.1.8, driven by the music that is playing.

## Presets

MilkVanced ships without presets. A good collection:

1. Open https://github.com/projectM-visualizer/presets-cream-of-the-crop and choose Code → Download ZIP.
2. Unzip it into the preset folder, keeping the subfolders.
3. Many presets (about 1 in 5 in that pack) draw with image textures and show black or very dark without them. Download https://github.com/projectM-visualizer/presets-milkdrop-texture-pack the same way and put its `textures` folder inside the preset folder (any subfolder works; it is searched recursively). It covers about 80% of them; the rest use textures from individual authors that aren't in any common pack. Presets whose textures are still missing are skipped automatically (the console says how many); add the images and restart to bring them back.

The default folder is `~/Library/foobar2000-v2/milkvanced-presets/` (created on first use). Change it in Preferences → MilkVanced, which also sets auto-advance (5-300 s), its random extra, shuffle, beat changes and blend length.

With "Keep to similar presets" on (default), changes stay within the current preset's folder (its style in packs sorted like cream-of-the-crop) until all of it has been shown, then move to a sibling folder in the same category before another one.

Experimental: set "Similar by" to "Preset settings" to instead pick, at random, one of the 5 unshown presets whose base settings (motion, echo, colours, wave style, custom shapes/waves, shaders) are closest to the current one; folders are used until those settings have been read in the background.

Presets already shown are remembered across restarts (`~/Library/foobar2000-v2/milkvanced-shown.bin`), so similar and shuffle changes keep going through unseen ones until the whole pack has been shown; changing the preset folder starts fresh.

## Transitions

- **Timing**: like MilkDrop 2, a change is due after the auto-advance interval (default 16 s) plus a random extra of up to 10 s, drawn again for each preset (0-30 s in Preferences).
- **Beat changes**: on by default. Auto-advance decides when a change is due; the first strong beat after that starts the blend, and if none comes it changes 5 seconds later anyway (like MilkDrop).
- **Blending**: every automatic change blends over the blend length (default 5 s, 1-10 s), using soft blend, warp or zoom-blur transitions only. MilkDrop used 2.7 s; set Blend there for its feel. Changes from → ← R blend over 1.7 s (MilkDrop's user blend).
- **Handover**: when rendering moves to another view (window closed, "Show Here"), it continues from the preset that was showing.

## Where it shows

- **Panel**: the "MilkVanced" layout element.
- **ShellVanced**: ⌥⌘V opens the Visualizer page.
- **Window**: ⇧⌥⌘V in ShellVanced or View → "Visualizer Window" opens a standalone window. It can go full screen (Esc leaves full screen, ⌘W closes) and reopens where it was last placed.

Only one copy renders at a time: the window while it is open, otherwise the most recently shown panel or page. The others show a message with a button to bring rendering there. Panels show "Open in Window" at the bottom right while the pointer is over them.

## Keys

When the visualizer has focus (click it to focus):

| Key | Action |
|-----|--------|
| → | Next preset |
| ← | Previous preset |
| R | Random preset |
| L | Lock or unlock the current preset |

## Rendering

- Rendering stops while the visualizer is hidden, minimised or covered.
- On pause or stop the visuals settle for about 3 seconds, then freeze dimmed.

## Requirements

- foobar2000 v2.x for macOS
- macOS 12.0 or later

## Building

Needs CMake (`brew install cmake`). `Scripts/build_projectm.sh` (run by the build) downloads the projectM 4.1.8 release tarball once and builds it into `third_party/install` for the host architecture; later builds are offline. Patches in `patches/` are applied to the unpacked sources before building; changing them triggers a rebuild.

```bash
./Scripts/build.sh --regenerate --install
```

The component bundles `libprojectM-4.dylib` in `Contents/Frameworks`.

## License

MilkVanced is MIT licensed. libprojectM is LGPL 2.1; its licence ships as `Resources/projectM-LICENSE.txt`.

Modified libprojectM files (LGPL 2.1 §2): `src/libprojectM/ProjectM.cpp` — `RenderFrame` draws its final image into the framebuffer bound by the caller instead of framebuffer 0, so it can render into a `CAOpenGLLayer`. The change is `patches/projectm-4.1.8-target-framebuffer.patch`. `src/libprojectM/Renderer/TransitionShaderManager.cpp` — only the SimpleBlend, Warp and ZoomBlur transition shaders are compiled and offered (`patches/projectm-4.1.8-soft-transitions.patch`).
