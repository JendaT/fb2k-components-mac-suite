//
//  PanelAccess.h
//
//  What the probe of a running panel and the tests of a whole window reach beside its input: the panel's models, and what
//  its playlist's side sets. Nothing of the component itself uses it. Main thread, while the panel is open.
//

#pragma once

#include "OwnDrag.h"
#include "PanelControllerSides.h"

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

class PanelAccess {
public:
    explicit PanelAccess(PanelInput &input) : c(static_cast<PanelController &>(input)) {}

    // The rows
    const LayoutModel &rows() const { return c.m_rows; }
    SelectionModel &selection() const { return c.m_selection; }
    const std::vector<std::string> &headings() const { return c.m_headings; }
    uint64_t generation() const { return c.m_generation; }
    DisplayStyle style() const { return c.style(); }
    const GridLayout *grid() const { return c.grid(); }
    GridViewModel &gridModel() const { return c.m_grid; }
    ListMetrics metrics() const { return c.listMetrics(); }
    PaintState paintState() const { return c.paintState(); }
    double groupWidth() const { return c.m_groupWidth; }
    double gutter() const { return c.m_gutter; }
    int64_t playing() const { return c.m_playing; }
    int64_t echo() const { return c.m_echo; }
    const IndexSet &matches() const { return c.m_find.matches; }
    int64_t match() const { return c.m_find.current; }
    int64_t rowAt(Point at) const { return c.rowAt(at); }
    Rect rowBox(int64_t row) const { return c.rowBox(row); }
    const std::vector<ShownNote> &notes() const { return c.m_notes; }
    // Where a sticky note's paper is in the document, empty for another note and one that isn't shown.
    Rect paperOf(uint64_t id) const {
        const auto paper = c.papers().of(id);
        return paper ? paper->box : Rect{};
    }
    int64_t rowOfNote(uint64_t id) const { return c.rowOfNote(id); }
    std::optional<std::vector<std::string>> texts(int64_t index) const {
        const PanelController::Texts made = c.textsOf(index);
        return made ? std::optional(*made) : std::nullopt;
    }
    TextCellPlace textAt(const TextPlace &place) const { return c.m_list->textAt(place); }
    int64_t columnAt(Point at, int64_t index) const { return c.m_list->columnAt(at, index); }
    // List's texts of a track, which Rows and Grid don't show.
    std::optional<std::vector<std::string>> listTexts(int64_t index) const {
        const std::optional<size_t> playlist = c.textPlaylist();
        return playlist ? c.m_texts->list(*playlist, index, c.m_styled.queueStyle) : std::nullopt;
    }
    PanelController::Source source() const { return PanelController::Source(c, false); }
    int coverPixels() const { return c.coverPixels(); }
    void toggleGroup(int64_t group) const { c.m_grid.toggle(*c.m_gridHost, group); }

    // As the user would: the playlist hears of it.
    void deselectAll() const {
        c.m_selection.deselectAll();
        c.pushSelection();
        c.redraw();
    }

    // The place
    std::optional<ScrollAnchor> anchor() const { return c.capture(); }
    std::optional<double> offsetOf(size_t index) const { return c.offsetOf(index); }
    void apply(const ScrollAnchor &anchor) const { c.apply(anchor); }
    void center(size_t index) const { c.center(index); }
    void scrollTo(double top) const { c.scrollTo(top); }
    void reveal(int64_t row) const { c.reveal(c.rowBox(row)); }
    void revealNote(uint64_t id) const {
        if (const int64_t row = c.rowOfNote(id); row >= 0) reveal(row);
    }

    // Decorations and covers
    const DecorationCache<> &decorations() const { return c.m_decorationCache; }
    bool decorated() const { return c.m_decorations != nullptr; }
    art::PanelCovers *covers() const { return c.m_covers.get(); }

    // The parts
    SdkPlaylists &playlists() const { return *c.m_host; }
    PlaylistViewportSession &session() const { return *c.m_session; }
    PanelCommands &commands() const { return *c.m_commands; }
    PanelColumns &columns() const { return *c.m_columns; }
    const columns::Columns &shownColumns() const { return c.shownColumns(); }
    const columns::Columns &rowsColumns() const { return c.m_rowsColumns; }
    ColumnTexts &columnTexts() const { return *c.m_texts; }
    HeaderBarModel &header() const { return *c.m_header; }
    HeaderEvents &headerEvents() const { return *c.m_headerEvents; }
    LinkHost &list() const { return *c.m_list; }
    LinkSession &links() const { return c.m_links; }
    bool linksLive() const { return c.linksLive(); }
    void goTo(const BrowserLinks::Link &link) const { c.goToLink(link); }
    bool browserVisible() const { return c.browserVisible(); }
    TagEditSession &edit() const { return c.m_edit; }
    void closeTagEdit() const { c.endTagEdit(false); }
    const PanelHostParams &words() const { return c.m_params; }

    // Its look
    const SimPlaylistSettings &settings() const { return c.m_settings; }
    const SimPlaylistSettings &styled() const { return c.m_styled; }
    const KindPin &kind() const { return c.m_kind; }
    const StylePreview &preview() const { return c.m_preview; }
    // As the Display Style menu does it, opened over this track, -1 for none.
    void beginPreview(int64_t track) const {
        c.m_pinFrom = track >= 0 ? PanelController::PinFrom::Track : c.m_pinFrom;
        if (track >= 0) c.m_pinTrack = track;
        c.beginPreview();
    }
    void showPreview(int64_t choice) const { c.preview(choice); }
    void endPreview(std::optional<int64_t> commit) const {
        commit ? c.commitStyle(*commit) : c.revertPreview();
        c.m_pinFrom = PanelController::PinFrom::Selection;
        c.m_pinTrack = -1;
    }

