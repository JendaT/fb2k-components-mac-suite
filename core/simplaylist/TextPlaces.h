//
//  TextPlaces.h
//  foo_simplaylist_mac
//
//  Where List and Rows draw a track's texts and an album's heading, for the hit tests and the tag field: TextHost's
//  columnAt and textAt and LinkHost's headingBox. RowPaintPlan.h paints them at the same places.
//
//  A mark counts here only before a text that isn't empty, though it is painted without one too: there is nothing to hit.
//

#pragma once

#include "simplaylist/RowPaintPlan.h"
#include "simplaylist/TagEditSession.h"

#include <cstdint>

JL_COMPONENT_BEGIN(simplaylist)

struct PlacedText {
    Rect cell, text;               // TextCellPlace's
    Align align = Align::Left;
    Font font;
    RowMark mark = RowMark::None;  // markText is the beginning of the text as drawn: where LinkHost::partsAt measures from
};

// For one question, or some between which nothing changes. Keeps what it is given only by reference.
class TextPlaces {
public:
    // state, shown: as for the plan.
    TextPlaces(const LayoutModel &layout, const columns::Columns &shown, const PaintState &state, PaintSource &source)
        : layout_(layout), shown_(shown), s_(state), source_(source) {}

    int64_t columnAt(Point at, int64_t index) const;
    PlacedText placed(const TextPlace &place) const;
    TextCellPlace textAt(const TextPlace &place) const;
    Rect headingBox(int64_t group) const;

private:
    PlacedText listText(const TextPlace &place, const Rect &row) const;
    PlacedText rowsText(const TextPlace &place, const Rect &row) const;

    const LayoutModel &layout_;
    const columns::Columns &shown_;
    const PaintState &s_;
    PaintSource &source_;
};

// Where a row's texts start, and a note with them.
double noteLeft(const LayoutModel &layout, const PaintState &state);

// Rows' part of the plan and of these.
RowsViewModel rowsModel(const LayoutModel &layout, const PaintState &state);
RowsTracks rowsTracks(const RowsViewModel &model, const columns::Columns &shown, const PaintState &state, PaintSource &source);
// After hasTexts.
RowsTrack rowsTrack(const RowsTracks &tracks, const PaintState &state, const Rect &row, int64_t index, PaintSource &source);

JL_COMPONENT_END
