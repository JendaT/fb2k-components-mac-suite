//
//  AtProtoProtocol.mm
//  foo_jl_scrobble_mac
//

#import "AtProtoProtocol.h"
#import "../Core/ScrobbleTrack.h"
#import <CommonCrypto/CommonDigest.h>

static const NSUInteger kMaxNameBytes = 256;

static BOOL Fits(NSString *text) {
    return [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= kMaxNameBytes;
}

static BOOL Matches(NSString *text, NSString *pattern) {
    return [text rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

@implementation AtProtoProtocol

+ (NSDictionary *)playRecordForTrack:(ScrobbleTrack *)track clientVersion:(NSString *)version {
    if (track.title.length == 0 || !Fits(track.title) || !Fits(track.artist)) return nil;

    NSISO8601DateFormatter *formatter = [[NSISO8601DateFormatter alloc] init];
    NSMutableDictionary *record = [@{
        @"$type": @"fm.teal.feed.play",
        @"trackName": track.title,
        @"artists": @[@{@"artistName": track.artist}],
        @"playedTime": [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:track.timestamp]],
        @"submissionClientAgent": [NSString stringWithFormat:@"foo_jl_scrobble/%@ (macOS)", version],
    } mutableCopy];
    if (track.album.length > 0 && Fits(track.album)) record[@"releaseName"] = track.album;
    if (track.duration > 0) record[@"duration"] = @(track.duration);
    return record;
}

+ (NSString *)recordKeyForTrack:(ScrobbleTrack *)track {
    // A TID: 53 bits of microseconds, then a 10-bit "clock id", which here
    // tells apart different tracks with the same start time
    NSData *name = [[NSString stringWithFormat:@"%@\n%@", track.artist, track.title]
        dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(name.bytes, (CC_LONG)name.length, digest);
    uint64_t clock = ((uint64_t)digest[0] << 2) | (digest[1] & 3);
    uint64_t value = ((uint64_t)track.timestamp * 1000000ULL) << 10 | clock;

    static const char *alphabet = "234567abcdefghijklmnopqrstuvwxyz";
    char key[14] = {0};
    for (int i = 12; i >= 0; i--) {
        key[i] = alphabet[value & 31];
        value >>= 5;
    }
    return @(key);
}

+ (NSURL *)identityURLForDID:(NSString *)did {
    if (Matches(did, @"^did:plc:[a-z2-7]{24}$")) {
        return [NSURL URLWithString:[@"https://plc.directory/" stringByAppendingString:did]];
    }
    if (Matches(did, @"^did:web:[a-zA-Z0-9.-]+$")) {
        return [NSURL URLWithString:[NSString stringWithFormat:@"https://%@/.well-known/did.json",
                                     [did substringFromIndex:8]]];
    }
    return nil;
}

+ (NSString *)serverFromIdentity:(NSDictionary *)document did:(NSString *)did handle:(NSString *)handle {
    if (![document[@"id"] isEqual:did]) return nil;

    NSArray *names = document[@"alsoKnownAs"];
    NSString *expected = [@"at://" stringByAppendingString:handle.lowercaseString];
    if (![names isKindOfClass:[NSArray class]] || ![names containsObject:expected]) return nil;

    NSArray *services = document[@"service"];
    if (![services isKindOfClass:[NSArray class]]) return nil;
    for (NSDictionary *service in services) {
        if (![service isKindOfClass:[NSDictionary class]]) continue;
        if (![service[@"type"] isEqual:@"AtprotoPersonalDataServer"]) continue;
        NSString *endpoint = service[@"serviceEndpoint"];
        if ([endpoint isKindOfClass:[NSString class]] && [endpoint hasPrefix:@"https://"]) return endpoint;
    }
    return nil;
}

+ (BOOL)needsNewSessionForStatus:(NSInteger)status reply:(NSDictionary *)reply {
    return status == 401 || (status == 400 && ([reply[@"error"] isEqual:@"ExpiredToken"] ||
                                               [reply[@"error"] isEqual:@"InvalidToken"]));
}

+ (ScrobbleSubmitResult *)resultForStatus:(NSInteger)status reply:(NSDictionary *)reply headers:(NSDictionary *)headers {
    if (status == 200 && [reply[@"uri"] isKindOfClass:[NSString class]]) {
        return [ScrobbleSubmitResult acceptedCount:1 ignored:0];
    }

    id code = reply[@"error"], detail = reply[@"message"];
    NSString *message = [detail isKindOfClass:[NSString class]]
        ? detail : [NSString stringWithFormat:@"HTTP %ld", (long)status];
    NSError *error = [NSError errorWithDomain:@"ScrobbleHTTP" code:status
                                     userInfo:@{NSLocalizedDescriptionKey: message}];

    ScrobbleSubmitOutcome outcome = ScrobbleSubmitOutcomeRetry;
    if (status == 401 || [code isEqual:@"ExpiredToken"] || [code isEqual:@"InvalidToken"] ||
        [code isEqual:@"AccountTakedown"] || [code isEqual:@"AccountDeactivated"]) {
        outcome = ScrobbleSubmitOutcomeNeedsSignIn;
    } else if (status == 400 && reply) {  // Without JSON it isn't the server's own answer
        outcome = ScrobbleSubmitOutcomeDrop;
    } else if (status == 400 || status == 403 || status == 404) {
        outcome = ScrobbleSubmitOutcomePause;
    }
    ScrobbleSubmitResult *result = [ScrobbleSubmitResult outcome:outcome error:error];
    for (NSString *name in headers) {
        if ([name caseInsensitiveCompare:@"RateLimit-Reset"] == NSOrderedSame && status == 429) {
            NSTimeInterval wait = [[headers[name] description] doubleValue] - [[NSDate date] timeIntervalSince1970];
            result.retryAfter = MIN(MAX(wait, 0), 3600);
        }
    }
    return result;
}

@end
