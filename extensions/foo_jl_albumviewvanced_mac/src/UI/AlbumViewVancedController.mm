#import "AlbumViewVancedController.h"
#import "AlbumGridView.h"
#import "../Core/AlbumDataSource.h"
#import "../Core/AlbumItem.h"
#import "../Core/RemoteAlbums.h"
#import "../fb2k_sdk.h"
#import "../../../../shared/PreferencesCommon.h"
#import "../../../../shared/UIStyles.h"
#import "../../../../shared/UpNext.h"   // must come after fb2k_sdk.h
#import "../../../../shared/ArtistNames.h"
#import "../../../../shared/jl_remote_albums_api.h"
#include <algorithm>
#include <string>
#include <vector>

/// Container that lets the controller handle Cmd+F / Cmd+L while its window is key.
@interface AVVContainerView : NSVisualEffectView
@property (nonatomic, copy, nullable) BOOL (^keyEquivalentHandler)(NSEvent *event);
@end

@implementation AVVContainerView
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (self.window.isKeyWindow && self.keyEquivalentHandler && self.keyEquivalentHandler(event)) {
        return YES;
    }
    return [super performKeyEquivalent:event];
}
@end

static std::string avvUTF8(NSString *s) {
    return s ? std::string(s.UTF8String ?: "") : std::string();
}

/// True if any collaboration part of `name` has the same folded key as `key`.
static BOOL artistNameMatchesKey(NSString *name, const std::string &key) {
    if (name.length == 0 || key.empty()) return NO;
    for (const std::string &part : artistnames::splitArtists(avvUTF8(name))) {
        if (artistnames::artistKey(part) == key) return YES;
    }
    return NO;
}

/// What an instance shows: the library, the Bandcamp purchases or the Bandcamp wishlist.
typedef NS_ENUM(NSInteger, AVVSource) {
    AVVSourceLibrary,
    AVVSourcePurchases,
    AVVSourceWishlist,
};

static NSString *serviceStatusText(AVVSource source) {
    fb2k::stringRef text;
    if (source == AVVSourceWishlist) {
        auto service = jl_remote_wishlist_get();
        if (service.is_empty()) return @"";
        text = service->status_text();
    } else {
        auto service = jl_remote_albums_get();
        if (service.is_empty()) return @"";
        text = service->status_text();
    }
    if (text.is_empty()) return @"";
    return [NSString stringWithUTF8String:text->c_str()] ?: @"";
}

static const CGFloat kEmptyLabelMargin  = 24.0;
static const CGFloat kSearchFieldHeight = 24.0;
static const CGFloat kStatusBarHeight   = 18.0;
static const CGFloat kSearchTopMargin   = 6.0;
static const CGFloat kSearchScrollGap   = 4.0;
static const CGFloat kStatusBottomMargin = 4.0;
static const CGFloat kPadding           = 8.0;
static const char *const kWishlistByDateKey = "foo_jl_albumviewvanced.wishlist_by_date";

static NSInteger countFilledStars(NSString *string) {
    NSInteger count = 0;
    for (NSUInteger i = 0; i < string.length; i++) {
        if ([string characterAtIndex:i] == 0x2605) count++;
    }
    return count;
}

static BOOL ratingCommandMatches(NSString *fullPath, NSString *commandName, NSInteger rating) {
    NSString *path = fullPath.lowercaseString;
    NSString *name = commandName.lowercaseString;
    BOOL isRatingArea = ([path containsString:@"rating"] || [path containsString:@"playback statistics"]);
    if (!isRatingArea) return NO;

    if (rating == 0) {
        return [name containsString:@"clear"] || [name containsString:@"unrated"] ||
               [name containsString:@"not set"] || [name containsString:@"no rating"] ||
               [name containsString:@"remove rating"];
    }

    NSString *number = [NSString stringWithFormat:@"%ld", (long)rating];
    return [name isEqualToString:number] ||
           [name containsString:[NSString stringWithFormat:@"%@ star", number]] ||
           [name containsString:[NSString stringWithFormat:@"rating %@", number]] ||
           countFilledStars(commandName) == rating;
}

static BOOL executeRatingCommand(menu_tree_item::ptr item, NSInteger rating, NSString *prefix) {
    if (!item.is_valid()) return NO;

    NSString *name = item->name() ? [NSString stringWithUTF8String:item->name()] : @"";
    NSString *path = prefix.length > 0 ? [NSString stringWithFormat:@"%@/%@", prefix, name] : name;

    if (item->type() == menu_tree_item::itemCommand) {
        if (ratingCommandMatches(path, name, rating) && !(item->flags() & menu_flags::disabled)) {
            item->execute(nullptr);
            return YES;
        }
        return NO;
    }

    if (item->type() == menu_tree_item::itemSubmenu) {
        for (size_t i = 0; i < item->childCount(); i++) {
            if (executeRatingCommand(item->childAt(i), rating, path)) return YES;
        }
    }
    return NO;
}

@interface AlbumViewVancedController () <NSSearchFieldDelegate, AlbumDataSourceDelegate, AlbumGridViewDelegate>
@end

@implementation AlbumViewVancedController {
    AVVContainerView   *_containerView;
    NSSearchField      *_searchField;
    NSPopUpButton      *_sortButton;      // wishlist page only
    BOOL                _wishlistByDate;  // newest first instead of by artist
    NSButton           *_refreshButton;   // Bandcamp pages: reload now (⌘R)
    NSProgressIndicator *_refreshSpinner; // in the button's place while the list loads
    BOOL                _refreshLoading;  // the spinner is showing
    NSScrollView       *_scrollView;
    AlbumGridView      *_gridView;
    NSTextField        *_statusLabel;
    AlbumDataSource    *_dataSource;
    BOOL                _initialLoadDone;
    BOOL                _libraryLoaded;   // the data source delivered at least once

    // Context menu state (must survive menu lifecycle)
    contextmenu_manager_v2::ptr _contextMenuManager;
    service_ptr_t<contextmenu_manager> _contextMenuManagerV1;
    metadb_handle_list _contextMenuHandles;

    // Debounced search
    NSTimer *_searchDebounceTimer;
    NSTimer *_libraryRebuildDebounceTimer;

    AVVSource _source;              // a Bandcamp source leaves the library data source unused
    NSTextField *_emptyLabel;       // centred text when a remote page has nothing to show

    NSString *_artistFilter;
    NSSet<NSString *> *_filterPaths;   // with _artistFilter: albums holding one of these are listed too
    NSString *_stashedSearchText;   // search text saved while an artist filter is active
    BOOL _nextGridUpdateResets;     // filter/search changed: next grid update resets selection/expansion
    void (^_openAlbumHandler)(NSDictionary<NSString *, id> *);
}

