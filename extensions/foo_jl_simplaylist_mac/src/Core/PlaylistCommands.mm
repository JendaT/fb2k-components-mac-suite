//
//  PlaylistCommands.mm
//  foo_simplaylist_mac
//
//  See PlaylistCommands.h.
//

#import "PlaylistCommands.h"

#include "simplaylist/DragSourceCheck.h"
#import "ImportURLString.h"
#include "OpenPathTimers.h"
#include "simplaylist/PlaylistActionPlan.h"
#include "simplaylist/ReorderPlanner.h"
#include "CoreNames.h"

#include <algorithm>
#include <cstdint>
#include <numeric>
#include <string>
#include <type_traits>
#include <utility>
#include <vector>

using simplaylist::DragCapture;
using simplaylist::FocusEchoAction;
using simplaylist::FocusEchoPushes;
using simplaylist::FocusPusher;
using simplaylist::IndexRange;
using simplaylist::InsertionPoint;
using simplaylist::LocalDropAction;
using simplaylist::LockFilter;
using simplaylist::PlaylistEditHost;
using simplaylist::PlaylistRef;
using simplaylist::QueueSnapshotPtr;
using simplaylist::TrackList;
using simplaylist::TrackListPtr;

// An index set's indices below itemCount, as runs: from its ranges, O(ranges). Indices past the end are left out.
static std::vector<IndexRange> runsWithin(NSIndexSet *indices, size_t itemCount) {
    __block std::vector<IndexRange> runs;
    [indices enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
        if (range.location >= itemCount) {
            *stop = YES;
            return;
        }
        runs.push_back({range.location, std::min<size_t>(NSMaxRange(range), itemCount)});
    }];
    return runs;
}

// Ascending indices, one a track, as runs.
static std::vector<IndexRange> runsOfSorted(const std::vector<size_t> &indices) {
    std::vector<IndexRange> runs;
    for (size_t index : indices) {
        if (!runs.empty() && runs.back().end == index) {
            runs.back().end = index + 1;
        } else {
            runs.push_back({index, index + 1});
        }
    }
    return runs;
}

// A drop's index as the host takes it: before the track there, or at the end (nullopt) when it's negative.
static InsertionPoint insertionPoint(NSInteger insertionIndex) {
    return insertionIndex >= 0 ? InsertionPoint((size_t)insertionIndex) : std::nullopt;
}

// True if the playlist holds tracks's k-th track at positions[k], for every k, by identity (allStillInPlace,
// DragSourceCheck.h). One read of every place, which is null when the playlist is gone or a place is past its end.
static bool tracksInPlace(PlaylistEditHost &host, const PlaylistRef &ref, const std::vector<size_t> &positions,
                          const TrackList &tracks) {
    if (positions.size() != tracks.count()) return false;
    const TrackListPtr now = host.tracksAt(ref, positions);
    if (!now) return false;
    return simplaylist::allStillInPlace(positions, host.itemCount(ref), [&](size_t k, size_t) {
        return now->identity(k) == tracks.identity(k);
    });
}

@implementation SimPlaylistDragCapture {
    DragCapture _capture;
}

- (instancetype)initWithCapture:(DragCapture)capture {
    self = [super init];
    if (self) _capture = std::move(capture);
    return self;
}

- (const DragCapture &)capture {
    return _capture;
}

@end

// The focus index a panel last pushed to the host in each playlist, and the panel's commands that pushed it, for
// telling the echo apart in -focusEchoFor:inPlaylist: (D208). Set at the push, cleared by the first focus change there
// that differs. One value a playlist and no count of pending echoes: a count stays pending when a push fires no
// callback, and then swallows the next external change. The pusher by a number no other commands are ever given, so a
// closed panel can't match a new panel allocated at the same address. Made once and never destroyed, so nothing at exit
// tears it down under a late call. Main thread only.
static FocusEchoPushes &focusPushes() {
    static FocusEchoPushes *pushes = new FocusEchoPushes();
    return *pushes;
}

// The last number given to commands as their pusher. Main thread only, as commands are made there.
static FocusPusher g_lastFocusPusher = simplaylist::kNoFocusPusher;

// A track as a press holds it, to know it again after the playlist changes: the playlist and the track, one of the
// host's own lists. Opaque to the view, which only compares two.
@interface PlaylistPressedTrack : NSObject {
@public
    PlaylistRef ref;
    TrackListPtr track;  // one track
}
@end

@implementation PlaylistPressedTrack
- (BOOL)isEqual:(id)other {
    if (other == self) return YES;
    if (![other isKindOfClass:[PlaylistPressedTrack class]]) return NO;
    const PlaylistPressedTrack *pressed = (PlaylistPressedTrack *)other;
    return pressed->ref == ref && pressed->track->identity(0) == track->identity(0);
}
- (NSUInteger)hash {
    return simplaylist::PlaylistRefHash()(ref) ^ (NSUInteger)track->identity(0);
}
@end

