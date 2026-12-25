//
//  ScrobbleSubmitter.mm
//  foo_jl_scrobble_mac
//

#import "ScrobbleSubmitter.h"
#import "ScrobbleCache.h"
#import "RateLimiter.h"
#import "../Core/ScrobbleTrack.h"

// A wrong address or a blocked key rarely fixes itself, but it can
static const NSTimeInterval kPausedRetryInterval = 30 * 60;

// Failures in a row before a batch is taken apart: one track may be what the
// server can't store
static const NSUInteger kFailuresBeforeSplit = 5;

@implementation ScrobbleSubmitResult

- (instancetype)initWithOutcome:(ScrobbleSubmitOutcome)outcome
                       accepted:(NSInteger)accepted
                        ignored:(NSInteger)ignored
                          error:(NSError *)error {
    self = [super init];
    if (self) {
        _outcome = outcome;
        _accepted = accepted;
        _ignored = ignored;
        _error = error;
    }
    return self;
}

+ (instancetype)acceptedCount:(NSInteger)accepted ignored:(NSInteger)ignored {
    return [[self alloc] initWithOutcome:ScrobbleSubmitOutcomeAccepted
                                accepted:accepted ignored:ignored error:nil];
}

+ (instancetype)outcome:(ScrobbleSubmitOutcome)outcome error:(NSError *)error {
    return [[self alloc] initWithOutcome:outcome accepted:0 ignored:0 error:error];
}

+ (instancetype)resultForLastFmError:(NSError *)error {
    switch (ScrobbleActionForError(error)) {
        case ScrobbleErrorActionReauth:
            return [self outcome:ScrobbleSubmitOutcomeNeedsSignIn error:error];
        case ScrobbleErrorActionSuspend:
            return [self outcome:ScrobbleSubmitOutcomePause error:error];
        case ScrobbleErrorActionRetry:
            return [self outcome:ScrobbleSubmitOutcomeRetry error:error];
        case ScrobbleErrorActionDrop:
            return [self outcome:ScrobbleSubmitOutcomeDrop error:error];
    }
}

@end

@implementation ScrobbleSubmitter {
    RateLimiter *_rateLimiter;
    NSTimeInterval _backoff;
    // Replies and wake-ups carry the value they started with; a different
    // current value means they belong to an earlier connection or sleep
    NSUInteger _generation;
    NSUInteger _sleepToken;
    NSUInteger _batchFailures;  // Answered with an error, in a row
    NSUInteger _singlesLeft;  // Tracks still to send one by one after a split
}

@synthesize connection = _connection;

- (instancetype)initWithBackend:(id<ScrobbleBackend>)backend
                          cache:(ScrobbleCache *)cache
                    rateLimiter:(RateLimiter *)rateLimiter {
    self = [super init];
    if (self) {
        _backend = backend;
        _cache = cache;
        _rateLimiter = rateLimiter;
        _backoff = kScrobbleInitialBackoff;
        _clock = ^{ return [[NSDate date] timeIntervalSince1970]; };
        _scheduler = ^(NSTimeInterval delay, dispatch_block_t block) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), block);
        };
    }
    return self;
}

#pragma mark - State

- (void)setState:(ScrobbleSubmitterState)state {
    if (_state == state) return;
    _state = state;
    if (_onStateChange) _onStateChange();
}

- (ScrobbleConnection)connection {
    @synchronized (self) { return _connection; }
}

- (void)setConnection:(ScrobbleConnection)connection {
    @synchronized (self) { _connection = connection; }
    if (_state == ScrobbleSubmitterStateStopped) return;

    _generation++;
    _sleepToken++;
    _singlesLeft = 0;
    _batchFailures = 0;
    _backoff = kScrobbleInitialBackoff;
    if (connection == ScrobbleConnectionActive) _lastError = nil;
    _state = ScrobbleSubmitterStateIdle;
    if (_onStateChange) _onStateChange();
    [self processQueue];
}

- (void)sleepFor:(NSTimeInterval)delay state:(ScrobbleSubmitterState)state {
    NSUInteger token = ++_sleepToken;
    self.state = state;

    __weak __typeof__(self) weakSelf = self;
    _scheduler(delay, ^{ [weakSelf wakeWithToken:token]; });
}

- (void)wakeWithToken:(NSUInteger)token {
    if (token != _sleepToken) return;
    if (_state != ScrobbleSubmitterStateSleeping && _state != ScrobbleSubmitterStatePaused) return;
    self.state = ScrobbleSubmitterStateIdle;
    [self processQueue];
}

#pragma mark - Queue

- (BOOL)enqueue:(ScrobbleTrack *)track {
    if (!track.isValid) return NO;
    if (self.connection == ScrobbleConnectionNone) return NO;
    if ([_cache isDuplicateTrack:track]) return NO;
    track = [track copy];
    track.queuedTime = (int64_t)_clock();
    [_cache enqueueTrack:track];
    return YES;
}

- (void)queueTrack:(ScrobbleTrack *)track {
    if ([self enqueue:track]) [self processQueue];
}

- (void)queueTrackForShutdown:(ScrobbleTrack *)track {
    if ([self enqueue:track]) [_cache saveToDiskNow];
}

- (void)discardQueue {
    [_cache discardAll];
    _singlesLeft = 0;
}

- (void)stop {
    self.state = ScrobbleSubmitterStateStopped;
    [_cache saveToDiskNow];
}

#pragma mark - Submission

