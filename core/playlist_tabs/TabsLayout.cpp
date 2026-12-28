#include "playlist_tabs/TabsLayout.h"
#include <algorithm>
#include <cmath>
JL_COMPONENT_BEGIN(playlist_tabs)

BarLayout layoutBar(Size bar, std::span<const double> textWidths) {
    BarLayout out;
    double x = kTabGap;
    for (const double text : textWidths) {
        const double width = std::clamp(std::ceil(text) + 2 * kTabPadding, kMinTabWidth, kMaxTabWidth);
        out.tabs.push_back({x, (kBarHeight - kTabHeight) / 2, width, kTabHeight});
        x += width + kTabGap;
    }
    const double height = std::clamp(bar.h, 0.0, kBarHeight);
    const double shown = std::min(x, std::max(0.0, bar.w - kNewButtonWidth));
    out.rowWidth = x;
    out.visible = {0, 0, shown, height};
    out.newButton = {shown, 0, kNewButtonWidth, height};
    return out;
}

JL_COMPONENT_END