@implementation PlaylistCommands {
    std::shared_ptr<simplaylist::PlaylistEditHost> _host;
    std::optional<PlaylistRef> (^_playlist)(void);
    std::optional<PlaylistRef> (^_target)(void);  // nil: the active playlist
    void (^_hop)(dispatch_block_t);
    void (^_log)(NSString *);
    FocusPusher _pusher;
    // This panel's header sort while its order is out (P9-D11), and the number of the latest one asked for: an answer
    // with an older number was cancelled for a newer one.
    simplaylist::SortJobPtr _sortJob;
    uint64_t _sortSerial;
}

- (void)dealloc {
    // Its answer then finds these commands gone and does nothing.
    if (_sortJob) _sortJob->cancel();
}

- (instancetype)initWithHost:(std::shared_ptr<simplaylist::PlaylistEditHost>)host
                    playlist:(std::optional<PlaylistRef> (^)(void))playlist
                         hop:(void (^)(dispatch_block_t))hop
                         log:(void (^)(NSString *))log {
    return [self initWithHost:std::move(host) playlist:playlist target:nil hop:hop log:log];
}

- (instancetype)initWithHost:(std::shared_ptr<simplaylist::PlaylistEditHost>)host
                    playlist:(std::optional<PlaylistRef> (^)(void))playlist
                      target:(std::optional<PlaylistRef> (^)(void))target
                         hop:(void (^)(dispatch_block_t))hop
                         log:(void (^)(NSString *))log {
    self = [super init];
    if (self) {
        _host = std::move(host);
        _playlist = [playlist copy];
        _target = [target copy];
        _pusher = ++g_lastFocusPusher;
        if (hop) {
            _hop = [hop copy];
        } else {
            _hop = ^(dispatch_block_t block) {
                dispatch_async(dispatch_get_main_queue(), block);
            };
        }
        _log = [log copy];
    }
    return self;
}

// The panel's playlist: the target's, or with none the active one, as every read here was before the seam (D205).
- (std::optional<PlaylistRef>)panelPlaylist {
    return _target ? _target() : _host->activePlaylist();
}

- (std::optional<PlaylistRef>)gatedPlaylist {
    const std::optional<PlaylistRef> current = _playlist();
    if (!current) return std::nullopt;
    if ([self panelPlaylist] != current) return std::nullopt;
    return current;
}

#pragma mark - The selection push

- (void)pushSelection:(NSIndexSet *)indices focusAfterHop:(NSInteger (^)(void))focus {
    // Copy indices and capture the playlist for the hop.
    NSIndexSet *indicesCopy = [indices copy];
    // The indices belong to the playlist on screen, which can trail the active
    // one; pushing them into a different playlist would select arbitrary rows
    // there.
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated) return;

    const size_t itemCount = _host->itemCount(*gated);
    if (itemCount == 0) return;
    const PlaylistRef selectedIn = *gated;
    NSInteger (^focusAfterHop)(void) = [focus copy];

    // Deferred one runloop turn (host calls must be on the main thread)
    __weak PlaylistCommands *weakSelf = self;
    _hop(^{
        // Re-validate after the hop: a switch or an add/remove in between means
        // the captured indices no longer name the same tracks. A tab moving doesn't
        // change that, so the playlist is looked up again by ref.
        PlaylistCommands *strongSelf = weakSelf;
        if (!strongSelf) return;
        const std::optional<PlaylistRef> still = [strongSelf gatedPlaylist];
        if (!still || *still != selectedIn || strongSelf->_host->itemCount(selectedIn) != itemCount) return;

        // The new selection as runs, from the index set's ranges: O(ranges).
        // Indices past the end are left out.
        const std::vector<IndexRange> runs = runsWithin(indicesCopy, itemCount);

        // Push focus with the selection, or the next rebuild reads the host's
        // old focus back over the view's. Read after the hop, not before it:
        // Cmd+click sets focus only after notifying.
        const NSInteger focusIndex = focusAfterHop();
        if (focusIndex >= 0 && (size_t)focusIndex < itemCount &&
            strongSelf->_host->focusItem(selectedIn) != std::optional<size_t>((size_t)focusIndex)) {
            focusPushes().pushed(selectedIn, focusIndex, strongSelf->_pusher);
            strongSelf->_host->setFocusItem(selectedIn, (size_t)focusIndex);
        }

        strongSelf->_host->setSelection(selectedIn, runs);
    });
}

#pragma mark - The focus echo

