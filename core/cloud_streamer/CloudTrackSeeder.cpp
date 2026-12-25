//
//  CloudTrackSeeder.mm
//  foo_jl_cloud_streamer_mac
//
//  Seeds MetadataCache from a search result
//

#import "CloudTrackSeeder.h"
#import "../Core/CloudTrack.h"
#include "../Core/CloudRowMapper.h"
#include "../Core/Caches.h"

namespace cloud_streamer {

void seedMetadata(CloudTrack* track, bool fetchThumbnail) {
    TrackInfo info = seedInfoFor(rowInputFor(track));
    if (info.internalURL.empty()) return;

    if (!fetchThumbnail) {
        // Search sources seed whole pages on main, where get() would wait for
        // the cache's queue, which also writes the file.
        metadataCache().setIfAbsent(info.internalURL, info);
        return;
    }

    if (metadataCache().get(info.internalURL).has_value()) return;
    metadataCache().set(info.internalURL, info);

    // Puts the image on disk before foobar2000 asks the album art extractor
    // for it. A no-op if already cached (results that scrolled into view).
    if (!info.thumbnailURL.empty()) {
        thumbnailCache().fetch(info.thumbnailURL, [](const ThumbnailResult&) {});
    }
}

} // namespace cloud_streamer
