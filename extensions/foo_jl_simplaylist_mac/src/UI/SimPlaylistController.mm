//
//  SimPlaylistController.mm
//  foo_simplaylist_mac
//
//  View controller for SimPlaylist UI element
//

#import "SimPlaylistController.h"
#import "SimPlaylistView.h"
#import "SimPlaylistHeaderBar.h"
#import "../Core/ColumnDefinition.h"
#import "../Core/ColumnDefinitionStore.h"
#import "../Core/GroupPreset.h"
#import "../Core/GroupPresetStore.h"
#import "../Core/TitleFormatHelper.h"
#import "../Core/ConfigHelper.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../Core/AlbumArtCache.h"
#import "../Core/ReorderPlanner.h"
#include "../Core/DragSourceCheck.h"
#include "../Core/FocusEcho.h"
#import "../Core/ImportSorter.h"
#include "../Core/GroupPadding.h"
#import "../Core/SubgroupDetector.h"
#import "../Core/GroupBuilder.h"
#import "../Core/DecorationStore.h"
#include "../Core/OpenPathTimers.h"
#include "../Core/ShutdownGate.h"
#import "../Integration/DecorationCoordinator.h"
#import "../Integration/PlaylistCallbacks.h"
#include "../Integration/SDKGuard.h"
#import "../../../../shared/UIStyles.h"

#include <SDK/menu_helpers.h>
#include <atomic>
#include <numeric>
#include <set>
#include <unordered_set>
#include <tuple>
#include <vector>

// Subgroup detection state machine lives in Core/SubgroupDetector.h
// (SDK-free, unit-tested) so all detection code paths share IDENTICAL logic.

// Global debug flag - set to true to enable debug logging.
// Output goes to simplaylist_subgroup_debug.txt in NSTemporaryDirectory()
// (see SubgroupDetector.h - a fixed /tmp path would be symlink-attackable).
static std::atomic<bool> g_subgroupDebugEnabled{false};

// Scroll-anchor dictionary keys. Also the persisted JSON field names of the
// per-playlist anchors - do not rename.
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

// =============================================================================
// ASYNC FILE IMPORT (copied from Plorg's working implementation)
// =============================================================================

class SimPlaylistImportNotify : public process_locations_notify {
public:
    t_size m_playlistIndex;
    t_size m_insertAt;
    bool m_keepOrder;  // the source chose the order; do not re-sort
    pfc::string_list_impl m_paths;  // Keeps paths alive during async operation

    SimPlaylistImportNotify(t_size playlistIndex, t_size insertAt, bool keepOrder = false)
        : m_playlistIndex(playlistIndex), m_insertAt(insertAt), m_keepOrder(keepOrder) {}

    void on_completion(metadb_handle_list_cref items) override {
        simplaylist::runGuarded("Import completion", ^{
            if (items.get_count() > 0) {
                auto pm = playlist_manager::get();
                if (m_playlistIndex < pm->get_playlist_count()) {
                    metadb_handle_list itemsCopy(items);
                    t_size count = itemsCopy.get_count();
                    metadb_handle_list sortedItems;
                    if (m_keepOrder) {
                        sortedItems = itemsCopy;
                    } else {
                        // Ordering lives in the pure simplaylist::planImportOrder so the
                        // compilation rule (see ImportSorter.h) is unit-tested; here we
                        // only format the titleformat fields it needs.
                        auto albumArtistScript = simplaylist::TitleFormatHelper::compileWithCache("%album artist%");
                        auto albumScript       = simplaylist::TitleFormatHelper::compileWithCache("%album%");
                        auto discNumScript     = simplaylist::TitleFormatHelper::compileWithCache("%discnumber%");
                        auto trackNumScript    = simplaylist::TitleFormatHelper::compileWithCache("%tracknumber%");
                        auto pathScript        = simplaylist::TitleFormatHelper::compileWithCache("%path_sort%");

                        std::vector<simplaylist::ImportSortKey> keys;
                        keys.reserve(count);
                        for (t_size i = 0; i < count; i++) {
                            auto h = itemsCopy.get_item(i);
                            simplaylist::ImportSortKey k;
                            k.albumArtist = simplaylist::TitleFormatHelper::format(h, albumArtistScript);
                            k.album       = simplaylist::TitleFormatHelper::format(h, albumScript);
                            k.path        = simplaylist::TitleFormatHelper::format(h, pathScript);
                            std::string discStr  = simplaylist::TitleFormatHelper::format(h, discNumScript);
                            std::string trackStr = simplaylist::TitleFormatHelper::format(h, trackNumScript);
                            // atoi yields 0 for the "?" titleformat emits when a field is absent
                            k.disc  = discStr.empty()  ? 0 : std::atoi(discStr.c_str());
                            k.track = trackStr.empty() ? 0 : std::atoi(trackStr.c_str());
                            keys.push_back(std::move(k));
                        }

                        std::vector<size_t> order = simplaylist::planImportOrder(keys);

                        sortedItems.prealloc(count);
                        for (t_size i : order) {
                            sortedItems.add_item(itemsCopy.get_item(i));
                        }
                    }

                    pm->playlist_undo_backup(m_playlistIndex);
                    // Clear existing selection before inserting new items
                    pm->playlist_set_selection(m_playlistIndex, pfc::bit_array_true(), pfc::bit_array_false());
                    // Insert and select only the new items
                    pm->playlist_insert_items(m_playlistIndex, m_insertAt, sortedItems, pfc::bit_array_val(true));
                    // Set focus to first inserted item
                    pm->playlist_set_focus_item(m_playlistIndex, m_insertAt);
                }
            }
        });
    }

    void on_aborted() override {}

    void startImport() {
        if (m_paths.get_count() == 0) return;

        pfc::list_t<const char*> pathPtrs;
        for (t_size i = 0; i < m_paths.get_count(); i++) {
            pathPtrs.add_item(m_paths[i]);
        }

        playlist_incoming_item_filter_v2::get()->process_locations_async(
            pathPtrs,
            playlist_incoming_item_filter_v2::op_flag_no_filter |
            playlist_incoming_item_filter_v2::op_flag_delay_ui |
            playlist_incoming_item_filter_v2::op_flag_background,
            nullptr, nullptr, nullptr,
            this
        );
    }
};

// keepOrder: the URLs arrive in an order the source chose (a TIDAL browser
// drag: albums in list order, a playlist in playlist order) and are inserted
// as given instead of sorted.
static void importFilesToPlaylistAsync(t_size playlistIndex, t_size insertAt, NSArray<NSURL*>* urls,
                                       bool keepOrder = false) {
    if (urls.count == 0) return;

    auto pm = playlist_manager::get();
    if (playlistIndex >= pm->get_playlist_count()) return;

    // Sort URLs by filename (last path component) for proper track ordering
    // Files are typically named with track numbers (e.g., "01 - Song.mp3")
    NSArray<NSURL*>* sortedURLs = keepOrder ? urls : [urls sortedArrayUsingComparator:^NSComparisonResult(NSURL* a, NSURL* b) {
        return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
    }];

    auto notify = fb2k::service_new<SimPlaylistImportNotify>(playlistIndex, insertAt, keepOrder);

    for (NSURL* url in sortedURLs) {
        // Scheme-less absolute path: a file, and absoluteString would stay percent-encoded.
        BOOL schemelessPath = (url.scheme.length == 0 && [url.path hasPrefix:@"/"]);
        if (url.isFileURL || schemelessPath) {
            // File URL - use path
            NSString* path = url.path;
            if (path && path.length > 0) {
                notify->m_paths.add_item([path UTF8String]);
            }
        } else {
            // Web URL (e.g., soundcloud://, mixcloud://) - use full URL string
            NSString* urlString = url.absoluteString;
            if (urlString && urlString.length > 0) {
                // Log scheme only — full URLs may carry signed query parameters
                FB2K_console_formatter() << "[SimPlaylist] importing web URL, scheme: "
                                         << (url.scheme.UTF8String ?: "unknown");
                notify->m_paths.add_item([urlString UTF8String]);
            }
        }
    }

    notify->startImport();
}

// Import files using foobar2000 native paths (supports file://, mac-volume://, etc.)
static void importFb2kPathsToPlaylistAsync(t_size playlistIndex, t_size insertAt, NSArray<NSString*>* fb2kPaths) {
    if (fb2kPaths.count == 0) return;

    auto pm = playlist_manager::get();
    if (playlistIndex >= pm->get_playlist_count()) return;

    // Sort paths by filename for proper track ordering
    NSArray<NSString*>* sortedPaths = [fb2kPaths sortedArrayUsingComparator:^NSComparisonResult(NSString* a, NSString* b) {
        return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
    }];

    auto notify = fb2k::service_new<SimPlaylistImportNotify>(playlistIndex, insertAt);

    for (NSString* path in sortedPaths) {
        if (path && path.length > 0) {
            // Pass foobar2000 native paths directly (file://, mac-volume://, etc.)
            notify->m_paths.add_item([path UTF8String]);
        }
    }

    notify->startImport();
}

// What a drag from a SimPlaylist view picked up, captured at drag start: at the
// drop there is nothing else to verify against, since the archived paths aren't
// 1:1 with the indices and carry no subsong. handles[k] was at indices[k]
// (ascending) in the playlist sourceGuid names. The GUID stays guid_null on a
// host without playlist_manager_v5 (since 2.0), which then only ever copies.
// Opaque to the view, which keeps it for the length of the drag and never
// archives it.
@interface SimPlaylistDragSnapshot : NSObject {
@public
    metadb_handle_list handles;
    std::vector<size_t> indices;
    GUID sourceGuid;
}
@end

@implementation SimPlaylistDragSnapshot
@end

// Track reload operations for progress display. Identified by a monotonic ID,
// not by position: completed entries are compacted out whenever the context
// menu is built, which shifts every index after them.
struct ReloadOperation {
    uint64_t opID;
    t_size totalCount;
    t_size processedCount;
    bool completed;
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

@interface SimPlaylistController () <SimPlaylistViewDelegate, SimPlaylistHeaderBarDelegate> {
    // Context menu manager - must be stored for execute_by_id to work
    contextmenu_manager_v2::ptr _contextMenuManager;
    contextmenu_manager::ptr _contextMenuManagerV1;
    // Store handles for custom menu actions (Reload Info)
    metadb_handle_list _contextMenuHandles;
    // Blur layer behind the header and scroll view while glass mode is on.
    // A subview of the controller's permanent root view — see
    // -updateGlassEffectView: for why the root is never replaced.
    NSVisualEffectView *_glassEffectView;
    // Active reload operations for progress tracking
    std::vector<ReloadOperation> _reloadOperations;
    // Pre-compiled title format scripts for columns (rebuilt when columns change)
    std::vector<titleformat_object::ptr> _compiledColumnScripts;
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
    // The subgroup arrays as detection produced them. The view holds the
    // hideSingle-filtered projection, which can't be merged, compared or cached
    // as if it were detection output. Written with the view's arrays in
    // applyGroupData and clearGroupData; never nil.
    NSArray<NSNumber *> *_rawSubgroupStarts;
    NSArray<NSString *> *_rawSubgroupHeaders;
}
@property (nonatomic, strong) SimPlaylistView *playlistView;
@property (nonatomic, strong) SimPlaylistHeaderBar *headerBar;
@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) NSArray<ColumnDefinition *> *columns;
@property (nonatomic, strong) NSArray<ColumnDefinition *> *availableColumnTemplates;  // Combined hardcoded + SDK columns
@property (nonatomic, strong) NSArray<GroupPreset *> *groupPresets;
@property (nonatomic, assign) NSInteger activePresetIndex;
@property (nonatomic, assign) NSInteger currentPlaylistIndex;
@property (nonatomic, assign) BOOL artRedrawScheduled;  // Album-art redraw batching flag (50 ms window)
// Per-playlist scroll anchors: playlist index -> @{kAnchorIndexKey: first visible
// track's playlist index, kAnchorOffsetKey: pixel delta between the viewport top and
// that row's top (negative when a header/padding block is scrolled above it)}.
// Pixel-exact so switching away and back lands on the identical position.
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSDictionary *> *scrollAnchorIndices;
@property (nonatomic, assign) NSInteger scrollRestorePlaylistIndex;  // Playlist index for pending scroll restore (-1 = none)
@property (nonatomic, assign) BOOL currentPlaylistInitialized;  // True after groups fully loaded (gates group-cache persistence)
// True once the viewport reflects the user's position for the current playlist
// (after restore ran, or when there was nothing to restore). Gates anchor
// saving so a pre-restore viewport never overwrites a good anchor.
@property (nonatomic, assign) BOOL scrollPositionEstablished;
// "Focus playing now" across a playlist switch: center this track once the
// target playlist has rebuilt (consumed by performScrollRestore).
@property (nonatomic, assign) NSInteger pendingCenterIndex;
@property (nonatomic, assign) NSInteger pendingCenterPlaylist;
@property (nonatomic, strong) NSDictionary<NSNumber *, NSNumber *> *queuePositionMap;  // item_index → 1-based queue position
@property (nonatomic, assign) BOOL hasQueueColumn;  // True if any visible column uses __queue_position__

- (void)recomputeGroupDurations;
- (void)recomputeGroupDurationsWithHandles:(const metadb_handle_list &)handles;
- (void)clearGroupData;
- (void)persistColumns;
- (void)persistColumnsAndNotifyPanels;
- (void)refreshSelectionTracking;
@end

@implementation SimPlaylistController

#pragma mark - Lifecycle

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        [self reloadColumnsFromConfig];
        [self reloadPresetsFromConfig];
        _currentPlaylistIndex = -1;
        _scrollAnchorIndices = [NSMutableDictionary dictionary];
        _scrollRestorePlaylistIndex = -1;
        _currentPlaylistInitialized = NO;
        _scrollPositionEstablished = NO;
        _pendingCenterIndex = -1;
        _pendingCenterPlaylist = -1;
        _groupDetectionGeneration = std::make_shared<std::atomic<NSInteger>>(0);
        _rawSubgroupStarts = @[];
        _rawSubgroupHeaders = @[];
    }
    return self;
}

