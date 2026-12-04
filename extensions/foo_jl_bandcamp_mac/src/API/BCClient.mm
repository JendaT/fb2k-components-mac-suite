//
//  BCClient.mm
//

#import "BCClient.h"
#import "BCCredentials.h"
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>
#include "../Core/LinkCore.h"
#include "../Core/WishlistCore.h"
#include "../Core/RateGate.h"
#import "../Core/BCWishlistParser.h"
#import "../Core/BCPublicLinkStore.h"
#include <chrono>
#include <mutex>

static NSString *const kBase = @"https://bandcamp.com/api/subsonic/rest/";
static const NSTimeInterval kTimeout = 30;
static const NSUInteger kMaxCallBytes = 64u * 1024 * 1024;
static const NSUInteger kMaxPublicBytes = 8u * 1024 * 1024;
static const NSUInteger kMaxListBytes = 16u * 1024 * 1024;
static const NSUInteger kMaxRedirectBodyBytes = 256u * 1024;
static const int kMaxRedirects = 3;
static const int64_t kPollNanos = 50 * NSEC_PER_MSEC;

#pragma mark - One request

@interface BCRequest : NSObject
@property (nonatomic, strong) NSURLSessionDataTask *task;
@property (nonatomic, strong, nullable) NSHTTPURLResponse *response;
@property (nonatomic, strong) NSMutableData *data;
@property (nonatomic, strong, nullable) NSError *error;
@property (nonatomic) NSUInteger maxBytes;
@property (nonatomic) BOOL tooBig;
@property (nonatomic, copy) void (^completion)(BCRequest *);
@end
@implementation BCRequest
@end

#pragma mark - Helpers

static NSString *Hex(const unsigned char *bytes, size_t n) {
    NSMutableString *s = [NSMutableString stringWithCapacity:n * 2];
    for (size_t i = 0; i < n; i++) [s appendFormat:@"%02x", bytes[i]];
    return s;
}

static NSString *NewSalt(void) {
    unsigned char b[16];
    if (SecRandomCopyBytes(kSecRandomDefault, sizeof b, b) != errSecSuccess) {
        for (size_t i = 0; i < sizeof b; i++) b[i] = (unsigned char)arc4random_uniform(256);
    }
    return Hex(b, sizeof b);
}

static NSString *Md5Hex(NSString *s) {
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char out[CC_MD5_DIGEST_LENGTH];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CC_MD5(d.bytes, (CC_LONG)d.length, out);  // Subsonic token auth requires MD5
#pragma clang diagnostic pop
    return Hex(out, sizeof out);
}

static NSString *QueryEscape(NSString *s) {
    static NSCharacterSet *allowed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        allowed = [NSCharacterSet characterSetWithCharactersInString:
            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    });
    return [s stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}

static BCResult ResultForError(NSError *e) {
    if (![e.domain isEqualToString:NSURLErrorDomain]) return BCResultServerError;
    switch (e.code) {
        case NSURLErrorNotConnectedToInternet:
        case NSURLErrorNetworkConnectionLost:
        case NSURLErrorCannotFindHost:
        case NSURLErrorCannotConnectToHost:
        case NSURLErrorDNSLookupFailed:
        case NSURLErrorTimedOut:
        case NSURLErrorInternationalRoamingOff:
        case NSURLErrorDataNotAllowed:
            return BCResultOffline;
        default:
            return BCResultServerError;
    }
}

static BOOL IsRedirect(NSInteger s) { return s == 301 || s == 302 || s == 303 || s == 307 || s == 308; }

// Location header made absolute against the request URL.
static NSString *RedirectTarget(BCRequest *r, NSURL *requestURL) {
    NSString *loc = r.response.allHeaderFields[@"Location"];
    if (![loc isKindOfClass:NSString.class]) {
        for (NSString *k in r.response.allHeaderFields)
            if ([k caseInsensitiveCompare:@"Location"] == NSOrderedSame) { loc = r.response.allHeaderFields[k]; break; }
    }
    if (![loc isKindOfClass:NSString.class] || loc.length == 0) return nil;
    return [NSURL URLWithString:loc relativeToURL:requestURL].absoluteURL.absoluteString;
}

