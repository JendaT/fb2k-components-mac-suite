//
//  RateLimiter.mm
//  foo_jl_biography_mac
//
//  core's token bucket behind a lock
//

#import "RateLimiter.h"
#include "common/Collections.h"

@implementation BiographyRateLimiter {
    std::optional<jl::TokenBucket> _bucket;
    BiographyClockSource _clock;
}

- (instancetype)initWithTokensPerSecond:(double)rate burstCapacity:(NSInteger)capacity {
    return [self initWithTokensPerSecond:rate burstCapacity:capacity clockSource:nil];
}

- (instancetype)initWithTokensPerSecond:(double)rate
                          burstCapacity:(NSInteger)capacity
                            clockSource:(BiographyClockSource)clock {
    self = [super init];
    if (self) {
        _clock = clock ?: ^double { return CFAbsoluteTimeGetCurrent(); };
        _bucket.emplace(rate, static_cast<double>(capacity), [self now]);
    }
    return self;
}

// The bucket only looks at differences, so it doesn't matter when the clock's zero was.
- (jl::WallTime)now {
    return jl::fromUnixSeconds(_clock());
}

- (BOOL)tryAcquire {
    @synchronized(self) {
        return _bucket->tryTake([self now]);
    }
}

- (NSTimeInterval)waitTimeForNextToken {
    @synchronized(self) {
        return std::chrono::duration<double>(_bucket->waitFor([self now])).count();
    }
}

- (double)availableTokens {
    @synchronized(self) {
        return _bucket->tokens([self now]);
    }
}

@end
