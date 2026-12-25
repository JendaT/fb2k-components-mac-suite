#pragma once
#include "cloud_streamer/MetadataCache.h"
#include "cloud_streamer/StreamCache.h"
#include "cloud_streamer/ThumbnailCache.h"
#include "CoreNamespace.h"

namespace cloud_streamer JL_HIDDEN {

// The component's caches. Made at first use and never destroyed, since a worker may outlive quit.
StreamCache& streamCache();
MetadataCache& metadataCache();    // ~/Library/Application Support/foobar2000-v2/CloudStreamer
ThumbnailCache& thumbnailCache();  // ~/Library/Caches/com.foobar2000.CloudStreamer/thumbnails

} // namespace cloud_streamer
