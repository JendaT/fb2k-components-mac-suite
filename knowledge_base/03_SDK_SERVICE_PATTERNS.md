# foobar2000 macOS SDK - Service Patterns

## Overview

This document covers the core SDK patterns for registering services, handling callbacks, and integrating with the foobar2000 architecture on macOS.

## 1. Service Registration

### 1.1 FB2K_SERVICE_FACTORY

The primary mechanism for registering services with foobar2000:

```cpp
#include "fb2k_sdk.h"

namespace {
    class my_service_impl : public my_service_interface {
    public:
        void do_something() override {
            // Implementation
        }
    };

    FB2K_SERVICE_FACTORY(my_service_impl);
}
```

**Key points:**
- Place in anonymous namespace to avoid symbol conflicts
- One `FB2K_SERVICE_FACTORY` per implementation class
- Service is instantiated automatically at component load

### 1.2 Static Initialization Warning

**CRITICAL**: Never create SDK-dependent objects as static globals. They initialize during dylib load, BEFORE the SDK is ready, causing segfaults.

```cpp
// BAD - crashes on component load
class my_callback : public playlist_callback_single_impl_base {
    my_callback() : playlist_callback_single_impl_base(flags) {}
};
static my_callback g_callback;  // CRASH!

// GOOD - use FB2K_SERVICE_FACTORY (handles timing)
FB2K_SERVICE_FACTORY(my_play_callback);

// GOOD - or defer to initquit::on_init()
static my_callback* g_callback = nullptr;
void on_init() { g_callback = new my_callback(); }
void on_quit() { delete g_callback; g_callback = nullptr; }
```

See `07_DEBUGGING.md` Section 4.0 for diagnosis and fix details.

The reverse holds at quit: a global `service_ptr_t` (a `visualisation_stream`, a live-edit scope, any service) still set when the process exits is released by `exit()` after the core has torn its services down, throws `exception_service_not_found` and aborts foobar2000 (crash report: `service_release_safe` under `__cxa_finalize`). Release such globals in `initquit::on_quit()`.

### 1.3 Component Version Declaration

Required in every component's Main.mm:

```cpp
DECLARE_COMPONENT_VERSION(
    "Component Name",
    "1.0.0",
    "Description of component\n"
    "Author: Your Name\n"
    "License: MIT"
);

VALIDATE_COMPONENT_FILENAME("foo_mycomponent.component");
```

## 2. GUID Generation and Usage

### 2.1 Generating GUIDs

Use `uuidgen` command or online generator:

```bash
$ uuidgen
A1B2C3D4-E5F6-7890-ABCD-EF1234567890
```

### 2.2 GUID Declaration Pattern

```cpp
// In header or implementation file
static const GUID guid_my_service = {
    0xa1b2c3d4, 0xe5f6, 0x7890,
    { 0xab, 0xcd, 0xef, 0x12, 0x34, 0x56, 0x78, 0x90 }
};
```

### 2.3 Common Parent GUIDs

For preferences pages, use these standard parents:

```cpp
// From SDK - preferences page categories
extern const GUID guid_root;           // Root preferences
extern const GUID guid_display;        // Display settings
extern const GUID guid_playback;       // Playback settings
extern const GUID guid_tools;          // Tools category
extern const GUID guid_advanced;       // Advanced settings
```

## 3. ui_element_mac Interface

### 3.1 Basic UI Element

```objc
// MyUIElement.h
#import <Cocoa/Cocoa.h>
#include "fb2k_sdk.h"

@interface MyUIElementView : NSView
@property (nonatomic, assign) double playbackPosition;
- (void)updateDisplay;
@end

// MyUIElement.mm
#include "fb2k_sdk.h"
#import "MyUIElement.h"

namespace {
    static const GUID guid_my_ui_element = { /* GUID */ };

    class my_ui_element : public ui_element_mac {
    public:
        static GUID g_get_guid() { return guid_my_ui_element; }
        static GUID g_get_subclass() { return ui_element_subclass_utility; }
        static void g_get_name(pfc::string_base& out) { out = "My Element"; }

        static ui_element_config::ptr g_get_default_configuration() {
            return ui_element_config::create_empty(g_get_guid());
        }

        NSView* createView(NSRect frame,
                          ui_element_config::ptr config,
                          ui_element_instance_callback::ptr callback) override {
            MyUIElementView* view = [[MyUIElementView alloc] initWithFrame:frame];
            m_callback = callback;
            return view;
        }

    private:
        ui_element_instance_callback::ptr m_callback;
    };

    FB2K_SERVICE_FACTORY(my_ui_element);
}
```