- (void)loadView {
    SPL_BEGIN(load_view);
    // Load style settings from config
    BOOL glassBackground = simplaylist_config::getConfigBool(
        simplaylist_config::kGlassBackground,
        simplaylist_config::kDefaultGlassBackground);
    fb2k_ui::SizeVariant headerSize = static_cast<fb2k_ui::SizeVariant>(
        simplaylist_config::getConfigInt(
            simplaylist_config::kColumnHeaderSize,
            simplaylist_config::kDefaultColumnHeaderSize));
    fb2k_ui::AccentMode accentMode = static_cast<fb2k_ui::AccentMode>(
        simplaylist_config::getConfigInt(
            simplaylist_config::kHeaderAccentColor,
            simplaylist_config::kDefaultHeaderAccentColor));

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
    _headerBar.delegate = self;
    _headerBar.columns = _columns;
    _headerBar.groupColumnWidth = simplaylist_config::getConfigInt(
        simplaylist_config::kGroupColumnWidth,
        simplaylist_config::kDefaultGroupColumnWidth);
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
    _playlistView.columns = _columns;
    _playlistView.groupColumnWidth = simplaylist_config::getConfigInt(
        simplaylist_config::kGroupColumnWidth,
        simplaylist_config::kDefaultGroupColumnWidth);
    _playlistView.albumArtSize = simplaylist_config::getConfigInt(
        simplaylist_config::kAlbumArtSize,
        simplaylist_config::kDefaultAlbumArtSize);
    _playlistView.glassBackground = glassBackground;
    _playlistView.wantsLayer = YES;  // Layer backing for smooth drawing
    // Row height, subgroup height, header style and spacing come from config
    // here, the same as after a settings change. Until this call existed they
    // only did the latter: commonInit hard-codes the 22 pt default row height,
    // so Compact and Large users got 22 pt rows after every launch.
    [_playlistView reloadSettings];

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

    // Observe settings changes from preferences. The controller is the sole
    // observer for the whole panel: it drives [_playlistView reloadSettings]
    // explicitly rather than letting the view register alongside it and relying
    // on notification delivery order (see the note in SimPlaylistView.mm).
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleSettingsChanged:)
                                                 name:SimPlaylistSettingsChangedNotification
                                               object:nil];

    // Observe lightweight redraw requests (for settings that don't affect grouping)
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleRedrawNeeded:)
                                                 name:SimPlaylistRedrawNeededNotification
                                               object:nil];

    // Observe custom-column catalogue changes (add / remove / rename). Until
    // this existed the editor posted to nobody, so a new or renamed column was
    // invisible until foobar2000 restarted.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleColumnsChanged:)
                                                 name:SimPlaylistColumnsChangedNotification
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
        [strongSelf.playlistView setNeedsDisplayInRect:strongSelf.playlistView.visibleRect];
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
    [self autoResizeColumns];
    SPL_END(load_view);
}

- (void)scrollViewDidScroll:(NSNotification *)notification {
    // Sync header bar horizontal scroll with content
    NSClipView *clipView = _scrollView.contentView;
    [_headerBar setScrollOffset:clipView.bounds.origin.x];
}

