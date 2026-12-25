//
//  ScrobbleService.mm
//  foo_jl_scrobble_mac
//
//  State of the scrobbling service, for the views
//

#import "ScrobbleService.h"

#include "scrobble/Scrobbler.h"

using jl::scrobble::scrobbler, jl::scrobble::SubmitterState;

static_assert((NSInteger)SubmitterState::Unauthenticated == ScrobbleServiceStateUnauthenticated &&
              (NSInteger)SubmitterState::Idle == ScrobbleServiceStateIdle &&
              (NSInteger)SubmitterState::Processing == ScrobbleServiceStateProcessing &&
              (NSInteger)SubmitterState::Sleeping == ScrobbleServiceStateSleeping &&
              (NSInteger)SubmitterState::Suspended == ScrobbleServiceStateSuspended &&
              (NSInteger)SubmitterState::ShuttingDown == ScrobbleServiceStateShuttingDown &&
              (NSInteger)SubmitterState::ShutDown == ScrobbleServiceStateShutDown);

@implementation ScrobbleService

+ (instancetype)shared {
    static ScrobbleService* instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[ScrobbleService alloc] init];
    });
    return instance;
}

- (ScrobbleServiceState)state {
    return (ScrobbleServiceState)scrobbler().submitter.state();
}

- (NSUInteger)pendingCount {
    return scrobbler().queue.pendingCount();
}

- (NSUInteger)inFlightCount {
    return scrobbler().queue.inFlightCount();
}

- (NSUInteger)sessionScrobbleCount {
    return (NSUInteger)scrobbler().submitter.sessionCount();
}

@end