static double NowSeconds() {
    return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

// "Retry-After" of a response in seconds (0 when absent).
static double RetryAfterOf(NSHTTPURLResponse *response) {
    for (NSString *k in response.allHeaderFields) {
        if ([k isKindOfClass:NSString.class] && [k caseInsensitiveCompare:@"Retry-After"] == NSOrderedSame) {
            id v = response.allHeaderFields[k];
            return [v isKindOfClass:NSString.class] ? bcgate::parseRetryAfter([(NSString *)v UTF8String]) : 0;
        }
    }
    return 0;
}

#pragma mark - Client

@interface BCClient () <NSURLSessionDataDelegate>
@end

@implementation BCClient {
    NSURLSession *_session;
    NSLock *_lock;
    NSMutableDictionary<NSNumber *, BCRequest *> *_requests;
    dispatch_queue_t _delegateQueue;  // the operation queue's underlyingQueue is not retained by it
    std::mutex _gateMutex;            // guards _gate
    bcgate::Gate _gate;               // one gate for every public bandcamp.com request
    BCPublicLinkStore *_links;        // streaming links of wishlist songs, memory only
}

+ (instancetype)shared {
    static BCClient *c;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [[BCClient alloc] init]; });
    return c;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = [[NSLock alloc] init];
        _requests = [NSMutableDictionary dictionary];
        _links = [[BCPublicLinkStore alloc] initWithLifetime:kBCPublicLinkLifetime clock:^NSTimeInterval { return NowSeconds(); }];
        NSURLSessionConfiguration *cfg = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        cfg.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
        cfg.HTTPShouldSetCookies = NO;
        cfg.URLCache = nil;
        cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        cfg.timeoutIntervalForRequest = kTimeout;
        cfg.HTTPAdditionalHeaders = @{ @"User-Agent": @"foo_jl_bandcamp" };
        NSOperationQueue *q = [[NSOperationQueue alloc] init];
        q.maxConcurrentOperationCount = 1;
        // Answers are delivered on a queue of our own: on the shared pool they would wait for a thread
        // that blocked callers (covers, songs) may all be holding, and nothing would ever complete.
        _delegateQueue = dispatch_queue_create("foo_jl_bandcamp.client.delegate", DISPATCH_QUEUE_SERIAL);
        q.underlyingQueue = _delegateQueue;
        q.name = @"foo_jl_bandcamp.client";
        _session = [NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:q];
    }
    return self;
}

#pragma mark Request plumbing

- (BCRequest *)start:(NSURLRequest *)request maxBytes:(NSUInteger)maxBytes completion:(void (^)(BCRequest *))done {
    BCRequest *r = [[BCRequest alloc] init];
    r.data = [NSMutableData data];
    r.maxBytes = maxBytes;
    r.completion = done;
    r.task = [_session dataTaskWithRequest:request];
    [_lock lock];
    _requests[@(r.task.taskIdentifier)] = r;
    [_lock unlock];
    [r.task resume];
    return r;
}

- (BCRequest *)requestForTask:(NSURLSessionTask *)task {
    [_lock lock];
    BCRequest *r = _requests[@(task.taskIdentifier)];
    [_lock unlock];
    return r;
}

// Blocks until done; polls `cancelled` every 50 ms. nil when cancelled.
- (BCRequest *)runBlocking:(NSURLRequest *)request maxBytes:(NSUInteger)maxBytes isCancelled:(BOOL (^)(void))cancelled {
    if (cancelled && cancelled()) return nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    BCRequest *r = [self start:request maxBytes:maxBytes completion:^(BCRequest *) { dispatch_semaphore_signal(sem); }];
    while (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, kPollNanos)) != 0) {
        if (cancelled && cancelled()) {
            [r.task cancel];
            return nil;
        }
    }
    return r;
}

#pragma mark The gate (public bandcamp.com requests only)

