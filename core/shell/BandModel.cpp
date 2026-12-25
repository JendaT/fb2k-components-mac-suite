//
//  BandModel.cpp
//  foo_jl_shell
//

#include "shell/BandModel.h"

#include "common/Numbers.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(shell)

double BandModel::strip(double wanted) const {
    return edge == Edge::Top && !isFooter() ? std::max(0.0, wanted) : 0;
}

bool BandModel::idle(bool stopped) const {
    return stopped && edge == Edge::Top && !seekbar.empty() && controls.empty();
}

double BandModel::height(double strip, bool idle) const {
    if (isFooter()) return kColumnFooterHeight;
    return edge == Edge::Top ? bandHeight(edge, strip, idle) : bandHeight(edge);
}

std::string BandModel::name() const {
    if (isFooter()) return std::string(columnName(footer)) + " footer";
    return edge == Edge::Top ? "top band" : "bottom bar";
}

std::string BandModel::placedText(const BandStyle& style) const {
    const char* comma = !controls.empty() && !seekbar.empty() ? ", " : "";
    return "band: " + name() + " (" + controls + comma + seekbar + "), " + bandStyleText(style) + " surface";
}

std::string BandModel::surfaceText(const BandStyle& style) const {
    return "band: " + name() + " surface " + bandStyleText(style);
}

std::string BandModel::notchedText(const BandStyle& style, bool notched) const {
    return surfaceText(style) + (notched ? ", notched (two glass views merged)" : ", not notched");
}

std::optional<BandModel> bandOn(const ShellPlan& plan, Edge edge) {
    if (!hasBand(plan, edge)) return std::nullopt;
    BandModel band{.edge = edge};
    if (plan.controls && plan.controlsEdge == edge) band.controls = plan.controls->element;
    if (plan.seekbar && plan.seekbarEdge == edge) band.seekbar = plan.seekbar->element;
    return band;
}

BandChanges reconcileBands(const std::vector<BandModel>& there, const ShellPlan& plan) {
    BandChanges changes;
    bool kept[2] = {};
    const Edge edges[] = {Edge::Top, Edge::Bottom};
    for (std::size_t i = 0; i < there.size(); ++i) {
        if (bandOn(plan, there[i].edge).value_or(BandModel{}).holds(there[i])) {
            kept[there[i].edge == Edge::Top ? 0 : 1] = true;
        } else {
            changes.remove.push_back(i);
        }
    }
    for (int i = 0; i < 2; ++i) {
        if (kept[i]) continue;
        if (auto band = bandOn(plan, edges[i])) changes.create.push_back(std::move(*band));
    }
    return changes;
}

std::string bandStyleText(const BandStyle& style) {
    std::string text = surfaceName(style.surface);
    if (style.clear) text += ", clear";
    if (style.radius != kRadius) text += ", radius " + num::fixed(style.radius, 0);
    return text;
}

std::optional<IdleLabel> idleLabel(double width, double height, double textWidth, double textHeight, double pixel) {
    const double mid = width / 2, y = height / 2;
    if (mid < 136) return std::nullopt;
    const double start = std::floor(mid - (textWidth + 21) / 2);
    IdleLabel label{.symbol = {start, y - 7, 14, 14}, .textX = start + 21, .textY = std::floor(y - textHeight / 2)};
    label.lines = start > 130;
    if (label.lines) {
        label.line[0] = {100, std::floor(y), start - 112, pixel};
        label.line[1] = {2 * mid - start + 12, std::floor(y), start - 112, pixel};
    }
    return label;
}

JL_COMPONENT_END