- (void)loadView {
    _containerView = [[AVVContainerView alloc] initWithFrame:NSMakeRect(0, 0, 400, 500)];
    __weak AlbumViewVancedController *weakSelf = self;
    _containerView.keyEquivalentHandler = ^BOOL(NSEvent *event) {
        return [weakSelf handleFocusSearchKeyEquivalent:event];
    };
    _containerView.material = NSVisualEffectMaterialSidebar;
    _containerView.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    _containerView.state = NSVisualEffectStateActive;
    _containerView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.view = _containerView;

    [self setupSearchField];
    [self setupGridView];
    [self setupStatusBar];
    [self setupDataSource];
    [self layoutAllSubviews];

    // Every instance listens; a library instance without an artist filter ignores them. The
    // handlers must never call refresh_if_stale(): every refresh posts a notification.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleRemoteAlbumsChanged:)
                                                 name:JL_REMOTE_ALBUMS_CHANGED_NOTIFICATION
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleRemoteWishlistChanged:)
                                                 name:JL_REMOTE_WISHLIST_CHANGED_NOTIFICATION
                                               object:nil];
}

- (void)setupSearchField {
    _searchField = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    _searchField.placeholderString = @"Search library...";
    _searchField.delegate = self;
    _searchField.sendsSearchStringImmediately = NO;
    _searchField.sendsWholeSearchString = YES;
    [_containerView addSubview:_searchField];

    try { _wishlistByDate = fb2k::configStore::get()->getConfigBool(kWishlistByDateKey, false); } catch (...) {}
    _sortButton = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [_sortButton addItemsWithTitles:@[@"Artist", @"Recently Added"]];
    [_sortButton selectItemAtIndex:_wishlistByDate ? 1 : 0];
    _sortButton.target = self;
    _sortButton.action = @selector(sortChanged:);
    _sortButton.toolTip = @"Sort by";
    _sortButton.accessibilityLabel = @"Sort by";
    _sortButton.hidden = YES;
    [_sortButton sizeToFit];
    [_containerView addSubview:_sortButton];

    _refreshButton = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"arrow.clockwise" accessibilityDescription:@"Refresh"]
                                        target:self action:@selector(refreshClicked:)];
    _refreshButton.bordered = NO;
    _refreshButton.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightMedium];
    _refreshButton.contentTintColor = [NSColor secondaryLabelColor];
    _refreshButton.toolTip = @"Refresh (⌘R)";
    _refreshButton.hidden = YES;
    [_containerView addSubview:_refreshButton];
    _refreshSpinner = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    _refreshSpinner.style = NSProgressIndicatorStyleSpinning;
    _refreshSpinner.controlSize = NSControlSizeSmall;
    _refreshSpinner.displayedWhenStopped = NO;
    _refreshSpinner.toolTip = @"Refreshing…";
    [_containerView addSubview:_refreshSpinner];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshStateChanged:)
                                                 name:JL_REMOTE_REFRESH_STATE_NOTIFICATION object:nil];
}

- (int)refreshWhich { return _source == AVVSourceWishlist ? jl_remote_refresh::wishlist : jl_remote_refresh::purchases; }

- (void)refreshClicked:(id)sender {
    auto service = jl_remote_refresh_get();
    if (_source == AVVSourceLibrary || service.is_empty()) return;
    service->refresh([self refreshWhich]);
    [self updateRefreshState];
}

- (void)refreshStateChanged:(NSNotification *)note { [self updateRefreshState]; }

// The button on Bandcamp pages, swapped for a spinner while that list loads.
- (void)updateRefreshState {
    auto service = jl_remote_refresh_get();
    const BOOL available = _source != AVVSourceLibrary && service.is_valid() && !_searchField.hidden;
    const BOOL loading = available && service->refreshing([self refreshWhich]);
    const BOOL slotWasShown = !_refreshButton.hidden || _refreshLoading;
    _refreshButton.hidden = !available || loading;
    _refreshLoading = loading;
    if (loading) [_refreshSpinner startAnimation:nil];
    else [_refreshSpinner stopAnimation:nil];
    if (slotWasShown != available) [self layoutAllSubviews];   // the search field makes room for the slot, or takes it back
}

- (void)sortChanged:(id)sender {
    const BOOL byDate = _sortButton.indexOfSelectedItem == 1;
    if (byDate == _wishlistByDate) return;
    _wishlistByDate = byDate;
    try { fb2k::configStore::get()->setConfigBool(kWishlistByDateKey, byDate); } catch (...) {}
    [_gridView collapseExpandedAlbum];
    _nextGridUpdateResets = YES;
    [self applyArtistFilterToGrid];
    [_gridView scrollPoint:NSZeroPoint];
}

- (void)setupGridView {
    _scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    _scrollView.drawsBackground = NO;
    _scrollView.backgroundColor = [NSColor clearColor];
    _scrollView.hasVerticalScroller = YES;
    _scrollView.hasHorizontalScroller = NO;
    _scrollView.autohidesScrollers = YES;

    _gridView = [[AlbumGridView alloc] initWithFrame:NSZeroRect];
    _gridView.delegate = self;

    _scrollView.documentView = _gridView;
    [_containerView addSubview:_scrollView];

    // Re-layout grid when the clip view resizes (e.g. scrollbar appears/disappears)
    _scrollView.contentView.postsFrameChangedNotifications = YES;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(clipViewFrameDidChange:)
                                                 name:NSViewFrameDidChangeNotification
                                               object:_scrollView.contentView];
}

