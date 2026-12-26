#include "biography/PanelLayout.h"
#include <algorithm>
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr double kBarMargin = 8, kBarSide = 12, kRowGap = 4, kLeastCreditHeight = 14, kLeastCreditWidth = 60, kTextMargin = 12, kLeastTextHeight = 60;
}

double creditWidth(double width) { return std::max(kLeastCreditWidth, width - 2 * kBarSide); }

double bottomBarHeight(std::optional<double> credit, bool tags) {
    double h = kBarMargin;
    if (credit) h += std::max(kLeastCreditHeight, *credit) + kRowGap;
    if (tags) h += kTagRowHeight + kRowGap;
    return h + kBarMargin;
}

PanelLayout panelLayout(Size area, std::optional<double> credit, bool tags, double galleryHeight) {
    const auto isTooLow = [&] { return area.h - bottomBarHeight(credit, tags) - galleryHeight < kLeastTextHeight; };
    if (isTooLow()) tags = false;
    if (isTooLow()) galleryHeight = 0;
    const double bar = std::min(bottomBarHeight(credit, tags), area.h);
    return {
        .bottomBar = {0, 0, area.w, bar},
        .gallery = {0, area.h - galleryHeight, area.w, galleryHeight},
        .text = {0, bar, area.w, area.h - bar - galleryHeight},
        .lineWidth = std::max(0.0, area.w - 2 * kTextMargin),
        .tags = tags,
    };
}

BackLayout backLayout(Size area, bool hasBack) {
    const double row = hasBack ? std::min(kBackRowHeight, area.h) : 0;
    return {.button = {kBarSide, area.h - row, std::max(0.0, area.w - 2 * kBarSide), row}, .rest = {0, 0, area.w, area.h - row}};
}

BottomBarLayout bottomBarLayout(Size bar, std::optional<double> credit, bool tags) {
    BottomBarLayout out;
    const double width = bar.w - 2 * kBarSide;
    double y = bar.h - kBarMargin;
    if (credit) {
        y = std::max(0.0, y - *credit);
        out.credit = Rect{kBarSide, y, width, *credit};
        y -= kRowGap;
    }
    if (tags) out.tags = Rect{kBarSide, y - kTagRowHeight, width, kTagRowHeight};
    return out;
}
JL_COMPONENT_END
