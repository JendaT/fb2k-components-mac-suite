#include "album_art/AlbumProof.h"

#include <algorithm>
#include <cstdlib>
#include <tuple>

JL_COMPONENT_BEGIN(album_art)

namespace {

struct Proof {
    ArtworkSource& source;
    AlbumFacts album;
    std::vector<RemoteArtwork> artwork;
    std::function<void(std::vector<RemoteArtwork>, std::optional<SourceError>)> done;
    std::vector<AlbumClaim> finalists;
    std::optional<SourceError> error;                              // the first
};

std::vector<AlbumClaim> finalistsOf(const AlbumFacts& album, const std::vector<RemoteArtwork>& artwork) {
    std::vector<AlbumClaim> all;
    for (const RemoteArtwork& a : artwork) {
        if (a.type == RemoteType::Front && a.match.level == MatchLevel::Exact) return {};         // there is no better one
        if (mayBeProved(album, a.claim) && std::ranges::find(all, a.claim.id, &AlbumClaim::id) == all.end()) all.push_back(a.claim);
    }
    const auto distance = [&](const AlbumClaim& c) {               // unknown ones behind the close, before the far
        const int tracks = c.trackCount ? std::abs(c.trackCount - static_cast<int>(album.tracks.size())) : 1;
        const int years = c.year && album.year ? std::min(std::abs(c.year - album.year), 100) : 100;
        return std::tuple(tracks, years);
    };
    std::ranges::stable_sort(all, {}, distance);
    if (all.size() > kMostFinalists) all.resize(kMostFinalists);
    return all;
}

void next(const std::shared_ptr<Proof>& p, const std::optional<SourceError>& error) {
    if (!p->error) p->error = error;
    // Only this album's reply may be broken. If the service can't be reached or is busy, the next won't do better.
    if (p->finalists.empty() || (error && error->code != ArtworkError::ApiError)) {
        p->done(std::move(p->artwork), std::move(p->error));
        return;
    }
    const AlbumClaim claim = std::move(p->finalists.front());
    p->finalists.erase(p->finalists.begin());
    p->source.tracks(claim.id, [p, id = claim.id](std::optional<TrackList> tracks, std::optional<SourceError> failed) {
        if (tracks) for (RemoteArtwork& a : p->artwork) if (a.claim.id == id) a.match = matchAlbum(p->album, a.claim, &*tracks);
        next(p, failed);
    });
}

}  // namespace

void matchArtwork(const AlbumFacts& album, std::vector<RemoteArtwork>& artwork) {
    for (RemoteArtwork& a : artwork) a.match = matchAlbum(album, a.claim);
}

void proveAlbum(ArtworkSource& source, AlbumFacts album, std::vector<RemoteArtwork> artwork,
                std::function<void(std::vector<RemoteArtwork> artwork, std::optional<SourceError> error)> done) {
    matchArtwork(album, artwork);
    std::vector<AlbumClaim> finalists = finalistsOf(album, artwork);
    next(std::make_shared<Proof>(Proof{source, std::move(album), std::move(artwork), std::move(done), std::move(finalists), std::nullopt}), std::nullopt);
}

JL_COMPONENT_END
