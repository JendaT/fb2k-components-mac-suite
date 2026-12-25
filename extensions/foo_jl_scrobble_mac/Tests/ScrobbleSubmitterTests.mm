//
//  ScrobbleSubmitterTests.mm
//  foo_jl_scrobble_mac
//
//  Unit tests for one service's queue: what happens to every play when the
//  server accepts, fails, rejects, or answers too late. Compiled standalone
//  (Foundation only); gating phase of Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#import "../src/Core/ScrobbleTrack.h"
#import "../src/Services/RateLimiter.h"
#import "../src/Services/ScrobbleCache.h"
#import "../src/Services/ScrobbleSubmitter.h"

#include <string>

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                             \
        if (!(cond)) {                                                          \
            g_failures++;                                                       \
            printf("FAIL [%s] %s\n", g_context.c_str(), what);                  \
        }                                                                       \
    } while (0)

/// Holds every request until the test answers it
@interface FakeBackend : NSObject <ScrobbleBackend>
@property (nonatomic) NSUInteger maxBatch;
@property (nonatomic) NSTimeInterval maxTrackAge;
@property (nonatomic) NSMutableArray<NSArray<NSString *> *> *sent;
@property (nonatomic) NSMutableArray<ScrobbleSubmitCompletion> *waiting;
@property (nonatomic, copy) ScrobbleSubmitCompletion nowPlaying;
@end

@implementation FakeBackend
- (instancetype)init {
    self = [super init];
    _maxBatch = 50;
    _sent = [NSMutableArray array];
    _waiting = [NSMutableArray array];
    return self;
}
- (void)submitTracks:(NSArray<ScrobbleTrack *> *)tracks completion:(ScrobbleSubmitCompletion)completion {
    [_sent addObject:[tracks valueForKey:@"title"]];
    [_waiting addObject:[completion copy]];
}
- (void)sendNowPlaying:(ScrobbleTrack *)track completion:(ScrobbleSubmitCompletion)completion {
    self.nowPlaying = completion;
}
- (void)answer:(ScrobbleSubmitResult *)result {
    ScrobbleSubmitCompletion completion = _waiting.firstObject;
    [_waiting removeObjectAtIndex:0];
    completion(result);
}
- (void)answerOutcome:(ScrobbleSubmitOutcome)outcome {
    [self answer:[ScrobbleSubmitResult outcome:outcome error:nil]];
}
- (void)accept {
    [self answer:[ScrobbleSubmitResult acceptedCount:(NSInteger)_sent.lastObject.count ignored:0]];
}
@end

@interface Rig : NSObject
@property FakeBackend *backend;
@property ScrobbleSubmitter *submitter;
@property NSURL *file;
@property NSMutableArray<NSNumber *> *delays;
@property NSMutableArray<dispatch_block_t> *timers;
@property NSUInteger dropped;
@property NSTimeInterval now;
@property NSUInteger signInRequests;
@end

@implementation Rig
- (instancetype)init {
    self = [super init];
    NSString *name = [NSString stringWithFormat:@"scrobble-test-%@.plist", NSUUID.UUID.UUIDString];
    _file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
    _now = [[NSDate date] timeIntervalSince1970];
    _delays = [NSMutableArray array];
    _timers = [NSMutableArray array];
    _backend = [[FakeBackend alloc] init];
    RateLimiter *limiter = [[RateLimiter alloc] initWithTokensPerSecond:5 burstCapacity:100];
    _submitter = [[ScrobbleSubmitter alloc] initWithBackend:_backend
                                                      cache:[[ScrobbleCache alloc] initWithFileURL:_file]
                                                rateLimiter:limiter];
    __weak Rig *weakSelf = self;
    _submitter.scheduler = ^(NSTimeInterval delay, dispatch_block_t block) {
        [weakSelf.delays addObject:@(delay)];
        [weakSelf.timers addObject:[block copy]];
    };
    _submitter.clock = ^{ return weakSelf.now; };
    _submitter.onDropped = ^(NSUInteger count, NSError *error) { weakSelf.dropped += count; };
    _submitter.onNeedsSignIn = ^{ weakSelf.signInRequests++; };
    return self;
}
- (void)dealloc { [[NSFileManager defaultManager] removeItemAtURL:_file error:nil]; }
- (void)wake { dispatch_block_t t = _timers.lastObject; [_timers removeLastObject]; t(); }
- (NSUInteger)pending { return _submitter.cache.pendingCount; }
- (NSUInteger)inFlight { return _submitter.cache.inFlightCount; }
- (NSUInteger)savedCount {
    ScrobbleCache *fresh = [[ScrobbleCache alloc] initWithFileURL:_file];
    [fresh loadFromDisk];
    return fresh.pendingCount;
}
@end

