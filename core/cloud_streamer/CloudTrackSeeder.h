//
//  CloudTrackSeeder.h
//  foo_jl_cloud_streamer_mac
//
//  Seeds MetadataCache from a search result so CloudInfoReader and
//  CloudAlbumArt find its metadata without the network.
//

#pragma once

#import <Foundation/Foundation.h>

@class CloudTrack;

namespace cloud_streamer {

// Stores the track's metadata under its location unless that is already
// cached. fetchThumbnail also starts the artwork download, as Cloud Browser
// adds do; the search sources pass false, which never blocks.
void seedMetadata(CloudTrack* track, bool fetchThumbnail);

} // namespace cloud_streamer