- (void)scrollViewFrameDidChange:(NSNotification *)notification {
    [self autoResizeColumns];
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

- (void)handleSettingsChanged:(NSNotification *)notification {
    simplaylist::runGuarded("Settings change", ^{
        // First, so the rest of this method sees current geometry. rowHeight and
        // headerDisplayStyle live on the view and feed the group padding computed
        // below; reading them before the view has re-read config yields padding for
        // the OLD Display Size / Header Style, which is what made those two
        // preferences depend on notification delivery order.
        [_playlistView reloadSettings];

        // Save current scroll position before rebuilding
        NSDictionary *savedAnchor = [self captureScrollAnchor];

        // Reload group presets from config
        [self reloadPresetsFromConfig];

        // Reload header size and accent mode from config
        fb2k_ui::SizeVariant headerSize = static_cast<fb2k_ui::SizeVariant>(
            simplaylist_config::getConfigInt(
                simplaylist_config::kColumnHeaderSize,
                simplaylist_config::kDefaultColumnHeaderSize));
        fb2k_ui::AccentMode accentMode = static_cast<fb2k_ui::AccentMode>(
            simplaylist_config::getConfigInt(
                simplaylist_config::kHeaderAccentColor,
                simplaylist_config::kDefaultHeaderAccentColor));
        CGFloat headerHeight = fb2k_ui::headerHeight(headerSize);

        // Update header bar properties and frames
        _headerBar.headerSize = headerSize;
        _headerBar.accentMode = accentMode;
        CGFloat containerHeight = self.view.bounds.size.height;
        _headerBar.frame = NSMakeRect(0, containerHeight - headerHeight, self.view.bounds.size.width, headerHeight);
        _scrollView.frame = NSMakeRect(0, 0, self.view.bounds.size.width, containerHeight - headerHeight);

        // Handle glass background toggle without requiring restart
        BOOL glassBackground = simplaylist_config::getConfigBool(
            simplaylist_config::kGlassBackground,
            simplaylist_config::kDefaultGlassBackground);
        [self updateGlassEffectView:glassBackground];
        _headerBar.glassBackground = glassBackground;
        _playlistView.glassBackground = glassBackground;
        fb2k_ui::configureScrollViewForGlass(_scrollView, glassBackground);

        // Reload group column width
        CGFloat newWidth = simplaylist_config::getConfigInt(
            simplaylist_config::kGroupColumnWidth,
            simplaylist_config::kDefaultGroupColumnWidth);
        _playlistView.groupColumnWidth = newWidth;
        _headerBar.groupColumnWidth = newWidth;

        // Reload album art size
        CGFloat newArtSize = simplaylist_config::getConfigInt(
            simplaylist_config::kAlbumArtSize,
            simplaylist_config::kDefaultAlbumArtSize);
        _playlistView.albumArtSize = newArtSize;

        // Store scroll anchor for current playlist so it gets restored after rebuild
        if (savedAnchor && _currentPlaylistIndex >= 0) {
            _scrollAnchorIndices[@(_currentPlaylistIndex)] = savedAnchor;
            _scrollRestorePlaylistIndex = _currentPlaylistIndex;
        }

        // Rebuild with new settings (recalculates group padding based on new album art size)
        [self rebuildFromPlaylist];
        [_headerBar setNeedsDisplay:YES];
    });
}

// The custom-column catalogue changed: a column was added, removed or renamed
// in the Custom Columns preferences page.
//
// Re-reading the visible layout from config is what makes the change take
// effect, and it must happen before anything else writes kColumns back. The
// editor's rename path rewrites kColumns via syncCustomColumnRenameFrom:to:,
// but live panels went on holding the pre-rename ColumnDefinition objects; the
// next column resize then persisted that stale array straight over the rename,
// and on the following launch orphan cleanup found a visible column matching no
// definition and silently deleted it. Refreshing here breaks that chain at the
// first link.
//
// -reloadColumnsFromConfig is the same path init takes: it reads kColumns,
// drops columns whose custom definition no longer exists, and applies the
// Playing migration — so a deleted custom column also disappears from the
// header here rather than at the next restart.
//
// Another panel's column edit arrives here too, so this panel's next write can't
// put back a layout it never saw. The poster already holds what it just saved.
- (void)handleColumnsChanged:(NSNotification *)notification {
    simplaylist::runGuarded("Column change", ^{
        if (notification.object == self) return;

        [self reloadColumnsFromConfig];

        _headerBar.columns = _columns;
        _playlistView.columns = _columns;
        [_headerBar setNeedsDisplay:YES];
        // Cached strings are keyed by column position; the set just changed.
        [_playlistView clearFormattedValuesCache];
        [_playlistView setNeedsDisplay:YES];
        // Stored widths were fitted to the panel that saved them.
        [self autoResizeColumns];
    });
}

- (void)handleRedrawNeeded:(NSNotification *)notification {
    simplaylist::runGuarded("Redraw notification", ^{
        // Keep the view's own config-derived state current first, for the same
        // reason as in -handleSettingsChanged:.
        [_playlistView reloadSettings];
        // reloadSettings re-reads the group column width, which another panel may
        // have changed; the header has to stay lined up with the rows.
        _headerBar.groupColumnWidth = _playlistView.groupColumnWidth;
        [_headerBar setNeedsDisplay:YES];

        // Lightweight redraw for settings that don't affect grouping (e.g., dim parentheses, now playing shading)
        // Re-read group duration setting in case it just toggled, then refresh the durations array.
        _playlistView.showGroupDuration = simplaylist_config::getConfigBool(
            simplaylist_config::kShowGroupDuration,
            simplaylist_config::kDefaultShowGroupDuration);
        [self recomputeGroupDurations];
        [_playlistView clearFormattedValuesCache];
        [_playlistView setNeedsDisplay:YES];
    });
}

- (void)autoResizeColumns {
    CGFloat availableWidth = _scrollView.bounds.size.width - _playlistView.groupColumnWidth;

    // Calculate fixed width (non-auto-resize columns)
    CGFloat fixedWidth = 0;
    NSMutableArray<ColumnDefinition *> *autoResizeCols = [NSMutableArray array];

    for (ColumnDefinition *col in _columns) {
        if (col.autoResize) {
            [autoResizeCols addObject:col];
        } else {
            fixedWidth += col.width;
        }
    }

    if (autoResizeCols.count == 0) return;

    // Distribute remaining space proportionally to preserve user-adjusted column ratios
    CGFloat remainingWidth = availableWidth - fixedWidth;
    if (remainingWidth <= 0) return;

    CGFloat totalAutoWidth = 0;
    for (ColumnDefinition *col in autoResizeCols) {
        totalAutoWidth += col.width;
    }

    BOOL changed = NO;
    for (ColumnDefinition *col in autoResizeCols) {
        CGFloat proportion = (totalAutoWidth > 0) ? col.width / totalAutoWidth : 1.0 / (CGFloat)autoResizeCols.count;
        CGFloat newWidth = remainingWidth * proportion;
        if (fabs(col.width - newWidth) > 1.0) {
            col.width = newWidth;
            changed = YES;
        }
    }

    if (changed) {
        [_playlistView reloadData];
        [_headerBar setNeedsDisplay:YES];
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
    // Remove notification observers
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    // Unregister from callbacks
    SimPlaylistCallbackManager_unregisterController(self);
    // Unregister decorator provider callbacks
    [_decorationCoordinator shutdown];
}

#pragma mark - Playlist Data Loading (SPARSE MODEL)

// Helper to compute subgroup count per group (for O(1) lookup in totalRowsInGroup)
- (void)updateSubgroupCountPerGroup {
    NSArray<NSNumber *> *groupStarts = _playlistView.groupStarts;
    NSArray<NSNumber *> *subgroupStarts = _playlistView.subgroupStarts;

    // Accumulate in a plain vector; box to NSNumber once at the end
    std::vector<NSInteger> rawCounts(groupStarts.count, 0);

    // For each subgroup, find which group it belongs to and increment that group's count
    NSUInteger groupIndex = 0;
    for (NSNumber *subgroupStart in subgroupStarts) {
        NSInteger sgIndex = [subgroupStart integerValue];
        // Find the group this subgroup belongs to
        while (groupIndex + 1 < groupStarts.count &&
               [groupStarts[groupIndex + 1] integerValue] <= sgIndex) {
            groupIndex++;
        }
        if (groupIndex < rawCounts.size()) {
            rawCounts[groupIndex]++;
        }
    }

    NSMutableArray<NSNumber *> *counts = [NSMutableArray arrayWithCapacity:rawCounts.size()];
    for (NSInteger c : rawCounts) {
        [counts addObject:@(c)];
    }
    _playlistView.subgroupCountPerGroup = counts;
}

// Filter out subgroups in groups that only have one subgroup (when hideSingleSubgroup is enabled)
- (void)filterSingleSubgroupsIfNeeded {
    bool hideSingleSubgroup = simplaylist_config::getConfigBool(
        simplaylist_config::kHideSingleSubgroup,
        simplaylist_config::kDefaultHideSingleSubgroup);

    if (!hideSingleSubgroup) return;

    NSArray<NSNumber *> *groupStarts = _playlistView.groupStarts;
    NSArray<NSNumber *> *subgroupStarts = _playlistView.subgroupStarts;
    NSArray<NSString *> *subgroupHeaders = _playlistView.subgroupHeaders;
    NSArray<NSNumber *> *subgroupCountPerGroup = _playlistView.subgroupCountPerGroup;

    if (subgroupStarts.count == 0 || groupStarts.count == 0) return;

    // starts and headers are 1:1. If a caller ever desyncs them, filtering would
    // drop the pairs unevenly and leave subgroup rows with no header text (blank
    // rows that still occupy space) - leave the arrays untouched instead.
    if (subgroupHeaders.count != subgroupStarts.count) return;

    // Build filtered arrays - keep only subgroups in groups with count > 1
    NSMutableArray<NSNumber *> *filteredStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *filteredHeaders = [NSMutableArray array];

    NSUInteger groupIndex = 0;
    for (NSUInteger i = 0; i < subgroupStarts.count; i++) {
        NSInteger sgIndex = [subgroupStarts[i] integerValue];

        // Find which group this subgroup belongs to
        while (groupIndex + 1 < groupStarts.count &&
               [groupStarts[groupIndex + 1] integerValue] <= sgIndex) {
            groupIndex++;
        }

        // Keep subgroup only if its group has more than one subgroup
        if (groupIndex < subgroupCountPerGroup.count) {
            NSInteger count = [subgroupCountPerGroup[groupIndex] integerValue];
            if (count > 1) {
                [filteredStarts addObject:subgroupStarts[i]];
                [filteredHeaders addObject:subgroupHeaders[i]];
            }
        }
    }

    // Only update if we filtered something out
    if (filteredStarts.count != subgroupStarts.count) {
        _playlistView.subgroupStarts = filteredStarts;
        _playlistView.subgroupHeaders = filteredHeaders;
        // Recalculate counts with filtered data
        [self updateSubgroupCountPerGroup];
    }
}

- (void)recomputeGroupDurations {
    if (!_playlistView.showGroupDuration) {
        _playlistView.groupDurations = nil;
        return;
    }
    if (_currentPlaylistIndex < 0) {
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
    pm->playlist_get_all_items((t_size)_currentPlaylistIndex, handles);
    SPL_END(dur_handles, (int32_t)handles.get_count());
    [self recomputeGroupDurationsWithHandles:handles];
}

// Overload for callers that already hold the playlist's handle list: the fetch
// above copies the whole list (one refcount per item) on the main thread, and
// the sync detection path had just fetched the identical list.
- (void)recomputeGroupDurationsWithHandles:(const metadb_handle_list &)handles {
    if (!_playlistView.showGroupDuration) {
        _playlistView.groupDurations = nil;
        return;
    }
    if (_currentPlaylistIndex < 0) {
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
    SPL_SCOPE(rebuild);
    auto pm = playlist_manager::get();
    t_size activePlaylist = pm->get_active_playlist();

    // Detect if we're switching to a different playlist (vs. refreshing the same one)
    BOOL isFirstLoad = (_currentPlaylistIndex < 0);
    BOOL isSwitchingPlaylist = (activePlaylist != SIZE_MAX &&
                                 (isFirstLoad || (NSInteger)activePlaylist != _currentPlaylistIndex));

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
    // jumped the view back to it (the playlist over 500 groups has no group
    // cache, so every drop took that path). The viewport at the drop is
    // exactly the position to keep.
    const BOOL dragSwitch = isSwitchingPlaylist && _playlistView.isDragging;
    if (!isFirstLoad && !dragSwitch) {
        SPL_BEGIN(out_save);
        // Only save when the viewport reflects the user's position (a restore
        // has run, or there was nothing to restore) - never overwrite a good
        // anchor with a pre-restore viewport.
        if (_scrollPositionEstablished) {
            NSDictionary *anchor = [self captureScrollAnchor];
            if (anchor) {
                _scrollAnchorIndices[@(_currentPlaylistIndex)] = anchor;
            }
        }
        // Persist group cache for the outgoing playlist (async) - gated
        // internally on complete group data, independent of the anchor gate.
        if (isSwitchingPlaylist && _currentPlaylistIndex >= 0) {
            [self saveGroupCacheForPlaylist:(t_size)_currentPlaylistIndex synchronous:NO];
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
        _scrollRestorePlaylistIndex = -1;
        if (_pendingCenterPlaylist != (NSInteger)activePlaylist) {
            _pendingCenterIndex = -1;
            _pendingCenterPlaylist = -1;
        }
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

    // Decoration index bindings and group badges are keyed by playlist
    // position/grouping and are stale after any rebuild.
    if (_decorationCoordinator) {
        [_decorationCoordinator noteIndexMappingChanged];
        _decorPreparedRange = NSMakeRange(NSNotFound, 0);
    }

    if (activePlaylist == SIZE_MAX) {
        _playlistView.itemCount = 0;
        [self clearGroupData];
        _currentPlaylistIndex = -1;
        _playlistView.sourcePlaylistIndex = -1;  // For drag validation
        [_playlistView reloadData];
        SPL_DETECTED_UPTO(0);
        SPL_MARK(groups_complete, spl_probe::complete_empty);
        return;
    }

    _currentPlaylistIndex = activePlaylist;
    _playlistView.sourcePlaylistIndex = activePlaylist;  // For drag validation
    t_size itemCount = pm->playlist_get_item_count(activePlaylist);

    // Cold start / first visit this session: seed the anchor from its own
    // persisted entry (independent of the group cache, so it exists for
    // ungrouped and over-limit playlists too). In-memory always wins.
    if (!_scrollAnchorIndices[@(activePlaylist)]) {
        SPL_BEGIN(anchor_load);
        NSDictionary *persistedAnchor = [self loadPersistedScrollAnchorForPlaylist:activePlaylist];
        SPL_END(anchor_load);
        if (persistedAnchor) {
            _scrollAnchorIndices[@(activePlaylist)] = persistedAnchor;
        }
    }

    if (itemCount == 0) {
        _playlistView.itemCount = 0;
        [self clearGroupData];
        [_playlistView reloadData];
        SPL_DETECTED_UPTO(0);
        SPL_MARK(groups_complete, spl_probe::complete_empty);
        return;
    }

    // Check if grouping is enabled
    GroupPreset *activePreset = nil;
    if (_activePresetIndex >= 0 && _activePresetIndex < (NSInteger)_groupPresets.count) {
        activePreset = _groupPresets[_activePresetIndex];
    }

    BOOL useGrouping = (activePreset && activePreset.headerPattern.length > 0);

    // Read before detection: the sync path's inline restore consumes it.
    BOOL wantsPendingCenter = (_pendingCenterIndex >= 0 &&
                               _pendingCenterPlaylist == (NSInteger)activePlaylist);

    if (useGrouping) {
        // Try loading cached group data first for instant rendering
        SPL_BEGIN(cache);
        BOOL cacheHit = [self loadGroupCacheForPlaylist:activePlaylist itemCount:itemCount preset:activePreset];
        SPL_END(cache, cacheHit ? 1 : 0);

        if (cacheHit) {
            // Cache loaded valid data - view is immediately usable
            _currentPlaylistInitialized = YES;
            [self recomputeGroupDurations];
            // Validate in background (won't clear current display)
            _scrollRestorePlaylistIndex = activePlaylist;
            [self detectGroupsForPlaylistBackground:activePlaylist itemCount:itemCount preset:activePreset];
        } else {
            // Cache miss - fall back to existing detection paths
            BOOL hasSavedPosition = (_scrollAnchorIndices[@(activePlaylist)] != nil);

            if (hasSavedPosition) {
                // SYNCHRONOUS: Detect groups immediately for instant scroll restore
                _scrollRestorePlaylistIndex = activePlaylist;
                [self detectGroupsForPlaylistSync:activePlaylist itemCount:itemCount preset:activePreset];
            } else {
                // ASYNC: First visit or no saved position - async is fine
                [self detectGroupsForPlaylist:activePlaylist itemCount:itemCount preset:activePreset];
            }
        }
    } else {
        // No grouping - just set item count
        _playlistView.itemCount = itemCount;
        [self clearGroupData];
        SPL_DETECTED_UPTO(itemCount);
        SPL_MARK(groups_complete, spl_probe::complete_ungrouped);
    }

    // Set frame size
    SPL_BEGIN(frame);
    CGFloat totalHeight = [_playlistView totalContentHeightCached];
    [_playlistView setFrameSize:NSMakeSize(_playlistView.frame.size.width, totalHeight)];
    SPL_END(frame);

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
    // If the sync path's inline restore centered the pending track, a deferred
    // restore would find no pending center left and scroll to the saved anchor,
    // undoing a cross-playlist Focus Playing Now. Only a pending center skips the
    // deferred restore: on cold start the inline one ran in loadView against the
    // placeholder frame, so that second run stays.
    BOOL centeredInline = wantsPendingCenter && _pendingCenterIndex < 0;
    if (isSwitchingPlaylist && !centeredInline) {
        if (useGrouping && (_scrollAnchorIndices[@(activePlaylist)] != nil || wantsPendingCenter)) {
            // Sync or cache-hit path set _scrollRestorePlaylistIndex above;
            // ensure it is set for the pending-center and async cases too.
            _scrollRestorePlaylistIndex = activePlaylist;
            if (!_currentPlaylistInitialized && _scrollAnchorIndices[@(activePlaylist)] == nil) {
                // Progressive path: only flat rows exist so far. Center on them
                // now and leave the pending center and the restore marker set, so
                // the completion centers again on the grouped layout.
                [self scrollPlaylistIndexToCenter:_pendingCenterIndex];
            } else {
                [self scheduleDeferredScrollRestore];
            }
        } else if (!useGrouping) {
            _scrollRestorePlaylistIndex = activePlaylist;
            [self scheduleDeferredScrollRestore];
        } else if (_currentPlaylistInitialized) {
            // Grouped, data already complete (cache hit), but no saved anchor:
            // nothing to restore - run the restore path anyway so the focus
            // fallback applies and the position is marked established.
            _scrollRestorePlaylistIndex = activePlaylist;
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
    NSInteger targetPlaylist = _scrollRestorePlaylistIndex;

    // Defer to next run loop iteration to let layout settle
    dispatch_async(dispatch_get_main_queue(), ^{
        SimPlaylistController *strongSelf = weakSelf;
        if (!strongSelf) return;

        // Only restore if we're still on the same playlist and still need to restore
        if (strongSelf.scrollRestorePlaylistIndex != targetPlaylist) return;
        if (strongSelf.currentPlaylistIndex != targetPlaylist) return;

        SPL_BEGIN(restore_deferred);
        [strongSelf performScrollRestore];
        SPL_END(restore_deferred);
    });
}

- (void)performScrollRestore {
    if (_scrollRestorePlaylistIndex < 0) return;
    if (!_playlistView || !_scrollView || !_scrollAnchorIndices) {
        _scrollRestorePlaylistIndex = -1;
        return;
    }

    // "Focus playing now" navigation takes priority over anchor restore.
    if (_pendingCenterIndex >= 0) {
        NSInteger centerIndex = _pendingCenterIndex;
        BOOL forThisPlaylist = (_pendingCenterPlaylist == _currentPlaylistIndex);
        _pendingCenterIndex = -1;
        _pendingCenterPlaylist = -1;
        if (forThisPlaylist) {
            [self scrollPlaylistIndexToCenter:centerIndex];
            _scrollRestorePlaylistIndex = -1;
            _scrollPositionEstablished = YES;
            return;
        }
        // Stale pending center (user switched elsewhere first): discard and
        // fall through to the normal anchor restore.
    }

    NSDictionary *anchor = _scrollAnchorIndices[@(_scrollRestorePlaylistIndex)];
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
    _scrollRestorePlaylistIndex = -1;
    _scrollPositionEstablished = YES;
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

// Drops the view back to an ungrouped flat list. The derived caches are rebuilt
// from the now-empty arrays rather than hand-cleared, which is what the rebuild
// methods do for empty input anyway. Callers own itemCount.
- (void)clearGroupData {
    _playlistView.groupStarts = @[];
    _playlistView.groupHeaders = @[];
    _playlistView.groupArtKeys = @[];
    _playlistView.groupPaddingRows = @[];
    _rawSubgroupStarts = @[];
    _rawSubgroupHeaders = @[];
    _playlistView.subgroupStarts = _rawSubgroupStarts;
    _playlistView.subgroupHeaders = _rawSubgroupHeaders;
    _playlistView.subgroupCountPerGroup = @[];
    [_playlistView rebuildPaddingCache];
    [_playlistView rebuildSubgroupRowCache];
}

// Single entry point for handing a complete set of group arrays to the view.
// The order here is load-bearing and was previously duplicated at five call
// sites: subgroup counts must exist before the padding math reads them, the
// padding cache must exist before the subgroup row cache, and the frame height
// depends on both.
//
// lastGroupEnd is the end index of the final group — the sync path passes its
// partial detection limit, every other path passes the playlist item count.
// updateFrameSize is NO for the cache-apply path, whose caller sizes the view
// itself once the rest of the restore completes.
- (void)applyGroupData:(NSArray<NSNumber *> *)groupStarts
               headers:(NSArray<NSString *> *)groupHeaders
               artKeys:(NSArray<NSString *> *)groupArtKeys
        subgroupStarts:(NSArray<NSNumber *> *)subgroupStarts
       subgroupHeaders:(NSArray<NSString *> *)subgroupHeaders
          lastGroupEnd:(NSInteger)lastGroupEnd
       updateFrameSize:(BOOL)updateFrameSize {
    SPL_BEGIN(apply);
    _playlistView.groupStarts = groupStarts;
    _playlistView.groupHeaders = groupHeaders;
    _playlistView.groupArtKeys = groupArtKeys;
    _rawSubgroupStarts = [subgroupStarts copy] ?: @[];
    _rawSubgroupHeaders = [subgroupHeaders copy] ?: @[];
    _playlistView.subgroupStarts = _rawSubgroupStarts;
    _playlistView.subgroupHeaders = _rawSubgroupHeaders;
    SPL_BEGIN(apply_filter);
    [self updateSubgroupCountPerGroup];
    [self filterSingleSubgroupsIfNeeded];
    SPL_END(apply_filter);

    SPL_BEGIN(apply_pad);
    CGFloat rowHeight = _playlistView.rowHeight;
    CGFloat albumArtSize = _playlistView.albumArtSize;
    NSInteger headerStyle = _playlistView.headerDisplayStyle;
    NSInteger inlineSpacing = _playlistView.inlineAlbumSpacing;

    NSMutableArray<NSNumber *> *paddingRows = [NSMutableArray arrayWithCapacity:groupStarts.count];
    for (NSUInteger g = 0; g < groupStarts.count; g++) {
        NSInteger groupStart = [groupStarts[g] integerValue];
        NSInteger groupEnd = (g + 1 < groupStarts.count) ? [groupStarts[g + 1] integerValue] : lastGroupEnd;
        NSInteger trackCount = groupEnd - groupStart;
        NSInteger subgroupsInGroup = (g < _playlistView.subgroupCountPerGroup.count)
            ? [_playlistView.subgroupCountPerGroup[g] integerValue] : 0;
        [paddingRows addObject:@(simplaylist::paddingRowsForGroup(trackCount, subgroupsInGroup, albumArtSize,
                                                                  rowHeight, headerStyle, inlineSpacing))];
    }
    _playlistView.groupPaddingRows = paddingRows;
    SPL_END(apply_pad);
    SPL_BEGIN(apply_cache);
    [_playlistView rebuildPaddingCache];
    [_playlistView rebuildSubgroupRowCache];
    SPL_END(apply_cache);

    if (updateFrameSize) {
        CGFloat newHeight = [_playlistView totalContentHeightCached];
        [_playlistView setFrameSize:NSMakeSize(_playlistView.frame.size.width, newHeight)];
    }
    SPL_END(apply, (int32_t)groupStarts.count);
}

// FAST PARTIAL GROUP DETECTION: Only detect groups up to scroll anchor for instant restore
- (void)detectGroupsForPlaylistSync:(t_size)playlist itemCount:(t_size)itemCount preset:(GroupPreset *)preset {
    SPL_BEGIN(sync);
    // Get the anchor position we need to scroll to
    NSDictionary *anchor = _scrollAnchorIndices[@(playlist)];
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

    // Compile header pattern
    SPL_BEGIN(sync_compile);
    titleformat_object::ptr headerScript =
        simplaylist::TitleFormatHelper::compileWithFallback([preset.headerPattern UTF8String], nullptr);

    // Compile subgroup pattern (if any)
    NSString *subgroupPattern = [preset subgroupPattern];
    titleformat_object::ptr subgroupScript;
    BOOL hasSubgroups = (subgroupPattern && subgroupPattern.length > 0);
    if (hasSubgroups) {
        subgroupScript = simplaylist::TitleFormatHelper::compileWithFallback([subgroupPattern UTF8String], nullptr);
    }
    SPL_END(sync_compile);

    // Build group data synchronously - only up to detectUpTo
    NSMutableArray<NSNumber *> *groupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *groupHeaders = [NSMutableArray array];
    NSMutableArray<NSString *> *groupArtKeys = [NSMutableArray array];

    // Build subgroup data
    NSMutableArray<NSNumber *> *subgroupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *subgroupHeaders = [NSMutableArray array];

    // Check if we should show the first subgroup header for each group
    bool showFirstSubgroup = simplaylist_config::getConfigBool(
        simplaylist_config::kShowFirstSubgroupHeader,
        simplaylist_config::kDefaultShowFirstSubgroupHeader);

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
    buildCb.artKey = [&](size_t i) { return handles[i]->get_path(); };

    SPL_BEGIN(sync_build);
    simplaylist::buildGroups(0, MIN((size_t)detectUpTo, (size_t)handles.get_count()),
                             hasSubgroups, /* forceFirstNewGroup */ true,
                             currentHeader, subgroupDetector, buildCb,
                             groupStarts, groupHeaders, groupArtKeys,
                             subgroupStarts, subgroupHeaders);
    SPL_END(sync_build);

    // Set partial data immediately - enough for visible area. The last group
    // ends at detectUpTo, not itemCount: the rest is still undetected.
    // Frame size gets updated again when full detection completes.
    SPL_BEGIN(sync_apply);
    _playlistView.itemCount = itemCount;
    [self applyGroupData:groupStarts
                 headers:groupHeaders
                 artKeys:groupArtKeys
          subgroupStarts:subgroupStarts
         subgroupHeaders:subgroupHeaders
            lastGroupEnd:(NSInteger)detectUpTo
         updateFrameSize:YES];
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
        NSString *headerPattern = preset.headerPattern;
        // IMPORTANT: Use the actual subgroup state from detector, not subgroupHeaders.lastObject
        // because if showFirstSubgroup=OFF, the first subgroup wasn't added to the list.
        // Both kept as std::string: the NSString round-trip yielded nil for invalid
        // UTF-8, which silently reset the continuation state at the seam. The header
        // array holds @"" for such a header, so it can't seed the continuation either.
        std::string seamHeader(currentHeader);
        std::string lastSubgroup(subgroupDetector.getCurrentSubgroup());

        __weak typeof(self) weakSelf = self;
        SPL_BEGIN(cont_wait);
        simplaylist::dispatchAsyncGuarded(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), "Group detection continuation", ^{
            SPL_END(cont_wait);
            if (detectionIsStale(generationCounter, currentGeneration)) return;

            // Continue from where we left off
            NSMutableArray<NSNumber *> *moreGroupStarts = [NSMutableArray array];
            NSMutableArray<NSString *> *moreGroupHeaders = [NSMutableArray array];
            NSMutableArray<NSString *> *moreGroupArtKeys = [NSMutableArray array];
            NSMutableArray<NSNumber *> *moreSubgroupStarts = [NSMutableArray array];
            NSMutableArray<NSString *> *moreSubgroupHeaders = [NSMutableArray array];

            std::string bgCurrentHeader(seamHeader);
            pfc::string8 bgFormattedHeader;
            pfc::string8 bgFormattedSubgroup;

            titleformat_object::ptr bgHeaderScript =
                simplaylist::TitleFormatHelper::compileWithFallback([headerPattern UTF8String], nullptr);

            titleformat_object::ptr bgSubgroupScript;
            if (hasSubgroups) {
                bgSubgroupScript = simplaylist::TitleFormatHelper::compileWithFallback([subgroupPattern UTF8String], nullptr);
            }

            // Read showFirstSubgroup setting for consistent behavior with initial detection
            bool bgShowFirstSubgroup = simplaylist_config::getConfigBool(
                simplaylist_config::kShowFirstSubgroupHeader,
                simplaylist_config::kDefaultShowFirstSubgroupHeader);

            // Use shared SubgroupDetector - initialized from sync portion's final state
            SubgroupDetector bgSubgroupDetector(bgShowFirstSubgroup, g_subgroupDebugEnabled);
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
            buildCb.artKey = [&](size_t i) { return (*handlesPtr)[i]->get_path(); };
            buildCb.isCancelled = [&]() { return detectionIsStale(generationCounter, currentGeneration); };

            SPL_BEGIN(cont_build);
            if (!simplaylist::buildGroups(detectUpTo, handlesPtr->get_count(),
                                          hasSubgroups, /* forceFirstNewGroup */ false,
                                          bgCurrentHeader, bgSubgroupDetector, buildCb,
                                          moreGroupStarts, moreGroupHeaders, moreGroupArtKeys,
                                          moreSubgroupStarts, moreSubgroupHeaders)) {
                return;
            }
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

                // Merge with existing groups
                NSMutableArray *allStarts = [strongSelf.playlistView.groupStarts mutableCopy];
                NSMutableArray *allHeaders = [strongSelf.playlistView.groupHeaders mutableCopy];
                NSMutableArray *allArtKeys = [strongSelf.playlistView.groupArtKeys mutableCopy];

                [allStarts addObjectsFromArray:moreGroupStarts];
                [allHeaders addObjectsFromArray:moreGroupHeaders];
                [allArtKeys addObjectsFromArray:moreGroupArtKeys];

                // Merge subgroups. Raw on both sides: the view's arrays had the
                // prefix filtered, so a group straddling the seam would lose the
                // headers it had before the seam, and then the rest on refiltering.
                NSMutableArray *allSubgroupStarts = [strongSelf->_rawSubgroupStarts mutableCopy];
                NSMutableArray *allSubgroupHeaders = [strongSelf->_rawSubgroupHeaders mutableCopy];
                [allSubgroupStarts addObjectsFromArray:moreSubgroupStarts];
                [allSubgroupHeaders addObjectsFromArray:moreSubgroupHeaders];

                // Whole list is detected now, so the last group ends at itemCount.
                [strongSelf applyGroupData:allStarts
                                   headers:allHeaders
                                   artKeys:allArtKeys
                            subgroupStarts:allSubgroupStarts
                           subgroupHeaders:allSubgroupHeaders
                              lastGroupEnd:(NSInteger)itemCount
                           updateFrameSize:YES];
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

                // Persist group cache after full detection
                SPL_BEGIN(cont_save);
                [strongSelf saveGroupCacheForPlaylist:playlist synchronous:NO];
                SPL_END(cont_save);

                SPL_BEGIN(cont_dur);
                [strongSelf recomputeGroupDurations];
                SPL_END(cont_dur);
                SPL_BEGIN(cont_reload);
                [strongSelf.playlistView reloadData];
                SPL_END(cont_reload);
                SPL_MARK(groups_complete, spl_probe::complete_sync_merge);
            });
        });
    } else {
        // No background detection needed - full data already available.
        // Durations were already recomputed above from the same group arrays.
        _currentPlaylistInitialized = YES;
        // Persist group cache
        [self saveGroupCacheForPlaylist:playlist synchronous:NO];
        SPL_MARK(groups_complete, spl_probe::complete_sync_full);
    }
    SPL_END(sync, (int32_t)detectUpTo, (int32_t)_playlistView.groupStarts.count, (int32_t)itemCount);
}

// PROGRESSIVE GROUP DETECTION: Shows UI immediately, detects groups without freezing
- (void)detectGroupsForPlaylist:(t_size)playlist itemCount:(t_size)itemCount preset:(GroupPreset *)preset {
    // Increment generation to cancel any in-progress detection
    auto generationCounter = _groupDetectionGeneration;
    NSInteger currentGeneration = ++(*generationCounter);

    // IMMEDIATE: Set item count and show flat list right away
    SPL_BEGIN(async_flat);
    _playlistView.itemCount = itemCount;
    [self clearGroupData];
    SPL_DETECTED_UPTO(0);

    // Set frame size and display immediately
    CGFloat totalHeight = [_playlistView totalContentHeightCached];
    [_playlistView setFrameSize:NSMakeSize(_playlistView.frame.size.width, totalHeight)];
    [_playlistView setNeedsDisplay:YES];
    SPL_END(async_flat);

    // Get all handles NOW (on main thread, this is fast as it's just pointer copies)
    auto pm = playlist_manager::get();
    metadb_handle_list handles;
    SPL_BEGIN(async_handles);
    pm->playlist_get_all_items(playlist, handles);
    SPL_END(async_handles);

    // Copy handles to a shared_ptr for thread safety
    auto handlesPtr = makeDetectionTrackList(std::move(handles));
    NSString *headerPattern = preset.headerPattern;
    NSString *subgroupPattern = [preset subgroupPattern];  // Get first subgroup pattern

    // PROGRESSIVE: Detect groups in background without blocking UI
    __weak typeof(self) weakSelf = self;
    SPL_BEGIN(async_wait);
    simplaylist::dispatchAsyncGuarded(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), "Group detection", ^{
        SPL_END(async_wait);
        if (detectionIsStale(generationCounter, currentGeneration)) return;

        // Compile header pattern
        titleformat_object::ptr headerScript =
            simplaylist::TitleFormatHelper::compileWithFallback([headerPattern UTF8String], nullptr);

        // Compile subgroup pattern (if any)
        titleformat_object::ptr subgroupScript;
        BOOL hasSubgroups = (subgroupPattern && subgroupPattern.length > 0);
        if (hasSubgroups) {
            subgroupScript = simplaylist::TitleFormatHelper::compileWithFallback([subgroupPattern UTF8String], nullptr);
        }

        // Build group data
        NSMutableArray<NSNumber *> *groupStarts = [NSMutableArray array];
        NSMutableArray<NSString *> *groupHeaders = [NSMutableArray array];
        NSMutableArray<NSString *> *groupArtKeys = [NSMutableArray array];

        // Build subgroup data
        NSMutableArray<NSNumber *> *subgroupStarts = [NSMutableArray array];
        NSMutableArray<NSString *> *subgroupHeaders = [NSMutableArray array];

        // Check if we should show the first subgroup header for each group
        bool showFirstSubgroup = simplaylist_config::getConfigBool(
            simplaylist_config::kShowFirstSubgroupHeader,
            simplaylist_config::kDefaultShowFirstSubgroupHeader);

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
        buildCb.artKey = [&](size_t i) { return (*handlesPtr)[i]->get_path(); };
        buildCb.isCancelled = [&]() { return detectionIsStale(generationCounter, currentGeneration); };

        SPL_BEGIN(async_build);
        if (!simplaylist::buildGroups(0, handlesPtr->get_count(),
                                      hasSubgroups, /* forceFirstNewGroup */ true,
                                      currentHeader, subgroupDetector, buildCb,
                                      groupStarts, groupHeaders, groupArtKeys,
                                      subgroupStarts, subgroupHeaders)) {
            return;
        }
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
            if (strongSelf->_scrollRestorePlaylistIndex < 0 &&
                NSMinY(strongSelf->_scrollView.contentView.bounds) > 0) {
                applyAnchor = [strongSelf captureScrollAnchor];
            }

            // The captured itemCount is the count these groups were detected
            // against; reading it back off the view could pick up a newer one.
            [strongSelf applyGroupData:groupStarts
                               headers:groupHeaders
                               artKeys:groupArtKeys
                        subgroupStarts:subgroupStarts
                       subgroupHeaders:subgroupHeaders
                          lastGroupEnd:(NSInteger)itemCount
                       updateFrameSize:YES];

            if (applyAnchor) {
                [strongSelf scrollToPlaylistIndex:[applyAnchor[kAnchorIndexKey] integerValue]
                                      pixelOffset:[applyAnchor[kAnchorOffsetKey] doubleValue]];
            }
            SPL_END(async_apply);
            SPL_DETECTED_UPTO(itemCount);

            // Full detection complete - safe to save scroll positions now
            strongSelf->_currentPlaylistInitialized = YES;

            // Persist group cache after full detection
            [strongSelf saveGroupCacheForPlaylist:playlist synchronous:NO];

            // Schedule scroll restore after frame size change settles
            if (strongSelf->_scrollRestorePlaylistIndex >= 0) {
                [strongSelf scheduleDeferredScrollRestore];
            } else {
                // First visit, nothing to restore: the viewport (top, or
                // wherever the user scrolled during detection) IS the
                // position - start saving anchors from it.
                strongSelf->_scrollPositionEstablished = YES;
            }

            SPL_BEGIN(async_dur);
            [strongSelf recomputeGroupDurations];
            SPL_END(async_dur);
            SPL_BEGIN(async_reload);
            [strongSelf.playlistView reloadData];
            SPL_END(async_reload);
            SPL_MARK(groups_complete, spl_probe::complete_async);
        });
    });
}

// =============================================================================
// GROUP CACHE PERSISTENCE
// =============================================================================

// Build the preset hash string for cache validation:
// "headerPattern|subgroupPattern|showFirstSubgroup|hideSingleSubgroup"
//
// The two flags belong in the key because the persisted subgroupStarts /
// subgroupHeaders arrays are a function of them, not just of the patterns:
// SubgroupDetector is constructed with showFirstSubgroup, and hideSingleSubgroup
// suppresses emission for groups with one subgroup. Toggling either used to
// leave both the hash and the item count unchanged, so the stale cache was
// accepted and a layout built under the old flag was displayed until background
// validation re-applied — the exact path whose comments describe historic
// scroll-anchor corruption. Extending the string invalidates every existing
// cache entry once, which is the intended effect.
//
// New entries hold raw subgroup arrays, which hideSingleSubgroup no longer
// shapes. The flag stays in the key because older entries hold filtered arrays,
// and accepting one of those with the flag off would show too few headers.
static NSString *presetHashForPreset(GroupPreset *preset) {
    NSString *sub = [preset subgroupPattern] ?: @"";
    bool showFirst = simplaylist_config::getConfigBool(
        simplaylist_config::kShowFirstSubgroupHeader,
        simplaylist_config::kDefaultShowFirstSubgroupHeader);
    bool hideSingle = simplaylist_config::getConfigBool(
        simplaylist_config::kHideSingleSubgroup,
        simplaylist_config::kDefaultHideSingleSubgroup);
    return [NSString stringWithFormat:@"%@|%@|%d|%d",
            preset.headerPattern, sub, showFirst ? 1 : 0, hideSingle ? 1 : 0];
}

// Maximum group count for caching. configStore is designed for small config
// values, not megabytes of serialized data. Large playlists fall back to
// background detection which is fast enough.
static const NSUInteger kMaxCacheableGroups = 500;

// Scroll anchors persist SEPARATELY from the group cache (tiny per-playlist
// entries) so positions survive restarts for every playlist - including
// ungrouped ones and those over kMaxCacheableGroups, whose group cache is
// never written (and any stale entry is actively deleted).
static std::string scrollAnchorKeyForName(const char *playlistName) {
    return std::string("scroll_anchor.") + simplaylist_config::sanitizePlaylistName(playlistName);
}

- (void)persistScrollAnchor:(NSDictionary *)anchor forPlaylistName:(const char *)playlistName {
    NSString *json = [NSString stringWithFormat:@"{\"index\":%ld,\"offset\":%.1f}",
                      (long)[anchor[kAnchorIndexKey] integerValue],
                      [anchor[kAnchorOffsetKey] doubleValue]];
    simplaylist_config::setConfigString(scrollAnchorKeyForName(playlistName).c_str(), json.UTF8String);
}

- (NSDictionary *)loadPersistedScrollAnchorForPlaylist:(t_size)playlist {
    auto pm = playlist_manager::get();
    if (playlist >= pm->get_playlist_count()) return nil;
    pfc::string8 nameStr;
    pm->playlist_get_name(playlist, nameStr);
    std::string json = simplaylist_config::getConfigString(
        scrollAnchorKeyForName(nameStr.c_str()).c_str(), "");
    if (json.empty()) return nil;

    NSData *data = [[NSString stringWithUTF8String:json.c_str()] dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return nil;
    NSDictionary *parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![parsed isKindOfClass:[NSDictionary class]]) return nil;
    NSNumber *index = parsed[kAnchorIndexKey];
    if (![index isKindOfClass:[NSNumber class]] || [index integerValue] < 0) return nil;
    NSNumber *offset = parsed[kAnchorOffsetKey];
    if (![offset isKindOfClass:[NSNumber class]]) offset = @0;
    return @{kAnchorIndexKey: index, kAnchorOffsetKey: offset};
}

- (void)saveGroupCacheForPlaylist:(t_size)playlist synchronous:(BOOL)synchronous {
    // Get playlist name
    auto pm = playlist_manager::get();
    if (playlist >= pm->get_playlist_count()) return;
    pfc::string8 nameStr;
    pm->playlist_get_name(playlist, nameStr);
    NSString *cacheKeyNS = [NSString stringWithUTF8String:
        simplaylist_config::groupCacheKey(nameStr.c_str()).c_str()];

    // Persist the scroll anchor FIRST, independent of group-cache eligibility,
    // so positions survive restarts for ungrouped and over-limit playlists too.
    // For the playlist currently on screen the LIVE viewport wins over the
    // stored anchor - the stored one dates from the last switch-away and would
    // silently drop any scrolling done since (the "gap after restart" bug).
    NSDictionary *anchor = nil;
    if (playlist == (t_size)_currentPlaylistIndex && _scrollPositionEstablished) {
        anchor = [self captureScrollAnchor];
    }
    if (!anchor) {
        anchor = _scrollAnchorIndices[@(playlist)];
    }
    if (anchor) {
        [self persistScrollAnchor:anchor forPlaylistName:nameStr.c_str()];
    }

    if (!_currentPlaylistInitialized) return;
    if (_playlistView.groupStarts.count == 0) return;

    if (_playlistView.groupStarts.count > kMaxCacheableGroups) {
        // Not cacheable - and any EXISTING entry for this playlist is
        // unrefreshable (this guard blocks every re-save), so a stale entry
        // would be applied on every switch-in forever: the restore then runs
        // against the wrong layout and the background validation used to
        // corrupt the scroll anchor. Actively remove it.
        simplaylist_config::setConfigString([cacheKeyNS UTF8String], "");
        return;
    }

    // Capture snapshot on main thread
    NSArray<NSNumber *> *groupStarts = [_playlistView.groupStarts copy];
    NSArray<NSString *> *groupHeaders = [_playlistView.groupHeaders copy];
    NSArray<NSNumber *> *subgroupStarts = _rawSubgroupStarts;
    NSArray<NSString *> *subgroupHeaders = _rawSubgroupHeaders;
    NSInteger itemCount = _playlistView.itemCount;

    // Legacy cache fields, kept for older builds reading this entry. The
    // authoritative anchor is the separate scroll_anchor.<name> entry above.
    NSInteger scrollAnchor = anchor ? [anchor[kAnchorIndexKey] integerValue] : -1;
    double scrollOffset = anchor ? [anchor[kAnchorOffsetKey] doubleValue] : 0;

    // Get current preset hash
    GroupPreset *activePreset = nil;
    if (_activePresetIndex >= 0 && _activePresetIndex < (NSInteger)_groupPresets.count) {
        activePreset = _groupPresets[_activePresetIndex];
    }
    NSString *presetHash = activePreset ? presetHashForPreset(activePreset) : @"";

    // Serialize and write
    auto doSave = ^{
        @autoreleasepool {
            NSMutableDictionary *cache = [NSMutableDictionary dictionary];
            cache[@"v"] = @(1);
            cache[@"itemCount"] = @(itemCount);
            cache[@"presetHash"] = presetHash;
            cache[@"scrollAnchor"] = @(scrollAnchor);
            cache[@"scrollOffset"] = @(scrollOffset);
            cache[@"groupStarts"] = groupStarts;
            cache[@"groupHeaders"] = groupHeaders;
            // groupArtKeys intentionally omitted — they contain full file paths
            // which can be megabytes for large playlists. The view only checks
            // groupArtKeys.count; actual art paths come from track handles.
            cache[@"groupCount"] = @(groupStarts.count);
            cache[@"subgroupStarts"] = subgroupStarts;
            cache[@"subgroupHeaders"] = subgroupHeaders;

            NSError *error = nil;
            NSData *jsonData = [NSJSONSerialization dataWithJSONObject:cache options:0 error:&error];
            if (!jsonData) return;

            NSString *jsonString = [[NSString alloc] initWithData:jsonData encoding:NSUTF8StringEncoding];
            if (!jsonString) return;

            simplaylist_config::setConfigString([cacheKeyNS UTF8String], [jsonString UTF8String]);
        }
    };

    if (synchronous) {
        doSave();
    } else {
        // Serial queue so rapid saves persist in submission order; the
        // concurrent global queue could write an older cache last.
        static dispatch_queue_t sSaveQueue;
        static dispatch_once_t sOnce;
        dispatch_once(&sOnce, ^{
            sSaveQueue = dispatch_queue_create("simplaylist.groupcache.save",
                dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
        });
        dispatch_async(sSaveQueue, ^{
            // One still queued at quit is dropped. on_quit's synchronous save has
            // covered each panel's current playlist, and the rest is only a cache.
            simplaylist::ShutdownGate::Entry entry(simplaylist::hostShutdownGate());
            if (entry) doSave();
        });
    }
}

- (void)saveGroupCacheForCurrentPlaylist {
    if (_currentPlaylistIndex < 0) return;
    [self saveGroupCacheForPlaylist:(t_size)_currentPlaylistIndex synchronous:YES];
}

// Validation for persisted cache arrays: a corrupted/hand-edited config entry
// must fail the load (falling back to fresh detection), not crash on playlist
// switch-in — that would be a crash loop at every startup.
static BOOL validCachedIndexArray(NSArray *arr, t_size itemCount) {
    NSInteger prev = -1;
    for (id v in arr) {
        if (![v isKindOfClass:[NSNumber class]]) return NO;
        NSInteger x = [v integerValue];
        if (x < 0 || x >= (NSInteger)itemCount || x <= prev) return NO;
        prev = x;
    }
    return YES;
}

static BOOL validCachedStringArray(NSArray *arr) {
    for (id v in arr) {
        if (![v isKindOfClass:[NSString class]]) return NO;
    }
    return YES;
}

- (BOOL)loadGroupCacheForPlaylist:(t_size)playlist itemCount:(t_size)itemCount preset:(GroupPreset *)preset {
    // Get playlist name and load cache JSON
    auto pm = playlist_manager::get();
    if (playlist >= pm->get_playlist_count()) return NO;
    pfc::string8 nameStr;
    pm->playlist_get_name(playlist, nameStr);
    std::string cacheKey = simplaylist_config::groupCacheKey(nameStr.c_str());

    SPL_BEGIN(cache_get);
    std::string jsonStr = simplaylist_config::getConfigString(cacheKey.c_str(), "");
    SPL_END(cache_get, (int32_t)jsonStr.size());
    if (jsonStr.empty()) return NO;

    // Parse JSON
    SPL_BEGIN(cache_parse);
    NSData *jsonData = [[NSString stringWithUTF8String:jsonStr.c_str()] dataUsingEncoding:NSUTF8StringEncoding];
    if (!jsonData) return NO;

    // A top-level JSON array parses fine and is NOT a dictionary; subscripting
    // it below would raise. A config entry corrupted to "[]" must fail the load,
    // not crash on every playlist switch-in.
    NSError *error = nil;
    id root = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:&error];
    if (error || ![root isKindOfClass:[NSDictionary class]]) return NO;
    NSDictionary *cache = root;
    SPL_END(cache_parse);

    SPL_BEGIN(cache_valid);
    // Validate schema version. JSON can put an array/dictionary/null in any of
    // these three fields; NSArray does not respond to integerValue and neither
    // NSNumber nor NSArray responds to isEqualToString:, so an unguarded read
    // is an unrecognised selector on every playlist switch-in.
    NSNumber *version = cache[@"v"];
    if (![version isKindOfClass:[NSNumber class]] || [version integerValue] != 1) return NO;

    // Validate item count
    NSNumber *cachedItemCount = cache[@"itemCount"];
    if (![cachedItemCount isKindOfClass:[NSNumber class]] ||
        [cachedItemCount integerValue] != (NSInteger)itemCount) return NO;

    // Validate preset hash
    NSString *cachedPresetHash = cache[@"presetHash"];
    NSString *currentPresetHash = presetHashForPreset(preset);
    if (![cachedPresetHash isKindOfClass:[NSString class]] ||
        ![cachedPresetHash isEqualToString:currentPresetHash]) return NO;

    // Extract arrays
    NSArray *groupStarts = cache[@"groupStarts"];
    NSArray *groupHeaders = cache[@"groupHeaders"];
    NSArray *subgroupStarts = cache[@"subgroupStarts"];
    NSArray *subgroupHeaders = cache[@"subgroupHeaders"];
    NSNumber *scrollAnchor = cache[@"scrollAnchor"];
    NSNumber *scrollOffset = cache[@"scrollOffset"];  // may be nil in older caches

    if (![groupStarts isKindOfClass:[NSArray class]] ||
        ![groupHeaders isKindOfClass:[NSArray class]]) return NO;
    if (groupStarts.count != groupHeaders.count) return NO;
    if (groupStarts.count == 0) return NO;
    if (subgroupStarts && ![subgroupStarts isKindOfClass:[NSArray class]]) return NO;
    if (subgroupHeaders && ![subgroupHeaders isKindOfClass:[NSArray class]]) return NO;
    if (subgroupStarts.count != subgroupHeaders.count) return NO;
    if (!validCachedIndexArray(groupStarts, itemCount) ||
        !validCachedStringArray(groupHeaders)) return NO;
    // PlaylistLayoutModel requires the first group to start at 0 (see the
    // preconditions in PlaylistLayoutModel.h): a cache claiming otherwise makes
    // playlistIndexForRow: return wrong negative indices for the leading tracks.
    if ([groupStarts.firstObject integerValue] != 0) return NO;
    if (subgroupStarts &&
        (!validCachedIndexArray(subgroupStarts, itemCount) ||
         !validCachedStringArray(subgroupHeaders))) return NO;
    if (scrollAnchor && ![scrollAnchor isKindOfClass:[NSNumber class]]) scrollAnchor = nil;
    if (scrollOffset && ![scrollOffset isKindOfClass:[NSNumber class]]) scrollOffset = nil;
    SPL_END(cache_valid);

    SPL_BEGIN(cache_apply);
    // Generate placeholder art keys — the view only checks count, not values.
    // Actual art paths are resolved from track handles by the delegate.
    NSMutableArray<NSString *> *groupArtKeys = [NSMutableArray arrayWithCapacity:groupStarts.count];
    for (NSUInteger i = 0; i < groupStarts.count; i++) {
        [groupArtKeys addObject:@""];
    }

    // Apply cached data to view. Padding is recomputed from current display
    // settings rather than restored — it depends on runtime layout, not the
    // cache. Frame sizing is left to the caller, which sizes the view once the
    // rest of the restore completes.
    _playlistView.itemCount = itemCount;
    [self applyGroupData:groupStarts
                 headers:groupHeaders
                 artKeys:groupArtKeys
          subgroupStarts:subgroupStarts
         subgroupHeaders:subgroupHeaders
            lastGroupEnd:(NSInteger)itemCount
         updateFrameSize:NO];
    SPL_END(cache_apply);
    SPL_DETECTED_UPTO(itemCount);

    // Seed the scroll anchor from the persisted cache ONLY when this session
    // has none yet (cold start). The in-memory anchor is always fresher than
    // the persisted one - the cache write is async and can lose an A-B-A race.
    if (!_scrollAnchorIndices[@(playlist)] && scrollAnchor && [scrollAnchor integerValue] >= 0) {
        _scrollAnchorIndices[@(playlist)] = @{kAnchorIndexKey: scrollAnchor,
                                              kAnchorOffsetKey: scrollOffset ?: @0};
    }

    return YES;
}

// Background re-detection that validates cached groups without clearing the current display.
// If results differ from what's currently shown, applies the new data + reloads.
- (void)detectGroupsForPlaylistBackground:(t_size)playlist itemCount:(t_size)itemCount preset:(GroupPreset *)preset {
    auto generationCounter = _groupDetectionGeneration;
    NSInteger currentGeneration = ++(*generationCounter);

    // Get all handles on main thread
    auto pm = playlist_manager::get();
    metadb_handle_list handles;
    SPL_BEGIN(val_handles);
    pm->playlist_get_all_items(playlist, handles);
    SPL_END(val_handles);

    auto handlesPtr = makeDetectionTrackList(std::move(handles));
    NSString *headerPattern = preset.headerPattern;
    NSString *subgroupPattern = [preset subgroupPattern];

    __weak typeof(self) weakSelf = self;
    SPL_BEGIN(val_bg);
    simplaylist::dispatchAsyncGuarded(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), "Group validation", ^{
        if (detectionIsStale(generationCounter, currentGeneration)) return;

        // Compile patterns
        titleformat_object::ptr headerScript =
            simplaylist::TitleFormatHelper::compileWithFallback([headerPattern UTF8String], nullptr);

        titleformat_object::ptr subgroupScript;
        BOOL hasSubgroups = (subgroupPattern && subgroupPattern.length > 0);
        if (hasSubgroups) {
            subgroupScript = simplaylist::TitleFormatHelper::compileWithFallback(
                [subgroupPattern UTF8String], nullptr);
        }

        // Detect groups
        NSMutableArray<NSNumber *> *groupStarts = [NSMutableArray array];
        NSMutableArray<NSString *> *groupHeaders = [NSMutableArray array];
        NSMutableArray<NSString *> *groupArtKeys = [NSMutableArray array];
        NSMutableArray<NSNumber *> *subgroupStarts = [NSMutableArray array];
        NSMutableArray<NSString *> *subgroupHeaders = [NSMutableArray array];

        bool showFirstSubgroup = simplaylist_config::getConfigBool(
            simplaylist_config::kShowFirstSubgroupHeader,
            simplaylist_config::kDefaultShowFirstSubgroupHeader);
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
        buildCb.artKey = [&](size_t i) { return (*handlesPtr)[i]->get_path(); };
        buildCb.isCancelled = [&]() { return detectionIsStale(generationCounter, currentGeneration); };

        SPL_BEGIN(val_build);
        if (!simplaylist::buildGroups(0, handlesPtr->get_count(),
                                      hasSubgroups, /* forceFirstNewGroup */ true,
                                      currentHeader, subgroupDetector, buildCb,
                                      groupStarts, groupHeaders, groupArtKeys,
                                      subgroupStarts, subgroupHeaders)) {
            return;
        }
        SPL_END(val_build);

        if (*generationCounter != currentGeneration) return;
        SPL_END(val_bg);

        // Compare with current cached data on main thread
        SPL_BEGIN(val_main);
        simplaylist::dispatchAsyncGuarded(dispatch_get_main_queue(), "Group validation apply", ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            if (*generationCounter != currentGeneration) return;

            // Check if groups changed. groupArtKeys are deliberately EXCLUDED:
            // after a cache load the view holds placeholder art keys (paths are
            // not persisted), so comparing them against freshly detected paths
            // would flag "changed" on every cache hit and force a pointless
            // reapply - which used to shift the viewport (no re-anchor) and
            // corrupt the saved scroll anchor on the way out.
            BOOL groupsChanged = ![groupStarts isEqualToArray:strongSelf.playlistView.groupStarts] ||
                                 ![groupHeaders isEqualToArray:strongSelf.playlistView.groupHeaders];
            // Raw against raw: with hideSingle on, the view's filtered arrays differ
            // from detection output on any playlist with a single-subgroup group,
            // which forced a reapply and a cache rewrite on every switch-in. An
            // entry written filtered by an older build mismatches once and is
            // rewritten raw below.
            BOOL subgroupsChanged = ![subgroupStarts isEqualToArray:strongSelf->_rawSubgroupStarts] ||
                                    ![subgroupHeaders isEqualToArray:strongSelf->_rawSubgroupHeaders];

            BOOL dataChanged = (groupsChanged || subgroupsChanged);
            SPL_END(val_main, dataChanged ? 1 : 0);
            strongSelf->_currentPlaylistInitialized = YES;

            if (dataChanged) {
                // Data changed (e.g. stale cache entry was applied on switch-in).
                // Capture the viewport position against the OLD layout first so
                // it can be re-established pixel-exactly in the new one.
                NSDictionary *applyAnchor = [strongSelf captureScrollAnchor];

                [strongSelf applyGroupData:groupStarts
                                   headers:groupHeaders
                                   artKeys:groupArtKeys
                            subgroupStarts:subgroupStarts
                           subgroupHeaders:subgroupHeaders
                              lastGroupEnd:(NSInteger)itemCount
                           updateFrameSize:YES];

                // Re-establish the viewport position in the corrected layout
                if (applyAnchor) {
                    [strongSelf scrollToPlaylistIndex:[applyAnchor[kAnchorIndexKey] integerValue]
                                          pixelOffset:[applyAnchor[kAnchorOffsetKey] doubleValue]];
                }

                [strongSelf recomputeGroupDurations];
                [strongSelf.playlistView reloadData];

                // Persist the corrected layout. When nothing changed the stored
                // cache already matches what was just verified, so re-serializing
                // and rewriting it is pure work.
                [strongSelf saveGroupCacheForPlaylist:playlist synchronous:NO];
            }
            SPL_MARK(groups_complete, spl_probe::complete_validate);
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
        if (playingPlaylist == (t_size)_currentPlaylistIndex) {
            // In both flat and sparse group mode, we can use playlist index directly
            // The view will handle the row mapping
            _playlistView.playingIndex = (NSInteger)playingItem;
        }
    }
}

#pragma mark - Playlist Event Handlers

- (void)handlePlaylistSwitched {
    SPL_MARK(h_switch);
    // A pushed index means nothing in another playlist.
    g_lastPushedFocus = simplaylist::kNoPushedFocus;
    [self rebuildFromPlaylist];
    [self refreshSelectionTracking];
}

// A playlist was created, removed, or the tab order was rearranged.
//
// Every raw t_size index this controller holds may now refer to a different
// playlist: creating one above the current playlist shifts it up, removing one
// shifts it down, and a reorder can move it anywhere. Until this handler
// existed none of those three events was observed at all, so the indices simply
// went stale and the next save wrote the current view's group boundaries and
// scroll anchor under whichever playlist had inherited the old index.
//
// Runs on the main queue after the SDK has finished mutating, so
// get_active_playlist() is authoritative here.
- (void)handlePlaylistSetChanged {
    auto pm = playlist_manager::get();
    t_size active = pm->get_active_playlist();

    // The viewport still shows the current playlist's rows whatever happened to
    // the indices, so capture its position before discarding the old keys.
    NSDictionary *liveAnchor = nil;
    if (_currentPlaylistIndex >= 0 && _scrollPositionEstablished && !_playlistView.isDragging) {
        liveAnchor = [self captureScrollAnchor];
    }

    // Everything below is keyed by an index that may no longer mean what it
    // did. Dropping the lot is safe: anchors for other playlists are persisted
    // separately under sanitised playlist *names*, and are re-seeded from there
    // on the next switch-in. Keeping them would restore one playlist's scroll
    // position onto another.
    [_scrollAnchorIndices removeAllObjects];
    _scrollRestorePlaylistIndex = -1;
    _pendingCenterPlaylist = -1;
    _pendingCenterIndex = -1;

    if (active == SIZE_MAX) {
        _currentPlaylistIndex = -1;
        _playlistView.sourcePlaylistIndex = -1;
        return;
    }

    _currentPlaylistIndex = (NSInteger)active;
    _playlistView.sourcePlaylistIndex = active;  // drag validation
    if (liveAnchor) {
        _scrollAnchorIndices[@(_currentPlaylistIndex)] = liveAnchor;
    }
}

// Resolve the playlist a user action should act on.
//
// _currentPlaylistIndex is a cached raw index, refreshed on playlist switch and
// by -handlePlaylistSetChanged above. A user action arrives from AppKit rather
// than the SDK, so it can still land in the window between the playlist set
// changing and this controller being told. Every mutating delegate resolves
// through here and does nothing when the cache and the live active playlist
// disagree: the rows on screen belong to the old playlist, so applying the
// action to whichever playlist inherited the index would mutate the wrong
// tracks. A rebuild is already on its way in that case.
- (BOOL)resolveActivePlaylist:(t_size *)outPlaylist {
    if (_currentPlaylistIndex < 0) return NO;
    t_size active = playlist_manager::get()->get_active_playlist();
    if (active == SIZE_MAX || (NSInteger)active != _currentPlaylistIndex) return NO;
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
    _queuePositionMap = nil;
    if (_hasQueueColumn) {
        [_playlistView clearFormattedValuesCache];
        [_playlistView setNeedsDisplay:YES];
    }
}

#pragma mark - Metadb Event Handlers

- (void)handleMetadbChanged:(std::shared_ptr<metadb_handle_list>)changed {
    SPL_MARK(h_metadb, changed ? (int32_t)changed->get_count() : 0);
    // Refresh when foobar2000 reads/updates tags for any track in the current
    // playlist (e.g., on first playback of an unanalyzed file). Filter to only
    // changes that affect our current playlist to avoid unnecessary rebuilds.
    if (_currentPlaylistIndex < 0 || !changed || changed->get_count() == 0) return;

    auto pm = playlist_manager::get();
    metadb_handle_list playlistHandles;
    pm->playlist_get_all_items((t_size)_currentPlaylistIndex, playlistHandles);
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

- (NSDictionary<NSNumber *, NSNumber *> *)buildQueuePositionMap {
    if (_currentPlaylistIndex < 0) return @{};
    auto pm = playlist_manager::get();
    t_size queueCount = pm->queue_get_count();
    if (queueCount == 0) return @{};

    pfc::list_t<t_playback_queue_item> queueItems;
    pm->queue_get_contents(queueItems);

    NSMutableDictionary<NSNumber *, NSNumber *> *map = [NSMutableDictionary dictionaryWithCapacity:queueCount];
    t_size currentPlaylist = (t_size)_currentPlaylistIndex;
    for (t_size i = 0; i < queueItems.get_count(); i++) {
        const auto& item = queueItems[i];
        if (item.m_playlist == currentPlaylist) {
            // 1-based position; if same item queued multiple times, show first position
            NSNumber *key = @(item.m_item);
            if (!map[key]) {
                map[key] = @(i + 1);
            }
        }
    }
    return map;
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

    // Deferred one runloop turn (SDK calls must be on the main thread)
    __weak SimPlaylistController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        // Re-validate after the hop: a switch or an add/remove in between means
        // the captured indices no longer name the same tracks.
        SimPlaylistController *strongSelf = weakSelf;
        t_size stillActive;
        if (!strongSelf || ![strongSelf resolveActivePlaylist:&stillActive] ||
            stillActive != activePlaylist || pm->playlist_get_item_count(activePlaylist) != itemCount) {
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
            pm->playlist_get_focus_item(activePlaylist) != (t_size)focus) {
            g_lastPushedFocus = focus;
            g_lastFocusPusher = strongSelf;
            pm->playlist_set_focus_item(activePlaylist, (t_size)focus);
        }

        pm->playlist_set_selection(activePlaylist, bit_array_true(), newState);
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
    [self showContextMenuForHandles:handles atPoint:point inView:view];
}

- (void)showContextMenuForHandles:(metadb_handle_list_cref)handles atPoint:(NSPoint)point inView:(NSView *)view {
    simplaylist::runGuarded("Context menu build", ^{
        // Clear previous managers
        _contextMenuManager.release();
        _contextMenuManagerV1.release();

        // Store handles for custom menu actions
        _contextMenuHandles = handles;

        // Create context menu manager
        auto cmm = contextmenu_manager_v2::tryGet();
        if (!cmm.is_valid()) {
            // Fall back to v1
            _contextMenuManagerV1 = contextmenu_manager::g_create();
            _contextMenuManagerV1->init_context(handles, 0);
            [self showContextMenuWithManagerV1:_contextMenuManagerV1 atPoint:point inView:view];
            return;
        }

        // Store for use in click handler
        _contextMenuManager = cmm;
        _contextMenuManager->init_context(handles, 0);
        menu_tree_item::ptr root = _contextMenuManager->build_menu();

        if (!root.is_valid()) return;

        // Build NSMenu from menu_tree_item
        NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
        [menu setAutoenablesItems:NO];

        [self appendReloadSectionToMenu:menu];

        [self appendSortSubmenuToMenu:menu selectedCount:handles.get_count()];

        [self buildNSMenu:menu fromMenuItem:root contextManager:_contextMenuManager];

        // Decorator provider actions (e.g. intake propose/approve)
        [_decorationCoordinator appendContextActionsToMenu:menu forHandles:_contextMenuHandles];

        [self appendFocusPlayingNowItemToMenu:menu];

        // Show menu
        NSPoint screenPoint = [view.window convertPointToScreen:[view convertPoint:point toView:nil]];
        [menu popUpMenuPositioningItem:nil atLocation:screenPoint inView:nil];
    });
}

- (void)showContextMenuWithManagerV1:(contextmenu_manager::ptr)cmm atPoint:(NSPoint)point inView:(NSView *)view {
    contextmenu_node *root = cmm->get_root();
    if (!root) return;

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    [menu setAutoenablesItems:NO];

    [self appendReloadSectionToMenu:menu];

    // _contextMenuHandles was set by the caller before falling back here.
    [self appendSortSubmenuToMenu:menu selectedCount:_contextMenuHandles.get_count()];

    [self buildNSMenuFromNode:menu parentNode:root contextManager:cmm baseID:0];

    // Decorator provider actions (e.g. intake propose/approve)
    [_decorationCoordinator appendContextActionsToMenu:menu forHandles:_contextMenuHandles];

    [self appendFocusPlayingNowItemToMenu:menu];

    NSPoint screenPoint = [view.window convertPointToScreen:[view convertPoint:point toView:nil]];
    [menu popUpMenuPositioningItem:nil atLocation:screenPoint inView:nil];
}

// Shared context-menu preamble (v2 and v1 builders): the "Reload Info" item,
// progress rows for in-flight reload operations, and a trailing separator.
// Completed operations are compacted out before display.
- (void)appendReloadSectionToMenu:(NSMenu *)menu {
    NSMenuItem *reloadItem = [[NSMenuItem alloc] initWithTitle:@"Reload Info"
                                                        action:@selector(reloadInfoClicked:)
                                                 keyEquivalent:@""];
    reloadItem.target = self;
    [menu addItem:reloadItem];

    // "Remove" - deletes the selected tracks from the playlist, matching the
    // native playlist UI and foobar2000's "Edit / Selection / Remove" command.
    NSMenuItem *removeItem = [[NSMenuItem alloc] initWithTitle:@"Remove"
                                                       action:@selector(removeSelectedTracksClicked:)
                                                keyEquivalent:@""];
    removeItem.target = self;
    [menu addItem:removeItem];

    // Show progress for any active reload operations
    _reloadOperations.erase(
        std::remove_if(_reloadOperations.begin(), _reloadOperations.end(),
            [](const ReloadOperation& op) { return op.completed; }),
        _reloadOperations.end());

    for (size_t i = 0; i < _reloadOperations.size(); i++) {
        const auto& op = _reloadOperations[i];
        NSString *progressText = [NSString stringWithFormat:@"Reloading: %zu / %zu",
                                  op.processedCount, op.totalCount];
        NSMenuItem *progressItem = [[NSMenuItem alloc] initWithTitle:progressText
                                                              action:nil
                                                       keyEquivalent:@""];
        progressItem.enabled = NO;  // Non-selectable
        [menu addItem:progressItem];
    }

    [menu addItem:[NSMenuItem separatorItem]];
}

// Append the custom "Focus Playing Now" navigation item at the very bottom of
// the context menu (both the v2 and v1 menu builders call this last).
#pragma mark - Sort submenu

// The Sort submenu (GitHub issue #20) sorts through the documented
// playlist_manager API rather than proxying the host's own Sort commands.
//
// The host does register Sort under edit_part2_sort and
// edit_part2_selection_sort, as one dynamic mainmenu command per group that
// expands to exactly these eight entries. But it reports every entry disabled
// unless its own playlist view is the context: a startup dump with foobar2000
// frontmost and an ordinary unlocked 8,732-item playlist active showed all of
// them — and Remove duplicates — flagged disabled. SimPlaylist can never be
// that context, so a proxied submenu is permanently greyed out, and executing
// entries the host marks disabled would rely on undocumented behaviour.
//
// Labels and order match the host's menu, plus disc-and-track first. The field sorts use the field the
// label names; playlist_sort_by_format with a null pattern is the SDK's
// randomize; Reverse is planned by the tested simplaylist::planReverse.
enum : NSInteger {
    kSortActionPrompt = 1,   // "Sort by..." — ask for a title-formatting pattern
    kSortActionRandomize,
    kSortActionReverse,
    kSortActionPattern,      // representedObject holds the pattern
};

// Entries on menu items carry the action in the tag and "sort only the
// selection" in the high bit, so a click acts on what the menu was built for.
static const NSInteger kSortSelectionOnlyFlag = 1 << 16;

- (NSMenuItem *)sortItemWithTitle:(NSString *)title action:(NSInteger)action
                          pattern:(NSString *)pattern selectionOnly:(BOOL)selectionOnly
                          enabled:(BOOL)enabled {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title
                                                  action:@selector(sortMenuItemClicked:)
                                           keyEquivalent:@""];
    item.target = self;
    item.tag = action | (selectionOnly ? kSortSelectionOnlyFlag : 0);
    item.representedObject = pattern;
    item.enabled = enabled;
    return item;
}

// With two or more tracks selected the user means "sort these", so the item
// reads "Sort Selection" and every entry acts on the selection only — the
// same split the host makes with its two Sort groups. Otherwise it sorts the
// whole playlist.
- (void)appendSortSubmenuToMenu:(NSMenu *)menu selectedCount:(NSUInteger)selectedCount {
    t_size playlist;
    if (![self resolveActivePlaylist:&playlist]) return;
    auto pm = playlist_manager::get();
    if (pm->playlist_get_item_count(playlist) < 2) return;  // nothing to order

    const BOOL selectionOnly = (selectedCount > 1);
    // A lock that forbids reordering (for example an autoplaylist) makes every
    // entry a no-op, so show them disabled rather than fail silently.
    const BOOL enabled = !(pm->playlist_lock_is_present(playlist) &&
                           (pm->playlist_lock_get_filter_mask(playlist) & playlist_lock::filter_reorder));

    NSMenu *submenu = [[NSMenu alloc] initWithTitle:@"Sort"];
    [submenu setAutoenablesItems:NO];
    // First, and not in the host's menu: restoring an album's running order is
    // the sort people reach for most, and needs both fields. Zero-padded so
    // disc 10 follows disc 9 and a missing disc number sorts as disc 0; ties
    // keep their order. Across several albums it interleaves them, as the
    // host's track-number sort does — it is meant for one album's tracks.
    [submenu addItem:[self sortItemWithTitle:@"Sort by disc and track number" action:kSortActionPattern
                                     pattern:@"$num(%discnumber%,3)$num(%tracknumber%,4)"
                               selectionOnly:selectionOnly enabled:enabled]];
    [submenu addItem:[self sortItemWithTitle:@"Sort by..." action:kSortActionPrompt
                                     pattern:nil selectionOnly:selectionOnly enabled:enabled]];
    [submenu addItem:[self sortItemWithTitle:@"Randomize" action:kSortActionRandomize
                                     pattern:nil selectionOnly:selectionOnly enabled:enabled]];
    [submenu addItem:[self sortItemWithTitle:@"Reverse" action:kSortActionReverse
                                     pattern:nil selectionOnly:selectionOnly enabled:enabled]];
    static NSArray<NSArray<NSString *> *> *const kFieldSorts = @[
        @[@"Sort by album", @"%album%"],
        @[@"Sort by artist", @"%artist%"],
        @[@"Sort by file path", @"%path%"],
        @[@"Sort by title", @"%title%"],
        @[@"Sort by track number", @"%tracknumber%"],
    ];
    for (NSArray<NSString *> *entry in kFieldSorts) {
        [submenu addItem:[self sortItemWithTitle:entry[0] action:kSortActionPattern
                                         pattern:entry[1] selectionOnly:selectionOnly enabled:enabled]];
    }

    // Named for what it will do, so sorting a selection is never a surprise
    // on a playlist too long to see all of.
    NSMenuItem *sortItem = [[NSMenuItem alloc] initWithTitle:(selectionOnly ? @"Sort Selection" : @"Sort")
                                                      action:nil
                                               keyEquivalent:@""];
    sortItem.submenu = submenu;
    [menu addItem:sortItem];
    [menu addItem:[NSMenuItem separatorItem]];
}

// Ask for a title-formatting pattern, remembering the last one used.
// Returns nil if the user cancels or enters nothing.
- (nullable NSString *)promptForSortPattern {
    std::string last = simplaylist_config::getConfigString(simplaylist_config::kLastSortPattern, "");
    NSString *initial = [NSString stringWithUTF8String:last.c_str()] ?: @"";

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Sort by";
    alert.informativeText = @"Title formatting pattern, for example %album artist% - %date% - %album%";
    [alert addButtonWithTitle:@"Sort"];
    [alert addButtonWithTitle:@"Cancel"];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 320, 24)];
    field.stringValue = initial.length ? initial : @"%artist%";
    alert.accessoryView = field;
    alert.window.initialFirstResponder = field;

    if ([alert runModal] != NSAlertFirstButtonReturn) return nil;
    NSString *pattern = [field.stringValue stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (pattern.length == 0) return nil;
    simplaylist_config::setConfigString(simplaylist_config::kLastSortPattern, pattern.UTF8String);
    return pattern;
}

- (void)sortMenuItemClicked:(NSMenuItem *)sender {
    const NSInteger action = sender.tag & ~kSortSelectionOnlyFlag;
    const bool selectionOnly = (sender.tag & kSortSelectionOnlyFlag) != 0;
    NSString *pattern = [sender.representedObject isKindOfClass:[NSString class]] ? sender.representedObject : nil;

    // Modal, so before resolving the playlist: the prompt spins the run loop,
    // during which the active playlist can change.
    if (action == kSortActionPrompt) {
        pattern = [self promptForSortPattern];
        if (!pattern) return;
    }

    t_size playlist;
    if (![self resolveActivePlaylist:&playlist]) return;

    simplaylist::runGuarded("Sort playlist", ^{
        auto pm = playlist_manager::get();
        // Each sort is one undoable step, like the host's own.
        pm->playlist_undo_backup(playlist);

        switch (action) {
            case kSortActionRandomize:
                // A null pattern is the SDK's documented randomize.
                pm->playlist_sort_by_format(playlist, nullptr, selectionOnly);
                break;
            case kSortActionReverse: {
                const t_size count = pm->playlist_get_item_count(playlist);
                std::vector<size_t> positions;
                if (selectionOnly) {
                    bit_array_bittable mask(count);
                    pm->playlist_get_selection_mask(playlist, mask);
                    for (t_size i = 0; i < count; i++) if (mask.get(i)) positions.push_back(i);
                } else {
                    positions.resize(count);
                    for (t_size i = 0; i < count; i++) positions[i] = i;
                }
                std::vector<size_t> order = simplaylist::planReverse(count, positions);
                pm->playlist_reorder_items(playlist, order.data(), order.size());
                break;
            }
            case kSortActionPrompt:
            case kSortActionPattern:
                if (pattern.length) {
                    pm->playlist_sort_by_format(playlist, pattern.UTF8String, selectionOnly);
                }
                break;
            default:
                break;
        }
    });
}

- (void)appendFocusPlayingNowItemToMenu:(NSMenu *)menu {
    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *focusItem = [[NSMenuItem alloc] initWithTitle:@"Focus Playing Now"
                                                       action:@selector(focusPlayingNowClicked:)
                                                keyEquivalent:@""];
    focusItem.target = self;

    // Enabled only while a track with a known playlist location is playing
    t_size playingPlaylist = SIZE_MAX, playingItem = SIZE_MAX;
    focusItem.enabled = playlist_manager::get()->get_playing_item_location(&playingPlaylist, &playingItem);

    [menu addItem:focusItem];
}

// Select + focus the currently playing track and scroll it to the vertical
// center of the view, switching to its playlist first when necessary.
- (void)focusPlayingNowClicked:(id)sender {
    simplaylist::runGuarded("Focus playing now", ^{
        auto pm = playlist_manager::get();
        t_size playingPlaylist = SIZE_MAX, playingItem = SIZE_MAX;
        if (!pm->get_playing_item_location(&playingPlaylist, &playingItem)) return;
        if (playingPlaylist == SIZE_MAX || playingItem == SIZE_MAX) return;

        t_size count = pm->playlist_get_item_count(playingPlaylist);
        if (playingItem >= count) return;

        // Focus + select the playing track (valid on non-active playlists too);
        // the playlist callbacks propagate this into the view.
        pm->playlist_set_focus_item(playingPlaylist, playingItem);
        bit_array_bittable selection(count);
        selection.set(playingItem, true);
        pm->playlist_set_selection(playingPlaylist, pfc::bit_array_true(), selection);

        if ((NSInteger)playingPlaylist != _currentPlaylistIndex) {
            // Center once the target playlist has rebuilt - consumed by
            // performScrollRestore with priority over the saved anchor.
            _pendingCenterIndex = (NSInteger)playingItem;
            _pendingCenterPlaylist = (NSInteger)playingPlaylist;
            pm->set_active_playlist(playingPlaylist);
        } else {
            [self scrollPlaylistIndexToCenter:(NSInteger)playingItem];
        }
    });
}

- (void)buildNSMenu:(NSMenu *)menu fromMenuItem:(menu_tree_item::ptr)item contextManager:(contextmenu_manager_v2::ptr)cmm {
    for (size_t i = 0; i < item->childCount(); i++) {
        menu_tree_item::ptr child = item->childAt(i);

        switch (child->type()) {
            case menu_tree_item::itemSeparator: {
                [menu addItem:[NSMenuItem separatorItem]];
                break;
            }

            case menu_tree_item::itemCommand: {
                // nil on invalid UTF-8 — initWithTitle:nil would throw
                NSString *title = [NSString stringWithUTF8String:child->name()] ?: @"";
                NSMenuItem *menuItem = [[NSMenuItem alloc] initWithTitle:title
                                                                  action:@selector(contextMenuItemClicked:)
                                                           keyEquivalent:@""];
                menuItem.target = self;
                menuItem.tag = child->commandID();

                menu_flags_t flags = child->flags();
                menuItem.enabled = !(flags & menu_flags::disabled);
                menuItem.state = (flags & menu_flags::checked) ? NSControlStateValueOn : NSControlStateValueOff;

                [menu addItem:menuItem];
                break;
            }

            case menu_tree_item::itemSubmenu: {
                NSString *title = [NSString stringWithUTF8String:child->name()] ?: @"";
                NSMenuItem *submenuItem = [[NSMenuItem alloc] initWithTitle:title
                                                                     action:nil
                                                              keyEquivalent:@""];

                NSMenu *submenu = [[NSMenu alloc] initWithTitle:title];
                [submenu setAutoenablesItems:NO];
                [self buildNSMenu:submenu fromMenuItem:child contextManager:cmm];

                submenuItem.submenu = submenu;
                [menu addItem:submenuItem];
                break;
            }
        }
    }
}

- (void)buildNSMenuFromNode:(NSMenu *)menu parentNode:(contextmenu_node *)parent contextManager:(contextmenu_manager::ptr)cmm baseID:(int)baseID {
    for (t_size i = 0; i < parent->get_num_children(); i++) {
        contextmenu_node *child = parent->get_child(i);

        switch (child->get_type()) {
            case contextmenu_item_node::TYPE_SEPARATOR: {
                [menu addItem:[NSMenuItem separatorItem]];
                break;
            }

            case contextmenu_item_node::TYPE_COMMAND: {
                // nil on invalid UTF-8 — initWithTitle:nil would throw
                NSString *title = [NSString stringWithUTF8String:child->get_name()] ?: @"";
                NSMenuItem *menuItem = [[NSMenuItem alloc] initWithTitle:title
                                                                  action:@selector(contextMenuItemClickedV1:)
                                                           keyEquivalent:@""];
                menuItem.target = self;
                menuItem.tag = child->get_id();

                unsigned flags = child->get_display_flags();
                menuItem.enabled = !(flags & contextmenu_item_node::FLAG_DISABLED);
                menuItem.state = (flags & contextmenu_item_node::FLAG_CHECKED) ? NSControlStateValueOn : NSControlStateValueOff;

                [menu addItem:menuItem];
                break;
            }

            case contextmenu_item_node::TYPE_POPUP: {
                NSString *title = [NSString stringWithUTF8String:child->get_name()] ?: @"";
                NSMenuItem *submenuItem = [[NSMenuItem alloc] initWithTitle:title
                                                                     action:nil
                                                              keyEquivalent:@""];

                NSMenu *submenu = [[NSMenu alloc] initWithTitle:title];
                [submenu setAutoenablesItems:NO];
                [self buildNSMenuFromNode:submenu parentNode:child contextManager:cmm baseID:baseID];

                submenuItem.submenu = submenu;
                [menu addItem:submenuItem];
                break;
            }

            default:
                break;
        }
    }
}

- (void)contextMenuItemClicked:(NSMenuItem *)sender {
    // Execute using the stored contextmenu_manager_v2
    // The command ID is stored in the tag
    unsigned commandID = (unsigned)sender.tag;
    simplaylist::runGuarded("Context menu command", ^{
        if (_contextMenuManager.is_valid()) {
            _contextMenuManager->execute_by_id(commandID);
        }
    });
}

- (void)contextMenuItemClickedV1:(NSMenuItem *)sender {
    // Execute using the stored contextmenu_manager (v1)
    unsigned commandID = (unsigned)sender.tag;
    simplaylist::runGuarded("Context menu command", ^{
        if (_contextMenuManagerV1.is_valid()) {
            _contextMenuManagerV1->execute_by_id(commandID);
        }
    });
}

- (void)removeSelectedTracksClicked:(NSMenuItem *)sender {
    [self removeSelectedTracks];
}

- (void)reloadInfoClicked:(NSMenuItem *)sender {
    if (_contextMenuHandles.get_count() == 0) return;

    // Create a new reload operation to track progress. Main-thread only (menu
    // action), so the counter needs no synchronisation.
    static uint64_t sNextReloadOpID = 1;
    uint64_t opID = sNextReloadOpID++;
    _reloadOperations.push_back({
        .opID = opID,
        .totalCount = _contextMenuHandles.get_count(),
        .processedCount = 0,
        .completed = false
    });

    // Copy handles for the async operation
    metadb_handle_list handles = _contextMenuHandles;

    // Use async background reload - no modal dialog
    // The SDK doesn't provide per-item progress, so we mark complete when done
    __weak SimPlaylistController *weakSelf = self;

    // Create completion callback
    auto notify = fb2k::makeCompletionNotify([weakSelf, opID](unsigned status) {
        dispatch_async(dispatch_get_main_queue(), ^{
            SimPlaylistController *strongSelf = weakSelf;
            if (!strongSelf) return;
            for (auto &op : strongSelf->_reloadOperations) {
                if (op.opID != opID) continue;
                op.completed = true;
                op.processedCount = op.totalCount;
                break;
            }
        });
    });

    // Run in background with no modal UI
    metadb_io_v2::get()->load_info_async(
        handles,
        metadb_io::load_info_force,
        core_api::get_main_window(),
        metadb_io_v2::op_flag_background | metadb_io_v2::op_flag_delay_ui,
        notify
    );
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

#pragma mark - Album Art

// Check if path is a remote URL that could block
static BOOL isRemotePath(const char *path) {
    if (!path) return NO;
    return (strncmp(path, "http://", 7) == 0 ||
            strncmp(path, "https://", 8) == 0 ||
            strncmp(path, "ftp://", 6) == 0 ||
            strncmp(path, "cdda://", 7) == 0 ||
            strncmp(path, "mms://", 6) == 0 ||
            strncmp(path, "rtsp://", 7) == 0);
}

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

    // Skip album art loading for remote files - they block the main thread
    if (isRemotePath(path)) {
        return nil;  // Just show placeholder for remote files
    }

    // nil on invalid UTF-8 — a nil key would throw inside the cache
    NSString *cacheKey = [NSString stringWithUTF8String:path];
    if (!cacheKey) return nil;
    AlbumArtCache *cache = [AlbumArtCache sharedCache];
    NSImage *cached = [cache cachedImageForKey:cacheKey];
    if (cached) {
        return cached;
    }

    // Check if already known to have no image
    if ([cache hasNoImageForKey:cacheKey]) {
        return nil;  // No album art for this track
    }

    // Start async load if not already loading
    if (![cache isLoadingKey:cacheKey]) {
        __weak SimPlaylistController *weakSelf = self;
        [cache loadImageForKey:cacheKey handle:handle completion:^(NSImage *image) {
            // Only trigger redraw if we actually got an image
            if (image) {
                // Coalesce redraws with small delay to batch multiple image loads
                SimPlaylistController *strongSelf = weakSelf;
                if (strongSelf && !strongSelf.artRedrawScheduled) {
                    strongSelf.artRedrawScheduled = YES;
                    // Use performSelector with delay to batch multiple completions
                    [NSObject cancelPreviousPerformRequestsWithTarget:strongSelf
                                                             selector:@selector(performDelayedRedraw)
                                                               object:nil];
                    [strongSelf performSelector:@selector(performDelayedRedraw)
                                     withObject:nil
                                     afterDelay:0.05];  // 50ms batch window
                }
            }
        }];
    }

    // Always return placeholder while loading to prevent blink
    // (previously returned nil for first-time loads, causing flash when image appeared)
    return [AlbumArtCache placeholderImage];
}

- (void)performDelayedRedraw {
    SPL_MARK(art_redraw);
    _artRedrawScheduled = NO;
    [_playlistView setNeedsDisplay:YES];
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
    // Persist the new width to config
    simplaylist_config::setConfigInt(simplaylist_config::kGroupColumnWidth, (int64_t)newWidth);

    // Update header bar
    _headerBar.groupColumnWidth = newWidth;
    [_headerBar setNeedsDisplay:YES];
}

static NSString *const kQueuePositionSentinel = @"__queue_position__";

- (void)recompileColumnScripts {
    _compiledColumnScripts.clear();
    _compiledColumnScripts.reserve(_columns.count);
    _hasQueueColumn = NO;
    for (ColumnDefinition *col in _columns) {
        if ([col.pattern isEqualToString:kQueuePositionSentinel]) {
            _hasQueueColumn = YES;
            // Push a dummy script — queue values are resolved via SDK, not title format
            _compiledColumnScripts.push_back(nullptr);
        } else {
            _compiledColumnScripts.push_back(
                simplaylist::TitleFormatHelper::compile([col.pattern UTF8String])
            );
        }
    }
    // Rebuild queue map if we now have (or lost) a queue column
    _queuePositionMap = nil;
}

- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view columnValuesForPlaylistIndex:(NSInteger)playlistIndex {
    // Runs per row in the draw path, so a plain try rather than a block per row. An
    // NSException lands in catch (...) too. The view caches the empty result, so a
    // throwing row isn't formatted and thrown again on every frame.
    try {
        // Lazy load column values for a track - only called when drawing visible rows
        auto pm = playlist_manager::get();
        t_size activePlaylist = pm->get_active_playlist();
        if (activePlaylist == SIZE_MAX) return nil;

        // Check if playlistIndex is within valid range
        t_size playlistItemCount = pm->playlist_get_item_count(activePlaylist);
        if (playlistIndex < 0 || (t_size)playlistIndex >= playlistItemCount) {
            return nil;
        }

        // Lazily build queue position map if we have a queue column
        if (_hasQueueColumn && !_queuePositionMap) {
            _queuePositionMap = [self buildQueuePositionMap];
        }

        // The view caches this setting (refreshed on settings-changed notification);
        // avoid a configStore round-trip per formatted row.
        NSInteger queueStyle = _playlistView.queueDisplayStyle;

        // Format column values using pre-compiled scripts
        NSMutableArray<NSString *> *columnValues = [NSMutableArray arrayWithCapacity:_compiledColumnScripts.size()];
        for (size_t i = 0; i < _compiledColumnScripts.size(); i++) {
            if (!_compiledColumnScripts[i].is_valid()) {
                // Queue position sentinel — resolve from queue map
                NSNumber *queuePos = _queuePositionMap[@(playlistIndex)];
                if (queuePos) {
                    if (queueStyle == 0) {
                        [columnValues addObject:[NSString stringWithFormat:@"[%@]", queuePos]];
                    } else {
                        [columnValues addObject:[NSString stringWithFormat:@"%@", queuePos]];
                    }
                } else {
                    [columnValues addObject:@""];
                }
            } else {
                std::string value = simplaylist::TitleFormatHelper::formatWithPlaylistContext(
                    activePlaylist, playlistIndex, _compiledColumnScripts[i]);
                // nil on invalid UTF-8 in tags; addObject:nil would throw on every
                // redraw of the row — an effective crash loop from one corrupt file
                [columnValues addObject:([NSString stringWithUTF8String:value.c_str()] ?: @"")];
            }
        }

        return columnValues;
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
    if (!_decorationCoordinator || _currentPlaylistIndex < 0) return;
    if (NSEqualRanges(rowRange, _decorPreparedRange)) return;  // Steady state: no scroll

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
                                          inPlaylist:(t_size)_currentPlaylistIndex];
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
                                         inPlaylist:(t_size)_currentPlaylistIndex];
    }
}

