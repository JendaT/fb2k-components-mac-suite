//
//  SimPlaylistPanelSide.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistPanelSide.h. Moved from SimPlaylistController.mm (BX1).
//

#import "SimPlaylistPanelSide.h"
#import "SimPlaylistController+Binding.h"
#import "SimPlaylistController+Find.h"
#import "SimPlaylistController+HeaderSort.h"
#import "SimPlaylistController+Links.h"
#import "SimPlaylistController+Styles.h"
#import "SimPlaylistView.h"
#import "SimPlaylistRowProvider.h"
#include "simplaylist/GroupLayout.h"
#import "../Core/GroupLists.h"
#include "../Core/OpenPathTimers.h"
#import "../Core/PlaylistCommands.h"
#include "simplaylist/PlaylistRef.h"
#include "simplaylist/SimPlaylistSettings.h"
#include "../Core/CoreNames.h"
#include "../Integration/BackgroundLayoutBuilder.h"
#include "simplaylist/fb2k/ConfigAnchorStore.h"
#include "../Integration/LayoutCache.h"
#import "../Integration/PlaylistCallbacks.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/SDKGuard.h"
#include "../Integration/SdkPlaylistHost.h"
#import "../Integration/WelcomeCoordinator.h"

#include <algorithm>
#include <optional>

#if SIMPLAYLIST_PROBE
static_assert((int32_t)simplaylist::Correction::Window == spl_probe::correction_window &&
                  (int32_t)simplaylist::Correction::Validation == spl_probe::correction_validation &&
                  (int32_t)simplaylist::Correction::Span == spl_probe::correction_span &&
                  (int32_t)simplaylist::Correction::InlineSpan == spl_probe::correction_span_inline,
              "anchor_drift's b is the session's Correction");
#endif

// =============================================================================
// THE KNOB WATCH
// =============================================================================

@implementation SimPlaylistKnobWatcher {
    // The controller's, which owns this. Never null.
    simplaylist::PlaylistViewportSession *_session;
    // The controller's, from -observeLiveScrollOf:. Nil before, as the controller's was before -loadView.
    __unsafe_unretained NSScrollView *_scrollView;
    // Between the scroll view's will-start and did-end live scroll notifications: a gesture's or a scroller's (S23).
    BOOL _liveScrolling;
    // While an answer waits for the knob: looks for the button up without relying on the did-end coming (FX4).
    NSTimer *_knobWatch;
#if SIMPLAYLIST_PROBE
    BOOL _probeKnobHeld;  // The knob trial's stand-in for a held knob: -probeSetKnobHeld:
#endif
}

- (instancetype)initWithSession:(simplaylist::PlaylistViewportSession *)session {
    self = [super init];
    if (self) {
        _session = session;
    }
    return self;
}

- (void)observeLiveScrollOf:(NSScrollView *)scrollView {
    _scrollView = scrollView;
    // A drag of the scroller's knob, for what detection sends back meanwhile (S23).
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(liveScrollWillStart:)
                                                 name:NSScrollViewWillStartLiveScrollNotification
                                               object:_scrollView];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(liveScrollDidEnd:)
                                                 name:NSScrollViewDidEndLiveScrollNotification
                                               object:_scrollView];
}