- (void)setupStatusBar {
    _statusLabel = [NSTextField labelWithString:@""];
    _statusLabel.font = fb2k_ui::statusBarFont();
    _statusLabel.textColor = fb2k_ui::secondaryTextColor();
    _statusLabel.frame = NSZeroRect;
    [_containerView addSubview:_statusLabel];

    _emptyLabel = [NSTextField labelWithString:@""];
    _emptyLabel.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
    _emptyLabel.textColor = fb2k_ui::secondaryTextColor();
    _emptyLabel.alignment = NSTextAlignmentCenter;
    _emptyLabel.maximumNumberOfLines = 0;
    _emptyLabel.lineBreakMode = NSLineBreakByWordWrapping;
    _emptyLabel.hidden = YES;
    [_containerView addSubview:_emptyLabel];
}

- (void)setupDataSource {
    _dataSource = [[AlbumDataSource alloc] init];
    _dataSource.delegate = self;
}

- (void)viewDidAppear {
    [super viewDidAppear];
    if (!_initialLoadDone) {
        _initialLoadDone = YES;
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleNavigateToTrack:)
                                                     name:@"fb2k.navigateToTrack"
                                                   object:nil];
        [self scheduleLibraryRebuild];   // no-op for a remote page
    }
    if (_source != AVVSourceLibrary) [self refreshRemoteIfStale];
}

- (void)handleNavigateToTrack:(NSNotification *)note {
    NSString *path = note.userInfo[@"path"];
    if (path.length > 0) {
        [_gridView scrollToAlbumWithTrackPath:path];
    }
}

#pragma mark - Layout (frame-based)

- (void)viewDidLayout {
    [super viewDidLayout];
    [self layoutAllSubviews];
}

- (void)layoutAllSubviews {
    NSRect bounds = _containerView.bounds;
    CGFloat w = bounds.size.width;
    CGFloat h = bounds.size.height;

    CGFloat searchY = h - kSearchTopMargin - kSearchFieldHeight;
    CGFloat searchWidth = w - kPadding * 2;
    const BOOL refreshShown = !_refreshButton.hidden || _refreshLoading;   // the spinner takes the button's place
    if (refreshShown) {
        const CGFloat side = kSearchFieldHeight;
        searchWidth = MAX(0, searchWidth - side - 4.0);
        const NSRect slot = NSMakeRect(w - kPadding - side, searchY, side, side);
        _refreshButton.frame = slot;
        _refreshSpinner.frame = NSInsetRect(slot, 4, 4);
    }
    if (!_sortButton.hidden) {
        const NSSize size = [_sortButton alignmentRectForFrame:_sortButton.frame].size;   // the visible button, without its margins
        searchWidth = MAX(0, searchWidth - size.width - kPadding);
        _sortButton.frame = [_sortButton frameForAlignmentRect:
            NSMakeRect(kPadding + searchWidth + kPadding, searchY + (kSearchFieldHeight - size.height) / 2.0, size.width, size.height)];
    }
    _searchField.frame = NSMakeRect(kPadding, searchY, searchWidth, kSearchFieldHeight);

    CGFloat statusY = kStatusBottomMargin;
    _statusLabel.frame = NSMakeRect(kPadding, statusY, w - kPadding * 2, kStatusBarHeight);

    CGFloat scrollBottom = statusY + kStatusBarHeight;
    CGFloat scrollTop = _searchField.hidden ? h - kSearchScrollGap : searchY - kSearchScrollGap;
    CGFloat scrollHeight = scrollTop - scrollBottom;
    if (scrollHeight < 0) scrollHeight = 0;
    _scrollView.frame = NSMakeRect(0, scrollBottom, w, scrollHeight);

    // Update grid view width to match the clip view (excludes scrollbar)
    CGFloat labelWidth = MAX(0, _scrollView.frame.size.width - kEmptyLabelMargin * 2);
    NSSize labelSize = [_emptyLabel.cell cellSizeForBounds:NSMakeRect(0, 0, labelWidth, CGFLOAT_MAX)];
    CGFloat labelHeight = MIN(ceil(labelSize.height), _scrollView.frame.size.height);
    _emptyLabel.frame = NSMakeRect(kEmptyLabelMargin,
                                   round(_scrollView.frame.origin.y + (_scrollView.frame.size.height - labelHeight) / 2.0),
                                   labelWidth, labelHeight);

    CGFloat gridWidth = _scrollView.contentView.bounds.size.width;
    if (gridWidth <= 0) gridWidth = w;
    NSRect gridFrame = _gridView.frame;
    gridFrame.size.width = gridWidth;
    _gridView.frame = gridFrame;
    [_gridView recalcFrameHeight];
}

- (void)clipViewFrameDidChange:(NSNotification *)note {
    CGFloat clipW = _scrollView.contentView.bounds.size.width;
    if (clipW > 0 && fabs(_gridView.frame.size.width - clipW) > 0.5) {
        NSRect gridFrame = _gridView.frame;
        gridFrame.size.width = clipW;
        _gridView.frame = gridFrame;
        [_gridView recalcFrameHeight];
        [_gridView setNeedsDisplay:YES];
    }
}

#pragma mark - AlbumDataSourceDelegate

- (void)albumDataSourceDidBeginUpdate {
    _statusLabel.stringValue = @"Loading...";
}

- (void)albumDataSourceDidUpdate {
    if (_source != AVVSourceLibrary) return;   // a rebuild that was still running when the page became remote
    _libraryLoaded = YES;
    [self applyArtistFilterToGrid];
}

#pragma mark - Remote source (Bandcamp)

- (void)setRemoteSource:(BOOL)remote {
    [self view];   // make sure loadView has run
    if (remote) [self setSource:AVVSourcePurchases];
    else if (_source == AVVSourcePurchases) [self setSource:AVVSourceLibrary];
}