#pragma mark - SimPlaylistHeaderBarDelegate

- (void)headerBar:(SimPlaylistHeaderBar *)bar didResizeColumn:(NSInteger)columnIndex toWidth:(CGFloat)newWidth {
    if (columnIndex < 0 || columnIndex >= (NSInteger)_columns.count) return;

    // Update column definition; disable auto-resize so this width is preserved on view resize
    ColumnDefinition *col = _columns[columnIndex];
    col.width = newWidth;
    col.autoResize = NO;

    // Update playlist view
    [_playlistView reloadData];
}

// Single writer for the persisted column layout. An empty serialization must
// never reach setConfigString: writing "" is the DELETE idiom (ConfigHelper.h),
// so a failed serialize would wipe the user's columns back to the defaults.
// Every write of the visible column layout goes through the store's single
// entry point, which refuses to persist a failed serialisation — storing the
// empty string would delete the layout rather than save it.
- (void)persistColumns {
    [ColumnDefinition persistVisibleColumns:_columns reason:"panel column layout"];
}

// For a user's column edit, so other panels pick the layout up. Repair writes use
// -persistColumns alone: they run inside -handleColumnsChanged:, and posting there
// would make two panels ping-pong whenever a write is refused.
- (void)persistColumnsAndNotifyPanels {
    [self persistColumns];
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistColumnsChangedNotification
                                                        object:self];
}