- (void)stopObserving {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

// A gesture's live scroll or a scroller's tracking, knob or slot (S23).
- (void)liveScrollWillStart:(NSNotification *)notification {
    _liveScrolling = YES;
}

// What came back while the knob was held is taken now, each with the viewport as the user left it, after the flush of
// what the callbacks noted meanwhile (PlaylistViewportSession::liveScrollEnded).
- (void)liveScrollDidEnd:(NSNotification *)notification {
    _liveScrolling = NO;
    [self knobReleased];
}

- (void)knobReleased {
    simplaylist::runGuarded("Live scroll end", ^{
        _session->liveScrollEnded();
    });
}

// The session has an answer waiting for the knob. The did-end can fail to come: a gesture whose ended or momentum events
// never reached the scroll view leaves its live scroll open, and then any answer that comes with the button down, a
// row's click or drag, would wait for some later live scroll on this panel to end. So while anything waits this looks,
// ten times a second, whether the knob still reads held. Only in the default mode: a knob drag's tracking loop runs in
// the event-tracking mode, and ends with the did-end, so this can't take what waited between the button going up and
// that loop seeing it.
- (void)watchKnobRelease {
    if (_knobWatch) return;
    __weak typeof(self) weakSelf = self;
    _knobWatch = [NSTimer scheduledTimerWithTimeInterval:0.1
                                                 repeats:YES
                                                   block:^(NSTimer *timer) {
                                                       typeof(self) strongSelf = weakSelf;
                                                       if (strongSelf) {
                                                           [strongSelf knobWatchFired];
                                                       } else {
                                                           [timer invalidate];
                                                       }
                                                   }];
    _knobWatch.tolerance = 0.02;
}

- (void)knobWatchFired {
    simplaylist::runGuarded("Knob watch", ^{
        if (_session->knobWaiting() && ![self isKnobHeld]) {
            // Its end was lost, or is late: the live scroll is over, and what waited is taken as at its end. A did-end
            // that still comes finds nothing.
            _liveScrolling = NO;
            _session->knobMayHaveBeenReleased();
        }
    });
    if (!_session->knobWaiting()) [self stopKnobWatch];
}

- (void)stopKnobWatch {
    [_knobWatch invalidate];
    _knobWatch = nil;
}

// The scroller's knob is held (S23): a live scroll with the left button down, in a window. A live scroll alone is a
// gesture's too, which scrolls by deltas and needs nothing held back. The button is read as it is now and not from an
// event, as the scroller's own tracking loop takes the events; the scroller's hitPart stays at its last hit once the
// tracking has ended, so it can't say "now". A click held in the slot, where AppKit makes that a live scroll, reads as
// held too, which holds back no more than a page's scrolling. A panel out of its window holds nothing: what waits is
// taken when the live scroll ends, which AppKit is expected to post at the mouse-up wherever the panel is, or by the
// watch (-watchKnobRelease) once this reads NO, should that end never come.
- (BOOL)isKnobHeld {
#if SIMPLAYLIST_PROBE
    if (_probeKnobHeld) return YES;
#endif
    return _liveScrolling && (NSEvent.pressedMouseButtons & 1) != 0 && _scrollView.window != nil;
}

#if SIMPLAYLIST_PROBE
- (void)probeSetKnobHeld:(BOOL)held {
    _probeKnobHeld = held;
    if (!held) [self knobReleased];
}
#endif

@end

// =============================================================================
// THE SESSION'S SIDE OF THE PANEL
// =============================================================================

// The bound panels' sides, for what every panel reads of them when it tells its selection holder something
// (selectionScene). Main thread, as bind() and detach() are. Made once and never destroyed, so a panel let go of at exit
// still finds it. Empty with no bound panel.
static std::vector<const SimPlaylistPanelSide *> &boundPanelSides() {
    static auto *sides = new std::vector<const SimPlaylistPanelSide *>();
    return *sides;
}

// The other panels' sides, those on the active playlist, which a bound panel's set tells to let go of tracking
// (setOwnSelection). Kept as the bound ones are; with no bound panel nothing reads it.
static std::vector<SimPlaylistPanelSide *> &activePanelSides() {
    static auto *sides = new std::vector<SimPlaylistPanelSide *>();
    return *sides;
}

void SimPlaylistPanelSide::bind(SimPlaylistController *controller, simplaylist::PlaylistViewportSession *session,
                                simplaylist::SdkPlaylistHost *host, PlaylistCommands *commands,
                                SimPlaylistKnobWatcher *knobWatcher, const simplaylist::SimPlaylistSettings *settings,
                                ui_selection_holder::ptr *selectionHolder) {
    m_controller = controller;
    m_session = session;
    m_host = host;
    m_commands = commands;
    m_knobWatcher = knobWatcher;
    m_settings = settings;
    m_selectionHolder = selectionHolder;
    // The controller sets a bound panel's target on the session before this (-bindTarget), and never changes it.
    m_bound = !session->followsActive();
    if (m_bound) {
        boundPanelSides().push_back(this);
    } else {
        activePanelSides().push_back(this);
    }
}

void SimPlaylistPanelSide::attach(SimPlaylistView *view, SimPlaylistRowProvider *rows) {
    m_view = view;
    m_rows = rows;
}

void SimPlaylistPanelSide::detach() {
    m_alive.reset();
    if (m_bound) {
        std::vector<const SimPlaylistPanelSide *> &sides = boundPanelSides();
        sides.erase(std::remove(sides.begin(), sides.end(), this), sides.end());
        m_bound = false;
    } else {
        std::vector<SimPlaylistPanelSide *> &sides = activePanelSides();
        sides.erase(std::remove(sides.begin(), sides.end(), this), sides.end());
    }
}

std::optional<simplaylist::ScrollAnchor> SimPlaylistPanelSide::capture() {
    NSInteger index = 0;
    double offset = 0;
    if (![m_view anchorIndex:&index offset:&offset]) return std::nullopt;
    return simplaylist::ScrollAnchor{(size_t)index, offset};
}

void SimPlaylistPanelSide::apply(const simplaylist::ScrollAnchor &anchor) {
    [m_view scrollToPlaylistIndex:(NSInteger)anchor.index pixelOffset:anchor.offset];
}

void SimPlaylistPanelSide::center(size_t index) {
    [m_view scrollPlaylistIndexToCenter:(NSInteger)index];
}

double SimPlaylistPanelSide::viewportHeight() {
    return m_view.viewportHeight;
}

double SimPlaylistPanelSide::screenHeight() {
    return NSScreen.mainScreen.frame.size.height;
}

// The detection window's points per track: the row height in List and Rows, Grid's own in Grid (D178).
double SimPlaylistPanelSide::rowHeight() {
    return m_view.windowPointsPerTrack;
}

bool SimPlaylistPanelSide::isDragSession() {
    return m_view.isDragging;
}

bool SimPlaylistPanelSide::frameIsReal() {
    return m_view.window != nil;
}

bool SimPlaylistPanelSide::isKnobHeld() {
    return [m_knobWatcher isKnobHeld];
}

std::optional<double> SimPlaylistPanelSide::offsetOf(size_t index) {
    double offset = 0;
    if (![m_view offsetOfPlaylistIndex:(NSInteger)index offset:&offset]) return std::nullopt;
    return offset;
}

// The two steps of deriving what's shown, as the open path's intervals.
static void timeDeriveStep(simplaylist::DeriveStep step, bool ended) {
    if (step == simplaylist::DeriveStep::Filter) {
        if (ended) SPL_END(apply_filter);
        else SPL_BEGIN(apply_filter);
    } else {
        if (ended) SPL_END(apply_pad);
        else SPL_BEGIN(apply_pad);
    }
}

// The session's push. Other groups, not the same ones under new settings: group badges go by group index, which can now
// mean another group, and answers still in flight are dropped.
//
// Then the one way the rows change, with new groups or new settings. Once, and the frame is right when this returns. The
// prepared range counts rows, so it goes with them, here and only here.
void SimPlaylistPanelSide::push(const simplaylist::GroupLayout &raw, size_t estimatedK, bool groupsChanged) {
    if (groupsChanged) [m_rows groupsChanged];
    SPL_BEGIN(apply);
    [m_view applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(*m_settings), estimatedK,
                                                                timeDeriveStep)];
    [m_rows rowsReplaced];
    SPL_END(apply, (int32_t)raw.groupStarts.size());
}

