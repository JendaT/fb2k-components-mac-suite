//
//  PlaylistCommands.h
//  foo_simplaylist_mac
//
//  What a panel does to the host's playlist when the user acts on the list on screen, through
//  PlaylistEditHost: the selection push and its focus echo, the press's track, the host's
//  selection and focus read for the view, undo and redo, the double click's play, the queue and
//  the remove, the context menu's sort, reverse and randomize, a column header's sort (p9-design
//  P9-7: its order worked out off main through the host, one undo point and one reorder), a drag's
//  capture and its drop in this process, and the drops from elsewhere: foobar2000 paths, locations
//  and URLs.
//  Each was the controller's, the menu's or the view's, and moved verbatim: the same checks, the
//  same host calls in the same order, quirks kept (BACKLOG.md, "Found in the phase 4 design read").
//  Foundation only, no SDK and no view, so Tests/PlaylistCommandsTests.mm drives it against
//  core/simplaylist/tests/FakePlaylistHost.h.
//
//  The panel's playlist is its target (p7-design 3.3, D206): a bound panel's names a playlist whichever one is
//  active, and acts on it by identity. With no target, which is every panel but a bound one, it's the active
//  playlist, and every command reads and does exactly what it did before the seam.
//
//  With Browsing on (p7-design W15, D216, D222, D223), Play and Space in the router's Browser play through its fork into
//  Now Playing, and Q in either role playlist queues the tracks themselves; Show in Browser (W16) fills the Browser from
//  any other playlist. Nothing here takes a track out of the Browser (S43, K1): a remove there does nothing, and a Move
//  between it and another playlist copies. In mode 0 the host's role reads none, Show doesn't apply, and each makes today's
//  host calls.
//
//  Main thread only. One a panel, owned by its controller.
//

#pragma once

#import <Foundation/Foundation.h>

#include "simplaylist/ColumnSort.h"
#include "simplaylist/FocusEcho.h"
#include "simplaylist/PlaylistEditHost.h"
#include "simplaylist/PlaylistRef.h"
#include "CoreNames.h"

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

// How a column header's sort ended (p9-design P9-7, P9-D11), as -sortPanelPlaylistByPattern:descending:completion: tells.
typedef NS_ENUM(NSInteger, ColumnSortResult) {
    ColumnSortResultSorted = 0,      // one undo point, then one reorder
    ColumnSortResultAlreadyInOrder,  // the order changed nothing, or there was nothing to order: no host write at all
    ColumnSortResultRefused,         // the lock refuses reordering, at the click or once the order came back
    ColumnSortResultNoPattern,       // the pattern compiled to nothing
    ColumnSortResultDropped,         // the playlist changed while its order was worked out: nothing written
    ColumnSortResultCancelled,       // another sort of this panel took its place, or the host stopped it
    ColumnSortResultGone,            // no playlist past the gate at the click, or not the same one when the order came
};

@interface PlaylistCommands : NSObject

// host: held for as long as these commands are. No hop holds it: the selection push's reaches it through a weak self.
// playlist: the playlist on screen, which the panel's session holds: asked each time, so no second copy has to be
// kept in step. nullopt when there's none.
// target: the panel's playlist, asked each time: a bound panel's session's target() (D205), nullopt when it names
// none. nil: the active playlist, which is what every panel but a bound one passes.
// hop: runs a block on main one turn later. nil: dispatch_async to the main queue. The selection push's hop block
// holds these commands weakly, so once they've gone it does nothing. A queue replay's holds only the saved queue, so
// it runs even then.
// log: a line for the console, as written. nil: nothing is logged.
- (instancetype)initWithHost:(std::shared_ptr<simplaylist::PlaylistEditHost>)host
                    playlist:(std::optional<simplaylist::PlaylistRef> (^)(void))playlist
                      target:(nullable std::optional<simplaylist::PlaylistRef> (^)(void))target
                         hop:(nullable void (^)(dispatch_block_t block))hop
                         log:(nullable void (^)(NSString *line))log NS_DESIGNATED_INITIALIZER;
// With no target: the active playlist's commands.
- (instancetype)initWithHost:(std::shared_ptr<simplaylist::PlaylistEditHost>)host
                    playlist:(std::optional<simplaylist::PlaylistRef> (^)(void))playlist
                         hop:(nullable void (^)(dispatch_block_t block))hop
                         log:(nullable void (^)(NSString *line))log;
- (instancetype)init NS_UNAVAILABLE;

// The gate every command passes first: the playlist on screen, while it's the panel's playlist, the target (the
// active one with none). A user action arrives from AppKit rather than the host, so it can land between the active
// playlist changing and the panel being told, and the rows on screen aren't the active playlist's then. nullopt when
// there's none on screen or it isn't the panel's playlist.
- (std::optional<simplaylist::PlaylistRef>)gatedPlaylist;

