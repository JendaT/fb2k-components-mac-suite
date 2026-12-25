//
//  MainHopTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for MainHop. Run by Scripts/build.sh.
//

#include "simplaylist/MainHop.h"
#include "TestHarness.h"
#include "common/tests/Fakes.h"

#include <optional>

using jl::simplaylist::MainHop;

int main() {
    g_context = "a hop to main";
    jl::ManualExecutor executor;
    int runs = 0;
    std::optional<MainHop> hop;
    hop.emplace(executor, [&] {
        runs++;
        if (runs == 2) hop->ask();
    });
    executor.runMain();
    CHECK_EQ(runs, 0, "nothing unasked");
    hop->ask();
    hop->ask();
    CHECK_EQ(runs, 0, "never inside the call");
    executor.runMain();
    CHECK_EQ(runs, 1, "once for both");
    hop->ask();
    executor.runMain();
    CHECK_EQ(runs, 3, "asked from inside, it runs again");
    executor.runMain();
    CHECK_EQ(runs, 3, "and then no more");
    hop->ask();
    hop.reset();
    executor.runMain();
    CHECK_EQ(runs, 3, "not once it's gone");
    TEST_MAIN_END();
}
