//
//  SearchService.h
//
//  TIDAL search without UI, for the browser panel and SimPlaylist's search.
//
//  Every answer arrives on the main thread, at least one hop after the call,
//  including the signed-out and empty-query answers; none arrives once
//  foobar2000 is quitting. The API's failure passes through unchanged.
//

#pragma once

#include "common/Executor.h"
#include "tidal/ApiClient.h"

JL_COMPONENT_BEGIN(tidal)

/// Whether a usable session exists.
using SessionCheck = std::function<bool()>;

/// Fills the metadata cache from tracks already in hand. Any thread.
using TrackSeeder = std::function<void(const ListOf<Track> &tracks)>;

struct SearchQuery {
    std::string text;
    SearchKinds kinds = 0;
    std::int64_t limit = 0;  // rows per kind
    std::int64_t offset = 0;
};

/// Null results come with a failure.
using SearchDone = std::function<void(const Shared<SearchResults> &results, const std::optional<Failure> &failure)>;

/// Any thread.
class SearchService {
public:
    /// `seed` may be empty.
    SearchService(ApiClient api, std::shared_ptr<Executor> executor, SessionCheck hasSession, TrackSeeder seed);

    /// One page of results for every kind.
    ///
    /// - Signed out: NotAuthenticated, no request.
    /// - Empty text or no kinds: empty results, no request.
    /// - Several kinds: one request for all of them. If TIDAL refuses it
    ///   (InvalidResponse, e.g. HTTP 400) or leaves a requested kind out, the
    ///   missing kinds are asked for one request per kind.
    ///
    /// Track results are seeded into the metadata cache before delivery.
    /// Cancelling answers Cancelled at once (one main-thread hop) and cancels
    /// the requests still running.
    std::shared_ptr<OperationHandle> search(SearchQuery query, SearchDone done) const;

private:
    ApiClient api_;
    std::shared_ptr<Executor> executor_;
    SessionCheck hasSession_;
    TrackSeeder seed_;
};

JL_COMPONENT_END