- (void)processQueue {
    if (self.connection != ScrobbleConnectionActive) return;
    if (_state != ScrobbleSubmitterStateIdle) return;
    if (_cache.pendingCount == 0) return;

    if (![_rateLimiter tryAcquire]) {
        [self sleepFor:_rateLimiter.waitTimeForNextToken state:ScrobbleSubmitterStateSleeping];
        return;
    }

    NSUInteger size = _singlesLeft > 0 ? 1 : MAX(_backend.maxBatch, (NSUInteger)1);
    NSArray<ScrobbleTrack *> *batch = [self withoutExpired:[_cache dequeueTracksWithCount:size]];
    if (batch.count == 0) {
        [self processQueue];  // Everything in it was too old
        return;
    }

    self.state = ScrobbleSubmitterStateProcessing;

    NSUInteger generation = _generation;
    __weak __typeof__(self) weakSelf = self;
    [_backend submitTracks:batch completion:^(ScrobbleSubmitResult *result) {
        [weakSelf handleResult:result batch:batch generation:generation];
    }];
}

/// Drop plays the service can no longer take
- (NSArray<ScrobbleTrack *> *)withoutExpired:(NSArray<ScrobbleTrack *> *)batch {
    if (_backend.maxTrackAge <= 0) return batch;

    NSTimeInterval oldest = _clock() - _backend.maxTrackAge;
    NSMutableArray *usable = [NSMutableArray array];
    NSMutableArray *expired = [NSMutableArray array];
    for (ScrobbleTrack *track in batch) {
        // From when it was queued, not from its start: it may have been paused
        BOOL tooOld = track.queuedTime < oldest;
        [(tooOld ? expired : usable) addObject:track];
    }
    if (expired.count > 0) {
        [_cache markTracksAsSubmitted:expired];
        if (_onDropped) _onDropped(expired.count, nil);
    }
    return usable;
}

- (void)handleResult:(ScrobbleSubmitResult *)result
               batch:(NSArray<ScrobbleTrack *> *)batch
          generation:(NSUInteger)generation {
    assert(NSThread.isMainThread);

    if (result.outcome == ScrobbleSubmitOutcomeDrop && batch.count > 1) {
        // Find the rejected play instead of discarding the others with it
        result = [ScrobbleSubmitResult outcome:ScrobbleSubmitOutcomeSplit error:result.error];
    }

    BOOL settled = result.outcome == ScrobbleSubmitOutcomeAccepted ||
                   result.outcome == ScrobbleSubmitOutcomeDrop;
    if (settled) {
        [_cache markTracksAsSubmitted:batch];
    } else if (batch.count == 1 && result.outcome == ScrobbleSubmitOutcomeRetry &&
               result.error && ![result.error.domain isEqual:NSURLErrorDomain]) {
        // The server answered, so the track itself may be the problem: let the others go first
        [_cache requeueTracksLast:batch];
    } else {
        [_cache requeueTracks:batch];
    }

    if (result.outcome == ScrobbleSubmitOutcomeAccepted) {
        _sessionCount += result.accepted;
        if (_onAccepted) _onAccepted(result.accepted, result.ignored);
    } else if (result.outcome == ScrobbleSubmitOutcomeDrop) {
        if (_onDropped) _onDropped(batch.count, result.error);
    }

    if (_state == ScrobbleSubmitterStateStopped) {
        [_cache saveToDiskNow];
        return;
    }
    if (generation != _generation) {
        [self processQueue];
        return;
    }

    if (settled) {
        if (_singlesLeft > 0) _singlesLeft--;
        _batchFailures = 0;
        _backoff = kScrobbleInitialBackoff;
    }
    _lastError = result.error;

    switch (result.outcome) {
        case ScrobbleSubmitOutcomeAccepted:
        case ScrobbleSubmitOutcomeDrop:
            self.state = ScrobbleSubmitterStateIdle;
            [self processQueue];
            return;

        case ScrobbleSubmitOutcomeSplit:
            if (batch.count > 1) {
                _singlesLeft = batch.count;
                self.state = ScrobbleSubmitterStateIdle;
                [self processQueue];
                return;
            }
            [[fallthrough]];  // Nothing to split; don't resend in a tight loop

        case ScrobbleSubmitOutcomeRetry:
            if (batch.count > 1 && result.error && ![result.error.domain isEqual:NSURLErrorDomain] &&
                ++_batchFailures >= kFailuresBeforeSplit) {
                _batchFailures = 0;
                _singlesLeft = batch.count;
            }
            [self sleepFor:MAX(_backoff, result.retryAfter) state:ScrobbleSubmitterStateSleeping];
            _backoff = ScrobbleNextBackoff(_backoff);
            return;

        case ScrobbleSubmitOutcomePause:
            [self sleepFor:kPausedRetryInterval state:ScrobbleSubmitterStatePaused];
            return;

        case ScrobbleSubmitOutcomeNeedsSignIn:
            [self credentialsRejected:result.error];
            return;
    }
}

- (void)credentialsRejected:(NSError *)error {
    self.connection = ScrobbleConnectionNeedsSignIn;
    _lastError = error;
    if (_onNeedsSignIn) _onNeedsSignIn();
}

#pragma mark - Now Playing

- (void)sendNowPlaying:(ScrobbleTrack *)track {
    if (!track.isValid) return;
    if (self.connection != ScrobbleConnectionActive) return;
    if (_state == ScrobbleSubmitterStatePaused || _state == ScrobbleSubmitterStateStopped) return;

    NSUInteger generation = _generation;
    __weak __typeof__(self) weakSelf = self;
    [_backend sendNowPlaying:track completion:^(ScrobbleSubmitResult *result) {
        __typeof__(self) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf->_generation) return;
        // Only rejected credentials matter: Now Playing is never retried
        if (result.outcome == ScrobbleSubmitOutcomeNeedsSignIn) {
            [strongSelf credentialsRejected:result.error];
        }
    }];
}

@end
