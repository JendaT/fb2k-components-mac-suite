//
//  CloudTrackSeeder.mm
//  foo_jl_cloud_streamer_mac
//
//  Seeds MetadataCache from a search result
//

#import "CloudTrackSeeder.h"
#import "../Core/CloudTrack.h"
#include "../Core/CloudRowMapper.h"
#include "../Core/MetadataCache.h"
#include "../Core/ThumbnailCache.h"

namespace cloud_streamer {

void seedMetadata(CloudTrack* track, bool fetchThumbnail) {
    TrackInfo info = seedInfoFor(rowInputFor(track));
    if (info.internalURL.empty()) return;

    if (!fetchThumbnail) {
        // Search sources seed whole pages on main, where get() would wait for
        // the cache's queue, which also writes the file.
        MetadataCache::shared().setIfAbsent(info.internalURL, info);
        return;
    }

    if (MetadataCache::shared().get(info.internalURL).has_value()) return;
    MetadataCache::shared().set(info.internalURL, info);

    // Puts the image on disk before foobar2000 asks the album art extractor
    // for it. A no-op if already cached (results that scrolled into view).
    if (!info.thumbnailURL.empty()) {
        ThumbnailCache::shared().fetch(info.thumbnailURL, [](const ThumbnailResult&) {});
    }
}

} // namespace cloud_streamer
