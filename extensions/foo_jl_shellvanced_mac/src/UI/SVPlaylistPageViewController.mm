//
//  SVPlaylistPageViewController.mm
//  foo_jl_shellvanced_mac
//

#import "SVPlaylistPageViewController.h"
#include <algorithm>
#include <atomic>
#include <initializer_list>
#include <memory>
#include <unistd.h>
#include <string>
#include <unordered_map>
#include <vector>
#include "../fb2k_sdk.h"
#include "../../../../shared/UpNext.h"   // after the SDK include
#include "../Core/ShellCore.h"
#include "../Core/PlaylistPageCore.h"
#include "../Integration/ShellPlaylists.h"
#include "../Integration/SVRatingCommand.h"
#import "SVCoverMosaic.h"
#import "SVPlaylistPageViews.h"
#import "SVPlaylistPageMenu.h"
#import "SVPlaylistPageEditing.h"

static const CGFloat kCoverSize = 200.0;
static const CGFloat kPad = 24.0;
static const CGFloat kHeaderHeight = kCoverSize + 2 * kPad;
static const CGFloat kRowHeight = 52.0;
static const CGFloat kPlayButtonSize = 48.0;
static const CGFloat kAlbumColumnMinWidth = 600.0;   // table narrower than this: Album column hidden
static const CGFloat kRatingColumnMinWidth = 520.0;  // table narrower than this: Rating column hidden too
static const CGFloat kRatingColumnWidth = 80.0;
static const CGFloat kFilterFieldWidth = 260.0;
static const t_size kRatingSampleSize = 5;           // handles passed to SVRatingAvailable
static const t_size kInlineDurationLimit = 2000;     // above this the total is summed off the main thread

static NSString *const kColNum   = @"num";
static NSString *const kColTitle = @"title";
static NSString *const kColAlbum = @"album";
static NSString *const kColTime  = @"time";
static NSString *const kColRating = @"rating";

static NSString *const kEmptyText = @"This playlist is empty — drag tracks here or use Add to playlist";
static NSString *const kNoMatchesText = @"No matches";

// One compiled script per row: title, artist, album, rating, album artist (fields separated by \x01).
static const char *const kRowScript = "%title%$char(1)[%artist%]$char(1)[%album%]$char(1)[%rating%]$char(1)[%album artist%]";
static const size_t kRowFields = 5;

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
    NSInteger rating = 0;    // 0-5 from %rating%
    NSString *albumKey = nil;   // "album artist|album" (thumbnail cache key), nil when the album is empty
};

// Formats one row's fields with kRowScript: title (filename when empty), artist, album, rating, album artist.
// Safe off the main thread.
static void SVFormatRowParts(const metadb_handle_ptr &h, const titleformat_object::ptr &script, std::string parts[kRowFields]) {
    try {
        if (script.is_valid()) {
            pfc::string8 out;
            h->format_title(nullptr, out, script, nullptr);
            size_t field = 0;
            for (const char *p = out.c_str(); *p; p++) {
                if (*p == '\x01') { if (++field >= kRowFields) break; }
                else parts[field].push_back(*p);
            }
        }
    } catch (...) {}
    if (parts[0].empty()) {
        try { parts[0] = pfc::string_filename_ext(h->get_path()).c_str(); } catch (...) {}
    }
}

static NSInteger SVParseRating(const std::string &s) {
    return playlistpage::parseRating(s);
}

// Filter folding: case + diacritics insensitive, UTF-8 (haystacks and needle alike).
static std::string SVFold(NSString *s) {
    if (s.length == 0) return {};
    NSString *f = [s stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch locale:nil];
    const char *u = f.UTF8String;
    return u ? std::string(u) : std::string();
}

@interface SVPlaylistPageViewController () <NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSMenuItemValidation, NSSearchFieldDelegate>
- (void)sv_itemsChangedInPlaylist:(t_size)playlist structural:(BOOL)structural;
- (void)sv_playlistsChanged;
- (void)sv_playlistRenamed:(t_size)index to:(NSString *)name;
- (void)sv_playingTrackChanged:(metadb_handle_ptr)track;
- (void)sv_dropObservers;
@end

namespace {

std::atomic<bool> g_pageShutDown{false};   // also read from background loops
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
        [[SVCoverMosaic shared] shutdown];   // queued art loads and the mosaic playlist callback
    }
};
FB2K_SERVICE_FACTORY(sv_playlist_page_initquit);

} // namespace

