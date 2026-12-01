# foo_jl_milkvanced

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Changelog](CHANGELOG.md)**

---

MilkDrop visualizer for foobar2000 macOS. It renders MilkDrop presets with the bundled libprojectM 4.1.8, driven by the music that is playing.

## Presets

MilkVanced ships without presets. A good collection:

1. Open https://github.com/projectM-visualizer/presets-cream-of-the-crop and choose Code → Download ZIP.
2. Unzip it into the preset folder, keeping the subfolders.

The default folder is `~/Library/foobar2000-v2/milkvanced-presets/` (created on first use). Change it in Preferences → MilkVanced, which also sets auto-advance (5-300 s) and shuffle.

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

Modified libprojectM file (LGPL 2.1 §2): `src/libprojectM/ProjectM.cpp` — `RenderFrame` draws its final image into the framebuffer bound by the caller instead of framebuffer 0, so it can render into a `CAOpenGLLayer`. The change is `patches/projectm-4.1.8-target-framebuffer.patch`.
