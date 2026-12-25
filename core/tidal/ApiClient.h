//
//  ApiClient.h
//
//  TIDAL's API as the component uses it: sign-in, tracks, search, albums,
//  artists, favourites, playlists
//

#pragma once

#include "tidal/AnswerParser.h"
#include "tidal/ApiRequest.h"
#include "tidal/FolderTree.h"
#include "tidal/SearchResults.h"

JL_COMPONENT_BEGIN(tidal)

/// The answer to a device sign-in request.
struct DeviceCode {
    std::string deviceCode;
    std::string userCode;
    std::string verificationUrl;
    OptionalText verificationUrlComplete;  // carries the user's code
    double expiresIn = 300;                // seconds
    double interval = kDeviceCodePollInterval;
};

/// Cheap to copy; copies are the same client. Any thread. Completions run on
/// any thread, and before the call returns when no request is needed: then the
/// handle is null.
class ApiClient {
public:
    using Handle = std::shared_ptr<RequestHandle>;
    using Operation = std::shared_ptr<OperationHandle>;
    /// Nothing: it worked.
    using Finished = std::function<void(const std::optional<Failure> &failure)>;

    explicit ApiClient(ApiServices services);

    /// A client for SimPlaylist's search source, whose requests take the source
    /// gate and never one of the slots every other request shares. All else is
    /// this client's: session, token refresh, album noter, close().
    ApiClient sourceClient() const;

    std::shared_ptr<const Session> session() const { return context_->session(); }
    void setSession(std::optional<Session> session) const { context_->setSession(std::move(session)); }
    void setRefreshHandler(RefreshHandler handler) const { context_->setRefreshHandler(std::move(handler)); }
    void setAlbumNoter(AlbumNoter noter) const { context_->setAlbumNoter(std::move(noter)); }

    /// For quitting: cancels every request and starts no new ones, so no answer
    /// lands in a program that is being torn down.
    void close() const { context_->close(); }

    // MARK: Sign-in. These take no slot and are sent once.

    void requestDeviceCode(Done<DeviceCode> done) const;

    /// DeviceCodePending until the user has approved.
    void pollForToken(const std::string &deviceCode, Done<Session> done) const;

    /// With the client that issued the session. A refresh answered with
    /// invalid_client or unauthorized_client is tried once with the other
    /// client; the new session carries the kind of the one that answered. It is
    /// not set here.
    void refreshToken(Done<Session> done) const;

    /// The code of a browser sign-in for tokens. userId and countryCode are read
    /// from GET /v1/sessions when the answer lacks them. NetworkFailure,
    /// RateLimited and ServerError are transient (the same code may be tried
    /// again); anything else means the code was rejected or used up.
    void exchangeCode(std::string_view code, const PkceState &state, Done<Session> done) const;

    // MARK: Tracks

    Handle playbackInfo(const std::string &trackId, Quality quality, Done<Json> done) const;
    Handle trackMetadata(const std::string &trackId, Done<Json> done) const;

    /// Tracks like this one, in TIDAL's order, the track itself first. One
    /// page: TIDAL has 100 at most. TrackNotFound when there is no radio.
    Handle trackRadio(const std::string &trackId, std::int64_t limit, Done<ListOf<Track>> done) const;

    void tracksByIsrc(const std::string &isrc, Done<ListOf<Track>> done) const;

    // MARK: Search. An empty query has an empty result.

    Handle searchTracks(const std::string &query, std::int64_t limit, std::int64_t offset, Done<ListOf<Track>> done) const;
    Handle searchAlbums(const std::string &query, std::int64_t limit, std::int64_t offset, Done<ListOf<Album>> done) const;
    Handle searchArtists(const std::string &query, std::int64_t limit, std::int64_t offset, Done<ListOf<Artist>> done) const;

    /// One request for every kind in `kinds`, `limit` per kind.
    Handle search(const std::string &query, SearchKinds kinds, std::int64_t limit, std::int64_t offset,
                  Done<SearchResults> done) const;

    // MARK: Albums and artists

    /// With artist, title and release date. A track's own album object carries
    /// no artist; this does ("Various Artists" for a compilation).
    Handle album(const std::string &albumId, Done<Album> done) const;

