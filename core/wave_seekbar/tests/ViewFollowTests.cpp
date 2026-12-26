//
//  ViewFollowTests.cpp
//  foo_wave_seekbar_mac
//
//  The part of the track in view: zoomed, panned, centred on the cursor or
//  kept with the cursor at its spot, through clicks and jumps that are heard
//  later. The whole of it with the real mixer is in fixtures of the Mac's
//  MixerReferenceTests (follow.txt).
//

#include "TestSupport.h"
#include "wave_seekbar/ViewFollow.h"

using namespace jl::wave_seekbar;

namespace {

constexpr double kPixels = 1000.0;

// Four times, the cursor at a quarter across
ViewFollow following(int mode) {
    ViewFollow v;
    v.configure(true, mode);
    v.zoomBy(4.0, 0.5, 0.4375, 100.0, kPixels, 10.0, NAN);
    return v;
}
double spotOf(const ViewFollow &v, double position) { return v.range().acrossOf(position); }

void testZoomAndSettings() {
    TEST_CASE("zoom and settings");
    ViewFollow v;
    v.configure(true, settings::FollowNone);
    CHECK(v.range().zoom == 1.0 && !v.following(), "the whole track");
    v.zoomBy(2.0, 0.25, 0.0, 100.0, kPixels, 1.0, NAN);
    CHECK_NEAR(v.range().zoom, 2.0, 1e-12, "zoomed");
    CHECK_NEAR(v.range().positionAt(0.25), 0.25, 1e-12, "about the pointer");
    CHECK(!v.following(), "no follow mode");
    v.zoomBy(1000.0, 0.25, 0.0, 8.0, kPixels, 1.0, NAN);
    CHECK_NEAR(v.range().zoom, 8.0, 1e-12, "no further than the track's analysis goes");
    CHECK(!v.settled(1.2) && v.settled(1.3), "settled after a quarter second");
    v.configure(false, settings::FollowCursor);
    CHECK(v.range().zoom == 1.0 && !v.following(), "zoom switched off");
    CHECK_NEAR(ViewFollow::wheelFactor(4.0, false), 2.0, 1e-12, "four notches");
    CHECK_NEAR(ViewFollow::wheelFactor(-100.0, true), 0.5, 1e-12, "a hundred points towards the user");
}

void testCentred() {
    TEST_CASE("centred");
    ViewFollow v = following(settings::FollowCentre);
    CHECK(v.centred(), "centred");
    CHECK_NEAR(spotOf(v, 0.4375), 0.5, 1e-3, "zooming goes about the cursor");
    v.follow(0.0, kPixels, 11.0, NAN);
    CHECK_NEAR(spotOf(v, 0.0), 0.5, 1e-3, "space before the track");
    CHECK(!v.panBy(0.1, 0.0), "the cursor holds it");
    v.configure(true, settings::FollowNone);
    CHECK(v.range().start == 0.0, "back within the track in another mode");
}

void testCursorKeepsItsSpot() {
    TEST_CASE("the cursor's spot");
    ViewFollow v = following(settings::FollowCursor);
    CHECK_NEAR(spotOf(v, 0.4375), 0.25, 1e-3, "zoomed about the pointer");
    v.follow(0.5, kPixels, 11.0, NAN);
    CHECK_NEAR(spotOf(v, 0.5), 0.25, 1e-3, "it stays there");
    CHECK(v.panBy(0.1, 0.5), "panned");
    const double moved = spotOf(v, 0.5);
    CHECK_NEAR(moved, 0.15, 2e-3, "the view moves under the cursor");
    v.follow(0.51, kPixels, 11.1, NAN);
    CHECK_NEAR(spotOf(v, 0.51), moved, 2e-3, "its new spot");
    v.setSpot(0.75);
    v.follow(0.52, kPixels, 11.2, NAN);
    CHECK_NEAR(spotOf(v, 0.52), 0.75, 2e-3, "a click that shows at once");

    // Out of view it is left alone, until it comes back in
    const double start = v.range().start;
    v.follow(0.95, kPixels, 11.3, NAN);
    CHECK(v.range().start == start, "the cursor went elsewhere");
    v.follow(start + 0.025, kPixels, 11.4, NAN);
    CHECK_NEAR(spotOf(v, start + 0.025), 0.1, 2e-3, "kept where it came into view");
}

void testJumps() {
    TEST_CASE("jumps");
    ViewFollow v = following(settings::FollowCursor);
    v.holdSpot(0.8, 20.0);
    v.follow(0.44, kPixels, 20.05, 5.0);
    CHECK_NEAR(spotOf(v, 0.44), 0.25, 2e-3, "the old spot until the jump is heard");
    v.jumpTaken(5.2);
    v.follow(0.441, kPixels, 20.1, 5.1);
    CHECK_NEAR(spotOf(v, 0.441), 0.25, 2e-3, "taken, not heard yet");
    v.follow(0.5, kPixels, 20.2, 5.2);
    CHECK_NEAR(spotOf(v, 0.5), 0.8, 2e-3, "heard: at the click");

    v.holdFollowSpot(30.0);
    v.seekShown();
    v.follow(0.45, kPixels, 30.1, NAN);
    CHECK_NEAR(spotOf(v, 0.45), 0.8, 2e-3, "a seek shows at once and keeps the spot");

    v.holdSpot(0.1, 40.0);
    v.follow(0.451, kPixels, 42.5, NAN);
    v.jumpTaken(1.0);
    v.follow(0.452, kPixels, 42.6, 2.0);
    CHECK_NEAR(spotOf(v, 0.452), 0.8, 2e-3, "a jump that never showed is forgotten");

    v.holdSpot(0.1, 50.0);
    v.panBy(0.0, 0.452);
    v.seekShown();
    v.follow(0.453, kPixels, 50.1, NAN);
    CHECK_NEAR(spotOf(v, 0.453), 0.8, 2e-3, "the user's move wins over a jump on its way");

    // A landing out of view doesn't move the view, but its spot is kept
    v.holdSpot(0.3, 60.0);
    v.seekShown();
    const double start = v.range().start;
    v.follow(0.95, kPixels, 60.1, NAN);
    CHECK(v.range().start == start, "landed elsewhere");
    v.follow(start + 0.2, kPixels, 60.2, NAN);
    CHECK_NEAR(spotOf(v, start + 0.2), 0.3, 2e-3, "back in view, at the click's spot");
}

}  // namespace

int main() {
    testZoomAndSettings();
    testCentred();
    testCursorKeepsItsSpot();
    testJumps();
    return testsupport::summarize("ViewFollowTests");
}
