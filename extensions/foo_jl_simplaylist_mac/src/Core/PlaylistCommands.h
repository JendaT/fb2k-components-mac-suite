//
//  PlaylistCommands.h
//  foo_simplaylist_mac
//
//  What a panel does to the host's playlist when the user acts on the list on screen, through
//  PlaylistEditHost: the selection push and its focus echo, the press's track, the host's
//  selection and focus read for the view, and the double click's play, the queue and the remove.
//  Each was the controller's, and moved verbatim: the same checks, the same host calls in the same
//  order, quirks kept (BACKLOG.md, "Found in the phase 4 design read"). Foundation only, no SDK and
//  no view, so Tests/PlaylistCommandsTests.mm drives it against Tests/FakePlaylistHost.h.
//
//  Main thread only. One a panel, owned by its controller.
//

#pragma once

#import <Foundation/Foundation.h>

#include "FocusEcho.h"
#include "PlaylistEditHost.h"
#include "PlaylistRef.h"

#include <memory>
#include <optional>

NS_ASSUME_NONNULL_BEGIN

@interface PlaylistCommands : NSObject

// host: held for as long as these commands are, and by every hop they have out.
// playlist: the playlist on screen, which the panel's session holds: asked each time, so no second copy has to be
// kept in step. nullopt when there's none.
// hop: runs a block on main one turn later. nil: dispatch_async to the main queue. The selection push's hop block
// holds these commands weakly, so once they've gone it does nothing. A queue replay's holds only the saved queue, so
// it runs even then.
// log: a line for the console, as written. nil: nothing is logged.
- (instancetype)initWithHost:(std::shared_ptr<simplaylist::PlaylistEditHost>)host
                    playlist:(std::optional<simplaylist::PlaylistRef> (^)(void))playlist
                         hop:(nullable void (^)(dispatch_block_t block))hop
                         log:(nullable void (^)(NSString *line))log NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// The gate every command passes first: the playlist on screen, while it's the active one. A user action arrives
// from AppKit rather than the host, so it can land between the active playlist changing and the panel being told,
// and the rows on screen aren't the active playlist's then. nullopt when there's none on screen or it isn't active.
- (std::optional<simplaylist::PlaylistRef>)gatedPlaylist;

// The view's selection, pushed to the host one hop later, and the view's focus with it, or the next open reads the
// host's old focus back over the view's. Nothing when the gate fails or the playlist is empty. After the hop the
// gate, the playlist and its count are checked again (a switch or an add or remove in between means the indices name
// other tracks; a same-count edit isn't seen, a quirk kept), indices past the end are left out, and focus is read
// then through the block, as Cmd+click sets it only after notifying. A focus that's in range and isn't the host's
// already is pushed first, and remembered as this panel's push for -focusEchoFor:.
- (void)pushSelection:(NSIndexSet *)indices focusAfterHop:(NSInteger (^)(void))focus;

// What a panel does with a focus change the host reports, to: its own push coming back is ignored (the echo is late,
// so under key repeat the view is already ahead of it, and it mustn't scroll); another panel's push is taken without
// scrolling; any other index came from outside, which forgets the push and is taken and revealed. The push is one
// value and its pusher, held weakly, for all panels (D40).
- (simplaylist::FocusEchoAction)focusEchoFor:(NSInteger)to;
// Nothing is pushed: another playlist opened, or a focus about to be set has to read as external.
+ (void)forgetPushedFocus;

// What a press holds to know its track again after the playlist changes: the playlist and its track at that index,
// equal under isEqual: to another exactly when both are the same playlist and the same host track. nil when the gate
// fails or there's no track there. It holds the host's track until it's let go of, so a view drops it when a drag
// ends and at quit.
- (nullable id)pressedTrackAt:(NSInteger)playlistIndex;

// The active playlist's selection, a new set the caller keeps. nil when no playlist is active.
- (nullable NSMutableIndexSet *)hostSelection;
// The active playlist's focus, -1 when it has none or no playlist is active.
- (NSInteger)hostFocus;

// The double click: the host's default action on the track at that index. Nothing when the gate fails or the index
// is negative. preserveQueue is the setting, which the controller reads: with it on and a queue that isn't empty,
// the queue is saved first and replayed one hop later, as the default action flushes it after the call. The replay
// needs no panel, so it runs even if these commands have gone by then; an entry goes back at its saved place only
// while that still holds the same track, and otherwise as the track alone (QueueSnapshot).
- (void)activateIndex:(NSInteger)playlistIndex preserveQueue:(BOOL)preserveQueue;

// The tracks at these indices added to the queue, in ascending order. Nothing when the gate fails. Indices past the
// end are left out: the view's selection can be stale against the playlist.
- (void)queueIndices:(NSIndexSet *)indices;

// The Delete key and the context menu's Remove: the tracks at these indices, the view's selection at the time,
// removed. In order: nothing for nil or no indices (no push, no undo point); the gate; the indices committed to the
// host as its selection first, so the host's own Edit / Selection / Remove targets the same tracks; the gate again;
// a remove lock logs and stops; an undo point, before it's known whether anything goes (a quirk, kept: a remove that
// does nothing drops redo); planRemoval (PlaylistActionPlan.h), whose stale-last clamp is kept, and nothing more
// when it takes nothing out; the pushed focus forgotten, so the focus set next reads as external and scrolls; the
// removal; then focus at the planned place, which is then the only track selected.
- (void)removeIndices:(nullable NSIndexSet *)indices;

@end

NS_ASSUME_NONNULL_END
