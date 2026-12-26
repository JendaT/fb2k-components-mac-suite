#pragma once

#include "album_art/MusicBrainz.h"

JL_COMPONENT_BEGIN(album_art)

std::vector<RemoteArtwork> coverArtArchiveArtwork(std::string_view reply);

// The pictures of a release, which MusicBrainz finds unless the track's tags name it. Of several that may be the one, up to
// kMostReleases are asked for, those first whose names fit best, and then their release group, until there is a front cover. If the
// tags name the group, releases of others are left out.
class CoverArtArchive final : public HttpSource {
public:
    static constexpr std::size_t kMostReleases = 3;

    CoverArtArchive(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock, std::shared_ptr<MusicBrainz> musicBrainz)
        : HttpSource(std::move(http), std::move(executor), std::move(clock)), musicBrainz_(std::move(musicBrainz)) {}
    const char* id() const override { return "caa"; }
    const char* name() const override { return "Cover Art Archive"; }

private:
    struct Place { std::string url; AlbumClaim claim; };

    void begin(const TrackInfo& track) override;
    void beginTracks(const std::string& albumId) override;
    void askNext(std::vector<Place> places, std::optional<SourceError> error);   // error: of an earlier one, if nothing better comes

    const std::shared_ptr<MusicBrainz> musicBrainz_;
};

JL_COMPONENT_END
