# foo_jl_simplaylist

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Features & Documentation](../../docs/simplaylist.md)** | **[Changelog](CHANGELOG.md)**

---

A streamlined playlist view with album grouping and cover art display.

Experimental: **Album colors** tints each album group with a color from its cover, strongest at the group's top (off by default; Preferences › Display Style › Panel, or the Display Style menu). It needs album art shown, and turning it on reloads the covers once.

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
│   ├── Core/           # Configuration helpers
│   ├── UI/             # SimPlaylistView, Controller, Preferences
│   ├── Integration/    # SDK registration, callbacks
│   ├── fb2k_sdk.h
│   └── Prefix.pch
├── Resources/
│   └── Info.plist
├── Scripts/
│   ├── generate_xcode_project.rb
│   ├── build.sh
│   └── install.sh
├── CHANGELOG.md
└── README.md
```

## Development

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
