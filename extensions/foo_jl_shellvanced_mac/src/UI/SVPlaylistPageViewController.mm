//
//  SVPlaylistPageViewController.mm
//  foo_jl_shellvanced_mac
//

#import "SVPlaylistPageViewController.h"
#include <algorithm>
#include <initializer_list>
#include <unistd.h>
#include <string>
#include <unordered_map>
#include <vector>
#include "../fb2k_sdk.h"
#include "../../../../shared/UpNext.h"   // after the SDK include
#include "../Core/ShellCore.h"
#include "../Core/PlaylistPageCore.h"
#include "../Integration/ShellPlaylists.h"
#import "SVCoverMosaic.h"
#import "SVPlaylistPageViews.h"
#import "SVPlaylistPageMenu.h"

static const CGFloat kCoverSize = 200.0;
static const CGFloat kPad = 24.0;
static const CGFloat kHeaderHeight = kCoverSize + 2 * kPad;
static const CGFloat kRowHeight = 52.0;
static const CGFloat kPlayButtonSize = 48.0;
static const CGFloat kAlbumColumnMinWidth = 600.0;   // table narrower than this: Album column hidden
static const t_size kInlineDurationLimit = 2000;     // above this the total is summed off the main thread

static NSString *const kColNum   = @"num";
static NSString *const kColTitle = @"title";
static NSString *const kColAlbum = @"album";
static NSString *const kColTime  = @"time";

static NSString *const kEmptyText = @"This playlist is empty — drag tracks here or use Add to playlist";

static bool SVPreserveQueueSetting() {
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid())
            return store->getConfigInt("foo_simplaylist_mac.doubleclick_preserves_queue", 1) != 0;
    } catch (...) {}
    return true;
}

#pragma mark - Controller

// Per-row strings, formatted when the row is first displayed.
struct SVRowText {
    NSString *title = nil;   // nil = not formatted yet
    NSString *artist = nil;
    NSString *album = nil;
    NSString *length = nil;
};

@interface SVPlaylistPageViewController () <NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSMenuItemValidation>
/// Task 5: YES while the in-page filter hides rows. Drag reorder is refused then.
@property (nonatomic, readonly) BOOL filterActive;
- (void)sv_itemsChangedInPlaylist:(t_size)playlist structural:(BOOL)structural;
- (void)sv_playlistsChanged;
- (void)sv_playlistRenamed:(t_size)index to:(NSString *)name;
- (void)sv_playingTrackChanged:(metadb_handle_ptr)track;
- (void)sv_dropObservers;
@end

namespace {

bool g_pageShutDown = false;
NSHashTable<SVPlaylistPageViewController *> *g_livePages = nil;   // weak; for on_quit

// Forwards changes to the page (playlist callbacks run on the main thread).
class SVPlaylistPageObserver : public playlist_callback_impl_base {
public:
    explicit SVPlaylistPageObserver(SVPlaylistPageViewController *owner)
        : playlist_callback_impl_base(flag_on_items_added | flag_on_items_removed | flag_on_items_reordered |
                                      flag_on_items_modified | flag_on_items_replaced |
                                      flag_on_playlist_created | flag_on_playlists_reorder |
                                      flag_on_playlists_removed | flag_on_playlist_renamed),
          m_owner(owner) {}

    void on_items_added(t_size p, t_size, metadb_handle_list_cref, const bit_array&) override { items(p, YES); }
    void on_items_removed(t_size p, const bit_array&, t_size, t_size) override { items(p, YES); }
    void on_items_reordered(t_size p, const t_size*, t_size) override { items(p, YES); }
    void on_items_replaced(t_size p, const bit_array&, const pfc::list_base_const_t<t_on_items_replaced_entry>&) override { items(p, YES); }
    void on_items_modified(t_size p, const bit_array&) override { items(p, NO); }

    void on_playlist_created(t_size, const char*, t_size) override { [m_owner sv_playlistsChanged]; }
    void on_playlists_reorder(const t_size*, t_size) override { [m_owner sv_playlistsChanged]; }
    void on_playlists_removed(const bit_array&, t_size, t_size) override { [m_owner sv_playlistsChanged]; }
    void on_playlist_renamed(t_size index, const char* name, t_size len) override {
        [m_owner sv_playlistRenamed:index to:SVToNS(std::string(name, strnlen(name, len)))];
    }

private:
    void items(t_size p, BOOL structural) { [m_owner sv_itemsChangedInPlaylist:p structural:structural]; }
    __weak SVPlaylistPageViewController *m_owner;
};

class SVPlaylistPagePlayObserver : public play_callback_impl_base {
public:
    explicit SVPlaylistPagePlayObserver(SVPlaylistPageViewController *owner)
        : play_callback_impl_base(flag_on_playback_new_track | flag_on_playback_stop), m_owner(owner) {}

    void on_playback_new_track(metadb_handle_ptr track) override { [m_owner sv_playingTrackChanged:track]; }
    void on_playback_stop(play_control::t_stop_reason reason) override {
        if (reason != play_control::stop_reason_starting_another) [m_owner sv_playingTrackChanged:metadb_handle_ptr()];
    }

private:
    __weak SVPlaylistPageViewController *m_owner;
};

// Unregisters the pages' callbacks while foobar's services still exist (mirrors SVPlaylistCallbacksShutdown).
class sv_playlist_page_initquit : public initquit {
public:
    void on_quit() override {
        g_pageShutDown = true;
        for (SVPlaylistPageViewController *page in g_livePages.allObjects) [page sv_dropObservers];
    }
};
FB2K_SERVICE_FACTORY(sv_playlist_page_initquit);

// {sourcePlaylist, indices, paths} rows payload (SimPlaylist / AlbumViewVanced / this page),
// shape-checked like the sidebar's reader. nil when absent or malformed.
NSDictionary *SVPlaylistReadRowsPayload(NSPasteboard *pb) {
    if (![pb.types containsObject:SVPlaylistRowsPasteboardType]) return nil;
    NSData *data = [pb dataForType:SVPlaylistRowsPasteboardType];
    if (!data) return nil;
    NSSet *classes = [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSNumber class], [NSString class], nil];
    id obj = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:nil];
    if (![obj isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *d = obj;
    id src = d[@"sourcePlaylist"], idx = d[@"indices"], paths = d[@"paths"];
    if (src && ![src isKindOfClass:[NSNumber class]]) return nil;
    if (idx) {
        if (![idx isKindOfClass:[NSArray class]]) return nil;
        for (id v in (NSArray *)idx) if (![v isKindOfClass:[NSNumber class]] || [v integerValue] < 0) return nil;
    }
    if (paths) {
        if (![paths isKindOfClass:[NSArray class]]) return nil;
        for (id v in (NSArray *)paths) if (![v isKindOfClass:[NSString class]]) return nil;
    }
    return d;
}

NSArray<NSURL *> *SVPlaylistReadFileURLs(NSPasteboard *pb) {
    return [pb readObjectsForClasses:@[[NSURL class]] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}] ?: @[];
}

// Async import of dropped files into the shown playlist at a row. The playlist is
// looked up by name on completion: it may have been renamed away, removed or edited meanwhile.
class SVPlaylistPageDropImport : public process_locations_notify {
public:
    std::string m_target;
    t_size m_at = 0;
    pfc::string_list_impl m_paths;
    void (^m_done)(t_size first, t_size count) = nil;

