//
//  SimPlaylistRowProvider.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistRowProvider.h. Moved from SimPlaylistController.mm: the Album Art part, the row decorations, the
//  column values, and the decorator coordinator's setup from -loadView.
//

// The view's data source: every method of SimPlaylistViewDataSource is @required, and one missing fails the build.
#pragma clang diagnostic error "-Wprotocol"

#import "SimPlaylistRowProvider.h"

#import "SimPlaylistColumnsController.h"
#import "SimPlaylistView.h"
#import "../Core/AlbumArtCache.h"
#include "simplaylist/ArtSize.h"
#include "simplaylist/ArtStore.h"
#import "../Core/DecorationStore.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/PlaylistRef.h"
#include "../Core/CoreNames.h"
#include "simplaylist/PlaylistViewportSession.h"
#include "../Core/ShutdownGate.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../Integration/DecorationCoordinator.h"
#include "../Integration/SdkPlaylistHost.h"
#if SIMPLAYLIST_PROBE
#import "../Integration/OpenPathProbe.h"
#endif

#include <optional>
#include <string>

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

@implementation SimPlaylistRowProvider {
    __weak SimPlaylistView *_view;
    __weak SimPlaylistColumnsController *_columns;
    std::shared_ptr<simplaylist::SdkPlaylistHost> _host;
    const simplaylist::PlaylistViewportSession *_session;
    BOOL (^_activePlaylist)(t_size *outPlaylist);
    t_size (^_textPlaylist)(void);  // nil: the active playlist
    // -detach has run: every hop, delayed perform, answer and decoration callback checks it.
    BOOL _detached;

    // Last row range handed to the coordinator; only newly entered rows are
    // index-mapped each draw. Reset on invalidation/mapping changes.
    NSRange _decorPreparedRange;

    // What this panel has told the art cache it wants, and what that was worked out from. 0 until it
    // first asks. See docs/ART_LOADING.md.
    uint64_t _artPanel;
    std::optional<ArtPlanInputs> _artPlan;
    NSSet<NSString *> *_artVisibleCovers;  // In view at that plan, whether they needed a load or not
    BOOL _artPlanStale;   // A draw found a key neither held nor wanted, so a new plan is on its way
    BOOL _artPanelClosed;
    simplaylist::art::ArtSizeHold _artSizeHold;  // Whether the size may ask yet
    BOOL _artRedrawScheduled;  // Album-art redraw batching flag (16 ms window)
}

- (instancetype)initWithView:(SimPlaylistView *)view
                     columns:(SimPlaylistColumnsController *)columns
                        host:(std::shared_ptr<simplaylist::SdkPlaylistHost>)host
                     session:(const simplaylist::PlaylistViewportSession *)session
              activePlaylist:(BOOL (^)(t_size *outPlaylist))activePlaylist
                textPlaylist:(t_size (^)(void))textPlaylist {
    self = [super init];
    if (self) {
        _view = view;
        _columns = columns;
        _host = std::move(host);
        _session = session;
        _activePlaylist = [activePlaylist copy];
        _textPlaylist = [textPlaylist copy];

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
            if (!strongSelf || strongSelf->_detached) return;
            strongSelf->_decorPreparedRange = NSMakeRange(NSNotFound, 0);
            // All of it: a provider's change is everywhere, a layer keeps what it drew, and a hidden panel has no
            // visible rect. What's out of view draws when it comes back, and nothing draws before that.
            [strongSelf->_view setNeedsDisplay:YES];
        }];
    }
    return self;
}

- (void)detach {
    _detached = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self closeArtPanel];
    // Unregister decorator provider callbacks
    [_decorationCoordinator shutdown];
    _view = nil;
    _columns = nil;
    _host.reset();
    _session = nullptr;
    _activePlaylist = nil;
    _textPlaylist = nil;
}

// The playlist the rows' text is formatted in: a bound panel's, through its block, or the active one, the expression every
// panel used before the seam.
- (t_size)textPlaylist {
    return _textPlaylist ? _textPlaylist() : playlist_manager::get()->get_active_playlist();
}

// The panel's gate, as its controller has it: NO once detached.
- (BOOL)resolvePanelPlaylist:(t_size *)outPlaylist {
    return _activePlaylist ? _activePlaylist(outPlaylist) : NO;
}

