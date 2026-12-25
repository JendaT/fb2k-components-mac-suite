#include "biography/StatusLayout.h"
#include <algorithm>
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr double kPictureGap = 12, kErrorGap = 8, kErrorTextShare = 0.85, kMessageMargin = 12;
}

std::vector<Rect> centredStack(Size area, std::span<const Size> items, double gap) {
    double total = 0;
    for (const Size& item : items) total += item.h;
    if (!items.empty()) total += gap * static_cast<double>(items.size() - 1);

    std::vector<Rect> out;
    out.reserve(items.size());
    double y = area.h - (area.h - total) / 2;
    for (const Size& item : items) {
        y -= item.h;
        out.push_back({(area.w - item.w) / 2, y, item.w, item.h});
        y -= gap;
    }
    return out;
}

double messageWidth(double width) { return std::max(0.0, width - 2 * kMessageMargin); }

PictureAndText pictureAndText(Size area, double pictureSide, Size text) {
    const Size items[] = {{pictureSide, pictureSide}, text};
    const auto rects = centredStack(area, items, kPictureGap);
    return {rects[0], rects[1]};
}

double errorTextWidth(double width) { return width * kErrorTextShare; }

ErrorLayout errorLayout(Size area, Size title, std::optional<Size> detail, Size button) {
    std::vector<Size> items = {title};
    if (detail) items.push_back(*detail);
    items.push_back(button);
    const auto rects = centredStack(area, items, kErrorGap);
    return {rects.front(), detail ? std::optional(rects[1]) : std::nullopt, rects.back()};
}
JL_COMPONENT_END
