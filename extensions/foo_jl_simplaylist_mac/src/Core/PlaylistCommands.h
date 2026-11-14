//
//  PlaylistCommands.h
//  foo_simplaylist_mac
//
//  What a panel does to the host's playlist when the user acts on the list on screen, through
//  PlaylistEditHost: the selection push and its focus echo, the press's track, the host's
//  selection and focus read for the view, undo and redo, the double click's play, the queue and
//  the remove, the context menu's sort, reverse and randomize, a drag's capture and its drop in
//  this process, and the drops from elsewhere: foobar2000 paths, locations and URLs.
//  Each was the controller's, the menu's or the view's, and moved verbatim: the same checks, the
//  same host calls in the same order, quirks kept (BACKLOG.md, "Found in the phase 4 design read").
//  Foundation only, no SDK and no view, so Tests/PlaylistCommandsTests.mm drives it against
//  Tests/FakePlaylistHost.h.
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
#include <vector>

namespace simplaylist {

// What a drag from a panel picked up, at drag start (M5, D18): at the drop there's nothing else to check against,
// since the paths the drag archives aren't one a track and carry no subsong. tracks's k-th track was at indices[k] in
// source when the drag began.
struct DragCapture {
    TrackListPtr tracks;                // one of the host's own lists, so it can be inserted as it is
    std::vector<size_t> indices;        // ascending, one a track
    std::optional<PlaylistRef> source;  // the playlist they came from, found again by ref at the drop
};

}  // namespace simplaylist

NS_ASSUME_NONNULL_BEGIN

// A DragCapture as a view keeps it: opaque to the view, held for the length of the drag and never archived. Made by
// -captureIndices:, taken by -receiveCapture:atInsertionIndex:move:, whichever panel's commands the drop lands in.
@interface SimPlaylistDragCapture : NSObject
- (instancetype)initWithCapture:(simplaylist::DragCapture)capture NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (const simplaylist::DragCapture &)capture;
@end

// What the context menu's Sort submenu shows, read as the menu is built.
typedef NS_ENUM(NSInteger, PlaylistSortMenu) {
    PlaylistSortMenuHidden = 0,  // the gate fails, or the playlist has fewer than two tracks: nothing to order
    PlaylistSortMenuDisabled,    // shown, every entry disabled: the lock forbids reordering, so each would do nothing
    PlaylistSortMenuEnabled,
};

@interface PlaylistCommands : NSObject

// host: held for as long as these commands are. No hop holds it: the selection push's reaches it through a weak self.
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

// Cmd+Z and Cmd+Shift+Z: the host's undo or redo on the active playlist, with no gate, whatever is on screen (a quirk,
// kept: M8, D45). Nothing when no playlist is active, or when it has nothing to undo or redo.
- (void)undoActivePlaylist;
- (void)redoActivePlaylist;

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

// The context menu's Sort submenu: hidden, shown disabled or shown, from the gate, the track count and the lock.
- (PlaylistSortMenu)sortMenu;

// The context menu's Sort entries, at the click. selectionOnly is what the menu was built for (two or more tracks
// picked), and the tracks it moves are the host's selection then, not the menu's (a quirk, kept). Nothing when the
// gate fails. Otherwise an undo point, so each is one undoable step like the host's own, then the operation. No lock
// check at the click (a quirk, kept): the menu was built disabled under a reorder lock, and a lock set since then
// leaves the undo point made and the host refusing the operation.
// pattern: the host's sort by this title-formatting pattern, among the selected tracks' own places with
// selectionOnly; nil shuffles, the SDK's documented randomize; an empty one makes the undo point and nothing more.
- (void)sortPattern:(nullable NSString *)pattern selectionOnly:(BOOL)selectionOnly;
// The tracks reversed among their own places (planReverse, ReorderPlanner.h): every track, or with selectionOnly the
// selected ones, the first swapping with the last and so on inward, the others where they are.
- (void)reverseSelectionOnly:(BOOL)selectionOnly;

