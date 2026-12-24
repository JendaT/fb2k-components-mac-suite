# Play router and drag contract: how a JL component adopts them

**Created**: 2026-11-19 (SimPlaylist v2, step U0-2)
**Status**: Handover doc for the TIDAL, Cloud Streamer and plorg sessions
**Source**: main at simplaylist-v2.0.0 (8ebce19d)
**Headers owned by**: dev/simplaylist. Never edit them in another branch; send change requests.
**Related**: `shared/JLPlayRouterCore.h`, `shared/JLPlayRouter.h`, `shared/jl_pasteboard.h`; `docs/design/2026-10-30-sources-search-playlists.md` (master design, sections 4, 5 and 8)

Written for a Claude session that has never seen SimPlaylist's code. Line numbers are hints (`~:N`); find code by name. `Dnnn` labels are SimPlaylist v2's decision numbers. Its decision log is not in the repo, so every rule is stated here in full.

SimPlaylist's own use, in main at simplaylist-v2.0.0 (8ebce19d), as an example to read with `git show 8ebce19d:<path>`:
- `extensions/foo_jl_simplaylist_mac/src/Integration/PlayRouterService.mm`: the one Instance (`makeHooks` ~:102, `instance` ~:147), a Show's origin (`showTracksAt` ~:277).
- `extensions/foo_jl_simplaylist_mac/src/Integration/DragSourceBuilder.mm`: the entity writer (`dragEntitiesOf` ~:64).
- `extensions/foo_jl_simplaylist_mac/src/UI/SimPlaylistDropPayload.mm`: the reader order (`payloadFromPasteboard:` ~:157).

---

## 0. What an adopter gets

1. **The play router.** With Browsing on, a double-click in a source browser never writes a user playlist. The list goes into a playlist called Now Playing and plays there, with one undo point. A Show puts a list into a playlist called Browser. Playing from the Browser copies it into Now Playing, so the Browser itself never plays. With Browsing off, the router does nothing at all and your component behaves exactly as today.
2. **The drag contract.** A drag carries its tracks as an ordered entity list. The drop keeps the drag's order and each track's exact subsong, whichever JL component receives it.
3. **One switch for the suite.** SimPlaylist owns it and shows it. You read it; you never show or write it.

---

## 1. Taking the headers

**Files:**
- `shared/JLPlayRouterCore.h`: pure C++20, with no SDK.
- `shared/JLPlayRouter.h`: the SDK binding. It includes the core.
- `shared/jl_pasteboard.h`: Objective-C++ with ARC, Foundation and AppKit only.
- Later: `shared/jl_source_api.h` and `shared/jl_source_contract.h`. The draft lands at SimPlaylist step U1-1 and is frozen at U3-3.

**Check before you take them:** `grep -c '"jl.browsing.enabled"' shared/JLPlayRouterCore.h` must print 1. Never take a copy that reads `jl.browsing.mode`. That would turn Browsing on for anyone whose profile tested SimPlaylist's phase 7.

**How:**
1. Work on a branch of its own, `feature/<name>-router`, so your component's other work can still merge and release.
2. Take the headers by rebasing onto main at or after 8ebce19d (simplaylist-v2.0.0), which has them, instead of copying them byte for byte.
3. Merge to main only after SimPlaylist 2.0 is on main. SimPlaylist 2.0.0 is on main (8ebce19d), so this holds.
   - Rebase onto main first, so the headers are main's own.
   - Before `ff-merge.sh`, `git diff origin/main -- shared/JLPlayRouter.h shared/JLPlayRouterCore.h shared/jl_pasteboard.h` must be empty.
4. If main's copy of a header differs from yours at rebase time, stop and ask your user. The SimPlaylist orchestrator supplies the new copy with the user's approval.

**Build needs:**
- **C++20** (gnu++20): the core uses defaulted `operator==` (`Origin` ~:304, `QueueEntry` ~:705, `QueueStep` ~:714).
  - This holds for your tests too. TIDAL's, Cloud's and plorg's `Scripts/run_tests.sh` compile with `-std=c++17` today. Compile every test that includes a router header with `-std=c++20`. Under C++17 the defaulted `operator==` compiles only as an extension, with `-Wc++20-extensions` warnings.
- **Objective-C++ with ARC** for `jl_pasteboard.h`. Its `#error` (~:53) refuses anything but Objective-C++. ARC is assumed, not checked, so every file that includes it must build with `CLANG_ENABLE_OBJC_ARC`. Every JL generator turns it on.
- Include path from `src/<dir>/`: `"../../../../shared/JLPlayRouter.h"`. The headers add no compile unit.
- **At run time**, foobar2000 2.0's `playlist_manager_v5`. Without it the Instance logs "Browsing needs playlist GUIDs (foobar2000 2.0), so it stays off" and does nothing.

---

## 2. The play router, step by step

### 2.1 One Instance, in one .mm, behind your own service

Put one `jl_router::Instance` in one new .mm. It is the only file that makes one, and the only file that calls `instance()` or reads `g_quitting`: both sit in its anonymous namespace, so no other file can see them.

The .mm also exports a small **service**, declared in a header of its own. The service takes only your own types and plain SDK types. Every other file (your initquit, your browser controller, your completions) calls the service, never `instance()`. A `jl_router` type in an exported signature would break the nm gate (section 2.3). SimPlaylist's model is `src/Integration/PlayRouterService.h`: `stopPlayRouter`, `browsingOn`, `browsingChanged`, `showTracksAt`, `queueTracksAt` and `playFromBrowserAt` take SimPlaylist's own types or plain ones. That header also returns `jl_router` types from `roleOfIndex` and `originOfIndex`. A return type is not part of a function's mangled name, so nm stays at 0, but don't copy that: keep your header free of router types.

```objc
// src/Integration/<Name>PlayRouter.h: the router as the rest of your code sees it. No jl_router or jl_pb type here.
#pragma once
#include "../fb2k_sdk.h"   // your SDK include: metadb_handle_list
#include <string>

struct <Name>Origin {      // the origin fields you fill (section 2.6); the .mm sets source itself
    std::string kind, label, query, entity;
};
enum class <Name>RouteResult { Done, Refused, NoRole, Locked };   // jl_router::Result, as your own type

void <name>RouterStart();      // from your initquit's on_init
void <name>RouterStop();       // FIRST thing in on_quit
bool <name>RouterQuitting();   // true from <name>RouterStop on. Any thread
bool <name>BrowsingOn();       // mode 1 now: one configStore read; false once quitting. Main
void <name>BrowsingChanged();  // any thread
<Name>RouteResult <name>Play(const metadb_handle_list &items, size_t start, const <Name>Origin &origin, bool single);
<Name>RouteResult <name>Show(const metadb_handle_list &items, const <Name>Origin &origin);
<Name>RouteResult <name>Queue(const metadb_handle_list &items);
<Name>RouteResult <name>PlayNext(const metadb_handle_list &items);
<Name>RouteResult <name>AddToCurrent(const metadb_handle_list &items);
```

