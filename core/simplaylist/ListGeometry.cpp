//
//  ListGeometry.cpp
//  foo_simplaylist_mac
//

#include "simplaylist/ListGeometry.h"

#include "simplaylist/GroupPadding.h"
#include "simplaylist/ListPaintRules.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(simplaylist)

namespace {
constexpr double kHeadingInset = 8;
constexpr double kCellInset = ui::kCellTextPadding;
constexpr int64_t kOverscanRows = 32;
// Headings and empty rows between the view's top and a track are never near this many.
constexpr int64_t kAnchorScanRows = 50;
}

RowMetrics rowMetrics(const SimPlaylistSettings &settings) {
    RowMetrics out;
    out.rowHeight = settings.rowHeight;
    out.albumInset = settings.displayStyle == kDisplayStyleList && settings.usesAlbumInset() ? 6 : 0;
    const bool captionBelow = settings.headerStyle == 3 && out.albumInset > 0;
    out.headerHeight = (captionBelow ? 0 : settings.headerHeight) + out.albumInset;
    out.headerStyle = settings.headerStyle;
    out.spacingRows = out.albumInset > 0 ? 0 : settings.albumPaddingRows();
    return out;
}

void setRowMetrics(LayoutModel &layout, const RowMetrics &metrics) {
    layout.rowHeight = metrics.rowHeight;
    layout.setAlbumInset(metrics.albumInset);
    layout.headerHeight = metrics.headerHeight;
    layout.setHeaderDisplayStyle(metrics.headerStyle);
}

double configuredArtSide(DisplayStyle style, int64_t headerStyle, double artSize, double rowHeight, int64_t displaySize, int64_t gridTile) {
    if (style == kDisplayStyleRows) return rowsArtSide(displaySize);
    if (style == kDisplayStyleGrid) return gridCoverSide(gridTile);
    return headerStyle == 2 ? inlineArtSize(artSize, rowHeight) : artSize;
}

Rect artBox(double x, double y, double side, double scale) {
    const double drawn = art::artDrawnPixels(side, scale) / (scale > 0 ? scale : 1);
    return {art::artOnWholePixels(x, scale), art::artOnWholePixels(y, scale), drawn, drawn};
}

// MARK: - Rows and columns

Size ListGeometry::contentSize(std::span<const double> columnWidths) const {
    double width = 0;
    for (const double w : columnWidths) width += w;
    return {width + m_.groupWidth + m_.gutter, layout_.totalContentHeight()};
}

Rect ListGeometry::rowBox(int64_t row) const {
    if (row < 0 || row >= layout_.rowCount()) return {};
    return {0, layout_.yOffsetForRow(row), m_.view.w, layout_.heightForRow(row)};
}

Rect ListGeometry::besideGroups(const Rect &row) const { return {m_.groupWidth, row.y, row.w - m_.groupWidth, row.h}; }

Rect ListGeometry::iconSlot(const Rect &row) const { return {m_.groupWidth, row.y, m_.gutter, row.h}; }

Rect ListGeometry::diagnosticBox(const Rect &row) const {
    return {m_.groupWidth + 4, row.y + 2, row.w - m_.groupWidth - 8, row.h - 4};
}

double ListGeometry::columnX(std::span<const double> widths, size_t column) const {
    double x = columnsLeft();
    for (size_t i = 0; i < column && i < widths.size(); i++) x += widths[i];
    return x;
}

int64_t ListGeometry::columnAt(std::span<const double> widths, double x) const {
    double left = columnsLeft();
    for (size_t i = 0; i < widths.size(); i++) {
        if (x >= left && x < left + widths[i]) return (int64_t)i;
        left += widths[i];
    }
    return -1;
}

Rect ListGeometry::cellBox(const Rect &row, double columnX, double columnWidth, double textHeight) {
    return {columnX + kCellInset, row.y + std::round((row.h - textHeight) / 2), columnWidth - 2 * kCellInset, textHeight};
}

// MARK: - What a draw covers

RowSpan ListGeometry::rowsIn(double top, double bottom) const {
    const int64_t count = layout_.rowCount(), last = layout_.rowAtY(bottom);
    return {std::max<int64_t>(layout_.rowAtY(top), 0), last < 0 || last >= count ? count - 1 : last};
}

RowSpan ListGeometry::withOverscan(RowSpan rows) const {
    return {std::max<int64_t>(0, rows.first - kOverscanRows), std::min(layout_.rowCount() - 1, rows.last + kOverscanRows)};
}