// What the headers show. It's always the layout's: detection sums it off main as it reads. The view numbers its groups
// with any estimated ones in, so this comes after the push of those groups.
void SimPlaylistPanelSide::pushDurations(const simplaylist::GroupLayout &raw) {
    const BOOL shown = m_view.showGroupDuration && !raw.groupStarts.empty() &&
                       raw.groupDurations.size() == raw.groupStarts.size();
    SPL_BEGIN(dur_walk);
    const auto durations = shown ? simplaylist::displayGroupDurations(raw.groupDurations,
                                                                      simplaylist::indexRange(m_view.detectedGroupRange),
                                                                      m_view.groupStarts.count)
                                 : std::nullopt;
    m_view.groupDurations = durations ? simplaylist::arrayOf(*durations) : nil;
    SPL_END(dur_walk, (int32_t)raw.groupStarts.size());
}

void SimPlaylistPanelSide::reload() {
    [m_view reloadData];
}

void SimPlaylistPanelSide::redraw() {
    [m_view setNeedsDisplay:YES];
}

size_t SimPlaylistPanelSide::groupCount() {
    return m_view.groupStarts.count;
}

// The controller's -backgroundBuildSpec.
simplaylist::GroupSpec SimPlaylistPanelSide::groupSpec() {
    return simplaylist::groupSpec(*m_settings);
}

// Before anything reads a position: D19.
void SimPlaylistPanelSide::openWillBegin() {
    simplaylist::ensureSchemaCurrent();
    simplaylist::scheduleOrphanSweep();
}