bool SVPlaylistPageIsShutDown() { return g_pageShutDown; }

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

    // Table (_table, _playlistName, _index, _handles and the drag state: SVPlaylistPageEditing.h)
    NSScrollView *_scroll;
    NSTableColumn *_albumColumn;
    NSTableColumn *_ratingColumn;        // added before ⏱ once SVRatingAvailable says YES
    BOOL _ratingColumnAdded;
    NSTextField *_emptyLabel;

    // Filter
    NSSearchField *_filterField;         // hidden until 🔍 / ⌘F
    NSLayoutConstraint *_scrollTopToHeader, *_scrollTopToFilter;
    NSString *_lastFilterText;
    std::vector<t_size> _visibleItems;   // row -> item (ascending) while _mapped
    BOOL _mapped;                        // NO: rows == items (no filter, or haystacks still building)
    std::vector<std::string> _haystacks; // folded "title artist album" per item; dropped on every reload
    BOOL _haystacksReady, _haystackBuilding;
    NSUInteger _haystackToken;
    std::shared_ptr<std::atomic<bool>> _haystackCancel;   // set when the running background build is superseded

    // Data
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

    SVPlaylistRowMenu *_rowMenu;         // builds the row context menu and runs its items
    NSInteger _selectionSyncSuppressed;  // > 0 while the page reloads / restores its own selection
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

#pragma mark Filter

- (void)focusFilter {
    [self view];
    if (!_playlistName || (_handles.get_count() == 0 && _filterField.hidden)) return;
    if (_filterField.hidden) [self setFilterVisible:YES];
    [self.view.window makeFirstResponder:_filterField];
    [_filterField selectText:nil];
}

- (void)setFilterVisible:(BOOL)visible {
    _filterField.hidden = !visible;
    if (visible) { _scrollTopToHeader.active = NO; _scrollTopToFilter.active = YES; }
    else { _scrollTopToFilter.active = NO; _scrollTopToHeader.active = YES; }
}

/// Esc: clears and hides the field, shows every row again, focus back to the table.
- (void)hideFilter {
    if (_filterField.hidden) return;
    _filterField.stringValue = @"";
    _lastFilterText = nil;
    [self setFilterVisible:NO];
    [self applyFilter];
    [self.view.window makeFirstResponder:_table];
    if (_table.selectedRow >= 0) [_table scrollRowToVisible:_table.selectedRow];
}

- (BOOL)filterHasFocus {
    id fr = self.view.window.firstResponder;
    return fr == _filterField || ([fr isKindOfClass:[NSText class]] && ((NSText *)fr).delegate == (id)_filterField);
}

/// Another playlist / cleared page: the filter does not carry over.
- (void)resetFilter {
    _filterField.stringValue = @"";
    _lastFilterText = nil;
    if (!_filterField.hidden) {
        if ([self filterHasFocus]) [self.view.window makeFirstResponder:_table];
        [self setFilterVisible:NO];
    }
    [self dropHaystacks];
    _mapped = NO;
    _visibleItems.clear();
}

