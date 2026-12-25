//
//  ScrobbleCache.h
//  foo_scrobble_mac
//
//  The plays that wait to be scrobbled, for the views
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class ScrobbleTrack;

/// Posted on the main thread when the contents change
extern NSNotificationName const ScrobbleCacheDidChangeNotification;

@interface ScrobbleCache : NSObject

/// Shared cache instance
+ (instancetype)shared;

/// Number of pending scrobbles
@property (nonatomic, readonly) NSUInteger pendingCount;

/// Number of tracks currently being submitted
@property (nonatomic, readonly) NSUInteger inFlightCount;

/// Snapshot of pending tracks (for display in preferences)
- (NSArray<ScrobbleTrack*>*)pendingTracks;

/// Remove specific tracks from the pending queue by submissionId
- (void)removeTracksWithSubmissionIds:(NSSet<NSString*>*)submissionIds;

@end

NS_ASSUME_NONNULL_END
