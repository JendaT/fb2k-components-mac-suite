//
//  PanelControllerMenus.cpp
//
//  The menus, the header's columns and sorting, and what is dragged, dropped, cut and pasted.
//

#include "PanelControllerSides.h"

#include "DragTracks.h"
#include "OwnDrag.h"
#include "SDKGuard.h"
#include "TrackImport.h"
#include "common/DragEntities.h"
#include "simplaylist/ColumnMenu.h"
#include "simplaylist/DragPlan.h"
#include "simplaylist/DropPlan.h"
#include "simplaylist/ListPaintRules.h"
#include "simplaylist/OpenPathMarks.h"
#include "simplaylist/PreferencesMenu.h"
#include "simplaylist/TrackMenu.h"
#include "simplaylist/fb2k/ColumnProviders.h"

JL_COMPONENT_BEGIN(simplaylist)

namespace {

constexpr int kBandPreferencesId = 1;
constexpr int kEntitiesVersion = 1;

std::string newDragId() {
    const GUID id = pfc::createGUID();
    return pfc::print_guid(id).get_ptr();
}

struct OwnReorder {
    PlaylistViewportSession &session;
    ~OwnReorder() { session.clearOwnReorder(); }
};

}  // namespace

// MARK: - The host's commands

bool PanelController::browserList() const {
    bool browser = false;
    runGuarded("Browser panel", [&] { browser = m_commands->showsBrowser(); });
    return browser;
}

bool PanelController::can(PanelCommand c) const {
    if (!open()) return false;
    switch (c) {
        case PanelCommand::FindNext:
        case PanelCommand::FindPrevious: return canStepFind();
        case PanelCommand::Remove:
        case PanelCommand::Cut: return shownPlaylist() && !m_selection.selected().empty() && !browserList();
        case PanelCommand::Copy: return shownPlaylist() && !m_selection.selected().empty();
        case PanelCommand::SelectAll: return shownPlaylist() && m_rows.itemCount > 0;
        case PanelCommand::Undo:
        case PanelCommand::Redo:
        case PanelCommand::Paste:
        case PanelCommand::Find: return shownPlaylist().has_value();
    }
    return false;
}

void PanelController::run(PanelCommand c) {
    if (!open()) return;
    switch (c) {
        case PanelCommand::SelectAll: selectAll(*m_list); break;
        case PanelCommand::Remove: removeSelection(); break;
        case PanelCommand::Undo: undo(); break;
        case PanelCommand::Redo: runGuarded("Undo/redo", [&] { m_commands->redoPanelPlaylist(); }); break;
        case PanelCommand::Cut:
            flush();   // before the copy, so that it has the tracks that go
            if (!can(PanelCommand::Cut)) break;
            [[fallthrough]];
        case PanelCommand::Copy:
            runGuarded("Copy", [&] {
                const std::optional<DragCapture> capture = m_commands->capture(m_selection.selected());
                if (!capture) return;
                PanelDragContent content = dragContent(m_selection.selected(), capture);
                content.movesFiles = false;
                m_view->setClipboard(std::move(content));
                if (c == PanelCommand::Cut) removeSelection();
            });
            break;
        case PanelCommand::Paste:
            if (std::unique_ptr<PanelDrop> held = m_view->clipboard()) {
                receive(*held, m_selection.focus >= 0 ? m_selection.focus + 1 : -1, true, false);
            }
            break;
        case PanelCommand::Find: openFind(); break;
        case PanelCommand::FindNext: stepFind(false); break;
        case PanelCommand::FindPrevious: stepFind(true); break;
    }
}

metadb_handle_ptr PanelController::trackAt(int64_t index) const {
    metadb_handle_ptr track;
    const std::optional<size_t> playlist = shownPlaylist();
    if (playlist && index >= 0) playlist_manager::get()->playlist_get_item_handle(track, *playlist, (t_size)index);
    return track;
}

metadb_handle_list PanelController::tracksAt(const IndexSet &indices) const {
    metadb_handle_list tracks;
    const std::optional<size_t> playlist = shownPlaylist();
    if (!playlist) return tracks;
    auto manager = playlist_manager::get();
    const int64_t count = (int64_t)manager->playlist_get_item_count(*playlist);
    tracks.prealloc(indices.count());
    for (const IndexSet::Range &range : indices.ranges()) {
        for (int64_t i = range.begin; i < range.end && i < count; i++) {
            metadb_handle_ptr track;
            if (manager->playlist_get_item_handle(track, *playlist, (t_size)i)) tracks.add_item(track);
        }
    }
    return tracks;
}

