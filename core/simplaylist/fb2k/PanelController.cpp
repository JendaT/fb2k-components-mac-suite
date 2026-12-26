//
//  PanelController.cpp
//

#include "PanelControllerSides.h"

#include "SDKGuard.h"
#include "common/Log.h"
#include "simplaylist/OpenPathMarks.h"
#include "simplaylist/PlaylistDelta.h"
#include "simplaylist/RoleBandPlan.h"

#include <algorithm>
#include <chrono>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

constexpr double kGutter = 16;   // for a decoration's icon

// The window of a panel that is closed. A call that is under way as the panel closes, and whatever is let go of after it,
// may still ask.
struct NoText final : TextMeasurer {
    TextMetrics measure(std::string_view, const Font &) override { return {}; }
    TextSpan span(std::string_view, const Font &, std::size_t, std::size_t) override { return {}; }
    std::string truncated(std::string_view text, const Font &, double) override { return std::string(text); }
    double wrappedHeight(std::string_view, const Font &, double, int) override { return 0; }
};
struct NoWindow final : PanelView {
    NoText text;
    Size panelSize() const override { return {}; }
    Size listSize() const override { return {}; }
    double scale() const override { return 1; }
    double screenHeight() const override { return 0; }
    PanelScene scene() const override { return {}; }
    bool listFocused() const override { return false; }
    bool reducesTransparency() const override { return false; }
    TextMeasurer &measurer() override { return text; }
    Size sortMark(bool) const override { return {}; }
    double findBarHeight() const override { return 0; }
    double overlayBars() const override { return 0; }
    bool scrollHeld() const override { return false; }
    void endScrollHold() override {}
    std::optional<Point> mouse() const override { return std::nullopt; }
    bool isAt(Point) const override { return false; }
    double doubleClickTime() const override { return 0; }
    bool buttonsDown() const override { return false; }
    bool inputQueued() const override { return false; }
    void watchInput(bool) override {}
    void place(const PanelFrames &) override {}
    void placePill(std::optional<Rect>) override {}
    void setDocument(Size, Point) override {}
    void redraw(PanelPart) override {}
    void redraw(PanelPart, const Rect &) override {}
    void showAtOnce(const std::function<void()> &change) override { change(); }
    void drawNow() override {}
    void lookChanged() override {}
    void focus(PanelPart) override {}
    void setCursor(PanelPart, Cursor) override {}
    void setToolTip(PanelPart, std::string, const Rect &) override {}
    bool openTagField(const TagFieldSpec &) override { return false; }
    void moveTagField(const Rect &) override {}
    std::string tagFieldText() const override { return {}; }
    void closeTagField(bool) override {}
    void showMenu(PanelPart, Point, PanelMenu) override {}
    bool startDrag(PanelDragContent) override { return false; }
    void setClipboard(PanelDragContent) override {}
    std::unique_ptr<PanelDrop> clipboard() override { return nullptr; }
    void askText(TextPrompt, std::function<void(std::optional<std::string>)>) override {}
    void showStatusList(std::vector<status::ListRow>) override {}
    void commandsChanged() override {}
    void configurationChanged() override {}
    void landed() override {}
    void beep() override {}
    bool toSearch(SearchMove) override { return false; }
    bool searchReachable(bool) const override { return false; }
    bool navigate(const BrowserLinks::Navigation &, bool) override { return false; }
};
PanelView &noWindow() {
    static NoWindow &none = *new NoWindow();   // never destroyed: a panel may be let go of at exit
    return none;
}

}  // namespace

std::shared_ptr<PanelInput> makePanelController(PanelView &view, std::shared_ptr<const PanelParts> parts, const HostParameters &words) {
    return std::make_shared<PanelController>(view, std::move(parts), words);
}

PanelController::PanelController(PanelView &view, std::shared_ptr<const PanelParts> parts, const HostParameters &words)
    : m_view(&view), m_window(&view), m_parts(std::move(parts)), m_words(words), m_input(m_parts->keys) {}

PanelController::~PanelController() = default;

// MARK: - Life

void PanelController::configure(const HostParameters &words) {
    if (words == m_words) return;
    m_words = words;
    if (!open() || m_stopped) return;
    // The words decide what the panel is made of, so it is made anew, in the same window.
    const status::PanelId drawn = m_drawOrder;
    leaveWindow();
    Find find = std::exchange(m_find, {});
    if (find.cancel) find.cancel->store(true);
    find.cancel.reset();
    find.rebuild.reset();
    end();
    m_find = std::move(find);   // with its bar and what is typed there; the first opening looks in the playlist anew
    begin();
    m_drawOrder = drawn;
    m_view->configurationChanged();
    m_view->lookChanged();
    statusPanelsChanged();
}