// Every change to a playlist comes through an open or an edit, and a correction through neither, as it changes no
// track. Before anything reads the metadb: a background build pauses at its next chunk, and one of this playlist
// stops, as what follows saves its layout (N1).
void SimPlaylistPanelSide::openBegan(const std::optional<simplaylist::PlaylistRef> &active) {
    [m_view tracksMayHaveChanged];
    simplaylist::backgroundBuilderNoteOpen(active);
}

// The outgoing playlist's art is no use now, and a restore can hold off the next plan.
void SimPlaylistPanelSide::leftPlaylist() {
    [m_rows leftPlaylist];
}

void SimPlaylistPanelSide::rowsMayHaveMoved() {
    [m_rows rowsMayHaveMoved];
}

// The view's shift-selection anchor belongs to the playlist it was set in (-[SimPlaylistView setPlaylistToken:]). A bound
// panel tells the callbacks which playlist it shows (D207), none included, so the bound callback hears that playlist's
// item, selection and focus events while another is active, and its rename whichever is, and exists only while a bound
// panel shows a playlist; and its band says which (W7), here rather than at landed(), which an empty or gone playlist's
// open never reaches. A panel that follows the active playlist tells them nothing: the panels' own callback hears the active
// playlist, and it has no band. On a switch the panel first takes the incoming playlist's display style (display-profiles
// design A.4 case b), before the open reads the group spec or derives; a refresh keeps the style it shows.
void SimPlaylistPanelSide::showing(const std::optional<simplaylist::PlaylistRef> &ref, bool switching) {
    if (switching) [m_controller adoptStyleForOpen:ref];
    // A header sort's mark ends when the panel shows another playlist, or none: a switch, a bound panel's target, a role's
    // rebind (P9-D14).
    [m_controller headerSortNoteShowing:ref];
    // So does a clicked link's wait, and the panel's links are the new playlist's (K6).
    [m_controller linksNoteShowing:ref];
    // And an open tag edit, unsaved: its row is another playlist's now (S47). A refresh of the same playlist leaves it to
    // -tracksMayHaveChanged, which on a switch still read the playlist left.
    if (switching || !ref) [m_view closeTagEdit];
    // An open find bar searches the playlist now on screen (H4).
    [m_controller findNoteShowing];
    if (!m_session->followsActive()) {
        SimPlaylistCallbackManager::instance().setWatched(m_controller, ref);
        [m_controller refreshBand];
    }
    if (!ref) {
        m_view.playlistToken = nil;
        return;
    }
    m_view.playlistToken = @(ref->toString().c_str());
}

// An open has its rows and has landed: the host's selection, focus and playing row. An edit the session can't build on
// lands here, not in editFinished: Cmd+Z (a clear, then the undo point's tracks added at 0) in a grouped list, which puts
// back the point's selection. So a bound panel whose view is first responder sets its tracks again here too (D209); a
// panel on the active playlist, whose holder tracks it, is told nothing. Last, the welcome sheet hears that a panel has
// landed (Z5): with the sheet answered, its first call reads one int and every later one returns at once.
void SimPlaylistPanelSide::landed() {
    SPL_BEGIN(sel_sync);
    syncSelectionFromPlaylist();
    SPL_END(sel_sync);

    m_view.focusIndex = [m_commands hostFocus];

    SPL_BEGIN(playing);
    updatePlayingIndicator();
    SPL_END(playing);
    updateEchoIndicator();

    followSelection(simplaylist::SelectionMoment::SelectionChanged);
    simplaylist::welcomeNoteLanded(m_view);
}

void SimPlaylistPanelSide::restoreEnded() {
    [m_rows restoreDidEnd];
}

void SimPlaylistPanelSide::scheduleSecondRun(const simplaylist::PlaylistRef &target) {
    // The alive token, so a closed panel's block does nothing: detach() resets it where the controller's weak reference,
    // which this block held before, would read nil.
    const std::weak_ptr<char> alive = m_alive;
    const simplaylist::PlaylistRef captured = target;

    // Defer to next run loop iteration to let layout settle
    dispatch_async(dispatch_get_main_queue(), ^{
        if (alive.expired()) return;
        m_session->secondRun(captured);
    });
}

// Another playlist has opened from a host event or a flush. A pushed index means nothing in the playlist left or in the
// one opened, and selection tracking follows the active playlist. A push in a playlist this panel never showed is
// another panel's, a bound one's (D208).
void SimPlaylistPanelSide::activeOpened(const std::optional<simplaylist::PlaylistRef> &left) {
    [PlaylistCommands forgetPushedFocusIn:left];
    [PlaylistCommands forgetPushedFocusIn:m_session->current()];
    followSelection(simplaylist::SelectionMoment::ActiveOpened);
}

