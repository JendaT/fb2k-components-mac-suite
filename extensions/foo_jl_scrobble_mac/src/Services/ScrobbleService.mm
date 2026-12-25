//
//  ScrobbleService.mm
//  foo_scrobble_mac
//
//  Hands every play to all connected scrobbling services
//

#include "../fb2k_sdk.h"
#import "ScrobbleService.h"
#import "ScrobbleAccount.h"
#import "ScrobbleCache.h"
#import "../Core/ScrobbleConfig.h"
#import "../Core/ScrobbleNotifications.h"
#import "../Core/ScrobbleTrack.h"

@implementation ScrobbleService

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
        _accounts = [ScrobbleAccount createAll];
    }
    return self;
}

- (ScrobbleAccount*)lastFmAccount {
    return _accounts.firstObject;
}

- (NSUInteger)pendingCount {
    return self.lastFmAccount.submitter.cache.pendingCount;
}

- (NSUInteger)inFlightCount {
    return self.lastFmAccount.submitter.cache.inFlightCount;
}

#pragma mark - Lifecycle

- (void)start {
    for (ScrobbleAccount* account in _accounts) {
        [account start];
    }
}

- (void)stop {
    for (ScrobbleAccount* account in _accounts) {
        [account.submitter stop];
    }
}

#pragma mark - Scrobbling

- (void)queueTrack:(ScrobbleTrack*)track {
    if (!scrobble_config::isScrobblingEnabled()) return;
    for (ScrobbleAccount* account in _accounts) {
        [account.submitter queueTrack:[track copy]];
    }
}

- (void)queueTrackForShutdown:(ScrobbleTrack*)track {
    if (!scrobble_config::isScrobblingEnabled()) return;
    for (ScrobbleAccount* account in _accounts) {
        [account.submitter queueTrackForShutdown:[track copy]];
    }
}

#pragma mark - Now Playing

- (void)sendNowPlaying:(ScrobbleTrack*)track {
    if (!track.isValid) {
        console::info("[Scrobble] Now Playing: invalid track");
        return;
    }
    if (!scrobble_config::isNowPlayingEnabled()) {
        console::info("[Scrobble] Now Playing: disabled in settings");
        return;
    }

    // The widget shows it right away, before the server answers
    if (self.lastFmAccount.isConnected) {
        [[NSNotificationCenter defaultCenter]
            postNotificationName:ScrobbleServiceNowPlayingDidChangeNotification
                          object:self
                        userInfo:@{@"track": track}];
    }

    for (ScrobbleAccount* account in _accounts) {
        [account.submitter sendNowPlaying:track];
    }
}

- (void)clearNowPlaying {
    [[NSNotificationCenter defaultCenter]
        postNotificationName:ScrobbleServiceNowPlayingDidChangeNotification
                      object:self
                    userInfo:nil];
}

@end
