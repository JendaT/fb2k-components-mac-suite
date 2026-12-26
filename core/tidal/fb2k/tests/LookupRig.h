#pragma once
//
//  LookupRig.h
//
//  LookupScenarios.h on the component's lookup service. The platform's test
//  gives the cache file.
//

#include "LookupScenarios.h"
#include "tidal/fb2k/TidalHost.h"
#include "tidal/fb2k/TidalLookupService.h"
#include <stdexcept>

JL_COMPONENT_BEGIN(tidal)

// Each scenario has its own.
TidalPlatform tidalPlatform() { throw std::logic_error("not here"); }

namespace lookups {

class CoreRig : public Rig {
public:
    explicit CoreRig(LookupCacheFile file) : file_(std::move(file)) {}

    void restart() override {
        const std::shared_ptr<Clock> clock(executor(), &executor()->clock());
        const ApiClient api(ApiServices{.http = std::make_shared<syncing::SyncServer>(), .executor = executor(), .clock = clock,
                                        .limiter = std::make_shared<RateLimiter>(), .gates = std::make_shared<ApiGates>()});
        Session session;
        session.accessToken = "test-access";
        session.expiry = clock->wall() + std::chrono::days(30);
        session.countryCode = "US";
        api.setSession(session);
        // What the one before has started may still point to it.
        engine_ = new LookupEngine({.api = api, .executor = executor(), .clock = clock, .file = file_, .isAuthenticated = [] { return isSignedIn(); }});
        service_ = makeLookupService(*engine_);
    }
    void shutdown() override { engine_->shutdown(); }
    jl_tidal_lookup &service() override { return *service_.get_ptr(); }

protected:
    LookupCacheFile file_;

private:
    LookupEngine *engine_ = nullptr;
    jl_tidal_lookup::ptr service_;
};

/// What differs from the recording, or nothing.
inline std::string differenceFrom(const std::map<std::string, std::vector<std::string>> &recorded, Rig &rig, const Scenario &scenario) {
    const auto found = recorded.find(scenario.name);
    if (found == recorded.end()) return std::string(scenario.name) + " isn't recorded";
    return player::firstDifference(scenario.name, outcome(rig, scenario), found->second);
}

}
JL_COMPONENT_END
