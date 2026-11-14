//
//  SimPlaylistController.mm
//  foo_simplaylist_mac
//
//  View controller for SimPlaylist UI element
//

#import "SimPlaylistController.h"
#import "SimPlaylistView.h"
#import "SimPlaylistHeaderBar.h"
#import "SimPlaylistColumnsController.h"
#import "SimPlaylistContextMenu.h"
#import "../Core/TitleFormatHelper.h"
#import "../Core/ConfigHelper.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../Core/AlbumArtCache.h"
#include "../Core/ArtStore.h"
#import "../Core/ReorderPlanner.h"
#include "../Core/DragSourceCheck.h"
#include "../Core/FocusEcho.h"
#import "../Core/GroupLayout.h"
#import "../Core/DecorationStore.h"
#include "../Core/OpenPathTimers.h"
#include "../Core/PlaylistChangeFlush.h"
#include "../Core/PlaylistDelta.h"
#include "../Core/PlaylistRef.h"
#include "../Core/PlaylistViewportSession.h"
#include "../Core/SimPlaylistSettings.h"
#include "../Core/VolumeLocality.h"
#include "../Integration/BackgroundLayoutBuilder.h"
#include "../Integration/ConfigAnchorStore.h"
#include "../Integration/GroupDetectionService.h"
#include "../Integration/LayoutCache.h"
#import "../Integration/DecorationCoordinator.h"
#import "../Integration/PlaylistCallbacks.h"
#import "../Integration/PlaylistImport.h"
#include "../Integration/SDKGuard.h"
#include "../Integration/SdkPlaylistHost.h"
#include "../Integration/SimPlaylistSettingsLoader.h"
#if SIMPLAYLIST_PROBE
#import "../Integration/OpenPathProbe.h"
#endif
#import "../../../../shared/UIStyles.h"

#include <numeric>
#include <optional>
#include <set>
#include <unordered_map>
#include <tuple>
#include <vector>

// The focus index a panel last pushed to the host, and the panel that pushed it,
// for telling the echo apart in -handleFocusChanged:to:. Set at the push, cleared
// by the first focus change that differs. One value and no count of pending
// echoes: a count stays pending when a push fires no callback, and then swallows
// the next external change. __weak so a closed panel can't match a new panel
// allocated at the same address. Main thread only.
static NSInteger g_lastPushedFocus = simplaylist::kNoPushedFocus;
static __weak SimPlaylistController *g_lastFocusPusher = nil;

// What a drag from a SimPlaylist view picked up, captured at drag start: at the
// drop there is nothing else to verify against, since the archived paths aren't
// 1:1 with the indices and carry no subsong. handles[k] was at indices[k]
// (ascending) in the playlist source names. Opaque to the view, which keeps it
// for the length of the drag and never archives it.
@interface SimPlaylistDragSnapshot : NSObject {
@public
    metadb_handle_list handles;
    std::vector<size_t> indices;
    std::optional<simplaylist::PlaylistRef> source;
}
@end

@implementation SimPlaylistDragSnapshot
@end

// A track as a press holds it, to know it again after the playlist changes: the playlist and the handle. Opaque
// to the view, which only compares two.
@interface SimPlaylistPressedTrack : NSObject {
@public
    simplaylist::PlaylistRef ref;
    metadb_handle_ptr handle;
}
@end

@implementation SimPlaylistPressedTrack
- (BOOL)isEqual:(id)other {
    if (other == self) return YES;
    if (![other isKindOfClass:[SimPlaylistPressedTrack class]]) return NO;
    const SimPlaylistPressedTrack *track = (SimPlaylistPressedTrack *)other;
    return track->ref == ref && track->handle == handle;
}
- (NSUInteger)hash {
    return simplaylist::PlaylistRefHash()(ref) ^ (NSUInteger)(uintptr_t)handle.get_ptr();
}
@end

// The controller's side of its PlaylistViewportSession: the clip view, the rows, and what the panel does around
// an open or an edit. Each call goes to the controller, which holds this and the session, so it outlives both.
// Defined after the controller's implementation, whose methods it calls.
class SimPlaylistPanelSide final : public simplaylist::ViewportProbe,
                                   public simplaylist::LayoutSink,
                                   public simplaylist::PanelHooks {
public:
    void bind(SimPlaylistController *controller) { m_controller = controller; }

    // ViewportProbe: the clip-view bodies stay the controller's.
    std::optional<simplaylist::ScrollAnchor> capture() override;
    void apply(const simplaylist::ScrollAnchor &anchor) override;
    void center(size_t index) override;
    double viewportHeight() override;
    double screenHeight() override;
    double rowHeight() override;
    bool isDragSession() override;
    bool frameIsReal() override;
    bool isKnobHeld() override;
    std::optional<double> offsetOf(size_t index) override;

    // LayoutSink
    void push(const simplaylist::GroupLayout &raw, size_t estimatedK, bool groupsChanged) override;
    void pushDurations(const simplaylist::GroupLayout &raw) override;
    void reload() override;
    void redraw() override;
    size_t groupCount() override;

    // PanelHooks
    simplaylist::GroupSpec groupSpec() override;
    void openWillBegin() override;
    void openBegan(const std::optional<simplaylist::PlaylistRef> &active) override;
    void leftPlaylist() override;
    void rowsMayHaveMoved() override;
    void showing(const std::optional<simplaylist::PlaylistRef> &ref) override;
    void landed() override;
    void restoreEnded() override;
    void scheduleSecondRun(const simplaylist::PlaylistRef &target) override;
    void activeOpened() override;
    void editFinished() override;
    void tracksChanged(const simplaylist::TrackList &tracks, const std::vector<simplaylist::IndexRange> &positions,
                       bool byTrack) override;
    void flushNoted() override;
    void watchKnobRelease() override;

private:
    __unsafe_unretained SimPlaylistController *m_controller = nil;
};

// What a panel's plan for its art was worked out from.
struct ArtPlanInputs {
    std::optional<simplaylist::PlaylistRef> playlist;
    uint64_t layoutGeneration;
    uint64_t cacheGeneration;
    int pixels;
    NSUInteger groupsFirst;
    NSUInteger groupsLength;
    NSUInteger visibleFirst;
    NSUInteger visibleLength;

    bool operator==(const ArtPlanInputs &) const = default;
};

@interface SimPlaylistController () <SimPlaylistViewDelegate, SimPlaylistContextMenuHost, SimPlaylistColumnsHost> {
    // Held for the panel's lifetime: menu items target it, and execute_by_id needs its
    // stored manager after the menu has closed.
    SimPlaylistContextMenu *_contextMenu;
    // The column list, the header bar's delegate, and row formatting.
    SimPlaylistColumnsController *_columnsController;
    // The settings as last loaded, in -loadView and -handleSettingsChanged:. A detection job
    // gets what it needs from it by value, so no worker reads config.
    simplaylist::SimPlaylistSettings _settings;
    // Blur layer behind the header and scroll view while glass mode is on.
    // A subview of the controller's permanent root view — see
    // -updateGlassEffectView: for why the root is never replaced.
    NSVisualEffectView *_glassEffectView;
    // Selection holder — drives Selection Properties (sections=metadata) panel
    ui_selection_holder::ptr _selectionHolder;
    // Row decorator providers (intake doc 04 Part A). nil when zero providers
    // are registered — the guard for the whole decoration path.
    DecorationCoordinator *_decorationCoordinator;
    // Last row range handed to the coordinator; only newly entered rows are
    // index-mapped each draw. Reset on invalidation/mapping changes.
    NSRange _decorPreparedRange;
    // Per panel: there can be several at once, and one's rebuild mustn't cancel another's
    // detection. What it's running doesn't keep this controller alive.
    simplaylist::GroupDetectionService _detector;
    // Stateless, and how every number below is looked up.
    simplaylist::SdkPlaylistHost _host;
    // Stateless. Where a position outlasts the session.
    simplaylist::ConfigAnchorStore _anchorStore;
    // Stateless. The process's layout cache and its metadb epoch.
    simplaylist::CacheLayoutStore _layoutStore;
    // What the session reaches the clip view, the rows and the panel's own work through.
    SimPlaylistPanelSide _panel;
    // The list on screen: which playlist, its groups, the work out for it and where its viewport lands. Made in
    // -init, never null after.
    std::unique_ptr<simplaylist::PlaylistViewportSession> _session;

    // What this panel has told the art cache it wants, and what that was worked out from. 0 until it
    // first asks. See docs/ART_LOADING.md.
    uint64_t _artPanel;
    std::optional<ArtPlanInputs> _artPlan;
    NSSet<NSString *> *_artVisibleCovers;  // In view at that plan, whether they needed a load or not
    BOOL _artPlanStale;   // A draw found a key neither held nor wanted, so a new plan is on its way
    BOOL _artPanelClosed;
    simplaylist::art::ArtSizeHold _artSizeHold;  // Whether the size may ask yet

    // Between the scroll view's will-start and did-end live scroll notifications: a gesture's or a scroller's (S23).
    BOOL _liveScrolling;
    // While an answer waits for the knob: looks for the button up without relying on the did-end coming (FX4).
    NSTimer *_knobWatch;
#if SIMPLAYLIST_PROBE
    BOOL _probeKnobHeld;  // The knob trial's stand-in for a held knob: -probeSetKnobHeld:
#endif
}
@property (nonatomic, strong) SimPlaylistView *playlistView;
@property (nonatomic, strong) SimPlaylistHeaderBar *headerBar;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, assign) BOOL artRedrawScheduled;  // Album-art redraw batching flag (16 ms window)

- (void)pushGroupDurationsOf:(const simplaylist::GroupLayout &)raw;
- (void)pushDisplayLayoutOf:(const simplaylist::GroupLayout &)raw estimatedK:(size_t)estimatedK;
- (void)refreshSelectionTracking;
- (NSInteger)currentPlaylistIndex;
@end

@implementation SimPlaylistController

#pragma mark - Lifecycle

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _columnsController = [[SimPlaylistColumnsController alloc] initWithHost:self];
        _contextMenu = [[SimPlaylistContextMenu alloc] initWithHost:self];
        _panel.bind(self);
        _session = std::make_unique<simplaylist::PlaylistViewportSession>(_host, _anchorStore, _layoutStore, _detector,
                                                                          _panel, _panel, _panel);
    }
    return self;
}

