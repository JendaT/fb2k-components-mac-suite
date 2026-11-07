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
//  FakeDetector and FakeProbe stand in for detection and the scroll view. A window is the real
//  detectWindow, and the probe's geometry the real PlaylistLayoutModel, so a test that uses them
//  links DetectionCore.mm, GroupLayout.mm and PlaylistLayoutModel.mm.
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
#include <string>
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

class FakeTrackList final : public simplaylist::TrackList {
public:
    explicit FakeTrackList(std::vector<FakeTrack> tracks) : m_tracks(std::move(tracks)) {}

    size_t count() const override { return m_tracks.size(); }
    uint64_t locationHash(size_t i) const override {
        return simplaylist::hashTrackLocation(m_tracks[i].path.c_str(), m_tracks[i].subsong);
    }

    const FakeTrack &track(size_t i) const { return m_tracks[i]; }

private:
    const std::vector<FakeTrack> m_tracks;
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
    }
    return "?";
}

class FakePlaylistHost final : public simplaylist::PlaylistHost {
public:
    static constexpr size_t kAtEnd = SIZE_MAX;

    // --- PlaylistHost ---

    std::optional<simplaylist::PlaylistRef> activePlaylist() override { return m_active; }
    bool exists(const simplaylist::PlaylistRef &ref) override { return find(ref) != nullptr; }
    size_t itemCount(const simplaylist::PlaylistRef &ref) override {
        const Playlist *playlist = find(ref);
        return playlist ? playlist->tracks.size() : 0;
    }
    simplaylist::TrackListPtr snapshot(const simplaylist::PlaylistRef &ref) override { return fakeSnapshot(ref); }
    std::optional<size_t> focusItem(const simplaylist::PlaylistRef &ref) override {
        const Playlist *playlist = find(ref);
        return playlist ? playlist->focus : std::nullopt;
    }

    // --- Reads the host's interface doesn't have ---

    std::shared_ptr<const FakeTrackList> fakeSnapshot(const simplaylist::PlaylistRef &ref) {
        const Playlist *playlist = find(ref);
        return playlist ? std::make_shared<const FakeTrackList>(playlist->tracks) : nullptr;
    }
    // The number the host knows it by right now. SIZE_MAX when gone.
    size_t indexOf(const simplaylist::PlaylistRef &ref) const {
        for (size_t i = 0; i < m_playlists.size(); i++) {
            if (m_playlists[i].ref == ref) return i;
        }
        return SIZE_MAX;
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
        Playlist playlist{nextRef(), name, std::move(tracks), std::nullopt};
        const simplaylist::PlaylistRef ref = playlist.ref;
        const size_t index = std::min(at, m_playlists.size());
        m_playlists.insert(m_playlists.begin() + (std::ptrdiff_t)index, std::move(playlist));
        m_events.push_back(FakeEvent::PlaylistCreated);
        return ref;
    }

    // set_active_playlist. Nothing happens if it's already active.
    void activate(const std::optional<simplaylist::PlaylistRef> &ref) {
        if (ref == m_active) return;
        if (ref && !exists(*ref)) return;
        m_active = ref;
        m_events.push_back(FakeEvent::PlaylistSwitched);
    }

    // remove_playlist: removing the active one leaves none active.
    void removePlaylist(const simplaylist::PlaylistRef &ref) {
        const size_t index = indexOf(ref);
        if (index == SIZE_MAX) return;
        m_playlists.erase(m_playlists.begin() + (std::ptrdiff_t)index);
        m_events.push_back(FakeEvent::PlaylistsRemoved);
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
        m_events.push_back(FakeEvent::PlaylistsReordered);
    }

    void renamePlaylist(const simplaylist::PlaylistRef &ref, const std::string &name) {
        if (Playlist *playlist = find(ref)) {
            playlist->name = name;
            m_events.push_back(FakeEvent::PlaylistRenamed);
        }
    }

    // --- Items ---

    void insertTracks(const simplaylist::PlaylistRef &ref, size_t at, const std::vector<FakeTrack> &tracks) {
        Playlist *playlist = find(ref);
        if (!playlist) return;
        const size_t index = std::min(at, playlist->tracks.size());
        playlist->tracks.insert(playlist->tracks.begin() + (std::ptrdiff_t)index, tracks.begin(), tracks.end());
        itemEvent(ref, FakeEvent::ItemsAdded);
    }

    void removeTracks(const simplaylist::PlaylistRef &ref, size_t begin, size_t end) {
        Playlist *playlist = find(ref);
        if (!playlist) return;
        end = std::min(end, playlist->tracks.size());
        if (begin >= end) return;
        playlist->tracks.erase(playlist->tracks.begin() + (std::ptrdiff_t)begin,
                               playlist->tracks.begin() + (std::ptrdiff_t)end);
        if (playlist->focus && *playlist->focus >= playlist->tracks.size()) playlist->focus = std::nullopt;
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
        itemEvent(ref, FakeEvent::ItemsReordered);
    }

