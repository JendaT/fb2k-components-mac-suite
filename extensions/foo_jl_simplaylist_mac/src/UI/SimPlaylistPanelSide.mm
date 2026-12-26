//
//  SimPlaylistPanelSide.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistPanelSide.h.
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
#include "simplaylist/KnobWatch.h"
#import "../Core/GroupLists.h"
#include "../Core/OpenPathTimers.h"
#import "../Core/PlaylistCommands.h"
#include "simplaylist/PlaylistRef.h"
#include "simplaylist/SimPlaylistSettings.h"
#include "../Core/CoreNames.h"
#include "Bridge.h"
#include "../Integration/BackgroundLayoutBuilder.h"
#include "../Integration/HostServices.h"
#include "simplaylist/fb2k/ConfigAnchorStore.h"
#include "../Integration/LayoutCache.h"
#import "../Integration/PlaylistCallbacks.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/SDKGuard.h"
#include "../Integration/SdkPlaylistHost.h"
#import "../Integration/WelcomeCoordinator.h"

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
    std::unique_ptr<simplaylist::KnobWatch> _knobWatch;
#if SIMPLAYLIST_PROBE
    BOOL _probeKnobHeld;  // The knob trial's stand-in for a held knob: -probeSetKnobHeld:
#endif
}

- (instancetype)initWithSession:(simplaylist::PlaylistViewportSession *)session {
    self = [super init];
    if (self) {
        _session = session;
        __weak typeof(self) weakSelf = self;
        _knobWatch = std::make_unique<simplaylist::KnobWatch>(simplaylist::KnobWatch::Host{
            simplaylist::hostExecutor(), [session] { return session->knobWaiting(); }, [weakSelf] { return (bool)[weakSelf isKnobHeld]; },
            [weakSelf] { [weakSelf knobEndWasLost]; }});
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

- (void)watchKnobRelease {
    _knobWatch->start();
}

// The live scroll is over, and what waited is taken as at its end. A did-end that still comes finds nothing.
- (void)knobEndWasLost {
    simplaylist::runGuarded("Knob watch", ^{
        _liveScrolling = NO;
        _session->knobMayHaveBeenReleased();
    });
}

- (void)stopKnobWatch {
    _knobWatch->stop();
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

void SimPlaylistPanelSide::bind(SimPlaylistController *controller, simplaylist::PlaylistViewportSession *session,
                                simplaylist::SdkPlaylistHost *host, PlaylistCommands *commands,
                                SimPlaylistKnobWatcher *knobWatcher, const simplaylist::SimPlaylistSettings *settings) {
    m_controller = controller;
    m_session = session;
    m_host = host;
    m_knobWatcher = knobWatcher;
    side.start({*this, *session, commands.core, *settings, simplaylist::hostExecutor()});
    // The controller sets a bound panel's target on the session before this (-bindTarget), and never changes it.
    m_selection.emplace(simplaylist::PanelSelection::Host{
        !session->followsActive(),
        [this] {
            NSWindow *window = m_view.window;
            return window != nil && window.firstResponder == m_view;
        },
        [this]() -> std::optional<size_t> {
            const std::optional<simplaylist::PlaylistRef> &current = m_session->current();
            if (!current || m_session->target() != current) return std::nullopt;
            const t_size index = m_host->indexOf(*current);
            return index == SIZE_MAX ? std::nullopt : std::optional<size_t>(index);
        }});
}

void SimPlaylistPanelSide::attach(SimPlaylistView *view, SimPlaylistRowProvider *rows) {
    m_view = view;
    m_rows = rows;
}

void SimPlaylistPanelSide::detach() {
    side.stop();
    m_selection->leave();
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

// --- The list ---

void SimPlaylistPanelSide::setLayout(const simplaylist::DisplayLayout &layout) { [m_view applyDisplayLayout:layout]; }
size_t SimPlaylistPanelSide::groupCount() { return m_view.groupStarts.count; }
simplaylist::IndexRange SimPlaylistPanelSide::detectedGroups() { return simplaylist::indexRange(m_view.detectedGroupRange); }
void SimPlaylistPanelSide::setDurations(const std::optional<simplaylist::SharedList<double>> &seconds) {
    m_view.groupDurations = seconds ? simplaylist::arrayOf(*seconds) : nil;
}
void SimPlaylistPanelSide::reload() { [m_view reloadData]; }
void SimPlaylistPanelSide::redraw() { [m_view setNeedsDisplay:YES]; }
void SimPlaylistPanelSide::setSelection(const jl::IndexSet &selection) { [m_view applySelection:jl::ns(selection)]; }
void SimPlaylistPanelSide::setFocus(int64_t track) { m_view.focusIndex = (NSInteger)track; }
void SimPlaylistPanelSide::setPlaying(int64_t track) { m_view.playingIndex = (NSInteger)track; }
void SimPlaylistPanelSide::setEcho(int64_t track) { m_view.echoIndex = (NSInteger)track; }
void SimPlaylistPanelSide::tracksMayHaveChanged() { [m_view tracksMayHaveChanged]; }
void SimPlaylistPanelSide::closeTagEdit() { [m_view closeTagEdit]; }
void SimPlaylistPanelSide::setPlaylist(const std::optional<simplaylist::PlaylistRef> &ref) {
    m_view.playlistToken = ref ? @(ref->toString().c_str()) : nil;
}

// --- The rows ---

void SimPlaylistPanelSide::rowsGroupsChanged() { [m_rows groupsChanged]; }
void SimPlaylistPanelSide::rowsReplaced() { [m_rows rowsReplaced]; }
void SimPlaylistPanelSide::rowsMayHaveMoved() { [m_rows rowsMayHaveMoved]; }
void SimPlaylistPanelSide::rowsEdited() { [m_rows editFinished]; }
void SimPlaylistPanelSide::rowsLeft() { [m_rows leftPlaylist]; }
void SimPlaylistPanelSide::rowsAtPlace() { [m_rows restoreDidEnd]; }
void SimPlaylistPanelSide::rowsTagged(const simplaylist::TrackList &tracks, const std::vector<simplaylist::IndexRange> &positions,
                                      bool byTrack) {
    [m_rows tracksChanged:tracks atPositions:positions byTrack:byTrack];
}

// --- The panel's other parts ---

void SimPlaylistPanelSide::adoptStyle(const std::optional<simplaylist::PlaylistRef> &ref) { [m_controller adoptStyleForOpen:ref]; }
void SimPlaylistPanelSide::headerSortShows(const std::optional<simplaylist::PlaylistRef> &ref) {
    [m_controller headerSortNoteShowing:ref];
}
void SimPlaylistPanelSide::linksShow(const std::optional<simplaylist::PlaylistRef> &ref) { [m_controller linksNoteShowing:ref]; }
void SimPlaylistPanelSide::findShows() { [m_controller findNoteShowing]; }
void SimPlaylistPanelSide::boundShows(const std::optional<simplaylist::PlaylistRef> &ref) {
    SimPlaylistCallbackManager::instance().setWatched(m_controller, ref);
    [m_controller refreshBand];
}

// --- Around the panel ---

void SimPlaylistPanelSide::openWillBegin() {
    simplaylist::ensureSchemaCurrent();
    simplaylist::scheduleOrphanSweep();
}
void SimPlaylistPanelSide::openBegan(const std::optional<simplaylist::PlaylistRef> &ref) { simplaylist::backgroundBuilderNoteOpen(ref); }
void SimPlaylistPanelSide::landed() { simplaylist::welcomeNoteLanded(m_view); }
void SimPlaylistPanelSide::flushNoted() { SimPlaylistCallbackManager::instance().flushPendingNow(); }
void SimPlaylistPanelSide::watchKnobRelease() { [m_knobWatcher watchKnobRelease]; }
std::optional<size_t> SimPlaylistPanelSide::playing(const simplaylist::PlaylistRef &ref) { return m_host->playingItem(ref); }
std::optional<size_t> SimPlaylistPanelSide::echo(const simplaylist::PlaylistRef &ref) {
    if (!simplaylist::browsingOn()) return std::nullopt;
    const t_size index = m_host->indexOf(ref);
    return index == SIZE_MAX ? std::nullopt : simplaylist::browserEchoAt(index);
}
void SimPlaylistPanelSide::followSelection(simplaylist::SelectionMoment moment) { m_selection->follow(moment); }

NSInteger SimPlaylistPanelSide::currentPlaylistIndex() {
    const std::optional<simplaylist::PlaylistRef> &current = m_session->current();
    if (!current) return -1;
    const t_size index = m_host->indexOf(*current);
    return index == SIZE_MAX ? -1 : (NSInteger)index;
}
