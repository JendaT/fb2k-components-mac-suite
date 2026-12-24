//
//  TidalAPI.mm
//  foo_jl_tidal_mac
//
//  HTTP client implementation for Tidal API
//

#import "TidalAPI.h"
#import "TidalAPIPrivate.h"
#import "TidalAPITesting.h"
#import "RateLimiter.h"
#import "../Core/TidalErrors.h"
// TidalLog, not TidalConfig: the only thing this file wanted from TidalConfig
// was tidal::log*, and that one include was what bound the whole API client to
// the fb2k SDK -- keeping 1200 lines of transport logic (401 retry, retry
// ladder, countryCode injection, pagination) out of a Foundation-only test
// harness. See docs/design for the planned NSURLProtocol mock tier.
#include "../Core/TidalNamespace.h"
#include "tidal/TidalLog.h"
#import "../Core/TidalModels.h"
#import "../Core/HTTPResponsePolicy.h"
#import "../Core/PaginationPolicy.h"
#import "../Core/ResponseParser.h"
#import "../Core/FolderTreeWalker.h"
#import "../Core/PKCEAuth.h"
#include <atomic>

// An attempt's task is what a request handle cancels.
@interface NSURLSessionTask (JLTidalCancellableTask) <JLTidalCancellableTask>
@end
@implementation NSURLSessionTask (JLTidalCancellableTask)
@end

static NSError *JLTidalCancelledError(void) {
    return JLTidalError(JLTidalErrorCancelled, @"Cancelled");
}

// JLTidalErrorNetworkFailure with the transport error's message, as before,
// and its domain and code under NSUnderlyingErrorKey, so a reader can tell a
// timeout from no network. Only those two: the transport error's userInfo
// holds the failing URL, query string included, which must never reach a log.
static NSError *JLTidalTransportError(NSError *transportError) {
    NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
    if (transportError.localizedDescription) userInfo[NSLocalizedDescriptionKey] = transportError.localizedDescription;
    if (transportError.domain) {
        userInfo[NSUnderlyingErrorKey] = [NSError errorWithDomain:transportError.domain code:transportError.code
                                                         userInfo:nil];
    }
    return [NSError errorWithDomain:JLTidalErrorDomain code:JLTidalErrorNetworkFailure userInfo:userInfo];
}

#pragma mark - Pagination

// Hard cap per collection. Hitting it fails the fetch (see
// JLTidalPaginationPolicy) — the sync engine must never see a
// truncated-but-"complete" list.
static const NSInteger kTidalPaginationCeiling = 10000;

typedef void (^JLTidalPageCompletion)(NSArray * _Nullable items, NSError * _Nullable error);
typedef void (^JLTidalListingPageCompletion)(JLTidalListingPage * _Nullable page, NSError * _Nullable error);
// Returns the page request's handle (nil when it cannot be cancelled), so a
// cancelled paged fetch can abort the page in flight.
typedef id<JLTidalCancellable> _Nullable (^JLTidalPageFetch)(NSInteger limit, NSInteger offset,
                                                             JLTidalListingPageCompletion pageCompletion);

@implementation JLTidalDeviceCode

- (instancetype)initWithDeviceCode:(NSString *)deviceCode
                          userCode:(NSString *)userCode
                   verificationURI:(NSURL *)verificationURI
           verificationURIComplete:(NSURL *)verificationURIComplete
                         expiresIn:(NSTimeInterval)expiresIn
                          interval:(NSTimeInterval)interval {
    self = [super init];
    if (self) {
        _deviceCode = [deviceCode copy];
        _userCode = [userCode copy];
        _verificationURI = [verificationURI copy];
        _verificationURIComplete = [verificationURIComplete copy];
        _expiresIn = expiresIn;
        _interval = interval;
    }
    return self;
}

@end

#pragma mark - Form Encoding

// Percent-encode a value for an application/x-www-form-urlencoded body.
// URLQueryAllowedCharacterSet minus the characters that break form parsing:
// "&" (pair separator), "+" (decodes to space), "?" and "/". "=" stays
// allowed to keep the request bytes identical to the previous inline
// builders (servers split each pair on the first "=", so a literal "="
// inside a value — e.g. base64 padding in the client secret — is safe).
static NSString *JLTidalFormEncode(NSString *value) {
    static NSCharacterSet *allowed = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableCharacterSet *set = [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
        [set removeCharactersInString:@"&+?/"];
        allowed = [set copy];
    });
    return [value stringByAddingPercentEncodingWithAllowedCharacters:allowed];
}

// Percent-encode a value used inside a URL query string. Stricter than
// URLQueryAllowedCharacterSet (used previously), which leaves "&", "=",
// "+", "?" and "/" raw — a crafted value (e.g. a malicious ISRC tag read
// from a local file) could otherwise inject extra query parameters into
// an authenticated request.
static NSString *JLTidalQueryValueEncode(NSString *value) {
    static NSCharacterSet *allowed = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableCharacterSet *set = [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
        [set removeCharactersInString:@"&=+?/"];
        allowed = [set copy];
    });
    return [value stringByAddingPercentEncodingWithAllowedCharacters:allowed];
}

// Build an OAuth form body from ordered key/value pairs
// (@[key1, value1, key2, value2, ...]). Every value is form-encoded.
static NSData *JLTidalOAuthFormBody(NSArray<NSString *> *keysAndValues) {
    NSMutableArray<NSString *> *pairs = [NSMutableArray arrayWithCapacity:keysAndValues.count / 2];
    for (NSUInteger i = 0; i + 1 < keysAndValues.count; i += 2) {
        [pairs addObject:[NSString stringWithFormat:@"%@=%@",
                          keysAndValues[i], JLTidalFormEncode(keysAndValues[i + 1])]];
    }
    return [[pairs componentsJoinedByString:@"&"] dataUsingEncoding:NSUTF8StringEncoding];
}

@interface JLTidalAPI ()
@property (nonatomic, strong) NSURLSession *urlSession;
@property (atomic, strong, readwrite, nullable) JLTidalSession *session;
- (instancetype)initWithURLSession:(NSURLSession *)urlSession;
/// YES for a -sourceClient: its requests take the source gate.
- (BOOL)isSourceClient;
@end

/// What -sourceClient returns: its owner's session, token refresh handler and
/// URL session, read through at each request. Only its request gate is its
/// own.
@interface JLTidalSourceAPI : JLTidalAPI
- (instancetype)initWithOwner:(JLTidalAPI *)owner;
@end

/// A request's wait before its next attempt. A cancel ends the request at once,
/// so its slot isn't held until the timer fires. Ends on another queue: a
/// completion never runs inside -cancel.
@interface JLTidalRequestWait : NSObject <JLTidalCancellableTask>
@property (nonatomic, copy) void (^onCancel)(void);
@end

@implementation JLTidalRequestWait
- (void)cancel {
    if (self.onCancel) dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), self.onCancel);
}
@end

/// NO when the request was cancelled already: it has been ended, don't wait.
/// The timer still fires after a cancel and ends the request a second time,
/// which the handle ignores.
static BOOL beginWait(JLTidalRequestHandle *handle, JLTidalDataHeadersCompletion ending) {
    JLTidalRequestWait *wait = [[JLTidalRequestWait alloc] init];
    wait.onCancel = ^{ ending(nil, nil, JLTidalCancelledError()); };
    if ([handle beginAttemptWithTask:wait]) return YES;
    ending(nil, nil, JLTidalCancelledError());
    return NO;
}

@implementation JLTidalAPI

+ (instancetype)shared {
    static JLTidalAPI *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[JLTidalAPI alloc] init];
    });
    return instance;
}

- (instancetype)init {
    NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
    config.timeoutIntervalForRequest = 30;
    config.timeoutIntervalForResource = 60;
    return [self initWithSessionConfiguration:config];
}

- (instancetype)initWithSessionConfiguration:(NSURLSessionConfiguration *)configuration {
    return [self initWithURLSession:[NSURLSession sessionWithConfiguration:configuration]];
}

- (instancetype)initWithURLSession:(NSURLSession *)urlSession {
    self = [super init];
    if (self) {
        _urlSession = urlSession;
    }
    return self;
}

- (JLTidalAPI *)sourceClient {
    if ([self isSourceClient]) return self;
    return [[JLTidalSourceAPI alloc] initWithOwner:self];
}

- (BOOL)isSourceClient {
    return NO;
}

#pragma mark - Pagination Driver

// Sequentially fetch pages via pageFetch, accumulating until the stated total
// or, without one, a short page. With `strict`, ending below the total fails.
// On any page error or on hitting the ceiling the whole fetch fails —
// a partial list is never returned as if complete.
//
// The returned handle covers every page: a cancel aborts the page in flight
// and no further page starts. The completion runs once, with
// JLTidalErrorCancelled when a cancel came first.
- (JLTidalOperationHandle *)fetchAllPagesWithLimit:(NSInteger)limit
                                       description:(NSString *)what
                                            strict:(BOOL)strict
                                         pageFetch:(JLTidalPageFetch)pageFetch
                                        completion:(JLTidalPageCompletion)completion {
    JLTidalOperationHandle *operation = [[JLTidalOperationHandle alloc] init];
    JLTidalPageCompletion ending = ^(NSArray *items, NSError *error) {
        BOOL cancelled = NO;
        if (![operation finishAsCancelled:&cancelled]) return;
        if (cancelled) {
            completion(nil, JLTidalCancelledError());
            return;
        }
        completion(items, error);
    };
    [self fetchPagesWithLimit:limit
                       offset:0
                        total:-1
                  accumulated:[NSMutableArray array]
                  description:what
                       strict:strict
                    operation:operation
                    pageFetch:pageFetch
                   completion:ending];
    return operation;
}