```objc
// src/Integration/<Name>PlayRouter.mm
#include "<Name>PlayRouter.h"
#include "../../../../shared/JLPlayRouter.h"
#include "ComponentInfo.h"   // JL_COMPONENT_FILE

namespace {
std::atomic<bool> g_quitting{false};

jl_router::Hooks makeHooks() {
    jl_router::Hooks hooks;   // every null hook is configStore's or the SDK's
    hooks.log = [](const std::string &line) { FB2K_console_formatter() << "[<Name>] " << line.c_str(); };
    hooks.changed = [](bool on) { FB2K_console_formatter() << "[<Name>] router: Browsing " << (on ? "on" : "off"); };
    return hooks;
}

// Heap-held and never freed: a hop or the Browser lock can still ask after on_quit, and the Instance's own flag
// answers then.
jl_router::Instance &instance() {
    static jl_router::Instance *router = new jl_router::Instance(makeHooks());
    return *router;
}

<Name>RouteResult ours(jl_router::Result result) {
    switch (result) {
        case jl_router::Result::Done: return <Name>RouteResult::Done;
        case jl_router::Result::NoRole: return <Name>RouteResult::NoRole;
        case jl_router::Result::Locked: return <Name>RouteResult::Locked;
        case jl_router::Result::Refused: break;
    }
    return <Name>RouteResult::Refused;
}

jl_router::Origin routerOrigin(const <Name>Origin &from) {
    jl_router::Origin origin;
    origin.source = JL_COMPONENT_FILE;
    origin.kind = from.kind;
    origin.label = from.label;
    origin.query = from.query;
    origin.entity = from.entity;
    return origin;
}
}  // namespace

void <name>RouterStart() { instance().start(); }
void <name>RouterStop() { g_quitting = true; instance().stop(); }
bool <name>RouterQuitting() { return g_quitting; }
bool <name>BrowsingOn() { return !g_quitting && instance().router().browsingOn(); }
void <name>BrowsingChanged() { instance().browsingChanged(); }

<Name>RouteResult <name>Play(const metadb_handle_list &items, size_t start, const <Name>Origin &origin, bool single) {
    if (g_quitting) return <Name>RouteResult::Refused;
    return ours(instance().router().play(items, start, routerOrigin(origin),
                                         single ? jl_router::Context::Single : jl_router::Context::List));
}
// <name>Show, <name>Queue, <name>PlayNext and <name>AddToCurrent the same way: Refused once quitting, then
// instance().router().show(items, routerOrigin(origin)), addToQueue(items), playNext(items) or addToCurrent(items).
```

- **The `changed` hook's line** shows in the console which mode your router applied, once at the start hop and again after each change. Section 4's check reads it.
- **Testing the origin builder** (section 5): your tests can't compile this .mm or the service header, because both need the SDK. So split two pieces out into `src/Core`:
  - `<Name>Origin` goes in an SDK-free header, which the service header includes.
  - `routerOrigin` goes in a second header, as a `static inline` function. That gives it internal linkage, so nothing is exported. This header includes only `JLPlayRouterCore.h` (pure C++20), the first header and `ComponentInfo.h`. Only the router .mm and the test include it.

**`start()`**, called from `on_init` on main (through `<name>RouterStart()`). Its work runs one main-queue hop later, so every component's `on_init` runs first:
- It registers a configStore notify on the switch.
- It applies the mode.
- It runs once only.

**`stop()`**, called first in `on_quit` (through `<name>RouterStop()`), before your own services shut down and while configStore and the playlist manager still exist:
- It takes the Instance's lock off the Browser.
- It releases the notify and the playlist callback.
- No hop of the Instance runs afterwards.

**Other members:**
- `browsingChanged()` re-applies the mode one hop later. Any thread may call it, and calling it twice does no harm.
- `router()` gives the verbs (main thread).
- `appliedOn()` gives the mode as the last apply read it.
- `installedLock()` returns the lock this Instance installed, or null.

**What the Router does not check:** its verbs don't check `stop()`. After `on_quit` nothing may call them. Your service's verbs return `Refused` once `g_quitting` is set (the sample above). Every completion of yours that could write a playlist (an API callback, a `process_locations_notify`) calls `<name>RouterQuitting()` first and writes nothing when it is true. SimPlaylist does the same: its `stopPlayRouter` clears the cached mode its verbs check (`PlayRouterService.mm` ~:194). `appliedOn()` keeps its last value after `stop()`, so don't use it as that flag.

### 2.2 Hooks

| Hook | Default when null | Adopter |
|---|---|---|
| `readInt(key, fallback)` | `configStore::getConfigInt` | leave null in release builds (section 4) |
| `readGuid`, `writeGuid`, `readString`, `writeString` | configStore, GUIDs as 8-4-4-4-12 upper-case text | leave null |
| `start(playlist, item)` | `playlist_execute_default_action` on Now Playing | leave null |
| `log(line)` | console, prefixed "[JL router] " | set it, with your component's prefix |
| `mark(Mark, a, b)` | none | optional, for your own instrumentation |
| `changed(on)` | none | called on main after each apply, in both modes. Set it to log the mode applied (section 2.1's sample, section 4's check); it may also refresh a menu |

SimPlaylist sets more hooks than an adopter needs:
- a `readInt` that hides Browsing in 2.0 and lets its probe pin the mode;
- config through its own store helpers;
- a probe recorder for `start`.

Don't copy those.

### 2.3 Header hygiene and the nm gate (D218)

Every adopter compiles its own copy of the headers into its own bundle. If the bundle exported a `jl_router` or `jl_pb` symbol, the dynamic loader could merge two components' inline functions into one, and versions would mix. The headers prevent this with `#pragma GCC visibility push(hidden)` and an inline namespace `v1`. You must not undo that:

- **One Instance per component, in one .mm.**
- **No `jl_router` or `jl_pb` type in the signature of any function or global with default visibility.** Use router and pasteboard types only inside function bodies and anonymous namespaces: the router .mm's, and the methods that write or read a drag. The rest of your code calls the service of section 2.1, which takes your own types and plain SDK types. SimPlaylist's first build with `jl_router::Role` parameters exported 4 such symbols. Its service now takes its own `PanelRole` instead.
- **Gate, after every build:** `nm -gU -C <component binary> | grep -cE 'jl_router|jl_pb'` must print 0. The binary is `build/Release/<file>.component/Contents/MacOS/<file>`.
- Don't add mutable inline variables, static members or Objective-C classes to code that holds router state.

SimPlaylist's `Scripts/check_shared_versions.sh` proves that two builds of `JLPlayRouterCore.h`, and two of `jl_pasteboard.h`, at different versions, coexist in one process. No check loads two builds of `JLPlayRouter.h`, the SDK binding; it relies on the same pragma and inline namespace, and on the nm gate. You don't run the script. The headers' versioning rule is the reason you never edit them:
- a change in behaviour bumps `kRouterVersion` or `kPasteboardVersion`;
- a change to a layout or a signature also bumps the inline namespace.

### 2.4 What the Instance does on its own

**Mode 0 (Browsing off):** the start hop registers the notify and reads the mode. Nothing else happens:
- no playlist callback;
- no property read or write;
- no playlist created;
- no lock;
- no key written.

Every verb returns `Refused` after one read of the mode.

**Mode 1 (Browsing on):**
- It registers a playlist callback (created, removing, removed, reordered).
- It resolves both roles. This may write the owner record keys `jl.browsing.owner.browser`, `jl.browsing.owner.nowplaying` and `jl.browsing.owner.copies`, and that is legitimate.
- It installs the **Browser lock**.

**The Browser lock:**
- Its mask is `filter_default_action` (bit 6) alone. Its name is "JL Browser: plays in Now Playing (router 1)".
- The first component that needs it and finds no lock installs it. With SimPlaylist and your component both in mode 1, there is exactly one.
- Its `execute_default_action` reads the Browser's tracks and origin, returns true, and forks into Now Playing one hop later. So any `playlist_execute_default_action` on the Browser (yours, the core's, another component's) plays in Now Playing.

**Playlists with roles:**
- Each is created only in mode 1 and only when needed (a Play, a Show), at the end of the tab list, and never activated.
- Each carries a role property and an origin property (GUIDs `jl_router::kRoleProperty`, `jl_router::kOriginProperty`).
- Each is found by its recorded owner GUID, never by name.
- A playlist duplicated with its properties also carries the role tag. The Router treats it as an ordinary playlist, a "copy", and never writes it.

