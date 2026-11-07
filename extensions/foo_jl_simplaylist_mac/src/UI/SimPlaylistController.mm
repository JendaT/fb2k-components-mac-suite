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
#import "../Core/SubgroupDetector.h"
#import "../Core/GroupBuilder.h"
#import "../Core/GroupLayout.h"
#import "../Core/DecorationStore.h"
#include "../Core/OpenPathTimers.h"
#include "../Core/PlaylistRef.h"
#include "../Core/PlaylistViewportSession.h"
#include "../Core/ShutdownGate.h"
#include "../Core/SimPlaylistSettings.h"
#include "../Integration/ConfigAnchorStore.h"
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

#include <atomic>
#include <numeric>
#include <optional>
#include <set>
#include <unordered_map>
#include <unordered_set>
#include <tuple>
#include <vector>

// Subgroup detection state machine lives in Core/SubgroupDetector.h
// (SDK-free, unit-tested) so all detection code paths share IDENTICAL logic.

// Global debug flag - set to true to enable debug logging.
// Output goes to simplaylist_subgroup_debug.txt in NSTemporaryDirectory()
// (see SubgroupDetector.h - a fixed /tmp path would be symlink-attackable).
static std::atomic<bool> g_subgroupDebugEnabled{false};

// Scroll-anchor dictionary keys.
static NSString * const kAnchorIndexKey = @"index";
static NSString * const kAnchorOffsetKey = @"offset";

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

// The track list a detection worker reads, held with the worker's place in the shutdown
// gate. Make it when the worker is queued, and let the worker's block own it. No hop to
// main may capture the list, or the wait would be waiting for itself.
static std::shared_ptr<metadb_handle_list> makeDetectionTrackList(metadb_handle_list &&tracks) {
    auto list = std::make_shared<simplaylist::GateHeld<metadb_handle_list>>(simplaylist::hostShutdownGate(), std::move(tracks));
    return std::shared_ptr<metadb_handle_list>(list, &list->value());
}

// Whether a detection worker should stop: the panel has moved on, or the host is going down.
static inline bool detectionIsStale(const std::shared_ptr<std::atomic<NSInteger>> &counter, NSInteger generation) {
    return *counter != generation || simplaylist::hostIsShuttingDown();
}

// What a full layout needs besides its groups before it can be cached: the durations, the
// fingerprint and the spec. On the worker, from the very list it was detected on. False if the
// panel moved on meanwhile.
static bool completeLayoutForCache(simplaylist::GroupLayout &layout, const std::string &specKey,
                                   const metadb_handle_list &handles,
                                   const std::shared_ptr<std::atomic<NSInteger>> &counter, NSInteger generation) {
    NSArray<NSNumber *> *starts = layout.groupStarts;
    const t_size itemCount = handles.get_count();
    NSMutableArray<NSNumber *> *durations = [NSMutableArray arrayWithCapacity:starts.count];
    for (NSUInteger g = 0; g < starts.count; g++) {
        if (detectionIsStale(counter, generation)) return false;
        const t_size start = (t_size)starts[g].integerValue;
        t_size end = (g + 1 < starts.count) ? (t_size)starts[g + 1].integerValue : itemCount;
        if (end > itemCount) end = itemCount;
        double total = 0;
        for (t_size i = start; i < end; i++) {
            const double length = handles[i]->get_length();
            if (length > 0) total += length;
        }
        [durations addObject:@(simplaylist::keptGroupDuration(total))];
    }
    layout.groupDurations = [durations copy];
    layout.specKey = specKey;
    layout.fingerprint = simplaylist::fingerprintOfHandles(starts, layout.itemCount, handles);
    return true;
}

@interface SimPlaylistController () <SimPlaylistViewDelegate, SimPlaylistContextMenuHost, SimPlaylistColumnsHost> {
    // Held for the panel's lifetime: menu items target it, and execute_by_id needs its
    // stored manager after the menu has closed.
    SimPlaylistContextMenu *_contextMenu;
    // The column list, the header bar's delegate, and row formatting.
    SimPlaylistColumnsController *_columnsController;
    // The settings as last loaded, in -loadView and -handleSettingsChanged:. Detection
    // workers get what they need from it by value, so none of them reads config.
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
    // Cancels stale group detection. Per-instance: the component supports several
    // panels at once, and a process-wide counter let one panel's rebuild cancel
    // another's in-flight detection. Heap-allocated so background blocks can
    // observe it by value without keeping the controller alive.
    std::shared_ptr<std::atomic<NSInteger>> _groupDetectionGeneration;
    // The groups as detection produced them: the model of record. Merges, comparisons and
    // cache saves read this. The view holds what the settings make of it, which can't stand
    // in for it. Written only by -applyRawLayout:; never null.
    simplaylist::GroupLayoutPtr _rawLayout;
    // Stateless, and how every number below is looked up.
    simplaylist::SdkPlaylistHost _host;
    // Stateless. Where a position outlasts the session.
    simplaylist::ConfigAnchorStore _anchorStore;
    // The playlist on screen, by identity. Its number can come to mean another playlist, so that
    // is looked up where it's used: -currentPlaylistIndex.
    std::optional<simplaylist::PlaylistRef> _currentRef;
    // Per-playlist scroll anchors: @{kAnchorIndexKey: first visible track's playlist index,
    // kAnchorOffsetKey: pixel delta between the viewport top and that row's top (negative when a
    // header/padding block is scrolled above it)}. Pixel-exact so switching away and back lands on
    // the identical position.
    std::unordered_map<simplaylist::PlaylistRef, NSDictionary *, simplaylist::PlaylistRefHash> _scrollAnchors;
    // The playlist with a scroll restore pending.
    std::optional<simplaylist::PlaylistRef> _scrollRestoreRef;
    // "Focus playing now" across a playlist switch: center _pendingCenterIndex once this playlist
    // has rebuilt (consumed by performScrollRestore).
    std::optional<simplaylist::PlaylistRef> _pendingCenterRef;

    // What this panel has told the art cache it wants, and what that was worked out from. 0 until it
    // first asks. See docs/ART_LOADING.md.
    uint64_t _artPanel;
    std::optional<ArtPlanInputs> _artPlan;
    NSSet<NSString *> *_artVisibleCovers;  // In view at that plan, whether they needed a load or not
    BOOL _artPlanStale;   // A draw found a key neither held nor wanted, so a new plan is on its way
    BOOL _artPanelClosed;
    simplaylist::art::ArtSizeHold _artSizeHold;  // Whether the size may ask yet
}
@property (nonatomic, strong) SimPlaylistView *playlistView;
@property (nonatomic, strong) SimPlaylistHeaderBar *headerBar;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, assign) BOOL artRedrawScheduled;  // Album-art redraw batching flag (16 ms window)
@property (nonatomic, assign) BOOL currentPlaylistInitialized;  // True once the groups for the whole list are up
// True once the viewport reflects the user's position for the current playlist
// (after restore ran, or when there was nothing to restore). Gates anchor
// saving so a pre-restore viewport never overwrites a good anchor.
@property (nonatomic, assign) BOOL scrollPositionEstablished;
@property (nonatomic, assign) NSInteger pendingCenterIndex;  // see _pendingCenterRef

- (void)recomputeGroupDurations;
- (void)recomputeGroupDurationsWithHandles:(const metadb_handle_list &)handles;
- (void)pushGroupDurations;
- (void)applyRawLayout:(const simplaylist::GroupLayout &)layout;
- (void)pushDisplayLayout;
- (void)refreshSelectionTracking;
- (NSInteger)currentPlaylistIndex;
- (NSDictionary *)savedAnchorForRef:(const simplaylist::PlaylistRef &)ref;
@end

@implementation SimPlaylistController