    void on_completion(metadb_handle_list_cref items) override {
        if (items.get_count() == 0 || g_pageShutDown) return;
        const t_size idx = SVFindPlaylistExact(m_target);
        if (idx == pfc_infinite) {
            FB2K_console_formatter() << "[ShellVanced] drop target playlist no longer exists: " << m_target.c_str();
            return;
        }
        auto pm = playlist_manager::get();
        const t_size at = std::min(m_at, pm->playlist_get_item_count(idx));
        pm->playlist_undo_backup(idx);
        const t_size first = pm->playlist_insert_items(idx, at, items, pfc::bit_array_false());
        if (first != pfc_infinite && m_done) m_done(first, items.get_count());
    }
    void on_aborted() override {}

    void start() {
        if (m_paths.get_count() == 0) return;
        pfc::list_t<const char *> ptrs;
        for (t_size i = 0; i < m_paths.get_count(); ++i) ptrs.add_item(m_paths[i]);
        playlist_incoming_item_filter_v2::get()->process_locations_async(
            ptrs, playlist_incoming_item_filter_v2::op_flag_delay_ui, nullptr, nullptr, nullptr, this);
    }
};

} // namespace

@implementation SVPlaylistPageViewController {
    // Header
    SVPlaylistCoverView *_cover;
    NSTextField *_captionLabel;
    NSTextField *_titleLabel;
    NSTextField *_metaLabel;
    SVPlaylistPlayButton *_playButton;
    SVPlaylistIconButton *_shuffleButton;
    SVPlaylistIconButton *_moreButton;
    SVPlaylistIconButton *_filterButton;

    // Table
    SVPlaylistTrackTable *_table;
    NSScrollView *_scroll;
    NSTableColumn *_albumColumn;
    NSTextField *_emptyLabel;

    // Data
    NSString *_playlistName;
    t_size _index;                       // current index of the shown playlist (kept current on every structure event)
    metadb_handle_list _handles;         // snapshot of the playlist; row == playlist item index
    std::vector<uintptr_t> _ptrs;        // same handles as raw pointers (selection / playing lookups)
    std::vector<SVRowText> _rows;        // lazy per-row strings
    titleformat_object::ptr _rowScript;
    double _totalSeconds;
    BOOL _totalKnown;
    NSUInteger _durationToken;
    NSUInteger _mosaicToken;
    metadb_handle_ptr _playingHandle;
    NSInteger _playingRow;

    // Live updates
    BOOL _reloadScheduled, _pendingStructural, _pendingData, _pendingRemoved;
    SVPlaylistPageObserver *_playlistObserver;
    SVPlaylistPagePlayObserver *_playObserver;

    // Drag and drop
    std::vector<size_t> _dragItems;      // item indices of this table's drag in progress (ascending)
    metadb_handle_list _dragHandles;     // the handles they held at drag start
    NSInteger _dropChangeCount;          // validateDrop decodes the pasteboard once per drag
    NSDictionary *_dropRows;
    BOOL _dropHasFiles;

    SVPlaylistRowMenu *_rowMenu;         // builds the row context menu and runs its items
}

- (instancetype)initWithNibName:(NSNibName)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    if ((self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil])) {
        _index = pfc_infinite;
        _playingRow = -1;
        if (!g_livePages) g_livePages = [NSHashTable weakObjectsHashTable];
        [g_livePages addObject:self];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self sv_dropObservers];
}

- (NSString *)playlistName { return _playlistName; }
- (NSTableView *)tableView { [self view]; return _table; }

- (void)focusFilter {
    // Task 5: in-page filter.
}

#pragma mark Observers

- (void)ensureObservers {
    if (g_pageShutDown) return;
    try {
        if (!_playlistObserver) _playlistObserver = new SVPlaylistPageObserver(self);
        if (!_playObserver) {
            _playObserver = new SVPlaylistPagePlayObserver(self);
            metadb_handle_ptr now;
            if (playback_control::get()->get_now_playing(now)) _playingHandle = now;
        }
    } catch (...) {
        console::info("[ShellVanced] failed to register playlist page callbacks");
    }
}

- (void)sv_dropObservers {
    // After on_quit the pointers are already gone; never touch the managers again.
    delete _playlistObserver;
    _playlistObserver = nullptr;
    delete _playObserver;
    _playObserver = nullptr;
}

#pragma mark View