metadb_handle_list PanelController::selectedTracks() const { return open() ? tracksAt(m_selection.selected()) : metadb_handle_list(); }

GUID PanelController::selectionType() const { return contextmenu_item::caller_active_playlist_selection; }

void PanelController::removeSelection() {
    // An edit still waiting for its flush has moved the tracks: the flush brings the selection in line first.
    flush();
    m_commands->remove([panel = weak_from_this()] {
        const auto self = panel.lock();
        return self && self->open() ? self->m_selection.selected() : IndexSet();
    });
}

void PanelController::showSelectionInBrowser() {
    runGuarded("Show in Browser", [&] { m_commands->show(m_selection.selected()); });
}

std::optional<std::vector<MenuItem>> PanelController::styles() { return styleItems(); }

// MARK: - Menus

// A press ends the tag field as if the focus had left it, and takes the click that was still waiting.
void PanelController::leaveForInput() {
    const bool field = m_edit.open();
    leaveTagField();
    if (field && m_view->scene().inWindow) m_view->focus(PanelPart::List);
}

void PanelController::withStyleMenu(PanelMenu &menu, int submenu, std::function<void(int id)> chosen) {
    // Anything else under the pointer shows the panel as it is.
    menu.highlighted = m_alive.guard([this](int id) {
        const std::int64_t choice = styleChoiceOf(id).value_or(-1);
        SPL_MARK(style_menu, spl_probe::style_menu_highlight, (int32_t)choice);
        m_styleMenu->highlighted(choice);
    });
    menu.submenu = m_alive.guard([this, submenu](int id, bool opened) {
        if (id != submenu) return;
        if (opened) {
            SPL_MARK(style_menu, spl_probe::style_menu_open);
            m_styleMenu->menuOpened();
        } else {
            SPL_MARK(style_menu, spl_probe::style_menu_close);
            m_styleMenu->menuClosed();
        }
    });
    menu.chosen = m_alive.guard([this, chosen = std::move(chosen)](int id) {
        const auto self = shared_from_this();   // a dialog may run the event loop, and the panel goes
        if (id != 0) chosen(id);
        if (!open()) return;
        SPL_MARK(style_menu, spl_probe::style_menu_return);
        m_pinFrom = PinFrom::Selection;
        m_pinTrack = -1;
        m_styleMenu->menuReturned();
    });
}

void PanelController::showStyleMenu(PanelPart part, Point at) {
    m_pinFrom = PinFrom::Capture;
    m_pinTrack = -1;
    PanelMenu menu;
    menu.items = styleItems();
    withStyleMenu(menu, 0, [this](int id) { styleChosen(id); });
    m_view->showMenu(part, at, std::move(menu));
}

std::optional<Point> PanelController::focusPoint() const {
    const int64_t row = m_rows.rowForPlaylistIndex(m_selection.focus);
    if (row < 0) return std::nullopt;
    const Rect box = intersection(rowBox(row), visibleRect());
    if (box.empty()) return std::nullopt;
    return Point{box.x - m_offset.x + std::min(box.w, 24.0), box.y - m_offset.y + box.h / 2};
}