- (void)filterFieldChanged:(id)sender {
    NSString *text = _filterField.stringValue ?: @"";
    if ([text isEqualToString:_lastFilterText ?: @""]) return;
    _lastFilterText = [text copy];
    [self applyFilter];
    if (_table.numberOfRows > 0) [_table scrollRowToVisible:0];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)selector {
    if (control != _filterField) return NO;
    if (selector == @selector(cancelOperation:)) { [self hideFilter]; return YES; }
    if (selector == @selector(moveDown:)) {
        if (_table.numberOfRows == 0) return YES;
        [self.view.window makeFirstResponder:_table];
        [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        [_table scrollRowToVisible:0];
        return YES;
    }
    return NO;
}

- (void)dropHaystacks {
    if (_haystackCancel) { _haystackCancel->store(true); _haystackCancel.reset(); }
    ++_haystackToken;
    _haystacks.clear();
    _haystacksReady = NO;
    _haystackBuilding = NO;
}

- (BOOL)ensureRowScript {
    if (_rowScript.is_valid()) return YES;
    try { titleformat_compiler::get()->compile_safe_ex(_rowScript, kRowScript); } catch (...) {}
    return _rowScript.is_valid();
}

/// Builds the folded haystacks: inline for small playlists, otherwise on a background
/// queue (stale results dropped by token). Rows stay as they are until it lands.
- (void)ensureHaystacks {
    if (_haystacksReady || _haystackBuilding || g_pageShutDown) return;
    const t_size n = _handles.get_count();
    if (n <= kInlineDurationLimit) {
        std::vector<std::string> hs;
        hs.reserve(n);
        for (t_size i = 0; i < n; i++) {
            const SVRowText &t = [self rowTextAt:i];
            hs.push_back(SVFold([NSString stringWithFormat:@"%@ %@ %@", t.title, t.artist, t.album]));
        }
        _haystacks.swap(hs);
        _haystacksReady = YES;
        return;
    }
    if (![self ensureRowScript]) return;
    _haystackBuilding = YES;
    const NSUInteger token = ++_haystackToken;
    metadb_handle_list items = _handles;
    titleformat_object::ptr script = _rowScript;
    auto cancel = std::make_shared<std::atomic<bool>>(false);
    _haystackCancel = cancel;
    __weak SVPlaylistPageViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        auto hs = std::make_shared<std::vector<std::string>>();
        hs->reserve(items.get_count());
        for (t_size i = 0; i < items.get_count(); i++) {
            if (cancel->load() || SVPlaylistPageIsShutDown()) return;
            @autoreleasepool {
                std::string parts[kRowFields];
                SVFormatRowParts(items[i], script, parts);
                hs->push_back(SVFold(SVToNS(parts[0] + " " + parts[1] + " " + parts[2])));
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            SVPlaylistPageViewController *s = weakSelf;
            if (!s || token != s->_haystackToken || hs->size() != s->_handles.get_count()) return;
            const BOOL wasMapped = s->_mapped;
            s->_haystacks.swap(*hs);
            s->_haystacksReady = YES;
            s->_haystackBuilding = NO;
            s->_haystackCancel.reset();
            [s applyFilter];
            // First result for this filter: start at the top (not after Esc cleared it meanwhile).
            if (!wasMapped && s->_mapped && s->_table.numberOfRows > 0) [s->_table scrollRowToVisible:0];
        });
    });
}

- (void)updateMapping { [self updateMappingWithPrevious:nullptr]; }

/// Recomputes the row -> item mapping for the current snapshot and filter text.
/// `previous` (visible handle -> count, taken before a re-snapshot) carries the old result
/// over by handle while the haystacks rebuild in the background.
- (void)updateMappingWithPrevious:(std::unordered_map<uintptr_t, int> *)previous {
    if (!self.filterActive) { _mapped = NO; _visibleItems.clear(); return; }
    [self ensureHaystacks];
    if (_haystacksReady && _haystacks.size() == _handles.get_count()) {
        _visibleItems = playlistpage::filterRows(_haystacks, SVFold(_filterField.stringValue));
        _mapped = YES;
    } else if (_mapped && previous) {
        // Rebuilding after a reload: the previously visible handles (duplicates matched in order).
        _visibleItems.clear();
        for (t_size i = 0; i < _ptrs.size(); i++) {
            auto it = previous->find(_ptrs[i]);
            if (it != previous->end() && it->second > 0) { _visibleItems.push_back(i); it->second--; }
        }
    }
    // else: same snapshot (typing while a rebuild runs): the current mapping stays valid.
}

/// Tracks the header buttons act on: the visible rows while filtered, else the whole playlist.
- (metadb_handle_list)headerHandles {
    if (!_mapped) return _handles;
    metadb_handle_list out;
    for (t_size item : _visibleItems)
        if (item < _handles.get_count()) out.add_item(_handles[item]);
    return out;
}

- (BOOL)hasVisibleRows { return _mapped ? !_visibleItems.empty() : _handles.get_count() > 0; }

/// Re-applies the filter to the table; the selection follows the items.
- (void)applyFilter {
    _selectionSyncSuppressed++;
    std::vector<t_size> selItems;
    NSIndexSet *sel = _table.selectedRowIndexes;
    for (NSUInteger r = sel.firstIndex; r != NSNotFound; r = [sel indexGreaterThanIndex:r]) {
        const t_size item = [self itemIndexForRow:(NSInteger)r];
        if (item != pfc_infinite) selItems.push_back(item);
    }
    [self updateMapping];
    _playingRow = [self computePlayingRow];
    [_table reloadData];
    NSMutableIndexSet *newSel = [NSMutableIndexSet indexSet];
    for (t_size item : selItems) {
        const NSInteger r = [self rowForItemIndex:item];
        if (r >= 0) [newSel addIndex:(NSUInteger)r];
    }
    if (![newSel isEqualToIndexSet:_table.selectedRowIndexes])
        [_table selectRowIndexes:newSel byExtendingSelection:NO];
    [self updateEmptyState];
    [self updateEnabledState];
    [_table updateHoverFromMouse];
    _selectionSyncSuppressed--;
}

#pragma mark Rating