- (void)loadView {
    SPL_BEGIN(load_view);
    _settings = simplaylist::loadSettings();
    const BOOL glassBackground = _settings.glass;
    fb2k_ui::SizeVariant headerSize = static_cast<fb2k_ui::SizeVariant>(_settings.headerBarSize);
    fb2k_ui::AccentMode accentMode = static_cast<fb2k_ui::AccentMode>(_settings.accentMode);

    // The root view is created once and kept for the controller's lifetime;
    // glass mode is a blur layer added beneath the content, not a different
    // root. See -updateGlassEffectView:.
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    container.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.view = container;

    // Header height from shared UIStyles
    CGFloat headerHeight = fb2k_ui::headerHeight(headerSize);
    CGFloat containerHeight = 300;

    // Create header bar at TOP (in non-flipped view, y increases upward)
    _headerBar = [[SimPlaylistHeaderBar alloc] initWithFrame:NSMakeRect(0, containerHeight - headerHeight, 400, headerHeight)];
    _headerBar.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    _headerBar.headerSize = headerSize;
    _headerBar.accentMode = accentMode;
    _headerBar.glassBackground = glassBackground;
    [container addSubview:_headerBar];

    // Create scroll view BELOW header (from y=0 to y=containerHeight-headerHeight)
    _scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 400, containerHeight - headerHeight)];
    _scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _scrollView.hasVerticalScroller = YES;
    _scrollView.hasHorizontalScroller = YES;
    _scrollView.autohidesScrollers = YES;
    _scrollView.borderType = NSNoBorder;
    _scrollView.wantsLayer = YES;  // Enable smooth scrolling optimizations

    // Create playlist view
    _playlistView = [[SimPlaylistView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    _playlistView.delegate = self;
    [_columnsController attachHeaderBar:_headerBar
                                   view:_playlistView
                             scrollView:_scrollView];
    _playlistView.wantsLayer = YES;  // Layer backing for smooth drawing
    // Row height, header style and spacing come from the settings here, the same
    // as after a settings change. commonInit has only plain defaults, so without
    // this Compact and Large users would get 22 pt rows after every launch.
    [_playlistView applySettings:_settings];

    // Configure scroll view and set document view
    _scrollView.documentView = _playlistView;
    fb2k_ui::configureScrollViewForGlass(_scrollView, glassBackground);
    [container addSubview:_scrollView];
    [self updateGlassEffectView:glassBackground];

    // Observe scroll changes to sync header
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(scrollViewDidScroll:)
                                                 name:NSViewBoundsDidChangeNotification
                                               object:_scrollView.contentView];
    _scrollView.contentView.postsBoundsChangedNotifications = YES;

    // A drag of the scroller's knob, for what detection sends back meanwhile (S23).
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(liveScrollWillStart:)
                                                 name:NSScrollViewWillStartLiveScrollNotification
                                               object:_scrollView];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(liveScrollDidEnd:)
                                                 name:NSScrollViewDidEndLiveScrollNotification
                                               object:_scrollView];

    // Observe frame changes for auto-resize columns
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(scrollViewFrameDidChange:)
                                                 name:NSViewFrameDidChangeNotification
                                               object:_scrollView];
    _scrollView.postsFrameChangedNotifications = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(clipViewFrameDidChange:)
                                                 name:NSViewFrameDidChangeNotification
                                               object:_scrollView.contentView];
    _scrollView.contentView.postsFrameChangedNotifications = YES;

    // Observe settings changes from preferences. The controller is the sole
    // observer for the whole panel: it drives [_playlistView applySettings:]
    // explicitly rather than letting the view register alongside it and relying
    // on notification delivery order (see the note in SimPlaylistView.mm). Both
    // names land in one handler, which goes by what differs.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleSettingsChanged:)
                                                 name:SimPlaylistSettingsChangedNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleSettingsChanged:)
                                                 name:SimPlaylistRedrawNeededNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(artDidChange:)
                                                 name:SimPlaylistArtChangedNotification
                                               object:nil];

    // Row decorator providers (intake doc 04 Part A): enumerate once at panel
    // init. With zero providers the coordinator is nil, decorationsEnabled
    // stays NO and the draw path is untouched.
    __weak typeof(self) weakSelf = self;
    _decorPreparedRange = NSMakeRange(NSNotFound, 0);
    _decorationCoordinator = [DecorationCoordinator coordinatorWithInvalidationHandler:^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_decorPreparedRange = NSMakeRange(NSNotFound, 0);
        // All of it: a provider's change is everywhere, a layer keeps what it drew, and a hidden panel has no
        // visible rect. What's out of view draws when it comes back, and nothing draws before that.
        [strongSelf.playlistView setNeedsDisplay:YES];
    }];
    if (_decorationCoordinator) {
        // View and header bar must agree or columns misalign against headers
        const CGFloat gutterWidth = 16;
        _playlistView.decorationGutterWidth = gutterWidth;
        _playlistView.decorationsEnabled = YES;
        _headerBar.decorationGutterWidth = gutterWidth;
    }

    // Register for callbacks
    SimPlaylistCallbackManager_registerController(self);

    // Initial data load
    [self rebuildFromPlaylist];

    // Start selection tracking so Selection Properties (sections=metadata) reflects this view
    [self refreshSelectionTracking];

    // Auto-resize columns to fit view
    [_columnsController refit];
    SPL_END(load_view);
}

- (void)scrollViewDidScroll:(NSNotification *)notification {
    // Sync header bar horizontal scroll with content
    NSClipView *clipView = _scrollView.contentView;
    [_headerBar setScrollOffset:clipView.bounds.origin.x];
    [_playlistView markArtColumnOutsideView];
    // The background builder waits a few seconds after the last of these (N1).
    simplaylist::backgroundBuilderNoteActivity();
    SPL_ON_SCROLL(_playlistView);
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

- (void)scrollViewFrameDidChange:(NSNotification *)notification {
    SPL_SCOPE(frame_cb);
    [_columnsController refit];
}

- (void)clipViewFrameDidChange:(NSNotification *)notification {
    SPL_SCOPE(frame_cb);
    [_columnsController refitIfClipWidthChanged];
    // A bounds notification doesn't come for a size the frame brought, and what's in view has changed all the same.
    [_playlistView markArtColumnOutsideView];
}

// Add or remove the blur layer behind the header and scroll view.
//
// This used to build a new NSVisualEffectView or NSView, move the header and
// scroll view into it, and assign it to self.view. -[NSViewController setView:]
// does not re-parent: the host's split and tab containers kept displaying the
// old root, now emptied of its subviews, so toggling Glass background blanked
// every panel until restart — the opposite of the live toggle it announced.
// Adding and removing a background subview under a permanent root is the
// pattern the waveform seekbar uses, and it needs no cooperation from the host.
- (void)updateGlassEffectView:(BOOL)glass {
    if (glass == (_glassEffectView != nil)) return;

    if (glass) {
        // Shared helper, so the material and blending match the other
        // components' glass mode.
        _glassEffectView = (NSVisualEffectView *)fb2k_ui::createGlassContainer(self.view.bounds);
        _glassEffectView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self.view addSubview:_glassEffectView positioned:NSWindowBelow relativeTo:nil];
    } else {
        [_glassEffectView removeFromSuperview];
        _glassEffectView = nil;
    }
}

// A change costs what differs, whichever notification brought it: a redraw, a derive from
// the raw layout, or detection. No difference, no work.
- (void)handleSettingsChanged:(NSNotification *)notification {
    simplaylist::runGuarded("Settings change", ^{
        // Not one of the settings: the art size can pull it wider, and a gesture here may be
        // ahead of what's stored.
        [_columnsController applyStoredGroupColumnWidth];

        const simplaylist::SimPlaylistSettings next = simplaylist::loadSettings();
        const unsigned classes = simplaylist::diffSettings(_settings, next);
        if (classes != 0) [self applySettings:next classes:classes];
        // When this is marked everything but detection is done. The probe's shots go by it,
        // since a change that needs no detection begins no rebuild.
        SPL_MARK(settings_applied, (int32_t)classes);
    });
}

- (void)applySettings:(const simplaylist::SimPlaylistSettings &)next classes:(unsigned)classes {
    // Before anything changes: the session takes the anchor, then the view takes the settings, then the
    // session does what the classes need with it.
    const std::optional<simplaylist::ScrollAnchor> anchor = _session->beginSettingsChange();

    const simplaylist::SimPlaylistSettings previous = _settings;
    _settings = next;
    [_playlistView applySettings:_settings];

    if (classes & simplaylist::kAppearance) {
        [self applyAppearanceChangedFrom:previous];
    }

    _session->endSettingsChange(anchor, classes, previous.headerBarSize != _settings.headerBarSize);
}

- (void)applyAppearanceChangedFrom:(const simplaylist::SimPlaylistSettings &)previous {
    _headerBar.accentMode = static_cast<fb2k_ui::AccentMode>(_settings.accentMode);

    if (previous.headerBarSize != _settings.headerBarSize) {
        fb2k_ui::SizeVariant headerSize = static_cast<fb2k_ui::SizeVariant>(_settings.headerBarSize);
        CGFloat headerHeight = fb2k_ui::headerHeight(headerSize);
        _headerBar.headerSize = headerSize;
        CGFloat containerHeight = self.view.bounds.size.height;
        _headerBar.frame = NSMakeRect(0, containerHeight - headerHeight, self.view.bounds.size.width, headerHeight);
        _scrollView.frame = NSMakeRect(0, 0, self.view.bounds.size.width, containerHeight - headerHeight);
        // The clip view's height moved, and a short list's document is as tall as that.
        [_playlistView reloadData];
    }

    // Handle glass background toggle without requiring restart
    [self updateGlassEffectView:_settings.glass];
    _headerBar.glassBackground = _settings.glass;
    fb2k_ui::configureScrollViewForGlass(_scrollView, _settings.glass);

    if (previous.showGroupDuration != _settings.showGroupDuration) {
        [self pushGroupDurationsOf:_session->raw()];
    }

    // The queue style is in the strings. The view has already asked for its redraw.
    [_playlistView clearFormattedValuesCache];
    [_headerBar setNeedsDisplay:YES];
}

// A running job looks at this between chunks, and one still queued as it starts. A completion on
// its way to main looks once more. At quit the shutdown gate's flag, which they all read too, stops
// what this can't reach.
- (void)cancelGroupDetection {
    _session->cancelDetection();
}

// At quit, after the saves: the list, the lookups and a held press hold the host's handles, which mustn't be
// let go of past on_quit. An answer still to come finds nothing to go by.
- (void)releaseTracksForQuit {
    _session->releaseForQuit();
    [self stopKnobWatch];
    [_playlistView dropPress];
}

- (simplaylist::GroupSpec)backgroundBuildSpec {
    return simplaylist::groupSpec(_settings);
}

- (BOOL)isIdleForBackgroundBuild {
    return _session->idleForBackgroundBuild();
}

- (void)dealloc {
    [self stopKnobWatch];
    [self cancelGroupDetection];
    [self closeArtPanel];
    // Remove notification observers
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    // Unregister from callbacks
    SimPlaylistCallbackManager_unregisterController(self);
    // Unregister decorator provider callbacks
    [_decorationCoordinator shutdown];
}

#pragma mark - Playlist Identity

// The number the host has for the playlist on screen right now. -1 if there's none or it's gone.
- (NSInteger)currentPlaylistIndex {
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    if (!current) return -1;
    const t_size index = _host.indexOf(*current);
    return index == SIZE_MAX ? -1 : (NSInteger)index;
}

#pragma mark - Playlist Data Loading (SPARSE MODEL)