void PanelController::menuWanted(PanelPart part, std::optional<Point> at) {
    if (!open()) return;
    if (part == PanelPart::Header) {
        const Point point = at.value_or(Point{0, m_frames.header.h});
        showColumnMenu(at ? m_header->columnAt(point.x) : HeaderBarModel::kNoColumn, point);
        return;
    }
    if (part == PanelPart::Band) {
        PanelMenu menu;
        menu.items = {{.id = kBandPreferencesId, .title = kPreferencesMenuText}};
        menu.layoutItems = true;
        menu.chosen = m_alive.guard([this](int id) {
            if (id == kBandPreferencesId) ui_control::get()->show_preferences(m_target.role ? m_parts->behaviorPage : m_parts->mainPage);
        });
        m_view->showMenu(part, at.value_or(Point{0, m_frames.band.h}), std::move(menu));
        return;
    }
    if (part != PanelPart::List) return;

    leaveForInput();
    m_links.sawEvent(*m_list, m_edit, BrowserLinks::InputEvent::Press, 0);
    m_links.dropPressed(m_edit);
    int64_t clicked = -1;
    if (at) {
        const Point point = m_list->toDocument(*at);
        std::optional<int64_t> tile;
        if (style() == kDisplayStyleGrid) tile = m_grid.menuPress(*m_gridHost, point);
        if (const std::optional<uint64_t> note = tile ? std::nullopt : noteAt(point)) {
            if (*note != kNoNote) showNoteMenu(*note, *at);
            return;
        }
        if (tile) {
            clicked = *tile;
        } else {
            ListInput::menuPress(*m_list, point);
            clicked = indexAt(point);
        }
    } else {
        // From the keyboard it is about what is selected, or the focused track, where that is or as near as it shows.
        clicked = m_selection.focus;
        if (m_selection.selected().empty() && clicked >= 0) {
            m_selection.select(clicked, false);
            pushSelection();
            redraw();
        }
        if (const int64_t row = m_rows.rowForPlaylistIndex(clicked); row >= 0) reveal(rowBox(row));
    }
    const Point where = at ? *at : focusPoint().value_or(Point{0, 0});
    const metadb_handle_list tracks = selectedTracks();
    switch (rightClickMenu(m_settings.displayStyle, shownPlaylist().has_value(), tracks.get_count())) {
        case RightClickMenu::None: return;
        case RightClickMenu::DisplayStyle: showStyleMenu(part, where); return;
        case RightClickMenu::Tracks: break;
    }
    pinAt(m_list->toDocument(where));
    PanelMenu menu = trackMenu(tracks, clicked);
    if (!menu.items.empty()) m_view->showMenu(part, where, std::move(menu));
}

PanelMenu PanelController::trackMenu(metadb_handle_list_cref tracks, int64_t clicked) {
    PanelMenu menu;
    std::shared_ptr<NotePlace> place;
    runGuarded("Context menu build", [&] {
        std::optional<std::vector<MenuItem>> notes;
        place = notePlace(clicked, notes);
        menu.items = m_trackMenu->open(tracks, trackAt(clicked), std::move(notes));
    });
    if (menu.items.empty()) return menu;
    menu.host = HostMenu{tracks, selectionType(), (int)TrackCommand::HostCommands,
                         m_alive.guard([this](std::vector<MenuItem> &items) { m_trackMenu->hostCommandsMade(items); })};
    menu.keys = {{(int)TrackCommand::ShowInBrowser, {.key = Key::Return, .modifiers = ModAlt}}};
    withStyleMenu(menu, (int)TrackCommand::StyleMenu, [this, place](int id) {
        if (!m_trackMenu->choose(id) && !addNote(id, place)) styleChosen(id);
    });
    return menu;
}

void PanelController::showColumnMenu(int column, Point at) {
    m_pinFrom = PinFrom::Selection;
    m_pinTrack = -1;
    m_view->showMenu(PanelPart::Header, at, columnMenu(column));
}

PanelMenu PanelController::columnMenu(int column) {
    PanelMenu menu;
    menu.items = m_columns->menu(column, styleItems());
    menu.keys = {{kUndoSortId, {.key = Key::Character, .text = "z", .modifiers = ModPrimary}}};
    withStyleMenu(menu, kStyleSubmenuId, [this](int id) {
        if (!styleChosen(id)) m_columns->menuChosen(id);
    });
    return menu;
}

// MARK: - Columns

void PanelController::updateHeader() {
    HeaderState state;
    for (const columns::ColumnPtr &column : m_drawn) {
        state.columns.push_back({column->id(), column->name, column->shortHeading() ? column->shortHeading() : "", column->width, cellAlign(column->alignment)});
    }
    state.groupWidth = m_groupWidth;
    state.gutter = m_gutter;
    state.scroll = m_offset.x;
    if (const std::optional<size_t> locked = m_columns->locked()) state.locked = (int)*locked;
    if (const std::optional<SortMark> &mark = m_sortMark.mark()) {
        state.sortId = mark->columnId;
        state.sortDescending = mark->descending;
        metrics();   // the mark for the other direction may have another size
    }
    m_header->setState(std::move(state));
}