/// Adds the Rating column (before ⏱) once a rating command exists for this playlist's tracks.
- (void)updateRatingColumn {
    if (_ratingColumnAdded || g_pageShutDown) return;
    const t_size n = std::min(_handles.get_count(), kRatingSampleSize);
    if (n == 0) return;
    metadb_handle_list sample;
    for (t_size i = 0; i < n; i++) sample.add_item(_handles[i]);
    BOOL available = NO;
    try { available = SVRatingAvailable(sample); } catch (...) {}
    if (!available) return;
    [_table addTableColumn:_ratingColumn];
    const NSInteger timeCol = [_table columnWithIdentifier:kColTime];
    if (timeCol >= 0) [_table moveColumn:_table.numberOfColumns - 1 toColumn:timeCol];
    _ratingColumnAdded = YES;
    _ratingColumn.hidden = NSWidth(_scroll.frame) < kRatingColumnMinWidth;
    [_table sizeToFit];
}

- (void)ratingCell:(SVPlaylistRatingCell *)cell clickedStar:(NSInteger)star {
    if (g_pageShutDown) return;
    const t_size item = [self itemIndexForRow:[_table rowForView:cell]];
    if (item == pfc_infinite) return;
    const NSInteger current = [self rowTextAt:item].rating;
    metadb_handle_list items;
    items.add_item(_handles[item]);
    const NSInteger rating = star == current ? 0 : star;
    BOOL ok = NO;
    try { ok = SVSetRating(items, rating); } catch (...) {}
    if (!ok) { NSBeep(); return; }
    _rows[item].rating = rating;   // optimistic; the modify callback re-formats the row when it fires
    cell.rating = rating;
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
    root.state = NSVisualEffectStateActive;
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
    // Rating: created now, inserted before ⏱ by -updateRatingColumn when rating commands exist.
    _ratingColumn = [[NSTableColumn alloc] initWithIdentifier:kColRating];
    _ratingColumn.minWidth = _ratingColumn.maxWidth = _ratingColumn.width = kRatingColumnWidth;
    _ratingColumn.resizingMask = NSTableColumnNoResizing;
    _ratingColumn.title = @"Rating";
    _ratingColumn.headerCell.attributedStringValue = [[NSAttributedString alloc] initWithString:@"Rating" attributes:headerAttrs];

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
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mosaicDidChange:)
                                                 name:SVPlaylistMosaicDidChangeNotification object:nil];

    // Editing: drag reorder / drop in / drag out, row context menu.
    [_table registerForDraggedTypes:@[SVPlaylistRowsPasteboardType, NSPasteboardTypeFileURL]];
    [_table setDraggingSourceOperationMask:NSDragOperationMove | NSDragOperationCopy forLocal:YES];
    [_table setDraggingSourceOperationMask:NSDragOperationCopy forLocal:NO];
    _table.draggingDestinationFeedbackStyle = NSTableViewDraggingDestinationFeedbackStyleRegular;
    NSMenu *rowMenu = [[NSMenu alloc] initWithTitle:@""];
    rowMenu.delegate = self;
    rowMenu.autoenablesItems = NO;
    _table.menu = rowMenu;

    _filterField = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    _filterField.translatesAutoresizingMaskIntoConstraints = NO;
    _filterField.placeholderString = @"Filter tracks";
    _filterField.sendsSearchStringImmediately = YES;   // live: action on every edit and on the clear button
    _filterField.sendsWholeSearchString = NO;
    _filterField.target = self;
    _filterField.action = @selector(filterFieldChanged:);
    _filterField.delegate = self;
    _filterField.hidden = YES;
    _filterField.accessibilityLabel = @"Filter tracks";
    [root addSubview:_filterField];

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

        [_filterField.topAnchor constraintEqualToAnchor:header.bottomAnchor],
        [_filterField.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-kPad],
        [_filterField.widthAnchor constraintEqualToConstant:kFilterFieldWidth],
        [_scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:kPad - 8],
        [_scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-(kPad - 8)],
        [_scroll.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],

        [_emptyLabel.centerXAnchor constraintEqualToAnchor:_scroll.centerXAnchor],
        [_emptyLabel.centerYAnchor constraintEqualToAnchor:_scroll.centerYAnchor],
        [_emptyLabel.widthAnchor constraintLessThanOrEqualToAnchor:_scroll.widthAnchor constant:-2 * kPad],
    ]];
    _scrollTopToHeader = [_scroll.topAnchor constraintEqualToAnchor:header.bottomAnchor];
    _scrollTopToFilter = [_scroll.topAnchor constraintEqualToAnchor:_filterField.bottomAnchor constant:8];
    _scrollTopToHeader.active = YES;
    [self updateEnabledState];
}

