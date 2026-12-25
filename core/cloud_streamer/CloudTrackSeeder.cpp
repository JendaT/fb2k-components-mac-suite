//
//  CloudTrackSeeder.cpp
//  cloud_streamer
//
//  Seeds MetadataCache from a search result
//

#include "cloud_streamer/CloudTrackSeeder.h"
#include "cloud_streamer/CloudSourcePolicy.h"

JL_COMPONENT_BEGIN(cloud_streamer)

void seedMetadata(MetadataCache& metadata, ThumbnailCache& thumbnails, const CloudTrack& track, bool fetchThumbnail) {
    TrackInfo info = seedInfoFor(track);
    if (info.internalURL.empty()) return;

    if (!fetchThumbnail) {
        // Search sources seed whole pages on main, where get() would wait for
        // the cache's lane, which also writes the file.
        metadata.setIfAbsent(info.internalURL, info);
        return;
    }

    if (metadata.get(info.internalURL).has_value()) return;
    metadata.set(info.internalURL, info);

    // Puts the image on disk before foobar2000 asks the album art extractor
    // for it. A no-op if already cached (results that scrolled into view).
    if (!info.thumbnailURL.empty()) {
        thumbnails.fetch(info.thumbnailURL, [](const ThumbnailResult&) {});
    }
}

JL_COMPONENT_END
