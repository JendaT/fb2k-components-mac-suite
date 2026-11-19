//
//  CloudTrackSeeder.h
//  foo_jl_cloud_streamer_mac
//
//  Seeds MetadataCache from a search result so CloudInfoReader and
//  CloudAlbumArt find its metadata without the network.
//

#pragma once

#import <Foundation/Foundation.h>
#include "../Core/CloudSourcePolicy.h"

@class CloudTrack;

namespace cloud_streamer {

// CloudTrack -> the pure policy's row input (nil fields become "").
CloudRowInput rowInputFor(CloudTrack* track);

// Stores the track's metadata under its location unless that is already
// cached. fetchThumbnail also starts the artwork download, as Cloud Browser
// adds do; provider result rows pass false.
void seedMetadata(CloudTrack* track, bool fetchThumbnail);

} // namespace cloud_streamer
