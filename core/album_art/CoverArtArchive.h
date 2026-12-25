#pragma once

#include "album_art/MusicBrainz.h"

JL_COMPONENT_BEGIN(album_art)

std::vector<RemoteArtwork> coverArtArchiveArtwork(std::string_view reply);

// All pictures of a release, which MusicBrainz finds unless the track's tags name it.
class CoverArtArchive final : public HttpSource {
public:
    CoverArtArchive(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, std::shared_ptr<MusicBrainz> musicBrainz)
        : HttpSource(std::move(http), std::move(executor)), musicBrainz_(std::move(musicBrainz)) {}
    const char* id() const override { return "caa"; }
    const char* name() const override { return "Cover Art Archive"; }
    void search(const TrackInfo& track, Done done) override;
    void cancel() override;

private:
    void searchRelease(const std::string& id, Done done);

    const std::shared_ptr<MusicBrainz> musicBrainz_;
};

JL_COMPONENT_END
