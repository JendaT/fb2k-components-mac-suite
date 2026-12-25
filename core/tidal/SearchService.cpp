//
//  SearchService.cpp
//

#include "tidal/SearchService.h"

#include "tidal/JoinedCalls.h"
#include "tidal/TidalLog.h"
#include "tidal/TidalQuit.h"

JL_COMPONENT_BEGIN(tidal)
namespace {

constexpr SearchKind kKindOrder[] = {SearchTracks, SearchAlbums, SearchArtists, SearchPlaylists};

/// One search. The requests' answers keep it alive.
class Search : public std::enable_shared_from_this<Search> {
public:
    Search(ApiClient api, std::shared_ptr<Executor> executor, TrackSeeder seed, SearchQuery query, SearchDone done)
        : api_(std::move(api)), seed_(std::move(seed)), query_(std::move(query)),
          deliver_([executor = std::move(executor), done = std::move(done)](Shared<SearchResults> results,
                                                                            std::optional<Failure> failure) {
              executor->postMain([done, results = std::move(results), failure = std::move(failure)] {
                  if (!isQuitting()) done(results, failure);
              });
          }),
          operation_(std::make_shared<OperationHandle>([deliver = deliver_] { deliver(nullptr, cancelledFailure()); })) {}

    std::shared_ptr<OperationHandle> start(bool hasSession) {
        if (!hasSession) {
            finish(nullptr, Failure{ErrorCode::NotAuthenticated, "Not authenticated"});
        } else if (query_.text.empty() || searchKindCount(query_.kinds) == 0) {
            finish(nothingFound());
        } else {
            operation_->addChild(api_.search(query_.text, query_.kinds, query_.limit, query_.offset,
                                             [self = shared_from_this()](const SearchResults *results,
                                                                         const std::optional<Failure> &failure) {
                                                 self->arrived(results, failure);
                                             }));
        }
        return operation_;
    }

private:
    /// Answers that still count, as they come in.
    struct Merged {
        std::mutex mutex;
        SearchResults results;
        std::optional<Failure> failure;  // the first
    };

    Shared<SearchResults> nothingFound() const {
        SearchResults none;
        none.requested = query_.kinds;
        return std::make_shared<const SearchResults>(std::move(none));
    }

    void arrived(const SearchResults *results, const std::optional<Failure> &failure) {
        if (operation_->isCancelled()) return;
        const bool severalKinds = searchKindCount(query_.kinds) > 1;
        if (failure) {
            if (!severalKinds || failure->code != ErrorCode::InvalidResponse) return finish(nullptr, failure);
            logInfo("TIDAL search: the multi-kind request was refused; asking per kind");
            return searchEachKind(query_.kinds, *nothingFound());
        }
        const SearchKinds missing = query_.kinds & ~results->present;
        if (severalKinds && missing) {
            logDebug("TIDAL search: the answer left out " + std::to_string(searchKindCount(missing)) + " of " +
                     std::to_string(searchKindCount(query_.kinds)) + " kinds; asking for those per kind");
            return searchEachKind(missing, *results);
        }
        finish(std::make_shared<const SearchResults>(*results));
    }

    /// One request per kind, merged onto `base`. Any failure fails the whole
    /// search: a partial answer never passes for a complete one.
    void searchEachKind(SearchKinds kinds, SearchResults base) {
        const auto merged = std::make_shared<Merged>();
        merged->results = std::move(base);
        const auto answers = std::make_shared<JoinedCalls>([self = shared_from_this(), merged] {
            if (merged->failure) self->finish(nullptr, merged->failure);
            else self->finish(std::make_shared<const SearchResults>(std::move(merged->results)));
        });
        for (const SearchKind kind : kKindOrder) {
            if (!(kinds & kind)) continue;
            if (operation_->isCancelled()) break;
            answers->add();
            operation_->addChild(api_.search(query_.text, kind, query_.limit, query_.offset,
                                             [merged, answers](const SearchResults *results, const std::optional<Failure> &failure) {
                                                 {
                                                     const std::lock_guard lock(merged->mutex);
                                                     if (!failure) merged->results = merged->results.mergedWith(*results);
                                                     else if (!merged->failure) merged->failure = failure;
                                                 }
                                                 answers->answer();
                                             }));
        }
        answers->answer();
    }

    void finish(Shared<SearchResults> results, std::optional<Failure> failure = std::nullopt) {
        if (!operation_->finish().first) return;  // a cancel answered already
        if (results && !results->tracks.items.empty() && seed_) seed_(results->tracks.items);
        deliver_(std::move(results), std::move(failure));
    }

    const ApiClient api_;
    const TrackSeeder seed_;
    const SearchQuery query_;
    /// The one way out: a hop to main that drops the answer during quit.
    const std::function<void(Shared<SearchResults>, std::optional<Failure>)> deliver_;
    const std::shared_ptr<OperationHandle> operation_;
};

}

SearchService::SearchService(ApiClient api, std::shared_ptr<Executor> executor, SessionCheck hasSession, TrackSeeder seed)
    : api_(std::move(api)), executor_(std::move(executor)), hasSession_(std::move(hasSession)), seed_(std::move(seed)) {}

std::shared_ptr<OperationHandle> SearchService::search(SearchQuery query, SearchDone done) const {
    return std::make_shared<Search>(api_, executor_, seed_, std::move(query), std::move(done))->start(hasSession_());
}

JL_COMPONENT_END
