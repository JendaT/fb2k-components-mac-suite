//
//  PanelControllerSides.h
//
//  The controller as its models see it: one small class for each interface, as several of them ask by the same names for
//  different things.
//

#pragma once

#include "simplaylist/fb2k/PanelController.h"
#include "simplaylist/fb2k/RowSources.h"

JL_COMPONENT_BEGIN(simplaylist)

class PanelController::HeaderSide final : public HeaderEvents {
public:
    explicit HeaderSide(PanelController &panel) : c(panel) {}
    void groupResized(double width) override { c.m_columns->groupResized(width); }
    void groupResizeEnded(double) override { c.m_columns->groupResizeEnded(); }
    void columnResized(int column, double width) override {
        c.m_columns->columnResized(column, width);
        c.updateHeader();
    }
    void columnResizeEnded(int) override { c.m_columns->columnResizeEnded(); }
    void columnMoved(int from, int before) override { c.m_columns->columnMoved(from, before); }
    void clicked(int column) override { c.m_columns->clicked(column); }
    void menuWanted(int column, Point at) override { c.showColumnMenu(column, at); }
    void redraw() override { c.m_view->redraw(PanelPart::Header); }
    void cursor(Cursor wanted) override {
        cursorSet = true;
        c.m_view->setCursor(PanelPart::Header, wanted);
    }
    void toolTip(std::string text) override {
        c.m_view->setToolTip(PanelPart::Header, std::move(text), {0, 0, c.m_frames.header.w, c.m_frames.header.h});
    }
    bool cursorSet = false;

private:
    PanelController &c;
};

class PanelController::ColumnsSide final : public PanelColumns::Host {
public:
    explicit ColumnsSide(PanelController &panel) : c(panel) {}
    void columnsSet() override { c.m_texts->setColumns(c.m_columns->shown()); }
    void columnsChanged() override { c.columnsShown(); }
    void rowsColumnsSet() override;
    std::vector<HeaderSortItem> sortItems(const columns::ColumnPtr &column) override;
    void sortBy(const columns::ColumnPtr &column, std::optional<bool> descending) override { c.sortColumn(column, descending); }
    void undoSort() override { c.undo(); }
    void editCustomColumns() override { ui_control::get()->show_preferences(c.m_parts->customColumnsPage); }
    void showColumns() override;
    void showGroupColumn(double width) override {
        c.m_groupWidth = width;
        c.updateHeader();
        c.document();
    }
    bool drawsRows() override { return c.style() == kDisplayStyleRows; }
    double visibleWidth() override { return c.visible().w; }
    double gutterWidth() override { return c.m_gutter; }
    double scale() override { return c.m_view->scale(); }
    double scrolledTo() override { return c.m_offset.x; }
    void scrollTo(double x) override { c.document({x, c.m_offset.y}); }
    void redrawList() override { c.reload(); }
    void redrawHeader() override {
        c.updateHeader();   // the widths may be others
        c.m_view->redraw(PanelPart::Header);
    }
    void documentMayHaveMoved() override { c.document(); }

private:
    PanelController &c;
};

class PanelController::CoverSide final : public art::CoverView {
public:
    explicit CoverSide(PanelController &panel) : c(panel) {}
    std::optional<PlaylistRef> onScreen() const override { return c.m_session->current(); }
    bool restorePending() const override { return c.m_session->restorePending(); }
    std::optional<size_t> playlist() const override { return c.shownPlaylist(); }
    std::optional<art::CoverTrack> track(size_t playlist, size_t index) const override {
        return coverTrackAt(playlist, index, *c.m_parts->closing);
    }
    int pixels() const override { return c.coverPixels(); }
    void prepare() override { c.prepareCoversIfOpen(); }
    void redraw() override { c.redraw(); }
    bool redrawCovers() override { return c.redrawCovers(); }
    void markOutsideView() override { c.markCoversOutside(); }

private:
    PanelController &c;
};

