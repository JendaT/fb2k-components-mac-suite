# foo_jl_simplaylist

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Features & Documentation](../../docs/simplaylist.md)** | **[Changelog](CHANGELOG.md)**

---

A streamlined playlist view with album grouping and cover art display.

Experimental: **Album colors** tints each album group with a color from its cover: evenly across the album in List and Rows, with the cover's own colors glowing around it, and strongest at the top in Grid (off by default; Preferences › Display › SimPlaylist › Appearance, or the Display Style menu). It needs album art shown, and turning it on reloads the covers once.

## Building from Source

### Requirements

- macOS 12.0 (Monterey) or later
- Xcode 15 or later
- foobar2000 SDK 2026-10-01 (at the repository root, see the [main README](../../README.md#building-from-source))
- Ruby (for project generation)

### Build Steps

1. **Build the SDK libraries** once, as described in [Building from Source](../../README.md#building-from-source) in the main README.

2. **Build and install** (generates the Xcode project on the first run):
   ```bash
   ./Scripts/build.sh --install
   ```

3. Restart foobar2000.

## Project Structure

```
foo_jl_simplaylist_mac/
├── src/
│   ├── Core/           # Logic, mostly SDK-free and unit-tested: layout model, grouping,
│   │                   # display styles, settings and their rules, config and art stores
│   ├── UI/             # SimPlaylistView and its styles, Controller, menus, Preferences,
│   │                   # welcome sheet, Try JL Shell card, status pill
│   ├── Integration/    # SDK registration, callbacks, background services, the open-path probe
│   ├── fb2k_sdk.h
│   └── Prefix.pch
├── Tests/              # Unit tests: each *Tests.mm / *Tests.cpp is one binary
├── Resources/
│   └── Info.plist
├── Scripts/
│   ├── build.sh        # Build (runs the tests first); --install copies it to foobar2000
│   ├── install.sh
│   ├── run_tests.sh    # The unit tests alone
│   ├── generate_xcode_project.rb
│   └── build_probe.sh, probe_sandbox.sh, measure_open_path.sh, probe_report.py, ...
│                       # Probe tooling: a build with the probe compiled in, run in a
│                       # sandboxed copy of a profile (docs/OPEN_PATH_PROBE.md)
├── docs/               # Developer notes: display styles, art loading and store, shell
│                       # hosting, status line, the probe, the v2 plan and DEVLOG
├── CHANGELOG.md
└── README.md
```

## Development

### Tests

```bash
./Scripts/run_tests.sh
```

`build.sh` runs them first and stops if any suite fails.

### Probe Build

```bash
./Scripts/build_probe.sh
```

A Release build with the open-path probe compiled in, written to `build/probe/`. It belongs in a sandboxed profile only and has no `--install`; see `docs/OPEN_PATH_PROBE.md`. The normal build has no probe code.

### Debug Build

```bash
./Scripts/build.sh --debug
```

### Clean Build

```bash
./Scripts/build.sh --clean
```

### Regenerate Project

```bash
ruby Scripts/generate_xcode_project.rb
```

## License

MIT License
