#pragma once
//
//  BrowserRig.h
//
//  The component around the browser panel of BrowserScenarios.h: its services
//  on a made-up TIDAL, its playlist sync, the clipboard and the messages. For
//  tests on both platforms; include it once in a program.
//

#include "BrowserScenarios.h"
#define JL_TEST_SYNC_ACTIONS  // below
#include "NoMenuActions.h"
#include "tidal/fb2k/TidalHost.h"
#include "tidal/fb2k/TidalSync.h"

JL_COMPONENT_BEGIN(tidal)
namespace browsing {

inline const ApiClient &api() {
    static const ApiClient &client = *new ApiClient(ApiServices{.http = std::make_shared<BrowserServer>(),
                                                                .executor = executor(),
                                                                .clock = std::shared_ptr<Clock>(executor(), &executor()->clock()),
                                                                .limiter = std::make_shared<RateLimiter>(),
                                                                .gates = std::make_shared<ApiGates>()});
    return client;
}
inline bool hasSession() { return api().session() != nullptr; }

inline const TidalServices &services() {
    static const auto &all = *new TidalServices(
        api(), executor(), std::shared_ptr<Clock>(executor(), &executor()->clock()), std::make_shared<StreamCache>(),
        StreamHost{.ensureValidToken = [](const std::function<void(const std::optional<Failure> &)> &done) { done(std::nullopt); },
                   .preferredQuality = [] { return Quality::Lossless; },
                   .isDashEnabled = [] { return true; }},
        hasSession);
    return all;
}

inline std::optional<std::string> &clipboard() {
    static auto &s = *new std::optional<std::string>;
    return s;
}

/// What differs from the recording, or nothing.
inline std::string differenceFrom(const std::map<std::string, std::vector<std::string>> &recorded, Rig &rig, const Scenario &scenario) {
    const std::string written = outcome(rig, scenario);
    const auto found = recorded.find(scenario.name);
    if (found == recorded.end()) return std::string(scenario.name) + " isn't recorded";
    return player::firstDifference(scenario.name, written, found->second);
}

}

void copyTextToClipboard(const std::string &text) { browsing::clipboard() = text; }
void showMessage(std::string_view title, const std::string &text) { syncing::line("message " + std::string(title) + ": " + text); }
bool confirmSync(std::string_view title, const std::string &) {
    syncing::line("question " + std::string(title));
    return false;
}

TidalPlatform tidalPlatform() {
    using browsing::api, browsing::services, browsing::executor;
    const auto clock = std::shared_ptr<Clock>(executor(), &executor()->clock());
    const auto http = std::make_shared<browsing::BrowserServer>();
    const auto files = std::make_shared<MemoryFiles>();
    files->addFolder("/profile");
    static auto &dash = *new DashCache(DashServices{http, executor(), clock});
    return {.api = api(),
            .services = services(),
            .dash = dash,
            .coverHttp = http,
            .executor = executor(),
            .clock = clock,
            .syncMapFile = jsonSyncMapFile("/profile/map.json", files, clock, std::make_shared<FixedCalendar>()),
            .lookupCacheFile = {},
            .downloadHttp = {},
            .files = {},
            .processes = {},
            .temporaryFolder = {},
            .comesBefore = {},
            .hasSession = browsing::hasSession,
            .isAuthenticated = browsing::hasSession,
            .lastRefresh = [] { return RefreshOutcome{}; },
            .rateLimitDelay = [] { return 0.0; },
            .loadStoredSession = [] {},
            .openDownloads = [] {},
            .endLookups = [] {},
            .closeClient = [] {},
            .endDownloads = [] {}};
}
JL_COMPONENT_END