    /// One page.
    Handle albumTracks(const std::string &albumId, std::int64_t limit, std::int64_t offset, Done<ListOf<Track>> done) const;

    /// Every page. Cancelling the handle cancels the page in flight and starts
    /// no further one. With `complete`, as sync needs it, a page without its
    /// items, one with an entry that can't be read, or an end below the stated
    /// total fails the fetch; else such entries are left out.
    Operation allAlbumTracks(const std::string &albumId, bool complete, Done<ListOf<Track>> done) const;

    Handle artistTopTracks(const std::string &artistId, std::int64_t limit, Done<ListOf<Track>> done) const;

    /// Albums, EPs, singles and compilations.
    void artistAlbums(const std::string &artistId, std::int64_t limit, Done<ListOf<Album>> done) const;

    // MARK: Favourites. "All" is always complete, or a failure.

    void favoriteTracks(std::int64_t limit, std::int64_t offset, Done<ListOf<Track>> done) const;
    void allFavoriteTracks(Done<ListOf<Track>> done) const;
    void favoriteAlbums(std::int64_t limit, std::int64_t offset, Done<ListOf<Album>> done) const;
    void allFavoriteAlbums(Done<ListOf<Album>> done) const;
    void addFavoriteTrack(const std::string &trackId, Finished done) const;
    void removeFavoriteTrack(const std::string &trackId, Finished done) const;

    // MARK: Playlists

    /// The user's playlists, complete. A list with a playlist twice, with fewer
    /// than its stated total, or with neither playlists nor a total is read once
    /// more from the start, then it is a failure.
    void userPlaylists(Done<ListOf<Playlist>> done) const { userPlaylists(false, std::move(done)); }

    /// As albumTracks and allAlbumTracks.
    Handle playlistTracks(const std::string &uuid, std::int64_t limit, std::int64_t offset, Done<ListOf<Track>> done) const;
    Operation allPlaylistTracks(const std::string &uuid, bool complete, Done<ListOf<Track>> done) const;

    /// An answer without the playlist's id is a failure.
    void createPlaylist(const std::string &title, const std::string &description, Done<Playlist> done) const;

    /// Changes need the playlist's ETag.
    void addTracks(const std::vector<std::string> &trackIds, const std::string &uuid, const std::string &etag, Finished done) const;
    /// `indexes` ascending.
    void removeTracks(const std::vector<std::int64_t> &indexes, const std::string &uuid, const std::string &etag,
                      Finished done) const;
    void deletePlaylist(const std::string &uuid, Finished done) const;
    void playlistETag(const std::string &uuid, Done<std::string> done) const;

    void playlistFolderTree(FolderTreeDone done) const;

    /// Any request, for tests of the pipeline.
    Handle request(ApiCall call, Done<ApiAnswer> done) const;

private:
    template <class Read> Handle requestTracks(ApiCall call, Read read, Done<ListOf<Track>> done) const;
    Handle requestTrackPage(std::string url, bool strict, std::function<std::string(std::size_t count)> log,
                            Done<ListingPage<Track>> done) const;
    Handle favoriteTrackPage(std::int64_t limit, std::int64_t offset, bool strict, Done<ListingPage<Track>> done) const;
    Handle favoriteAlbumPage(std::int64_t limit, std::int64_t offset, bool strict, Done<ListingPage<Album>> done) const;
    Handle albumTrackPage(const std::string &albumId, std::int64_t limit, std::int64_t offset, bool strict,
                          Done<ListingPage<Track>> done) const;
    Handle playlistTrackPage(const std::string &uuid, std::int64_t limit, std::int64_t offset, bool strict,
                             Done<ListingPage<Track>> done) const;
    void userPlaylists(bool isRetry, Done<ListOf<Playlist>> done) const;
    void change(ApiCall call, std::string log, Finished done) const;
    void noteAlbums(const ListOf<Album> &albums) const;
    /// Empty without a session or a user id.
    std::string userId() const;

    void postForm(std::string_view path, const FormFields &fields, HttpDone done) const;
    void postRefresh(std::shared_ptr<const Session> current, ClientKind kind, bool isFallback, Done<Session> done) const;
    void fillFromSessions(Session session, Done<Session> done) const;

    std::shared_ptr<ApiContext> context_;
    bool isSource_ = false;
};

JL_COMPONENT_END
