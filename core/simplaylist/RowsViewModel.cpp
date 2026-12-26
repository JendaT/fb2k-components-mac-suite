//
//  RowsViewModel.cpp
//  foo_simplaylist_mac
//

#include "simplaylist/RowsViewModel.h"

#include "simplaylist/HeadingText.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(simplaylist)

namespace {
constexpr double kTextInset = 8;      // the texts' without a cover
constexpr double kCoverTextGap = 4;
constexpr double kLineGap = 1;        // between the title and the artist
constexpr double kRuleInset = 8;      // from the right edge

ListMetrics listMetrics(const RowsMetrics &m) {
    return {.view = m.view, .scale = m.scale, .artSide = rowsArtSide(m.displaySize), .albumColors = m.albumColors};
}
}

// MARK: - A track's texts

Font rowsFont(RowsFace face, int64_t displaySize) {
    if (face == RowsFace::Artist) return textFont(ui::rowFontSize(sizeVariant(displaySize)) - 1);
    return faceFont(face == RowsFace::Title ? CellFace::Title : CellFace::Digits, displaySize);
}

RowsFace rowsColumnFace(columns::Presentation presentation, columns::Alignment alignment) {
    return cellFace(presentation) == CellFace::Digits || alignment == columns::Alignment::Right ? RowsFace::Digits : RowsFace::Artist;
}

Ink rowsInk(RowsFace face, bool selected) {
    return cellInk(face == RowsFace::Title ? CellTone::Text : CellTone::Supporting, selected);
}

RowMark rowMark(int64_t index, int64_t playing, int64_t echo) {
    if (index < 0) return RowMark::None;
    return index == playing ? RowMark::Playing : index == echo ? RowMark::Echo : RowMark::None;
}

const char *markText(RowMark mark) {
    return mark == RowMark::Playing ? kPlayingMark : mark == RowMark::Echo ? kEchoMark : "";
}

RowsTracks::RowsTracks(double textLeft, double right, bool icons, const columns::Columns &shown, int64_t queueStyle,
                       const RowsLineHeights &heights)
    : textLeft_(textLeft), icons_(icons), sizedToText_(columns::rowsSizesToText(shown)), heights_(heights) {
    std::vector<double> widths;
    for (const columns::ColumnPtr &column : shown) {
        columns_.push_back({rowsColumnFace(column->presentation(), column->alignment), cellAlign(column->alignment),
                            queueAccent(column->kind(), queueStyle, true)});
        widths.push_back(column->width);
    }
    if (!sizedToText_) band_ = rows::columnsBand(textLeft, right, icons, widths);
}

rows::Band RowsTracks::band(const Rect &row, double durationWidth) const {
    return sizedToText_ ? rows::durationBand(row.right(), std::ceil(durationWidth)) : band_;
}

RowsTrack RowsTracks::place(const Rect &row, bool hasArtist, double durationWidth) const {
    const rows::Band band = this->band(row, durationWidth);
    const auto middle = [&](double height) { return row.y + std::round((row.h - height) / 2); };
    RowsTrack out;
    out.columns.reserve(band.slots.size());
    for (const rows::Slot &slot : band.slots) {
        const double height = heights_.of(columns_[slot.column].face);
        out.columns.push_back({slot.column, {slot.x, middle(height), slot.width, height}});
    }
    double right = band.textRight;
    if (icons_) {
        right = rows::iconSlotX(right);
        if (right >= textLeft_) out.icon = Rect{right, row.y, rows::kIconSlotWidth, row.h};
    }
    const double width = right - textLeft_;
    if (width <= 0) return out;
    const double top = middle(hasArtist ? heights_.title + kLineGap + heights_.artist : heights_.title);
    out.title = {textLeft_, top, width, heights_.title};
    if (hasArtist) out.artist = {textLeft_, top + heights_.title + kLineGap, width, heights_.artist};
    return out;
}

int64_t RowsTracks::columnAt(const Rect &row, double x, double durationWidth) const {
    for (const rows::Slot &slot : band(row, durationWidth).slots) {
        if (x >= slot.x && x < slot.x + slot.width) return (int64_t)slot.column;
    }
    return -1;
}

int64_t RowsTracks::columnsShown() const { return sizedToText_ ? 1 : (int64_t)band_.slots.size(); }

// MARK: - The view

RowsViewModel::RowsViewModel(const LayoutModel &layout, const RowsMetrics &metrics)
    : layout_(layout), m_(metrics), list_(layout, listMetrics(metrics)) {}

double RowsViewModel::textLeft() const { return grouped() ? coverColumn() + kCoverTextGap : kTextInset; }

Rect RowsViewModel::coverBox(const Rect &row) const {
    return artBox(art::kArtColumnGap, row.y + (row.h - artSide()) / 2, artSide(), m_.scale);
}

bool RowsViewModel::onlyCovers(const Rect &dirty) const {
    return grouped() && dirty.right() <= art::artColumnRightEdge(coverColumn(), artSide(), m_.scale);
}