// What the headers show. It's always the layout's: detection sums it off main as it reads. The view
// numbers its groups with any estimated ones in, so this comes after the push of those groups.
- (void)pushGroupDurationsOf:(const simplaylist::GroupLayout &)raw {
    const BOOL shown = _playlistView.showGroupDuration && raw.groupStarts.count > 0 &&
                       raw.groupDurations.count == raw.groupStarts.count;
    SPL_BEGIN(dur_walk);
    _playlistView.groupDurations = shown ? simplaylist::displayGroupDurations(raw.groupDurations,
                                                                              _playlistView.detectedGroupRange,
                                                                              _playlistView.groupStarts.count)
                                         : nil;
    SPL_END(dur_walk, (int32_t)raw.groupStarts.count);
}

// The active playlist, opened by the session (PlaylistViewportSession.h).
- (void)rebuildFromPlaylist {
    _session->open();
}

// Capture the current viewport position as a pixel-exact anchor: the first
// visible track's playlist index plus the pixel delta between the viewport top
// and that row's top. None when there is nothing to anchor to. The session's
// ViewportProbe::capture.
- (std::optional<simplaylist::ScrollAnchor>)captureScrollAnchor {
    if (!_scrollView || !_playlistView) return std::nullopt;
    if (_playlistView.itemCount == 0) return std::nullopt;

    NSRect visibleRect = _scrollView.contentView.bounds;
    if (visibleRect.size.height <= 0) return std::nullopt;

    NSInteger firstRow = [_playlistView rowAtPoint:NSMakePoint(0, NSMinY(visibleRect))];
    if (firstRow < 0) firstRow = 0;

    NSInteger totalRows = [_playlistView rowCount];
    if (totalRows == 0) return std::nullopt;

    // Find the first row that corresponds to an actual playlist item. The
    // offset is negative when header/padding rows sit between the viewport top
    // and that track, so the restore reveals the same header block above it.
    // Bounded scan: header + subgroup + padding blocks between the viewport top
    // and the first real track never approach this many consecutive rows.
    static const NSInteger kAnchorScanRowLimit = 50;
    for (NSInteger row = firstRow; row < totalRows && row < firstRow + kAnchorScanRowLimit; row++) {
        NSInteger playlistIndex = [_playlistView playlistIndexForRow:row];
        if (playlistIndex >= 0) {
            CGFloat offset = NSMinY(visibleRect) - [_playlistView yOffsetForRow:row];
            return simplaylist::ScrollAnchor{(size_t)playlistIndex, offset};
        }
    }

    return std::nullopt;
}

// That track's offset as -captureScrollAnchor would give it if it were the first in view. The session's
// ViewportProbe::offsetOf, asked once at each correction for its drift (D21).
- (std::optional<double>)offsetOfPlaylistIndex:(size_t)index {
    if (!_scrollView || !_playlistView) return std::nullopt;
    const NSInteger row = [_playlistView rowForPlaylistIndex:(NSInteger)index];
    if (row < 0) return std::nullopt;
    return NSMinY(_scrollView.contentView.bounds) - [_playlistView yOffsetForRow:row];
}

#pragma mark - Scroll primitives

// Scroll so the given track's row top sits `offset` pixels below the viewport
// top (offset may be negative to reveal its group header above it). The
// session's ViewportProbe::apply.
- (void)scrollToPlaylistIndex:(NSInteger)playlistIndex pixelOffset:(CGFloat)offset {
    NSInteger row = [_playlistView rowForPlaylistIndex:playlistIndex];
    if (row < 0) return;
    [self scrollViewportToY:[_playlistView yOffsetForRow:row] + offset];
}

// Scroll so the given track's row is vertically centered in the viewport.
- (void)scrollPlaylistIndexToCenter:(NSInteger)playlistIndex {
    NSInteger row = [_playlistView rowForPlaylistIndex:playlistIndex];
    if (row < 0) return;
    NSRect rowRect = [_playlistView rectForRow:row];
    CGFloat viewportHeight = _scrollView.contentView.bounds.size.height;
    [self scrollViewportToY:NSMidY(rowRect) - viewportHeight / 2.0];
}

// Absolute, clamped vertical scroll. Unlike scrollRectToVisible (minimal
// scrolling, which lets a restored anchor land at the bottom edge), this
// positions the viewport top exactly.
- (void)scrollViewportToY:(CGFloat)y {
    NSClipView *clipView = _scrollView.contentView;
    CGFloat maxY = MAX(0.0, _playlistView.frame.size.height - clipView.bounds.size.height);
    CGFloat clampedY = MAX(0.0, MIN(y, maxY));
    [clipView scrollToPoint:NSMakePoint(clipView.bounds.origin.x, clampedY)];
    [_scrollView reflectScrolledClipView:clipView];
}

// The one way the rows change, with new groups or new settings. Once, and the frame is right
// when this returns. The prepared range counts rows, so it goes with them, here and only here.
- (void)pushDisplayLayoutOf:(const simplaylist::GroupLayout &)raw estimatedK:(size_t)estimatedK {
    SPL_BEGIN(apply);
    [_playlistView applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(_settings), estimatedK)];
    _decorPreparedRange = NSMakeRange(NSNotFound, 0);
    SPL_END(apply, (int32_t)raw.groupStarts.count);
}

// The session's push. Other groups, not the same ones under new settings: group badges go by group index, which
// can now mean another group, and answers still in flight are dropped.
- (void)pushLayout:(const simplaylist::GroupLayout &)raw estimatedK:(size_t)estimatedK groupsChanged:(BOOL)groupsChanged {
    if (groupsChanged) [_decorationCoordinator noteGroupsChanged];
    [self pushDisplayLayoutOf:raw estimatedK:estimatedK];
}

- (void)storeColumnGestureForQuit {
    [_columnsController storeGroupColumnGestureForQuit];
}

- (void)persistPositionForQuit {
    _session->persistForQuit();
}

#pragma mark - The session's hooks

// An open's caches by row: queue positions go by track number, so any open can move them, not only a switch, and
// decoration bindings go by playlist position. Incremental invalidation of the formatted values is in BACKLOG.md.
- (void)rowsMayHaveMoved {
    [_playlistView clearFormattedValuesCache];
    [_columnsController invalidateQueueMap];
    [_decorationCoordinator noteIndexMappingChanged];
}

// For drag validation.
- (void)showPlaylist:(const std::optional<simplaylist::PlaylistRef> &)ref {
    if (!ref) {
        _playlistView.sourcePlaylistIndex = -1;
        _playlistView.sourcePlaylistRef = nil;
        return;
    }
    // The session shows the active playlist.
    _playlistView.sourcePlaylistIndex = (NSInteger)playlist_manager::get()->get_active_playlist();
    _playlistView.sourcePlaylistRef = @(ref->toString().c_str());
}

// An open has its rows and has landed: the host's selection, focus and playing row.
- (void)openLanded {
    SPL_BEGIN(sel_sync);
    [self syncSelectionFromPlaylist];
    SPL_END(sel_sync);

    auto pm = playlist_manager::get();
    t_size focusItem = pm->playlist_get_focus_item(pm->get_active_playlist());
    _playlistView.focusIndex = (focusItem != SIZE_MAX) ? (NSInteger)focusItem : -1;

    SPL_BEGIN(playing);
    [self updatePlayingIndicator];
    SPL_END(playing);
}

// The view now shows what art should be asked for, and no draw has asked while the position wasn't
// final. A draw can't be counted on to ask soon enough, or at all if nothing moved.
- (void)restoreDidEnd {
    [_playlistView prepareArt];
    [_playlistView setNeedsDisplay:YES];
}

- (void)scheduleSecondRunFor:(const simplaylist::PlaylistRef &)target {
    // Use weak self to avoid retain cycles and crashes if controller is deallocated
    __weak SimPlaylistController *weakSelf = self;
    const simplaylist::PlaylistRef captured = target;

    // Defer to next run loop iteration to let layout settle
    dispatch_async(dispatch_get_main_queue(), ^{
        SimPlaylistController *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_session->secondRun(captured);
    });
}

// Another playlist has opened from a host event or a flush. A pushed index means nothing in it, and selection
// tracking follows the active playlist.
- (void)activePlaylistOpened {
    g_lastPushedFocus = simplaylist::kNoPushedFocus;
    [self refreshSelectionTracking];
}

// What every edit's refresh does after its layout, as an open's tail does: rows may name other tracks, so what's
// kept by row or by index goes.
- (void)editFinished {
    [_playlistView tracksMayHaveChanged];
    [_playlistView clearFormattedValuesCache];
    [_columnsController invalidateQueueMap];
    [_decorationCoordinator noteIndexMappingChanged];
    _decorPreparedRange = NSMakeRange(NSNotFound, 0);
    [self syncSelectionFromPlaylist];
    const t_size focusItem = playlist_manager::get()->activeplaylist_get_focus_item();
    _playlistView.focusIndex = (focusItem != SIZE_MAX) ? (NSInteger)focusItem : -1;
    [self updatePlayingIndicator];
    [_playlistView reloadData];
}

// The metadb's changed tracks found in the list on screen (speed design 8.5, M11). Decorations go for those
// tracks, and only those, unless an edit's refresh has dropped them all since (L10, D42).
- (void)tracksChanged:(const simplaylist::TrackList &)tracks
          atPositions:(const std::vector<simplaylist::IndexRange> &)positions
              byTrack:(BOOL)byTrack {
    if (_decorationCoordinator && byTrack) {
        const metadb_handle_list &all = simplaylist::handlesOf(tracks);
        metadb_handle_list found;
        for (const simplaylist::IndexRange &range : positions) {
            for (size_t i = range.begin; i < range.end; i++) found.add_item(all[i]);
        }
        [_decorationCoordinator handleMetadbChanged:found];
        _decorPreparedRange = NSMakeRange(NSNotFound, 0);
    }
    [_playlistView clearFormattedValuesCache];
    [_playlistView setNeedsDisplay:YES];
}

- (void)syncSelectionFromPlaylist {
    auto pm = playlist_manager::get();
    t_size activePlaylist = pm->get_active_playlist();
    if (activePlaylist == SIZE_MAX) return;

    t_size itemCount = pm->playlist_get_item_count(activePlaylist);
    [_playlistView.selectedIndices removeAllIndexes];

    // Use batch selection query - ONE SDK call instead of N
    pfc::bit_array_bittable selectionMask(itemCount);
    pm->playlist_get_selection_mask(activePlaylist, selectionMask);

    // Iterate set bits as contiguous runs - one addIndexesInRange: per run
    // instead of one message per selected index (select-all on a large
    // playlist would otherwise send N messages).
    t_size i = selectionMask.find_first(true, 0, itemCount);
    while (i < itemCount) {
        t_size runEnd = selectionMask.find_first(false, i + 1, itemCount);
        [_playlistView.selectedIndices addIndexesInRange:NSMakeRange((NSUInteger)i, (NSUInteger)(runEnd - i))];
        i = selectionMask.find_first(true, runEnd, itemCount);
    }
}

- (void)updatePlayingIndicator {
    auto pm = playlist_manager::get();
    t_size playingPlaylist, playingItem;

    _playlistView.playingIndex = -1;
    if (pm->get_playing_item_location(&playingPlaylist, &playingItem)) {
        const NSInteger current = [self currentPlaylistIndex];
        if (current >= 0 && playingPlaylist == (t_size)current) {
            // In both flat and sparse group mode, we can use playlist index directly
            // The view will handle the row mapping
            _playlistView.playingIndex = (NSInteger)playingItem;
        }
    }
}