- (void)fetchPagesWithLimit:(NSInteger)limit
                     offset:(NSInteger)offset
                      total:(NSInteger)statedTotal
                accumulated:(NSMutableArray *)accumulated
                description:(NSString *)what
                     strict:(BOOL)strict
                  operation:(JLTidalOperationHandle *)operation
                  pageFetch:(JLTidalPageFetch)pageFetch
                 completion:(JLTidalPageCompletion)completion {
    if (operation.isCancelled) {
        completion(nil, JLTidalCancelledError());
        return;
    }
    id<JLTidalCancellable> request = pageFetch(limit, offset, ^(JLTidalListingPage *page, NSError *error) {
        if (error || !page) {
            completion(nil, error ?: JLTidalError(JLTidalErrorInvalidResponse,
                [NSString stringWithFormat:@"The list of %@ could not be read completely", what]));
            return;
        }
        [accumulated addObjectsFromArray:page.entries];
        // By the entries the server sent: one that was left out must not make
        // a full page look like the last, nor shift the next offset.
        const NSInteger received = offset + page.itemCount;
        const NSInteger total = page.total >= 0 ? page.total : statedTotal;
        JLTidalPageAction action =
            [JLTidalPaginationPolicy actionAfterPageCount:page.itemCount
                                              accumulated:received
                                                    total:total
                                                    limit:limit
                                                  ceiling:kTidalPaginationCeiling];
        switch (action) {
            case JLTidalPageActionDone:
                if (strict && received < total) {
                    completion(nil, JLTidalError(JLTidalErrorInvalidResponse,
                        [NSString stringWithFormat:@"The list of %@ ended early", what]));
                    break;
                }
                completion([accumulated copy], nil);
                break;
            case JLTidalPageActionFailCeiling:
                tidal::logError([[NSString stringWithFormat:
                    @"Pagination ceiling (%ld) hit fetching %@ - treating fetch as failed",
                    (long)kTidalPaginationCeiling, what] UTF8String]);
                completion(nil, JLTidalError(JLTidalErrorInternal,
                    [NSString stringWithFormat:@"%@ exceeds %ld items",
                     what, (long)kTidalPaginationCeiling]));
                break;
            case JLTidalPageActionContinue:
                [self fetchPagesWithLimit:limit
                                   offset:received
                                    total:total
                              accumulated:accumulated
                              description:what
                                   strict:strict
                                operation:operation
                                pageFetch:pageFetch
                               completion:completion];
                break;
        }
    });
    [operation addChild:request];
}

#pragma mark - OAuth Device Authorization

- (void)requestDeviceCodeWithCompletion:(JLTidalDeviceCodeCompletion)completion {
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@%@",
                                       kTidalAuthBaseURL, kTidalDeviceAuthEndpoint]];

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];

    request.HTTPBody = JLTidalOAuthFormBody(@[@"client_id", kTidalClientID,
                                              @"client_secret", kTidalClientSecret,
                                              @"scope", kTidalOAuthScopes]);

    tidal::logDebug("Requesting device code...");

    NSURLSessionDataTask *task = [self.urlSession dataTaskWithRequest:request
                                                    completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) {
            tidal::logError([[NSString stringWithFormat:@"Device code request failed: %@", error.localizedDescription] UTF8String]);
            completion(nil, JLTidalError(JLTidalErrorNetworkFailure, error.localizedDescription));
            return;
        }

        NSHTTPURLResponse *httpResponse = [response isKindOfClass:[NSHTTPURLResponse class]]
            ? (NSHTTPURLResponse *)response : nil;
        if (httpResponse.statusCode != 200) {
            tidal::logError([[NSString stringWithFormat:@"Device code request failed with status: %ld", (long)httpResponse.statusCode] UTF8String]);
            completion(nil, JLTidalError(JLTidalErrorServerError,
                [NSString stringWithFormat:@"HTTP %ld", (long)httpResponse.statusCode]));
            return;
        }

        NSError *jsonError;
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
        if (![json isKindOfClass:[NSDictionary class]]) json = nil;
        if (jsonError || !json) {
            completion(nil, JLTidalError(JLTidalErrorInvalidResponse, @"Invalid JSON response"));
            return;
        }

        NSString *deviceCode = json[@"deviceCode"];
        NSString *userCode = json[@"userCode"];
        NSString *verificationUri = json[@"verificationUri"];
        NSString *verificationUriComplete = json[@"verificationUriComplete"];
        NSNumber *expiresIn = json[@"expiresIn"] ?: @(300);
        NSNumber *interval = json[@"interval"] ?: @(5);

        // verificationURI is declared nonnull; an unparseable URL string is a
        // missing-field error, not a nil passed through the contract.
        //
        // TIDAL returns these bare ("link.tidal.com/ABCDE"), and NSURL then
        // builds a scheme-less relative URL that NSWorkspace cannot open --
        // which is why the completed URI, the one carrying the user's code,
        // was never usable and a hardcoded landing page was opened instead.
        NSURL *(^absoluteURL)(NSString *) = ^NSURL *(NSString *raw) {
            if (![raw isKindOfClass:[NSString class]] || raw.length == 0) return nil;
            NSString *withScheme = [raw containsString:@"://"]
                ? raw
                : [@"https://" stringByAppendingString:raw];
            return [NSURL URLWithString:withScheme];
        };
        NSURL *verificationURL = absoluteURL(verificationUri);
        if (!deviceCode || !userCode || !verificationURL) {
            completion(nil, JLTidalError(JLTidalErrorInvalidResponse, @"Missing required fields"));
            return;
        }

        JLTidalDeviceCode *code = [[JLTidalDeviceCode alloc]
            initWithDeviceCode:deviceCode
                      userCode:userCode
               verificationURI:verificationURL
       verificationURIComplete:absoluteURL(verificationUriComplete)
                     expiresIn:expiresIn.doubleValue
                      interval:interval.doubleValue];

        tidal::logDebug("Got device code response");
        completion(code, nil);
    }];

    [task resume];
}

- (void)pollForTokenWithDeviceCode:(NSString *)deviceCode
                        completion:(JLTidalSessionCompletion)completion {
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@%@",
                                       kTidalAuthBaseURL, kTidalTokenEndpoint]];

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];

    request.HTTPBody = JLTidalOAuthFormBody(@[@"client_id", kTidalClientID,
                                              @"client_secret", kTidalClientSecret,
                                              @"device_code", deviceCode,
                                              @"grant_type", @"urn:ietf:params:oauth:grant-type:device_code",
                                              @"scope", kTidalOAuthScopes]);

    NSURLSessionDataTask *task = [self.urlSession dataTaskWithRequest:request
                                                    completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) {
            completion(nil, JLTidalError(JLTidalErrorNetworkFailure, error.localizedDescription));
            return;
        }

        NSHTTPURLResponse *httpResponse = [response isKindOfClass:[NSHTTPURLResponse class]]
            ? (NSHTTPURLResponse *)response : nil;

        NSError *jsonError;
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
        if (![json isKindOfClass:[NSDictionary class]]) json = nil;

        if (httpResponse.statusCode == 400) {
            // Check for pending/expired errors
            NSString *errorCode = json[@"error"];
            if ([errorCode isEqualToString:@"authorization_pending"]) {
                completion(nil, JLTidalError(JLTidalErrorDeviceCodePending, @"Waiting for user authorization"));
                return;
            } else if ([errorCode isEqualToString:@"expired_token"]) {
                completion(nil, JLTidalError(JLTidalErrorDeviceCodeExpired, @"Device code expired"));
                return;
            } else if ([errorCode isEqualToString:@"access_denied"]) {
                completion(nil, JLTidalError(JLTidalErrorAuthorizationDenied, @"User denied authorization"));
                return;
            }
        }

        if (httpResponse.statusCode != 200) {
            completion(nil, JLTidalError(JLTidalErrorServerError,
                [NSString stringWithFormat:@"HTTP %ld", (long)httpResponse.statusCode]));
            return;
        }

        if (jsonError || !json) {
            completion(nil, JLTidalError(JLTidalErrorInvalidResponse, @"Invalid JSON response"));
            return;
        }

        // Parse successful token response
        JLTidalSession *session = [JLTidalResponseParser sessionFromTokenResponse:json
                                                                       clientKind:JLTidalClientKindDeviceCode];
        if (session) {
            [[JLTidalRateLimiter shared] recordSuccess];
            tidal::logInfo("Successfully obtained access token");
        }
        completion(session, session ? nil : JLTidalError(JLTidalErrorInvalidResponse, @"Failed to parse token response"));
    }];

    [task resume];
}

- (void)refreshTokenWithCompletion:(JLTidalSessionCompletion)completion {
    // Snapshot: the session may be swapped by AuthService mid-request. The
    // client is chosen from this snapshot, never from a later session.
    JLTidalSession *currentSession = self.session;
    if (!currentSession.refreshToken) {
        completion(nil, JLTidalError(JLTidalErrorNotAuthenticated, @"No refresh token available"));
        return;
    }
    [self postRefreshForSession:currentSession
                     clientKind:currentSession.clientKind
                     isFallback:NO
                     completion:completion];
}