### 2.5 The verbs

All are on `instance().router()`, which only the router .mm calls. Your service wraps each one (section 2.1: `<name>Play`, `<name>Show`, `<name>Queue`, `<name>PlayNext`, `<name>AddToCurrent`). Each runs on the main thread and returns `Refused` in mode 0. `Items` is `metadb_handle_list`. Build handles on main with `metadb::get()->handle_create(location, subsong)` (SDK `metadb.h` ~:322). Seed your metadata cache first, so the first info read doesn't wait on the network.

| Verb | Does | Returns |
|---|---|---|
| `play(items, start, origin, Context::List \| Single)` | Now Playing found or created. Undo point, clear, add (`Single`: only `items[start]`), origin, focus, start at `start`. | `Done`; `Refused` (mode 0, `start` out of range); `NoRole` (no Now Playing could be made); `Locked` (a lock on Now Playing blocks add or remove) |
| `show(items, origin)` | Browser found or created. Undo point, clear, add, origin with a fresh generation. The Browser is **not** activated. | `Done`; `Refused` (mode 0, empty list); `NoRole`; `Locked` |
| `addToQueue(items)` | each track to the end of the queue **by handle** | `Done`; `Refused` (mode 0, empty) |
| `playNext(items)` | reads the queue, flushes it, adds these tracks by handle, then puts the old entries back | `Done`; `Refused` |
| `addToCurrent(items)` | the classic append as an explicit verb: undo point, then to the end of the active playlist | `Done`; `Refused` (mode 0, empty, no active playlist, or the active playlist is the Browser); `Locked` (blocks adds) |
| `save(playlist, name)` | the playlist's tracks into a new playlist at the end, not tagged and not activated | its index, or none |

Reads: `find(Role)`, `roleOf(playlist)` and `origin(playlist)`. Each returns none in mode 0, with nothing read but the mode. `forkFromBrowser` is the lock's verb and SimPlaylist's own Play's. An adopter doesn't call it.

**Context:** `List` means the list plays on. `Single` means only that track goes into Now Playing, as with one Mixcloud mix.

### 2.6 Origins

An origin is a role playlist's second property: where its list came from. SimPlaylist's band shows "Playing from <label>". Your code fills your own `<Name>Origin` (kind, label, query, entity), and the router .mm builds this from it (`routerOrigin` in section 2.1):

```objc
jl_router::Origin origin;
origin.source = JL_COMPONENT_FILE;   // the component file name: "foo_jl_tidal", "foo_jl_cloud_streamer"
origin.kind = "album";               // search, album, playlist, artist, favorites, ...
origin.label = "<what the band shows>";
origin.query = "<the search text>";  // optional, for kind "search"
origin.entity = "<your id for the list>";  // optional
```

- **`source` is the component file name**, as SimPlaylist writes it (`JL_COMPONENT_FILE` in `showTracksAt` ~:294, which uses kind "playlist" and the playlist's name as label).
- Text fields must be valid UTF-8 with no NUL. Otherwise the origin is written without its text fields.
- The label is cut to 256 bytes on a character boundary. The whole encoded origin is at most 4096 bytes.
- You never set `via`, `gen`, `count` or `order`. The Router fills them.

### 2.7 Rules

1. **Decide at the moment of the action.** Read the mode with your service's `<name>BrowsingOn()`, which is `instance().router().browsingOn()`: one configStore read. Then branch. Mode 0 runs today's code unchanged.
2. **In mode 1, never write a role playlist yourself.** Don't insert into, clear, sort, rename or lock the Browser or Now Playing outside the verbs. Your classic "append to the active playlist" becomes `<name>AddToCurrent` (the router's `addToCurrent`), which refuses the Browser.
3. **Never write the role or origin properties, the owner keys, or the switch.**
4. **No fallback in mode 1.** When a verb returns `Refused`, `NoRole` or `Locked`, write nothing else. Say so in your status line or the console, and never fall back to the classic append. SimPlaylist's own Play from the Browser does the same: a fork that didn't run starts nothing (`PlaylistCommands.mm`, `startPlay:in:fromBrowser:`).
5. **Locks without bit 6.** Your own playlist locks never include `filter_default_action`. The SDK takes one lock per playlist (`playlist_lock_install` returns false on a playlist that has one). So never install a lock on a playlist that carries the role property: check `playlist_manager_v2::get()->playlist_have_property(index, jl_router::kRoleProperty)` (SDK `playlist.h` ~:425). This works in any mode and reads no data. Otherwise the Browser lock can't go on, and a Play there wouldn't fork.
6. **Don't activate the Browser.** An active Browser could be started in place by the transport's Play, which no lock sees.
7. **Main thread only** for verbs and reads. `<name>BrowsingChanged()` and `<name>RouterQuitting()` are the calls any thread may make.
8. **Nothing after `stop()`** (section 2.1).

---

## 3. The drag contract (`jl_pasteboard.h`)

### 3.1 The format

**The type:** `jl_pb::kEntities` = `com.foobar2000.jl.entities`.

**The value** is an array of entity dictionaries, held as a property list. A writer may put the whole list on one pasteboard item. SimPlaylist puts it on item 0, written eagerly (never promised), with no plain text.

| Key | Type | Meaning |
|---|---|---|
| `v` | number | the writer's `kPasteboardVersion` (1). Later versions may add keys, never change these |
| `drag` | string | the drag's id (`newDragId()`), the same on every entity of one drag |
| `ord` | number | the entity's place in the drag, from 0 |
| `src` | string | the writer's GUID as text. For a drag, the dragging component's; for a search result row, the provider's |
| `kind` | string | "track", "album", "playlist", ... Readers may show it; the read doesn't depend on it |
| `id` | string | optional: the source's own id |
| `loc` | string | optional: a foobar2000 location |
| `sub` | number | optional, 0 when absent: the subsong |
| `locs` | array | optional: a container's contents in order, each `{loc, sub?}` |

**Allowed schemes** (`isAllowedLocation`): `file://`, `mac-volume://`, `tidal://`, `soundcloud://`, `mixcloud://`, `http://`, `https://`. Each is lower case with something after the `://`. Anything else is rejected and counted.

SimPlaylist's `src` is its layout element GUID as `pfc::print_guid` writes it: upper case, no braces (`componentGuidText`).

### 3.2 Writing

```objc
std::vector<jl_pb::Entity> entities;
for (NSUInteger i = 0; i < tracks.count; i++) {
    jl_pb::Entity e;
    e.source = sourceGuidText;   // your component's (or provider's) GUID as text
    e.kind = @"track";
    e.identifier = trackId;      // optional
    e.location = location;       // foobar2000 location
    e.subsong = 0;
    e.ordinal = i;
    entities.push_back(e);
}
NSArray *plist = jl_pb::entitiesPlist(jl_pb::newDragId(), entities);
[item setPropertyList:plist forType:jl_pb::kEntities];   // on ONE item, eagerly
```

- **A container** (an album) is one entity with `contents` set to an array of `@{@"loc": ..., @"sub": @0}` in order, plus kind "album".
- **An entity with no `loc` and no `contents`** takes its item's `public.url` at the reader.
- **Put the whole list on one item.** Table views ask for one writer per row, so put the list on the first dragged row's item and none on the others. Then no drag id has to be shared across calls.
- **Write it eagerly and never wait while building it.** A promised value or a network wait would stall the drop target on main.
- **Keep your other types** (`public.url`, plain text, any legacy type) as long as older receivers need them.

