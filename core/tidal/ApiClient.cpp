//
//  ApiClient.cpp
//

#include "tidal/ApiClient.h"

#include "common/Text.h"
#include "common/Url.h"
#include "tidal/ApiUrls.h"
#include "tidal/PaginationPolicy.h"
#include "tidal/TidalLog.h"
#include <set>

JL_COMPONENT_BEGIN(tidal)
namespace {

// Hitting it fails the fetch: the sync engine must never see a list that was
// cut off as if complete.
constexpr std::int64_t kPaginationCeiling = 10000;

std::string n(std::size_t count) { return std::to_string(count); }

std::string api(std::string_view path) { return std::string(kApiBaseUrl) + std::string(path); }

std::string page(std::int64_t limit, std::int64_t offset) {
    return "?limit=" + std::to_string(limit) + "&offset=" + std::to_string(offset);
}

Failure noUser() { return {ErrorCode::NotAuthenticated, "No user ID available"}; }

ListOf<Track> tracksOf(const Json &json) { return readTracks(json.find("items")); }

/// The entries of a page for a caller who asked for one.
template <class Model> Done<ListingPage<Model>> entriesOnly(Done<ListOf<Model>> done) {
    return [done = std::move(done)](const ListingPage<Model> *page, const std::optional<Failure> &failure) {
        done(page ? &page->entries : nullptr, failure);
    };
}

/// Fetches one page after another until the stated total or, without one, a
/// short page. With `strict`, ending below the total fails. On any page's
/// failure or at the ceiling the whole fetch fails.
template <class Model> class PagedFetch : public std::enable_shared_from_this<PagedFetch<Model>> {
public:
    /// Calls `done` with the page; with neither page nor failure when the
    /// answer could not be read.
    using FetchPage = std::function<std::shared_ptr<Cancellable>(std::int64_t limit, std::int64_t offset,
                                                                 Done<ListingPage<Model>> done)>;

    PagedFetch(std::int64_t limit, std::string what, bool strict, FetchPage fetch, Done<ListOf<Model>> done)
        : limit_(limit), what_(std::move(what)), strict_(strict), fetch_(std::move(fetch)), done_(std::move(done)) {}

    /// The handle covers every page.
    std::shared_ptr<OperationHandle> start() {
        next();
        return operation_;
    }

private:
    void next() {
        if (operation_->isCancelled()) return end(nullptr, cancelledFailure());
        operation_->addChild(fetch_(limit_, received_, [self = this->shared_from_this()](
                                                           const ListingPage<Model> *page, const std::optional<Failure> &failure) {
            self->arrived(page, failure);
        }));
    }

    void arrived(const ListingPage<Model> *page, const std::optional<Failure> &failure) {
        if (failure) return end(nullptr, failure);
        if (!page) return fail(ErrorCode::InvalidResponse, "The list of " + what_ + " could not be read completely");
        entries_.insert(entries_.end(), page->entries.begin(), page->entries.end());
        // By the entries the server sent: one that was left out must not make a
        // full page look like the last, nor shift the next offset.
        received_ += page->itemCount;
        if (page->total >= 0) total_ = page->total;
        switch (actionAfterPage(page->itemCount, received_, total_, limit_, kPaginationCeiling)) {
            case PageAction::Done:
                if (strict_ && received_ < total_) return fail(ErrorCode::InvalidResponse, "The list of " + what_ + " ended early");
                return end(&entries_, std::nullopt);
            case PageAction::FailCeiling: {
                const std::string ceiling = std::to_string(kPaginationCeiling);
                logError(("Pagination ceiling (" + ceiling + ") hit fetching " + what_ + " - treating fetch as failed").c_str());
                return fail(ErrorCode::Internal, what_ + " exceeds " + ceiling + " items");
            }
            case PageAction::Continue:
                return next();
        }
    }

    void fail(ErrorCode code, std::string message) { end(nullptr, Failure{code, std::move(message)}); }

    void end(const ListOf<Model> *entries, const std::optional<Failure> &failure) {
        const OperationEnding ending = operation_->finish();
        if (!ending.first) return;
        if (ending.asCancelled) done_(nullptr, cancelledFailure());
        else done_(entries, failure);
    }

    const std::int64_t limit_;
    const std::string what_;
    const bool strict_;
    const FetchPage fetch_;
    const Done<ListOf<Model>> done_;
    const std::shared_ptr<OperationHandle> operation_ = std::make_shared<OperationHandle>();
    // One page at a time touches these.
    ListOf<Model> entries_;
    std::int64_t received_ = 0;
    std::int64_t total_ = -1;
};

template <class Model>
std::shared_ptr<OperationHandle> fetchAll(std::int64_t limit, std::string what, bool strict,
                                          typename PagedFetch<Model>::FetchPage fetch, Done<ListOf<Model>> done) {
    return std::make_shared<PagedFetch<Model>>(limit, std::move(what), strict, std::move(fetch), std::move(done))->start();
}

/// The answer to a question that needs no request.
template <class Result> std::nullptr_t nothing(const Done<Result> &done) {
    const Result none;
    done(&none, std::nullopt);
    return nullptr;
}

ApiClient::Operation nothingPaged(const Done<ListOf<Track>> &done) {
    nothing(done);
    auto operation = std::make_shared<OperationHandle>();
    operation->finish();
    return operation;
}

}