IndexRange ListGeometry::groupsBetween(double top, double bottom) const {
    const int64_t lastOfAll = layout_.rowCount() - 1;
    int64_t firstRow = layout_.rowAtY(top), lastRow = layout_.rowAtY(bottom);
    if (firstRow < 0) firstRow = top <= 0 ? 0 : lastOfAll;
    if (lastRow < 0) lastRow = lastOfAll;
    const int64_t first = layout_.groupIndexForRow(firstRow), last = layout_.groupIndexForRow(lastRow);
    if (first < 0 || last < first) return {};
    return {(size_t)first, (size_t)last + 1};
}

IndexRange ListGeometry::detectedGroupsOf(RowSpan rows) const {
    if (!hasGroupColumn()) return {};
    const int64_t first = layout_.groupIndexForRow(rows.first), last = layout_.groupIndexForRow(rows.last);
    if (first < 0 || last < first) return {};
    return layout_.detectedPartOf({(size_t)first, (size_t)last + 1});
}

bool ListGeometry::drawsRow(int64_t row, const Rect &dirty) const {
    if (dirty.right() > m_.groupWidth) return true;
    return layout_.headerDisplayStyle() == 1 && layout_.isRowGroupHeader(row);
}

std::vector<Rect> ListGeometry::groupColumnFills(RowSpan rows, const Rect &visible, const Rect &dirty) const {
    std::vector<Rect> out;
    if (layout_.groupStarts().empty()) return out;
    const auto add = [&](const Rect &column) {
        if (intersects(column, dirty)) out.push_back(intersection(column, dirty));
    };
    if (layout_.headerDisplayStyle() != 1) {
        add({0, visible.y, m_.groupWidth, visible.h});
        return out;
    }
    const int64_t count = (int64_t)layout_.groupStarts().size();
    const int64_t last = layout_.groupIndexForRow(rows.last);
    for (int64_t g = layout_.groupIndexForRow(rows.first); g <= last && g < count; g++) {
        const double top = layout_.yOffsetForRow(layout_.rowForGroupHeader(g));
        add({0, top + layout_.headerHeight, m_.groupWidth, layout_.pixelHeightForGroup(g) - layout_.headerHeight});
    }
    return out;
}

// MARK: - Headings

double ListGeometry::headingLeft(int64_t group) const {
    if (layout_.headerDisplayStyle() == 1) return m_.groupWidth > 0 ? artPlace(group).art.x : kHeadingInset;
    return columnsLeft() + kHeadingInset;
}

Rect ListGeometry::headingRow(const Rect &headerRow) const {
    return {headerRow.x, headerRow.y + layout_.albumInset(), headerRow.w, headerRow.h - layout_.albumInset()};
}

std::optional<Rect> ListGeometry::divider(int64_t group, const Rect &headerRow) const {
    if (!(layout_.albumInset() > 0 || layout_.headerDisplayStyle() == 2) || m_.spacingRows != 0 || group <= 0) return {};
    const double left = headingLeft(group);
    if (headerRow.w <= left + kHeadingInset) return {};
    return Rect{left, headerRow.y, headerRow.w - left - kHeadingInset, lineThickness(m_.scale)};
}

Rect ListGeometry::captionBox(const ArtPlace &place) const {
    const double y = place.artBottom + 4, room = place.top + place.height - y - 2;
    if (room <= 0 || m_.groupWidth <= 8) return {};
    return {4, y, m_.groupWidth - 8, room};
}

// MARK: - Covers

double ListGeometry::albumGap(int64_t group) const {
    if (m_.spacingRows <= 0) return 0;
    const SharedList<int64_t> &padding = layout_.groupPaddingRows();
    const int64_t rows = group >= 0 && group < (int64_t)padding.size() ? padding[(size_t)group] : 0;
    return (double)std::min(m_.spacingRows, rows) * layout_.rowHeight;
}

ArtPlace ListGeometry::artPlace(int64_t group) const {
    const int64_t style = layout_.headerDisplayStyle();
    ArtPlace place;
    place.top = layout_.yOffsetForRow(layout_.rowForGroupHeader(group));
    place.height = layout_.pixelHeightForGroup(group) - albumGap(group) - layout_.albumInset();
    // Above and Aligned have the inset in the heading over the cover. Inline and Under begin beside the first row.
    const double above = style < 2 ? layout_.headerHeight : layout_.albumInset();
    const double inset = style == 2 ? kInlineArtInset : art::kArtColumnGap;
    const double side = std::max(std::min(m_.artSide, place.height - above - inset * 2), kMinArtSide);
    const double y = place.top + above + inset;
    place.artBottom = y + side;
    place.art = artBox(art::artColumnX(m_.groupWidth, side), y, side, m_.scale);
    return place;
}