void PanelController::columnsShown() {
    forgetTexts();
    if (style() != kDisplayStyleRows) redraw();
    const std::optional<SortMark> &mark = m_sortMark.mark();
    if (!mark) return;
    for (const columns::ColumnPtr &column : m_columns->shown()) {
        if (HeaderColumn{column->id(), column->name}.sortKey() == mark->columnId) return;
    }
    if (m_sortMark.clear()) updateHeader();
}

void PanelController::ColumnsSide::showColumns() {
    c.columnsReplaced(kDisplayStyleList, c.m_drawn, c.m_columns->drawn());
    c.m_header->columnsReplaced();
    c.updateHeader();
}

void PanelController::ColumnsSide::rowsColumnsSet() {
    const std::optional<columns::Columns> &rows = c.m_columns->rows();
    c.m_texts->setRowsColumns(rows ? *rows : columns::defaultRowsColumns());
    c.columnsReplaced(kDisplayStyleRows, c.m_rowsColumns, rows ? *rows : columns::defaultRowsColumns());
}

// Other columns of the same texts, as after a move of one: the tag field goes where its cell went. Others end it.
void PanelController::columnsReplaced(DisplayStyle in, columns::Columns &shown, columns::Columns next) {
    const bool drawn = (in == kDisplayStyleRows) == (style() == kDisplayStyleRows);
    const columns::Columns before = std::exchange(shown, std::move(next));
    if (!drawn) return;
    const bool same = sameTexts(before, shown);
    if (!same) {
        forgetTexts();
        if (m_edit.open() || m_tagRequest) {
            endLinks();
            endTagEdit(false);
        }
    }
    if (m_linksOffered) m_links.layoutReloaded(*m_list);
    document();
    redraw();
}

std::optional<std::string> PanelController::sortPatternOf(const columns::Column &column) const {
    constexpr std::string_view kProvided = "sdk.";
    ColumnSortInput input;
    input.identifier = column.id();
    input.pattern = column.pattern();
    input.isQueuePosition = column.kind() == columns::Kind::QueuePosition;
    if (column.id().starts_with(kProvided)) {
        if (const auto provided = columns::providedSort(column.id(), runGuarded)) {
            input.providerSortScript = provided->script;
            input.providerPositionDependent = provided->positionDependent;
        }
    }
    return columnSortPattern(input);
}

std::vector<HeaderSortItem> PanelController::ColumnsSide::sortItems(const columns::ColumnPtr &column) {
    std::vector<HeaderSortItem> items;
    runGuarded("Header sort menu", [&] {
        items = headerSortItems(column->name, HeaderColumn{column->id(), column->name}.sortKey(), c.sortPatternOf(*column).has_value(),
                                c.m_commands->columnSortState(), c.m_sortMark.mark());
    });
    return items;
}

void PanelController::sortColumn(const columns::ColumnPtr &column, std::optional<bool> descending) {
    runGuarded("Header sort", [&] {
        const std::optional<std::string> pattern = sortPatternOf(*column);
        if (!pattern || m_commands->columnSortState() != ColumnSortState::Enabled) {
            m_view->beep();
            return;
        }
        leaveTagField();
        if (m_view->scene().inWindow && !m_view->listFocused()) m_view->focus(PanelPart::List);
        flush();
        const std::optional<PlaylistRef> ref = m_commands->gatedPlaylist();
        if (!ref) return;
        const std::string key = HeaderColumn{column->id(), column->name}.sortKey();
        const bool down = descending ? *descending : nextSortDirection(m_sortMark.mark(), key) == SortDirection::Descending;
        m_commands->sortByColumn(*pattern, down, m_alive.guard([this, ref = *ref] { m_session->expectOwnReorder(ref); }),
                                 m_alive.guard([this, ref = *ref, key, down](ColumnSortEnd end) { sortEnded(end, ref, key, down); }));
    });
}

