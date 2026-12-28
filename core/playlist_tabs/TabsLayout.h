#pragma once
#include "common/Geometry.h"
JL_COMPONENT_BEGIN(playlist_tabs)

constexpr double kBarHeight = 26, kTabHeight = 22, kTabGap = 2, kTabPadding = 10;
constexpr double kMinTabWidth = 48, kMaxTabWidth = 220, kNewButtonWidth = 26;

struct BarLayout {
    std::vector<Rect> tabs;     // in the row that scrolls
    double rowWidth = 0;        // of that row, wider than `visible` when it scrolls
    Rect visible, newButton;    // in the bar. The button follows the last tab, and stays at the right edge once the row scrolls
};
BarLayout layoutBar(Size bar, std::span<const double> textWidths);

constexpr double kDragStart = 4;                                    // how far the mouse goes before a press is a drag
// Where a tab dragged to x would go: in front of the tab of this index, or behind the last.
std::size_t insertionIndex(std::span<const Rect> tabs, double x);
double insertionX(std::span<const Rect> tabs, std::size_t index);   // the middle of the gap there

JL_COMPONENT_END