// A refresh token only refreshes with the client that issued it. The
// fallback is a safety net for a session whose stored kind is wrong: one
// retry with the other client on invalid_client / unauthorized_client, and
// the kind that worked travels with the new session from then on.
- (void)postRefreshForSession:(JLTidalSession *)currentSession
                   clientKind:(JLTidalClientKind)clientKind
                   isFallback:(BOOL)isFallback
                   completion:(JLTidalSessionCompletion)completion {
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@%@",
                                       kTidalAuthBaseURL, kTidalTokenEndpoint]];

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];

    request.HTTPBody = JLTidalOAuthFormBody(
        [JLTidalPKCEAuth refreshFormFieldsForRefreshToken:currentSession.refreshToken
                                               clientKind:clientKind]);

    tidal::logInfo([[NSString stringWithFormat:@"Token refresh: using the %@ client%@",
                     JLTidalClientKindLogName(clientKind),
                     isFallback ? @" (retry after the other client was refused)" : @""] UTF8String]);

    NSURLSessionDataTask *task = [self.urlSession dataTaskWithRequest:request
                                                    completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) {
            completion(nil, JLTidalError(JLTidalErrorNetworkFailure, error.localizedDescription));
            return;
        }

        NSHTTPURLResponse *httpResponse = [response isKindOfClass:[NSHTTPURLResponse class]]
            ? (NSHTTPURLResponse *)response : nil;
        if (httpResponse.statusCode != 200) {
            // Log response body for debugging refresh failures, and classify:
            // the caller must be able to tell a rejected grant (wipe the
            // session, ask for a new pairing) from a 503 or a 429 (keep it and
            // retry). Without this, one flaky minute costs the stored session.
            NSString *errorDetail = @"";
            NSString *oauthError = nil;
            if (data.length > 0) {
                NSDictionary *errorJson = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if (![errorJson isKindOfClass:[NSDictionary class]]) errorJson = nil;
                if (errorJson) {
                    if ([errorJson[@"error"] isKindOfClass:[NSString class]]) {
                        oauthError = errorJson[@"error"];
                    }
                    errorDetail = [NSString stringWithFormat:@" (%@: %@)",
                                   oauthError ?: @"unknown",
                                   errorJson[@"error_description"] ?: errorJson[@"sub_status"] ?: @""];
                }
            }
            tidal::logError([[NSString stringWithFormat:@"Token refresh HTTP %ld%@ (%@ client)",
                              (long)httpResponse.statusCode, errorDetail,
                              JLTidalClientKindLogName(clientKind)] UTF8String]);

            BOOL clientRefused = ([oauthError isEqualToString:@"invalid_client"] ||
                                  [oauthError isEqualToString:@"unauthorized_client"]) &&
                                 (httpResponse.statusCode == 400 || httpResponse.statusCode == 401);
            if (clientRefused && !isFallback) {
                [self postRefreshForSession:currentSession
                                 clientKind:[JLTidalPKCEAuth otherClientKind:clientKind]
                                 isFallback:YES
                                 completion:completion];
                return;
            }

            // The five codes TIDAL's Auth.md names as logout triggers. Anything
            // else -- including every 5xx and 429 -- stays recoverable.
            static NSSet<NSString *> *terminalErrors = nil;
            static dispatch_once_t terminalOnce;
            dispatch_once(&terminalOnce, ^{
                terminalErrors = [NSSet setWithArray:@[@"invalid_grant", @"unauthorized_client",
                                                       @"invalid_request", @"access_denied",
                                                       @"invalid_client"]];
            });
            BOOL terminal = oauthError && [terminalErrors containsObject:oauthError] &&
                            (httpResponse.statusCode == 400 || httpResponse.statusCode == 401);

            completion(nil, JLTidalError(terminal ? JLTidalErrorInvalidGrant : JLTidalErrorTokenRefreshFailed,
                [NSString stringWithFormat:@"HTTP %ld%@", (long)httpResponse.statusCode, errorDetail]));
            return;
        }

        NSError *jsonError;
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
        if (![json isKindOfClass:[NSDictionary class]]) json = nil;
        if (jsonError || !json) {
            completion(nil, JLTidalError(JLTidalErrorInvalidResponse, @"Invalid JSON response"));
            return;
        }

        // Parse refreshed token (handles refresh-token rotation)
        JLTidalSession *newSession = [JLTidalResponseParser sessionFromRefreshResponse:json
                                                                        currentSession:currentSession
                                                                            clientKind:clientKind];
        if (!newSession) {
            completion(nil, JLTidalError(JLTidalErrorInvalidResponse, @"Missing access token"));
            return;
        }
        if (isFallback) {
            tidal::logInfo([[NSString stringWithFormat:
                             @"Token refresh: the %@ client worked; the session refreshes with it from now on",
                             JLTidalClientKindLogName(clientKind)] UTF8String]);
        }
        // Transport only: the new session is handed to the completion.
        // AuthService persists it and pushes it back via -updateSession:.
        [[JLTidalRateLimiter shared] recordSuccess];
        tidal::logDebug([[NSString stringWithFormat:@"Token refreshed, expires in %.0fs",
                          [newSession.expiryDate timeIntervalSinceNow]] UTF8String]);
        completion(newSession, nil);
    }];

    [task resume];
}

#pragma mark - OAuth Browser Sign-in (PKCE)

// Classify a failed token-endpoint answer for the browser sign-in: only
// transport trouble, 429 and 5xx leave the code worth trying again. The
// detail names the OAuth error and numeric sub_status only: free-text
// error_description could echo the code back, and this goes to the log.
static NSError *JLTidalExchangeError(NSInteger status, NSData *data) {
    NSString *oauthError = nil;
    NSNumber *subStatus = nil;
    if (data.length > 0) {
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([json isKindOfClass:[NSDictionary class]]) {
            if ([json[@"error"] isKindOfClass:[NSString class]] &&
                ((NSString *)json[@"error"]).length <= 64) {
                oauthError = json[@"error"];
            }
            if ([json[@"sub_status"] isKindOfClass:[NSNumber class]]) subStatus = json[@"sub_status"];
        }
    }
    NSString *detail = [NSString stringWithFormat:@"HTTP %ld", (long)status];
    if (oauthError) detail = [detail stringByAppendingFormat:@", %@", oauthError];
    if (subStatus) detail = [detail stringByAppendingFormat:@" (%@)", subStatus];
    JLTidalErrorCode code;
    if (status == 429) {
        code = JLTidalErrorRateLimited;
    } else if (status >= 500) {
        code = JLTidalErrorServerError;
    } else {
        code = JLTidalErrorInvalidGrant;
    }
    return JLTidalError(code, detail);
}

- (void)exchangeAuthorizationCode:(NSString *)code
                        pkceState:(JLTidalPKCEState *)state
                       completion:(JLTidalSessionCompletion)completion {
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@%@",
                                       kTidalAuthBaseURL, kTidalTokenEndpoint]];

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    request.HTTPBody = JLTidalOAuthFormBody([JLTidalPKCEAuth exchangeFormFieldsForCode:code
                                                                                  state:state]);

    tidal::logInfo("Browser sign-in: exchanging the authorization code");

    NSURLSessionDataTask *task = [self.urlSession dataTaskWithRequest:request
                                                    completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) {
            tidal::logError([[NSString stringWithFormat:@"Browser sign-in: token request failed: %@",
                              error.localizedDescription] UTF8String]);
            completion(nil, JLTidalError(JLTidalErrorNetworkFailure, error.localizedDescription));
            return;
        }
        NSHTTPURLResponse *httpResponse = [response isKindOfClass:[NSHTTPURLResponse class]]
            ? (NSHTTPURLResponse *)response : nil;
        if (httpResponse.statusCode != 200) {
            NSError *exchangeError = JLTidalExchangeError(httpResponse.statusCode, data);
            tidal::logError([[NSString stringWithFormat:@"Browser sign-in: token exchange failed (%@)",
                              exchangeError.localizedDescription] UTF8String]);
            completion(nil, exchangeError);
            return;
        }

        NSDictionary *json = data.length
            ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (![json isKindOfClass:[NSDictionary class]]) json = nil;
        JLTidalSession *session = json
            ? [JLTidalResponseParser sessionFromTokenResponse:json clientKind:JLTidalClientKindPKCE]
            : nil;
        if (!session) {
            tidal::logError("Browser sign-in: token response had no tokens");
            completion(nil, JLTidalError(JLTidalErrorInvalidResponse, @"TIDAL's answer had no tokens"));
            return;
        }
        [[JLTidalRateLimiter shared] recordSuccess];

        if (session.userId.length > 0 && session.countryCode.length > 0) {
            completion(session, nil);
            return;
        }
        // python-tidal reads both from GET /sessions after the exchange.
        [self fetchSessionInfoForSession:session completion:completion];
    }];

    [task resume];
}

// GET /v1/sessions with the new token. It is not the API's session yet, so
// this goes around requestWithURL (which reads self.session).
- (void)fetchSessionInfoForSession:(JLTidalSession *)session
                        completion:(JLTidalSessionCompletion)completion {
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@/v1/sessions", kTidalAPIBaseURL]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"GET";
    [request setValue:[NSString stringWithFormat:@"Bearer %@", session.accessToken]
   forHTTPHeaderField:@"Authorization"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    tidal::logInfo("Browser sign-in: reading userId and countryCode from /v1/sessions");

    NSURLSessionDataTask *task = [self.urlSession dataTaskWithRequest:request
                                                    completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *httpResponse = [response isKindOfClass:[NSHTTPURLResponse class]]
            ? (NSHTTPURLResponse *)response : nil;
        id json = (!error && httpResponse.statusCode == 200 && data.length)
            ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        JLTidalSession *filled = [JLTidalResponseParser session:session byApplyingSessionsResponse:json];
        if (filled.userId.length == 0) {
            // Without a userId favourites and playlists cannot be addressed.
            NSString *why = error ? error.localizedDescription
                                  : [NSString stringWithFormat:@"HTTP %ld", (long)httpResponse.statusCode];
            tidal::logError([[NSString stringWithFormat:@"Browser sign-in: /v1/sessions gave no userId (%@)",
                              why] UTF8String]);
            completion(nil, JLTidalError(JLTidalErrorInvalidResponse,
                                         @"TIDAL did not say which account signed in"));
            return;
        }
        completion(filled, nil);
    }];
    [task resume];
}

#pragma mark - Track API

- (void)getPlaybackInfoForTrackID:(NSString *)trackID
                          quality:(JLTidalQuality)quality
                       completion:(JLTidalDataCompletion)completion {
    NSString *qualityStr = JLTidalQualityToString(quality);

    // immersiveaudio=false: for a track whose album also has a Dolby Atmos
    // edition, TIDAL otherwise answers with the immersive asset -- E-AC-3 or
    // AC-4, reported as audioQuality=LOW -- in place of the stereo master.
    // Every serious client opts out of it (music-assistant, tiddl, kodi).
    NSString *urlStr = [NSString stringWithFormat:
                        @"%@%@?audioquality=%@&playbackmode=STREAM&assetpresentation=FULL&immersiveaudio=false",
                        kTidalAPIBaseURL,
                        [NSString stringWithFormat:kTidalPlaybackInfoEndpoint, trackID],
                        qualityStr];

    NSURL *url = [NSURL URLWithString:urlStr];
    [self requestWithURL:url method:@"GET" body:nil completion:completion];
}

- (JLTidalRequestHandle *)getTrackMetadataForTrackID:(NSString *)trackID
                                          completion:(JLTidalDataCompletion)completion {
    NSString *urlStr = [NSString stringWithFormat:@"%@%@",
                        kTidalAPIBaseURL,
                        [NSString stringWithFormat:kTidalTrackMetadataEndpoint, trackID]];

    NSURL *url = [NSURL URLWithString:urlStr];
    return [self requestWithURL:url method:@"GET" body:nil completion:completion];
}

- (JLTidalRequestHandle *)getTrackRadioForTrackID:(NSString *)trackID
                                            limit:(NSInteger)limit
                                       completion:(JLTidalTracksCompletion)completion {
    if (!trackID.length) {
        completion(@[], nil);
        return nil;
    }

    NSString *urlStr = [NSString stringWithFormat:@"%@%@?limit=%ld",
                        kTidalAPIBaseURL,
                        [NSString stringWithFormat:kTidalTrackRadioEndpoint, trackID],
                        (long)limit];

    NSURL *url = [NSURL URLWithString:urlStr];

    return [self requestWithURL:url method:@"GET" body:nil completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }

        NSArray<JLTidalTrack *> *tracks =
            [JLTidalResponseParser tracksFromItems:json[@"items"]];
        tidal::logDebug([[NSString stringWithFormat:@"Radio of track %@ has %lu tracks",
                          trackID, (unsigned long)tracks.count] UTF8String]);
        completion(tracks, nil);
    }];
}

#pragma mark - Search API