// What is open in the window goes, and what is typed or half done is kept, while the window can still be asked.
void PanelController::leaveWindow() {
    runGuarded("Panel configured", [&] {
        leaveTagField();
        saveLeftTag();
    });
    runGuarded("Panel configured", [&] {
        m_pill.hide();   // and its list with it
        placePill();
    });
    runGuarded("Panel configured", [&] { m_header->cancel(); });   // which stores a width that is being dragged
    runGuarded("Panel configured", [&] { m_session->persistForQuit(); });
}

void PanelController::opened() {
    if (m_life == Life::New) begin();
}

void PanelController::decorate(bool on) {
    m_gutter = on ? kGutter : 0;
    m_decorations = !on ? nullptr : std::make_unique<PanelDecorations>(PanelDecorations::Host{
        *m_decorators, [this] { return shownPlaylist(); }, [this](int64_t group) { return headingTitle(group); }});
}

void PanelController::closed() {
    if (open()) end();
}

void PanelController::begin() {
    m_life = Life::Open;
    m_view = m_window;
    m_params = parsePanelHostParams(m_words);
    // Of the panel that was here before, if there was one: first who asks, then who is asked.
    m_source.reset();
    m_covers.reset();
    m_columns.reset();
    m_decorations.reset();
    m_decorators.reset();
    m_trackMenu.reset();
    m_styleMenu.reset();
    m_holder.reset();
    m_knob.reset();
    m_commands.reset();
    m_session.reset();
    m_gutter = 0;
    m_shownRef.reset();
    m_textCache.clear();
    m_documentSize = {-1, -1};
    m_offset = {};
    m_sortMark.clear();

    m_host = m_parts->host();
    m_layouts = std::make_unique<ProfileLayoutStore>(*m_parts->layouts);
    m_detector = std::make_unique<LayoutDetection>(LayoutDetection::Host{
        executor(), *m_parts->closing, *m_parts->activity, m_parts->buildClock, [this] { flush(); },
        m_parts->beforeRead ? m_parts->beforeRead : [](const Cancelled &) {}});
    m_list = std::make_unique<ListSide>(*this);
    m_gridHost = std::make_unique<GridSide>(*this);
    m_session = std::make_unique<PlaylistViewportSession>(*m_host, m_anchors, *m_layouts, *m_detector, static_cast<ViewportProbe &>(*this), m_side, m_side);

    m_target = panelTarget(m_params, *m_host, [this, host = m_host](PanelRole role) -> std::optional<PlaylistRef> {
        const std::optional<size_t> index = m_parts->browsing ? m_parts->browsing->find(role) : std::nullopt;
        return index ? host->refAt(*index) : std::nullopt;
    });
    if (m_target.target) m_session->setTarget(m_target.target.get());
    if (!m_target.note.empty()) say(m_target.note);

    PanelCommands::PlaylistSource target;
    if (m_target.target) target = [this] { return m_session->target(); };
    m_commands = std::make_shared<PanelCommands>(PanelCommands::Setup{
        m_host, [this] { return m_session->current(); }, std::move(target), [this](Task task) { executor().postMain(std::move(task)); },
        [this](const std::string &line) { say(line); }});
    m_side.start({*this, *m_session, *m_commands, m_settings, executor()});
    m_holder = std::make_unique<PanelSelection>(PanelSelection::Host{
        !m_session->followsActive(), [this] { return open() && m_view->listFocused(); },
        [this]() -> std::optional<size_t> {
            const std::optional<PlaylistRef> &current = m_session->current();
            if (!current || m_session->target() != current) return std::nullopt;
            const size_t index = m_host->indexOf(*current);
            return index == SIZE_MAX ? std::nullopt : std::optional(index);
        }});
    m_knob = std::make_unique<KnobWatch>(KnobWatch::Host{
        executor(), [this] { return m_session->knobWaiting(); }, [this] { return m_view->scrollHeld(); },
        [this] {
            m_view->endScrollHold();
            m_session->knobMayHaveBeenReleased();
        }});
    m_trackMenu = std::make_unique<PanelTrackMenu>(PanelTrackMenu::Host{static_cast<TrackMenuPort &>(*this), *m_session, *m_commands, executor()});
    m_styleMenu = std::make_unique<StyleMenuPreview>(static_cast<StyleMenuPreview::Panel &>(*this), [this](Millis delay, Task task) { return executor().after(delay, std::move(task)); });

    m_answers = std::make_unique<Answers>(m_decorationCache);
    m_decorators = RowDecorators::make({executor(), *m_parts->closing, *m_answers, [this] {
        m_decorations->prepareAgain();
        redraw();
    }});
    decorate(m_decorators != nullptr);

    m_kind = kindPinFor(kindShown());
    m_settings = withLayoutStyle(read(), m_kind.style);
    m_styled = styledViewSettings(m_settings);
    m_laid = m_view->listSize();
    m_headerEvents = std::make_unique<HeaderSide>(*this);
    m_header = std::make_unique<HeaderBarModel>(HeaderMetrics{}, *m_headerEvents);
    m_texts = std::make_unique<ColumnTexts>([this] { return textPlaylist(); }, [this](size_t playlist) {
        const std::optional<PlaylistRef> ref = m_host->refAt(playlist);
        return ref ? m_host->roleOf(*ref) : PlaylistRole::None;
    });
    m_columnsHost = std::make_unique<ColumnsSide>(*this);
    m_columns = std::make_unique<PanelColumns>(
        *m_columnsHost,
        PanelColumns::Parts{*m_parts->columns, store(), *m_parts->notices, executor(), *m_parts->closing, runGuarded, this},
        m_params.shell);
    if (m_parts->covers) {
        m_coverView = std::make_unique<CoverSide>(*this);
        m_covers = std::make_unique<art::PanelCovers>(
            art::PanelCovers::Host{*m_coverView, *m_parts->covers, executor(), *m_parts->services.clock, *m_parts->closing});
    }

    m_columns->load();
    metrics();
    placeParts();
    takeListSize();
    m_columns->setGroupHidden(!styleShowsGroupColumn(m_settings.displayStyle));
    m_columns->attach();
    loadRowsIfShown();
    takeSettings(m_settings);
    observe();
    if (m_parts->panels) m_parts->panels->add(shared_from_this());
    const PanelScene scene = m_view->scene();
    m_inPlace = scene.inPlace();
    m_inWindow = scene.window;
    m_windowActive = scene.windowActive;

    m_session->open();
    if (m_target.role) scheduleRoleEnsure();
    m_holder->follow(SelectionMoment::Loaded);
    m_columns->refit();
    refreshBand();
    placePill();
}