// The number the host has for the playlist on screen right now. -1 if there's none or it's gone. The same as
// SimPlaylistPanelSide::currentPlaylistIndex().
- (NSInteger)currentPlaylistIndex {
    if (!_session || !_host) return -1;
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    if (!current) return -1;
    const t_size index = _host->indexOf(*current);
    return index == SIZE_MAX ? -1 : (NSInteger)index;
}

#pragma mark - What the panel tells it

- (void)groupsChanged {
    [_decorationCoordinator noteGroupsChanged];
}

- (void)rowsReplaced {
    _decorPreparedRange = NSMakeRange(NSNotFound, 0);
}

// Incremental invalidation of the formatted values is in BACKLOG.md.
- (void)rowsMayHaveMoved {
    [_view clearFormattedValuesCache];
    [_columns invalidateQueueMap];
    [_decorationCoordinator noteIndexMappingChanged];
}

- (void)editFinished {
    [_view clearFormattedValuesCache];
    [_columns invalidateQueueMap];
    [_decorationCoordinator noteIndexMappingChanged];
    _decorPreparedRange = NSMakeRange(NSNotFound, 0);
}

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
    [_view clearFormattedValuesCache];
    [_view setNeedsDisplay:YES];
}

- (void)leftPlaylist {
    [self withdrawArtPlan];
}

