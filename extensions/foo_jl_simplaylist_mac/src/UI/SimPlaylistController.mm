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

// What's out off main for a panel, one at a time: a new job cancels the one before it.
enum class PanelJob {
    None,
    Continuation,  // the whole list, to correct a window
    Validation,    // the whole list, to check what's up
    Span,          // what an edit touched, with a shifted layout up (S20)
};

// A lookup of where the metadb's changed tracks are in the list on screen, kept on main while it's off it,
// and how things stood when the tracks changed, which is when the flush that brought them began.
struct PendingFind {
    simplaylist::ChangedTracksPtr changed;
    uint64_t tracksGeneration = 0;  // the list it looks in: an answer about another is asked again
    uint64_t openGeneration = 0;    // an open since then read the list after the change
    uint64_t jobsBefore = 0;        // a job started since then reads after it too
    uint64_t windowsBefore = 0;     // and so does a window read since then
    uint64_t editsBefore = 0;       // an edit's refresh since then has dropped every decoration by track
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
    // The groups as detection produced them: the model of record. Comparisons and cache
    // saves read this. The view holds what the settings make of it, which can't stand
    // in for it. Written only by -applyRawLayout:; never null.
    simplaylist::GroupLayoutPtr _rawLayout;
    // Tracks to an estimated group while a window's up. It stays with the window, as a new K would
    // renumber the groups a badge and a duration go by. 0 with anything else up.
    size_t _estimatedK;
    // What _rawLayout still has to read, in its positions, when it's a layout applyDelta shifted and its
    // span is off main (S20), or the whole list when a refresh kept the groups up for validation to check.
    // Such a layout is never cached: inside this its groups are what's left of the old ones. Written by
    // -applyRawLayout:estimatedK:dirty:, that refresh, and where a span or validation takes its answer.
    std::optional<simplaylist::IndexRange> _rawDirty;
    // The metadb epoch _rawLayout is known right at (S21): the one a full detection or validation of it was
    // asked for at, or the one a clean hit was clean at, kept through the spans built on it, as they read
    // only what they touched. kNoMetadbEpoch for anything else. What a put stamps the store's entry with,
    // so an entry is clean only while no metadb change has come since its tracks were read.
    uint64_t _rawEpoch;
    // The store's mark sequence when the list _rawLayout went by was taken: a continuation's or a validation's,
    // a span's own, as every mark on the list on screen since its base came to it as an edit, or the sequence a
    // clean hit was opened at. 0 for anything else. What a put carries, so a mark that came after that read,
    // such as an item event between the host switching away and the panel hearing of it, stays.
    uint64_t _rawMarks;
    // The list on screen as an open or a flush last took it, for what reads it next. Null when nothing has
    // needed one since the last open. Let go of at quit, as it holds the host's handles.
    simplaylist::TrackListPtr _tracks;
    uint64_t _tracksGeneration;  // moves whenever _tracks is taken again
    uint64_t _tracksMarks;       // the store's mark sequence when it was taken, 0 with none
    PanelJob _job;
    // Counts a lookup's answer goes by: opens, jobs started, windows read, edits' refreshes.
    uint64_t _openGeneration;
    uint64_t _jobsStarted;
    uint64_t _windowsRead;
    uint64_t _editRefreshes;
    // The one lookup out, and its number: an answer with another is ignored. It holds the changed tracks, which the
    // worker's answer mustn't. At most one is out per panel. Notes while it is join _findNext, one set with how
    // things stood at the newest of them, which goes when the one out comes back, or with it if it's sent back to
    // a list taken again. So a burst of flushes while one is out costs two lookups in all, and every note's tracks
    // are looked for. An open lets go of _findNext, as it read the list after every note so far.
    std::optional<PendingFind> _findOut;
    uint64_t _findRequest;
    std::optional<PendingFind> _findNext;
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
// True once the viewport reflects the user's position for the current playlist
// (after restore ran, or when there was nothing to restore). Gates anchor
// saving so a pre-restore viewport never overwrites a good anchor.
@property (nonatomic, assign) BOOL scrollPositionEstablished;
@property (nonatomic, assign) NSInteger pendingCenterIndex;  // see _pendingCenterRef

- (void)pushGroupDurations;
- (void)applyRawLayout:(const simplaylist::GroupLayout &)layout;
- (void)applyRawLayout:(const simplaylist::GroupLayout &)layout estimatedK:(size_t)estimatedK;
- (void)applyRawLayout:(const simplaylist::GroupLayout &)layout
            estimatedK:(size_t)estimatedK
                 dirty:(std::optional<simplaylist::IndexRange>)dirty;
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
        _scrollPositionEstablished = NO;
        _pendingCenterIndex = -1;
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
    // The background builder waits a few seconds after the last of these (N1).
    simplaylist::backgroundBuilderNoteActivity();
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

    // A window has restored it. The ungrouped path leaves a same-playlist refresh's viewport
    // where it is, at a pixel offset that now shows other tracks. If the rebuild switched
    // playlists, it has landed on its own.
    if (anchor && anchoredRef && _currentRef == anchoredRef && _scrollRestoreRef == anchoredRef) {
        [self performScrollRestore];
    }
}

// A running job looks at this between chunks, and one still queued as it starts. A completion on
// its way to main looks once more. At quit the shutdown gate's flag, which they all read too, stops
// what this can't reach.
- (void)cancelGroupDetection {
    _detector.cancelAll();
    _job = PanelJob::None;
}

// At quit, after the saves: the list, the lookups and a held press hold the host's handles, which mustn't be
// let go of past on_quit. An answer still to come finds nothing to go by.
- (void)releaseTracksForQuit {
    [self setTracks:nullptr];
    [_playlistView dropPress];
    _findOut.reset();
    _findNext.reset();
}

- (simplaylist::GroupSpec)backgroundBuildSpec {
    return simplaylist::groupSpec(_settings);
}