### 3.2 UI Element Subclasses

```cpp
// Available subclass GUIDs
ui_element_subclass_utility      // General utility panels
ui_element_subclass_playback     // Playback-related (seekbars, controls)
ui_element_subclass_playlist     // Playlist views
ui_element_subclass_media_library // Library views
```

## 4. play_callback Integration

### 4.1 Implementing play_callback

**CRITICAL**: Exceptions in callbacks will crash foobar2000. Always wrap callback
implementations in try-catch blocks.

```cpp
#include "fb2k_sdk.h"

namespace {
    class my_play_callback : public play_callback_static {
    public:
        // Flags for which callbacks we want
        unsigned get_flags() override {
            return flag_on_playback_new_track |
                   flag_on_playback_stop |
                   flag_on_playback_seek |
                   flag_on_playback_time;
        }

        // New track started
        void on_playback_new_track(metadb_handle_ptr p_track) override {
            try {
                // Request waveform generation, update display
                console::info("Now playing: new track");
                // Your code here...
            } catch (const std::exception& e) {
                console::formatter() << "play_callback error: " << e.what();
            } catch (...) {
                console::error("Unknown exception in on_playback_new_track");
            }
        }

        // Playback stopped
        void on_playback_stop(play_callback::t_stop_reason p_reason) override {
            try {
                // Clear display, cancel pending operations
            } catch (...) {
                // Never let exceptions escape
            }
        }

        // User seeked
        void on_playback_seek(double p_time) override {
            try {
                // Update position immediately
            } catch (...) {}
        }

        // Position update (1Hz by default)
        void on_playback_time(double p_time) override {
            try {
                // Update position indicator
            } catch (...) {}
        }

        // Other callbacks (implement as empty if not needed)
        void on_playback_starting(play_control::t_track_command p_command,
                                  bool p_paused) override {}
        void on_playback_pause(bool p_state) override {}
        void on_playback_edited(metadb_handle_ptr p_track) override {}
        void on_playback_dynamic_info(const file_info& p_info) override {}
        void on_playback_dynamic_info_track(const file_info& p_info) override {}
        void on_volume_change(float p_new_val) override {}
    };

    FB2K_SERVICE_FACTORY(my_play_callback);
}
```

### 4.2 Callback Flags

```cpp
// Available flags
flag_on_playback_starting        // About to start
flag_on_playback_new_track       // New track playing
flag_on_playback_stop            // Playback stopped
flag_on_playback_seek            // Position changed
flag_on_playback_pause           // Pause state changed
flag_on_playback_edited          // Track metadata edited
flag_on_playback_dynamic_info    // Stream info changed
flag_on_playback_dynamic_info_track // Dynamic track info
flag_on_playback_time            // Position update (1Hz)
flag_on_volume_change            // Volume changed
```

## 5. Configuration with cfg_var

### 5.1 Basic Configuration Variables

```cpp
// In MyConfig.h
#include "fb2k_sdk.h"

// GUID for config namespace
static const GUID guid_my_config = { /* GUID */ };

namespace mycomponent_config {
    // Boolean setting
    extern cfg_bool cfg_enabled;

    // Integer setting
    extern cfg_int cfg_value;

    // String setting
    extern cfg_string cfg_format;
}

// In MyConfig.cpp
#include "MyConfig.h"

namespace mycomponent_config {
    // Parameters: GUID, sub-ID, default value
    cfg_bool cfg_enabled(guid_my_config, 0, true);
    cfg_int cfg_value(guid_my_config, 1, 100);
    cfg_string cfg_format(guid_my_config, 2, "%artist% - %title%");
}
```

### 5.2 Using cfg_var in UI

```objc
// In preferences controller
- (void)loadFromConfig {
    self.enabledCheckbox.state = mycomponent_config::cfg_enabled ? NSControlStateValueOn : NSControlStateValueOff;
    self.valueSlider.intValue = mycomponent_config::cfg_value;
    self.formatField.stringValue = [NSString stringWithUTF8String:mycomponent_config::cfg_format.get()];
}

- (void)saveToConfig {
    mycomponent_config::cfg_enabled = (self.enabledCheckbox.state == NSControlStateValueOn);
    mycomponent_config::cfg_value = self.valueSlider.intValue;
    mycomponent_config::cfg_format = [self.formatField.stringValue UTF8String];
}
```