static int64_t g_now;

static ScrobbleTrack *play(NSString *title, int64_t secondsAgo) {
    ScrobbleTrack *t = [[ScrobbleTrack alloc] initWithArtist:@"Artist" title:title duration:180];
    t.timestamp = g_now - secondsAgo;
    return t;
}

/// Three plays queued while signed out, then connected: one batch of three
static Rig *rigWithBatch(void) {
    Rig *r = [[Rig alloc] init];
    r.submitter.connection = ScrobbleConnectionNeedsSignIn;
    [r.submitter queueTrack:play(@"1", 900)];
    [r.submitter queueTrack:play(@"2", 600)];
    [r.submitter queueTrack:play(@"3", 300)];
    r.submitter.connection = ScrobbleConnectionActive;
    return r;
}

int main(void) {
    @autoreleasepool {
    g_now = (int64_t)[[NSDate date] timeIntervalSince1970];

    {
        g_context = "connection";
        Rig *r = [[Rig alloc] init];
        [r.submitter queueTrack:play(@"1", 300)];
        CHECK(r.pending == 0, "not connected: nothing queued");
        r.submitter.connection = ScrobbleConnectionNeedsSignIn;
        [r.submitter queueTrack:play(@"1", 300)];
        CHECK(r.pending == 1 && r.backend.sent.count == 0, "needs sign-in: queued, not sent");
        [r.submitter queueTrack:play(@"1", 300)];
        CHECK(r.pending == 1, "same play queued once");
        r.submitter.connection = ScrobbleConnectionActive;
        CHECK(r.backend.sent.count == 1 && r.inFlight == 1, "connecting sends the queue");
        [r.backend accept];
        CHECK(r.pending == 0 && r.inFlight == 0, "accepted: queue empty");
        CHECK(r.submitter.sessionCount == 1, "session count");
        [r.submitter queueTrack:play(@"1", 300)];
        CHECK(r.backend.sent.count == 1, "already accepted play is not sent again");
    }
    {
        g_context = "retry";
        Rig *r = rigWithBatch();
        [r.backend answerOutcome:ScrobbleSubmitOutcomeRetry];
        CHECK(r.pending == 3 && r.inFlight == 0, "all kept");
        CHECK(r.submitter.state == ScrobbleSubmitterStateSleeping, "sleeping");
        CHECK(r.delays.lastObject.doubleValue == 5, "first delay 5 s");
        [r.submitter queueTrack:play(@"4", 100)];
        CHECK(r.backend.sent.count == 1, "new play waits for the retry too");
        [r wake];
        CHECK(r.backend.sent.lastObject.count == 4, "resent with the new play");
        CHECK([r.backend.sent.lastObject.firstObject isEqual:@"1"], "in order");
        ScrobbleSubmitResult *slow = [ScrobbleSubmitResult outcome:ScrobbleSubmitOutcomeRetry error:nil];
        slow.retryAfter = 77;
        [r.backend answer:slow];
        CHECK(r.delays.lastObject.doubleValue == 77, "server's delay wins when longer");
        [r wake];
        [r.backend accept];
        CHECK(r.pending == 0 && r.dropped == 0, "nothing lost");
    }
    {
        g_context = "rejected batch";
        Rig *r = rigWithBatch();
        [r.backend answerOutcome:ScrobbleSubmitOutcomeDrop];
        CHECK(r.dropped == 0 && r.backend.sent.lastObject.count == 1, "sent one by one, nothing dropped yet");
        [r.backend answerOutcome:ScrobbleSubmitOutcomeDrop];
        [r.backend accept];
        [r.backend accept];
        CHECK(r.dropped == 1 && r.pending == 0 && r.submitter.sessionCount == 2, "only the rejected play is lost");
    }
    {
        g_context = "saving";
        Rig *r = [[Rig alloc] init];
        r.submitter.connection = ScrobbleConnectionNeedsSignIn;
        for (int i = 0; i < 5; i++) {  // A change every 0.5 s must not hold off the 2 s save
            [r.submitter queueTrack:play([@(i) stringValue], 900 - i)];
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
        }
        CHECK(r.savedCount >= 4, "saved while the queue keeps changing");
    }
    {
        g_context = "split";
        Rig *r = rigWithBatch();
        [r.backend answerOutcome:ScrobbleSubmitOutcomeSplit];
        CHECK(r.backend.sent.lastObject.count == 1, "one at a time");
        [r.backend accept];
        [r.backend answerOutcome:ScrobbleSubmitOutcomeDrop];
        [r.backend answerOutcome:ScrobbleSubmitOutcomeRetry];
        [r wake];
        CHECK([r.backend.sent.lastObject isEqual:@[@"3"]], "third still sent alone after a retry");
        [r.backend accept];
        CHECK(r.dropped == 1 && r.pending == 0 && r.inFlight == 0, "only the bad play dropped");
        CHECK(r.submitter.sessionCount == 2, "two accepted");
        CHECK(r.backend.sent.count == 5, "no play sent more than needed");
    }
    {
        g_context = "split-single";
        Rig *r = [[Rig alloc] init];
        r.submitter.connection = ScrobbleConnectionActive;
        [r.submitter queueTrack:play(@"1", 300)];
        [r.backend answerOutcome:ScrobbleSubmitOutcomeSplit];
        CHECK(r.submitter.state == ScrobbleSubmitterStateSleeping && r.pending == 1,
              "a single play can't be split: waits instead of looping");
    }
    {
        g_context = "credentials";
        Rig *r = rigWithBatch();
        [r.backend answerOutcome:ScrobbleSubmitOutcomeNeedsSignIn];
        CHECK(r.submitter.connection == ScrobbleConnectionNeedsSignIn, "needs sign-in");
        CHECK(r.signInRequests == 1 && r.pending == 3, "asked once, all kept");
        [r.submitter queueTrack:play(@"4", 100)];
        CHECK(r.pending == 4, "still queueing");
        r.submitter.connection = ScrobbleConnectionActive;
        CHECK(r.backend.sent.lastObject.count == 4, "sent after sign-in");
        [r.submitter sendNowPlaying:play(@"5", 0)];
        r.backend.nowPlaying([ScrobbleSubmitResult outcome:ScrobbleSubmitOutcomeNeedsSignIn error:nil]);
        CHECK(r.submitter.connection == ScrobbleConnectionNeedsSignIn, "Now Playing reports it too");
    }
    {
        g_context = "pause";
        Rig *r = rigWithBatch();
        [r.backend answerOutcome:ScrobbleSubmitOutcomePause];
        CHECK(r.submitter.state == ScrobbleSubmitterStatePaused && r.pending == 3, "paused, all kept");
        CHECK(r.delays.lastObject.doubleValue == 1800, "tried again after 30 min");
        [r wake];
        CHECK(r.backend.sent.count == 2, "resent");
    }
    {
        g_context = "late-replies";
        Rig *r = rigWithBatch();
        r.submitter.connection = ScrobbleConnectionNone;
        [r.backend answerOutcome:ScrobbleSubmitOutcomeRetry];
        CHECK(r.pending == 3, "failed after disconnect: kept");
        CHECK(r.delays.count == 0, "no retry while disconnected");

        r = rigWithBatch();
        r.submitter.connection = ScrobbleConnectionNone;
        [r.submitter discardQueue];
        [r.backend answerOutcome:ScrobbleSubmitOutcomeRetry];
        CHECK(r.pending == 0, "discarded plays don't come back");

        r = rigWithBatch();
        r.submitter.connection = ScrobbleConnectionNone;
        r.submitter.connection = ScrobbleConnectionActive;
        CHECK(r.backend.sent.count == 1, "batch in flight isn't sent twice on reconnect");
        [r.submitter queueTrack:play(@"4", 100)];
        [r.backend answerOutcome:ScrobbleSubmitOutcomeRetry];
        CHECK(r.submitter.state == ScrobbleSubmitterStateProcessing, "old reply leaves the new request alone");
        [r.backend accept];
        CHECK(r.backend.sent.lastObject.count == 3, "old batch resent on the new connection");

        r = rigWithBatch();
        [r.backend answerOutcome:ScrobbleSubmitOutcomeRetry];
        dispatch_block_t oldTimer = r.timers.lastObject;
        r.submitter.connection = ScrobbleConnectionNone;
        r.submitter.connection = ScrobbleConnectionActive;
        oldTimer();
        CHECK(r.backend.sent.count == 2, "old retry timer doesn't start a second request");
    }
    {
        g_context = "quit";
        Rig *r = rigWithBatch();
        [r.submitter queueTrack:play(@"4", 100)];
        [r.submitter stop];
        CHECK(r.savedCount == 4, "batch being sent is saved");
        [r.backend accept];
        CHECK(r.savedCount == 1, "reply that still arrives is respected");
        CHECK(r.backend.sent.count == 1, "nothing sent after stop");

        r = [[Rig alloc] init];
        r.submitter.connection = ScrobbleConnectionActive;
        [r.submitter queueTrackForShutdown:play(@"1", 300)];
        CHECK(r.savedCount == 1 && r.backend.sent.count == 0, "shutdown play saved, not sent");
    }
    {
        g_context = "expiry";
        Rig *r = [[Rig alloc] init];
        r.backend.maxTrackAge = 600;
        r.backend.maxBatch = 1;
        r.submitter.connection = ScrobbleConnectionNeedsSignIn;
        [r.submitter queueTrack:play(@"old", 300)];
        r.now += 700;
        [r.submitter queueTrack:play(@"paused for long", 5000)];
        r.submitter.connection = ScrobbleConnectionActive;
        CHECK(r.backend.sent.count == 1 && [r.backend.sent[0] isEqual:@[@"paused for long"]], "only time in the queue counts");
        CHECK(r.dropped == 1, "and reported");
    }
    {
        g_context = "server-chokes";
        NSError *answered = [NSError errorWithDomain:@"ScrobbleHTTP" code:500 userInfo:nil];
        Rig *r = [[Rig alloc] init];
        r.submitter.connection = ScrobbleConnectionNeedsSignIn;
        for (NSString *t in @[@"bad", @"2", @"3"]) [r.submitter queueTrack:play(t, 900 - 60 * t.intValue)];
        r.submitter.connection = ScrobbleConnectionActive;
        for (int i = 0; i < 5; i++) {
            CHECK([r.backend.sent.lastObject count] == 3, "whole batch at first");
            [r.backend answer:[ScrobbleSubmitResult outcome:ScrobbleSubmitOutcomeRetry error:answered]];
            [r wake];
        }
        CHECK([r.backend.sent.lastObject isEqual:@[@"bad"]], "then one by one");
        [r.backend answer:[ScrobbleSubmitResult outcome:ScrobbleSubmitOutcomeRetry error:answered]];
        [r wake];
        CHECK([r.backend.sent.lastObject isEqual:@[@"2"]], "the failing one goes last");
        [r.backend accept];
        [r.backend accept];
        CHECK([r.backend.sent.lastObject isEqual:@[@"bad"]] && r.pending == 0, "others are through, it is still tried");
    }
    {
        g_context = "offline-keeps-order";
        Rig *r = [[Rig alloc] init];
        r.backend.maxBatch = 1;
        r.submitter.connection = ScrobbleConnectionActive;
        [r.submitter queueTrack:play(@"1", 900)];
        [r.submitter queueTrack:play(@"2", 600)];
        [r.backend answer:[ScrobbleSubmitResult outcome:ScrobbleSubmitOutcomeRetry
            error:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil]]];
        [r wake];
        CHECK([r.backend.sent.lastObject isEqual:@[@"1"]], "no reply is not the track's fault");
    }
    {
        g_context = "separate-services";
        Rig *a = [[Rig alloc] init], *b = [[Rig alloc] init];
        a.submitter.connection = b.submitter.connection = ScrobbleConnectionActive;
        ScrobbleTrack *t = play(@"1", 300);
        [a.submitter queueTrack:t];
        [b.submitter queueTrack:t];
        [a.backend answerOutcome:ScrobbleSubmitOutcomeRetry];
        [b.backend accept];
        CHECK(a.pending == 1 && b.pending == 0, "one failing doesn't affect the other");
    }

    }  // autoreleasepool

    printf("ScrobbleSubmitterTests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
