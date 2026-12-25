//
//  ColumnWidthsTests.cpp
//  foo_simplaylist_mac
//
//  Fitting columns to a width. The component's Tests/ColumnFitterTests.mm has more sequences of the same.
//

#include "../ColumnWidths.h"
#include "TestHarness.h"

#include <cmath>

using namespace jl::simplaylist::columns;

namespace {

ColumnPtr wide(double width, Alignment alignment = Alignment::Left, bool stretch = false) {
    return std::make_shared<Column>("n", "p", width, alignment, stretch);
}

double sum(const Columns &columns) {
    double out = 0;
    for (const ColumnPtr &each : columns) out += each->width;
    return out;
}

Fitter fitterOver(const Columns &stored, bool force = true) {
    Fitter fitter(force);
    fitter.setColumns(stored);
    return fitter;
}

}  // namespace

int main() {
    g_context = "stretch";
    {
        double undrawn = 0;
        const Columns columns = {wide(50, Alignment::Right), wide(100, Alignment::Left, true), wide(300, Alignment::Left, true)};
        CHECK(fitStretch(columns, 850, undrawn), "a redraw");
        CHECK_DOUBLE_EQ(columns[1]->width, 200, "in proportion");
        CHECK_DOUBLE_EQ(columns[2]->width, 600, "of what they had");
        CHECK(!fitStretch(columns, 850.6, undrawn) && std::fabs(undrawn - 0.6) < 1e-9, "written, not worth a redraw");
        CHECK(fitStretch(columns, 851.2, undrawn) && undrawn == 0, "until it adds up");
        CHECK(!fitStretch(columns, 50, undrawn) && std::fabs(sum(columns) - 851.2) < 1e-9, "no room left changes nothing");
        CHECK(!fitStretch({wide(10)}, 500, undrawn) && !fitStretch({}, 500, undrawn), "nor does nothing to stretch");
        const Columns none = {wide(0, Alignment::Left, true), wide(0, Alignment::Left, true)};
        CHECK(fitStretch(none, 100, undrawn) && none[0]->width == 50, "with no widths to go by, even");
    }

    g_context = "which fills";
    CHECK(!fillIndexOf({}), "none of none");
    CHECK(fillIndexOf({wide(10), wide(90, Alignment::Right), wide(40), wide(40)}) == 2u, "the first widest left-aligned one");
    CHECK(fillIndexOf({wide(90, Alignment::Right), wide(4, Alignment::Center)}) == 1u, "or the last");

    g_context = "classic";
    {
        const Columns stored = {wide(100), wide(50, Alignment::Right)};
        Fitter fitter = fitterOver(stored, false);
        CHECK(!fitter.forceFill() && !fitter.fillIndex() && fitter.display() == stored, "the stored ones");
        fitter.refill(900, 2);
        CHECK(!fitter.fit(900, 2) && sum(stored) == 150, "nothing fills");
    }

    g_context = "force fill";
    for (const double scale : {1.0, 2.0, 3.0}) {
        const Columns stored = {wide(163.33, Alignment::Right), wide(400.1)};
        Fitter fitter = fitterOver(stored);
        CHECK(fitter.fillIndex() == 1u && fitter.display()[0] == stored[0] && fitter.display()[1] != stored[1], "a copy of one");
        const ColumnPtr copy = fitter.display()[1];
        CHECK_DOUBLE_EQ(copy->width, 400.1, "that starts as it's stored");
        CHECK(fitter.fit(1280.3, scale), "a redraw");
        const double gap = 1280.3 - sum(fitter.display());
        CHECK(gap >= 0 && gap < 1 / scale, "to the pixel");
        CHECK(stored[1]->width == 400.1 && fitter.display()[1] == copy, "not stored, the same copy");
        fitter.refill(500, scale);
        CHECK_DOUBLE_EQ(copy->width, 400.1, "never narrower");
        CHECK(!fitter.fit(500, 0) && copy->width == 400.1, "a scale of nothing is 1");
    }
    {
        Fitter fitter = fitterOver({wide(500), wide(50, Alignment::Right)});
        CHECK(fitter.fit(600, 2) && !fitter.fit(600.5, 2) && !fitter.fit(601, 2) && fitter.fit(601.5, 2), "the copy's moves add up too");
    }

    g_context = "a preview's hold";
    {
        const Columns stored = {wide(700, Alignment::Right), wide(100, Alignment::Left, true)};
        Fitter fitter = fitterOver(stored);
        fitter.fit(850, 2);
        CHECK(!fitter.restoreHeld(850), "none yet");
        fitter.hold(850);
        fitter.fit(930, 2);
        CHECK_DOUBLE_EQ(stored[1]->width, 230, "the wider room");
        CHECK(!fitter.restoreHeld(930) && stored[1]->width == 230, "not at another room");
        CHECK(fitter.restoreHeld(850) && stored[1]->width == 150 && fitter.display()[1]->width == 150, "back, the copy too");
        CHECK(!fitter.restoreHeld(850), "with nothing to move");
        fitter.setColumns(stored);
        stored[1]->width = 10;
        CHECK(!fitter.restoreHeld(850), "a new list lets it go");

        CHECK(!fitter.holdAgainIfMoved(850), "no note");
        fitter.noteHeldStep(850);
        CHECK(!fitter.holdAgainIfMoved(850), "nor one without a hold");
        fitter.hold(850);
        fitter.noteHeldStep(850);
        CHECK(!fitter.holdAgainIfMoved(850), "nothing moved");
        stored[0]->width = 600;
        CHECK(fitter.holdAgainIfMoved(850) && !fitter.holdAgainIfMoved(850), "a drag, once");
        CHECK(fitter.holdAgainIfMoved(900), "another room");
        fitter.setColumns({wide(10)});
        CHECK(fitter.holdAgainIfMoved(900), "another list");
        fitter.setColumns({stored});
        fitter.release();
        CHECK(!fitter.holdAgainIfMoved(1), "over");
    }
    TEST_MAIN_END();
}
