//
//  IntakePrefsLayout.h
//  foo_jl_intake
//
//  Where the Tools > Intake preferences page puts its cards (the card design
//  of SimPlaylist and Waveform Seekbar): plain C++, no AppKit, no SDK, so it
//  is unit-tested without a window (tests/IntakePrefsLayoutTests.cpp). The
//  page measures each card (UI/IntakePrefsCards.h) and places it at the frame
//  given here; switching the column count moves whole cards and never builds
//  them again.
//
//  The page: kMargin on every side, then 1 to 3 columns of cards 302 pt wide,
//  kColumnGap apart. Seven cards go in the columns, each column stacking its
//  cards in card order from cardsTop, kCardGap apart:
//
//    columns | column 1   | column 2 | column 3
//    1       | 1-7        |          |
//    2       | 1, 2, 3, 6 | 4, 5, 7  |
//    3       | 1, 2, 3    | 4, 5     | 6, 7
//
//  Card 8 (Income folders) is the wide card: under the tallest column at
//  x = kMargin, kCardGap below it, 620 pt wide at 2 and 3 columns and 302 at
//  1, so nothing is cut off on a one-column page. The page is pageWidth(n)
//  wide and ends kMargin below card 8.
//
//  The column count (columnsForWidth) comes from the width the page may use:
//  one more column once it reaches pageWidth(n + 1) + kColumnHysteresis, one
//  fewer once it is under pageWidth(n). Below pageWidth(1) the page stays at
//  one column and the pane scrolls sideways.
//
//  Thread-safety: pure functions, no shared state.
//

#pragma once

#include <algorithm>
#include <array>

#include "common/Base.h"