// Read the visible layout from config into _columns, applying whatever repairs
// the store reports and writing them back exactly once.
//
// The store used to persist those repairs itself, from inside a getter, which
// left kColumns with four writers and no owner. The controller holds the live
// layout, so the decision to save belongs here.
// Load the preset list and the active index from config.
//
// The single path for both, used at init and on every settings change. init
// used to assign _activePresetIndex = 0 (unchanged since the initial commit)
// and only the settings handler read the saved index, so after every restart
// panels grouped by preset 0 while Preferences showed the user's real choice —
// until the first unrelated settings change happened to fix it. The handler
// also re-parsed the JSON with its own fallback policy (empty list, grouping
// silently off) where the Store falls back to the built-in presets. Both now
// go through the Store, and the index is clamped here rather than trusted: an
// out-of-range value would otherwise yield a nil preset and no grouping.
- (void)reloadPresetsFromConfig {
    _groupPresets = [GroupPreset defaultPresets];
    NSInteger index = [GroupPreset defaultActivePresetIndex];
    if (index < 0 || index >= (NSInteger)_groupPresets.count) index = 0;
    _activePresetIndex = index;
}

- (void)reloadColumnsFromConfig {
    BOOL needsPersist = NO;
    _columns = [ColumnDefinition loadVisibleColumnsNeedingPersist:&needsPersist];
    [self recompileColumnScripts];
    if (needsPersist) {
        [self persistColumns];
    }
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didFinishResizingColumn:(NSInteger)columnIndex {
    // Persist column widths
    [self persistColumnsAndNotifyPanels];
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didReorderColumnFrom:(NSInteger)fromIndex to:(NSInteger)toIndex {
    if (fromIndex < 0 || fromIndex >= (NSInteger)_columns.count) return;
    if (toIndex < 0 || toIndex > (NSInteger)_columns.count) return;

    // Reorder columns array
    NSMutableArray *mutableColumns = [_columns mutableCopy];
    ColumnDefinition *movedCol = mutableColumns[fromIndex];
    [mutableColumns removeObjectAtIndex:fromIndex];

    NSInteger insertIndex = toIndex;
    if (toIndex > fromIndex) {
        insertIndex--;
    }
    insertIndex = MAX(0, MIN((NSInteger)mutableColumns.count, insertIndex));

    [mutableColumns insertObject:movedCol atIndex:insertIndex];
    _columns = [mutableColumns copy];
    [self recompileColumnScripts];

    // Update both views
    _headerBar.columns = _columns;
    _playlistView.columns = _columns;
    [_headerBar setNeedsDisplay:YES];
    [_playlistView clearFormattedValuesCache];  // Clear cache - values are in old column order
    [_playlistView setNeedsDisplay:YES];

    // Persist column order
    [self persistColumnsAndNotifyPanels];
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didClickColumn:(NSInteger)columnIndex {
    // Could implement sorting here in the future
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didResizeGroupColumnToWidth:(CGFloat)newWidth {
    _playlistView.groupColumnWidth = newWidth;
    [_playlistView setNeedsDisplay:YES];
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar didFinishResizingGroupColumn:(CGFloat)finalWidth {
    // Persist the width
    simplaylist_config::setConfigInt(simplaylist_config::kGroupColumnWidth, (int64_t)finalWidth);
}

- (void)headerBar:(SimPlaylistHeaderBar *)bar showColumnMenuAtPoint:(NSPoint)screenPoint {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Columns"];

    // Get available column templates (basic columns)
    NSArray<ColumnDefinition *> *templates = [ColumnDefinition availableColumnTemplates];

    // Get columns from SDK providers (playback stats from components)
    NSArray<ColumnDefinition *> *sdkColumns = [ColumnDefinition columnsFromSDKProviders];

    // Get user-defined custom columns
    NSArray<ColumnDefinition *> *customColumns = [ColumnDefinition customColumns];

    // Build set of currently visible column names
    NSMutableSet<NSString *> *visibleColumnNames = [NSMutableSet set];
    for (ColumnDefinition *col in _columns) {
        [visibleColumnNames addObject:col.name];
    }

    // Combine all columns for lookup by index (templates + sdk + custom)
    NSMutableArray<ColumnDefinition *> *allColumns = [NSMutableArray arrayWithArray:templates];
    [allColumns addObjectsFromArray:sdkColumns];
    [allColumns addObjectsFromArray:customColumns];
    _availableColumnTemplates = allColumns;

    // Helper to add section header
    void (^addSectionHeader)(NSString *) = ^(NSString *title) {
        [menu addItem:[NSMenuItem separatorItem]];
        NSMenuItem *header = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
        header.enabled = NO;
        [menu addItem:header];
    };

    // Helper to add column item
    void (^addColumnItem)(ColumnDefinition *, NSInteger) = ^(ColumnDefinition *col, NSInteger tag) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:col.name
                                                      action:@selector(columnMenuItemClicked:)
                                               keyEquivalent:@""];
        item.target = self;
        item.tag = tag;
        item.state = [visibleColumnNames containsObject:col.name] ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:item];
    };

    // All basic columns in one section (no header for first section)
    for (NSInteger i = 0; i < (NSInteger)templates.count; i++) {
        addColumnItem(templates[i], i);
    }

    // SDK columns from components (playback stats, etc.)
    NSInteger templateCount = templates.count;
    if (sdkColumns.count > 0) {
        addSectionHeader(@"From Components");
        for (NSInteger i = 0; i < (NSInteger)sdkColumns.count; i++) {
            addColumnItem(sdkColumns[i], templateCount + i);
        }
    }

    // Custom columns defined in SimPlaylist
    NSInteger sdkOffset = templateCount + sdkColumns.count;
    if (customColumns.count > 0) {
        addSectionHeader(@"Custom");
        for (NSInteger i = 0; i < (NSInteger)customColumns.count; i++) {
            addColumnItem(customColumns[i], sdkOffset + i);
        }
    }

    // Edit Custom Columns... opens preferences page
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *editCustomItem = [[NSMenuItem alloc] initWithTitle:@"Edit Custom Columns..."
                                                            action:@selector(showCustomColumnsPreferences:)
                                                     keyEquivalent:@""];
    editCustomItem.target = self;
    [menu addItem:editCustomItem];

    [menu popUpMenuPositioningItem:nil atLocation:screenPoint inView:nil];
}

- (void)columnMenuItemClicked:(NSMenuItem *)sender {
    // Tags were assigned against the combined templates + SDK + custom array
    // built in showColumnMenuAtPoint:; any other array indexes a different
    // column, so there is no usable fallback.
    NSArray<ColumnDefinition *> *templates = _availableColumnTemplates;
    if (!templates) return;
    NSInteger templateIndex = sender.tag;

    if (templateIndex < 0 || templateIndex >= (NSInteger)templates.count) return;

    ColumnDefinition *colTemplate = templates[templateIndex];

    // Check if column is currently visible
    NSInteger existingIndex = -1;
    for (NSInteger i = 0; i < (NSInteger)_columns.count; i++) {
        if ([_columns[i].name isEqualToString:colTemplate.name]) {
            existingIndex = i;
            break;
        }
    }

    NSMutableArray<ColumnDefinition *> *newColumns = [_columns mutableCopy];

    if (existingIndex >= 0) {
        // Remove the column
        [newColumns removeObjectAtIndex:existingIndex];
    } else {
        // Add the column (at end)
        [newColumns addObject:[colTemplate copy]];
    }

    _columns = newColumns;
    [self recompileColumnScripts];

    // Update UI
    _headerBar.columns = _columns;
    _playlistView.columns = _columns;
    [_headerBar setNeedsDisplay:YES];
    [_playlistView clearFormattedValuesCache];
    [_playlistView setNeedsDisplay:YES];

    // Save to config
    [self persistColumnsAndNotifyPanels];
}

// GUID for custom columns preferences page
static const GUID guid_simplaylist_custom_columns =
    { 0x7b8e1c32, 0x4a6d, 0x5e43, { 0x8f, 0x2b, 0x6d, 0x9a, 0x4e, 0x7f, 0x5c, 0x3b } };

- (void)showCustomColumnsPreferences:(id)sender {
    simplaylist::runGuarded("Opening custom columns preferences", ^{
        auto uiControl = ui_control::get();
        if (uiControl.is_valid()) {
            uiControl->show_preferences(guid_simplaylist_custom_columns);
        }
    });
}

#pragma mark - Drag & Drop

// Convert a drop row to the playlist index the drop should insert before.
// Header/subgroup/padding rows resolve to the next track row. Returns -1 when
// the row is out of range or no track row follows (callers append at end).
static NSInteger insertionIndexForDropRow(SimPlaylistView *view, NSInteger row) {
    NSInteger totalRows = [view rowCount];
    if (row < 0 || row >= totalRows) return -1;
    NSInteger playlistIdx = [view playlistIndexForRow:row];
    if (playlistIdx >= 0) return playlistIdx;
    // Row is header/subgroup/padding - find next valid track
    for (NSInteger r = row + 1; r < totalRows; r++) {
        NSInteger idx = [view playlistIndexForRow:r];
        if (idx >= 0) return idx;
    }
    return -1;
}

// The playlist a drag's tracks came from, by identity: by the drop its raw index
// may name another playlist. SIZE_MAX if it is gone.
static t_size resolveDragSource(SimPlaylistDragSnapshot *snapshot) {
    playlist_manager_v5::ptr pm5;
    if (!playlist_manager_v5::tryGet(pm5)) return SIZE_MAX;
    size_t index = pm5->find_playlist_by_guid(snapshot->sourceGuid);
    return index < pm5->get_playlist_count() ? index : SIZE_MAX;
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
    const NSInteger dropIndex = insertionIndexForDropRow(view, row);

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
    if (_currentPlaylistIndex < 0) return;
    if (urls.count == 0) return;
    // Previously unguarded: a -1 _currentPlaylistIndex cast straight to t_size
    // became SIZE_MAX and was handed to the SDK as a playlist number.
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
    NSInteger dropIdx = insertionIndexForDropRow(view, row);
    t_size insertAt = (dropIdx >= 0) ? (t_size)dropIdx : SIZE_MAX;  // SIZE_MAX: append at end

    // Use async import to avoid crash from synchronous process_location
    importFilesToPlaylistAsync(activePlaylist, insertAt, urls, keepOrder);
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

    NSInteger dropIdx = insertionIndexForDropRow(view, row);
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
        playlist_manager_v5::ptr pm5;
        if (playlist_manager_v5::tryGet(pm5)) {
            captured->sourceGuid = pm5->playlist_get_guid(playlist);
        }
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
    if (_currentPlaylistIndex < 0) return;
    if (paths.count == 0) return;
    // Previously unguarded, same SIZE_MAX hazard as the URL drop above.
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
    NSInteger dropIdx = insertionIndexForDropRow(view, row);
    t_size insertAt = (dropIdx >= 0) ? (t_size)dropIdx : SIZE_MAX;  // SIZE_MAX: append at end

    // Insert into destination playlist using foobar2000 native paths
    importFb2kPathsToPlaylistAsync(destPlaylist, insertAt, paths);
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
    NSDictionary *anchor = _scrollAnchorIndices[@(playlist)];
    if (!anchor) anchor = [self loadPersistedScrollAnchorForPlaylist:playlist];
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
    [center removeObserver:self name:SimPlaylistColumnsChangedNotification object:nil];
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

@end
#endif  // SIMPLAYLIST_PROBE