- (void)loadView {
    NSVisualEffectView *root = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 760, 560)];
    root.material = NSVisualEffectMaterialSidebar;           // same backdrop as the album page
    root.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    root.state = NSVisualEffectStateFollowsWindowActiveState;
    root.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.view = root;

    // --- Header
    NSView *header = [[NSView alloc] initWithFrame:NSZeroRect];
    header.translatesAutoresizingMaskIntoConstraints = NO;

    _cover = [[SVPlaylistCoverView alloc] initWithCornerRadius:8 symbolSize:64 shadow:YES];
    _cover.accessibilityLabel = @"Playlist cover";

    _captionLabel = [NSTextField labelWithString:@"Playlist"];
    _captionLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];
    _captionLabel.textColor = [NSColor secondaryLabelColor];
    _captionLabel.translatesAutoresizingMaskIntoConstraints = NO;

    _titleLabel = [NSTextField labelWithString:@""];
    _titleLabel.font = [NSFont systemFontOfSize:40 weight:NSFontWeightBold];
    _titleLabel.textColor = [NSColor labelColor];
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _titleLabel.maximumNumberOfLines = 1;
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_titleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                          forOrientation:NSLayoutConstraintOrientationHorizontal];

    _metaLabel = [NSTextField labelWithString:@""];
    _metaLabel.font = [NSFont systemFontOfSize:13];
    _metaLabel.textColor = [NSColor secondaryLabelColor];
    _metaLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _metaLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_metaLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];

    _playButton = [[SVPlaylistPlayButton alloc] initWithFrame:NSZeroRect];
    _playButton.target = self;
    _playButton.action = @selector(playClicked:);

    _shuffleButton = [SVPlaylistIconButton buttonWithSymbol:@"shuffle" label:@"Shuffle" target:self action:@selector(shuffleClicked:)];
    _moreButton = [SVPlaylistIconButton buttonWithSymbol:@"ellipsis" label:@"More" target:self action:@selector(moreClicked:)];
    _filterButton = [SVPlaylistIconButton buttonWithSymbol:@"magnifyingglass" label:@"Filter" target:self action:@selector(filterClicked:)];

    for (NSView *v in @[_cover, _captionLabel, _titleLabel, _metaLabel, _playButton, _shuffleButton, _moreButton, _filterButton])
        [header addSubview:v];
    [root addSubview:header];

    // --- Track table
    _table = [[SVPlaylistTrackTable alloc] initWithFrame:NSZeroRect];
    _table.style = NSTableViewStyleFullWidth;
    _table.backgroundColor = [NSColor clearColor];
    _table.gridStyleMask = NSTableViewGridNone;
    _table.rowHeight = kRowHeight;
    _table.intercellSpacing = NSMakeSize(8, 0);
    _table.allowsMultipleSelection = YES;
    _table.allowsEmptySelection = YES;
    _table.allowsColumnReordering = NO;
    _table.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
    _table.dataSource = self;
    _table.delegate = self;
    _table.target = self;
    _table.doubleAction = @selector(rowDoubleClicked:);
    _table.accessibilityLabel = @"Tracks";

    struct Col { NSString *ident; NSString *title; CGFloat min, max, width; NSTextAlignment align; };
    const Col cols[] = {
        {kColNum,   @"#",     40,  40,   40,  NSTextAlignmentRight},
        {kColTitle, @"Title", 160, 4000, 360, NSTextAlignmentLeft},
        {kColAlbum, @"Album", 120, 4000, 240, NSTextAlignmentLeft},
        {kColTime,  nil,      64,  64,   64,  NSTextAlignmentRight},
    };
    NSDictionary *headerAttrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
    };
    for (const Col &c : cols) {
        NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:c.ident];
        col.minWidth = c.min;
        col.maxWidth = c.max;
        col.width = c.width;
        col.resizingMask = (c.max > 1000) ? NSTableColumnAutoresizingMask : NSTableColumnNoResizing;
        col.sortDescriptorPrototype = nil;
        col.headerCell.alignment = c.align;
        if (c.title) {
            col.title = c.title;
            col.headerCell.attributedStringValue = [[NSAttributedString alloc] initWithString:c.title attributes:headerAttrs];
        } else {   // ⏱: clock glyph
            NSTextAttachment *clock = [[NSTextAttachment alloc] init];
            NSImage *glyph = SVPlaylistSymbol(@"clock", 11, NSFontWeightMedium, @"Duration");
            clock.image = glyph;
            if (glyph) clock.bounds = NSMakeRect(0, -1.5, glyph.size.width, glyph.size.height);
            NSMutableAttributedString *s = [[NSAttributedString attributedStringWithAttachment:clock] mutableCopy];
            [s addAttributes:headerAttrs range:NSMakeRange(0, s.length)];
            col.headerCell.attributedStringValue = s;
            col.headerToolTip = @"Duration";
        }
        [_table addTableColumn:col];
        if ([c.ident isEqualToString:kColAlbum]) _albumColumn = col;
    }

    __weak SVPlaylistPageViewController *weakSelf = self;
    _table.keyHandler = ^BOOL(NSEvent *event) { return [weakSelf handleTableKey:event]; };
    _table.hoverHandler = ^(NSInteger oldRow, NSInteger newRow) { [weakSelf hoverMovedFrom:oldRow to:newRow]; };

    _scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    _scroll.translatesAutoresizingMaskIntoConstraints = NO;
    _scroll.hasVerticalScroller = YES;
    _scroll.autohidesScrollers = YES;
    _scroll.borderType = NSNoBorder;
    _scroll.drawsBackground = NO;
    _scroll.documentView = _table;
    [root addSubview:_scroll];

    _scroll.contentView.postsBoundsChangedNotifications = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(scrolled:)
                                                 name:NSViewBoundsDidChangeNotification object:_scroll.contentView];

    // Editing: drag reorder / drop in / drag out, row context menu.
    [_table registerForDraggedTypes:@[SVPlaylistRowsPasteboardType, NSPasteboardTypeFileURL]];
    [_table setDraggingSourceOperationMask:NSDragOperationMove | NSDragOperationCopy forLocal:YES];
    [_table setDraggingSourceOperationMask:NSDragOperationCopy forLocal:NO];
    _table.draggingDestinationFeedbackStyle = NSTableViewDraggingDestinationFeedbackStyleRegular;
    NSMenu *rowMenu = [[NSMenu alloc] initWithTitle:@""];
    rowMenu.delegate = self;
    rowMenu.autoenablesItems = NO;
    _table.menu = rowMenu;

    _emptyLabel = [SVPlaylistPassthroughLabel wrappingLabelWithString:kEmptyText];
    _emptyLabel.font = [NSFont systemFontOfSize:14];
    _emptyLabel.textColor = [NSColor secondaryLabelColor];
    _emptyLabel.alignment = NSTextAlignmentCenter;
    _emptyLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _emptyLabel.hidden = YES;
    [root addSubview:_emptyLabel];

    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:root.topAnchor],
        [header.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [header.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [header.heightAnchor constraintEqualToConstant:kHeaderHeight],

        [_cover.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:kPad],
        [_cover.topAnchor constraintEqualToAnchor:header.topAnchor constant:kPad],
        [_cover.widthAnchor constraintEqualToConstant:kCoverSize],
        [_cover.heightAnchor constraintEqualToConstant:kCoverSize],

        [_captionLabel.leadingAnchor constraintEqualToAnchor:_cover.trailingAnchor constant:kPad],
        [_captionLabel.bottomAnchor constraintEqualToAnchor:_titleLabel.topAnchor constant:-2],

        [_titleLabel.leadingAnchor constraintEqualToAnchor:_captionLabel.leadingAnchor],
        [_titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:header.trailingAnchor constant:-kPad],
        [_titleLabel.bottomAnchor constraintEqualToAnchor:_metaLabel.topAnchor constant:-6],

        [_metaLabel.leadingAnchor constraintEqualToAnchor:_captionLabel.leadingAnchor],
        [_metaLabel.trailingAnchor constraintLessThanOrEqualToAnchor:header.trailingAnchor constant:-kPad],
        [_metaLabel.bottomAnchor constraintEqualToAnchor:_playButton.topAnchor constant:-16],

        [_playButton.leadingAnchor constraintEqualToAnchor:_captionLabel.leadingAnchor],
        [_playButton.bottomAnchor constraintEqualToAnchor:_cover.bottomAnchor],
        [_playButton.widthAnchor constraintEqualToConstant:kPlayButtonSize],
        [_playButton.heightAnchor constraintEqualToConstant:kPlayButtonSize],

        [_shuffleButton.leadingAnchor constraintEqualToAnchor:_playButton.trailingAnchor constant:20],
        [_shuffleButton.centerYAnchor constraintEqualToAnchor:_playButton.centerYAnchor],
        [_moreButton.leadingAnchor constraintEqualToAnchor:_shuffleButton.trailingAnchor constant:18],
        [_moreButton.centerYAnchor constraintEqualToAnchor:_playButton.centerYAnchor],
        [_filterButton.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-kPad],
        [_filterButton.centerYAnchor constraintEqualToAnchor:_playButton.centerYAnchor],
        [_filterButton.leadingAnchor constraintGreaterThanOrEqualToAnchor:_moreButton.trailingAnchor constant:12],

        [_scroll.topAnchor constraintEqualToAnchor:header.bottomAnchor],
        [_scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:kPad - 8],
        [_scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-(kPad - 8)],
        [_scroll.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],

        [_emptyLabel.centerXAnchor constraintEqualToAnchor:_scroll.centerXAnchor],
        [_emptyLabel.centerYAnchor constraintEqualToAnchor:_scroll.centerYAnchor],
        [_emptyLabel.widthAnchor constraintLessThanOrEqualToAnchor:_scroll.widthAnchor constant:-2 * kPad],
    ]];
    [self updateEnabledState];
}

- (void)viewDidLayout {
    [super viewDidLayout];
    const BOOL hide = NSWidth(_scroll.frame) < kAlbumColumnMinWidth;
    if (_albumColumn.hidden != hide) {
        _albumColumn.hidden = hide;
        [_table sizeToFit];
    }
}

- (void)scrolled:(NSNotification *)note { [_table updateHoverFromMouse]; }

#pragma mark Loading

- (void)showPlaylistNamed:(NSString *)name {
    [self view];   // make sure the UI exists
    if (g_pageShutDown) return;
    if (name.length == 0 || [name isEqualToString:SVToNS(shellcore::kNowPlayingPlaylistName)]) {
        [self clearPage];
        return;
    }
    if ([_playlistName isEqualToString:name] && _index != pfc_infinite) {
        if (!_cover.image) [self loadMosaic];   // a nil mosaic just asks again (cheap when cached)
        return;
    }
    [self ensureObservers];
    [self resetPendingUpdates];   // a queued "removed"/reload belongs to the previous playlist
    _playlistName = [name copy];
    _index = SVFindPlaylistExact(SVToStd(name));
    _titleLabel.stringValue = name;
    _cover.image = nil;
    _totalKnown = NO;
    [self reloadRowsKeepingSelection:NO];
    [_table deselectAll:nil];
    if (_table.numberOfRows > 0) [_table scrollRowToVisible:0];
    [self loadMosaic];
}

