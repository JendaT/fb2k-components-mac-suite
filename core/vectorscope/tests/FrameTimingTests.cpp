#include "common/tests/Check.h"
#include "vectorscope/FrameTiming.h"

using namespace jl;
using namespace jl::vectorscope;

namespace { using Told = std::optional<std::int64_t>; }

TEST(realTimeUpToALimit) {
    FrameTiming t;
    t.start(100);
    CHECK_EQ(t.frame(100.0625).dt, 0.0625);
    CHECK_EQ(t.frame(100.125).dt, 0.0625);
    CHECK_EQ(t.frame(105).dt, 0.1);
    CHECK_EQ(t.frame(104).dt, 0.0);                                // a clock that goes back
    CHECK_EQ(t.frame(104.0625).dt, 0.0625);
}

TEST(firstFrameOnceForEachTimeItIsShown) {
    FrameTiming t;
    t.start(10);
    CHECK(t.frame(10.1).first);
    CHECK(!t.frame(10.2).first);
    t.stop();
    CHECK(t.frame(10.3).first);
    t.start(11);
    CHECK(t.frame(11.1).first);
}

TEST(tellsHowLongTheFirstSoundTook) {
    FrameTiming t;
    t.start(10);
    t.frame(10.125);
    t.shown(true);
    CHECK(t.live(10.7509) == Told(750));                           // since the timer started; cut, not rounded
    CHECK(t.live(20) == Told());                                   // once
}

TEST(onlyWhenPlayingAndLong) {
    FrameTiming t;
    t.start(10);
    t.frame(10);
    t.shown(true);
    CHECK(t.live(10.25) == Told());                                // the limit itself isn't long
    CHECK(t.live(11) == Told());                                   // and that was the first sound
    t.start(20);
    t.frame(20);
    t.shown(false);
    CHECK(t.live(23) == Told());
}

TEST(aHiddenPanelCountsFromItsNextFrame) {
    FrameTiming t;
    t.start(10);
    t.stop();                                                      // the timer beats, but nobody sees it
    t.frame(15);
    t.shown(true);
    CHECK(t.live(15.5) == Told(500));
    t.frame(16);
    t.stop();
    CHECK(t.live(17) == Told());
}