void PanelController::observe() {
    const auto hear = [this](Notice::Kind kind, std::function<void(const Notice &)> then) {
        m_heard.push_back(m_parts->notices->observe(kind, std::move(then)));
    };
    const auto settings = [this](const Notice &) { settingsChanged(); };
    hear(Notice::Kind::Settings, settings);
    hear(Notice::Kind::Redraw, settings);
    hear(Notice::Kind::Browsing, [this](const Notice &) { browsingChanged(); });
    hear(Notice::Kind::Art, [this](const Notice &notice) {
        if (m_covers) m_covers->answered(notice.cover.empty() ? std::nullopt : std::optional(notice.cover));
    });
}

void PanelController::firstDrawn() {
    if (!open() || m_drawOrder != status::kNoPanel) return;
    if (m_parts->panels) m_drawOrder = m_parts->panels->nextDrawOrder();
    if (!m_parts->status || !m_parts->status->wantsFirstDraw()) return;
    hop([this] { m_parts->status->panelDrew(m_parts->panels && m_parts->panels->holds(this)); });
}

void PanelController::saveState() {
    if (!m_session) return;
    m_columns->storeGroupGestureForQuit();
    m_session->persistForQuit();
}

void PanelController::stopState() {
    m_stopped = true;
    if (!open()) return;
    m_session->releaseForQuit();
    m_knob->stop();
    m_selection.dropPress();
    m_selection.setAnchor(-1);   // it holds its track too
    m_grid.letGoOfTracks();
    endLinks();
    endTagEdit(false);
    releaseTags();
    letGoOfDrag();
    if (m_find.cancel) m_find.cancel->store(true);
    m_commands->cancelColumnSort();
}

void PanelController::quitting() { m_quit.saveAndStop(); }