ApiClient::ApiClient(ApiServices services) : context_(std::make_shared<ApiContext>(std::move(services))) {}

ApiClient ApiClient::sourceClient() const {
    ApiClient client = *this;
    client.isSource_ = true;
    return client;
}

ApiClient::Handle ApiClient::request(ApiCall call, Done<ApiAnswer> done) const {
    ApiGates &gates = *context_->services.gates;
    return startRequest(context_, isSource_ ? gates.source : gates.shared, std::move(call), std::move(done));
}

std::string ApiClient::userId() const {
    const auto session = context_->session();
    return session ? session->userId.value_or("") : "";
}

void ApiClient::noteAlbums(const ListOf<Album> &albums) const {
    const AlbumNoter noter = context_->albumNoter();
    if (noter && !albums.empty()) noter(albums);
}

/// `read` makes the tracks of an answer, and logs them.
template <class Read> ApiClient::Handle ApiClient::requestTracks(ApiCall call, Read read, Done<ListOf<Track>> done) const {
    return request(std::move(call), [read = std::move(read), done = std::move(done)](const ApiAnswer *answer,
                                                                                    const std::optional<Failure> &failure) {
        if (!answer) return done(nullptr, failure);
        const ListOf<Track> tracks = read(answer->json);
        done(&tracks, std::nullopt);
    });
}

// MARK: Tracks

static Done<ApiAnswer> jsonOnly(Done<Json> done) {
    return [done = std::move(done)](const ApiAnswer *answer, const std::optional<Failure> &failure) {
        done(answer ? &answer->json : nullptr, failure);
    };
}

ApiClient::Handle ApiClient::playbackInfo(const std::string &trackId, Quality quality, Done<Json> done) const {
    // immersiveaudio=false: for a track whose album also has a Dolby Atmos
    // edition, TIDAL otherwise answers with the immersive asset -- E-AC-3 or
    // AC-4, reported as audioQuality=LOW -- in place of the stereo master.
    // Every serious client opts out of it (music-assistant, tiddl, kodi).
    return request({.url = api(kTracksPath) + trackId + std::string(kPlaybackInfoSuffix) + "?audioquality=" +
                           std::string(qualityName(quality)) +
                           "&playbackmode=STREAM&assetpresentation=FULL&immersiveaudio=false"},
                   jsonOnly(std::move(done)));
}

ApiClient::Handle ApiClient::trackMetadata(const std::string &trackId, Done<Json> done) const {
    return request({.url = api(kTracksPath) + trackId}, jsonOnly(std::move(done)));
}

ApiClient::Handle ApiClient::trackRadio(const std::string &trackId, std::int64_t limit, Done<ListOf<Track>> done) const {
    if (trackId.empty()) return nothing(done);
    return requestTracks({.url = api(kTracksPath) + trackId + std::string(kRadioSuffix) + "?limit=" + std::to_string(limit)},
                         [trackId](const Json &json) {
                             auto tracks = tracksOf(json);
                             logDebug("Radio of track " + trackId + " has " + n(tracks.size()) + " tracks");
                             return tracks;
                         },
                         std::move(done));
}