- (void)setWishlistSource:(BOOL)wishlist {
    [self view];   // make sure loadView has run
    if (wishlist) [self setSource:AVVSourceWishlist];
    else if (_source == AVVSourceWishlist) [self setSource:AVVSourceLibrary];
}

- (void)setSource:(AVVSource)source {
    if (source == _source) return;
    _source = source;
    BOOL service = source != AVVSourceLibrary;
    _gridView.marksLocalAlbums = service;
    _sortButton.hidden = source != AVVSourceWishlist;
    [self updateRefreshState];
    [self layoutAllSubviews];
    _nextGridUpdateResets = YES;
    _searchField.placeholderString = source == AVVSourceWishlist ? @"Search wishlist..."
                                   : source == AVVSourcePurchases ? @"Search Bandcamp..." : @"Search library...";
    [_searchDebounceTimer invalidate];
    [_gridView collapseExpandedAlbum];
    if (service) {
        [_libraryRebuildDebounceTimer invalidate];
        [self applyArtistFilterToGrid];
        if (_containerView.window != nil) [self refreshRemoteIfStale];
    } else {
        _emptyLabel.hidden = YES;
        [self performSearch];   // back to the library
    }
}

/// Showing a service page asks that service to refresh when its albums are old. Never called
/// from the change notifications.
- (void)refreshRemoteIfStale {
    if (_source == AVVSourceWishlist) {
        auto service = jl_remote_wishlist_get();
        if (service.is_valid()) service->refresh_if_stale();
    } else {
        auto service = jl_remote_albums_get();
        if (service.is_valid()) service->refresh_if_stale();
    }
}

- (void)handleRemoteAlbumsChanged:(NSNotification *)note {
    if (_source == AVVSourceWishlist) return;
    if (_source == AVVSourceLibrary && _artistFilter == nil) return;
    [self applyArtistFilterToGrid];   // keeps selection, expanded album and scroll position
}

- (void)handleRemoteWishlistChanged:(NSNotification *)note {
    if (_source == AVVSourcePurchases) return;
    if (_source == AVVSourceLibrary && _artistFilter == nil) return;
    [self applyArtistFilterToGrid];   // keeps selection, expanded album and scroll position
}

#pragma mark - Artist filter

- (void)setArtistFilter:(nullable NSString *)name albumPaths:(nullable NSSet<NSString *> *)paths {
    NSSet<NSString *> *newPaths = name.length > 0 && paths.count > 0 ? [paths copy] : nil;
    const BOOL changed = newPaths != _filterPaths && ![newPaths isEqual:_filterPaths];
    NSString *before = _artistFilter;
    _filterPaths = newPaths;
    [self setArtistFilter:name];
    if (changed && before && [before isEqualToString:_artistFilter]) [self applyArtistFilterToGrid];   // same page, other songs
}

- (void)setArtistFilter:(nullable NSString *)name {
    [self view];   // make sure loadView has run (search field, grid exist)
    NSString *newFilter = name.length > 0 ? [name copy] : nil;
    if ((newFilter == nil && _artistFilter == nil) || [newFilter isEqualToString:_artistFilter]) return;
    BOOL wasFiltered = (_artistFilter != nil);
    _artistFilter = newFilter;
    _nextGridUpdateResets = YES;

    if (_artistFilter != nil) {
        BOOL needsReload = NO;
        if (!wasFiltered) {
            // Entering filter mode: stash the search text and restore focus away from the field.
            NSWindow *window = _containerView.window;
            NSResponder *fr = window.firstResponder;
            BOOL fieldHasFocus = (fr == _searchField) ||
                ([fr isKindOfClass:[NSText class]] && [(NSText *)fr delegate] == (id)_searchField);
            if (fieldHasFocus) [window makeFirstResponder:_gridView];
            [_searchDebounceTimer invalidate];
            _stashedSearchText = _searchField.stringValue.length > 0 ? [_searchField.stringValue copy] : nil;
            if (_stashedSearchText != nil) {
                _searchField.stringValue = @"";
                needsReload = YES;   // data source currently holds search-narrowed results
            }
            _searchField.hidden = YES;
        }
        [self layoutAllSubviews];
        if (needsReload) {
            [self performSearch];   // rebuild -> albumDataSourceDidUpdate applies the filter
            return;
        }
        [_gridView collapseExpandedAlbum];
        [self applyArtistFilterToGrid];
        return;
    }

    // Leaving filter mode: restore the search field and its text.
    _searchField.hidden = NO;
    NSString *restore = _stashedSearchText;
    _stashedSearchText = nil;
    [self layoutAllSubviews];
    if (restore.length > 0) {
        _searchField.stringValue = restore;
        [self performSearch];
        return;
    }
    [_gridView collapseExpandedAlbum];
    [self applyArtistFilterToGrid];
}

- (void)setOpenAlbumHandler:(nullable void (^)(NSDictionary<NSString *, id> *))handler {
    [self view];   // make sure the grid exists
    _openAlbumHandler = [handler copy];
    if (_openAlbumHandler == nil) {
        _gridView.openAlbumHandler = nil;
        return;
    }
    __weak AlbumViewVancedController *weakSelf = self;
    _gridView.openAlbumHandler = ^(AlbumItem *album) {
        AlbumViewVancedController *strongSelf = weakSelf;
        if (!strongSelf || !strongSelf->_openAlbumHandler) return;
        NSString *artist = album.artistName ?: @"";
        NSString *title = album.albumName ?: @"";
        strongSelf->_openAlbumHandler(@{
            @"key":    [NSString stringWithFormat:@"%@\x1f%@", artist, title],
            @"title":  title,
            @"artist": artist,
            @"year":   album.year ?: @"",
            @"paths":  [album allTrackPaths] ?: @[],
        });
    };
}