class PanelController::Answers final : public DecorationAnswers {
public:
    explicit Answers(DecorationCache<> &cache) : m_cache(cache) {}
    size_t entryCount() const override { return m_cache.entryCount(); }
    bool hasEntry(uintptr_t handle) const override { return m_cache.hasEntry(handle); }
    std::optional<uintptr_t> handle(int64_t index) const override { return m_cache.handle(index); }
    void bind(int64_t index, uintptr_t handle) override { m_cache.bind(index, handle); }
    void set(uintptr_t handle, const RowDecorationData &row) override { m_cache.set(handle, row); }
    bool isGroupResolved(int64_t group) const override { return m_cache.isGroupResolved(group); }
    void setGroup(int64_t group, const std::optional<GroupDecorationData> &decoration) override { m_cache.setGroup(group, decoration); }
    void clearBindings() override { m_cache.clearBindings(); }
    void clearGroups() override { m_cache.clearGroups(); }
    void invalidate(const uintptr_t *handles, size_t count) override { m_cache.invalidate(handles, count); }
    void invalidateAll() override { m_cache.invalidateAll(); }

private:
    DecorationCache<> &m_cache;
};

// What a plan is made from. The texts it gave stay as they are until the next one, whatever is let go of meanwhile.
class PanelController::Source final : public PaintSource {
public:
    // prepares: false for a question between two paints, which asks no provider for anything.
    Source(const PanelController &panel, bool prepares)
        : c(panel), m_rows(panel.style() == kDisplayStyleRows), m_prepares(prepares && panel.m_decorations) {}

    void prepareRows(RowSpan rows) override {
        if (m_prepares && rows.last >= rows.first) c.m_decorations->prepareRows(c.m_rows, {(size_t)rows.first, (size_t)rows.last + 1});
    }
    void prepareGroups(IndexRange groups) override {
        if (m_prepares) c.m_decorations->prepareGroups(c.m_rows, groups);
    }
    RowDecorationLook decoration(int64_t index) override;
    bool hasTexts(int64_t index) override { return of(index).texts != nullptr; }
    bool hasText(int64_t index, int place) override { return !shown(index, place).empty(); }
    double textWidth(int64_t index, int place, RowMark mark, const Font &font) override {
        return c.m_view->measurer().measure(markText(mark) + std::string(shown(index, place)), font).width;
    }
    double textHeight(const Font &font) override { return c.lineOf(font); }
    std::string text(int64_t index, int place) override { return std::string(shown(index, place)); }
    Size headingSize(int64_t group, const std::optional<Size> &room) override;

    std::string_view shown(int64_t index, int place);
    std::string_view glyph(int64_t index) const;

private:
    struct Track {
        Texts texts;
        std::string glyph;
    };
    Track &of(int64_t index);

    const PanelController &c;
    const bool m_rows, m_prepares;
    std::unordered_map<int64_t, Track> m_tracks;
};

template <class Host>
class PanelController::RowsSide : public Host {
public:
    explicit RowsSide(PanelController &panel) : c(panel) {}
    const LayoutModel &rows() const override { return c.m_rows; }
    PressedTrackPtr trackAt(int64_t index) const override { return c.m_commands->pressedTrackAt(index); }
    const SelectionModel &selection() const override { return c.m_selection; }
    void changeSelection(const std::function<void(SelectionModel &)> &change) override { change(c.m_selection); }
    void selectionChanged() override { c.pushSelection(); }
    void reveal(const Rect &item) override { c.reveal(item); }
    void redraw() override { c.redraw(); }
    void redraw(const Rect &area) override { c.m_view->redraw(PanelPart::List, area); }

protected:
    PanelController &c;
};