void ApiClient::tracksByIsrc(const std::string &isrc, Done<ListOf<Track>> done) const {
    if (isrc.empty()) {
        nothing(done);
        return;
    }
    // The official endpoint filters by ISRC directly. Free-text search over a
    // relevance ranking was never a reliable lookup: with limit=5 a real match
    // ranked sixth was simply dropped, and push sync then omitted the track
    // while reporting success. Search stays as a fallback for the case where
    // this client is not entitled to the v2 API.
    const auto session = context_->session();
    const std::string country = session ? session->countryCode.value_or("US") : "US";
    ApiCall filter{.url = std::string(kOpenApiBaseUrl) + "/tracks?countryCode=" + queryValueEncode(country) +
                          "&filter%5Bisrc%5D=" + queryValueEncode(isrc),
                   .headers = {{"Accept", "application/vnd.api+json"}}};
    request(std::move(filter), [client = *this, isrc, done = std::move(done)](const ApiAnswer *answer,
                                                                             const std::optional<Failure> &failure) {
        if (!answer) {
            logDebug("ISRC " + isrc + ": filter[isrc] unavailable (" + failure->message + "), falling back to search");
            client.requestTracks({.url = api("/v1/search/tracks?query=") + queryValueEncode(isrc) + "&limit=25"},
                                 [isrc](const Json &json) {
                                     auto matches = readTracksWithIsrc(json.find("items"), isrc);
                                     logDebug("ISRC lookup " + isrc + ": " + n(matches.size()) + " matches via search");
                                     return matches;
                                 },
                                 done);
            return;
        }
        const std::vector<std::string> ids = readDataIds(answer->json.find("data"));
        if (ids.empty()) {
            logDebug("ISRC " + isrc + ": no filter[isrc] match");
            nothing(done);
            return;
        }
        logDebug("ISRC " + isrc + ": " + n(ids.size()) + " match(es) via filter[isrc]");
        client.trackMetadata(ids.front(), [done](const Json *json, const std::optional<Failure> &) {
            ListOf<Track> tracks;
            if (json) {
                if (auto track = readTrack(*json); track && !track->id.empty()) {
                    tracks.push_back(std::make_shared<const Track>(*std::move(track)));
                }
            }
            done(&tracks, std::nullopt);
        });
    });
}

// MARK: Search

/// One kind of a search, with the line logged for its count.
template <class Model>
static Done<SearchResults> oneKind(SearchBlock<Model> SearchResults::*block, std::string before, std::string after,
                                   Done<ListOf<Model>> done) {
    return [=, done = std::move(done)](const SearchResults *results, const std::optional<Failure> &failure) {
        if (!results) return done(nullptr, failure);
        const ListOf<Model> &items = (results->*block).items;
        logDebug(before + n(items.size()) + after);
        done(&items, std::nullopt);
    };
}

ApiClient::Handle ApiClient::searchTracks(const std::string &query, std::int64_t limit, std::int64_t offset,
                                          Done<ListOf<Track>> done) const {
    if (query.empty()) return nothing(done);
    return search(query, SearchTracks, limit, offset,
                  oneKind(&SearchResults::tracks, "Search returned ", " tracks", std::move(done)));
}

ApiClient::Handle ApiClient::searchAlbums(const std::string &query, std::int64_t limit, std::int64_t offset,
                                          Done<ListOf<Album>> done) const {
    if (query.empty()) return nothing(done);
    return search(query, SearchAlbums, limit, offset,
                  oneKind(&SearchResults::albums, "Album search returned ", " results", std::move(done)));
}

ApiClient::Handle ApiClient::searchArtists(const std::string &query, std::int64_t limit, std::int64_t offset,
                                           Done<ListOf<Artist>> done) const {
    if (query.empty()) return nothing(done);
    return search(query, SearchArtists, limit, offset,
                  oneKind(&SearchResults::artists, "Artist search returned ", " results", std::move(done)));
}

ApiClient::Handle ApiClient::search(const std::string &query, SearchKinds kinds, std::int64_t limit, std::int64_t offset,
                                    Done<SearchResults> done) const {
    // No kinds at all is the same non-question as an empty query.
    if (query.empty() || searchKindCount(kinds) == 0) {
        const SearchResults none{.requested = kinds};
        done(&none, std::nullopt);
        return nullptr;
    }
    return request({.url = searchUrl(kApiBaseUrl, queryValueEncode(query), kinds, limit, offset)},
                   [client = *this, kinds, done = std::move(done)](const ApiAnswer *answer, const std::optional<Failure> &failure) {
                       if (!answer) return done(nullptr, failure);
                       const SearchResults results = readSearchResults(&answer->json, kinds);
                       client.noteAlbums(results.albums.items);
                       done(&results, std::nullopt);
                   });
}

