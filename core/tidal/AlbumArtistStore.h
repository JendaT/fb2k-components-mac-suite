//
//  AlbumArtistStore.h
//
//  Album artists by album id. A track's own album object names none; the album
//  record does, "Various Artists" for a compilation.
//
//  Every album record TIDAL sends for something else is noted here (the API
//  client's album noter). The record is asked for (GET /v1/albums/<id>) in two
//  cases only: by ResolveService, next to the tracks of an album whose artist
//  isn't known; and by lookUpArtist(), on Reload Info, one request per album
//  and one at a time however many tracks are waiting. Radio, artist, playlist
//  and query resolves, first info reads and playback ask for none.
//

#pragma once

#include "tidal/ApiClient.h"

JL_COMPONENT_BEGIN(tidal)

/// Nothing: the album names no artist, TIDAL doesn't have it, or the request
/// failed.
using AlbumArtistDone = std::function<void(const OptionalText &artist)>;

/// Any thread. Cheap to copy; copies are the same store.
class AlbumArtistStore {
public:
    explicit AlbumArtistStore(ApiClient api);

    /// The album's artist if it is known now. Never waits and never asks TIDAL.
    OptionalText cachedArtist(const std::string &albumId) const;

    /// Whether an artist, or that there is none, is known now.
    bool hasAnswer(const std::string &albumId) const;

    /// Remembers the artists of these albums. One without an artist is skipped
    /// and overwrites nothing.
    void noteAlbums(const ListOf<Album> &albums) const;

    /// noteAlbums() as the API client's album noter. Doesn't keep the store alive.
    AlbumNoter noter() const;

    /// Asks TIDAL unless the answer is known; tracks of one album share the
    /// request. "No artist" and "no such album" are remembered like an artist,
    /// any other failure is not, so a later lookup tries again. `done` runs
    /// once, inside the call when the answer is known, else on any thread.
    void lookUpArtist(const std::string &albumId, AlbumArtistDone done) const;

private:
    struct State;
    std::shared_ptr<State> state_;
};

JL_COMPONENT_END
