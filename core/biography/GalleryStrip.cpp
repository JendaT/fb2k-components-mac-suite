#include "biography/GalleryStrip.h"
#include <algorithm>
#include <cmath>
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr double kStripHeight = 120, kItemWidth = 120, kItemHeight = 100, kItemGap = 8, kMargin = 12;
constexpr double kItemsAhead = 2, kIconSide = 24, kClickDistance = 5;
constexpr std::chrono::seconds kAfterFailure{10};
}

double stripHeight(bool loading, std::size_t images) { return loading || images > 0 ? kStripHeight : 0; }

std::vector<Rect> stripItems(double height, std::size_t count) {
    std::vector<Rect> out;
    out.reserve(count);
    const double y = (height - kItemHeight) / 2;
    for (std::size_t i = 0; i < count; ++i)
        out.push_back({kMargin + static_cast<double>(i) * (kItemWidth + kItemGap), y, kItemWidth, kItemHeight});
    return out;
}

Size stripContentSize(Size strip, std::size_t count) {
    const double items = kMargin + static_cast<double>(count) * (kItemWidth + kItemGap) - kItemGap + kMargin;
    return {std::max(items, strip.w), strip.h};
}

bool loadsThumbnail(const Rect& item, const Rect& visible) {
    return intersects(item, visible.inset(-kItemsAhead * (kItemWidth + kItemGap), 0));
}

Rect thumbnailCrop(Size image, Size item) { return aspectFit(item, {0, 0, image.w, image.h}); }

Rect placeholderIcon(Size item) { return {(item.w - kIconSide) / 2, (item.h - kIconSide) / 2, kIconSide, kIconSide}; }

bool ThumbnailLoads::begin(const std::string& address, MonoTime now) {
    MonoTime& next = next_.try_emplace(address, now).first->second;
    if (now < next) return false;
    next = MonoTime::max();
    return true;
}

void ThumbnailLoads::failed(const std::string& address, MonoTime now) {
    if (const auto it = next_.find(address); it != next_.end()) it->second = now + kAfterFailure;
}

bool isClick(Point pressed, Point released) {
    const double dx = released.x - pressed.x, dy = released.y - pressed.y;
    return std::sqrt(dx * dx + dy * dy) < kClickDistance;
}
JL_COMPONENT_END
