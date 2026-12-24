//
//  FakePlaylistHost.h
//  foo_simplaylist_mac
//
//  A playlist manager with no SDK, for tests of what goes through PlaylistHost. It has a real
//  set of playlists whose numbers shift, GUIDs that are never reused, and the events the host
//  would fire.
//
//  Mutators change state at once and queue events. pump() delivers them, which is the hop to
//  main: PlaylistCallbacks.mm hands every host callback to the main queue, so a handler always
//  sees the state after the whole mutation, whichever event it is handling. The order is the
//  SDK's: remove_playlist_switch removes and then activates (playlist.cpp), and a created
//  playlist exists before anything can activate it. Item events fire for the active playlist
//  only, as playlist_callback_single does, and with watched set for those playlists too while
//  another is active: item, selection and focus events, queued marked bound with their playlist, as
//  the bound callback hears them (D207). pump() leaves those out; pumpHeard() hands on every event
//  with where it was heard.
//
//  What a callback does inside the mutation, before any hop, goes to onItemChange and
//  onTracksChanged: the payloads the host's masks and orders give only there, for every playlist,
//  as playlist_callback hears them. Blocks a callback posts join the same queue as the events, in
//  the order they were posted, as dispatch_async to main does.
//
//  It is a PlaylistEditHost too, for the list operations' commands. Each playlist keeps a selection,
//  a focus, a lock mask and undo and redo stacks; there is a queue, and a record of default actions,
//  play/pause and imports waiting to be completed, and the play router's side as a test sets it
//  (Browsing on or off, each role's playlist) with a record of its Plays from the Browser and queue
//  adds by handle (W15) and its Shows (W16). A lock refuses the writes its mask names. Every
//  PlaylistEditHost write goes into calls, in order, with its playlist, arguments and outcome, and so
//  do saveQueue, the queue adds a replay makes and where a completed import's writes start, so a test
//  can hold a command to the order of its host calls. The other reads aren't logged (a lock read is, when
//  logLockReads is set), nor are the test's
//  own edits through the mutators below, as another component's would be. Selection moves with the tracks,
//  as the host's per-track flag does. Focus moves with its track on an insert or a removal, and when its
//  own track goes it lands on the first track after it that stays, as p4-base's --listops read the host's
//  back (focusAfterInsert and focusAfterRemoval cite the steps and label what the record doesn't have). On
//  a reorder it stays a number: unmeasured, as every reorder in the record sets focus after it. An insert
//  queues no focus event: none was heard at the measured one (step 15). A removal that takes the focused
//  track queues one FocusChanged after its ItemsRemoved, on the active playlist only, as item events are:
//  at step 5 (the Delete key on the active A, focus on the last of the run) the panel heard the removal,
//  then focus go to none, then to 2, and -removeIndices: writes no focus before its removal, so at least
//  the change to none was the host's. The fake's events carry no index, so one event is what it can
//  express; with focus already on the first track after the run, the write of that place that follows
//  changes nothing and queues none (the record doesn't tell whether its change to 2 was the host's or that
//  write's). A removal only above the focus queues none (inferred: its track stays, as for an insert). An
//  undo or a redo puts back the selection and focus its point was made with, as the host's were read back.
//
//  FakeDetector and FakeProbe stand in for detection and the scroll view. A window is the real
//  detectWindow, a job the real detectFull or detectSpan, as GroupDetectionService runs them, and the
//  probe's geometry the real PlaylistLayoutModel, so a test that uses them links DetectionCore.mm,
//  GroupLayout.mm and PlaylistLayoutModel.mm.
//
//  No "Tests" suffix in the name, so run_tests.sh doesn't make a binary of it.
//

#pragma once

#import <Foundation/Foundation.h>

#include "../src/Core/DetectionCore.h"
#include "../src/Core/GroupBuilder.h"
#include "../src/Core/GroupLayout.h"
#import "../src/Core/PlaylistLayoutModel.h"
#include "simplaylist/PlaylistActionPlan.h"
#include "simplaylist/PlaylistEditHost.h"
#include "simplaylist/PlaylistHost.h"
#include "../src/Core/CoreNames.h"
#include "../src/Core/PlaylistViewportSession.h"

#include <algorithm>
#include <cstdint>
#include <functional>
#include <memory>
#include <numeric>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

namespace simplaylist_test {

struct FakeTrack {
    std::string path;
    std::string header;
    std::string subgroup;
    double length = 0;
    uint32_t subsong = 0;
};

// The metadb: each track's tags, by path, as they are now. A playlist's tracks are handles, so a list taken
// from it keeps its tracks and their order but reads their tags here, when it's read, as the host's handles do.
using FakeMetadb = std::unordered_map<std::string, FakeTrack>;

class FakeTrackList final : public simplaylist::TrackList {
public:
    // notesPending: taken while a note waited for its flush, which SdkPlaylistHost never patches.
    explicit FakeTrackList(std::vector<FakeTrack> tracks, std::shared_ptr<const FakeMetadb> metadb = nullptr,
                           bool notesPending = false)
        : m_tracks(std::move(tracks)), m_metadb(std::move(metadb)), m_notesPending(notesPending) {}

    size_t count() const override { return m_tracks.size(); }
    uint64_t locationHash(size_t i) const override {
        return simplaylist::hashTrackLocation(m_tracks[i].path.c_str(), m_tracks[i].subsong);
    }
    // The location: the same path and subsong is the same track, wherever it is, as one handle is.
    uint64_t identity(size_t i) const override { return locationHash(i); }

    // Its path, with the tags the metadb has for it now.
    const FakeTrack &track(size_t i) const {
        if (m_metadb) {
            const auto now = m_metadb->find(m_tracks[i].path);
            if (now != m_metadb->end()) return now->second;
        }
        return m_tracks[i];
    }

    // The tracks as handles: what the list was taken with, whatever the metadb says now.
    const std::vector<FakeTrack> &handles() const { return m_tracks; }
    const std::shared_ptr<const FakeMetadb> &metadb() const { return m_metadb; }
    bool notesPending() const { return m_notesPending; }

private:
    const std::vector<FakeTrack> m_tracks;
    const std::shared_ptr<const FakeMetadb> m_metadb;
    const bool m_notesPending;
};

// Patched lists that didn't match the playlist they were made for, in any host in the process: a table that ends with
// any has a flush that missed an edit, or a patch that's wrong (E1).
inline int g_fakePatchMismatches = 0;

// on_changed_sorted's tracks, by path, as onTracksChanged names them. merged: one FakePlaylistHost::mergeChangedTracks
// made, which it adds to in place while nothing else holds it, as SdkPlaylistHost does.
class FakeChangedTracks final : public simplaylist::ChangedTracks {
public:
    explicit FakeChangedTracks(const std::vector<std::string> &paths, bool merged = false)
        : m_paths(paths.begin(), paths.end()), m_merged(merged) {}

    size_t count() const override { return m_paths.size(); }
    const std::set<std::string> &paths() const { return m_paths; }
    bool merged() const { return m_merged; }
    void add(const std::set<std::string> &paths) { m_paths.insert(paths.begin(), paths.end()); }
    std::vector<simplaylist::IndexRange> positionsIn(const simplaylist::TrackList &tracks) const override {
        const auto &list = dynamic_cast<const FakeTrackList &>(tracks);
        std::vector<simplaylist::IndexRange> positions;
        for (size_t i = 0; i < list.count(); i++) {
            if (!m_paths.count(list.track(i).path)) continue;
            if (!positions.empty() && positions.back().end == i) {
                positions.back().end = i + 1;
            } else {
                positions.push_back({i, i + 1});
            }
        }
        return positions;
    }

private:
    std::set<std::string> m_paths;
    const bool m_merged;
};

enum class FakeEvent {
    PlaylistCreated,
    PlaylistsRemoved,
    PlaylistsReordered,
    PlaylistRenamed,
    PlaylistSwitched,
    ItemsAdded,
    ItemsRemoved,
    ItemsReordered,
    ItemsModified,
    // Change no state of their own: hostEvent queues them, for a handler to read the rows by, and so do the
    // PlaylistEditHost writes that change a selection, a focus or the queue, as the host fires them.
    SelectionChanged,
    FocusChanged,
    PlaybackNewTrack,
    PlaybackStopped,
    QueueChanged,
};

// An event as pumpHeard hands it on, with where it was heard. bound: the bound callback's (D207), an item, selection
// or focus event on a watched playlist while another was active, and ref is that playlist. Otherwise
// playlist_callback_single's for the active playlist, or a set, playback or queue event, and ref is the playlist active
// when it was queued, if any.
struct FakeHeard {
    FakeEvent event = FakeEvent::QueueChanged;
    bool bound = false;
    std::optional<simplaylist::PlaylistRef> ref;
};

// What a playlist callback is told about items, inside the mutation.
struct FakeItemChange {
    enum Kind {
        Removing,   // on_items_removing: before, so the tracks are still there
        Removed,
        Added,      // on_items_added
        Reordered,  // on_items_reordered
        Modified,   // on_items_modified
        Replaced,   // on_items_replaced
    };
    Kind kind = Modified;
    simplaylist::PlaylistRef ref;
    size_t playlist = 0;  // its number then
    bool active = false;  // playlist_callback_single hears it too
    size_t oldCount = 0;
    size_t newCount = 0;
    std::vector<simplaylist::IndexRange> ranges;  // Removing and Removed in the old positions, Added where they are now
    std::vector<size_t> order;                    // Reordered: order[i] is where the track now at i was
};

inline const char *fakeEventName(FakeEvent event) {
    switch (event) {
        case FakeEvent::PlaylistCreated: return "created";
        case FakeEvent::PlaylistsRemoved: return "removed";
        case FakeEvent::PlaylistsReordered: return "reordered";
        case FakeEvent::PlaylistRenamed: return "renamed";
        case FakeEvent::PlaylistSwitched: return "switched";
        case FakeEvent::ItemsAdded: return "items_added";
        case FakeEvent::ItemsRemoved: return "items_removed";
        case FakeEvent::ItemsReordered: return "items_reordered";
        case FakeEvent::ItemsModified: return "items_modified";
        case FakeEvent::SelectionChanged: return "selection";
        case FakeEvent::FocusChanged: return "focus";
        case FakeEvent::PlaybackNewTrack: return "new_track";
        case FakeEvent::PlaybackStopped: return "stopped";
        case FakeEvent::QueueChanged: return "queue";
    }
    return "?";
}

// One entry of the playback queue, as t_playback_queue_item has it: the playlist and item numbers it was queued at,
// or SIZE_MAX for a track queued alone, and the track. Numbers, not refs, as the host's are: an entry isn't moved
// when playlists or tracks move.
struct FakeQueueEntry {
    size_t playlist = SIZE_MAX;
    size_t item = SIZE_MAX;
    FakeTrack track;
};

class FakePlaylistHost;

// saveQueue's snapshot. Its host has to outlive it.
class FakeQueueSnapshot final : public simplaylist::QueueSnapshot {
public:
    FakeQueueSnapshot(FakePlaylistHost &host, std::vector<FakeQueueEntry> entries)
        : m_host(host), m_entries(std::move(entries)) {}
    void replay() const override;  // after FakePlaylistHost
    const std::vector<FakeQueueEntry> &entries() const { return m_entries; }

private:
    FakePlaylistHost &m_host;
    const std::vector<FakeQueueEntry> m_entries;
};

// A header sort's job (P9-D11): cancel() marks it, and its done then gets nullopt when completeSorts runs it, never inside
// cancel(), as SdkPlaylistHost's comes back from the worker's hop.
class FakeSortJob final : public simplaylist::SortJob {
public:
    explicit FakeSortJob(std::shared_ptr<bool> cancelled) : m_cancelled(std::move(cancelled)) {}
    void cancel() override { *m_cancelled = true; }

private:
    std::shared_ptr<bool> m_cancelled;
};

// A header sort asked for and not yet back: what startSortOrder was given.
struct FakeSort {
    simplaylist::TrackListPtr tracks;
    std::string pattern;
    bool descending = false;
    std::function<void(std::optional<std::vector<size_t>>)> done;
    std::shared_ptr<bool> cancelled;
};

// One PlaylistEditHost call: what it was, the playlist it named (by its name then, "?" if it was gone), its
// arguments and what came of it.
struct FakeCall {
    std::string op;
    std::optional<simplaylist::PlaylistRef> ref;
    std::string playlist;
    std::string args;
};

// An import waiting for its read: what importURLs or importPaths was given.
struct FakeImport {
    bool urls = false;  // importURLs; otherwise importPaths
    simplaylist::PlaylistRef ref;
    std::optional<size_t> at;
    std::vector<std::string> items;
    bool keepOrder = false;
};

// "[2,4) [7,8)", or "none".
inline std::string fakeRunsText(const std::vector<simplaylist::IndexRange> &runs) {
    if (runs.empty()) return "none";
    std::string text;
    for (const simplaylist::IndexRange &run : runs) {
        if (!text.empty()) text += " ";
        text += "[" + std::to_string(run.begin) + "," + std::to_string(run.end) + ")";
    }
    return text;
}

inline std::string fakeAtText(std::optional<size_t> at) { return at ? std::to_string(*at) : "end"; }

class FakePlaylistHost final : public simplaylist::PlaylistHost, public simplaylist::PlaylistEditHost {
public:
    static constexpr size_t kAtEnd = SIZE_MAX;