// The view's selection, pushed to the host one hop later, and the view's focus with it, or the next open reads the
// host's old focus back over the view's. Nothing when the gate fails or the playlist is empty. After the hop the
// gate, the playlist and its count are checked again (a switch or an add or remove in between means the indices name
// other tracks; a same-count edit isn't seen, a quirk kept), indices past the end are left out, and focus is read
// then through the block, as Cmd+click sets it only after notifying. A focus that's in range and isn't the host's
// already is pushed first, and remembered as this panel's push in that playlist for -focusEchoFor:inPlaylist:.
- (void)pushSelection:(NSIndexSet *)indices focusAfterHop:(NSInteger (^)(void))focus;

// What a panel does with a focus change the host reports in a playlist, to: its own push coming back is ignored (the
// echo is late, so under key repeat the view is already ahead of it, and it mustn't scroll); another panel's push is
// taken without scrolling; any other index came from outside, which forgets that playlist's push and is taken and
// revealed. One push a playlist and its pusher, shared by all panels (D40, D208: FocusEchoPushes, FocusEcho.h), so a
// closed panel's push is never taken for another panel's. nullopt: nothing pushed, from outside.
- (simplaylist::FocusEchoAction)focusEchoFor:(NSInteger)to
                                   inPlaylist:(const std::optional<simplaylist::PlaylistRef> &)ref;
// The same in the playlist on screen, which every focus change the panels' own callback reports is in while the panel
// shows the active playlist.
- (simplaylist::FocusEchoAction)focusEchoFor:(NSInteger)to;
// Nothing is pushed in that playlist: a panel left it or opened it, or a focus about to be set there has to read as
// external. nullopt forgets nothing.
+ (void)forgetPushedFocusIn:(const std::optional<simplaylist::PlaylistRef> &)ref;
// Nothing is pushed anywhere.
+ (void)forgetPushedFocus;

// What a press holds to know its track again after the playlist changes: the playlist and its track at that index,
// equal under isEqual: to another exactly when both are the same playlist and the same host track. nil when the gate
// fails or there's no track there. It holds the host's track until it's let go of, so a view drops it when a drag
// ends and at quit.
- (nullable id)pressedTrackAt:(NSInteger)playlistIndex;

// The panel's playlist's selection (the target's, the active one with none), a new set the caller keeps. nil when
// there's no such playlist.
- (nullable NSMutableIndexSet *)hostSelection;
// The panel's playlist's focus, -1 when it has none or there's no such playlist.
- (NSInteger)hostFocus;

// Cmd+Z and Cmd+Shift+Z: the host's undo or redo on the panel's playlist (the target, the active one with none), with
// no gate, whatever is on screen (a quirk, kept: M8, D45). Nothing when there's no such playlist, or when it has
// nothing to undo or redo.
- (void)undoPanelPlaylist;
- (void)redoPanelPlaylist;

// The double click: the host's default action on the track at that index. Nothing when the gate fails or the index
// is negative. preserveQueue is the setting, which the controller reads: with it on and a queue that isn't empty,
// the queue is saved first and replayed one hop later, as the default action flushes it after the call. The replay
// needs no panel, so it runs even if these commands have gone by then; an entry goes back at its saved place only
// while that still holds the same track, and otherwise as the track alone (QueueSnapshot).
// With Browsing on and the playlist the router's Browser (D216: the playlist's role, whichever panel shows it; K15: the
// resolved owner), the play is the router's fork into Now Playing (playFromBrowser), never the Browser's default action,
// with the same queue save and replay around it; a fork the router doesn't run (a place past the Browser's end, no Now
// Playing, one locked) starts nothing and flushes nothing, so the saved queue isn't replayed over itself. In mode 0 the
// role reads none and this is today's call.
- (void)activateIndex:(NSInteger)playlistIndex preserveQueue:(BOOL)preserveQueue;

// Space (D222). With Browsing on, the playlist on screen the router's Browser (passing the gate) and playback stopped
// (not playing and not paused): the Browser's track played as a double click plays it (-activateIndex:preserveQueue:),
// the view's focus if it names a track, else the first selected one, else the first. Otherwise, an empty Browser
// included (it has no first track), the host's play/pause toggle, with no gate, as Space always did; in mode 0 that's
// all, with nothing more read.
- (void)playPauseWithFocus:(NSInteger)focus
                 selection:(nullable NSIndexSet *)selection
             preserveQueue:(BOOL)preserveQueue;

// The tracks at these indices added to the queue, in ascending order. Nothing when the gate fails. Indices past the
// end are left out: the view's selection can be stale against the playlist. In a role playlist with Browsing on, by
// handle (queueTracks, D223), as Browser and Now Playing are replaced under position entries; elsewhere by position.
- (void)queueIndices:(NSIndexSet *)indices;

// Show in Browser (p7-design W16, K14): whether it applies in this panel now. YES with Browsing on, the playlist on screen
// passing the gate, and that playlist not the router's Browser (K15: its resolved owner), which it would fill from itself.
// In mode 0 NO, with nothing read but the mode.
- (BOOL)mayShowInBrowser;