// MARK: Albums and artists

ApiClient::Handle ApiClient::album(const std::string &albumId, Done<Album> done) const {
    if (albumId.empty()) {
        done(nullptr, Failure{ErrorCode::InvalidResponse, "No album ID"});
        return nullptr;
    }
    std::string url = api("/v1/albums/") + albumId;
    if (!url::cleanLikeNSURL(url)) {
        done(nullptr, Failure{ErrorCode::InvalidURL, "Invalid album ID"});
        return nullptr;
    }
    return request({.url = std::move(url)}, [client = *this, done = std::move(done)](const ApiAnswer *answer,
                                                                                    const std::optional<Failure> &failure) {
        if (!answer) return done(nullptr, failure);
        auto album = readAlbum(answer->json);
        if (!album) return done(nullptr, Failure{ErrorCode::InvalidResponse, "Album response has no id"});
        const auto shared = std::make_shared<const Album>(*std::move(album));
        client.noteAlbums({shared});
        done(shared.get(), std::nullopt);
    });
}

ApiClient::Handle ApiClient::requestTrackPage(std::string url, bool strict, std::function<std::string(std::size_t count)> log,
                                              Done<ListingPage<Track>> done) const {
    return request({.url = std::move(url)}, [strict, log = std::move(log), done = std::move(done)](
                                                const ApiAnswer *answer, const std::optional<Failure> &failure) {
        if (!answer) return done(nullptr, failure);
        const auto page = readTrackPage(&answer->json, strict);
        logDebug(log(page ? page->entries.size() : 0));
        done(page ? &*page : nullptr, std::nullopt);
    });
}

ApiClient::Handle ApiClient::albumTrackPage(const std::string &albumId, std::int64_t limit, std::int64_t offset, bool strict,
                                            Done<ListingPage<Track>> done) const {
    return requestTrackPage(api("/v1/albums/") + albumId + "/tracks" + page(limit, offset), strict,
                            [=](std::size_t count) {
                                return "Album " + albumId + " page at " + std::to_string(offset) + ": " + n(count) + " tracks";
                            },
                            std::move(done));
}

ApiClient::Handle ApiClient::albumTracks(const std::string &albumId, std::int64_t limit, std::int64_t offset,
                                         Done<ListOf<Track>> done) const {
    if (albumId.empty()) return nothing(done);
    return albumTrackPage(albumId, limit, offset, false, entriesOnly(std::move(done)));
}

ApiClient::Operation ApiClient::allAlbumTracks(const std::string &albumId, bool complete, Done<ListOf<Track>> done) const {
    if (albumId.empty()) return nothingPaged(done);
    return fetchAll<Track>(100, "album " + albumId + " tracks", complete,
                           [client = *this, albumId, complete](std::int64_t limit, std::int64_t offset, Done<ListingPage<Track>> page) {
                               return client.albumTrackPage(albumId, limit, offset, complete, std::move(page));
                           },
                           std::move(done));
}

ApiClient::Handle ApiClient::artistTopTracks(const std::string &artistId, std::int64_t limit, Done<ListOf<Track>> done) const {
    if (artistId.empty()) return nothing(done);
    return requestTracks({.url = api("/v1/artists/") + artistId + "/toptracks?limit=" + std::to_string(limit)},
                         [artistId](const Json &json) {
                             auto tracks = tracksOf(json);
                             logDebug("Artist " + artistId + " has " + n(tracks.size()) + " top tracks");
                             return tracks;
                         },
                         std::move(done));
}

