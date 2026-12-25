//
//  BackgroundBuildClockTests.mm
//  foo_simplaylist_mac
//
//  The process's count of detection jobs, which the background builder waits for.
//

#include "../src/Core/BackgroundBuildClock.h"
#include "TestHarness.h"

using namespace simplaylist;

int main() {
    @autoreleasepool {
        {
            g_context = "a detection job counts while its block lives";
            const int before = backgroundBuildActivity().jobs();
            {
                DetectionJobCount job;
                CHECK_EQ(backgroundBuildActivity().jobs(), before + 1, "queued or running");
            }
            CHECK_EQ(backgroundBuildActivity().jobs(), before, "gone with it");
            CHECK(backgroundBuildActivity().last().has_value(), "and its end noted");
        }
    }
    TEST_MAIN_END();
}
