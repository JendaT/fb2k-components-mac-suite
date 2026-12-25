//
//  TidalSync.cpp
//

#include "tidal/fb2k/TidalSync.h"

#include "tidal/fb2k/TidalHost.h"
#include "tidal/fb2k/TidalMenuActions.h"
#include "tidal/fb2k/TidalPlaylistHost.h"

JL_COMPONENT_BEGIN(tidal)

std::unique_ptr<SyncRunner> makeSyncRunner(ApiClient api, std::shared_ptr<Executor> executor, SyncMapFile mapFile, TrackSeeder seed, SessionCheck hasSession) {
    PlaylistSyncDeps deps{.api = std::move(api), .executor = executor, .host = makePlaylistHost(), .mapFile = std::move(mapFile), .seed = std::move(seed)};
    return std::make_unique<SyncRunner>(SyncRunnerDeps{.executor = std::move(executor),
                                                       .hasSession = std::move(hasSession),
                                                       .sync =
                                                           [deps = std::move(deps), sync = std::shared_ptr<PlaylistSync>()]() mutable {
                                                               if (!sync) sync = std::make_shared<PlaylistSync>(deps);
                                                               return sync;
                                                           },
                                                       .confirm = confirmSync,
                                                       .showMessage = showMessage});
}

SyncRunner &syncRunner() {
    // Never destroyed: requests may end while the program does.
    static auto *const runner = [] {
        const TidalPlatform &platform = component().platform;
        return makeSyncRunner(platform.api, platform.executor, platform.syncMapFile,
                              [&streams = platform.services.streams](const ListOf<Track> &tracks) { streams.seedTracks(tracks); }, platform.hasSession)
            .release();
    }();
    return *runner;
}

bool canStartSync() { return syncRunner().canStart(); }

std::optional<std::string> startSync(SyncDirection direction) { return syncRunner().start(direction, nullptr); }

JL_COMPONENT_END