void PanelController::sortEnded(ColumnSortEnd end, const PlaylistRef &ref, const std::string &key, bool descending) {
    if (!open()) return;
    runGuarded("Header sort", [&] {
        const OwnReorder ownReorder{*m_session};
        if (end == ColumnSortEnd::Refused || end == ColumnSortEnd::NoPattern) m_view->beep();
        if (end != ColumnSortEnd::Sorted && end != ColumnSortEnd::AlreadyInOrder) return;
        SPL_BEGIN(sort_flush);
        flush();
        SPL_END(sort_flush, end == ColumnSortEnd::Sorted ? 1 : 0);
        if (m_sortMark.set({ref, key, descending, end == ColumnSortEnd::Sorted}, m_session->current())) updateHeader();
    });
}

// The undo of a header's sort is a reorder of this panel's own, so the top track keeps its place as in the sort.
void PanelController::undo() {
    runGuarded("Undo/redo", [&] {
        const auto marked = [&] { return m_sortMark.mark() && m_sortMark.mark()->madeUndoPoint; };
        if (marked()) flush();
        if (!marked()) {
            m_commands->undoPanelPlaylist();
            return;
        }
        const OwnReorder ownReorder{*m_session};
        m_session->expectOwnReorder(m_sortMark.mark()->ref);
        m_commands->undoPanelPlaylist();
        flush();
        if (m_session->ownReorderExpected() && !closing() && m_session->openIfDifferent()) playlistOpened();
    });
}

HeaderPlan PanelController::headerPlan(Size size, const Rect &dirty) const {
    if (!open()) return {};
    return m_header->plan(size, m_view->scale(), dirty, m_view->measurer());
}

// MARK: - Drags

PanelDragContent PanelController::dragContent(const IndexSet &indices, const std::optional<DragCapture> &capture) const {
    PanelDragContent content;
    content.captured = capture.has_value();
    std::vector<DragTrack> tracks;
    if (capture) {
        content.tracks = handlesOf(*capture->tracks);
        content.positions = capture->indices;
        tracks = dragTracksOf(*capture->tracks);
    } else {
        for (const IndexSet::Range &range : indices.ranges()) {
            for (int64_t i = range.begin; i < range.end; i++) content.positions.push_back((size_t)i);
        }
    }
    if (const std::optional<PlaylistRef> &current = m_session->current()) content.playlist = current->toString();
    if (const std::optional<size_t> playlist = shownPlaylist()) content.playlistIndex = (std::int64_t)*playlist;
    content.positionsOfActive = m_commands->dragIndicesNameActivePlaylist();
    content.movesFiles = m_settings.dragToFinderMove;
    const std::string entities = writeJson(drag::entitiesJson(kEntitiesVersion, newDragId(), dragEntities(m_parts->component, "track", tracks, nullptr)));
    content.entities.assign(entities.begin(), entities.end());
    return content;
}

void PanelController::letGoOfDrag() { ownDrag() = {}; }

PanelDragContent PanelController::takeForDrag(const IndexSet &indices) {
    OwnDrag &own = ownDrag();
    own = {};
    runGuarded("Drag snapshot", [&] {
        own.fromBrowser = m_commands->showsBrowser();
        own.capture = m_commands->capture(indices);
    });
    return dragContent(indices, own.capture);
}

void PanelController::startDrag() {
    if (m_view->startDrag(takeForDrag(m_selection.selected()))) return;
    m_dragging = false;
    ownDrag() = {};
}

void PanelController::dragEnded(DropEffect) {
    ownDrag() = {};
    m_dragging = false;
    m_dropRow = -1;
    m_pressed.reset();
    m_selection.dropPress();
    if (!open()) return;
    // The focus ring would flash on the wrong track while the rows are made anew.
    m_focusRingHidden = true;
    redraw();
    m_focusRing = executor().after(Millis(100), [this] {
        m_focusRingHidden = false;
        redraw();
    });
}

// Whether a move from the drag that is on copies here: from another playlist, with either one giving up no track to a move.
bool PanelController::movesAreCopies() {
    const OwnDrag &own = ownDrag();
    if (own.capture->source == m_shownRef) return false;
    if (own.fromBrowser) return true;
    if (!m_takesCopies) m_takesCopies = browserList();
    return *m_takesCopies;
}

