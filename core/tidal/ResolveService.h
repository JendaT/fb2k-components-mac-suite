//
//  ResolveService.h
//
//  Albums, playlists, artists, track radios and queries to playable
//  tidal://track/ URLs, in order, without blocking: the resolve() of
//  SimPlaylist's TIDAL source provider.
//
//  The answer arrives on the main thread, one hop after the call at least, and
//  never once foobar2000 is quitting. Nothing here waits on the album track
//  store.
//

#pragma once

#include "tidal/AlbumArtistStore.h"
#include "tidal/SearchService.h"
#include "tidal/TidalSourceMapping.h"

JL_COMPONENT_BEGIN(tidal)

/// What to resolve: a kind and TIDAL's id for it (the query text for
/// ts_kind_query, radioId() for ts_kind_mix; an album or artist also takes
/// ofTrackId()).
struct ResolveRef {
    ts_kind kind = ts_kind_track;
    std::string id;
};

/// By location, tidal://track/<id>.
using TracksByLocation = std::map<std::string, Shared<Track>>;

struct ResolveResult {
    /// Refs in the order given, each container's tracks in its own order.
    std::vector<std::string> locations;
    /// The tracks fetched for album, playlist, artist, radio and query refs. A
    /// track ref's location is not in it: nothing was fetched.
    TracksByLocation tracksByLocation;
    /// Refs that gave nothing: a failed fetch, an empty or malformed id, an
    /// unsupported kind. They are skipped.
    std::size_t failedRefCount = 0;
    /// "2 of 5 items could not be resolved"; empty when none failed.
    std::string message;
};

/// Without a result there is a failure; when every ref failed there are both.
using ResolveResultDone =
    std::function<void(const std::shared_ptr<const ResolveResult> &result, const std::optional<Failure> &failure)>;

/// Most tracks a query ref resolves to, across search pages.
inline constexpr std::int64_t kResolveQueryMaxTracks = 300;

/// Any thread.
class ResolveService {
public:
    /// `albumArtists` says which album artists are known and must be told of the
    /// records `api` fetches (its album noter). Without one no album record is
    /// asked for. `seed` may be empty.
    ResolveService(ApiClient api, std::shared_ptr<Executor> executor, SessionCheck hasSession, TrackSeeder seed,
                   std::optional<AlbumArtistStore> albumArtists);

    /// Track refs pass through; albums fetch every page of their tracks,
    /// playlists every page of theirs, artists their top 50 tracks, a track's
    /// radio up to 100 with the track itself first, queries up to
    /// kResolveQueryMaxTracks across search pages. The album or artist of a
    /// track is looked up first. An album whose artist isn't known has its
    /// record fetched next to its tracks, and is done when both have answered; a
    /// record that fails changes nothing else. Fetched tracks are seeded into
    /// the metadata cache before delivery.
    ///
    /// - Signed out: NotAuthenticated, no request.
    /// - Every ref failed: the first failure, with the result.
    /// - A track without a radio: NoRadio for that ref.
    /// - Cancel: Cancelled at once; requests still running are cancelled and no
    ///   further page starts.
    std::shared_ptr<OperationHandle> resolve(std::vector<ResolveRef> refs, ResolveResultDone done) const;

private:
    ApiClient api_;
    std::shared_ptr<Executor> executor_;
    std::shared_ptr<Lane> timers_;
    SessionCheck hasSession_;
    TrackSeeder seed_;
    std::optional<AlbumArtistStore> albumArtists_;
};

JL_COMPONENT_END