    // The callbacks' own part, in the mutation. Unset, nothing hears it.
    std::function<void(const FakeItemChange &)> onItemChange;
    // metadb_io_callback's on_changed_sorted, with the tracks by path.
    std::function<void(const std::vector<std::string> &paths)> onTracksChanged;
    // The playlists bound panels show, which simplaylist_bound_playlist_callback watches (D207): while one isn't the
    // active playlist, its item, selection and focus events are queued too, marked bound. Empty, as with no bound
    // panel: none are.
    std::vector<simplaylist::PlaylistRef> watched;
    bool watches(const simplaylist::PlaylistRef &ref) const {
        return std::find(watched.begin(), watched.end(), ref) != watched.end();
    }

    // --- PlaylistHost ---
    // activePlaylist, itemCount and focusItem are PlaylistEditHost's too: one override serves both.

    std::optional<simplaylist::PlaylistRef> activePlaylist() override { return m_active; }
    bool exists(const simplaylist::PlaylistRef &ref) override { return find(ref) != nullptr; }
    size_t itemCount(const simplaylist::PlaylistRef &ref) override {
        const Playlist *playlist = find(ref);
        return playlist ? playlist->tracks.size() : 0;
    }
    simplaylist::TrackListPtr snapshot(const simplaylist::PlaylistRef &ref) override { return fakeSnapshot(ref); }
    // SdkPlaylistHost's: what the patch keeps from previous, if nothing else holds it, it was taken with nothing waiting
    // for a flush and its tracks at patchCheckPlaces are the playlist's, and what it takes from the playlist now. Then
    // checked against the whole playlist, as the product's debug build does: one that differs got past the places
    // checked, counts in g_fakePatchMismatches, and the whole list is handed out instead.
    simplaylist::TrackListPtr snapshotPatched(const simplaylist::PlaylistRef &ref, simplaylist::TrackListPtr previous,
                                              const simplaylist::TrackPatch &patch,
                                              simplaylist::PatchOutcome *outcome) override {
        *outcome = simplaylist::PatchOutcome::Copied;
        const Playlist *playlist = find(ref);
        if (!playlist) return nullptr;
        const bool unique = previous.use_count() == 1;
        const auto before = std::dynamic_pointer_cast<const FakeTrackList>(std::move(previous));
        const bool pendingNow = notesPending && notesPending();
        if (!before || !unique || before->notesPending() || pendingNow || before->count() != patch.oldCount ||
            playlist->tracks.size() != patch.newCount) {
            return fakeSnapshot(ref);
        }
        for (const simplaylist::PatchCheck &check : simplaylist::patchCheckPlaces(patch)) {
            const FakeTrack &held = before->handles()[check.before];
            const FakeTrack &now = playlist->tracks[check.now];
            if (held.path != now.path || held.subsong != now.subsong) {
                *outcome = simplaylist::PatchOutcome::Mismatch;
                return fakeSnapshot(ref);
            }
        }
        std::vector<FakeTrack> tracks;
        tracks.reserve(patch.newCount);
        for (const simplaylist::TrackPatch::Run &run : patch.runs) {
            for (size_t i = 0; i < run.count; i++) {
                tracks.push_back(run.kept ? before->handles()[run.from + i] : playlist->tracks[tracks.size()]);
            }
        }
        bool same = tracks.size() == playlist->tracks.size();
        for (size_t i = 0; same && i < tracks.size(); i++) {
            same = tracks[i].path == playlist->tracks[i].path && tracks[i].subsong == playlist->tracks[i].subsong;
        }
        if (!same) {
            g_fakePatchMismatches++;
            return fakeSnapshot(ref);
        }
        *outcome = simplaylist::PatchOutcome::Patched;
        return std::make_shared<const FakeTrackList>(std::move(tracks), m_metadb);
    }
    std::optional<size_t> focusItem(const simplaylist::PlaylistRef &ref) override {
        const Playlist *playlist = find(ref);
        return playlist ? playlist->focus : std::nullopt;
    }
    // SdkPlaylistHost's: into a set this made that only earlier holds, in place, otherwise a new one with both.
    // mergeWalks counts the tracks the merges went through, what they cost on main: what later adds when one builds on
    // earlier, both sets when it can't.
    size_t mergeWalks = 0;
    simplaylist::ChangedTracksPtr mergeChangedTracks(const simplaylist::ChangedTracksPtr &earlier,
                                                     const simplaylist::ChangedTracksPtr &later) override {
        if (!earlier) return later;
        if (!later) return earlier;
        const auto &first = dynamic_cast<const FakeChangedTracks &>(*earlier);
        const auto &adding = dynamic_cast<const FakeChangedTracks &>(*later).paths();
        if (first.merged() && earlier.use_count() == 1) {
            mergeWalks += adding.size();
            const_cast<FakeChangedTracks &>(first).add(adding);
            return earlier;
        }
        mergeWalks += first.paths().size() + adding.size();
        auto merged = std::make_shared<FakeChangedTracks>(std::vector<std::string>(first.paths().begin(), first.paths().end()), true);
        merged->add(adding);
        return merged;
    }

    // --- PlaylistEditHost: reads, not logged ---

    // Unless logLockReads is set: then a lock read goes into calls too, with the mask it gave, for a test that holds
    // a command to where its lock check comes among its writes.
    uint32_t lockMask(const simplaylist::PlaylistRef &ref) override {
        const Playlist *playlist = find(ref);
        const uint32_t mask = playlist ? playlist->lockMask : 0;
        if (logLockReads) logCall("lockMask", ref, "-> " + std::to_string(mask));
        return mask;
    }
    std::vector<simplaylist::IndexRange> selection(const simplaylist::PlaylistRef &ref) override {
        const Playlist *playlist = find(ref);
        return playlist ? runsOf(playlist->selected) : std::vector<simplaylist::IndexRange>();
    }
    std::optional<size_t> playingItem(const simplaylist::PlaylistRef &ref) override {
        if (!m_playing || m_playing->first != ref || !find(ref)) return std::nullopt;
        return m_playing->second;
    }
    simplaylist::TrackListPtr tracksAt(const simplaylist::PlaylistRef &ref, const std::vector<size_t> &positions) override {
        const Playlist *playlist = find(ref);
        if (!playlist) return nullptr;
        std::vector<FakeTrack> tracks;
        tracks.reserve(positions.size());
        for (size_t position : positions) {
            if (position >= playlist->tracks.size()) return nullptr;
            tracks.push_back(playlist->tracks[position]);
        }
        return std::make_shared<const FakeTrackList>(std::move(tracks), m_metadb);
    }
    // fakeSnapshot: every track, in order.
    simplaylist::TrackListPtr allTracks(const simplaylist::PlaylistRef &ref) override { return fakeSnapshot(ref); }
    // Logged, with what it was given; kept in pendingSorts until completeSorts, as the real one's done comes a later turn.
    // A pattern in uncompilablePatterns compiles to nothing: null, and nothing kept.
    simplaylist::SortJobPtr startSortOrder(simplaylist::TrackListPtr tracks, const std::string &pattern, bool descending,
                                           std::function<void(std::optional<std::vector<size_t>>)> done) override {
        const bool compiles = !uncompilablePatterns.count(pattern);
        logCall("startSortOrder", std::nullopt,
                "pattern=" + pattern + " descending=" + (descending ? "1" : "0") +
                    " n=" + std::to_string(tracks ? tracks->count() : 0) + (compiles ? "" : " -> null"));
        if (!compiles || !tracks) return nullptr;
        auto cancelled = std::make_shared<bool>(false);
        pendingSorts.push_back({std::move(tracks), pattern, descending, std::move(done), cancelled});
        return std::make_shared<FakeSortJob>(cancelled);
    }
    // Tracks by location, read from the metadb when they're read, as handles are.
    simplaylist::TrackListPtr tracksFromLocations(const std::vector<std::string> &paths,
                                                  const std::vector<uint32_t> &subsongs) override {
        if (paths.size() != subsongs.size()) return nullptr;
        std::vector<FakeTrack> tracks(paths.size());
        for (size_t i = 0; i < paths.size(); i++) {
            tracks[i].path = paths[i];
            tracks[i].subsong = subsongs[i];
        }
        return std::make_shared<const FakeTrackList>(std::move(tracks), m_metadb);
    }
    size_t queueCount() override { return m_queue.size(); }

