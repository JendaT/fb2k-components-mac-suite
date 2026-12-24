//
//  RowsBandTests.cpp
//  foo_simplaylist_mac
//
//  Where a Rows row's columns and text block go (core/simplaylist/RowsBand.h): no column, Duration alone with a text and with none, one
//  column, several, and what a narrow panel leaves out, with and without the icon slot, each limit at and beside its edge.
//  The text starts at 56, as with a cover at the middle size. Run by Scripts/build.sh.
//

#include "simplaylist/RowsBand.h"
#include "TestHarness.h"

#include <initializer_list>
#include <string>
#include <vector>

using namespace jl::simplaylist;

using jl::simplaylist::rows::Band;
using jl::simplaylist::rows::columnsBand;
using jl::simplaylist::rows::durationBand;
using jl::simplaylist::rows::Slot;

namespace {

const double kTextX = 56;

void checkBand(const Band &band, double textRight, std::initializer_list<Slot> want, const char *what) {
    CHECK_DOUBLE_EQ(band.textRight, textRight, what);
    CHECK_EQ(band.slots.size(), want.size(), what);
    if (band.slots.size() != want.size()) return;
    size_t i = 0;
    for (const Slot &slot : want) {
        CHECK_EQ(band.slots[i].column, slot.column, what);
        CHECK_DOUBLE_EQ(band.slots[i].x, slot.x, what);
        CHECK_DOUBLE_EQ(band.slots[i].width, slot.width, what);
        i++;
    }
}

void testDurationAlone() {
    g_context = "Duration alone";
    checkBand(durationBand(400, 29), 351, {{0, 363, 29}}, "sized to its text, 8 from the edge, 12 from the text block");
    checkBand(durationBand(400, 0), 392, {}, "with no text neither width nor gap");
    // Today's rule in any panel: it's never left out, and the title can end before it starts.
    checkBand(durationBand(120, 29), 71, {{0, 83, 29}}, "a narrow panel");
    checkBand(durationBand(40, 29), -9, {{0, 3, 29}}, "narrower than itself");
}

void testSets() {
    g_context = "sets";
    checkBand(columnsBand(kTextX, 800, false, {}), 792, {}, "no columns: 8 from the edge");
    checkBand(columnsBand(kTextX, 800, true, {}), 792, {}, "the icon slot is inside the text block");
    checkBand(columnsBand(kTextX, 10, false, {}), 2, {}, "no columns in no room");
    checkBand(columnsBand(kTextX, 800, false, {60}), 720, {{0, 732, 60}}, "one");
    checkBand(columnsBand(kTextX, 800, false, {60, 100, 40}), 556, {{0, 568, 60}, {1, 640, 100}, {2, 752, 40}},
              "several, in order, 12 apart, the last ending 8 from the edge");
    checkBand(columnsBand(kTextX, 800, false, {82.75}), 697.25, {{0, 709.25, 82.75}}, "a width that isn't whole");
    CHECK_DOUBLE_EQ(jl::simplaylist::rows::iconSlotX(556), 540, "the icon slot is the text block's last 16");
}

void testWidthLimits() {
    g_context = "width limits";
    checkBand(columnsBand(kTextX, 2000, false, {19}), 1960, {{0, 1972, 20}}, "19 is 20");
    checkBand(columnsBand(kTextX, 2000, false, {20}), 1960, {{0, 1972, 20}}, "20 as it is");
    checkBand(columnsBand(kTextX, 2000, false, {400}), 1580, {{0, 1592, 400}}, "400 as it is");
    checkBand(columnsBand(kTextX, 2000, false, {10000}), 1580, {{0, 1592, 400}}, "more is 400");
}

// 60, 100 and 40 with their gaps take 236, less the first 164, the last alone 52. The text block has 160 from 56 to 216.
void testNarrow() {
    const std::vector<double> widths = {60, 100, 40};
    for (const bool icon : {false, true}) {
        g_context = icon ? "narrow, icon slot" : "narrow";
        const double slot = icon ? 16 : 0;
        // The row's right edge where the text block has exactly 160 with all three, with two, with one.
        const double three = kTextX + slot + 160 + 236 + 8, two = three - 72, one = two - 112;
        checkBand(columnsBand(kTextX, three, icon, widths), 216 + slot,
                  {{0, 228 + slot, 60}, {1, 300 + slot, 100}, {2, 412 + slot, 40}}, "exactly 160 left: all three");
        checkBand(columnsBand(kTextX, three - 1, icon, widths), 287 + slot, {{1, 299 + slot, 100}, {2, 411 + slot, 40}},
                  "159: the first goes, and the others stay at the right");
        checkBand(columnsBand(kTextX, two, icon, widths), 216 + slot, {{1, 228 + slot, 100}, {2, 340 + slot, 40}},
                  "exactly 160 with two");
        checkBand(columnsBand(kTextX, two - 1, icon, widths), 327 + slot, {{2, 339 + slot, 40}}, "159: the second goes too");
        checkBand(columnsBand(kTextX, one, icon, widths), 216 + slot, {{2, 228 + slot, 40}}, "exactly 160 with one");
        checkBand(columnsBand(kTextX, one - 1, icon, widths), 215 + slot, {{2, 227 + slot, 40}},
                  "159: the last one stays, at 40 already");
        checkBand(columnsBand(kTextX, one - 120, icon, widths), 96 + slot, {{2, 108 + slot, 40}}, "down to a text block of 40");
        checkBand(columnsBand(kTextX, one - 121, icon, widths), one - 121 - 8, {}, "under 40 it goes too");
    }
}

// The last column's slot shrinks to leave the text block 160, to 40 and no further.
void testLastSlotShrinks() {
    for (const bool icon : {false, true}) {
        g_context = icon ? "last slot, icon slot" : "last slot";
        const double slot = icon ? 16 : 0;
        const double whole = kTextX + slot + 160 + 12 + 300 + 8;
        checkBand(columnsBand(kTextX, whole, icon, {300}), 216 + slot, {{0, 228 + slot, 300}}, "room for all of it");
        checkBand(columnsBand(kTextX, whole - 1, icon, {300}), 216 + slot, {{0, 228 + slot, 299}}, "a point less");
        checkBand(columnsBand(kTextX, whole - 260, icon, {300}), 216 + slot, {{0, 228 + slot, 40}}, "down to 40");
        checkBand(columnsBand(kTextX, whole - 261, icon, {300}), 215 + slot, {{0, 227 + slot, 40}}, "then the text block gives");
        checkBand(columnsBand(kTextX, whole - 380, icon, {300}), 96 + slot, {{0, 108 + slot, 40}}, "to 40 of its own");
        checkBand(columnsBand(kTextX, whole - 381, icon, {300}), whole - 381 - 8, {}, "and then the column goes");
    }
    g_context = "last slot";
    checkBand(columnsBand(kTextX, 300, false, {10000}), 216, {{0, 228, 64}}, "one wider than the panel");
    checkBand(columnsBand(kTextX, 300, false, {50, 400}), 216, {{1, 228, 64}}, "after the one before it has gone");
    checkBand(columnsBand(kTextX, 200, false, {20}), 160, {{0, 172, 20}}, "one under 40 isn't made wider");
    checkBand(columnsBand(kTextX, 128, false, {20}), 120, {}, "and goes by the same limit: 32 for the text");
    checkBand(columnsBand(kTextX, 136, false, {20}), 96, {{0, 108, 20}}, "40 for the text");
    checkBand(columnsBand(kTextX, 0, false, {60, 60}), -8, {}, "no room at all");
}

}  // namespace

int main() {
    testDurationAlone();
    testSets();
    testWidthLimits();
    testNarrow();
    testLastSlotShrinks();
    TEST_MAIN_END();
}