void ApiClient::artistAlbums(const std::string &artistId, std::int64_t limit, Done<ListOf<Album>> done) const {
    if (artistId.empty()) {
        nothing(done);
        return;
    }
    // Without a filter this endpoint lists full albums only, so an artist with
    // nothing but EPs or singles read as "no albums". The listings are merged
    // in the order they arrive.
    struct Merge {
        std::mutex mutex;
        ListOf<Album> albums;
        std::set<std::string> seen;
        std::optional<Failure> failure;
        std::size_t missing = 0;
    };
    constexpr std::string_view kFilters[] = {"", "EPSANDSINGLES", "COMPILATIONS"};
    const auto merge = std::make_shared<Merge>();
    merge->missing = std::size(kFilters);
    for (const std::string_view filter : kFilters) {
        std::string url = api("/v1/artists/") + artistId + "/albums?limit=" + std::to_string(limit);
        if (!filter.empty()) url += "&filter=" + std::string(filter);
        const bool isMain = filter.empty();
        request({.url = std::move(url)}, [client = *this, merge, isMain, artistId, done](const ApiAnswer *answer,
                                                                                        const std::optional<Failure> &failure) {
            const ListOf<Album> albums = answer ? readAlbums(answer->json.find("items")) : ListOf<Album>();
            client.noteAlbums(albums);
            {
                const std::lock_guard lock(merge->mutex);
                // The filtered listings are extras, and older accounts may not
                // have them.
                if (failure && isMain) merge->failure = failure;
                for (const auto &album : albums) {
                    if (!album->id.empty() && merge->seen.insert(album->id).second) merge->albums.push_back(album);
                }
                if (--merge->missing > 0) return;
            }
            if (merge->failure && merge->albums.empty()) return done(nullptr, merge->failure);
            logDebug("Artist " + artistId + " has " + n(merge->albums.size()) + " releases (albums + EPs/singles + compilations)");
            done(&merge->albums, std::nullopt);
        });
    }
}

// MARK: Favourites

ApiClient::Handle ApiClient::favoriteTrackPage(std::int64_t limit, std::int64_t offset, bool strict,
                                               Done<ListingPage<Track>> done) const {
    const std::string user = userId();
    if (user.empty()) {
        done(nullptr, noUser());
        return nullptr;
    }
    return requestTrackPage(api("/v1/users/") + user + "/favorites/tracks" + page(limit, offset), strict,
                            [](std::size_t count) { return "Got " + n(count) + " favorite tracks"; }, std::move(done));
}

void ApiClient::favoriteTracks(std::int64_t limit, std::int64_t offset, Done<ListOf<Track>> done) const {
    favoriteTrackPage(limit, offset, false, entriesOnly(std::move(done)));
}

void ApiClient::allFavoriteTracks(Done<ListOf<Track>> done) const {
    fetchAll<Track>(200, "favorite tracks", true,
                    [client = *this](std::int64_t limit, std::int64_t offset, Done<ListingPage<Track>> page) {
                        return client.favoriteTrackPage(limit, offset, true, std::move(page));
                    },
                    std::move(done));
}

ApiClient::Handle ApiClient::favoriteAlbumPage(std::int64_t limit, std::int64_t offset, bool strict,
                                               Done<ListingPage<Album>> done) const {
    const std::string user = userId();
    if (user.empty()) {
        done(nullptr, noUser());
        return nullptr;
    }
    return request({.url = api("/v1/users/") + user + "/favorites/albums" + page(limit, offset)},
                   [client = *this, strict, done = std::move(done)](const ApiAnswer *answer, const std::optional<Failure> &failure) {
                       if (!answer) return done(nullptr, failure);
                       const auto page = readAlbumPage(&answer->json, strict);
                       if (page) client.noteAlbums(page->entries);
                       logDebug("Got " + n(page ? page->entries.size() : 0) + " favorite albums");
                       done(page ? &*page : nullptr, std::nullopt);
                   });
}

void ApiClient::favoriteAlbums(std::int64_t limit, std::int64_t offset, Done<ListOf<Album>> done) const {
    favoriteAlbumPage(limit, offset, false, entriesOnly(std::move(done)));
}

void ApiClient::allFavoriteAlbums(Done<ListOf<Album>> done) const {
    fetchAll<Album>(100, "favorite albums", true,
                    [client = *this](std::int64_t limit, std::int64_t offset, Done<ListingPage<Album>> page) {
                        return client.favoriteAlbumPage(limit, offset, true, std::move(page));
                    },
                    std::move(done));
}

void ApiClient::change(ApiCall call, std::string log, Finished done) const {
    request(std::move(call), [log = std::move(log), done = std::move(done)](const ApiAnswer *answer,
                                                                           const std::optional<Failure> &failure) {
        if (answer) logDebug(log);
        done(failure);
    });
}

void ApiClient::addFavoriteTrack(const std::string &trackId, Finished done) const {
    const std::string user = userId();
    if (user.empty()) return done(noUser());
    change({.url = api("/v1/users/") + user + "/favorites/tracks", .method = "POST", .form = FormFields{{"trackIds", trackId}}},
           "Added track " + trackId + " to favorites", std::move(done));
}

