//
//  RowPaintPlan.cpp
//  foo_simplaylist_mac
//

#include "simplaylist/RowPaintPlan.h"

#include "simplaylist/NotePapers.h"
#include "simplaylist/TextPlaces.h"

#include <algorithm>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

class Planner {
public:
    Planner(const LayoutModel &layout, const GridLayout *grid, const SelectionModel &selection, const LinkSession &links,
            const columns::Columns &shown, const PaintState &state, PaintSource &source, const Rect &visible, const Rect &dirty)
        : layout_(layout), grid_(grid), selection_(selection), links_(links), shown_(shown), s_(state), source_(source),
          visible_(visible), dirty_(dirty), list_(layout, state.metrics) {}

    RowPaintPlan make() {
        plan_.style = s_.style;
        plan_.hoverPart = links_.hoverPart;
        if (layout_.rowCount() == 0) {
            plan_.noTracks = true;
        } else if (s_.style == kDisplayStyleRows) {
            rows();
        } else if (s_.style == kDisplayStyleGrid && grid_) {
            grid();
        } else {
            list();
        }
        return std::move(plan_);
    }

private:
    // MARK: List

    void list() {
        const RowSpan rows = list_.rowsIn(dirty_.y, dirty_.bottom());
        if (s_.decorations) {
            const RowSpan ahead = list_.withOverscan(rows);
            source_.prepareRows(ahead);
            // The badges under the covers, which no heading's row names.
            const IndexRange groups = list_.headingUnderCover() ? list_.detectedGroupsOf(ahead) : IndexRange{};
            if (groups.begin < groups.end) source_.prepareGroups(groups);
        }
        if (list_.hasGroupColumn()) {
            if (!s_.glass) plan_.columnFills = list_.groupColumnFills(rows, visible_, dirty_);
            const int64_t last = std::min(layout_.groupIndexForRow(rows.last), (int64_t)layout_.groupStarts().size() - 1);
            for (int64_t g = std::max<int64_t>(layout_.groupIndexForRow(rows.first), 0); g <= last; g++) {
                if (!layout_.isGroupDetected(g)) continue;
                const ArtPlace place = list_.artPlace(g);
                if (s_.metrics.albumColors) plan_.washes.push_back({g, startOf(g), list_.washBand(g), place.art});
                plan_.covers.push_back({g, startOf(g), place.art, coverHasSheen(s_.glassFinish, place.art.w),
                                        list_.headingUnderCover() ? list_.captionBox(place) : Rect{}, isHeadingHovered(g)});
            }
        }
        listFonts();
        for (int64_t row = rows.first; row <= rows.last; row++) {
            if (list_.drawsRow(row, dirty_)) listRow(row, list_.rowBox(row));
        }
        focusOnRow(rows, [&](int64_t row) { return list_.rowBox(row); });
        notesOver();
        if (s_.dropRow >= 0) plan_.dropMark = list_.dropMark(s_.dropRow);
    }

    void listFonts() {
        for (const CellFace face : {CellFace::Row, CellFace::Title, CellFace::Digits}) plan_.fonts.push_back(faceFont(face, s_.displaySize));
        lineHeight_ = source_.textHeight(plan_.fonts.front());
    }

    // Grid's tracks have these too.
    void listRow(int64_t row, const Rect &box) {
        if (layout_.isRowPaddingRow(row)) return;
        PaintRow out;
        out.row = row;
        out.box = box;
        out.content = list_.besideGroups(box);
        if (layout_.isRowGroupHeader(row)) {
            const int64_t group = layout_.groupIndexForRow(row);
            if (!layout_.isGroupDetected(group)) return;  // a blank band
            out.line = list_.divider(group, box);
            if (!list_.headingUnderCover()) {
                out.heading = heading(group, list_.headingRow(box), list_.headingLeft(group), list_.headingHasRule());
            }
        } else if (const std::optional<size_t> subgroup = layout_.subgroupAtRow(row)) {
            if (layout_.subgroupHeaders[*subgroup].empty()) return;
            out.heading = PaintHeading{.subgroup = (int64_t)*subgroup, .row = box, .left = list_.subgroupLeft(), .rule = true};
        } else {
            out.index = layout_.playlistIndexForRow(row);
            if (out.index < 0 && layout_.noteIndexForRow(row) >= 0) {
                if (!(out.note = note(row, box))) return;
            } else if (out.index < 0) {
                if (!s_.diagnostics) return;
                trouble(out, PaintRow::Trouble::Unmapped, unmappedRowText(layout_, row));
            } else {
                listTrack(out);
            }
        }
        plan_.rows.push_back(std::move(out));
    }

