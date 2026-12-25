//
//  SearchElementLayoutTests.cpp
//  foo_simplaylist_mac
//

#include "simplaylist/SearchElementLayout.h"

#include "TestHarness.h"

using namespace jl::simplaylist;
using jl::Rect;

namespace {

bool same(const Rect &a, const Rect &b) { return a.x == b.x && a.y == b.y && a.w == b.w && a.h == b.h; }

void testRoomForAll() {
    const SearchElementLayout at = layoutSearchElement({480, 361}, 48);
    CHECK(same(at.field, {0, 0, 480, 32}), "the field at its height");
    CHECK(same(at.strip, {0, 32, 480, 48}), "the strip at its content's");
    CHECK(same(at.rest, {0, 80, 480, 281}), "the rest");
}

void testCut() {
    const SearchElementLayout low = layoutSearchElement({300, 50}, 48);
    CHECK(same(low.strip, {0, 32, 300, 18}), "the strip cut");
    CHECK(same(low.rest, {0, 50, 300, 0}), "nothing left");
    const SearchElementLayout lower = layoutSearchElement({300, 10}, 48);
    CHECK(same(lower.field, {0, 0, 300, 10}), "the field cut");
    CHECK(same(lower.strip, {0, 10, 300, 0}) && same(lower.rest, {0, 10, 300, 0}), "no strip");
    const SearchElementLayout none = layoutSearchElement({0, 0}, 0);
    CHECK(same(none.field, {0, 0, 0, 0}) && same(none.strip, {0, 0, 0, 0}) && same(none.rest, {0, 0, 0, 0}), "no size");
}

}  // namespace

int main() {
    testRoomForAll();
    testCut();
    TEST_MAIN_END();
}