void ApiClient::removeFavoriteTrack(const std::string &trackId, Finished done) const {
    const std::string user = userId();
    if (user.empty()) return done(noUser());
    change({.url = api("/v1/users/") + user + "/favorites/tracks/" + trackId, .method = "DELETE"},
           "Removed track " + trackId + " from favorites", std::move(done));
}

// MARK: Playlists

void ApiClient::userPlaylists(bool isRetry, Done<ListOf<Playlist>> done) const {
    const std::string user = userId();
    if (user.empty()) return done(nullptr, noUser());

    // Set by one page after another, read when the last one is in.
    struct Seen {
        std::int64_t received = 0;
        std::int64_t total = -1;
    };
    const auto seen = std::make_shared<Seen>();
    auto fetch = [client = *this, user, seen](std::int64_t limit, std::int64_t offset, Done<ListingPage<Playlist>> done) {
        return client.request({.url = api("/v1/users/") + user + "/playlists" + page(limit, offset)},
                              [seen, offset, done = std::move(done)](const ApiAnswer *answer, const std::optional<Failure> &failure) {
                                  if (!answer) return done(nullptr, failure);
                                  const auto page = readPlaylistPage(&answer->json, true);
                                  seen->received = offset + (page ? page->itemCount : 0);
                                  if (page && page->total >= 0) seen->total = page->total;
                                  done(page ? &*page : nullptr, std::nullopt);
                              });
    };
    fetchAll<Playlist>(50, "user playlists", false, std::move(fetch), [client = *this, isRetry, seen, done = std::move(done)](
                                                                          const ListOf<Playlist> *playlists,
                                                                          const std::optional<Failure> &failure) {
        if (!playlists) return done(nullptr, failure);
        std::set<std::string> uuids;
        for (const auto &playlist : *playlists) uuids.insert(playlist->uuid);
        // Also an empty list without a total: nothing says it is complete.
        if (seen->received < seen->total || (seen->received == 0 && seen->total < 0) || uuids.size() != playlists->size()) {
            // A playlist added or removed meanwhile shifts the pages.
            if (!isRetry) {
                logInfo("The playlist listing changed while it was read; reading it again");
                return client.userPlaylists(true, done);
            }
            return done(nullptr, Failure{ErrorCode::InvalidResponse, "TIDAL's playlist listing is incomplete; try again"});
        }
        logDebug("Got " + n(playlists->size()) + " playlists");
        done(playlists, std::nullopt);
    });
}

ApiClient::Handle ApiClient::playlistTrackPage(const std::string &uuid, std::int64_t limit, std::int64_t offset, bool strict,
                                               Done<ListingPage<Track>> done) const {
    return requestTrackPage(api("/v1/playlists/") + uuid + "/tracks" + page(limit, offset), strict,
                            [=](std::size_t count) {
                                return "Playlist " + uuid + " page at " + std::to_string(offset) + ": " + n(count) + " tracks";
                            },
                            std::move(done));
}

ApiClient::Handle ApiClient::playlistTracks(const std::string &uuid, std::int64_t limit, std::int64_t offset,
                                            Done<ListOf<Track>> done) const {
    if (uuid.empty()) return nothing(done);
    return playlistTrackPage(uuid, limit, offset, false, entriesOnly(std::move(done)));
}

ApiClient::Operation ApiClient::allPlaylistTracks(const std::string &uuid, bool complete, Done<ListOf<Track>> done) const {
    if (uuid.empty()) return nothingPaged(done);
    return fetchAll<Track>(200, "playlist " + uuid + " tracks", complete,
                           [client = *this, uuid, complete](std::int64_t limit, std::int64_t offset, Done<ListingPage<Track>> page) {
                               return client.playlistTrackPage(uuid, limit, offset, complete, std::move(page));
                           },
                           std::move(done));
}

void ApiClient::createPlaylist(const std::string &title, const std::string &description, Done<Playlist> done) const {
    const std::string user = userId();
    if (user.empty()) return done(nullptr, noUser());
    FormFields form = {{"title", title}};
    if (!description.empty()) form.emplace_back("description", description);
    request({.url = api("/v1/users/") + user + "/playlists", .method = "POST", .form = std::move(form)},
            [done = std::move(done)](const ApiAnswer *answer, const std::optional<Failure> &failure) {
                if (!answer) return done(nullptr, failure);
                const auto playlist = readPlaylist(answer->json);
                if (!playlist) {
                    return done(nullptr, Failure{ErrorCode::InvalidResponse,
                                                 "TIDAL's answer does not name the new playlist; check on TIDAL whether it was created"});
                }
                logDebug("Created playlist: " + playlist->title + " (" + playlist->uuid + ")");
                done(&*playlist, std::nullopt);
            });
}