    void listTrack(PaintRow &out) {
        const RowDecorationLook look = fills(out);
        const RowMark mark = rowMark(out.index, s_.playing, s_.echo);
        if (!source_.hasTexts(out.index)) {
            if (s_.diagnostics) trouble(out, PaintRow::Trouble::NoTexts, missingValuesText(out.index));
        } else {
            const bool selected = isSelected(out.index);
            if (look.icon && s_.metrics.gutter > 0) {
                out.icon = PaintIcon{list_.iconSlot(out.box), (size_t)CellFace::Row, iconInk(look.iconRgba, selected), lineHeight_};
            }
            const int hovered = links_.hoveredPlace(out.index);
            double x = list_.columnsLeft();
            for (size_t i = 0; i < shown_.size(); x += shown_[i++]->width) {
                const columns::Column &column = *shown_[i];
                const RowMark before = i == 0 ? mark : RowMark::None;
                if (before == RowMark::None && !source_.hasText(out.index, (int)i)) continue;
                const bool accent = queueAccent(column.kind(), s_.queueStyle, true);
                PaintText text;
                text.place = (int)i;
                text.line = ListGeometry::cellBox(out.box, x, column.width, lineHeight_);
                text.font = (size_t)cellFace(column.presentation());
                text.align = cellAlign(column.alignment);
                text.ink = cellInk(cellTone(column.presentation(), selected, before != RowMark::None, accent), selected);
                if (s_.dimBrackets && !accent) text.brackets = dimmedInk(selected);
                text.mark = before;
                text.hovered = hovered == (int)i;
                out.texts.push_back(std::move(text));
            }
        }
    }

    // MARK: Rows

    void rows() {
        const RowsViewModel model = rowsModel(layout_, s_);
        const ListGeometry &list = model.list();
        const RowSpan rows = list.rowsIn(dirty_.y, dirty_.bottom());
        if (s_.decorations) source_.prepareRows(list.withOverscan(rows));
        if (s_.metrics.albumColors && model.grouped()) {
            const IndexRange groups = model.groupsOf(rows);
            for (size_t g = groups.begin; g < groups.end; g++) {
                if (const auto wash = model.wash((int64_t)g)) plan_.washes.push_back({(int64_t)g, startOf((int64_t)g), wash->band, wash->cover});
            }
        }

        const bool onlyCovers = model.onlyCovers(dirty_);
        for (const RowsFace face : {RowsFace::Title, RowsFace::Artist, RowsFace::Digits}) plan_.fonts.push_back(rowsFont(face, s_.displaySize));
        plan_.fonts.push_back(rowsIconFont(s_.displaySize));
        std::optional<RowsTracks> tracks;
        if (!onlyCovers) tracks.emplace(rowsTracks(model, shown_, s_, source_));
        const double headingHeight = source_.textHeight(albumFont(s_.displaySize));

        for (int64_t row = rows.first; row <= rows.last; row++) {
            PaintRow out;
            out.row = row;
            out.box = out.content = list.rowBox(row);
            const int64_t group = layout_.groupIndexForRow(row);
            if (layout_.isRowGroupHeader(row)) {
                if (!model.hasHeading(group)) continue;
                out.line = model.headingRule(out.box);
                out.heading = heading(group, model.headingLine(out.box, headingHeight), std::nullopt, false);
                plan_.rows.push_back(std::move(out));
                continue;
            }
            out.index = layout_.playlistIndexForRow(row);
            // Rows has no disc headings and no empty rows, so this is a note, right of the covers.
            if (out.index < 0) {
                if (!onlyCovers && (out.note = note(row, out.box))) plan_.rows.push_back(std::move(out));
                continue;
            }
            const RowDecorationLook look = fills(out);
            if (!onlyCovers) {
                out.line = model.albumRule(row, isSelected(out.index));
                if (source_.hasTexts(out.index)) rowsTexts(out, *tracks, look);
            }
            if (model.grouped() && layout_.isGroupDetected(group)) {
                plan_.covers.push_back({group, startOf(group), model.coverBox(out.box), false, {}});
            }
            plan_.rows.push_back(std::move(out));
        }
        focusOnRow(rows, [&](int64_t row) { return list.rowBox(row); });
        notesOver();
        if (s_.dropRow >= 0) plan_.dropMark = list_.dropMark(s_.dropRow);
    }