#pragma mark - Playlist Event Handlers

- (void)handlePlaylistSwitched {
    SPL_MARK(h_switch);
    _session->openIfDifferent();
}

// A playlist was created, removed, or the tab order was rearranged. Runs on the main queue after
// the SDK has finished mutating, so the active playlist is authoritative here.
//
// Usually the playlist on screen is still active and only its number moved, which changes nothing
// held by ref. Its position stays, and so does a restore or a center on its way. But creating and
// activating, or removing the active playlist, makes another one active, and this event comes
// before the switch: by now both have happened. Both events open it through the session, so
// whichever comes first opens the playlist and the other finds nothing to do.
- (void)handlePlaylistSetChanged {
    if (_session->current()) _playlistView.sourcePlaylistIndex = [self currentPlaylistIndex];  // drag validation
    _session->openIfDifferent();
}

// Resolve the playlist a user action should act on.
//
// A user action arrives from AppKit rather than the SDK, so it can land in the window between the
// active playlist changing and this controller being told. Every mutating delegate resolves
// through here and does nothing when the playlist on screen isn't the active one: its rows aren't
// that playlist's, so applying the action would mutate the wrong tracks. A rebuild is already on
// its way in that case.
- (BOOL)resolveActivePlaylist:(t_size *)outPlaylist {
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    if (!current) return NO;
    t_size active = playlist_manager::get()->get_active_playlist();
    if (_host.refAt(active) != current) return NO;
    if (outPlaylist) *outPlaylist = active;
    return YES;
}

// One flush of the item and metadb callbacks (PlaylistCallbacks.mm, flushPendingNow): a turn's adds,
// removes, reorders, modifies, replacements and tag updates in one go, which the session applies
// (PlaylistViewportSession::applyChanges).
- (void)applyPlaylistChanges:(const simplaylist::PlaylistChangesPtr &)changes
               changedTracks:(const std::shared_ptr<const metadb_handle_list> &)changedTracks {
    // A removal refreshed with implicit animations off, and still does. Anything else never did.
    const BOOL removed = changes->removals > 0;
    if (removed) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
    }
    _session->applyChanges(*changes, changedTracks ? simplaylist::makeChangedTracks(changedTracks) : nullptr);
    if (removed) [CATransaction commit];
}

- (void)handleSelectionChanged {
    // Always sync from the SDK. A previous generation-counter optimization
    // skipped "our own" changes here, but it leaked: pushing a selection that
    // matches pm's current state fires NO callback, leaving a generation
    // pending that swallowed the NEXT external change (e.g. Focus Playing Now
    // appearing to do nothing while stale albums stayed highlighted). The
    // sync is a cheap batch mask read; self-initiated changes are visual
    // no-ops because pm already holds exactly what the view shows.
    [self syncSelectionFromPlaylist];
    [_playlistView setNeedsDisplay:YES];
}

- (void)handleFocusChanged:(NSInteger)fromPlaylistIndex to:(NSInteger)toPlaylistIndex {
    SPL_MARK(h_focus, (int32_t)toPlaylistIndex);
    // A panel's focus push echoes back here, in every panel. The panel that pushed
    // ignores it: the echo is late, so under key repeat the view is already ahead
    // of it, and it must not scroll, since a group click focuses the group's first
    // track, which can be far above the click. Other panels take the focus and
    // stay put. Any other index came from outside (another component, Delete, a
    // drop), so forget the push and reveal it; panels later in this fan-out then
    // see nothing pushed, which they treat the same way.
    simplaylist::FocusEchoAction action =
        simplaylist::focusEchoAction(g_lastPushedFocus, g_lastFocusPusher == self, toPlaylistIndex);
    if (action == simplaylist::FocusEchoAction::Ignore) return;

    _playlistView.focusIndex = toPlaylistIndex;
    if (action == simplaylist::FocusEchoAction::SetAndScroll) {
        g_lastPushedFocus = simplaylist::kNoPushedFocus;
        if (toPlaylistIndex >= 0) {
            NSInteger row = [_playlistView rowForPlaylistIndex:toPlaylistIndex];
            if (row >= 0) {
                [_playlistView scrollRowToVisible:row];
            }
        }
    }
    [_playlistView setNeedsDisplay:YES];
}

#pragma mark - Playback Event Handlers

- (void)handlePlaybackNewTrack:(metadb_handle_ptr)track {
    // Clear cached column values so %isplaying%-based columns (e.g. ">" in the Playing
    // column) are re-evaluated for the new track rather than showing stale results.
    [_playlistView clearFormattedValuesCache];
    [self updatePlayingIndicator];
    [self refreshSelectionTracking];
}

- (void)handlePlaybackStopped {
    [_playlistView clearFormattedValuesCache];
    _playlistView.playingIndex = -1;
}

- (void)refreshSelectionTracking {
    // Acquire holder lazily (once), then restart tracking each time.
    // set_playlist_selection_tracking() auto-follows the active playlist's selection,
    // keeping Selection Properties (sections=metadata) in sync after playlist switches.
    // Tracking can end if another component calls a set method on its own holder, so we
    // re-call here on every playlist switch and new-track event to reclaim it.
    if (!_selectionHolder.is_valid()) {
        auto mgr = ui_selection_manager::tryGet();
        if (mgr.is_valid()) {
            _selectionHolder = mgr->acquire();
        }
    }
    if (_selectionHolder.is_valid()) {
        _selectionHolder->set_playlist_selection_tracking();
    }
}

#pragma mark - Queue Event Handlers

- (void)handleQueueChanged {
    [_columnsController invalidateQueueMap];
}

#pragma mark - SimPlaylistViewDelegate

- (void)playlistView:(SimPlaylistView *)view selectionDidChange:(NSIndexSet *)selectedPlaylistIndices {
    // Sync selection back to playlist_manager
    // SDK calls must be on main thread - callbacks trigger UI updates in fb2k core

    // Copy indices and capture current playlist for the async block
    NSIndexSet *indicesCopy = [selectedPlaylistIndices copy];
    // The indices belong to the playlist on screen, which can trail the active
    // one; pushing them into a different playlist would select arbitrary rows
    // there.
    t_size activePlaylist;
    if (![self resolveActivePlaylist:&activePlaylist]) return;
    auto pm = playlist_manager::get();

    t_size itemCount = pm->playlist_get_item_count(activePlaylist);
    if (itemCount == 0) return;
    const simplaylist::PlaylistRef selectedIn = *_session->current();

    // Deferred one runloop turn (SDK calls must be on the main thread)
    __weak SimPlaylistController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        // Re-validate after the hop: a switch or an add/remove in between means
        // the captured indices no longer name the same tracks. A tab moving doesn't
        // change that, so the playlist's number is looked up again.
        SimPlaylistController *strongSelf = weakSelf;
        t_size stillActive;
        if (!strongSelf || ![strongSelf resolveActivePlaylist:&stillActive] ||
            strongSelf->_session->current() != selectedIn || pm->playlist_get_item_count(stillActive) != itemCount) {
            return;
        }

        // Build new state bit array directly from NSIndexSet - O(selection count)
        __block bit_array_bittable newState(itemCount);

        // Mark new selections
        [indicesCopy enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
            if (idx < itemCount) {
                newState.set((t_size)idx, true);
            }
        }];

        // Push focus with the selection, or the next rebuild reads the host's
        // old focus back over the view's. Read after the hop, not before it:
        // Cmd+click sets focus only after notifying.
        NSInteger focus = strongSelf.playlistView.focusIndex;
        if (focus >= 0 && (t_size)focus < itemCount &&
            pm->playlist_get_focus_item(stillActive) != (t_size)focus) {
            g_lastPushedFocus = focus;
            g_lastFocusPusher = strongSelf;
            pm->playlist_set_focus_item(stillActive, (t_size)focus);
        }

        pm->playlist_set_selection(stillActive, bit_array_true(), newState);
    });
}

// The handle at that index in the playlist on screen, only while it's the active one, as a user action's rows are
// only that playlist's then. At a rebuild that's a switch the playlist on screen isn't active any more, so a press
// held across it goes.
- (id)playlistView:(SimPlaylistView *)view trackAtPlaylistIndex:(NSInteger)playlistIndex {
    t_size playlist;
    if (playlistIndex < 0 || ![self resolveActivePlaylist:&playlist]) return nil;
    metadb_handle_ptr handle;
    if (!playlist_manager::get()->playlist_get_item_handle(handle, playlist, (t_size)playlistIndex)) return nil;
    SimPlaylistPressedTrack *track = [[SimPlaylistPressedTrack alloc] init];
    track->ref = *_session->current();
    track->handle = handle;
    return track;
}

- (void)playlistView:(SimPlaylistView *)view didDoubleClickRow:(NSInteger)row {
    t_size activePlaylist;
    if (![self resolveActivePlaylist:&activePlaylist]) return;

    auto pm = playlist_manager::get();

    // Get playlist index using the view's row mapping
    NSInteger playlistIndex = [view playlistIndexForRow:row];
    if (playlistIndex < 0) return;  // Header row or invalid

    bool preserveQueue = simplaylist_config::getConfigBool(
        simplaylist_config::kDoubleClickPreservesQueue,
        simplaylist_config::kDefaultDoubleClickPreservesQueue);

    if (preserveQueue && pm->queue_get_count() > 0) {
        // Save queue, play track (flushes queue), restore queue next run loop
        pfc::list_t<t_playback_queue_item> savedQueue;
        pm->queue_get_contents(savedQueue);

        pm->playlist_execute_default_action(activePlaylist, playlistIndex);

        // Restore after default action's async flush completes
        dispatch_async(dispatch_get_main_queue(), ^{
            auto pm2 = playlist_manager::get();
            for (t_size i = 0; i < savedQueue.get_count(); i++) {
                const auto& item = savedQueue[i];
                // Playlists can mutate between capture and this turn; re-validate
                // the saved location (and that it still holds the same track)
                // before replaying it, else fall back to the handle.
                bool locationValid = false;
                if (item.m_playlist != pfc_infinite &&
                    item.m_playlist < pm2->get_playlist_count() &&
                    item.m_item < pm2->playlist_get_item_count(item.m_playlist)) {
                    metadb_handle_ptr current;
                    locationValid = pm2->playlist_get_item_handle(current, item.m_playlist, item.m_item)
                        && current == item.m_handle;
                }
                if (locationValid)
                    pm2->queue_add_item_playlist(item.m_playlist, item.m_item);
                else
                    pm2->queue_add_item(item.m_handle);
            }
        });
    } else {
        pm->playlist_execute_default_action(activePlaylist, playlistIndex);
    }
}

