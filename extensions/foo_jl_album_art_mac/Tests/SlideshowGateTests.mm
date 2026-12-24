//
//  SlideshowGateTests.mm
//  foo_jl_album_art_mac
//
//  When the Hero view's slideshow may run (album_art/SlideshowGate.h): the full
//  truth table of its eight conditions, with image counts 0 to 3. It runs only
//  when every condition allows it.
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

#import "TestHarness.h"
#include "album_art/SlideshowGate.h"

using namespace jl::album_art;

namespace {

void testTruthTable() {
    TEST_CONTEXT("truth table");
    int rows = 0, mismatches = 0, running = 0;
    for (unsigned bits = 0; bits < (1u << 8); ++bits) {
        for (size_t count = 0; count <= 3; ++count) {
            SlideshowInputs in;
            in.enabled = bits & 1;
            in.inWindow = bits & 2;
            in.hidden = bits & 4;
            in.windowVisible = bits & 8;
            in.pointerOverCover = bits & 16;
            in.footerIdle = bits & 32;
            in.menuOpen = bits & 64;
            in.sheetAttached = bits & 128;
            in.imageCount = count;
            const bool expected = in.enabled && count >= 2 && in.inWindow && !in.hidden && in.windowVisible &&
                                  !in.pointerOverCover && in.footerIdle && !in.menuOpen && !in.sheetAttached;
            const bool got = slideshowShouldRun(in);
            ++rows;
            if (got != expected) ++mismatches;
            if (got) ++running;
        }
    }
    CHECK_EQ(rows, 1024, "every row");
    CHECK_EQ(mismatches, 0, "every row as the rule says");
    CHECK_EQ(running, 2, "only the all-clear rows run (2 and 3 images)");
}

void testEachConditionStops() {
    TEST_CONTEXT("each condition stops it");
    SlideshowInputs clear;
    clear.enabled = true;
    clear.imageCount = 2;
    clear.inWindow = true;
    clear.hidden = false;
    clear.windowVisible = true;
    clear.pointerOverCover = false;
    clear.footerIdle = true;
    clear.menuOpen = false;
    clear.sheetAttached = false;
    CHECK_TRUE(slideshowShouldRun(clear), "all clear runs");
    SlideshowInputs in = clear;
    in.enabled = false;
    CHECK_FALSE(slideshowShouldRun(in), "off");
    in = clear;
    in.imageCount = 1;
    CHECK_FALSE(slideshowShouldRun(in), "one image");
    in = clear;
    in.inWindow = false;
    CHECK_FALSE(slideshowShouldRun(in), "no window");
    in = clear;
    in.hidden = true;
    CHECK_FALSE(slideshowShouldRun(in), "hidden");
    in = clear;
    in.windowVisible = false;
    CHECK_FALSE(slideshowShouldRun(in), "occluded");
    in = clear;
    in.pointerOverCover = true;
    CHECK_FALSE(slideshowShouldRun(in), "hovered");
    in = clear;
    in.footerIdle = false;
    CHECK_FALSE(slideshowShouldRun(in), "footer busy");
    in = clear;
    in.menuOpen = true;
    CHECK_FALSE(slideshowShouldRun(in), "menu open");
    in = clear;
    in.sheetAttached = true;
    CHECK_FALSE(slideshowShouldRun(in), "sheet attached");
    CHECK_FALSE(slideshowShouldRun(SlideshowInputs{}), "the defaults don't run");
}

}  // namespace

int main(void) {
    @autoreleasepool {
        testTruthTable();
        testEachConditionStops();
    }
    return test_summary("SlideshowGateTests");
}
