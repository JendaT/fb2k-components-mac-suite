//
//  TextPlaces.cpp
//  foo_simplaylist_mac
//

#include "simplaylist/TextPlaces.h"

#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

std::vector<double> widthsOf(const columns::Columns &shown) {
    std::vector<double> widths;
    widths.reserve(shown.size());
    for (const columns::ColumnPtr &column : shown) widths.push_back(column->width);
    return widths;
}

// The length's, where the columns go by its text.
double lengthWidth(const RowsTracks &tracks, const PaintState &state, int64_t index, PaintSource &source) {
    if (!tracks.sizedToText() || !source.hasText(index, 0)) return 0;
    return source.textWidth(index, 0, RowMark::None, rowsFont(RowsFace::Digits, state.displaySize));
}

}  // namespace

double noteLeft(const LayoutModel &layout, const PaintState &state) {
    if (state.style == kDisplayStyleRows) return rowsModel(layout, state).textLeft();
    return ListGeometry(layout, state.metrics).columnsLeft() + 4;
}

RowsViewModel rowsModel(const LayoutModel &layout, const PaintState &state) {
    return RowsViewModel(layout, {.displaySize = state.displaySize,
                                  .view = state.metrics.view,
                                  .scale = state.metrics.scale,
                                  .albumColors = state.metrics.albumColors});
}

RowsTracks rowsTracks(const RowsViewModel &model, const columns::Columns &shown, const PaintState &state, PaintSource &source) {
    const auto height = [&](RowsFace face) { return source.textHeight(rowsFont(face, state.displaySize)); };
    return RowsTracks(model.textLeft(), state.metrics.view.w, state.metrics.gutter > 0, shown, state.queueStyle,
                      RowsLineHeights{height(RowsFace::Title), height(RowsFace::Artist), height(RowsFace::Digits)});
}

RowsTrack rowsTrack(const RowsTracks &tracks, const PaintState &state, const Rect &row, int64_t index, PaintSource &source) {
    return tracks.place(row, source.hasText(index, BrowserLinks::kArtistLinePlace), lengthWidth(tracks, state, index, source));
}

// MARK: - A track's texts

int64_t TextPlaces::columnAt(Point at, int64_t index) const {
    if (s_.style == kDisplayStyleGrid) return -1;
    if (s_.style != kDisplayStyleRows) return ListGeometry(layout_, s_.metrics).columnAt(widthsOf(shown_), at.x);
    const int64_t row = layout_.rowForPlaylistIndex(index);
    if (row < 0 || !source_.hasTexts(index)) return -1;
    const RowsViewModel model = rowsModel(layout_, s_);
    const RowsTracks tracks = rowsTracks(model, shown_, s_, source_);
    return tracks.columnAt(model.list().rowBox(row), at.x, lengthWidth(tracks, s_, index, source_));
}

PlacedText TextPlaces::placed(const TextPlace &place) const {
    const int64_t row = layout_.rowForPlaylistIndex(place.index);
    if (row < 0 || s_.style == kDisplayStyleGrid) return {};
    const Rect box = ListGeometry(layout_, s_.metrics).rowBox(row);
    PlacedText out = s_.style == kDisplayStyleRows ? rowsText(place, box) : listText(place, box);
    if (out.cell.empty() || !source_.hasText(place.index, place.place)) return out;
    const bool marked = place.place == (s_.style == kDisplayStyleRows ? BrowserLinks::kTitleLinePlace : 0);
    if (marked) out.mark = rowMark(place.index, s_.playing, s_.echo);
    out.text = textBox(source_.textWidth(place.index, place.place, out.mark, out.font), out.cell, out.align);
    return out;
}

// With no texts yet it has its cell all the same.
PlacedText TextPlaces::listText(const TextPlace &place, const Rect &row) const {
    if (place.place < 0 || place.place >= (int)shown_.size()) return {};
    source_.hasTexts(place.index);
    const columns::Column &column = *shown_[(size_t)place.place];
    const ListGeometry geometry(layout_, s_.metrics);
    PlacedText out;
    out.cell = ListGeometry::cellBox(row, geometry.columnX(widthsOf(shown_), (size_t)place.place), column.width,
                                     source_.textHeight(faceFont(CellFace::Row, s_.displaySize)));
    out.align = cellAlign(column.alignment);
    out.font = faceFont(cellFace(column.presentation()), s_.displaySize);
    return out;
}

PlacedText TextPlaces::rowsText(const TextPlace &place, const Rect &row) const {
    if (!source_.hasTexts(place.index)) return {};
    const RowsTracks tracks = rowsTracks(rowsModel(layout_, s_), shown_, s_, source_);
    const RowsTrack track = rowsTrack(tracks, s_, row, place.index, source_);
    const auto line = [&](const Rect &cell, RowsFace face, Align align) {
        return PlacedText{.cell = cell, .align = align, .font = rowsFont(face, s_.displaySize)};
    };
    if (place.place == BrowserLinks::kTitleLinePlace) return line(track.title, RowsFace::Title, Align::Left);
    if (place.place == BrowserLinks::kArtistLinePlace) return line(track.artist, RowsFace::Artist, Align::Left);
    for (const RowsTrack::Cell &cell : track.columns) {
        if ((int)cell.column != place.place) continue;
        const RowsColumn &column = tracks.columns()[cell.column];
        return line(cell.line, column.face, column.align);
    }
    return {};
}

TextCellPlace TextPlaces::textAt(const TextPlace &place) const {
    const PlacedText at = placed(place);
    return {at.cell, at.text, at.align, at.cell.empty() ? std::string() : source_.text(place.index, place.place)};
}

// MARK: - A heading

Rect TextPlaces::headingBox(int64_t group) const {
    if (s_.style == kDisplayStyleGrid || !layout_.isGroupDetected(group) || group >= (int64_t)layout_.groupStarts().size()) return {};
    const int64_t row = layout_.rowForGroupHeader(group);
    if (s_.style == kDisplayStyleRows) {
        const RowsViewModel model = rowsModel(layout_, s_);
        if (!model.hasHeading(group)) return {};
        const Rect line = model.headingLine(model.list().rowBox(row), source_.textHeight(albumFont(s_.displaySize)));
        return textBox(source_.headingSize(group, {}).w, line, Align::Left);
    }
    const ListGeometry geometry(layout_, s_.metrics);
    if (geometry.headingUnderCover()) {
        const Rect lines = geometry.captionBox(geometry.artPlace(group));
        return lines.empty() ? Rect{} : captionTextBox(source_.headingSize(group, Size{lines.w, lines.h}), lines);
    }
    if (!layout_.isRowGroupHeader(row)) return {};
    return simplaylist::headingBox(source_.headingSize(group, {}), geometry.headingRow(geometry.rowBox(row)), geometry.headingLeft(group));
}

JL_COMPONENT_END
