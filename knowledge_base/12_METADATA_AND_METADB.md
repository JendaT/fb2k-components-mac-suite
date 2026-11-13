# Metadata and metadb Operations

This document covers how foobar2000 handles track metadata, the metadb system, and how to programmatically trigger metadata reload.

## 1. Overview

The **metadb** (metadata database) is foobar2000's central system for storing and caching track information. Every track in foobar2000 is represented by a `metadb_handle_ptr` which provides access to cached metadata.

### Key Components

| Component | Purpose |
|-----------|---------|
| `metadb_handle_ptr` | Smart pointer to a track's database entry |
| `file_info` | Contains all metadata tags + technical info |
| `metadb_io` | Service for reading/writing metadata |
| `metadb_io_v2` | Extended service with async operations |

## 2. What Happens When Tracks Are Added

When tracks are added to a playlist:

1. Files are passed through `playlist_incoming_item_filter`
2. `metadb_io::load_info_multi()` or `load_info_async()` is called
3. Input decoders read file tags (ID3, Vorbis comments, etc.)
4. Results cached in metadb (memory + persistent database)
5. Playlist callbacks fire with `metadb_handle_ptr` objects

### Storage Location

- In-memory cache within metadb handles
- Persistent database files in `~/Library/foobar2000-v2/`

## 3. Accessing Metadata

### Pattern 1: Async (for UI, non-blocking)

```cpp
file_info_impl info;
track->get_info_async(info);  // Returns cached data immediately

double duration = info.get_length();
int samplerate = info.info_get_int("samplerate");
const char* codec = info.info_get("codec");
```

### Pattern 2: Reference (for extraction)

```cpp
metadb_info_container::ptr info;
track->get_info_ref(info);
if (info.is_valid()) {
    const file_info& fi = info->info();
    const char* artist = fi.meta_get("artist", 0);
    int tracknum = fi.meta_get_int("tracknumber");
}
```

### Pattern 3: Title Formatting

```cpp
titleformat_object::ptr script;
static_api_ptr_t<titleformat_compiler>()->compile_safe(script, "%artist% - %title%");

pfc::string8 result;
track->format_title(nullptr, result, script, nullptr);
```

## 4. Triggering Metadata Reload

### Option A: Built-in Context Menu Command

```cpp
#include <SDK/menu_helpers.h>

metadb_handle_list tracks;
// ... populate tracks ...

// Same as right-click -> "Reload info"
standard_commands::context_reload_info(tracks);
```

### Option B: metadb_io_v2 (Full Control)

```cpp
#include <SDK/metadb.h>

metadb_handle_list tracks;
// ... populate tracks ...

metadb_io_v2::get()->load_info_async(
    tracks,
    metadb_io::load_info_force,      // Force re-read from file
    core_api::get_main_window(),
    metadb_io_v2::op_flag_background,  // No modal dialog
    completion_notify_ptr()          // Optional callback
);
```

### Load Info Types

| Type | Behavior |
|------|----------|
| `load_info_default` | Use cached if available |
| `load_info_force` | Always re-read from file |
| `load_info_check_if_changed` | Re-read only if file timestamp changed |

### Operation Flags

| Flag | Effect |
|------|--------|
| `op_flag_background` | Run in background, no modal progress dialog |
| `op_flag_delay_ui` | Delay UI updates until operation complete |

## 5. Practical Example: Reload Selected Tracks

```cpp
void reloadSelectedTrackInfo() {
    auto pm = playlist_manager::get();
    t_size playlist = pm->get_active_playlist();

    metadb_handle_list tracks;
    pm->playlist_get_selected_items(playlist, tracks);

    if (tracks.get_count() > 0) {
        // Background reload - no modal dialog
        metadb_io_v2::get()->load_info_async(
            tracks,
            metadb_io::load_info_force,
            core_api::get_main_window(),
            metadb_io_v2::op_flag_background,
            nullptr
        );
    }
}
```

## 6. Receiving Metadata Change Notifications

Register a `metadb_io_callback` to be notified when metadata changes:

```cpp
class my_metadb_callback : public metadb_io_callback {
public:
    void on_changed_sorted(metadb_handle_list_cref items, bool fromhook) override {
        // Items' metadata has been updated
        // Refresh UI displays as needed
    }
};

static service_factory_single_t<my_metadb_callback> g_my_callback;
```

For playlist-specific notifications, use `playlist_callback_single::on_items_modified()`.

## 7. Dispatching Refresh Notifications

If your component provides custom title-formatting fields via `metadb_display_field_provider`, you MUST call `dispatch_refresh()` when your data changes:

```cpp
metadb_handle_list changed_items;
// ... populate with affected tracks ...

metadb_io::get()->dispatch_refresh(changed_items);
```

Without this, playlists and other UI won't update to reflect your changes.

## 8. Thread Safety

| Operation | Thread Safety |
|-----------|---------------|
| `get_info_async()` | Safe from any thread |
| `format_title()` | Safe for reading |
| `metadb_v2::queryMulti()` | Any thread; answers on the thread that asks (see section 10) |
| `metadb_v2::queryMultiParallel()` | Any thread; answers on many host threads at once (see section 10) |
| `load_info_async()` | Main thread only |
| `dispatch_refresh()` | Main thread only |
| Playlist operations | Main thread only |

## 9. Common Metadata Fields

### Tags (via `meta_get`)

- `artist`, `album`, `title`, `date`, `genre`
- `tracknumber`, `discnumber`, `totaltracks`
- `album artist`, `composer`, `performer`

### Technical Info (via `info_get`)

- `samplerate` - Sample rate in Hz
- `channels` - Number of audio channels
- `bitrate` - Bitrate in kbps
- `codec` - Codec name string
- `encoding` - Encoding type (lossy/lossless)

### Duration

```cpp
double seconds = info.get_length();
```

## 10. metadb_v2 batch reads

Since foobar2000 2.0, `metadb_v2` (`SDK/metadb.h`) reads the info of many tracks in one call, where `format_title` or
`get_info_ref` is one database query per track. Learned in SimPlaylist's group detection, which reads every track of a playlist
for its header, subgroup and length: `extensions/foo_jl_simplaylist_mac/src/Integration/GroupDetectionService.mm`, and that
component's `docs/GROUP_SUBGROUP_DETECTION.md`.

### The calls

| Call | Answers | For |
|---|---|---|
| `queryMulti(items, cb)`, or `queryMulti_(items, lambda)` | `onInfo(idx, rec)` for each track, on the thread that asked | A few hundred tracks on main, or a reader on a thread of its own |
| `queryMultiParallel(items, cb)`, or `queryMultiParallel_` / `queryMultiParallelEx_<T>` | `onInfo(idx, rec, ctx)` from many host threads at once; `Ex_` makes one `T` per thread | Thousands of tracks, off main |
| `formatTitle_v2(...)`, or `handle->formatTitle_v2_(rec, hook, out, script, filter)` | | A title formatted from the record, with no database access |

- `rec_t` is `metadb_v2_rec_t`: `info` and `infoBrowse` (`metadb_info_container::ptr`). A track's length is
  `rec.info->info().get_length()`.
- Answers can come in any order: go by `idx`. Give each track its own output slot, so parallel answers share nothing.
- `metadb_v2::tryGet(ptr)` fails on a host before 2.0: read with `format_title` and `get_length` per track there.
- "On the thread that asked" for `queryMulti` is what SimPlaylist relies on (its batch read writes one shared buffer with no
  lock, and the shadow check below found no mismatch); the SDK's comment doesn't say it.

```cpp
metadb_v2::ptr metadb;
if (metadb_v2::tryGet(metadb)) {
    titleformat_object::ptr script;  // compiled once, used by every host thread
    static_api_ptr_t<titleformat_compiler>()->compile_safe(script, "%album artist% - %album%");
    std::vector<std::string> headers(handles.get_count());
    std::vector<double> lengths(handles.get_count(), 0);
    struct PerThread { pfc::string8 buffer; };
    metadb->queryMultiParallelEx_<PerThread>(handles, [&](size_t i, const metadb_v2::rec_t &rec, PerThread &t) {
        handles[i]->formatTitle_v2_(rec, nullptr, t.buffer, script, nullptr);  // handles: a metadb_handle_list
        headers[i] = t.buffer.c_str();
        lengths[i] = rec.info.is_valid() ? rec.info->info().get_length() : 0;
    });
}
```