- (FocusEchoAction)focusEchoFor:(NSInteger)to inPlaylist:(const std::optional<PlaylistRef> &)ref {
    // From outside: panels later in this fan-out then see nothing pushed there, which they treat the same way.
    if (!ref) return simplaylist::focusEchoAction(simplaylist::kNoPushedFocus, false, to);
    return focusPushes().actionFor(*ref, _pusher, to);
}

- (FocusEchoAction)focusEchoFor:(NSInteger)to {
    return [self focusEchoFor:to inPlaylist:_playlist()];
}

+ (void)forgetPushedFocusIn:(const std::optional<PlaylistRef> &)ref {
    if (ref) focusPushes().forget(*ref);
}

+ (void)forgetPushedFocus {
    focusPushes().forgetAll();
}

#pragma mark - The press

// The track at that index in the playlist on screen, only while it's the active one, as a user action's rows are
// only that playlist's then. At a rebuild that's a switch the playlist on screen isn't active any more, so a press
// held across it goes.
- (id)pressedTrackAt:(NSInteger)playlistIndex {
    if (playlistIndex < 0) return nil;
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated) return nil;
    TrackListPtr track = _host->tracksAt(*gated, {(size_t)playlistIndex});
    if (!track || track->count() != 1) return nil;
    PlaylistPressedTrack *pressed = [[PlaylistPressedTrack alloc] init];
    pressed->ref = *gated;
    pressed->track = std::move(track);
    return pressed;
}

#pragma mark - The host's selection and focus

- (NSMutableIndexSet *)hostSelection {
    const std::optional<PlaylistRef> playlist = [self panelPlaylist];
    if (!playlist) return nil;
    // One run a stretch of selected tracks, so select-all on a large playlist
    // is one addIndexesInRange: and not one message per selected index.
    NSMutableIndexSet *selection = [NSMutableIndexSet indexSet];
    for (const IndexRange &run : _host->selection(*playlist)) {
        [selection addIndexesInRange:NSMakeRange((NSUInteger)run.begin, (NSUInteger)(run.end - run.begin))];
    }
    return selection;
}

- (NSInteger)hostFocus {
    const std::optional<PlaylistRef> playlist = [self panelPlaylist];
    if (!playlist) return -1;
    const std::optional<size_t> focus = _host->focusItem(*playlist);
    return focus ? (NSInteger)*focus : -1;
}

#pragma mark - Undo and redo

// The panel's playlist: with no target the active one, as the SDK's activeplaylist_undo_restore and
// activeplaylist_redo_restore take it; a bound panel's own by identity (D206).
- (void)undoPanelPlaylist {
    if (const std::optional<PlaylistRef> playlist = [self panelPlaylist]) _host->undoRestore(*playlist);
}

- (void)redoPanelPlaylist {
    if (const std::optional<PlaylistRef> playlist = [self panelPlaylist]) _host->redoRestore(*playlist);
}

#pragma mark - Play, queue and remove

- (void)log:(NSString *)line {
    if (_log) _log(line);
}

- (void)activateIndex:(NSInteger)playlistIndex preserveQueue:(BOOL)preserveQueue {
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated) return;
    if (playlistIndex < 0) return;  // Header row or invalid
    const PlaylistRef ref = *gated;
    // D216: the playlist's role decides, whichever panel shows it. None in mode 0, with nothing read.
    const bool fromBrowser = _host->roleOf(ref) == simplaylist::PlaylistRole::Browser;
    [self play:(size_t)playlistIndex in:ref fromBrowser:fromBrowser preserveQueue:preserveQueue];
}

// The play past the gate: in the router's Browser its fork into Now Playing, elsewhere the host's default action. The
// queue save and replay wrap either, unchanged: the fork's start in Now Playing flushes the queue as the default action
// does, and comes first, as the fork is made directly (D213). A fork the router didn't run (a place past the Browser's
// end, no Now Playing, one locked) started nothing, so nothing flushed the queue and the replay, which only appends,
// would queue every entry a second time: it's skipped then.
- (void)play:(size_t)index in:(const PlaylistRef &)ref fromBrowser:(bool)fromBrowser preserveQueue:(BOOL)preserveQueue {
    if (preserveQueue && _host->queueCount() > 0) {
        // Save queue, play track (flushes queue), restore queue next run loop
        const QueueSnapshotPtr savedQueue = _host->saveQueue();

        if (![self startPlay:index in:ref fromBrowser:fromBrowser]) return;

        // Restore after default action's async flush completes. Playlists can
        // change in between: the snapshot checks each saved place again. It
        // needs no panel, so the hop holds only it.
        _hop(^{
            savedQueue->replay();
        });
    } else {
        [self startPlay:index in:ref fromBrowser:fromBrowser];
    }
}