- (JLTidalRequestHandle *)searchTracksWithQuery:(NSString *)query
                                          limit:(NSInteger)limit
                                         offset:(NSInteger)offset
                                     completion:(JLTidalTracksCompletion)completion {
    if (!query.length) {
        completion(@[], nil);
        return nil;
    }
    return [self searchWithQuery:query kinds:JLTidalSearchKindTracks limit:limit offset:offset
                      completion:^(JLTidalSearchResults *results, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        tidal::logDebug([[NSString stringWithFormat:@"Search returned %lu tracks",
                          (unsigned long)results.tracks.count] UTF8String]);
        completion(results.tracks, nil);
    }];
}

- (JLTidalRequestHandle *)searchAlbumsWithQuery:(NSString *)query
                                          limit:(NSInteger)limit
                                         offset:(NSInteger)offset
                                     completion:(JLTidalAlbumsCompletion)completion {
    if (!query.length) {
        completion(@[], nil);
        return nil;
    }
    return [self searchWithQuery:query kinds:JLTidalSearchKindAlbums limit:limit offset:offset
                      completion:^(JLTidalSearchResults *results, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        tidal::logDebug([[NSString stringWithFormat:@"Album search returned %lu results",
                          (unsigned long)results.albums.count] UTF8String]);
        completion(results.albums, nil);
    }];
}

- (JLTidalRequestHandle *)searchArtistsWithQuery:(NSString *)query
                                           limit:(NSInteger)limit
                                          offset:(NSInteger)offset
                                      completion:(JLTidalArtistsCompletion)completion {
    if (!query.length) {
        completion(@[], nil);
        return nil;
    }
    return [self searchWithQuery:query kinds:JLTidalSearchKindArtists limit:limit offset:offset
                      completion:^(JLTidalSearchResults *results, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        tidal::logDebug([[NSString stringWithFormat:@"Artist search returned %lu results",
                          (unsigned long)results.artists.count] UTF8String]);
        completion(results.artists, nil);
    }];
}

- (JLTidalRequestHandle *)searchWithQuery:(NSString *)query
                                    kinds:(JLTidalSearchKinds)kinds
                                    limit:(NSInteger)limit
                                   offset:(NSInteger)offset
                               completion:(JLTidalSearchResultsCompletion)completion {
    // The per-kind methods have always answered an empty query with an empty
    // list and no request; no kinds at all is the same non-question.
    if (!query.length || JLTidalSearchKindCount(kinds) == 0) {
        completion([JLTidalSearchResults emptyResultsForKinds:kinds], nil);
        return nil;
    }

    NSURL *url = [NSURL URLWithString:JLTidalSearchURLString(kTidalAPIBaseURL,
                                                             JLTidalQueryValueEncode(query),
                                                             kinds, limit, offset)];

    return [self requestWithURL:url method:@"GET" body:nil completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        JLTidalSearchResults *results = [JLTidalSearchResults resultsFromResponse:json kinds:kinds];
        [self noteAlbums:results.albums];
        completion(results, nil);
    }];
}

#pragma mark - Album API

- (void)noteAlbums:(NSArray<JLTidalAlbum *> *)albums {
    JLTidalAlbumNoter noter = self.albumNoter;
    if (noter && albums.count > 0) noter(albums);
}

- (JLTidalRequestHandle *)getAlbumForAlbumID:(NSString *)albumID
                                  completion:(JLTidalAlbumCompletion)completion {
    if (!albumID.length) {
        completion(nil, JLTidalError(JLTidalErrorInvalidResponse, @"No album ID"));
        return nil;
    }

    NSString *urlStr = [NSString stringWithFormat:@"%@/v1/albums/%@", kTidalAPIBaseURL, albumID];
    NSURL *url = [NSURL URLWithString:urlStr];
    if (!url) {
        completion(nil, JLTidalError(JLTidalErrorInvalidURL, @"Invalid album ID"));
        return nil;
    }

    return [self requestWithURL:url method:@"GET" body:nil completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        JLTidalAlbum *album = [[JLTidalAlbum alloc] initWithDictionary:json];
        if (!album) {
            completion(nil, JLTidalError(JLTidalErrorInvalidResponse, @"Album response has no id"));
            return;
        }
        [self noteAlbums:@[album]];
        completion(album, nil);
    }];
}

- (JLTidalRequestHandle *)getAlbumTracksForAlbumID:(NSString *)albumID
                                             limit:(NSInteger)limit
                                            offset:(NSInteger)offset
                                        completion:(JLTidalTracksCompletion)completion {
    if (!albumID.length) {
        completion(@[], nil);
        return nil;
    }
    return [self getAlbumTrackPageForAlbumID:albumID limit:limit offset:offset strict:NO
                                  completion:^(JLTidalListingPage *page, NSError *error) {
        completion(page.entries, error);
    }];
}

- (JLTidalRequestHandle *)getAlbumTrackPageForAlbumID:(NSString *)albumID
                                                limit:(NSInteger)limit
                                               offset:(NSInteger)offset
                                               strict:(BOOL)strict
                                           completion:(JLTidalListingPageCompletion)completion {
    NSString *urlStr = [NSString stringWithFormat:@"%@/v1/albums/%@/tracks?limit=%ld&offset=%ld",
                        kTidalAPIBaseURL, albumID, (long)limit, (long)offset];

    NSURL *url = [NSURL URLWithString:urlStr];

    return [self requestWithURL:url method:@"GET" body:nil completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }

        JLTidalListingPage *page = [JLTidalResponseParser trackPageFromResponse:json strict:strict];
        tidal::logDebug([[NSString stringWithFormat:@"Album %@ page at %ld: %lu tracks",
                          albumID, (long)offset, (unsigned long)page.entries.count] UTF8String]);
        completion(page, nil);
    }];
}

// A box set runs past 100 tracks, and a single page silently truncated it in
// browse, add, import and favourite-album sync -- while the sync report showed
// the album's true numberOfTracks. Paginate like every other collection.
- (JLTidalOperationHandle *)getAlbumTracksForAlbumID:(NSString *)albumID
                                          completion:(JLTidalTracksCompletion)completion {
    return [self getAllAlbumTracksForAlbumID:albumID strict:NO completion:completion];
}

- (JLTidalOperationHandle *)getCompleteAlbumTracksForAlbumID:(NSString *)albumID
                                                  completion:(JLTidalTracksCompletion)completion {
    return [self getAllAlbumTracksForAlbumID:albumID strict:YES completion:completion];
}

- (JLTidalOperationHandle *)getAllAlbumTracksForAlbumID:(NSString *)albumID
                                                 strict:(BOOL)strict
                                             completion:(JLTidalTracksCompletion)completion {
    if (!albumID.length) {
        completion(@[], nil);
        JLTidalOperationHandle *done = [[JLTidalOperationHandle alloc] init];
        [done finishAsCancelled:NULL];
        return done;
    }

    JLTidalPageFetch pageFetch = ^id<JLTidalCancellable>(NSInteger limit, NSInteger offset,
                                                        JLTidalListingPageCompletion pageCompletion) {
        return [self getAlbumTrackPageForAlbumID:albumID limit:limit offset:offset strict:strict
                                      completion:pageCompletion];
    };

    return [self fetchAllPagesWithLimit:100
                            description:[NSString stringWithFormat:@"album %@ tracks", albumID]
                                 strict:strict
                              pageFetch:pageFetch
                             completion:^(NSArray *tracks, NSError *error) {
        completion((NSArray<JLTidalTrack *> *)tracks, error);
    }];
}

#pragma mark - Artist API

- (JLTidalRequestHandle *)getArtistTopTracksForArtistID:(NSString *)artistID
                                                  limit:(NSInteger)limit
                                             completion:(JLTidalTracksCompletion)completion {
    if (!artistID.length) {
        completion(@[], nil);
        return nil;
    }

    NSString *urlStr = [NSString stringWithFormat:@"%@/v1/artists/%@/toptracks?limit=%ld",
                        kTidalAPIBaseURL, artistID, (long)limit];

    NSURL *url = [NSURL URLWithString:urlStr];

    return [self requestWithURL:url method:@"GET" body:nil completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }

        NSArray<JLTidalTrack *> *tracks =
            [JLTidalResponseParser tracksFromItems:json[@"items"]];
        tidal::logDebug([[NSString stringWithFormat:@"Artist %@ has %lu top tracks",
                          artistID, (unsigned long)tracks.count] UTF8String]);
        completion(tracks, nil);
    }];
}

- (void)getArtistAlbumsForArtistID:(NSString *)artistID
                             limit:(NSInteger)limit
                        completion:(JLTidalAlbumsCompletion)completion {
    if (!artistID.length) {
        completion(@[], nil);
        return;
    }

    // Without an explicit filter this endpoint lists full albums only, so an
    // artist with nothing but EPs or singles read as "no albums" and fell
    // through to top tracks. Fetch the default listing plus EPSANDSINGLES and
    // COMPILATIONS, then merge by album id, keeping first-seen order.
    NSArray<NSString *> *filters = @[@"", @"EPSANDSINGLES", @"COMPILATIONS"];
    NSMutableArray<JLTidalAlbum *> *merged = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    dispatch_group_t group = dispatch_group_create();
    dispatch_queue_t mergeQueue = dispatch_queue_create("com.foobar2000.tidal.artistalbums", DISPATCH_QUEUE_SERIAL);
    __block NSError *firstError = nil;

    for (NSString *filter in filters) {
        NSString *urlStr = filter.length > 0
            ? [NSString stringWithFormat:@"%@/v1/artists/%@/albums?limit=%ld&filter=%@",
               kTidalAPIBaseURL, artistID, (long)limit, filter]
            : [NSString stringWithFormat:@"%@/v1/artists/%@/albums?limit=%ld",
               kTidalAPIBaseURL, artistID, (long)limit];
        NSURL *url = [NSURL URLWithString:urlStr];

        dispatch_group_enter(group);
        [self requestWithURL:url method:@"GET" body:nil completion:^(NSDictionary *json, NSError *error) {
            NSArray<JLTidalAlbum *> *albums = error
                ? @[]
                : [JLTidalResponseParser albumsFromItems:json[@"items"]];
            [self noteAlbums:albums];
            dispatch_async(mergeQueue, ^{
                // Only the unfiltered listing failing is worth reporting: the
                // filtered ones are extras, and older accounts may not have them.
                if (error && filter.length == 0 && !firstError) firstError = error;
                for (JLTidalAlbum *album in albums) {
                    if (album.albumID.length && ![seen containsObject:album.albumID]) {
                        [seen addObject:album.albumID];
                        [merged addObject:album];
                    }
                }
                dispatch_group_leave(group);
            });
        }];
    }

    dispatch_group_notify(group, mergeQueue, ^{
        if (firstError && merged.count == 0) {
            completion(nil, firstError);
            return;
        }
        tidal::logDebug([[NSString stringWithFormat:@"Artist %@ has %lu releases (albums + EPs/singles + compilations)",
                          artistID, (unsigned long)merged.count] UTF8String]);
        completion([merged copy], nil);
    });
}