/// Pushes the data source's albums to the grid, applying the artist filter if one is set.
- (void)applyArtistFilterToGrid {
    NSArray<AlbumItem *> *all;
    NSString *searchText = _searchField.stringValue;
    BOOL service = _source != AVVSourceLibrary;
    BOOL libraryMerged = NO;   // artist page with the whole library: the Wishlist section may follow
    if (_source == AVVSourceWishlist) {
        NSArray *wishlist = jl_remote_wishlist_list();
        all = RemoteAlbumsSearchWithSeller(_wishlistByDate ? RemoteAlbumsConvertInOrder(wishlist) : RemoteAlbumsConvert(wishlist), searchText);
    } else if (_source == AVVSourcePurchases) {
        all = RemoteAlbumsSearch(RemoteAlbumsConvert(jl_remote_albums_list()), searchText);
    } else if (_artistFilter != nil && _libraryLoaded) {   // merging earlier would show a partial grid
        all = RemoteAlbumsMerge(_dataSource.albums, jl_remote_albums_list());   // no-op without Bandcamp
        libraryMerged = YES;
    } else {
        all = _dataSource.albums;
    }
    NSArray<AlbumItem *> *shown = all;
    NSInteger appearsOnStart = NSNotFound;
    NSInteger wishlistStart = NSNotFound;
    NSArray<AlbumItem *> *counted = nil;   // what the status text counts; nil = everything shown

    if (_artistFilter != nil) {
        const std::string key = artistnames::artistKey(avvUTF8(_artistFilter));
        NSMutableArray<AlbumItem *> *owned = [NSMutableArray array];
        NSMutableArray<AlbumItem *> *appearsOn = [NSMutableArray array];
        for (AlbumItem *album in all) {
            BOOL isOwned = NO;
            if (!artistnames::isVariousArtists(avvUTF8(album.artistName))) {
                isOwned = artistNameMatchesKey(album.artistName, key);
            }
            if (isOwned) {
                [owned addObject:album];
                continue;
            }
            BOOL appears = NO, released = NO;
            for (AlbumTrack *track in album.tracks) {
                if (artistNameMatchesKey(track.artistName, key)) { appears = YES; break; }
                released = released || [_filterPaths containsObject:track.path];
            }
            if (appears) [appearsOn addObject:album];
            else if (released) [owned addObject:album];
        }
        NSMutableArray<AlbumItem *> *combined = [NSMutableArray arrayWithArray:owned];
        if (appearsOn.count > 0) {
            appearsOnStart = (NSInteger)combined.count;
            [combined addObjectsFromArray:appearsOn];
        }
        counted = [combined copy];
        if (libraryMerged) {
            NSArray<AlbumItem *> *wish = RemoteAlbumsWishlistForArtist(jl_remote_wishlist_list(), _artistFilter, combined);
            if (wish.count > 0) {
                wishlistStart = (NSInteger)combined.count;
                [combined addObjectsFromArray:wish];
            }
        }
        shown = combined;
    }

    BOOL reset = _nextGridUpdateResets;
    _nextGridUpdateResets = NO;
    [_gridView setAlbums:shown resetSelection:reset];
    _gridView.appearsOnStartIndex = appearsOnStart;
    _gridView.wishlistStartIndex = wishlistStart;
    [_gridView reloadData];
    [self updateStatusTextForAlbums:counted ?: shown];
    [self updateEmptyLabelForCount:shown.count searching:(service && _artistFilter == nil &&
                                           [searchText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0)];
}

- (void)updateEmptyLabelForCount:(NSUInteger)count searching:(BOOL)searching {
    if (_source == AVVSourceLibrary || count > 0) {
        _emptyLabel.hidden = YES;
        return;
    }
    NSString *text = serviceStatusText(_source);
    if (searching) text = @"No matches";
    else if (text.length == 0) text = @"No albums";
    _emptyLabel.stringValue = text;
    _emptyLabel.hidden = NO;
    [self layoutAllSubviews];
}

- (void)updateStatusTextForAlbums:(NSArray<AlbumItem *> *)albums {
    NSUInteger albumCount = albums.count;
    NSUInteger trackCount = 0;
    for (AlbumItem *a in albums) trackCount += a.trackCount;
    _statusLabel.stringValue = [NSString stringWithFormat:@"%lu %@, %lu %@",
                                (unsigned long)albumCount,
                                albumCount == 1 ? @"album" : @"albums",
                                (unsigned long)trackCount,
                                trackCount == 1 ? @"track" : @"tracks"];
}

#pragma mark - Cmd+F / Cmd+L

- (BOOL)handleFocusSearchKeyEquivalent:(NSEvent *)event {
    if (event.type != NSEventTypeKeyDown) return NO;
    NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    if (mods != NSEventModifierFlagCommand) return NO;
    NSString *chars = event.charactersIgnoringModifiers.lowercaseString;
    const BOOL refreshKey = [chars isEqualToString:@"r"];
    if (![chars isEqualToString:@"f"] && ![chars isEqualToString:@"l"] && !refreshKey) return NO;
    if (_searchField.hidden || _containerView.isHiddenOrHasHiddenAncestor || _containerView.window == nil) return NO;
    if (refreshKey) {
        if (_source == AVVSourceLibrary || jl_remote_refresh_get().is_empty()) return NO;
        [self refreshClicked:nil];   // while it loads, ⌘R is taken and does nothing more
        return YES;
    }
    // Another pane is being typed in: leave the shortcut to it.
    NSResponder *fr = _containerView.window.firstResponder;
    if ([fr isKindOfClass:[NSText class]]) {
        NSView *editor = (NSView *)fr;
        id owner = [(NSText *)fr delegate];
        NSView *ownerView = [owner isKindOfClass:[NSView class]] ? (NSView *)owner : editor;
        if (![ownerView isDescendantOf:_containerView]) return NO;
    }
    [_containerView.window makeFirstResponder:_searchField];
    return YES;
}

#pragma mark - NSSearchFieldDelegate

- (void)controlTextDidChange:(NSNotification *)obj {
    [_searchDebounceTimer invalidate];
    _searchDebounceTimer = [NSTimer scheduledTimerWithTimeInterval:0.2
                                                            target:self
                                                          selector:@selector(debouncedSearch)
                                                          userInfo:nil
                                                           repeats:NO];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView
    doCommandBySelector:(SEL)commandSelector {
    if (commandSelector == @selector(insertNewline:)) {
        [_searchDebounceTimer invalidate];
        [self performSearch];
        return YES;
    }
    if (commandSelector == @selector(cancelOperation:)) {
        [_searchDebounceTimer invalidate];
        _searchField.stringValue = @"";
        [self performSearch];
        return YES;
    }
    return NO;
}

- (void)debouncedSearch {
    [self performSearch];
}

- (void)performSearch {
    NSString *query = _searchField.stringValue;
    if (query.length == 0) query = nil;
    _nextGridUpdateResets = YES;
    [_gridView collapseExpandedAlbum];
    if (_source != AVVSourceLibrary) {
        [self applyArtistFilterToGrid];
        return;
    }
    [_dataSource rebuildWithFilter:query];
}

- (void)scheduleLibraryRebuild {
    if (_source != AVVSourceLibrary) return;
    [_libraryRebuildDebounceTimer invalidate];
    _libraryRebuildDebounceTimer = [NSTimer scheduledTimerWithTimeInterval:0.12
                                                                     target:self
                                                                   selector:@selector(executeLibraryRebuild)
                                                                   userInfo:nil
                                                                    repeats:NO];
}

- (void)executeLibraryRebuild {
    if (_source != AVVSourceLibrary) return;
    NSString *query = _artistFilter != nil ? nil : _searchField.stringValue;
    if (query.length == 0) query = nil;
    [_dataSource rebuildWithFilter:query];
}

#pragma mark - AlbumGridViewDelegate

- (void)albumGridView:(id)gridView wantsPlayAlbum:(AlbumItem *)album {
    [self preloadStreamedSongsOfAlbum:album];
    [self playPaths:[album allTrackPaths] startIndex:0 sourceLabel:album.albumName];
}

- (void)albumGridView:(id)gridView wantsPlayTrack:(AlbumTrack *)track inAlbum:(AlbumItem *)album {
    [self preloadStreamedSongsOfAlbum:album];
    NSArray *paths = [album allTrackPaths];
    NSUInteger idx = [paths indexOfObject:track.path];
    [self playPaths:paths startIndex:(idx != NSNotFound) ? idx : 0 sourceLabel:album.albumName];
}

- (void)albumGridView:(id)gridView didExpandAlbum:(AlbumItem *)album { [self preloadStreamedSongsOfAlbum:album]; }
- (void)albumGridView:(id)gridView didPressAlbum:(AlbumItem *)album { [self preloadStreamedSongsOfAlbum:album]; }

// Fetches the start of every streamed song, so a double-click and later skips don't wait.
- (void)preloadStreamedSongsOfAlbum:(AlbumItem *)album {
    NSMutableArray<NSString *> *streamed = [NSMutableArray array];
    for (AlbumTrack *track in album.tracks) {
        if ([track.path hasPrefix:@"bandcamp://"]) [streamed addObject:track.path];
    }
    if (streamed.count == 0) return;
    auto service = jl_remote_albums_get();
    if (service.is_empty()) return;
    service->preload(fb2k::wrapNSObject([streamed copy]));
}

- (void)albumGridView:(id)gridView wantsQueueAlbum:(AlbumItem *)album {
    [self addPathsToQueue:[album allTrackPaths]];
}

- (void)albumGridView:(id)gridView wantsQueueTrack:(AlbumTrack *)track inAlbum:(AlbumItem *)album {
    [self addPathsToQueue:@[track.path]];
}

- (void)albumGridView:(id)gridView requestsContextMenuForAlbum:(AlbumItem *)album atPoint:(NSPoint)screenPoint {
    [self showContextMenuForPaths:[album allTrackPaths] sourceLabel:album.albumName atScreenPoint:screenPoint];
}

- (void)albumGridView:(id)gridView requestsContextMenuForTrack:(AlbumTrack *)track
               inAlbum:(AlbumItem *)album atPoint:(NSPoint)screenPoint {
    [self showContextMenuForPaths:@[track.path] sourceLabel:album.albumName atScreenPoint:screenPoint];
}

- (void)albumGridView:(id)gridView wantsSetRating:(NSInteger)rating forAlbum:(AlbumItem *)album {
    [self setRating:rating forPaths:[album allTrackPaths]];
}

- (void)albumGridView:(id)gridView wantsSetRating:(NSInteger)rating forTrack:(AlbumTrack *)track inAlbum:(AlbumItem *)album {
    if (track.path.length == 0) return;
    [self setRating:rating forPaths:@[track.path]];
}

#pragma mark - Playback actions

- (BOOL)handlesFromPaths:(NSArray<NSString *> *)paths into:(metadb_handle_list &)outHandles {
    if (paths.count == 0) return NO;
    auto db = metadb::get();
    for (NSString *path in paths) {
        if (path.length == 0) continue;
        auto handle = db->handle_create([path UTF8String], 0);
        if (handle.is_valid()) outHandles.add_item(handle);
    }
    return outHandles.get_count() > 0;
}

- (void)setRating:(NSInteger)rating forPaths:(NSArray<NSString *> *)paths {
    metadb_handle_list handles;
    @try {
        if (![self handlesFromPaths:paths into:handles]) return;

        auto cmm = contextmenu_manager_v2::tryGet();
        if (!cmm.is_valid()) {
            FB2K_console_formatter() << "[AlbumViewVanced] Rating command unavailable: context menu v2 is not available";
            return;
        }

        cmm->init_context_ex(handles, contextmenu_manager::flag_view_full, contextmenu_item::caller_active_playlist_selection);
        menu_tree_item::ptr root = cmm->build_menu();
        if (!root.is_valid()) {
            FB2K_console_formatter() << "[AlbumViewVanced] Rating command unavailable: context menu root is empty";
            return;
        }

        if (executeRatingCommand(root, rating, @"")) {
            [_gridView setNeedsDisplay:YES];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self scheduleLibraryRebuild];
            });
            return;
        }

        FB2K_console_formatter() << "[AlbumViewVanced] No native rating command matched requested rating " << (long)rating;
    } @catch (NSException *exception) {
        FB2K_console_formatter() << "[AlbumViewVanced] Rating command error: " << [[exception description] UTF8String];
    }
}