// A drag start: the tracks at these indices in the playlist on screen, while it's the active one, with their indices
// and the playlist, taken now, as by the drop the indices may name other tracks or another playlist. Indices past the
// end are left out. nil when the gate fails or nothing is left. No host write.
- (nullable SimPlaylistDragCapture *)captureIndices:(NSIndexSet *)indices;

// A drop of a capture from a panel in this process, before the track at insertionIndex, or at the end when it's
// negative or past the end. move: the drag's operation is Move, not copy. In order: nothing for a capture with no
// tracks; the gate; planLocalDrop (PlaylistActionPlan.h) on the destination's lock, the source compared by ref.
// - Nothing: a Move inside a playlist whose lock forbids reordering does nothing (D36).
// - Reorder: a Move inside the playlist reorders the captured tracks, if they're still at their captured places by
//   identity: an undo point, the permutation (ReorderPlanner.h), then the moved tracks focused and the only ones
//   selected. If they aren't, the indices would move other tracks: that's logged and the tracks are copied instead.
// - Insert, and before the rest of a Move from another playlist: an add lock on the destination logs and stops; an
//   undo point there, its selection cleared, the captured tracks inserted, selected, and the first focused. An insert
//   that fails logs and stops: nothing went in, so nothing may come out.
// - Then, for that Move: the inserted tracks read back by identity where the insert said it put them (the
//   move_readback mark), and the source found by ref again, as the insert's callbacks run other components' code. It
//   must be another playlist that still holds the tracks at their captured places, and its lock must allow removal.
//   Then an undo point on the source and the removal. Every way out before that logs and leaves the tracks in both
//   playlists: duplicates, never a wrong removal.
- (void)receiveCapture:(SimPlaylistDragCapture *)capture atInsertionIndex:(NSInteger)insertionIndex move:(BOOL)move;

// The drops from elsewhere, each before the track at insertionIndex, or at the end when it's negative (nullopt to the
// host). Each reads the gate and the add lock when it lands, and does nothing more when either refuses. A path or
// location with no UTF-8 form is left out, and a URL with no absoluteString.

// A drag payload with no capture: foobar2000 paths from a panel in another process, whose indices name its
// playlists. Copy only, since paths can't say which of a file's subsongs was dragged. In order: nothing for no paths;
// the gate; an add lock logs and stops; then importPaths, which reads them in the background and inserts them into
// this playlist, found by ref when the read is done, in the order an import sorts them (ImportSorter.h).
- (void)insertPaths:(NSArray<NSString *> *)paths atInsertionIndex:(NSInteger)insertionIndex;

// foobar2000 locations, each a path and a subsong (the album list's drag). In order: nothing for no paths or counts
// that differ; the gate; an add lock stops, with nothing logged; the tracks at those locations, as they are, so the
// order and the subsongs stay exact and no cue sheet is expanded (tracksFromLocations); then, as a local drop's insert
// does, an undo point, the selection cleared, the tracks inserted and selected, and the first focused. An insert that
// fails logs.
- (void)insertLocations:(NSArray<NSString *> *)paths
               subsongs:(NSArray<NSNumber *> *)subsongs
       atInsertionIndex:(NSInteger)insertionIndex;

// Files, folders and web URLs (Finder, the cloud browser, a URL string, the TIDAL browser). In order: nothing for no
// URLs; the gate; an add lock stops, with nothing logged; then importURLs with each URL as importURLString writes it
// (ImportURLString.h), which reads them in the background and inserts them into this playlist, found by ref when the
// read is done. keepOrder: the source chose the order (the TIDAL browser), so they go in as given, not sorted.
- (void)importURLs:(NSArray<NSURL *> *)urls atInsertionIndex:(NSInteger)insertionIndex keepOrder:(BOOL)keepOrder;

@end

NS_ASSUME_NONNULL_END
