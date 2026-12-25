#pragma once

#include "album_art/ArtworkSource.h"

JL_COMPONENT_BEGIN(album_art)

struct TidalCredentials { std::string clientId, clientSecret; };   // from developer.tidal.com; the user enters them
struct TidalToken { std::string text; double expiresIn = 0; };     // seconds
struct KeptTidalToken { std::string text; double expiresAt = 0; };  // Unix seconds. Serves the searches one after the other

std::optional<TidalToken> tidalToken(std::string_view reply);
std::vector<std::string> tidalAlbumIds(std::string_view reply);    // at most 5, the best match first
std::vector<RemoteArtwork> tidalArtwork(std::string_view reply);
std::string tidalSearchUrl(const TrackInfo& track, std::string_view country);
std::string tidalAlbumsUrl(std::span<const std::string> albumIds, std::string_view country);

// Front covers from TIDAL's interface for developers. It needs a token first, then asks for the albums and in a second
// request for their pictures.
class TidalArt final : public HttpSource {
public:
    // region: the country of the system's settings as it names it. token: may be empty.
    TidalArt(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock,
             std::shared_ptr<KeptTidalToken> token, std::function<TidalCredentials()> credentials, std::function<std::string()> region)
        : HttpSource(std::move(http), std::move(executor), std::move(clock)), token_(std::move(token)), credentials_(std::move(credentials)), region_(std::move(region)) {}
    const char* id() const override { return "tidal"; }
    const char* name() const override { return "TIDAL"; }
    bool configured() const override;                              // both credentials are there

private:
    void begin(const TrackInfo& track) override;
    void searchAlbums(const TrackInfo& track, const std::string& token);
    void fetchCovers(std::span<const std::string> albumIds, const std::string& token);
    bool failed(const SourceReply& reply);                         // and ends the search
    std::string country() const;

    const std::shared_ptr<KeptTidalToken> token_;
    const std::function<TidalCredentials()> credentials_;
    const std::function<std::string()> region_;
};

JL_COMPONENT_END
