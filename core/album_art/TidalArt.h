#pragma once

#include "album_art/ArtworkSource.h"

JL_COMPONENT_BEGIN(album_art)

struct TidalCredentials { std::string clientId, clientSecret; };   // from developer.tidal.com; the user enters them
struct TidalToken { std::string text; double expiresIn = 0; };     // seconds

std::optional<TidalToken> tidalToken(std::string_view reply);
std::vector<std::string> tidalAlbumIds(std::string_view reply);    // at most 5, the best match first
std::vector<RemoteArtwork> tidalArtwork(std::string_view reply);
std::string tidalSearchUrl(const TrackInfo& track, std::string_view country);
std::string tidalAlbumsUrl(std::span<const std::string> albumIds, std::string_view country);

// Front covers from TIDAL's interface for developers. It needs a token first, then asks for the albums and in a second
// request for their pictures.
class TidalArt final : public HttpSource {
public:
    // region: the country of the system's settings as it names it.
    TidalArt(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock,
             std::function<TidalCredentials()> credentials, std::function<std::string()> region)
        : HttpSource(std::move(http), std::move(executor)), clock_(std::move(clock)), credentials_(std::move(credentials)), region_(std::move(region)) {}
    const char* id() const override { return "tidal"; }
    const char* name() const override { return "TIDAL"; }
    bool configured() const override;                              // both credentials are there
    void search(const TrackInfo& track, Done done) override;
    void cancel() override;

private:
    using TokenDone = std::function<void(const std::string& token, const std::optional<SourceError>& error)>;   // empty: none

    void obtainToken(TokenDone done);
    void searchAlbums(const TrackInfo& track, const std::string& token, Done done);
    void fetchCovers(std::span<const std::string> albumIds, const std::string& token, Done done);
    std::optional<SourceError> failure(const SourceReply& reply);
    std::string country() const;

    const std::shared_ptr<Clock> clock_;
    const std::function<TidalCredentials()> credentials_;
    const std::function<std::string()> region_;
    std::string token_;
    double expiresAt_ = 0;                                         // Unix seconds
    CancelToken tokenRequest_;
};

JL_COMPONENT_END