### 3.3 Reading

- **Hover:** `jl_pb::hoverHasOrderedTypes(types)` reads no data, so no source's data provider runs while the drag moves. It is true for `kEntities` and for the legacy TIDAL type. A receiver that reads only entities checks `[types containsObject:jl_pb::kEntities]` instead.
- **Drop:** `jl_pb::readEntities(pasteboard)` returns `std::optional<OrderedDrop>`:
  - `nullopt` when no item declares `kEntities`;
  - otherwise `locations` and `subsongs` (index-aligned, in the drag's order);
  - `allLocal` (true when every location is `file://` or `mac-volume://`);
  - `legacyTidal` (item 0 also declares the legacy TIDAL type);
  - `rejected` (the count left out).
  - An empty `locations` means go on to your next type.
- **What `readEntities` does:**
  - it reads every item's array in item order;
  - it keeps the first drag id and drops entities of another drag;
  - it drops duplicate ordinals and sorts by ordinal;
  - it expands containers in place.
- **Limits:**
  - property-list classes only;
  - at most `kMaxEntities` (1,000,000) entities, and at most that many locations once containers are expanded. Over that, the whole drag is refused.
- **Legacy TIDAL rows:** `jl_pb::readLegacyTidal(pasteboard)` reads item 0's `com.foobar2000.tidal.browser.rows`. It stays until TIDAL has shipped entities.
- **Logging:** the header logs nothing. Log counts only, never a location.

### 3.4 Adding what was dropped (SimPlaylist's order, D219)

1. **A drag from inside your own process** (a capture): your own path, unchanged.
2. **Entities, with `allLocal`:** `handle_create(location, subsong)` for each one, in order, then insert. This keeps exact paths and subsongs and doesn't expand cue sheets. SimPlaylist: `SdkPlaylistHost::tracksFromLocations` ~:676.
3. **Entities, otherwise:** every location, local ones included, goes in order through **one** `process_locations_async` with `op_flag_no_filter`, which means no presort and no duplicate removal (SDK `playlist.h` ~:846). SimPlaylist adds `op_flag_delay_ui | op_flag_background` (`PlaylistImport.mm`, `startImport` ~:106). In this path a local subsong other than 0 is not kept.
4. **At completion:**
   - find the target again by GUID;
   - check its lock (`filter_add`);
   - make an undo point;
   - insert, and check the return (`SIZE_MAX` means refused).
   SimPlaylist's `SimPlaylistImportNotify::on_completion` (`PlaylistImport.mm` ~:35) is a model.
5. Then your own types, then the legacy TIDAL rows, then everything else as today.

---

## 4. The switch

- **The key:** configStore int `jl.browsing.enabled` (`jl_router::kModeKey`). It is 1 for Browsing on. Absent, 0 or any other value means off.
- **The old key no longer counts.** SimPlaylist's step P9-1 renamed it from `jl.browsing.mode`, before any release. A profile that holds the old key at 1 from testing stays off in every component, with no write to that profile.
- **SimPlaylist owns the key.** Only SimPlaylist writes it, and only from its own UI.
  - **SimPlaylist 2.0** hides Browsing (`kBrowsingOffered = false` in `src/Core/BrowsingOffered.h`). Its router reads the switch as 0 without reading the store (probe builds excepted), and nothing writes the key.
  - **SimPlaylist 2.1**, with unified search, brings Browsing back. A Preferences card, an inline prompt in its search element, and the band's Turn On write the key and call its own `browsingChanged()`. It is not built yet.
- **Adopters show no switch and never write the key.** With default Hooks your router reads the store directly, so it follows SimPlaylist's write. Until SimPlaylist 2.1, a profile is in mode 0 for you, and your component behaves exactly as today, unless the profile already holds `jl.browsing.enabled` at 1.
- **A profile can already hold the key at 1.** One SimPlaylist dev build could write it: at d37c8520 (step P9-1) the welcome sheet's Done still wrote the new key, until f0347cfa took that write out. SimPlaylist reads 0 on such a profile anyway, because its `readInt` hook goes through `kBrowsingOffered`. Your router with default Hooks reads 1 there and runs in mode 1 while SimPlaylist stays in mode 0: the split the debug override below describes.
  - **The check:** before any mode-0 hands-on test, the console must show your `changed` hook's line "router: Browsing off" (section 2.1). If it shows "on", stop and ask your user, and run the mode-0 test on another profile. Your code never writes the key to clear it.
- **Debug override, for testing mode 1 before 2.1:**
  - Debug builds only (`#if DEBUG`; the generators define `DEBUG=1` in Debug).
  - The `readInt` hook returns 1 for `jl_router::kModeKey` when an environment variable is set:

    ```objc
    #if DEBUG
        if (const char *force = getenv("<NAME>_ROUTER_FORCE_ON"); force && strcmp(force, "1") == 0) {
            hooks.readInt = [](const char *key, int64_t fallback) -> int64_t {
                if (key && strcmp(key, jl_router::kModeKey) == 0) return 1;
                return fb2k::configStore::get()->getConfigInt(key, fallback);
            };
        }
    #endif
    ```

  - Use it only on a **throwaway profile**, never the daily one. The environment variable only reaches foobar2000 when it is launched from a terminal.
  - SimPlaylist's sandbox points foobar2000 at another profile folder with `HOME` and `CFFIXED_USER_HOME` (`Scripts/probe_sandbox.sh`, launch ~:2014-2022). Setting up such a profile is for you and your user to agree.
  - With the override on, your component is in mode 1 while SimPlaylist 2.0 stays in mode 0. The role playlists your router makes then look like ordinary playlists in SimPlaylist. Release builds contain no `readInt` hook.

---

## 5. What every adopter shows before merging

1. `./Scripts/build.sh` prints `BUILD SUCCEEDED`, and your tests pass. They include:
   - your plan table;
   - your origin builder (source equals your `JL_COMPONENT_FILE`);
   - a row checking `std::string_view(jl_router::kModeKey) == "jl.browsing.enabled"` (or `strcmp(...) == 0`). `kModeKey` is a `const char *`, so a bare `==` against the literal compares pointers.
   - The tests that include a router header compile with `-std=c++20` (section 1).
2. `nm -gU -C <binary> | grep -cE 'jl_router|jl_pb'` prints 0.
3. The diff of the headers against main at simplaylist-v2.0.0 (8ebce19d) is empty.
4. A hands-on check with your user in a release build (mode 0) shows nothing changed. First the console shows "router: Browsing off" (section 4's check). The appendices list each component's steps.
5. **If your user can't test:** use a temporary in-app self-test in a debug build.
   - It is armed by an int config key of your own (default 0; never a `jl.*` key).
   - It runs on main after the router's start hop.
   - It prints one console line per check, with PASS or FAIL and counts, never a location or a playlist name.
   - It disarms itself when done.
   - Restart foobar2000 only with your user's go-ahead, when it is idle and nothing is playing.
   - Mode-1 checks need the debug override, so they run only on a throwaway profile.

---

## 6. Known gaps

- **Whether a configStore notify fires for another component's write** in the same process is unverified. Your verbs read the switch fresh on every call, so routing follows at once. What can lag is your Instance's playlist callback and its lock. SimPlaylist's Instance installs the Browser lock too, so a Play from the Browser still forks. Calling your service's `<name>BrowsingChanged()` when your browser panel appears is harmless (it changes nothing when called twice) and closes the gap. A lock of yours left on the Browser in mode 0 changes nothing: its default action falls through to the core's.
- **SimPlaylist uninstalled while `jl.browsing.enabled` is 1:** your router keeps routing plays to Now Playing, and no switch is left in the UI. Now Playing is then an ordinary playlist, and reinstalling SimPlaylist gives the switch back. Accepted as is; don't add a switch of your own.
- **TIDAL album drags can still wait.** An entity drop never waits on the network. Until TIDAL's legacy type goes, a drop that falls back to the legacy rows can still wait up to 10 s (`kAlbumDropWait`) on main. That happens for an album whose track list wasn't known when the drag began, in SimPlaylist 2.0 as well as 1.6.x (Appendix A, A.1 item 6).
- **Very large drags:** eager entity building is unmeasured.
- **Escaped characters in `mac-volume://`:** such a location would not resolve when imported as a URL. No writer makes one today. TIDAL and Cloud write `tidal://`, `soundcloud://`, `mixcloud://` and `https://`.
- **plorg's role-property refusal** (Appendix C) also refuses a user's duplicate of a role playlist, because the duplicate carries the tag. Accepted for now: plorg runs no router, so it can't tell a copy from the owner.

---

## Appendix A. TIDAL session

**Where:** worktree tidal-integration, branch dev/tidal-integration. It was at 4e3c6f36 when this was written, 0 ahead and 91 behind main. Follow that worktree's CLAUDE.md.
- **Fast-forward to main first.** `extensions/foo_jl_tidal_mac` is identical at 4e3c6f36 and main, so the hints below hold.
- **Then branch** `feature/tidal-router`.

**Goal:**
- TIDAL plays and queues through the play router, so with Browsing on a double-click never writes a user playlist.
- Its drags write the entity list.
- Its search is ready to become a `jl_source_provider` for SimPlaylist's search element.
- With Browsing off, everything behaves exactly as today.

**Read first:** this doc, `docs/design/2026-11-17-play-router-and-drag-contract.md`, from main at simplaylist-v2.0.0 (8ebce19d) or later.

**Headers:** section 1 of this doc covers which headers, the check, the rebase and the merge rule. Use `JLPlayRouterCore.h`, `JLPlayRouter.h` and `jl_pasteboard.h` from main at simplaylist-v2.0.0 (8ebce19d). Later come `jl_source_api.h` and `jl_source_contract.h`. TIDAL's generator is already gnu++20 with ARC.

### A.1 Adopt now

1. **One Instance**, in `src/Integration/TidalPlayRouter.mm`, with its service in `src/Integration/TidalPlayRouter.h`, as section 2.1 shows. The service is `tidalRouterStart`, `tidalRouterStop`, `tidalRouterQuitting`, `tidalBrowsingOn`, `tidalBrowsingChanged`, `tidalPlay`, `tidalShow`, `tidalQueue`, `tidalPlayNext` and `tidalAddToCurrent`, with `TidalOrigin` and `TidalRouteResult`. Every other TIDAL file calls these, never `instance()`.
   - `tidalRouterStart()` in `TidalInit::on_init` (`src/Integration/Main.mm` ~:68).
   - `tidalRouterStop()` as the first statement of `TidalInit::on_quit` (~:93), before `shutdownLookupService()` (~:104) and `[[JLTidalAPI shared] cancelAllRequests]` (~:105).
   - Default Hooks plus `log` and `changed` (section 2.1). The debug override (section 4) is `TIDAL_ROUTER_FORCE_ON=1`, on a throwaway profile only, launched from a terminal.
2. **A source GUID.** Mint one (`uuidgen`) in a TIDAL header. It is the entities' `src` (as text) and later your provider's `get_guid()`.
   - Origins use `source = JL_COMPONENT_FILE` (`"foo_jl_tidal"`, `src/Integration/ComponentInfo.h` ~:10).
   - `kind` is search, album, playlist, artist or favorites. `label` is the query, or the album, playlist or artist name.
3. **A pure plan function**, `src/Core/TidalPlayPlan.h`, with table tests. It maps (browsingOn, row kind, context, selection count) to Classic, Play(List, row), Show, Queue, PlayNext or AddToCurrent. In mode 0 it gives Classic everywhere.
4. **Handles.**
   - Seed metadata first: `[[JLTidalStreamResolver shared] seedMetadataForTracks:]` (`TidalStreamResolver.h` ~:61).
   - Then `metadb::get()->handle_create(url, 0)` on main.
   - Unseeded, each info read can wait up to 5 s (`TidalInfoReader::open`, `TidalInputDecoder.mm` ~:946, its wait ~:977-984).
   - TIDAL's browser has no web-link path: every URL it adds comes from `trackURLString` or `trackURLStringPinned` (~:85, ~:94), always `tidal://track/<id>`. `TidalLinkResolver` (`TidalInputDecoder.mm` ~:1118) handles tidal.com links pasted into foobar2000 itself, not into TIDAL's code. Nothing here changes it.
5. **Mode-1 branches.** Each method keeps today's code for mode 0 and branches on `tidalBrowsingOn()`. All methods below are in `src/UI/TidalBrowserController.mm` unless named otherwise.

   | Method | Mode 1 |
   |---|---|
   | `doubleClickRow:` ~:2308, track rows (today: `addTrackToPlaylistAndPlay:` ~:2369) | `tidalPlay(handles of the shown track list, row, origin, false)`: the list plays on. Album, artist and playlist rows keep drilling in. |
   | `contextMenuPlay:` ~:2397 | Tracks: the selection in view order when more than one row is selected, otherwise the shown list from the clicked row. Today it plays only the first selected track. Album and playlist rows: resolve, then play from 0. |
   | `contextMenuQueue:` ~:2456, `addTracksToPlaylistAndQueue:` ~:2473 | `tidalQueue(handles)`, never `queue_add_item_playlist` (today in `TidalPlayNotify` ~:167) |
   | new Play Next and Show in Browser items: add them in `setupContextMenu` ~:614, hide them in mode 0 (`validateMenuItem:` ~:2730 or a menu delegate) | `tidalPlayNext` and `tidalShow`. Album, playlist and artist rows resolve their tracks first: `getAlbumTracksForAlbumID:` (`TidalAPI.h` ~:120), `getAllPlaylistTracksForPlaylistID:` (~:183), `getArtistTopTracksForArtistID:` (~:131) |
   | `contextMenuAddToPlaylist:` ~:2418 and `contextMenuAddToPlaylistWithQuality:` ~:2422, both via `addSelectionToPlaylistWithPinnedQuality:` ~:2426 | `tidalAddToCurrent`. Pinned URLs keep their quality pin. Mode 1 never calls `getActivePlaylistOrCreate:insertAt:` (~:2342): it can activate a playlist and append to whatever is active. |
   | `addAlbum:play:queue:pinnedQuality:` ~:2490 | It already fetches asynchronously (`getAlbumTracksForAlbumID:`) and never waits. It doesn't seed: add `seedMetadataForTracks:` as `addPlaylist` does (~:2549), then call the verb. The seed is a cache fill, so it may run in both modes. Its completion calls `tidalRouterQuitting()` first. |
   | `addPlaylist:play:queue:pinnedQuality:` ~:2533 | already seeds; then the verb, after `tidalRouterQuitting()` |
   | `TidalPlayNotify::on_completion` ~:143 (class ~:117) | Runs no verb, in any mode: it keeps today's insert. In mode 1 the branches above build their handles themselves (item 4) and call a verb, so they start no import. The one import left in mode 1 is Import as New Playlist. |

   Import as New Playlist (`contextMenuImportAsPlaylist:` ~:2658) stays, in both modes. In mode 0 the menus stay identical.
6. **Drags** (with `jl_pasteboard.h`). An entity drop never waits on the network. Until the legacy type goes, a drop that falls back to the legacy rows can still wait up to 10 s (`kAlbumDropWait`), in SimPlaylist 2.0 as well as 1.6.x: 2.0 reads the legacy rows whenever a drag has no entities (`SimPlaylistDropPayload.mm` ~:237), and reading them runs the provider's wait. Section 6 lists this gap.
   - **This departs from SimPlaylist's search sketch (its item S3, not in the repo).** S3 said that an album row whose track list isn't cached writes album URLs only. That can't work: nothing in TIDAL resolves `tidal://album/<id>`. `TidalInputEntry::is_our_path` (`TidalInputDecoder.mm` ~:1042) and `TidalLinkResolver` (~:1118) take tracks only, so such a drop would land nothing. Dropping album URLs would need an album expander first. Until then the rule below holds.
   - **Track rows**, in `tableView:pasteboardWriterForRow:` ~:2126. On the item of the first dragged row only, add `kEntities` eagerly:
     - one new drag id;
     - `ord` 0..n-1 in view order;
     - `src` = the TIDAL GUID text;
     - kind "track", `id` = track id, `loc` = `trackURLString(trackID)` (~:85).
   - **Album rows**, in `pasteboardItemForAlbumRow:` ~:2203:
     - On the first dragged album row's item only, write container entities, but only when every dragged album's track list is already known. Selection prefetch (`tableViewSelectionDidChange:` ~:2294) or a drill-down (`setTracks:forAlbumID:` ~:1532) puts it there.
     - Each container has kind "album", `id` = album id, and `locs` = its tracks' `tidal://track/` URLs in album order.
     - `JLTidalAlbumTrackStore` has no read that doesn't wait today. Its header (`TidalAlbumTrackStore.h`) has only `setTracks:forAlbumID:`, `prefetchAlbumID:` and `waitForAlbumIDs:timeout:`. Add one that returns nil for a list not known yet.
     - When any list isn't known, write no `kEntities` for that drag. The row keeps today's types.
   - **The legacy rows' provider** (`pasteboard:item:provideDataForType:` ~:2270, through `draggedAlbumTrackURLList` ~:2237) keeps its `kAlbumDropWait` (10 s, ~:59) wait until the legacy type goes. Taking it out would break album drags into SimPlaylist 1.6.x.
   - **Keep `public.url`, the legacy `com.foobar2000.tidal.browser.rows` and plain text** until a SimPlaylist with entities (2.0) has shipped.
   - **Delete the dead `registerForDraggedTypes:`** (~:484). Nothing in `src/` handles a drop.
7. **Locks.**
   - Sync locks keep their mask without bit 6: `TidalPlaylistLock::get_filter_mask` (`TidalPlaylistLock.mm` ~:83) returns `filter_rename | filter_remove_playlist`.
   - `installSyncLock` (~:89) refuses a playlist that carries the role property (section 2.7 rule 5).
   - Its callers are `applyPullWithReport:` (`TidalPlaylistSync.mm` ~:367) and `applyMove:` (~:659).

### A.2 Prepare for `jl_source_api.h`

Build the seams with tests now. Register no provider until U1-1, and then only in debug builds until U3-3. The preliminary provider spec you already received has the details. These items amend it:

1. **A UI-free `TidalSearchService`** (`src/Services`), extracted from `searchWithQuery:` ~:1232.
   - Input: text, kinds, limit, generation. Completion on main.
   - The browser keeps its own 400 ms debounce (`controlTextDidChange:` ~:1750). The search host debounces separately (`debounce_ms` = 400).
2. **A cancellable handle for `requestWithURL:`.** Today every form returns void (`TidalAPI.h` ~:233-262).
   - Cancelling removes a request still queued behind the 4-slot gate (`kMaxInFlightRequests`, `TidalAPI.mm` ~:1208) so it never runs, and aborts one in flight. Tests cover both.
   - Until then, cancel means dropping by generation.
3. **Pure mappers with tests:**
   - `JLTidalTrack`, `Album`, `Artist` and `Playlist` to view fields: id, location (`tidal://track/<id>`), title, subtitle, detail, duration, artwork (cover id), isrc, badge, badge_note, explicit flag.
   - The badge comes from `mediaTags` first (HIRES_LOSSLESS, DOLBY_ATMOS; `TidalModels.h` ~:61), then `audioQuality` (~:55), which often says LOSSLESS for hi-res tracks.
   - `badge_note` is the badge's tooltip, "" for none, also from `mediaTags`: for example "Dolby Atmos mix on TIDAL. Plays here in stereo." In `jl_entity_view` it sits right after `badge` (the unified search design's S23).
   - Auth state to `jl_source_state`: `hasSession` false (`TidalAuthService.h` ~:60) is signed_out, with no network call.
   - Error codes (`TidalErrors.h`) to `jl_status`:
     - 100, 104, 105: signed_out;
     - 200: offline;
     - 202: rate_limited;
     - 901: cancelled;
     - anything else, 201, 203, 204, 205, 206 and 900 included: failed, with the message.
4. **`resolve()`:**
   - Albums, playlists and artist top tracks are fetched asynchronously, seeded, and delivered in order.
   - `jl_kind_query` gives up to 300 tracks across pages.
   - A track that can't be resolved is skipped and counted in `on_done`'s message.
   - `natural_context` is list for every kind. `open_settings` opens TIDAL's Preferences.
5. **Quit:** once the provider's `on_quit` begins, no sink is called. Every main-queue hop checks a quitting flag.
6. **"All"** is likely one `/v1/search?types=TRACKS,ALBUMS,ARTISTS,PLAYLISTS` request. The client already calls `/v1/search?types=...` per kind (`TidalAPI.mm` ~:480, ~:512, ~:542). Confirm it with an in-app self-test.

### A.3 Acceptance now

- `./Scripts/build.sh` prints `BUILD SUCCEEDED`. Tests pass, compiled with `-std=c++20`, including the plan, origin and mapper suites and the `kModeKey` row (a string compare, section 5).
- `nm -gU -C <binary> | grep -cE 'jl_router|jl_pb'` prints 0.
- The header diff against main at simplaylist-v2.0.0 (8ebce19d) is empty.
- Hands-on with your user, in a release build, on a profile whose old `jl.browsing.mode` is 1 and whose console shows "router: Browsing off" from your router (section 4's check: a profile can hold `jl.browsing.enabled` at 1):
  - a double-click appends and plays as today;
  - album and playlist rows drill in;
  - the menu is unchanged;
  - an album dragged into SimPlaylist keeps its order.
- If your user can't test, use the self-test in section 5.

### A.4 Acceptance later

These need SimPlaylist 2.1 with Browsing on, or the debug override on a throwaway profile.

- A search double-click replaces Now Playing and plays that row. No user playlist changes, and ⌘Z in Now Playing restores it.
- Q and Play Next queue handles: `queue_get_contents` shows handle items.
- Show on an album fills the Browser in order.
- With SimPlaylist installed there is exactly one Browser lock.
- No 5 s info stall (log the time).
- The provider passes `jl_source_contract.h` and makes no request when signed out.

**Stays TIDAL's:**
- the API client, auth, the request gate and caches;
- quality pins, sync and its locks;
- `jl_tidal_lookup`, the input and link resolver, prefetch;
- the browser UI and its debounce, id formats;
- releases and changelogs.

---

## Appendix B. Cloud Streamer session

**Where:** worktree cloud-streamer, branch dev/cloud-streamer. Its rebase is done: the branch stands on origin/main 5c7d7ff9, so it builds as gnu++20 on SDK 2026-10-01, and the search prep's four commits (59447965 to 5c1ffb46, checked 2026-11-20) sit on top. Follow that worktree's CLAUDE.md.

**Goal:**
- SoundCloud and Mixcloud play through the router and drag with entities.
- The classic add path is fixed.
- Search is ready as two providers.
- With Browsing off, everything behaves as today, apart from the classic fixes.

**Read first:** this doc, `docs/design/2026-11-17-play-router-and-drag-contract.md`, from main at simplaylist-v2.0.0 (8ebce19d) or later.

**First step, done: the rebase onto main.**
- The rebase skipped the branch's 3 commits, which were already on main as patch-equivalent commits (`git cherry` marked them `-`), and left the branch at main's tip, origin/main 5c7d7ff9. The search prep came after it.
- So the branch builds on SDK 2026-10-01 (`shared/sdk_config.rb`) as gnu++20 (`Scripts/generate_xcode_project.rb` ~:483, ~:528). The router needs C++20.
- It also brought `src/Integration/ComponentInfo.h` with `JL_COMPONENT_FILE`.
- The generator compiles every top-level `shared/*.{cpp,h,mm}` through `src/shared` (main ~:85) and skips headers (~:135), so the new headers add no compile unit.
- Then branch `feature/cloud-streamer-router`.

**Headers:** as in section 1, with the same check and merge rule.

### B.1 Adopt now

All methods are in `src/UI/CloudBrowserController.mm` unless named otherwise.

1. **Classic fix, every mode.** It touches `CloudTrackImportNotify` (~:489, `on_completion` ~:502) and `addTrackToPlaylist:startPlayback:` (~:519). TIDAL's `TidalPlayNotify` (`TidalBrowserController.mm` ~:117-141) shows the GUID pinning.
   - Pin the target by GUID at the call (`playlist_manager_v5::playlist_get_guid`). At completion, find it with `find_playlist_by_guid`.
   - At completion, refuse when `playlist_lock_get_filter_mask(target) & filter_add`.
   - Call `playlist_undo_backup(target)`.
   - Append at the target's count at completion, not at a count captured at the call.
   - Check the `playlist_insert_items` return (`SIZE_MAX` means refused). Play the returned base, not `m_insertAt`.
   - Call `cloudRouterQuitting()` (item 2's service) first, and write nothing when it is true.
2. **One Instance**, in `src/Integration/CloudPlayRouter.mm`, with its service in `src/Integration/CloudPlayRouter.h`, as section 2.1 shows: `cloudRouterStart`, `cloudRouterStop`, `cloudRouterQuitting`, `cloudBrowsingOn`, `cloudBrowsingChanged`, `cloudPlay`, `cloudShow`, `cloudQueue`, `cloudPlayNext` and `cloudAddToCurrent`, with `CloudOrigin` and `CloudRouteResult`. Every other Cloud file calls these, never `instance()`.
   - `cloudRouterStart()` in `CloudStreamerInit::on_init` (`src/Integration/Main.mm`, ~:58).
   - `on_quit` (~:81) calls `cloudRouterStop()` first and then `[[CloudSearchService shared] shutdown]`, which the search prep already put first there. `CloudSearchService` has no `cancelSearch` any more: each panel owns its search job and cancels it (`CloudBrowserController`'s own `-cancelSearch`).
   - The debug override is `CLOUD_ROUTER_FORCE_ON=1`, on a throwaway profile only, launched from a terminal.
3. **Two source GUIDs**, SoundCloud and Mixcloud, minted with `uuidgen` in a Cloud header. A drag entity's `src` is the GUID of the row's service. Later they are the two providers' `get_guid()`.
   - Origins use `source = JL_COMPONENT_FILE` (`"foo_jl_cloud_streamer"`), kind "search", label = the query.
4. **A pure plan function**, `src/Core/CloudPlayPlan.h`, with tests.
5. **Mode 1:** double-click (`tableViewDoubleClick:` ~:464) and Cmd+Enter (`keyDown:` ~:804) both reach `addAndPlaySelectedTrack` ~:478.
   - Seed metadata with `cacheMetadataForTrack:` (~:699) for the rows going in. It also starts a thumbnail download (~:729-735), so a list play seeds every row without downloads and fetches the thumbnail only for the row that starts.
   - Then `handle_create(url, 0)` on main. `CloudInputEntry::is_our_path` (`CloudInputDecoder.mm` ~:306) takes both internal and web URLs.
   - Then `cloudPlay(handles, row, origin, single)`: `single` true for a Mixcloud mix (`Context::Single`), false for SoundCloud results (`Context::List`).
   - Enter (`addSelectedTrackToPlaylist` ~:468) keeps "add", through `cloudAddToCurrent`.
6. **A context menu**, in mode 1 only (there is none today): Play, Play Next, Add to Queue, Add to Current Playlist, Show in Browser, Copy URL.
7. **Drags:** `tableView:pasteboardWriterForRow:` (~:742) adds `kEntities`.
   - Kind "track", `id` = `trackId`, `loc` = `internalURL`, or `webURL` when that is empty.
   - The table is single-selection (`allowsMultipleSelection = NO`, `setupTableView` ~:244).
   - Before enabling multi-select, fix `CloudBrowserTableView`'s merge. `beginDraggingSessionWithItems:event:source:` (~:24) copies every row's types onto one item, last write wins (~:28-38). Alternatively, put the whole list on item 0.
8. **`loadView`** (~:120): its restore block (~:144-149) runs `performSearch:` at layout load, which spawns yt-dlp for SoundCloud. Stop re-running the search when SoundCloud is selected, and keep the text in the field.

### B.2 Prepare for `jl_source_api.h`

The preliminary provider spec you already received has the details. These items amend it.

1. **A job object per request**, with its own abort flag (`std::shared_ptr<std::atomic<bool>>`). It replaces the shared `_abortFlag` (`CloudSearchService.mm` ~:22). `searchTracks:service:bypassCache:completion:` cancels and then resets that same flag (~:69-72), so a running job may never see the cancel.
2. **Queues:**
   - One queue per service, so SoundCloud and Mixcloud run side by side. Today there is one serial queue (~:37).
   - Provider jobs run on queues of their own, apart from the browser UI's, with at most one subprocess per client at once.
3. **SoundCloud:**
   - `jl_cap_enter_only`, with no search on keystrokes.
   - It declares `search_deadline_ms` 35000 and keeps yt-dlp's own 30 s timeout, so it reports a timeout itself first.
   - `resolve(query)` for the text of a running search joins it. For the text of the last finished search, it returns that result.
4. **Mixcloud:** `debounce_ms` 400; `natural_context(mix)` = single.
5. **Pure mapper**, `CloudTrack` to a view (`CloudTrack.h` ~:14-20):
   - id = `trackId`; location = `internalURL`, or `webURL` when that is empty;
   - title; subtitle = `artist` (there is no uploader field);
   - duration; artwork = `thumbnailURL`; kind track or mix.
   - At most 10 rows per kind. Delivered rows may have their metadata seeded, without thumbnail downloads.
6. **Error mapping**, with tests:
   - 100: ok with 0 rows;
   - 101: cancelled;
   - 102: timeout;
   - 24: rate_limited;
   - 13: failed, with the message.
   - 10, 11, 12 (`CloudErrors.h` ~:23-25), carried as they are and not folded into 13: the search ends failed, with the message. `get_state` then returns needs_setup ("SoundCloud needs yt-dlp") from a file check (exists and executable), never a subprocess. Today `CloudSearchErrorCode` has only 10 and 13 (`CloudSearchService.h` ~:27-35).
   - Mixcloud: 20 is offline only when the network is known to be down (NSURLError -1009, -1005, -1020, -1018); otherwise failed, with the message.
   - HTTP 429: rate_limited. NSURLErrorTimedOut: timeout.
   - Anything else: failed, with the message.
7. **`resolve()`:** `cacheMetadataForTrack:`, then `handle_create`. A track ref without seeded metadata is still created, in ref order. One that can't be resolved is skipped and counted in `on_done`'s message.
8. **Quit:** once the provider's `on_quit` begins, no sink is called. Every main-queue hop checks a quitting flag.

### B.3 Acceptance now

These checks must fail on today's code.

- Rebased. `./Scripts/build.sh` prints `BUILD SUCCEEDED`. Tests pass: job and abort logic, mappers, plan.
- nm prints 0 and the header diff against main at simplaylist-v2.0.0 (8ebce19d) is empty.
- Hands-on with your user:
  - remove or reorder a playlist above the target before an add completes: the track still lands in the original target. Today the captured index points at another playlist;
  - add items to the target while an add runs: the new track lands at the end, and that track plays;
  - ⌘Z after an add removes it;
  - opening a layout with SoundCloud selected starts no yt-dlp;
  - nothing completes after quit.
- If your user can't test, use the self-test in section 5.

### B.4 Acceptance later

- As TIDAL's.
- A Mixcloud mix played from search leaves exactly one item in Now Playing and doesn't roll on to the next hit.
- Typing in SimPlaylist's search element with SoundCloud selected never spawns yt-dlp; Return does (one console line per spawn). The Cloud Browser's own search-as-you-type (`controlTextDidChange:` ~:777, 0.5 s debounce) still searches SoundCloud; B.1 doesn't change it.
- Of two overlapping searches with the first cancelled, only the second delivers.
- `jl_source_contract.h` passes.

**Stays Cloud's:**
- `CloudSearchService` internals, `YtDlpWrapper`, `MixcloudAPI`;
- caches, the input and link resolver;
- the Cloud Browser UI and Preferences;
- releases.

---

## Appendix C. plorg note (needed for "drag to plorg")

**Where:** worktree plorg, branch dev/plorg. When this was written it sat at main's tip (0 ahead, 0 behind, clean), not 5 ahead and 86 behind as an earlier note had. plorg's own shadow-link work moves it, so check again before starting. Follow that worktree's CLAUDE.md.

**Branch and headers:**
- Work on `feature/plorg-router`, rebased onto main at or after 8ebce19d for the headers (section 1).
- plorg takes `jl_pasteboard.h` for the drop.
- It takes `JLPlayRouter.h` and `JLPlayRouterCore.h` only for `jl_router::kRoleProperty`. It makes no Instance.
- The nm gate applies.

**Why:**
- SimPlaylist keeps writing an empty `indices` array when a drag comes from a bound panel whose playlist isn't active (D220). plorg reads `indices` against the active playlist and would otherwise append the wrong tracks.
- So today a drag from SimPlaylist's Browser panel into plorg is refused.
- Entities fix that. SimPlaylist keeps D220 until it can require a plorg that reads entities.
- plorg reads entities only where the SimPlaylist rows give it nothing: a SimPlaylist drag with empty indices (D220), and every drag from another component. Where indices exist, today's index path stays first (item 4 says why).

All methods are in `src/UI/PlaylistOrganizerController.mm`.

1. **Register `jl_pb::kEntities`** in the outline view's `registerForDraggedTypes:` (in `loadView` ~:525, the array ~:551).
2. **`outlineView:validateDrop:proposedItem:proposedChildIndex:`** (~:1598):
   - **The SimPlaylist branch stays first, and its caching stays as it is.** Every SimPlaylist drag declares `kEntities` as well as `SimPlaylistPasteboardType`, and that branch is the only code that sets `_dragSourcePlaylistIndex` and `_cachedDragRowIndices` (~:1612-1636; `performDragCleanup` resets them ~:1920). An entity branch placed before it would leave both unset. Add one refusal there: a playlist node whose foobar2000 playlist carries the role property (`playlist_have_property(index, jl_router::kRoleProperty)`) returns None.
   - **Set `_dragSourcePlaylistIndex = pfc_infinite` in `init`** (~:515). Today it starts at 0 (the ivar ~:485 is set only at ~:1614 and in `performDragCleanup`), so the first SimPlaylist drag after launch skips the caching until some drag has ended.
   - **Then a new branch** for `[pb.types containsObject:jl_pb::kEntities]`, which now sees only other components' drags (TIDAL, Cloud). It decides from the types alone and reads no data.
     - Set `_hasDragSource` as the SimPlaylist branch does.
     - Folders: start the hover timer (expand only) and return None.
     - A playlist node: return Copy, unless its playlist carries the role property; then return None.
   - Don't use `hoverHasOrderedTypes`: it is also true for the legacy TIDAL type, which plorg doesn't read.
3. **`outlineView:acceptDrop:item:childIndex:`** (~:1689):
   - **Indices first.** When the SimPlaylist type is present and `_cachedDragRowIndices` is non-empty, `handleSimPlaylistDrop:targetNode:` (~:1757) runs as today. It copies the exact handles by index (`playlist_get_items`, `playlist_insert_items` ~:1810-1819). Add the role refusal there too.
   - **Then entities**, a new branch before the existing ones: a SimPlaylist drag with empty indices (D220), and drags from other components.
   - `jl_pb::readEntities(pb)`. With no location, go on to the existing branches. A SimPlaylist drag then ends in `handleSimPlaylistDrop:`, which refuses empty indices, as today.
   - With `rejected > 0`, log the count. The tracks left out (an archive member's `unpack://` location, say) are not added; a D220 drag has no index path to fall back to.
   - Find the target index by name, as the other paths do (`foobarNameForNode:`, then `find_playlist`). Take its GUID (`playlist_manager_v5::playlist_get_guid`). Refuse a playlist with the role property.
   - **Order is kept:**
     - if `allLocal`, `handle_create(location, subsong)` for each one, in order, and append at once;
     - otherwise all locations, local ones included, go through one `process_locations_async` with `op_flag_no_filter` (`| op_flag_delay_ui`). Today's `PlorgFileDropNotify` (~:340) passes only `op_flag_delay_ui`, which presorts and removes duplicates.
   - **On append:**
     - target by GUID (`find_playlist_by_guid`);
     - role check;
     - lock check (`filter_add`);
     - `playlist_undo_backup`;
     - insert at the count;
     - check `SIZE_MAX`;
     - post `PlorgPlaylistContentsChanged` as `PlorgFileDropNotify` does.
   - Log counts only, never a location.
4. **Why indices first.** The SimPlaylist-rows path stays for older SimPlaylists, and it stays first whenever it has indices, because entities would lose tracks it adds exactly:
   - `readEntities` drops every location outside `isAllowedLocation`'s 7 schemes, such as an archive member's `unpack://`;
   - in a mixed local and remote list, every location goes through `process_locations_async` (section 3.4 step 3), where a local subsong other than 0 is not kept and a cue sheet expands to all its tracks.
   - **The trade-off:** a D220 drag, which has no indices, takes those losses. Today plorg refuses it outright.
5. **Optional:** skip the 1 s hover activation while a drag carries entities (`kHoverExpandDelay` ~:30, `handleHoverTimeoutForNode:` ~:1557 calls `activatePlaylistNamed:` ~:1584). Today it switches what SimPlaylist's Active-bound panels show.
6. **Proof:**
   - plorg's tests (`Tests/`, `Scripts/run_tests.sh`) with the build gates, plus nm 0 and an empty header diff.
   - Hands-on, because plorg is excluded from SimPlaylist's sandbox (`EXCLUDED_COMPONENTS`, `probe_sandbox.sh` ~:145): a drag from a SimPlaylist panel bound to the Browser lands in order, and ⌘Z undoes it.
