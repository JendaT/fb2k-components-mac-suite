//
//  BCPublicLinkStore.mm
//

#import "BCPublicLinkStore.h"

@interface BCLinkFlight : NSObject
@property BOOL done;
@property BOOL leaderCancelled;
@property BCResult result;
@end
@implementation BCLinkFlight
@end

@implementation BCPublicLinkStore {
    NSTimeInterval _lifetime;
    NSTimeInterval (^_clock)(void);
    NSCondition *_cond;                                        // guards everything below
    NSMutableDictionary<NSString *, NSArray *> *_links;        // song id -> @[ link, taken-at ]
    NSMutableDictionary<NSString *, BCLinkFlight *> *_flights; // group -> the fetch in flight
}

- (instancetype)initWithLifetime:(NSTimeInterval)lifetime clock:(NSTimeInterval (^)(void))clock {
    if ((self = [super init])) {
        _lifetime = lifetime;
        _clock = [clock copy];
        _cond = [[NSCondition alloc] init];
        _links = [NSMutableDictionary dictionary];
        _flights = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)rememberLinks:(NSDictionary<NSString *, NSString *> *)links {
    if (links.count == 0) return;
    const NSTimeInterval now = _clock();
    [_cond lock];
    for (NSString *song in links) {
        NSString *link = links[song];
        if (link.length) _links[song] = @[ link, @(now) ];
    }
    [_cond unlock];
}

// Lock held.
- (NSString *)heldLocked:(NSString *)songId {
    NSArray *e = _links[songId];
    if (!e) return nil;
    if (_clock() - [e[1] doubleValue] >= _lifetime) { [_links removeObjectForKey:songId]; return nil; }
    return e[0];
}

- (NSString *)heldLinkForSong:(NSString *)songId {
    [_cond lock]; NSString *l = [self heldLocked:songId]; [_cond unlock];
    return l;
}

- (void)dropLinkForSong:(NSString *)songId {
    [_cond lock]; [_links removeObjectForKey:songId]; [_cond unlock];
}

- (BCResult)linkForSong:(NSString *)songId group:(NSString *)group fetch:(BCLinkFetch)fetch
            isCancelled:(BOOL (^)(void))cancelled link:(NSString **)link wasHeld:(BOOL *)wasHeld {
    *link = nil;
    *wasHeld = NO;
    for (int attempt = 0; attempt < 4; attempt++) {
        if (cancelled && cancelled()) return BCResultServerError;
        [_cond lock];
        NSString *held = [self heldLocked:songId];
        if (held) { [_cond unlock]; *link = held; *wasHeld = YES; return BCResultOK; }
        BCLinkFlight *flight = _flights[group];
        if (!flight) {
            // Leader: the one call.
            flight = [[BCLinkFlight alloc] init];
            _flights[group] = flight;
            [_cond unlock];
            NSDictionary<NSString *, NSString *> *got = nil;
            BCResult r = fetch(&got);
            const BOOL wasCancelled = cancelled && cancelled();
            if (r == BCResultOK) [self rememberLinks:got];
            [_cond lock];
            flight.result = r;
            flight.leaderCancelled = wasCancelled && r != BCResultOK;
            flight.done = YES;
            [_flights removeObjectForKey:group];
            NSString *mine = r == BCResultOK ? [self heldLocked:songId] : nil;
            [_cond broadcast];
            [_cond unlock];
            if (r != BCResultOK) return r;
            if (!mine) return BCResultUnsupported;
            *link = mine;
            return BCResultOK;
        }
        // Follower: wait for the leader's answer.
        while (!flight.done) {
            if (cancelled && cancelled()) { [_cond unlock]; return BCResultServerError; }
            [_cond waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        }
        const BCResult r = flight.result;
        // A refused leader may have been a preload: a waiting player asks for itself. While the gate is closed
        // that sends nothing, so no extra request reaches Bandcamp.
        const BOOL takeOver = flight.leaderCancelled || r == BCResultRateLimited;
        NSString *mine = r == BCResultOK ? [self heldLocked:songId] : nil;
        [_cond unlock];
        if (takeOver) continue;
        if (r != BCResultOK) return r;
        if (!mine) return BCResultUnsupported;
        *link = mine;
        return BCResultOK;
    }
    return BCResultServerError;
}

@end
