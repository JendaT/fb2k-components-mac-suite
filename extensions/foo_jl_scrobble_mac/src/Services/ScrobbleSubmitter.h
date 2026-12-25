//
//  ScrobbleSubmitter.h
//  foo_jl_scrobble_mac
//
//  Queue, submission and retries for one scrobbling service. Independent of
//  every other service and of the foobar2000 SDK; time and scheduling are
//  injected so it can be tested. Main thread only, except where noted.
//

#pragma once

#import <Foundation/Foundation.h>
#import "ScrobbleBackend.h"

NS_ASSUME_NONNULL_BEGIN

@class ScrobbleCache;
@class RateLimiter;

/// Whether the user has connected the service. Persisted by the owner.
typedef NS_ENUM(NSInteger, ScrobbleConnection) {
    ScrobbleConnectionNone = 0,         // Not connected: plays are not queued
    ScrobbleConnectionNeedsSignIn = 1,  // Credentials rejected: plays are queued
    ScrobbleConnectionActive = 2,       // Plays are queued and submitted
};

typedef NS_ENUM(NSInteger, ScrobbleSubmitterState) {
    ScrobbleSubmitterStateIdle,
    ScrobbleSubmitterStateProcessing,   // Batch in flight
    ScrobbleSubmitterStateSleeping,     // Waiting to retry
    ScrobbleSubmitterStatePaused,       // Unusable; tried again every 30 minutes
    ScrobbleSubmitterStateStopped,      // Shutting down
};

typedef NSTimeInterval (^ScrobbleClock)(void);
typedef void (^ScrobbleScheduler)(NSTimeInterval delay, dispatch_block_t block);

@interface ScrobbleSubmitter : NSObject

- (instancetype)initWithBackend:(id<ScrobbleBackend>)backend
                          cache:(ScrobbleCache *)cache
                    rateLimiter:(RateLimiter *)rateLimiter;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, readonly) id<ScrobbleBackend> backend;
@property (nonatomic, readonly) ScrobbleCache *cache;
@property (nonatomic, readonly) ScrobbleSubmitterState state;
@property (nonatomic, readonly, nullable) NSError *lastError;
@property (nonatomic, readonly) NSUInteger sessionCount;

/// Setting it, even to the same value, starts a new connection: a reply to an
/// earlier request then only settles its own tracks. Readable from any thread.
@property (atomic) ScrobbleConnection connection;

// Overridable for tests
@property (nonatomic, copy) ScrobbleClock clock;
@property (nonatomic, copy) ScrobbleScheduler scheduler;

// Events, on the main thread
@property (nonatomic, copy, nullable) dispatch_block_t onStateChange;
@property (nonatomic, copy, nullable) void (^onAccepted)(NSInteger accepted, NSInteger ignored);
/// The service rejected the credentials; `connection` is already NeedsSignIn
@property (nonatomic, copy, nullable) dispatch_block_t onNeedsSignIn;
@property (nonatomic, copy, nullable) void (^onDropped)(NSUInteger count, NSError *_Nullable error);

/// Queue a track and submit when possible. Ignored when not connected or a duplicate.
- (void)queueTrack:(ScrobbleTrack *)track;

/// Queue a track and write the queue to disk before returning. Any thread.
- (void)queueTrackForShutdown:(ScrobbleTrack *)track;

- (void)processQueue;
- (void)sendNowPlaying:(ScrobbleTrack *)track;

/// Forget everything queued, including the batch being sent
- (void)discardQueue;

/// Stop submitting and write the queue to disk before returning
- (void)stop;

@end

NS_ASSUME_NONNULL_END
