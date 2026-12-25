//
//  TokenBackends.mm
//  foo_jl_scrobble_mac
//

#import "TokenBackends.h"
#import "AtProtoProtocol.h"
#import "ListenBrainzProtocol.h"
#import "ScrobbleHTTP.h"
#import "../Core/ScrobbleTrack.h"

@implementation ScrobbleSignInResult
+ (instancetype)failure:(NSString *)message {
    ScrobbleSignInResult *result = [[self alloc] init];
    result.errorMessage = message;
    return result;
}
@end

static NSDictionary *Dictionary(NSData *body) {
    id json = body.length ? [NSJSONSerialization JSONObjectWithData:body options:0 error:nil] : nil;
    return [json isKindOfClass:[NSDictionary class]] ? json : nil;
}

static NSString *String(id value) {
    return [value isKindOfClass:[NSString class]] && [value length] > 0 ? value : nil;
}

static ScrobbleSubmitResult *NoReply(NSError *error) {
    return [ScrobbleSubmitResult outcome:ScrobbleSubmitOutcomeRetry error:error];
}

static ScrobbleSubmitResult *NotFollowed(NSInteger status, NSDictionary *headers) {
    NSString *message = ScrobbleRedirectMessage(status, headers);
    return [ScrobbleSubmitResult outcome:ScrobbleSubmitOutcomePause
                                   error:[NSError errorWithDomain:@"ScrobbleHTTP" code:status
                                                         userInfo:@{NSLocalizedDescriptionKey: message}]];
}

static BOOL IsRedirect(NSInteger status) { return status >= 300 && status < 400; }

#pragma mark - ListenBrainz

@implementation ListenBrainzBackend {
    NSString *_version;
    NSDate *_rejectedSince;  // First 401 since the token last worked
}
@synthesize server = _server, username = _username, secret = _secret, accountId = _accountId, maxBatch = _maxBatch;

- (instancetype)initWithMaxBatch:(NSUInteger)maxBatch clientVersion:(NSString *)version {
    self = [super init];
    if (self) {
        _maxBatch = maxBatch;
        _version = [version copy];
    }
    return self;
}

- (NSTimeInterval)maxTrackAge { return 0; }

- (void)askAboutToken:(void (^)(ListenBrainzTokenCheck))completion {
    ScrobbleHTTPSend([_server stringByAppendingString:@"/1/validate-token"],
                     [@"Token " stringByAppendingString:_secret ?: @""], nil,
                     ^(NSInteger status, NSData *body, NSDictionary *headers, NSError *error) {
        completion([ListenBrainzProtocol tokenCheckForStatus:status body:body username:NULL]);
    });
}

- (void)send:(NSDictionary *)json count:(NSUInteger)count completion:(ScrobbleSubmitCompletion)completion {
    ScrobbleHTTPSend([_server stringByAppendingString:@"/1/submit-listens"],
                     [@"Token " stringByAppendingString:_secret ?: @""], json,
                     ^(NSInteger status, NSData *body, NSDictionary *headers, NSError *error) {
        if (status == 0) return completion(NoReply(error));
        if (IsRedirect(status)) return completion(NotFollowed(status, headers));
        ScrobbleSubmitResult *result = [ListenBrainzProtocol resultForStatus:status body:body
                                                                     headers:headers trackCount:count];
        if (result.outcome == ScrobbleSubmitOutcomeAccepted) self->_rejectedSince = nil;
        if (result.outcome != ScrobbleSubmitOutcomeNeedsSignIn) return completion(result);
        [self askAboutToken:^(ListenBrainzTokenCheck check) {
            if (check == ListenBrainzTokenValid) self->_rejectedSince = nil;
            if (check == ListenBrainzTokenInvalid) {
                if (!self->_rejectedSince) self->_rejectedSince = [NSDate date];
                check = [ListenBrainzProtocol tokenCheck:check
                                             rejectedFor:-self->_rejectedSince.timeIntervalSinceNow];
                if (check == ListenBrainzTokenInvalid) self->_rejectedSince = nil;
            }
            completion([ListenBrainzProtocol resultForRejection:result tokenCheck:check]);
        }];
    });
}