// NO only for a fork the router didn't run. The default action reports nothing and counts as made, as it always has.
- (BOOL)startPlay:(size_t)index in:(const PlaylistRef &)ref fromBrowser:(bool)fromBrowser {
    if (fromBrowser) return _host->playFromBrowser(ref, index);
    _host->executeDefaultAction(ref, index);
    return YES;
}

- (void)playPauseWithFocus:(NSInteger)focus selection:(NSIndexSet *)selection preserveQueue:(BOOL)preserveQueue {
    if (_host->browsingOn()) {
        const std::optional<PlaylistRef> gated = [self gatedPlaylist];
        // Read in this order, each only when the one before holds: the role reads every playlist's tag.
        if (gated && _host->roleOf(*gated) == simplaylist::PlaylistRole::Browser && !_host->isPlaying()) {
            const size_t count = _host->itemCount(*gated);
            // An empty Browser has no first track to play: the toggle, as Space always was.
            if (count > 0) {
                size_t index = 0;
                if (focus >= 0 && (size_t)focus < count) {
                    index = (size_t)focus;
                } else if (selection.count > 0 && selection.firstIndex < count) {
                    index = selection.firstIndex;
                }
                [self play:index in:*gated fromBrowser:true preserveQueue:preserveQueue];
                return;
            }
        }
    }
    _host->togglePlayPause();
}

- (void)queueIndices:(NSIndexSet *)indices {
    if (indices.count == 0) return;
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated) return;
    const PlaylistRef ref = *gated;
    // The view selection can be stale relative to the playlist - skip
    // out-of-range indices, matching the other selection consumers.
    const size_t itemCount = _host->itemCount(ref);
    if (_host->roleOf(ref) != simplaylist::PlaylistRole::None) {
        // D223: Browser and Now Playing are replaced under position entries, so their tracks go in by handle, in one
        // call, in ascending order. None in mode 0, with nothing read.
        __block std::vector<size_t> positions;
        [indices enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
            if (idx >= itemCount) {
                *stop = YES;
                return;
            }
            positions.push_back((size_t)idx);
        }];
        if (!positions.empty()) _host->queueTracks(ref, positions);
        return;
    }
    [indices enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        if (idx < itemCount) {
            self->_host->queueItem(ref, (size_t)idx);
        }
    }];
}

#pragma mark - Show in Browser

// The playlist Show takes its tracks from, when Show applies: the gated one, unless it's the Browser. Read in this order,
// each only when the one before holds: in mode 0 nothing past the mode, and the role reads every playlist's tag.
- (std::optional<PlaylistRef>)showSource {
    if (!_host->browsingOn()) return std::nullopt;
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated || _host->roleOf(*gated) == simplaylist::PlaylistRole::Browser) return std::nullopt;
    return gated;
}

- (BOOL)mayShowInBrowser {
    return [self showSource].has_value();
}

- (BOOL)showsBrowser {
    if (!_host->browsingOn()) return NO;
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    return gated && [self isBrowser:*gated];
}

// The router's Browser, its resolved owner with Browsing on: None in mode 0, with nothing read past the mode.
- (BOOL)isBrowser:(const PlaylistRef &)ref {
    return _host->roleOf(ref) == simplaylist::PlaylistRole::Browser;
}

- (BOOL)showIndices:(NSIndexSet *)indices {
    const std::optional<PlaylistRef> source = [self showSource];
    if (!source || indices.count == 0) return NO;
    // The view's selection can be stale against the playlist: places past the end are left out, ascending, in one call.
    const size_t itemCount = _host->itemCount(*source);
    __block std::vector<size_t> positions;
    [indices enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        if (idx >= itemCount) {
            *stop = YES;
            return;
        }
        positions.push_back((size_t)idx);
    }];
    if (positions.empty()) return NO;
    return _host->show(*source, positions);
}

