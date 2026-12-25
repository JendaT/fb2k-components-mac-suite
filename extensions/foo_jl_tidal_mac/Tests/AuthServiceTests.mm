//
//  AuthServiceTests.mm
//  foo_jl_tidal_mac
//
//  JLTidalAuthService in the scenarios of core/tidal/tests/AuthScenarios.h:
//  signing in and out, renewing, and what is kept.
//
//  With an argument, writes what it saw to that file.
//

#include "AuthRig.h"

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        replaceSystem();
        tidal::setLogBackend([](tidal::LogLevel level, const char *line) { g_rig->logged(level, line); });
        tidal::debugLoggingCacheRef() = true;

        std::ofstream record;
        if (argc > 1) {
            record.open(argv[1], std::ios::binary);
            record << "# What the sign-in does, scenario by scenario. See ../AuthScenarios.h. Recorded, never edited.\n";
        }
        const auto recorded = readRecorded(JL_FIXTURES "/signin_flow.txt");
        for (const Scenario &scenario : scenarios()) {
            MacRig rig;
            Script user{rig};
            scenario.run(rig, user);
            rig.runMain();
            if (argc > 1) {
                record << "== " << scenario.name << "\n" << rig.written;
                continue;
            }
            const auto expected = recorded.find(scenario.name);
            CHECK(expected != recorded.end(), "%s: recorded", scenario.name);
            if (expected == recorded.end()) continue;
            const auto lines = linesOf(rig.written);
            CHECK_EQ(lines.size(), expected->second.size(), "%s: %zu lines, not %zu", scenario.name, lines.size(), expected->second.size());
            for (std::size_t i = 0; i < std::min(lines.size(), expected->second.size()); ++i) {
                CHECK(lines[i] == expected->second[i], "%s, line %zu:\n    %s\n    not\n    %s", scenario.name, i + 1, lines[i].c_str(),
                      expected->second[i].c_str());
            }
        }
        CHECK_EQ(recorded.size(), scenarios().size(), "every scenario recorded");
    }
    return testHarnessFinish("AuthService");
}
