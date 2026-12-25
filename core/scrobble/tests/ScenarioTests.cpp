//
//  ScenarioTests.cpp
//  foo_jl_scrobble_mac
//
//  fixtures/scenarios.txt with the core alone. The Mac component runs the same
//  file with its queue file and the SDK's playback callback.
//

#include "ScenarioRig.h"

TEST(scenarios) {
    scenarios::runAll([] { return std::make_unique<fake::ScrobblerRig>(); });
}

TEST(service_scenarios) {
    scenarios::runFile("service_scenarios.txt", [] { return std::make_unique<fake::ScrobblerRig>(); }, scenarios::run);
}