    void rowsTexts(PaintRow &out, const RowsTracks &tracks, const RowDecorationLook &look) {
        const bool selected = isSelected(out.index);
        const int hovered = links_.hoveredPlace(out.index);
        const auto has = [&](int place) { return source_.hasText(out.index, place); };
        const RowsTrack track = rowsTrack(tracks, s_, out.box, out.index, source_);
        if (look.icon && track.icon) out.icon = PaintIcon{*track.icon, 3, iconInk(look.iconRgba, selected), 0};
        const auto add = [&](int place, const Rect &line, RowsFace face, Align align, const Ink &ink) -> PaintText & {
            out.texts.push_back({.place = place, .line = line, .font = (size_t)face, .align = align, .ink = ink, .hovered = hovered == place});
            return out.texts.back();
        };
        for (const RowsTrack::Cell &cell : track.columns) {
            if (!has((int)cell.column)) continue;
            const RowsColumn &column = tracks.columns()[cell.column];
            add((int)cell.column, cell.line, column.face, column.align,
                column.accent && !selected ? cellInk(CellTone::Accent, false) : rowsInk(column.face, selected));
        }
        if (track.title.empty()) return;
        const RowMark mark = rowMark(out.index, s_.playing, s_.echo);
        if (mark != RowMark::None || has(BrowserLinks::kTitleLinePlace)) {
            PaintText &title = add(BrowserLinks::kTitleLinePlace, track.title, RowsFace::Title, Align::Left, rowsInk(RowsFace::Title, selected));
            title.mark = mark;
            if (s_.dimBrackets) title.brackets = dimmedInk(selected);
        }
        if (!track.artist.empty()) {
            add(BrowserLinks::kArtistLinePlace, track.artist, RowsFace::Artist, Align::Left, rowsInk(RowsFace::Artist, selected));
        }
    }

    // MARK: Grid

    void grid() {
        const auto box = [&](int64_t index) { return jlRect(grid_->itemRectOfIndex(index)); };
        listFonts();
        if (grid_->groupCount() == 0) {
            const ListGeometry list(layout_, {});
            const RowSpan rows = list.rowsIn(dirty_.y, dirty_.bottom());
            tracks(rows, list.withOverscan(rows), box);
            focusOnRow(rows, box);
        } else {
            albums(box);
        }
        if (s_.dropRow >= 0 && !s_.caret.empty()) plan_.dropMark = s_.caret;
    }

    template <class Box>
    void albums(const Box &box) {
        const GridDraw draw(*grid_, s_.metrics.scale, dirty_);
        const GridGroupRange ahead = draw.albumsAhead();
        if (s_.decorations && !ahead.empty()) source_.prepareGroups({(size_t)ahead.begin, (size_t)ahead.end});
        plan_.tiles = draw.tiles({.selected = selection_.selected(),
                                  .anyMatch = s_.anyMatch,
                                  .currentMatch = s_.currentMatch,
                                  .playing = s_.playing,
                                  .echo = s_.echo});
        plan_.tileSheen = gridCoverHasSheen(s_.glassFinish, gridCoverSide(s_.gridTile));
        plan_.block = draw.block();
        if (plan_.block) {
            const GridBlock &block = *plan_.block;
            plan_.blockFill = !s_.glass;
            if (s_.metrics.albumColors) plan_.blockWash = PaintWash{block.group, block.start, block.box, {}};
            if (block.heading) plan_.blockHeading = heading(block.group, *block.heading, gridHeadingLeft(s_.metrics.gutter), true);
            if (block.tracks.last >= block.tracks.first) tracks(block.tracks, block.ahead, box);
        }
        if (!showsFocus()) return;
        const GridDraw::Focus focus = draw.focus(selection_.focus, s_.focusOnTile);
        if (focus.row) ringRow(*focus.row);
        if (focus.tile) {
            plan_.focus = focus.tile;
            plan_.focusInk = focusInk(false);
        }
    }

    template <class Box>
    void tracks(RowSpan rows, RowSpan ahead, const Box &box) {
        if (s_.decorations) source_.prepareRows(ahead);
        for (int64_t index = rows.first; index <= rows.last; index++) listRow(index, box(index));
    }

    // MARK: All of them

    int64_t startOf(int64_t group) const { return layout_.groupStarts()[(size_t)group]; }
    bool isSelected(int64_t index) const { return selection_.selected().contains(index); }

