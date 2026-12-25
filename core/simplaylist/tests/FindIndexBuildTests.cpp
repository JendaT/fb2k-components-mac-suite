//
//  FindIndexBuildTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for FindIndexBuild: a row per track, when it looks if it should stop, and what a throw leaves.
//  Run by Scripts/build.sh.
//

#include "simplaylist/FindIndexBuild.h"
#include "TestHarness.h"

#include <stdexcept>
#include <vector>

using namespace jl::simplaylist;

int main() {
    const auto never = [] { return false; };
    const auto text = [](size_t i) { return "track " + std::to_string(i); };

    g_context = "a row per track";
    const auto index = buildFindIndex(5, text, never);
    CHECK(index && *index, "built");
    CHECK_EQ((*index)->size(), (size_t)5, "rows");
    const auto none = buildFindIndex(0, text, [] { return true; });
    CHECK(none && *none && (*none)->size() == 0, "no tracks: an empty index, never stopped");

    g_context = "stopping";
    size_t made = 0, asked = 0;
    const auto counted = [&](size_t i) { return made++, text(i); };
    CHECK(!buildFindIndex(10, counted, [] { return true; }), "stopped before the first");
    CHECK_EQ(made, (size_t)0, "with no text read");
    CHECK(!buildFindIndex(20000, counted, [&] { return ++asked == 3; }), "stopped in the middle");
    CHECK_EQ(made, 2 * kFindStopStride, "two strides on");
    asked = 0;
    CHECK(buildFindIndex(kFindStopStride + 1, text, [&] { return ++asked > 2; }).has_value(), "not stopped");
    CHECK_EQ(asked, (size_t)2, "asked once a stride");

    g_context = "a throw";
    const auto failed = buildFindIndex(3, [](size_t i) { return i == 1 ? throw std::runtime_error("no") : std::string("a"); }, never);
    CHECK(failed && !*failed, "no index, but an answer");
    const auto odd = buildFindIndex(3, [](size_t) -> std::string { throw 1; }, never);
    CHECK(odd && !*odd, "whatever was thrown");
    TEST_MAIN_END();
}