// What it is made of stays until the panel goes or is made anew: a call of one of them may be under way.
void PanelController::end() {
    m_life = Life::Closed;
    m_view = &noWindow();

    m_heard.clear();
    m_alive.renew();
    m_side.stop();
    m_holder->leave();
    m_columns->stopListening();
    if (m_parts->callbacks) m_parts->callbacks->watch(this, std::nullopt);
    if (std::exchange(m_listOpen, false) && m_parts->status) m_parts->status->pillDidClose();
    panelWentAway();
    if (m_parts->panels) m_parts->panels->remove(this);
    statusPanelsChanged();

    endLinks();
    m_links = {};
    m_edit = {};
    m_leftTag.reset();
    releaseTags();
    m_away++;
    if (m_find.cancel) m_find.cancel->store(true);
    m_find = {};
    m_knob->stop();
    m_linkTimer.reset();
    m_focusRing.reset();
    m_bandNoteEnd.reset();
    m_pressed.reset();
    m_notePress.reset();
    m_notes.clear();
    m_rowNotes.clear();
    m_overNotes.clear();
    m_rows.setNotes({});
    m_dragging = false;
    m_dropRow = -1;
    m_commands->cancelColumnSort();
    m_session->cancelDetection();
    m_selection.dropPress();
    m_selection.setAnchor(-1);   // it holds its track too
    m_grid.letGoOfTracks();
    m_preview.end();
    m_switchPin.drop();
    if (m_covers) m_covers->close();
    if (m_decorators) m_decorators->shutdown();
    m_placed = false;
    m_pill = {};
    m_pillFrame.reset();
    m_pillTip = {};
    m_bandNote.clear();
}

double PanelController::now() const { return std::chrono::duration<double>(m_parts->services.clock->awake()).count(); }

void PanelController::say(std::string_view line) const {
    if (m_parts->services.log) m_parts->services.log->line(line);
}

void PanelController::hop(Task task) { executor().postMain(m_alive.guard(std::move(task))); }

void PanelController::flushNoted() {
    if (m_parts->callbacks) m_parts->callbacks->events().flush();
}

// MARK: - Frames

bool PanelController::headerShownFor(const SimPlaylistSettings &settings) const {
    return showsHeader(m_params) && styleShowsColumnHeader(settings.displayStyle);
}

double PanelController::headerTopFor(const SimPlaylistSettings &settings) const {
    const double height = ui::headerHeight(static_cast<ui::SizeVariant>(settings.headerBarSize));
    return (hasBand() ? height : 0) + (headerShownFor(settings) ? height : 0);
}

void PanelController::placeParts() {
    const Size panel = m_view->panelSize();
    const double find = m_find.open ? m_view->findBarHeight() : 0;
    const StackFrames stack = stackFrames(panel, hasBand(), headerShownFor(m_settings), ui::headerHeight(headerSize()), find);
    PanelFrames next;
    next.band = stack.band;
    next.header = stack.header;
    next.list = stack.list;
    next.findBar = {0, 0, panel.w, find};
    next.headerShown = headerShownFor(m_settings);
    next.bandShown = hasBand();
    next.findBarShown = m_find.open;
    const bool same = m_placed && next.list == m_frames.list && next.header == m_frames.header && next.band == m_frames.band &&
                      next.findBar == m_frames.findBar && next.headerShown == m_frames.headerShown &&
                      next.bandShown == m_frames.bandShown && next.findBarShown == m_frames.findBarShown;
    if (same) return;
    m_placed = true;
    m_frames = next;
    m_view->place(next);   // resized() may come inside
}

void PanelController::resized() {
    if (!open()) return;
    SPL_SCOPE(frame_cb);
    placeParts();
    takeListSize();
    placePill();
}

// The document follows the visible part. In Grid the album in view keeps its place through a new number of columns.
void PanelController::takeListSize() {
    const Size size = m_view->listSize();
    if (size == m_laid) return;
    const bool wider = size.w != m_laid.w;
    if (!wider) {
        m_laid = size;
        document();
        markCoversOutside();
        return;
    }
    if (style() == kDisplayStyleGrid) m_grid.widthWillChange(*m_gridHost);
    m_laid = size;
    m_columns->refitIfWidthChanged();
    document();
    if (!m_overNotes.empty()) redraw();   // they keep to the right edge
    if (m_grid.widthChanging()) {
        if (style() != kDisplayStyleGrid) m_grid.dropWidthAnchor();
        m_grid.widthChanged(*m_gridHost);
    }
    markCoversOutside();
}

