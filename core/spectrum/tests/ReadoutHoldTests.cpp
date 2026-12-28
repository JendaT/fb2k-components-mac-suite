//
//  ReadoutHoldTests.cpp
//
//  How the level of the readout under the mouse holds and falls. Levels are
//  parts of a 60 dB range here: 0.2 is 12 dB, which takes a second to fall.
//

#include "common/tests/Check.h"
#include "spectrum/ReadoutHold.h"

using jl::spectrum::ReadoutHold;

namespace {
constexpr double kTolerance = 0.001, kRange = 60;
}

TEST(aLevelRisesAtOnceHoldsAndFalls) {
    ReadoutHold hold;
    CHECK(!hold.settling());
    CHECK_EQ(hold.show(0.3, 0.5, 10.0, kTolerance, kRange), 0.5);
    CHECK(!hold.settling());
    CHECK_EQ(hold.show(0.3, 0.8, 10.1, kTolerance, kRange), 0.8);
    CHECK_EQ(hold.show(0.3, 0.2, 10.2, kTolerance, kRange), 0.8);
    CHECK(hold.settling());
    CHECK_EQ(hold.show(0.3, 0.2, 10.6, kTolerance, kRange), 0.8);      // half a second from its peak
    double level = 0.8;
    for (int i = 1; i <= 10; ++i) level = hold.show(0.3, 0.2, 10.6 + i * 0.05, kTolerance, kRange);
    CHECK_NEAR(level, 0.8 - 0.5 * 12 / kRange, 1e-9);             // 12 dB/s
    CHECK_EQ(hold.show(0.3, 0.9, 11.2, kTolerance, kRange), 0.9);      // up again, and it holds anew
    CHECK_EQ(hold.show(0.3, 0.2, 11.6, kTolerance, kRange), 0.9);
}

TEST(itSettlesOnTheLiveLevel) {
    ReadoutHold hold;
    hold.show(0.3, 0.8, 0, kTolerance, kRange);
    double now = 0, level = 1;
    int frames = 0;
    do {
        level = hold.show(0.3, 0.6, now += 1 / 60.0, kTolerance, kRange);
    } while (hold.settling() && ++frames < 1000);
    CHECK_EQ(level, 0.6);
    CHECK_NEAR(now, 1.5, 0.05);                                    // half a second, then 12 dB
}

TEST(aLateFrameDoesNotLetItDrop) {
    ReadoutHold hold;
    hold.show(0.3, 0.8, 0, kTolerance, kRange);
    CHECK_NEAR(hold.show(0.3, 0.0, 30, kTolerance, kRange), 0.8 - 0.1 * 12 / kRange, 1e-9);
}

TEST(anotherFrequencyStartsAgain) {
    ReadoutHold hold;
    hold.show(0.3, 0.8, 0, kTolerance, kRange);
    CHECK_EQ(hold.widen(200), 200.0);
    CHECK_EQ(hold.widen(180), 200.0);
    CHECK_EQ(hold.show(0.3 + kTolerance / 2, 0.4, 0.1, kTolerance, kRange), 0.8);
    CHECK_EQ(hold.widen(180), 200.0);
    CHECK_EQ(hold.show(0.3 + kTolerance * 2, 0.4, 0.2, kTolerance, kRange), 0.4);
    CHECK_EQ(hold.widen(180), 180.0);
    CHECK(!hold.settling());
}
