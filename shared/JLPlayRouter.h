//
//  JLPlayRouter.h
//  JL components, shared
//
//  The play router bound to the foobar2000 SDK (SimPlaylist p7-design 3.6, D210, D213, D214, D216, D230, with
//  corrections K2, K3, K4, K8, K11, K15 and K18). JLPlayRouterCore.h decides what Browsing does; this file gives it the
//  SDK as its host (SdkHost), the Browser's playlist lock (BrowserLock) and the life around them (Instance): the switch's
//  notify, the playlist callback that keeps the owner record and the lock in step, and the hops to the main thread.
//  SimPlaylist is the only consumer in phase 7 (src/Integration/PlayRouterService.mm); docs/design's adoption doc says
//  what another component does to adopt it.
//
//  Header hygiene (D218), as JLPlayRouterCore.h: the body sits in "#pragma GCC visibility push(hidden)" and in
//  jl_router::v1, so a component's bundle exports no jl_router symbol (gate: nm -gU -C on the binary); no mutable inline
//  variable, no static member, no Objective-C class. One Instance per component, in one .mm. Its hops use
//  dispatch_async_f, the function form of dispatch_async, so the header needs neither blocks nor Objective-C, and never
//  fb2k::inMainThread.
//
//  The lock (D213). filter_default_action only, installed on the Browser by the first component that needs it and finds
//  none (the SDK takes one lock per playlist: playlist_lock_install returns false on a locked one). No published pointer.
//  Its execute_default_action reads the Browser's tracks and origin, returns true, and forks one hop later, so no write
//  happens inside the playlist manager's call; the core then starts nothing in the Browser. The owner uninstalls it by
//  pointer when the mode goes to 0, when the Browser it's on stops being the Browser, and in stop(). Locks don't persist.
//
//  Threads. Everything here is main-thread, as playlist_manager is, but for browsingChanged(), which any thread may call
//  (configStore doesn't say which thread its notify runs on): it hops. Every hop checks the Instance is alive and not
//  quitting first, so nothing installs a lock or writes once stop() has run (K8). Every SDK object the Instance holds,
//  the notify, the lock and the playlist callback, is held by pointer and let go of in stop(); the callback is never a
//  static object (playlist_callback_impl_base, SDK playlist.h).
//
//  Mode 0 (Browsing off, D210, 3.12): the start hop registers the notify and reads the mode, and that is all. No playlist
//  callback, no property read, no playlist created, no property written, no lock, no jl.browsing key written.
//
//  SDK calls, checked in SDK-2026-10-01/foobar2000/SDK (p7-design 3.14):
//    playlist.h  playlist_lock (filter_* :12-20, query_* :27-51, execute_default_action :54, on_playlist_index_change
//                :56, on_playlist_remove :58, get_lock_name :60, show_ui :62, get_filter_mask :64, which must not change
//                while registered); t_playback_queue_item :69-75; get_playlist_count :95, get_active_playlist :99,
//                create_playlist :113 (infinite on failure; SIZE_MAX index puts it at the end), playlist_get_item_count
//                :120, playlist_get_name :127, playlist_set_focus_item :141, playlist_undo_backup :154,
//                playlist_lock_install :197 (false when the playlist is invalid or already locked), _uninstall :198,
//                _is_present :199, _query_name :200, _get_filter_mask :202, queue_add_item_playlist :220, queue_add_item
//                :221, queue_get_contents :223, playlist_execute_default_action :245 (starts playing unless a lock
//                overrides it), queue_flush :249,
//                playlist_get_item_handle :268, playlist_get_all_items :280, playlist_clear :284, playlist_add_items :285;
//                playlist_manager_v2 playlist_set_property :413 and its template :458, playlist_get_property :420 and
//                its template :468; playlist_manager_v5 playlist_get_guid :549, find_playlist_by_guid :550; playlist_callback
//                (only reads inside, :567) on_playlist_created :588, on_playlists_reorder :589, on_playlists_removing :590,
//                on_playlists_removed :591, flags :610-613; playlist_callback_impl_base :681 (not static).
//    configStore.h  getConfigInt :34, getConfigString :38 and the nullptr form :81, setConfigString :39, addNotify with a
//                std::function :58, returning an objRef whose release removes it (configStore.cpp).
//    service_impl.h  fb2k::service_new :136.
//

