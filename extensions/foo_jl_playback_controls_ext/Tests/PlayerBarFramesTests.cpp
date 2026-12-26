//
//  PlayerBarFramesTests.cpp
//  foo_jl_playback_controls_ext
//
//  The built-in Player Bar puts its items where the stacked view had them: line
//  by line against Tests/fixtures/stacked-frames.txt, for views of at least
//  238 x 52. Only a time with less than 30 pt is hidden now.
//

#include "StackedFrames.h"
#include "TestHarness.h"
#include "playback_controls/ArrangementLayout.h"
#include "playback_controls/BuiltIns.h"

using namespace jl;
using namespace jl::playback_controls;

static int g_compared = 0;

static void compare(const stacked_frames::Record &record) {
    const Arrangement &bar = *builtIn(kPlayerBarId);
    const double timeWidth = record.longTime ? 2000 : 0;
    const Solved solved = solve(bar, [&](const Item &i) { return measureOf(i, {timeWidth, 14}); }, record.view, record.scale);
    const auto &buttons = bar.rows[1].zones[0];
    const ItemId ids[] = {bar.rows[0].zones[0][0].id, buttons[0].id, buttons[1].id, buttons[2].id, buttons[3].id,
                          buttons[5].id, bar.rows[1].zones[2][0].id};
    CHECK_EQ(record.frames.size(), std::size(ids), "seven items in a line");
    for (size_t i = 0; i < std::size(ids) && i < record.frames.size(); i++) {
        const Placed *placed = nullptr;
        for (const Placed &p : solved.items) {
            if (p.id == ids[i]) placed = &p;
        }
        g_checks++;
        g_compared++;
        const bool scrap = i == 5 && timeWidth > 0 && record.frames[i].w < 30;
        if (scrap ? !placed : placed && placed->frame == record.frames[i]) continue;
        g_failures++;
        printf("FAIL item %zu at %g x %g, scale %g: '%s'\n", i, record.view.w, record.view.h, record.scale, record.line.c_str());
    }
    CHECK(!solved.overflowButton, "nothing leaves the bar");
}

int main() {
    stacked_frames::each(compare);
    CHECK_EQ(g_compared, 7 * stacked_frames::kRecords, "every width, height and scale");
    TEST_MAIN_END();
}