    // --- PlaylistEditHost: writes, logged ---

    void undoBackup(const simplaylist::PlaylistRef &ref) override {
        if (Playlist *playlist = find(ref)) {
            playlist->undo.push_back({playlist->tracks, playlist->selected, playlist->focus});
            playlist->redo.clear();
        }
        logCall("undoBackup", ref, "");
    }
    // As M4 measured (DEVLOG): every track removed, then the point's added at 0, whatever the edit undone was. The
    // redo point is made before those events, and a redo's is used up after them, so redo has one inside both.
    bool undoRestore(const simplaylist::PlaylistRef &ref) override {
        Playlist *playlist = find(ref);
        const bool restored = playlist && !playlist->undo.empty();
        if (restored) {
            const UndoPoint point = std::move(playlist->undo.back());
            playlist->undo.pop_back();
            playlist->redo.push_back({playlist->tracks, playlist->selected, playlist->focus});
            replaceAll(*playlist, ref, point);
        }
        logCall("undoRestore", ref, restored ? "" : "-> none");
        return restored;
    }
    bool redoRestore(const simplaylist::PlaylistRef &ref) override {
        Playlist *playlist = find(ref);
        const bool restored = playlist && !playlist->redo.empty();
        if (restored) {
            const UndoPoint point = playlist->redo.back();
            playlist->undo.push_back({playlist->tracks, playlist->selected, playlist->focus});
            replaceAll(*playlist, ref, point);
            playlist->redo.pop_back();
        }
        logCall("redoRestore", ref, restored ? "" : "-> none");
        return restored;
    }
    void setSelection(const simplaylist::PlaylistRef &ref, const std::vector<simplaylist::IndexRange> &runs) override {
        if (Playlist *playlist = find(ref)) {
            std::vector<bool> selected(playlist->tracks.size(), false);
            for (const simplaylist::IndexRange &run : clipped(runs, selected.size())) {
                std::fill(selected.begin() + (std::ptrdiff_t)run.begin, selected.begin() + (std::ptrdiff_t)run.end, true);
            }
            if (selected != playlist->selected) {
                playlist->selected = std::move(selected);
                itemEvent(ref, FakeEvent::SelectionChanged);
            }
        }
        logCall("setSelection", ref, fakeRunsText(runs));
    }
    // Past the end, no focus: SIZE_MAX clears it on the host, as an appended import's did before B4c (D57).
    void setFocusItem(const simplaylist::PlaylistRef &ref, size_t item) override {
        if (Playlist *playlist = find(ref)) {
            const std::optional<size_t> focus = item < playlist->tracks.size() ? std::optional<size_t>(item) : std::nullopt;
            if (focus != playlist->focus) {
                playlist->focus = focus;
                itemEvent(ref, FakeEvent::FocusChanged);
            }
        }
        logCall("setFocusItem", ref, item == SIZE_MAX ? "none" : std::to_string(item));
    }
    // One removing and one removed for all the runs, as one mask is on the host.
    bool removeItems(const simplaylist::PlaylistRef &ref, const std::vector<simplaylist::IndexRange> &runs) override {
        Playlist *playlist = find(ref);
        const bool allowed = playlist && simplaylist::lockAllows(playlist->lockMask, simplaylist::LockFilter::Remove);
        if (allowed) removeRuns(*playlist, ref, clipped(runs, playlist->tracks.size()));
        logCall("removeItems", ref, fakeRunsText(runs) + (allowed ? "" : " -> refused"));
        return allowed;
    }
    bool reorderItems(const simplaylist::PlaylistRef &ref, const std::vector<size_t> &order) override {
        Playlist *playlist = find(ref);
        const bool allowed = playlist && simplaylist::lockAllows(playlist->lockMask, simplaylist::LockFilter::Reorder) &&
                             isPermutation(order, playlist->tracks.size());
        if (allowed) applyOrder(*playlist, ref, order);
        std::string args;
        for (size_t i = 0; i < order.size(); i++) args += (i ? " " : "") + std::to_string(order[i]);
        logCall("reorderItems", ref, args + (allowed ? "" : " -> refused"));
        return allowed;
    }
    // The tracks as the list was taken, which another host's list isn't: std::bad_cast, as SdkPlaylistHost's
    // handlesOf throws. With failInserts set, nothing goes in. duringInsert runs once the tracks are in.
    std::optional<size_t> insertTracks(const simplaylist::PlaylistRef &ref, std::optional<size_t> at,
                                       const simplaylist::TrackList &tracks, bool select) override {
        const auto &list = dynamic_cast<const FakeTrackList &>(tracks);
        Playlist *playlist = find(ref);
        std::optional<size_t> first;
        if (playlist && !failInserts && simplaylist::lockAllows(playlist->lockMask, simplaylist::LockFilter::Add)) {
            first = simplaylist::resolveInsertion(at, playlist->tracks.size());
            addTracks(*playlist, ref, *first, list.handles(), select);
        }
        logCall("insertTracks", ref,
                "at=" + fakeAtText(at) + " n=" + std::to_string(list.count()) + " select=" + (select ? "1" : "0") +
                    " -> " + (first ? std::to_string(*first) : failInserts ? "failed" : "refused"));
        if (first && duringInsert) duringInsert();
        return first;
    }
    // By sortKey, stably; a null pattern shuffles from the host's own seed, the same on every run.
    bool sortByFormat(const simplaylist::PlaylistRef &ref, const char *patternOrNull, bool selectionOnly) override {
        Playlist *playlist = find(ref);
        const bool allowed = playlist && simplaylist::lockAllows(playlist->lockMask, simplaylist::LockFilter::Reorder);
        if (allowed) {
            std::vector<size_t> places;
            for (size_t i = 0; i < playlist->tracks.size(); i++) {
                if (!selectionOnly || playlist->selected[i]) places.push_back(i);
            }
            std::vector<size_t> moved = places;
            if (patternOrNull) {
                const std::string pattern = patternOrNull;
                std::stable_sort(moved.begin(), moved.end(), [&](size_t a, size_t b) {
                    return keyOf(playlist->tracks[a], pattern) < keyOf(playlist->tracks[b], pattern);
                });
            } else {
                for (size_t i = moved.size(); i > 1; i--) std::swap(moved[i - 1], moved[nextShuffle() % i]);
            }
            std::vector<size_t> order(playlist->tracks.size());
            std::iota(order.begin(), order.end(), (size_t)0);
            for (size_t k = 0; k < places.size(); k++) order[places[k]] = moved[k];
            applyOrder(*playlist, ref, order);
        }
        logCall("sortByFormat", ref,
                std::string("pattern=") + (patternOrNull ? patternOrNull : "null") +
                    " selection=" + (selectionOnly ? "1" : "0") + (allowed ? "" : " -> refused"));
        return allowed;
    }
    // Wait in pendingImports for completeImport. As importURLsAsync and importFb2kPathsAsync do, nothing waits when
    // there's nothing to read or the playlist is gone.
    void importURLs(const simplaylist::PlaylistRef &ref, std::optional<size_t> at, std::vector<std::string> urls,
                    bool keepOrder) override {
        logCall("importURLs", ref,
                "at=" + fakeAtText(at) + " n=" + std::to_string(urls.size()) + " keepOrder=" + (keepOrder ? "1" : "0"));
        if (!urls.empty() && find(ref)) pendingImports.push_back({true, ref, at, std::move(urls), keepOrder});
    }
    void importPaths(const simplaylist::PlaylistRef &ref, std::optional<size_t> at, std::vector<std::string> paths) override {
        logCall("importPaths", ref, "at=" + fakeAtText(at) + " n=" + std::to_string(paths.size()));
        if (!paths.empty() && find(ref)) pendingImports.push_back({false, ref, at, std::move(paths), false});
    }
    // Recorded in defaultActions. The queue is flushed one hop later, posted: the controller's double click
    // replays a saved queue after the hop because the host's flush comes after the call (its comment; not measured).
    void executeDefaultAction(const simplaylist::PlaylistRef &ref, size_t item) override {
        if (find(ref) && item < itemCount(ref)) {
            defaultActions.emplace_back(ref, item);
            post([this] {
                if (m_queue.empty()) return;
                m_queue.clear();
                queue(FakeEvent::QueueChanged);
            });
        }
        logCall("executeDefaultAction", ref, std::to_string(item));
    }
    // A read, but logged: where it comes among the writes is what a replay gets back.
    simplaylist::QueueSnapshotPtr saveQueue() override {
        logCall("saveQueue", std::nullopt, "n=" + std::to_string(m_queue.size()));
        return std::make_shared<const FakeQueueSnapshot>(*this, m_queue);
    }
    // queue_add_item_playlist: nothing if there's no such item.
    void queueItem(const simplaylist::PlaylistRef &ref, size_t item) override {
        const Playlist *playlist = find(ref);
        if (playlist && item < playlist->tracks.size()) {
            m_queue.push_back({indexOf(ref), item, playlist->tracks[item]});
            queue(FakeEvent::QueueChanged);
        }
        logCall("queueItem", ref, std::to_string(item));
    }
    void togglePlayPause() override {
        playPauseToggles++;
        logCall("togglePlayPause", std::nullopt, "");
    }
    // A read, not logged: playbackActive, or a playing track set with setPlaying.
    bool isPlaying() override { return playbackActive || m_playing.has_value(); }

