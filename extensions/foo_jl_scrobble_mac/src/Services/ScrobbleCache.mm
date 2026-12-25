//
//  ScrobbleCache.mm
//  foo_jl_scrobble_mac
//
//  The plays that wait to be scrobbled, for the views
//

#import "ScrobbleCache.h"
#import "../Core/CoreBridge.h"
#import "../Core/ScrobbleTrack.h"

#include "scrobble/Scrobbler.h"

using jl::scrobble::scrobbler;

@implementation ScrobbleCache

+ (instancetype)shared {
    static ScrobbleCache* instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[ScrobbleCache alloc] init];
    });
    return instance;
}

- (NSUInteger)pendingCount {
    return scrobbler().queue.pendingCount();
}

- (NSUInteger)inFlightCount {
    return scrobbler().queue.inFlightCount();
}

- (NSArray<ScrobbleTrack*>*)pendingTracks {
    NSMutableArray<ScrobbleTrack*>* tracks = [NSMutableArray array];
    for (const jl::scrobble::Track& track : scrobbler().queue.pending()) {
        [tracks addObject:[ScrobbleTrack trackWithCoreTrack:track]];
    }
    return tracks;
}

- (void)removeTracksWithSubmissionIds:(NSSet<NSString*>*)submissionIds {
    const std::vector<std::string> ids = jl::strs(submissionIds.allObjects);
    scrobbler().queue.remove({ids.begin(), ids.end()});
}

@end
