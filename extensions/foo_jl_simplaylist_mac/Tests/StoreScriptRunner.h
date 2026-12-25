//
//  StoreScriptRunner.h
//  foo_simplaylist_mac
//
//  Plays each launch of a store script (core/simplaylist/tests/StoreScript.h) in a process of its own, as the stores do
//  some things once a launch: the suite starts itself again with the launch's number.
//

#pragma once

#include "TestHarness.h"
#include "simplaylist/tests/StoreScript.h"

#include <mach-o/dyld.h>
#include <sys/wait.h>

namespace store_script {

template <class Perform>
int runLaunches(const char *fixtureName, int argc, const char *argv[], Perform perform) {
    const auto all = launches(fixtureName);
    if (argc == 2) {
        for (const std::string &line : play(all.at((size_t)std::atoi(argv[1])), perform)) printf("@%s\n", line.c_str());
        return 0;
    }

    char self[4096];
    uint32_t size = sizeof(self);
    CHECK(_NSGetExecutablePath(self, &size) == 0, "this program's path");
    std::vector<std::vector<std::string>> traces;
    for (size_t i = 0; i < all.size(); i++) {
        g_context = all[i][0];
        std::string output;
        FILE *pipe = popen(("'" + std::string(self) + "' " + std::to_string(i)).c_str(), "r");
        CHECK(pipe != nullptr, "the launch starts");
        if (!pipe) continue;
        char buffer[4096];
        for (size_t n; (n = fread(buffer, 1, sizeof(buffer), pipe)) > 0;) output.append(buffer, n);
        CHECK(pclose(pipe) == 0, "the launch ends well");
        traces.emplace_back();
        std::stringstream lines(output);
        for (std::string line; std::getline(lines, line);) {
            if (line.rfind("@", 0) == 0) traces.back().push_back(line.substr(1));
        }
    }
    g_context = fixtureName;
    check(fixtureName, traces);
    TEST_MAIN_END();
}

}  // namespace store_script