- (void)resetPendingUpdates {
    _pendingRemoved = _pendingStructural = _pendingData = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(loadMosaic) object:nil];
}

- (void)clearPage {
    [self resetPendingUpdates];
    ++_durationToken;
    ++_mosaicToken;
    _playlistName = nil;
    _index = pfc_infinite;
    _handles.remove_all();
    _ptrs.clear();
    _rows.clear();
    _playingRow = -1;
    _totalKnown = NO;
    _titleLabel.stringValue = @"";
    _metaLabel.stringValue = @"";
    _cover.image = nil;
    [_table reloadData];
    [self updateEmptyState];
    [self updateEnabledState];
}

// Re-snapshots the playlist. Scroll position is kept by reloadData; selection is
// carried over by handle (duplicates matched in order) when `keep` is set.
- (void)reloadRowsKeepingSelection:(BOOL)keep {
    std::unordered_map<uintptr_t, int> selected;
    if (keep) {
        NSIndexSet *sel = _table.selectedRowIndexes;
        for (NSUInteger i = sel.firstIndex; i != NSNotFound; i = [sel indexGreaterThanIndex:i])
            if (i < _ptrs.size()) selected[_ptrs[i]]++;
    }

    _handles.remove_all();
    if (_index != pfc_infinite) {
        try { playlist_manager::get()->playlist_get_all_items(_index, _handles); } catch (...) { _handles.remove_all(); }
    }
    const t_size n = _handles.get_count();
    _ptrs.resize(n);
    for (t_size i = 0; i < n; i++) _ptrs[i] = (uintptr_t)_handles[i].get_ptr();
    _rows.clear();
    _rows.resize(n);
    _playingRow = [self computePlayingRow];

    [self recomputeTotal];
    [_table reloadData];

    if (keep) {
        NSMutableIndexSet *newSel = [NSMutableIndexSet indexSet];
        if (!selected.empty()) {
            for (t_size i = 0; i < n; i++) {
                auto it = selected.find(_ptrs[i]);
                if (it != selected.end() && it->second > 0) { [newSel addIndex:i]; it->second--; }
            }
        }
        if (![newSel isEqualToIndexSet:_table.selectedRowIndexes])
            [_table selectRowIndexes:newSel byExtendingSelection:NO];
    }
    [self updateEmptyState];
    [self updateEnabledState];
    [_table updateHoverFromMouse];
}

- (void)recomputeTotal {
    const NSUInteger token = ++_durationToken;
    const t_size n = _handles.get_count();
    if (n <= kInlineDurationLimit) {
        double total = 0;
        try {
            for (t_size i = 0; i < n; i++) { const double l = _handles[i]->get_length(); if (l > 0) total += l; }
        } catch (...) {}
        _totalSeconds = total;
        _totalKnown = YES;
        [self updateMeta];
        return;
    }
    // Large playlist: sum off the main thread. A previous total for this playlist stays up meanwhile.
    [self updateMeta];
    metadb_handle_list items = _handles;
    __weak SVPlaylistPageViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        double total = 0;
        try {
            for (t_size i = 0; i < items.get_count(); i++) { const double l = items[i]->get_length(); if (l > 0) total += l; }
        } catch (...) {}
        dispatch_async(dispatch_get_main_queue(), ^{
            SVPlaylistPageViewController *s = weakSelf;
            if (!s || token != s->_durationToken) return;
            s->_totalSeconds = total;
            s->_totalKnown = YES;
            [s updateMeta];
        });
    });
}

- (void)updateMeta {
    if (!_playlistName) { _metaLabel.stringValue = @""; return; }
    std::string meta = playlistpage::songsLabel(_handles.get_count());
    if (_totalKnown && _handles.get_count() > 0) meta += " · " + playlistpage::formatTotalDuration(_totalSeconds);
    _metaLabel.stringValue = SVToNS(meta);
}

- (void)updateEmptyState {
    _emptyLabel.hidden = !(_playlistName && _index != pfc_infinite && _handles.get_count() == 0);
}

- (void)updateEnabledState {
    const BOOL has = _handles.get_count() > 0;
    _playButton.enabled = has;
    _shuffleButton.enabled = has;
    _moreButton.enabled = _playlistName != nil;
    _filterButton.enabled = has;
    _playButton.needsDisplay = YES;
}

// Structural bursts (several deletes / reorders) end in one mosaic request.
- (void)scheduleMosaicLoad {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(loadMosaic) object:nil];
    [self performSelector:@selector(loadMosaic) withObject:nil afterDelay:0.3];
}

- (void)loadMosaic {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(loadMosaic) object:nil];
    if (g_pageShutDown) return;
    NSString *name = _playlistName;
    if (!name) return;
    const NSUInteger token = ++_mosaicToken;
    __weak SVPlaylistPageViewController *weakSelf = self;
    [[SVCoverMosaic shared] mosaicForPlaylistNamed:name size:kCoverSize completion:^(NSImage *image) {
        SVPlaylistPageViewController *s = weakSelf;
        if (!s || token != s->_mosaicToken || ![s->_playlistName isEqualToString:name]) return;
        s->_cover.image = image;   // nil: placeholder
    }];
}

// Lazily formats a row's strings (first display only; cleared on reload).
- (const SVRowText &)rowTextAt:(NSUInteger)i {
    SVRowText &r = _rows[i];
    if (r.title) return r;
    std::string parts[3];
    if (g_pageShutDown) {   // never touch foobar after on_quit
        r.title = r.artist = r.album = r.length = @"";
        return r;
    }
    try {
        if (_rowScript.is_empty())
            titleformat_compiler::get()->compile_safe_ex(_rowScript, "%title%$char(1)[%artist%]$char(1)[%album%]");
        pfc::string8 out;
        _handles[i]->format_title(nullptr, out, _rowScript, nullptr);
        size_t field = 0;
        for (const char *p = out.c_str(); *p; p++) {
            if (*p == '\x01') { if (++field > 2) break; }
            else parts[field].push_back(*p);
        }
        if (parts[0].empty()) parts[0] = pfc::string_filename_ext(_handles[i]->get_path()).c_str();
        r.length = SVToNS(shellcore::formatTrackLength(_handles[i]->get_length()));
    } catch (...) {}
    r.title = SVToNS(parts[0]);
    r.artist = SVToNS(parts[1]);
    r.album = SVToNS(parts[2]);
    if (!r.length) r.length = @"";
    return r;
}

#pragma mark Live updates

- (void)sv_itemsChangedInPlaylist:(t_size)playlist structural:(BOOL)structural {
    if (_index == pfc_infinite || playlist != _index || !_playlistName) return;
    if (structural) {
        // The mosaic cache shortcut is keyed by item count: drop it on every structural change.
        [[SVCoverMosaic shared] invalidatePlaylistNamed:_playlistName];
        _pendingStructural = YES;
    } else {
        _pendingData = YES;
    }
    [self scheduleReload];
}