    void setFocus(const simplaylist::PlaylistRef &ref, std::optional<size_t> focus) {
        if (Playlist *playlist = find(ref)) playlist->focus = focus;
    }

    // A tag edit made while nothing was watching: no event, and the tracks are where they were, so a
    // fingerprint can't see it.
    void retagUnseen(const simplaylist::PlaylistRef &ref, size_t begin, size_t end, const std::string &header) {
        Playlist *playlist = find(ref);
        if (!playlist) return;
        for (size_t i = begin; i < end && i < playlist->tracks.size(); i++) playlist->tracks[i].header = header;
    }

    // --- Events ---

    bool hasPendingEvents() const { return !m_events.empty(); }

    // Delivers what's queued, in order, including what a handler's own mutations queue. Returns
    // how many went out.
    size_t pump(const std::function<void(FakeEvent)> &deliver) {
        size_t delivered = 0;
        while (!m_events.empty()) {
            const FakeEvent event = m_events.front();
            m_events.erase(m_events.begin());
            delivered++;
            deliver(event);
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

    void itemEvent(const simplaylist::PlaylistRef &ref, FakeEvent event) {
        if (m_active == ref) m_events.push_back(event);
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
    std::optional<simplaylist::PlaylistRef> m_active;
    std::vector<FakeEvent> m_events;
    uint64_t m_seed = 0x9E3779B97F4A7C15ULL;
};

// Runs the real detection loop over a snapshot. Jobs wait until a test completes them, in
// whatever order it wants, and each answer goes to deliver with the token the job started with.
class FakeDetector {
public:
    using Deliver = std::function<void(uint64_t token, const simplaylist::GroupLayout &layout)>;

    Deliver deliver;
    simplaylist::GroupSpec spec;
    int headerCalls = 0;   // what detection cost, on whichever thread it would have run
    size_t windowReads = 0;  // tracks a window read, on main

    size_t start(uint64_t token, std::shared_ptr<const FakeTrackList> tracks) {
        m_jobs.push_back({token, std::move(tracks)});
        return m_jobs.size() - 1;
    }
    size_t pendingJobs() const { return m_jobs.size(); }

    void complete(size_t i) {
        const Job job = m_jobs[i];
        m_jobs.erase(m_jobs.begin() + (std::ptrdiff_t)i);
        deliver(job.token, detect(*job.tracks));
    }
    void completeAll() {
        while (!m_jobs.empty()) complete(0);
    }

    // The whole list, with what a job adds before it comes back.
    simplaylist::GroupLayout detect(const FakeTrackList &tracks) {
        NSMutableArray<NSNumber *> *groupStarts = [NSMutableArray array];
        NSMutableArray<NSString *> *groupHeaders = [NSMutableArray array];
        NSMutableArray<NSNumber *> *subgroupStarts = [NSMutableArray array];
        NSMutableArray<NSString *> *subgroupHeaders = [NSMutableArray array];
        const bool hasSubgroups = !spec.subgroupPattern.empty();

        simplaylist::GroupBuildCallbacks callbacks;
        callbacks.formatHeader = [&](size_t i) {
            headerCalls++;
            return tracks.track(i).header.c_str();
        };
        callbacks.formatSubgroup = [&](size_t i) { return tracks.track(i).subgroup.c_str(); };

        std::string currentHeader;
        SubgroupDetector detector(spec.showFirstSubgroup);
        simplaylist::buildGroups(0, tracks.count(), hasSubgroups, /* forceFirstNewGroup */ true, currentHeader, detector,
                                 callbacks, groupStarts, groupHeaders, nil, subgroupStarts, subgroupHeaders);
        simplaylist::GroupLayout layout = simplaylist::makeGroupLayout(tracks.count(), tracks.count(), groupStarts,
                                                                       groupHeaders, subgroupStarts, subgroupHeaders);
        layout.fingerprint = simplaylist::layoutFingerprint(layout.groupStarts, layout.itemCount, tracks);
        return layout;
    }

    // What detectWindowNow does on main.
    simplaylist::GroupLayoutPtr window(const FakeTrackList &tracks, size_t target, size_t before, size_t after) {
        Source source(tracks, *this);
        return simplaylist::detectWindow(source, spec, target, before, after);
    }

private:
    struct Job {
        uint64_t token;
        std::shared_ptr<const FakeTrackList> tracks;
    };

    class Source final : public simplaylist::TrackSource {
    public:
        Source(const FakeTrackList &tracks, FakeDetector &owner) : m_tracks(tracks), m_owner(owner) {}
        size_t count() const override { return m_tracks.count(); }
        void prepare(size_t begin, size_t end) override { m_owner.windowReads += end - begin; }
        const char *header(size_t i) override {
            m_owner.headerCalls++;
            return m_tracks.track(i).header.c_str();
        }
        const char *subgroup(size_t i) override { return m_tracks.track(i).subgroup.c_str(); }
        double length(size_t i) override { return m_tracks.track(i).length; }

    private:
        const FakeTrackList &m_tracks;
        FakeDetector &m_owner;
    };

    std::vector<Job> m_jobs;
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