- (void)playlistView:(SimPlaylistView *)view requestContextMenuForRows:(NSIndexSet *)playlistIndices atPoint:(NSPoint)point {
    t_size activePlaylist;
    if (![self resolveActivePlaylist:&activePlaylist]) return;

    auto pm = playlist_manager::get();
    t_size itemCount = pm->playlist_get_item_count(activePlaylist);

    // Collect indices to array first (can't modify C++ objects in blocks)
    NSMutableArray<NSNumber *> *indices = [NSMutableArray array];
    [playlistIndices enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        if (idx < itemCount) {
            [indices addObject:@(idx)];
        }
    }];

    // Now collect handles
    metadb_handle_list handles;
    for (NSNumber *num in indices) {
        metadb_handle_ptr handle;
        if (pm->playlist_get_item_handle(handle, activePlaylist, (t_size)[num integerValue])) {
            handles.add_item(handle);
        }
    }

    if (handles.get_count() == 0) return;

    // Build context menu
    [_contextMenu showForHandles:handles atPoint:point inView:view];
}

- (void)playlistViewDidRequestRemoveSelection:(SimPlaylistView *)view {
    [self removeSelectedTracks];
}

// Remove the currently selected tracks from the active playlist. Shared by the
// context-menu "Remove" item and the Delete key. Removal is performed directly
// against the playlist (reliable across UI ports); we also commit the view
// selection to the core first so foobar2000's own "Edit / Selection / Remove"
// command and its shortcut operate on exactly the same tracks when invoked.
- (void)removeSelectedTracks {
    SimPlaylistView *view = _playlistView;
    // Empty selection: nothing to remove. Without this guard, lastIndex in
    // removeSelectedTracksFromView: returns NSNotFound and the focus-recalculation
    // loop runs ~2^63 times, freezing the app.
    if (!view || view.selectedIndices.count == 0) return;

    // selectedIndices are row numbers in the playlist on screen. If the active
    // playlist has moved on and the panel has not caught up yet, removing them
    // from the active one would delete unrelated tracks from another playlist.
    t_size activePlaylist;
    if (![self resolveActivePlaylist:&activePlaylist]) return;
    auto pm = playlist_manager::get();

    // Keep the core's active-playlist selection in sync with what's highlighted
    // here (the view normally syncs asynchronously) so the native
    // "Edit / Selection / Remove" command targets the same tracks.
    t_size itemCount = pm->playlist_get_item_count(activePlaylist);
    __block bit_array_bittable selMask(itemCount);
    [view.selectedIndices enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        if (idx < itemCount) selMask.set((t_size)idx, true);
    }];
    pm->playlist_set_selection(activePlaylist, pfc::bit_array_true(), selMask);

    [self removeSelectedTracksFromView:view];
}

- (void)removeSelectedTracksFromView:(SimPlaylistView *)view {
    t_size activePlaylist;
    if (![self resolveActivePlaylist:&activePlaylist]) return;
    auto pm = playlist_manager::get();

    // Check if playlist is locked
    if (pm->playlist_lock_is_present(activePlaylist)) {
        t_uint32 lockMask = pm->playlist_lock_get_filter_mask(activePlaylist);
        if (lockMask & playlist_lock::filter_remove) {
            console::info("[SimPlaylist] Cannot remove items - playlist is locked");
            return;
        }
    }

    // Create undo point
    pm->playlist_undo_backup(activePlaylist);

    // Build removal mask from selected playlist indices
    // Note: selectedIndices contains playlist indices directly (not row indices)
    t_size itemCount = pm->playlist_get_item_count(activePlaylist);
    __block bit_array_bittable mask(itemCount);
    __block t_size removedCount = 0;

    [view.selectedIndices enumerateIndexesUsingBlock:^(NSUInteger playlistIndex, BOOL *stop) {
        if (playlistIndex < itemCount) {
            mask.set((t_size)playlistIndex, true);
            removedCount++;
        }
    }];

    // The view selection can be stale relative to the playlist - out-of-range
    // indices are dropped above, so derive all counts from what actually goes
    // into the mask (itemCount - selectedIndices.count could wrap otherwise).
    if (removedCount == 0) return;

    // The focus set below can equal the last pushed index, and it has to read as
    // external so the list scrolls to it.
    g_lastPushedFocus = simplaylist::kNoPushedFocus;

    // Calculate new focus position BEFORE removal
    // Focus should move to the next item after the last selected, or previous if at end
    NSInteger lastSelectedIndex = (NSInteger)[view.selectedIndices lastIndex];
    NSInteger firstSelectedIndex = (NSInteger)[view.selectedIndices firstIndex];
    if ((t_size)lastSelectedIndex >= itemCount) lastSelectedIndex = (NSInteger)itemCount - 1;
    t_size newItemCount = itemCount - removedCount;

    t_size newFocusIndex = SIZE_MAX;
    if (newItemCount > 0) {
        // Try to focus the item that will be at the position after the last selected item
        // After removal, items shift down, so next item after lastSelected becomes lastSelected - (items removed before it)
        t_size itemsRemovedBeforeLast = 0;
        for (t_size i = 0; i < (t_size)lastSelectedIndex; i++) {
            if (mask.get(i)) itemsRemovedBeforeLast++;
        }
        // The item after lastSelectedIndex (if it exists) will be at position: lastSelectedIndex - itemsRemovedBeforeLast
        // But we need to check if there IS an item after lastSelectedIndex
        if ((t_size)(lastSelectedIndex + 1) < itemCount) {
            // There's an item after - it will move to this position
            newFocusIndex = (t_size)lastSelectedIndex - itemsRemovedBeforeLast;
        } else {
            // No item after - focus the item before first selected (which is firstSelectedIndex - 1)
            // After removal, that item's position is: (firstSelectedIndex - 1) - (items removed before it) = firstSelectedIndex - 1
            // Since nothing is removed before firstSelectedIndex, the position stays the same
            if (firstSelectedIndex > 0) {
                newFocusIndex = (t_size)(firstSelectedIndex - 1);
            } else {
                // Everything was at the start, focus first remaining item
                newFocusIndex = 0;
            }
        }
        // Clamp to valid range
        if (newFocusIndex >= newItemCount) {
            newFocusIndex = newItemCount - 1;
        }
    }

    // Remove items
    pm->playlist_remove_items(activePlaylist, mask);

    // Set focus to calculated position (also selects it)
    if (newFocusIndex != SIZE_MAX && newItemCount > 0) {
        pm->playlist_set_focus_item(activePlaylist, newFocusIndex);
        // Select only the focused item
        pm->playlist_set_selection(activePlaylist, pfc::bit_array_true(), pfc::bit_array_one(newFocusIndex));
    }
}

#pragma mark - SimPlaylistContextMenuHost

- (BOOL)contextMenuResolvePlaylist:(t_size *)outPlaylist {
    return [self resolveActivePlaylist:outPlaylist];
}

- (void)contextMenuRemoveSelection {
    [self removeSelectedTracks];
}

- (void)contextMenuCenterPlaylistIndex:(NSInteger)index inPlaylist:(t_size)playlist {
    const std::optional<simplaylist::PlaylistRef> target = _host.refAt(playlist);
    if (!target) return;
    // Centred at once if it's on screen, otherwise once the target playlist has opened, ahead of its saved anchor.
    // The index is the playing item's, which the menu has checked is in the list.
    if (_session->requestCenter(*target, (size_t)index)) playlist_manager::get()->set_active_playlist(playlist);
}

- (DecorationCoordinator *)contextMenuDecorationCoordinator {
    return _decorationCoordinator;
}

#pragma mark - SimPlaylistColumnsHost

- (void)columnsControllerDidChangeColumns:(SimPlaylistColumnsController *)controller {
    [_playlistView clearFormattedValuesCache];
    [_playlistView setNeedsDisplay:YES];
}

- (NSInteger)columnsControllerCurrentPlaylist:(SimPlaylistColumnsController *)controller {
    return [self currentPlaylistIndex];
}

#pragma mark - Album Art

// No art is asked for on these: each group in view would go out to a server or spin up a disc.
static BOOL isRemotePath(const char *path) {
    if (!path) return NO;
    return (strncmp(path, "http://", 7) == 0 ||
            strncmp(path, "https://", 8) == 0 ||
            strncmp(path, "ftp://", 6) == 0 ||
            strncmp(path, "cdda://", 7) == 0 ||
            strncmp(path, "mms://", 6) == 0 ||
            strncmp(path, "rtsp://", 7) == 0);
}

// Memory only, on the draw path. What needs loading was asked for in -prepareArtForGroupRange:, which
// comes first in the same draw. A key that isn't wanted here anyway is one that has lapsed since, such
// as a retry that's due or an image that's been evicted, or a track swapped under the same number. It
// gets a new plan after this draw, with nothing for that to draw, so this can't loop.
//
// The cover at another size stands in for one at the right size, so a change of size doesn't blink. One
// from before its track changed stands in for its own new image in the same way.
- (NSImage *)playlistView:(SimPlaylistView *)view albumArtForGroupAtPlaylistIndex:(NSInteger)playlistIndex {
    if (playlistIndex < 0) return nil;
    t_size activePlaylist;
    if (![self resolveActivePlaylist:&activePlaylist]) return nil;

    auto pm = playlist_manager::get();

    metadb_handle_ptr handle;
    if (!pm->playlist_get_item_handle(handle, activePlaylist, (t_size)playlistIndex)) {
        return nil;
    }

    const char *path = handle->get_path();

    if (isRemotePath(path)) {
        return nil;  // Just show placeholder for remote files
    }

    // nil on invalid UTF-8. No plan asks for these, as an answer couldn't be announced.
    if (![NSString stringWithUTF8String:path]) return nil;
    AlbumArtCache *cache = [AlbumArtCache sharedCache];
    const int pixels = view.artPixels;
    const std::string cover = simplaylist::art::artStoreKey(path, handle->get_subsong_index());
    const std::string cacheKey = simplaylist::art::artSizeKey(cover, pixels);
    NSImage *cached = [cache cachedImageForKey:cacheKey];
    if (cached && ![cache isKeyOutOfDate:cacheKey]) {
        return cached;
    }

    // Check if already known to have no image, ahead of the walk over every size, as this is per draw. For one
    // known to have none, there's nothing to find at another size. One only waiting for its next try still shows
    // what it has at another size.
    if ([cache hasNoImageForCover:cover]) {
        if (cached || [cache hasConfirmedNoArtForCover:cover]) return cached;
        return [cache standInImageForCover:cover pixels:pixels];
    }

    // A size that's still changing isn't owed anything yet.
    if (!_artPlanStale && !_artPanelClosed && !_artSizeHold.holding() && !simplaylist::hostIsShuttingDown() &&
        ![cache isKey:cacheKey wantedByPanel:_artPanel]) {
        _artPlanStale = YES;
        // A restore pending asks when it ends.
        if (!_session->restorePending()) {
            __weak SimPlaylistController *weakSelf = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                SimPlaylistController *strongSelf = weakSelf;
                [strongSelf.playlistView prepareArt];
            });
        }
    }

    // Always return placeholder while loading to prevent blink
    // (previously returned nil for first-time loads, causing flash when image appeared)
    return cached ?: [cache standInImageForCover:cover pixels:pixels] ?: [AlbumArtCache placeholderImage];
}