- (void)sv_playlistsChanged {
    if (!_playlistName) return;
    const t_size idx = SVFindPlaylistExact(SVToStd(_playlistName), _index);
    if (idx == _index) return;
    const BOOL appeared = _index == pfc_infinite;
    _index = idx;
    if (idx == pfc_infinite) {   // the shown playlist was deleted; the shell navigates away
        _pendingRemoved = YES;
        [self scheduleReload];
    } else if (appeared) {       // (re)created under the shown name
        [[SVCoverMosaic shared] invalidatePlaylistNamed:_playlistName];
        _pendingStructural = YES;
        [self scheduleReload];
    }
}

- (void)sv_playlistRenamed:(t_size)index to:(NSString *)name {
    if (!_playlistName || index != _index || name.length == 0 || [name isEqualToString:_playlistName]) return;
    if ([name isEqualToString:SVToNS(shellcore::kNowPlayingPlaylistName)]) { [self clearPage]; return; }
    NSString *old = _playlistName;
    _playlistName = [name copy];
    _titleLabel.stringValue = name;
    [[SVCoverMosaic shared] invalidatePlaylistNamed:old];
    [[SVCoverMosaic shared] invalidatePlaylistNamed:name];
    [self loadMosaic];
    [self refreshPlayingRow];   // the indicator follows the source label, which keeps the old name
}

- (void)scheduleReload {
    if (_reloadScheduled) return;
    _reloadScheduled = YES;
    __weak SVPlaylistPageViewController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf performPendingReload]; });
}

- (void)performPendingReload {
    _reloadScheduled = NO;
    const BOOL removed = _pendingRemoved, structural = _pendingStructural, data = _pendingData;
    _pendingRemoved = _pendingStructural = _pendingData = NO;
    if (g_pageShutDown) return;
    BOOL reloadAll = structural;
    if (removed) {
        // Clear only if the playlist is still gone (it may have been recreated meanwhile).
        if (_playlistName) _index = SVFindPlaylistExact(SVToStd(_playlistName), _index);
        if (_index == pfc_infinite) { [self clearPage]; return; }
        reloadAll = YES;
    }
    if (!reloadAll && !data) return;
    [self reloadRowsKeepingSelection:YES];
    if (reloadAll) [self scheduleMosaicLoad];
}

- (void)sv_playingTrackChanged:(metadb_handle_ptr)track {
    _playingHandle = track;
    [self refreshPlayingRow];
}

- (NSInteger)computePlayingRow {
    if (_playingHandle.is_empty() || !_playlistName || _ptrs.empty()) return -1;
    bool matches = false;
    try { matches = std::string(upnext::fb::getSourceLabel().c_str()) == SVToStd(_playlistName); } catch (...) {}
    return (NSInteger)playlistpage::playingRow(_ptrs, (uintptr_t)_playingHandle.get_ptr(), matches);
}

- (void)refreshPlayingRow {
    const NSInteger row = [self computePlayingRow];
    if (row == _playingRow) return;
    const NSInteger old = _playingRow;
    _playingRow = row;
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    for (NSInteger r : {old, row})
        if (r >= 0 && r < _table.numberOfRows) [rows addIndex:(NSUInteger)r];
    if (rows.count == 0) return;
    NSMutableIndexSet *cols = [NSMutableIndexSet indexSet];
    for (NSString *ident in @[kColNum, kColTitle]) {
        const NSInteger c = [_table columnWithIdentifier:ident];
        if (c >= 0) [cols addIndex:(NSUInteger)c];
    }
    [_table reloadDataForRowIndexes:rows columnIndexes:cols];
}

#pragma mark Playback

- (metadb_handle_list)handlesAtRows:(NSIndexSet *)rows {
    metadb_handle_list out;
    for (NSUInteger r = rows.firstIndex; r != NSNotFound; r = [rows indexGreaterThanIndex:r]) {
        const t_size item = [self itemIndexForRow:(NSInteger)r];
        if (item != pfc_infinite) out.add_item(_handles[item]);
    }
    return out;
}

- (void)playFromRow:(NSInteger)row {
    if (!_playlistName || _handles.get_count() == 0) return;
    const t_size idx = SVFindPlaylistExact(SVToStd(_playlistName), _index);
    if (idx == pfc_infinite) return;
    t_size item = [self itemIndexForRow:row];
    if (item == pfc_infinite) item = 0;
    try {
        upnext::fb::playPlaylistIntoNowPlaying(idx, item, SVPreserveQueueSetting());
    } catch (...) {
        console::info("[ShellVanced] play playlist failed");
    }
}

- (void)playClicked:(id)sender { [self playFromRow:0]; }

// Same as the album page: a shuffled copy into Now Playing; foobar's playback order is untouched.
- (void)shuffleClicked:(id)sender {
    const t_size n = _handles.get_count();
    if (n == 0) return;
    std::vector<t_size> order(n);
    for (t_size i = 0; i < n; i++) order[i] = i;
    for (t_size i = n; i > 1; i--) std::swap(order[i - 1], order[arc4random_uniform((uint32_t)i)]);
    metadb_handle_list shuffled;
    for (t_size idx : order) shuffled.add_item(_handles[idx]);
    const std::string label = SVToStd(_playlistName);   // bare playlist name; the popover adds "Next from: "
    try {
        upnext::fb::playNow(shuffled, 0, label.c_str(), SVPreserveQueueSetting());
    } catch (...) {
        console::info("[ShellVanced] shuffle playlist failed");
    }
}

- (void)indexPlayClicked:(NSButton *)sender {
    const NSInteger row = [_table rowForView:sender];
    if (row >= 0) [self playFromRow:row];
}

- (void)rowDoubleClicked:(id)sender {
    const NSInteger row = _table.clickedRow;
    if (row >= 0) [self playFromRow:row];
}

- (void)queue:(metadb_handle_list_cref)items next:(BOOL)next {
    if (items.get_count() == 0) return;
    try {
        if (next) upnext::fb::playNext(items);
        else upnext::fb::addToQueue(items);
    } catch (...) {
        console::info("[ShellVanced] queue playlist tracks failed");
    }
}

- (BOOL)handleTableKey:(NSEvent *)event {
    NSEventModifierFlags mods = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                                                      NSEventModifierFlagControl | NSEventModifierFlagShift);
    if (event.charactersIgnoringModifiers.length != 1) return NO;
    const unichar c = [event.charactersIgnoringModifiers characterAtIndex:0];
    if (mods == NSEventModifierFlagCommand) {
        if (c == 'a' || c == 'A') { [_table selectAll:nil]; return YES; }
        if (c == 'z' || c == 'Z') { [self undoOrRedo:NO]; return YES; }
        return NO;
    }
    if (mods == (NSEventModifierFlagCommand | NSEventModifierFlagShift)) {
        if (c == 'z' || c == 'Z') { [self undoOrRedo:YES]; return YES; }
        return NO;
    }
    if (mods != 0) return NO;
    if (c == NSDeleteCharacter || c == NSBackspaceCharacter || c == NSDeleteFunctionKey) {
        if (_table.selectedRowIndexes.count == 0) return NO;
        [self removeRows:_table.selectedRowIndexes];
        return YES;
    }
    if (c == '\r' || c == 3) {
        const NSInteger row = _table.selectedRow;
        if (row < 0) return NO;
        [self playFromRow:row];
        return YES;
    }
    if (c == 'q' || c == 'Q') {
        metadb_handle_list items = [self handlesAtRows:_table.selectedRowIndexes];
        if (items.get_count() == 0) return NO;
        [self queue:items next:NO];
        return YES;
    }
    return NO;   // Space and everything else: NSTableView / the responder chain
}

#pragma mark Rows and items

// Task 5 hooks: rows == playlist item indices until the filter adds a row -> item mapping.
- (BOOL)filterActive { return NO; }

