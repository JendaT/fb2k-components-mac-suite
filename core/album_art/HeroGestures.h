#pragma once

#include "common/Input.h"

JL_COMPONENT_BEGIN(album_art)

// A scroll event as the system tells it.
struct HeroScroll {
    double dx = 0, dy = 0;                                         // dx > 0: the fingers go right, to the previous picture. WM_MOUSEHWHEEL counts the other way
    bool precise = false;                                          // a trackpad, in points; else a wheel
    bool momentum = false;                                         // what rolls on after the fingers are gone
    bool phased = true;                                            // precise: the system tells begins and ends. Without them it has to be false, or only the first gesture steps
    bool begins = false, ends = false;                             // of a trackpad's gesture; a cancelled one ends too
    double seconds = 0;                                            // when, on any clock that doesn't go back
};

// What an input does in the Hero view.
struct HeroInput {
    int step = 0;                                                  // -1: the previous picture, 1: the next
    bool passOn = false;                                           // not for the view: whoever is behind it gets the event
    bool operator==(const HeroInput&) const = default;
};

// Left and Right, without Shift and the like.
HeroInput heroKey(const std::optional<KeyInput>& key);
// A swipe that the system has recognised, with its direction.
HeroInput heroSwipe(double dx);

// Sideways scrolling. A trackpad's gesture steps once, when it has gone far enough and is mostly sideways; what rolls on
// doesn't step. One that turned up or down first goes on to who is behind, to its end and what rolls on after it. A wheel
// steps at most every kWheelPause, and is passed on when it turns up or down. Where a trackpad's gestures aren't told apart,
// a pause of kGesturePause does it, and what rolls on unmarked belongs to its gesture.
class HeroScrolling {
public:
    static constexpr double kDistance = 40, kFlat = 1.5, kVerticalSlop = 2, kWheelPause = 0.4, kGesturePause = 0.25;

    HeroInput scroll(const HeroScroll& s);

private:
    double x_ = 0, y_ = 0;                                         // of this gesture so far
    bool stepped_ = false, vertical_ = false;
    std::optional<double> lastWheelStep_, lastMove_;               // lastMove_: of a trackpad without phases
};

JL_COMPONENT_END
