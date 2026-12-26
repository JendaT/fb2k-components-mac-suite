//
//  PlaylistEditHost.h
//  foo_simplaylist_mac
//
//  What the panel's list operations ask of the host and do to it, by identity: selection, focus,
//  locks, undo, edits, imports, playback and the queue, and with Browsing on the play router's
//  verbs a panel's Play and Q use in its role playlists (p7-design W15) and its Show in Browser
//  (W16). A sibling of PlaylistHost.h, not more of
//  it, so what only reads a playlist (the viewport session and its test rig) needn't carry the
//  rest. activePlaylist, itemCount and focusItem are the same on both, so a host that is both has
//  one of each. No SDK here, so the commands can be tested against tests/FakePlaylistHost.h.
//
//  Main thread only. A ref whose playlist is gone isn't an error: reads say it has nothing, and
//  writes to it do nothing and say so where they return something.
//

#pragma once

#include "PlaylistHost.h"
#include "PlaylistRef.h"
#include "common/Base.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// A header sort's order being worked out off main (p9-design P9-D11, N3), as startSortOrder hands it back. Main thread.
class SortJob {
public:
    virtual ~SortJob() = default;
    // Stops it: its done runs once, later, on main, with nullopt. Never inside this call. Nothing after its done has run.
    virtual void cancel() = 0;
};
using SortJobPtr = std::shared_ptr<SortJob>;

// The playback queue at one moment, to put back after something flushes it. It needs no panel,
// so it can be replayed after the one that saved it has closed.
class QueueSnapshot {
public:
    virtual ~QueueSnapshot() = default;
    // Queues each saved entry again, in order. An entry goes back at its saved place only when
    // decideQueueReplay (PlaylistActionPlan.h) keeps it there: the saved playlist number still
    // names a playlist, the item number is inside it, and the track there is the saved one.
    // Otherwise the track goes back alone. Main thread.
    virtual void replay() const = 0;
};
using QueueSnapshotPtr = std::shared_ptr<const QueueSnapshot>;

// Which of the play router's two playlists a playlist is (p7-design D216, K15): the role's resolved owner, never a playlist
// that only carries the tag, so a user's duplicate of the Browser is an ordinary playlist. SimPlaylist's own type, so no
// jl_router name reaches the Core or an exported symbol (D218).
enum class PlaylistRole : uint8_t { None, Browser, NowPlaying };

class PlaylistEditHost {
public:
    virtual ~PlaylistEditHost() = default;

    // --- Reads ---

    virtual std::optional<PlaylistRef> activePlaylist() = 0;
    virtual size_t itemCount(const PlaylistRef &ref) = 0;
    // The playlist lock's filter bits (LockFilter, PlaylistActionPlan.h). 0 when it has no lock or
    // is gone.
    virtual uint32_t lockMask(const PlaylistRef &ref) = 0;
    // The selected tracks: runs, ascending and apart. Empty when none are, or the playlist is gone.
    virtual std::vector<IndexRange> selection(const PlaylistRef &ref) = 0;
    virtual std::optional<size_t> focusItem(const PlaylistRef &ref) = 0;
    // The playing track's place, when it's in this playlist.
    virtual std::optional<size_t> playingItem(const PlaylistRef &ref) = 0;
    // The tracks at these places, in the order given, held for as long as the list lasts. Null if
    // the playlist is gone or any place is past its end.
    virtual TrackListPtr tracksAt(const PlaylistRef &ref, const std::vector<size_t> &positions) = 0;
    // Every track of the playlist, in order, one of this host's lists (a header sort's snapshot, P9-D11). Null if the
    // playlist is gone.
    virtual TrackListPtr allTracks(const PlaylistRef &ref) = 0;

    // --- A header sort's order, off main (P9-D11, N3) ---

    // Works out the order that sorts tracks (a list this host made) by pattern, stably both ways: ties keep their order.
    // done runs once, on main, a later turn: with order, where order[i] is where the track that goes to i is now
    // (reorderItems's form), or with nullopt when the job was cancelled, aborted at quit or failed. Nothing runs off main
    // but the order's work: no playlist is read or written there. Null, with done never run, when the pattern compiles to
    // nothing (or the host is shutting down).
    virtual SortJobPtr startSortOrder(TrackListPtr tracks, const std::string &pattern, bool descending,
                                      std::function<void(std::optional<std::vector<size_t>>)> done) = 0;

    // --- Writes ---

