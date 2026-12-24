#include "common/tests/Check.h"
#include "playback_controls/ClassicLayout.h"

using namespace jl;
using namespace jl::playback_controls;

namespace {
// The row of a view 400 by 50, in the row's coordinates.
const std::vector<Rect> kItems = {{0, 7, 28, 28}, {32, 7, 28, 28}, {64, 7, 28, 28}, {96, 7, 28, 28}, {128, 9, 100, 24}, {232, 0, 152, 42}};
}

TEST(measurements) {
    CHECK_EQ(classic::volumeWidth(false), 100.0);
    CHECK_EQ(classic::volumeWidth(true), 60.0);
    CHECK(classic::initialSize(false) == Size{400, 50});
    CHECK(classic::initialSize(true) == Size{400, 32});
}

TEST(press) {
    CHECK_EQ(classic::itemAt({0, 7}, kItems).value_or(99), std::size_t{0});
    CHECK_EQ(classic::itemAt({27.9, 34.9}, kItems).value_or(99), std::size_t{0});
    CHECK(!classic::itemAt({28, 20}, kItems));
    CHECK(!classic::itemAt({10, 6.9}, kItems));
    CHECK(!classic::itemAt({10, 35}, kItems));
    CHECK_EQ(classic::itemAt({232, 0}, kItems).value_or(99), std::size_t{5});
    CHECK(!classic::itemAt({0, 0}, {}));
}

TEST(dragStart) {
    CHECK(!classic::startsDrag({14, 21}, kItems[0]));
    CHECK(!classic::startsDrag({19, 21}, kItems[0]));
    CHECK(!classic::startsDrag({17, 25}, kItems[0]));
    CHECK(classic::startsDrag({19.01, 21}, kItems[0]));
    CHECK(classic::startsDrag({18, 25}, kItems[0]));
}

TEST(drop) {
    CHECK_EQ(classic::dropIndex(-10, kItems), std::size_t{0});
    CHECK_EQ(classic::dropIndex(14, kItems), std::size_t{0});
    CHECK_EQ(classic::dropIndex(14.5, kItems), std::size_t{1});
    CHECK_EQ(classic::dropIndex(178, kItems), std::size_t{4});
    CHECK_EQ(classic::dropIndex(178.5, kItems), std::size_t{5});
    CHECK_EQ(classic::dropIndex(400, kItems), std::size_t{6});
    CHECK_EQ(classic::dropIndex(5, {}), std::size_t{0});

    CHECK(classic::dropLine(0, kItems, 50) == Rect{-2, 4, 3, 42});
    CHECK(classic::dropLine(4, kItems, 50) == Rect{126, 4, 3, 42});
    CHECK(classic::dropLine(6, kItems, 50) == Rect{386, 4, 3, 42});
    CHECK(classic::dropLine(0, {}, 32) == Rect{8, 4, 3, 24});
}

// Defect 5: the row starts 8 points right and 4 up, and nothing takes that off a point or adds it to the line.
TEST(twoCoordinateSystems) {
    const auto onScreen = [](Rect r) { return Rect{r.x + classic::kMarginX, r.y + classic::kMarginY, r.w, r.h}; };
    const Rect stop = onScreen(kItems[1]);

    // A drop left of Stop's centre already goes after it, from 8 points before the centre on.
    CHECK_EQ(classic::dropIndex(stop.centre().x - 8, kItems), std::size_t{1});
    CHECK_EQ(classic::dropIndex(stop.centre().x - 7.5, kItems), std::size_t{2});

    // The line for a drop before Stop is meant to be 2 points left of it.
    CHECK_EQ(classic::dropLine(1, kItems, 50).x, stop.x - 10);

    // A press in the gap before Stop takes Stop, and one on Stop's right edge takes nothing.
    CHECK(!stop.contains({stop.x - 2, 25}));
    CHECK_EQ(classic::itemAt({stop.x - 2, 25}, kItems).value_or(99), std::size_t{1});
    CHECK(stop.contains({stop.right() - 7, 25}));
    CHECK(!classic::itemAt({stop.right() - 7, 25}, kItems));
}
