//
//  ScrobbleBackend.h
//  foo_jl_scrobble_mac
//
//  What a scrobbling service has to provide: send a batch, send Now Playing,
//  and say what the answer means. Queueing and retries are ScrobbleSubmitter's.
//

#pragma once

#import <Foundation/Foundation.h>
#import "ScrobblePolicy.h"

NS_ASSUME_NONNULL_BEGIN

@class ScrobbleTrack;

typedef NS_ENUM(NSInteger, ScrobbleSubmitOutcome) {
    ScrobbleSubmitOutcomeAccepted,     // The server has the whole batch
    ScrobbleSubmitOutcomeRetry,        // Transient: keep the batch, back off
    ScrobbleSubmitOutcomeSplit,        // One track spoils the batch: resend one by one
    ScrobbleSubmitOutcomeDrop,         // Permanently rejected: discard (a batch is split first)
    ScrobbleSubmitOutcomeNeedsSignIn,  // Credentials rejected: keep, wait for the user
    ScrobbleSubmitOutcomePause,        // Service or address unusable: keep, stop calling
};

@interface ScrobbleSubmitResult : NSObject
@property (nonatomic, readonly) ScrobbleSubmitOutcome outcome;
@property (nonatomic, readonly) NSInteger accepted;
@property (nonatomic, readonly) NSInteger ignored;
/// Seconds the server asked us to wait; 0 when it didn't say
@property (nonatomic) NSTimeInterval retryAfter;
@property (nonatomic, readonly, nullable) NSError *error;

+ (instancetype)acceptedCount:(NSInteger)accepted ignored:(NSInteger)ignored;
+ (instancetype)outcome:(ScrobbleSubmitOutcome)outcome error:(nullable NSError *)error;
/// Outcome for an error from the Last.fm protocol
+ (instancetype)resultForLastFmError:(NSError *)error;
@end

typedef void (^ScrobbleSubmitCompletion)(ScrobbleSubmitResult *result);

/// Called on the main thread; must call completions on the main thread, once.
@protocol ScrobbleBackend <NSObject>
@property (nonatomic, readonly) NSUInteger maxBatch;
/// Plays queued longer than this (seconds) can't be submitted; 0 for no limit
@property (nonatomic, readonly) NSTimeInterval maxTrackAge;
- (void)submitTracks:(NSArray<ScrobbleTrack *> *)tracks completion:(ScrobbleSubmitCompletion)completion;
- (void)sendNowPlaying:(ScrobbleTrack *)track completion:(ScrobbleSubmitCompletion)completion;
@end

NS_ASSUME_NONNULL_END
