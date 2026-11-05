# Custom Tab Switcher Component - Feasibility Research

**Date:** 2026-01-15
**Status:** Research complete, implementation pending

## Problem Statement

The built-in foobar2000 macOS tab switcher cannot be visually customized. We need a custom tab switcher that:
1. Supports glass background (Liquid Glass style)
2. Can render child components dynamically
3. Is configurable via preferences

## Key Findings

### Dynamic Component Instantiation: POSSIBLE

> **Correction (2026-10-30):** the snippets below use `ui_element_config::g_create_empty`, which is the Windows DUI API. On macOS `ui_element_mac::instantiate` takes a wrapped `NSDictionary<NSString*, NSString*>*` of layout parameters (`fb2k::wrapNSObject(@{...})`) — see `docs/design/2026-10-30-jl-shell.md` §4.1.

Components can instantiate other `ui_element_mac` components at runtime **without their source code** using service enumeration:

```cpp
// Enumerate all registered UI elements
for (auto elem : ui_element_mac::enumerate()) {
    if (elem->match_name("SimPlaylist")) {
        // Create config and instantiate
        auto cfg = ui_element_config::g_create_empty(elem->get_guid());
        service_ptr instance = elem->instantiate(cfg);

        // Unwrap to NSViewController and add to your view
        NSViewController* vc = fb2k::unwrapNSObject<NSViewController>(instance);
        [myTabView addChildViewController:vc];
    }
}
```

### What Can Be Hosted

> **Correction (2026-11-04, measured):** the built-in rows below are wrong. A startup census in JL Shell 0.1.1 found 29 `ui_element_mac` services, including the core's Playlist, Album List, Album Art, Playlist Picker, Playlist Manager, Selection Properties, Playback Controls, Console, Audio Unit, Oscilloscope, Peak Meter, Spectrum Analyzer and VU Meter; all resolve by their layout names and can be hosted. Only the containers (`splitter`, `tabs`) are not services. See `docs/design/2026-10-30-jl-shell.md` §10.

| Component Type | Can Host? | Notes |
|----------------|-----------|-------|
| foo_jl_* components | Yes | All custom components |
| Third-party ui_element_mac | Yes | Any registered component |
| Built-in playlist view | No | Not exposed as service |
| Built-in visualizations | No | Not exposed as service |
| Built-in tabs/splitters | No | Internal to core |

### Why Built-ins Are Not Accessible

The macOS SDK `ui_element_mac` interface is simplified. Built-in components use internal mechanisms not exposed through the public service registry. The `ui_element_mac::enumerate()` only returns components registered via `FB2K_SERVICE_FACTORY()`.

## Proposed Architecture

```
foo_jl_tab_switcher
├── Glass background (NSVisualEffectView / Liquid Glass)
├── Tab bar (custom drawn, glass style)
│   ├── Tab buttons with icons/labels
│   └── Selection indicator
└── Content area (NSView container)
    ├── Tab 1: [dynamically instantiated component]
    ├── Tab 2: [dynamically instantiated component]
    └── Tab N: [dynamically instantiated component]
```

## Implementation Approach

### 1. Component Discovery

On initialization, enumerate all available `ui_element_mac` services:

```cpp
std::vector<ComponentInfo> discoverComponents() {
    std::vector<ComponentInfo> components;
    for (auto elem : ui_element_mac::enumerate()) {
        ComponentInfo info;
        info.guid = elem->get_guid();
        info.name = elem->get_name()->c_str();
        components.push_back(info);
    }
    return components;
}
```

### 2. Configuration Storage

Store tab configuration in preferences:

```cpp
struct TabConfig {
    std::string label;           // User-visible tab name
    std::string componentName;   // Component to instantiate
    GUID componentGuid;          // Component GUID
};

std::vector<TabConfig> tabs;
```

### 3. Dynamic Instantiation

When switching tabs or on load:

```cpp
- (void)loadComponentForTab:(NSInteger)tabIndex {
    TabConfig& config = _tabConfigs[tabIndex];

    for (auto elem : ui_element_mac::enumerate()) {
        if (elem->get_guid() == config.componentGuid) {
            auto cfg = ui_element_config::g_create_empty(config.componentGuid);
            service_ptr instance = elem->instantiate(cfg);

            NSViewController* vc = fb2k::unwrapNSObject<NSViewController>(instance);
            [self displayViewController:vc inContentArea];
            break;
        }
    }
}
```

### 4. Glass Background

Use Liquid Glass principles from `knowledge_base/13_MACOS_LIQUID_GLASS_DESIGN.md`:

```objc
// Tab bar with glass effect
NSVisualEffectView* tabBarBackground = [[NSVisualEffectView alloc] init];
tabBarBackground.material = NSVisualEffectMaterialSidebar;
tabBarBackground.blendingMode = NSVisualEffectBlendingModeBehindWindow;

// Or for macOS 26+, use NSGlassEffectView
```

## Preferences UI

The preferences panel should allow:

1. **Add/Remove tabs** - Configure how many tabs
2. **Tab label** - Custom name for each tab
3. **Component selection** - Dropdown of discovered components
4. **Tab order** - Drag to reorder

## SDK References

| File | Purpose |
|------|---------|
| `SDK/ui_element_mac.h` | macOS UI element interface |
| `SDK/service.h` | Service enumeration API |
| `SDK/ui_element_config.h` | Configuration passing |

### Key APIs

```cpp
// Service enumeration
ui_element_mac::enumerate()

// Name matching
bool match_name(const char* name)

// GUID retrieval
GUID get_guid()

// Instantiation
service_ptr instantiate(service_ptr arg)

// Config creation
ui_element_config::g_create_empty(GUID)

// NSObject wrapping
fb2k::unwrapNSObject<T>(service_ptr)
fb2k::wrapNSObject(NSObject*)
```

## Limitations

1. **Cannot host built-in components** - Only components registered as `ui_element_mac` services
2. **No layout editor integration** - Tabs configured via preferences, not layout editor
3. **Component lifecycle** - Must handle component creation/destruction on tab switch
4. **Memory management** - Keep inactive tab views or recreate on switch?

## Open Questions

1. Should inactive tabs keep their view controllers alive (memory vs. state preservation)?
2. How to handle component-specific configuration (each tab component may have its own settings)?
3. Should we support drag-and-drop tab reordering at runtime?
4. Icon support - where to get icons for tab buttons?

## Next Steps

1. Create `foo_jl_tab_switcher_mac` component skeleton
2. Implement component discovery and enumeration
3. Build preferences UI for tab configuration
4. Implement glass-style tab bar
5. Handle dynamic component instantiation
6. Test with various foo_jl_* components

## Related Documents

- `knowledge_base/13_MACOS_LIQUID_GLASS_DESIGN.md` - Glass background implementation
- `knowledge_base/04_UI_ELEMENT_IMPLEMENTATION.md` - UI element patterns
- `knowledge_base/03_SDK_SERVICE_PATTERNS.md` - Service registration
