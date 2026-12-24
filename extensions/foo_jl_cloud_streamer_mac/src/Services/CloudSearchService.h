//
//  CloudSearchService.h
//  foo_jl_cloud_streamer_mac
//
//  Async search service for SoundCloud, Mixcloud and YouTube track search
//

#import <Foundation/Foundation.h>
#import "CloudSearchDispatcher.h"

NS_ASSUME_NONNULL_BEGIN

@interface CloudSearchService : NSObject

// Singleton access
+ (instancetype)shared;

// Main thread. SoundCloud and YouTube searches run yt-dlp, Mixcloud searches
// the GraphQL API. The caller owns the job: cancel it before starting its next one.
// Returns nil after shutdown.
- (nullable CloudSearchJob*)startSearch:(NSString*)query
                                service:(CloudServiceType)service
                                 client:(CloudSearchClient)client
                             maxResults:(int)maxResults
                         timeoutSeconds:(int)timeoutSeconds
                             completion:(CloudSearchCompletion)completion;

// Main thread, at quit. Cancels every search; nothing is delivered or started afterwards.
- (void)shutdown;

// Unavailable
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
