//
//  IndexRunsTests.cpp
//  foo_simplaylist_mac
//

#include "TestHarness.h"
#include "simplaylist/IndexRuns.h"

using namespace jl::simplaylist;

int main() {
    g_context = "against a look at every place";
    const std::vector<std::vector<IndexRange>> cases{{}, {{0, 3}}, {{2, 4}, {5, 6}, {9, 12}}, {{0, 12}}, {{11, 12}}};
    for (const auto &runs : cases) {
        const IndexRuns set(runs);
        std::vector<bool> in(12, false);
        for (const IndexRange &run : runs) for (size_t i = run.begin; i < run.end; i++) in[i] = true;
        std::vector<IndexRange> again;
        for (size_t i = 0; i < in.size(); i++) {
            CHECK_EQ(set.contains(i), in[i], "contains");
            if (in[i]) appendToRuns(again, i);
        }
        CHECK(again == runs, "the runs again");
        for (size_t start = 0; start <= 12; start++) {
            for (size_t end = start; end <= 12; end++) {
                for (const bool want : {false, true}) {
                    size_t at = start;
                    while (at < end && in[at] != want) at++;
                    CHECK_EQ(set.find(want, start, end), at, "find");
                }
            }
        }
    }
    g_context = "permutations";
    CHECK(isPermutation({}, 0) && isPermutation({2, 0, 1}, 3), "each place once");
    CHECK(!isPermutation({0, 1}, 3) && !isPermutation({0, 0, 1}, 3) && !isPermutation({0, 1, 3}, 3), "one missing, twice or past the end");
    TEST_MAIN_END();
}
