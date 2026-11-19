//
//  CloudTrackSeeder.mm
//  foo_jl_cloud_streamer_mac
//
//  Seeds MetadataCache from a search result
//

#import "CloudTrackSeeder.h"
#import "../Core/CloudTrack.h"
#include "../Core/MetadataCache.h"
#include "../Core/ThumbnailCache.h"

namespace cloud_streamer {

static std::string toStd(NSString* s) {
    const char* utf8 = s.UTF8String;
    return utf8 ? std::string(utf8) : std::string();
}

CloudRowInput rowInputFor(CloudTrack* track) {
    CloudRowInput in;
    if (!track) return in;
    in.trackId = toStd(track.trackId);
    in.title = toStd(track.title);
    in.artist = toStd(track.artist);
    in.webURL = toStd(track.webURL);
    in.internalURL = toStd(track.internalURL);
    in.thumbnailURL = toStd(track.thumbnailURL);
    in.duration = track.duration;
    return in;
}

void seedMetadata(CloudTrack* track, bool fetchThumbnail) {
    TrackInfo info = seedInfoFor(rowInputFor(track));
    if (info.internalURL.empty()) return;

    if (MetadataCache::shared().get(info.internalURL).has_value()) return;
    MetadataCache::shared().set(info.internalURL, info);

    // Puts the image on disk before foobar2000 asks the album art extractor
    // for it. A no-op if already cached (results that scrolled into view).
    if (fetchThumbnail && !info.thumbnailURL.empty()) {
        ThumbnailCache::shared().fetch(info.thumbnailURL, [](const ThumbnailResult&) {});
    }
}

} // namespace cloud_streamer
