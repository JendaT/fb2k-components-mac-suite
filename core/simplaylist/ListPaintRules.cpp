//
//  ListPaintRules.cpp
//  foo_simplaylist_mac
//

#include "simplaylist/ListPaintRules.h"

#include <algorithm>
#include <cmath>
#include <limits>

JL_COMPONENT_BEGIN(simplaylist)

using columns::Presentation;

CellFace cellFace(Presentation presentation) {
    switch (presentation) {
        case Presentation::Title: return CellFace::Title;
        case Presentation::Duration:
        case Presentation::Number:
        case Presentation::SampleRate: return CellFace::Digits;
        default: return CellFace::Row;
    }
}

Font faceFont(CellFace face, int64_t displaySize) {
    const double size = ui::rowFontSize(sizeVariant(displaySize));
    return face == CellFace::Digits ? digitFont(size) : textFont(size, face == CellFace::Title ? 500 : 400);
}

CellTone cellTone(Presentation presentation, bool selected, bool marked, bool accent) {
    if (marked) return CellTone::Text;
    if (accent && !selected) return CellTone::Accent;
    switch (presentation) {
        case Presentation::Credit:
        case Presentation::Duration: return CellTone::Supporting;
        case Presentation::Number:
        case Presentation::SampleRate:
        case Presentation::Metadata:
        case Presentation::MusicalKey: return CellTone::Metadata;
        default: return CellTone::Text;
    }
}

Ink cellInk(CellTone tone, bool selected) {
    if (tone == CellTone::Accent) return {Role::Accent, {}, 0};
    if (selected) return {Role::HighlightText, {}, 0};
    return tone == CellTone::Supporting ? kSupportingInk : tone == CellTone::Metadata ? kMetadataInk : Ink{};
}

Ink dimmedInk(bool selected) { return selected ? Ink{Role::HighlightText, 0.78, 0} : Ink{Role::SecondaryText, {}, 0}; }

Ink iconInk(uint32_t rgba, bool selected) { return {selected ? Role::HighlightText : Role::SecondaryText, {}, rgba}; }

Point iconPoint(double glyphWidth, double textHeight, const Rect &slot) {
    return {slot.x + std::round((slot.w - glyphWidth) / 2), slot.y + std::round((slot.h - textHeight) / 2)};
}

bool queueAccent(columns::Kind kind, int64_t queueStyle, bool hasText) {
    return queueStyle == 1 && kind == columns::Kind::QueuePosition && hasText;
}

Rect textBox(double textWidth, const Rect &cell, Align align) {
    const double width = std::min(std::ceil(textWidth), std::max(cell.w, 0.0));
    double x = cell.x;
    if (align == Align::Centre) x += (cell.w - width) / 2;
    if (align == Align::Right) x += cell.w - width;
    return {x, cell.y, width, cell.h};
}

std::vector<Rect> partBoxes(std::span<const std::optional<LinePart>> parts, const LineWidths &line, const Rect &cell, Align align) {
    std::vector<Rect> out(parts.size());
    if (cell.w <= 0) return out;
    double left = textBox(line.whole, cell, align).x;
    double seen = std::numeric_limits<double>::max();
    if (line.whole > cell.w) {
        // The cut line can be a little narrower than the cell, which places it by its alignment.
        if (line.cut) left = textBox(line.cut->width, cell, align).x;
        seen = line.cut ? left + line.cut->width - line.cut->ellipsis : left;
    }
    for (size_t i = 0; i < parts.size(); i++) {
        if (!parts[i]) continue;
        const double from = left + std::min(parts[i]->from, parts[i]->to), end = left + std::max(parts[i]->from, parts[i]->to);
        if (from >= seen) continue;
        const double to = end > seen ? cell.right() : std::min(end, cell.right());
        out[i] = {from, cell.y, to - from, cell.h};
    }
    return out;
}

double lineThickness(double scale) { return 1 / std::max(scale, 1.0); }

namespace {
constexpr double kHeadingEnd = 8, kRuleGap = 12;
}

Rect headingBox(Size text, const Rect &row, double left) {
    const double right = row.right() - kHeadingEnd;
    if (right <= left) return {};
    return {left, row.centre().y - text.h / 2, std::min(text.w, right - left), text.h};
}

