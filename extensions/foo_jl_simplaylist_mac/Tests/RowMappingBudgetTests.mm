//
//  RowMappingBudgetTests.mm
//  foo_simplaylist_mac
//
//  Complexity regression test for LayoutModel's row mapping.
//
//  The functional suites all run on fixtures of itemCount <= 64 and groups <= 8,
//  so an accidental rewrite of playlistIndexForRow / rowForPlaylistIndex /
//  rowAtY into a linear scan produces identical output and passes every
//  one of them. Wall-clock is the wrong instrument here: the suites run under
//  ASan at -O1, where timings are noisy enough that any threshold loose enough
//  not to flake is also loose enough to miss a regression.
//
//  So this measures *probes* instead. Every read a query makes of an input list
//  or of a row cache goes through the model's JL_LAYOUT_PROBE, which counts here,
//  and each query is given a budget on a deliberately large fixture. Because the
//  budgets are logarithmic and the fixture is not, an O(N) regression overshoots
//  by orders of magnitude, far outside anything that could flake.
//

#include "TestHarness.h"

#include <cstdint>
#include <cstdlib>
#include <functional>
#include <string>
#include <vector>

static int64_t g_probes = 0;
#define JL_LAYOUT_PROBE() (g_probes++)
#include "../src/Core/LayoutModel.cpp"

using namespace simplaylist;

// ---------------------------------------------------------------------------
// Fixture
// ---------------------------------------------------------------------------

// Large enough that log2 and N are unmistakably different: log2(20000) ~ 14.3,
// so a budget in the hundreds cannot be reached by anything logarithmic and
// cannot be missed by anything linear.
static const int64_t kItems = 200000;
static const int64_t kGroups = 20000;         // 10 tracks per group
static const int64_t kSubgroupEvery = 3;      // 3 subgroups per group

// The rebuilds are never measured: they are legitimately O(groups), worstProbes
// zeroes the counter before each sample, and the model is left fully built here,
// as in a real panel, so no query pays for a rebuild that belongs to setup.
static LayoutModel makeModel(int64_t headerDisplayStyle) {
    LayoutModel m;
    m.itemCount = kItems;
    m.rowHeight = 20;
    m.headerHeight = 26;
    m.setHeaderDisplayStyle(headerDisplayStyle);

    // Subgroups start partway into each group, so subgroupStarts never
    // coincides with groupStarts and the searches cannot short-circuit.
    const int64_t tracksPerGroup = kItems / kGroups;
    std::vector<int64_t> starts;
    std::vector<int64_t> padding;
    std::vector<int64_t> subStarts;
    std::vector<std::string> subHeaders;
    std::vector<int64_t> subPerGroup;
    for (int64_t g = 0; g < kGroups; g++) {
        starts.push_back(g * tracksPerGroup);
        padding.push_back(g % 3);
        int64_t inThisGroup = 0;
        for (int64_t k = kSubgroupEvery; k < tracksPerGroup; k += kSubgroupEvery) {
            subStarts.push_back(g * tracksPerGroup + k);
            subHeaders.push_back("Disc " + std::to_string(k / kSubgroupEvery + 1));
            inThisGroup++;
        }
        subPerGroup.push_back(inThisGroup);
    }
    m.setGroupStarts(starts);
    m.setGroupPaddingRows(padding);
    m.setSubgroupStarts(subStarts);
    m.subgroupHeaders = subHeaders;
    m.subgroupCountPerGroup = subPerGroup;
    m.rebuildPaddingCache();
    m.rebuildSubgroupRowCache();
    return m;
}

// Run `block` over a spread of positions and report the worst single-call probe
// count. The worst case is what a budget has to hold, and averaging would let a
// regression hide behind the cheap queries near index 0.
static int64_t worstProbes(int64_t samples, const std::function<void(int64_t)> &block) {
    int64_t worst = 0;
    for (int64_t s = 0; s < samples; s++) {
        g_probes = 0;
        block(s);
        if (g_probes > worst) worst = g_probes;
    }
    return worst;
}

// Set BUDGET_REPORT=1 to print the measured worst case for each query. Useful
// when re-tuning a budget after an intentional change to the mapping.
static void checkBudget(const char *what, int64_t measured, int64_t budget) {
    if (getenv("BUDGET_REPORT")) {
        printf("  %-24s %5lld probes (budget %lld)\n", what, (long long)measured, (long long)budget);
    }
    g_checks++;
    if (measured > budget) {
        g_failures++;
        printf("FAIL %s:%d [%s] %s: %lld probes, budget %lld "
               "(a linear scan of this fixture would cost ~%lld)\n",
               __FILE__, __LINE__, g_context.c_str(), what,
               (long long)measured, (long long)budget, (long long)kGroups);
    }
}

