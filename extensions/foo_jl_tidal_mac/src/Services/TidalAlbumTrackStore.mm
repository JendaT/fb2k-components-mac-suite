//
//  TidalAlbumTrackStore.mm
//  foo_jl_tidal_mac
//

#import "TidalAlbumTrackStore.h"
#import "../../../../shared/mac/Bridge.h"
#import "TidalSharedServices.h"
#include <cmath>

@implementation JLTidalAlbumTrackStore

+ (instancetype)shared {
    static JLTidalAlbumTrackStore *const store = [[JLTidalAlbumTrackStore alloc] init];
    return store;
}

- (void)setTracks:(NSArray<JLTidalTrack *> *)tracks forAlbumID:(NSString *)albumID {
    tidal::ListOf<tidal::Track> list;
    for (JLTidalTrack *track in tracks) list.push_back(track.core);
    tidal::sharedServices().albumTracks.setTracks(jl::str(albumID), std::move(list));
}

- (void)prefetchAlbumID:(NSString *)albumID {
    tidal::sharedServices().albumTracks.prefetch(jl::str(albumID));
}

- (NSArray<JLTidalTrack *> *)cachedTracksForAlbumID:(NSString *)albumID {
    const tidal::TrackList tracks = tidal::sharedServices().albumTracks.cachedTracks(jl::str(albumID));
    return tracks ? JLTidalTracks(*tracks) : nil;
}

- (NSDictionary<NSString *, NSArray<JLTidalTrack *> *> *)waitForAlbumIDs:(NSArray<NSString *> *)albumIDs
                                                                 timeout:(NSTimeInterval)timeout {
    const jl::Millis limit(static_cast<jl::Millis::rep>(std::ceil(timeout * 1000)));
    NSMutableDictionary<NSString *, NSArray<JLTidalTrack *> *> *found = [NSMutableDictionary dictionary];
    for (const auto &[albumId, tracks] : tidal::sharedServices().albumTracks.waitForAlbums(jl::strs(albumIDs), limit)) {
        found[jl::ns(albumId)] = JLTidalTracks(*tracks);
    }
    return found;
}

@end