    // --- Browsing (p7-design W15): reads not logged; the router's two verbs logged as writes ---

    bool browsingOn() override { return browsing; }
    // What roles gives in mode 1, as the router's resolved owner would; None in mode 0, whatever roles says.
    simplaylist::PlaylistRole roleOf(const simplaylist::PlaylistRef &ref) override {
        if (!browsing || !find(ref)) return simplaylist::PlaylistRole::None;
        for (const auto &role : roles) {
            if (role.first == ref) return role.second;
        }
        return simplaylist::PlaylistRole::None;
    }
    // Recorded in browserPlays, when the router would fork: mode 1, the Browser, a place inside it, and refuseBrowserPlays
    // unset. As the fork's start in Now Playing is the default action there, the queue is flushed one hop later, posted, as
    // executeDefaultAction's is. Otherwise nothing starts or flushes, false comes back, and the call log says "-> refused".
    bool playFromBrowser(const simplaylist::PlaylistRef &ref, size_t item) override {
        const bool forked =
            !refuseBrowserPlays && roleOf(ref) == simplaylist::PlaylistRole::Browser && item < itemCount(ref);
        if (forked) {
            browserPlays.emplace_back(ref, item);
            post([this] {
                if (m_queue.empty()) return;
                m_queue.clear();
                queue(FakeEvent::QueueChanged);
            });
        }
        logCall("playFromBrowser", ref, std::to_string(item) + (forked ? "" : " -> refused"));
        return forked;
    }
    // queue_add_item for each track at those places, by handle (no playlist or item), in the order given; places past the
    // end left out. Nothing in mode 0, as the router's addToQueue refuses there.
    void queueTracks(const simplaylist::PlaylistRef &ref, const std::vector<size_t> &positions) override {
        const Playlist *playlist = find(ref);
        std::string args;
        for (size_t position : positions) {
            if (!args.empty()) args += ",";
            args += std::to_string(position);
            if (browsing && playlist && position < playlist->tracks.size()) {
                m_queue.push_back({SIZE_MAX, SIZE_MAX, playlist->tracks[position]});
                queue(FakeEvent::QueueChanged);
            }
        }
        logCall("queueTracks", ref, args);
    }
    // Recorded in browserShows, with the places inside the playlist, when the router would show them (W16): mode 1, not
    // from the Browser, at least one place inside, and refuseShows unset. Logged as written, with " -> refused" when not.
    // Nothing else changes: the Browser's own list is the router's to fill, tested with it (JLPlayRouterTests.cpp).
    bool show(const simplaylist::PlaylistRef &ref, const std::vector<size_t> &positions) override {
        const Playlist *playlist = find(ref);
        std::string args;
        std::vector<size_t> inside;
        for (size_t position : positions) {
            if (!args.empty()) args += ",";
            args += std::to_string(position);
            if (playlist && position < playlist->tracks.size()) inside.push_back(position);
        }
        const bool shown =
            browsing && !refuseShows && roleOf(ref) != simplaylist::PlaylistRole::Browser && !inside.empty();
        if (shown) browserShows.emplace_back(ref, inside);
        logCall("show", ref, args + (shown ? "" : " -> refused"));
        return shown;
    }

    // --- The edit host's record, and what a test sets ---

    bool browsing = false;                // browsingOn(): jl.browsing.enabled 1, as the router applied it
    bool playbackActive = false;          // isPlaying(), with nothing set by setPlaying
    // The router's resolved roles, which roleOf answers in mode 1.
    std::vector<std::pair<simplaylist::PlaylistRef, simplaylist::PlaylistRole>> roles;
    std::vector<std::pair<simplaylist::PlaylistRef, size_t>> browserPlays;
    // playFromBrowser refused as the router refuses a fork with no Now Playing or one locked against adds or removes.
    bool refuseBrowserPlays = false;
    // What show took, and show refused as the router refuses a Browser locked against adds or removes (W16).
    std::vector<std::pair<simplaylist::PlaylistRef, std::vector<size_t>>> browserShows;
    bool refuseShows = false;

    std::vector<FakeCall> calls;
    bool logLockReads = false;  // lockMask goes into calls too
    std::vector<std::pair<simplaylist::PlaylistRef, size_t>> defaultActions;
    int playPauseToggles = 0;
    std::vector<FakeImport> pendingImports;
    size_t importDropped = 0;  // tracks an import read for a playlist gone by then
    size_t importRefused = 0;  // tracks an import read for a playlist whose lock refused adds by then
    // sortByFormat's key for a track, with its tags as the metadb has them now. Unset: its path. A header sort's too.
    std::function<std::string(const FakeTrack &track, const std::string &pattern)> sortKey;
    // Header sorts asked for and not back yet (startSortOrder), and patterns that compile to nothing there.
    std::vector<FakeSort> pendingSorts;
    std::set<std::string> uncompilablePatterns;

    // Every header sort asked for comes back, oldest first: one cancelled with nullopt, any other with the order that sorts
    // the list it was given by sortKey, stably both ways (only the keys' comparison is reversed, so ties keep their order),
    // in reorderItems's form. failSorts: each comes back with nullopt, as a sort that threw.
    bool failSorts = false;
    void completeSorts() {
        std::vector<FakeSort> sorts = std::move(pendingSorts);
        pendingSorts.clear();
        for (FakeSort &sort : sorts) {
            if (*sort.cancelled || failSorts) {
                sort.done(std::nullopt);
                continue;
            }
            const auto &list = dynamic_cast<const FakeTrackList &>(*sort.tracks);
            std::vector<std::string> keys;
            keys.reserve(list.count());
            for (size_t i = 0; i < list.count(); i++) keys.push_back(keyOf(list.handles()[i], sort.pattern));
            std::vector<size_t> order(list.count());
            std::iota(order.begin(), order.end(), (size_t)0);
            const bool descending = sort.descending;
            std::stable_sort(order.begin(), order.end(), [&](size_t a, size_t b) {
                return descending ? keys[b] < keys[a] : keys[a] < keys[b];
            });
            sort.done(std::move(order));
        }
    }
    // insertTracks fails as playlist_insert_items can when something other than the lock a command read refuses
    // (its SIZE_MAX): nothing goes in, nullopt comes back, and the call log says "-> failed".
    bool failInserts = false;
    // Other components' code run by an insert's callbacks, which can edit: called once the tracks are in and the
    // insert is logged, before insertTracks returns. Unset, nothing runs.
    std::function<void()> duringInsert;

    // "op playlist args; ...", in order.
    std::string callLog() const {
        std::string text;
        for (const FakeCall &call : calls) {
            if (!text.empty()) text += "; ";
            text += call.op;
            if (!call.playlist.empty()) text += " " + call.playlist;
            if (!call.args.empty()) text += " " + call.args;
        }
        return text;
    }

    void setLockMask(const simplaylist::PlaylistRef &ref, uint32_t mask) {
        if (Playlist *playlist = find(ref)) playlist->lockMask = mask;
    }
    void setPlaying(const simplaylist::PlaylistRef &ref, size_t item) { m_playing = std::make_pair(ref, item); }
    void stopPlaying() { m_playing.reset(); }
    size_t undoDepth(const simplaylist::PlaylistRef &ref) const {
        const Playlist *playlist = find(ref);
        return playlist ? playlist->undo.size() : 0;
    }
    size_t redoDepth(const simplaylist::PlaylistRef &ref) const {
        const Playlist *playlist = find(ref);
        return playlist ? playlist->redo.size() : 0;
    }
    const std::vector<FakeQueueEntry> &queueEntries() const { return m_queue; }

    // The read of pendingImports[i] is done and found these tracks, in the order to insert them: the sort an import
    // makes is ImportSorter's, tested on its own. Then the fake's copy of the sequence PlaylistImport.mm's
    // on_completion runs, written to match it by hand: the playlist found by ref; planImportInsert (the product's own
    // function) on its count and lock now, which refuses with nothing written when the lock refuses adds (counted in
    // importRefused, where the product logs) and otherwise gives at, or the end if at is nullopt or past it; then
    // through the logged writes an undo point, the selection cleared, the tracks inserted there and selected, and
    // focus on the first index the insert returns, none if it failed. A test that calls this tests this copy, not
    // on_completion, which no suite runs and no --listops step drives. It isn't shared through PlaylistEditHost
    // because on_completion finds the playlist's number once and makes each SDK call by it, and through
    // SdkPlaylistHost every call would look the playlist up by ref again (a playlist moved inside a write's callbacks
    // would be followed, not written at its old number), the selection clear would read the count and pass a mask
    // in place of bit_array_false, the insert would read the count and place it again, and the interface can't tell
    // a gone playlist (its console line) from an empty one.
    void completeImport(size_t i, const std::vector<FakeTrack> &found) {
        const FakeImport import = pendingImports[i];
        pendingImports.erase(pendingImports.begin() + (std::ptrdiff_t)i);
        if (found.empty()) return;
        logCall("importDone", import.ref, "n=" + std::to_string(found.size()));
        if (!find(import.ref)) {
            importDropped += found.size();
            return;
        }
        know(found);
        const std::optional<size_t> at =
            simplaylist::planImportInsert(import.at, itemCount(import.ref), lockMask(import.ref));
        if (!at) {
            importRefused += found.size();
            return;
        }
        undoBackup(import.ref);
        setSelection(import.ref, {});
        const std::optional<size_t> first = insertTracks(import.ref, *at, FakeTrackList(found, m_metadb), true);
        if (first) setFocusItem(import.ref, *first);
    }