#pragma mark - Lifecycle

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _columnsController = [[SimPlaylistColumnsController alloc] initWithHost:self];
        _contextMenu = [[SimPlaylistContextMenu alloc] initWithHost:self];
        _currentPlaylistInitialized = NO;
        _scrollPositionEstablished = NO;
        _pendingCenterIndex = -1;
        _groupDetectionGeneration = std::make_shared<std::atomic<NSInteger>>(0);
        _rawLayout = std::make_shared<const simplaylist::GroupLayout>();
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
    SPL_ON_SCROLL(_playlistView);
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
    // Before anything changes. Row heights and padding are about to move under the
    // viewport, and its pixel offset read through new geometry names the wrong track.
    NSDictionary *anchor = [self captureScrollAnchor];

    const simplaylist::SimPlaylistSettings previous = _settings;
    _settings = next;
    [_playlistView applySettings:_settings];

    if (classes & simplaylist::kAppearance) {
        [self applyAppearanceChangedFrom:previous];
    }

    if (classes & simplaylist::kGrouping) {
        [self redetectKeepingAnchor:anchor];
        return;
    }

    if (classes & simplaylist::kLayout) {
        // Raw hasn't changed, so what's detecting or waiting to restore carries on: it lands
        // through the new policy.
        [self pushDisplayLayout];
    }

    if (anchor && ((classes & simplaylist::kLayout) || previous.headerBarSize != _settings.headerBarSize)) {
        [self scrollToPlaylistIndex:[anchor[kAnchorIndexKey] integerValue]
                        pixelOffset:[anchor[kAnchorOffsetKey] doubleValue]];
    }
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

    // It can mean a walk over every track, so only when it's the setting that changed.
    if (previous.showGroupDuration != _settings.showGroupDuration) {
        [self pushGroupDurations];
    }

    // The queue style is in the strings. The view has already asked for its redraw.
    [_playlistView clearFormattedValuesCache];
    [_headerBar setNeedsDisplay:YES];
}

// The groups themselves change, so this is the one settings path with detection in it.
- (void)redetectKeepingAnchor:(NSDictionary *)anchor {
    // Store scroll anchor for current playlist so it gets restored after rebuild
    const std::optional<simplaylist::PlaylistRef> anchoredRef = _currentRef;
    if (anchor && anchoredRef) {
        _scrollAnchors[*anchoredRef] = anchor;
        _scrollRestoreRef = anchoredRef;
    }

    // It would capture its own anchor from the moved viewport, over this one.
    [self rebuildFromPlaylistCapturingAnchor:(anchor == nil)];

    // Detection's sync path has restored it. The ungrouped path leaves a same-playlist
    // refresh's viewport where it is, at a pixel offset that now shows other tracks. If the
    // rebuild switched playlists, it has scheduled its own restore.
    if (anchor && anchoredRef && _currentRef == anchoredRef && _scrollRestoreRef == anchoredRef) {
        [self performScrollRestore];
    }
}

// Detection runs on a background queue and polls this counter per track, so a
// bump stops it there. It holds its own reference to the counter, and nothing
// else stops it once the panel is on the way out. At quit the shutdown gate's
// flag, which it polls too, stops a run this bump can't reach.
- (void)cancelGroupDetection {
    if (_groupDetectionGeneration) ++(*_groupDetectionGeneration);
}

- (void)dealloc {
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
    if (!_currentRef) return -1;
    const t_size index = _host.indexOf(*_currentRef);
    return index == SIZE_MAX ? -1 : (NSInteger)index;
}

- (NSDictionary *)savedAnchorForRef:(const simplaylist::PlaylistRef &)ref {
    const auto saved = _scrollAnchors.find(ref);
    return saved == _scrollAnchors.end() ? nil : saved->second;
}

#pragma mark - Playlist Data Loading (SPARSE MODEL)

- (void)recomputeGroupDurations {
    if (!_playlistView.showGroupDuration) {
        _playlistView.groupDurations = nil;
        return;
    }
    const NSInteger current = [self currentPlaylistIndex];
    if (current < 0) {
        _playlistView.groupDurations = nil;
        return;
    }
    if (_playlistView.groupStarts.count == 0) {
        _playlistView.groupDurations = nil;
        return;
    }

    auto pm = playlist_manager::get();
    metadb_handle_list handles;
    SPL_BEGIN(dur_handles);
    pm->playlist_get_all_items((t_size)current, handles);
    SPL_END(dur_handles, (int32_t)handles.get_count());
    [self recomputeGroupDurationsWithHandles:handles];
}

// What the headers show, from the layout when it's full. A sync prefix has no durations yet, nor
// does anything that hasn't reached a worker, so those walk.
- (void)pushGroupDurations {
    if (!_playlistView.showGroupDuration) {
        _playlistView.groupDurations = nil;
        return;
    }
    if (_rawLayout->groupStarts.count > 0 && _rawLayout->groupDurations.count == _rawLayout->groupStarts.count) {
        _playlistView.groupDurations = _rawLayout->groupDurations;
        return;
    }
    [self recomputeGroupDurations];
}

// Overload for callers that already hold the playlist's handle list: the fetch
// above copies the whole list (one refcount per item) on the main thread, and
// the sync detection path had just fetched the identical list.
- (void)recomputeGroupDurationsWithHandles:(const metadb_handle_list &)handles {
    if (!_playlistView.showGroupDuration) {
        _playlistView.groupDurations = nil;
        return;
    }
    if (!_currentRef) {
        _playlistView.groupDurations = nil;
        return;
    }
    NSArray<NSNumber *> *starts = _playlistView.groupStarts;
    if (starts.count == 0) {
        _playlistView.groupDurations = nil;
        return;
    }

    t_size itemCount = handles.get_count();

    SPL_BEGIN(dur_walk);
    NSMutableArray<NSNumber *> *durations = [NSMutableArray arrayWithCapacity:starts.count];
    for (NSUInteger g = 0; g < starts.count; g++) {
        t_size gs = (t_size)[starts[g] integerValue];
        t_size ge = (g + 1 < starts.count)
            ? (t_size)[starts[g + 1] integerValue]
            : itemCount;
        if (ge > itemCount) ge = itemCount;
        double total = 0;
        for (t_size i = gs; i < ge; i++) {
            double len = handles[i]->get_length();
            if (len > 0) total += len;
        }
        [durations addObject:@(total)];
    }
    _playlistView.groupDurations = durations;
    SPL_END(dur_walk, (int32_t)itemCount);
}

- (void)rebuildFromPlaylist {
    [self rebuildFromPlaylistCapturingAnchor:YES];
}

