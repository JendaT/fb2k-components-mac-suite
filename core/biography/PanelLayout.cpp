#include "biography/PanelLayout.h"
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr double kBarMargin = 8, kBarSide = 12, kRowGap = 4, kSourceRowHeight = 14, kTextMargin = 12;
}

double bottomBarHeight(bool source, bool tags) {
    double h = kBarMargin;
    if (source) h += kSourceRowHeight + kRowGap;
    if (tags) h += kTagRowHeight + kRowGap;
    return h + kBarMargin;
}

PanelLayout panelLayout(Size area, bool source, bool tags, double galleryHeight) {
    const double bar = bottomBarHeight(source, tags);
    return {
        .bottomBar = {0, 0, area.w, bar},
        .gallery = {0, area.h - galleryHeight, area.w, galleryHeight},
        .text = {0, bar, area.w, area.h - bar - galleryHeight},
        .lineWidth = area.w - 2 * kTextMargin,
    };
}

BottomBarLayout bottomBarLayout(Size bar, std::optional<double> sourceHeight, bool tags) {
    BottomBarLayout out;
    const double width = bar.w - 2 * kBarSide;
    double y = bar.h - kBarMargin;
    if (sourceHeight) {
        y -= *sourceHeight;
        out.source = Rect{kBarSide, y, width, *sourceHeight};
        y -= kRowGap;
    }
    if (tags) out.tags = Rect{kBarSide, y - kTagRowHeight, width, kTagRowHeight};
    return out;
}
JL_COMPONENT_END