static Headers ifNoneMatch(const std::string &etag) {
    return etag.empty() ? Headers() : Headers{{"If-None-Match", etag}};
}

void ApiClient::addTracks(const std::vector<std::string> &trackIds, const std::string &uuid, const std::string &etag,
                          Finished done) const {
    if (uuid.empty() || trackIds.empty()) return done(Failure{ErrorCode::InvalidURL, "Missing playlist UUID or track IDs"});
    change({.url = api("/v1/playlists/") + uuid + "/items", .method = "POST", .headers = ifNoneMatch(etag),
            .form = FormFields{{"trackIds", text::join(trackIds, ",")}, {"onArtifactNotFound", "SKIP"}, {"onDupes", "SKIP"}}},
           "Added " + n(trackIds.size()) + " tracks to playlist " + uuid, std::move(done));
}

void ApiClient::removeTracks(const std::vector<std::int64_t> &indexes, const std::string &uuid, const std::string &etag,
                             Finished done) const {
    if (uuid.empty() || indexes.empty()) return done(Failure{ErrorCode::InvalidURL, "Missing playlist UUID or indices"});
    std::vector<std::string> texts;
    for (const std::int64_t index : indexes) texts.push_back(std::to_string(index));
    change({.url = api("/v1/playlists/") + uuid + "/items/" + text::join(texts, ","), .method = "DELETE", .headers = ifNoneMatch(etag)},
           "Removed " + n(indexes.size()) + " tracks from playlist " + uuid, std::move(done));
}

void ApiClient::deletePlaylist(const std::string &uuid, Finished done) const {
    if (uuid.empty()) return done(Failure{ErrorCode::InvalidURL, "Missing playlist UUID"});
    change({.url = api("/v1/playlists/") + uuid, .method = "DELETE"}, "Deleted playlist " + uuid, std::move(done));
}

void ApiClient::playlistETag(const std::string &uuid, Done<std::string> done) const {
    if (uuid.empty()) return done(nullptr, Failure{ErrorCode::InvalidURL, "Missing playlist UUID"});
    request({.url = api("/v1/playlists/") + uuid}, [uuid, done = std::move(done)](const ApiAnswer *answer,
                                                                                 const std::optional<Failure> &failure) {
        if (!answer) return done(nullptr, failure);
        const std::string etag(header(answer->headers, "ETag"));
        if (etag.empty()) return done(nullptr, Failure{ErrorCode::InvalidResponse, "No ETag in response"});
        logDebug("ETag for playlist " + uuid + ": " + etag);
        done(&etag, std::nullopt);
    });
}

void ApiClient::playlistFolderTree(FolderTreeDone done) const {
    // One listing per folder level: the root with includeOnly=FOLDER (root
    // playlists need no path), then each folder with no includeOnly, so its
    // subfolders and playlists both come back. Cursor paging follows the
    // answer's "cursor"; sending it back as "cursor=" is unverified live, and
    // the walk fails if the cursor does not advance.
    const auto fetch = [client = *this](const std::string &folderId, bool foldersOnly, const OptionalText &cursor,
                                        FolderPageDone pageDone) {
        std::string url = std::string(kApiV2BaseUrl) + "/my-collection/playlists/folders?folderId=" + queryValueEncode(folderId);
        if (foldersOnly) url += "&includeOnly=FOLDER";
        url += "&limit=50";
        if (cursor) url += "&cursor=" + queryValueEncode(*cursor);
        client.request({.url = std::move(url)}, [pageDone = std::move(pageDone)](const ApiAnswer *answer,
                                                                                const std::optional<Failure> &failure) {
            pageDone(answer ? &answer->json : nullptr, failure);
        });
    };
    walkFolderTree(fetch, [done = std::move(done)](const FolderTree *tree, const std::optional<Failure> &failure) {
        if (tree) {
            logDebug("Got " + n(tree->folders.size()) + " top-level playlist folders in " + std::to_string(tree->requestCount) +
                     " request(s)");
        }
        done(tree, failure);
    });
}

JL_COMPONENT_END