    // FakeQueueSnapshot::replay, one entry: decideQueueReplay with the checks the controller's replay makes, then
    // queue_add_item_playlist by the saved numbers, or queue_add_item with the track. The saved number is looked up
    // as it is now, so a tab reorder that puts the same track at the same place in another playlist is taken for
    // the saved place (a quirk, kept).
    void replayQueueEntry(const FakeQueueEntry &entry) {
        const bool playlistValid = entry.playlist != SIZE_MAX && entry.playlist < m_playlists.size();
        const bool itemValid = playlistValid && entry.item < m_playlists[entry.playlist].tracks.size();
        const bool sameTrack = itemValid && sameLocation(m_playlists[entry.playlist].tracks[entry.item], entry.track);
        if (simplaylist::decideQueueReplay(playlistValid, itemValid, sameTrack) == simplaylist::QueueReplay::AtSavedPlace) {
            queueItem(m_playlists[entry.playlist].ref, entry.item);
            return;
        }
        m_queue.push_back({SIZE_MAX, SIZE_MAX, entry.track});
        queue(FakeEvent::QueueChanged);
        logCall("queueTrack", std::nullopt, entry.track.path);
    }

    // --- Reads the host's interface doesn't have ---

    std::shared_ptr<const FakeTrackList> fakeSnapshot(const simplaylist::PlaylistRef &ref) {
        const Playlist *playlist = find(ref);
        return playlist ? std::make_shared<const FakeTrackList>(playlist->tracks, m_metadb, notesPending && notesPending())
                        : nullptr;
    }
    // Whether something's noted for a flush that hasn't run: the test's PlaylistChangeFlush, when it has one.
    std::function<bool()> notesPending;
    // The number the host knows it by right now. SIZE_MAX when gone.
    size_t indexOf(const simplaylist::PlaylistRef &ref) const {
        for (size_t i = 0; i < m_playlists.size(); i++) {
            if (m_playlists[i].ref == ref) return i;
        }
        return SIZE_MAX;
    }
    // playlist_get_guid: the playlist the host knows by this number right now.
    std::optional<simplaylist::PlaylistRef> refAt(size_t index) const {
        if (index >= m_playlists.size()) return std::nullopt;
        return m_playlists[index].ref;
    }
    std::string nameOf(const simplaylist::PlaylistRef &ref) const {
        const Playlist *playlist = find(ref);
        return playlist ? playlist->name : std::string();
    }
    size_t playlistCount() const { return m_playlists.size(); }

    // --- Playlists ---

    // create_playlist. A new GUID every time, whatever the name: duplicates and recycler restores
    // get new ones on the real host too.
    simplaylist::PlaylistRef createPlaylist(const std::string &name, std::vector<FakeTrack> tracks = {},
                                            size_t at = kAtEnd) {
        know(tracks);
        Playlist playlist{nextRef(), name, std::move(tracks), std::nullopt};
        playlist.selected.assign(playlist.tracks.size(), false);
        const simplaylist::PlaylistRef ref = playlist.ref;
        const size_t index = std::min(at, m_playlists.size());
        m_playlists.insert(m_playlists.begin() + (std::ptrdiff_t)index, std::move(playlist));
        queue(FakeEvent::PlaylistCreated);
        return ref;
    }

    // set_active_playlist. Nothing happens if it's already active.
    void activate(const std::optional<simplaylist::PlaylistRef> &ref) {
        if (ref == m_active) return;
        if (ref && !exists(*ref)) return;
        m_active = ref;
        queue(FakeEvent::PlaylistSwitched);
    }

    // remove_playlist: removing the active one leaves none active.
    void removePlaylist(const simplaylist::PlaylistRef &ref) {
        const size_t index = indexOf(ref);
        if (index == SIZE_MAX) return;
        m_playlists.erase(m_playlists.begin() + (std::ptrdiff_t)index);
        queue(FakeEvent::PlaylistsRemoved);
        if (m_active == ref) activate(std::nullopt);
    }

    // remove_playlist_switch, as the SDK's helper does it: remove, then activate what took its
    // number, or the new last one.
    void removePlaylistSwitch(const simplaylist::PlaylistRef &ref) {
        const bool wasActive = (m_active == ref);
        const size_t index = indexOf(ref);
        removePlaylist(ref);
        if (wasActive && !m_playlists.empty()) {
            activate(m_playlists[std::min(index, m_playlists.size() - 1)].ref);
        }
    }

    void movePlaylist(const simplaylist::PlaylistRef &ref, size_t to) {
        const size_t from = indexOf(ref);
        if (from == SIZE_MAX) return;
        Playlist playlist = std::move(m_playlists[from]);
        m_playlists.erase(m_playlists.begin() + (std::ptrdiff_t)from);
        m_playlists.insert(m_playlists.begin() + (std::ptrdiff_t)std::min(to, m_playlists.size()), std::move(playlist));
        queue(FakeEvent::PlaylistsReordered);
    }

    void renamePlaylist(const simplaylist::PlaylistRef &ref, const std::string &name) {
        if (Playlist *playlist = find(ref)) {
            playlist->name = name;
            queue(FakeEvent::PlaylistRenamed);
        }
    }

    // --- Items ---

    void insertTracks(const simplaylist::PlaylistRef &ref, size_t at, const std::vector<FakeTrack> &tracks) {
        Playlist *playlist = find(ref);
        if (!playlist) return;
        know(tracks);
        const size_t oldCount = playlist->tracks.size();
        const size_t index = std::min(at, oldCount);
        playlist->tracks.insert(playlist->tracks.begin() + (std::ptrdiff_t)index, tracks.begin(), tracks.end());
        playlist->selected.insert(playlist->selected.begin() + (std::ptrdiff_t)index, tracks.size(), false);
        playlist->focus = focusAfterInsert(playlist->focus, index, tracks.size());
        FakeItemChange change = changeOf(FakeItemChange::Added, ref, oldCount);
        change.ranges.push_back({index, index + tracks.size()});
        tell(change);
        itemEvent(ref, FakeEvent::ItemsAdded);
    }

    void removeTracks(const simplaylist::PlaylistRef &ref, size_t begin, size_t end) {
        Playlist *playlist = find(ref);
        if (!playlist) return;
        end = std::min(end, playlist->tracks.size());
        if (begin >= end) return;
        const size_t oldCount = playlist->tracks.size();
        FakeItemChange change = changeOf(FakeItemChange::Removing, ref, oldCount);
        change.newCount = oldCount - (end - begin);
        change.ranges.push_back({begin, end});
        tell(change);
        playlist->tracks.erase(playlist->tracks.begin() + (std::ptrdiff_t)begin,
                               playlist->tracks.begin() + (std::ptrdiff_t)end);
        playlist->selected.erase(playlist->selected.begin() + (std::ptrdiff_t)begin,
                                 playlist->selected.begin() + (std::ptrdiff_t)end);
        const bool focusTaken = takesFocus(playlist->focus, {{begin, end}});
        playlist->focus = focusAfterRemoval(playlist->focus, {{begin, end}}, playlist->tracks.size());
        change.kind = FakeItemChange::Removed;
        tell(change);
        itemEvent(ref, FakeEvent::ItemsRemoved);
        if (focusTaken) itemEvent(ref, FakeEvent::FocusChanged);
    }

    // Moves [begin, end) to before position to, counted after they've been taken out.
    void moveTracks(const simplaylist::PlaylistRef &ref, size_t begin, size_t end, size_t to) {
        Playlist *playlist = find(ref);
        if (!playlist) return;
        std::vector<FakeTrack> moved(playlist->tracks.begin() + (std::ptrdiff_t)begin,
                                     playlist->tracks.begin() + (std::ptrdiff_t)end);
        playlist->tracks.erase(playlist->tracks.begin() + (std::ptrdiff_t)begin,
                               playlist->tracks.begin() + (std::ptrdiff_t)end);
        playlist->tracks.insert(playlist->tracks.begin() + (std::ptrdiff_t)to, moved.begin(), moved.end());
        // The same move on the old positions, which is what the host's order says.
        FakeItemChange change = changeOf(FakeItemChange::Reordered, ref, playlist->tracks.size());
        for (size_t i = 0; i < playlist->tracks.size(); i++) change.order.push_back(i);
        std::vector<size_t> taken(change.order.begin() + (std::ptrdiff_t)begin, change.order.begin() + (std::ptrdiff_t)end);
        change.order.erase(change.order.begin() + (std::ptrdiff_t)begin, change.order.begin() + (std::ptrdiff_t)end);
        change.order.insert(change.order.begin() + (std::ptrdiff_t)to, taken.begin(), taken.end());
        std::vector<bool> selected(playlist->selected.size());
        for (size_t i = 0; i < selected.size(); i++) selected[i] = playlist->selected[change.order[i]];
        playlist->selected = std::move(selected);
        tell(change);
        itemEvent(ref, FakeEvent::ItemsReordered);
    }

    // A tag edit the host saw: the metadb's callback and the playlist's on_items_modified, in one
    // turn, in the order given. The tracks stay where they are, so only detection can see it.
    void retag(const simplaylist::PlaylistRef &ref, size_t begin, size_t end, const std::string &header,
               bool metadbFirst = true) {
        Playlist *playlist = find(ref);
        if (!playlist) return;
        end = std::min(end, playlist->tracks.size());
        std::vector<std::string> paths;
        for (size_t i = begin; i < end; i++) {
            playlist->tracks[i].header = header;
            (*m_metadb)[playlist->tracks[i].path] = playlist->tracks[i];
            paths.push_back(playlist->tracks[i].path);
        }
        FakeItemChange change = changeOf(FakeItemChange::Modified, ref, playlist->tracks.size());
        change.ranges.push_back({begin, end});
        if (metadbFirst) tracksChanged(paths);
        tell(change);
        itemEvent(ref, FakeEvent::ItemsModified);
        if (!metadbFirst) tracksChanged(paths);
    }

    // playlist_replace_item: other tracks in these places. on_items_replaced, which the panel takes
    // as a modify.
    void replaceTracks(const simplaylist::PlaylistRef &ref, size_t at, const std::vector<FakeTrack> &tracks) {
        Playlist *playlist = find(ref);
        if (!playlist || at + tracks.size() > playlist->tracks.size()) return;
        know(tracks);
        std::copy(tracks.begin(), tracks.end(), playlist->tracks.begin() + (std::ptrdiff_t)at);
        FakeItemChange change = changeOf(FakeItemChange::Replaced, ref, playlist->tracks.size());
        change.ranges.push_back({at, at + tracks.size()});
        tell(change);
        itemEvent(ref, FakeEvent::ItemsModified);
    }