- (void)submitTracks:(NSArray<ScrobbleTrack *> *)tracks completion:(ScrobbleSubmitCompletion)completion {
    [self send:[ListenBrainzProtocol submissionForTracks:tracks clientVersion:_version]
         count:tracks.count completion:completion];
}

- (void)sendNowPlaying:(ScrobbleTrack *)track completion:(ScrobbleSubmitCompletion)completion {
    [self send:[ListenBrainzProtocol nowPlayingForTrack:track clientVersion:_version]
         count:1 completion:completion];
}

- (void)checkServer:(NSString *)server username:(NSString *)username secret:(NSString *)secret
         completion:(ScrobbleSignInCompletion)completion {
    ScrobbleHTTPSend([server stringByAppendingString:@"/1/validate-token"],
                     [@"Token " stringByAppendingString:secret], nil,
                     ^(NSInteger status, NSData *body, NSDictionary *headers, NSError *error) {
        if (status == 0) return completion([ScrobbleSignInResult failure:error.localizedDescription]);
        if (IsRedirect(status)) {
            return completion([ScrobbleSignInResult failure:NotFollowed(status, headers).error.localizedDescription]);
        }
        NSString *name = nil;
        ListenBrainzTokenCheck check = [ListenBrainzProtocol tokenCheckForStatus:status body:body username:&name];
        if (check == ListenBrainzTokenInvalid) {
            return completion([ScrobbleSignInResult failure:@"The server rejected this token."]);
        }
        // listenbrainz.org may answer with a bot check instead of JSON. Anywhere
        // else a web page means the address is wrong.
        BOOL mayBeBotCheck = status == 200 && [server isEqualToString:@"https://api.listenbrainz.org"];
        if (check == ListenBrainzTokenUnknown && !mayBeBotCheck) {
            return completion([ScrobbleSignInResult failure:
                [NSString stringWithFormat:@"No ListenBrainz service at this address (HTTP %ld).", (long)status]]);
        }
        ScrobbleSignInResult *result = [[ScrobbleSignInResult alloc] init];
        result.username = name;
        result.unverified = check == ListenBrainzTokenUnknown;
        completion(result);
    });
}

@end

#pragma mark - teal.fm

@implementation AtProtoBackend {
    NSString *_version;
    NSString *_accessToken;  // Lasts a few hours; a new one needs the app password
}
@synthesize server = _server, username = _username, secret = _secret, accountId = _accountId;

- (instancetype)initWithClientVersion:(NSString *)version {
    self = [super init];
    if (self) _version = [version copy];
    return self;
}

- (NSUInteger)maxBatch { return 1; }
- (NSTimeInterval)maxTrackAge { return 0; }

- (void)setSecret:(NSString *)secret {
    _secret = [secret copy];
    _accessToken = nil;
}

- (void)openSessionOn:(NSString *)server identifier:(NSString *)identifier password:(NSString *)password
           completion:(void (^)(NSDictionary *_Nullable session, ScrobbleSubmitResult *_Nullable failure))completion {
    ScrobbleHTTPSend([server stringByAppendingString:@"/xrpc/com.atproto.server.createSession"], nil,
                     @{@"identifier": identifier, @"password": password},
                     ^(NSInteger status, NSData *body, NSDictionary *headers, NSError *error) {
        if (status == 0) return completion(nil, NoReply(error));
        if (IsRedirect(status)) return completion(nil, NotFollowed(status, headers));
        NSDictionary *reply = Dictionary(body);
        if (status == 200 && String(reply[@"accessJwt"]) && String(reply[@"did"])) return completion(reply, nil);
        completion(nil, [AtProtoProtocol resultForStatus:status == 400 ? 401 : status reply:reply headers:headers]);
    });
}

- (void)submitTracks:(NSArray<ScrobbleTrack *> *)tracks completion:(ScrobbleSubmitCompletion)completion {
    NSDictionary *record = [AtProtoProtocol playRecordForTrack:tracks.firstObject clientVersion:_version];
    if (!record) {
        // Completing inside the call would recurse through a queue of these
        dispatch_async(dispatch_get_main_queue(), ^{
            completion([ScrobbleSubmitResult outcome:ScrobbleSubmitOutcomeDrop error:
                [NSError errorWithDomain:@"ScrobbleHTTP" code:0 userInfo:
                    @{NSLocalizedDescriptionKey: @"Artist or title too long for teal.fm"}]]);
        });
        return;
    }
    [self write:record key:[AtProtoProtocol recordKeyForTrack:tracks.firstObject] mayRenew:YES completion:completion];
}