#pragma mark - Favorites API

- (void)getFavoriteTracksWithLimit:(NSInteger)limit
                            offset:(NSInteger)offset
                        completion:(JLTidalTracksCompletion)completion {
    [self getFavoriteTrackPageWithLimit:limit offset:offset strict:NO
                             completion:^(JLTidalListingPage *page, NSError *error) {
        completion(page.entries, error);
    }];
}

- (void)getFavoriteTrackPageWithLimit:(NSInteger)limit
                               offset:(NSInteger)offset
                               strict:(BOOL)strict
                           completion:(JLTidalListingPageCompletion)completion {
    NSString *userId = self.session.userId;
    if (!userId.length) {
        completion(nil, JLTidalError(JLTidalErrorNotAuthenticated, @"No user ID available"));
        return;
    }

    NSString *urlStr = [NSString stringWithFormat:@"%@/v1/users/%@/favorites/tracks?limit=%ld&offset=%ld",
                        kTidalAPIBaseURL, userId, (long)limit, (long)offset];

    NSURL *url = [NSURL URLWithString:urlStr];

    [self requestWithURL:url method:@"GET" body:nil completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }

        JLTidalListingPage *page = [JLTidalResponseParser trackPageFromResponse:json strict:strict];
        tidal::logDebug([[NSString stringWithFormat:@"Got %lu favorite tracks",
                          (unsigned long)page.entries.count] UTF8String]);
        completion(page, nil);
    }];
}

- (void)getAllFavoriteTracksWithCompletion:(JLTidalTracksCompletion)completion {
    JLTidalPageFetch pageFetch = ^id<JLTidalCancellable>(NSInteger limit, NSInteger offset,
                                                        JLTidalListingPageCompletion pageCompletion) {
        [self getFavoriteTrackPageWithLimit:limit offset:offset strict:YES completion:pageCompletion];
        return nil;
    };

    [self fetchAllPagesWithLimit:200
                     description:@"favorite tracks"
                          strict:YES
                       pageFetch:pageFetch
                      completion:^(NSArray *tracks, NSError *error) {
        completion((NSArray<JLTidalTrack *> *)tracks, error);
    }];
}

- (void)getFavoriteAlbumsWithLimit:(NSInteger)limit
                            offset:(NSInteger)offset
                        completion:(JLTidalAlbumsCompletion)completion {
    [self getFavoriteAlbumPageWithLimit:limit offset:offset strict:NO
                             completion:^(JLTidalListingPage *page, NSError *error) {
        completion(page.entries, error);
    }];
}

- (void)getFavoriteAlbumPageWithLimit:(NSInteger)limit
                               offset:(NSInteger)offset
                               strict:(BOOL)strict
                           completion:(JLTidalListingPageCompletion)completion {
    NSString *userId = self.session.userId;
    if (!userId.length) {
        completion(nil, JLTidalError(JLTidalErrorNotAuthenticated, @"No user ID available"));
        return;
    }

    NSString *urlStr = [NSString stringWithFormat:@"%@/v1/users/%@/favorites/albums?limit=%ld&offset=%ld",
                        kTidalAPIBaseURL, userId, (long)limit, (long)offset];

    NSURL *url = [NSURL URLWithString:urlStr];

    [self requestWithURL:url method:@"GET" body:nil completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }

        JLTidalListingPage *page = [JLTidalResponseParser albumPageFromResponse:json strict:strict];
        [self noteAlbums:page.entries ?: @[]];
        tidal::logDebug([[NSString stringWithFormat:@"Got %lu favorite albums",
                          (unsigned long)page.entries.count] UTF8String]);
        completion(page, nil);
    }];
}

- (void)getAllFavoriteAlbumsWithCompletion:(JLTidalAlbumsCompletion)completion {
    JLTidalPageFetch pageFetch = ^id<JLTidalCancellable>(NSInteger limit, NSInteger offset,
                                                        JLTidalListingPageCompletion pageCompletion) {
        [self getFavoriteAlbumPageWithLimit:limit offset:offset strict:YES completion:pageCompletion];
        return nil;
    };

    [self fetchAllPagesWithLimit:100
                     description:@"favorite albums"
                          strict:YES
                       pageFetch:pageFetch
                      completion:^(NSArray *albums, NSError *error) {
        completion((NSArray<JLTidalAlbum *> *)albums, error);
    }];
}

- (void)addTrackToFavorites:(NSString *)trackID
                 completion:(JLTidalBoolCompletion)completion {
    NSString *userId = self.session.userId;
    if (!userId.length) {
        completion(NO, JLTidalError(JLTidalErrorNotAuthenticated, @"No user ID available"));
        return;
    }

    NSString *urlStr = [NSString stringWithFormat:@"%@/v1/users/%@/favorites/tracks",
                        kTidalAPIBaseURL, userId];

    NSURL *url = [NSURL URLWithString:urlStr];

    [self requestWithURL:url method:@"POST" body:@{@"trackIds": trackID} formEncoded:YES headers:nil
              completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            // 200 or 201 both indicate success; some errors may still be "already favorited"
            completion(NO, error);
        } else {
            tidal::logDebug([[NSString stringWithFormat:@"Added track %@ to favorites", trackID] UTF8String]);
            completion(YES, nil);
        }
    }];
}

- (void)removeTrackFromFavorites:(NSString *)trackID
                      completion:(JLTidalBoolCompletion)completion {
    NSString *userId = self.session.userId;
    if (!userId.length) {
        completion(NO, JLTidalError(JLTidalErrorNotAuthenticated, @"No user ID available"));
        return;
    }

    NSString *urlStr = [NSString stringWithFormat:@"%@/v1/users/%@/favorites/tracks/%@",
                        kTidalAPIBaseURL, userId, trackID];

    NSURL *url = [NSURL URLWithString:urlStr];

    [self requestWithURL:url method:@"DELETE" body:nil completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(NO, error);
        } else {
            tidal::logDebug([[NSString stringWithFormat:@"Removed track %@ from favorites", trackID] UTF8String]);
            completion(YES, nil);
        }
    }];
}

#pragma mark - Playlists API

- (void)getUserPlaylistsWithCompletion:(JLTidalPlaylistsCompletion)completion {
    [self getUserPlaylistsIsRetry:NO completion:completion];
}

- (void)getUserPlaylistsIsRetry:(BOOL)isRetry completion:(JLTidalPlaylistsCompletion)completion {
    NSString *userId = self.session.userId;
    if (!userId.length) {
        completion(nil, JLTidalError(JLTidalErrorNotAuthenticated, @"No user ID available"));
        return;
    }

    // Set by one page after another, read when the last one is in.
    __block NSInteger received = 0;
    __block NSInteger total = -1;
    JLTidalPageFetch pageFetch = ^id<JLTidalCancellable>(NSInteger limit, NSInteger offset,
                                                        JLTidalListingPageCompletion pageCompletion) {
        NSString *urlStr = [NSString stringWithFormat:@"%@/v1/users/%@/playlists?limit=%ld&offset=%ld",
                            kTidalAPIBaseURL, userId, (long)limit, (long)offset];
        return [self requestWithURL:[NSURL URLWithString:urlStr] method:@"GET" body:nil
                         completion:^(NSDictionary *json, NSError *error) {
            if (error) {
                pageCompletion(nil, error);
                return;
            }
            JLTidalListingPage *page = [JLTidalResponseParser playlistPageFromResponse:json strict:YES];
            received = offset + page.itemCount;
            if (page.total >= 0) total = page.total;
            pageCompletion(page, nil);
        }];
    };

    [self fetchAllPagesWithLimit:50
                     description:@"user playlists"
                          strict:NO
                       pageFetch:pageFetch
                      completion:^(NSArray *playlists, NSError *error) {
        // Also an empty list without a total: nothing says it is complete.
        if (!error && (received < total || (received == 0 && total < 0) ||
                       [NSSet setWithArray:[playlists valueForKey:@"playlistUUID"]].count != playlists.count)) {
            // A playlist added or removed meanwhile shifts the pages.
            if (!isRetry) {
                tidal::logInfo("The playlist listing changed while it was read; reading it again");
                [self getUserPlaylistsIsRetry:YES completion:completion];
                return;
            }
            completion(nil, JLTidalError(JLTidalErrorInvalidResponse,
                @"TIDAL's playlist listing is incomplete; try again"));
            return;
        }
        if (!error) {
            tidal::logDebug([[NSString stringWithFormat:@"Got %lu playlists",
                              (unsigned long)playlists.count] UTF8String]);
        }
        completion((NSArray<JLTidalPlaylist *> *)playlists, error);
    }];
}

- (JLTidalRequestHandle *)getPlaylistTracksForPlaylistID:(NSString *)playlistUUID
                                                   limit:(NSInteger)limit
                                                  offset:(NSInteger)offset
                                              completion:(JLTidalTracksCompletion)completion {
    if (!playlistUUID.length) {
        completion(@[], nil);
        return nil;
    }
    return [self getPlaylistTrackPageForPlaylistID:playlistUUID limit:limit offset:offset strict:NO
                                        completion:^(JLTidalListingPage *page, NSError *error) {
        completion(page.entries, error);
    }];
}

- (JLTidalRequestHandle *)getPlaylistTrackPageForPlaylistID:(NSString *)playlistUUID
                                                      limit:(NSInteger)limit
                                                     offset:(NSInteger)offset
                                                     strict:(BOOL)strict
                                                 completion:(JLTidalListingPageCompletion)completion {
    NSString *urlStr = [NSString stringWithFormat:@"%@/v1/playlists/%@/tracks?limit=%ld&offset=%ld",
                        kTidalAPIBaseURL, playlistUUID, (long)limit, (long)offset];

    NSURL *url = [NSURL URLWithString:urlStr];

    return [self requestWithURL:url method:@"GET" body:nil completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }

        JLTidalListingPage *page = [JLTidalResponseParser trackPageFromResponse:json strict:strict];
        tidal::logDebug([[NSString stringWithFormat:@"Playlist %@ page at %ld: %lu tracks",
                          playlistUUID, (long)offset, (unsigned long)page.entries.count] UTF8String]);
        completion(page, nil);
    }];
}