int main(void) {
    {

    // Sanity first: if the fixture or the counting is wrong, every budget below
    // passes trivially and the suite is worthless.
    {
        g_context = "fixture";
        const LayoutModel m = makeModel(0);
        CHECK_EQ(m.groupStarts().size(), kGroups, "group count");
        CHECK_EQ(m.itemCount, kItems, "item count");
        CHECK(m.subgroupStarts().size() > kGroups, "subgroups outnumber groups");

        // Prove the counter counts, of the lists and of the row caches, or every
        // budget below passes for the wrong reason. rowForPlaylistIndex reads only
        // the lists, and rowForGroupHeader only a row cache.
        for (int64_t idx = 0; idx < kItems; idx += 9973) {
            g_probes = 0;
            (void)m.rowForPlaylistIndex(idx);
            CHECK(g_probes > 0, "a read of a list is counted");
        }
        g_probes = 0;
        (void)m.rowForGroupHeader(kGroups / 2);
        CHECK_EQ(g_probes, 1, "the row cache's one read is counted, and no list is read");

        // The mapping must still be correct — a fast wrong answer is no use.
        for (int64_t idx = 0; idx < kItems; idx += 4999) {
            int64_t row = m.rowForPlaylistIndex(idx);
            CHECK_EQ(m.playlistIndexForRow(row), idx, "row <-> index round trip");
        }
    }

    // Budgets sit above the measured worst case and far below both a linear
    // rewrite and the pre-optimisation cost, so they catch a regression in
    // either direction without flaking.
    //
    // Measured now, against what the same query cost when rowForGroupHeader
    // still binary-searched subgroupStarts on every call, counting reads of the lists
    // and of the row caches together:
    //
    //   query                  before   now   budget
    //   playlistIndexForRow      290    27       50
    //   rowForPlaylistIndex       48    48      200
    //   groupIndexForRow         270    15       50
    //   rowForGroupHeader         18     1        8
    //   yOffsetForRow            288    16       50
    //   rowAtY             10338   576     1000
    //
    // groupIndexForRow is one vector read per step of its search. A linear
    // rewrite would cost up to 20000 there, and about 40000 per step of
    // rowAtY, which fell furthest because it nested four searches — a
    // binary search over rows, each probe calling yOffsetForRow, which called
    // groupIndexForRow, whose every probe called rowForGroupHeader and thus a
    // search over subgroupStarts. In style 3 rowAtY measures 0: with no
    // header rows it is arithmetic only, and its budget still catches a group
    // search coming back.
    //
    // playlistIndexForRow was 18 until E1, when the subgroup rows went from an
    // NSIndexSet, whose own searches no counter saw, to a list of the model's
    // whose reads count: a search inside the row's group for a subgroup header on
    // the row, and two for the ones above it, a few reads each.
    //
    // rowForPlaylistIndex is unchanged by design: it runs its own search over
    // groupStarts and calls subgroupCountBeforePlaylistIndex directly, neither
    // of which goes through rowForGroupHeader.
    {
        g_context = "budget-style-0";
        const LayoutModel m = makeModel(0);
        const int64_t rows = m.rowCount();

        checkBudget("playlistIndexForRow",
                    worstProbes(64, [&](int64_t s) {
                        (void)m.playlistIndexForRow((rows - 1) * s / 63);
                    }), 50);

        checkBudget("rowForPlaylistIndex",
                    worstProbes(64, [&](int64_t s) {
                        (void)m.rowForPlaylistIndex((kItems - 1) * s / 63);
                    }), 200);

        checkBudget("groupIndexForRow",
                    worstProbes(64, [&](int64_t s) {
                        (void)m.groupIndexForRow((rows - 1) * s / 63);
                    }), 50);

        checkBudget("rowForGroupHeader",
                    worstProbes(64, [&](int64_t s) {
                        (void)m.rowForGroupHeader((kGroups - 1) * s / 63);
                    }), 8);

        checkBudget("rowAtY",
                    worstProbes(64, [&](int64_t s) {
                        double maxY = m.totalContentHeight();
                        (void)m.rowAtY(maxY * s / 63);
                    }), 1000);

        checkBudget("yOffsetForRow",
                    worstProbes(64, [&](int64_t s) {
                        (void)m.yOffsetForRow((rows - 1) * s / 63);
                    }), 50);
    }

    // Header style 3 takes the other branch of rowForGroupHeader, which every
    // row query above sits on top of. It gets its own budgets so a regression
    // cannot hide in the branch the default style does not exercise.
    {
        g_context = "budget-style-3";
        const LayoutModel m = makeModel(3);
        const int64_t rows = m.rowCount();

        checkBudget("playlistIndexForRow",
                    worstProbes(64, [&](int64_t s) {
                        (void)m.playlistIndexForRow((rows - 1) * s / 63);
                    }), 50);

        checkBudget("rowForPlaylistIndex",
                    worstProbes(64, [&](int64_t s) {
                        (void)m.rowForPlaylistIndex((kItems - 1) * s / 63);
                    }), 200);

        checkBudget("rowAtY",
                    worstProbes(64, [&](int64_t s) {
                        double maxY = m.totalContentHeight();
                        (void)m.rowAtY(maxY * s / 63);
                    }), 200);
    }

    }
    TEST_MAIN_END();
}
