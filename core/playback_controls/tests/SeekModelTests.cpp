#include "common/tests/Check.h"
#include "playback_controls/SeekModel.h"

using namespace jl::playback_controls;

namespace {
SeekDisplay at(double position, double length = 200, unsigned track = 1) {
    return {.enabled = true, .position = position, .length = length, .track = track};
}
double released(SeekModel& m) {
    const auto to = m.release();
    return to ? to->second : -1;
}
}

TEST(knobAndTimes) {
    SeekModel m;
    CHECK_EQ(m.knob(), 0.0);
    CHECK_EQ(m.text(), "");
    CHECK_EQ(m.timeAt(0.5), "");
    m.show(at(50));
    CHECK_EQ(m.knob(), 0.25);
    CHECK_EQ(m.text(), "0:50 of 3:20");
    CHECK_EQ(m.timeAt(0.5), "1:40");
    CHECK_EQ(m.timeAt(-1), "0:00");
    CHECK_EQ(m.timeAt(2), "3:20");
    m.show(at(250));                                           // longer than it said
    CHECK_EQ(m.knob(), 1.0);
}

TEST(aDrag) {
    SeekModel m;
    m.show(at(50));
    m.begin();
    m.drag(0.5);
    m.show(at(51));
    CHECK_EQ(m.knob(), 0.5);                                   // the player doesn't move it now
    CHECK_EQ(m.text(), "1:40 of 3:20");
    m.drag(0.75);
    CHECK_EQ(released(m), 150.0);
    CHECK_EQ(m.knob(), 0.75);                                  // nor does it go back before the player reports
    CHECK(!m.release());
    m.show(at(151));
    CHECK_EQ(m.knob(), 151.0 / 200);
    m.begin();
    m.drag(7);
    CHECK_EQ(released(m), 200.0);
}

TEST(aPressAlone) {
    SeekModel m;
    m.show(at(50));
    m.begin();
    m.show(at(52));
    CHECK_EQ(m.knob(), 0.26);
    CHECK(!m.release());
    m.drag(0.5);                                               // not begun
    CHECK_EQ(m.knob(), 0.26);
}

TEST(theTrackEndsDuringTheDrag) {
    SeekModel m;
    m.show(at(190));
    m.begin();
    m.drag(0.5);
    m.show(at(1, 200, 2));                                     // as long as the one before
    CHECK_EQ(m.knob(), 0.005);
    m.drag(0.6);
    CHECK_EQ(m.knob(), 0.005);
    CHECK(!m.release());
    m.begin();
    m.drag(0.5);
    const auto to = m.release();
    CHECK(to && to->second == 100 && to->track == 2);
}

TEST(noPlaceToGoTo) {
    SeekModel m;
    m.show(at(50));
    m.begin();
    m.drag(0.5);
    m.show({.enabled = false, .position = 50, .length = 200, .track = 1});
    CHECK(!m.release());
    m.show({.enabled = true, .position = 50, .track = 1});     // a stream
    CHECK_EQ(m.knob(), 0.0);
    m.begin();
    m.drag(0.5);
    CHECK(!m.release());
}
