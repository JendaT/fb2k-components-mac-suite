//
//  ScrobbleService.mm
//  foo_scrobble_mac
//
//  Main scrobbling service implementation
//

#include "../fb2k_sdk.h"
#import "ScrobbleService.h"
#import "ScrobbleCache.h"
#import "../Core/ScrobbleTrack.h"
#import "../Core/ScrobbleConfig.h"
#import "../Core/ScrobbleNotifications.h"
#import "../LastFm/LastFmClient.h"
#import "../LastFm/LastFmAuth.h"
#import "../LastFm/LastFmNSError.h"

#include "common/Collections.h"
#include "scrobble/LastFmConstants.h"
#include "scrobble/ScrobblePolicy.h"
#include "Services.h"

using namespace jl::scrobble;

@interface ScrobbleService ()
@property (nonatomic, readwrite) ScrobbleServiceState state;
@property (nonatomic, readwrite) NSUInteger sessionScrobbleCount;
@property (nonatomic, strong, nullable) NSTimer* retryTimer;
@property (nonatomic) NSTimeInterval currentBackoff;
@property (nonatomic) NSInteger consecutiveFailures;
@end

@implementation ScrobbleService {
    std::shared_ptr<jl::Clock> _clock;
    std::optional<jl::TokenBucket> _rateLimiter;  // main thread, as processQueue
}

#pragma mark - Singleton