// Waits until the gate lets a request of `priority` through. NO when cancelled or refused (`*result` says which:
// RateLimited for a refusal). A song being opened counts as pending until `leaveGate:`.
- (BOOL)enterGate:(bcgate::Priority)p isCancelled:(BOOL (^)(void))cancelled sentAt:(double *)sentAt result:(BCResult *)result {
    const double start = NowSeconds();
    if (p == bcgate::Priority::Playback) { std::lock_guard<std::mutex> l(_gateMutex); _gate.playbackBegan(); }
    for (;;) {
        bcgate::Verdict v;
        const double now = NowSeconds();
        { std::lock_guard<std::mutex> l(_gateMutex); v = _gate.verdict(p, now, now - start); }
        if (v == bcgate::Verdict::Go) { *sentAt = now; return YES; }
        if (v == bcgate::Verdict::Refuse) { *result = BCResultRateLimited; break; }
        if (cancelled && cancelled()) { *result = BCResultServerError; break; }
        [NSThread sleepForTimeInterval:0.05];
    }
    [self leaveGate:p];
    return NO;
}

- (void)leaveGate:(bcgate::Priority)p {
    if (p != bcgate::Priority::Playback) return;
    std::lock_guard<std::mutex> l(_gateMutex);
    _gate.playbackEnded();
}

// A public request through the gate. nil when nothing came back (`*result` says why: RateLimited when the gate
// refused or Bandcamp answered 429, else ServerError for a cancel). Connection errors are in the returned request.
- (BCRequest *)runGated:(NSURLRequest *)request priority:(bcgate::Priority)p maxBytes:(NSUInteger)maxBytes
            isCancelled:(BOOL (^)(void))cancelled result:(BCResult *)result {
    double sentAt = 0;
    if (![self enterGate:p isCancelled:cancelled sentAt:&sentAt result:result]) return nil;
    BCRequest *r = [self runBlocking:request maxBytes:maxBytes isCancelled:cancelled];
    [self leaveGate:p];
    *result = BCResultServerError;
    if (!r) return nil;
    if (!r.error && r.response) {
        const NSInteger status = r.response.statusCode;
        std::lock_guard<std::mutex> l(_gateMutex);
        if (status == 429) {
            _gate.rateLimited(NowSeconds(), RetryAfterOf(r.response), sentAt);
            *result = BCResultRateLimited;
            return nil;
        }
        if (status == 200 || IsRedirect(status)) _gate.succeeded();
    }
    return r;
}

- (NSURLRequest *)requestForName:(NSString *)name params:(NSDictionary<NSString *, NSString *> *)params
                        username:(NSString *)user password:(NSString *)pass {
    NSString *salt = NewSalt();
    NSMutableString *query = [NSMutableString stringWithFormat:@"u=%@&t=%@&s=%@&v=1.16.1&c=foo_jl_bandcamp&f=json",
        QueryEscape(user), Md5Hex([pass stringByAppendingString:salt]), salt];
    for (NSString *k in params) [query appendFormat:@"&%@=%@", QueryEscape(k), QueryEscape(params[k])];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@%@.view?%@", kBase, QueryEscape(name), query]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = kTimeout;
    req.HTTPShouldHandleCookies = NO;
    return req;
}

#pragma mark Public

- (void)call:(NSString *)name params:(NSDictionary<NSString *, NSString *> *)params
  completion:(void (^)(BCResult, NSData *_Nullable))done {
    NSString *u = BCCredentials.username, *p = BCCredentials.password;
    if (u.length == 0 || p.length == 0) { done(BCResultBadLogin, nil); return; }
    [self call:name params:params username:u password:p completion:done];
}

- (void)call:(NSString *)name params:(NSDictionary<NSString *, NSString *> *)params
    username:(NSString *)username password:(NSString *)password
  completion:(void (^)(BCResult, NSData *_Nullable))done {
    NSURLRequest *req = [self requestForName:name params:params username:username password:password];
    [self start:req maxBytes:kMaxCallBytes completion:^(BCRequest *r) {
        if (r.error || r.tooBig || !r.response) { done(r.tooBig ? BCResultServerError : ResultForError(r.error), nil); return; }
        done([BCResponseParser resultForStatus:r.response.statusCode data:r.data], r.data);
    }];
}