### A handle with no info

Its answer still comes, with `rec.info` empty. `formatTitle_v2` on that record gives what `format_title` gives for the handle,
and its length reads 0, as `get_length()` did. SimPlaylist's shadow check (S16, D102 in its v2 notes) read 80,304 tracks over 5
playlists three ways, `queryMultiParallel` and `queryMulti` with `formatTitle_v2` against a loop over `format_title` and
`get_length`: 0 mismatches, on the panel's patterns and on one pattern with tags, technical info, file stats, the path and a
function. Each playlist had 16 to 22 handles with no info, 16 of them made for paths that don't exist. No track went without an
answer.

### What it costs

Measured in a sandboxed second foobar2000 process on one Mac, a real library on a network share. Each figure is a whole
detection (compile, query, scan), so it bounds the query.

- **On main, `queryMulti`**, 126 to 265 tracks in one call: 0.4 to 3.4 ms after a restart with a warm OS cache, about 27 ms on
  tracks whose pages weren't in the OS cache, up to 60 ms OS-cold on a cold metadb.
- **Off main, `queryMultiParallel`** in 2,048-track calls: a 10,000-track list with tags nothing had read, 520 to 549 ms (about 53
  us a track); 50,000, 1,023 to 1,084 ms (about 21 us); with warm tags, 8.5 ms and 130 ms.
- **Against the per-track loop**, with warm tags: 131 ms against 366 at 50,000 tracks, 9.7 against 193 at 10,000.
- **`queryMulti` on a utility thread of its own**, 256-track calls: 89 us a track on a first read, 16 warm, queries alone.
  `queryMulti` on one thread against `queryMultiParallel` on the same first read hasn't been measured.
- **The first read of a track in a process is the cost**, and most of it is the metadb's pages: 2 to 16 us a track above with
  them in the OS cache, 50 to 240 us without, against about 1 to 3 us for a re-read in the same process (the warm figures). A
  read anywhere warms the track for every list holding it, so a timing has to say what read those tracks before it: in one run
  a 10,000-track list read in 211 ms only because an earlier read of a list holding the same tracks had paid for it on main.

### Threads and quitting

- `queryMultiParallel` runs on the host's threads, at the host's QoS and on every core. A low-priority background reader that
  should stay out of the way uses `queryMulti` on its own thread at its own QoS instead.
- Compile title-format objects once, on the thread that asks, and share them across the host's threads, as the SDK's
  `sort_by_format` does. No hook is needed unless the pattern uses `$rand` (`sort_by_format`'s `tfhook_sort`).
- Index a `metadb_handle_list` in the callback, whose `operator[]` returns a reference, not a list interface, which returns a
  reference-counted copy per call. A part of a list goes in as `pfc::list_partial_ref_t`.
- Clear reused output buffers before each call: a track without an answer would otherwise keep the last one's text.
- A call can't be stopped from outside. SimPlaylist looks at its cancel token and the shutdown gate between calls (2,048 tracks
  off main, 64 in its background reader) and holds the handles and compiled patterns in a place in the gate until its worker
  leaves. A quit with a worker inside `queryMultiParallel` waited 2.3 to 7.7 ms, and up to 70 ms on a 2,048-track first read,
  and exited clean. The SDK's own `sort_by_format` calls `aborter.check()` inside its callback instead; SimPlaylist hasn't tried
  that.

## 11. Related Documentation

- `03_SDK_SERVICE_PATTERNS.md` - Core service patterns
- `04_UI_ELEMENT_IMPLEMENTATION.md` - UI callbacks
- foobar2000 SDK: `metadb.h`, `metadb_handle.h`, `file_info.h`, `metadb_handle_list.cpp` (`sort_by_format`'s use of `metadb_v2`)