    // Menus that nobody has opened
    PanelMenu trackMenu(int64_t track) const {
        const metadb_handle_ptr at = c.trackAt(track);
        if (!at.is_valid()) return {};
        metadb_handle_list tracks;
        tracks.add_item(at);
        return c.trackMenu(tracks, track);
    }
    PanelMenu columnMenu(int column) const { return c.columnMenu(column); }
    // Opened over this track, whose place a style chosen in it keeps.
    void showTrackMenu(int64_t track) const {
        const int64_t row = c.m_rows.rowForPlaylistIndex(track);
        if (row < 0) return;
        PanelMenu menu = trackMenu(track);
        if (menu.items.empty()) return;
        c.m_pinFrom = PanelController::PinFrom::Track;
        c.m_pinTrack = track;
        const Rect box = c.rowBox(row);
        c.m_view->showMenu(PanelPart::List, {box.x + box.w / 2 - c.m_offset.x, box.y + box.h / 2 - c.m_offset.y}, std::move(menu));
    }
    bool columnSorts(const columns::Column &column) const { return c.sortPatternOf(column).has_value(); }
    std::optional<std::string> sortPattern(const columns::Column &column) const { return c.sortPatternOf(column); }
    const std::optional<SortMark> &sortMark() const { return c.m_sortMark.mark(); }

    // A drag of these from the list, as the mouse begins it. None: nothing goes.
    std::optional<PanelDragContent> beginDrag(const IndexSet &indices) const {
        c.m_links.dragBegan(*c.m_list, c.m_edit);
        c.m_selection.dropHeldClick();
        if (indices.empty()) return std::nullopt;
        c.m_dragging = true;
        return c.takeForDrag(indices);
    }
    void endDrag() const { c.dragEnded(DropEffect::None); }

    // The band
    bool hasBand() const { return c.hasBand(); }
    RoleBandState band() const { return c.m_band; }
    const std::string &bandText() const { return c.m_bandText; }
    void showBand(RoleBandState state, std::string_view label) const { c.showBand(state, label, true); }
    void refreshBand() const { c.refreshBand(); }

    // Find
    bool finding() const { return c.m_find.open; }
    const find::PlaylistFind &find() const { return c.m_find.model; }

    // The status line
    const status::PillModel &pill() const { return c.m_pill; }
    bool statusListOpen() const { return c.m_listOpen; }

    // As the playlist's side sets it
    void setLayout(const DisplayLayout &layout) const { c.setLayout(layout, c.m_notes); }
    void setLayout(const DisplayLayout &layout, std::vector<ShownNote> notes) const { c.setLayout(layout, std::move(notes)); }
    void setNotes(std::vector<ShownNote> notes) const { c.setNotes(std::move(notes)); }
    void setDurations(const std::optional<SharedList<double>> &seconds) const { c.setDurations(seconds); }
    void setSelection(const IndexSet &selection) const { c.setSelection(selection); }
    void setFocus(int64_t track) const { c.setFocus(track); }
    void setPlaying(int64_t track) const { c.setPlaying(track); }
    void setEcho(int64_t track) const { c.setEcho(track); }

    // What the settings, the columns and the decorations set, with none of them stored
    // Its rows stay as they are: the playlist isn't read again.
    void takeSettings(const SimPlaylistSettings &next) const {
        c.m_settings = next;
        c.m_columns->setGroupHidden(!styleShowsGroupColumn(next.displayStyle));
        c.takeSettings(next);
        c.document();
    }
    void setGroupWidth(double width) const { c.m_columnsHost->showGroupColumn(width); }
    void setColumns(const columns::Columns &list) const {
        c.m_texts->setColumns(list);
        c.columnsReplaced(kDisplayStyleList, c.m_drawn, list);
    }
    void setRowsColumns(const columns::Columns &rows) const {
        c.m_texts->setRowsColumns(rows);
        c.columnsReplaced(kDisplayStyleRows, c.m_rowsColumns, rows);
    }
    // Nothing kept from before.
    void decorate(bool on) const {
        c.m_decorationCache = {};
        c.decorate(on);
        c.reload();
    }
    void setGutter(double width) const {
        c.m_gutter = width;
        c.reload();
    }
    void setMatches(const IndexSet &matches, int64_t current) const {
        c.m_find.matches = matches;
        c.m_find.current = current;
        c.redraw();
    }
    void forgetTexts() const { c.forgetTexts(); }
    void queueChanged() const { c.queueChanged(); }
    void reload() const { c.reload(); }
    int64_t dropRow() const { return c.m_dropRow; }
    int64_t dropRowAt(Point at) const { return c.dropRowAt(at); }
    std::string artCaption(int64_t row) const { return c.artCaption(row); }
    Size contentSize() const { return c.contentSize(); }
    void prepareCovers() const { c.prepareCovers(); }
    void markCoversOutside() const { c.markCoversOutside(); }
    bool redrawCovers() const { return c.redrawCovers(); }

    // No event of the host or of the settings reaches the panel any more.
    void detach() const;

    PanelController &panel() const { return c; }

private:
    PanelController &c;
};

inline void PanelAccess::detach() const {
    c.m_heard.clear();
    c.m_columns->stopListening();
    if (c.m_parts->callbacks) c.m_parts->callbacks->watch(&c, std::nullopt);
    if (c.m_parts->panels) c.m_parts->panels->remove(&c);
}

JL_COMPONENT_END
