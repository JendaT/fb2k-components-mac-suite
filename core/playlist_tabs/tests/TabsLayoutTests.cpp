#include "playlist_tabs/TabsLayout.h"
#include "common/tests/Check.h"
using namespace jl;
using namespace jl::playlist_tabs;

TEST(widthsFollowTheTextWithinLimits) {
    const std::vector<double> text{5, 60.2, 900};
    const BarLayout bar = layoutBar({1000, 26}, text);
    CHECK_EQ(bar.tabs.size(), 3u);
    CHECK_EQ(bar.tabs[0].w, kMinTabWidth);
    CHECK_EQ(bar.tabs[1].w, 61 + 2 * kTabPadding);
    CHECK_EQ(bar.tabs[2].w, kMaxTabWidth);
    CHECK_EQ(bar.tabs[1].x, bar.tabs[0].x + bar.tabs[0].w + kTabGap);
}

TEST(newButtonFollowsTheTabsThenStaysAtTheEdge) {
    const std::vector<double> few{50}, many(200, 50);
    const BarLayout loose = layoutBar({500, 26}, few), full = layoutBar({500, 26}, many);
    CHECK_EQ(loose.newButton.x, loose.rowWidth);
    CHECK_EQ(full.newButton.x, 500 - kNewButtonWidth);
    CHECK_EQ(full.visible.w, 500 - kNewButtonWidth);
    CHECK(full.rowWidth > full.visible.w);
}

TEST(aBarWithoutRoomHasNoNegativeSizes) {
    const std::vector<double> text{50};
    const BarLayout bar = layoutBar({10, 0}, text);
    CHECK_EQ(bar.visible.w, 0.0);
    CHECK_EQ(bar.visible.h, 0.0);
    CHECK_EQ(layoutBar({500, 26}, {}).tabs.size(), 0u);
}

TEST(aDraggedTabGoesToTheNearestGap) {
    const std::vector<double> text{60, 60};
    const auto tabs = layoutBar({500, 26}, text).tabs;
    CHECK_EQ(insertionIndex(tabs, -50), 0u);
    CHECK_EQ(insertionIndex(tabs, tabs[0].x + 1), 0u);
    CHECK_EQ(insertionIndex(tabs, tabs[0].x + tabs[0].w - 1), 1u);
    CHECK_EQ(insertionIndex(tabs, 9999), 2u);
    CHECK_EQ(insertionX(tabs, 1), tabs[0].x + tabs[0].w + kTabGap / 2);
    CHECK_EQ(insertionX(tabs, 2), tabs[1].x + tabs[1].w + kTabGap / 2);
    CHECK_EQ(insertionX({}, 0), kTabGap / 2);
}
