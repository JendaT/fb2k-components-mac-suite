#include "biography/Lightbox.h"
#include <algorithm>
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr double kArrowSide = 40, kArrowMargin = 20, kArrowWidth = 10, kArrowHeight = 16;
constexpr double kSpareWidth = 40, kSpareHeight = 80, kCounterMargin = 16, kCreditGap = 8, kLeastCreditWidth = 100;
}

LightboxPosition::LightboxPosition(std::size_t index, std::size_t count)
    : index_(std::min(index, count > 0 ? count - 1 : 0)), count_(count) {}

bool LightboxPosition::previous() {
    if (!hasPrevious()) return false;
    --index_;
    return true;
}

bool LightboxPosition::next() {
    if (!hasNext()) return false;
    ++index_;
    return true;
}

std::string LightboxPosition::counter() const { return std::to_string(index_ + 1) + " / " + std::to_string(count_); }

std::vector<std::size_t> LightboxPosition::neighbours() const {
    std::vector<std::size_t> out;
    if (hasPrevious()) out.push_back(index_ - 1);
    if (hasNext()) out.push_back(index_ + 1);
    return out;
}

static double widthForImages(Size area) { return area.w - (kArrowSide + kArrowMargin) * 2 - kSpareWidth; }

double LightboxLayout::creditWidth(Size area) { return std::max(kLeastCreditWidth, widthForImages(area)); }

void LightboxLayout::update(Size area, std::optional<Size> image, std::optional<Size> credit) {
    credit_ = {};
    if (image) {
        const double below = credit ? credit->h + kCreditGap : 0;
        const double maxWidth = widthForImages(area);
        const double maxHeight = std::max(1.0, area.h - kSpareHeight - below);
        const double scale = std::min({maxWidth / image->w, maxHeight / image->h, 1.0});   // never enlarged
        const double w = image->w * scale, h = image->h * scale;
        image_ = {(area.w - w) / 2, (area.h - h + below) / 2, w, h};
        if (credit) credit_ = {(area.w - credit->w) / 2, image_.y - below, credit->w, credit->h};
    }
    const double y = (area.h - kArrowSide) / 2;
    left_ = {kArrowMargin, y, kArrowSide, kArrowSide};
    right_ = {area.w - kArrowSide - kArrowMargin, y, kArrowSide, kArrowSide};
}

LightboxAction LightboxLayout::arrowAt(Point p, bool leftShown, bool rightShown) const {
    if (leftShown && left_.contains(p)) return LightboxAction::Previous;
    if (rightShown && right_.contains(p)) return LightboxAction::Next;
    return LightboxAction::None;
}

LightboxAction LightboxLayout::click(Point p, bool leftShown, bool rightShown) const {
    const LightboxAction arrow = arrowAt(p, leftShown, rightShown);
    if (arrow != LightboxAction::None) return arrow;
    if (credit_.contains(p)) return LightboxAction::Credit;
    return image_.contains(p) ? LightboxAction::None : LightboxAction::Close;
}

LightboxAction lightboxKey(Key key, bool leftShown, bool rightShown) {
    switch (key) {
        case Key::Left: return leftShown ? LightboxAction::Previous : LightboxAction::None;
        case Key::Right: return rightShown ? LightboxAction::Next : LightboxAction::None;
        case Key::Escape: return LightboxAction::Close;
        default: return LightboxAction::None;
    }
}

std::array<Point, 3> arrowPoints(const Rect& arrow, bool left) {
    const Point c = arrow.centre();
    const double back = left ? kArrowWidth / 2 : -kArrowWidth / 2;
    return {{{c.x + back, c.y - kArrowHeight / 2}, {c.x - back, c.y}, {c.x + back, c.y + kArrowHeight / 2}}};
}

Point messageAt(Size area, Size text) { return {(area.w - text.w) / 2, (area.h - text.h) / 2}; }

Point counterAt(Size area, Size text) { return {(area.w - text.w) / 2, kCounterMargin}; }
JL_COMPONENT_END
