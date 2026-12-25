//
//  HeroGesturesTests.cpp
//
//  Which scrolls, swipes and keys step through the Hero view's pictures, and
//  which are passed on (album_art/HeroGestures.h).
//

#include "album_art/HeroGestures.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::album_art;

namespace {

constexpr HeroInput kNothing{}, kPassedOn{.passOn = true}, kBack{.step = -1}, kOn{.step = 1};

HeroScroll wheel(double dx, double dy, double seconds) { return {.dx = dx, .dy = dy, .seconds = seconds}; }
HeroScroll began(double dx, double dy) { return {.dx = dx, .dy = dy, .precise = true, .begins = true}; }
HeroScroll moved(double dx, double dy) { return {.dx = dx, .dy = dy, .precise = true}; }
HeroScroll ended(double dx = 0, double dy = 0) { return {.dx = dx, .dy = dy, .precise = true, .ends = true}; }
HeroScroll rolls(double dx, double dy) { return {.dx = dx, .dy = dy, .precise = true, .momentum = true}; }

TEST(keys) {
    CHECK(heroKey(KeyInput{.key = Key::Left}) == kBack);
    CHECK(heroKey(KeyInput{.key = Key::Right}) == kOn);
    CHECK(heroKey(KeyInput{.key = Key::Right, .repeat = true}) == kOn);
    for (const unsigned modifier : {ModShift, ModPrimary, ModAlt, ModMacControl}) CHECK(heroKey(KeyInput{.key = Key::Left, .modifiers = modifier}) == kPassedOn);
    for (const Key key : {Key::Up, Key::Down, Key::Space, Key::Return, Key::Character}) CHECK(heroKey(KeyInput{.key = key}) == kPassedOn);
    CHECK(heroKey(std::nullopt) == kPassedOn);
}

TEST(swipes) {
    CHECK(heroSwipe(1) == kBack);
    CHECK(heroSwipe(-0.5) == kOn);
    CHECK(heroSwipe(0) == kPassedOn);
}

TEST(aWheelStepsWithPauses) {
    HeroScrolling s;
    CHECK(s.scroll(wheel(1, 0, 100)) == kBack);
    CHECK(s.scroll(wheel(-1, 0, 100.25)) == kNothing);
    CHECK(s.scroll(wheel(-1, 0, 100.5)) == kOn);                   // counted from the last step, not from the last event
    CHECK(s.scroll(wheel(-1, 0.9, 101)) == kOn);
    CHECK(s.scroll(wheel(1, 1, 102)) == kPassedOn);                // not sideways enough
    CHECK(s.scroll(wheel(0, -3, 103)) == kPassedOn);
    CHECK(s.scroll(wheel(0, 0, 104)) == kPassedOn);
}

TEST(aTrackpadStepsOnceAGesture) {
    HeroScrolling s;
    CHECK(s.scroll(began(-39, 0)) == kNothing);
    CHECK(s.scroll(moved(-1, 0)) == kOn);
    CHECK(s.scroll(moved(-200, 0)) == kNothing);
    CHECK(s.scroll(moved(0, 500)) == kNothing);                    // it has stepped: no longer up or down
    CHECK(s.scroll(ended()) == kNothing);
    CHECK(s.scroll(rolls(-300, 0)) == kNothing);
    CHECK(s.scroll(began(40, 0)) == kBack);
}

TEST(howFlatItHasToBe) {
    HeroScrolling s;
    CHECK(s.scroll(began(40, 27)) == kNothing);                    // 40 < 1.5 * 27
    CHECK(s.scroll(moved(0.5, 0)) == kBack);
}

TEST(upAndDownGoesOnToTheEnd) {
    HeroScrolling s;
    CHECK(s.scroll(began(0, 2)) == kNothing);                      // may still turn
    CHECK(s.scroll(moved(0, 0.5)) == kPassedOn);
    CHECK(s.scroll(moved(300, 0)) == kPassedOn);
    CHECK(s.scroll(ended()) == kPassedOn);
    CHECK(s.scroll(rolls(0, 50)) == kPassedOn);
    CHECK(s.scroll(began(0, 0)) == kNothing);
    CHECK(s.scroll(rolls(0, 50)) == kNothing);
}

TEST(aCutGestureLeavesNothing) {
    HeroScrolling s;
    CHECK(s.scroll(began(30, 0)) == kNothing);
    CHECK(s.scroll(ended()) == kNothing);
    CHECK(s.scroll(moved(30, 0)) == kNothing);                     // a new one, though its start was not announced
    CHECK(s.scroll(moved(10, 0)) == kBack);
}

}  // namespace