int64_t PanelController::dropRowAt(Point at) {
    const Point point = m_list->toDocument(at);
    if (style() == kDisplayStyleGrid) return m_grid.drag(*m_gridHost, point, m_view->scale(), m_dropRow >= 0);
    return m_rows.dropPositionNearY(point.y, 32);
}

void PanelController::dropMark(int64_t row) {
    if (row < 0) return;
    m_view->redraw(PanelPart::List, ListGeometry(m_rows, listMetrics()).dropMarkArea(row));
}

DropEffect PanelController::dragOver(PanelDrop &drop, Point at, bool copy) {
    if (!open()) return DropEffect::None;
    if (style() == kDisplayStyleGrid) {
        const Rect before = m_grid.caretArea();
        const int64_t row = dropRowAt(at);
        if (std::exchange(m_dropRow, row) != row || m_grid.caretArea() != before) {
            m_view->redraw(PanelPart::List, before);
            m_view->redraw(PanelPart::List, m_grid.caretArea());
        }
    } else if (const int64_t row = dropRowAt(at); row != m_dropRow) {
        dropMark(m_dropRow);
        m_dropRow = row;
        dropMark(row);
    }
    if (m_rows.itemCount == 0) return DropEffect::Copy;   // also one that has notes left
    if (drop.ours() && ownDrag().capture) return copy || movesAreCopies() ? DropEffect::Copy : DropEffect::Move;
    return drop.ours() || drop.hasEntities() || drop.hasTracks() || drop.hasFiles() ? DropEffect::Copy : DropEffect::None;
}

void PanelController::dragLeft() {
    m_takesCopies.reset();
    if (!open()) return;
    m_dropRow = -1;
    redraw();
}

bool PanelController::dropped(PanelDrop &drop, Point at, bool copy) {
    if (!open()) return false;
    leaveTagField();
    m_dropRow = dropRowAt(at);   // the rows may have changed since the drag's last move
    const bool taken = receive(drop, m_rows.insertionPlaylistIndexForDropRow(m_dropRow), copy, drop.ours() && ownDrag().capture);
    m_takesCopies.reset();
    if (!open()) return taken;
    m_dropRow = -1;
    redraw();
    return taken;
}

bool PanelController::receive(PanelDrop &drop, int64_t index, bool copy, bool captured) {
    const std::optional<DropPlan> plan = planDrop(drop, captured, captured && copy);
    if (!plan) {
        const metadb_handle_list tracks = drop.tracks();
        if (tracks.get_count() > 0) {
            insertTracks(tracks, index);
            return true;
        }
        // Read later, for the playlist and the place of now: by then the panel may show another one, or be gone.
        const std::optional<PlaylistRef> to = m_commands->gatedPlaylist();
        if (!to || !lockAllows(m_host->lockMask(*to), LockFilter::Add)) return false;
        const InsertionPoint at = index < 0 ? InsertionPoint() : InsertionPoint((size_t)index);
        return drop.resolveFiles([to = *to, at](metadb_handle_list found) { landTracks(to, at, found, true); });
    }
    for (const std::string &note : plan->notes) say(note);
    if (m_settings.debugRendering) {
        for (const std::string &note : plan->debugNotes) say(note);
    }
    // A move takes the tracks out last, so an exception anywhere leaves the source as it was.
    runGuarded("Playlist drop", [&] {
        switch (plan->kind) {
            case DropPlan::Kind::Capture: m_commands->receive(DragCapture(*ownDrag().capture), index, plan->move); break;
            case DropPlan::Kind::Paths: m_commands->insertPaths(plan->paths, index); break;
            case DropPlan::Kind::OrderedUrls:
            case DropPlan::Kind::Urls: m_commands->importURLs(plan->urls, index, plan->kind == DropPlan::Kind::OrderedUrls); break;
            case DropPlan::Kind::Locations: m_commands->insertLocations(plan->paths, plan->subsongs, index); break;
            case DropPlan::Kind::Nothing:
            case DropPlan::Kind::Refused: break;
        }
    });
    return plan->kind != DropPlan::Kind::Refused;
}

void PanelController::insertTracks(metadb_handle_list_cref tracks, int64_t index) {
    runGuarded("Playlist drop", [&] {
        DragCapture capture;
        capture.tracks = trackListOf(tracks);
        m_commands->receive(capture, index, false);
    });
}

JL_COMPONENT_END
