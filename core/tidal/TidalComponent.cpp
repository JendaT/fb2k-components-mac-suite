//
//  TidalComponent.cpp
//

#include "tidal/TidalComponent.h"

#include "tidal/TidalLog.h"
#include "tidal/TidalQuit.h"

JL_COMPONENT_BEGIN(tidal)

TidalComponent::TidalComponent(TidalPlatform parts)
    : platform(std::move(parts)), covers(platform.services.streams, platform.coverHttp) {}

SourceEngine &TidalComponent::sourceEngine() {
    if (!sourceEngine_) {
        sourceEngine_ = std::make_unique<SourceEngine>(SourceEngineDeps{
            .executor = platform.executor,
            .search = platform.services.sourceSearch,
            .resolve = platform.services.sourceResolve,
            .hasSession = platform.hasSession,
            .lastRefresh =
                [lastRefresh = platform.lastRefresh] {
                    const RefreshOutcome last = lastRefresh();
                    if (last.wasTerminal) return TidalRefresh::rejected;
                    return last.error ? TidalRefresh::failed : TidalRefresh::ok;
                },
            .rateLimitDelay = platform.rateLimitDelay});
    }
    return *sourceEngine_;
}

void TidalComponent::start() {
    platform.loadStoredSession();
    platform.openDownloads();
    logInfo(platform.isAuthenticated() ? "Component loaded (authenticated)"
                                       : "Component loaded (not authenticated - configure in Preferences)");
}

void TidalComponent::quit() {
    // From here on the search and resolve services deliver nothing.
    setQuitting();
    // Waits for the worker that touches the metadb.
    if (sourceEngine_) sourceEngine_->shutdown();
    logInfo("Component unloading");

    // While the settings and the console still work: an answer that lands later would use both, and enter services that
    // are gone. The lookups' answers come through the client's requests, so they end first; then the requests, and only
    // then what their answers go into.
    platform.endLookups();
    platform.closeClient();
    platform.services.streams.shutdown();
    platform.dash.shutdown();
    platform.endDownloads();

    // Static destructors log, too.
    setLogBackend(nullptr);
}

JL_COMPONENT_END