- (JLTidalOperationHandle *)getAllPlaylistTracksForPlaylistID:(NSString *)playlistUUID
                                                   completion:(JLTidalTracksCompletion)completion {
    return [self getAllPlaylistTracksForPlaylistID:playlistUUID strict:NO completion:completion];
}

- (JLTidalOperationHandle *)getCompletePlaylistTracksForPlaylistID:(NSString *)playlistUUID
                                                        completion:(JLTidalTracksCompletion)completion {
    return [self getAllPlaylistTracksForPlaylistID:playlistUUID strict:YES completion:completion];
}

- (JLTidalOperationHandle *)getAllPlaylistTracksForPlaylistID:(NSString *)playlistUUID
                                                       strict:(BOOL)strict
                                                   completion:(JLTidalTracksCompletion)completion {
    if (!playlistUUID.length) {
        completion(@[], nil);
        JLTidalOperationHandle *done = [[JLTidalOperationHandle alloc] init];
        [done finishAsCancelled:NULL];
        return done;
    }

    JLTidalPageFetch pageFetch = ^id<JLTidalCancellable>(NSInteger limit, NSInteger offset,
                                                        JLTidalListingPageCompletion pageCompletion) {
        return [self getPlaylistTrackPageForPlaylistID:playlistUUID limit:limit offset:offset strict:strict
                                            completion:pageCompletion];
    };

    return [self fetchAllPagesWithLimit:200
                            description:[NSString stringWithFormat:@"playlist %@ tracks", playlistUUID]
                                 strict:strict
                              pageFetch:pageFetch
                             completion:^(NSArray *tracks, NSError *error) {
        completion((NSArray<JLTidalTrack *> *)tracks, error);
    }];
}

- (void)createPlaylistWithTitle:(NSString *)title
                    description:(NSString *)description
                     completion:(JLTidalPlaylistCompletion)completion {
    NSString *userId = self.session.userId;
    if (!userId.length) {
        completion(nil, JLTidalError(JLTidalErrorNotAuthenticated, @"No user ID available"));
        return;
    }

    NSString *urlStr = [NSString stringWithFormat:@"%@/v1/users/%@/playlists",
                        kTidalAPIBaseURL, userId];
    NSURL *url = [NSURL URLWithString:urlStr];

    NSMutableDictionary *body = [NSMutableDictionary dictionary];
    body[@"title"] = title ?: @"Untitled";
    if (description.length > 0) {
        body[@"description"] = description;
    }

    [self requestWithURL:url method:@"POST" body:body formEncoded:YES headers:nil
              completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }

        JLTidalPlaylist *playlist = [[JLTidalPlaylist alloc] initWithDictionary:json];
        if (!playlist) {
            completion(nil, JLTidalError(JLTidalErrorInvalidResponse,
                @"TIDAL's answer does not name the new playlist; check on TIDAL whether it was created"));
            return;
        }
        tidal::logDebug([[NSString stringWithFormat:@"Created playlist: %@ (%@)",
                          playlist.title, playlist.playlistUUID] UTF8String]);
        completion(playlist, nil);
    }];
}

- (void)addTrackIDs:(NSArray<NSString *> *)trackIDs
       toPlaylistID:(NSString *)playlistUUID
               etag:(NSString *)etag
         completion:(JLTidalBoolCompletion)completion {
    if (!playlistUUID.length || trackIDs.count == 0) {
        completion(NO, JLTidalError(JLTidalErrorInvalidURL, @"Missing playlist UUID or track IDs"));
        return;
    }

    NSString *urlStr = [NSString stringWithFormat:@"%@/v1/playlists/%@/items",
                        kTidalAPIBaseURL, playlistUUID];
    NSURL *url = [NSURL URLWithString:urlStr];

    NSDictionary *body = @{
        @"trackIds": [trackIDs componentsJoinedByString:@","],
        @"onArtifactNotFound": @"SKIP",
        @"onDupes": @"SKIP"
    };

    NSDictionary *headers = etag.length > 0 ? @{@"If-None-Match": etag} : nil;

    [self requestWithURL:url method:@"POST" body:body formEncoded:YES headers:headers
              completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(NO, error);
        } else {
            tidal::logDebug([[NSString stringWithFormat:@"Added %lu tracks to playlist %@",
                              (unsigned long)trackIDs.count, playlistUUID] UTF8String]);
            completion(YES, nil);
        }
    }];
}

- (void)removeTrackAtIndices:(NSIndexSet *)indices
              fromPlaylistID:(NSString *)playlistUUID
                        etag:(NSString *)etag
                  completion:(JLTidalBoolCompletion)completion {
    if (!playlistUUID.length || indices.count == 0) {
        completion(NO, JLTidalError(JLTidalErrorInvalidURL, @"Missing playlist UUID or indices"));
        return;
    }

    // Build comma-separated index string
    NSMutableArray<NSString *> *indexStrings = [NSMutableArray array];
    [indices enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
        [indexStrings addObject:[NSString stringWithFormat:@"%lu", (unsigned long)idx]];
    }];
    NSString *indicesStr = [indexStrings componentsJoinedByString:@","];

    NSString *urlStr = [NSString stringWithFormat:@"%@/v1/playlists/%@/items/%@",
                        kTidalAPIBaseURL, playlistUUID, indicesStr];
    NSURL *url = [NSURL URLWithString:urlStr];

    NSDictionary *headers = etag.length > 0 ? @{@"If-None-Match": etag} : nil;

    [self requestWithURL:url method:@"DELETE" body:nil headers:headers completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(NO, error);
        } else {
            tidal::logDebug([[NSString stringWithFormat:@"Removed %lu tracks from playlist %@",
                              (unsigned long)indices.count, playlistUUID] UTF8String]);
            completion(YES, nil);
        }
    }];
}

- (void)deletePlaylistWithID:(NSString *)playlistUUID
                  completion:(JLTidalBoolCompletion)completion {
    if (!playlistUUID.length) {
        completion(NO, JLTidalError(JLTidalErrorInvalidURL, @"Missing playlist UUID"));
        return;
    }

    NSString *urlStr = [NSString stringWithFormat:@"%@/v1/playlists/%@",
                        kTidalAPIBaseURL, playlistUUID];
    NSURL *url = [NSURL URLWithString:urlStr];

    [self requestWithURL:url method:@"DELETE" body:nil completion:^(NSDictionary *json, NSError *error) {
        if (error) {
            completion(NO, error);
        } else {
            tidal::logDebug([[NSString stringWithFormat:@"Deleted playlist %@", playlistUUID] UTF8String]);
            completion(YES, nil);
        }
    }];
}

- (void)getPlaylistETagForID:(NSString *)playlistUUID
                  completion:(JLTidalETagCompletion)completion {
    if (!playlistUUID.length) {
        completion(nil, JLTidalError(JLTidalErrorInvalidURL, @"Missing playlist UUID"));
        return;
    }

    NSString *urlStr = [NSString stringWithFormat:@"%@/v1/playlists/%@",
                        kTidalAPIBaseURL, playlistUUID];
    NSURL *url = [NSURL URLWithString:urlStr];

    // Routed through the shared pipeline so the probe inherits token refresh,
    // rate limiting, countryCode injection, bounded retry and status mapping.
    // It used to be a hand-rolled NSURLSession request that mapped every
    // non-200 -- 401, 429 and 5xx alike -- to a generic "HTTP %ld", and it runs
    // immediately after a side-effecting createPlaylist.
    [self requestWithURL:url method:@"GET" body:nil headers:nil
       headersCompletion:^(NSDictionary *json, NSDictionary *responseHeaders, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }

        NSString *etag = responseHeaders[@"ETag"] ?: responseHeaders[@"etag"];
        if (!etag.length) {
            completion(nil, JLTidalError(JLTidalErrorInvalidResponse, @"No ETag in response"));
            return;
        }

        tidal::logDebug([[NSString stringWithFormat:@"ETag for playlist %@: %@",
                          playlistUUID, etag] UTF8String]);
        completion(etag, nil);
    }];
}

- (void)getPlaylistFolderTreeWithCompletion:(JLTidalFolderTreeCompletion)completion {
    // One listing per folder level: the root with includeOnly=FOLDER (root
    // playlists need no path), then each folder with no includeOnly, so its
    // subfolders and playlists both come back. Cursor paging follows the
    // response's "cursor"; sending it back as "cursor=" is unverified live,
    // and the walker fails the fetch if the cursor does not advance.
    // api.tidal.com, never listen.tidal.com: the latter redirects and
    // NSURLSession drops the Authorization header on the way.
    JLTidalFolderPageFetch fetch = ^(NSString *folderID, BOOL foldersOnly, NSString *cursor,
                                     JLTidalFolderPageCompletion pageCompletion) {
        NSMutableString *urlStr = [NSMutableString stringWithFormat:
                                   @"%@/my-collection/playlists/folders?folderId=%@",
                                   kTidalAPIv2BaseURL, JLTidalQueryValueEncode(folderID)];
        if (foldersOnly) [urlStr appendString:@"&includeOnly=FOLDER"];
        [urlStr appendString:@"&limit=50"];
        if (cursor.length > 0) {
            [urlStr appendFormat:@"&cursor=%@", JLTidalQueryValueEncode(cursor)];
        }
        [self requestWithURL:[NSURL URLWithString:urlStr] method:@"GET" body:nil
                  completion:^(NSDictionary *json, NSError *error) {
            pageCompletion(json, error);
        }];
    };

    [JLTidalFolderTreeWalker walkWithFetch:fetch
                                completion:^(JLTidalFolderTree *tree, NSError *error) {
        if (error) {
            completion(nil, error);
            return;
        }
        tidal::logDebug([[NSString stringWithFormat:@"Got %lu top-level playlist folders in %ld request(s)",
                          (unsigned long)tree.folders.count, (long)tree.requestCount] UTF8String]);
        completion(tree, nil);
    }];
}