#pragma once

#include "JLPlayRouterCore.h"

#include <foobar2000/SDK/foobar2000.h>

#include <dispatch/dispatch.h>
#include <stdlib.h>

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <exception>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#pragma GCC visibility push(hidden)

namespace jl_router {
inline namespace v1 {

// ---------------------------------------------------------------------------------------------------------------------
// Constants

// The two persistent playlist properties a role playlist carries (Prop): its role tag and its origin. Made with uuidgen
// at W12 and never to change: playlists keep them across sessions, and other components read them.
// {51514913-6B12-403A-ABC7-9BB9BE4F0301}
inline constexpr GUID kRoleProperty = {0x51514913, 0x6B12, 0x403A, {0xAB, 0xC7, 0x9B, 0xB9, 0xBE, 0x4F, 0x03, 0x01}};
// {DD853FBA-303E-46A6-86E4-6E6BD2010B53}
inline constexpr GUID kOriginProperty = {0xDD853FBA, 0x303E, 0x46A6, {0x86, 0xE4, 0x6E, 0x6B, 0xD2, 0x01, 0x0B, 0x53}};

inline const GUID &propertyGuid(Prop which) { return which == Prop::Role ? kRoleProperty : kOriginProperty; }

// The core's filter bits are the SDK's (JLPlayRouterCore.h keeps its own copy, as it has no SDK).
static_assert(kFilterAdd == (uint32_t)playlist_lock::filter_add, "filter_add");
static_assert(kFilterRemove == (uint32_t)playlist_lock::filter_remove, "filter_remove");
static_assert(kFilterDefaultAction == (uint32_t)playlist_lock::filter_default_action, "filter_default_action");

// A GUID as the core's Id, its bytes in text order, and back.
inline Id idOfGuid(const GUID &guid) {
    Id id{};
    id[0] = (uint8_t)(guid.Data1 >> 24);
    id[1] = (uint8_t)(guid.Data1 >> 16);
    id[2] = (uint8_t)(guid.Data1 >> 8);
    id[3] = (uint8_t)guid.Data1;
    id[4] = (uint8_t)(guid.Data2 >> 8);
    id[5] = (uint8_t)guid.Data2;
    id[6] = (uint8_t)(guid.Data3 >> 8);
    id[7] = (uint8_t)guid.Data3;
    for (size_t i = 0; i < 8; i++) id[8 + i] = guid.Data4[i];
    return id;
}

inline GUID guidOfId(const Id &id) {
    GUID guid{};
    guid.Data1 = ((uint32_t)id[0] << 24) | ((uint32_t)id[1] << 16) | ((uint32_t)id[2] << 8) | id[3];
    guid.Data2 = (uint16_t)((id[4] << 8) | id[5]);
    guid.Data3 = (uint16_t)((id[6] << 8) | id[7]);
    for (size_t i = 0; i < 8; i++) guid.Data4[i] = id[8 + i];
    return guid;
}

// What the binding tells its component through Hooks::mark, for the component's own instrumentation (K11: SimPlaylist's
// probe marks the lock's install and every property write, and gates both at 0 in mode 0).
enum class Mark : uint8_t {
    LockInstalled,    // a = 1 if playlist_lock_install took it, else 0; b = the playlist
    LockUninstalled,  // a = 1 if playlist_lock_uninstall took it, else 0; b = the playlist, -1 for one already gone
    PropertySet,      // a = the Prop; b = the playlist
    LockReached,      // the lock's execute_default_action: a = the item; b = 1 if it forks, 0 if it falls through
    ForkBegin,        // the fork's hop, before forkFromBrowser: a = the item
    ForkEnd,          // after it: a = the Result; b = the item
};

// What a component may put in place of the defaults: each null one is configStore's or the SDK's. readInt, readGuid,
// writeGuid, readString and writeString take the full configStore key; start is where a Play starts playback (the
// default is playlist_execute_default_action on Now Playing); log takes a line for the console; mark is told of Mark's
// events; changed is told, on main, each time the binding has applied the mode (the start hop and every
// browsingChanged, K4), with whether Browsing is on.
struct Hooks {
    std::function<int64_t(const char *key, int64_t fallback)> readInt;
    std::function<std::optional<Id>(const char *key)> readGuid;
    std::function<void(const char *key, const Id &)> writeGuid;
    std::function<std::string(const char *key)> readString;
    std::function<void(const char *key, std::string_view)> writeString;
    std::function<void(size_t playlist, size_t item)> start;
    std::function<void(const std::string &line)> log;
    std::function<void(Mark, int64_t a, int64_t b)> mark;
    std::function<void(bool on)> changed;
};

namespace detail {

// A hop: work on the main queue, later. Owns work until it has run; what escapes it is caught, as nothing in a dispatch
// callback may throw.
inline void onMainQueue(std::function<void()> work) {
    auto *held = new std::function<void()>(std::move(work));
    dispatch_async_f(dispatch_get_main_queue(), held, [](void *context) {
        std::unique_ptr<std::function<void()>> owned(static_cast<std::function<void()> *>(context));
        try {
            (*owned)();
        } catch (...) {
        }
    });
}

// Whether the Instance a hop, the lock or the callback was made by is still there and still running: false from stop()
// and from its destructor. Shared with each of them, so it outlives the Instance.
struct Alive {
    std::atomic<bool> value{true};
};

inline uint64_t handleIdentity(const metadb_handle_ptr &handle) { return (uint64_t)(uintptr_t)handle.get_ptr(); }

}  // namespace detail

// ---------------------------------------------------------------------------------------------------------------------
// The host: JLPlayRouterCore.h's host concept on playlist_manager and configStore, one SDK call a method (lockMask's two
// are the lock check SimPlaylist makes elsewhere). Main thread. Needs playlist_manager_v5 (foobar2000 2.0), which
// Instance checks before anything runs.

class SdkHost {
public:
    using Items = metadb_handle_list;

    explicit SdkHost(const Hooks &hooks) : m_hooks(hooks) {}
    SdkHost(const SdkHost &) = delete;
    SdkHost &operator=(const SdkHost &) = delete;

    size_t playlistCount() { return playlist_manager::get()->get_playlist_count(); }
    Id guidAt(size_t playlist) { return idOfGuid(playlist_manager_v5::get()->playlist_get_guid(playlist)); }
    // Empty when the host has none for it.
    std::string nameAt(size_t playlist) {
        pfc::string8 name;
        if (!playlist_manager::get()->playlist_get_name(playlist, name)) return std::string();
        return std::string(name.c_str());
    }

    std::optional<std::string> getProperty(size_t playlist, Prop which) {
        pfc::array_t<uint8_t> bytes;
        if (!playlist_manager_v2::get()->playlist_get_property(playlist, propertyGuid(which), bytes)) return std::nullopt;
        return std::string(reinterpret_cast<const char *>(bytes.get_ptr()), bytes.get_size());
    }
    void setProperty(size_t playlist, Prop which, std::string_view value) {
        pfc::array_t<uint8_t> bytes;
        bytes.set_size(value.size());
        for (size_t i = 0; i < value.size(); i++) bytes[i] = (uint8_t)value[i];
        playlist_manager_v2::get()->playlist_set_property(playlist, propertyGuid(which), bytes);
        if (m_hooks.mark) m_hooks.mark(Mark::PropertySet, (int64_t)which, (int64_t)playlist);
    }

    // At the end of the list (SIZE_MAX), named name, never activated: create_playlist does no activation.
    std::optional<size_t> createAtEnd(std::string_view name) {
        const std::string text(name);
        const size_t created = playlist_manager::get()->create_playlist(text.c_str(), SIZE_MAX, SIZE_MAX);
        if (created == SIZE_MAX) return std::nullopt;
        return created;
    }

    Items snapshot(size_t playlist) {
        Items items;
        playlist_manager::get()->playlist_get_all_items(playlist, items);
        return items;
    }
    size_t size(const Items &items) { return items.get_count(); }
    Items single(const Items &items, size_t item) {
        Items one;
        one.add_item(items[item]);
        return one;
    }
    // The same handles in the same order: one read of the whole list.
    bool sameItems(size_t playlist, const Items &items) {
        Items now;
        playlist_manager::get()->playlist_get_all_items(playlist, now);
        if (now.get_count() != items.get_count()) return false;
        for (size_t i = 0; i < now.get_count(); i++) {
            if (now[i] != items[i]) return false;
        }
        return true;
    }
    // From the handle's location, path and subsong: no metadb read.
    uint64_t trackKey(const Items &items, size_t item) {
        const playable_location &location = items[item]->get_location();
        const char *path = location.get_path();
        return jl_router::trackKey(path ? std::string_view(path) : std::string_view(), location.get_subsong());
    }

    void undoBackup(size_t playlist) { playlist_manager::get()->playlist_undo_backup(playlist); }
    void clear(size_t playlist) { playlist_manager::get()->playlist_clear(playlist); }
    void add(size_t playlist, const Items &items) {
        playlist_manager::get()->playlist_add_items(playlist, items, pfc::bit_array_false());
    }
    void setFocus(size_t playlist, size_t item) { playlist_manager::get()->playlist_set_focus_item(playlist, item); }

    uint32_t lockMask(size_t playlist) {
        auto manager = playlist_manager::get();
        return manager->playlist_lock_is_present(playlist) ? (uint32_t)manager->playlist_lock_get_filter_mask(playlist) : 0;
    }

    std::optional<size_t> activePlaylist() {
        const size_t active = playlist_manager::get()->get_active_playlist();
        if (active == SIZE_MAX) return std::nullopt;
        return active;
    }

    // queue_get_contents: an entry by handle has m_playlist infinite.
    std::vector<QueueEntry> queueContents(Items &handles) {
        pfc::list_t<t_playback_queue_item> queue;
        playlist_manager::get()->queue_get_contents(queue);
        std::vector<QueueEntry> entries;
        entries.reserve(queue.get_count());
        for (size_t i = 0; i < queue.get_count(); i++) {
            const t_playback_queue_item &entry = queue[i];
            handles.add_item(entry.m_handle);
            QueueEntry out;
            out.byHandle = entry.m_playlist == SIZE_MAX;
            out.playlist = entry.m_playlist;
            out.item = entry.m_item;
            out.handle = detail::handleIdentity(entry.m_handle);
            entries.push_back(out);
        }
        return entries;
    }
    std::optional<uint64_t> itemIdentity(size_t playlist, size_t item) {
        metadb_handle_ptr handle;
        if (!playlist_manager::get()->playlist_get_item_handle(handle, playlist, item)) return std::nullopt;
        return detail::handleIdentity(handle);
    }
    void queueFlush() { playlist_manager::get()->queue_flush(); }
    void queueAddHandle(const Items &items, size_t item) { playlist_manager::get()->queue_add_item(items[item]); }
    void queueAddPosition(size_t playlist, size_t item) { playlist_manager::get()->queue_add_item_playlist(playlist, item); }

    void start(size_t playlist, size_t item) {
        if (m_hooks.start) {
            m_hooks.start(playlist, item);
        } else {
            playlist_manager::get()->playlist_execute_default_action(playlist, item);
        }
    }

    int64_t readInt(const char *key, int64_t fallback) {
        if (m_hooks.readInt) return m_hooks.readInt(key, fallback);
        return fb2k::configStore::get()->getConfigInt(key, fallback);
    }
    std::optional<Id> readGuid(const char *key) {
        if (m_hooks.readGuid) return m_hooks.readGuid(key);
        return parseId(readStoreString(key));
    }
    void writeGuid(const char *key, const Id &id) {
        if (m_hooks.writeGuid) {
            m_hooks.writeGuid(key, id);
        } else {
            fb2k::configStore::get()->setConfigString(key, idText(id).c_str());
        }
    }
    std::string readString(const char *key) {
        if (m_hooks.readString) return m_hooks.readString(key);
        return readStoreString(key);
    }
    void writeString(const char *key, std::string_view value) {
        if (m_hooks.writeString) {
            m_hooks.writeString(key, value);
        } else {
            fb2k::configStore::get()->setConfigString(key, std::string(value).c_str());
        }
    }

    uint64_t random64() {
        uint64_t value = 0;
        arc4random_buf(&value, sizeof(value));
        return value;
    }

private:
    const Hooks &m_hooks;

    static std::string readStoreString(const char *key) {
        fb2k::stringRef value = fb2k::configStore::get()->getConfigString(key, nullptr);
        if (!value.is_valid() || value->c_str() == nullptr) return std::string();
        return std::string(value->c_str());
    }
};

// ---------------------------------------------------------------------------------------------------------------------
// The instance

namespace detail {
class BrowserLock;
class SetCallback;
}  // namespace detail

// One per component, in one .mm. start() from on_init, stop() first thing in on_quit; everything else on main.
class Instance {
public:
    explicit Instance(Hooks hooks = Hooks()) : m_hooks(std::move(hooks)), m_host(m_hooks), m_router(m_host) {}
    ~Instance();
    Instance(const Instance &) = delete;
    Instance &operator=(const Instance &) = delete;

    // From on_init, main. The work is one main-queue hop later (D230: the order of initquit services is unspecified,
    // and the hop lets every on_init run first): the switch's notify (configStore addNotify), then the mode applied as
    // browsingChanged applies it. Once only.
    void start();

    // From on_quit, main, before configStore and the playlist manager go: nothing runs from here on (K8), our lock comes
    // off the Browser by pointer, and the notify and the playlist callback go.
    void stop();

    // The mode may have changed: applies it one hop later (K4), whichever thread calls. Idempotent. In mode 1 the
    // playlist callback is registered, both roles are resolved (which records copies and K3's re-link) and the lock
    // synced; in mode 0 our lock comes off and the callback goes. Then Hooks::changed, from the start hop as well. A
    // configStore notify for in-process writes isn't documented, so a component that writes the mode calls it too.
    void browsingChanged();

    // The core, for the component's verbs. Main thread.
    Router<SdkHost> &router() { return m_router; }

    // The lock this Instance has installed on the Browser, null with none. For a component's own check of the lock
    // (SimPlaylist's probe calls its execute_default_action, K2); nothing else needs it.
    service_ptr_t<playlist_lock> installedLock() const { return m_lock; }

    // The mode as the last apply read it. Main thread.
    bool appliedOn() const { return m_on; }

private:
    friend class detail::BrowserLock;
    friend class detail::SetCallback;

    Hooks m_hooks;
    SdkHost m_host;
    Router<SdkHost> m_router;
    std::shared_ptr<detail::Alive> m_alive = std::make_shared<detail::Alive>();
    bool m_started = false;
    bool m_ready = false;     // the start hop has run
    bool m_quitting = false;  // stop() has begun
    bool m_stopped = false;
    bool m_on = false;
    bool m_refreshPending = false;
    bool m_foreignLogged = false;
    fb2k::objRef m_notify;
    service_ptr_t<playlist_lock> m_lock;
    Id m_lockPlaylist{};
    detail::SetCallback *m_callback = nullptr;

    bool running() const { return m_alive->value.load() && !m_quitting; }
    void log(const std::string &line);
    void mark(Mark which, int64_t a, int64_t b) {
        if (m_hooks.mark) m_hooks.mark(which, a, b);
    }
    template <class Work>
    void guarded(const char *what, Work &&work);

    size_t indexOf(const Id &id) { return playlist_manager_v5::get()->find_playlist_by_guid(guidOfId(id)); }
    void apply();
    void refresh();
    void scheduleRefresh();
    void syncLock(const std::optional<size_t> &browser);
    void uninstallLock();
    void registerCallback();
    void unregisterCallback();

    // From the lock and the callback, on main.
    bool defaultAction(const Id &browser, size_t item);
    void lockRemoved(playlist_lock *lock);
    void noteCreated(size_t playlist);
    void noteRemoving(const bit_array &mask, size_t oldCount);
};

namespace detail {

// The Browser's lock (D213). Holds the Browser by GUID, so a reorder of the tab list changes nothing for it, and asks
// its Instance only while that is alive. Every query is allowed: its mask filters the default action alone. Not final:
// fb2k::service_new derives service_impl_t from it.
class BrowserLock : public playlist_lock {
public:
    BrowserLock(Instance *owner, std::shared_ptr<Alive> alive, const Id &browser)
        : m_owner(owner), m_alive(std::move(alive)), m_browser(browser) {}

    bool query_items_add(t_size, const pfc::list_base_const_t<metadb_handle_ptr> &, const bit_array &) override { return true; }
    bool query_items_reorder(const t_size *, t_size) override { return true; }
    bool query_items_remove(const bit_array &, bool) override { return true; }
    bool query_item_replace(t_size, const metadb_handle_ptr &, const metadb_handle_ptr &) override { return true; }
    bool query_playlist_rename(const char *, t_size) override { return true; }
    bool query_playlist_remove() override { return true; }

    // False (the core's own default action) once the Instance is gone or quitting; otherwise the Instance's answer.
    bool execute_default_action(t_size item) override {
        if (!m_alive->value.load()) return false;
        return m_owner->defaultAction(m_browser, item);
    }
    void on_playlist_index_change(t_size) override {}
    void on_playlist_remove() override {
        if (m_alive->value.load()) m_owner->lockRemoved(this);
    }
    void get_lock_name(pfc::string_base &out) override { out = lockName().c_str(); }
    void show_ui() override {}
    t_uint32 get_filter_mask() override { return playlist_lock::filter_default_action; }

private:
    Instance *const m_owner;
    const std::shared_ptr<Alive> m_alive;
    const Id m_browser;
};

// The playlists coming, going and moving, in mode 1 only (D211, K3): a removal and a creation are noted for K3's re-link
// as they come, and each kind schedules one refresh. Reads only inside, as the SDK asks (playlist.h, playlist_callback):
// a GUID, a removed playlist's name (BC-F), the mode and the owner keys. Made with new and deleted, never a static object.
class SetCallback final : public playlist_callback_impl_base {
public:
    SetCallback(Instance *owner, std::shared_ptr<Alive> alive)
        : playlist_callback_impl_base(flag_on_playlist_created | flag_on_playlists_reorder | flag_on_playlists_removing |
                                      flag_on_playlists_removed),
          m_owner(owner),
          m_alive(std::move(alive)) {}

    void on_playlist_created(t_size index, const char *, t_size) override {
        if (m_alive->value.load()) m_owner->guarded("a playlist created", [&] { m_owner->noteCreated(index); });
    }
    void on_playlists_reorder(const t_size *, t_size) override {
        if (m_alive->value.load()) m_owner->scheduleRefresh();
    }
    void on_playlists_removing(const bit_array &mask, t_size oldCount, t_size) override {
        if (m_alive->value.load()) m_owner->guarded("playlists removed", [&] { m_owner->noteRemoving(mask, oldCount); });
    }
    void on_playlists_removed(const bit_array &, t_size, t_size) override {
        if (m_alive->value.load()) m_owner->scheduleRefresh();
    }

private:
    Instance *const m_owner;
    const std::shared_ptr<Alive> m_alive;
};

}  // namespace detail

// Not stopped (a component that never called stop(), at exit): the host's services may be gone, so nothing here calls
// them. What's held is let go of without a release.
inline Instance::~Instance() {
    m_alive->value.store(false);
    if (m_stopped) return;
    (void)m_notify.detach();
    (void)m_lock.detach();
    m_callback = nullptr;
}

inline void Instance::log(const std::string &line) {
    if (m_hooks.log) {
        m_hooks.log(line);
    } else {
        FB2K_console_formatter() << "[JL router] " << line.c_str();
    }
}

template <class Work>
inline void Instance::guarded(const char *what, Work &&work) {
    try {
        work();
    } catch (const std::exception &e) {
        log(std::string(what) + " failed: " + e.what());
    } catch (...) {
        log(std::string(what) + " failed");
    }
}

inline void Instance::start() {
    if (m_started || m_quitting) return;
    m_started = true;
    const std::shared_ptr<detail::Alive> alive = m_alive;
    detail::onMainQueue([this, alive] {
        if (!alive->value.load() || m_quitting) return;
        guarded("start", [&] {
            playlist_manager_v5::ptr manager;
            if (!playlist_manager_v5::tryGet(manager)) {
                log("Browsing needs playlist GUIDs (foobar2000 2.0), so it stays off");
                return;
            }
            m_notify = fb2k::configStore::get()->addNotify(kModeKey, [this, alive] {
                if (alive->value.load()) browsingChanged();
            });
            m_ready = true;
            apply();
        });
    });
}

inline void Instance::stop() {
    if (m_stopped) return;
    m_quitting = true;
    m_alive->value.store(false);
    guarded("stop", [&] { uninstallLock(); });
    m_notify.release();
    unregisterCallback();
    m_ready = false;
    m_stopped = true;
}

inline void Instance::browsingChanged() {
    const std::shared_ptr<detail::Alive> alive = m_alive;
    detail::onMainQueue([this, alive] {
        // Before the start hop there's nothing to change: it applies the mode itself.
        if (!alive->value.load() || m_quitting || !m_ready) return;
        guarded("browsing changed", [&] { apply(); });
    });
}

// The mode, as it is now. Mode 1: the callback, both roles resolved, the lock synced. Mode 0: K3's watches dropped, our
// lock off, the callback gone, and nothing read but the mode.
inline void Instance::apply() {
    if (!running()) return;
    const bool on = m_router.browsingOn();
    if (on) {
        registerCallback();
        refresh();
    } else {
        m_router.forgetRemovals();
        uninstallLock();
        unregisterCallback();
    }
    m_on = on;
    if (m_hooks.changed) m_hooks.changed(on);
}

// Mode 1: find both roles (which records new copies, and re-links per K3), then the lock where the Browser is.
inline void Instance::refresh() {
    const std::optional<size_t> browser = m_router.find(Role::Browser);
    m_router.find(Role::NowPlaying);
    syncLock(browser);
}

// One hop for any number of the callback's events, so the scan, the record and the lock run outside the playlist
// manager's call. A mode gone to 0 meanwhile is browsingChanged's to apply.
inline void Instance::scheduleRefresh() {
    if (m_refreshPending || !running()) return;
    m_refreshPending = true;
    const std::shared_ptr<detail::Alive> alive = m_alive;
    detail::onMainQueue([this, alive] {
        if (!alive->value.load() || m_quitting) return;
        m_refreshPending = false;
        guarded("refresh", [&] {
            if (m_router.browsingOn()) refresh();
        });
    });
}

// The Browser found: ours on it, unless it has another lock (logged once). Ours anywhere else comes off.
inline void Instance::syncLock(const std::optional<size_t> &browser) {
    if (!running()) return;
    if (m_lock.is_valid()) {
        if (browser && m_host.guidAt(*browser) == m_lockPlaylist) return;
        uninstallLock();
    }
    if (!browser) return;
    auto manager = playlist_manager::get();
    if (manager->playlist_lock_is_present(*browser)) {
        if (!m_foreignLogged) {
            pfc::string8 name;
            manager->playlist_lock_query_name(*browser, name);
            log(std::string("the Browser has another component's lock (") + name.c_str() +
                "), so a Play there doesn't go through Now Playing");
            m_foreignLogged = true;
        }
        return;
    }
    m_foreignLogged = false;
    const Id browserId = m_host.guidAt(*browser);
    service_ptr_t<playlist_lock> lock = fb2k::service_new<detail::BrowserLock>(this, m_alive, browserId);
    const bool took = manager->playlist_lock_install(*browser, lock);
    mark(Mark::LockInstalled, took ? 1 : 0, (int64_t)*browser);
    if (took) {
        m_lock = lock;
        m_lockPlaylist = browserId;
    }
}

// By pointer, from the playlist it's on, found by GUID. One whose playlist is gone just goes.
inline void Instance::uninstallLock() {
    if (!m_lock.is_valid()) return;
    service_ptr_t<playlist_lock> lock = m_lock;
    m_lock.release();
    const size_t at = indexOf(m_lockPlaylist);
    m_lockPlaylist = Id{};
    bool took = false;
    if (at != SIZE_MAX) took = playlist_manager::get()->playlist_lock_uninstall(at, lock);
    mark(Mark::LockUninstalled, took ? 1 : 0, at == SIZE_MAX ? -1 : (int64_t)at);
}

inline void Instance::registerCallback() {
    if (!m_callback) m_callback = new detail::SetCallback(this, m_alive);
}

inline void Instance::unregisterCallback() {
    delete m_callback;
    m_callback = nullptr;
}

// The lock's execute_default_action (D213): reads only, then the fork one hop later. False, the core's default, when
// quitting, in mode 0, with the Browser gone or the item past its end.
inline bool Instance::defaultAction(const Id &browserId, size_t item) {
    bool forks = false;
    guarded("the Browser's default action", [&] {
        if (!running() || !m_router.browsingOn()) return;
        const size_t browser = indexOf(browserId);
        if (browser == SIZE_MAX) return;
        if (item >= playlist_manager::get()->playlist_get_item_count(browser)) return;
        SdkHost::Items snapshot = m_host.snapshot(browser);
        const Origin origin = m_router.origin(browser).value_or(Origin());
        const std::shared_ptr<detail::Alive> alive = m_alive;
        detail::onMainQueue([this, alive, snapshot, item, origin] {
            if (!alive->value.load() || m_quitting) return;
            guarded("the fork", [&] {
                mark(Mark::ForkBegin, (int64_t)item, 0);
                const Result result = m_router.forkFromBrowser(snapshot, item, origin);
                mark(Mark::ForkEnd, (int64_t)result, (int64_t)item);
            });
        });
        forks = true;
    });
    mark(Mark::LockReached, (int64_t)item, forks ? 1 : 0);
    return forks;
}

// The core let go of the lock with its playlist. Our reference goes a hop later, outside the core's call.
inline void Instance::lockRemoved(playlist_lock *lock) {
    if (m_lock.get_ptr() != lock) return;
    service_ptr_t<playlist_lock> held = m_lock;
    m_lock.release();
    m_lockPlaylist = Id{};
    detail::onMainQueue([held]() mutable { held.release(); });
}

inline void Instance::noteCreated(size_t playlist) {
    if (!running()) return;
    m_router.noteCreated(m_host.guidAt(playlist));
    scheduleRefresh();
}

// Before the removal, so each playlist's GUID and name still read: the name the owner had then is what a restore must
// have to be re-linked (K3, BC-F).
inline void Instance::noteRemoving(const bit_array &mask, size_t oldCount) {
    if (!running()) return;
    std::vector<RemovedPlaylist> removed;
    for (size_t i = 0; i < oldCount; i++) {
        if (mask.get(i)) removed.push_back(RemovedPlaylist{m_host.guidAt(i), m_host.nameAt(i)});
    }
    m_router.noteRemoved(removed);
    scheduleRefresh();
}

}  // namespace v1
}  // namespace jl_router

#pragma GCC visibility pop