// captureAnchor NO keeps the anchor already stored for the current playlist: the caller
// took it before the viewport stopped reflecting the user's position.
- (void)rebuildFromPlaylistCapturingAnchor:(BOOL)captureAnchor {
    // Before anything reads a position: D19.
    simplaylist::ensureSchemaCurrent();
    simplaylist::scheduleOrphanSweep();
    SPL_SCOPE(rebuild);
    auto pm = playlist_manager::get();
    t_size activePlaylist = pm->get_active_playlist();
    const std::optional<simplaylist::PlaylistRef> activeRef = _host.refAt(activePlaylist);

    // Detect if we're switching to a different playlist (vs. refreshing the same one). Numbers
    // can't tell: a removal can give the next playlist the same one.
    const BOOL currentExists = [self currentPlaylistIndex] >= 0;
    const simplaylist::OpenTransition transition =
        simplaylist::classifyOpen(_currentRef, activeRef, currentExists, _playlistView.isDragging);
    const BOOL isSwitchingPlaylist = transition.switching;

    // Gone for good: a restored or duplicated playlist gets a new GUID.
    if (_currentRef && !currentExists) _scrollAnchors.erase(*_currentRef);

    // Save scroll anchor for BOTH playlist switches AND same-playlist refreshes
    // This prevents visual jumping when items are added/removed.
    //
    // During a drag, skip it only when SWITCHING: hovering over another
    // playlist mid-drag makes it active, and the outgoing playlist's viewport
    // may hold a mid-drag (autoscrolled) position that must not be saved.
    // A same-playlist refresh during a drag is the drop itself landing —
    // isDragging is still YES then, because AppKit clears it in
    // draggingSession:endedAtPoint:, after performDragOperation, while the
    // reorder callbacks are already queued on the main queue. Skipping the
    // capture there left the anchor from the last rebuild BEFORE the user
    // scrolled away, and the synchronous detection path's inline restore then
    // jumped the view back to it. The viewport at the drop is exactly the
    // position to keep.
    //
    // Skip it too when the playlist on screen has been removed. Its viewport is
    // nobody's position now.
    if (transition.keepOutgoing) {
        SPL_BEGIN(out_save);
        // Only save when the viewport reflects the user's position (a restore
        // has run, or there was nothing to restore) - never overwrite a good
        // anchor with a pre-restore viewport.
        if (_scrollPositionEstablished && captureAnchor) {
            NSDictionary *anchor = [self captureScrollAnchor];
            if (anchor) {
                _scrollAnchors[*_currentRef] = anchor;
            }
        }
        // The outgoing position and layout, independently of the anchor gate above. The layout
        // goes off main, if it has changed since its last save.
        if (isSwitchingPlaylist) {
            [self persistPositionForRef:*_currentRef];
            simplaylist::layoutCacheStore().saveIfNeeded(*_currentRef);
        }
        SPL_END(out_save, (int32_t)_playlistView.groupStarts.count);
    }

    // Reset flags for the new playlist. The established flag survives
    // same-playlist refreshes: the viewport is untouched, so it still reflects
    // the user's position and anchors must keep being saved.
    if (isSwitchingPlaylist) {
        _scrollPositionEstablished = NO;
        // A restore still waiting on the outgoing playlist dies with it. One that
        // waits out a first-visit detection can be pending for seconds. Left set,
        // the next playlist's completion would schedule a restore aimed at the old
        // playlist, which does nothing, and its position would never be established.
        _scrollRestoreRef.reset();
        if (_pendingCenterRef != activeRef) {
            _pendingCenterIndex = -1;
            _pendingCenterRef.reset();
        }
        // The outgoing playlist's art is no use now, and a restore can hold off the next plan.
        [self withdrawArtPlan];
    }
    _currentPlaylistInitialized = NO;

    // Invalidate any in-progress async group detection from the previous playlist.
    // Without this, switching to an ungrouped/empty playlist (which doesn't start
    // its own detection) leaves the generation counter unchanged, allowing stale
    // callbacks to apply old group data to the new playlist's view.
    ++(*_groupDetectionGeneration);

    // Clear cached data on any playlist change (incremental invalidation is
    // tracked in BACKLOG.md)
    [_playlistView clearFormattedValuesCache];
    // Queue positions go by track number, so any rebuild can move them, not only a switch.
    [_columnsController invalidateQueueMap];

    // Decoration index bindings are keyed by playlist position and are stale
    // after any rebuild.
    [_decorationCoordinator noteIndexMappingChanged];

    if (!activeRef) {
        [self applyRawLayout:simplaylist::flatLayout(0)];
        _currentRef.reset();
        _playlistView.sourcePlaylistIndex = -1;  // For drag validation
        _playlistView.sourcePlaylistRef = nil;
        SPL_DETECTED_UPTO(0);
        SPL_MARK(groups_complete, spl_probe::complete_empty);
        return;
    }

    _currentRef = activeRef;
    _playlistView.sourcePlaylistIndex = activePlaylist;  // For drag validation
    _playlistView.sourcePlaylistRef = @(activeRef->toString().c_str());
    t_size itemCount = pm->playlist_get_item_count(activePlaylist);

    // Cold start / first visit this session: seed the anchor from its own
    // persisted entry (independent of the layout cache, so it exists for
    // ungrouped playlists too). In-memory always wins.
    if (![self savedAnchorForRef:*activeRef]) {
        SPL_BEGIN(anchor_load);
        NSDictionary *persistedAnchor = [self loadPersistedScrollAnchorForRef:*activeRef];
        SPL_END(anchor_load);
        if (persistedAnchor) {
            _scrollAnchors[*activeRef] = persistedAnchor;
        }
    }

    if (itemCount == 0) {
        [self applyRawLayout:simplaylist::flatLayout(0)];
        SPL_DETECTED_UPTO(0);
        SPL_MARK(groups_complete, spl_probe::complete_empty);
        return;
    }

    // Check if grouping is enabled
    BOOL useGrouping = !_settings.headerPattern.empty();

    // Read before detection: the sync path's inline restore consumes it.
    BOOL wantsPendingCenter = (_pendingCenterIndex >= 0 && _pendingCenterRef == activeRef);

    if (useGrouping) {
        // The cache is for opening a playlist, cold start included. A refresh of the one on screen
        // never goes near it: what's on screen is at least as new as the file, and sorts, reorders
        // and tag edits keep the item count, so an entry would pass its checks and put the
        // pre-change layout back.
        BOOL cacheHit = NO;
        if (isSwitchingPlaylist) {
            SPL_BEGIN(cache);
            cacheHit = [self openCachedLayoutForRef:*activeRef playlist:activePlaylist itemCount:itemCount];
            SPL_END(cache, cacheHit ? 1 : 0);
        }

        if (cacheHit) {
            // The view is usable now, and validation is on its way.
            [self restoreBeforeFirstDrawForRef:*activeRef];
        } else if (!isSwitchingPlaylist && [self showsFullLayoutForItemCount:itemCount]) {
            // Same list length, same spec, with the whole list's groups up. They stay until
            // validation says otherwise, so no flat rows and nothing detected on main. A same-count
            // edit shows the old groups until then, and S20's incremental refresh fixes that.
            _currentPlaylistInitialized = YES;
            [self validateLayoutForPlaylist:activePlaylist itemCount:itemCount];
        } else {
            // Cache miss - fall back to existing detection paths
            BOOL hasSavedPosition = ([self savedAnchorForRef:*activeRef] != nil);

            if (hasSavedPosition) {
                // SYNCHRONOUS: Detect groups immediately for instant scroll restore
                _scrollRestoreRef = activeRef;
                [self detectGroupsForPlaylistSync:activePlaylist itemCount:itemCount];
            } else {
                // ASYNC: First visit or no saved position - async is fine
                [self detectGroupsForPlaylist:activePlaylist itemCount:itemCount];
            }
        }
    } else {
        // No grouping - just the item count
        [self applyRawLayout:simplaylist::flatLayout(itemCount)];
        SPL_DETECTED_UPTO(itemCount);
        SPL_MARK(groups_complete, spl_probe::complete_ungrouped);
        if (isSwitchingPlaylist) [self restoreBeforeFirstDrawForRef:*activeRef];
    }

    // Sync selection
    SPL_BEGIN(sel_sync);
    [self syncSelectionFromPlaylist];
    SPL_END(sel_sync);

    // Set focus
    t_size focusItem = pm->playlist_get_focus_item(activePlaylist);
    _playlistView.focusIndex = (focusItem != SIZE_MAX) ? (NSInteger)focusItem : -1;

    // Update playing indicator
    SPL_BEGIN(playing);
    [self updatePlayingIndicator];
    SPL_END(playing);

    // Display
    SPL_BEGIN(reload);
    [_playlistView reloadData];
    SPL_END(reload);

    // Scroll restoration
    //
    // If an inline restore centered the pending track, a deferred restore would
    // find no pending center left and scroll to the saved anchor, undoing a
    // cross-playlist Focus Playing Now. Only a pending center skips the deferred
    // restore: on cold start the inline one ran in loadView against the placeholder
    // frame, so that second run stays. A draw before it is at the right rows already
    // and asks for no art, which the second run does.
    BOOL centeredInline = wantsPendingCenter && _pendingCenterIndex < 0;
    if (isSwitchingPlaylist && !centeredInline) {
        if (useGrouping && ([self savedAnchorForRef:*activeRef] != nil || wantsPendingCenter)) {
            // The inline restore above has spent _scrollRestoreRef, and the
            // async case hasn't had one: set it for the run below in both.
            _scrollRestoreRef = activeRef;
            if (!_currentPlaylistInitialized && [self savedAnchorForRef:*activeRef] == nil) {
                // Progressive path: only flat rows exist so far. Center on them
                // now and leave the pending center and the restore marker set, so
                // the completion centers again on the grouped layout.
                [self scrollPlaylistIndexToCenter:_pendingCenterIndex];
            } else {
                [self scheduleDeferredScrollRestore];
            }
        } else if (!useGrouping) {
            _scrollRestoreRef = activeRef;
            [self scheduleDeferredScrollRestore];
        } else if (_currentPlaylistInitialized) {
            // Grouped, data already complete (cache hit), but no saved anchor:
            // nothing to restore - run the restore path anyway so the focus
            // fallback applies and the position is marked established.
            _scrollRestoreRef = activeRef;
            [self scheduleDeferredScrollRestore];
        }
        // Async detection path with no anchor: position is marked established
        // when detection completes (detectGroupsForPlaylist:).
    }
    // When NOT switching (just refreshing same playlist), keep current scroll position
}