// A plan holds until one of these changes. Most draws change none, so it's what most of them cost.
- (void)playlistView:(SimPlaylistView *)view
    prepareArtForGroupRange:(NSRange)groups
          visibleGroupRange:(NSRange)visibleGroups
           layoutGeneration:(uint64_t)layoutGeneration {
    if (_artPanelClosed || simplaylist::hostIsShuttingDown()) return;

    const int pixels = view.artPixels;
    if ([self artSizeIsHoldingAt:pixels]) return;

    // Until a restore has run, this is the wrong place in the list, and its art isn't what's wanted.
    if (_session->restorePending()) return;

    AlbumArtCache *cache = [AlbumArtCache sharedCache];
    const ArtPlanInputs inputs{_session->current(), layoutGeneration, cache.generation, pixels,
                               groups.location, groups.length, visibleGroups.location, visibleGroups.length};
    if (!_artPlanStale && _artPlan == inputs) return;

    // Nothing to work from until the rebuild that's on its way.
    t_size activePlaylist = 0;
    if (groups.length > 0 && ![self resolveActivePlaylist:&activePlaylist]) return;

    SPL_BEGIN(art_plan);
    auto pm = playlist_manager::get();
    NSArray<NSNumber *> *starts = _playlistView.groupStarts;
    std::vector<ArtWant> visible;
    std::vector<ArtWant> overscan;
    NSMutableSet<NSString *> *visibleCovers = [NSMutableSet setWithCapacity:visibleGroups.length];

    const auto ask = [&](NSUInteger group, std::vector<ArtWant> &list, bool inView) {
        if (group >= starts.count) return;
        metadb_handle_ptr handle;
        if (!pm->playlist_get_item_handle(handle, activePlaylist, (t_size)starts[group].integerValue)) return;
        const char *path = handle->get_path();
        if (isRemotePath(path)) return;
        const std::string cover = simplaylist::art::artStoreKey(path, handle->get_subsong_index());
        NSString *announced = [NSString stringWithUTF8String:cover.c_str()];
        if (!announced) return;
        if (inView) [visibleCovers addObject:announced];
        std::string key = simplaylist::art::artSizeKey(cover, pixels);
        const bool held = [cache cachedImageForKey:key] && ![cache isKeyOutOfDate:key];
        if (held || [cache hasNoImageForCover:cover]) return;
        list.push_back(ArtWant{std::move(key), handle});
    };

    for (NSUInteger g = visibleGroups.location; g < NSMaxRange(visibleGroups); g++) ask(g, visible, true);
    // Below first, as that's the way a list is read. Then above, nearest first.
    for (NSUInteger g = NSMaxRange(visibleGroups); g < NSMaxRange(groups); g++) ask(g, overscan, false);
    for (NSUInteger g = visibleGroups.location; g > groups.location; g--) ask(g - 1, overscan, false);

    [[maybe_unused]] const int32_t visibleCount = (int32_t)visible.size();
    [[maybe_unused]] const int32_t overscanCount = (int32_t)overscan.size();
    if (_artPanel == 0) _artPanel = [cache newPanel];
    [cache setWantedVisible:std::move(visible) overscan:std::move(overscan) forPanel:_artPanel];
    _artPlan = inputs;
    _artVisibleCovers = visibleCovers;
    _artPlanStale = NO;
    SPL_END(art_plan, visibleCount, overscanCount);
}

// Every draw comes through here first, so this is where a change of size is seen. While it's holding the panel
// asks for nothing, and draws what any other size has. Once it has held, one redraw makes the plan: it's what
// brings a draw after the last step of a slider, as nothing else would.
- (BOOL)artSizeIsHoldingAt:(int)pixels {
    const double left = _artSizeHold.draw(pixels, [NSProcessInfo processInfo].systemUptime);
    if (left <= 0) return NO;
    if (_artPlan) [self withdrawArtPlan];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(artSizeHeld) object:nil];
    // In common modes, as a slider's drag runs in the tracking mode.
    [self performSelector:@selector(artSizeHeld) withObject:nil afterDelay:left inModes:@[NSRunLoopCommonModes]];
    return YES;
}

- (void)artSizeHeld {
    [_playlistView setNeedsDisplay:YES];
}

// Asks for nothing until the next plan. What hadn't started for this panel is gone, and what has runs on.
- (void)withdrawArtPlan {
    _artPlan.reset();
    _artVisibleCovers = nil;
    _artPlanStale = NO;
    if (_artPanel != 0) [[AlbumArtCache sharedCache] setWantedVisible:std::vector<ArtWant>() overscan:std::vector<ArtWant>() forPanel:_artPanel];
}

- (void)closeArtPanel {
    _artPanelClosed = YES;
    if (_artPanel != 0) [AlbumArtCache removePanel:_artPanel];
    _artPanel = 0;
}

// A cover not in view draws nothing now. It may be on rows that were painted past the view, which have used
// up their mark, so what's outside the view is marked again and it shows when they come back. One this panel
// is showing may stand in for another size. With no path, there's a new plan to work out, which takes a draw,
// and any draw of the column looks up all it has in view.
- (void)artDidChange:(NSNotification *)notification {
    [_playlistView markArtColumnOutsideView];
    NSString *cover = notification.userInfo[SimPlaylistArtChangedKey];
    if (cover && ![_artVisibleCovers containsObject:cover]) return;
    if (_artRedrawScheduled) return;
    _artRedrawScheduled = YES;
    // Batches what lands together. In common modes, so covers appear while the scroll knob is held.
    [self performSelector:@selector(performDelayedRedraw)
               withObject:nil
               afterDelay:0.016
                  inModes:@[NSRunLoopCommonModes]];
}

- (void)performDelayedRedraw {
    _artRedrawScheduled = NO;
    const NSRect column = _playlistView.artColumnRectInView;
    SPL_MARK(art_redraw, NSIsEmptyRect(column) ? 0 : 1);
    [_playlistView setNeedsDisplayInRect:column];
    // A hidden view has no visible rect, so that marked nothing, and coming back brings no draw of its own. All of
    // its column is outside the view, so -artDidChange: has it marked, and it draws once when the panel's back. Not
    // for a panel hidden since that answer, whose part in view wasn't outside it then, so that's marked here.
    if (NSIsEmptyRect(column)) [_playlistView markArtColumnOutsideView];
}

- (void)playlistView:(SimPlaylistView *)view didRequestQueueTracks:(NSIndexSet *)playlistIndices {
    if (playlistIndices.count == 0) return;
    t_size playlist;
    if (![self resolveActivePlaylist:&playlist]) return;
    auto pm = playlist_manager::get();
    // The view selection can be stale relative to the playlist - skip
    // out-of-range indices, matching the other selection consumers.
    t_size itemCount = pm->playlist_get_item_count(playlist);
    [playlistIndices enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        if (idx < itemCount) {
            pm->queue_add_item_playlist(playlist, (t_size)idx);
        }
    }];
}

- (void)playlistView:(SimPlaylistView *)view didChangeGroupColumnWidth:(CGFloat)newWidth {
    [_columnsController viewDidChangeGroupColumnWidth:newWidth];
}

- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view columnValuesForPlaylistIndex:(NSInteger)playlistIndex {
    // Runs per row in the draw path, so a plain try rather than a block per row. An
    // NSException lands in catch (...) too. The view caches the empty result, so a
    // throwing row isn't formatted and thrown again on every frame.
    try {
        // Lazy load column values for a track - only called when drawing visible rows
        t_size activePlaylist = playlist_manager::get()->get_active_playlist();
        if (activePlaylist == SIZE_MAX) return nil;

        // The view caches this setting (refreshed on settings-changed notification);
        // avoid a configStore round-trip per formatted row.
        return [_columnsController valuesForIndex:playlistIndex
                                       inPlaylist:activePlaylist
                                       queueStyle:_playlistView.queueDisplayStyle];
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[SimPlaylist] Column formatting failed: " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Column formatting failed: unknown exception";
    }
    return @[];
}

#pragma mark - Row decorations (SimPlaylistViewDelegate)

// Cache-only lookups: the store is populated asynchronously by the prepare
// pass; unresolved rows render undecorated and repaint on invalidation.
// These are only reached when a decorator provider exists (view guard).

- (RowDecoration *)playlistView:(SimPlaylistView *)view rowDecorationForPlaylistIndex:(NSInteger)playlistIndex {
    return [_decorationCoordinator.store decorationForIndex:playlistIndex];
}

- (GroupDecoration *)playlistView:(SimPlaylistView *)view groupDecorationForGroupIndex:(NSInteger)groupIndex {
    SPL_NOTE_GROUP_BADGE(view, groupIndex);
    return [_decorationCoordinator.store groupDecorationForGroupIndex:groupIndex];
}

- (void)playlistView:(SimPlaylistView *)view prepareDecorationsForRowRange:(NSRange)rowRange {
    if (!_decorationCoordinator) return;
    if (NSEqualRanges(rowRange, _decorPreparedRange)) return;  // Steady state: no scroll
    const NSInteger current = [self currentPlaylistIndex];
    if (current < 0) return;

    NSArray<NSNumber *> *groupStarts = view.groupStarts;
    NSArray<NSString *> *groupHeaders = view.groupHeaders;
    NSInteger itemCount = view.itemCount;
    NSMutableIndexSet *trackIndices = [NSMutableIndexSet indexSet];

    // Only rows that newly entered the range need index mapping; rows kept
    // from the previous range are already bound (bindings reset together
    // with _decorPreparedRange on any invalidation).
    for (NSInteger row = (NSInteger)rowRange.location; row < (NSInteger)NSMaxRange(rowRange); row++) {
        if (NSLocationInRange((NSUInteger)row, _decorPreparedRange)) continue;

        if ([view isRowGroupHeader:row]) {
            // An estimated group has no members to ask a provider about, and no badge to show.
            NSInteger groupIndex = [view groupIndexForRow:row];
            if ([view isGroupDetected:groupIndex] && groupIndex < (NSInteger)groupStarts.count) {
                NSInteger start = [groupStarts[groupIndex] integerValue];
                NSInteger end = (groupIndex + 1 < (NSInteger)groupStarts.count)
                    ? [groupStarts[groupIndex + 1] integerValue] : itemCount;
                NSString *header = (groupIndex < (NSInteger)groupHeaders.count)
                    ? groupHeaders[groupIndex] : @"";
                SPL_NOTE_GROUP_PREPARE(view, groupIndex);
                [_decorationCoordinator prepareGroup:groupIndex
                                              header:header
                                          indexRange:NSMakeRange(start, end - start)
                                          inPlaylist:(t_size)current];
            }
        } else {
            NSInteger playlistIndex = [view playlistIndexForRow:row];
            if (playlistIndex >= 0) {
                [trackIndices addIndex:(NSUInteger)playlistIndex];
            }
        }
    }

    _decorPreparedRange = rowRange;
    if (trackIndices.count > 0) {
        [_decorationCoordinator prepareTrackIndices:trackIndices
                                         inPlaylist:(t_size)current];
    }
}

#pragma mark - Drag & Drop

// The playlist a drag's tracks came from, by identity: by the drop its raw index
// may name another playlist. SIZE_MAX if it is gone.
static t_size resolveDragSource(SimPlaylistDragSnapshot *snapshot) {
    return snapshot->source ? simplaylist::SdkPlaylistHost().indexOf(*snapshot->source) : SIZE_MAX;
}