/// Replace "Now Playing" with the given tracks and start playback at startIndex.
- (void)playPaths:(NSArray<NSString *> *)paths startIndex:(NSUInteger)startIndex sourceLabel:(nullable NSString *)label {
    if (paths.count == 0) return;
    try {
        metadb_handle_list items;
        if (![self handlesFromPaths:paths into:items]) return;
        if (startIndex >= items.get_count()) startIndex = 0;
        upnext::fb::playNow(items, startIndex, label.length > 0 ? label.UTF8String : "");
    } catch (...) {
        FB2K_console_formatter() << "[AlbumViewVanced] Error starting playback";
    }
}

- (void)playNextPaths:(NSArray<NSString *> *)paths {
    if (paths.count == 0) return;
    try {
        metadb_handle_list items;
        if (![self handlesFromPaths:paths into:items]) return;
        upnext::fb::playNext(items);
    } catch (...) {
        FB2K_console_formatter() << "[AlbumViewVanced] Error adding tracks to play next";
    }
}

- (void)addPathsToQueue:(NSArray<NSString *> *)paths {
    if (paths.count == 0) return;
    try {
        metadb_handle_list items;
        if (![self handlesFromPaths:paths into:items]) return;
        upnext::fb::addToQueue(items);
    } catch (...) {
        FB2K_console_formatter() << "[AlbumViewVanced] Error adding tracks to queue";
    }
}