// What every edit's refresh does after its layout, as an open's tail does: rows may name other tracks, so what's kept by
// row or by index goes. The tracks selected may be others now: a bound panel whose view is first responder sets them
// again (D209); a panel on the active playlist, whose holder tracks it, is told nothing.
void SimPlaylistPanelSide::editFinished() {
    [m_view tracksMayHaveChanged];
    [m_rows editFinished];
    syncSelectionFromPlaylist();
    m_view.focusIndex = [m_commands hostFocus];
    updatePlayingIndicator();
    updateEchoIndicator();
    [m_view reloadData];
    followSelection(simplaylist::SelectionMoment::SelectionChanged);
}

void SimPlaylistPanelSide::tracksChanged(const simplaylist::TrackList &tracks,
                                         const std::vector<simplaylist::IndexRange> &positions, bool byTrack) {
    [m_rows tracksChanged:tracks atPositions:positions byTrack:byTrack];
}

// The flush-first rule at the live scroll's end, as an answer's hop and every handler's fan-out have it (S19): to every
// panel, this one included, which applies it through its session before the session takes what waited.
void SimPlaylistPanelSide::flushNoted() {
    SimPlaylistCallbackManager::instance().flushPendingNow();
}

void SimPlaylistPanelSide::watchKnobRelease() {
    [m_knobWatcher watchKnobRelease];
}

// The number the host has for the playlist on screen right now. -1 if there's none or it's gone.
NSInteger SimPlaylistPanelSide::currentPlaylistIndex() {
    const std::optional<simplaylist::PlaylistRef> &current = m_session->current();
    if (!current) return -1;
    const t_size index = m_host->indexOf(*current);
    return index == SIZE_MAX ? -1 : (NSInteger)index;
}

// The active playlist's selection, in the view: one batch mask read, as runs. Nothing changes when no playlist is
// active.
void SimPlaylistPanelSide::syncSelectionFromPlaylist() {
    NSMutableIndexSet *selection = [m_commands hostSelection];
    if (!selection) return;
    [m_view applySelection:selection];
}

void SimPlaylistPanelSide::updatePlayingIndicator() {
    auto pm = playlist_manager::get();
    t_size playingPlaylist, playingItem;

    m_view.playingIndex = -1;
    if (pm->get_playing_item_location(&playingPlaylist, &playingItem)) {
        const NSInteger current = currentPlaylistIndex();
        if (current >= 0 && playingPlaylist == (t_size)current) {
            // In both flat and sparse group mode, we can use playlist index directly
            // The view will handle the row mapping
            m_view.playingIndex = (NSInteger)playingItem;
        }
    }
}

// With Browsing off, every install's state (D250), nothing is read and the view's -1 stays (its setter redraws only a
// change). With it on, the router's answer for the playlist on screen, which reads nothing past the playing item's place
// while nothing plays.
void SimPlaylistPanelSide::updateEchoIndicator() {
    if (!simplaylist::browsingOn()) {
        m_view.echoIndex = -1;
        return;
    }
    const NSInteger current = currentPlaylistIndex();
    const std::optional<size_t> echo = current >= 0 ? simplaylist::browserEchoAt((size_t)current) : std::nullopt;
    m_view.echoIndex = echo ? (NSInteger)*echo : -1;
}

// The holder, acquired at its first call and kept for the panel's life.
static ui_selection_holder::ptr &acquiredSelectionHolder(ui_selection_holder::ptr &selectionHolder) {
    if (!selectionHolder.is_valid()) {
        auto mgr = ui_selection_manager::tryGet();
        if (mgr.is_valid()) {
            selectionHolder = mgr->acquire();
        }
    }
    return selectionHolder;
}

void SimPlaylistPanelSide::trackPlaylistSelection() {
    // Acquire holder lazily (once), then restart tracking each time.
    // set_playlist_selection_tracking() auto-follows the active playlist's selection,
    // keeping Selection Properties (sections=metadata) in sync after playlist switches.
    // Tracking can end if another component calls a set method on its own holder, so we
    // re-call here on every playlist switch and new-track event to reclaim it. (On the core 2.26 a re-call on a holder
    // that already tracks does nothing, so this takes nothing back: classic keeps it as it was; see below.)
    ui_selection_holder::ptr &selectionHolder = acquiredSelectionHolder(*m_selectionHolder);
    if (selectionHolder.is_valid()) {
        selectionHolder->set_playlist_selection_tracking();
        m_tracks = true;
        m_letGo = false;
    }
}