- (void)viewDidLayout {
    [super viewDidLayout];
    const CGFloat w = NSWidth(_scroll.frame);
    BOOL changed = NO;
    const BOOL hideAlbum = w < kAlbumColumnMinWidth;
    if (_albumColumn.hidden != hideAlbum) { _albumColumn.hidden = hideAlbum; changed = YES; }
    const BOOL hideRating = w < kRatingColumnMinWidth;
    if (_ratingColumnAdded && _ratingColumn.hidden != hideRating) { _ratingColumn.hidden = hideRating; changed = YES; }
    if (changed) [_table sizeToFit];
}

- (void)scrolled:(NSNotification *)note { [_table updateHoverFromMouse]; }

// Any edit of the shown playlist (here or elsewhere) refreshes the header mosaic (debounced).
- (void)mosaicDidChange:(NSNotification *)note {
    NSString *name = note.userInfo[@"name"];
    if (_playlistName && [name isKindOfClass:[NSString class]] && [name isEqualToString:_playlistName])
        [self scheduleMosaicLoad];
}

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
        [self updateRatingColumn];
        return;
    }
    [self ensureObservers];
    [self resetPendingUpdates];   // a queued "removed"/reload belongs to the previous playlist
    ++_showToken;                 // a drag begun on the previous playlist is no longer a reorder
    _playlistName = [name copy];
    _index = SVFindPlaylistExact(SVToStd(name));
    _titleLabel.stringValue = name;
    _cover.image = nil;
    _totalKnown = NO;
    [self resetFilter];
    [self reloadRowsKeepingSelection:NO];
    _selectionSyncSuppressed++;
    [_table deselectAll:nil];
    _selectionSyncSuppressed--;
    if (_table.numberOfRows > 0) [_table scrollRowToVisible:0];
    [self updateRatingColumn];
    [self loadMosaic];
}

- (void)resetPendingUpdates {
    _pendingRemoved = _pendingStructural = _pendingData = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(loadMosaic) object:nil];
}

- (void)clearPage {
    [self resetPendingUpdates];
    ++_showToken;
    ++_durationToken;
    ++_mosaicToken;
    _playlistName = nil;
    _index = pfc_infinite;
    _handles.remove_all();
    _ptrs.clear();
    _rows.clear();
    [self resetFilter];
    _playingRow = -1;
    _totalKnown = NO;
    _titleLabel.stringValue = @"";
    _metaLabel.stringValue = @"";
    _cover.image = nil;
    _selectionSyncSuppressed++;
    [_table reloadData];
    _selectionSyncSuppressed--;
    [self updateEmptyState];
    [self updateEnabledState];
}

// Re-snapshots the playlist. Scroll position is kept by reloadData; selection is
// carried over by handle (duplicates matched in order) when `keep` is set.
- (void)reloadRowsKeepingSelection:(BOOL)keep {
    _selectionSyncSuppressed++;
    std::unordered_map<uintptr_t, int> selected;
    if (keep) {
        NSIndexSet *sel = _table.selectedRowIndexes;
        for (NSUInteger i = sel.firstIndex; i != NSNotFound; i = [sel indexGreaterThanIndex:i]) {
            const t_size item = [self itemIndexForRow:(NSInteger)i];
            if (item < _ptrs.size()) selected[_ptrs[item]]++;
        }
    }
    std::unordered_map<uintptr_t, int> visible;   // while filtered: carried over by handle if haystacks rebuild
    if (_mapped)
        for (t_size item : _visibleItems)
            if (item < _ptrs.size()) visible[_ptrs[item]]++;

    _handles.remove_all();
    if (_index != pfc_infinite) {
        try { playlist_manager::get()->playlist_get_all_items(_index, _handles); } catch (...) { _handles.remove_all(); }
    }
    const t_size n = _handles.get_count();
    _ptrs.resize(n);
    for (t_size i = 0; i < n; i++) _ptrs[i] = (uintptr_t)_handles[i].get_ptr();
    _rows.clear();
    _rows.resize(n);
    [self dropHaystacks];
    [self updateMappingWithPrevious:&visible];   // keeps the filter text; rows -> items for the new snapshot
    _playingRow = [self computePlayingRow];

    [self recomputeTotal];
    [_table reloadData];

    if (keep) {
        NSMutableIndexSet *newSel = [NSMutableIndexSet indexSet];
        if (!selected.empty()) {
            for (t_size i = 0; i < n; i++) {
                auto it = selected.find(_ptrs[i]);
                if (it != selected.end() && it->second > 0) {
                    it->second--;
                    const NSInteger r = [self rowForItemIndex:i];
                    if (r >= 0) [newSel addIndex:(NSUInteger)r];
                }
            }
        }
        if (![newSel isEqualToIndexSet:_table.selectedRowIndexes])
            [_table selectRowIndexes:newSel byExtendingSelection:NO];
    }
    [self updateEmptyState];
    [self updateEnabledState];
    [_table updateHoverFromMouse];
    _selectionSyncSuppressed--;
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
    const BOOL shown = _playlistName && _index != pfc_infinite;
    if (shown && _handles.get_count() == 0) {
        _emptyLabel.stringValue = kEmptyText;
        _emptyLabel.hidden = NO;
    } else if (shown && _mapped && _visibleItems.empty()) {
        _emptyLabel.stringValue = kNoMatchesText;
        _emptyLabel.hidden = NO;
    } else {
        _emptyLabel.hidden = YES;
    }
}

