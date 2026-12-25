//
//  ScrobbleStreakCache.mm
//  foo_jl_scrobble_mac
//
//  The core's streak cache for all widgets, with Foundation types.
//

#import "ScrobbleStreakCache.h"
#import "CoreBridge.h"
#import "LocalMidnight.h"

#include "scrobble/StreakCache.h"

@interface ScrobbleStreakCache ()
@property (nonatomic, strong, nullable, readwrite) NSUUID *discoveryToken;
@property (nonatomic, copy, nullable) NSString *currentUsername;
@end

@implementation ScrobbleStreakCache {
    jl::scrobble::StreakCache _cache;
}

#pragma mark - Singleton

+ (instancetype)shared {
    static ScrobbleStreakCache *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[ScrobbleStreakCache alloc] init];
    });
    return instance;
}

#pragma mark - Private

- (void)resetToDefaults {
    _cache = {};
    _discoveryToken = nil;
    _estimatedDailyRate = 0.0;
}

- (NSDate *)currentMidnight {
    return ScrobbleLocalMidnight([NSDate date], [NSCalendar currentCalendar]);
}

#pragma mark - Streak Data

- (NSInteger)streakDays { return _cache.streakDays; }
- (NSInteger)lastCheckedDay { return _cache.lastCheckedDay; }
- (BOOL)scrobbledToday { return _cache.scrobbledToday; }
- (void)setScrobbledToday:(BOOL)scrobbledToday { _cache.scrobbledToday = scrobbledToday; }
- (BOOL)discoveryInProgress { return _cache.discoveryInProgress; }
- (void)setDiscoveryInProgress:(BOOL)inProgress { _cache.discoveryInProgress = inProgress; }

- (void)updateStreakDays:(NSInteger)streakDays daysChecked:(NSInteger)daysChecked {
    _cache.streakDays = streakDays;
    _cache.lastCheckedDay = daysChecked;
}

- (void)finishWithStreakDays:(NSInteger)streakDays
              scrobbledToday:(BOOL)scrobbledToday
                    complete:(BOOL)complete
                calculatedAt:(NSDate *)calculatedAt {
    _cache.streakDays = streakDays;
    _cache.scrobbledToday = scrobbledToday;
    _cache.isDiscoveryComplete = complete;
    _cache.calculatedAt = ScrobbleWallTime(calculatedAt);
    _cache.timezoneName = jl::str([NSTimeZone localTimeZone].name);
    _cache.todayMidnight = ScrobbleWallTime([self currentMidnight]);
}

#pragma mark - Cache Validity

- (BOOL)isValidForDuration:(NSTimeInterval)duration {
    // As in the releases, the name of the time zone is never found changed: a
    // new zone ends the cache only when its midnight is a different one.
    return _cache.isValid(std::chrono::duration<double>(duration),
                          *ScrobbleWallTime([NSDate date]),
                          *ScrobbleWallTime([self currentMidnight]),
                          _cache.timezoneName.value_or(""));
}

- (BOOL)needsMoreDiscovery {
    return _cache.needsMoreDiscovery();
}

#pragma mark - Invalidation

- (void)invalidate {
    [self resetToDefaults];
}

- (void)invalidateForUsername:(NSString *)username {
    // If switching to a different user, clear everything
    if (![_currentUsername isEqualToString:username]) {
        [self resetToDefaults];
        _currentUsername = [username copy];
    }
}

#pragma mark - Discovery Token

- (void)setDiscoveryToken:(NSUUID *)token {
    _discoveryToken = token;
}

@end
