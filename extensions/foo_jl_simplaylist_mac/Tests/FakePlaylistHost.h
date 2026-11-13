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
//  only, as playlist_callback_single does.
//
//  What a callback does inside the mutation, before any hop, goes to onItemChange and
//  onTracksChanged: the payloads the host's masks and orders give only there, for every playlist,
//  as playlist_callback hears them. Blocks a callback posts join the same queue as the events, in
//  the order they were posted, as dispatch_async to main does.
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
#include "../src/Core/PlaylistHost.h"
#include "../src/Core/PlaylistViewportSession.h"

#include <algorithm>
#include <cstdint>
#include <functional>
#include <memory>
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
    // Change no state here: hostEvent queues them, for a handler to read the rows by.
    SelectionChanged,
    FocusChanged,
    PlaybackNewTrack,
    PlaybackStopped,
    QueueChanged,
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

class FakePlaylistHost final : public simplaylist::PlaylistHost {
public:
    static constexpr size_t kAtEnd = SIZE_MAX;

    // The callbacks' own part, in the mutation. Unset, nothing hears it.
    std::function<void(const FakeItemChange &)> onItemChange;
    // metadb_io_callback's on_changed_sorted, with the tracks by path.
    std::function<void(const std::vector<std::string> &paths)> onTracksChanged;

    // --- PlaylistHost ---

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
        if (playlist->focus && *playlist->focus >= playlist->tracks.size()) playlist->focus = std::nullopt;
        change.kind = FakeItemChange::Removed;
        tell(change);
        itemEvent(ref, FakeEvent::ItemsRemoved);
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

    // dispatch_async to main, from a callback or a handler: it runs after what's queued now.
    void post(std::function<void()> block) { m_events.push_back({FakeEvent::QueueChanged, std::move(block)}); }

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
    // posted blocks in their places. Returns how many events went out.
    size_t pump(const std::function<void(FakeEvent)> &deliver) {
        size_t delivered = 0;
        while (!m_events.empty()) {
            Queued queued = std::move(m_events.front());
            m_events.erase(m_events.begin());
            if (queued.block) {
                queued.block();
                continue;
            }
            delivered++;
            deliver(queued.event);
        }
        return delivered;
    }

private:
    struct Playlist {
        simplaylist::PlaylistRef ref;
        std::string name;
        std::vector<FakeTrack> tracks;
        std::optional<size_t> focus;
    };

    const Playlist *find(const simplaylist::PlaylistRef &ref) const {
        const size_t index = indexOf(ref);
        return index == SIZE_MAX ? nullptr : &m_playlists[index];
    }
    Playlist *find(const simplaylist::PlaylistRef &ref) {
        const size_t index = indexOf(ref);
        return index == SIZE_MAX ? nullptr : &m_playlists[index];
    }

    struct Queued {
        FakeEvent event;              // unused for a block
        std::function<void()> block;  // set for a posted block, which isn't an event
    };

    void queue(FakeEvent event) { m_events.push_back({event, nullptr}); }

    // Tracks the host is given carry their tags, which are then what the metadb has for them.
    void know(const std::vector<FakeTrack> &tracks) {
        for (const FakeTrack &track : tracks) (*m_metadb)[track.path] = track;
    }

    void itemEvent(const simplaylist::PlaylistRef &ref, FakeEvent event) {
        if (m_active == ref) queue(event);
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
};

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
// view does. capture, apply and center are the bodies of the controller's -captureScrollAnchor,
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