// The take-back at first responder while a bound panel exists (D209, W6f): tracking on a holder acquired now, which then
// takes the place of the panel's. The core ignores set_playlist_selection_tracking on a holder that already tracks, and
// this panel's has since its load; a bound panel's set_selection on its own holder ends nothing (Core/
// SelectionHolderPolicy.h, docs/DEVLOG.md 2026-11-17). A new holder's first call stores the active playlist's selection
// at once. The old one goes only after it, so a holder is held throughout and the core never clears the selection.
void SimPlaylistPanelSide::trackPlaylistSelectionAnew() {
    auto mgr = ui_selection_manager::tryGet();
    if (!mgr.is_valid()) return;
    ui_selection_holder::ptr fresh = mgr->acquire();
    if (!fresh.is_valid()) return;
    fresh->set_playlist_selection_tracking();
    *m_selectionHolder = fresh;
    m_tracks = true;
    m_letGo = false;
}

// The let-go when a bound panel sets its tracks (D209, W6f): while any holder tracks, the core stores the active
// playlist's selection again after every change in the active playlist and every switch, over the bound panel's set, and
// only a holder's last release clears its flag. So a holder acquired now, which doesn't track, takes this panel's place,
// and the old one goes after, so a holder is held throughout and the core never clears the selection. Tracking comes back
// at a take-back (trackPlaylistSelectionAnew) or a Track on the new holder, whose first call stores the selection: at this
// panel's next first responder or selection change also once no bound panel is left (m_letGo, BC-F), so detach(), which
// can run at quit, calls nothing.
void SimPlaylistPanelSide::letGoOfTracking() {
    if (!m_tracks) return;
    auto mgr = ui_selection_manager::tryGet();
    if (!mgr.is_valid()) return;
    ui_selection_holder::ptr quiet = mgr->acquire();
    if (!quiet.is_valid()) return;
    *m_selectionHolder = quiet;
    m_tracks = false;
    m_letGo = true;
}

// A bound panel's own tracks (D209): those selected in the playlist on screen while it's the panel's target, none
// selected included, as tracking shows an empty selection. Nothing while it shows no playlist, or another one for a
// moment before its reopen. Then the panels on the active playlist let go of tracking (W6f), or the core would put the
// active playlist's selection over these tracks at its next change there.
void SimPlaylistPanelSide::setOwnSelection() {
    const std::optional<simplaylist::PlaylistRef> &current = m_session->current();
    if (!current || m_session->target() != current) return;
    const t_size index = m_host->indexOf(*current);
    if (index == SIZE_MAX) return;
    metadb_handle_list selected;
    playlist_manager::get()->playlist_get_selected_items(index, selected);
    ui_selection_holder::ptr &selectionHolder = acquiredSelectionHolder(*m_selectionHolder);
    if (!selectionHolder.is_valid()) return;
    selectionHolder->set_selection(selected);
    const std::vector<SimPlaylistPanelSide *> others = activePanelSides();
    for (SimPlaylistPanelSide *side : others) side->followSelection(simplaylist::SelectionMoment::BoundPanelSet);
}

bool SimPlaylistPanelSide::viewIsFirstResponder() const {
    NSWindow *window = m_view.window;
    return window != nil && window.firstResponder == m_view;
}

// With no bound panel this reads no view: every answer is then today's whatever the first responder is, but for a panel
// that let go of tracking while one existed (letGo, which a classic panel never has), which takes it back (BC-F).
simplaylist::SelectionScene SimPlaylistPanelSide::selectionScene() const {
    simplaylist::SelectionScene scene;
    scene.letGo = m_letGo;
    const std::vector<const SimPlaylistPanelSide *> &sides = boundPanelSides();
    if (sides.empty()) return scene;
    scene.bound = m_bound;
    scene.firstResponder = viewIsFirstResponder();
    scene.boundPanels = true;
    scene.boundFirstResponder = std::any_of(sides.begin(), sides.end(), [](const SimPlaylistPanelSide *side) {
        return side->viewIsFirstResponder();
    });
    return scene;
}

void SimPlaylistPanelSide::followSelection(simplaylist::SelectionMoment moment) {
    simplaylist::followSelection(moment, selectionScene(), *this);
}