- (void)write:(NSDictionary *)record key:(NSString *)key mayRenew:(BOOL)mayRenew
   completion:(ScrobbleSubmitCompletion)completion {
    if (!_accessToken) {
        NSString *secret = _secret;
        [self openSessionOn:_server ?: @"" identifier:_accountId ?: _username ?: @"" password:secret ?: @""
                 completion:^(NSDictionary *session, ScrobbleSubmitResult *failure) {
            if (failure) return completion(failure);
            if (![secret isEqual:self->_secret]) return completion(NoReply(nil));  // Reconnected meanwhile
            self->_accessToken = session[@"accessJwt"];
            self->_accountId = session[@"did"];
            [self write:record key:key mayRenew:NO completion:completion];
        }];
        return;
    }

    NSDictionary *body = @{@"repo": _accountId, @"collection": record[@"$type"], @"rkey": key, @"record": record};
    ScrobbleHTTPSend([_server stringByAppendingString:@"/xrpc/com.atproto.repo.putRecord"],
                     [@"Bearer " stringByAppendingString:_accessToken], body,
                     ^(NSInteger status, NSData *data, NSDictionary *headers, NSError *error) {
        if (status == 0) return completion(NoReply(error));
        if (IsRedirect(status)) return completion(NotFollowed(status, headers));
        NSDictionary *reply = Dictionary(data);
        if (mayRenew && [AtProtoProtocol needsNewSessionForStatus:status reply:reply]) {
            self->_accessToken = nil;
            return [self write:record key:key mayRenew:NO completion:completion];
        }
        completion([AtProtoProtocol resultForStatus:status reply:reply headers:headers]);
    });
}

- (void)sendNowPlaying:(ScrobbleTrack *)track completion:(ScrobbleSubmitCompletion)completion {
    // Every update would be a write to the user's public account
    completion([ScrobbleSubmitResult acceptedCount:0 ignored:0]);
}

