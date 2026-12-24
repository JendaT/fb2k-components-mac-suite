#pragma once
#include "common/Geometry.h"

// The classic view's measurements in points, and where a drag in its edit mode picks up and drops. y up.
//
// `items` are the frames of the shown items in the row's own coordinates. The row starts at (kMarginX, kMarginY) of the
// view, but points and the drop line are in the view's coordinates and are compared without that offset. So a press
// picks what is 8 points to the right of it, and the line is drawn 8 points too far left.
JL_COMPONENT_BEGIN(playback_controls)
namespace classic {

constexpr double kMarginX = 8, kMarginY = 4;
constexpr double kSpacing = 4;
constexpr double kButtonSize = 28;
constexpr double kVolumeHeight = 24;
constexpr double volumeWidth(bool compact) { return compact ? 60 : 100; }
constexpr Size initialSize(bool compact) { return {400, compact ? 32.0 : 50.0}; }

constexpr double kLongPressSeconds = 0.5;                      // starts and ends edit mode
constexpr double kJiggleRadians = 0.03, kJiggleSeconds = 0.1;  // to each side, in this time
constexpr double kDropLineRadius = 1.5;

std::optional<std::size_t> itemAt(Point p, std::span<const Rect> items);
bool startsDrag(Point p, const Rect& item);                    // more than 5 points from the item's centre
std::size_t dropIndex(double x, std::span<const Rect> items);  // the item to drop before, or their count
Rect dropLine(std::size_t index, std::span<const Rect> items, double viewHeight);

}
JL_COMPONENT_END