/// Playlist item index shown at `row` (snapshot index into _handles), pfc_infinite when out of range.
- (t_size)itemIndexForRow:(NSInteger)row {
    if (row < 0 || (t_size)row >= _handles.get_count()) return pfc_infinite;
    return (t_size)row;
}

/// Row showing item `item`, -1 when it is not shown.
- (NSInteger)rowForItemIndex:(t_size)item {
    return item < _handles.get_count() ? (NSInteger)item : -1;
}

/// Insertion index for a drop "above" `row` (row == numberOfRows: the end), clamped to `count`.
- (t_size)itemIndexForDropRow:(NSInteger)row count:(t_size)count {
    const t_size item = row >= _table.numberOfRows ? count : [self itemIndexForRow:row];
    return std::min(item == pfc_infinite ? count : item, count);
}

/// The shown playlist's live index (looked up by exact name), pfc_infinite when gone.
- (t_size)livePlaylistIndex {
    if (!_playlistName || g_pageShutDown) return pfc_infinite;
    return SVFindPlaylistExact(SVToStd(_playlistName), _index);
}

/// Item indices for `rows` whose live playlist item is still the handle the row shows
/// (the playlist may have changed since the last reload). Ascending.
- (std::vector<size_t>)liveItemsForRows:(NSIndexSet *)rows playlist:(t_size)idx {
    std::vector<size_t> out;
    auto pm = playlist_manager::get();
    const t_size count = pm->playlist_get_item_count(idx);
    metadb_handle_ptr live;
    for (NSUInteger r = rows.firstIndex; r != NSNotFound; r = [rows indexGreaterThanIndex:r]) {
        const t_size item = [self itemIndexForRow:(NSInteger)r];
        if (item == pfc_infinite || item >= count) continue;
        if (pm->playlist_get_item_handle(live, idx, item) && live == _handles[item]) out.push_back(item);
    }
    return out;
}

/// Selects items [first, first + count) once the observer's reload (queued by the mutation) has run.
- (void)selectItemsAfterReload:(t_size)first count:(t_size)count {
    __weak SVPlaylistPageViewController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        SVPlaylistPageViewController *s = weakSelf;
        if (!s) return;
        NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
        for (t_size i = first; i < first + count; i++) {
            const NSInteger r = [s rowForItemIndex:i];
            if (r >= 0) [rows addIndex:(NSUInteger)r];
        }
        [s->_table selectRowIndexes:rows byExtendingSelection:NO];
        if (rows.count) [s->_table scrollRowToVisible:(NSInteger)rows.firstIndex];
    });
}

#pragma mark Editing

- (void)removeRows:(NSIndexSet *)rows {
    const t_size idx = [self livePlaylistIndex];
    if (idx == pfc_infinite || rows.count == 0) return;
    try {
        auto pm = playlist_manager::get();
        const std::vector<size_t> items = [self liveItemsForRows:rows playlist:idx];
        if (items.empty()) return;
        const t_size count = pm->playlist_get_item_count(idx);
        pfc::bit_array_bittable mask(count);
        for (size_t i : items) mask.set(i, true);
        pm->playlist_undo_backup(idx);
        pm->playlist_remove_items(idx, mask);
        const t_size left = count - items.size();
        if (left > 0) [self selectItemsAfterReload:std::min(items.front(), left - 1) count:1];   // the row that moved up
    } catch (...) {
        console::info("[ShellVanced] remove playlist tracks failed");
    }
}

// Moves this table's dragged items before item `at` in one reorder (one undo step).
- (BOOL)moveDraggedItemsTo:(t_size)at playlist:(t_size)idx {
    if (self.filterActive || _dragItems.empty()) return NO;
    auto pm = playlist_manager::get();
    const t_size count = pm->playlist_get_item_count(idx);
    // The playlist may have been edited elsewhere since the drag began: move only if
    // every dragged item is still where it was.
    metadb_handle_ptr live;
    for (size_t k = 0; k < _dragItems.size(); k++) {
        if (_dragItems[k] >= count || !pm->playlist_get_item_handle(live, idx, _dragItems[k]) || live != _dragHandles[k]) {
            console::info("[ShellVanced] playlist changed during the drag; move cancelled");
            return NO;
        }
    }
    const playlistpage::ReorderPlan plan = playlistpage::planMove(count, _dragItems, at);
    if (plan.order.size() != count) return NO;
    bool identity = true;
    for (t_size i = 0; i < count && identity; i++) identity = plan.order[i] == i;
    if (!identity) {
        pm->playlist_undo_backup(idx);
        if (!pm->playlist_reorder_items(idx, plan.order.data(), count)) return NO;
    }
    [self selectItemsAfterReload:plan.firstMoved count:_dragItems.size()];
    return YES;
}

- (BOOL)insertHandles:(metadb_handle_list_cref)items at:(t_size)at playlist:(t_size)idx {
    if (items.get_count() == 0) return NO;
    auto pm = playlist_manager::get();
    at = std::min(at, pm->playlist_get_item_count(idx));
    pm->playlist_undo_backup(idx);
    const t_size first = pm->playlist_insert_items(idx, at, items, pfc::bit_array_false());
    if (first == pfc_infinite) return NO;
    [self selectItemsAfterReload:first count:items.get_count()];
    return YES;
}

// Rows payload from another source -> handles. Rows of a live playlist are copied as its
// handles (keeps subsongs) when indices and paths still match; otherwise from the paths (subsong 0).
- (metadb_handle_list)handlesFromPayload:(NSDictionary *)rows {
    metadb_handle_list out;
    auto pm = playlist_manager::get();
    NSNumber *src = rows[@"sourcePlaylist"];
    NSArray<NSNumber *> *indices = rows[@"indices"];
    NSArray<NSString *> *paths = rows[@"paths"];
    if (src && src.integerValue >= 0 && (t_size)src.integerValue < pm->get_playlist_count() &&
        indices.count > 0 && paths.count == indices.count) {
        const t_size source = (t_size)src.integerValue;
        const t_size count = pm->playlist_get_item_count(source);
        metadb_handle_ptr h;
        for (NSUInteger k = 0; k < indices.count; k++) {
            const t_size i = (t_size)indices[k].integerValue;
            if (i >= count || !pm->playlist_get_item_handle(h, source, i) ||
                strcmp(h->get_path(), paths[k].UTF8String ?: "") != 0) { out.remove_all(); break; }
            out.add_item(h);
        }
        if (out.get_count() > 0) return out;
    }
    auto db = metadb::get();
    for (NSString *p in paths) {
        if (p.length == 0) continue;
        metadb_handle_ptr h;
        db->handle_create(h, make_playable_location(p.UTF8String, 0));
        if (h.is_valid()) out.add_item(h);
    }
    return out;
}

#pragma mark Undo

- (void)undoOrRedo:(BOOL)redo {
    const t_size idx = [self livePlaylistIndex];
    if (idx == pfc_infinite) { NSBeep(); return; }
    try {
        auto pm = playlist_manager::get();
        const bool ok = redo ? (pm->playlist_is_redo_available(idx) && pm->playlist_redo_restore(idx))
                             : (pm->playlist_is_undo_available(idx) && pm->playlist_undo_restore(idx));
        if (!ok) NSBeep();
    } catch (...) {
        console::info("[ShellVanced] playlist undo failed");
    }
}