    // metadb_io's on_changed_sorted with no playlist event, such as dispatch_refresh, or a track
    // that's in no playlist.
    void tracksChanged(const std::vector<std::string> &paths) {
        if (onTracksChanged) onTracksChanged(paths);
    }

    // One of the events that change nothing here, as the host fires it for the active playlist.
    void hostEvent(FakeEvent event) { queue(event); }
    // The same in that playlist, as another component's selection or focus write there is heard: the active playlist's,
    // a bound one while it's watched and another is active, or nothing.
    void hostEventIn(const simplaylist::PlaylistRef &ref, FakeEvent event) { itemEvent(ref, event); }

    // dispatch_async to main, from a callback or a handler: it runs after what's queued now.
    void post(std::function<void()> block) {
        m_events.push_back({FakeEvent::QueueChanged, std::move(block), false, std::nullopt});
    }

    void setFocus(const simplaylist::PlaylistRef &ref, std::optional<size_t> focus) {
        if (Playlist *playlist = find(ref)) playlist->focus = focus;
    }

    // A tag edit made while nothing was watching: no event, and the tracks are where they were, so a
    // fingerprint can't see it.
    void retagUnseen(const simplaylist::PlaylistRef &ref, size_t begin, size_t end, const std::string &header) {
        Playlist *playlist = find(ref);
        if (!playlist) return;
        for (size_t i = begin; i < end && i < playlist->tracks.size(); i++) {
            playlist->tracks[i].header = header;
            (*m_metadb)[playlist->tracks[i].path] = playlist->tracks[i];
        }
    }

    // --- Events ---

    bool hasPendingEvents() const { return !m_events.empty(); }

    // Delivers what's queued, in order, including what a handler's own mutations queue, and runs
    // posted blocks in their places. Returns how many events went out. The bound callback's events
    // aren't among them: only with watched set are there any, and pumpHeard hands those on.
    size_t pump(const std::function<void(FakeEvent)> &deliver) {
        return pumpHeard([&](const FakeHeard &heard) {
            if (!heard.bound) deliver(heard.event);
        }, false);
    }

    // The same with every event and where it was heard, the bound callback's included.
    size_t pumpHeard(const std::function<void(const FakeHeard &)> &deliver) { return pumpHeard(deliver, true); }

private:
    // What undoBackup keeps: the tracks, their selection and the focus, which an undo or a redo puts back, as p4-base's
    // --listops read the host's back (steps 6-8, 20 and 22). Tags aren't part of it: they're the metadb's, now, as for
    // any track.
    struct UndoPoint {
        std::vector<FakeTrack> tracks;
        std::vector<bool> selected;
        std::optional<size_t> focus;
    };

    struct Playlist {
        simplaylist::PlaylistRef ref;
        std::string name;
        std::vector<FakeTrack> tracks;
        std::optional<size_t> focus;
        std::vector<bool> selected;  // one a track, moved with it
        uint32_t lockMask = 0;
        std::vector<UndoPoint> undo;
        std::vector<UndoPoint> redo;
    };

    const Playlist *find(const simplaylist::PlaylistRef &ref) const {
        const size_t index = indexOf(ref);
        return index == SIZE_MAX ? nullptr : &m_playlists[index];
    }
    Playlist *find(const simplaylist::PlaylistRef &ref) {
        const size_t index = indexOf(ref);
        return index == SIZE_MAX ? nullptr : &m_playlists[index];
    }

    // --- The edit host's own ---

    // The set flags as runs, ascending and apart.
    static std::vector<simplaylist::IndexRange> runsOf(const std::vector<bool> &flags) {
        std::vector<simplaylist::IndexRange> runs;
        for (size_t i = 0; i < flags.size(); i++) {
            if (!flags[i]) continue;
            if (!runs.empty() && runs.back().end == i) {
                runs.back().end = i + 1;
            } else {
                runs.push_back({i, i + 1});
            }
        }
        return runs;
    }

    // Cut at count, in order, and joined where they meet or overlap.
    static std::vector<simplaylist::IndexRange> clipped(std::vector<simplaylist::IndexRange> runs, size_t count) {
        std::sort(runs.begin(), runs.end(),
                  [](const simplaylist::IndexRange &a, const simplaylist::IndexRange &b) { return a.begin < b.begin; });
        std::vector<simplaylist::IndexRange> out;
        for (simplaylist::IndexRange run : runs) {
            run.end = std::min(run.end, count);
            if (run.begin >= run.end) continue;
            if (!out.empty() && run.begin <= out.back().end) {
                out.back().end = std::max(out.back().end, run.end);
            } else {
                out.push_back(run);
            }
        }
        return out;
    }

    static bool isPermutation(const std::vector<size_t> &order, size_t count) {
        if (order.size() != count) return false;
        std::vector<bool> seen(count, false);
        for (size_t from : order) {
            if (from >= count || seen[from]) return false;
            seen[from] = true;
        }
        return true;
    }

    static bool sameLocation(const FakeTrack &a, const FakeTrack &b) { return a.path == b.path && a.subsong == b.subsong; }

    std::string keyOf(const FakeTrack &track, const std::string &pattern) const {
        if (!sortKey) return track.path;
        const auto now = m_metadb->find(track.path);
        FakeTrack tagged = now != m_metadb->end() ? now->second : track;
        tagged.path = track.path;
        tagged.subsong = track.subsong;
        return sortKey(tagged, pattern);
    }

    uint64_t nextShuffle() {
        m_shuffleSeed ^= m_shuffleSeed << 13;
        m_shuffleSeed ^= m_shuffleSeed >> 7;
        m_shuffleSeed ^= m_shuffleSeed << 17;
        return m_shuffleSeed;
    }

    void logCall(const char *op, const std::optional<simplaylist::PlaylistRef> &ref, std::string args) {
        FakeCall call;
        call.op = op;
        call.ref = ref;
        if (ref) {
            const Playlist *playlist = find(*ref);
            call.playlist = playlist ? playlist->name : "?";
        }
        call.args = std::move(args);
        calls.push_back(std::move(call));
    }

    // The host's focus after count tracks went in before index: it moves with its track. Measured in p4-base's
    // --listops, step 15 (edited_capture): one track put at 0 of the active A by an edit from elsewhere took A's focus
    // 7 -> 8, and the selection [5,8) -> [6,9) with it, with no controller write to A and no focus change heard. Not in
    // the record: an insert at the focused track's own place, which moves it too here, as it's the track pushed down.
    static std::optional<size_t> focusAfterInsert(std::optional<size_t> focus, size_t index, size_t count) {
        if (!focus || *focus < index) return focus;
        return *focus + count;
    }

    // The host's focus after runs (ascending and apart, as clipped gives them) went from a list now newCount long:
    // down by the tracks that went before it, so it stays on its track, and if its own track went, it lands on the
    // first track after it that stayed. Measured in p4-base's --listops for the focused track going as the last of its
    // run, from A while B was active, with no controller write to A's focus: step 19 (cross_move) took [10,13) out of
    // 47 and A's focus 12 -> 10; step 26 (tabs_move) took [2,5) out of 47 and 4 -> 2. Step 5 (the Delete key on the
    // active A, [2,9) out of 40, focus 8) read back 2 as well, but the controller writes 2 after its removal, so it
    // doesn't tell. Not in the record: tracks going only before a focus that stays (the same count, inferred), and the
    // focused track going with none after it staying (no focus here, as one past the end always went).
    static std::optional<size_t> focusAfterRemoval(std::optional<size_t> focus,
                                                   const std::vector<simplaylist::IndexRange> &runs, size_t newCount) {
        if (!focus) return focus;
        size_t before = 0;
        for (const simplaylist::IndexRange &run : runs) {
            if (run.begin >= *focus) break;
            before += std::min(run.end, *focus) - run.begin;
        }
        const size_t moved = *focus - before;
        return moved < newCount ? std::optional<size_t>(moved) : std::nullopt;
    }

    // Whether runs (ascending and apart, as clipped gives them) take the focused track, which the removal then
    // follows with a focus event on the active playlist: step 5 heard one after the Delete key's removal of the
    // focused track (see the top of this file). Not one that only moves it down.
    static bool takesFocus(std::optional<size_t> focus, const std::vector<simplaylist::IndexRange> &runs) {
        if (!focus) return false;
        for (const simplaylist::IndexRange &run : runs) {
            if (*focus >= run.begin && *focus < run.end) return true;
        }
        return false;
    }

    // Before index, with their flags, heard as one add. Nothing for no tracks.
    void addTracks(Playlist &playlist, const simplaylist::PlaylistRef &ref, size_t index,
                   const std::vector<FakeTrack> &tracks, bool select) {
        if (tracks.empty()) return;
        const size_t oldCount = playlist.tracks.size();
        playlist.tracks.insert(playlist.tracks.begin() + (std::ptrdiff_t)index, tracks.begin(), tracks.end());
        playlist.selected.insert(playlist.selected.begin() + (std::ptrdiff_t)index, tracks.size(), select);
        playlist.focus = focusAfterInsert(playlist.focus, index, tracks.size());
        FakeItemChange change = changeOf(FakeItemChange::Added, ref, oldCount);
        change.ranges.push_back({index, index + tracks.size()});
        tell(change);
        itemEvent(ref, FakeEvent::ItemsAdded);
    }