- (void)scheduleDeferredScrollRestore {
    // Use weak self to avoid retain cycles and crashes if controller is deallocated
    __weak SimPlaylistController *weakSelf = self;
    const std::optional<simplaylist::PlaylistRef> target = _scrollRestoreRef;

    // Defer to next run loop iteration to let layout settle
    dispatch_async(dispatch_get_main_queue(), ^{
        SimPlaylistController *strongSelf = weakSelf;
        if (!strongSelf) return;

        // Only restore if we're still on the same playlist and still need to restore
        if (strongSelf->_scrollRestoreRef != target) return;
        if (strongSelf->_currentRef != target) return;

        SPL_BEGIN(restore_deferred);
        [strongSelf performScrollRestore];
        SPL_END(restore_deferred);
    });
}

// The view now shows what art should be asked for, and no draw has asked while the position wasn't
// final. A draw can't be counted on to ask soon enough, or at all if nothing moved.
- (void)scrollRestoreDidEnd {
    [_playlistView prepareArt];
    [_playlistView setNeedsDisplay:YES];
}

// The layout is up, so an anchor or a center says where the list lands, and no draw has to see it
// anywhere else first. With neither, the focus is what's left, and that stays with the deferred run: the
// view doesn't have this playlist's focus yet, and where a first visit lands is S18's.
- (void)restoreBeforeFirstDrawForRef:(const simplaylist::PlaylistRef &)ref {
    const BOOL centers = _pendingCenterIndex >= 0 && _pendingCenterRef == ref;
    if (!centers && ![self savedAnchorForRef:ref]) return;
    _scrollRestoreRef = ref;
    SPL_BEGIN(open_restore);
    [self performScrollRestore];
    SPL_END(open_restore);
}

- (void)performScrollRestore {
    if (!_scrollRestoreRef) return;
    if (!_playlistView || !_scrollView) {
        _scrollRestoreRef.reset();
        return;
    }

    // "Focus playing now" navigation takes priority over anchor restore.
    if (_pendingCenterIndex >= 0) {
        NSInteger centerIndex = _pendingCenterIndex;
        BOOL forThisPlaylist = (_pendingCenterRef == _currentRef);
        _pendingCenterIndex = -1;
        _pendingCenterRef.reset();
        if (forThisPlaylist) {
            [self scrollPlaylistIndexToCenter:centerIndex];
            _scrollRestoreRef.reset();
            _scrollPositionEstablished = YES;
            [self scrollRestoreDidEnd];
            return;
        }
        // Stale pending center (user switched elsewhere first): discard and
        // fall through to the normal anchor restore.
    }

    NSDictionary *anchor = [self savedAnchorForRef:*_scrollRestoreRef];
    if (anchor) {
        NSInteger playlistIndex = [anchor[kAnchorIndexKey] integerValue];
        CGFloat offset = [anchor[kAnchorOffsetKey] doubleValue];
        // Clamp to valid range (items may have been deleted after the anchor)
        if (playlistIndex >= _playlistView.itemCount) {
            playlistIndex = MAX(0, _playlistView.itemCount - 1);
            offset = 0;
        }
        [self scrollToPlaylistIndex:playlistIndex pixelOffset:offset];
    } else if (_playlistView.focusIndex >= 0) {
        // No saved position - center the focus item (first time viewing this playlist)
        [self scrollPlaylistIndexToCenter:_playlistView.focusIndex];
    }

    // Clear the restore marker; the viewport now reflects the user's position,
    // so it is safe to start saving anchors from it.
    _scrollRestoreRef.reset();
    _scrollPositionEstablished = YES;
    [self scrollRestoreDidEnd];
}

// Capture the current viewport position as a pixel-exact anchor: the first
// visible track's playlist index plus the pixel delta between the viewport top
// and that row's top. Returns nil when there is nothing to anchor to.
- (NSDictionary *)captureScrollAnchor {
    if (!_scrollView || !_playlistView) return nil;
    if (_playlistView.itemCount == 0) return nil;

    NSRect visibleRect = _scrollView.contentView.bounds;
    if (visibleRect.size.height <= 0) return nil;

    NSInteger firstRow = [_playlistView rowAtPoint:NSMakePoint(0, NSMinY(visibleRect))];
    if (firstRow < 0) firstRow = 0;

    NSInteger totalRows = [_playlistView rowCount];
    if (totalRows == 0) return nil;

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
            return @{kAnchorIndexKey: @(playlistIndex), kAnchorOffsetKey: @(offset)};
        }
    }

    return nil;
}

#pragma mark - Scroll primitives

// Scroll so the given track's row top sits `offset` pixels below the viewport
// top (offset may be negative to reveal its group header above it).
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

// The one way the groups change. What detection found becomes the model of record, and the
// view takes what the settings make of it. Group badges go by group index, which can now mean
// another group, and answers still in flight are dropped.
- (void)applyRawLayout:(const simplaylist::GroupLayout &)layout {
    _rawLayout = std::make_shared<const simplaylist::GroupLayout>(layout);
    [_decorationCoordinator noteGroupsChanged];
    [self pushDisplayLayout];
}

// The one way the rows change, with new groups or new settings. Once, and the frame is right
// when this returns. The prepared range counts rows, so it goes with them, here and only here.
- (void)pushDisplayLayout {
    SPL_BEGIN(apply);
    [_playlistView applyDisplayLayout:simplaylist::deriveDisplayLayout(*_rawLayout, simplaylist::displayPolicy(_settings))];
    _decorPreparedRange = NSMakeRange(NSNotFound, 0);
    SPL_END(apply, (int32_t)_rawLayout->groupStarts.count);
}