### 5.3 cfg_var Types

```cpp
cfg_bool        // Boolean (true/false)
cfg_int         // 32-bit integer
cfg_uint        // Unsigned 32-bit integer
cfg_int64       // 64-bit integer
cfg_uint64      // Unsigned 64-bit integer
cfg_float       // Single-precision float
cfg_double      // Double-precision float
cfg_string      // UTF-8 string
cfg_guid        // GUID value
```

## 6. NSObject Wrapping

### 6.1 Wrapping NSViewController for Preferences

```objc
#include "fb2k_sdk.h"
#import "MyPreferences.h"

namespace {
    static const GUID guid_my_preferences = { /* GUID */ };

    class my_preferences_page : public preferences_page {
    public:
        const char* get_name() override {
            return "My Component";
        }

        GUID get_guid() override {
            return guid_my_preferences;
        }

        GUID get_parent_guid() override {
            return guid_tools;  // Appears under Tools
        }

        service_ptr instantiate(service_ptr args) override {
            MyPreferencesController* vc = [[MyPreferencesController alloc]
                initWithNibName:@"MyPreferences"
                bundle:[NSBundle bundleForClass:[MyPreferencesController class]]];
            return fb2k::wrapNSObject(vc);
        }
    };

    FB2K_SERVICE_FACTORY(my_preferences_page);
}
```

### 6.2 Programmatic Preferences Page (No XIB)

For simple preferences pages, you can build the UI programmatically:

```objc
// FlippedView for top-left coordinate system (standard macOS is bottom-left)
@interface FlippedView : NSView
@end
@implementation FlippedView
- (BOOL)isFlipped { return YES; }
@end

@implementation MyPreferencesController

- (void)loadView {
    // Use FlippedView for top-down layout
    FlippedView *view = [[FlippedView alloc] initWithFrame:NSMakeRect(0, 0, 450, 300)];
    self.view = view;
    [self buildUI];
    [self loadSettings];
}

- (void)buildUI {
    CGFloat y = 10;      // Start from top (flipped coords)
    CGFloat labelX = 20;
    CGFloat controlX = 130;

    // Controls follow top-down, increasing y pattern
    // Use standard 11pt system font
    // No bold headers - use regular weight for section titles
    // Indent sub-items by 10px (labelX + 10)
}

- (NSTextField *)createLabel:(NSString *)text at:(NSPoint)point {
    NSTextField *label = [[NSTextField alloc] initWithFrame:NSMakeRect(point.x, point.y, 200, 17)];
    label.stringValue = text;
    label.editable = NO;
    label.bordered = NO;
    label.backgroundColor = [NSColor clearColor];
    label.font = [NSFont systemFontOfSize:11];  // Standard size
    return label;
}

- (NSColorWell *)createColorWellAt:(NSPoint)point {
    NSColorWell *well = [[NSColorWell alloc] initWithFrame:NSMakeRect(point.x, point.y, 40, 24)];
    [well setTarget:self];
    [well setAction:@selector(colorChanged:)];
    // Use popover style on macOS 13+ for better positioning
    if (@available(macOS 13.0, *)) {
        well.colorWellStyle = NSColorWellStyleMinimal;
    }
    return well;
}

@end
```

**Layout Guidelines:**
- Use `FlippedView` subclass with `isFlipped = YES` for top-left coordinate origin
- Standard font: `[NSFont systemFontOfSize:11]` (11pt system font)
- No large bold headers - section titles use same font as labels
- Indent sub-items by 10px from section title
- Vertical spacing: 22px between items, 30-32px between sections
- Control positions: labels at x=20, controls at x=130

### 6.3 Important Notes

- `fb2k::wrapNSObject()` creates a service_ptr that holds an NSObject
- The wrapped object is retained by the service_ptr
- Use `[NSBundle bundleForClass:]` to load resources from your component bundle

## 7. playback_control API

### 7.1 Getting Playback State

```cpp
#include "fb2k_sdk.h"

void check_playback() {
    auto pc = playback_control::get();

    if (pc->is_playing()) {
        double position = pc->playback_get_position();
        double length = pc->playback_get_length();

        metadb_handle_ptr track;
        if (pc->get_now_playing(track)) {
            // Have access to current track
        }
    }
}
```

### 7.2 Seeking