    // runs as clipped gives them, heard as one removing and one removed. Nothing for none.
    void removeRuns(Playlist &playlist, const simplaylist::PlaylistRef &ref,
                    const std::vector<simplaylist::IndexRange> &runs) {
        if (runs.empty()) return;
        size_t removed = 0;
        for (const simplaylist::IndexRange &run : runs) removed += run.end - run.begin;
        const size_t oldCount = playlist.tracks.size();
        FakeItemChange change = changeOf(FakeItemChange::Removing, ref, oldCount);
        change.newCount = oldCount - removed;
        change.ranges = runs;
        tell(change);
        for (auto run = runs.rbegin(); run != runs.rend(); ++run) {
            playlist.tracks.erase(playlist.tracks.begin() + (std::ptrdiff_t)run->begin,
                                  playlist.tracks.begin() + (std::ptrdiff_t)run->end);
            playlist.selected.erase(playlist.selected.begin() + (std::ptrdiff_t)run->begin,
                                    playlist.selected.begin() + (std::ptrdiff_t)run->end);
        }
        const bool focusTaken = takesFocus(playlist.focus, runs);
        playlist.focus = focusAfterRemoval(playlist.focus, runs, playlist.tracks.size());
        change.kind = FakeItemChange::Removed;
        tell(change);
        itemEvent(ref, FakeEvent::ItemsRemoved);
        if (focusTaken) itemEvent(ref, FakeEvent::FocusChanged);
    }

    // order as isPermutation takes it, heard as one reorder.
    void applyOrder(Playlist &playlist, const simplaylist::PlaylistRef &ref, const std::vector<size_t> &order) {
        std::vector<FakeTrack> tracks;
        tracks.reserve(order.size());
        std::vector<bool> selected(order.size());
        for (size_t i = 0; i < order.size(); i++) {
            tracks.push_back(playlist.tracks[order[i]]);
            selected[i] = playlist.selected[order[i]];
        }
        playlist.tracks = std::move(tracks);
        playlist.selected = std::move(selected);
        FakeItemChange change = changeOf(FakeItemChange::Reordered, ref, playlist.tracks.size());
        change.order = order;
        tell(change);
        itemEvent(ref, FakeEvent::ItemsReordered);
    }

    // An undo or a redo: every track removed, focus with them, then the point's tracks added at 0, with its selection
    // and focus. Whether the host fires selection and focus events for those isn't measured: none are queued.
    void replaceAll(Playlist &playlist, const simplaylist::PlaylistRef &ref, const UndoPoint &point) {
        const size_t oldCount = playlist.tracks.size();
        FakeItemChange removal = changeOf(FakeItemChange::Removing, ref, oldCount);
        removal.newCount = 0;
        removal.ranges.push_back({0, oldCount});
        tell(removal);
        playlist.tracks.clear();
        playlist.selected.clear();
        playlist.focus = std::nullopt;
        removal.kind = FakeItemChange::Removed;
        tell(removal);
        itemEvent(ref, FakeEvent::ItemsRemoved);
        playlist.tracks = point.tracks;
        playlist.selected = point.selected;
        playlist.focus = point.focus;
        FakeItemChange added = changeOf(FakeItemChange::Added, ref, 0);
        added.ranges.push_back({0, point.tracks.size()});
        tell(added);
        itemEvent(ref, FakeEvent::ItemsAdded);
    }

    struct Queued {
        FakeEvent event;              // unused for a block
        std::function<void()> block;  // set for a posted block, which isn't an event
        bool bound = false;           // the bound callback's (FakeHeard)
        std::optional<simplaylist::PlaylistRef> ref;
    };

    // countBound: whether the bound callback's events count among those that went out.
    size_t pumpHeard(const std::function<void(const FakeHeard &)> &deliver, bool countBound) {
        size_t delivered = 0;
        while (!m_events.empty()) {
            Queued queued = std::move(m_events.front());
            m_events.erase(m_events.begin());
            if (queued.block) {
                queued.block();
                continue;
            }
            if (countBound || !queued.bound) delivered++;
            deliver(FakeHeard{queued.event, queued.bound, queued.ref});
        }
        return delivered;
    }

    void queue(FakeEvent event) { m_events.push_back({event, nullptr, false, m_active}); }

    // Tracks the host is given carry their tags, which are then what the metadb has for them.
    void know(const std::vector<FakeTrack> &tracks) {
        for (const FakeTrack &track : tracks) (*m_metadb)[track.path] = track;
    }

    // playlist_callback_single's for the active playlist; the bound callback's for a watched one while another is
    // active.
    void itemEvent(const simplaylist::PlaylistRef &ref, FakeEvent event) {
        if (m_active == ref) {
            queue(event);
        } else if (watches(ref)) {
            m_events.push_back({event, nullptr, true, ref});
        }
    }

    FakeItemChange changeOf(FakeItemChange::Kind kind, const simplaylist::PlaylistRef &ref, size_t count) const {
        FakeItemChange change;
        change.kind = kind;
        change.ref = ref;
        change.playlist = indexOf(ref);
        change.active = (m_active == ref);
        change.oldCount = count;
        change.newCount = count;
        return change;
    }

    // A callback may only read, so nothing it does changes the playlists under the caller.
    void tell(FakeItemChange &change) {
        if (change.kind == FakeItemChange::Added) change.newCount += change.ranges[0].end - change.ranges[0].begin;
        if (onItemChange) onItemChange(change);
    }

    // Spread over all 16 bytes, like a real GUID, so hashing them proves something.
    simplaylist::PlaylistRef nextRef() {
        simplaylist::PlaylistRef ref;
        for (uint8_t &byte : ref.bytes) {
            m_seed ^= m_seed << 13;
            m_seed ^= m_seed >> 7;
            m_seed ^= m_seed << 17;
            byte = (uint8_t)m_seed;
        }
        return ref;
    }

    std::vector<Playlist> m_playlists;
    std::shared_ptr<FakeMetadb> m_metadb = std::make_shared<FakeMetadb>();
    std::optional<simplaylist::PlaylistRef> m_active;
    std::vector<Queued> m_events;
    uint64_t m_seed = 0x9E3779B97F4A7C15ULL;
    std::optional<std::pair<simplaylist::PlaylistRef, size_t>> m_playing;
    std::vector<FakeQueueEntry> m_queue;
    uint64_t m_shuffleSeed = 0x2545F4914F6CDD1DULL;  // apart from m_seed, so a shuffle moves no ref
};

inline void FakeQueueSnapshot::replay() const {
    for (const FakeQueueEntry &entry : m_entries) m_host.replayQueueEntry(entry);
}

// Runs detection over a snapshot as GroupDetectionService does: a window on main with detectWindow, a
// span with detectSpan, inline or as a job, and the whole list with detectFull, chunk by chunk. Jobs
// wait until a test completes them, in whatever order it wants, and each answer goes to deliver with
// the token the job started with. So do the lookups of changed tracks, which have a queue of their own.
// A job or a lookup can be made to throw, as a host read can: the service's guard swallows that, and
// what asked hears of it through failed instead of an answer.
// detect() is the oracle: one buildGroups over the whole list, as before S16, with no chunks.
class FakeDetector {
public:
    using Deliver = std::function<void(uint64_t token, const simplaylist::GroupLayout &layout)>;
    using Found = std::function<void(std::vector<simplaylist::IndexRange> positions)>;
    using Failed = std::function<void()>;

    Deliver deliver;
    std::function<void(uint64_t token)> failed;  // a job whose worker threw, by the token it started with
    int failJobs = 0;   // the next this many jobs completed throw before they read anything
    int failFinds = 0;  // and the next this many lookups
    simplaylist::GroupSpec spec;
    size_t chunk = simplaylist::kDetectionChunk;  // what a job reads between looks
    int headerCalls = 0;   // what detection cost, on whichever thread it would have run
    size_t windowReads = 0;  // tracks a window read, on main
    size_t spanReads = 0;    // tracks a span prepared, inline or as a job

    // The whole list, or with base and dirty only what an edit touched.
    size_t start(uint64_t token, std::shared_ptr<const FakeTrackList> tracks,
                 simplaylist::GroupLayoutPtr base = nullptr, std::optional<simplaylist::IndexRange> dirty = std::nullopt) {
        m_jobs.push_back({token, std::move(tracks), std::move(base), dirty});
        return m_jobs.size() - 1;
    }
    size_t pendingJobs() const { return m_jobs.size(); }

    void complete(size_t i) {
        Job job = std::move(m_jobs[i]);
        m_jobs.erase(m_jobs.begin() + (std::ptrdiff_t)i);
        // The service's worker under its guard: a throw is logged and swallowed, and the job has no answer.
        std::optional<simplaylist::GroupLayout> result;
        try {
            if (failJobs > 0) {
                failJobs--;
                throw std::runtime_error("a read failed");
            }
            result = run(*job.tracks, job.base, job.dirty);
        } catch (const std::exception &) {
        }
        // As the service's worker lets go of its job, the list in it included, once it has the answer: the hop to main
        // captures none of it.
        job.tracks.reset();
        if (result) {
            deliver(job.token, *result);
        } else if (failed) {
            failed(job.token);
        }
    }
    void completeAll() {
        while (!m_jobs.empty()) complete(0);
    }

    // detectSpanNow: on main, with the fingerprint, as a job's answer has it.
    simplaylist::GroupLayout spanNow(const FakeTrackList &tracks, const simplaylist::GroupLayout &base,
                                     simplaylist::IndexRange dirty) {
        return run(tracks, std::make_shared<const simplaylist::GroupLayout>(base), dirty);
    }

    void find(std::shared_ptr<const FakeTrackList> tracks, simplaylist::ChangedTracksPtr changed, Found found,
              Failed failedFind = nullptr) {
        m_finds.push_back({std::move(tracks), std::move(changed), std::move(found), std::move(failedFind)});
    }
    size_t pendingFinds() const { return m_finds.size(); }
    void completeFind(size_t i) {
        const Find find = m_finds[i];
        m_finds.erase(m_finds.begin() + (std::ptrdiff_t)i);
        std::vector<simplaylist::IndexRange> positions;
        try {
            if (failFinds > 0) {
                failFinds--;
                throw std::runtime_error("a lookup failed");
            }
            positions = find.changed->positionsIn(*find.tracks);
        } catch (const std::exception &) {
            if (find.failed) find.failed();
            return;
        }
        find.found(positions);
    }
    void completeFinds() {
        while (!m_finds.empty()) completeFind(0);
    }

