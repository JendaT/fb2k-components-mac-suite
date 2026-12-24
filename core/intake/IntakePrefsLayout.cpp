//
//  IntakePrefsLayout.cpp
//  foo_jl_intake
//
//  See IntakePrefsLayout.h.
//

#include "intake/IntakePrefsLayout.h"

#include <cmath>

JL_COMPONENT_BEGIN(intake)
namespace prefs_layout {

namespace {

double usableHeight(double height) {
    return std::isfinite(height) && height > 0 ? height : 0;
}

}  // namespace

PageLayout cardFrames(const CardHeights &heights, int columns, double cardsTop) {
    PageLayout layout;
    layout.columns = std::clamp(columns, kMinColumns, kMaxColumns);
    const double top = std::isfinite(cardsTop) ? cardsTop : kMargin;

    // Each column's bottom so far; a first card's gap starts above cardsTop.
    std::array<double, kMaxColumns> bottom;
    bottom.fill(top - kCardGap);
    for (int card = 0; card < kColumnCardCount; card++) {
        const int column = cardColumn(card, layout.columns);
        CardFrame &frame = layout.cards[card];
        frame.x = columnX(column);
        frame.y = bottom[column] + kCardGap;
        frame.width = kColumnWidth;
        frame.height = usableHeight(heights[card]);
        bottom[column] = frame.bottom();
    }

    const double tallest = *std::max_element(bottom.begin(), bottom.begin() + layout.columns);
    CardFrame &wide = layout.cards[kIncomeCard];
    wide.x = kMargin;
    wide.y = tallest + kCardGap;
    wide.width = wideCardWidth(layout.columns);
    wide.height = usableHeight(heights[kIncomeCard]);

    layout.width = pageWidth(layout.columns);
    layout.height = wide.bottom() + kMargin;
    return layout;
}

}  // namespace prefs_layout
JL_COMPONENT_END