- (BCResult)callBlocking:(NSString *)name params:(NSDictionary<NSString *, NSString *> *)params
                   data:(NSData **)data isCancelled:(BOOL (^)(void))cancelled {
    *data = nil;
    NSString *u = BCCredentials.username, *p = BCCredentials.password;
    if (u.length == 0 || p.length == 0) return BCResultBadLogin;
    NSURLRequest *req = [self requestForName:name params:params username:u password:p];
    BCRequest *r = [self runBlocking:req maxBytes:kMaxCallBytes isCancelled:cancelled];
    if (!r) return BCResultServerError;
    if (r.error || r.tooBig || !r.response) return r.tooBig ? BCResultServerError : ResultForError(r.error);
    *data = [r.data copy];
    return [BCResponseParser resultForStatus:r.response.statusCode data:r.data];
}

- (BCResult)publicAlbumDetails:(NSString *)albumId data:(NSData **)data isCancelled:(BOOL (^)(void))cancelled {
    return [self publicDetails:albumId priority:bcgate::Priority::Background data:data isCancelled:cancelled];
}

- (BCResult)publicDetails:(NSString *)albumId priority:(bcgate::Priority)p data:(NSData **)data
              isCancelled:(BOOL (^)(void))cancelled {
    *data = nil;
    const std::string link = bclink::publicDetailsUrl(albumId.UTF8String ?: "");
    if (link.empty()) return BCResultUnsupported;
    NSURL *url = [NSURL URLWithString:[NSString stringWithUTF8String:link.c_str()]];
    if (!url) return BCResultUnsupported;
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = kTimeout;
    req.HTTPShouldHandleCookies = NO;
    NSInteger status = 0;
    return [self publicRequest:req priority:p maxBytes:kMaxPublicBytes status:&status data:data isCancelled:cancelled];
}

- (void)rememberPublicDetails:(NSData *)details {
    [_links rememberLinks:[BCWishlistParser streamingURLsFromDetailsData:details]];
}

// Public GET or POST without login or cookies; `status` is set whenever an answer arrived.
- (BCResult)publicRequest:(NSMutableURLRequest *)req priority:(bcgate::Priority)p maxBytes:(NSUInteger)maxBytes
                   status:(NSInteger *)status data:(NSData **)data isCancelled:(BOOL (^)(void))cancelled {
    *data = nil; *status = 0;
    req.timeoutInterval = kTimeout;
    req.HTTPShouldHandleCookies = NO;
    BCResult gated = BCResultServerError;
    BCRequest *r = [self runGated:req priority:p maxBytes:maxBytes isCancelled:cancelled result:&gated];
    if (!r) { if (gated == BCResultRateLimited) *status = 429; return gated; }
    if (r.tooBig) return BCResultServerError;
    if (r.error) return ResultForError(r.error);
    if (!r.response) return BCResultServerError;
    *status = r.response.statusCode;
    if (*status != 200) return BCResultServerError;
    *data = [r.data copy];
    return BCResultOK;
}

- (BCResult)publicProfilePage:(NSString *)profile data:(NSData **)data status:(NSInteger *)status
                  isCancelled:(BOOL (^)(void))cancelled {
    *data = nil; *status = 0;
    const std::string link = bcwish::profilePageUrl(profile.UTF8String ?: "");
    if (link.empty()) return BCResultUnsupported;
    NSURL *url = [NSURL URLWithString:[NSString stringWithUTF8String:link.c_str()]];
    if (!url) return BCResultUnsupported;
    return [self publicRequest:[NSMutableURLRequest requestWithURL:url] priority:bcgate::Priority::Background
                      maxBytes:kMaxPublicBytes status:status data:data isCancelled:cancelled];
}

