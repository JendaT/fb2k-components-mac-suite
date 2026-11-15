//
//  SimPlaylistController.mm
//  foo_simplaylist_mac
//
//  View controller for SimPlaylist UI element
//

// The view's delegate: every method of SimPlaylistViewDelegate is @required, and one missing fails the build.
#pragma clang diagnostic error "-Wprotocol"

#import "SimPlaylistController.h"
#include "../fb2k_sdk.h"
#import "SimPlaylistView.h"
#import "SimPlaylistHeaderBar.h"
#import "SimPlaylistColumnsController.h"
#import "SimPlaylistContextMenu.h"
#import "SimPlaylistMenuSearch.h"
#import "SimPlaylistRowProvider.h"
#import "../Core/ConfigHelper.h"
#import "../Core/SimPlaylistNotifications.h"
#include "../Core/FocusEcho.h"
#import "../Core/GroupLayout.h"
#include "../Core/OpenPathTimers.h"
#include "../Core/PanelHostParams.h"
#import "../Core/PlaylistCommands.h"
#include "../Core/PlaylistChangeFlush.h"
#include "../Core/PlaylistRef.h"
#include "../Core/PlaylistViewportSession.h"
#include "../Core/SimPlaylistSettings.h"
#include "../Integration/BackgroundLayoutBuilder.h"
#include "../Integration/ConfigAnchorStore.h"
#import "../Integration/DragSourceBuilder.h"
#include "../Integration/GroupDetectionService.h"
#include "../Integration/LayoutCache.h"
#import "../Integration/DecorationCoordinator.h"
#import "../Integration/PlaylistCallbacks.h"
#include "../Integration/SDKGuard.h"
#include "../Integration/SdkPlaylistHost.h"
#include "../Integration/SimPlaylistSettingsLoader.h"
#if SIMPLAYLIST_PROBE
#import "../Core/ColumnDefinition.h"
#import "../Integration/OpenPathProbe.h"
#endif
#import "../../../../shared/UIStyles.h"

#include <optional>
#include <vector>

