#pragma once

#include "album_art/MusicBrainz.h"

JL_COMPONENT_BEGIN(album_art)

std::vector<RemoteArtwork> coverArtArchiveArtwork(std::string_view reply);

// The pictures of a release, which MusicBrainz finds unless the track's tags name it. Of several that may be the one, up to
// kMostReleases are asked for, those first whose names, number of tracks and year fit best, until kMostFinalists have a front
// cover: their track lists tell which is the one. If none has, their release group is asked. If the tags name the group, releases
// of others are left out.
class CoverArtArchive final : public HttpSource {
public:
    static constexpr std::size_t kMostReleases = 3;

    CoverArtArchive(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock, std::shared_ptr<MusicBrainz> musicBrainz)
        : HttpSource(std::move(http), std::move(executor), std::move(clock)), musicBrainz_(std::move(musicBrainz)) {}
    const char* id() const override { return "caa"; }
    const char* name() const override { return "Cover Art Archive"; }

private:
    struct Place { std::string url; std::vector<AlbumClaim> claims; bool ofGroup = false; };   // of a group: the releases that led to it

    void begin(const TrackInfo& track) override;
    void beginTracks(const std::string& albumId) override;
    // covers: the releases that had a front cover. error: of an earlier one, which may have been the right one.
    void askNext(std::vector<Place> places, std::size_t covers, std::optional<SourceError> error);

    const std::shared_ptr<MusicBrainz> musicBrainz_;
};

JL_COMPONENT_END
