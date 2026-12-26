//
//  ProfileLayouts.cpp
//  foo_simplaylist_mac
//

#include "ProfileLayouts.h"

#include "ConfigStore.h"
#include "SDKGuard.h"
#include "SdkPlaylists.h"
#include "simplaylist/OpenPathMarks.h"
#include "simplaylist/SchemaRunner.h"

#include <algorithm>
#include <limits>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

const char kDirectoryName[] = "simplaylist_layout";
const char kArtDirectoryName[] = "art";
constexpr std::chrono::seconds kSweepDelay{30};

// The playlist an item event is about, by GUID; none with no GUIDs, so nothing's held by one.
std::optional<PlaylistRef> eventRef(size_t playlist) {
    playlist_manager_v5::ptr manager;
    if (!playlist_manager_v5::tryGet(manager)) return std::nullopt;
    return PlaylistRef::fromGuid(manager->playlist_get_guid(playlist));
}

CachedLayouts::Watch probeWatch() {
    CachedLayouts::Watch watch;
    watch.readBegins = [] { SPL_BEGIN(cache_get); };
    watch.readEnds = []([[maybe_unused]] size_t bytes) { SPL_END(cache_get, (int32_t)bytes); };
    watch.parseBegins = [] { SPL_BEGIN(cache_parse); };
    watch.parseEnds = [] { SPL_END(cache_parse); };
    watch.builtEnds = []([[maybe_unused]] size_t bytes, [[maybe_unused]] CachedLayouts::BuiltWrite outcome) {
        SPL_MARK(bld_write, (int32_t)bytes, (int32_t)outcome);
    };
    return watch;
}

}  // namespace

// The profile path is a file:// URL. Anything else can't be written to, which the store handles
// by staying in memory, with one line in the console.
std::string ProfileLayouts::directory() {
    std::string path(core_api::get_profile_path());
    const std::string scheme = "file://";
    if (path.compare(0, scheme.size(), scheme) == 0) path.erase(0, scheme.size());
    return path + "/" + kDirectoryName;
}

std::string ProfileLayouts::artDirectory() { return directory() + "/" + kArtDirectoryName; }

CachedLayouts &ProfileLayouts::store() {
    if (!m_store) {
        CachedLayouts::Host host;
        host.files = m_host.files;
        host.executor = m_host.executor;
        host.clock = m_host.clock;
        host.enter = CachedLayouts::entering(m_host.gate);
        host.log = [](const std::string &line) {
            // A write on the store's lane failed, and whichever call on main looks next says so: its time is the lane's.
            SPL_CONSOLE_ASIDE();
            FB2K_console_formatter() << "[SimPlaylist] " << line.c_str();
        };
        m_store = std::make_unique<CachedLayouts>(directory(), CachedLayouts::Limits{}, std::move(host), probeWatch());
    }
    return *m_store;
}

// With a store.
void ProfileLayouts::markRef(const PlaylistRef &ref) {
    m_store->markDirty(ref);
    // A build of it reads the list as it was, so it stops, and is tried again later.
    m_host.edited(ref);
}

void ProfileLayouts::markDirty(size_t playlist) {
    if (!m_store) return;  // and the builder, which writes through it, hasn't started
    if (const std::optional<PlaylistRef> ref = eventRef(playlist)) markRef(*ref);
}

void ProfileLayouts::markItems(size_t playlist) {
    const std::optional<PlaylistRef> ref = eventRef(playlist);
    if (!ref) return;
    m_setMarks.changed(*ref);
    if (m_store) markRef(*ref);
}

std::optional<uint64_t> ProfileLayouts::markSequenceIfStore() const {
    if (!m_store) return std::nullopt;
    return m_store->markSequence();
}

bool ProfileLayouts::markedSince(const PlaylistRef &ref, uint64_t sequence) const {
    return !m_store || m_store->markedSince(ref, sequence);
}

void ProfileLayouts::flushForQuit() {
    if (m_store) m_store->flush(0.3);
}

void ProfileLayouts::scheduleSweep() {
    if (m_sweepScheduled) return;
    m_sweepScheduled = true;
    m_sweep = m_host.executor->after(kSweepDelay, [this] {
        if (m_host.gate.isShuttingDown()) return;
        // A timer's lines, in no list operation's (SPL_CONSOLE_ASIDE).
        SPL_CONSOLE_ASIDE();
        runGuarded("Orphan sweep", [this] { sweep(); });
    });
}

// 1.6.x's group cache rows (SchemaRunner.h, sweepV1GroupCaches; p8-design 2.3, Z8): all of them, in one configStore
// transaction. A transaction that can't be opened (no store, a throw, or no scope given) deletes nothing, and the next
// session tries again.
void ProfileLayouts::sweepV1Rows() {
    [[maybe_unused]] const MonoTime began = m_host.clock->awake();
    V1CacheSweepIO io;
    io.listKeys = [] { return simplaylist_config::listConfigKeysChecked(kV1GroupCacheDomain); };
    io.inTransaction = [](const std::function<void()> &body) {
        fb2k::objRef scope;
        try {
            auto store = fb2k::configStore::get();
            if (store.is_valid()) scope = store->acquireTransactionScope();
        } catch (const std::exception &e) {
            FB2K_console_formatter() << "[SimPlaylist] 1.6.x group cache rows kept: no config transaction: " << e.what();
            return false;
        } catch (...) {
            FB2K_console_formatter() << "[SimPlaylist] 1.6.x group cache rows kept: no config transaction";
            return false;
        }
        if (!scope.is_valid()) return false;
        body();
        return true;  // scope goes at the return, which saves the deletes together
    };
    io.erase = [](const std::string &key) { return simplaylist_config::deleteConfigString(key.c_str()); };
    const V1CacheSweepResult result = sweepV1GroupCaches(io);
    SPL_MARK(v1_cache_sweep, result.listFailed ? -1 : (int32_t)result.listed, (int32_t)result.erased,
             (int32_t)std::min<int64_t>(std::chrono::duration_cast<std::chrono::microseconds>(m_host.clock->awake() - began).count(),
                                        (std::numeric_limits<int32_t>::max)()));
    if (result.matched == 0) return;
    if (result.erased == result.matched) {
        FB2K_console_formatter() << "[SimPlaylist] Removed " << (unsigned)result.erased
                                 << " group cache row(s) left by SimPlaylist 1.6.x";
    } else {
        FB2K_console_formatter() << "[SimPlaylist] Removed " << (unsigned)result.erased << " of " << (unsigned)result.matched
                                 << " group cache row(s) left by SimPlaylist 1.6.x; the next session tries the rest";
    }
}

void ProfileLayouts::sweep() {
    const std::vector<PlaylistRef> live = playlistRefs();

    AnchorSweepIO io;
    io.listKeys = [] { return simplaylist_config::listConfigKeys(kScrollAnchorDomain); };
    io.read = [](const std::string &key, std::string &out) {
        return simplaylist_config::readConfigString(key.c_str(), out);
    };
    io.erase = [](const std::string &key) { return simplaylist_config::deleteConfigString(key.c_str()); };
    const AnchorSweepResult result = sweepScrollAnchors(live, io);
    SPL_MARK(orphan_sweep, (int32_t)result.listed, (int32_t)result.erased, result.ran ? 1 : 0);
    if (result.erased > 0) {
        FB2K_console_formatter() << "[SimPlaylist] Removed " << (unsigned)result.erased
                                 << " saved position(s) of playlists that no longer exist";
    }

    sweepV1Rows();

    store().sweep(live);
    m_host.sweepArt();
}

JL_COMPONENT_END