std::optional<HeadingPlace> headingPlace(Size text, const Rect &row, double left, bool rule, double scale) {
    const double right = row.right() - kHeadingEnd;
    if (right <= left) return {};
    HeadingPlace place{headingBox(text, row, left), {}};
    place.text.w = right - left;
    const double start = left + text.w + kRuleGap;
    if (rule && start < right) place.rule = Rect{start, std::floor(row.centre().y), right - start, lineThickness(scale)};
    return place;
}

Rect captionTextBox(Size text, const Rect &lines) {
    Rect box = textBox(text.w, lines, Align::Centre);
    box.h = std::min(std::ceil(text.h), lines.h);
    return box;
}

bool selectionJoins(const LayoutModel &layout, int64_t row, int64_t index, int64_t delta, bool selected, bool withinGroup) {
    if (index + delta < 0 || !selected) return false;
    if (withinGroup) return layout.groupIndexForRow(row) == layout.groupIndexForRow(row + delta);
    return layout.playlistIndexForRow(row + delta) == index + delta;
}

std::optional<SelectionShape> selectionShape(const Rect &row, bool first, bool last, bool glass) {
    if (row.w <= 2) return {};
    SelectionShape shape;
    shape.box = shape.rounded = row.inset(1, 0);
    if (!first && !last) return shape;
    shape.radius = 4;
    if (!first) shape.rounded.y -= shape.radius;
    if (!first || !last) shape.rounded.h += shape.radius;
    if (first && glass) shape.shine = Rect{shape.box.x, shape.box.y, shape.box.w, 1};
    return shape;
}

Outline findOutline(const Rect &row) { return {row.inset(2, 1), 4, 2}; }

Outline findRing(const Rect &cover, bool current) {
    const double width = current ? 4 : 2;
    return {cover.inset(width / 2, width / 2), 0, width};
}

Outline focusRing(const Rect &row, bool selected) { return {row.inset(2, 1), 3, selected ? 1.0 : 2.0}; }

Ink focusInk(bool selected) { return selected ? Ink{Role::HighlightText, 0.55, 0} : Ink{Role::Highlight, {}, 0}; }

double coverRadius(double side) { return std::clamp(side * 0.045, 2.5, 7.0); }

CoverFinish coverFinish(const Rect &cover, double scale, bool sheen) {
    CoverFinish out;
    out.radius = coverRadius(cover.w);
    out.edgeWhite = sheen ? 1 : 0.5;
    out.edgeAlpha = sheen ? 0.27 : 0.22;
    out.edgeWidth = 2 * lineThickness(scale);
    if (sheen) out.sheenEnd = Point{cover.x + cover.w * 0.36, cover.y + cover.h * 0.26};
    return out;
}

Rect glowSquare(const Rect &cover) {
    const double side = 4.5 * cover.w;
    return {cover.centre().x - side / 2, cover.centre().y - side / 2, side, side};
}

std::vector<uint8_t> glowMask() {
    constexpr int side = kGlowMaskSide;
    std::vector<uint8_t> grey((size_t)side * side);
    for (int y = 0; y < side; y++) {
        for (int x = 0; x < side; x++) {
            const double d = std::hypot(x - side / 2 + 0.5, y - side / 2 + 0.5) / (side / 2);
            const double t = std::max(0.0, 1 - d);
            grey[(size_t)(y * side + x)] = (uint8_t)std::lround(255 * t * t * (3 - 2 * t));
        }
    }
    return grey;
}

double washFade(double bandHeight) { return std::min(160.0, bandHeight); }

Point centredText(Size text, const Rect &visible) {
    return {visible.centre().x - text.w / 2, visible.centre().y - text.h / 2};
}

std::string unmappedRowText(const LayoutModel &layout, int64_t row) {
    const int64_t group = layout.groupIndexForRow(row);
    const auto at = [&](const SharedList<int64_t> &list, int64_t i, int64_t otherwise) {
        return i >= 0 && i < (int64_t)list.size() ? list[(size_t)i] : otherwise;
    };
    const auto part = [](const char *name, int64_t value) { return name + std::to_string(value); };
    return part("BLANK r", row) + part(" g", group) + part(" rIG", row - layout.rowForGroupHeader(group)) +
           part(" gS", at(layout.groupStarts(), group, -1)) + part("-", at(layout.groupStarts(), group + 1, layout.itemCount)) +
           part(" sg", at(layout.subgroupCountPerGroup, group, 0)) + part(" pad", at(layout.groupPaddingRows(), group, 0)) +
           part(" tot", layout.rowCount());
}

std::string missingValuesText(int64_t index) { return "NIL VALUES idx" + std::to_string(index); }

JL_COMPONENT_END
