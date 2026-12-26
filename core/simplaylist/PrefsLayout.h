//
//  PrefsLayout.h
//  foo_simplaylist_mac
//
//  Where the preferences pages' cards go: columns of cards 302 pt wide, two to four of them as the pane's width allows.
//  The page's height plays no part in the choice, so it never feeds back into itself. Unit tested in
//  tests/PrefsPagesTests.cpp.
//

#pragma once

#include "common/Geometry.h"

#include <algorithm>

JL_COMPONENT_BEGIN(simplaylist)
namespace prefs_layout {

inline constexpr double kMargin = 20;
inline constexpr double kColumnGap = 16;
inline constexpr double kColumnWidth = 302;
inline constexpr double kCardGap = 16;                          // between two cards of a column
inline constexpr double kCardPad = 14;                          // around what is in a card
inline constexpr double kInnerWidth = kColumnWidth - 2 * kCardPad;
inline constexpr double kRowGap = 12;
inline constexpr double kHintIndent = 20;                       // under a checkbox's title
inline constexpr double kFieldUnderCheckbox = 4;                // so much closer goes a field that belongs to the checkbox above it
inline constexpr double kTitleY = 20;                           // as far from the top as foobar2000's own pages on the Mac
inline constexpr double kCardsTop = kTitleY + 32;
inline constexpr double kNoteRowGap = 4;                        // between a pattern's line and the note or button under it

inline constexpr int kMinColumns = 2, kMaxColumns = 4;
inline constexpr double kColumnHysteresis = 16;                 // a column comes only this far past where it fits

// 660 for two columns, 978 for three, 1296 for four
constexpr double pageWidth(int columns) { return 2 * kMargin + columns * kColumnWidth + (columns - 1) * kColumnGap; }
constexpr double columnX(int column) { return kMargin + column * (kColumnWidth + kColumnGap); }

// The columns for a pane this wide without its scroll bar, coming from `current`: one more from pageWidth(n + 1) +
// kColumnHysteresis on, one fewer as soon as the page doesn't fit. Below two columns the pane scrolls sideways.
constexpr int columnsForWidth(double usable, int current, int most = kMaxColumns) {
    int n = std::clamp(current, kMinColumns, most);
    while (n < most && usable >= pageWidth(n + 1) + kColumnHysteresis) n++;
    while (n > kMinColumns && !(usable >= pageWidth(n))) n--;   // NaN gives 2
    return n;
}

}  // namespace prefs_layout
JL_COMPONENT_END