    bool isHeadingHovered(int64_t group) const {
        return links_.hover.place == BrowserLinks::kHeaderPlace && links_.hover.index == startOf(group);
    }

    std::optional<PaintNote> note(int64_t row, const Rect &box) const {
        const int64_t number = layout_.noteIndexForRow(row);
        if (number < 0 || number >= (int64_t)s_.notes.size()) return {};
        const ShownNote &note = s_.notes[(size_t)number];
        return notePaint(note, box, noteLeft(layout_, s_), s_.displaySize, note.isSticky() ? stickyLine() : 0);
    }

    double stickyLine() const { return source_.textHeight(stickyNoteFont(s_.displaySize)); }

    void notesOver() {
        if (s_.notesOver.empty()) return;
        const double line = stickyLine();
        const NotePapers papers(layout_, s_, line);
        for (size_t i = 0; i < s_.notesOver.size(); i++) {
            const Rect paper = papers.over(i);
            if (paper.empty() || !intersects(paper.inset(-5, -5), dirty_)) continue;   // its shadow too
            if (auto note = stickyPaint(s_.notesOver[i], paper, true, s_.displaySize, line)) plan_.notesOver.push_back(std::move(*note));
        }
    }

    void trouble(PaintRow &row, PaintRow::Trouble what, std::string text) const {
        row.trouble = what;
        row.troubleText = std::move(text);
        row.troubleBox = list_.diagnosticBox(row.box);
    }

    PaintHeading heading(int64_t group, const Rect &row, std::optional<double> left, bool rule) const {
        return {.group = group,
                .hovered = isHeadingHovered(group),
                .row = row,
                .left = left,
                .rule = rule};
    }

    // What is under a track's texts, and the outline over them.
    RowDecorationLook fills(PaintRow &out) {
        const RowDecorationLook look = s_.decorations ? source_.decoration(out.index) : RowDecorationLook{};
        out.tint = look.tint;
        out.struck = look.struck;
        if (s_.anyMatch && s_.anyMatch({(size_t)out.index, (size_t)out.index + 1})) {
            const bool current = out.index == s_.currentMatch;
            out.match = findFill(current);
            if (current) out.current = findOutline(out.content);
        }
        const RowMark mark = rowMark(out.index, s_.playing, s_.echo);
        if (isSelected(out.index)) {
            // In Grid only the open album's tracks are next to each other.
            const auto joins = [&](int64_t delta) {
                const int64_t neighbour = out.index + delta;
                return selectionJoins(layout_, out.row, out.index, delta, neighbour >= 0 && isSelected(neighbour), s_.style == kDisplayStyleGrid);
            };
            out.selection = selectionShape(out.content, !joins(-1), !joins(1), s_.glassFinish);
        } else if (s_.shading && mark != RowMark::None) {
            out.playing = playingFill(mark == RowMark::Echo, s_.metrics.albumColors);
        }
        return look;
    }

    bool showsFocus() const { return s_.focused && !s_.dragging && s_.dropRow < 0; }

    // On the focused track's row, if the draw has it.
    template <class Box>
    void focusOnRow(RowSpan rows, const Box &box) {
        const int64_t focus = selection_.focus;
        if (!showsFocus() || focus < 0 || focus >= layout_.itemCount) return;
        const int64_t row = layout_.rowForPlaylistIndex(focus);
        if (row < 0 || row < rows.first || row > rows.last || layout_.playlistIndexForRow(row) != focus) return;
        ringRow(box(row));
    }
    void ringRow(const Rect &row) {
        const bool selected = isSelected(selection_.focus);
        plan_.focus = focusRing(list_.besideGroups(row), selected);
        plan_.focusInk = focusInk(selected);
    }

    const LayoutModel &layout_;
    const GridLayout *grid_;
    const SelectionModel &selection_;
    const LinkSession &links_;
    const columns::Columns &shown_;
    const PaintState &s_;
    PaintSource &source_;
    const Rect visible_, dirty_;
    const ListGeometry list_;
    double lineHeight_ = 0;  // of List's cells
    RowPaintPlan plan_;
};

}  // namespace

RowPaintPlan rowPaintPlan(const LayoutModel &layout, const GridLayout *grid, const SelectionModel &selection, const LinkSession &links,
                          const columns::Columns &shown, const PaintState &state, PaintSource &source, const Rect &visible,
                          const Rect &dirty) {
    return Planner(layout, grid, selection, links, shown, state, source, visible, dirty).make();
}

JL_COMPONENT_END
