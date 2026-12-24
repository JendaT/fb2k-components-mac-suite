//
//  RowsBand.h
//  foo_simplaylist_mac
//
//  Where a Rows track row's columns go (K3, S44): a band right of the title and artist that ends 8 pt from the row's right
//  edge, and where the text block beside it ends. Two ways, by the set's shown columns and never by what is left of them in
//  a narrow panel:
//
//  - durationBand, for the built-in Duration alone: sized to its text, so it's worked out for each row. Where the text is
//    empty it takes neither width nor gap, and the text block runs to 8 pt from the edge. Never left out for room.
//  - columnsBand, for any other set: a slot of each column's width, 20 to 400 pt, in the set's order, 12 pt apart, whether or
//    not a row has a text for it, so values line up from row to row. It depends on the panel alone: once a draw.
//
//  In a narrow panel columns go from the band's left until the text block, less its icon slot, has 160 pt. The last one
//  stays, in a slot that shrinks to leave those 160 pt, but not under 40 pt, unless that leaves the text block under 40 pt.
//
//  The draw, the links' hit test and the probe's icon rect all ask here. Pure, under tests/RowsBandTests.cpp.
//

#pragma once

#include "common/Base.h"

#include <algorithm>
#include <cstddef>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace rows {

// From the row's right edge to the band, or to the text block's end with no columns.
constexpr double kBandInset = 8;
// Between two slots, and between the text block and the first one.
constexpr double kBandGap = 12;
// A decorator's row icon (G1): the text block's last points, as wide as List's gutter column.
constexpr double kIconSlotWidth = 16;

constexpr double kMinColumnWidth = 20;
constexpr double kMaxColumnWidth = 400;

// What a narrow panel leaves the text block, less its icon slot, before a column goes, and the two limits for the last one.
constexpr double kTextRoom = 160;
constexpr double kLastColumnFloor = 40;
constexpr double kTextRoomFloor = 40;

struct Slot {
    size_t column = 0;  // the column's index among the set's shown ones
    double x = 0;
    double width = 0;
};

struct Band {
    std::vector<Slot> slots;  // left to right; a shown column with none is left out
    double textRight = 0;     // where the text block ends, its icon slot included
};

// A column's slot before any shrinking: its stored width within the limits.
inline double slotWidth(double stored) {
    return std::min(std::max(stored, kMinColumnWidth), kMaxColumnWidth);
}

// Where the icon slot starts in a text block that ends at textRight. The title and artist end there too.
inline double iconSlotX(double textRight) {
    return textRight - kIconSlotWidth;
}

// The built-in Duration alone, in a row that ends at right, with a text that wide, 0 for none.
inline Band durationBand(double right, double textWidth) {
    Band band;
    band.textRight = right - kBandInset;
    if (textWidth > 0) {
        band.slots.push_back({0, band.textRight - textWidth, textWidth});
        band.textRight -= textWidth + kBandGap;
    }
    return band;
}

// Any other set, by its shown columns' stored widths, in a row whose text starts at textX and that ends at right.
inline Band columnsBand(double textX, double right, bool iconSlot, const std::vector<double> &widths) {
    const double bandRight = right - kBandInset;
    // The text block's, once a band this wide, its gap to the text included, is taken from it.
    const auto room = [&](double taken) { return bandRight - taken - textX - (iconSlot ? kIconSlotWidth : 0); };

    double taken = 0;
    for (const double width : widths) taken += slotWidth(width) + kBandGap;
    size_t first = 0;
    while (first + 1 < widths.size() && room(taken) < kTextRoom) taken -= slotWidth(widths[first++]) + kBandGap;

    double shrink = 0;
    if (first + 1 == widths.size() && room(taken) < kTextRoom) {
        const double width = slotWidth(widths[first]);
        shrink = std::min(kTextRoom - room(taken), width - std::min(width, kLastColumnFloor));
        taken -= shrink;
        if (room(taken) < kTextRoomFloor) {
            taken = 0;
            first++;
        }
    }

    Band band;
    band.textRight = bandRight - taken;
    double x = band.textRight;
    for (size_t i = first; i < widths.size(); i++) {
        x += kBandGap;
        const double width = slotWidth(widths[i]) - shrink;  // shrunk only when it's the one left
        band.slots.push_back({i, x, width});
        x += width;
    }
    return band;
}

}  // namespace rows
JL_COMPONENT_END