- (void)showContextMenuForPaths:(NSArray<NSString *> *)paths
                   sourceLabel:(nullable NSString *)sourceLabel
                 atScreenPoint:(NSPoint)screenPoint {
    if (paths.count == 0) return;

    @try {
        _contextMenuManager.release();
        _contextMenuManagerV1.release();

        metadb_handle_list items;
        auto db = metadb::get();
        for (NSString *path in paths) {
            auto handle = db->handle_create([path UTF8String], 0);
            if (handle.is_valid()) items.add_item(handle);
        }
        if (items.get_count() == 0) return;
        _contextMenuHandles = items;

        NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
        [menu setAutoenablesItems:NO];

        NSMenuItem *playItem = [[NSMenuItem alloc]
            initWithTitle:@"Play"
                   action:@selector(contextPlay:)
             keyEquivalent:@"\r"];
        playItem.target = self;
        playItem.keyEquivalentModifierMask = 0;
        playItem.representedObject = @{ @"paths": paths, @"label": sourceLabel ?: @"" };
        [menu addItem:playItem];

        NSMenuItem *playNextItem = [[NSMenuItem alloc]
            initWithTitle:@"Play Next"
                   action:@selector(contextPlayNext:)
            keyEquivalent:@""];
        playNextItem.target = self;
        playNextItem.representedObject = paths;
        [menu addItem:playNextItem];

        NSMenuItem *addToQueueItem = [[NSMenuItem alloc]
            initWithTitle:@"Add to Queue"
                   action:@selector(contextAddToQueue:)
            keyEquivalent:@"q"];
        addToQueueItem.target = self;
        addToQueueItem.keyEquivalentModifierMask = 0;
        addToQueueItem.representedObject = paths;
        [menu addItem:addToQueueItem];

        NSMenuItem *addToPlaylistItem = [[NSMenuItem alloc]
            initWithTitle:@"Add to Playlist"
                   action:nil
            keyEquivalent:@""];
        NSMenu *playlistMenu = [[NSMenu alloc] initWithTitle:@"Add to Playlist"];

        NSMenuItem *currentPlaylistItem = [[NSMenuItem alloc]
            initWithTitle:@"Current Playlist"
                   action:@selector(contextAddToCurrentPlaylist:)
            keyEquivalent:@""];
        currentPlaylistItem.target = self;
        currentPlaylistItem.representedObject = paths;
        [playlistMenu addItem:currentPlaylistItem];

        NSMenuItem *newPlaylistItem = [[NSMenuItem alloc]
            initWithTitle:@"New Playlist"
                   action:@selector(contextAddToNewPlaylist:)
            keyEquivalent:@""];
        newPlaylistItem.target = self;
        newPlaylistItem.representedObject = paths;
        [playlistMenu addItem:newPlaylistItem];

        [playlistMenu addItem:[NSMenuItem separatorItem]];

        auto plMgr = playlist_manager::get();
        t_size playlistCount = plMgr->get_playlist_count();
        struct PlaylistEntry {
            NSString *title;
            t_size index;
        };
        std::vector<PlaylistEntry> entries;
        entries.reserve((size_t)playlistCount);

        for (t_size i = 0; i < playlistCount; i++) {
            pfc::string8 name;
            const bool gotName = plMgr->playlist_get_name(i, name);
            NSString *title = gotName && name.length() > 0
                ? [NSString stringWithUTF8String:name.c_str()]
                : [NSString stringWithFormat:@"Playlist %lu", (unsigned long)(i + 1)];

            if ([title isEqualToString:@"Now Playing"] ||
                [title isEqualToString:@"Now Playing (AlbumViewVanced)"]) {
                continue;
            }

            entries.push_back({title, i});
        }

        std::sort(entries.begin(), entries.end(), [](const PlaylistEntry &a, const PlaylistEntry &b) {
            return [a.title localizedCaseInsensitiveCompare:b.title] == NSOrderedAscending;
        });

        for (const auto &entry : entries) {
            NSMenuItem *playlistItem = [[NSMenuItem alloc]
                initWithTitle:entry.title
                       action:@selector(contextAddToSpecificPlaylist:)
                keyEquivalent:@""];
            playlistItem.target = self;
            playlistItem.tag = (NSInteger)entry.index;
            playlistItem.representedObject = paths;
            [playlistMenu addItem:playlistItem];
        }

        addToPlaylistItem.submenu = playlistMenu;
        [menu addItem:addToPlaylistItem];

        [menu addItem:[NSMenuItem separatorItem]];

        // foobar2000 SDK context menu (v2 preferred)
        auto cmm = contextmenu_manager_v2::tryGet();
        if (cmm.is_valid()) {
            _contextMenuManager = cmm;
            _contextMenuManager->init_context(items, 0);
            menu_tree_item::ptr root = _contextMenuManager->build_menu();
            if (root.is_valid()) {
                [self buildNSMenu:menu fromMenuItem:root contextManager:_contextMenuManager];
            }
        } else {
            _contextMenuManagerV1 = contextmenu_manager::g_create();
            _contextMenuManagerV1->init_context(items, 0);
        }

        [menu popUpMenuPositioningItem:nil atLocation:screenPoint inView:nil];

    } @catch (NSException *exception) {
        FB2K_console_formatter() << "[AlbumViewVanced] Context menu error: "
            << [[exception description] UTF8String];
    }
}