    // An undo point: the playlist as it is now. It also drops whatever redo had.
    virtual void undoBackup(const PlaylistRef &ref) = 0;
    // False when there was nothing to undo or redo.
    virtual bool undoRestore(const PlaylistRef &ref) = 0;
    virtual bool redoRestore(const PlaylistRef &ref) = 0;
    // The whole mask: the tracks in runs selected and every other one not. Runs past the end are
    // cut there.
    virtual void setSelection(const PlaylistRef &ref, const std::vector<IndexRange> &runs) = 0;
    virtual void setFocusItem(const PlaylistRef &ref, size_t item) = 0;
    // False when the playlist is gone or its lock refuses.
    virtual bool removeItems(const PlaylistRef &ref, const std::vector<IndexRange> &runs) = 0;
    // order[i] is where the track that goes to i is now, one entry a track (ReorderPlanner.h).
    // False when the playlist is gone, its lock refuses, or order isn't such a list.
    virtual bool reorderItems(const PlaylistRef &ref, const std::vector<size_t> &order) = 0;
    // Before at, or at the end when at is nullopt or past it, worked out when the write happens
    // (InsertionPoint, PlaylistActionPlan.h). tracks is a list this host made. select: the
    // inserted tracks are selected; the others keep theirs. The first inserted place, or nullopt
    // when the playlist is gone or its lock refuses.
    virtual std::optional<size_t> insertTracks(const PlaylistRef &ref, std::optional<size_t> at,
                                               const TrackList &tracks, bool select) = 0;
    // By a title-formatting pattern; a null one shuffles. selectionOnly: only the selected tracks
    // move, among their own places. False when the playlist is gone or its lock refuses.
    virtual bool sortByFormat(const PlaylistRef &ref, const char *patternOrNull, bool selectionOnly) = 0;

    // --- Tracks and imports ---

    // The tracks at these locations, as they are: no folder expanded, no cue sheet read. Null when
    // the two lists' lengths differ.
    virtual TrackListPtr tracksFromLocations(const std::vector<std::string> &paths,
                                             const std::vector<uint32_t> &subsongs) = 0;
    // Read in the background, then inserted into the playlist, found by ref once the read is done,
    // and dropped if it's gone by then. Where they go is planImportInsert's, on the playlist's lock
    // and count after the read: nothing if the lock refuses adds by then, otherwise before at, or at
    // the end if at is nullopt or past it, with an undo point, the selection cleared, the tracks
    // selected and the first inserted focused. Each of urls is a URL as importURLString writes it
    // (ImportURLString.h). keepOrder: in the order given, not sorted.
    virtual void importURLs(const PlaylistRef &ref, std::optional<size_t> at, std::vector<std::string> urls,
                            bool keepOrder) = 0;
    virtual void importPaths(const PlaylistRef &ref, std::optional<size_t> at, std::vector<std::string> paths) = 0;

    // --- Playback and queue ---

    // False when there is no such item, so nothing was asked of the host.
    virtual bool executeDefaultAction(const PlaylistRef &ref, size_t item) = 0;
    virtual size_t queueCount() = 0;
    // Never null: an empty queue saves as one with nothing to replay.
    virtual QueueSnapshotPtr saveQueue() = 0;
    virtual void queueItem(const PlaylistRef &ref, size_t item) = 0;
    virtual void togglePlayPause() = 0;
    // Whether playback is active, paused included (playback_control::is_playing): Space's "stopped" is its false.
    virtual bool isPlaying() = 0;

    // --- Browsing (p7-design 3.8, D210, D216, D223) ---

    // Browsing on: jl.browsing.enabled 1, as the play router last applied it. False until its start hop, and in mode 0,
    // which is every install's: Browsing is built but hidden (D250), and only a probe sets the mode.
    virtual bool browsingOn() = 0;
    // The router's role the playlist is: None in mode 0, with nothing read, and for a gone playlist.
    virtual PlaylistRole roleOf(const PlaylistRef &ref) = 0;
    // A Play from the Browser (D213, D214): the Browser's tracks copied into Now Playing, after an undo point there, and
    // played there from item; when Now Playing already holds this Browser's generation in the same order, only started.
    // Directly, not through the Browser's lock, so the start comes before what the caller does next (the double click's
    // queue replay). Nothing in mode 0, for a playlist that isn't the Browser, for a place past its end, or when the router
    // refuses the fork (no Now Playing, or one locked against adds or removes). True only when the fork ran, so its start
    // in Now Playing was made: a false Play started nothing and flushed no queue.
    virtual bool playFromBrowser(const PlaylistRef &ref, size_t item) = 0;
    // The tracks at these places queued by handle (queue_add_item, D223), in the order given: the role playlists are
    // replaced under position entries. Places past the end are left out. Nothing in mode 0.
    virtual void queueTracks(const PlaylistRef &ref, const std::vector<size_t> &positions) = 0;
    // Show in Browser (W16, K18): the tracks at these places, in the order given, put in the router's Browser in place of
    // what it held, after one undo point there, with an origin labelled with this playlist's name. The router makes the
    // Browser at the end if there is none; it never makes it active (K12). Places past the end are left out. Nothing in
    // mode 0, from the Browser itself (K15: its resolved owner), with no place left, or when the router refuses (a
    // Browser locked against adds or removes). True only when the Browser took the tracks.
    virtual bool show(const PlaylistRef &ref, const std::vector<size_t> &positions) = 0;
};

JL_COMPONENT_END
