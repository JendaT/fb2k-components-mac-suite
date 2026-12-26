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
#import "SimPlaylistView+ListParts.h"
#import "../Core/AlbumArtCache.h"
#import "../Core/ArtPlatform.h"
#import "../Core/DecorationStore.h"
#include "../Core/OpenPathTimers.h"
#import "../Core/PlaylistLayoutModel.h"
#include "simplaylist/PlaylistRef.h"
#include "../Core/CoreNames.h"
#include "simplaylist/PlaylistViewportSession.h"
#include "../Core/ShutdownGate.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../Integration/DecorationCoordinator.h"
#include "../Integration/HostServices.h"
#include "../Integration/SdkPlaylistHost.h"
#include "Services.h"
#include "simplaylist/PanelCovers.h"
#include "simplaylist/fb2k/RowSources.h"
#if SIMPLAYLIST_PROBE
#import "../Integration/OpenPathProbe.h"
#endif

#include <optional>
#include <string>

@interface SimPlaylistRowProvider ()
- (BOOL)resolvePanelPlaylist:(t_size *)outPlaylist;
@end

namespace {

// The panel as its covers ask it. Weak: the panel's parts go before its provider does.
class JL_HIDDEN ProviderCovers final : public art::CoverView {
public:
    ProviderCovers(SimPlaylistRowProvider *rows, SimPlaylistView *view, const simplaylist::PlaylistViewportSession &session)
        : rows_(rows), view_(view), session_(session) {}

    std::optional<simplaylist::PlaylistRef> onScreen() const override { return session_.current(); }
    bool restorePending() const override { return session_.restorePending(); }
    std::optional<size_t> playlist() const override {
        t_size playlist = 0;
        return [rows_ resolvePanelPlaylist:&playlist] ? std::optional<size_t>(playlist) : std::nullopt;
    }
    std::optional<art::CoverTrack> track(size_t playlist, size_t index) const override {
        return simplaylist::coverTrackAt(playlist, index, simplaylist::hostQuitGate());
    }
    int pixels() const override { return view_.artPixels; }
    void prepare() override { [view_ prepareArt]; }
    void redraw() override { [view_ setNeedsDisplay:YES]; }
    bool redrawCovers() override {
        const NSRect column = view_.artColumnRectInView;
        [view_ setNeedsDisplayInRect:column];
        return !NSIsEmptyRect(column);
    }
    void markOutsideView() override { [view_ markArtColumnOutsideView]; }

private:
    __weak SimPlaylistRowProvider *rows_;
    __weak SimPlaylistView *view_;
    const simplaylist::PlaylistViewportSession &session_;
};

}  // namespace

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

    // Gone with -detach.
    std::unique_ptr<ProviderCovers> _coverView;
    std::unique_ptr<art::PanelCovers> _covers;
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

        // Never destroyed, as a panel's covers may be let go of at exit.
        static const auto *const clock = new std::shared_ptr<jl::Clock>(jl::makeClock());
        _coverView = std::make_unique<ProviderCovers>(self, view, *session);
        _covers = std::make_unique<art::PanelCovers>(art::PanelCovers::Host{
            *_coverView, simplaylist::coverSource(), simplaylist::hostExecutor(), **clock, simplaylist::hostQuitGate()});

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
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _covers.reset();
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
    if (_covers) _covers->withdraw();
}

// A draw can't be counted on to ask soon enough, or at all if nothing moved.
- (void)restoreDidEnd {
    [_view prepareArt];
    [_view setNeedsDisplay:YES];
}

#pragma mark - Album Art

- (NSImage *)playlistView:(SimPlaylistView *)view albumArtForGroupAtIndex:(NSInteger)playlistIndex {
    if (!_covers) return nil;
    const art::PanelCovers::Shown shown = _covers->shown(playlistIndex);
    return shown.placeholder ? [AlbumArtCache placeholderImage] : simplaylist::art::imageOf(shown.picture);
}

- (void)playlistView:(SimPlaylistView *)view
    prepareArtForGroupRange:(NSRange)groups
          visibleGroupRange:(NSRange)visibleGroups
           layoutGeneration:(uint64_t)layoutGeneration {
    if (!_covers) return;
    _covers->prepare({groups.location, NSMaxRange(groups)}, {visibleGroups.location, NSMaxRange(visibleGroups)},
                     view.layout.model.groupStarts(), layoutGeneration);
}

- (void)artDidChange:(NSNotification *)notification {
    if (!_covers) return;
    NSString *cover = notification.userInfo[SimPlaylistArtChangedKey];
    _covers->answered(cover ? std::optional<std::string>(cover.UTF8String) : std::nullopt);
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
    if (_covers) _covers->close();
}

- (void)probeArtForGroup:(NSInteger)group held:(BOOL *)outHeld noArt:(BOOL *)outNoArt {
    *outHeld = NO;
    *outNoArt = NO;
    const SharedList<int64_t> &starts = _view.layout.model.groupStarts();
    if (!_covers || !_view || group < 0 || group >= (NSInteger)starts.size()) return;
    const art::PanelCovers::Known known = _covers->known(starts[(size_t)group]);
    *outHeld = known.held;
    *outNoArt = known.none;
}

- (BOOL)probeArtPlanStale {
    return _covers && _covers->isPlanStale();
}

- (BOOL)probeArtSizeHolding {
    return _covers && _covers->isSizeHolding();
}

- (BOOL)probeArtRedrawScheduled {
    return _covers && _covers->isRedrawScheduled();
}

@end
#endif  // SIMPLAYLIST_PROBE
