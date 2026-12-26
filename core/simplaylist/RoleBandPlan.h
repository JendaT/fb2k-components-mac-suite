#pragma once
#include "common/Drawing.h"
#include "common/UiMetrics.h"
#include <algorithm>
#include <cmath>
JL_COMPONENT_BEGIN(simplaylist)

// The band above the column header (RoleBandText.h says what it says), from its top left corner. Its background is the
// header's.
struct RoleBandPlan {
    static constexpr double kInset = 8;                            // the text's from the left, the button's from the right, and the gap between them
    Rect bottomLine;
    std::string text; Rect textBox; Font font;                     // no text if there is no room. One that doesn't fit is truncated by the view
};

// Where the button goes: at the right end, centred in the height.
inline Rect roleBandButton(Size band, Size button) { return {band.w - RoleBandPlan::kInset - button.w, std::floor((band.h - button.h) / 2), button.w, button.h}; }

inline RoleBandPlan roleBandPlan(Size band, ui::SizeVariant size, std::string_view text, std::optional<Rect> button, TextMeasurer& measurer) {
    RoleBandPlan plan;
    plan.bottomLine = {0, band.h - 1, band.w, 1};
    plan.font = {.role = FontRole::Header, .size = ui::headerFontSize(size), .weight = 600};
    const double right = (button ? button->x : band.w) - RoleBandPlan::kInset;
    if (text.empty() || right <= RoleBandPlan::kInset) return plan;
    const double height = measurer.measure(text, plan.font).height;
    plan.text = text;
    plan.textBox = {RoleBandPlan::kInset, std::floor((band.h - height) / 2), right - RoleBandPlan::kInset, height};
    return plan;
}

// A panel's parts from its top left corner down: the band, if it has one, the column header and the list to the bottom.
// The header keeps its place while a style hides it, and the list reaches over it. topInset is the open find bar's
// height. In a panel lower than all that the list's height is below 0.
struct StackFrames { Rect band, header, list; };
inline StackFrames stackFrames(Size panel, bool hasBand, bool headerShown, double headerHeight, double topInset) {
    StackFrames out;
    out.band = {0, std::min(topInset, panel.h), panel.w, hasBand ? headerHeight : 0};
    out.header = {0, out.band.bottom(), panel.w, headerHeight};
    const double top = headerShown ? out.header.bottom() : out.header.y;
    out.list = {0, top, panel.w, panel.h - top};
    return out;
}

JL_COMPONENT_END
