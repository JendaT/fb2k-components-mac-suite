# Contributing to foobar2000 macOS Components

## Code Standards

### Shared C++ First

What can feasibly be shared C++ goes into `core/`, so macOS and Windows use the same code. The extension folder holds only what needs the platform: views, drawing, dialogs. The table in `CLAUDE.md`, "Shared C++ First", says what goes where; `docs/cpp-core/` has the details.

### Naming Conventions

| Type | Pattern | Example |
|------|---------|---------|
| C++ Callback class | `{prefix}_{type}_callback` | `simplaylist_playlist_callback` |
| ObjC Controller | `{Feature}Controller` | `SimPlaylistController` |
| ObjC View | `{Feature}View` | `WaveformSeekbarView` |
| Config namespace | `{extension}_config` | `simplaylist_config` |
| Console prefix | `[{ShortName}]` | `[SimPlaylist]` |
| Notification name | `{ExtensionName}SettingsChanged` | `SimPlaylistSettingsChanged` |

### Required Patterns

#### Configuration Persistence

Use `fb2k::configStore` via namespace helpers, NOT `cfg_var` (doesn't persist on macOS v2):

```cpp
namespace myext_config {
    static const char* const kConfigPrefix = "foo_myext.";

    inline int64_t getConfigInt(const char* key, int64_t defaultVal) {
        return fb2k::configStore::get()->getConfigInt(
            pfc::string8(kConfigPrefix) + key, defaultVal);
    }

    inline void setConfigInt(const char* key, int64_t value) {
        fb2k::configStore::get()->setConfigInt(
            pfc::string8(kConfigPrefix) + key, value);
    }
}
```

#### Callback Registration

Use singleton pattern with weak controller references:

```cpp
static std::vector<__weak MyController*> g_controllers;
static std::mutex g_controllersMutex;

void registerController(MyController* controller) {
    std::lock_guard<std::mutex> lock(g_controllersMutex);
    g_controllers.push_back(controller);
}
```

#### Threading

Always dispatch UI updates to main thread:

```cpp
dispatch_async(dispatch_get_main_queue(), ^{
    [controller updateUI];
});
```

#### Error Handling

Log errors to console with component prefix:

```cpp
FB2K_console_formatter() << "[MyExt] Error: " << message;
```

#### View Sizing (CRITICAL)

**Every UI element view MUST prevent container limiting.** If your view returns actual dimensions from `intrinsicContentSize` or has high content priorities, it will prevent users from resizing foobar2000 columns.

```objc
// In your view's initializer - REQUIRED for all UI element views
- (void)setupView {
    // Prevent container limiting - set BOTH priorities to minimum for BOTH orientations
    [self setContentHuggingPriority:1
                     forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self setContentHuggingPriority:1
                     forOrientation:NSLayoutConstraintOrientationVertical];
    [self setContentCompressionResistancePriority:1
                                   forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self setContentCompressionResistancePriority:1
                                   forOrientation:NSLayoutConstraintOrientationVertical];
}

// REQUIRED - return no intrinsic size
- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}
```

**What NOT to do:**
- ❌ Return actual content dimensions from `intrinsicContentSize`
- ❌ Omit priority settings (defaults are too high)
- ❌ Use `NSLayoutPriorityDefaultHigh` (750) or `NSLayoutPriorityRequired` (1000)

See `knowledge_base/10_VIEW_SIZING_AND_CONTAINER_CONSTRAINTS.md` for complete documentation.

#### Preferences UI

Use shared utilities from `shared/PreferencesCommon.h`:

```objc
#import "PreferencesCommon.h"

- (void)loadView {
    JLFlippedView *container = [[JLFlippedView alloc] initWithFrame:...];

    // Page title (15pt regular, matches foobar2000 style)
    NSTextField *title = JLCreatePreferencesTitle(@"My Extension");

    // "?" button on the title row; shows the names from ComponentInfo.h
    JLAddPreferencesInfoButton(container, title, self, @selector(showComponentInfo:));

    // Section headers
    NSTextField *section = JLCreateSectionHeader(@"Options");
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}
```

### File Organization

```
core/myext/
├── CMakeLists.txt      # jl_component(myext)
├── *.h, *.cpp          # Logic without the SDK or the platform
├── fb2k/               # What talks to the foobar2000 SDK
└── tests/              # <Module>Tests.cpp

extensions/foo_jl_myext_mac/
├── src/
│   ├── UI/             # Cocoa views and controllers
│   ├── Integration/    # SDK service registration
│   ├── fb2k_sdk.h      # SDK wrapper header
│   └── Prefix.pch      # Precompiled headers
├── Resources/
│   └── Info.plist      # Bundle metadata
├── Scripts/
│   ├── build.sh
│   ├── install.sh
│   └── generate_xcode_project.rb
└── README.md
```

### Component Registration

Define the component's names in `src/Integration/ComponentInfo.h`. The About text, the layout element's `match_name` and the preferences info popover all read them from there:

```cpp
#pragma once
#include "../../../../shared/version.h"

#define JL_COMPONENT_FILE "foo_jl_myext"
#define JL_COMPONENT_VERSION MYEXT_VERSION
#define JL_LAYOUT_NAME "myext"                     // recommended layout editor name
#define JL_LAYOUT_ALIASES "My Extension", "jl_myext" // never drop one: saved layouts use them
#define JL_LAYOUT_PARAMETERS ""                    // e.g. "type=front|back"
#define JL_PREFERENCES_PATH "Display > My Extension" // or "none"

#include "../../../../shared/component_info.h"
```

Use the shared branding macro in Main.mm. The description is a one-line summary, the layout element and preferences path, then the features:

```cpp
#include "common_about.h"
#include "ComponentInfo.h"

JL_COMPONENT_ABOUT(
    "My Extension",
    MYEXT_VERSION,
    "Description of the extension.\n\n"
    "Layout element: " JL_LAYOUT_NAME "\n"
    "Preferences: " JL_PREFERENCES_PATH "\n\n"
    "Features:\n"
    "- Feature 1\n"
    "- Feature 2"
);

bool match_name(const char* name) override {
    return JLMatchesLayoutName(name);
}
```

`JL_COMPONENT_ABOUT_BY(name, version, author, description)` credits a contributor as the author.

## Versioning

### Single Source of Truth: `shared/version.h`

**CRITICAL:** All component versions are defined in `shared/version.h`. This is the ONLY place to update versions.

```cpp
// shared/version.h
#define SIMPLAYLIST_VERSION "1.1.0"
#define SIMPLAYLIST_VERSION_INT 110

#define PLORG_VERSION "1.0.0"
#define PLORG_VERSION_INT 100
// ... etc
```

### Version Update Checklist

When releasing a new version:

1. **Update `shared/version.h`** - Change BOTH the string and int versions
2. **Update extension's CHANGELOG.md** - This is `extensions/<component>/CHANGELOG.md`, NOT the root CHANGELOG.md
   - The release script extracts "What's New" from this file
   - Without an entry for the version, the release will have no changelog
3. **Update root CHANGELOG.md** - Same entry, concise, under the component's section (skip Technical subsections)
4. **Rebuild the component** - The version propagates automatically via `common_about.h`
5. **Commit and push**
6. **Run release script**: `./Scripts/release_component.sh <name>` (`--draft` creates an unpublished release and skips the README version update)

**IMPORTANT:** The release script reads `extensions/<component>/CHANGELOG.md` to generate GitHub release notes. If this file is missing the version entry, the release will only have installation instructions with no "What's New" section.

### What NOT to Do

- ❌ Do NOT edit `MARKETING_VERSION` in `generate_xcode_project.rb` directly
- ❌ Do NOT edit version in `Info.plist` directly
- ❌ Do NOT hardcode versions in `Main.mm`

The Xcode project generator and `JL_COMPONENT_ABOUT` macro read from `version.h` automatically.

### Independent Versioning

Each extension has its own version - they are completely independent:

| Extension | Version Constant | Release Tag |
|-----------|-----------------|-------------|
| SimPlaylist | `SIMPLAYLIST_VERSION` | `simplaylist-v1.1.0` |
| Playlist Organizer | `PLORG_VERSION` | `plorg-v1.0.0` |
| Waveform Seekbar | `WAVEFORM_VERSION` | `waveform-seekbar-v1.0.0` |
| Last.fm Scrobbler | `SCROBBLE_VERSION` | `scrobble-v1.0.0` |

Releasing one extension does not affect others.

## Building

From the component's directory:

1. Build and install: `./Scripts/build.sh --install` (generates the Xcode project on the first run; `--regenerate` after adding or removing source files)
2. Test: Restart foobar2000

Never call `xcodebuild` directly: it builds into DerivedData, and `install.sh` copies the component's local `build/` folder.

## Testing

- Test with both light and dark mode
- Test with Intel and Apple Silicon (if possible)
- Verify settings persist after foobar2000 restart
- Check console for errors during operation

## Pull Requests

1. Create a feature branch
2. Follow code standards above
3. Test thoroughly
4. Update CHANGELOG.md
5. Submit PR with clear description

## Git Worktree Development Workflow

This project uses Git worktrees for parallel component development. Each component has its own worktree with a dedicated development branch.

### Directory Structure

```
~/Projects/
  Foobar2000/                    # Main repo (main branch) - reference only
  Foobar2000-worktrees/          # All worktrees live here
    simplaylist/                 # dev/simplaylist branch
    plorg/                       # dev/plorg branch
    scrobble/                    # dev/scrobble branch
    waveform-seekbar/            # dev/waveform-seekbar branch
    albumart/                    # dev/albumart branch
    queue-manager/               # dev/queue-manager branch
    biography/                   # dev/biography branch
    cloud-streamer/              # dev/cloud-streamer branch
    playback-controls/           # dev/playback-controls branch
    effects-dsp/                 # dev/effects-dsp branch
    spectrum/                    # dev/spectrum branch
    vectorscope/                 # dev/vectorscope branch
    spectrogram/                 # dev/spectrogram branch
```

### Starting Development

The author uses an `fb2k-dev` launcher (a local script in `~/.local/bin`, not part of this repository):

```bash
fb2k-dev biography    # Opens Claude in ~/Projects/Foobar2000-worktrees/biography
fb2k-dev plorg        # Opens Claude in ~/Projects/Foobar2000-worktrees/plorg
```

Tab completion is available for component names.

### Merge Strategy: Fast-Forward Only

**CRITICAL:** We use fast-forward merges only. No merge commits.

```bash
# 1. Rebase your branch onto latest main
# Follow the Safe Worktree Rebase Procedure in CLAUDE.md

# 2. Use the merge script (from main repo)
./Scripts/ff-merge.sh biography
```

The `ff-merge.sh` script never rebases. It:
1. Refuses unless run from the main checkout, with the worktree clean, on its branch, with nothing in progress, and on top of `origin/main`
2. Pushes the branch; the push is rejected if it would overwrite commits pushed from elsewhere
3. Fast-forward merges to main (no merge commit)
4. Pushes main

### Component Naming Convention

| Item | Pattern | Example |
|------|---------|---------|
| Branch | `dev/<name>` | `dev/biography` |
| Directory | `foo_jl_<name>_mac` | `foo_jl_biography_mac` (exceptions: `waveform-seekbar` → `foo_jl_wave_seekbar_mac`, `albumart` → `foo_jl_album_art_mac`, `queue-manager` → `foo_jl_queue_manager_mac`, `playback-controls` → `foo_jl_playback_controls_ext`) |
| Component file | `foo_jl_<name>.fb2k-component` | `foo_jl_biography.fb2k-component` |

### Worktree Files

Each worktree contains:

- **CLAUDE.md** - Instructions for Claude Code (workflow, build commands)
- **BACKLOG.md** - Feature backlog with status tracking. Location: the ignored `extensions/*/BACKLOG.md` if there is one, otherwise `BACKLOG.md` at the worktree root

### Daily Workflow

| Task | Command |
|------|---------|
| Start work | `fb2k-dev <component>` |
| Sync with main | Safe Worktree Rebase Procedure in `CLAUDE.md` |
| Merge to main | `./Scripts/ff-merge.sh <worktree-dir> [branch]` |
| Release | `./Scripts/release_component.sh <component>` |
| List worktrees | `git worktree list` |

### Setup Scripts

- `Scripts/worktree-setup.sh` - Creates all worktrees with SDK symlinks
- `Scripts/ff-merge.sh <component>` - Fast-forward merge to main
- `Scripts/init-worktree-docs.sh` - Creates a blank BACKLOG.md in worktrees that have none; never overwrites one
- `Scripts/new-component.sh <name> "<Display Name>"` - Scaffolds a new component

### Adding a New Component

Use the automated script:

```bash
./Scripts/new-component.sh lyrics "Lyrics Display"
```

This creates:
1. Version constants in `shared/version.h`
2. Mappings in all release/package scripts
3. Extension directory structure
4. Worktree with CLAUDE.md and BACKLOG.md
5. Updates to the author's local `fb2k-dev` launcher and its completions (steps 7-8 of the script fail where those files don't exist)

**Manual steps after:**
1. Create `generate_xcode_project.rb` in the extension
2. Copy `Resources/Info.plist` from another component and change `CFBundleIdentifier` and `CFBundleName`. Keep the `FB2KUpdateSource` key: [foo_component_updater_mac](https://github.com/alies-dev/foo_component_updater_mac) uses it to find the component (#52)
3. Implement the extension code
4. Add to README.md Extensions table