// Edit menu (when its items use the standard actions and the table is in the responder chain).
- (void)undo:(id)sender { [self undoOrRedo:NO]; }
- (void)redo:(id)sender { [self undoOrRedo:YES]; }
- (void)delete:(id)sender { [self removeRows:_table.selectedRowIndexes]; }

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    const SEL a = item.action;
    if (a == @selector(undo:) || a == @selector(redo:)) {
        const t_size idx = [self livePlaylistIndex];
        if (idx == pfc_infinite) return NO;
        try {
            auto pm = playlist_manager::get();
            return a == @selector(undo:) ? pm->playlist_is_undo_available(idx) : pm->playlist_is_redo_available(idx);
        } catch (...) { return NO; }
    }
    if (a == @selector(delete:)) return _table.selectedRowIndexes.count > 0 && [self livePlaylistIndex] != pfc_infinite;
    return YES;
}

#pragma mark Drag and drop

// Called for each dragged row in ascending order. The first dragged row also carries the
// rows payload for the whole drag (the selection when the row is in it, else just that row).
- (id<NSPasteboardWriting>)tableView:(NSTableView *)tableView pasteboardWriterForRow:(NSInteger)row {
    const t_size item = [self itemIndexForRow:row];
    if (item == pfc_infinite || g_pageShutDown) return nil;
    SVPlaylistDragWriter *writer = [[SVPlaylistDragWriter alloc] init];
    try {
        pfc::string8 native;
        if (filesystem::g_get_native_path(_handles[item]->get_path(), native) && access(native.c_str(), F_OK) == 0) {
            if (NSString *posix = [NSString stringWithUTF8String:native.c_str()]) writer.fileURL = [NSURL fileURLWithPath:posix];
        }
        NSIndexSet *dragged = [self draggedRowsForRow:row];
        if ((NSInteger)dragged.firstIndex == row) {
            NSMutableArray<NSNumber *> *indices = [NSMutableArray array];
            NSMutableArray<NSString *> *paths = [NSMutableArray array];
            for (NSUInteger r = dragged.firstIndex; r != NSNotFound; r = [dragged indexGreaterThanIndex:r]) {
                const t_size i = [self itemIndexForRow:(NSInteger)r];
                if (i == pfc_infinite) continue;
                [indices addObject:@(i)];
                [paths addObject:SVToNS(_handles[i]->get_path())];
            }
            NSDictionary *payload = @{
                @"sourcePlaylist": @(_index == pfc_infinite ? -1 : (NSInteger)_index),
                @"indices": indices,
                @"paths": paths,
            };
            writer.rowsData = [NSKeyedArchiver archivedDataWithRootObject:payload requiringSecureCoding:YES error:nil];
        }
    } catch (...) {}
    return (writer.fileURL || writer.rowsData) ? writer : nil;
}

// Rows a drag starting at `row` carries: the selection when the row is in it, else just the row.
- (NSIndexSet *)draggedRowsForRow:(NSInteger)row {
    NSIndexSet *sel = _table.selectedRowIndexes;
    return [sel containsIndex:(NSUInteger)row] ? sel : [NSIndexSet indexSetWithIndex:(NSUInteger)row];
}

- (void)tableView:(NSTableView *)tableView draggingSession:(NSDraggingSession *)session
    willBeginAtPoint:(NSPoint)screenPoint forRowIndexes:(NSIndexSet *)rowIndexes {
    _dragItems.clear();
    _dragHandles.remove_all();
    // Same rows as the payload: rows without a file URL return no writer and are missing from
    // rowIndexes, but the first dragged row always has one (it carries the payload).
    NSIndexSet *rows = rowIndexes.count ? [self draggedRowsForRow:(NSInteger)rowIndexes.firstIndex] : rowIndexes;
    for (NSUInteger r = rows.firstIndex; r != NSNotFound; r = [rows indexGreaterThanIndex:r]) {
        const t_size i = [self itemIndexForRow:(NSInteger)r];
        if (i == pfc_infinite) continue;
        _dragItems.push_back(i);
        _dragHandles.add_item(_handles[i]);
    }
}

- (void)tableView:(NSTableView *)tableView draggingSession:(NSDraggingSession *)session
        endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation {
    _dragItems.clear();
    _dragHandles.remove_all();
}

// A drag that started in this table, from this playlist: reorder. Anything else: insert a copy.
- (BOOL)isMoveDrag:(id<NSDraggingInfo>)info payload:(NSDictionary *)rows {
    if (info.draggingSource != _table || _dragItems.empty()) return NO;
    NSNumber *src = rows[@"sourcePlaylist"];
    return src && _index != pfc_infinite && src.integerValue == (NSInteger)_index;
}

- (NSDragOperation)tableView:(NSTableView *)tableView validateDrop:(id<NSDraggingInfo>)info
                 proposedRow:(NSInteger)row proposedDropOperation:(NSTableViewDropOperation)op {
    if (!_playlistName || _index == pfc_infinite || g_pageShutDown) return NSDragOperationNone;
    if (op != NSTableViewDropAbove || row < 0 || row > tableView.numberOfRows)
        [tableView setDropRow:std::clamp<NSInteger>(row, 0, tableView.numberOfRows) dropOperation:NSTableViewDropAbove];
    NSPasteboard *pb = info.draggingPasteboard;
    if (pb.changeCount != _dropChangeCount) {   // validateDrop runs on every mouse move
        _dropChangeCount = pb.changeCount;
        _dropRows = SVPlaylistReadRowsPayload(pb);
        _dropHasFiles = !_dropRows && SVPlaylistReadFileURLs(pb).count > 0;
    }
    if (_dropRows) {
        if ([self isMoveDrag:info payload:_dropRows]) return self.filterActive ? NSDragOperationNone : NSDragOperationMove;
        return [_dropRows[@"paths"] count] > 0 ? NSDragOperationCopy : NSDragOperationNone;
    }
    return _dropHasFiles ? NSDragOperationCopy : NSDragOperationNone;
}

- (BOOL)tableView:(NSTableView *)tableView acceptDrop:(id<NSDraggingInfo>)info
              row:(NSInteger)row dropOperation:(NSTableViewDropOperation)op {
    _dropChangeCount = 0;
    _dropRows = nil;
    const t_size idx = [self livePlaylistIndex];   // renamed / deleted during the drag: re-resolved here
    if (idx == pfc_infinite) return NO;
    NSPasteboard *pb = info.draggingPasteboard;
    try {
        const t_size at = [self itemIndexForDropRow:row count:playlist_manager::get()->playlist_get_item_count(idx)];
        if (NSDictionary *rows = SVPlaylistReadRowsPayload(pb)) {
            if ([self isMoveDrag:info payload:rows]) return [self moveDraggedItemsTo:at playlist:idx];
            return [self insertHandles:[self handlesFromPayload:rows] at:at playlist:idx];
        }
        NSArray<NSURL *> *urls = SVPlaylistReadFileURLs(pb);
        auto notify = fb2k::service_new<SVPlaylistPageDropImport>();
        notify->m_target = SVToStd(_playlistName);
        notify->m_at = at;
        for (NSURL *url in urls)
            if (url.isFileURL && url.path.length) notify->m_paths.add_item(url.path.UTF8String);
        if (notify->m_paths.get_count() == 0) return NO;
        __weak SVPlaylistPageViewController *weakSelf = self;
        NSString *name = _playlistName;
        notify->m_done = ^(t_size first, t_size count) {
            SVPlaylistPageViewController *s = weakSelf;
            if (s && [s->_playlistName isEqualToString:name]) [s selectItemsAfterReload:first count:count];
        };
        notify->start();
        return YES;
    } catch (...) {
        console::info("[ShellVanced] playlist drop failed");
    }
    return NO;
}

