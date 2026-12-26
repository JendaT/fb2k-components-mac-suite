//
//  PlayRouterService.mm
//  foo_simplaylist_mac
//
//  See PlayRouterService.h. The component's only jl_router::Instance lives here (D218: one per component, in one .mm).
//

#include "PlayRouterService.h"

#include "../../../../shared/JLPlayRouter.h"
#include "simplaylist/BrowsingOffered.h"
#include "simplaylist/BrowsingPrefs.h"
#include "../Core/ConfigHelper.h"
#include "../Core/OpenPathTimers.h"
#include "../Core/CoreNames.h"
#import "../Core/SimPlaylistNotifications.h"
#include "ComponentInfo.h"
#include "LayoutCache.h"
#include "PlaylistKindsService.h"
#include "Services.h"
#if SIMPLAYLIST_PROBE
#import "OpenPathProbe.h"
#endif

#import <Foundation/Foundation.h>

#include <cstring>
#include <optional>
#include <string>
#include <utility>

namespace {

#if SIMPLAYLIST_PROBE
simplaylist::RouterProbeCounts g_probeCounts;
uint64_t g_forkBeganNs = 0;

const char *roleWord(jl_router::Role role) {
    switch (role) {
        case jl_router::Role::Browser: return "browser";
        case jl_router::Role::NowPlaying: return "nowplaying";
        case jl_router::Role::None: break;
    }
    return "other";
}
#endif

constexpr bool sameGuid(const GUID &a, const GUID &b) {
    for (size_t i = 0; i < 8; i++) {
        if (a.Data4[i] != b.Data4[i]) return false;
    }
    return a.Data1 == b.Data1 && a.Data2 == b.Data2 && a.Data3 == b.Data3;
}
static_assert(sameGuid(kRouterOriginProperty, jl_router::kOriginProperty), "BrowsingVerbs reads the origins the router writes");

jl_router::Instance &instance();
BrowsingVerbs &verbs();

// The router's marks as the probe's (OpenPathTimers.h), and in a probe build the trial's counts: from the router's hooks
// and from SimPlaylist's own Play (ServiceTrace), which times its fork with the same span. In every build, too, an
// origin's write feeds the band's memo (W18b, BrowsingVerbs::originWritten): were this hook ever made probe-only, the band would hash
// at every check again, slower but never wrong.
void routerMark(jl_router::Mark mark, int64_t a, int64_t b) {
    switch (mark) {
        case jl_router::Mark::LockInstalled:
            SPL_MARK(router_lock, 1, (int32_t)a, (int32_t)b);
#if SIMPLAYLIST_PROBE
            g_probeCounts.lockInstalls++;
#endif
            break;
        case jl_router::Mark::LockUninstalled:
            SPL_MARK(router_lock, 2, (int32_t)a, (int32_t)b);
            break;
        case jl_router::Mark::PropertySet:
            SPL_MARK(router_prop, (int32_t)a, (int32_t)b);
#if SIMPLAYLIST_PROBE
            g_probeCounts.propertyWrites++;
#endif
            if (a == (int64_t)jl_router::Prop::Origin && b >= 0) verbs().originWritten((size_t)b);
            break;
        case jl_router::Mark::LockReached:
#if SIMPLAYLIST_PROBE
            g_probeCounts.lockReached++;
            if (b == 1) g_probeCounts.lockForked++;
#endif
            break;
        case jl_router::Mark::ForkBegin:
            SPL_BEGIN(router_fork);
#if SIMPLAYLIST_PROBE
            g_forkBeganNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
#endif
            break;
        case jl_router::Mark::ForkEnd:
            SPL_END(router_fork, (int32_t)a, (int32_t)b);
#if SIMPLAYLIST_PROBE
            g_probeCounts.forks++;
            g_probeCounts.lastForkResult = (int)a;
            g_probeCounts.lastForkNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - g_forkBeganNs;
#endif
            break;
    }
    (void)a;
    (void)b;
}

// The router's config through SimPlaylist's shared keys (overlay and pin aware in a probe build), the switch through
// browsingModeRead (D250: 0 unless a probe sets it), its console lines under SimPlaylist's name, its marks as the probe's,
// and its changes as an event panels can hear (K4).
jl_router::Hooks makeHooks() {
    jl_router::Hooks hooks;
    hooks.readInt = [](const char *key, int64_t fallback) {
        if (key && std::strcmp(key, jl_router::kModeKey) == 0) return simplaylist::browsingModeRead();
        return simplaylist_config::getSharedConfigInt(key, fallback);
    };
    hooks.readGuid = [](const char *key) -> std::optional<jl_router::Id> {
        const std::optional<GUID> guid = simplaylist_config::getSharedConfigGuid(key);
        if (!guid) return std::nullopt;
        return jl_router::idOfGuid(*guid);
    };
    hooks.writeGuid = [](const char *key, const jl_router::Id &id) {
        simplaylist_config::setSharedConfigGuid(key, jl_router::guidOfId(id));
    };
    hooks.readString = [](const char *key) { return simplaylist_config::getSharedConfigString(key, ""); };
    hooks.writeString = [](const char *key, std::string_view value) {
        simplaylist_config::setSharedConfigString(key, std::string(value).c_str());
    };
#if SIMPLAYLIST_PROBE
    // D230, K2: in every probe build a Play the router makes is written down, never started.
    hooks.start = [](size_t playlist, size_t item) {
        g_probeCounts.starts++;
        g_probeCounts.lastStartPlaylist = playlist;
        g_probeCounts.lastStartItem = item;
        const char *role = roleWord(instance().router().roleOf(playlist));
        spl_probe::noteRecorded("router_start", std::string("playlist=") + role + " item=" + std::to_string(item));
    };
#endif
    hooks.log = [](const std::string &line) { FB2K_console_formatter() << "[SimPlaylist] " << line.c_str(); };
    // In every build, not the probe's alone: the band's memo hears the router's origin writes here (W18b, routerMark).
    hooks.mark = routerMark;
    // On main, from the start hop and every browsingChanged: the cached mode, then the event role panels hear (W14).
    hooks.changed = [](bool on) {
        verbs().applied(on);
#if SIMPLAYLIST_PROBE
        g_probeCounts.events++;
        g_probeCounts.lastEventOn = on;
#endif
        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistBrowsingChangedNotification object:nil];
    };
    return hooks;
}