JL_COMPONENT_BEGIN(intake)
namespace prefs_layout {

// The suite's card design (Waveform Seekbar's preferences).
inline constexpr double kMargin = 20.0;        // page edges to the cards; below the last card
inline constexpr double kColumnGap = 16.0;     // between two columns
inline constexpr double kColumnWidth = 302.0;  // a card
inline constexpr double kCardGap = 16.0;       // between two cards in a column, and above card 8
inline constexpr double kCardPad = 14.0;       // a card's edge to its content
inline constexpr double kRowGap = 12.0;        // between two settings in a card
inline constexpr double kHintIndent = 20.0;    // a hint under a checkbox, under its title
inline constexpr double kInnerWidth = kColumnWidth - 2 * kCardPad;  // 274: a card's content

// The page's title row, and where the cards start under it.
inline constexpr double kTitleY = kMargin;
inline constexpr double kIntroGap = 4;           // the title's bottom to the intro's top
inline constexpr double kIntroBelow = kCardGap;  // the intro's bottom to the first cards
constexpr double cardsTop(double titleHeight, double introHeight) {
    return kTitleY + titleHeight + kIntroGap + introHeight + kIntroBelow;
}

// A card's box and its texts.
inline constexpr double kCornerRadius = 8.0;
inline constexpr double kBorderWidth = 1.0;
inline constexpr double kFillAlpha = 0.035;  // of the text colour
inline constexpr double kTitleKern = 0.6;
inline constexpr double kTitleFontSize = 11;  // medium, in capitals; hints and values have it too
inline constexpr double kHintFontSize = 11;
inline constexpr double kSubsectionFontSize = 12;  // semibold
inline constexpr double kLabelFontSize = 13;       // a setting's name, a checkbox

// The gaps in a card, below what they name unless they say above.
inline constexpr double kAfterTitle = 10.0;
inline constexpr double kAboveSubsection = 4.0;
inline constexpr double kAfterSubsection = 6.0;
inline constexpr double kAfterHeading = 4.0;
inline constexpr double kAfterControl = 4.0;   // a row of controls or a value
inline constexpr double kAfterCheckbox = 3.0;
inline constexpr double kNilHintGap = 8.0;     // what a checkbox with no hint adds instead of the hint and row gap
inline constexpr double kFieldGap = 4.0;       // a field, a box or a pop-up, above its hint
inline constexpr double kButtonsGap = 4.0;     // more above a row of buttons
inline constexpr double kRowSpacing = 8.0;     // between the views of a row
inline constexpr double kTriangleSpacing = 2.0;  // between a disclosure's triangle and its title

// The controls whose size isn't their font's.
inline constexpr double kPathListHeight = 78;    // the watched folders and share links boxes
inline constexpr double kIncomeTableHeight = 112;
inline constexpr double kIncomeRowHeight = 18;
inline constexpr double kIncomeColumnMinWidth = 50;
inline constexpr double kColourWellWidth = 44;
inline constexpr double kColourWellHeight = 22;
inline constexpr double kRulesTextMinWidth = 40;  // beside the setup section's button
inline constexpr double kMarkAlpha = 0.22;        // of the tone's colour, behind a line of a path list

inline constexpr int kMinColumns = 1;
inline constexpr int kMaxColumns = 3;
inline constexpr double kColumnHysteresis = 16.0;  // a column comes only this far past where it fits

// 342 for one column, 660 for two, 978 for three.
constexpr double pageWidth(int columns) {
    return 2 * kMargin + columns * kColumnWidth + (columns - 1) * kColumnGap;
}

// The columns for a page that may be `usable` wide (the scroll view's frame
// less a legacy vertical scroller), coming from `current` (clamped to 1-3).
// The page's height plays no part, so the count never feeds back into
// itself; a page that no longer fits drops a column at once, so from 342 up
// no horizontal scroller shows. NaN gives 1.
constexpr int columnsForWidth(double usable, int current) {
    int n = std::clamp(current, kMinColumns, kMaxColumns);
    while (n < kMaxColumns && usable >= pageWidth(n + 1) + kColumnHysteresis) n++;
    while (n > kMinColumns && !(usable >= pageWidth(n))) n--;
    return n;
}

// Card 8's width: two columns wide (620) at 2 and 3 columns, one (302) at 1.
constexpr double wideCardWidth(int columns) {
    return pageWidth(std::clamp(columns, kMinColumns, 2)) - 2 * kMargin;
}

// The left edge of column `column` (0-based).
constexpr double columnX(int column) {
    return kMargin + column * (kColumnWidth + kColumnGap);
}

// The cards, by index (card number - 1).
enum Card : int {
    kToolCard,        // 1 Command-line tool
    kRulesCard,       // 2 Rules
    kStatusCard,      // 3 Status
    kWatchedCard,     // 4 Watched folders
    kShareLinksCard,  // 5 Share links
    kColoursCard,     // 6 Row colours
    kBehaviourCard,   // 7 Behaviour
    kIncomeCard,      // 8 Income folders: the wide card
    kCardCount
};
inline constexpr int kColumnCardCount = kIncomeCard;  // the cards that go in the columns: 1-7

// Each column card's column (0-based) at 1, 2 and 3 columns.
inline constexpr int kCardColumn[kMaxColumns - kMinColumns + 1][kColumnCardCount] = {
    {0, 0, 0, 0, 0, 0, 0},  // 1: 1-7
    {0, 0, 0, 1, 1, 0, 1},  // 2: 1, 2, 3, 6 | 4, 5, 7
    {0, 0, 0, 1, 1, 2, 2},  // 3: 1, 2, 3 | 4, 5 | 6, 7
};

// Every row puts each card in one of its n columns and uses each of them,
// the Command-line tool card in the first, so its fields never move.
constexpr bool cardColumnsValid() {
    for (int n = kMinColumns; n <= kMaxColumns; n++) {
        const int *row = kCardColumn[n - kMinColumns];
        if (row[kToolCard] != 0) return false;
        for (int i = 0; i < kColumnCardCount; i++) {
            if (row[i] < 0 || row[i] >= n) return false;
        }
        for (int column = 0; column < n; column++) {
            bool used = false;
            for (int i = 0; i < kColumnCardCount; i++) used = used || row[i] == column;
            if (!used) return false;
        }
    }
    return true;
}
static_assert(cardColumnsValid(), "each row of kCardColumn uses each of its columns, card 1 in the first");
static_assert(pageWidth(1) == 342 && pageWidth(2) == 660 && pageWidth(3) == 978, "the card design's page widths");
static_assert(wideCardWidth(1) == kColumnWidth && wideCardWidth(2) == 620 && wideCardWidth(3) == 620,
              "card 8 is one column wide at 1 column, two at 2 and 3");

// Card `card`'s column at `columns` columns; card 8 (and anything outside
// 1-7) gives 0, where its x is.
constexpr int cardColumn(int card, int columns) {
    if (card < 0 || card >= kColumnCardCount) return 0;
    return kCardColumn[std::clamp(columns, kMinColumns, kMaxColumns) - kMinColumns][card];
}

// A frame in the page's flipped coordinates (y grows down).
struct CardFrame {
    double x = 0;
    double y = 0;
    double width = 0;
    double height = 0;
    double bottom() const { return y + height; }
};

using CardHeights = std::array<double, kCardCount>;

struct PageLayout {
    int columns = kMinColumns;
    std::array<CardFrame, kCardCount> cards{};
    double width = 0;   // pageWidth(columns)
    double height = 0;  // card 8's bottom + kMargin
};

// The cards' frames for cards of these heights (index = card number - 1;
// a negative or non-finite height counts as 0) at `columns` columns (clamped
// to 1-3), the column cards starting at cardsTop (non-finite: kMargin), and
// the page's size.
PageLayout cardFrames(const CardHeights &heights, int columns, double cardsTop);

}  // namespace prefs_layout
JL_COMPONENT_END