Rect ListGeometry::washBand(int64_t group) const {
    const double groupTop = layout_.yOffsetForRow(layout_.rowForGroupHeader(group));
    const double bottom = groupTop + layout_.pixelHeightForGroup(group) - albumGap(group);
    double top = groupTop;
    // With the inset the washes meet. Else the space over a heading stays free.
    if (layout_.headerDisplayStyle() < 2 && layout_.albumInset() == 0) top += std::max(0.0, (layout_.headerHeight - layout_.rowHeight) / 2);
    return {0, top, m_.view.w, std::max(0.0, bottom - top)};
}

std::optional<ArtWanted> ListGeometry::artWanted(const Rect &visible) const {
    if (!hasGroupColumn() || layout_.rowCount() == 0) return ArtWanted{};
    if (visible.empty()) return {};
    return ArtWanted{layout_.detectedPartOf(groupsBetween(visible.y - visible.h, visible.bottom() + visible.h)),
                     layout_.detectedPartOf(groupsBetween(visible.y, visible.bottom()))};
}

Rect ListGeometry::artRedraw(const Rect &visible) const {
    if (m_.albumColors && hasGroupColumn()) return washRedraw(visible);
    const art::ArtMarkRect column =
        art::artColumnInView(m_.groupWidth, largestArt(), m_.scale, visible.x, visible.y, visible.w, visible.h);
    return {column.x, column.y, column.width, column.height};
}

art::ArtColumnOutside ListGeometry::artOutside(const Rect &visible) const {
    if (layout_.groupStarts().empty()) return {};
    if (m_.albumColors && m_.groupWidth > 0) return washOutside(visible);
    return art::artColumnOutsideView(m_.groupWidth, largestArt(), m_.scale, m_.view.h, visible.x, visible.y, visible.w, visible.h);
}

Rect ListGeometry::washRedraw(const Rect &visible) const {
    if (visible.empty()) return {};
    const double x = art::artPixelsDown(visible.x, m_.scale), y = art::artPixelsDown(visible.y, m_.scale);
    return {x, y, art::artPixelsUp(visible.right(), m_.scale) - x, art::artPixelsUp(visible.bottom(), m_.scale) - y};
}

art::ArtColumnOutside ListGeometry::washOutside(const Rect &visible) const {
    const Rect seen = visible.empty() ? Rect{} : visible;
    return art::outsideViewUpTo(m_.view.w, m_.scale, m_.view.h, seen.x, seen.y, seen.w, seen.h);
}

// MARK: - The drop mark

double ListGeometry::dropY(int64_t row) const {
    return row >= layout_.rowCount() ? layout_.totalContentHeight() : layout_.yOffsetForRow(row);
}

Rect ListGeometry::dropMark(int64_t row) const { return {m_.groupWidth, dropY(row) - 1, m_.view.w - m_.groupWidth, 3}; }

Rect ListGeometry::dropMarkArea(int64_t row) const {
    if (row < 0) return {};
    return {0, dropY(row) - 2, m_.view.w, 5};
}

// MARK: - The viewport

std::optional<ScrollAnchor> ListGeometry::anchorAt(double top) const {
    const int64_t count = layout_.rowCount(), first = std::max<int64_t>(layout_.rowAtY(top), 0);
    int64_t end = first + kAnchorScanRows;
    for (int64_t row = first; row < count && row < end; row++) {
        // Any number of notes can be there.
        if (layout_.noteIndexForRow(row) >= 0) {
            end++;
            continue;
        }
        const int64_t index = layout_.playlistIndexForRow(row);
        if (index >= 0) return ScrollAnchor{(size_t)index, top - layout_.yOffsetForRow(row)};
    }
    return {};
}

double clampedTop(double top, double contentHeight, double viewHeight) {
    return std::max(0.0, std::min(top, std::max(0.0, contentHeight - viewHeight)));
}

double centringTop(const Rect &item, double viewHeight) { return item.centre().y - viewHeight / 2; }

std::optional<double> nearestTop(const Rect &item, const Rect &visible) {
    if (item.empty()) return {};
    const bool above = item.y < visible.y, below = item.bottom() > visible.bottom();
    if (above == below) return {};  // in view, or taller than the view and all over it
    const double atTop = item.y, atBottom = item.bottom() - visible.h;
    return above ? std::max(atTop, atBottom) : std::min(atTop, atBottom);
}

std::optional<double> revealingTop(const Rect &item, const Rect &visible) {
    if (item.empty() || (item.y >= visible.y && item.bottom() <= visible.bottom())) return {};
    return centringTop(item, visible.h);
}

JL_COMPONENT_END