- (BCResult)publicWishlistItems:(NSString *)fanId token:(NSString *)token data:(NSData **)data
                    isCancelled:(BOOL (^)(void))cancelled {
    *data = nil;
    const std::string body = bcwish::itemsBody(fanId.UTF8String ?: "", token.UTF8String ?: "", 100);
    if (body.empty()) return BCResultUnsupported;
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:@"https://bandcamp.com/api/fancollection/1/wishlist_items"]];
    req.HTTPMethod = @"POST";
    req.HTTPBody = [NSData dataWithBytes:body.data() length:body.size()];
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    NSInteger status = 0;
    return [self publicRequest:req priority:bcgate::Priority::Background maxBytes:kMaxListBytes status:&status
                          data:data isCancelled:cancelled];
}

- (BCResult)publicSearchSeller:(NSString *)name data:(NSData **)data isCancelled:(BOOL (^)(void))cancelled {
    *data = nil;
    if (name.length == 0 || name.length > 500) return BCResultUnsupported;
    NSDictionary *payload = @{ @"search_text": name, @"search_filter": @"b", @"full_page": @NO, @"fan_id": NSNull.null };
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    if (!body) return BCResultUnsupported;
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:@"https://bandcamp.com/api/bcsearch_public_api/1/autocomplete_elastic"]];
    req.HTTPMethod = @"POST";
    req.HTTPBody = body;
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    NSInteger status = 0;
    return [self publicRequest:req priority:bcgate::Priority::Background maxBytes:kMaxPublicBytes status:&status
                          data:data isCancelled:cancelled];
}

- (BCResult)publicSongLink:(NSString *)songId album:(NSString *)album playback:(BOOL)playback
                      url:(NSString **)url isCancelled:(BOOL (^)(void))cancelled {
    *url = nil;
    if (bclink::publicDetailsUrl(songId.UTF8String ?: "").empty() || ![songId hasPrefix:@"t:"]) return BCResultUnsupported;
    const bcgate::Priority p = playback ? bcgate::Priority::Playback : bcgate::Priority::Drop;
    // One details call per album; a song of unknown album asks about itself.
    NSString *group = (album.length && !bclink::publicDetailsUrl(album.UTF8String).empty()) ? album : songId;

    for (int attempt = 0; attempt < 2; attempt++) {
        NSString *link = nil;
        BOOL held = NO;
        BCResult res = [_links linkForSong:songId group:group
                                     fetch:^BCResult(NSDictionary<NSString *, NSString *> **links) {
            NSData *details = nil;
            const BCResult r = [self publicDetails:group priority:p data:&details isCancelled:cancelled];
            if (r == BCResultOK) *links = [BCWishlistParser streamingURLsFromDetailsData:details];
            return r;
        } isCancelled:cancelled link:&link wasHeld:&held];
        if (res != BCResultOK) return res;
        if (!bcwish::publicStreamLinkAllowed(link.UTF8String ?: "")) { [_links dropLinkForSong:songId]; return BCResultServerError; }
        NSURL *streamURL = [NSURL URLWithString:link];
        if (!streamURL) { [_links dropLinkForSong:songId]; return BCResultServerError; }

        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:streamURL];
        req.timeoutInterval = kTimeout;
        req.HTTPShouldHandleCookies = NO;
        BCResult gated = BCResultServerError;
        BCRequest *r = [self runGated:req priority:p maxBytes:kMaxRedirectBodyBytes isCancelled:cancelled result:&gated];
        if (!r) return gated;
        if (r.error && !r.tooBig) return ResultForError(r.error);
        NSString *target = (r.response && IsRedirect(r.response.statusCode)) ? RedirectTarget(r, streamURL) : nil;
        if (target && bclink::redirectAllowed(target.UTF8String)) {
            *url = target;
            return BCResultOK;
        }
        // Refused: a held link may have gone stale; forget it and ask the details again, once.
        [_links dropLinkForSong:songId];
        if (!held) return BCResultServerError;
    }
    return BCResultServerError;
}

