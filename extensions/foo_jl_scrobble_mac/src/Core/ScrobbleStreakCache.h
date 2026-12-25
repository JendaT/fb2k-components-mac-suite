//
//  ScrobbleStreakCache.h
//  foo_jl_scrobble_mac
//
//  The core's streak cache for all widgets, with Foundation types.
//  Thread safety: All access must occur on main thread.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface ScrobbleStreakCache : NSObject

// Streak data
@property (nonatomic, readonly) NSInteger streakDays;
@property (nonatomic) BOOL scrobbledToday;
@property (nonatomic, readonly) NSInteger lastCheckedDay;    // Days back from today that have been checked

// Discovery state
@property (nonatomic) BOOL discoveryInProgress;
@property (nonatomic, strong, nullable, readonly) NSUUID *discoveryToken;  // Read-only reference
@property (nonatomic, assign) CGFloat estimatedDailyRate;                  // Cached from sampling

/// Shared singleton instance
+ (instancetype)shared;

/// What discovery has found so far
- (void)updateStreakDays:(NSInteger)streakDays daysChecked:(NSInteger)daysChecked;

/// Discovery has ended. complete: a gap was found. The result holds for today.
- (void)finishWithStreakDays:(NSInteger)streakDays
              scrobbledToday:(BOOL)scrobbledToday
                    complete:(BOOL)complete
                calculatedAt:(NSDate * _Nullable)calculatedAt;

/// Check if cache is still fresh: not older than `duration` seconds, and the
/// same local midnight
- (BOOL)isValidForDuration:(NSTimeInterval)duration;

/// Check if streak may be longer (discovery incomplete and not in progress)
- (BOOL)needsMoreDiscovery;

/// Invalidate cache (clears all data)
- (void)invalidate;

/// Invalidate cache for a specific username (used on account switch)
- (void)invalidateForUsername:(NSString *)username;

/// Set discovery token (internal use - called when discovery starts)
- (void)setDiscoveryToken:(NSUUID * _Nullable)token;

@end

NS_ASSUME_NONNULL_END
