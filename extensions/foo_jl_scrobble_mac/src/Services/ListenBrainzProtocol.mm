//
//  ListenBrainzProtocol.mm
//  foo_jl_scrobble_mac
//

#import "ListenBrainzProtocol.h"
#import "../Core/ScrobbleTrack.h"

static NSString *const kClientName = @"foo_jl_scrobble (foobar2000 for Mac)";

static NSDictionary *JSONDictionary(NSData *data) {
    if (data.length == 0) return nil;
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [json isKindOfClass:[NSDictionary class]] ? json : nil;
}

@implementation ListenBrainzProtocol

+ (NSDictionary *)metadataForTrack:(ScrobbleTrack *)track clientVersion:(NSString *)version {
    NSMutableDictionary *info = [@{
        @"media_player": @"foobar2000",
        @"submission_client": kClientName,
        @"submission_client_version": version,
    } mutableCopy];
    // In seconds: Maloja doesn't read duration_ms, and ListenBrainz refuses a
    // listen with both, or with more than 24 days
    if (track.duration > 0 && track.duration <= 24 * 24 * 3600) {
        info[@"duration"] = @(track.duration);
    }
    if (track.trackNumber > 0) {
        info[@"tracknumber"] = [NSString stringWithFormat:@"%ld", (long)track.trackNumber];
    }

    NSMutableDictionary *metadata = [@{
        @"artist_name": track.artist,
        @"track_name": track.title,
        @"additional_info": info,
    } mutableCopy];
    // An empty release name is rejected
    if (track.album.length > 0) metadata[@"release_name"] = track.album;
    return metadata;
}

+ (NSDictionary *)submissionForTracks:(NSArray<ScrobbleTrack *> *)tracks clientVersion:(NSString *)version {
    NSMutableArray *payload = [NSMutableArray array];
    for (ScrobbleTrack *track in tracks) {
        [payload addObject:@{
            @"listened_at": @(track.timestamp),
            @"track_metadata": [self metadataForTrack:track clientVersion:version],
        }];
    }
    return @{@"listen_type": tracks.count == 1 ? @"single" : @"import", @"payload": payload};
}

+ (NSDictionary *)nowPlayingForTrack:(ScrobbleTrack *)track clientVersion:(NSString *)version {
    return @{
        @"listen_type": @"playing_now",
        @"payload": @[@{@"track_metadata": [self metadataForTrack:track clientVersion:version]}],
    };
}

+ (NSTimeInterval)waitFromHeaders:(NSDictionary *)headers {
    NSTimeInterval wait = 0;
    for (NSString *name in headers) {
        if ([name caseInsensitiveCompare:@"X-RateLimit-Reset-In"] == NSOrderedSame ||
            [name caseInsensitiveCompare:@"Retry-After"] == NSOrderedSame) {
            wait = MAX(wait, [[headers[name] description] doubleValue]);
        }
    }
    return MIN(MAX(wait, 0), 3600);
}

+ (ScrobbleSubmitResult *)resultForStatus:(NSInteger)status
                                     body:(NSData *)body
                                  headers:(NSDictionary *)headers
                               trackCount:(NSUInteger)count {
    NSDictionary *json = JSONDictionary(body);

    if (status >= 200 && status < 300 && [json[@"status"] isEqual:@"ok"]) {
        return [ScrobbleSubmitResult acceptedCount:(NSInteger)count ignored:0];
    }
    // Maloja: a play with this start time exists. A single one is this play.
    if (status == 409 && count == 1) {
        return [ScrobbleSubmitResult acceptedCount:0 ignored:1];
    }

    id detail = json[@"error"];
    NSString *message = [detail isKindOfClass:[NSString class]]
        ? detail
        : (status >= 200 && status < 300 ? @"Unexpected reply from the server"
                                         : [NSString stringWithFormat:@"HTTP %ld", (long)status]);
    NSError *error = [NSError errorWithDomain:@"ScrobbleHTTP" code:status
                                     userInfo:@{NSLocalizedDescriptionKey: message}];

    ScrobbleSubmitOutcome outcome = ScrobbleSubmitOutcomeRetry;
    switch (status) {
        case 400: case 409: case 413: case 422:
            outcome = ScrobbleIsWebPage(body) ? ScrobbleSubmitOutcomePause
                    : count > 1 ? ScrobbleSubmitOutcomeSplit : ScrobbleSubmitOutcomeDrop;
            break;
        case 401:
            outcome = ScrobbleSubmitOutcomeNeedsSignIn;
            break;
        case 403: case 404: case 405: case 410:
            outcome = ScrobbleSubmitOutcomePause;
            break;
    }
    ScrobbleSubmitResult *result = [ScrobbleSubmitResult outcome:outcome error:error];
    result.retryAfter = [self waitFromHeaders:headers];
    return result;
}