// The controller's side of its PlaylistViewportSession: the clip view, the rows, and what the panel does around
// an open or an edit. Each call goes to the controller, which holds this and the session, so it outlives both.
// Defined after the controller's implementation, whose methods it calls.
class SimPlaylistPanelSide final : public simplaylist::ViewportProbe,
                                   public simplaylist::LayoutSink,
                                   public simplaylist::PanelHooks {
public:
    void bind(SimPlaylistController *controller) { m_controller = controller; }

    // ViewportProbe: the clip-view bodies are the view's (SimPlaylistView.h, the viewport by playlist index).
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

@interface SimPlaylistController () <SimPlaylistViewDelegate, SimPlaylistContextMenuHost, SimPlaylistColumnsHost> {
    // Held for the panel's lifetime: menu items target it, and execute_by_id needs its
    // stored manager after the menu has closed. Made in -initWithParameters:, after the commands its Sort goes through.
    SimPlaylistContextMenu *_contextMenu;
    // The column list, the header bar's delegate, and row formatting.
    SimPlaylistColumnsController *_columnsController;
    // The settings as last loaded, in -loadView and -handleSettingsChanged:. A detection job
    // gets what it needs from it by value, so no worker reads config. glass is the stored
    // preference, read only by -applyBackground: the view gets settingsForView's copy.
    simplaylist::SimPlaylistSettings _settings;
    // Blur layer behind the header and scroll view while glass mode is on and the shell
    // isn't the host (-applyBackground). A subview of the controller's permanent root view — see
    // -updateGlassEffectView: for why the root is never replaced.
    NSVisualEffectView *_glassEffectView;
    // Selection holder — drives Selection Properties (sections=metadata) panel
    ui_selection_holder::ptr _selectionHolder;
    // Per panel: there can be several at once, and one's rebuild mustn't cancel another's
    // detection. What it's running doesn't keep this controller alive.
    simplaylist::GroupDetectionService _detector;
    // Stateless, and how every number below is looked up. Shared with the commands. Made in -initWithParameters:,
    // never null after.
    std::shared_ptr<simplaylist::SdkPlaylistHost> _host;
    // Stateless. Where a position outlasts the session.
    simplaylist::ConfigAnchorStore _anchorStore;
    // Stateless. The process's layout cache and its metadb epoch.
    simplaylist::CacheLayoutStore _layoutStore;
    // What the session reaches the clip view, the rows and the panel's own work through.
    SimPlaylistPanelSide _panel;
    // The list on screen: which playlist, its groups, the work out for it and where its viewport lands. Made in
    // -initWithParameters:, never null after.
    std::unique_ptr<simplaylist::PlaylistViewportSession> _session;
    // What the user's actions do to the host's playlist: the selection push, the focus echo, the press's track, the
    // host's selection and focus read for the view, undo and redo, the double click's play, the queue and the remove,
    // the context menu's sort, reverse and randomize, and a drag's capture and its drop in this process. Made in
    // -initWithParameters:, after the session it asks for the playlist.
    PlaylistCommands *_commands;
    // The layout parameters, parsed once in -initWithParameters:. jl_host decides the background (-applyBackground,
    // settingsForView), jl_chrome the column header (-layoutHeaderAndScrollView, headerAccent).
    simplaylist::PanelHostParams _hostParams;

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
// The rows' art, decorations and column values, and the decorator coordinator: the view's data source. Made in
// -loadView, with the view.
@property (nonatomic, readonly) SimPlaylistRowProvider *rows;

- (void)pushGroupDurationsOf:(const simplaylist::GroupLayout &)raw;
- (void)pushDisplayLayoutOf:(const simplaylist::GroupLayout &)raw estimatedK:(size_t)estimatedK;
- (void)refreshSelectionTracking;
- (NSInteger)currentPlaylistIndex;
@end

@implementation SimPlaylistController

#pragma mark - Lifecycle

- (instancetype)init {
    return [self initWithParameters:nil];
}

- (instancetype)initWithParameters:(NSDictionary *)params {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _hostParams = simplaylist::parsePanelHostParams(params);
        // Parsed first, so the columns' first load and fit already fill the width in the shell (forceFill).
        _columnsController = [[SimPlaylistColumnsController alloc] initWithHost:self forceFill:_hostParams.shell];
        _panel.bind(self);
        _host = std::make_shared<simplaylist::SdkPlaylistHost>();
        _session = std::make_unique<simplaylist::PlaylistViewportSession>(*_host, _anchorStore, _layoutStore, _detector,
                                                                          _panel, _panel, _panel);
        __weak SimPlaylistController *weakSelf = self;
        _commands = [[PlaylistCommands alloc] initWithHost:_host
            playlist:^std::optional<simplaylist::PlaylistRef> {
                SimPlaylistController *strongSelf = weakSelf;
                if (!strongSelf) return std::nullopt;
                return strongSelf->_session->current();
            }
            hop:nil
            log:^(NSString *line) {
                console::info(line.UTF8String);
            }];
        _contextMenu = [[SimPlaylistContextMenu alloc] initWithHost:self commands:_commands];
    }
    return self;
}

- (void)loadView {
    SPL_BEGIN(load_view);
    _settings = simplaylist::loadSettings();
    fb2k_ui::SizeVariant headerSize = static_cast<fb2k_ui::SizeVariant>(_settings.headerBarSize);
    fb2k_ui::AccentMode accentMode =
        static_cast<fb2k_ui::AccentMode>(simplaylist::headerAccent(_settings.accentMode, _hostParams));

    // The root view is created once and kept for the controller's lifetime;
    // glass mode is a blur layer added beneath the content, not a different
    // root. See -updateGlassEffectView:.
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    container.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.view = container;

    // Header bar at the top, scroll view below it: -layoutHeaderAndScrollView sets both frames once both exist.
    _headerBar = [[SimPlaylistHeaderBar alloc] initWithFrame:NSZeroRect];
    _headerBar.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    _headerBar.headerSize = headerSize;
    _headerBar.accentMode = accentMode;
    [container addSubview:_headerBar];

    _scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    [self layoutHeaderAndScrollView];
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
    [_playlistView applySettings:simplaylist::settingsForView(_settings, _hostParams)];

    // Configure scroll view and set document view
    _scrollView.documentView = _playlistView;
    [container addSubview:_scrollView];
    // With both subviews in: the blur layer, when there is one, goes beneath them.
    [self applyBackground];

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

    // The rows' art, decorations and column values (SimPlaylistRowProvider), and the view's data source: it hears
    // the art cache's answers from here, and makes the decorator coordinator, nil with zero providers.
    __weak typeof(self) weakSelf = self;
    _rows = [[SimPlaylistRowProvider alloc] initWithView:_playlistView
                                                 columns:_columnsController
                                                    host:_host
                                                 session:_session.get()
                                          activePlaylist:^BOOL(t_size *outPlaylist) {
                                              typeof(self) strongSelf = weakSelf;
                                              return strongSelf ? [strongSelf resolveActivePlaylist:outPlaylist] : NO;
                                          }];
    _playlistView.dataSource = _rows;
    if (_rows.decorationCoordinator) {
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

// The column header at the root's top, at its size's height, and the scroll view below it. With jl_chrome=none
// (Core/PanelHostParams.h, showsHeader) the header is hidden and the scroll view takes the root's full height. The
// hidden header keeps its frame, its columns and its place as the columns controller's header: it only takes no
// clicks, so that panel has no column menu, resize or reorder. The root isn't flipped: y grows upward.
- (void)layoutHeaderAndScrollView {
    const NSSize size = self.view.bounds.size;
    const BOOL showsHeader = simplaylist::showsHeader(_hostParams);
    const CGFloat headerHeight = fb2k_ui::headerHeight(_headerBar.headerSize);
    _headerBar.frame = NSMakeRect(0, size.height - headerHeight, size.width, headerHeight);
    _headerBar.hidden = !showsHeader;
    _scrollView.frame = NSMakeRect(0, 0, size.width, showsHeader ? size.height - headerHeight : size.height);
}

// The background, from the stored Glass background preference and the host (Core/PanelHostParams.h). Classic fills
// it, or with glass on adds its own blur beneath a header and list with no fill; hosted by the shell it does neither,
// so the shell shows through. The view's own fill comes with its settings: settingsForView.
- (void)applyBackground {
    const simplaylist::PanelBackground background = simplaylist::panelBackground(_settings.glass, _hostParams);
    [self updateGlassEffectView:background.ownBlur];
    _headerBar.glassBackground = !background.fill;
    fb2k_ui::configureScrollViewForGlass(_scrollView, !background.fill);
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
    [_playlistView applySettings:simplaylist::settingsForView(_settings, _hostParams)];

    if (classes & simplaylist::kAppearance) {
        [self applyAppearanceChangedFrom:previous];
    }

    // A hidden header's size moves nothing on screen.
    _session->endSettingsChange(anchor, classes,
                                previous.headerBarSize != _settings.headerBarSize && simplaylist::showsHeader(_hostParams));
}

- (void)applyAppearanceChangedFrom:(const simplaylist::SimPlaylistSettings &)previous {
    _headerBar.accentMode = static_cast<fb2k_ui::AccentMode>(simplaylist::headerAccent(_settings.accentMode, _hostParams));

    if (previous.headerBarSize != _settings.headerBarSize) {
        _headerBar.headerSize = static_cast<fb2k_ui::SizeVariant>(_settings.headerBarSize);
        const CGFloat scrollHeight = NSHeight(_scrollView.frame);
        [self layoutHeaderAndScrollView];
        // The clip view's height moved with the scroll view's, and a short list's document is as tall as that. Under
        // a hidden header it stays put.
        if (NSHeight(_scrollView.frame) != scrollHeight) [_playlistView reloadData];
    }

    // Handle glass background toggle without requiring restart
    [self applyBackground];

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
    // First: the rows' delayed redraws are cancelled and their pointers to this panel go, the art cache forgets its
    // plan and the decorator providers' callbacks go (-[SimPlaylistRowProvider detach]).
    [_rows detach];
    [self stopKnobWatch];
    [self cancelGroupDetection];
    // Remove notification observers
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    // Unregister from callbacks
    SimPlaylistCallbackManager_unregisterController(self);
}

#pragma mark - Playlist Identity

// The number the host has for the playlist on screen right now. -1 if there's none or it's gone.
- (NSInteger)currentPlaylistIndex {
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    if (!current) return -1;
    const t_size index = _host->indexOf(*current);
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

// The one way the rows change, with new groups or new settings. Once, and the frame is right
// when this returns. The prepared range counts rows, so it goes with them, here and only here.
- (void)pushDisplayLayoutOf:(const simplaylist::GroupLayout &)raw estimatedK:(size_t)estimatedK {
    SPL_BEGIN(apply);
    [_playlistView applyDisplayLayout:simplaylist::deriveDisplayLayout(raw, simplaylist::displayPolicy(_settings), estimatedK)];
    [_rows rowsReplaced];
    SPL_END(apply, (int32_t)raw.groupStarts.count);
}

// The session's push. Other groups, not the same ones under new settings: group badges go by group index, which
// can now mean another group, and answers still in flight are dropped.
- (void)pushLayout:(const simplaylist::GroupLayout &)raw estimatedK:(size_t)estimatedK groupsChanged:(BOOL)groupsChanged {
    if (groupsChanged) [_rows groupsChanged];
    [self pushDisplayLayoutOf:raw estimatedK:estimatedK];
}

- (void)storeColumnGestureForQuit {
    [_columnsController storeGroupColumnGestureForQuit];
}

- (void)persistPositionForQuit {
    _session->persistForQuit();
}

#pragma mark - The session's hooks

// The view's shift-selection anchor belongs to the playlist it was set in (-[SimPlaylistView setPlaylistToken:]).
- (void)showPlaylist:(const std::optional<simplaylist::PlaylistRef> &)ref {
    if (!ref) {
        _playlistView.playlistToken = nil;
        return;
    }
    _playlistView.playlistToken = @(ref->toString().c_str());
}

// An open has its rows and has landed: the host's selection, focus and playing row.
- (void)openLanded {
    SPL_BEGIN(sel_sync);
    [self syncSelectionFromPlaylist];
    SPL_END(sel_sync);

    _playlistView.focusIndex = [_commands hostFocus];

    SPL_BEGIN(playing);
    [self updatePlayingIndicator];
    SPL_END(playing);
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
    [PlaylistCommands forgetPushedFocus];
    [self refreshSelectionTracking];
}

// What every edit's refresh does after its layout, as an open's tail does: rows may name other tracks, so what's
// kept by row or by index goes.
- (void)editFinished {
    [_playlistView tracksMayHaveChanged];
    [_rows editFinished];
    [self syncSelectionFromPlaylist];
    _playlistView.focusIndex = [_commands hostFocus];
    [self updatePlayingIndicator];
    [_playlistView reloadData];
}

// The active playlist's selection, in the view: one batch mask read, as runs. Nothing changes when no playlist is
// active.
- (void)syncSelectionFromPlaylist {
    NSMutableIndexSet *selection = [_commands hostSelection];
    if (!selection) return;
    [_playlistView applySelection:selection];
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
    if (_host->refAt(active) != current) return NO;
    if (outPlaylist) *outPlaylist = active;
    return YES;
}

// One flush of the item and metadb callbacks (PlaylistCallbacks.mm, flushPendingNow): a turn's adds,
// removes, reorders, modifies, replacements and tag updates in one go, which the session applies
// (PlaylistViewportSession::applyChanges).
- (void)applyPlaylistChanges:(const simplaylist::PlaylistChangesPtr &)changes
               changedTracks:(const simplaylist::ChangedTracksPtr &)changedTracks {
    // A removal refreshed with implicit animations off, and still does. Anything else never did.
    const BOOL removed = changes->removals > 0;
    if (removed) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
    }
    _session->applyChanges(*changes, changedTracks);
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
    // see nothing pushed, which they treat the same way. The commands keep the push
    // and forget it for an index from outside.
    const simplaylist::FocusEchoAction action = [_commands focusEchoFor:toPlaylistIndex];
    if (action == simplaylist::FocusEchoAction::Ignore) return;

    _playlistView.focusIndex = toPlaylistIndex;
    if (action == simplaylist::FocusEchoAction::SetAndScroll) {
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

- (void)handlePlaybackNewTrack {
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

// Sync selection back to the host one hop later, with the view's focus read then (PlaylistCommands). The block
// holds this panel weakly: a closed panel's commands have gone too, and push nothing.
- (void)playlistView:(SimPlaylistView *)view selectionDidChange:(NSIndexSet *)selectedPlaylistIndices {
    __weak SimPlaylistController *weakSelf = self;
    [_commands pushSelection:selectedPlaylistIndices focusAfterHop:^NSInteger {
        SimPlaylistController *strongSelf = weakSelf;
        return strongSelf ? strongSelf.playlistView.focusIndex : -1;
    }];
}

// The track at that index in the playlist on screen, only while it's the active one (PlaylistCommands). At a rebuild
// that's a switch the playlist on screen isn't active any more, so a press held across it goes.
- (id)playlistView:(SimPlaylistView *)view pressedTrackAtIndex:(NSInteger)playlistIndex {
    return [_commands pressedTrackAt:playlistIndex];
}

// Played through the commands, in the playlist on screen while it's the active one, the queue saved and replayed one
// hop later when the setting asks (PlaylistCommands).
- (void)playlistView:(SimPlaylistView *)view activateIndex:(NSInteger)playlistIndex {
    bool preserveQueue = simplaylist_config::getConfigBool(
        simplaylist_config::kDoubleClickPreservesQueue,
        simplaylist_config::kDefaultDoubleClickPreservesQueue);

    [_commands activateIndex:playlistIndex preserveQueue:preserveQueue];
}

- (void)playlistView:(SimPlaylistView *)view contextMenuForIndices:(NSIndexSet *)playlistIndices atPoint:(NSPoint)point {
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

// The Delete key: the view's selection removed through the commands, as the context menu's Remove does.
- (void)playlistView:(SimPlaylistView *)view removeIndices:(NSIndexSet *)indices {
    [_commands removeIndices:indices];
}

// Cmd+Z and Cmd+Shift+Z: the active playlist's undo and redo through the commands, with no gate, whatever is on screen
// (PlaylistCommands).
- (void)playlistViewRequestsUndo:(SimPlaylistView *)view {
    simplaylist::runGuarded("Undo/redo", ^{
        [self->_commands undoActivePlaylist];
    });
}

- (void)playlistViewRequestsRedo:(SimPlaylistView *)view {
    simplaylist::runGuarded("Undo/redo", ^{
        [self->_commands redoActivePlaylist];
    });
}

// Space: pause or resume while playing or paused, otherwise play (SdkPlaylistHost::togglePlayPause).
- (void)playlistViewRequestsPlayPause:(SimPlaylistView *)view {
    simplaylist::runGuarded("Play/pause", ^{
        self->_host->togglePlayPause();
    });
}

// Cmd+F: the first search item in foobar2000's main menu, its action sent (SimPlaylistMenuSearch.h). NO if there's none
// or nothing took the action, and then the menu bar gets its turn.
- (BOOL)playlistViewRequestsSearch:(SimPlaylistView *)view {
    NSMenuItem *item = simplaylist::firstSearchMenuItem([NSApp mainMenu]);
    if (!item) return NO;
    return [NSApp sendAction:item.action to:item.target from:item];
}

// The clip's width changed (the view's watch on its clip, inside its frame_cb): the columns fit to it, unless they
// already have. The view sizes its document after this.
- (void)playlistView:(SimPlaylistView *)view visibleWidthDidChange:(CGFloat)width {
    [_columnsController refitIfClipWidthChanged];
}

#pragma mark - SimPlaylistContextMenuHost

// The view's selection at the click, removed through the commands, as the Delete key does.
- (void)contextMenuRemoveSelection {
    [_commands removeIndices:_playlistView.selectedIndices];
}

- (void)contextMenuCenterPlaylistIndex:(NSInteger)index inPlaylist:(t_size)playlist {
    const std::optional<simplaylist::PlaylistRef> target = _host->refAt(playlist);
    if (!target) return;
    // Centred at once if it's on screen, otherwise once the target playlist has opened, ahead of its saved anchor.
    // The index is the playing item's, which the menu has checked is in the list.
    if (_session->requestCenter(*target, (size_t)index)) playlist_manager::get()->set_active_playlist(playlist);
}

- (DecorationCoordinator *)contextMenuDecorationCoordinator {
    return _rows.decorationCoordinator;
}

#pragma mark - SimPlaylistColumnsHost

- (void)columnsControllerDidChangeColumns:(SimPlaylistColumnsController *)controller {
    [_playlistView clearFormattedValuesCache];
    [_playlistView setNeedsDisplay:YES];
}

- (NSInteger)columnsControllerCurrentPlaylist:(SimPlaylistColumnsController *)controller {
    return [self currentPlaylistIndex];
}

// Queued through the commands, in the playlist on screen while it's the active one; indices past the end are left
// out (PlaylistCommands).
- (void)playlistView:(SimPlaylistView *)view queueIndices:(NSIndexSet *)playlistIndices {
    [_commands queueIndices:playlistIndices];
}

- (void)playlistView:(SimPlaylistView *)view didChangeGroupColumnWidth:(CGFloat)newWidth {
    [_columnsController viewDidChangeGroupColumnWidth:newWidth];
}

#pragma mark - Drag & Drop

// A drop, as the view read it (SimPlaylistDropPayload): its console lines first, as the view printed them before it
// called a drop method, then the commands. A capture this process's drag start took: the commands work out from it
// whether to reorder, copy or move, whichever playlist is showing by now. A payload with no capture: its paths, copied,
// as its indices name another process's playlists. TIDAL's URLs in the order it chose, other URLs sorted, and foobar2000
// locations as they are. The commands read the gate and the add lock as each lands (PlaylistCommands).
- (void)playlistView:(SimPlaylistView *)view didReceiveDrop:(SimPlaylistDropPayload *)drop atInsertionIndex:(NSInteger)insertionIndex {
    for (NSString *note in drop.notes) FB2K_console_formatter() << (note.UTF8String ?: "");
    if (_settings.debugRendering) {
        for (NSString *note in drop.debugNotes) FB2K_console_formatter() << (note.UTF8String ?: "");
    }
    switch (drop.kind) {
        case SimPlaylistDropKindCapture: {
            id snapshot = drop.capture;
            if (![snapshot isKindOfClass:[SimPlaylistDragCapture class]]) return;
            const BOOL move = drop.move;
            // Removal is the last step, so an exception anywhere leaves the source intact.
            simplaylist::runGuarded("Playlist drop", ^{
                [self->_commands receiveCapture:snapshot atInsertionIndex:insertionIndex move:move];
            });
            break;
        }
        case SimPlaylistDropKindPaths:
            [_commands insertPaths:drop.paths atInsertionIndex:insertionIndex];
            break;
        case SimPlaylistDropKindOrderedURLs:
        case SimPlaylistDropKindURLs:
            [_commands importURLs:drop.urls atInsertionIndex:insertionIndex keepOrder:drop.kind == SimPlaylistDropKindOrderedURLs];
            break;
        case SimPlaylistDropKindLocations:
            [_commands insertLocations:drop.paths subsongs:drop.subsongs atInsertionIndex:insertionIndex];
            break;
        case SimPlaylistDropKindNothing:
        case SimPlaylistDropKindRefused:
            break;
    }
}

// What a drag of these indices carries (DragSourceBuilder.h): the capture, taken at drag start through the commands, the
// tracks, their indices and the playlist on screen, while it's the active one (PlaylistCommands), as by the drop the
// indices may name other tracks or another playlist; the paths and stats are those tracks'. The payload names the
// playlist on screen by the host's number for it now and by its ref.
- (nullable SimPlaylistDragSource *)playlistView:(SimPlaylistView *)view dragSourceForIndices:(NSIndexSet *)indices {
    __block SimPlaylistDragCapture *capture = nil;
    simplaylist::runGuarded("Drag snapshot", ^{
        capture = [self->_commands captureIndices:indices];
    });
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    NSString *sourceRef = current ? @(current->toString().c_str()) : nil;
    return simplaylist::buildDragSource(indices, capture, [self currentPlaylistIndex], sourceRef, _settings.debugRendering);
}

@end

// =============================================================================
// THE SESSION'S SIDE OF THE PANEL
// =============================================================================

std::optional<simplaylist::ScrollAnchor> SimPlaylistPanelSide::capture() {
    NSInteger index = 0;
    double offset = 0;
    if (![m_controller.playlistView anchorIndex:&index offset:&offset]) return std::nullopt;
    return simplaylist::ScrollAnchor{(size_t)index, offset};
}

void SimPlaylistPanelSide::apply(const simplaylist::ScrollAnchor &anchor) {
    [m_controller.playlistView scrollToPlaylistIndex:(NSInteger)anchor.index pixelOffset:anchor.offset];
}

void SimPlaylistPanelSide::center(size_t index) {
    [m_controller.playlistView scrollPlaylistIndexToCenter:(NSInteger)index];
}

double SimPlaylistPanelSide::viewportHeight() {
    return m_controller.playlistView.viewportHeight;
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
    double offset = 0;
    if (![m_controller.playlistView offsetOfPlaylistIndex:(NSInteger)index offset:&offset]) return std::nullopt;
    return offset;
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
    [m_controller.rows leftPlaylist];
}

void SimPlaylistPanelSide::rowsMayHaveMoved() {
    [m_controller.rows rowsMayHaveMoved];
}

void SimPlaylistPanelSide::showing(const std::optional<simplaylist::PlaylistRef> &ref) {
    [m_controller showPlaylist:ref];
}

void SimPlaylistPanelSide::landed() {
    [m_controller openLanded];
}

void SimPlaylistPanelSide::restoreEnded() {
    [m_controller.rows restoreDidEnd];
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
    [m_controller.rows tracksChanged:tracks atPositions:positions byTrack:byTrack];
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

- (NSString *)probeHostParams {
    return @(simplaylist::describe(_hostParams).c_str());
}

- (BOOL)probeAnchorIndex:(NSInteger *)outIndex offset:(double *)outOffset {
    return [_playlistView anchorIndex:outIndex offset:outOffset];
}

- (BOOL)probeSavedAnchorForPlaylist:(NSUInteger)playlist index:(NSInteger *)outIndex offset:(double *)outOffset {
    const std::optional<simplaylist::PlaylistRef> ref = _host->refAt(playlist);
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
    [_rows probeDetachFromHost];
    [_columnsController probeDetachFromHost];
}

- (void)probeScrollBy:(double)points {
    [_playlistView scrollViewportToY:_scrollView.contentView.bounds.origin.y + points];
}

- (double)probeScrollY {
    return _scrollView.contentView.bounds.origin.y;
}

- (void)probeArtForGroup:(NSInteger)group held:(BOOL *)outHeld noArt:(BOOL *)outNoArt {
    [_rows probeArtForGroup:group held:outHeld noArt:outNoArt];
}

- (void)probeRemoveScrollers {
    _scrollView.hasVerticalScroller = NO;
    _scrollView.hasHorizontalScroller = NO;
}

- (void)probeScrollToPlaylistIndex:(NSInteger)index offset:(double)offset {
    [_playlistView scrollToPlaylistIndex:index pixelOffset:offset];
}

- (void)probeScrollToTop {
    [_playlistView scrollViewportToY:0];
}

- (BOOL)probeArtPlanStale {
    return [_rows probeArtPlanStale];
}

- (BOOL)probeArtSizeHolding {
    return [_rows probeArtSizeHolding];
}

- (BOOL)probeArtRedrawScheduled {
    return [_rows probeArtRedrawScheduled];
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

- (NSDictionary<NSString *, id> *)probePanelSummary {
    // describe's fields, with its shell= named host= as the panels trial's records name it.
    const std::string described = simplaylist::describe(_hostParams);
    const size_t firstSpace = described.find(' ');
    const std::string params = std::string("host=") + (_hostParams.shell ? "1" : "0") +
                               (firstSpace == std::string::npos ? std::string() : described.substr(firstSpace));
    NSView *root = self.view;
    BOOL blur = NO;
    for (NSView *subview in root.subviews) {
        if ([subview isKindOfClass:[NSVisualEffectView class]]) blur = YES;
    }
    CGFloat contentWidth = _playlistView.groupColumnWidth + _playlistView.decorationGutterWidth;
    for (ColumnDefinition *column in _playlistView.columns) contentWidth += column.width;
    const NSInteger fillIndex = [_columnsController probeFillIndex];
    const double storedFillWidth = fillIndex >= 0 ? [_columnsController probeStoredWidthAt:fillIndex] : -1;
    // The scroll view is the root's own subview, so its frame is in the root's coordinates.
    const NSRect scroll = _scrollView.frame;
    const CGFloat scrollTop = root.isFlipped ? NSMinY(scroll) : NSHeight(root.bounds) - NSMaxY(scroll);
    return @{
        @"params": @(params.c_str()),
        @"scroll_draws_background": @(_scrollView.drawsBackground),
        @"header_glass": @(_headerBar.glassBackground),
        @"view_glass": @(_playlistView.glassBackground),
        @"blur": @(blur),
        @"header_hidden": @(_headerBar.hidden),
        @"header_accent": @((NSInteger)_headerBar.accentMode),
        @"clip_w": @(_scrollView.contentView.bounds.size.width),
        @"content_w": @(contentWidth),
        @"fill_index": @(fillIndex),
        @"stored_fill_w": @(storedFillWidth),
        @"scroll_x": @(NSMinX(scroll)),
        @"scroll_top": @(scrollTop),
        @"scroll_w": @(NSWidth(scroll)),
        @"scroll_h": @(NSHeight(scroll)),
    };
}

- (NSDictionary<NSString *, NSNumber *> *)probeResizeColumnBy:(double)points steps:(NSInteger)steps {
    // F4a's lock is the fill column, so the one skip covers both.
    NSArray<ColumnDefinition *> *columns = _columnsController.columns;
    const NSInteger fillIndex = [_columnsController probeFillIndex];
    NSInteger column = -1;
    for (NSInteger i = 0; i < (NSInteger)columns.count; i++) {
        if (i != fillIndex) {
            column = i;
            break;
        }
    }
    if (column < 0 || steps <= 0) return @{@"column": @(-1)};
    const double storedBefore = [_columnsController probeStoredWidthAt:column];
    const CGFloat widthBefore = columns[column].width;
    for (NSInteger tick = 1; tick <= steps; tick++) {
        [_columnsController headerBar:_headerBar didResizeColumn:column toWidth:widthBefore + points * (double)tick / (double)steps];
        // As the header's mouseDragged: does after each move, so the window shows the divider where it went. Its
        // mouseUp: marks nothing after the drag's end, so neither does this.
        [_headerBar setNeedsDisplay:YES];
    }
    [_columnsController headerBar:_headerBar didFinishResizingColumn:column];
    return @{
        @"column": @(column),
        @"width_before": @(widthBefore),
        @"width_after": @(_columnsController.columns[column].width),
        @"stored_before": @(storedBefore),
        @"stored_after": @([_columnsController probeStoredWidthAt:column]),
    };
}

@end
#endif  // SIMPLAYLIST_PROBE