// Made at first use and never destroyed: a hop or a lock can still ask after on_quit, and the Instance's own flag answers
// then (K8).
jl_router::Instance &instance() {
    static jl_router::Instance *router = new jl_router::Instance(makeHooks());
    return *router;
}

class ServiceRouter final : public BrowsingRouter {
public:
    void start() override { instance().start(); }
    void stop() override { instance().stop(); }
    void browsingChanged() override { instance().browsingChanged(); }
    std::optional<size_t> find(jl_router::Role role) override { return router().find(role); }
    std::optional<size_t> ensure(jl_router::Role role, jl_router::CreateWhy why) override { return router().ensure(role, why); }
    jl_router::Role roleOf(size_t playlist) override { return router().roleOf(playlist); }
    std::optional<jl_router::Origin> origin(size_t playlist) override { return router().origin(playlist); }
    jl_router::Result show(const metadb_handle_list &tracks, const jl_router::Origin &origin) override {
        return router().show(tracks, origin);
    }
    jl_router::Result restore(const metadb_handle_list &tracks, const jl_router::Origin &origin) override {
        return router().restore(tracks, origin);
    }
    jl_router::Result play(const metadb_handle_list &tracks, size_t start, const jl_router::Origin &origin,
                           jl_router::Context context) override {
        return router().play(tracks, start, origin, context);
    }
    jl_router::Result forkFromBrowser(const metadb_handle_list &tracks, size_t item,
                                      const jl_router::Origin &origin) override {
        return router().forkFromBrowser(tracks, item, origin);
    }
    jl_router::Result addToQueue(const metadb_handle_list &tracks) override { return router().addToQueue(tracks); }
    std::optional<size_t> save(size_t playlist, const std::string &name) override { return router().save(playlist, name); }

private:
    static jl_router::Router<jl_router::SdkHost> &router() { return instance().router(); }
};

// The verbs' marks, and in a probe build the trial's counts.
class ServiceTrace final : public BrowsingTrace {
public:
    void playBegins(size_t item, bool) override { routerMark(jl_router::Mark::ForkBegin, (int64_t)item, 0); }
    void playEnded(jl_router::Result result, size_t item, [[maybe_unused]] bool found) override {
#if SIMPLAYLIST_PROBE
        (found ? g_probeCounts.foundPlays : g_probeCounts.directPlays)++;
#endif
        routerMark(jl_router::Mark::ForkEnd, (int64_t)result, (int64_t)item);
    }
    void showBegins([[maybe_unused]] bool found) override {
#if SIMPLAYLIST_PROBE
        if (found) g_probeCounts.lastShowAtNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
#endif
    }
    void showEnded([[maybe_unused]] jl_router::Result result, [[maybe_unused]] bool found) override {
#if SIMPLAYLIST_PROBE
        if (found) g_probeCounts.lastShowNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - g_probeCounts.lastShowAtNs;
        g_probeCounts.shows++;
        g_probeCounts.lastShowResult = (int)result;
#endif
    }
    void foundQueued([[maybe_unused]] jl_router::Result result) override {
#if SIMPLAYLIST_PROBE
        if (result == jl_router::Result::Done) g_probeCounts.foundQueues++;
#endif
    }
    void hashBegins([[maybe_unused]] bool band) override {
        if (band) SPL_BEGIN(band_hash);
#if SIMPLAYLIST_PROBE
        (band ? g_probeCounts.bandHashes : g_probeCounts.holdHashes)++;
#endif
    }
    void hashEnded([[maybe_unused]] size_t tracks, [[maybe_unused]] bool band) override {
        if (band) SPL_END(band_hash, (int32_t)tracks);
    }
    void ownerRead() override {
#if SIMPLAYLIST_PROBE
        simplaylist::notePlaylistKindsOwnerRead();
#endif
    }
};