// Removal is performed directly against the playlist (reliable across UI ports); the view's selection is also
// committed to the host first so foobar2000's own "Edit / Selection / Remove" command and its shortcut operate on
// exactly the same tracks when invoked.
- (void)removeIndices:(nullable NSIndexSet *)indices {
    // Empty selection: nothing to remove, so no selection push and no undo point.
    if (indices.count == 0) return;

    // The indices are row numbers in the playlist on screen. If the active
    // playlist has moved on and the panel has not caught up yet, removing them
    // from the active one would delete unrelated tracks from another playlist.
    const std::optional<PlaylistRef> committing = [self gatedPlaylist];
    if (!committing) return;

    // S43, K1: no track leaves the Browser this way. Before the selection push, so nothing at all happens.
    if ([self isBrowser:*committing]) return;

    // Keep the host's active-playlist selection in sync with what's highlighted
    // (the view normally syncs one hop later) so the native
    // "Edit / Selection / Remove" command targets the same tracks.
    _host->setSelection(*committing, runsWithin(indices, _host->itemCount(*committing)));

    // Gated again, as the removal always was after that commit.
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated) return;
    const PlaylistRef ref = *gated;

    // Check if playlist is locked
    if (!simplaylist::lockAllows(_host->lockMask(ref), simplaylist::LockFilter::Remove)) {
        [self log:@"[SimPlaylist] Cannot remove items - playlist is locked"];
        return;
    }

    // Create undo point
    _host->undoBackup(ref);

    // What goes and where focus lands, planned from the selected playlist indices
    // (not row indices) by core/simplaylist/PlaylistActionPlan (pure, unit-tested). The view
    // selection can be stale relative to the playlist: out-of-range entries are
    // not removed, and every count comes from what is in range.
    const size_t itemCount = _host->itemCount(ref);
    static_assert(std::is_same<NSUInteger, size_t>::value, "an index set's indices go into a size_t vector");
    std::vector<size_t> selected(indices.count);
    [indices getIndexes:selected.data() maxCount:selected.size() inIndexRange:nil];
    const simplaylist::RemovalPlan plan = simplaylist::planRemoval(itemCount, selected);
    if (plan.removed == 0) return;

    // The focus set below can equal the last pushed index, and it has to read as
    // external so the list scrolls to it.
    [PlaylistCommands forgetPushedFocusIn:ref];

    // Remove items
    _host->removeItems(ref, plan.runs);

    // Set focus to the planned position (also selects it); none if nothing is left
    if (plan.focus) {
        _host->setFocusItem(ref, *plan.focus);
        // Select only the focused item
        _host->setSelection(ref, {{*plan.focus, *plan.focus + 1}});
    }
}

#pragma mark - Sort, reverse and randomize

- (PlaylistSortMenu)sortMenu {
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated) return PlaylistSortMenuHidden;
    if (_host->itemCount(*gated) < 2) return PlaylistSortMenuHidden;  // nothing to order
    // A lock that forbids reordering (for example an autoplaylist) makes every
    // entry a no-op, so show them disabled rather than fail silently.
    return simplaylist::lockAllows(_host->lockMask(*gated), simplaylist::LockFilter::Reorder) ? PlaylistSortMenuEnabled
                                                                                               : PlaylistSortMenuDisabled;
}

- (void)sortPattern:(nullable NSString *)pattern selectionOnly:(BOOL)selectionOnly {
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated) return;
    const PlaylistRef ref = *gated;
    // Each sort is one undoable step, like the host's own.
    _host->undoBackup(ref);

    if (!pattern) {
        // A null pattern is the SDK's documented randomize.
        _host->sortByFormat(ref, nullptr, selectionOnly);
    } else if (pattern.length) {
        _host->sortByFormat(ref, pattern.UTF8String, selectionOnly);
    }
}

- (void)reverseSelectionOnly:(BOOL)selectionOnly {
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated) return;
    const PlaylistRef ref = *gated;
    // Each sort is one undoable step, like the host's own.
    _host->undoBackup(ref);

    const size_t count = _host->itemCount(ref);
    std::vector<size_t> positions;
    if (selectionOnly) {
        for (const IndexRange &run : _host->selection(ref)) {
            for (size_t i = run.begin; i < run.end; i++) positions.push_back(i);
        }
    } else {
        positions.resize(count);
        for (size_t i = 0; i < count; i++) positions[i] = i;
    }
    const std::vector<size_t> order = simplaylist::planReverse(count, positions);
    _host->reorderItems(ref, order);
}

#pragma mark - A column header's sort

- (simplaylist::ColumnSortState)columnSortState {
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated || _host->itemCount(*gated) < 2) return simplaylist::ColumnSortState::Hidden;
    return simplaylist::lockAllows(_host->lockMask(*gated), LockFilter::Reorder) ? simplaylist::ColumnSortState::Enabled
                                                                                : simplaylist::ColumnSortState::Disabled;
}

- (BOOL)columnSortRunning {
    return _sortJob != nullptr;
}

// Its answer, whatever it brings, then has an older number than the latest, and is Cancelled.
- (void)cancelColumnSort {
    if (!_sortJob) return;
    const simplaylist::SortJobPtr running = std::move(_sortJob);
    _sortJob.reset();
    _sortSerial++;
    running->cancel();
}

- (void)sortPanelPlaylistByPattern:(NSString *)pattern
                        descending:(BOOL)descending
                        completion:(void (^)(ColumnSortResult))completion {
    [self sortPanelPlaylistByPattern:pattern descending:descending willReorder:nil completion:completion];
}