- (BCResult)resolveRedirect:(NSString *)name songOrCoverId:(NSString *)identifier
                        url:(NSString **)url isCancelled:(BOOL (^)(void))cancelled {
    *url = nil;
    NSString *u = BCCredentials.username, *p = BCCredentials.password;
    if (u.length == 0 || p.length == 0) return BCResultBadLogin;
    NSURLRequest *req = [self requestForName:name params:@{ @"id": identifier } username:u password:p];
    BCRequest *r = [self runBlocking:req maxBytes:kMaxRedirectBodyBytes isCancelled:cancelled];
    if (!r) return BCResultServerError;
    if (r.error && !r.tooBig) return ResultForError(r.error);
    if (!r.response) return BCResultServerError;

    const NSInteger status = r.response.statusCode;
    if (IsRedirect(status)) {
        NSString *target = RedirectTarget(r, req.URL);
        if (!target || !bclink::redirectAllowed(target.UTF8String)) return BCResultServerError;
        *url = target;
        return BCResultOK;
    }
    if (r.tooBig) return BCResultServerError;
    const BCResult res = [BCResponseParser resultForStatus:status data:r.data];
    return res == BCResultOK ? BCResultServerError : res;  // an OK answer without a redirect is useless
}

- (BCResult)fetchURL:(NSString *)url first:(uint64_t)first last:(uint64_t)last
                data:(NSData **)data totalSize:(uint64_t *)size httpStatus:(NSInteger *)status
         isCancelled:(BOOL (^)(void))cancelled {
    *data = nil; *size = 0; *status = 0;
    if (last < first) return BCResultServerError;
    const uint64_t wanted = last - first + 1;
    NSString *current = url;
    for (int hop = 0; hop <= kMaxRedirects; hop++) {
        if (!bclink::redirectAllowed(current.UTF8String ?: "")) return BCResultServerError;
        NSURL *u = [NSURL URLWithString:current];
        if (!u) return BCResultServerError;
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:u];
        req.timeoutInterval = kTimeout;
        req.HTTPShouldHandleCookies = NO;
        [req setValue:[NSString stringWithFormat:@"bytes=%llu-%llu", first, last] forHTTPHeaderField:@"Range"];
        [req setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];

        BCRequest *r = [self runBlocking:req maxBytes:(NSUInteger)wanted isCancelled:cancelled];
        if (!r) return BCResultServerError;
        if (r.response) *status = r.response.statusCode;
        if (r.error && !r.tooBig) return ResultForError(r.error);
        if (!r.response || r.tooBig) return BCResultServerError;

        if (IsRedirect(r.response.statusCode)) {
            NSString *target = RedirectTarget(r, u);
            if (!target) return BCResultServerError;
            current = target;
            continue;
        }
        *data = [r.data copy];
        NSString *range = r.response.allHeaderFields[@"Content-Range"];
        if ([range isKindOfClass:NSString.class]) {
            NSRange slash = [range rangeOfString:@"/" options:NSBackwardsSearch];
            if (slash.location != NSNotFound) *size = (uint64_t)strtoull([range substringFromIndex:slash.location + 1].UTF8String, NULL, 10);
        } else if (r.response.statusCode == 200) {
            *size = r.data.length;
        }
        const NSInteger s = r.response.statusCode;
        return (s == 200 || s == 206) ? BCResultOK : BCResultServerError;
    }
    return BCResultServerError;  // too many redirects
}

#pragma mark NSURLSessionDataDelegate

// The redirect answer itself is what the caller wants to see.
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest *_Nullable))completionHandler {
    completionHandler(nil);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    BCRequest *r = [self requestForTask:task];
    if ([response isKindOfClass:NSHTTPURLResponse.class]) r.response = (NSHTTPURLResponse *)response;
    if (response.expectedContentLength > 0 && (unsigned long long)response.expectedContentLength > r.maxBytes) {
        r.tooBig = YES;
        completionHandler(NSURLSessionResponseCancel);
        return;
    }
    completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    BCRequest *r = [self requestForTask:task];
    if (!r) return;
    if (r.data.length + data.length > r.maxBytes) {
        r.tooBig = YES;
        [task cancel];
        return;
    }
    [r.data appendData:data];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    [_lock lock];
    BCRequest *r = _requests[@(task.taskIdentifier)];
    [_requests removeObjectForKey:@(task.taskIdentifier)];
    [_lock unlock];
    if (!r) return;
    r.error = error;
    void (^done)(BCRequest *) = r.completion;
    r.completion = nil;
    if (done) done(r);
}

@end