// Whether the playlist on screen, past the gate, is the router's Browser (K15: its resolved owner) with Browsing on: the
// playlist S43's K1 takes no track out of. In mode 0 NO, with nothing read but the mode.
- (BOOL)showsBrowser;

// Show in Browser: the tracks at these indices of the playlist on screen, in ascending order, put in the router's Browser
// in place of what it held, after one undo point there (K18), with this playlist's name as the label; the Browser is never
// made active (K12), so the result shows in a Browser panel's band. Nothing when -mayShowInBrowser says NO, for no indices,
// or when every index is past the end (the view's selection can be stale). YES only when the Browser took the tracks.
- (BOOL)showIndices:(nullable NSIndexSet *)indices;

// The Delete key and the context menu's Remove: the tracks at these indices, the view's selection at the time,
// removed. In order: nothing for nil or no indices (no push, no undo point); the gate; nothing in the router's Browser
// with Browsing on (S43, K1: no push and no undo point either); the indices committed to the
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

// A column header's sort (p9-design P9-7): what its menu items and a click may do now. Hidden when the gate fails or the
// playlist has fewer than two tracks, Disabled when its lock refuses reordering (playlist.h's filter_reorder),
// Enabled otherwise.
- (simplaylist::ColumnSortState)columnSortState;

// A column header's sort of the whole playlist by pattern (P9-D11), in this order:
//   1. the gate (a bound panel sorts its own playlist), else Gone;
//   2. the lock, else Refused, with no undo point (unlike -sortPattern:selectionOnly:);
//   3. fewer than two tracks: AlreadyInOrder, with nothing more done;
//   4. a snapshot of every track (allTracks); this panel's sort still running is cancelled, its completion Cancelled;
//      the order is worked out off main (startSortOrder), or NoPattern if the pattern compiles to nothing;
//   5. once it's back on main: cancelled or failed, Cancelled; the gate again, which must give the same playlist, else
//      Gone; the playlist again, which must hold exactly the snapshot (the same count, the same track by identity at
//      every place), else Dropped, with one console line "[SimPlaylist] Sort dropped: the playlist changed while sorting";
//      the lock again, else Refused; an order that moves nothing, AlreadyInOrder, with no undo point;
//   6. otherwise one undoBackup, then one reorderItems with the order: Sorted (Refused if the host refuses it then).
// completion runs once, on main: inside this call for 1-4's answers, a later turn for 5-6's. Never after these commands
// have gone, nor at quit.
- (void)sortPanelPlaylistByPattern:(NSString *)pattern
                        descending:(BOOL)descending
                        completion:(nullable void (^)(ColumnSortResult result))completion;
// The same, with willReorder run on main right before the reorder of step 6, after its undo point, and at no other time:
// never for an answer that writes nothing. What the panel arms there (P9-8, the session's own reorder) its completion
// clears.
- (void)sortPanelPlaylistByPattern:(NSString *)pattern
                        descending:(BOOL)descending
                       willReorder:(nullable void (^)(void))willReorder
                        completion:(nullable void (^)(ColumnSortResult result))completion;
// This panel's header sort, if one is running: cancelled, its completion Cancelled a later turn.
- (void)cancelColumnSort;
// Whether this panel's header sort is out (its order not back yet).
- (BOOL)columnSortRunning;

// A drag start: the tracks at these indices in the playlist on screen, while the gate holds, with their indices
// and the playlist, taken now, as by the drop the indices may name other tracks or another playlist. Indices past the
// end are left out. nil when the gate fails or nothing is left. No host write.
- (nullable SimPlaylistDragCapture *)captureIndices:(NSIndexSet *)indices;

// Whether a drag's archived payload may carry its indices (D220): YES with no target, which is today's payload whatever is
// active; with a target, only while the playlist on screen is the active one. plorg reads the indices against the active
// playlist, so a drag from a bound panel whose playlist isn't active archives an empty array, its other keys as they are,
// and plorg then takes nothing from it. No host write.
- (BOOL)dragIndicesNameActivePlaylist;

// A drop of a capture from a panel in this process, before the track at insertionIndex, or at the end when it's
// negative or past the end. move: the drag's operation is Move, not copy. In order: nothing for a capture with no
// tracks; the gate; planLocalDrop (PlaylistActionPlan.h) on the destination's lock and on whether the source or the
// destination is the router's Browser with Browsing on, the source compared by ref.
// - Nothing: a Move inside a playlist whose lock forbids reordering does nothing (D36).
// - Reorder: a Move inside the playlist reorders the captured tracks, if they're still at their captured places by
//   identity: an undo point, the permutation (ReorderPlanner.h), then the moved tracks focused and the only ones
//   selected. If they aren't, the indices would move other tracks: that's logged and the tracks are copied instead.
// - Insert, and before the rest of a Move from another playlist: an add lock on the destination logs and stops; an
//   undo point there, its selection cleared, the captured tracks inserted, selected, and the first focused. An insert
//   that fails logs and stops: nothing went in, so nothing may come out. A Move between the Browser and another playlist
//   ends here, logged as a copy (S43, K1).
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