- (BOOL)isIdleForBackgroundBuild {
    return _job == PanelJob::None && !_findOut && !_findNext && _estimatedK == 0;
}

// Every time the list is taken again, so a lookup about the one before is asked again. The store is made here if
// it isn't yet, so every mark from this read on is kept.
- (void)setTracks:(simplaylist::TrackListPtr)tracks {
    _tracksMarks = tracks ? simplaylist::layoutCacheStore().markSequence() : 0;
    _tracks = std::move(tracks);
    _tracksGeneration++;
}

// The mark sequence a job or a span reading this list goes by: _tracks's, which every one of them reads, or 0, which
// clears no mark, for any other.
- (uint64_t)marksOfTracks:(const simplaylist::TrackListPtr &)tracks {
    return tracks && tracks == _tracks ? _tracksMarks : 0;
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

// What the headers show. It's always the layout's: detection sums it off main as it reads. The view
// numbers its groups with any estimated ones in, so this comes after the push of those groups.
- (void)pushGroupDurations {
    const BOOL shown = _playlistView.showGroupDuration && _rawLayout->groupStarts.count > 0 &&
                       _rawLayout->groupDurations.count == _rawLayout->groupStarts.count;
    SPL_BEGIN(dur_walk);
    _playlistView.groupDurations = shown ? simplaylist::displayGroupDurations(_rawLayout->groupDurations,
                                                                              _playlistView.detectedGroupRange,
                                                                              _playlistView.groupStarts.count)
                                         : nil;
    SPL_END(dur_walk, (int32_t)_rawLayout->groupStarts.count);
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
    // Every change to a playlist comes through here or -applyEdits:, and a correction through neither, as
    // it changes no track.
    [_playlistView tracksMayHaveChanged];
    // Whatever path follows takes the list again if it reads it, and reads the metadb after any change a
    // lookup still out was asked about.
    [self setTracks:nullptr];
    _openGeneration++;
    _findNext.reset();
    // What goes up from here isn't known right at any epoch, or past any mark, until the path it takes says so.
    _rawEpoch = simplaylist::kNoMetadbEpoch;
    _rawMarks = 0;
    auto pm = playlist_manager::get();
    t_size activePlaylist = pm->get_active_playlist();
    const std::optional<simplaylist::PlaylistRef> activeRef = _host.refAt(activePlaylist);
    // Before anything here reads the metadb: a background build pauses at its next chunk, and one of this playlist
    // stops, as what follows saves its layout (N1).
    simplaylist::backgroundBuilderNoteOpen(activeRef);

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
    // scrolled away, and a window's inline restore would then jump the view
    // back to it. The viewport at the drop is exactly the position to keep.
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
        // A restore still waiting on the outgoing playlist dies with it.
        _scrollRestoreRef.reset();
        if (_pendingCenterRef != activeRef) {
            _pendingCenterIndex = -1;
            _pendingCenterRef.reset();
        }
        // The outgoing playlist's art is no use now, and a restore can hold off the next plan.
        [self withdrawArtPlan];
    }

    // Invalidate any in-progress async group detection from the previous playlist.
    // Without this, switching to an ungrouped/empty playlist, which doesn't start its
    // own detection, would let a stale completion apply old groups to the new playlist.
    [self cancelGroupDetection];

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
        // Nothing to restore, so the viewport is the user's from here on. Otherwise only a restore sets this, and an
        // ungrouped list filled while on screen never has one: it would keep no position when it's left (D57).
        _scrollPositionEstablished = YES;
        [self applyRawLayout:simplaylist::flatLayout(0)];
        SPL_DETECTED_UPTO(0);
        SPL_MARK(groups_complete, spl_probe::complete_empty);
        return;
    }

    // Check if grouping is enabled
    BOOL useGrouping = !_settings.headerPattern.empty();

    // Read before anything lands: a landing consumes it.
    BOOL wantsPendingCenter = (_pendingCenterIndex >= 0 && _pendingCenterRef == activeRef);

    if (useGrouping) {
        // The cache is for opening a playlist, cold start included. A refresh of the one on screen
        // never goes near it: what's on screen is at least as new as the file, and sorts, reorders
        // and tag edits keep the item count, so an entry would pass its checks and put the
        // pre-change layout back.
        BOOL cacheHit = NO;
        if (isSwitchingPlaylist) {
            int32_t freshness = 0;
            SPL_BEGIN(cache);
            cacheHit = [self openCachedLayoutForRef:*activeRef playlist:activePlaylist itemCount:itemCount freshness:&freshness];
            SPL_END(cache, cacheHit ? 1 : 0, freshness);
        }

        if (cacheHit) {
            // The view is usable now, and validation is on its way.
            [self restoreBeforeFirstDrawForRef:*activeRef];
        } else if (!isSwitchingPlaylist && [self showsFullLayoutForItemCount:itemCount]) {
            // Same list length, same spec, with the whole list's groups up. They stay until
            // validation says otherwise, so no window and nothing detected on main. Since S20 only an
            // edit applyDelta can't build on gets here, a sort or another replaceAll that kept the count,
            // and shows the old groups until then. They're all still to read meanwhile: an edit's span
            // built on them would pass the fingerprint for the list as it is, so nothing is cached.
            _rawDirty = simplaylist::IndexRange{0, itemCount};
            [self validateLayoutForPlaylist:activePlaylist];
        } else {
            [self openWindowForRef:*activeRef playlist:activePlaylist itemCount:itemCount];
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

    // Every path above has landed, so a draw from here on is at the right rows. A panel still to get
    // its real frame goes once more on the next turn. Until then a draw there asks for no art, which
    // that run does.
    if (simplaylist::openNeedsSecondRun(isSwitchingPlaylist, wantsPendingCenter, _playlistView.window != nil)) {
        _scrollRestoreRef = activeRef;
        [self scheduleDeferredScrollRestore];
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

// Where this playlist lands, going by what's held for it now. The focus is the host's, as the view
// doesn't have this playlist's yet on the way in.
- (std::optional<simplaylist::RestoreIntent>)landingForRef:(const simplaylist::PlaylistRef &)ref count:(size_t)count {
    std::optional<size_t> center;
    if (_pendingCenterIndex >= 0 && _pendingCenterRef == ref) center = (size_t)_pendingCenterIndex;
    std::optional<simplaylist::ScrollAnchor> anchor;
    if (NSDictionary *saved = [self savedAnchorForRef:ref]) {
        anchor = simplaylist::ScrollAnchor{(size_t)[saved[kAnchorIndexKey] integerValue], [saved[kAnchorOffsetKey] doubleValue]};
    }
    return simplaylist::restoreIntentFor(ref, count, center, anchor, _host.focusItem(ref));
}

// The layout is up, so no draw has to see the list anywhere but where it lands.
- (void)restoreBeforeFirstDrawForRef:(const simplaylist::PlaylistRef &)ref {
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

    // "Focus playing now" navigation takes priority over anchor restore, and a center is used once. One
    // aimed elsewhere (the user switched elsewhere first) goes too.
    const std::optional<simplaylist::RestoreIntent> landing =
        [self landingForRef:*_scrollRestoreRef count:(size_t)_playlistView.itemCount];
    _pendingCenterIndex = -1;
    _pendingCenterRef.reset();
    if (landing && landing->kind == simplaylist::RestoreIntent::Anchor) {
        [self scrollToPlaylistIndex:(NSInteger)landing->index pixelOffset:landing->offset];
    } else if (landing) {
        // A center, or a first visit: the focus, or with none the first track, which is the top.
        [self scrollPlaylistIndexToCenter:(NSInteger)landing->index];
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
    [self applyRawLayout:layout estimatedK:0];
}

- (void)applyRawLayout:(const simplaylist::GroupLayout &)layout estimatedK:(size_t)estimatedK {
    [self applyRawLayout:layout estimatedK:estimatedK dirty:std::nullopt];
}

// dirty: the layout is one applyDelta shifted, with this still to read, and isn't to be cached.
- (void)applyRawLayout:(const simplaylist::GroupLayout &)layout
            estimatedK:(size_t)estimatedK
                 dirty:(std::optional<simplaylist::IndexRange>)dirty {
    _rawLayout = std::make_shared<const simplaylist::GroupLayout>(layout);
    _estimatedK = estimatedK;
    _rawDirty = dirty;
    [_decorationCoordinator noteGroupsChanged];
    [self pushDisplayLayout];
}

// The one way the rows change, with new groups or new settings. Once, and the frame is right
// when this returns. The prepared range counts rows, so it goes with them, here and only here.
- (void)pushDisplayLayout {
    SPL_BEGIN(apply);
    [_playlistView applyDisplayLayout:simplaylist::deriveDisplayLayout(*_rawLayout, simplaylist::displayPolicy(_settings), _estimatedK)];
    _decorPreparedRange = NSMakeRange(NSNotFound, 0);
    SPL_END(apply, (int32_t)_rawLayout->groupStarts.count);
}

// A miss: nothing saved fits this list. The groups around where it lands go up now, at a cost that doesn't
// depend on how deep that is, with estimated groups around them, and it lands there before its first draw,
// by the frame it has: see openNeedsSecondRun for a panel with no window yet.
// The whole list is detected off main, and -continuationDidFinish: takes that with the viewport held.
- (void)openWindowForRef:(const simplaylist::PlaylistRef &)ref playlist:(t_size)playlist itemCount:(t_size)itemCount {
    SPL_BEGIN(sync);
    SPL_BEGIN(sync_handles);
    simplaylist::TrackListPtr tracks = _host.snapshotAt(playlist);
    SPL_END(sync_handles);
    [self setTracks:tracks];
    _windowsRead++;
    const simplaylist::GroupSpec spec = simplaylist::groupSpec(_settings);

    const std::optional<simplaylist::RestoreIntent> landing = [self landingForRef:ref count:itemCount];
    const size_t after = simplaylist::windowTracksAfter(_scrollView.contentView.bounds.size.height,
                                                        NSScreen.mainScreen.frame.size.height, _playlistView.rowHeight);
    // With its compile and its read timed inside.
    const simplaylist::GroupLayoutPtr window =
        _detector.detectWindowNow(tracks, spec, landing ? landing->index : 0, simplaylist::kWindowTracksBefore, after);
    const size_t estimatedK = simplaylist::estimateGroupSize(simplaylist::layoutCacheStore().staleAverageGroupSize(ref), *window);

    SPL_BEGIN(sync_apply);
    [self applyRawLayout:*window estimatedK:estimatedK];
    SPL_END(sync_apply);
    SPL_DETECTED_UPTO(window->detectedEnd);

    SPL_BEGIN(sync_restore);
    _scrollRestoreRef = ref;
    [self performScrollRestore];
    SPL_END(sync_restore);

    SPL_BEGIN(sync_dur);
    [self pushGroupDurations];
    SPL_END(sync_dur);
    [_playlistView setNeedsDisplay:YES];

    if (window->isFull()) {
        // Every group is up with its durations. What's left for the cache is what comes off main,
        // and validation does that on its way.
        [self validateLayoutWithTracks:std::move(tracks) ref:ref finishingSync:YES];
    } else {
        [self startContinuationWithTracks:std::move(tracks) ref:ref itemCount:itemCount];
    }
    SPL_END(sync, (int32_t)window->detectedEnd, (int32_t)window->groupStarts.count, (int32_t)itemCount);
}

// The whole list off main, to correct the window that's up.
- (void)startContinuationWithTracks:(simplaylist::TrackListPtr)tracks
                                ref:(const simplaylist::PlaylistRef &)ref
                          itemCount:(t_size)itemCount {
    simplaylist::LayoutDetector::Job job;
    job.path = simplaylist::LayoutDetector::Path::Continuation;
    job.spec = simplaylist::groupSpec(_settings);
    job.tracks = std::move(tracks);
    const simplaylist::PlaylistRef playlistRef = ref;
    __weak SimPlaylistController *weakSelf = self;
    _job = PanelJob::Continuation;
    _jobsStarted++;
    const uint64_t epoch = simplaylist::metadbEpoch();  // as validation's
    const uint64_t marks = [self marksOfTracks:job.tracks];
    _detector.detectAsync(std::move(job), [weakSelf, playlistRef, itemCount, epoch, marks](simplaylist::GroupLayoutPtr full) {
        SPL_END(cont_hop);
        [weakSelf continuationDidFinish:full ref:playlistRef itemCount:itemCount epoch:epoch marks:marks];
    });
}

- (void)continuationDidFinish:(const simplaylist::GroupLayoutPtr &)full
                          ref:(const simplaylist::PlaylistRef &)playlistRef
                    itemCount:(t_size)itemCount
                        epoch:(uint64_t)epoch
                        marks:(uint64_t)marks {
    _job = PanelJob::None;
    SPL_BEGIN(cont_merge);
    // What's in view now, against the estimated groups: wherever the user has gone, it's the same
    // track at the same pixels after this. What's above it and the knob are what move.
    NSDictionary *mergeAnchor = [self captureScrollAnchor];

    [self applyRawLayout:*full];
    _rawEpoch = epoch;
    _rawMarks = marks;
    SPL_END(cont_merge);
    SPL_DETECTED_UPTO(itemCount);

    // Restore scroll position pixel-exactly (new groups shifted items down)
    SPL_BEGIN(cont_anchor);
    if (mergeAnchor) {
        [self scrollToPlaylistIndex:[mergeAnchor[kAnchorIndexKey] integerValue]
                        pixelOffset:[mergeAnchor[kAnchorOffsetKey] doubleValue]];
    }
    SPL_END(cont_anchor);

    SPL_BEGIN(cont_save);
    [self storeFullLayoutForRef:playlistRef];
    SPL_END(cont_save);

    SPL_BEGIN(cont_dur);
    [self pushGroupDurations];
    SPL_END(cont_dur);
    SPL_BEGIN(cont_reload);
    [self.playlistView reloadData];
    SPL_END(cont_reload);
    SPL_MARK(groups_complete, spl_probe::complete_sync_merge);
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

// Detection has finished, and the groups for the whole list are the model of record. With the position.
- (void)storeFullLayoutForRef:(const simplaylist::PlaylistRef &)ref {
    [self putLayoutForRef:ref];
    [self persistPositionForRef:ref];
}

// What's up goes in the store, stamped with the epoch it's known right at and the mark sequence of the read it
// went by, which clears the entry's marks from before that read: an open takes it as clean while that's the epoch
// and nothing marks it again (S21). Contents the entry already has are no write. Never a layout applyDelta shifted
// whose span is still out, nor groups a refresh kept before validation's answer: what's dirty in them is from
// before the change.
- (void)putLayoutForRef:(const simplaylist::PlaylistRef &)ref {
    if (_host.exists(ref) && !_rawDirty) simplaylist::layoutCacheStore().put(ref, _rawLayout, _rawEpoch, _rawMarks);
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

// A hit: the file or the LRU has this spec and item count. It's up with its durations at once, with no
// detection on main. A clean one (S21) was put at the metadb epoch now and nothing has marked it since, so
// it goes up as it is: no list taken, no fingerprint, no validation. Any other needs the tracks at its group
// starts where they were, and validation goes on off main for what the fingerprint can't see.
// *outFreshness: GroupCacheStore::Freshness, for the probe, left at 0 with no entry for this spec and count.
- (BOOL)openCachedLayoutForRef:(const simplaylist::PlaylistRef &)ref
                      playlist:(t_size)playlist
                     itemCount:(t_size)itemCount
                     freshness:(int32_t *)outFreshness {
    const uint64_t epoch = simplaylist::metadbEpoch();
    const std::optional<simplaylist::GroupCacheStore::Hit> hit = simplaylist::layoutCacheStore().lookup(
        ref, simplaylist::groupSpec(_settings).key(), itemCount, epoch);
    if (!hit) return NO;
    *outFreshness = (int32_t)hit->freshness;

    if (hit->clean()) {
        SPL_BEGIN(cache_apply);
        [self applyRawLayout:*hit->layout];
        SPL_END(cache_apply);
        _rawEpoch = epoch;
        // Clean: nothing has marked it since the read its put went by, so it's right past every mark so far.
        _rawMarks = simplaylist::layoutCacheStore().markSequence();
        SPL_DETECTED_UPTO(itemCount);
        [self pushGroupDurations];
        _scrollRestoreRef = ref;
        SPL_MARK(groups_complete, spl_probe::complete_clean);
        return YES;
    }

    SPL_BEGIN(val_handles);
    simplaylist::TrackListPtr tracks = _host.snapshotAt(playlist);
    SPL_END(val_handles);
    [self setTracks:tracks];

    SPL_BEGIN(cache_valid);
    const uint64_t fingerprint = simplaylist::layoutFingerprint(hit->layout->groupStarts, itemCount, *tracks);
    SPL_END(cache_valid);
    if (fingerprint != hit->layout->fingerprint) return NO;

    SPL_BEGIN(cache_apply);
    [self applyRawLayout:*hit->layout];
    SPL_END(cache_apply);
    SPL_DETECTED_UPTO(itemCount);

    [self pushGroupDurations];
    _scrollRestoreRef = ref;
    [self validateLayoutWithTracks:std::move(tracks) ref:ref finishingSync:NO];
    return YES;
}

- (void)validateLayoutForPlaylist:(t_size)playlist {
    SPL_BEGIN(val_handles);
    simplaylist::TrackListPtr tracks = _host.snapshotAt(playlist);
    SPL_END(val_handles);
    [self setTracks:tracks];
    [self validateLayoutWithTracks:std::move(tracks) ref:*_currentRef finishingSync:NO];
}

// Detects the whole list off main and compares it with what's up, which stays up meanwhile.
// finishingSync: a window had already covered the whole list, and this is its completion.
- (void)validateLayoutWithTracks:(simplaylist::TrackListPtr)tracks
                             ref:(const simplaylist::PlaylistRef &)playlistRef
                   finishingSync:(BOOL)finishingSync {
    simplaylist::LayoutDetector::Job job;
    job.path = simplaylist::LayoutDetector::Path::Validation;
    job.spec = simplaylist::groupSpec(_settings);
    job.tracks = std::move(tracks);

    // By ref, where its completion saves: by then a number may name another playlist. The epoch it's asked
    // for at, on main: what it reads is right at that one, and a metadb change since leaves its put unclean.
    __weak SimPlaylistController *weakSelf = self;
    _job = PanelJob::Validation;
    _jobsStarted++;
    const uint64_t epoch = simplaylist::metadbEpoch();
    const uint64_t marks = [self marksOfTracks:job.tracks];
    _detector.detectAsync(std::move(job), [weakSelf, playlistRef, finishingSync, epoch, marks](simplaylist::GroupLayoutPtr detected) {
        [weakSelf validationDidFinish:detected ref:playlistRef finishingSync:finishingSync epoch:epoch marks:marks];
    });
}

- (void)validationDidFinish:(const simplaylist::GroupLayoutPtr &)detected
                        ref:(const simplaylist::PlaylistRef &)playlistRef
              finishingSync:(BOOL)finishingSync
                      epoch:(uint64_t)epoch
                      marks:(uint64_t)marks {
    _job = PanelJob::None;
    // Raw against raw. The view's arrays are filtered under hideSingle, so comparing
    // those forced a reapply and a cache rewrite on every switch-in, on any playlist
    // with a single-subgroup group.
    const simplaylist::GroupLayout &shown = *_rawLayout;
    const BOOL groupsChanged = !simplaylist::equalRaw(shown, *detected);
    // Nothing to move on screen: a length that changed under a header, or a list that
    // reads the same but no longer has the tracks the fingerprint sampled.
    const BOOL detailsChanged = shown.fingerprint != detected->fingerprint ||
                                ![shown.groupDurations isEqualToArray:detected->groupDurations];
    SPL_END(val_main, groupsChanged ? 1 : 0);

    if (groupsChanged) {
        // Data changed (e.g. a tag edit the fingerprint can't see).
        // Capture the viewport position against the OLD layout first so
        // it can be re-established pixel-exactly in the new one.
        NSDictionary *applyAnchor = [self captureScrollAnchor];

        [self applyRawLayout:*detected];

        // Re-establish the viewport position in the corrected layout
        if (applyAnchor) {
            [self scrollToPlaylistIndex:[applyAnchor[kAnchorIndexKey] integerValue]
                            pixelOffset:[applyAnchor[kAnchorOffsetKey] doubleValue]];
        }

        [self pushGroupDurations];
        [self.playlistView reloadData];
    } else if (detailsChanged) {
        // Also how a shifted layout whose span came out the same is let go of: it had no fingerprint.
        _rawLayout = detected;
        [self pushGroupDurations];
        [self.playlistView setNeedsDisplay:YES];
    }
    // The whole list's answer, so nothing up is left to read, groups a refresh kept included, and it's right
    // at the epoch it was asked for at, and past the marks before its list was taken, whatever it found. Here and
    // not in a branch above: a lookup's span too long for main, put up with validation started again to read it,
    // often finds nothing changed, and the list is put below only once this is clear. This answer always started
    // after the span it ends, as everything that sets _rawDirty cancels what's out first and starts any
    // validation again after it.
    _rawDirty.reset();
    _rawEpoch = epoch;
    _rawMarks = marks;

    if (groupsChanged || detailsChanged) {
        [self storeFullLayoutForRef:playlistRef];
    } else {
        // Contents the store holds already, as a rule: the put stamps the epoch, clears the marks from before its
        // list was taken, and writes nothing (S21). No position is written, as before.
        [self putLayoutForRef:playlistRef];
    }
    SPL_MARK(groups_complete, finishingSync ? spl_probe::complete_sync_full : spl_probe::complete_validate);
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

// One flush of the item and metadb callbacks (PlaylistCallbacks.mm, flushPendingNow): a turn's adds,
// removes, reorders, modifies, replacements and tag updates in one go. If another playlist is active by
// now this is that switch, with all a switch does, so it doesn't matter whether this or the switch's own
// event comes first. Otherwise the list's deltas are applied where they can be (S20, -applyEdits:), only
// what they can't build on opens the list again, and the metadb's tracks are looked for off main
// (-findChangedTracks:). Metadata changes can change grouping (tracks going from unknown to a resolved
// album), which the span over them finds.
- (void)applyPlaylistChanges:(const simplaylist::PlaylistChangesPtr &)changes
               changedTracks:(const std::shared_ptr<const metadb_handle_list> &)changedTracks {
    if (!changes->touchesPlaylist() && !changedTracks) return;
    // A removal refreshed with implicit animations off, and still does. Anything else never did.
    const BOOL removed = changes->removals > 0;
    if (removed) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
    }
    if (_host.activePlaylist() != _currentRef) {
        [self openActivePlaylistIfDifferent];
    } else if (!_currentRef) {
        [self rebuildFromPlaylist];
    } else {
        // As things stood when the tracks changed, for the lookup's answer to go by.
        PendingFind find;
        find.openGeneration = _openGeneration;
        find.jobsBefore = _jobsStarted;
        find.windowsBefore = _windowsRead;
        find.editsBefore = _editRefreshes;
        if (changes->touchesPlaylist()) {
            std::vector<const simplaylist::PlaylistDelta *> mine;
            for (const simplaylist::PlaylistDelta &delta : changes->deltas) {
                if (delta.ref == *_currentRef) mine.push_back(&delta);
            }
            if (!mine.empty()) {
                [self applyEdits:mine waitingForTracks:changedTracks != nullptr];
            } else if (!changes->deltas.empty()) {
                // Notes that name another list, which the flush-first rule should have kept from happening:
                // as a refresh did before.
                [self rebuildFromPlaylist];
            }
            // With no delta at all the events changed nothing: a reorder that moved nothing, an add of none.
        }
        // Unless that opened the list again, which read it after the change and dropped every decoration.
        if (changedTracks && find.openGeneration == _openGeneration) {
            find.changed = simplaylist::makeChangedTracks(changedTracks);
            [self findChangedTracks:std::move(find)];
        }
    }
    if (removed) [CATransaction commit];
}

// What the deltas do to what's up, by planRefresh, with what's on screen held through them. A window that
// no edit reaches moves as a whole and its correction starts again. A full layout reads the span the edits
// touched, inline within kInlineSpanTracks, otherwise off main with the shifted layout up meanwhile. What
// none of that can build on, replaceAll or a window an edit reaches, opens the list again where it lands:
// a window if the count changed, the full layout kept and checked if it didn't.
//
// waitingForTracks: the metadb's tracks came in the same flush, as a tag edit's note and modify do. A span
// then waits for their lookup, which reads it with whatever else it finds, as one span: one tag edit, one
// detection.
- (void)applyEdits:(const std::vector<const simplaylist::PlaylistDelta *> &)deltas waitingForTracks:(BOOL)waitingForTracks {
    SPL_BEGIN(delta);
    const NSInteger playlist = [self currentPlaylistIndex];
    const size_t count = playlist >= 0 ? playlist_manager::get()->playlist_get_item_count((t_size)playlist) : 0;
    NSDictionary *held = [self holdPositionThrough:deltas];
    const simplaylist::GroupSpec spec = simplaylist::groupSpec(_settings);

    if (playlist >= 0 && (!spec.grouped() || count == 0)) {
        [self cancelGroupDetection];
        // Flat rows read nothing, so the list isn't taken here. The one held is from before the edit, and a lookup
        // would use it whenever the count is the same, as after a reorder: let go of it, for the next to take.
        [self setTracks:nullptr];
        [self commitEditedLayout:simplaylist::flatLayout(count) estimatedK:0 dirty:std::nullopt holding:held];
        [self finishEdit];
        SPL_END(delta, spl_probe::delta_flat, 0, (int32_t)count);
        return;
    }
    // A layout from another spec is the open's to replace, and detectSpan would read the whole list for it.
    const BOOL sameSpec = _rawLayout->groupStarts.count == 0 || _rawLayout->specKey == spec.key();
    const simplaylist::RefreshPlan plan = playlist >= 0 && sameSpec ? simplaylist::planRefresh(*_rawLayout, _rawDirty, deltas)
                                                                   : simplaylist::RefreshPlan();
    switch (plan.kind) {
        case simplaylist::RefreshPlan::Redetect:
            // It keeps the anchor held above, which a window lands on.
            [self rebuildFromPlaylistCapturingAnchor:NO];
            SPL_END(delta, spl_probe::delta_redetect, 0, (int32_t)count);
            return;
        case simplaylist::RefreshPlan::Unchanged:
            SPL_END(delta, spl_probe::delta_unchanged, 0, (int32_t)count);
            return;
        case simplaylist::RefreshPlan::ShiftWindow: {
            simplaylist::TrackListPtr tracks = [self takeTracksAt:(t_size)playlist];
            [self cancelGroupDetection];
            [self commitEditedLayout:*plan.shifted estimatedK:_estimatedK dirty:std::nullopt holding:held];
            [self startContinuationWithTracks:std::move(tracks) ref:*_currentRef itemCount:count];
            [self finishEdit];
            SPL_END(delta, spl_probe::delta_shift_window, 0, (int32_t)count);
            return;
        }
        case simplaylist::RefreshPlan::Span: {
            simplaylist::TrackListPtr tracks = [self takeTracksAt:(t_size)playlist];
            if (waitingForTracks) {
                const BOOL validating = _job == PanelJob::Validation;
                [self cancelGroupDetection];
                [self commitEditedLayout:*plan.shifted estimatedK:0 dirty:plan.dirty holding:held];
                if (validating) [self validateLayoutWithTracks:std::move(tracks) ref:*_currentRef finishingSync:NO];
                [self finishEdit];
                SPL_END(delta, spl_probe::delta_span_waits, (int32_t)plan.reads, (int32_t)count);
                return;
            }
            [self detectSpanOver:plan.shifted dirty:*plan.dirty tracks:std::move(tracks) holding:held];
            [self finishEdit];
            SPL_END(delta, plan.readsInline() ? spl_probe::delta_span_inline : spl_probe::delta_span_async, (int32_t)plan.reads,
                    (int32_t)count);
            return;
        }
    }
}

// Before the layout changes: the viewport's first track if it's a position, else what's held for this list,
// moved to where that track now is (D8). A track on screen stays still when tracks come or go above it, and
// a removed one gives its next survivor at the same offset. It's kept as the list's anchor, so a restore
// still to come lands on it too, and handed back only if the viewport is a position to move. A center on
// its way here moves with its track.
- (NSDictionary *)holdPositionThrough:(const std::vector<const simplaylist::PlaylistDelta *> &)deltas {
    if (_pendingCenterIndex >= 0 && _pendingCenterRef == _currentRef) {
        _pendingCenterIndex = (NSInteger)simplaylist::translateIndex(deltas, (size_t)_pendingCenterIndex);
    }
    NSDictionary *anchor = _scrollPositionEstablished ? [self captureScrollAnchor] : nil;
    if (!anchor) anchor = [self savedAnchorForRef:*_currentRef];
    if (!anchor) return nil;
    const size_t index = simplaylist::translateIndex(deltas, (size_t)MAX(0, [anchor[kAnchorIndexKey] integerValue]));
    NSDictionary *moved = @{kAnchorIndexKey: @((NSInteger)index), kAnchorOffsetKey: anchor[kAnchorOffsetKey]};
    _scrollAnchors[*_currentRef] = moved;
    return _scrollPositionEstablished ? moved : nil;
}

// The list as it is now, for what an edit or a lookup reads.
- (simplaylist::TrackListPtr)takeTracksAt:(t_size)playlist {
    SPL_BEGIN(delta_handles);
    [self setTracks:_host.snapshotAt(playlist)];
    SPL_END(delta_handles);
    return _tracks;
}

// An edit's layout, with held, the position moved through the edit, where it now is.
- (void)commitEditedLayout:(const simplaylist::GroupLayout &)layout
                estimatedK:(size_t)estimatedK
                     dirty:(std::optional<simplaylist::IndexRange>)dirty
                   holding:(NSDictionary *)held {
    [self applyRawLayout:layout estimatedK:estimatedK dirty:dirty];
    SPL_DETECTED_UPTO(layout.detectedEnd);
    if (held) {
        [self scrollToPlaylistIndex:[held[kAnchorIndexKey] integerValue] pixelOffset:[held[kAnchorOffsetKey] doubleValue]];
    }
    [self pushGroupDurations];
}

// The tracks a span over shifted reads. detectSpan reads the whole list for a layout from another spec, which
// mustn't be on main.
- (size_t)spanReadsOver:(const simplaylist::GroupLayout &)shifted dirty:(simplaylist::IndexRange)dirty {
    return shifted.specKey == simplaylist::groupSpec(_settings).key() ? simplaylist::spanReadBound(shifted, dirty)
                                                                      : shifted.itemCount;
}

// The span an edit touched in a layout applyDelta shifted. Inline within kInlineSpanTracks, and what it gives
// is cached; otherwise off main with the shifted layout up, which isn't, until -spanDidFinish:. A validation
// it stops, a hit's or a refresh's look behind what's up, starts again on the list as it is.
- (void)detectSpanOver:(const simplaylist::GroupLayoutPtr &)shifted
                 dirty:(simplaylist::IndexRange)dirty
                tracks:(simplaylist::TrackListPtr)tracks
               holding:(NSDictionary *)held {
    const BOOL validating = _job == PanelJob::Validation;
    simplaylist::LayoutDetector::Job job;
    job.path = simplaylist::LayoutDetector::Path::Span;
    job.spec = simplaylist::groupSpec(_settings);
    const size_t reads = [self spanReadsOver:*shifted dirty:dirty];
    [self cancelGroupDetection];

    job.tracks = tracks;
    job.base = shifted;
    job.dirty = dirty;
    const simplaylist::PlaylistRef ref = *_currentRef;

    if (reads <= simplaylist::kInlineSpanTracks) {
        SPL_BEGIN(span_sync);
        const simplaylist::GroupLayoutPtr result = _detector.detectSpanNow(job);
        SPL_END(span_sync, (int32_t)reads);
        if (!simplaylist::equalRaw(*result, *_rawLayout)) {
            [self commitEditedLayout:*result estimatedK:0 dirty:std::nullopt holding:held];
        } else {
            // The same groups: the durations and fingerprint are what's new.
            _rawLayout = result;
            _rawDirty.reset();
            [self pushGroupDurations];
        }
        // The base's epoch, as a span reads only what it touched, and its own read's marks.
        _rawMarks = [self marksOfTracks:tracks];
        [self storeFullLayoutForRef:ref];
        if (validating) [self validateLayoutWithTracks:std::move(tracks) ref:ref finishingSync:NO];
        return;
    }

    [self commitEditedLayout:*shifted estimatedK:0 dirty:dirty holding:held];
    if (validating) {
        // The whole list, which takes in the span.
        [self validateLayoutWithTracks:std::move(tracks) ref:ref finishingSync:NO];
        return;
    }
    __weak SimPlaylistController *weakSelf = self;
    _job = PanelJob::Span;
    _jobsStarted++;
    const uint64_t marks = [self marksOfTracks:job.tracks];
    _detector.detectAsync(std::move(job), [weakSelf, ref, marks](simplaylist::GroupLayoutPtr result) {
        [weakSelf spanDidFinish:result ref:ref marks:marks];
    });
}

// An edit's span off main has landed: the layout of record, with what's in view held to the pixel.
- (void)spanDidFinish:(const simplaylist::GroupLayoutPtr &)result ref:(const simplaylist::PlaylistRef &)ref marks:(uint64_t)marks {
    _job = PanelJob::None;
    NSDictionary *anchor = [self captureScrollAnchor];
    const BOOL groupsChanged = !simplaylist::equalRaw(*result, *_rawLayout);
    if (groupsChanged) {
        [self applyRawLayout:*result];
        if (anchor) {
            [self scrollToPlaylistIndex:[anchor[kAnchorIndexKey] integerValue]
                            pixelOffset:[anchor[kAnchorOffsetKey] doubleValue]];
        }
    } else {
        _rawLayout = result;
        _rawDirty.reset();
    }
    _rawMarks = marks;
    [self pushGroupDurations];
    [self storeFullLayoutForRef:ref];
    [self.playlistView reloadData];
    SPL_END(span_hop, groupsChanged ? 1 : 0);
}

// What every edit's refresh does after its layout, as -rebuildFromPlaylist's tail does: rows may name other
// tracks, so what's kept by row or by index goes.
- (void)finishEdit {
    _editRefreshes++;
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

// Where the metadb's changed tracks are in the list on screen, off main (speed design 8.5, M11): the scan
// that ran on main over every track for every note doesn't any more. In the list as it is now, taken here
// if the panel has none. One out at a time: while one is, these tracks join what goes next (_findNext).
- (void)findChangedTracks:(PendingFind)find {
    const NSInteger playlist = [self currentPlaylistIndex];
    if (playlist < 0 || !find.changed) return;
    if (_findOut) {
        // How things stood at this note, the newest, with every waiting note's tracks: an open, a job, a window
        // or an edit since this one came after them all too.
        if (_findNext) find.changed = simplaylist::mergeChangedTracks(_findNext->changed, find.changed);
        _findNext = std::move(find);
        return;
    }
    if (!_tracks || _tracks->count() != playlist_manager::get()->playlist_get_item_count((t_size)playlist)) {
        [self takeTracksAt:(t_size)playlist];
    }
    find.tracksGeneration = _tracksGeneration;
    const uint64_t request = ++_findRequest;
    const simplaylist::ChangedTracksPtr changed = find.changed;
    _findOut = std::move(find);
    __weak SimPlaylistController *weakSelf = self;
    _detector.findTracksAsync(_tracks, changed, [weakSelf, request](std::vector<simplaylist::IndexRange> positions) {
        [weakSelf changedTracksFound:positions request:request];
    });
}

// A lookup's answer, after the flush GroupDetectionService's hop takes first. An open since read the list
// after the change, and a list taken again since is asked about again, with what waited. Decorations go for
// the tracks found, and only those, unless an edit's refresh has dropped them all since (M11, L10, D42). Then
// what the tracks change in the groups, and then what waited goes out.
- (void)changedTracksFound:(const std::vector<simplaylist::IndexRange> &)positions request:(uint64_t)request {
    if (!_findOut || request != _findRequest) return;
    PendingFind find = std::move(*_findOut);
    _findOut.reset();
    if (find.openGeneration != _openGeneration || !_tracks) {
        [self sendWaitingFind];
        return;
    }
    if (find.tracksGeneration != _tracksGeneration) {
        if (_findNext) {
            _findNext->changed = simplaylist::mergeChangedTracks(find.changed, _findNext->changed);
            find = std::move(*_findNext);
            _findNext.reset();
        }
        [self findChangedTracks:std::move(find)];
        return;
    }
    [self tracksFoundAt:positions find:find];
    [self sendWaitingFind];
}

- (void)sendWaitingFind {
    if (!_findNext) return;
    PendingFind next = std::move(*_findNext);
    _findNext.reset();
    [self findChangedTracks:std::move(next)];
}

- (void)tracksFoundAt:(const std::vector<simplaylist::IndexRange> &)positions find:(const PendingFind &)find {
    if (!positions.empty()) {
        if (_decorationCoordinator && find.editsBefore == _editRefreshes) {
            const metadb_handle_list &all = simplaylist::handlesOf(*_tracks);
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
    [self groupsChangedAt:positions find:find];
}

// What the changed tracks do to what's up. A full layout reads them in a span, with what an edit left to
// read joined in. A window is read again if they're in it and it's from before they changed, and a
// correction from before then starts again.
- (void)groupsChangedAt:(const std::vector<simplaylist::IndexRange> &)positions find:(const PendingFind &)find {
    if (_settings.headerPattern.empty() || _rawLayout->groupStarts.count == 0 || !_currentRef) return;
    std::optional<simplaylist::IndexRange> found;
    if (!positions.empty()) found = simplaylist::IndexRange{positions.front().begin, positions.back().end};
    std::optional<simplaylist::IndexRange> dirty = _rawDirty;
    if (found) dirty = dirty ? simplaylist::IndexRange{std::min(dirty->begin, found->begin), std::max(dirty->end, found->end)} : *found;

    if (_rawLayout->isFull()) {
        if (!dirty) return;
        // What an edit or a refresh left to read is already on its way: a span, or validation, which reads the
        // whole list and started after it, over groups a refresh kept, all of them dirty, or over a span too long
        // for main. Starting it again here would only cancel it, at each note for tracks this list hasn't got. A
        // span within kInlineSpanTracks left with a validation out, an edit's that waited for this lookup, is read
        // here as any other, inline, and put at the epoch what's up is known right at: none for a hit still to be
        // validated, so that's never taken as clean.
        const BOOL allDirty = _rawDirty && _rawDirty->begin == 0 && _rawDirty->end >= _rawLayout->itemCount;
        if (!found && (_job == PanelJob::Span ||
                       (_job == PanelJob::Validation &&
                        (allDirty || [self spanReadsOver:*_rawLayout dirty:*dirty] > simplaylist::kInlineSpanTracks)))) {
            return;
        }
        NSDictionary *held = _scrollPositionEstablished ? [self captureScrollAnchor] : nil;
        [self detectSpanOver:_rawLayout dirty:*dirty tracks:_tracks holding:held];
        [_playlistView reloadData];
        return;
    }
    if (!found) return;
    if (_windowsRead == find.windowsBefore &&
        simplaylist::reaches(*found, _rawLayout->detectedBegin, _rawLayout->detectedEnd)) {
        [self rebuildFromPlaylist];
        return;
    }
    if (_job == PanelJob::Continuation && _jobsStarted == find.jobsBefore) {
        [self cancelGroupDetection];
        [self startContinuationWithTracks:_tracks ref:*_currentRef itemCount:_tracks->count()];
    }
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

// The handle at that index in the playlist on screen, only while it's the active one, as a user action's rows are
// only that playlist's then. At a rebuild that's a switch the playlist on screen isn't active any more, so a press
// held across it goes.
- (id)playlistView:(SimPlaylistView *)view trackAtPlaylistIndex:(NSInteger)playlistIndex {
    t_size playlist;
    if (playlistIndex < 0 || ![self resolveActivePlaylist:&playlist]) return nil;
    metadb_handle_ptr handle;
    if (!playlist_manager::get()->playlist_get_item_handle(handle, playlist, (t_size)playlistIndex)) return nil;
    SimPlaylistPressedTrack *track = [[SimPlaylistPressedTrack alloc] init];
    track->ref = *_currentRef;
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

- (BOOL)probeEditWorkPending {
    return _job != PanelJob::None || _findOut || _findNext;
}

@end
#endif  // SIMPLAYLIST_PROBE