// True if the playlist holds handles[k] at positions[k], for every k.
static bool handlesInPlace(t_size playlist, const std::vector<size_t> &positions, metadb_handle_list_cref handles) {
    if (positions.size() != handles.get_count()) return false;
    auto pm = playlist_manager::get();
    return simplaylist::allStillInPlace(positions, pm->playlist_get_item_count(playlist),
                                        [&](size_t k, size_t position) {
        metadb_handle_ptr item;
        return pm->playlist_get_item_handle(item, playlist, position) && item == handles[k];
    });
}

// Moves the items at sources (ascending, all in range) to before dropIndex, or
// to the end if it is out of range: permutation planned by Core/ReorderPlanner
// (pure, unit-tested).
static void reorderItems(t_size playlist, const std::vector<size_t> &sources, NSInteger dropIndex) {
    auto pm = playlist_manager::get();
    t_size itemCount = pm->playlist_get_item_count(playlist);
    size_t destIndex = (dropIndex >= 0 && (t_size)dropIndex < itemCount) ? (size_t)dropIndex : itemCount;

    std::vector<size_t> order = simplaylist::planReorder(itemCount, sources, destIndex);
    size_t adjustedDest = simplaylist::adjustedReorderDestination(sources, destIndex);

    pm->playlist_undo_backup(playlist);
    static_assert(sizeof(t_size) == sizeof(size_t), "reorder array assumes t_size == size_t");
    if (!pm->playlist_reorder_items(playlist, order.data(), itemCount)) {
        FB2K_console_formatter() << "[SimPlaylist] Reordering " << sources.size() << " dropped tracks failed";
        return;
    }

    // Set focus and selection to the moved items at their new position
    pm->playlist_set_focus_item(playlist, adjustedDest);
    pfc::bit_array_bittable selMask(itemCount);
    for (size_t i = 0; i < sources.size(); i++) {
        selMask.set(adjustedDest + i, true);
    }
    pm->playlist_set_selection(playlist, pfc::bit_array_true(), selMask);
}

// Inserts the captured handles before dropIndex, or at the end if it is out of
// range, and selects them. No re-import, so order and subsongs stay exact.
// Returns the first inserted index, or SIZE_MAX if nothing went in.
static t_size insertCapturedHandles(t_size playlist, NSInteger dropIndex, metadb_handle_list_cref handles) {
    auto pm = playlist_manager::get();
    if (pm->playlist_lock_is_present(playlist) &&
        (pm->playlist_lock_get_filter_mask(playlist) & playlist_lock::filter_add)) {
        FB2K_console_formatter() << "[SimPlaylist] Playlist drop: destination is locked";
        return SIZE_MAX;
    }

    t_size itemCount = pm->playlist_get_item_count(playlist);
    t_size insertAt = (dropIndex >= 0 && (t_size)dropIndex < itemCount) ? (t_size)dropIndex : itemCount;

    pm->playlist_undo_backup(playlist);
    pm->playlist_set_selection(playlist, pfc::bit_array_true(), pfc::bit_array_false());
    t_size first = pm->playlist_insert_items(playlist, insertAt, handles, pfc::bit_array_val(true));
    if (first == SIZE_MAX) {
        FB2K_console_formatter() << "[SimPlaylist] Inserting " << handles.get_count() << " dropped tracks failed";
        return SIZE_MAX;
    }
    pm->playlist_set_focus_item(playlist, first);
    return first;
}

// The last step of a cross-playlist Move, and the only removal a drop can make.
// The tracks are in the destination by then, so every way out of here but the
// last leaves them in both playlists: duplicates, not a wrong removal.
static void removeMovedItems(SimPlaylistDragSnapshot *snapshot, t_size dest, t_size firstInserted) {
    auto pm = playlist_manager::get();

    // The insert reported success. Read it back before taking anything away.
    std::vector<size_t> inserted(snapshot->handles.get_count());
    std::iota(inserted.begin(), inserted.end(), (size_t)firstInserted);
    const bool readBack = handlesInPlace(dest, inserted, snapshot->handles);
    SPL_MARK(move_readback, readBack ? 1 : 0, (int32_t)snapshot->handles.get_count(), (int32_t)firstInserted);
    if (!readBack) {
        FB2K_console_formatter() << "[SimPlaylist] dropped tracks not found where they were inserted; tracks copied, not moved";
        return;
    }

    // Resolved again: the insert's callbacks run other components' code.
    t_size source = resolveDragSource(snapshot);
    if (source == SIZE_MAX || source == dest ||
        !handlesInPlace(source, snapshot->indices, snapshot->handles)) {
        FB2K_console_formatter() << "[SimPlaylist] source changed during the drag; tracks copied, not moved";
        return;
    }
    if (pm->playlist_lock_is_present(source) &&
        (pm->playlist_lock_get_filter_mask(source) & playlist_lock::filter_remove)) {
        FB2K_console_formatter() << "[SimPlaylist] source is locked for removal; tracks copied, not moved";
        return;
    }

    pfc::bit_array_bittable removeMask(pm->playlist_get_item_count(source));
    for (size_t index : snapshot->indices) {
        removeMask.set(index, true);
    }
    pm->playlist_undo_backup(source);
    if (!pm->playlist_remove_items(source, removeMask)) {
        FB2K_console_formatter() << "[SimPlaylist] removing from the source failed; tracks copied, not moved";
    }
}

- (void)playlistView:(SimPlaylistView *)view didReceiveLocalDrag:(id)snapshot atRow:(NSInteger)row operation:(NSDragOperation)operation {
    if (![snapshot isKindOfClass:[SimPlaylistDragSnapshot class]]) return;
    // Removal is the last step, so an exception anywhere leaves the source intact.
    simplaylist::runGuarded("Playlist drop", ^{
        [self applyLocalDrag:snapshot inView:view atRow:row operation:operation];
    });
}

- (void)applyLocalDrag:(SimPlaylistDragSnapshot *)snapshot inView:(SimPlaylistView *)view
                 atRow:(NSInteger)row operation:(NSDragOperation)operation {
    if (snapshot->handles.get_count() == 0) return;

    t_size dest;
    if (![self resolveActivePlaylist:&dest]) return;

    auto pm = playlist_manager::get();
    const BOOL isMove = (operation == NSDragOperationMove);
    const BOOL samePlaylist = (resolveDragSource(snapshot) == dest);
    const NSInteger dropIndex = [view insertionPlaylistIndexForDropRow:row];

    if (isMove && samePlaylist) {
        if (pm->playlist_lock_is_present(dest) &&
            (pm->playlist_lock_get_filter_mask(dest) & playlist_lock::filter_reorder)) {
            return;
        }
        if (handlesInPlace(dest, snapshot->indices, snapshot->handles)) {
            reorderItems(dest, snapshot->indices, dropIndex);
            return;
        }
        // The indices would now move other tracks. Copy what was dragged instead.
        FB2K_console_formatter() << "[SimPlaylist] source changed during the drag; tracks copied, not moved";
    }

    t_size first = insertCapturedHandles(dest, dropIndex, snapshot->handles);
    if (first == SIZE_MAX) return;  // Nothing went in, so nothing may come out.

    if (isMove && !samePlaylist) {
        removeMovedItems(snapshot, dest, first);
    }
}

- (void)playlistView:(SimPlaylistView *)view didReceiveDroppedURLs:(NSArray<NSURL *> *)urls atRow:(NSInteger)row {
    [self importDroppedURLs:urls fromView:view atRow:row keepOrder:NO];
}

- (void)playlistView:(SimPlaylistView *)view didReceiveOrderedURLs:(NSArray<NSURL *> *)urls atRow:(NSInteger)row {
    [self importDroppedURLs:urls fromView:view atRow:row keepOrder:YES];
}

- (void)importDroppedURLs:(NSArray<NSURL *> *)urls fromView:(SimPlaylistView *)view
                    atRow:(NSInteger)row keepOrder:(BOOL)keepOrder {
    if (urls.count == 0) return;
    t_size activePlaylist;
    if (![self resolveActivePlaylist:&activePlaylist]) return;

    auto pm = playlist_manager::get();

    // Check if playlist is locked
    if (pm->playlist_lock_is_present(activePlaylist)) {
        t_uint32 lockMask = pm->playlist_lock_get_filter_mask(activePlaylist);
        if (lockMask & playlist_lock::filter_add) {
            return;
        }
    }

    // Convert row index to playlist index for insertion point
    NSInteger dropIdx = [view insertionPlaylistIndexForDropRow:row];
    t_size insertAt = (dropIdx >= 0) ? (t_size)dropIdx : SIZE_MAX;  // SIZE_MAX: append at end

    // Use async import to avoid crash from synchronous process_location
    simplaylist::importURLsAsync(*_session->current(), insertAt, urls, keepOrder);
}

- (void)playlistView:(SimPlaylistView *)view didReceiveDroppedLocations:(NSArray<NSString *> *)paths subsongs:(NSArray<NSNumber *> *)subsongs atRow:(NSInteger)row {
    if (paths.count == 0 || paths.count != subsongs.count) return;

    t_size activePlaylist;
    if (![self resolveActivePlaylist:&activePlaylist]) return;
    auto pm = playlist_manager::get();

    if (pm->playlist_lock_is_present(activePlaylist)) {
        t_uint32 lockMask = pm->playlist_lock_get_filter_mask(activePlaylist);
        if (lockMask & playlist_lock::filter_add) {
            return;
        }
    }

    NSInteger dropIdx = [view insertionPlaylistIndexForDropRow:row];
    t_size insertAt = (dropIdx >= 0) ? (t_size)dropIdx : SIZE_MAX;  // SIZE_MAX: append at end

    // Direct handles keep source order and exact subsongs; process_locations would expand cue sheets.
    auto db = metadb::get();
    metadb_handle_list handles;
    handles.prealloc(paths.count);
    for (NSUInteger i = 0; i < paths.count; i++) {
        handles.add_item(db->handle_create(paths[i].UTF8String, subsongs[i].unsignedIntValue));
    }

    pm->playlist_undo_backup(activePlaylist);
    pm->playlist_set_selection(activePlaylist, pfc::bit_array_true(), pfc::bit_array_false());
    t_size first = pm->playlist_insert_items(activePlaylist, insertAt, handles, pfc::bit_array_val(true));
    if (first != SIZE_MAX) {
        pm->playlist_set_focus_item(activePlaylist, first);
    } else {
        FB2K_console_formatter() << "[SimPlaylist] Inserting " << handles.get_count() << " dropped tracks failed";
    }
}

- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view
          filePathsForPlaylistIndices:(NSIndexSet *)indices
                            hostStats:(std::vector<simplaylist::HostFileStats> *)stats {
    t_size activePlaylist;
    if (![self resolveActivePlaylist:&activePlaylist]) return nil;

    auto pm = playlist_manager::get();
    t_size itemCount = pm->playlist_get_item_count(activePlaylist);

    NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithCapacity:indices.count];
    if (stats) {
        stats->clear();
        stats->reserve(indices.count);
    }

    [indices enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        if (idx < itemCount) {
            metadb_handle_ptr handle;
            if (pm->playlist_get_item_handle(handle, activePlaylist, idx)) {
                const char* path = handle->get_path();
                if (path) {
                    // nil on invalid UTF-8 — addObject:nil would throw at drag start
                    NSString *pathStr = [NSString stringWithUTF8String:path];
                    if (pathStr) {
                        [paths addObject:pathStr];
                        // What the host last saw of the file, from memory: no file access.
                        if (stats) {
                            const t_filestats seen = handle->get_filestats();
                            stats->push_back({seen.m_size, seen.m_timestamp});
                        }
                    }
                }
            }
        }
    }];

    return paths;
}

- (nullable id)playlistView:(SimPlaylistView *)view dragSnapshotForPlaylistIndices:(NSIndexSet *)indices {
    __block SimPlaylistDragSnapshot *snapshot = nil;
    simplaylist::runGuarded("Drag snapshot", ^{
        t_size playlist;
        if (![self resolveActivePlaylist:&playlist]) return;

        auto pm = playlist_manager::get();
        t_size itemCount = pm->playlist_get_item_count(playlist);

        SimPlaylistDragSnapshot *captured = [[SimPlaylistDragSnapshot alloc] init];
        captured->source = _session->current();
        captured->handles.prealloc(indices.count);
        captured->indices.reserve(indices.count);
        for (NSUInteger idx = indices.firstIndex; idx != NSNotFound; idx = [indices indexGreaterThanIndex:idx]) {
            metadb_handle_ptr handle;
            if (idx < itemCount && pm->playlist_get_item_handle(handle, playlist, idx)) {
                captured->handles.add_item(handle);
                captured->indices.push_back(idx);
            }
        }
        if (captured->handles.get_count() > 0) snapshot = captured;
    });
    return snapshot;
}

// A payload with no snapshot. Copy only: its indices name another process's
// playlists, and paths can't say which of a file's subsongs was dragged.
- (void)playlistView:(SimPlaylistView *)view didReceiveDroppedPaths:(NSArray<NSString *> *)paths atRow:(NSInteger)row {
    if (paths.count == 0) return;
    t_size destPlaylist;
    if (![self resolveActivePlaylist:&destPlaylist]) return;

    auto pm = playlist_manager::get();

    // Check if destination playlist is locked for add
    if (pm->playlist_lock_is_present(destPlaylist)) {
        t_uint32 lockMask = pm->playlist_lock_get_filter_mask(destPlaylist);
        if (lockMask & playlist_lock::filter_add) {
            FB2K_console_formatter() << "[SimPlaylist] Cross-playlist drop: destination is locked";
            return;
        }
    }

    // Convert row index to playlist index for insertion point
    NSInteger dropIdx = [view insertionPlaylistIndexForDropRow:row];
    t_size insertAt = (dropIdx >= 0) ? (t_size)dropIdx : SIZE_MAX;  // SIZE_MAX: append at end

    // Insert into destination playlist using foobar2000 native paths
    simplaylist::importFb2kPathsAsync(*_session->current(), insertAt, paths);
}

@end

// =============================================================================
// THE SESSION'S SIDE OF THE PANEL
// =============================================================================

std::optional<simplaylist::ScrollAnchor> SimPlaylistPanelSide::capture() {
    return [m_controller captureScrollAnchor];
}

void SimPlaylistPanelSide::apply(const simplaylist::ScrollAnchor &anchor) {
    [m_controller scrollToPlaylistIndex:(NSInteger)anchor.index pixelOffset:anchor.offset];
}

void SimPlaylistPanelSide::center(size_t index) {
    [m_controller scrollPlaylistIndexToCenter:(NSInteger)index];
}

double SimPlaylistPanelSide::viewportHeight() {
    return m_controller.scrollView.contentView.bounds.size.height;
}

double SimPlaylistPanelSide::screenHeight() {
    return NSScreen.mainScreen.frame.size.height;
}

double SimPlaylistPanelSide::rowHeight() {
    return m_controller.playlistView.rowHeight;
}

bool SimPlaylistPanelSide::isDragSession() {
    return m_controller.playlistView.isDragging;
}

bool SimPlaylistPanelSide::frameIsReal() {
    return m_controller.playlistView.window != nil;
}

bool SimPlaylistPanelSide::isKnobHeld() {
    return [m_controller isKnobHeld];
}

std::optional<double> SimPlaylistPanelSide::offsetOf(size_t index) {
    return [m_controller offsetOfPlaylistIndex:index];
}

void SimPlaylistPanelSide::push(const simplaylist::GroupLayout &raw, size_t estimatedK, bool groupsChanged) {
    [m_controller pushLayout:raw estimatedK:estimatedK groupsChanged:groupsChanged];
}

void SimPlaylistPanelSide::pushDurations(const simplaylist::GroupLayout &raw) {
    [m_controller pushGroupDurationsOf:raw];
}

void SimPlaylistPanelSide::reload() {
    [m_controller.playlistView reloadData];
}

void SimPlaylistPanelSide::redraw() {
    [m_controller.playlistView setNeedsDisplay:YES];
}

size_t SimPlaylistPanelSide::groupCount() {
    return m_controller.playlistView.groupStarts.count;
}

simplaylist::GroupSpec SimPlaylistPanelSide::groupSpec() {
    return [m_controller backgroundBuildSpec];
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
    [m_controller.playlistView tracksMayHaveChanged];
    simplaylist::backgroundBuilderNoteOpen(active);
}

// The outgoing playlist's art is no use now, and a restore can hold off the next plan.
void SimPlaylistPanelSide::leftPlaylist() {
    [m_controller withdrawArtPlan];
}

void SimPlaylistPanelSide::rowsMayHaveMoved() {
    [m_controller rowsMayHaveMoved];
}

void SimPlaylistPanelSide::showing(const std::optional<simplaylist::PlaylistRef> &ref) {
    [m_controller showPlaylist:ref];
}

void SimPlaylistPanelSide::landed() {
    [m_controller openLanded];
}

void SimPlaylistPanelSide::restoreEnded() {
    [m_controller restoreDidEnd];
}

void SimPlaylistPanelSide::scheduleSecondRun(const simplaylist::PlaylistRef &target) {
    [m_controller scheduleSecondRunFor:target];
}

void SimPlaylistPanelSide::activeOpened() {
    [m_controller activePlaylistOpened];
}

void SimPlaylistPanelSide::editFinished() {
    [m_controller editFinished];
}

void SimPlaylistPanelSide::tracksChanged(const simplaylist::TrackList &tracks,
                                         const std::vector<simplaylist::IndexRange> &positions, bool byTrack) {
    [m_controller tracksChanged:tracks atPositions:positions byTrack:byTrack];
}

// The flush-first rule at the live scroll's end, as an answer's hop and every handler's fan-out have it (S19): to every
// panel, this one included, which applies it through its session before the session takes what waited.
void SimPlaylistPanelSide::flushNoted() {
    SimPlaylistCallbackManager::instance().flushPendingNow();
}

void SimPlaylistPanelSide::watchKnobRelease() {
    [m_controller watchKnobRelease];
}

#if SIMPLAYLIST_PROBE
@implementation SimPlaylistController (OpenPathProbe)

- (BOOL)probeAnchorIndex:(NSInteger *)outIndex offset:(double *)outOffset {
    const std::optional<simplaylist::ScrollAnchor> anchor = [self captureScrollAnchor];
    if (!anchor) return NO;
    *outIndex = (NSInteger)anchor->index;
    *outOffset = anchor->offset;
    return YES;
}

- (BOOL)probeSavedAnchorForPlaylist:(NSUInteger)playlist index:(NSInteger *)outIndex offset:(double *)outOffset {
    const std::optional<simplaylist::PlaylistRef> ref = _host.refAt(playlist);
    const std::optional<simplaylist::ScrollAnchor> anchor = ref ? _session->anchorFor(*ref) : std::nullopt;
    if (!anchor) return NO;
    *outIndex = (NSInteger)anchor->index;
    *outOffset = anchor->offset;
    return YES;
}

- (void)probeDetachFromHost {
    SimPlaylistCallbackManager_unregisterController(self);
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center removeObserver:self name:SimPlaylistSettingsChangedNotification object:nil];
    [center removeObserver:self name:SimPlaylistRedrawNeededNotification object:nil];
    [center removeObserver:self name:SimPlaylistArtChangedNotification object:nil];
    [self closeArtPanel];
    [_columnsController probeDetachFromHost];
}

- (void)probeScrollBy:(double)points {
    [self scrollViewportToY:_scrollView.contentView.bounds.origin.y + points];
}

- (double)probeScrollY {
    return _scrollView.contentView.bounds.origin.y;
}

- (void)probeArtForGroup:(NSInteger)group held:(BOOL *)outHeld noArt:(BOOL *)outNoArt {
    *outHeld = NO;
    *outNoArt = NO;
    NSArray<NSNumber *> *starts = _playlistView.groupStarts;
    t_size playlist = 0;
    if (group < 0 || group >= (NSInteger)starts.count || ![self resolveActivePlaylist:&playlist]) return;
    metadb_handle_ptr handle;
    if (!playlist_manager::get()->playlist_get_item_handle(handle, playlist, (t_size)starts[group].integerValue)) return;
    const char *path = handle->get_path();
    // No plan asks for these, and a draw has nothing else for them.
    if (isRemotePath(path) || ![NSString stringWithUTF8String:path]) {
        *outNoArt = YES;
        return;
    }
    AlbumArtCache *cache = [AlbumArtCache sharedCache];
    const int pixels = _playlistView.artPixels;
    const std::string cover = simplaylist::art::artStoreKey(path, handle->get_subsong_index());
    // By what a draw does: see playlistView:albumArtForGroupAtPlaylistIndex:
    *outHeld = [cache cachedImageForKey:simplaylist::art::artSizeKey(cover, pixels)] != nil ||
               (![cache hasConfirmedNoArtForCover:cover] && [cache standInImageForCover:cover pixels:pixels] != nil);
    *outNoArt = !*outHeld && [cache hasNoImageForCover:cover];
}

- (void)probeRemoveScrollers {
    _scrollView.hasVerticalScroller = NO;
    _scrollView.hasHorizontalScroller = NO;
}

- (void)probeScrollToPlaylistIndex:(NSInteger)index offset:(double)offset {
    [self scrollToPlaylistIndex:index pixelOffset:offset];
}

- (void)probeScrollToTop {
    [self scrollViewportToY:0];
}

- (BOOL)probeArtPlanStale {
    return _artPlanStale;
}

- (BOOL)probeArtSizeHolding {
    return _artSizeHold.holding();
}

- (BOOL)probeArtRedrawScheduled {
    return _artRedrawScheduled;
}

- (BOOL)probeEditWorkPending {
    return _session->workPending();
}

- (void)probeSetKnobHeld:(BOOL)held {
    _probeKnobHeld = held;
    if (!held) [self knobReleased];
}

- (BOOL)probeKnobWaiting {
    return _session->knobWaiting();
}

@end
#endif  // SIMPLAYLIST_PROBE
