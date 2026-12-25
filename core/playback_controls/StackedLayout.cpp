#include "playback_controls/StackedLayout.h"
#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(playback_controls)
namespace stacked {

namespace {
// Halves go up, below zero too, as Auto Layout has it.
double whole(double v, double scale) { return scale > 0 ? std::floor(v * scale + 0.5) / scale : v; }
Rect whole(const Rect& r, double scale) {
    const double x = whole(r.x, scale), y = whole(r.y, scale);
    return {x, y, whole(r.right(), scale) - x, whole(r.bottom(), scale) - y};
}
}

Frames frames(Size view, Size time, double scale) {
    const double width = std::max(view.w, kFixedWidth), left = view.w - width;
    const double bottom = (view.h - kGroupHeight) / 2, middle = bottom + kControlsRowHeight / 2;
    const auto item = [&](double x, double w, double h) { return whole(Rect{left + x, middle - h / 2, w, h}, scale); };

    Frames f;
    f.title = whole(Rect{left, bottom + kControlsRowHeight + kRowGap, width, kTitleHeight}, scale);
    double x = 0;
    f.previous = item(x, kButtonSize, kButtonSize);
    x += kButtonSize + kButtonGap;
    f.stop = item(x, kButtonSize, kButtonSize);
    x += kButtonSize + kButtonGap;
    f.play = item(x, kPlayButtonSize, kPlayButtonSize);
    x += kPlayButtonSize + kButtonGap;
    f.next = item(x, kButtonSize, kButtonSize);
    f.time = item(kButtonsWidth + kTimeGap, std::min(time.w, width - kFixedWidth), time.h);
    f.volume = item(width - kVolumeWidth, kVolumeWidth, kVolumeHeight);
    return f;
}

}
JL_COMPONENT_END