- (void)updateEnabledState {
    const BOOL has = _handles.get_count() > 0;
    const BOOL visible = [self hasVisibleRows];   // "No matches": nothing to play
    _playButton.enabled = visible;
    _shuffleButton.enabled = visible;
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
    std::string parts[kRowFields];
    if (g_pageShutDown) {   // never touch foobar after on_quit
        r.title = r.artist = r.album = r.length = @"";
        return r;
    }
    [self ensureRowScript];
    SVFormatRowParts(_handles[i], _rowScript, parts);
    try { r.length = SVToNS(shellcore::formatTrackLength(_handles[i]->get_length())); } catch (...) {}
    r.title = SVToNS(parts[0]) ?: @"";
    r.artist = SVToNS(parts[1]) ?: @"";
    r.album = SVToNS(parts[2]) ?: @"";
    r.rating = SVParseRating(parts[3]);
    if (!parts[2].empty()) r.albumKey = SVToNS(parts[4] + "|" + parts[2]);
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
    // The "playing from" label follows the rename (the shell does the same a runloop turn later).
    try {
        if (std::string(upnext::fb::getSourceLabel().c_str()) == SVToStd(old))
            upnext::fb::setSourceLabel(SVToStd(name).c_str());
    } catch (...) {}
    [self refreshPlayingRow];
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
    if (!_ratingColumnAdded) [self updateRatingColumn];   // e.g. tracks added to an empty playlist
}

- (void)sv_playingTrackChanged:(metadb_handle_ptr)track {
    _playingHandle = track;
    [self refreshPlayingRow];
}