    // The oracle, with what a job adds before it comes back. Counts nothing.
    simplaylist::GroupLayout detect(const FakeTrackList &tracks) const {
        NSMutableArray<NSNumber *> *groupStarts = [NSMutableArray array];
        NSMutableArray<NSString *> *groupHeaders = [NSMutableArray array];
        NSMutableArray<NSNumber *> *subgroupStarts = [NSMutableArray array];
        NSMutableArray<NSString *> *subgroupHeaders = [NSMutableArray array];
        const bool hasSubgroups = !spec.subgroupPattern.empty();
        if (tracks.count() == 0 || !spec.grouped()) return withFingerprint(simplaylist::flatLayout(tracks.count()), tracks);

        simplaylist::GroupBuildCallbacks callbacks;
        callbacks.formatHeader = [&](size_t i) { return tracks.track(i).header.c_str(); };
        callbacks.formatSubgroup = [&](size_t i) { return tracks.track(i).subgroup.c_str(); };

        std::string currentHeader;
        SubgroupDetector detector(spec.showFirstSubgroup);
        simplaylist::buildGroups(0, tracks.count(), hasSubgroups, /* forceFirstNewGroup */ true, currentHeader, detector,
                                 callbacks, groupStarts, groupHeaders, subgroupStarts, subgroupHeaders);
        simplaylist::GroupLayout layout = simplaylist::makeGroupLayout(tracks.count(), tracks.count(), groupStarts,
                                                                       groupHeaders, subgroupStarts, subgroupHeaders);
        NSMutableArray<NSNumber *> *durations = [NSMutableArray array];
        for (NSUInteger g = 0; g < groupStarts.count; g++) {
            const size_t begin = (size_t)groupStarts[g].integerValue;
            const size_t end = g + 1 < groupStarts.count ? (size_t)groupStarts[g + 1].integerValue : tracks.count();
            double total = 0;
            for (size_t i = begin; i < end; i++) {
                if (tracks.track(i).length > 0) total += tracks.track(i).length;
            }
            [durations addObject:@(simplaylist::keptGroupDuration(total))];
        }
        layout.groupDurations = durations;
        layout.specKey = spec.key();
        return withFingerprint(layout, tracks);
    }

    // What detectWindowNow does on main.
    simplaylist::GroupLayoutPtr window(const FakeTrackList &tracks, size_t target, size_t before, size_t after) {
        Source source(tracks, *this, &windowReads);
        return simplaylist::detectWindow(source, spec, target, before, after);
    }

private:
    struct Job {
        uint64_t token;
        std::shared_ptr<const FakeTrackList> tracks;
        simplaylist::GroupLayoutPtr base;
        std::optional<simplaylist::IndexRange> dirty;
    };
    struct Find {
        std::shared_ptr<const FakeTrackList> tracks;
        simplaylist::ChangedTracksPtr changed;
        Found found;
        Failed failed;
    };

    class Source final : public simplaylist::TrackSource {
    public:
        Source(const FakeTrackList &tracks, FakeDetector &owner, size_t *reads)
            : m_tracks(tracks), m_owner(owner), m_reads(reads) {}
        size_t count() const override { return m_tracks.count(); }
        void prepare(size_t begin, size_t end) override {
            if (m_reads) *m_reads += end - begin;
        }
        const char *header(size_t i) override {
            m_owner.headerCalls++;
            return m_tracks.track(i).header.c_str();
        }
        const char *subgroup(size_t i) override { return m_tracks.track(i).subgroup.c_str(); }
        double length(size_t i) override { return m_tracks.track(i).length; }

    private:
        const FakeTrackList &m_tracks;
        FakeDetector &m_owner;
        size_t *m_reads;
    };

    static simplaylist::GroupLayout withFingerprint(simplaylist::GroupLayout layout, const FakeTrackList &tracks) {
        layout.fingerprint = simplaylist::layoutFingerprint(layout.groupStarts, layout.itemCount, tracks);
        return layout;
    }

    // GroupDetectionService's detectJob.
    simplaylist::GroupLayout run(const FakeTrackList &tracks, const simplaylist::GroupLayoutPtr &base,
                                 const std::optional<simplaylist::IndexRange> &dirty) {
        const bool span = base && dirty;
        Source source(tracks, *this, span ? &spanReads : nullptr);
        simplaylist::GroupLayoutPtr layout = span ? simplaylist::detectSpan(source, spec, *base, *dirty, nullptr, chunk)
                                                  : simplaylist::detectFull(source, spec, nullptr, chunk);
        return withFingerprint(*layout, tracks);
    }

    std::vector<Job> m_jobs;
    std::vector<Find> m_finds;
};

// The scroll view and the view's geometry: the real model, and a viewport that clamps as a clip
// view does. capture, apply and center are the bodies of the view's -anchorIndex:offset:,
// -scrollToPlaylistIndex:pixelOffset: and -scrollPlaylistIndexToCenter:.
class FakeProbe {
public:
    int anchorsApplied = 0;
    int centersApplied = 0;

    FakeProbe(const simplaylist::DisplayPolicy &policy, double viewportHeight, double headerHeight)
        : m_policy(policy), m_viewportHeight(viewportHeight), m_model([[PlaylistLayoutModel alloc] init]) {
        m_model.rowHeight = policy.rowHeight;
        m_model.headerHeight = headerHeight;
        m_model.headerDisplayStyle = policy.headerStyle;
        push(simplaylist::flatLayout(0));
    }

    // -applyDisplayLayout:. A shorter document pulls the viewport up with it.
    void push(const simplaylist::GroupLayout &raw, size_t estimatedK = 0) {
        const simplaylist::DisplayLayout display = simplaylist::deriveDisplayLayout(raw, m_policy, estimatedK);
        m_model.itemCount = (NSInteger)display.itemCount;
        m_model.groupStarts = display.groupStarts;
        m_model.groupPaddingRows = display.groupPaddingRows;
        m_model.subgroupStarts = display.subgroupStarts;
        m_model.subgroupHeaders = display.subgroupHeaders;
        m_model.subgroupCountPerGroup = display.subgroupCountPerGroup;
        m_model.detectedGroupRange = display.detectedGroups;
        [m_model rebuildPaddingCache];
        [m_model rebuildSubgroupRowCache];
        scrollTo(m_y);
    }

    std::optional<simplaylist::ScrollAnchor> capture() const {
        if (m_model.itemCount == 0 || m_viewportHeight <= 0) return std::nullopt;
        NSInteger firstRow = [m_model rowAtPoint:NSMakePoint(0, m_y)];
        if (firstRow < 0) firstRow = 0;
        const NSInteger totalRows = [m_model rowCount];
        for (NSInteger row = firstRow; row < totalRows && row < firstRow + 50; row++) {
            const NSInteger index = [m_model playlistIndexForRow:row];
            if (index >= 0) return simplaylist::ScrollAnchor{(size_t)index, m_y - [m_model yOffsetForRow:row]};
        }
        return std::nullopt;
    }

    void apply(const simplaylist::ScrollAnchor &anchor) {
        anchorsApplied++;
        moveToAnchor(anchor);
    }

    void center(size_t index) {
        centersApplied++;
        const NSInteger row = [m_model rowForPlaylistIndex:(NSInteger)index];
        if (row < 0) return;
        scrollTo([m_model yOffsetForRow:row] + [m_model heightForRow:row] / 2.0 - m_viewportHeight / 2.0);
    }

    void resetApplied() {
        anchorsApplied = 0;
        centersApplied = 0;
    }

    // The user's own scrolling, which counts as nothing the code did.
    void userScrollToTrack(size_t index, double offset) { moveToAnchor({index, offset}); }

    void scrollTo(double y) { m_y = std::max(0.0, std::min(y, maxY())); }

    // The panel getting its real frame, which keeps the viewport's top unless the end is now in view.
    void resizeViewport(double height) {
        m_viewportHeight = height;
        scrollTo(m_y);
    }

    // The view taking new settings, as -applySettings: does: row heights and padding move, and nothing
    // is derived again until the next push.
    void setPolicy(const simplaylist::DisplayPolicy &policy) {
        m_policy = policy;
        m_model.rowHeight = policy.rowHeight;
        m_model.headerDisplayStyle = policy.headerStyle;
    }
    const simplaylist::DisplayPolicy &policy() const { return m_policy; }

    double y() const { return m_y; }
    bool atDocumentEnd() const { return m_y >= maxY() - 0.001; }
    size_t itemCount() const { return (size_t)m_model.itemCount; }
    size_t groupCount() const { return m_model.groupStarts.count; }
    size_t detectedGroupCount() const { return m_model.detectedGroupRange.length; }
    // Whether the group this track is in is one detection found.
    bool trackInDetectedGroup(size_t index) const {
        return [m_model isGroupDetected:[m_model groupIndexForRow:[m_model rowForPlaylistIndex:(NSInteger)index]]];
    }
    NSInteger rowCount() const { return [m_model rowCount]; }
    double viewportHeight() const { return m_viewportHeight; }
    double rowHeight() const { return m_model.rowHeight; }
    double headerHeight() const { return m_model.headerHeight; }

    // How far below the viewport's top this track's row starts.
    double screenOffset(size_t index) const {
        return [m_model yOffsetForRow:[m_model rowForPlaylistIndex:(NSInteger)index]] - m_y;
    }

private:
    void moveToAnchor(const simplaylist::ScrollAnchor &anchor) {
        const NSInteger row = [m_model rowForPlaylistIndex:(NSInteger)anchor.index];
        if (row < 0) return;
        scrollTo([m_model yOffsetForRow:row] + anchor.offset);
    }
    double maxY() const { return std::max(0.0, (double)[m_model totalContentHeightCached] - m_viewportHeight); }

    simplaylist::DisplayPolicy m_policy;
    double m_viewportHeight;
    double m_y = 0;
    PlaylistLayoutModel *m_model;
};

// N tracks: file "<prefix><i>", and a new group every groupSize tracks.
inline std::vector<FakeTrack> fakeAlbumTracks(size_t count, size_t groupSize, const std::string &prefix = "track") {
    std::vector<FakeTrack> tracks;
    tracks.reserve(count);
    for (size_t i = 0; i < count; i++) {
        FakeTrack track;
        track.path = "file://" + prefix + std::to_string(i);
        track.header = prefix + " album " + std::to_string(i / groupSize);
        track.length = 180;
        tracks.push_back(std::move(track));
    }
    return tracks;
}

}  // namespace simplaylist_test