void PanelController::sceneChanged() {
    if (!open()) return;
    const PanelScene scene = m_view->scene();
    const bool wasInPlace = std::exchange(m_inPlace, scene.inPlace());
    const bool moved = std::exchange(m_inWindow, scene.window) != scene.window;
    if (wasInPlace && (moved || !m_inPlace)) {
        m_away++;
        endLinks();
        endTagEdit(false);
        if (m_linksOffered) m_links.mouseGone(*m_list);
        if (m_inPlace) {
            closeStatusList();   // the panel is still there for the line
        } else {
            panelWentAway();
        }
    }
    if (m_inPlace && !wasInPlace) m_pill.panelBack();
    // What is selected has other colours in the active window.
    if (std::exchange(m_windowActive, scene.windowActive) != scene.windowActive && !m_selection.selected().empty()) redraw();
    prepareCoversIfOpen();
    updateHeader();
    statusPanelsChanged();
}

void PanelController::focusChanged(bool focused) {
    if (!open()) return;
    redraw();
    if (!focused) {
        endLinks();
        return;
    }
    if (closing()) return;   // a field closed by the quit gives the focus back a turn later
    runGuarded("Selection holder", [&] { m_holder->follow(SelectionMoment::BecameFirstResponder); });
}

void PanelController::themeChanged() {
    if (!open()) return;
    metrics();
    m_links.textsChanged(*m_list);
    document();
    m_view->lookChanged();
    placePill();
}

// What is measured: a line of the captions, and the header's face and chevron.
void PanelController::metrics() {
    m_lineHeight = m_view->measurer().measure("Ag", albumFont(m_settings.displaySize)).lineHeight;
    HeaderMetrics header;
    header.height = ui::headerHeight(headerSize());
    const auto &mark = m_sortMark.mark();
    header.chevron = m_view->sortMark(mark && mark->descending);
    header.font = {.role = FontRole::Header, .size = ui::headerFontSize(headerSize())};
    m_header->setMetrics(std::move(header));
}

// MARK: - The playlist it shows

// As the user sees it: none while the host is already at another one, whose change is still on its way.
std::optional<size_t> PanelController::shownPlaylist() const {
    if (!open()) return std::nullopt;
    const std::optional<PlaylistRef> &current = m_session->current();
    if (!current) return std::nullopt;
    if (m_session->followsActive()) {
        const size_t active = playlist_manager::get()->get_active_playlist();
        return m_host->refAt(active) == current ? std::optional(active) : std::nullopt;
    }
    if (m_session->target() != current) return std::nullopt;
    const size_t index = m_host->indexOf(*current);
    return index == SIZE_MAX ? std::nullopt : std::optional(index);
}

std::optional<size_t> PanelController::textPlaylist() const {
    if (m_session->followsActive()) {
        const size_t active = playlist_manager::get()->get_active_playlist();
        return active == SIZE_MAX ? std::nullopt : std::optional(active);
    }
    const std::optional<PlaylistRef> &current = m_session->current();
    const size_t index = current ? m_host->indexOf(*current) : SIZE_MAX;
    return index == SIZE_MAX ? std::nullopt : std::optional(index);
}

void PanelController::playlistOpened() {
    if (m_sortMark.noteOpened()) updateHeader();
    refreshBrowserKind();
}

void PanelController::playlistSwitched() {
    if (!open()) return;
    SPL_MARK(h_switch);
    if (m_session->openIfDifferent()) playlistOpened();
    m_view->commandsChanged();
}

void PanelController::playlistSetChanged() {
    if (!open()) return;
    if (m_target.role) m_target.role->invalidate();
    if (m_session->openIfDifferent()) playlistOpened();
    m_view->commandsChanged();   // the numbers of the playlists have moved
}

void PanelController::changesCame(const PlaylistChangesPtr &changes, const ChangedTracksPtr &tracks) {
    if (!open()) return;
    const std::optional<PlaylistRef> before = m_session->current();
    if (m_preview.active() && changes->touchesPlaylist() && shownPlaylist() && previewInSamePlaylist()) {
        std::vector<const PlaylistDelta *> deltas;
        for (const PlaylistDelta &delta : changes->deltas) {
            if (delta.ref == *before) deltas.push_back(&delta);
        }
        if (!deltas.empty()) {
            m_preview.movePinThrough([&deltas](size_t index) { return translateIndex(deltas, index); });
            m_pinHeldAtPreview = false;
        }
    }
    const auto apply = [&] { m_session->applyChanges(*changes, tracks); };
    // A removal, and so a Show in the Browser, which replaces its tracks
    if (changes->removals > 0 || (!m_session->followsActive() && changes->boundRemovals > 0)) m_view->showAtOnce(apply);
    else apply();

    const std::optional<PlaylistRef> &current = m_session->current();
    bool ours = false, moved = false, others = false;
    for (const PlaylistDelta &delta : changes->deltas) {
        const bool own = current && delta.ref == *current;
        ours = ours || own;
        moved = moved || (own && delta.movesTracks);
        others = others || !own;
    }
    if (ours) refreshBrowserKind();
    if (m_sortMark.noteFlush(changes->deltas)) updateHeader();
    if (moved) {
        m_listSerial++;
        endLinks();
    }
    if (ours && m_target.role) refreshBand();
    if (others && m_parts->browsing && m_parts->browsing->browsingOn()) m_side.readEcho();
    if (m_find.open && (ours || changes->trackChanges > 0)) {
        m_find.rebuild = executor().after(Millis(250), [this] { buildFindIndex(); });
    }
    if (ours) m_view->commandsChanged();
}

