//
//  AlbumTrackStore.h
//
//  Album track lists for dragging albums out of the browser. A drag has to
//  hand over its tracks when it is dropped, long before a fresh fetch could
//  finish, so lists are fetched ahead -- when an album row is selected or
//  opened -- and a drop waits only for whatever is still on its way.
//

#pragma once

#include "tidal/SearchService.h"

JL_COMPONENT_BEGIN(tidal)

/// Null: not known.
using TrackList = std::shared_ptr<const ListOf<Track>>;

/// Any thread. The answers of its requests never go through the main thread,
/// so the main thread may wait for them. Cheap to copy; copies are the same
/// store.
class AlbumTrackStore {
public:
    /// `seed` is told of every list fetched here.
    AlbumTrackStore(ApiClient api, TrackSeeder seed);

    /// Records a list fetched elsewhere (the album drill-down), in album order.
    void setTracks(const std::string &albumId, ListOf<Track> tracks) const;

    /// Starts fetching the album's tracks unless they are known or on the way.
    void prefetch(const std::string &albumId) const;

    /// The album's tracks if they are known now. Never waits and never starts a
    /// fetch.
    TrackList cachedTracks(const std::string &albumId) const;

    /// Blocks until every album's tracks are known or `limit` passes, fetching
    /// the missing ones. The lists that arrived, by album id; an album whose
    /// fetch failed or ran late is absent.
    std::map<std::string, TrackList> waitForAlbums(std::span<const std::string> albumIds, Millis limit) const;

private:
    struct State;
    std::shared_ptr<State> state_;
};

JL_COMPONENT_END