- (void)getTrackByISRC:(NSString *)isrc
            completion:(JLTidalTracksCompletion)completion {
    if (!isrc.length) {
        completion(@[], nil);
        return;
    }

    // The official endpoint filters by ISRC directly. Free-text search over a
    // relevance ranking was never a reliable lookup: with limit=5 a real match
    // ranked sixth was simply dropped, and push sync then omitted the track
    // while reporting success. Search stays as a fallback for the case where
    // this client is not entitled to the v2 API.
    NSString *countryCode = self.session.countryCode ?: @"US";
    NSString *v2URLStr = [NSString stringWithFormat:
                          @"%@/tracks?countryCode=%@&filter%%5Bisrc%%5D=%@",
                          kTidalOpenAPIBaseURL,
                          JLTidalQueryValueEncode(countryCode),
                          JLTidalQueryValueEncode(isrc)];
    NSURL *v2URL = [NSURL URLWithString:v2URLStr];

    [self requestWithURL:v2URL method:@"GET" body:nil
                 headers:@{@"Accept": @"application/vnd.api+json"}
              completion:^(NSDictionary *json, NSError *error) {
        if (!error) {
            NSArray<NSString *> *ids = [JLTidalResponseParser trackIDsFromJSONAPIData:json[@"data"]];
            if (ids.count > 0) {
                tidal::logDebug([[NSString stringWithFormat:@"ISRC %@: %lu match(es) via filter[isrc]",
                                  isrc, (unsigned long)ids.count] UTF8String]);
                [self getTrackMetadataForTrackID:ids.firstObject
                                      completion:^(NSDictionary *trackJson, NSError *metaError) {
                    if (metaError || !trackJson) {
                        completion(@[], nil);
                        return;
                    }
                    JLTidalTrack *track = [[JLTidalTrack alloc] initWithDictionary:trackJson];
                    completion(track.trackID.length ? @[track] : @[], nil);
                }];
                return;
            }
            tidal::logDebug([[NSString stringWithFormat:@"ISRC %@: no filter[isrc] match", isrc] UTF8String]);
            completion(@[], nil);
            return;
        }

        tidal::logDebug([[NSString stringWithFormat:
                          @"ISRC %@: filter[isrc] unavailable (%@), falling back to search",
                          isrc, error.localizedDescription] UTF8String]);

        NSString *urlStr = [NSString stringWithFormat:@"%@/v1/search/tracks?query=%@&limit=25",
                            kTidalAPIBaseURL,
                            JLTidalQueryValueEncode(isrc)];
        NSURL *url = [NSURL URLWithString:urlStr];

        [self requestWithURL:url method:@"GET" body:nil completion:^(NSDictionary *json2, NSError *searchError) {
            if (searchError) {
                completion(nil, searchError);
                return;
            }
            NSArray<JLTidalTrack *> *matches =
                [JLTidalResponseParser tracksFromItems:json2[@"items"] matchingISRC:isrc];
            tidal::logDebug([[NSString stringWithFormat:@"ISRC lookup %@: %lu matches via search",
                              isrc, (unsigned long)matches.count] UTF8String]);
            completion(matches, nil);
        }];
    }];
}

- (void)cancelAllRequests {
    [self.urlSession invalidateAndCancel];
    tidal::logDebug("API session invalidated");
}

#pragma mark - Generic Request

// Ceiling on requests in flight at once. Push apply, favourite-album fill and
// the browser's favourite mutations all loop one request per item with no
// pacing of their own, and the reactive limiter only engages after a 429 has
// already landed -- which is not retried, so one 429 could fail a whole push
// after some playlists had already been created remotely. Other clients pace
// similarly (music-assistant 4/s, strawberry 3 per queue).
static const long kMaxInFlightRequests = 4;

// SimPlaylist's search source (-sourceClient) has a gate of its own, so a
// keystroke's search or a resolve never waits behind the browser, lookups,
// the album store, sync or the decoder (shared/jl_source_api.h: "never behind
// its browser UI's jobs"). Two: a search and a resolve at once.
static const long kMaxInFlightSourceRequests = 2;

// A ceiling on requests in flight, and its slots taken and not yet given back
// (tests read those through +requestSlotsInUse and +sourceRequestSlotsInUse; a
// leak would show there before it deadlocks the gate).
struct JLTidalRequestGate {
    explicit JLTidalRequestGate(long slots) : semaphore(dispatch_semaphore_create(slots)) {}
    dispatch_semaphore_t semaphore;
    std::atomic<long> inUse{0};
};

// Both never destroyed: a request may give its slot back while the process
// exits.
static JLTidalRequestGate *sharedRequestGate(void) {
    static JLTidalRequestGate *gate = new JLTidalRequestGate(kMaxInFlightRequests);
    return gate;
}

static JLTidalRequestGate *sourceRequestGate(void) {
    static JLTidalRequestGate *gate = new JLTidalRequestGate(kMaxInFlightSourceRequests);
    return gate;
}

+ (NSInteger)requestSlotsInUse {
    return (NSInteger)sharedRequestGate()->inUse.load();
}

+ (NSInteger)sourceRequestSlotsInUse {
    return (NSInteger)sourceRequestGate()->inUse.load();
}

- (JLTidalRequestHandle *)requestWithURL:(NSURL *)url
                                  method:(NSString *)method
                                    body:(NSDictionary *)body
                              completion:(JLTidalDataCompletion)completion {
    return [self requestWithURL:url method:method body:body headers:nil completion:completion];
}

- (JLTidalRequestHandle *)requestWithURL:(NSURL *)url
                                  method:(NSString *)method
                                    body:(NSDictionary *)body
                                 headers:(NSDictionary<NSString *, NSString *> *)extraHeaders
                              completion:(JLTidalDataCompletion)completion {
    return [self requestWithURL:url method:method body:body formEncoded:NO headers:extraHeaders
                     completion:completion];
}

- (JLTidalRequestHandle *)requestWithURL:(NSURL *)url
                                  method:(NSString *)method
                                    body:(NSDictionary *)body
                                 headers:(NSDictionary<NSString *, NSString *> *)extraHeaders
                       headersCompletion:(JLTidalDataHeadersCompletion)completion {
    return [self enqueueRequestWithURL:url method:method body:body formEncoded:NO headers:extraHeaders
                     headersCompletion:completion];
}

- (JLTidalRequestHandle *)requestWithURL:(NSURL *)url
                                  method:(NSString *)method
                                    body:(NSDictionary *)body
                             formEncoded:(BOOL)formEncoded
                                 headers:(NSDictionary<NSString *, NSString *> *)extraHeaders
                              completion:(JLTidalDataCompletion)completion {
    return [self enqueueRequestWithURL:url method:method body:body formEncoded:formEncoded
                               headers:extraHeaders
                     headersCompletion:^(NSDictionary *json, NSDictionary *responseHeaders, NSError *error) {
        completion(json, error);
    }];
}

- (JLTidalRequestHandle *)enqueueRequestWithURL:(NSURL *)url
                                         method:(NSString *)method
                                           body:(NSDictionary *)body
                                    formEncoded:(BOOL)formEncoded
                                        headers:(NSDictionary<NSString *, NSString *> *)extraHeaders
                              headersCompletion:(JLTidalDataHeadersCompletion)completion {
    // Hold a slot for the whole logical request, retries included, and release
    // it exactly once however the request ends. The handle decides that, and
    // that the caller's completion runs once: every path below ends in
    // `ending`, and only its first call gets through.
    //
    // The wait happens on a background queue, never on the caller's thread:
    // the decoder thread and the main thread both issue requests through here,
    // and blocking either one behind four slow requests would stall playback
    // or freeze the UI for as long as their timeouts.
    JLTidalRequestHandle *handle = [[JLTidalRequestHandle alloc] init];
    JLTidalRequestGate *gate = [self isSourceClient] ? sourceRequestGate() : sharedRequestGate();
    JLTidalDataHeadersCompletion ending = ^(NSDictionary *json, NSDictionary *responseHeaders, NSError *error) {
        JLTidalRequestEnding end = [handle finish];
        if (end.releaseSlot) {
            gate->inUse.fetch_sub(1);
            dispatch_semaphore_signal(gate->semaphore);
        }
        if (!end.deliver) return;
        if (end.asCancelled) {
            completion(nil, nil, JLTidalCancelledError());
            return;
        }
        completion(json, responseHeaders, error);
    };

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        dispatch_semaphore_wait(gate->semaphore, DISPATCH_TIME_FOREVER);
        gate->inUse.fetch_add(1);
        if (![handle slotAcquired]) {
            // Cancelled while queued: give the slot straight back, send nothing.
            ending(nil, nil, nil);
            return;
        }

        // Check rate limiting
        NSTimeInterval delay = [[JLTidalRateLimiter shared] currentDelay];
        if (delay > 0) {
            if (!beginWait(handle, ending)) return;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                           dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                [self performRequestWithURL:url method:method body:body formEncoded:formEncoded
                                    headers:extraHeaders isRetry:NO attempt:0 handle:handle
                          headersCompletion:ending];
            });
        } else {
            [self performRequestWithURL:url method:method body:body formEncoded:formEncoded
                                headers:extraHeaders isRetry:NO attempt:0 handle:handle
                      headersCompletion:ending];
        }
    });
    return handle;
}

