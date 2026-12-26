#include "biography/GalleryStrip.h"
#include <algorithm>
#include <cmath>
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr double kStripHeight = 120, kItemWidth = 120, kItemHeight = 100, kItemGap = 8, kMargin = 12;
constexpr double kItemsAhead = 2, kIconSide = 24, kClickDistance = 5;
constexpr double kCaptionHeight = 16, kCaptionMargin = 5, kFitMargin = 8;
constexpr double kWheelStep = 40;
constexpr std::chrono::seconds kAfterFailure{10}, kLongestWait{300};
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

Rect fittedImage(Size image, Size item) {
    const Rect fitted = aspectFit(image, Rect{0, kCaptionHeight, item.w, item.h - kCaptionHeight}.inset(kFitMargin, kFitMargin));
    if (fitted.w <= image.w) return fitted;
    return {fitted.x + (fitted.w - image.w) / 2, fitted.y + (fitted.h - image.h) / 2, image.w, image.h};
}

bool needsLightGround(std::span<const std::uint8_t> pixels) {
    constexpr double kLeastContrast = 0.25;
    double lostOnDark = 0, lostOnLight = 0;
    for (std::size_t i = 0; i + 3 < pixels.size(); i += 4) {
        const double alpha = pixels[i + 3];
        if (alpha == 0) continue;
        const double grey = (0.2126 * pixels[i] + 0.7152 * pixels[i + 1] + 0.0722 * pixels[i + 2]) / alpha;
        if (std::abs(grey - kDarkGround) < kLeastContrast) lostOnDark += alpha;
        if (std::abs(grey - kLightGround) < kLeastContrast) lostOnLight += alpha;
    }
    return lostOnDark > lostOnLight;
}

std::optional<std::size_t> stripFocus(Key key, std::size_t at, std::size_t count) {
    if (count == 0) return std::nullopt;
    switch (key) {
        case Key::Left: return at > 0 ? at - 1 : 0;
        case Key::Right: return std::min(at + 1, count - 1);
        case Key::Home: return 0;
        case Key::End: return count - 1;
        default: return std::nullopt;
    }
}

std::optional<double> wheelScroll(double x, const WheelInput& wheel, double strip, double content) {
    if (wheel.precise || wheel.dy == 0 || std::abs(wheel.dx) >= std::abs(wheel.dy)) return std::nullopt;
    const double lines = std::copysign(std::max(1.0, std::abs(wheel.dy)), wheel.dy);   // a slow turn gives less than one
    return std::clamp(x - lines * kWheelStep, 0.0, std::max(0.0, content - strip));
}

StripFades stripFades(double x, double strip, double content) {
    const auto fade = [&](double hidden) { return std::clamp(hidden, 0.0, std::min(kFadeWidth, strip / 2)); };
    return {fade(x), fade(content - strip - x)};
}

Rect placeholderIcon(Size item) { return {(item.w - kIconSide) / 2, (item.h - kIconSide) / 2, kIconSide, kIconSide}; }

Rect captionBand(Size item) { return {0, 0, item.w, std::min(kCaptionHeight, item.h)}; }

Rect captionText(Size item, double height) { return {kCaptionMargin, (captionBand(item).h - height) / 2, std::max(0.0, item.w - 2 * kCaptionMargin), height}; }

bool ThumbnailLoads::begin(const std::string& address, MonoTime now) {
    Load& load = all_.try_emplace(address, Load{.next = now}).first->second;
    if (now < load.next) return false;
    load.next = MonoTime::max();
    return true;
}

void ThumbnailLoads::failed(const std::string& address, MonoTime now) {
    const auto it = all_.find(address);
    if (it == all_.end()) return;
    it->second.next = now + std::min(kAfterFailure * (1 << std::min(it->second.failures++, 5)), kLongestWait);
}

std::optional<MonoTime> ThumbnailLoads::retryAt(const std::string& address) const {
    const auto it = all_.find(address);
    return it == all_.end() || it->second.next == MonoTime::max() ? std::nullopt : std::optional(it->second.next);
}

bool isClick(Point pressed, Point released) {
    const double dx = released.x - pressed.x, dy = released.y - pressed.y;
    return std::sqrt(dx * dx + dy * dy) < kClickDistance;
}
JL_COMPONENT_END
