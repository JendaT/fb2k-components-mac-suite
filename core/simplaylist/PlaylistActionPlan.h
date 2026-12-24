//
//  PlaylistActionPlan.h
//  foo_simplaylist_mac
//
//  The decisions a list operation takes before it writes to the host: what a
//  removal takes out and where focus goes, whether a lock allows it, what a
//  local drop does, how a saved queue entry is replayed, and where an insert
//  lands. Pure C++, no foobar2000 SDK, unit tested in
//  tests/PlaylistActionPlanTests.cpp.
//
//  Where each rule comes from, and what asks it so far:
//  - planRemoval: the controller's removal focus math, verbatim but for
//    reading its input as a set (D140: the old code's plan over 40,955
//    selections), quirks kept. Asked by PlaylistCommands' -removeIndices: (the
//    Delete key and the context menu's Remove).
//  - lockAllows: the mask test each lock check wrote out by hand, the same
//    expression. Asked by all 11: PlaylistCommands' path, location and URL
//    drops, remove, Sort submenu and local drop (its reorder check through
//    planLocalDrop), and the Finder-open policy (FinderOpenPolicy.mm); and
//    through planImportInsert, the import's completion.
//  - decideQueueReplay: the double click's replay condition, verbatim. Asked
//    by SdkPlaylistHost's queue snapshot, which PlaylistCommands'
//    -activateIndex:preserveQueue: replays.
//  - planLocalDrop: the choice the controller's local drop made before any
//    write, and the Browser's rule (S43, K1): nothing is moved out of it or
//    into it. Asked by PlaylistCommands' -receiveCapture:atInsertionIndex:move:
//    (a drop of a drag from this process).
//  - resolveInsertion: the local drop's clamp, for its reorder and its insert,
//    with nullopt for the view's negative row. Asked by that drop, by the
//    locations drop's insert, which is the same one, by
//    SdkPlaylistHost::insertTracks, and through planImportInsert.
//  - planImportInsert: B4c's rule, not the old one: the import's completion
//    used to check no lock again, not clamp, and focus the raw place, so an
//    appended import cleared focus (D57). Asked by PlaylistImport.mm's
//    completion (a drop of files, folders, URLs or another process's paths),
//    which then focuses the first index the insert returns.
//

#pragma once

#include "PlaylistHost.h"
#include "common/Base.h"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// What removing the selected tracks does.
struct RemovalPlan {
    std::vector<IndexRange> runs;  // the tracks to take out: in range only, ascending and apart
    size_t removed = 0;            // how many tracks the runs hold
    std::optional<size_t> focus;   // the focus after the removal; none if nothing goes or nothing is left
};

// The rule the Delete key and the context menu's Remove use: focus goes to the track
// after the last selected one, or, if there is none, to the one before the first
// selected one, or to the first track. Entries at or past itemCount are not
// removed, but they still count as the last selected: the last is clamped to the
// last track, so on 10 tracks {2, 50} removes 2 and focuses 1, not 2 (a quirk,
// kept). sortedIndices is the view's selection, ascending as an index set gives
// it; it is read as a set, so order and repeats don't change the plan.
RemovalPlan planRemoval(size_t itemCount, const std::vector<size_t> &sortedIndices);

// A playlist lock's filter bits, the same values as the SDK's
// playlist_lock::filter_* bits. Only the three the panel asks about.
enum class LockFilter : uint32_t {
    Add = 1u << 0,
    Remove = 1u << 1,
    Reorder = 1u << 2,
};

// True if a lock with this filter mask lets the operation through. mask is 0
// when the playlist has no lock.
bool lockAllows(uint32_t mask, LockFilter filter);

// What a drop of tracks captured in this process does, decided before any host
// write.
enum class LocalDropAction {
    Nothing,           // a Move inside a playlist whose lock forbids reordering (D36)
    Reorder,           // a Move inside the playlist: reorder the captured tracks if still in place
    Insert,            // a copy, or a Move between a protected playlist and another: insert the captured tracks
    InsertThenRemove,  // a Move from another playlist: insert, then remove from the source
};

// wantsMove: the drag operation is Move, not copy. samePlaylist: the captured
// tracks came from the destination. destMask: the destination's lock mask.
// sourceProtected, destinationProtected: that playlist is the router's Browser
// with Browsing on. A Move between it and another playlist is an Insert, so it
// takes nothing from either: a removal would empty the Show the Browser holds,
// and a track moved in would be gone with the next Show. Inside one playlist
// both are the same and a Move is still a reorder.
// The add lock, the identity checks and the source's remove lock stay with the
// command, in today's order: they sit between its host reads and writes, so
// they are not part of this plan.
LocalDropAction planLocalDrop(bool wantsMove, bool samePlaylist, uint32_t destMask, bool sourceProtected,
                              bool destinationProtected);

// How one saved queue entry goes back after a default action flushed the queue.
enum class QueueReplay {
    AtSavedPlace,  // queue the playlist entry it named
    ByTrack,       // queue the track alone
};

// playlistValid: the saved playlist number is set and still names a playlist.
// itemValid: the saved item number is inside that playlist. sameTrack: the
// track there now is the saved track (false if it couldn't be read). Only all
// three together keep the saved place.
QueueReplay decideQueueReplay(bool playlistValid, bool itemValid, bool sameTrack);

// Where an insert goes: before this track, or nullopt to append. Kept as an
// optional until the host write, so an insert that waits (an import) appends to
// the list as it is by then.
using InsertionPoint = std::optional<size_t>;

// The position to write at, for a list of countNow tracks: at, or the end if at
// is nullopt or past the end.
size_t resolveInsertion(InsertionPoint at, size_t countNow);

// Where an import that has finished reading inserts: nullopt if the lock now
// refuses adds, otherwise resolveInsertion(at, countNow), so an append stays
// an append. B4c's rule (see the top of this file).
std::optional<size_t> planImportInsert(InsertionPoint at, size_t countNow, uint32_t lockMask);

JL_COMPONENT_END