class PanelController::ListSide final : public RowsSide<LinkHost> {
public:
    using RowsSide<LinkHost>::RowsSide;
    DisplayStyle style() const override { return c.style(); }
    double groupColumn() const override { return c.m_groupWidth; }
    double visibleHeight() const override { return c.visible().h; }
    int64_t rowAt(Point at) const override { return c.rowAt(at); }
    Rect rowBox(int64_t row) const override { return c.rowBox(row); }
    void activate(int64_t index) override { c.activate(index); }
    void playPause() override { c.playPause(); }
    void queueSelected() override { c.m_commands->queue(c.m_selection.selected()); }
    void removeSelected() override { c.removeSelection(); }
    bool takesDelete(const KeyInput &key) override { return c.takesDelete(key); }
    bool showInBrowser(int64_t) override { return c.showInBrowser(); }
    bool showSource(int step) override {
        return c.m_commands->showsBrowser() && c.m_view->toSearch(step < 0 ? SearchMove::PreviousSource : SearchMove::NextSource);
    }
    bool upToField() override { return c.m_commands->showsBrowser() && c.m_view->toSearch(SearchMove::Field); }
    void resizeGroupColumn(double width) override { c.m_columns->groupScrolled(width); }

    Size documentSize() const override { return c.m_documentSize; }
    columns::Columns shownColumns() const override { return c.shownColumns(); }
    int64_t columnAt(Point at, int64_t index) const override;
    TextCellPlace textAt(const TextPlace &place) const override;
    void askForTag(const std::string &columnId, const std::string &pattern, int64_t index, uint64_t serial) override {
        c.askForTag(columnId, pattern, index, serial);
    }

    bool linksOffered() const override { return c.m_linksOffered; }
    bool showsBrowser() const override { return c.showsBrowser(); }
    TagEdit::LinkClick linkClick() const override { return static_cast<TagEdit::LinkClick>(c.m_settings.linkClick); }
    bool dragging() const override { return c.m_dragging; }
    uint64_t generation() const override { return c.m_generation; }
    // The links' place in the window is the visible part's here.
    Point toDocument(Point at) const override { return {at.x + c.m_offset.x, at.y + c.m_offset.y}; }
    bool isHitAt(Point at) const override { return c.m_view->isAt(at); }
    Point mouseNow(Point last) const override { return c.m_view->mouse().value_or(last); }
    std::vector<Rect> partsAt(const TextPlace &place, const std::string &value, const std::vector<text::Match> &parts) const override;
    bool isUnderNote(Point at) const override { return c.noteOverTrackAt(at) != nullptr; }
    Rect headingBox(int64_t group) const override;
    bool linksLive() override { return c.linksLive(); }
    std::string linkKey(BrowserLinks::LinkKind kind, int64_t index) override;
    std::vector<std::string> linkValues(BrowserLinks::LinkKind kind, int64_t index) override;
    BrowserLinks::LinkKind headingLink(IndexRange tracks) override { return c.headingLink(tracks); }
    void navigate(const BrowserLinks::Link &link) override { c.goToLink(link); }
    void showHand(bool hand) override {
        cursorSet = true;
        c.m_view->setCursor(PanelPart::List, hand ? Cursor::Hand : Cursor::Arrow);
    }
    void recheckNextTurn() override {
        c.hop([panel = &c] { panel->m_links.recheck(*panel->m_list, panel->m_edit); });
    }
    double doubleClickTime() const override { return c.m_view->doubleClickTime(); }
    void startTimer(double seconds) override;
    void stopTimer() override { c.m_linkTimer.reset(); }
    void watchInput(bool on) override { c.m_view->watchInput(on); }
    bool buttonsDown() override { return c.m_view->buttonsDown(); }
    bool inputQueued() override { return c.m_view->inputQueued(); }

    bool cursorSet = false;
};

class PanelController::GridSide final : public RowsSide<GridHost> {
public:
    using RowsSide<GridHost>::RowsSide;
    uint64_t generation() const override { return c.m_generation; }
    double width() const override { return c.visible().w; }
    GridMetrics metrics() const override {
        return gridMetrics(c.m_styled.gridTileSize, c.m_styled.rowHeight, gridCaptionLine(c.m_lineHeight));
    }
    std::optional<Viewport> viewport() const override { return Viewport{c.m_offset.y, c.visible().h}; }
    void takesPress() override { c.m_dragging = false; }
    void resizeDocument() override { c.document(); }
    void scrollTo(double top) override { c.scrollTo(top); }
};

JL_COMPONENT_END
