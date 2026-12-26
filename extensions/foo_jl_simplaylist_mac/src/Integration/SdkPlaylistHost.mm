//
//  SdkPlaylistHost.mm
//  foo_simplaylist_mac
//
//  See SdkPlaylistHost.h.
//

#include "SdkPlaylistHost.h"

#import <Foundation/Foundation.h>

#import "PlaylistCallbacks.h"
#include "HostServices.h"
#include "PlayRouterService.h"
#include "SDKGuard.h"
#import "../Core/ImportURLString.h"
#include "../Core/ShutdownGate.h"
#if SIMPLAYLIST_PROBE
#include "../Core/OpenPathTimers.h"
#import "OpenPathProbe.h"
#endif

namespace simplaylist {

namespace {

// Never destroyed, so nothing at exit tears it down under a late hop.
SortJobs &headerSorts() {
    static auto *sorts = new SortJobs(hostExecutor(), hostQuitGate(), [](const char *what, const std::function<void()> &body) {
        return jl::simplaylist::runGuarded(what, body);
    });
    return *sorts;
}

// Finder's order.
std::vector<size_t> finderOrder(const std::vector<std::optional<std::string>> &names) {
    std::vector<NSString *> texts;
    NSMutableArray<NSNumber *> *places = [NSMutableArray arrayWithCapacity:names.size()];
    for (const std::optional<std::string> &name : names) {
        [places addObject:@(texts.size())];
        texts.push_back(name ? [NSString stringWithUTF8String:name->c_str()] : nil);
    }
    const auto *read = &texts;
    [places sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        NSString *name = (*read)[a.unsignedLongValue], *other = (*read)[b.unsignedLongValue];
        return [name localizedStandardCompare:other];
    }];
    std::vector<size_t> order;
    order.reserve(names.size());
    for (NSNumber *place in places) order.push_back(place.unsignedLongValue);
    return order;
}

// A file reference URL is the file's path, resolved now; one whose file is gone has nothing to import.
std::optional<ImportSource> importSourceOf(const std::string &url) {
    if (!url.starts_with("file:///.file/id=")) return importSourceOfUrl(url);
    const char *path = importURLFromString(url).path.UTF8String;
    return path ? importSourceOfPath(path) : std::nullopt;
}

const SdkPlaylists::Services &services() {
    static const auto *made = new SdkPlaylists::Services{
        hostQuitGate(), headerSorts(), [] { return SimPlaylistCallbackManager::instance().changesPending(); }, finderOrder,
        importSourceOf};
    return *made;
}

#if SIMPLAYLIST_PROBE
// The playlist by the router's role only, never a name.
const char *probeRoleWord(t_size index) {
    switch (roleOfIndex(index)) {
        case jl_router::Role::Browser: return "browser";
        case jl_router::Role::NowPlaying: return "nowplaying";
        case jl_router::Role::None: break;
    }
    return "other";
}
#endif

}  // namespace

void stopHeaderSortsForQuit() { headerSorts().stopForQuit(); }

SdkPlaylistHost::SdkPlaylistHost() : SdkPlaylists(services()) {}

bool SdkPlaylistHost::browsingOn() { return simplaylist::browsingOn(); }
PlaylistRole SdkPlaylistHost::roleAt(t_size index) { return playlistRoleOfIndex(index); }
bool SdkPlaylistHost::playFromBrowserAt(t_size index, size_t item) { return simplaylist::playFromBrowserAt(index, item); }
void SdkPlaylistHost::queueTracksAt(t_size index, const std::vector<size_t> &positions) {
    simplaylist::queueTracksAt(index, positions);
}
bool SdkPlaylistHost::showAt(t_size index, const std::vector<size_t> &positions) { return showTracksAt(index, positions); }

#if SIMPLAYLIST_PROBE
void SdkPlaylistHost::playDefault(t_size index, size_t item) {
    if (!SPL_PROBE_ARMED()) return SdkPlaylists::playDefault(index, item);
    spl_probe::noteRecorded("default_action", std::string("playlist=") + probeRoleWord(index) + " item=" + std::to_string(item));
}

void SdkPlaylistHost::playOrPause() {
    if (!SPL_PROBE_ARMED()) return SdkPlaylists::playOrPause();
    auto pc = playback_control::get();
    spl_probe::noteRecorded("play_pause", std::string("playing=") + (pc->is_playing() ? "1" : "0") +
                                              " paused=" + (pc->is_paused() ? "1" : "0"));
}
#endif

}  // namespace simplaylist