- (void)sortPanelPlaylistByPattern:(NSString *)pattern
                        descending:(BOOL)descending
                       willReorder:(void (^)(void))willReorder
                        completion:(void (^)(ColumnSortResult))completion {
    void (^finish)(ColumnSortResult) = ^(ColumnSortResult result) {
        if (completion) completion(result);
    };
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated) {
        finish(ColumnSortResultGone);
        return;
    }
    const PlaylistRef ref = *gated;
    if (!simplaylist::lockAllows(_host->lockMask(ref), LockFilter::Reorder)) {
        finish(ColumnSortResultRefused);
        return;
    }
    SPL_BEGIN(sort_snapshot);
    const TrackListPtr snapshot = _host->allTracks(ref);
    SPL_END(sort_snapshot, (int32_t)(snapshot ? snapshot->count() : 0));
    if (!snapshot) {
        finish(ColumnSortResultGone);
        return;
    }
    if (snapshot->count() < 2) {
        finish(ColumnSortResultAlreadyInOrder);
        return;
    }
    [self cancelColumnSort];
    const uint64_t serial = ++_sortSerial;
    __weak PlaylistCommands *weakSelf = self;
    // Kept until the order is back, a later turn: copied off the caller's stack.
    void (^beforeReorder)(void) = [willReorder copy];
    _sortJob = _host->startSortOrder(
        snapshot, std::string(pattern.UTF8String ?: ""), descending,
        [weakSelf, serial, ref, snapshot, beforeReorder, finish](std::optional<std::vector<size_t>> order) {
            PlaylistCommands *strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf sortOrderCame:std::move(order)
                               serial:serial
                                  ref:ref
                             snapshot:snapshot
                          willReorder:beforeReorder
                               finish:finish];
        });
    if (!_sortJob) finish(ColumnSortResultNoPattern);
}

// Step 5 and 6 of -sortPanelPlaylistByPattern:descending:completion:, on main, once the order is back.
- (void)sortOrderCame:(std::optional<std::vector<size_t>>)order
               serial:(uint64_t)serial
                  ref:(const PlaylistRef &)ref
             snapshot:(const TrackListPtr &)snapshot
          willReorder:(void (^)(void))willReorder
               finish:(void (^)(ColumnSortResult))finish {
    if (serial != _sortSerial) {
        finish(ColumnSortResultCancelled);
        return;
    }
    _sortJob.reset();
    if (!order) {
        finish(ColumnSortResultCancelled);
        return;
    }
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated || *gated != ref) {
        finish(ColumnSortResultGone);
        return;
    }
    SPL_BEGIN(sort_apply);
    const ColumnSortResult result = [self applySortOrder:*order ref:ref snapshot:*snapshot willReorder:willReorder];
    SPL_END(sort_apply, (int32_t)result, (int32_t)snapshot->count());
    finish(result);
}

- (ColumnSortResult)applySortOrder:(const std::vector<size_t> &)order
                               ref:(const PlaylistRef &)ref
                          snapshot:(const TrackList &)snapshot
                       willReorder:(void (^)(void))willReorder {
    const TrackListPtr now = _host->allTracks(ref);
    bool same = now && now->count() == snapshot.count() && order.size() == snapshot.count();
    for (size_t i = 0; same && i < snapshot.count(); i++) same = now->identity(i) == snapshot.identity(i);
    if (!same) {
        [self log:@"[SimPlaylist] Sort dropped: the playlist changed while sorting"];
        return ColumnSortResultDropped;
    }
    if (!simplaylist::lockAllows(_host->lockMask(ref), LockFilter::Reorder)) return ColumnSortResultRefused;
    if (simplaylist::isIdentityOrder(order)) return ColumnSortResultAlreadyInOrder;
    _host->undoBackup(ref);
    if (willReorder) willReorder();
    SPL_BEGIN(sort_reorder);
    const bool reordered = _host->reorderItems(ref, order);
    SPL_END(sort_reorder, reordered ? 1 : 0, (int32_t)order.size());
    return reordered ? ColumnSortResultSorted : ColumnSortResultRefused;
}

#pragma mark - Local drags

- (SimPlaylistDragCapture *)captureIndices:(NSIndexSet *)indices {
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated) return nil;
    const size_t itemCount = _host->itemCount(*gated);

    DragCapture capture;
    capture.source = gated;
    capture.indices.reserve(indices.count);
    for (NSUInteger idx = indices.firstIndex; idx != NSNotFound; idx = [indices indexGreaterThanIndex:idx]) {
        if (idx < itemCount) capture.indices.push_back(idx);
    }
    if (capture.indices.empty()) return nil;
    capture.tracks = _host->tracksAt(*gated, capture.indices);
    if (!capture.tracks || capture.tracks->count() == 0) return nil;
    return [[SimPlaylistDragCapture alloc] initWithCapture:std::move(capture)];
}