```cpp
void seek_to_position(double seconds) {
    auto pc = playback_control::get();
    if (pc->is_playing() && pc->playback_can_seek()) {
        pc->playback_seek(seconds);
    }
}

void seek_relative(double delta_seconds) {
    auto pc = playback_control::get();
    if (pc->is_playing() && pc->playback_can_seek()) {
        pc->playback_seek_delta(delta_seconds);
    }
}
```

## 8. metadb_handle Operations

### 8.1 Accessing Track Information

```cpp
#include "fb2k_sdk.h"

void process_track(metadb_handle_ptr track) {
    if (track.is_empty()) return;

    // Get file path
    const char* path = track->get_path();

    // Get duration
    double duration = track->get_length();

    // Get file stats
    t_filestats stats = track->get_filestats();
    t_filetimestamp modified = stats.m_timestamp;
    t_filesize size = stats.m_size;

    console::formatter() << "Path: " << path
                         << ", Duration: " << duration << "s"
                         << ", Size: " << size;
}
```

### 8.2 Accessing Metadata

```cpp
void read_metadata(metadb_handle_ptr track) {
    if (track.is_empty()) return;

    // Get file_info - contains all metadata
    file_info_impl info;
    track->get_info(info);

    // Read specific tags (returns nullptr if not present)
    const char* artist = info.meta_get("artist", 0);
    const char* title = info.meta_get("title", 0);
    const char* album = info.meta_get("album", 0);

    // Check for multi-value tags
    t_size artist_count = info.meta_get_count_by_name("artist");
    for (t_size i = 0; i < artist_count; i++) {
        const char* artist_i = info.meta_get("artist", i);
    }

    // Technical info
    int samplerate = info.info_get_int("samplerate");
    int channels = info.info_get_int("channels");
    int bitrate = info.info_get_int("bitrate");
    const char* codec = info.info_get("codec");
}
```

### 8.3 Using input_helper for Audio Access

```cpp
#include <helpers/input_helpers.h>

void scan_audio_file(const playable_location& location) {
    try {
        input_helper helper;

        // Open the file for decoding
        abort_callback_dummy aborter;
        helper.open(service_ptr_t<file>(), location, input_flag_no_seeking,
                    aborter, false, false);

        // Get track info
        file_info_impl info;
        helper.get_info(0, info, aborter);

        double duration = info.get_length();
        int samplerate = info.info_get_int("samplerate");
        int channels = info.info_get_int("channels");

        // Decode audio in chunks
        audio_chunk_impl chunk;
        while (helper.run(chunk, aborter)) {
            // Process audio data
            const audio_sample* samples = chunk.get_data();
            t_size sample_count = chunk.get_sample_count();
            t_size channel_count = chunk.get_channel_count();

            // samples is interleaved: [L0, R0, L1, R1, ...]
            for (t_size i = 0; i < sample_count; i++) {
                for (t_size ch = 0; ch < channel_count; ch++) {
                    audio_sample sample = samples[i * channel_count + ch];
                    // sample is in range [-1.0, 1.0]
                }
            }
        }

        helper.close();
    }
    catch (const pfc::exception& e) {
        console::formatter() << "Failed to open: " << e.what();
    }
}
```

## 9. Titleformat API

### 9.1 Compiling and Using Titleformat Scripts

```cpp
#include "fb2k_sdk.h"

void format_track_info() {
    // Compile a titleformat script
    titleformat_object::ptr script;
    static_api_ptr_t<titleformat_compiler>()->compile_safe(
        script, "%artist% - %title%");

    // Format current playing track
    pfc::string8 result;
    auto pc = playback_control::get();
    if (pc->playback_format_title(nullptr, result, script, nullptr,
            playback_control::display_level_all)) {
        console::info(result.c_str());
    }
}

// Format any track
void format_any_track(metadb_handle_ptr track) {
    if (track.is_empty()) return;

    titleformat_object::ptr script;
    static_api_ptr_t<titleformat_compiler>()->compile_safe(
        script, "[%album artist%] - %album% - %tracknumber%. %title%");

    pfc::string8 result;
    track->format_title(nullptr, result, script, nullptr);
    console::info(result.c_str());
}
```

### 9.2 Common Titleformat Fields