- (NSInteger)computePlayingRow {
    if (_playingHandle.is_empty() || !_playlistName || _ptrs.empty()) return -1;
    bool matches = false;
    try { matches = std::string(upnext::fb::getSourceLabel().c_str()) == SVToStd(_playlistName); } catch (...) {}
    const long item = playlistpage::playingRow(_ptrs, (uintptr_t)_playingHandle.get_ptr(), matches);
    return item < 0 ? -1 : [self rowForItemIndex:(t_size)item];   // -1 when the filter hides it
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
    for (NSString *ident in @[kColNum, kColTitle, kColRating]) {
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
    t_size item = [self itemIndexForRow:row];
    [self playItem:item == pfc_infinite ? 0 : item];
}

- (void)playItem:(t_size)item {
    const t_size idx = [self livePlaylistIndex];
    if (idx == pfc_infinite) return;
    try {
        upnext::fb::playPlaylistIntoNowPlaying(idx, item, SVPreserveQueueSetting());
    } catch (...) {
        console::info("[ShellVanced] play playlist failed");
    }
}

// Filtered: the visible tracks into Now Playing from the first. Otherwise the whole playlist.
- (void)playClicked:(id)sender {
    if (!_mapped) { [self playFromRow:0]; return; }
    metadb_handle_list visible = [self headerHandles];
    if (visible.get_count() == 0) { NSBeep(); return; }
    const std::string label = SVToStd(_playlistName);
    try {
        upnext::fb::playNow(visible, 0, label.c_str(), SVPreserveQueueSetting());
    } catch (...) {
        console::info("[ShellVanced] play filtered tracks failed");
    }
}

// Same as the album page: a shuffled copy into Now Playing; foobar's playback order is untouched.
// Filtered: a shuffled copy of the visible tracks.
- (void)shuffleClicked:(id)sender {
    metadb_handle_list source = [self headerHandles];
    const t_size n = source.get_count();
    if (n == 0) { if (_mapped) NSBeep(); return; }
    std::vector<t_size> order(n);
    for (t_size i = 0; i < n; i++) order[i] = i;
    for (t_size i = n; i > 1; i--) std::swap(order[i - 1], order[arc4random_uniform((uint32_t)i)]);
    metadb_handle_list shuffled;
    for (t_size idx : order) shuffled.add_item(source[idx]);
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
    if (c == 0x1b && !_filterField.hidden) { [self hideFilter]; return YES; }
    if (c == NSDeleteCharacter || c == NSBackspaceCharacter || c == NSDeleteFunctionKey) {
        if (_table.selectedRowIndexes.count == 0) return NO;
        [self removePicks:[self picksForRows:_table.selectedRowIndexes]];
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

// Rows == playlist item indices unless the filter maps rows to items (_visibleItems, ascending).
- (BOOL)filterActive { return _filterField && !_filterField.hidden && _filterField.stringValue.length > 0; }

/// Playlist item index shown at `row` (snapshot index into _handles), pfc_infinite when out of range.
- (t_size)itemIndexForRow:(NSInteger)row {
    if (row < 0) return pfc_infinite;
    if (_mapped) {
        if ((size_t)row >= _visibleItems.size()) return pfc_infinite;
        const t_size item = _visibleItems[(size_t)row];
        return item < _handles.get_count() ? item : pfc_infinite;
    }
    if ((t_size)row >= _handles.get_count()) return pfc_infinite;
    return (t_size)row;
}

/// Row showing item `item`, -1 when it is not shown.
- (NSInteger)rowForItemIndex:(t_size)item {
    if (item >= _handles.get_count()) return -1;
    if (!_mapped) return (NSInteger)item;
    auto it = std::lower_bound(_visibleItems.begin(), _visibleItems.end(), item);
    return (it != _visibleItems.end() && *it == item) ? (NSInteger)(it - _visibleItems.begin()) : -1;
}

#pragma mark Row context menu

// Right-click like Finder: on a selected row, the selection; elsewhere just the clicked row.
// Empty space (no clicked row): no menu.
- (NSIndexSet *)targetRows {
    const NSInteger clicked = _table.clickedRow;
    if (clicked < 0) return [NSIndexSet indexSet];
    if (![_table.selectedRowIndexes containsIndex:(NSUInteger)clicked])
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
        _rowMenu.onPlay = ^(const SVPlaylistPicks &picks) { [weakSelf playPicks:picks]; };
        _rowMenu.onRemove = ^(const SVPlaylistPicks &picks) { [weakSelf removePicks:picks]; };
        _rowMenu.onOpenAlbum = ^(NSDictionary *info) { SVPlaylistPageViewController *s = weakSelf; if (s.onOpenAlbum) s.onOpenAlbum(info); };
        _rowMenu.onOpenArtist = ^(NSString *artist) { SVPlaylistPageViewController *s = weakSelf; if (s.onOpenArtist) s.onOpenArtist(artist); };
        _rowMenu.playlistItems = ^metadb_handle_list {
            SVPlaylistPageViewController *s = weakSelf;
            return s ? s->_handles : metadb_handle_list();
        };
    }
    [_rowMenu fillMenu:menu picks:[self picksForRows:rows] playlistName:_playlistName
          canOpenAlbum:self.onOpenAlbum != nil canOpenArtist:self.onOpenArtist != nil];
}

#pragma mark Header menu

- (void)moreClicked:(NSButton *)sender {
    if (!_playlistName) return;
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.autoenablesItems = NO;
    const BOOL has = [self hasVisibleRows];   // Play Next / Add to Queue follow the filter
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
- (void)menuPlayNext:(id)sender { [self queue:[self headerHandles] next:YES]; }
- (void)menuAddToQueue:(id)sender { [self queue:[self headerHandles] next:NO]; }
- (void)filterClicked:(id)sender { [self focusFilter]; }

#pragma mark Table

// The user's selection on the page becomes foobar2000's selection (and focus) of the playlist,
// when it is the active one. Only items still holding the snapshot's handle are selected.
- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (_selectionSyncSuppressed > 0 || g_pageShutDown || !_playlistName) return;
    const t_size idx = [self livePlaylistIndex];
    if (idx == pfc_infinite) return;
    try {
        auto pm = playlist_manager::get();
        if (pm->get_active_playlist() != idx) return;
        const t_size count = pm->playlist_get_item_count(idx);
        pfc::bit_array_bittable mask(count);
        metadb_handle_ptr live;
        auto liveItem = [&](NSInteger row) -> t_size {
            const t_size item = [self itemIndexForRow:row];
            if (item == pfc_infinite || item >= count) return pfc_infinite;
            return pm->playlist_get_item_handle(live, idx, item) && live == _handles[item] ? item : pfc_infinite;
        };
        NSIndexSet *sel = _table.selectedRowIndexes;
        for (NSUInteger r = sel.firstIndex; r != NSNotFound; r = [sel indexGreaterThanIndex:r]) {
            const t_size item = liveItem((NSInteger)r);
            if (item != pfc_infinite) mask.set(item, true);
        }
        pm->playlist_set_selection(idx, pfc::bit_array_true(), mask);
        const NSInteger clicked = _table.clickedRow;
        const NSInteger focusRow = (clicked >= 0 && [sel containsIndex:(NSUInteger)clicked]) ? clicked : _table.selectedRow;
        const t_size focus = focusRow >= 0 ? liveItem(focusRow) : pfc_infinite;
        if (focus != pfc_infinite) pm->playlist_set_focus_item(idx, focus);
    } catch (...) {
        console::info("[ShellVanced] mirroring the playlist page selection failed");
    }
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return _mapped ? (NSInteger)_visibleItems.size() : (NSInteger)_handles.get_count();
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

// A row scrolled away: its pending thumbnail is no longer wanted.
- (void)tableView:(NSTableView *)tableView didRemoveRowView:(NSTableRowView *)rowView forRow:(NSInteger)row {
    const NSInteger col = [tableView columnWithIdentifier:kColTitle];
    if (col < 0 || col >= rowView.numberOfColumns) return;
    id cell = [rowView viewAtColumn:col];
    if (![cell isKindOfClass:[SVPlaylistTrackCell class]]) return;
    [[SVCoverMosaic shared] cancelThumbnailRequest:((SVPlaylistTrackCell *)cell).thumbToken];
    ((SVPlaylistTrackCell *)cell).thumbToken = 0;
}

- (void)hoverMovedFrom:(NSInteger)oldRow to:(NSInteger)newRow {
    for (NSInteger r : {oldRow, newRow}) {
        if (r < 0 || r >= _table.numberOfRows) continue;
        id rv = [_table rowViewAtRow:r makeIfNecessary:NO];
        if ([rv isKindOfClass:[SVPlaylistRowView class]]) ((SVPlaylistRowView *)rv).hovered = r == newRow;
    }
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    const t_size item = [self itemIndexForRow:row];
    if (item == pfc_infinite || item >= _rows.size()) return nil;
    NSString *ident = column.identifier;
    const SVRowText &text = [self rowTextAt:item];

    if ([ident isEqualToString:kColNum]) {
        SVPlaylistIndexCell *cell = [tableView makeViewWithIdentifier:ident owner:self];
        if (!cell) {
            cell = [[SVPlaylistIndexCell alloc] initWithFrame:NSZeroRect];
            cell.identifier = ident;
            cell.playButton.target = self;
            cell.playButton.action = @selector(indexPlayClicked:);
        }
        cell.textField.stringValue = [NSString stringWithFormat:@"%lu", (unsigned long)item + 1];   // playlist position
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
        const metadb_handle_ptr handle = _handles[item];
        const uintptr_t key = (uintptr_t)handle.get_ptr();
        cell.handleKey = key;
        cell.thumb.image = nil;
        [[SVCoverMosaic shared] cancelThumbnailRequest:cell.thumbToken];   // reused: the old row's art is not wanted
        cell.thumbToken = 0;
        if (g_pageShutDown) return cell;
        __weak SVPlaylistTrackCell *weakCell = cell;
        cell.thumbToken = [[SVCoverMosaic shared] thumbnailForHandle:handle albumKey:text.albumKey size:kSVPlaylistThumbSize
                                                          completion:^(NSImage *image) {
            SVPlaylistTrackCell *c = weakCell;
            if (c && c.handleKey == key) c.thumb.image = image;   // the cell may have been reused
        }];
        return cell;
    }

    if ([ident isEqualToString:kColRating]) {
        SVPlaylistRatingCell *cell = [tableView makeViewWithIdentifier:ident owner:self];
        if (!cell) {
            cell = [[SVPlaylistRatingCell alloc] initWithFrame:NSZeroRect];
            cell.identifier = ident;
            __weak SVPlaylistPageViewController *weakSelf = self;
            cell.onClick = ^(SVPlaylistRatingCell *c, NSInteger star) { [weakSelf ratingCell:c clickedStar:star]; };
        }
        cell.rating = text.rating;
        cell.playing = row == _playingRow;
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