- (void)buildNSMenu:(NSMenu *)menu
        fromMenuItem:(menu_tree_item::ptr)item
      contextManager:(contextmenu_manager_v2::ptr)manager {
    if (!item.is_valid()) return;

    size_t count = item->childCount();
    for (size_t i = 0; i < count; i++) {
        menu_tree_item::ptr child = item->childAt(i);
        if (!child.is_valid()) continue;

        if (child->isSeparator()) {
            [menu addItem:[NSMenuItem separatorItem]];
        } else if (child->isCommand()) {
            const char *itemName = child->name();
            if (itemName && upnext::isDuplicateFoobarMenuItem(itemName)) continue;
            NSString *title = itemName ? [NSString stringWithUTF8String:itemName] : @"";
            NSMenuItem *menuItem = [[NSMenuItem alloc]
                initWithTitle:title
                       action:@selector(contextMenuItemClicked:)
                keyEquivalent:@""];
            menuItem.target = self;
            menuItem.tag = (NSInteger)child->commandID();
            menuItem.enabled = !(child->flags() & menu_flags::disabled);
            [menu addItem:menuItem];
        } else if (child->isSubmenu()) {
            const char *itemName = child->name();
            NSString *title = itemName ? [NSString stringWithUTF8String:itemName] : @"";
            NSMenuItem *submenuItem = [[NSMenuItem alloc]
                initWithTitle:title action:nil keyEquivalent:@""];
            NSMenu *submenu = [[NSMenu alloc] initWithTitle:title];
            [self buildNSMenu:submenu fromMenuItem:child contextManager:manager];
            submenuItem.submenu = submenu;
            [menu addItem:submenuItem];
        }
    }
}

- (void)contextMenuItemClicked:(NSMenuItem *)sender {
    if (_contextMenuManager.is_valid()) {
        try {
            _contextMenuManager->execute_by_id((unsigned)sender.tag);
        } catch (...) {
            FB2K_console_formatter() << "[AlbumViewVanced] Context menu execution error";
        }
    }
}

- (void)contextPlay:(NSMenuItem *)sender {
    NSDictionary *info = sender.representedObject;
    NSString *label = info[@"label"];
    [self playPaths:info[@"paths"] startIndex:0 sourceLabel:label];
}

- (void)contextPlayNext:(NSMenuItem *)sender {
    [self playNextPaths:sender.representedObject];
}

- (void)contextAddToQueue:(NSMenuItem *)sender {
    NSArray<NSString *> *paths = sender.representedObject;
    [self addPathsToQueue:paths];
}

- (void)contextAddToCurrentPlaylist:(NSMenuItem *)sender {
    NSArray<NSString *> *paths = sender.representedObject;
    [self appendPaths:paths toPlaylistIndex:[self activePlaylistOrCreate:YES]];
}

- (void)contextAddToNewPlaylist:(NSMenuItem *)sender {
    NSArray<NSString *> *paths = sender.representedObject;
    [self appendPaths:paths toPlaylistIndex:[self createAutoNamedPlaylist]];
}

- (void)contextAddToSpecificPlaylist:(NSMenuItem *)sender {
    NSArray<NSString *> *paths = sender.representedObject;
    [self appendPaths:paths toPlaylistIndex:(t_size)sender.tag];
}

- (t_size)activePlaylistOrCreate:(BOOL)createIfMissing {
    auto plMgr = playlist_manager::get();
    t_size active = plMgr->get_active_playlist();
    if (active == pfc::infinite_size && createIfMissing) {
        active = plMgr->create_playlist_autoname(0);
        plMgr->set_active_playlist(active);
    }
    return active;
}

- (t_size)createAutoNamedPlaylist {
    auto plMgr = playlist_manager::get();
    t_size playlist = plMgr->create_playlist_autoname(0);
    plMgr->set_active_playlist(playlist);
    return playlist;
}

- (void)appendPaths:(NSArray<NSString *> *)paths toPlaylistIndex:(t_size)playlistIndex {
    if (paths.count == 0 || playlistIndex == pfc::infinite_size) return;

    try {
        metadb_handle_list items;
        auto db = metadb::get();
        for (NSString *path in paths) {
            auto handle = db->handle_create([path UTF8String], 0);
            if (handle.is_valid()) items.add_item(handle);
        }

        if (items.get_count() == 0) return;

        auto plMgr = playlist_manager::get();
        t_size baseIndex = plMgr->playlist_get_item_count(playlistIndex);
        plMgr->playlist_insert_items(playlistIndex, baseIndex, items, pfc::bit_array_false());
    } catch (...) {
        FB2K_console_formatter() << "[AlbumViewVanced] Error adding tracks to playlist";
    }
}

#pragma mark - Library callbacks

- (void)handleLibraryItemsAdded {
    [self scheduleLibraryRebuild];
}

- (void)handleLibraryItemsRemoved {
    [self scheduleLibraryRebuild];
}

- (void)handleLibraryItemsModified {
    [self scheduleLibraryRebuild];
}

- (void)dealloc {
    [_searchDebounceTimer invalidate];
    [_libraryRebuildDebounceTimer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end
