//
//  ScrobbleService.h
//  foo_scrobble_mac
//
//  State of the scrobbling service, for the views
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// As the core's SubmitterState
typedef NS_ENUM(NSInteger, ScrobbleServiceState) {
    ScrobbleServiceStateUnauthenticated,  // No session - cannot scrobble
    ScrobbleServiceStateIdle,             // Ready, no pending work
    ScrobbleServiceStateProcessing,       // Request in flight
    ScrobbleServiceStateSleeping,         // Rate limited - waiting to retry
    ScrobbleServiceStateSuspended,        // API key issue - paused
    ScrobbleServiceStateShuttingDown,     // Graceful shutdown in progress
    ScrobbleServiceStateShutDown          // Component unloaded
};

/// Notifications
extern NSNotificationName const ScrobbleServiceStateDidChangeNotification;
extern NSNotificationName const ScrobbleServiceDidScrobbleNotification;
extern NSNotificationName const ScrobbleServiceDidFailNotification;

@interface ScrobbleService : NSObject

/// Shared service instance
+ (instancetype)shared;

/// Current service state
@property (nonatomic, readonly) ScrobbleServiceState state;

/// Number of pending scrobbles
@property (nonatomic, readonly) NSUInteger pendingCount;

/// Number of scrobbles in flight
@property (nonatomic, readonly) NSUInteger inFlightCount;

/// Total scrobbles submitted this session
@property (nonatomic, readonly) NSUInteger sessionScrobbleCount;

@end

NS_ASSUME_NONNULL_END
