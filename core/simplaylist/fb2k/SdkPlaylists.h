//
//  SdkPlaylists.h
//  foo_simplaylist_mac
//
//  PlaylistHost and PlaylistEditHost on playlist_manager (and playback_control for play/pause).
//  The GUID calls are playlist_manager_v5 (since 2.0). Without it no playlist has a ref, so
//  nothing exists and nothing is active. What the play router answers and what a play does are left to who derives from it.
//

#pragma once

#include "simplaylist/DetectionCore.h"
#include "simplaylist/ImportPaths.h"
#include "simplaylist/PlaylistEditHost.h"
#include "simplaylist/PlaylistHost.h"
#include "simplaylist/SortJobs.h"

#include <SDK/foobar2000.h>

JL_COMPONENT_BEGIN(simplaylist)

// The handles behind a list from SdkPlaylists, for as long as that list lasts. Any thread. A list
// from anywhere else throws std::bad_cast.
const metadb_handle_list &handlesOf(const TrackList &tracks);
// Such a list of tracks that aren't a playlist's.
TrackListPtr trackListOf(metadb_handle_list_cref tracks);

// on_changed_sorted's tracks, found in one of SdkPlaylists's lists by identity: no metadb read and
// no reference counted, so on any thread. Holds them until the last owner lets go, which on a worker
// needs its place in the shutdown gate first.
ChangedTracksPtr makeChangedTracks(std::shared_ptr<const metadb_handle_list> changed);

// Two of makeChangedTracks's sets, or of this one's, as one, each track once, for one lookup that takes both. Either may
// be null. A set this made that nothing but earlier holds is added to in place and given back, so merging into it goes
// by what later adds (PlaylistHost::mergeChangedTracks). Main thread, as it counts references.
ChangedTracksPtr mergeChangedTracks(const ChangedTracksPtr &earlier, const ChangedTracksPtr &later);

// The lock filter mask of the playlist at this number, for lockAllows (PlaylistActionPlan.h):
// playlist_lock_get_filter_mask while playlist_lock_is_present, else 0, the two calls the lock
// checks make. SdkPlaylists::lockMask is this by ref. Main thread.
uint32_t lockMaskAt(t_size index);

// A playlist by the host's number and back. A number is only good until the set of playlists next changes, so look it up
// where it's used. Main thread.
t_size playlistIndexOf(const PlaylistRef &ref);              // SIZE_MAX when the playlist is gone
std::optional<PlaylistRef> playlistRefAt(t_size index);      // none if there's no playlist at that number, SIZE_MAX included
std::vector<PlaylistRef> playlistRefs();                     // every one, in the host's order

class SdkPlaylists : public PlaylistHost, public PlaylistEditHost {
public:
    // Outlives every object with it.
    struct Services {
        QuitGate &gate;
        SortJobs &sorts;
        std::function<bool()> changesPending;   // something the callbacks noted waits for its flush
        NameOrder nameOrder;                    // an import's files, as the system lists them
        std::function<std::optional<ImportSource>(const std::string &url)> importSource;   // importSourceOfUrl, or the system's own
    };
    explicit SdkPlaylists(const Services &services) : m_services(services) {}

    // Both bases': one override each.
    std::optional<PlaylistRef> activePlaylist() override;
    size_t itemCount(const PlaylistRef &ref) override;
    std::optional<size_t> focusItem(const PlaylistRef &ref) override;

    // --- PlaylistHost ---

    bool exists(const PlaylistRef &ref) override;
    // Keeps its handles until the last owner lets go. A worker that owns one needs its place in
    // the shutdown gate first (GateHeld).
    TrackListPtr snapshot(const PlaylistRef &ref) override;
    // Moves what patch keeps from previous, which nothing else may hold, and reads only what it takes, with one
    // enumeration of the playlist over those places. A list taken while a note waited for its flush may hold an edit
    // patch is about, so it's never built on: snapshot instead, as for anything else that doesn't add up. Before it
    // moves anything, previous's handles at patchCheckPlaces are held to the playlist's, one O(1) get each, at most 96:
    // one that differs is an edit no flush brought, and the whole list is copied.
    TrackListPtr snapshotPatched(const PlaylistRef &ref, TrackListPtr previous, const TrackPatch &patch,
                                 PatchOutcome *outcome) override;
    // The free function above. Main thread, as it counts references.
    ChangedTracksPtr mergeChangedTracks(const ChangedTracksPtr &earlier, const ChangedTracksPtr &later) override {
        return jl::simplaylist::mergeChangedTracks(earlier, later);
    }

    // --- PlaylistEditHost: each call looks the playlist up by ref, then makes the SDK call the controller makes
    // today, with the mask, position or check it builds. Main thread. ---