- (void)checkServer:(NSString *)server username:(NSString *)username secret:(NSString *)secret
         completion:(ScrobbleSignInCompletion)completion {
    NSString *handle = [username stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([handle hasPrefix:@"@"]) handle = [handle substringFromIndex:1];
    handle = handle.lowercaseString;
    if ([handle rangeOfString:@"^[a-z0-9.-]+\\.[a-z]{2,}$" options:NSRegularExpressionSearch].location == NSNotFound) {
        return completion([ScrobbleSignInResult failure:@"Enter the full handle, such as name.bsky.social."]);
    }

    // Handle -> account id -> the server that hosts the account
    NSString *lookup = [@"https://public.api.bsky.app/xrpc/com.atproto.identity.resolveHandle?handle="
                        stringByAppendingString:handle];
    ScrobbleHTTPSend(lookup, nil, nil, ^(NSInteger status, NSData *body, NSDictionary *headers, NSError *error) {
        if (status == 0) return completion([ScrobbleSignInResult failure:error.localizedDescription]);
        NSString *did = String(Dictionary(body)[@"did"]);
        NSURL *identityURL = did ? [AtProtoProtocol identityURLForDID:did] : nil;
        if (!identityURL) return completion([ScrobbleSignInResult failure:@"No account with this handle was found."]);

        ScrobbleHTTPSend(identityURL.absoluteString, nil, nil,
                         ^(NSInteger status2, NSData *body2, NSDictionary *headers2, NSError *error2) {
            NSString *host = [AtProtoProtocol serverFromIdentity:Dictionary(body2) ?: @{} did:did handle:handle];
            if (!host) return completion([ScrobbleSignInResult failure:@"The account's server could not be found."]);

            [self openSessionOn:host identifier:did password:secret
                     completion:^(NSDictionary *session, ScrobbleSubmitResult *failure) {
                if (failure) {
                    BOOL rejected = failure.outcome == ScrobbleSubmitOutcomeNeedsSignIn;
                    return completion([ScrobbleSignInResult failure:
                        rejected ? @"The handle or app password is wrong." : failure.error.localizedDescription]);
                }
                ScrobbleSignInResult *result = [[ScrobbleSignInResult alloc] init];
                result.username = handle;
                result.accountId = did;
                result.server = host;
                completion(result);
            }];
        });
    });
}

@end

#pragma mark - Pleroma

@implementation PleromaBackend
@synthesize server = _server, username = _username, secret = _secret, accountId = _accountId;

- (NSUInteger)maxBatch { return 1; }

// The API stamps a play with the time it arrives, so a late one would be wrong
- (NSTimeInterval)maxTrackAge { return 10 * 60; }

- (void)submitTracks:(NSArray<ScrobbleTrack *> *)tracks completion:(ScrobbleSubmitCompletion)completion {
    ScrobbleTrack *track = tracks.firstObject;
    NSMutableDictionary *json = [@{@"artist": track.artist, @"title": track.title} mutableCopy];
    if (track.album.length > 0) json[@"album"] = track.album;
    if (track.duration > 0) json[@"length"] = @(track.duration * 1000);

    ScrobbleHTTPSend([_server stringByAppendingString:@"/api/v1/pleroma/scrobble"],
                     [@"Bearer " stringByAppendingString:_secret ?: @""], json,
                     ^(NSInteger status, NSData *body, NSDictionary *headers, NSError *error) {
        // The play may have arrived. It has no time or id the server could
        // recognise a repeat by, so sending again could post it twice.
        BOOL mayHaveArrived = status == 0 && [error.domain isEqual:NSURLErrorDomain] &&
            (error.code == NSURLErrorTimedOut || error.code == NSURLErrorNetworkConnectionLost);
        if (mayHaveArrived) return completion([ScrobbleSubmitResult outcome:ScrobbleSubmitOutcomeDrop error:error]);
        if (status == 0) return completion(NoReply(error));
        if (IsRedirect(status)) return completion(NotFollowed(status, headers));
        if (status == 200 && Dictionary(body)[@"title"]) {
            return completion([ScrobbleSubmitResult acceptedCount:1 ignored:0]);
        }
        ScrobbleSubmitOutcome outcome = ScrobbleSubmitOutcomeRetry;
        if (status == 401 || status == 403) outcome = ScrobbleSubmitOutcomeNeedsSignIn;
        else if (status == 404 || ScrobbleIsWebPage(body)) outcome = ScrobbleSubmitOutcomePause;
        else if (status == 400 || status == 422) outcome = ScrobbleSubmitOutcomeDrop;
        NSString *message = String(Dictionary(body)[@"error"]) ?:
            [NSString stringWithFormat:@"HTTP %ld", (long)status];
        completion([ScrobbleSubmitResult outcome:outcome
                                           error:[NSError errorWithDomain:@"ScrobbleHTTP" code:status
                                                                 userInfo:@{NSLocalizedDescriptionKey: message}]]);
    });
}

- (void)sendNowPlaying:(ScrobbleTrack *)track completion:(ScrobbleSubmitCompletion)completion {
    completion([ScrobbleSubmitResult acceptedCount:0 ignored:0]);  // No such call
}

- (void)checkServer:(NSString *)server username:(NSString *)username secret:(NSString *)secret
         completion:(ScrobbleSignInCompletion)completion {
    ScrobbleHTTPSend([server stringByAppendingString:@"/api/v1/accounts/verify_credentials"],
                     [@"Bearer " stringByAppendingString:secret], nil,
                     ^(NSInteger status, NSData *body, NSDictionary *headers, NSError *error) {
        if (status == 0) return completion([ScrobbleSignInResult failure:error.localizedDescription]);
        NSString *name = String(Dictionary(body)[@"acct"]);
        if (status == 401 || status == 403) {
            return completion([ScrobbleSignInResult failure:@"The server rejected this token."]);
        }
        if (status != 200 || !name) {
            return completion([ScrobbleSignInResult failure:
                [NSString stringWithFormat:@"No Pleroma server at this address (HTTP %ld).", (long)status]]);
        }
        ScrobbleSignInResult *result = [[ScrobbleSignInResult alloc] init];
        result.username = name;
        completion(result);
    });
}

@end