// FAST PARTIAL GROUP DETECTION: Only detect groups up to scroll anchor for instant restore
- (void)detectGroupsForPlaylistSync:(t_size)playlist itemCount:(t_size)itemCount {
    SPL_BEGIN(sync);
    // Where its completion saves: by then this number may name another playlist.
    const simplaylist::PlaylistRef playlistRef = *_currentRef;
    // Get the anchor position we need to scroll to
    NSDictionary *anchor = [self savedAnchorForRef:playlistRef];
    NSInteger anchorIndex = anchor ? [anchor[kAnchorIndexKey] integerValue] : 0;

    // Only detect groups up to anchor + buffer (for visible area)
    // Cap at 5000 to prevent main thread blocking for deep scroll positions
    static const t_size kMaxSyncDetect = 5000;
    // Buffer past the anchor so the visible area below it is fully grouped
    static const t_size kSyncDetectAnchorBuffer = 200;
    t_size detectUpTo = MIN(itemCount, MIN((t_size)anchorIndex + kSyncDetectAnchorBuffer, kMaxSyncDetect));

    // Increment generation to cancel any in-progress async detection
    auto generationCounter = _groupDetectionGeneration;
    NSInteger currentGeneration = ++(*generationCounter);

    // Fetch all handles: the sync pass below only walks [0, detectUpTo), but
    // the background continuation started at the end of this method consumes
    // the rest of the list.
    auto pm = playlist_manager::get();
    metadb_handle_list handles;
    SPL_BEGIN(sync_handles);
    pm->playlist_get_all_items(playlist, handles);
    SPL_END(sync_handles);

    // By value: the continuation below takes these with it.
    const std::string headerPattern = _settings.headerPattern;
    const std::string subgroupPattern = _settings.subgroupPattern;
    const bool showFirstSubgroup = _settings.showFirstSubgroup;
    const std::string specKey = simplaylist::groupSpec(_settings).key();

    // Compile header pattern
    SPL_BEGIN(sync_compile);
    titleformat_object::ptr headerScript =
        simplaylist::TitleFormatHelper::compileWithFallback(headerPattern.c_str(), nullptr);

    // Compile subgroup pattern (if any)
    titleformat_object::ptr subgroupScript;
    BOOL hasSubgroups = !subgroupPattern.empty();
    if (hasSubgroups) {
        subgroupScript = simplaylist::TitleFormatHelper::compileWithFallback(subgroupPattern.c_str(), nullptr);
    }
    SPL_END(sync_compile);

    // Build group data synchronously - only up to detectUpTo
    NSMutableArray<NSNumber *> *groupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *groupHeaders = [NSMutableArray array];

    // Build subgroup data
    NSMutableArray<NSNumber *> *subgroupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *subgroupHeaders = [NSMutableArray array];

    // Use shared SubgroupDetector to ensure consistent logic across all code paths
    SubgroupDetector subgroupDetector(showFirstSubgroup, g_subgroupDebugEnabled);

    std::string currentHeader;
    pfc::string8 formattedHeader;
    pfc::string8 formattedSubgroup;

    simplaylist::GroupBuildCallbacks buildCb;
    buildCb.formatHeader = [&](size_t i) {
        handles[i]->format_title(nullptr, formattedHeader, headerScript, nullptr);
        return formattedHeader.c_str();
    };
    if (hasSubgroups) {
        buildCb.formatSubgroup = [&](size_t i) {
            handles[i]->format_title(nullptr, formattedSubgroup, subgroupScript, nullptr);
            return formattedSubgroup.c_str();
        };
    }

    SPL_BEGIN(sync_build);
    simplaylist::buildGroups(0, MIN((size_t)detectUpTo, (size_t)handles.get_count()),
                             hasSubgroups, /* forceFirstNewGroup */ true,
                             currentHeader, subgroupDetector, buildCb,
                             groupStarts, groupHeaders, nil,
                             subgroupStarts, subgroupHeaders);
    SPL_END(sync_build);

    // Set partial data immediately - enough for visible area. The last group
    // ends at detectUpTo, not itemCount: the rest is still undetected.
    // Frame size gets updated again when full detection completes.
    SPL_BEGIN(sync_apply);
    simplaylist::GroupLayout prefixLayout = simplaylist::makeGroupLayout(itemCount, detectUpTo, groupStarts, groupHeaders,
                                                                         subgroupStarts, subgroupHeaders);
    prefixLayout.specKey = specKey;
    [self applyRawLayout:prefixLayout];
    SPL_END(sync_apply);
    SPL_DETECTED_UPTO(detectUpTo);

    // Restore scroll position immediately (we have enough groups)
    SPL_BEGIN(sync_restore);
    [self performScrollRestore];
    SPL_END(sync_restore);

    // handles is still owned here (moved into handlesPtr below), so reuse it
    // instead of refetching the same list.
    SPL_BEGIN(sync_dur);
    [self recomputeGroupDurationsWithHandles:handles];
    SPL_END(sync_dur);
    [_playlistView setNeedsDisplay:YES];

    // Continue detecting remaining groups in background
    if (detectUpTo < itemCount) {
        auto handlesPtr = makeDetectionTrackList(std::move(handles));
        // IMPORTANT: Use the actual subgroup state from detector, not subgroupHeaders.lastObject
        // because if showFirstSubgroup=OFF, the first subgroup wasn't added to the list.
        // Both kept as std::string: the NSString round-trip yielded nil for invalid
        // UTF-8, which silently reset the continuation state at the seam. The header
        // array holds @"" for such a header, so it can't seed the continuation either.
        std::string seamHeader(currentHeader);
        std::string lastSubgroup(subgroupDetector.getCurrentSubgroup());
        // Immutable, and what's on screen until this run's merge: the generation keeps it so.
        const simplaylist::GroupLayoutPtr prefix = _rawLayout;

        __weak typeof(self) weakSelf = self;
        SPL_BEGIN(cont_wait);
        simplaylist::dispatchAsyncGuarded(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), "Group detection continuation", ^{
            SPL_END(cont_wait);
            if (detectionIsStale(generationCounter, currentGeneration)) return;

            // Continue from where we left off
            NSMutableArray<NSNumber *> *moreGroupStarts = [NSMutableArray array];
            NSMutableArray<NSString *> *moreGroupHeaders = [NSMutableArray array];
            NSMutableArray<NSNumber *> *moreSubgroupStarts = [NSMutableArray array];
            NSMutableArray<NSString *> *moreSubgroupHeaders = [NSMutableArray array];

            std::string bgCurrentHeader(seamHeader);
            pfc::string8 bgFormattedHeader;
            pfc::string8 bgFormattedSubgroup;

            titleformat_object::ptr bgHeaderScript =
                simplaylist::TitleFormatHelper::compileWithFallback(headerPattern.c_str(), nullptr);

            titleformat_object::ptr bgSubgroupScript;
            if (hasSubgroups) {
                bgSubgroupScript = simplaylist::TitleFormatHelper::compileWithFallback(subgroupPattern.c_str(), nullptr);
            }

            // Use shared SubgroupDetector - initialized from sync portion's final state
            SubgroupDetector bgSubgroupDetector(showFirstSubgroup, g_subgroupDebugEnabled);
            bgSubgroupDetector.initFromState(lastSubgroup.c_str());

            // Continuation: no forced first group (the seam is only a group
            // boundary if the header actually changes from the sync portion).
            simplaylist::GroupBuildCallbacks buildCb;
            buildCb.formatHeader = [&](size_t i) {
                (*handlesPtr)[i]->format_title(nullptr, bgFormattedHeader, bgHeaderScript, nullptr);
                return bgFormattedHeader.c_str();
            };
            if (hasSubgroups) {
                buildCb.formatSubgroup = [&](size_t i) {
                    (*handlesPtr)[i]->format_title(nullptr, bgFormattedSubgroup, bgSubgroupScript, nullptr);
                    return bgFormattedSubgroup.c_str();
                };
            }
            buildCb.isCancelled = [&]() { return detectionIsStale(generationCounter, currentGeneration); };

            SPL_BEGIN(cont_build);
            if (!simplaylist::buildGroups(detectUpTo, handlesPtr->get_count(),
                                          hasSubgroups, /* forceFirstNewGroup */ false,
                                          bgCurrentHeader, bgSubgroupDetector, buildCb,
                                          moreGroupStarts, moreGroupHeaders, nil,
                                          moreSubgroupStarts, moreSubgroupHeaders)) {
                return;
            }

            // Whole list is detected now, so the last group ends at itemCount.
            simplaylist::GroupLayout full = simplaylist::continueLayout(
                *prefix, simplaylist::makeGroupLayout(itemCount, itemCount, moreGroupStarts, moreGroupHeaders,
                                                      moreSubgroupStarts, moreSubgroupHeaders));
            if (!completeLayoutForCache(full, specKey, *handlesPtr, generationCounter, currentGeneration)) return;
            SPL_END(cont_build);

            if (*generationCounter != currentGeneration) return;

            // Merge results on main thread
            SPL_BEGIN(cont_hop);
            simplaylist::dispatchAsyncGuarded(dispatch_get_main_queue(), "Group detection merge", ^{
                SPL_END(cont_hop);
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf) return;
                if (*generationCounter != currentGeneration) return;

                SPL_BEGIN(cont_merge);
                // Save scroll anchor BEFORE merging groups (new groups shift items)
                NSDictionary *mergeAnchor = [strongSelf captureScrollAnchor];

                [strongSelf applyRawLayout:full];
                SPL_END(cont_merge);
                SPL_DETECTED_UPTO(itemCount);

                // Restore scroll position pixel-exactly (new groups shifted items down)
                SPL_BEGIN(cont_anchor);
                if (mergeAnchor) {
                    [strongSelf scrollToPlaylistIndex:[mergeAnchor[kAnchorIndexKey] integerValue]
                                          pixelOffset:[mergeAnchor[kAnchorOffsetKey] doubleValue]];
                }
                SPL_END(cont_anchor);

                // NOW it's safe to save scroll positions - full data available
                strongSelf->_currentPlaylistInitialized = YES;

                SPL_BEGIN(cont_save);
                [strongSelf storeFullLayoutForRef:playlistRef];
                SPL_END(cont_save);

                SPL_BEGIN(cont_dur);
                [strongSelf pushGroupDurations];
                SPL_END(cont_dur);
                SPL_BEGIN(cont_reload);
                [strongSelf.playlistView reloadData];
                SPL_END(cont_reload);
                SPL_MARK(groups_complete, spl_probe::complete_sync_merge);
            });
        });
    } else {
        // Every group is up, and the headers have their durations from the walk above. What's left
        // for the cache is what comes off main, and validation does that on its way.
        _currentPlaylistInitialized = YES;
        [self validateLayoutForPlaylist:playlist itemCount:itemCount handles:std::move(handles) finishingSync:YES];
    }
    SPL_END(sync, (int32_t)detectUpTo, (int32_t)_playlistView.groupStarts.count, (int32_t)itemCount);
}

