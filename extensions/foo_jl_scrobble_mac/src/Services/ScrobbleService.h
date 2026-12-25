//
//  ScrobbleService.h
//  foo_scrobble_mac
//
//  Hands every play to all connected scrobbling services
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class ScrobbleAccount;
@class ScrobbleTrack;

@interface ScrobbleService : NSObject

/// Shared service instance
+ (instancetype)shared;

/// Every supported service, connected or not, Last.fm first
@property (nonatomic, readonly) NSArray<ScrobbleAccount*>* accounts;

/// The account the stats widget shows
@property (nonatomic, readonly) ScrobbleAccount* lastFmAccount;

/// Scrobbles waiting for or being sent to Last.fm
@property (nonatomic, readonly) NSUInteger pendingCount;
@property (nonatomic, readonly) NSUInteger inFlightCount;

#pragma mark - Lifecycle

/// Load connections and queues (call on component init)
- (void)start;

/// Stop submitting and save all queues before returning (call on component quit)
- (void)stop;

#pragma mark - Scrobbling

/// Queue a track for every connected service
- (void)queueTrack:(ScrobbleTrack*)track;

/// Queue a track and write the queues to disk before returning, without
/// submitting it. For playback stopping at shutdown: queueTrack: submits
/// asynchronously, which does not finish before the process exits.
/// The track is submitted on the next launch. Safe to call from any thread.
- (void)queueTrackForShutdown:(ScrobbleTrack*)track;

#pragma mark - Now Playing

/// Send Now Playing notification
- (void)sendNowPlaying:(ScrobbleTrack*)track;

/// Clear Now Playing state (call on playback stop)
- (void)clearNowPlaying;

@end

NS_ASSUME_NONNULL_END