#pragma mark Row context menu

// Right-click like Finder: on a selected row, the selection; elsewhere just the clicked row.
- (NSIndexSet *)targetRows {
    const NSInteger clicked = _table.clickedRow;
    if (clicked >= 0 && ![_table.selectedRowIndexes containsIndex:(NSUInteger)clicked])
        return [NSIndexSet indexSetWithIndex:(NSUInteger)clicked];
    return _table.selectedRowIndexes;
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    if (!_playlistName || g_pageShutDown) return;
    NSIndexSet *rows = [self targetRows];
    if (rows.count == 0) return;
    const NSInteger clicked = _table.clickedRow;
    if (clicked >= 0 && ![_table.selectedRowIndexes containsIndex:(NSUInteger)clicked])
        [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)clicked] byExtendingSelection:NO];
    if (!_rowMenu) {
        _rowMenu = [[SVPlaylistRowMenu alloc] init];
        __weak SVPlaylistPageViewController *weakSelf = self;
        _rowMenu.onPlay = ^(NSIndexSet *r) { [weakSelf playFromRow:(NSInteger)r.firstIndex]; };   // same path as double-click
        _rowMenu.onRemove = ^(NSIndexSet *r) { [weakSelf removeRows:r]; };
        _rowMenu.onOpenAlbum = ^(NSDictionary *info) { SVPlaylistPageViewController *s = weakSelf; if (s.onOpenAlbum) s.onOpenAlbum(info); };
        _rowMenu.onOpenArtist = ^(NSString *artist) { SVPlaylistPageViewController *s = weakSelf; if (s.onOpenArtist) s.onOpenArtist(artist); };
        _rowMenu.playlistItems = ^metadb_handle_list {
            SVPlaylistPageViewController *s = weakSelf;
            return s ? s->_handles : metadb_handle_list();
        };
    }
    [_rowMenu fillMenu:menu rows:rows handles:[self handlesAtRows:rows] playlistName:_playlistName
          canOpenAlbum:self.onOpenAlbum != nil canOpenArtist:self.onOpenArtist != nil];
}

#pragma mark Header menu

- (void)moreClicked:(NSButton *)sender {
    if (!_playlistName) return;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.autoenablesItems = NO;
    const BOOL has = _handles.get_count() > 0;
    struct Item { NSString *title; SEL action; BOOL enabled; };
    const Item items[] = {
        {@"Rename…", @selector(menuRename:), YES},
        {@"Delete Playlist…", @selector(menuDelete:), YES},
        {nil, nullptr, NO},
        {@"Play Next", @selector(menuPlayNext:), has},
        {@"Add to Queue", @selector(menuAddToQueue:), has},
    };
    for (const Item &it : items) {
        if (!it.title) { [menu addItem:[NSMenuItem separatorItem]]; continue; }
        NSMenuItem *mi = [menu addItemWithTitle:it.title action:it.action keyEquivalent:@""];
        mi.target = self;
        mi.enabled = it.enabled;
    }
    const CGFloat y = sender.isFlipped ? NSHeight(sender.bounds) + 4 : -4;
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, y) inView:sender];
}

- (void)menuRename:(id)sender { if (_playlistName && self.onRenameRequested) self.onRenameRequested(_playlistName); }
- (void)menuDelete:(id)sender { if (_playlistName && self.onDeleteRequested) self.onDeleteRequested(_playlistName); }
- (void)menuPlayNext:(id)sender { [self queue:_handles next:YES]; }
- (void)menuAddToQueue:(id)sender { [self queue:_handles next:NO]; }
- (void)filterClicked:(id)sender { [self focusFilter]; }

#pragma mark Table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return (NSInteger)_handles.get_count();
}

- (NSTableRowView *)tableView:(NSTableView *)tableView rowViewForRow:(NSInteger)row {
    SVPlaylistRowView *rv = [tableView makeViewWithIdentifier:@"SVPlaylistRow" owner:self];
    if (!rv) {
        rv = [[SVPlaylistRowView alloc] initWithFrame:NSZeroRect];
        rv.identifier = @"SVPlaylistRow";
    }
    return rv;
}

- (void)tableView:(NSTableView *)tableView didAddRowView:(NSTableRowView *)rowView forRow:(NSInteger)row {
    if ([rowView isKindOfClass:[SVPlaylistRowView class]])
        ((SVPlaylistRowView *)rowView).hovered = row == _table.hoveredRow;
}

- (void)hoverMovedFrom:(NSInteger)oldRow to:(NSInteger)newRow {
    for (NSInteger r : {oldRow, newRow}) {
        if (r < 0 || r >= _table.numberOfRows) continue;
        id rv = [_table rowViewAtRow:r makeIfNecessary:NO];
        if ([rv isKindOfClass:[SVPlaylistRowView class]]) ((SVPlaylistRowView *)rv).hovered = r == newRow;
    }
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    if (row < 0 || (NSUInteger)row >= _rows.size()) return nil;
    NSString *ident = column.identifier;
    const SVRowText &text = [self rowTextAt:(NSUInteger)row];

    if ([ident isEqualToString:kColNum]) {
        SVPlaylistIndexCell *cell = [tableView makeViewWithIdentifier:ident owner:self];
        if (!cell) {
            cell = [[SVPlaylistIndexCell alloc] initWithFrame:NSZeroRect];
            cell.identifier = ident;
            cell.playButton.target = self;
            cell.playButton.action = @selector(indexPlayClicked:);
        }
        cell.textField.stringValue = [NSString stringWithFormat:@"%ld", (long)row + 1];
        cell.playing = row == _playingRow;
        cell.rowHovered = row == _table.hoveredRow;
        cell.playButton.accessibilityLabel = [NSString stringWithFormat:@"Play %@", text.title];
        return cell;
    }

    if ([ident isEqualToString:kColTitle]) {
        SVPlaylistTrackCell *cell = [tableView makeViewWithIdentifier:ident owner:self];
        if (!cell) {
            cell = [[SVPlaylistTrackCell alloc] initWithFrame:NSZeroRect];
            cell.identifier = ident;
        }
        cell.textField.stringValue = text.title;
        cell.artistField.stringValue = text.artist;
        cell.playing = row == _playingRow;
        const metadb_handle_ptr handle = _handles[(t_size)row];
        const uintptr_t key = (uintptr_t)handle.get_ptr();
        cell.handleKey = key;
        cell.thumb.image = nil;
        if (g_pageShutDown) return cell;
        __weak SVPlaylistTrackCell *weakCell = cell;
        [[SVCoverMosaic shared] thumbnailForHandle:handle size:kSVPlaylistThumbSize completion:^(NSImage *image) {
            SVPlaylistTrackCell *c = weakCell;
            if (c && c.handleKey == key) c.thumb.image = image;   // the cell may have been reused
        }];
        return cell;
    }

    NSTableCellView *cell = [tableView makeViewWithIdentifier:ident owner:self];
    if (!cell) {
        cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cell.identifier = ident;
        NSTextField *label = [NSTextField labelWithString:@""];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        label.textColor = [NSColor secondaryLabelColor];
        if ([ident isEqualToString:kColTime]) {
            label.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
            label.alignment = NSTextAlignmentRight;
        } else {
            label.font = [NSFont systemFontOfSize:13];
        }
        [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        [cell addSubview:label];
        cell.textField = label;
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:4],
            [label.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-8],
            [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    }
    cell.textField.stringValue = [ident isEqualToString:kColTime] ? text.length : text.album;
    return cell;
}

@end