// PROGRESSIVE GROUP DETECTION: Shows UI immediately, detects groups without freezing
- (void)detectGroupsForPlaylist:(t_size)playlist itemCount:(t_size)itemCount {
    // Where its completion saves: by then this number may name another playlist.
    const simplaylist::PlaylistRef playlistRef = *_currentRef;

    // Increment generation to cancel any in-progress detection
    auto generationCounter = _groupDetectionGeneration;
    NSInteger currentGeneration = ++(*generationCounter);

    // IMMEDIATE: Set item count and show flat list right away
    SPL_BEGIN(async_flat);
    [self applyRawLayout:simplaylist::flatLayout(itemCount)];
    SPL_DETECTED_UPTO(0);
    SPL_END(async_flat);

    // Get all handles NOW (on main thread, this is fast as it's just pointer copies)
    auto pm = playlist_manager::get();
    metadb_handle_list handles;
    SPL_BEGIN(async_handles);
    pm->playlist_get_all_items(playlist, handles);
    SPL_END(async_handles);

    // Copy handles to a shared_ptr for thread safety
    auto handlesPtr = makeDetectionTrackList(std::move(handles));
    const std::string headerPattern = _settings.headerPattern;
    const std::string subgroupPattern = _settings.subgroupPattern;
    const bool showFirstSubgroup = _settings.showFirstSubgroup;
    const std::string specKey = simplaylist::groupSpec(_settings).key();

    // PROGRESSIVE: Detect groups in background without blocking UI
    __weak typeof(self) weakSelf = self;
    SPL_BEGIN(async_wait);
    simplaylist::dispatchAsyncGuarded(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), "Group detection", ^{
        SPL_END(async_wait);
        if (detectionIsStale(generationCounter, currentGeneration)) return;

        // Compile header pattern
        titleformat_object::ptr headerScript =
            simplaylist::TitleFormatHelper::compileWithFallback(headerPattern.c_str(), nullptr);

        // Compile subgroup pattern (if any)
        titleformat_object::ptr subgroupScript;
        BOOL hasSubgroups = !subgroupPattern.empty();
        if (hasSubgroups) {
            subgroupScript = simplaylist::TitleFormatHelper::compileWithFallback(subgroupPattern.c_str(), nullptr);
        }

        // Build group data
        NSMutableArray<NSNumber *> *groupStarts = [NSMutableArray array];
        NSMutableArray<NSString *> *groupHeaders = [NSMutableArray array];

        // Build subgroup data
        NSMutableArray<NSNumber *> *subgroupStarts = [NSMutableArray array];
        NSMutableArray<NSString *> *subgroupHeaders = [NSMutableArray array];

        // Use shared SubgroupDetector to ensure consistent logic across all code paths
        SubgroupDetector subgroupDetector(showFirstSubgroup, g_subgroupDebugEnabled);

        // format_title with metadb_handle is thread-safe for reading
        std::string currentHeader;
        pfc::string8 formattedHeader;
        pfc::string8 formattedSubgroup;

        simplaylist::GroupBuildCallbacks buildCb;
        buildCb.formatHeader = [&](size_t i) {
            (*handlesPtr)[i]->format_title(nullptr, formattedHeader, headerScript, nullptr);
            return formattedHeader.c_str();
        };
        if (hasSubgroups) {
            buildCb.formatSubgroup = [&](size_t i) {
                (*handlesPtr)[i]->format_title(nullptr, formattedSubgroup, subgroupScript, nullptr);
                return formattedSubgroup.c_str();
            };
        }
        buildCb.isCancelled = [&]() { return detectionIsStale(generationCounter, currentGeneration); };

        SPL_BEGIN(async_build);
        if (!simplaylist::buildGroups(0, handlesPtr->get_count(),
                                      hasSubgroups, /* forceFirstNewGroup */ true,
                                      currentHeader, subgroupDetector, buildCb,
                                      groupStarts, groupHeaders, nil,
                                      subgroupStarts, subgroupHeaders)) {
            return;
        }

        // The captured itemCount is the count these groups were detected against.
        simplaylist::GroupLayout detected =
            simplaylist::makeGroupLayout(itemCount, itemCount, groupStarts, groupHeaders, subgroupStarts, subgroupHeaders);
        if (!completeLayoutForCache(detected, specKey, *handlesPtr, generationCounter, currentGeneration)) return;
        SPL_END(async_build);

        if (*generationCounter != currentGeneration) return;

        // Update UI on main thread
        SPL_BEGIN(async_hop);
        simplaylist::dispatchAsyncGuarded(dispatch_get_main_queue(), "Group detection apply", ^{
            SPL_END(async_hop);
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            if (*generationCounter != currentGeneration) return;

            SPL_BEGIN(async_apply);
            // Headers are about to appear above the viewport, so capture the
            // position against the flat rows to re-establish it afterwards. Not
            // when a restore is pending, which positions the viewport itself
            // below. Not at the very top either: the flat anchor there is track 0,
            // and re-anchoring on it would push the first group header off screen.
            NSDictionary *applyAnchor = nil;
            if (!strongSelf->_scrollRestoreRef &&
                NSMinY(strongSelf->_scrollView.contentView.bounds) > 0) {
                applyAnchor = [strongSelf captureScrollAnchor];
            }

            [strongSelf applyRawLayout:detected];

            if (applyAnchor) {
                [strongSelf scrollToPlaylistIndex:[applyAnchor[kAnchorIndexKey] integerValue]
                                      pixelOffset:[applyAnchor[kAnchorOffsetKey] doubleValue]];
            }
            SPL_END(async_apply);
            SPL_DETECTED_UPTO(itemCount);

            // Full detection complete - safe to save scroll positions now
            strongSelf->_currentPlaylistInitialized = YES;

            [strongSelf storeFullLayoutForRef:playlistRef];

            const BOOL restoreWaits = strongSelf->_scrollRestoreRef.has_value();
            if (!restoreWaits) {
                // First visit, nothing to restore: the viewport (top, or
                // wherever the user scrolled during detection) IS the
                // position - start saving anchors from it.
                strongSelf->_scrollPositionEstablished = YES;
            }

            SPL_BEGIN(async_dur);
            [strongSelf pushGroupDurations];
            SPL_END(async_dur);
            SPL_BEGIN(async_reload);
            [strongSelf.playlistView reloadData];
            SPL_END(async_reload);

            // The groups have moved every row under the viewport, and the frame is right. No draw
            // gets to see them at the old pixel offset.
            if (restoreWaits) {
                SPL_BEGIN(open_restore);
                [strongSelf performScrollRestore];
                SPL_END(open_restore);
            }
            SPL_MARK(groups_complete, spl_probe::complete_async);
        });
    });
}

// =============================================================================
// LAYOUT CACHE AND SAVED POSITIONS
// =============================================================================

// Scroll anchors persist SEPARATELY from the layout cache (tiny per-playlist
// entries) so positions survive restarts for every playlist - including
// ungrouped ones - and survive a deleted or invalid layout file.
- (void)persistScrollAnchor:(NSDictionary *)anchor forRef:(const simplaylist::PlaylistRef &)ref {
    _anchorStore.save(ref, simplaylist::ScrollAnchor{(size_t)[anchor[kAnchorIndexKey] integerValue],
                                                     [anchor[kAnchorOffsetKey] doubleValue]});
}

- (NSDictionary *)loadPersistedScrollAnchorForRef:(const simplaylist::PlaylistRef &)ref {
    const std::optional<simplaylist::ScrollAnchor> stored = _anchorStore.load(ref);
    if (!stored) return nil;
    return @{kAnchorIndexKey: @((NSInteger)stored->index), kAnchorOffsetKey: @(stored->offset)};
}

// For the playlist currently on screen the LIVE viewport wins over the stored anchor - the stored
// one dates from the last switch-away and would silently drop any scrolling done since (the "gap
// after restart" bug). A playlist that's gone has nothing to save.
- (void)persistPositionForRef:(const simplaylist::PlaylistRef &)ref {
    if (!_host.exists(ref)) return;
    NSDictionary *anchor = nil;
    if (_currentRef == ref && _scrollPositionEstablished) {
        anchor = [self captureScrollAnchor];
    }
    if (!anchor) {
        anchor = [self savedAnchorForRef:ref];
    }
    if (anchor) {
        [self persistScrollAnchor:anchor forRef:ref];
    }
}

// Detection has finished, and the groups for the whole list are the model of record.
- (void)storeFullLayoutForRef:(const simplaylist::PlaylistRef &)ref {
    if (_host.exists(ref)) simplaylist::layoutCacheStore().put(ref, _rawLayout, simplaylist::kNoMetadbEpoch);
    [self persistPositionForRef:ref];
}

