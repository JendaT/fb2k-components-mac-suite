//
//  TrackMetadataFB2K.mm
//  foo_jl_album_art_mac
//
//  SDK-dependent metadata extraction
//

#import "TrackMetadata+FB2K.h"
#include "album_art/fb2k/TrackInfoReader.h"

@implementation TrackMetadata (FB2K)

+ (nullable instancetype)metadataFromTrack:(metadb_handle_ptr)track {
    auto info = jl::album_art::trackInfoOf(track);
    return info ? [[TrackMetadata alloc] initWithInfo:std::move(*info)] : nil;
}

@end