// Never destroyed, as the Instance.
BrowsingVerbs &verbs() {
    static BrowsingVerbs *held = new BrowsingVerbs({
        *new ServiceRouter(),
        simplaylist::profileLayouts(),
        JL_COMPONENT_FILE,
        [] { return simplaylist::browsingModeRead(); },
        [](const PlaylistRef &saved, std::string_view kind) { simplaylist::markSavedRadio(saved, kind); },
        *new ServiceTrace(),
        jl::makeClock(),
        [] { simplaylistNotices().post({.kind = Notice::Kind::BrowserBack}); },
    });
    return *held;
}

}  // namespace

namespace simplaylist {

BrowsingVerbs &browsingVerbs() { return verbs(); }

void startPlayRouter() { verbs().start(); }
void stopPlayRouter() { verbs().stop(); }

bool browsingOn() { return verbs().browsingOn(); }
bool routerApplied() { return verbs().routerApplied(); }
void browsingChanged() { verbs().browsingChanged(); }

int64_t browsingModeRead() {
    std::optional<int64_t> probeValue;
    bool offered = kBrowsingOffered;
#if SIMPLAYLIST_PROBE
    int64_t pinned = 0;
    if (spl_probe::configOverlayReadInt(jl_router::kModeKey, &pinned)) probeValue = pinned;
    // N11: the negative control of --browsing-hidden, probe builds only.
    if (spl_probe::browsingOfferedByPlan()) offered = true;
#endif
    return effectiveBrowsingMode(probeValue, offered, [] { return BrowsingVerbs::storedMode(); });
}

bool storeBrowsingMode(int64_t mode) { return verbs().storeMode(mode); }

jl_router::Role roleOfIndex(size_t playlist) { return verbs().roleOf(playlist); }
std::optional<jl_router::Origin> originOfIndex(size_t playlist) { return verbs().originOf(playlist); }

PlaylistRole playlistRoleOfIndex(size_t playlist) {
    switch (roleOfIndex(playlist)) {
        case jl_router::Role::Browser: return PlaylistRole::Browser;
        case jl_router::Role::NowPlaying: return PlaylistRole::NowPlaying;
        case jl_router::Role::None: break;
    }
    return PlaylistRole::None;
}

bool playFromBrowserAt(size_t browser, size_t item) { return verbs().playFromBrowser(browser, item); }
bool queueTracksAt(size_t playlist, const std::vector<size_t> &positions) { return verbs().queueTracks(playlist, positions); }
bool showTracksAt(size_t playlist, const std::vector<size_t> &positions) { return verbs().showTracks(playlist, positions); }

bool browserHoldsShow(ShowHold &hold) { return verbs().holds(hold); }
BrowserContent browserContent() { return verbs().browserContent(); }
bool canBrowserBack() { return verbs().canGoBack(); }
bool browserBack() { return verbs().goBack(); }
std::optional<ShowHold> browserHold() { return verbs().browserHold(); }
bool showFound(metadb_handle_list_cref tracks, const FoundShow &show, const TrackSet *set, ShowBy by,
               std::optional<ShowHold> &hold) {
    return verbs().showFound(tracks, show, set, by, hold);
}
bool playFound(metadb_handle_list_cref tracks, size_t start, const FoundShow &show, bool single) {
    return verbs().playFound(tracks, start, show, single);
}
bool queueFound(metadb_handle_list_cref tracks) { return verbs().queueFound(tracks); }

std::optional<size_t> findRole(PanelRole role) { return verbs().find(role); }
std::optional<size_t> ensureRole(PanelRole role, RoleEnsure why) { return verbs().ensure(role, why); }
bool roleOwnerRecorded(PanelRole role) { return verbs().ownerRecorded(role); }
std::string heldOriginLabel(size_t playlist) { return verbs().heldLabel(playlist); }
bool browserHoldsRadio() { return verbs().browserHoldsRadio(); }
std::optional<size_t> browserEchoAt(size_t playlist) { return verbs().browserEcho(playlist); }
std::optional<size_t> saveRolePlaylistAt(size_t playlist, const std::string &name) { return verbs().save(playlist, name); }

#if SIMPLAYLIST_PROBE
RouterProbeCounts routerProbeCounts() {
    return g_probeCounts;
}

jl_router::Instance &routerProbeInstance() {
    return instance();
}
#endif

}  // namespace simplaylist
