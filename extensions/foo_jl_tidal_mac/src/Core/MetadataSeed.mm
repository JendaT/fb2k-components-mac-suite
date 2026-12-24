//
//  MetadataSeed.mm
//  foo_jl_tidal_mac
//

#import "MetadataSeed.h"

void JLTidalSeedTracks(NSMutableDictionary<NSString *, JLTidalTrack *> *cache,
                       NSArray<JLTidalTrack *> *tracks, NSUInteger max) {
    NSMutableSet<NSString *> *listed = [NSMutableSet setWithCapacity:tracks.count];
    NSMutableArray<JLTidalTrack *> *fresh = [NSMutableArray array];
    for (JLTidalTrack *track in tracks) {
        NSString *trackID = track.trackID;
        if (trackID.length == 0 || [listed containsObject:trackID]) continue;
        [listed addObject:trackID];
        if (!cache[trackID] && fresh.count < max) [fresh addObject:track];
    }
    if (fresh.count == 0) return;

    if (cache.count + fresh.count > max) {
        NSUInteger excess = cache.count + fresh.count - max;
        for (NSString *trackID in cache.allKeys) {
            if (excess == 0) break;
            if ([listed containsObject:trackID]) continue;
            [cache removeObjectForKey:trackID];
            --excess;
        }
    }
    for (JLTidalTrack *track in fresh) {
        if (cache.count >= max) break;
        cache[track.trackID] = track;
    }
}