// `isRetry` tracks the one-shot 401 refresh; `attempt` tracks bounded transport
// retries (0-based). They are independent: a refreshed token starts its
// transport budget over.
//
// Every attempt -- the first, a retry after its backoff, a replay after either
// token refresh -- starts here, so a cancelled `handle` stops the request at
// the next attempt and its completion reports JLTidalErrorCancelled.
- (void)performRequestWithURL:(NSURL *)url
                       method:(NSString *)method
                         body:(NSDictionary *)body
                  formEncoded:(BOOL)formEncoded
                      headers:(NSDictionary<NSString *, NSString *> *)extraHeaders
                      isRetry:(BOOL)isRetry
                      attempt:(NSInteger)attempt
                       handle:(JLTidalRequestHandle *)handle
            headersCompletion:(JLTidalDataHeadersCompletion)completion {
    if (handle.isCancelled) {
        completion(nil, nil, JLTidalCancelledError());
        return;
    }

    // Snapshot: the session may be swapped by AuthService mid-request;
    // token and countryCode must come from the same session object.
    JLTidalSession *session = self.session;
    if (!session.isValid) {
        // Token expired - try refresh before giving up (unless already retrying)
        void (^refreshHandler)(BOOL, void (^)(BOOL)) = self.tokenRefreshHandler;
        if (!isRetry && session.refreshToken.length > 0 && refreshHandler) {
            tidal::logDebug("Session expired, attempting token refresh before request");
            refreshHandler(NO, ^(BOOL success) {
                if (success) {
                    [self performRequestWithURL:url method:method body:body formEncoded:formEncoded
                                       headers:extraHeaders isRetry:YES attempt:0 handle:handle
                              headersCompletion:completion];
                } else {
                    completion(nil, nil, JLTidalError(JLTidalErrorNotAuthenticated, @"Not authenticated"));
                }
            });
            return;
        }
        completion(nil, nil, JLTidalError(JLTidalErrorNotAuthenticated, @"Not authenticated"));
        return;
    }

    // Log host + path only — query strings can carry signed-URL tokens.
    tidal::logDebug([[NSString stringWithFormat:@"API request: %@ %@%@ (countryCode=%@)",
                      method, url.host ?: @"?", url.path ?: @"",
                      session.countryCode ?: @"(nil)"] UTF8String]);

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = method;
    [request setValue:[NSString stringWithFormat:@"Bearer %@", session.accessToken]
   forHTTPHeaderField:@"Authorization"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];

    // Apply extra headers (e.g., If-None-Match for ETag)
    for (NSString *key in extraHeaders) {
        [request setValue:extraHeaders[key] forHTTPHeaderField:key];
    }

    if (session.countryCode) {
        // Add country code as query parameter if not already present
        // percentEncodedQueryItems, not queryItems: the decoding round-trip
        // turns a "%2B" in a search term back into a literal "+", which the
        // server then reads as a space.
        NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
        NSMutableArray *queryItems = [components.percentEncodedQueryItems mutableCopy] ?: [NSMutableArray array];
        BOOL hasCountry = NO;
        for (NSURLQueryItem *item in queryItems) {
            if ([item.name isEqualToString:@"countryCode"]) {
                hasCountry = YES;
                break;
            }
        }
        if (!hasCountry) {
            [queryItems addObject:[NSURLQueryItem queryItemWithName:@"countryCode"
                                                             value:JLTidalQueryValueEncode(session.countryCode)]];
            components.percentEncodedQueryItems = queryItems;
            request.URL = components.URL;
        }
    }

    if (body) {
        if (formEncoded) {
            // The v1 endpoints bind request parameters rather than reading a
            // JSON body: every other working client (python-tidal, strawberry,
            // kodi, lms, music-assistant) posts these form-encoded. With JSON
            // the playlist is created untitled and the items POST 400s.
            NSMutableArray<NSString *> *pairs = [NSMutableArray array];
            for (NSString *key in body) {
                id value = body[key];
                NSString *encoded = [value isKindOfClass:[NSString class]]
                    ? JLTidalFormEncode(value)
                    : JLTidalFormEncode([value description]);
                [pairs addObject:[NSString stringWithFormat:@"%@=%@", JLTidalFormEncode(key), encoded]];
            }
            [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
            request.HTTPBody = [[pairs componentsJoinedByString:@"&"] dataUsingEncoding:NSUTF8StringEncoding];
        } else {
            [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
            NSError *jsonError;
            request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:&jsonError];
            if (jsonError) {
                completion(nil, nil, JLTidalError(JLTidalErrorInternal, @"Failed to serialize request body"));
                return;
            }
        }
    }

    NSURLSessionDataTask *task = [self.urlSession dataTaskWithRequest:request
                                                    completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        // One bounded retry ladder serves the transport-error, 429 and 5xx
        // paths below. Without it every transient blip reached the decoder as
        // exception_io_data, which foobar2000 reads as a broken file and skips.
        void (^retryAfterDelay)(NSTimeInterval) = ^(NSTimeInterval delay) {
            tidal::logDebug([[NSString stringWithFormat:
                              @"Retrying %@ %@%@ in %.1fs (attempt %ld of %ld)",
                              method, url.host ?: @"?", url.path ?: @"", delay,
                              (long)(attempt + 2), (long)kTidalMaxRequestAttempts] UTF8String]);
            if (!beginWait(handle, completion)) return;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                           dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                [self performRequestWithURL:url method:method body:body formEncoded:formEncoded
                                    headers:extraHeaders isRetry:isRetry attempt:attempt + 1 handle:handle
                          headersCompletion:completion];
            });
        };

        // A cancelled task is final and never retried: either this request was
        // cancelled (JLTidalErrorCancelled), or on_quit's invalidateAndCancel
        // took the session down, and a retry would go into a dead session.
        if ([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled) {
            completion(nil, nil, handle.isCancelled
                ? JLTidalCancelledError()
                : JLTidalError(JLTidalErrorNetworkFailure, error.localizedDescription));
            return;
        }
        // Cancelled after the answer arrived: no retry, refresh or parse.
        if (handle.isCancelled) {
            completion(nil, nil, JLTidalCancelledError());
            return;
        }

        if (error) {
            if ([JLTidalHTTPResponsePolicy shouldRetryMethod:method attempt:attempt
                                             transportFailed:YES statusCode:0]) {
                retryAfterDelay([JLTidalHTTPResponsePolicy retryDelayForAttempt:attempt
                                                             retryAfterSeconds:-1]);
                return;
            }
            completion(nil, nil, JLTidalTransportError(error));
            return;
        }

        NSHTTPURLResponse *httpResponse = [response isKindOfClass:[NSHTTPURLResponse class]]
            ? (NSHTTPURLResponse *)response : nil;

        // Status -> action mapping lives in JLTidalHTTPResponsePolicy (pure,
        // unit-tested); this block applies the decision (limiter bookkeeping,
        // token refresh, completion).
        NSString *retryAfterHeader = httpResponse.allHeaderFields[@"Retry-After"]
                                  ?: httpResponse.allHeaderFields[@"retry-after"];

        // TIDAL explains itself in the body: {status, subStatus, userMessage}.
        // Discarding it turned a geo-block, a quota and a forbidden mutation
        // all into "Subscription required" -- and sent each one down the full
        // five-tier quality cascade.
        NSInteger subStatus = 0;
        NSString *userMessage = nil;
        if (httpResponse.statusCode >= 400 && data.length > 0) {
            NSDictionary *errorBody = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([errorBody isKindOfClass:[NSDictionary class]]) {
                id sub = errorBody[@"subStatus"];
                if ([sub isKindOfClass:[NSNumber class]]) subStatus = [sub integerValue];
                if ([errorBody[@"userMessage"] isKindOfClass:[NSString class]]) {
                    userMessage = errorBody[@"userMessage"];
                }
            }
            if (subStatus != 0 || userMessage.length > 0) {
                tidal::logInfo([[NSString stringWithFormat:@"API %ld: subStatus=%ld %@",
                                 (long)httpResponse.statusCode, (long)subStatus,
                                 userMessage ?: @""] UTF8String]);
            }
        }

        JLTidalHTTPDecision *decision =
            [JLTidalHTTPResponsePolicy decisionForStatusCode:httpResponse.statusCode
                                            retryAfterHeader:retryAfterHeader
                                                   subStatus:subStatus
                                                 userMessage:userMessage
                                                     isRetry:isRetry];

        if (decision.action == JLTidalHTTPActionRateLimited) {
            NSTimeInterval retryAfter;
            if (decision.retryAfterSeconds >= 0) {
                retryAfter = decision.retryAfterSeconds;
                [[JLTidalRateLimiter shared] recordRateLimitHit];
            } else {
                retryAfter = [[JLTidalRateLimiter shared] recordRateLimitHit];
            }
            tidal::logDebug([[NSString stringWithFormat:@"Rate limited, retry after %.1fs", retryAfter] UTF8String]);
            if ([JLTidalHTTPResponsePolicy shouldRetryMethod:method attempt:attempt
                                             transportFailed:NO statusCode:429]) {
                // Honour the server's own Retry-After here rather than only
                // logging it, which is what let a "Retry-After: 30" become a
                // 1s limiter gate and an immediate re-hit.
                retryAfterDelay([JLTidalHTTPResponsePolicy retryDelayForAttempt:attempt
                                                             retryAfterSeconds:decision.retryAfterSeconds]);
                return;
            }
            completion(nil, nil, JLTidalError(JLTidalErrorRateLimited,
                [NSString stringWithFormat:@"Rate limited, retry after %.0f seconds", retryAfter]));
            return;
        }

        if (decision.action == JLTidalHTTPActionRetryAuth) {
            void (^refreshHandler)(BOOL, void (^)(BOOL)) = self.tokenRefreshHandler;
            if (!refreshHandler) {
                completion(nil, nil, JLTidalError(JLTidalErrorNotAuthenticated, @"Authentication required"));
                return;
            }
            // Forced: the server rejected this token, so a local expiry check
            // would answer "still valid" and the retry would re-send the very
            // token that just earned the 401.
            tidal::logDebug("Got 401, forcing token refresh and retry");
            refreshHandler(YES, ^(BOOL success) {
                if (success) {
                    [self performRequestWithURL:url method:method body:body formEncoded:formEncoded
                                       headers:extraHeaders isRetry:YES attempt:0 handle:handle
                              headersCompletion:completion];
                } else {
                    completion(nil, nil, JLTidalError(JLTidalErrorNotAuthenticated, @"Authentication required"));
                }
            });
            return;
        }

        if (decision.action == JLTidalHTTPActionFail) {
            if ([JLTidalHTTPResponsePolicy shouldRetryMethod:method attempt:attempt
                                             transportFailed:NO
                                                  statusCode:httpResponse.statusCode]) {
                retryAfterDelay([JLTidalHTTPResponsePolicy retryDelayForAttempt:attempt
                                                             retryAfterSeconds:-1]);
                return;
            }
            completion(nil, nil, JLTidalError(decision.errorCode, decision.message));
            return;
        }

        [[JLTidalRateLimiter shared] recordSuccess];

        // 204 No Content or empty body - return empty dict
        if (httpResponse.statusCode == 204 || !data || data.length == 0) {
            completion(@{}, httpResponse.allHeaderFields, nil);
            return;
        }

        NSError *jsonError;
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
        if (![json isKindOfClass:[NSDictionary class]]) json = nil;
        if (jsonError || !json) {
            completion(nil, nil, JLTidalError(JLTidalErrorInvalidResponse, @"Invalid JSON response"));
            return;
        }

        completion(json, httpResponse.allHeaderFields, nil);
    }];

    if (![handle beginAttemptWithTask:task]) {
        // Cancelled since the check above: never resume. Cancelling the task
        // lets the session drop it; its callback then finds the request ended.
        completion(nil, nil, JLTidalCancelledError());
        [task cancel];
        return;
    }
    [task resume];
}

@end

@implementation JLTidalAPI (SessionOwner)

- (void)updateSession:(JLTidalSession *)session {
    self.session = session;
}

@end

@implementation JLTidalSourceAPI {
    JLTidalAPI *_owner;
}

- (instancetype)initWithOwner:(JLTidalAPI *)owner {
    self = [super initWithURLSession:owner.urlSession];
    if (self) {
        _owner = owner;
    }
    return self;
}

- (BOOL)isSourceClient {
    return YES;
}

// Read at each request, so a refresh or a new sign-in on the owner applies at
// once.
- (JLTidalSession *)session {
    return _owner.session;
}

- (void (^)(BOOL, void (^)(BOOL)))tokenRefreshHandler {
    return _owner.tokenRefreshHandler;
}

- (JLTidalAlbumNoter)albumNoter {
    return _owner.albumNoter;
}

@end