- (void)storeColumnGestureForQuit {
    [_columnsController storeGroupColumnGestureForQuit];
}

- (void)persistPositionForQuit {
    if (_currentRef) [self persistPositionForRef:*_currentRef];
}

// A refresh can keep what's on screen only if it's what detection would be checking.
- (BOOL)showsFullLayoutForItemCount:(t_size)itemCount {
    return _rawLayout->isFull() && _rawLayout->itemCount == itemCount &&
           _rawLayout->specKey == simplaylist::groupSpec(_settings).key();
}

// A hit: the file or the LRU has this spec and item count, and the tracks at its group starts are
// where they were. It's up with its durations at once, with no detection on main, and validation
// goes on off main for what the fingerprint can't see.
- (BOOL)openCachedLayoutForRef:(const simplaylist::PlaylistRef &)ref playlist:(t_size)playlist itemCount:(t_size)itemCount {
    const std::optional<simplaylist::GroupCacheStore::Hit> hit = simplaylist::layoutCacheStore().lookup(
        ref, simplaylist::groupSpec(_settings).key(), itemCount, simplaylist::kNoMetadbEpoch);
    if (!hit) return NO;

    metadb_handle_list handles;
    SPL_BEGIN(val_handles);
    playlist_manager::get()->playlist_get_all_items(playlist, handles);
    SPL_END(val_handles);

    SPL_BEGIN(cache_valid);
    const uint64_t fingerprint = simplaylist::fingerprintOfHandles(hit->layout->groupStarts, itemCount, handles);
    SPL_END(cache_valid);
    if (fingerprint != hit->layout->fingerprint) return NO;

    SPL_BEGIN(cache_apply);
    [self applyRawLayout:*hit->layout];
    SPL_END(cache_apply);
    SPL_DETECTED_UPTO(itemCount);

    _currentPlaylistInitialized = YES;
    [self pushGroupDurations];
    _scrollRestoreRef = ref;
    [self validateLayoutForPlaylist:playlist itemCount:itemCount handles:std::move(handles) finishingSync:NO];
    return YES;
}

- (void)validateLayoutForPlaylist:(t_size)playlist itemCount:(t_size)itemCount {
    metadb_handle_list handles;
    SPL_BEGIN(val_handles);
    playlist_manager::get()->playlist_get_all_items(playlist, handles);
    SPL_END(val_handles);
    [self validateLayoutForPlaylist:playlist itemCount:itemCount handles:std::move(handles) finishingSync:NO];
}

// Detects the whole list off main and compares it with what's up, which stays up meanwhile.
// finishingSync: the sync path had already covered the whole list, and this is its completion.
- (void)validateLayoutForPlaylist:(t_size)playlist
                        itemCount:(t_size)itemCount
                          handles:(metadb_handle_list &&)handles
                    finishingSync:(BOOL)finishingSync {
    // Where its completion saves: by then this number may name another playlist.
    const simplaylist::PlaylistRef playlistRef = *_currentRef;

    auto generationCounter = _groupDetectionGeneration;
    NSInteger currentGeneration = ++(*generationCounter);

    auto handlesPtr = makeDetectionTrackList(std::move(handles));
    const std::string headerPattern = _settings.headerPattern;
    const std::string subgroupPattern = _settings.subgroupPattern;
    const bool showFirstSubgroup = _settings.showFirstSubgroup;
    const std::string specKey = simplaylist::groupSpec(_settings).key();

    __weak typeof(self) weakSelf = self;
    SPL_BEGIN(val_bg);
    simplaylist::dispatchAsyncGuarded(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), "Group validation", ^{
        if (detectionIsStale(generationCounter, currentGeneration)) return;

        // Compile patterns
        titleformat_object::ptr headerScript =
            simplaylist::TitleFormatHelper::compileWithFallback(headerPattern.c_str(), nullptr);

        titleformat_object::ptr subgroupScript;
        BOOL hasSubgroups = !subgroupPattern.empty();
        if (hasSubgroups) {
            subgroupScript = simplaylist::TitleFormatHelper::compileWithFallback(subgroupPattern.c_str(), nullptr);
        }

        // Detect groups
        NSMutableArray<NSNumber *> *groupStarts = [NSMutableArray array];
        NSMutableArray<NSString *> *groupHeaders = [NSMutableArray array];
        NSMutableArray<NSNumber *> *subgroupStarts = [NSMutableArray array];
        NSMutableArray<NSString *> *subgroupHeaders = [NSMutableArray array];

        SubgroupDetector subgroupDetector(showFirstSubgroup, g_subgroupDebugEnabled);

        std::string currentHeader;
        pfc::string8 formattedHeader;
        pfc::string8 formattedSubgroup;

        simplaylist::GroupBuildCallbacks buildCb;
        buildCb.formatHeader = [&](size_t i) {
            (*handlesPtr)[i]->format_title(nullptr, formattedHeader, headerScript, nullptr);
            return formattedHeader.c_str();
        };
        if (hasSubgroups) {
            buildCb.formatSubgroup = [&](size_t i) {
                (*handlesPtr)[i]->format_title(nullptr, formattedSubgroup, subgroupScript, nullptr);
                return formattedSubgroup.c_str();
            };
        }
        buildCb.isCancelled = [&]() { return detectionIsStale(generationCounter, currentGeneration); };

        SPL_BEGIN(val_build);
        if (!simplaylist::buildGroups(0, handlesPtr->get_count(),
                                      hasSubgroups, /* forceFirstNewGroup */ true,
                                      currentHeader, subgroupDetector, buildCb,
                                      groupStarts, groupHeaders, nil,
                                      subgroupStarts, subgroupHeaders)) {
            return;
        }

        simplaylist::GroupLayout detected =
            simplaylist::makeGroupLayout(itemCount, itemCount, groupStarts, groupHeaders, subgroupStarts, subgroupHeaders);
        if (!completeLayoutForCache(detected, specKey, *handlesPtr, generationCounter, currentGeneration)) return;
        SPL_END(val_build);

        if (*generationCounter != currentGeneration) return;
        SPL_END(val_bg);

        // Compare with what's up, on main thread
        SPL_BEGIN(val_main);
        simplaylist::dispatchAsyncGuarded(dispatch_get_main_queue(), "Group validation apply", ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            if (*generationCounter != currentGeneration) return;

            // Raw against raw. The view's arrays are filtered under hideSingle, so comparing
            // those forced a reapply and a cache rewrite on every switch-in, on any playlist
            // with a single-subgroup group.
            const simplaylist::GroupLayout &shown = *strongSelf->_rawLayout;
            const BOOL groupsChanged = !simplaylist::equalRaw(shown, detected);
            // Nothing to move on screen: a length that changed under a header, or a list that
            // reads the same but no longer has the tracks the fingerprint sampled.
            const BOOL detailsChanged = shown.fingerprint != detected.fingerprint ||
                                        ![shown.groupDurations isEqualToArray:detected.groupDurations];
            SPL_END(val_main, groupsChanged ? 1 : 0);
            strongSelf->_currentPlaylistInitialized = YES;

            if (groupsChanged) {
                // Data changed (e.g. a tag edit the fingerprint can't see).
                // Capture the viewport position against the OLD layout first so
                // it can be re-established pixel-exactly in the new one.
                NSDictionary *applyAnchor = [strongSelf captureScrollAnchor];

                [strongSelf applyRawLayout:detected];

                // Re-establish the viewport position in the corrected layout
                if (applyAnchor) {
                    [strongSelf scrollToPlaylistIndex:[applyAnchor[kAnchorIndexKey] integerValue]
                                          pixelOffset:[applyAnchor[kAnchorOffsetKey] doubleValue]];
                }

                [strongSelf pushGroupDurations];
                [strongSelf.playlistView reloadData];
            } else if (detailsChanged) {
                strongSelf->_rawLayout = std::make_shared<const simplaylist::GroupLayout>(detected);
                [strongSelf pushGroupDurations];
                [strongSelf.playlistView setNeedsDisplay:YES];
            }

            // When nothing changed the store already holds what was just verified.
            if (groupsChanged || detailsChanged) {
                [strongSelf storeFullLayoutForRef:playlistRef];
            }
            SPL_MARK(groups_complete, finishingSync ? spl_probe::complete_sync_full : spl_probe::complete_validate);
        });
    });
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
    [self openActivePlaylistIfDifferent];
}