+ (ScrobbleSubmitResult *)resultForRejection:(ScrobbleSubmitResult *)rejection
                                  tokenCheck:(ListenBrainzTokenCheck)check {
    switch (check) {
        case ListenBrainzTokenInvalid: return rejection;
        case ListenBrainzTokenValid:   return [ScrobbleSubmitResult outcome:ScrobbleSubmitOutcomePause error:rejection.error];
        case ListenBrainzTokenUnknown: return [ScrobbleSubmitResult outcome:ScrobbleSubmitOutcomeRetry error:rejection.error];
    }
}

+ (ListenBrainzTokenCheck)tokenCheck:(ListenBrainzTokenCheck)check rejectedFor:(NSTimeInterval)seconds {
    return check == ListenBrainzTokenInvalid && seconds < 5 * 60 ? ListenBrainzTokenUnknown : check;
}

+ (ListenBrainzTokenCheck)tokenCheckForStatus:(NSInteger)status
                                         body:(NSData *)body
                                     username:(NSString **)username {
    if (username) *username = nil;
    if (status == 401) return ListenBrainzTokenInvalid;

    id valid = JSONDictionary(body)[@"valid"];
    if (status != 200 || ![valid isKindOfClass:[NSNumber class]]) return ListenBrainzTokenUnknown;
    if (![valid boolValue]) return ListenBrainzTokenInvalid;

    id name = JSONDictionary(body)[@"user_name"];
    if (username && [name isKindOfClass:[NSString class]]) *username = name;
    return ListenBrainzTokenValid;
}

@end

BOOL ScrobbleIsWebPage(NSData *body) {
    NSString *text = [[NSString alloc] initWithData:body ?: [NSData data] encoding:NSISOLatin1StringEncoding];
    text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [text hasPrefix:@"<"];
}

NSString *ScrobbleNormalizedServer(NSString *input, NSString *suffix) {
    NSString *text = [input stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSURLComponents *parts = [NSURLComponents componentsWithString:text];
    NSString *scheme = parts.scheme.lowercaseString;
    if (![scheme isEqual:@"http"] && ![scheme isEqual:@"https"]) return nil;
    if (parts.host.length == 0 || parts.user || parts.password) return nil;

    parts.scheme = scheme;
    parts.query = nil;
    parts.fragment = nil;
    NSString *path = parts.path;
    while ([path hasSuffix:@"/"]) path = [path substringToIndex:path.length - 1];
    if ([path hasSuffix:@"/1"]) path = [path substringToIndex:path.length - 2];
    if (suffix.length > 0 && ![path hasSuffix:suffix]) path = [path stringByAppendingString:suffix];
    parts.path = path;
    return parts.string;
}

BOOL ScrobbleServerIsInsecure(NSString *server) {
    NSURLComponents *parts = [NSURLComponents componentsWithString:server];
    if (![parts.scheme isEqual:@"http"]) return NO;

    NSString *host = [parts.host.lowercaseString
        stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"[]"]];
    if ([host containsString:@":"]) {  // IPv6: loopback, private, link-local
        return ![host isEqual:@"::1"] &&
               [host rangeOfString:@"^(f[cd]|fe[89ab])" options:NSRegularExpressionSearch].location == NSNotFound;
    }
    if ([host isEqual:@"localhost"] || [host hasSuffix:@".local"] || ![host containsString:@"."]) return NO;
    NSArray<NSString *> *octets = [host componentsSeparatedByString:@"."];
    NSCharacterSet *notDigits = NSCharacterSet.decimalDigitCharacterSet.invertedSet;
    for (NSString *octet in octets) {
        if (octet.length == 0 || [octet rangeOfCharacterFromSet:notDigits].location != NSNotFound) return YES;
    }
    if (octets.count != 4) return YES;
    NSInteger a = octets[0].integerValue, b = octets[1].integerValue;
    BOOL isPrivate = a == 127 || a == 10 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31) ||
                     (a == 169 && b == 254);
    return !isPrivate;
}