- (BOOL)dragIndicesNameActivePlaylist {
    // No target: today's payload, whatever is active.
    if (!_target) return YES;
    const std::optional<PlaylistRef> current = _playlist();
    return current && current == _host->activePlaylist();
}

- (void)receiveCapture:(SimPlaylistDragCapture *)box atInsertionIndex:(NSInteger)insertionIndex move:(BOOL)move {
    const DragCapture &capture = box.capture;
    if (!capture.tracks || capture.tracks->count() == 0) return;

    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated) return;
    const PlaylistRef dest = *gated;

    // The playlist the tracks came from, by identity: by the drop a number may name another playlist.
    const bool samePlaylist = (capture.source == dest);
    const InsertionPoint at = insertionPoint(insertionIndex);

    // S43, K1: a Move between the Browser and another playlist copies. The roles are read for such a Move alone.
    const bool crosses = move && !samePlaylist;
    const bool fromBrowser = crosses && capture.source && [self isBrowser:*capture.source];
    const bool intoBrowser = crosses && [self isBrowser:dest];
    const LocalDropAction action =
        simplaylist::planLocalDrop(move, samePlaylist, _host->lockMask(dest), fromBrowser, intoBrowser);
    if (action == LocalDropAction::Nothing) return;  // A Move a reorder lock refuses (D36)
    if (action == LocalDropAction::Reorder) {
        if (tracksInPlace(*_host, dest, capture.indices, *capture.tracks)) {
            [self reorderIndices:capture.indices inPlaylist:dest at:at];
            return;
        }
        // The indices would now move other tracks. Copy what was dragged instead.
        [self log:@"[SimPlaylist] source changed during the drag; tracks copied, not moved"];
    }

    const std::optional<size_t> first = [self insertTracks:*capture.tracks intoPlaylist:dest at:at];
    if (!first) return;  // Nothing went in, so nothing may come out.

    if (action == LocalDropAction::InsertThenRemove) {
        [self removeMoved:capture insertedInto:dest at:*first];
    } else if (fromBrowser || intoBrowser) {
        [self log:@"[SimPlaylist] nothing is moved out of or into the Browser; tracks copied, not moved"];
    }
}

// Moves the tracks at sources (ascending, all in range) to before at, or to the end: the permutation planned by
// core/simplaylist/ReorderPlanner (pure, unit-tested).
- (void)reorderIndices:(const std::vector<size_t> &)sources inPlaylist:(const PlaylistRef &)ref at:(InsertionPoint)at {
    const size_t itemCount = _host->itemCount(ref);
    const size_t destIndex = simplaylist::resolveInsertion(at, itemCount);

    const std::vector<size_t> order = simplaylist::planReorder(itemCount, sources, destIndex);
    const size_t adjustedDest = simplaylist::adjustedReorderDestination(sources, destIndex);

    _host->undoBackup(ref);
    if (!_host->reorderItems(ref, order)) {
        [self log:[NSString stringWithFormat:@"[SimPlaylist] Reordering %zu dropped tracks failed", sources.size()]];
        return;
    }

    // Set focus and selection to the moved items at their new position
    _host->setFocusItem(ref, adjustedDest);
    _host->setSelection(ref, {{adjustedDest, adjustedDest + sources.size()}});
}

// Inserts the captured tracks before at, or at the end, and selects them. No re-import, so order and subsongs stay
// exact. The first inserted index, or nullopt if nothing went in.
- (std::optional<size_t>)insertTracks:(const TrackList &)tracks intoPlaylist:(const PlaylistRef &)ref at:(InsertionPoint)at {
    if (!simplaylist::lockAllows(_host->lockMask(ref), LockFilter::Add)) {
        [self log:@"[SimPlaylist] Playlist drop: destination is locked"];
        return std::nullopt;
    }
    return [self addTracks:tracks toPlaylist:ref at:at];
}

// The insert, once its lock check has passed: an undo point, the selection cleared, the tracks inserted before at, or
// at the end, and selected, and the first focused. The first inserted index, or nullopt if nothing went in, which is
// logged.
- (std::optional<size_t>)addTracks:(const TrackList &)tracks toPlaylist:(const PlaylistRef &)ref at:(InsertionPoint)at {
    const size_t insertAt = simplaylist::resolveInsertion(at, _host->itemCount(ref));

    _host->undoBackup(ref);
    _host->setSelection(ref, {});
    const std::optional<size_t> first = _host->insertTracks(ref, insertAt, tracks, true);
    if (!first) {
        [self log:[NSString stringWithFormat:@"[SimPlaylist] Inserting %zu dropped tracks failed", tracks.count()]];
        return std::nullopt;
    }
    _host->setFocusItem(ref, *first);
    return first;
}

