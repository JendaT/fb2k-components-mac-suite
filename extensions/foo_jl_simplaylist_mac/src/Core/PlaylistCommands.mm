//
//  PlaylistCommands.mm
//  foo_simplaylist_mac
//
//  See PlaylistCommands.h.
//

#import "PlaylistCommands.h"

#include <algorithm>
#include <utility>
#include <vector>

using simplaylist::FocusEchoAction;
using simplaylist::IndexRange;
using simplaylist::PlaylistRef;
using simplaylist::TrackListPtr;

// The focus index a panel last pushed to the host, and the panel's commands that pushed it, for telling the echo
// apart in -focusEchoFor:. Set at the push, cleared by the first focus change that differs. One value and no count
// of pending echoes: a count stays pending when a push fires no callback, and then swallows the next external
// change. __weak so a closed panel can't match a new panel allocated at the same address. Main thread only.
static NSInteger g_lastPushedFocus = simplaylist::kNoPushedFocus;
static __weak PlaylistCommands *g_lastFocusPusher = nil;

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
    void (^_hop)(dispatch_block_t);
    void (^_log)(NSString *);
}

- (instancetype)initWithHost:(std::shared_ptr<simplaylist::PlaylistEditHost>)host
                    playlist:(std::optional<PlaylistRef> (^)(void))playlist
                         hop:(void (^)(dispatch_block_t))hop
                         log:(void (^)(NSString *))log {
    self = [super init];
    if (self) {
        _host = std::move(host);
        _playlist = [playlist copy];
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

- (std::optional<PlaylistRef>)gatedPlaylist {
    const std::optional<PlaylistRef> current = _playlist();
    if (!current) return std::nullopt;
    if (_host->activePlaylist() != current) return std::nullopt;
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
        __block std::vector<IndexRange> runs;
        [indicesCopy enumerateRangesUsingBlock:^(NSRange range, BOOL *stop) {
            if (range.location >= itemCount) {
                *stop = YES;
                return;
            }
            runs.push_back({range.location, std::min<size_t>(NSMaxRange(range), itemCount)});
        }];

        // Push focus with the selection, or the next rebuild reads the host's
        // old focus back over the view's. Read after the hop, not before it:
        // Cmd+click sets focus only after notifying.
        const NSInteger focusIndex = focusAfterHop();
        if (focusIndex >= 0 && (size_t)focusIndex < itemCount &&
            strongSelf->_host->focusItem(selectedIn) != std::optional<size_t>((size_t)focusIndex)) {
            g_lastPushedFocus = focusIndex;
            g_lastFocusPusher = strongSelf;
            strongSelf->_host->setFocusItem(selectedIn, (size_t)focusIndex);
        }

        strongSelf->_host->setSelection(selectedIn, runs);
    });
}

#pragma mark - The focus echo

- (FocusEchoAction)focusEchoFor:(NSInteger)to {
    const FocusEchoAction action = simplaylist::focusEchoAction(g_lastPushedFocus, g_lastFocusPusher == self, to);
    // From outside: panels later in this fan-out then see nothing pushed, which they treat the same way.
    if (action == FocusEchoAction::SetAndScroll) g_lastPushedFocus = simplaylist::kNoPushedFocus;
    return action;
}

+ (void)forgetPushedFocus {
    g_lastPushedFocus = simplaylist::kNoPushedFocus;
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
    const std::optional<PlaylistRef> active = _host->activePlaylist();
    if (!active) return nil;
    // One run a stretch of selected tracks, so select-all on a large playlist
    // is one addIndexesInRange: and not one message per selected index.
    NSMutableIndexSet *selection = [NSMutableIndexSet indexSet];
    for (const IndexRange &run : _host->selection(*active)) {
        [selection addIndexesInRange:NSMakeRange((NSUInteger)run.begin, (NSUInteger)(run.end - run.begin))];
    }
    return selection;
}

- (NSInteger)hostFocus {
    const std::optional<PlaylistRef> active = _host->activePlaylist();
    if (!active) return -1;
    const std::optional<size_t> focus = _host->focusItem(*active);
    return focus ? (NSInteger)*focus : -1;
}

@end