+ (instancetype)shared {
    static ScrobbleService* instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[ScrobbleService alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _state = ScrobbleServiceStateUnauthenticated;
        _clock = jl::makeClock();
        _rateLimiter.emplace(LastFm::kTokensPerSecond, LastFm::kBurstCapacity, _clock->wall());
        _currentBackoff = kScrobbleInitialBackoff;
        _consecutiveFailures = 0;

        // Observe auth state changes
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(authStateDidChange:)
                                                     name:LastFmAuthStateDidChangeNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - State Management

- (void)setState:(ScrobbleServiceState)state {
    if (_state != state) {
        _state = state;
        [[NSNotificationCenter defaultCenter] postNotificationName:ScrobbleServiceStateDidChangeNotification
                                                            object:self];
    }
}

- (void)authStateDidChange:(NSNotification*)notification {
    if ([[LastFmAuth shared] isAuthenticated]) {
        if (_state == ScrobbleServiceStateUnauthenticated) {
            self.state = ScrobbleServiceStateIdle;
            [self processQueue];
        }
    } else {
        self.state = ScrobbleServiceStateUnauthenticated;
    }
}

#pragma mark - Lifecycle

- (void)start {
    // Load cached scrobbles
    [[ScrobbleCache shared] loadFromDisk];

    // Load stored session
    [[LastFmAuth shared] loadStoredSession];

    if ([[LastFmAuth shared] isAuthenticated]) {
        self.state = ScrobbleServiceStateIdle;

        // Validate session
        [[LastFmAuth shared] validateSessionWithCompletion:^(BOOL valid) {
            if (valid) {
                [self processQueue];
            }
        }];
    } else {
        self.state = ScrobbleServiceStateUnauthenticated;
    }
}

- (void)stop {
    self.state = ScrobbleServiceStateShuttingDown;

    [_retryTimer invalidate];
    _retryTimer = nil;

    // Save pending scrobbles before returning: an asynchronous save would
    // not finish before the process exits
    [[ScrobbleCache shared] saveToDiskNow];

    self.state = ScrobbleServiceStateShutDown;
}

#pragma mark - Properties

- (NSUInteger)pendingCount {
    return [[ScrobbleCache shared] pendingCount];
}

- (NSUInteger)inFlightCount {
    return [[ScrobbleCache shared] inFlightCount];
}

#pragma mark - Scrobbling

- (void)queueTrack:(ScrobbleTrack*)track {
    if (!track || !track.isValid) return;

    // Check if scrobbling is enabled
    if (!scrobble_config::isScrobblingEnabled()) {
        return;
    }

    // Check for duplicates
    if ([[ScrobbleCache shared] isDuplicateTrack:track]) {
        return;
    }

    [[ScrobbleCache shared] enqueueTrack:track];
    [self processQueue];
}

- (void)queueTrackForShutdown:(ScrobbleTrack*)track {
    if (!track || !track.isValid) return;
    if (!scrobble_config::isScrobblingEnabled()) return;

    ScrobbleCache* cache = [ScrobbleCache shared];
    if ([cache isDuplicateTrack:track]) return;

    [cache enqueueTrack:track];
    [cache saveToDiskNow];
}

- (void)processQueue {
    // Check if we can process
    if (_state == ScrobbleServiceStateUnauthenticated ||
        _state == ScrobbleServiceStateSuspended ||
        _state == ScrobbleServiceStateShuttingDown ||
        _state == ScrobbleServiceStateShutDown) {
        return;
    }

    if (_state == ScrobbleServiceStateProcessing) {
        return;  // Already processing
    }

    if (_state == ScrobbleServiceStateSleeping) {
        return;  // Waiting for retry timer
    }

    // Check rate limit
    const jl::WallTime now = _clock->wall();
    if (!_rateLimiter->tryTake(now)) {
        [self scheduleRetry:std::chrono::duration<NSTimeInterval>(_rateLimiter->waitFor(now)).count()];
        return;
    }

    // Get batch of tracks
    NSArray<ScrobbleTrack*>* batch = [[ScrobbleCache shared] dequeueTracksWithCount:LastFm::kMaxScrobblesPerBatch];
    if (batch.count == 0) {
        self.state = ScrobbleServiceStateIdle;
        return;
    }

    self.state = ScrobbleServiceStateProcessing;

    // Submit batch
    [[LastFmClient shared] scrobbleTracks:batch completion:^(NSInteger accepted, NSInteger ignored, NSError* error) {
        [self handleScrobbleResult:batch accepted:accepted ignored:ignored error:error];
    }];
}

- (void)handleScrobbleResult:(NSArray<ScrobbleTrack*>*)tracks
                    accepted:(NSInteger)accepted
                     ignored:(NSInteger)ignored
                       error:(NSError*)error {
    if (error) {
        [self handleScrobbleError:error tracks:tracks];
        return;
    }

    // Success
    _consecutiveFailures = 0;
    _currentBackoff = kScrobbleInitialBackoff;
    _sessionScrobbleCount += accepted;

    // Mark as submitted
    [[ScrobbleCache shared] markTracksAsSubmitted:tracks];

    [[NSNotificationCenter defaultCenter] postNotificationName:ScrobbleServiceDidScrobbleNotification
                                                        object:self
                                                      userInfo:@{
                                                          @"accepted": @(accepted),
                                                          @"ignored": @(ignored)
                                                      }];

    // Post streak notification for optimistic UI update
    [[NSNotificationCenter defaultCenter] postNotificationName:ScrobbleDidSubmitNotification
                                                        object:self];

    // Process more if available
    self.state = ScrobbleServiceStateIdle;
    [self processQueue];
}

- (void)handleScrobbleError:(NSError*)error tracks:(NSArray<ScrobbleTrack*>*)tracks {
    LastFmErrorCode code = (LastFmErrorCode)error.code;

    switch (ScrobbleActionForErrorCode(code)) {
        case ScrobbleErrorActionReauth:
            [[LastFmAuth shared] signOut];
            self.state = ScrobbleServiceStateUnauthenticated;
            [[ScrobbleCache shared] requeueTracks:tracks];
            return;

        case ScrobbleErrorActionSuspend:
            self.state = ScrobbleServiceStateSuspended;
            [[ScrobbleCache shared] requeueTracks:tracks];
            return;

        case ScrobbleErrorActionRetry:
            _consecutiveFailures++;
            [[ScrobbleCache shared] requeueTracks:tracks];

            [self scheduleRetry:_currentBackoff];
            _currentBackoff = ScrobbleNextBackoff(_currentBackoff);
            return;

        case ScrobbleErrorActionDrop:
            [[ScrobbleCache shared] markTracksAsSubmitted:tracks];

            [[NSNotificationCenter defaultCenter] postNotificationName:ScrobbleServiceDidFailNotification
                                                                object:self
                                                              userInfo:@{
                                                                  @"error": error,
                                                                  @"droppedCount": @(tracks.count)
                                                              }];

            self.state = ScrobbleServiceStateIdle;
            [self processQueue];
            return;
    }
}

- (void)scheduleRetry:(NSTimeInterval)delay {
    self.state = ScrobbleServiceStateSleeping;

    __weak typeof(self) weakSelf = self;
    _retryTimer = [NSTimer scheduledTimerWithTimeInterval:delay
                                                  repeats:NO
                                                    block:^(NSTimer* timer) {
        weakSelf.state = ScrobbleServiceStateIdle;
        [weakSelf processQueue];
    }];
}

#pragma mark - Now Playing

- (void)sendNowPlaying:(ScrobbleTrack*)track {
    if (!track || !track.isValid) {
        console::info("[Scrobble] Now Playing: invalid track");
        return;
    }

    // Check if now playing is enabled
    if (!scrobble_config::isNowPlayingEnabled()) {
        console::info("[Scrobble] Now Playing: disabled in settings");
        return;
    }

    // Check authentication
    if (![[LastFmAuth shared] isAuthenticated]) {
        console::info("[Scrobble] Now Playing: not authenticated");
        return;
    }

    // Post notification immediately for local UI update (before async API call)
    [[NSNotificationCenter defaultCenter]
        postNotificationName:ScrobbleServiceNowPlayingDidChangeNotification
                      object:self
                    userInfo:@{@"track": track}];

    FB2K_console_formatter() << "[Scrobble] Sending Now Playing to API: "
        << track.artist.UTF8String << " - " << track.title.UTF8String;

    [[LastFmClient shared] sendNowPlaying:track completion:^(BOOL success, NSError* error) {
        if (success) {
            console::info("[Scrobble] Now Playing: success");
        } else if (error) {
            FB2K_console_formatter() << "[Scrobble] Now Playing error: "
                << error.localizedDescription.UTF8String;
            // Check for auth errors
            if (LastFmErrorRequiresReauth((LastFmErrorCode)error.code)) {
                [[LastFmAuth shared] signOut];
            }
        }
    }];
}

- (void)clearNowPlaying {
    [[NSNotificationCenter defaultCenter]
        postNotificationName:ScrobbleServiceNowPlayingDidChangeNotification
                      object:self
                    userInfo:nil];
}

@end
