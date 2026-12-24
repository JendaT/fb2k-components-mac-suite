#include "playback_controls/ClassicLayout.h"
#include <cmath>

JL_COMPONENT_BEGIN(playback_controls)
namespace classic {

std::optional<std::size_t> itemAt(Point p, std::span<const Rect> items) {
    for (std::size_t i = 0; i < items.size(); i++) {
        if (items[i].contains(p)) return i;
    }
    return std::nullopt;
}

bool startsDrag(Point p, const Rect& item) {
    const Point centre = item.centre();
    return std::hypot(p.x - centre.x, p.y - centre.y) > 5;
}

std::size_t dropIndex(double x, std::span<const Rect> items) {
    std::size_t index = 0;
    while (index < items.size() && x > items[index].centre().x) index++;
    return index;
}

Rect dropLine(std::size_t index, std::span<const Rect> items, double viewHeight) {
    double x = kMarginX;
    if (index < items.size()) {
        x = items[index].x - 2;
    } else if (!items.empty()) {
        x = items.back().right() + 2;
    }
    return {x, kMarginY, 3, viewHeight - 2 * kMarginY};
}

}
JL_COMPONENT_END