| Field | Description |
|-------|-------------|
| `%artist%` | Track artist |
| `%album artist%` | Album artist |
| `%title%` | Track title |
| `%album%` | Album name |
| `%tracknumber%` | Track number |
| `%date%` | Release date |
| `%genre%` | Genre |
| `%codec%` | Audio codec |
| `%bitrate%` | Bitrate in kbps |
| `%samplerate%` | Sample rate in Hz |
| `%channels%` | Number of channels |
| `%length%` | Duration formatted |
| `%length_seconds%` | Duration in seconds |
| `%path%` | Full file path |
| `%filename%` | Filename without path |
| `%filename_ext%` | Filename with extension |

## 10. initquit Service

### 10.1 Component Initialization

```cpp
namespace {
    class my_initquit : public initquit {
    public:
        void on_init() override {
            // Called when component loads
            console::info("My Component: Initialized");

            // Initialize caches, start background tasks, etc.
        }

        void on_quit() override {
            // Called when foobar2000 shuts down
            console::info("My Component: Shutting down");

            // Save state, clean up resources
        }
    };

    FB2K_SERVICE_FACTORY(my_initquit);
}
```

## 9. Console Logging

### 9.1 Logging Functions

```cpp
// Info message
console::info("Component initialized");

// Warning
console::warning("Cache file not found, creating new");

// Error
console::error("Failed to open database");

// Formatted output
console::formatter() << "Processing track: " << track_path;
```

## 10. Thread Safety

### 10.1 Main Thread Callbacks

**WARNING**: `fb2k::inMainThread()` will deadlock if called from the main thread!
Always check the current thread first.

```cpp
#include "fb2k_sdk.h"

// WRONG - will deadlock if already on main thread
void bad_main_thread_call() {
    fb2k::inMainThread([=]() {
        // If called from main thread, this blocks waiting for... itself
    });
}

// CORRECT - check thread first
void safe_main_thread_call() {
    if ([NSThread isMainThread]) {
        // Already on main thread - execute directly
        doWork();
    } else {
        fb2k::inMainThread([=]() {
            doWork();
        });
    }
}

// Alternative: use dispatch_async which is always safe
void always_safe_main_thread_call() {
    dispatch_async(dispatch_get_main_queue(), ^{
        // This is always safe - dispatch_async never blocks
        doWork();
    });
}
```

### 10.2 Background Tasks with GCD

```objc
- (void)processInBackground:(void(^)(void))completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        // Background processing

        dispatch_async(dispatch_get_main_queue(), ^{
            // Back to main thread
            completion();
        });
    });
}
```

## 11. Error Handling

### 11.1 Exception Pattern

```cpp
try {
    // SDK operations
    input_helper helper;
    helper.open(location, abort_callback_dummy());
}
catch (const pfc::exception& e) {
    console::formatter() << "Error: " << e.what();
}
catch (const std::exception& e) {
    console::formatter() << "STL Error: " << e.what();
}
```

### 11.2 Abort Callbacks

```cpp
// For user-cancellable operations
class my_abort_callback : public abort_callback_impl {
    // Can check is_aborting() or throw if aborted
};

// For background operations without user cancellation
abort_callback_dummy aborter;
```

**Never construct `abort_callback_impl` during static initialization.** Its
constructor looks up `abort_notify_manager` through `fb2k::std_api_try_get`,
and while the component's dylib is being loaded foobar2000's service system
does not exist yet: the lookup dereferences a null pointer and foobar2000
crashes at launch (SIGSEGV in `service_factory_base::enum_find_class`). This
includes members of a service class registered with a namespace-scope
`service_factory_single_t<T>` or `FB2K_SERVICE_FACTORY(T)`: the instance is
built at load time. Hold it as `std::unique_ptr<abort_callback_impl>` and
create it when the work starts (BPM Analyzer's beat grid service, 2026-11-03).
The same applies to any `::get()` / `std_api_try_get` call in a constructor or
initialiser that runs at load time.

## 12. ui_selection_holder on the macOS core

What Selection Properties shows comes from `ui_selection_manager`. The core 2.26 (read from its code, 2026-11-17, SimPlaylist
W6f) doesn't do everything `ui.h` says:

- Each holder has its own tracking flag, clear when `acquire()` makes it. `set_playlist_selection_tracking()` on a holder
  whose flag is clear sets it and stores the active playlist's selection at once. On a holder whose flag is already set it
  returns at once and stores nothing.
- `set_selection()` stores what it gets but clears no holder's flag: tracking doesn't end when another holder sets.
- So calling `set_playlist_selection_tracking()` again on the same holder to "take tracking back" does nothing. To take it
  back, acquire a new holder, call it on that one, then let the old one go (in that order, so some holder is always held
  and the core never clears the selection).
- While any holder tracks, the core's own callback on the active playlist (items added, reordered, removed or replaced, a
  selection change, a switch) posts a refresh, and the refresh stores the active playlist's selection again, over
  whatever a `set_selection()` put there. Changes in other playlists don't trigger it. Only a holder's last release
  clears its flag, so to keep a set in place, every tracking holder has to go. Swap each one for a newly acquired holder
  that doesn't track, so some holder is still held. A refresh already posted re-checks when it runs and then does nothing.
