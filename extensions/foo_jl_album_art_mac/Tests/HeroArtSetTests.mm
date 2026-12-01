//
//  HeroArtSetTests.mm
//  foo_jl_album_art_mac
//
//  The Hero view's image set (Core/HeroArtSet.h): the start index rule (the
//  layout's type, else Front, else the first), steps that wrap both ways, and
//  the decoded images kept (current and next).
//  Compiled standalone (no SDK); gating phase of Scripts/build.sh.
//

#import "TestHarness.h"
#include "../src/Core/HeroArtSet.h"

#include <vector>

using namespace albumart_hero;

namespace {

// AlbumArtConfig.h's ArtworkType values, without the SDK.
enum { Front = 0, Back = 1, Disc = 2, Icon = 3, Artist = 4 };

void testStart() {
    TEST_CONTEXT("start index");
    CHECK_EQ(heroStartIndex({Front, Back, Disc}, Back), 1, "the layout type when present");
    CHECK_EQ(heroStartIndex({Front, Back, Disc}, Artist), 0, "else front");
    CHECK_EQ(heroStartIndex({Back, Disc, Artist}, Icon), 0, "else the first available");
    CHECK_EQ(heroStartIndex({Back, Front}, Icon), 1, "front wherever it sits");
    CHECK_EQ(heroStartIndex({Disc, Artist}, Artist), 1, "the layout type, last");
    CHECK_EQ(heroStartIndex({}, Front), 0, "empty gives 0");
    CHECK_EQ(heroStartIndex({Artist}, Front), 0, "one image");
}

void testStep() {
    TEST_CONTEXT("step");
    CHECK_EQ(heroStep(0, 3, 1), 1, "next");
    CHECK_EQ(heroStep(2, 3, 1), 0, "next wraps");
    CHECK_EQ(heroStep(0, 3, -1), 2, "previous wraps");
    CHECK_EQ(heroStep(1, 3, -1), 0, "previous");
    CHECK_EQ(heroStep(1, 3, 4), 2, "a long step wraps");
    CHECK_EQ(heroStep(1, 3, -7), 0, "a long step back wraps");
    CHECK_EQ(heroStep(0, 1, 1), 0, "one image stays");
    CHECK_EQ(heroStep(0, 0, 1), 0, "none gives 0");
    CHECK_EQ(heroStep(5, 3, 0), 2, "an out-of-range current is taken modulo");
    // A full slideshow cycle visits every image once, in enum order.
    size_t at = 2;
    std::vector<size_t> seen;
    for (int i = 0; i < 5; ++i) {
        at = heroStep(at, 5, 1);
        seen.push_back(at);
    }
    CHECK_TRUE((seen == std::vector<size_t>{3, 4, 0, 1, 2}), "slideshow order from the current one, wrapping");
}

void testKeep() {
    TEST_CONTEXT("keep decoded");
    CHECK_TRUE((heroKeepDecoded(0, 3) == std::vector<size_t>{0, 1}), "current and next");
    CHECK_TRUE((heroKeepDecoded(2, 3) == std::vector<size_t>{2, 0}), "next wraps");
    CHECK_TRUE((heroKeepDecoded(0, 1) == std::vector<size_t>{0}), "one image keeps one");
    CHECK_TRUE(heroKeepDecoded(0, 0).empty(), "none keeps none");
    CHECK_TRUE((heroKeepDecoded(1, 2) == std::vector<size_t>{1, 0}), "two images keep both");
    for (size_t count = 0; count < 7; ++count) {
        for (size_t current = 0; current < count; ++current) {
            CHECK_TRUE(heroKeepDecoded(current, count).size() <= 2, "at most two decoded");
        }
    }
}

}  // namespace

int main(void) {
    @autoreleasepool {
        testStart();
        testStep();
        testKeep();
    }
    return test_summary("HeroArtSetTests");
}
