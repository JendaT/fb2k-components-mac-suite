//
//  CloudTrackSeeder.h
//  cloud_streamer
//
//  Seeds MetadataCache from a search result so CloudInfoReader and
//  CloudAlbumArt find its metadata without the network.
//

#pragma once

#include "cloud_streamer/CloudTrack.h"
#include "cloud_streamer/MetadataCache.h"
#include "cloud_streamer/ThumbnailCache.h"

JL_COMPONENT_BEGIN(cloud_streamer)

// Stores the track's metadata under its location unless that is already
// cached. fetchThumbnail also starts the artwork download, as Cloud Browser
// adds do; the search sources pass false, which never blocks.
void seedMetadata(MetadataCache& metadata, ThumbnailCache& thumbnails, const CloudTrack& track, bool fetchThumbnail);

JL_COMPONENT_END
