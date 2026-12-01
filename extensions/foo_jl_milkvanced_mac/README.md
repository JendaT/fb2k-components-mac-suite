# foo_jl_milkvanced

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Changelog](CHANGELOG.md)**

---

MilkDrop visualizer for foobar2000 macOS, rendering presets with libprojectM 4.1.8. Early work in progress: this version only loads the bundled library and logs `[MilkVanced] projectM <version>` to the console at startup.

## Visualizer window

View → "Visualizer Window" (or ⇧⌥⌘V in ShellVanced) opens or closes a standalone "Visualizer" window. It can go full screen (Esc leaves full screen, ⌘W closes) and reopens where it was last placed. While it is open it is the only view that renders: panels show "Visualizer is open in its own window" with "Bring Back", which closes it. Panels show an "Open in Window" button at the bottom right while the pointer is over them.

## Requirements

- foobar2000 v2.x for macOS
- macOS 12.0 or later

## Building

Needs CMake (`brew install cmake`). The first build downloads the projectM 4.1.8 release tarball from GitHub and builds it into `third_party/install` (host architecture only); later builds are offline.

```bash
./Scripts/build.sh --regenerate --install
```

The component bundles `libprojectM-4.dylib` in `Contents/Frameworks`.

## License

MilkVanced is MIT licensed. libprojectM is LGPL 2.1; its licence ships as `Resources/projectM-LICENSE.txt`.
