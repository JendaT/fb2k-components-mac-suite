//
//  CoverStore.cpp
//

#include "tidal/CoverStore.h"

#include "tidal/Arrival.h"
#include "tidal/TidalLog.h"
#include "tidal/TidalSourceMapping.h"

JL_COMPONENT_BEGIN(tidal)

static constexpr int kTrackLooks = 100, kImageLooks = 150;  // 10 and 15 seconds

CoverStore::Answer CoverStore::coverOfTrack(const std::string &trackId, const std::function<bool()> &isAborted) {
    logDebug("TidalAlbumArtExtractor: fetching art for track " + trackId);

    const auto arrival = std::make_shared<Arrival<Shared<Track>>>();
    tracks_.fetchTrack(trackId, [arrival](const Shared<Track> &track, const std::optional<Failure> &failure) {
        arrival->bring(failure ? nullptr : track);
    });
    switch (waitFor(*arrival, kTrackLooks, isAborted)) {
        case Waited::Aborted:
            logDebug("TidalAlbumArtExtractor: aborted during metadata fetch");
            return {.wasAborted = true};
        case Waited::TimedOut:
            logDebug("TidalAlbumArtExtractor: metadata fetch timed out");
            return {};
        case Waited::Arrived: break;
    }
    const Shared<Track> track = arrival->take();
    if (!track) {
        logDebug("TidalAlbumArtExtractor: metadata fetch failed");
        return {};
    }
    const std::string coverId = track->coverId.value_or("");
    if (coverId.empty()) {
        logDebug("TidalAlbumArtExtractor: no coverID in track metadata");
        return {};
    }

    if (SharedBytes image = kept(coverId)) {
        logDebug("TidalAlbumArtExtractor: raw-data cache hit for cover " + coverId);
        return {.image = std::move(image)};
    }
    const std::string url = artworkUrl(coverId, 640);
    if (url.empty()) {
        logDebug("Invalid cover ID rejected: " + coverId);
        return {};
    }
    return download(coverId, url, isAborted);
}

SharedBytes CoverStore::kept(const std::string &coverId) {
    const std::lock_guard lock(mutex_);
    const SharedBytes *const image = images_.get(coverId);
    return image ? *image : nullptr;
}

CoverStore::Answer CoverStore::download(const std::string &coverId, const std::string &url, const std::function<bool()> &isAborted) {
    logDebug("TidalAlbumArtExtractor: downloading from " + url);
    HttpRequest request;
    request.url = url;
    request.idleTimeout = kCoverIdleTimeout;
    request.totalTimeout = kCoverTotalTimeout;
    const CancelToken cancel;
    const auto arrival = std::make_shared<Arrival<SharedBytes>>();
    http_->send(std::move(request), cancel, [arrival](Result<HttpResponse> r) {
        const bool isImage = r && r.value().status == 200 && !r.value().body.empty();
        arrival->bring(isImage ? std::make_shared<const Bytes>(std::move(r.value().body)) : nullptr);
    });
    switch (waitFor(*arrival, kImageLooks, isAborted)) {
        case Waited::Aborted:
            cancel.cancel();
            logDebug("TidalAlbumArtExtractor: aborted during download");
            return {.wasAborted = true};
        case Waited::TimedOut:
            cancel.cancel();
            logDebug("TidalAlbumArtExtractor: download timed out");
            return {};
        case Waited::Arrived: break;
    }
    SharedBytes image = arrival->take();
    if (!image) {
        logDebug("TidalAlbumArtExtractor: download failed or empty response");
        return {};
    }
    {
        const std::lock_guard lock(mutex_);
        images_.put(coverId, image, image->size());
    }
    logDebug("TidalAlbumArtExtractor: got image data, " + std::to_string(image->size()) + " bytes");
    return {.image = std::move(image)};
}

JL_COMPONENT_END