// The last step of a cross-playlist Move, and the only removal a drop can make. The tracks are in the destination by
// then, so every way out of here but the last leaves them in both playlists: duplicates, not a wrong removal.
- (void)removeMoved:(const DragCapture &)capture insertedInto:(const PlaylistRef &)dest at:(size_t)firstInserted {
    // The insert reported success. Read it back before taking anything away.
    const size_t count = capture.tracks->count();
    std::vector<size_t> inserted(count);
    std::iota(inserted.begin(), inserted.end(), firstInserted);
    const bool readBack = tracksInPlace(*_host, dest, inserted, *capture.tracks);
    SPL_MARK(move_readback, readBack ? 1 : 0, (int32_t)count, (int32_t)firstInserted);
    if (!readBack) {
        [self log:@"[SimPlaylist] dropped tracks not found where they were inserted; tracks copied, not moved"];
        return;
    }

    // Resolved again: the insert's callbacks run other components' code. A gone playlist holds nothing in place.
    if (!capture.source || *capture.source == dest ||
        !tracksInPlace(*_host, *capture.source, capture.indices, *capture.tracks)) {
        [self log:@"[SimPlaylist] source changed during the drag; tracks copied, not moved"];
        return;
    }
    const PlaylistRef source = *capture.source;
    if (!simplaylist::lockAllows(_host->lockMask(source), LockFilter::Remove)) {
        [self log:@"[SimPlaylist] source is locked for removal; tracks copied, not moved"];
        return;
    }

    const std::vector<IndexRange> runs = runsOfSorted(capture.indices);
    _host->undoBackup(source);
    if (!_host->removeItems(source, runs)) {
        [self log:@"[SimPlaylist] removing from the source failed; tracks copied, not moved"];
    }
}

#pragma mark - Drops from elsewhere

- (void)insertPaths:(NSArray<NSString *> *)paths atInsertionIndex:(NSInteger)insertionIndex {
    if (paths.count == 0) return;
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated) return;
    const PlaylistRef ref = *gated;

    // Check if destination playlist is locked for add
    if (!simplaylist::lockAllows(_host->lockMask(ref), LockFilter::Add)) {
        [self log:@"[SimPlaylist] Cross-playlist drop: destination is locked"];
        return;
    }

    // Insert into destination playlist using foobar2000 native paths
    std::vector<std::string> strings;
    strings.reserve(paths.count);
    for (NSString *path in paths) {
        if (const char *utf8 = path.UTF8String) strings.emplace_back(utf8);
    }
    _host->importPaths(ref, insertionPoint(insertionIndex), std::move(strings));
}

- (void)insertLocations:(NSArray<NSString *> *)paths
               subsongs:(NSArray<NSNumber *> *)subsongs
       atInsertionIndex:(NSInteger)insertionIndex {
    if (paths.count == 0 || paths.count != subsongs.count) return;
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated) return;
    const PlaylistRef ref = *gated;

    if (!simplaylist::lockAllows(_host->lockMask(ref), LockFilter::Add)) return;

    // Direct handles keep source order and exact subsongs; process_locations would expand cue sheets.
    std::vector<std::string> locations;
    std::vector<uint32_t> subsongValues;
    locations.reserve(paths.count);
    subsongValues.reserve(paths.count);
    for (NSUInteger i = 0; i < paths.count; i++) {
        const char *utf8 = paths[i].UTF8String;
        if (!utf8) continue;
        locations.emplace_back(utf8);
        subsongValues.push_back(subsongs[i].unsignedIntValue);
    }
    if (locations.empty()) return;
    const TrackListPtr tracks = _host->tracksFromLocations(locations, subsongValues);
    if (!tracks) return;

    [self addTracks:*tracks toPlaylist:ref at:insertionPoint(insertionIndex)];
}

- (void)importURLs:(NSArray<NSURL *> *)urls atInsertionIndex:(NSInteger)insertionIndex keepOrder:(BOOL)keepOrder {
    if (urls.count == 0) return;
    const std::optional<PlaylistRef> gated = [self gatedPlaylist];
    if (!gated) return;
    const PlaylistRef ref = *gated;

    // Check if playlist is locked
    if (!simplaylist::lockAllows(_host->lockMask(ref), LockFilter::Add)) return;

    // Read in the background, as a synchronous process_location could crash. Each URL crosses as its absoluteString,
    // which the host makes a URL again (ImportURLString.h).
    std::vector<std::string> strings;
    strings.reserve(urls.count);
    for (NSURL *url in urls) {
        std::string text = simplaylist::importURLString(url);
        if (!text.empty()) strings.push_back(std::move(text));
    }
    _host->importURLs(ref, insertionPoint(insertionIndex), std::move(strings), keepOrder);
}

@end