void PanelController::selectionChanged(const std::optional<PlaylistRef> &playlist, bool bound) {
    if (!open() || !m_session->takesChangeIn(playlist, bound)) return;
    m_side.readSelection();
    redraw();
    m_holder->follow(SelectionMoment::SelectionChanged);
}

void PanelController::focusChanged(std::optional<size_t>, std::optional<size_t> to, const std::optional<PlaylistRef> &playlist, bool bound) {
    if (!open() || !m_session->takesChangeIn(playlist, bound)) return;
    const int64_t track = to ? (int64_t)*to : -1;
    SPL_MARK(h_focus, (int32_t)track);
    const FocusEchoAction action = m_session->followsActive() ? m_commands->focusEcho(track) : m_commands->focusEchoIn(playlist, track);
    if (action == FocusEchoAction::Ignore) return;
    if (m_selection.focus != track) setFocus(track);
    if (action != FocusEchoAction::SetAndScroll || track < 0) return;
    const int64_t row = m_rows.rowForPlaylistIndex(track);
    if (row >= 0) reveal(rowBox(row));
}

void PanelController::playlistRenamed(const PlaylistRef &playlist) {
    if (open() && hasBand() && m_session->current() == playlist) refreshBand();
}

void PanelController::newTrack() {
    if (!open()) return;
    forgetTexts();
    redraw();
    m_side.readPlaying();
    m_side.readEcho();
    if (m_target.role && m_target.panelRole == PanelRole::NowPlaying) refreshBand();
    m_holder->follow(SelectionMoment::NewTrack);
}

void PanelController::playbackStopped() {
    if (!open()) return;
    forgetTexts();
    setPlaying(-1);
    setEcho(-1);
    if (m_target.role && m_target.panelRole == PanelRole::NowPlaying) refreshBand();
}

void PanelController::queueChanged() {
    if (!open()) return;
    m_texts->queueChanged();
    if (!columns::showsQueuePosition(m_drawn) && !columns::showsQueuePosition(m_rowsColumns)) return;
    forgetTexts();
    if (columns::showsQueuePosition(shownColumns())) redraw();
}

// MARK: - What the side tells of an opening

void PanelController::openWillBegin() {
    ensureSchemaCurrent();
    m_parts->layouts->scheduleSweep();
}

void PanelController::openBegan(const std::optional<PlaylistRef> &ref) {
    if (m_parts->builder) m_parts->builder->noteOpen(ref);
}

void PanelController::landed() { m_view->landed(); }

void PanelController::headerSortShows(const std::optional<PlaylistRef> &ref) {
    if (m_sortMark.noteShowing(ref)) updateHeader();
}

void PanelController::linksShow(const std::optional<PlaylistRef> &) {
    m_listSerial++;
    endLinks();
    offerLinks();
}

void PanelController::boundShows(const std::optional<PlaylistRef> &ref) {
    if (m_parts->callbacks) m_parts->callbacks->watch(this, ref);
    refreshBand();
    m_view->commandsChanged();
}

std::optional<size_t> PanelController::echo(const PlaylistRef &ref) {
    if (!m_parts->browsing || !m_parts->browsing->browsingOn()) return std::nullopt;
    const size_t index = m_host->indexOf(ref);
    return index == SIZE_MAX ? std::nullopt : m_parts->browsing->browserEcho(index);
}

// MARK: - The builder

GroupSpec PanelController::buildSpec() const { return groupSpec(m_settings); }

bool PanelController::idleForBuild() const { return !open() || m_session->idleForBackgroundBuild(); }

bool PanelController::showsBrowserOnScreen() const {
    return open() && m_params.bind == PanelBindKind::Browser && m_view->scene().onScreen();
}

JL_COMPONENT_END