// A draw can't be counted on to ask soon enough, or at all if nothing moved.
- (void)restoreDidEnd {
    [_view prepareArt];
    [_view setNeedsDisplay:YES];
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
- (NSImage *)playlistView:(SimPlaylistView *)view albumArtForGroupAtIndex:(NSInteger)playlistIndex {
    if (playlistIndex < 0) return nil;
    t_size activePlaylist;
    if (![self resolvePanelPlaylist:&activePlaylist]) return nil;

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
            __weak SimPlaylistRowProvider *weakSelf = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                SimPlaylistRowProvider *strongSelf = weakSelf;
                if (!strongSelf || strongSelf->_detached) return;
                [strongSelf->_view prepareArt];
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
    if (groups.length > 0 && ![self resolvePanelPlaylist:&activePlaylist]) return;

    SPL_BEGIN(art_plan);
    auto pm = playlist_manager::get();
    NSArray<NSNumber *> *starts = _view.groupStarts;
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
    if (_detached) return;
    [_view setNeedsDisplay:YES];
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
    if (_detached) return;
    [_view markArtColumnOutsideView];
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
    if (_detached) return;
    _artRedrawScheduled = NO;
    const NSRect column = _view.artColumnRectInView;
    SPL_MARK(art_redraw, NSIsEmptyRect(column) ? 0 : 1);
    [_view setNeedsDisplayInRect:column];
    // A hidden view has no visible rect, so that marked nothing, and coming back brings no draw of its own. All of
    // its column is outside the view, so -artDidChange: has it marked, and it draws once when the panel's back. Not
    // for a panel hidden since that answer, whose part in view wasn't outside it then, so that's marked here.
    if (NSIsEmptyRect(column)) [_view markArtColumnOutsideView];
}

#pragma mark - Column values

- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view columnValuesForIndex:(NSInteger)playlistIndex {
    // Runs per row in the draw path, so a plain try rather than a block per row. An
    // NSException lands in catch (...) too. The view caches the empty result, so a
    // throwing row isn't formatted and thrown again on every frame.
    try {
        // Lazy load column values for a track - only called when drawing visible rows
        t_size activePlaylist = [self textPlaylist];
        if (activePlaylist == SIZE_MAX) return nil;

        // The view caches this setting (refreshed on settings-changed notification);
        // avoid a configStore round-trip per formatted row.
        return [_columns valuesForIndex:playlistIndex
                             inPlaylist:activePlaylist
                             queueStyle:_view.queueDisplayStyle];
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[SimPlaylist] Column formatting failed: " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Column formatting failed: unknown exception";
    }
    return @[];
}

#pragma mark - Rows text

// The Rows style's title, artist and column texts (p6-design Y5, K3), in the column values' shape: the panel's text
// playlist (the active one, or a bound panel's), a plain try, and on a throw an answer the view caches, so a throwing row
// isn't formatted and thrown again on every frame: no strings at all, and the view takes one that isn't there as empty.
- (NSArray<NSString *> *)playlistView:(SimPlaylistView *)view rowsTextForIndex:(NSInteger)playlistIndex {
    try {
        t_size activePlaylist = [self textPlaylist];
        if (activePlaylist == SIZE_MAX) return nil;
        return [_columns rowsTextForIndex:playlistIndex inPlaylist:activePlaylist queueStyle:_view.queueDisplayStyle];
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[SimPlaylist] Rows text formatting failed: " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Rows text formatting failed: unknown exception";
    }
    return @[];
}

#pragma mark - Row decorations

// Cache-only lookups: the store is populated asynchronously by the prepare
// pass; unresolved rows render undecorated and repaint on invalidation.
// These are only reached when a decorator provider exists (view guard).

- (RowDecoration *)playlistView:(SimPlaylistView *)view rowDecorationForIndex:(NSInteger)playlistIndex {
    return [_decorationCoordinator.store decorationForIndex:playlistIndex];
}

- (GroupDecoration *)playlistView:(SimPlaylistView *)view groupDecorationForGroup:(NSInteger)groupIndex {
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

// Grid's captions and open header, and List's badges in header style 3 (the view's doc comment): each detected group
// prepared as a header row's is above. No prepared range is kept: the coordinator passes over a group it has resolved or
// has in flight, so a draw that asks again costs a lookup a group, and a change that clears the group decorations needs
// nothing here.
- (void)playlistView:(SimPlaylistView *)view prepareDecorationsForGroupRange:(NSRange)groupRange {
    if (!_decorationCoordinator) return;
    const NSInteger current = [self currentPlaylistIndex];
    if (current < 0) return;

    NSArray<NSNumber *> *groupStarts = view.groupStarts;
    NSArray<NSString *> *groupHeaders = view.groupHeaders;
    const NSInteger itemCount = view.itemCount;
    const NSInteger groupCount = (NSInteger)groupStarts.count;
    if (groupRange.location >= (NSUInteger)groupCount) return;
    const NSInteger last = MIN((NSInteger)NSMaxRange(groupRange), groupCount);
    for (NSInteger groupIndex = (NSInteger)groupRange.location; groupIndex < last; groupIndex++) {
        if (![view isGroupDetected:groupIndex]) continue;
        const NSInteger start = [groupStarts[groupIndex] integerValue];
        const NSInteger end = groupIndex + 1 < groupCount ? [groupStarts[groupIndex + 1] integerValue] : itemCount;
        NSString *header = groupIndex < (NSInteger)groupHeaders.count ? groupHeaders[groupIndex] : @"";
        SPL_NOTE_GROUP_PREPARE(view, groupIndex);
        [_decorationCoordinator prepareGroup:groupIndex
                                      header:header
                                  indexRange:NSMakeRange(start, end - start)
                                  inPlaylist:(t_size)current];
    }
}

@end

#if SIMPLAYLIST_PROBE
@implementation SimPlaylistRowProvider (OpenPathProbe)

- (void)probeDetachFromHost {
    [[NSNotificationCenter defaultCenter] removeObserver:self name:SimPlaylistArtChangedNotification object:nil];
    [self closeArtPanel];
}

- (void)probeArtForGroup:(NSInteger)group held:(BOOL *)outHeld noArt:(BOOL *)outNoArt {
    *outHeld = NO;
    *outNoArt = NO;
    NSArray<NSNumber *> *starts = _view.groupStarts;
    t_size playlist = 0;
    if (group < 0 || group >= (NSInteger)starts.count || ![self resolvePanelPlaylist:&playlist]) return;
    metadb_handle_ptr handle;
    if (!playlist_manager::get()->playlist_get_item_handle(handle, playlist, (t_size)starts[group].integerValue)) return;
    const char *path = handle->get_path();
    // No plan asks for these, and a draw has nothing else for them.
    if (isRemotePath(path) || ![NSString stringWithUTF8String:path]) {
        *outNoArt = YES;
        return;
    }
    AlbumArtCache *cache = [AlbumArtCache sharedCache];
    const int pixels = _view.artPixels;
    const std::string cover = simplaylist::art::artStoreKey(path, handle->get_subsong_index());
    // By what a draw does: see playlistView:albumArtForGroupAtIndex:
    *outHeld = [cache cachedImageForKey:simplaylist::art::artSizeKey(cover, pixels)] != nil ||
               (![cache hasConfirmedNoArtForCover:cover] && [cache standInImageForCover:cover pixels:pixels] != nil);
    *outNoArt = !*outHeld && [cache hasNoImageForCover:cover];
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