    // playlist_lock_get_filter_mask while playlist_lock_is_present, else 0. LockFilter's bits are the SDK's.
    uint32_t lockMask(const PlaylistRef &ref) override;
    // One playlist_get_selection_mask, read as runs.
    std::vector<IndexRange> selection(const PlaylistRef &ref) override;
    // get_playing_item_location, when it names this playlist.
    std::optional<size_t> playingItem(const PlaylistRef &ref) override;
    // One playlist_get_item_handle a place. The list is one of this host's, so identity and handlesOf work on it.
    TrackListPtr tracksAt(const PlaylistRef &ref, const std::vector<size_t> &positions) override;
    // snapshot(ref): this class is both hosts, and that's already one playlist_get_all_items.
    TrackListPtr allTracks(const PlaylistRef &ref) override { return snapshot(ref); }
    // The pattern compiled on main (TitleFormatHelper::compileWithFallback, no fallback: one that doesn't compile is null,
    // and so is the job). Then on one serial queue, off main, metadb_handle_list_helper::sort_by_format_get_order_v2
    // (metadb_handle.h:225) over tracks's handles with no hook, direction 1 or -1, and the job's own abort_callback_impl
    // (abort_callback_impl.h:7): its parallel format and sort check the abort and throw exception_aborted
    // (abort_callback.h:16), caught there. SortJobs.h has the rest: done(order), or done(nullopt) for a cancel, an abort or
    // a throw; at quit, nothing. No playlist_manager call off main (playlist.h:79).
    SortJobPtr startSortOrder(TrackListPtr tracks, const std::string &pattern, bool descending,
                              std::function<void(std::optional<std::vector<size_t>>)> done) override;

    void undoBackup(const PlaylistRef &ref) override;
    bool undoRestore(const PlaylistRef &ref) override;
    bool redoRestore(const PlaylistRef &ref) override;
    void setSelection(const PlaylistRef &ref, const std::vector<IndexRange> &runs) override;
    // As given: SIZE_MAX, or a place past the end, goes to the host as it is.
    void setFocusItem(const PlaylistRef &ref, size_t item) override;
    // The lock's answer is playlist_remove_items's: false when it refuses.
    bool removeItems(const PlaylistRef &ref, const std::vector<IndexRange> &runs) override;
    // order is checked to be a permutation of the playlist's tracks before playlist_reorder_items gets it.
    bool reorderItems(const PlaylistRef &ref, const std::vector<size_t> &order) override;
    // tracks from anywhere but this host throws std::bad_cast (handlesOf), before anything is read or written.
    // playlist_insert_items at resolveInsertion's place; its SIZE_MAX (the lock refused) is nullopt.
    std::optional<size_t> insertTracks(const PlaylistRef &ref, std::optional<size_t> at, const TrackList &tracks,
                                       bool select) override;
    bool sortByFormat(const PlaylistRef &ref, const char *patternOrNull, bool selectionOnly) override;

    // metadb handle_create for each, as the locations drop always has.
    TrackListPtr tracksFromLocations(const std::vector<std::string> &paths,
                                     const std::vector<uint32_t> &subsongs) override;
    // startTrackImport (TrackImport.h), which decides where the tracks go when the read is done (planImportInsert). One of
    // urls that isn't a URL, and a path that isn't UTF-8, is left out.
    void importURLs(const PlaylistRef &ref, std::optional<size_t> at, std::vector<std::string> urls,
                    bool keepOrder) override;
    void importPaths(const PlaylistRef &ref, std::optional<size_t> at, std::vector<std::string> paths) override;

    // Nothing for a place past the end, as for a gone playlist.
    void executeDefaultAction(const PlaylistRef &ref, size_t item) override;
    size_t queueCount() override;
    // queue_get_contents. Its replay is the double click's, one entry at a time: queue_add_item_playlist at the
    // saved numbers when decideQueueReplay keeps them, queue_add_item with the saved track otherwise.
    QueueSnapshotPtr saveQueue() override;
    // queue_add_item_playlist. Nothing for a place past the end.
    void queueItem(const PlaylistRef &ref, size_t item) override;
    // toggle_pause while playing or paused, play_or_unpause otherwise: the Space key's.
    void togglePlayPause() override;
    // playback_control::is_playing. Never from a callback (playback_control.h).
    bool isPlaying() override;

    // --- Browsing: the play router, through the calls by number below. Main thread. ---

    // None in mode 0 before anything is looked up.
    PlaylistRole roleOf(const PlaylistRef &ref) override;
    // false for a gone playlist.
    bool playFromBrowser(const PlaylistRef &ref, size_t item) override;
    void queueTracks(const PlaylistRef &ref, const std::vector<size_t> &positions) override;
    // false in mode 0 before anything is looked up, and for a gone playlist.
    bool show(const PlaylistRef &ref, const std::vector<size_t> &positions) override;

    // The same by a number just looked up. Never null: a number past the end is an empty list.
    TrackListPtr snapshotAt(t_size index);

    t_size indexOf(const PlaylistRef &ref) { return playlistIndexOf(ref); }
    std::optional<PlaylistRef> refAt(t_size index) { return playlistRefAt(index); }

protected:
    // The router's, by a number just looked up.
    virtual PlaylistRole roleAt(t_size index) = 0;
    virtual bool playFromBrowserAt(t_size index, size_t item) = 0;
    virtual void queueTracksAt(t_size index, const std::vector<size_t> &positions) = 0;
    virtual bool showAt(t_size index, const std::vector<size_t> &positions) = 0;

    // The two that start or stop playback.
    virtual void playDefault(t_size index, size_t item);
    virtual void playOrPause();

private:
    const Services &m_services;
};

JL_COMPONENT_END
