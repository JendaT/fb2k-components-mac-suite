#pragma once
#include "common/Geometry.h"
JL_COMPONENT_BEGIN(playlist_tabs)

constexpr double kBarHeight = 26, kTabHeight = 22, kTabGap = 2, kTabPadding = 10;
constexpr double kMinTabWidth = 48, kMaxTabWidth = 220, kNewButtonWidth = 26;

struct BarLayout {
    std::vector<Rect> tabs;     // in the coordinates of the scrolling row
    double rowWidth = 0;        // wider than `visible` if the tabs don't fit
    // In the coordinates of the bar. The button is next to the last tab, or at the right edge if the tabs don't fit.
    Rect visible, newButton;
};
BarLayout layoutBar(Size bar, std::span<const double> textWidths);

constexpr double kDragStart = 4;                                    // the mouse must move this far to start a drag
// Where a tab dropped at x goes: the index of the tab it will be in front of, or the number of tabs for the end.
std::size_t insertionIndex(std::span<const Rect> tabs, double x);
double insertionX(std::span<const Rect> tabs, std::size_t index);   // x of the gap where it goes

JL_COMPONENT_END
