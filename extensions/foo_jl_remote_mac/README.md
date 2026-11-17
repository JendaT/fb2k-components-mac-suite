# foo_jl_remote

> Part of [foobar2000 macOS Components Suite](../../README.md)

**[Features & Documentation](../../docs/remote.md)**

---

Control foobar2000 for macOS from a phone's browser on the local network. The component runs a small HTTP server (Network.framework) that serves one bundled web page and a JSON API: playback, volume in dB, playlists with Playlist Organizer folders, and the playing playlist. Phones pair by scanning a QR code in the preferences.

Contributed by [Scannou](https://github.com/Scannou).

## Requirements

- foobar2000 for Mac 2.x
- macOS 12.0+ (Monterey or later)
- Xcode 12+ with Command Line Tools (for building from source)
- Ruby (for project generation)

## Quick Start

### Build and Install

```bash
# From this directory
./Scripts/build.sh --install            # Run tests, build Release and install
./Scripts/build.sh --clean --install    # Clean rebuild and install
./Scripts/build.sh --regenerate --install  # After adding/removing source files

# Restart foobar2000, then turn it on in Preferences > Tools > LAN Remote
```

### From Binary

1. Download `foo_jl_remote.fb2k-component` from Releases
2. Create folder: `~/Library/foobar2000-v2/user-components/foo_jl_remote/`
3. Copy `foo_jl_remote.component` into that folder
4. Restart foobar2000

## Build Scripts

All scripts are located in the `Scripts/` directory and share `shared/scripts/lib.sh`.

| Script | Purpose |
|--------|---------|
| `build.sh` | Run tests, then build (`--debug`, `--release`, `--clean`, `--regenerate`, `--install`) |
| `run_tests.sh` | Compile and run the Core unit tests standalone |
| `install.sh` | Install a pre-built component |
| `clean.sh` | Remove build artifacts |
| `generate_xcode_project.rb` | Generate the Xcode project from `src/`; bundles `Resources/web` as a folder |

Never call `xcodebuild` directly; `build.sh` keeps output in the local `build/` directory so `install.sh` copies the binary you just built.

## Usage

Turn it on in **Preferences > Tools > LAN Remote**, then scan the QR code with the phone. See [docs/remote.md](../../docs/remote.md) for setup, the page, security and the API.

## Project Structure

```
foo_jl_remote_mac/
├── src/
│   ├── Core/
│   │   ├── HttpRequest.h/cpp        # HTTP/1.1 request parsing and responses (pure C++)
│   │   ├── NetworkPolicy.h/cpp      # Local-address and Host checks (pure C++)
│   │   ├── RemoteApi.h/cpp          # Routing, pairing check, argument parsing, item keys (pure C++)
│   │   └── RemoteConfig.h           # Config keys, defaults, configStore accessors, pairing code
│   ├── Integration/
│   │   ├── RemoteServer.h/mm        # Network.framework listener, connections, status, local links
│   │   ├── PlayerBridge.h/mm        # API routes to playback and playlist calls (main thread)
│   │   └── Main.mm                  # Component registration, start and stop
│   ├── UI/
│   │   └── RemotePreferences.h/mm   # Preferences page with links and QR code
│   ├── fb2k_sdk.h                   # SDK configuration
│   └── Prefix.pch                   # Precompiled header
├── Tests/
│   ├── HttpRequestTests.cpp
│   ├── NetworkPolicyTests.cpp
│   ├── RemoteApiTests.cpp
│   └── TestHarness.h
├── Resources/
│   ├── Info.plist
│   └── web/index.html               # The phone page (inline CSS and JS)
├── Scripts/
└── README.md
```

## Technical Details

- Requests are parsed and checked on the server's serial queue; playback and playlist calls hop to the main thread.
- Everything in `src/Core` except `RemoteConfig.h` has no SDK or Cocoa dependency and is unit-tested standalone; the tests gate the build.
- Every `/api/` request needs the pairing code in the `X-Fb2k-Remote` header; the page reads it from the `#k=` fragment of the QR link.
- Settings persist through `fb2k::configStore` under the `foo_jl_remote.` prefix.

## License

MIT License - see LICENSE file
