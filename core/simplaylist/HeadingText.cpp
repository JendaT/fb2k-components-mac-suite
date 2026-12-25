//
//  HeadingText.cpp
//  foo_simplaylist_mac
//

#include "simplaylist/HeadingText.h"

#include <algorithm>
#include <cmath>
#include <limits>

JL_COMPONENT_BEGIN(simplaylist)

namespace {
constexpr const char *kBullet = "  \xE2\x80\xA2  ";
}

std::string durationText(double seconds) {
    // Lengths come from the files' tags, and a cast of what no int holds has no defined result.
    constexpr double most = std::numeric_limits<int>::max();
    if (!std::isfinite(seconds) || seconds < 0) seconds = 0;
    if (seconds >= most) seconds = most - 1;
    const int total = (int)(seconds + 0.5);
    const auto two = [](int value) { return (value < 10 ? "0" : "") + std::to_string(value); };
    const int minutes = total / 60 % 60, hours = total / 3600;
    return (hours > 0 ? std::to_string(hours) + ":" + two(minutes) : std::to_string(minutes)) + ":" + two(total % 60);
}

std::vector<HeadingRun> headingRuns(const HeadingParts &parts, const Font &titleFont) {
    std::vector<HeadingRun> runs{{std::string(parts.title), titleFont, {}}};
    if (parts.seconds > 0) {
        runs.push_back({(parts.durationBelow ? "\n" : kBullet) + durationText(parts.seconds),
                        digitFont(std::max(10.0, titleFont.size - 1)), kMetadataInk});
    }
    if (!parts.badge.empty()) {
        std::string text = "  ";
        if (!parts.badgeGlyph.empty()) text.append(parts.badgeGlyph).append(" ");
        text.append(parts.badge);
        runs.push_back({std::move(text), textFont(titleFont.size), {Role::SecondaryText, {}, parts.badgeRgba}});
    }
    return runs;
}

std::string headingCaption(std::string_view title, double seconds) {
    return seconds > 0 ? std::string(title) + kBullet + durationText(seconds) : std::string(title);
}

JL_COMPONENT_END