- The core keeps refreshing a tracking holder's stored selection: as long as a holder's flag is set, every change in the
  active playlist and every switch stores the active playlist's selection again. Tracking isn't a one-time copy.

**How this was established.** Read from the core 2.26's code first (otool, SimPlaylist W6f), then measured in the sandbox
at the BC gates (SimPlaylist D246, its bound-mixed run, an Active panel beside one bound by `jl_bind`, with the let-go
above in place): at `focus_active` the Active panel took tracking back on a new holder and Properties showed the active
playlist's 3 selected tracks; at `select_active` 3 rows were selected in the active playlist through the host while the
bound panel's view was first responder and no holder tracked, and Properties kept the bound panel's 1, so the core's
posted refresh did not override its `set_selection`. Before the fix (SimPlaylist's A2 run, D245) the same steps read the
other way: at `focus_active` Properties stayed at the bound panel's 5, as a second tracking call on a holder that tracks
stores nothing, and at `select_active` it read 3, the active playlist's selection stored over the bound panel's set by the
refresh while the Active panel's holder tracked. Not measured: other core versions, and Windows, where `ui.h`'s
description may hold.

SimPlaylist's `Core/SelectionHolderPolicy.h` and `docs/DEVLOG.md` (2026-11-17) have the details.

## 13. search_index_manager::create_index on the macOS core

`search_tools.h` says `search_index_manager::create_index()` is "OK to call from any thread". On the Mac core 2.26 it isn't:
**create a custom index on the main thread only.** Off main it crashes the app with a deliberate bugcheck,
`FB2K_BUGCHECK__ENSURE_MAIN_THREAD`.

- The custom index's constructor first constructs a callback base that registers itself in a set. That set's add and its
  remove both call `core_api::ensure_main_thread`.
- So the index's **last release belongs on main too**: dropping the last reference runs the destructor, which unregisters
  through the same check. A worker that searches an index should hold it by reference only, and hand back to main whatever
  owns it (in SimPlaylist's probe, the trial's run) without keeping a reference of its own. Otherwise the worker can end up
  dropping the last reference if main finishes first.
- Searching is still fine off main: `search_index::search()` and `test()` say any thread, and the playlist indexes
  (`create_playlist_index`, obtained on main) were searched on a worker in the same run without trouble.
- Not established: whether `add_tracks()` / `remove_tracks()` on a custom index (any thread per `search_tools.h`) are safe
  off main. SimPlaylist's U1-0 trial tests that in a launch of its own (`search_offmain`), where a crash is the answer.

**How this was established.** SimPlaylist's U1-0 search trial (probe build aba7a9b2, 2026-12-14) built Shape U's custom
index with `create_index` on its serial queue. All four search launches crashed:
- Each crash report's faulting thread was the queue `jl.search.probe`, inside the block that made that call.
- Decoded (`07_DEBUGGING.md`, 4.5), each report's frames spell `FB2K_BUGCHECK__ENSURE_MAIN_THREAD`.
- Read from the core 2.26's code (arm64): the check is `core_api::ensure_main_thread` at +0x74784 (its literals
  `"FB2K_BugCheck: "` and `"ensure_main_thread"`). The custom index's constructor is at +0x13b68c. Its callback base, at
  +0x738e68, registers through the set whose add and remove call the check (+0x33a7a0 to +0x33a868).

Moving every `create_index` and every last release to main is the fix (SimPlaylist `docs/DEVLOG.md`, 2026-12-14). Not yet
measured in a run that ended. Other core versions and Windows may differ.

## Best Practices

1. **Always use anonymous namespaces** for service implementations
2. **Generate unique GUIDs** for each service, config namespace, and preference page
3. **Handle exceptions** at SDK boundaries - never let exceptions escape
4. **Use main thread** for all UI updates and most SDK calls
5. **Check playback state** before accessing playback data
6. **Use cfg_var** for all persistent settings
7. **Clean up in on_quit()** - save state, close files, stop threads