std::optional<RowsViewModel::Wash> RowsViewModel::wash(int64_t group) const {
    if (!layout_.isGroupDetected(group)) return {};
    Wash out;
    out.band = {0, layout_.yOffsetForRow(layout_.rowForGroupHeader(group)), m_.view.w, layout_.pixelHeightForGroup(group)};
    const int64_t first = layout_.rowForPlaylistIndex(layout_.groupStarts()[(size_t)group]);
    if (first >= 0) out.cover = coverBox(list_.rowBox(first));
    return out;
}

IndexRange RowsViewModel::groupsOf(RowSpan rows) const {
    const int64_t first = layout_.groupIndexForRow(rows.first);
    const int64_t last = std::min(layout_.groupIndexForRow(rows.last), (int64_t)layout_.groupStarts().size() - 1);
    if (first < 0 || last < first) return {};
    return {(size_t)first, (size_t)last + 1};
}

bool RowsViewModel::hasHeading(int64_t group) const {
    return group >= 0 && group < (int64_t)layout_.groupStarts().size() && layout_.isGroupDetected(group) &&
           layout_.isRowGroupHeader(layout_.rowForGroupHeader(group));
}

Rect RowsViewModel::headingLine(const Rect &row, double textHeight) const {
    return {art::kArtColumnGap, row.y + std::round((row.h - textHeight) / 2), row.w - 2 * art::kArtColumnGap, textHeight};
}

std::optional<Rect> RowsViewModel::headingRule(const Rect &row) const {
    if (row.y <= 0) return {};
    return Rect{art::kArtColumnGap, row.y, row.w - 2 * art::kArtColumnGap, 1 / m_.scale};
}

std::optional<Rect> RowsViewModel::albumRule(int64_t row, bool selected) const {
    if (selected || !grouped() || layout_.headerDisplayStyle() != 3) return {};
    const Rect box = list_.rowBox(row);
    const double left = textLeft();
    if (box.w <= left + kRuleInset) return {};
    const int64_t group = layout_.groupIndexForRow(row);
    if (group <= 0 || !layout_.isGroupDetected(group) || layout_.groupStarts()[(size_t)group] != layout_.playlistIndexForRow(row)) return {};
    return Rect{left, box.y, box.w - left - kRuleInset, lineThickness(m_.scale)};
}

std::optional<ArtWanted> RowsViewModel::artWanted(const Rect &visible) const {
    if (!grouped() || layout_.rowCount() == 0) return ArtWanted{};
    if (visible.empty()) return {};
    return ArtWanted{layout_.detectedPartOf(list_.groupsBetween(visible.y - visible.h, visible.bottom() + visible.h)),
                     layout_.detectedPartOf(list_.groupsBetween(visible.y, visible.bottom()))};
}

Rect RowsViewModel::artRedraw(const Rect &visible) const {
    if (!grouped()) return {};
    if (m_.albumColors) return list_.washRedraw(visible);
    const art::ArtMarkRect column =
        art::artColumnInView(coverColumn(), artSide(), m_.scale, visible.x, visible.y, visible.w, visible.h);
    return {column.x, column.y, column.width, column.height};
}

art::ArtColumnOutside RowsViewModel::artOutside(const Rect &visible) const {
    if (!grouped()) return {};
    if (m_.albumColors) return list_.washOutside(visible);
    return art::artColumnOutsideView(coverColumn(), artSide(), m_.scale, m_.view.h, visible.x, visible.y, visible.w, visible.h);
}

std::vector<RowsViewModel::Cover> RowsViewModel::firstCovers(const Rect &visible) const {
    std::vector<Cover> out;
    if (!grouped() || layout_.rowCount() == 0 || visible.empty()) return out;
    const auto cover = [&](int64_t row) { return coverBox(list_.rowBox(row)); };
    const auto isNote = [&](int64_t row) { return layout_.noteIndexForRow(row) >= 0; };
    const int64_t top = std::max<int64_t>(layout_.rowAtY(visible.y), 0);
    // Under a note at the top is the same as under a cover.
    const double topCoverEnd = isNote(top) ? visible.y : cover(top).bottom();
    int64_t next = top + 1;
    while (isNote(next)) next++;
    const int64_t nextGroup =
        next < layout_.rowCount() && layout_.playlistIndexForRow(next) >= 0 ? layout_.groupIndexForRow(next) : -1;
    const IndexRange groups = layout_.detectedPartOf(list_.groupsBetween(visible.y, visible.bottom()));
    for (size_t g = groups.begin; g < groups.end && g < layout_.groupStarts().size(); g++) {
        const int64_t start = layout_.rowForPlaylistIndex(layout_.groupStarts()[g]);
        if (start < 0) continue;
        const int64_t first = rowsFirstCellRowInView(start, top, topCoverEnd, visible.y, nextGroup == (int64_t)g);
        const int64_t row = first == top + 1 && start <= top ? next : first;
        if (isNote(row)) continue;  // a note alone of this group is in view
        out.push_back({(int64_t)g, cover(row)});
    }
    return out;
}

JL_COMPONENT_END
