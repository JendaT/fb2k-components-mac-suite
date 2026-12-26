//
//  SearchStrip.cpp
//  foo_simplaylist_mac
//

#include "SearchStrip.h"

#include "BrowsingPrefs.h"
#include "LocalScope.h"
#include "PreferencesMenu.h"
#include "common/Text.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

constexpr double kLineHeight = 20;
constexpr double kPadding = 4;  // above the first line and below the last
constexpr double kSideInset = 12;
constexpr double kGap = 6;
constexpr double kSpinnerSize = 14;
constexpr double kButtonRowHeight = 24;  // a prompt's buttons, under its text
constexpr double kPromptTextGap = 2;     // between them

// A button with its right end at right, or as far left as the inset and then narrower. right becomes where the next one ends.
Rect placeButton(Size size, double &right, double top, double height) {
    const double x = std::max(kSideInset, right - size.w);
    const Rect out{x, top + std::floor((height - size.h) / 2), std::min(size.w, right - x), size.h};
    right = x - kGap;
    return out;
}

}  // namespace

double SearchStrip::iconsRoom(SearchStripControls &controls) const {
    return styleIcons ? controls.styleIcons().w + kGap : 0;
}

double SearchStrip::promptWidth(size_t line, double width, SearchStripControls &controls) const {
    return std::max(1.0, width - 2 * kSideInset - (line == 0 ? iconsRoom(controls) : 0));
}

double SearchStrip::heightOf(size_t line, double width, SearchStripControls &controls) const {
    if (!lines[line].prompt) return kLineHeight;
    return std::ceil(controls.promptHeight(line, promptWidth(line, width, controls))) + kPromptTextGap + kButtonRowHeight;
}

double SearchStrip::heightFor(double width, SearchStripControls &controls) const {
    if (lines.empty()) return 0;
    double height = 2 * kPadding;
    for (size_t i = 0; i < lines.size(); i++) height += heightOf(i, width, controls);
    return height;
}

SearchStripPlaces SearchStrip::place(double width, SearchStripControls &controls) const {
    SearchStripPlaces out;
    const double icons = iconsRoom(controls);
    const double firstRoom = icons + (spinning ? kSpinnerSize + kGap : 0);
    double top = kPadding;
    for (size_t i = 0; i < lines.size(); i++) {
        const SearchStripLine &line = lines[i];
        SearchStripPlaces::Line placed;
        const double height = heightOf(i, width, controls);
        if (const double right = width - (i == 0 ? icons : 0); !line.toolTip.empty() && right > 0) {
            placed.toolTip = Rect{0, top, right, height};
        }
        if (line.prompt) {
            const double textHeight = height - kPromptTextGap - kButtonRowHeight;
            placed.text = {kSideInset, top, promptWidth(i, width, controls), textHeight};
            const double row = top + textHeight + kPromptTextGap;
            double right = width - kSideInset;
            if (hasButton(line)) placed.button = placeButton(controls.button(i, false), right, row, kButtonRowHeight);
            if (hasSecondButton(line)) placed.secondButton = placeButton(controls.button(i, true), right, row, kButtonRowHeight);
        } else {
            double right = width - kSideInset - (i == 0 ? firstRoom : 0);
            if (hasButton(line)) placed.button = placeButton(controls.button(i, false), right, top, kLineHeight);
            const double textHeight = controls.textHeight(i);
            placed.text = {kSideInset, top + std::floor((kLineHeight - textHeight) / 2), std::max(0.0, right - kSideInset), textHeight};
        }
        out.lines.push_back(placed);
        top += height;
    }
    out.spinner = {width - kSideInset - icons - kSpinnerSize, kPadding + std::floor((kLineHeight - kSpinnerSize) / 2), kSpinnerSize,
                   kSpinnerSize};
    const Size size = controls.styleIcons();
    out.styleIcons = {std::max(kSideInset, width - kSideInset - size.w), kPadding + std::floor((kLineHeight - size.h) / 2), size.w,
                      size.h};
    return out;
}

std::optional<size_t> SearchStrip::lineAt(Point point, double width, SearchStripControls &controls) const {
    if (point.x < 0 || point.x >= width) return std::nullopt;
    double top = kPadding;
    for (size_t i = 0; i < lines.size(); i++) {
        const double height = heightOf(i, width, controls);
        if (point.y >= top && point.y < top + height) return i;
        top += height;
    }
    return std::nullopt;
}

std::optional<int64_t> SearchStrip::sourceAt(Point point, double width, SearchStripControls &controls) const {
    const std::optional<size_t> at = lineAt(point, width, controls);
    if (!at || lines[*at].prompt || lines[*at].tag < 0) return std::nullopt;
    return lines[*at].tag;
}

std::optional<Rect> SearchStrip::border(Size size) const {
    if (lines.empty()) return std::nullopt;
    return Rect{0, size.h - 1, size.w, 1};
}

std::optional<std::string> SearchStrip::litLineSpoken() const {
    const auto lit = std::find_if(lines.begin(), lines.end(), [](const SearchStripLine &line) { return line.lit; });
    if (lit == lines.end()) return std::nullopt;
    constexpr std::string_view kReturnSign = "\u21B5";
    std::string_view words = lit->text;
    if (words.ends_with(" \u21B5")) words.remove_suffix(1 + kReturnSign.size());
    return text::replaceAll(words, kReturnSign, "Return");
}

Font SearchStrip::fontOf(const SearchStripLine &line) {
    return {.role = FontRole::Small, .weight = line.lit ? 500 : 0};
}

std::optional<int64_t> searchStyleIconOf(int64_t style) {
    return style >= 0 && style < kSearchStyleIconCount ? std::optional(style) : std::nullopt;
}

std::vector<SearchStripMenuItem> searchStripMenu(SearchMode mode, bool splitLocal) {
    const bool instant = mode == SearchMode::Instant;
    return {{SearchStripCommand::Preview, kSearchModeItems[0], "", !instant},
            {SearchStripCommand::Instant, kSearchModeItems[1], kSearchModeHint, instant},
            {},
            {SearchStripCommand::SplitLocal, kSplitLocalTitle, kSplitLocalToolTip, splitLocal},
            {},
            {SearchStripCommand::Preferences, kPreferencesMenuText, "", false}};
}

JL_COMPONENT_END