// A playlist was created, removed, or the tab order was rearranged. Runs on the main queue after
// the SDK has finished mutating, so the active playlist is authoritative here.
//
// Usually the playlist on screen is still active and only its number moved, which changes nothing
// held by ref. Its position stays, and so does a restore or a center on its way. But creating and
// activating, or removing the active playlist, makes another one active, and this event comes
// before the switch: by now both have happened. Both events land in the method below, so whichever
// comes first opens the playlist and the other finds nothing to do.
- (void)handlePlaylistSetChanged {
    if (_currentRef) _playlistView.sourcePlaylistIndex = [self currentPlaylistIndex];  // drag validation
    [self openActivePlaylistIfDifferent];
}

- (void)openActivePlaylistIfDifferent {
    if (_host.activePlaylist() == _currentRef) return;
    // A pushed index means nothing in another playlist.
    g_lastPushedFocus = simplaylist::kNoPushedFocus;
    [self rebuildFromPlaylist];
    [self refreshSelectionTracking];
}

// Resolve the playlist a user action should act on.
//
// A user action arrives from AppKit rather than the SDK, so it can land in the window between the
// active playlist changing and this controller being told. Every mutating delegate resolves
// through here and does nothing when the playlist on screen isn't the active one: its rows aren't
// that playlist's, so applying the action would mutate the wrong tracks. A rebuild is already on
// its way in that case.
- (BOOL)resolveActivePlaylist:(t_size *)outPlaylist {
    if (!_currentRef) return NO;
    t_size active = playlist_manager::get()->get_active_playlist();
    if (_host.refAt(active) != _currentRef) return NO;
    if (outPlaylist) *outPlaylist = active;
    return YES;
}

- (void)handleItemsAdded:(NSInteger)base count:(NSInteger)count {
    SPL_MARK(h_added);
    [self rebuildFromPlaylist];
}

- (void)handleItemsRemoved:(NSInteger)newCount {
    SPL_MARK(h_removed);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self rebuildFromPlaylist];
    [CATransaction commit];
}

- (void)handleItemsReordered {
    SPL_MARK(h_reordered);
    [self rebuildFromPlaylist];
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

- (void)handleItemsModified {
    SPL_MARK(h_modified);
    // Metadata changed - rebuild groups since discovery can change grouping
    // (e.g. tracks going from unknown to resolved album/artist)
    // rebuildFromPlaylist preserves scroll position via anchor mechanism
    [self rebuildFromPlaylist];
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

#pragma mark - Metadb Event Handlers

- (void)handleMetadbChanged:(std::shared_ptr<metadb_handle_list>)changed {
    SPL_MARK(h_metadb, changed ? (int32_t)changed->get_count() : 0);
    // Refresh when foobar2000 reads/updates tags for any track in the current
    // playlist (e.g., on first playback of an unanalyzed file). Filter to only
    // changes that affect our current playlist to avoid unnecessary rebuilds.
    if (!changed || changed->get_count() == 0) return;
    const NSInteger current = [self currentPlaylistIndex];
    if (current < 0) return;

    auto pm = playlist_manager::get();
    metadb_handle_list playlistHandles;
    pm->playlist_get_all_items((t_size)current, playlistHandles);
    if (playlistHandles.get_count() == 0) return;

    // Use a hash set of the changed handles for O(1) lookup
    std::unordered_set<metadb_handle*> changedSet;
    changedSet.reserve(changed->get_count());
    for (t_size i = 0; i < changed->get_count(); i++) {
        changedSet.insert((*changed)[i].get_ptr());
    }
    BOOL anyMatch = NO;
    for (t_size i = 0; i < playlistHandles.get_count(); i++) {
        if (changedSet.count(playlistHandles[i].get_ptr())) {
            anyMatch = YES;
            break;
        }
    }
    if (!anyMatch) return;

    // Cached decorations for changed handles are stale. This comes after the
    // filter because invalidating bumps the coordinator's generation and resets
    // the prepared range, which a change in another playlist has no reason to do.
    if (_decorationCoordinator) {
        [_decorationCoordinator handleMetadbChanged:*changed];
        _decorPreparedRange = NSMakeRange(NSNotFound, 0);
    }

    // Metadata may have changed grouping (e.g., album/artist resolved from ?).
    // rebuildFromPlaylist preserves scroll position via its anchor mechanism.
    [self rebuildFromPlaylist];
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
    const simplaylist::PlaylistRef selectedIn = *_currentRef;

    // Deferred one runloop turn (SDK calls must be on the main thread)
    __weak SimPlaylistController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        // Re-validate after the hop: a switch or an add/remove in between means
        // the captured indices no longer name the same tracks. A tab moving doesn't
        // change that, so the playlist's number is looked up again.
        SimPlaylistController *strongSelf = weakSelf;
        t_size stillActive;
        if (!strongSelf || ![strongSelf resolveActivePlaylist:&stillActive] ||
            strongSelf->_currentRef != selectedIn || pm->playlist_get_item_count(stillActive) != itemCount) {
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
    if (target != _currentRef) {
        // Center once the target playlist has rebuilt - consumed by
        // performScrollRestore with priority over the saved anchor.
        _pendingCenterIndex = index;
        _pendingCenterRef = target;
        playlist_manager::get()->set_active_playlist(playlist);
    } else {
        [self scrollPlaylistIndexToCenter:index];
    }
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
        if (!_scrollRestoreRef) {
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
    if (_scrollRestoreRef) return;

    AlbumArtCache *cache = [AlbumArtCache sharedCache];
    const ArtPlanInputs inputs{_currentRef, layoutGeneration, cache.generation, pixels,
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
            NSInteger groupIndex = [view groupIndexForRow:row];
            if (groupIndex >= 0 && groupIndex < (NSInteger)groupStarts.count) {
                NSInteger start = [groupStarts[groupIndex] integerValue];
                NSInteger end = (groupIndex + 1 < (NSInteger)groupStarts.count)
                    ? [groupStarts[groupIndex + 1] integerValue] : itemCount;
                NSString *header = (groupIndex < (NSInteger)groupHeaders.count)
                    ? groupHeaders[groupIndex] : @"";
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
    if (!handlesInPlace(dest, inserted, snapshot->handles)) {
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
    simplaylist::importURLsAsync(*_currentRef, insertAt, urls, keepOrder);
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

- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view filePathsForPlaylistIndices:(NSIndexSet *)indices {
    t_size activePlaylist;
    if (![self resolveActivePlaylist:&activePlaylist]) return nil;

    auto pm = playlist_manager::get();
    t_size itemCount = pm->playlist_get_item_count(activePlaylist);

    NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithCapacity:indices.count];

    [indices enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        if (idx < itemCount) {
            metadb_handle_ptr handle;
            if (pm->playlist_get_item_handle(handle, activePlaylist, idx)) {
                const char* path = handle->get_path();
                if (path) {
                    // nil on invalid UTF-8 — addObject:nil would throw at drag start
                    NSString *pathStr = [NSString stringWithUTF8String:path];
                    if (pathStr) [paths addObject:pathStr];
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
        captured->source = _currentRef;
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
    simplaylist::importFb2kPathsAsync(*_currentRef, insertAt, paths);
}

@end

#if SIMPLAYLIST_PROBE
@implementation SimPlaylistController (OpenPathProbe)

- (BOOL)probeAnchorIndex:(NSInteger *)outIndex offset:(double *)outOffset {
    NSDictionary *anchor = [self captureScrollAnchor];
    if (!anchor) return NO;
    *outIndex = [anchor[kAnchorIndexKey] integerValue];
    *outOffset = [anchor[kAnchorOffsetKey] doubleValue];
    return YES;
}

- (BOOL)probeSavedAnchorForPlaylist:(NSUInteger)playlist index:(NSInteger *)outIndex offset:(double *)outOffset {
    const std::optional<simplaylist::PlaylistRef> ref = _host.refAt(playlist);
    NSDictionary *anchor = ref ? [self savedAnchorForRef:*ref] : nil;
    if (!anchor && ref) anchor = [self loadPersistedScrollAnchorForRef:*ref];
    if (!anchor) return NO;
    *outIndex = [anchor[kAnchorIndexKey] integerValue];
    *outOffset = [anchor[kAnchorOffsetKey] doubleValue];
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

@end
#endif  // SIMPLAYLIST_PROBE
