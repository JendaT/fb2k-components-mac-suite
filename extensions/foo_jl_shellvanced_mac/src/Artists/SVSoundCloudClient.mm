//
//  SVSoundCloudClient.mm
//  foo_jl_shellvanced_mac
//

#import "SVSoundCloudClient.h"
#import "SVRedirectGuard.h"
#include "SpotifyMatchCore.h"  // clampBlockUntil, parseRetryAfter

static NSString *const kApiBase = @"https://api-v2.soundcloud.com";
static NSString *const kWebHome = @"https://soundcloud.com/";
static NSString *const kUserAgent =
    @"Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15";
static const NSTimeInterval kMinSpacing = 0.25;  // <= 4 requests per second
static const NSTimeInterval kRequestTimeout = 20.0;
static const NSTimeInterval kFollowsMaxAge = 7.0 * 24 * 60 * 60;
static const long kDefaultBlockSeconds = 3600;
static const int kMaxFollowingPages = 10;

static NSURL *CacheRoot(void) {
    NSURL *caches = [[NSFileManager defaultManager] URLsForDirectory:NSCachesDirectory
                                                           inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [caches URLByAppendingPathComponent:@"foo_jl_shellvanced" isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

static NSURL *ArtistsCacheFile(NSString *file) {
    NSURL *dir = [CacheRoot() URLByAppendingPathComponent:@"artists" isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir URLByAppendingPathComponent:file];
}

static std::string Str(id v) {
    return [v isKindOfClass:[NSString class]] ? std::string([(NSString *)v UTF8String] ?: "") : std::string();
}

static NSString *NS(const std::string &s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; }

static scmatch::Profile ProfileFromJSON(NSDictionary *u) {
    scmatch::Profile p;
    p.id = [u[@"id"] respondsToSelector:@selector(longLongValue)] ? [u[@"id"] longLongValue] : 0;
    p.slug = Str(u[@"permalink"]);
    p.username = Str(u[@"username"]);
    p.followers = [u[@"followers_count"] respondsToSelector:@selector(longValue)] ? [u[@"followers_count"] longValue] : 0;
    p.verified = [u[@"verified"] respondsToSelector:@selector(boolValue)] && [u[@"verified"] boolValue];
    p.bio = Str(u[@"description"]);
    p.city = Str(u[@"city"]);
    p.avatarUrl = Str(u[@"avatar_url"]);
    // Profile banner: visuals.visuals[0].visual_url
    NSDictionary *vis = [u[@"visuals"] isKindOfClass:[NSDictionary class]] ? u[@"visuals"] : nil;
    NSArray *list = [vis[@"visuals"] isKindOfClass:[NSArray class]] ? vis[@"visuals"] : nil;
    NSDictionary *first = [list.firstObject isKindOfClass:[NSDictionary class]] ? list.firstObject : nil;
    p.bannerUrl = Str(first[@"visual_url"]);
    return p;
}

static NSDictionary *JSONFromProfile(const scmatch::Profile &p) {
    return @{@"id": @(p.id), @"permalink": NS(p.slug), @"username": NS(p.username), @"followers": @(p.followers),
             @"verified": @(p.verified), @"avatar_url": NS(p.avatarUrl), @"description": NS(p.bio), @"city": NS(p.city),
             @"banner_url": NS(p.bannerUrl)};
}

static scmatch::Profile ProfileFromCache(NSDictionary *u) {
    scmatch::Profile p;
    p.id = [u[@"id"] respondsToSelector:@selector(longLongValue)] ? [u[@"id"] longLongValue] : 0;
    p.slug = Str(u[@"permalink"]);
    p.username = Str(u[@"username"]);
    p.followers = [u[@"followers"] respondsToSelector:@selector(longValue)] ? [u[@"followers"] longValue] : 0;
    p.verified = [u[@"verified"] respondsToSelector:@selector(boolValue)] && [u[@"verified"] boolValue];
    p.avatarUrl = Str(u[@"avatar_url"]);
    p.bio = Str(u[@"description"]);
    p.city = Str(u[@"city"]);
    p.bannerUrl = Str(u[@"banner_url"]);
    return p;
}

// Followings cache format: v2 keeps the banner URL (older files are refetched).
static const int kFollowsCacheVersion = 2;

@implementation SVSoundCloudClient {
    NSURLSession *_session;
    NSURLSession *_cdnSession;
    dispatch_queue_t _queue;       // serial: the worker
    NSObject *_stateLock;
    NSTimeInterval _blockUntil;    // _stateLock
    NSInteger _requests;           // _stateLock
    NSString *_clientId;           // worker only
    NSDate *_lastRequestStart;     // worker only
}

+ (instancetype)shared {
    static SVSoundCloudClient *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [[SVSoundCloudClient alloc] init]; });
    return instance;
}

- (instancetype)init {
    if ((self = [super init])) {
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        config.timeoutIntervalForRequest = kRequestTimeout;
        config.HTTPAdditionalHeaders = @{@"User-Agent": kUserAgent, @"Accept-Language": @"en"};
        _session = [NSURLSession sessionWithConfiguration:config];
        _cdnSession = [NSURLSession sessionWithConfiguration:config];
        _queue = dispatch_queue_create("foo_jl_shellvanced.soundcloud", DISPATCH_QUEUE_SERIAL);
        _stateLock = [[NSObject alloc] init];
        _followsCacheURL = ArtistsCacheFile(@"soundcloud-follows.json");
        NSData *data = [NSData dataWithContentsOfURL:ArtistsCacheFile(@"soundcloud-block.json")];
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if ([json isKindOfClass:[NSDictionary class]] && [json[@"until"] isKindOfClass:[NSNumber class]])
            _blockUntil = spmatch::clampBlockUntil([json[@"until"] doubleValue], [NSDate date].timeIntervalSince1970);
    }
    return self;
}

#pragma mark - State

- (BOOL)isBlocked {
    @synchronized (_stateLock) { return _blockUntil > [NSDate date].timeIntervalSince1970; }
}

- (NSTimeInterval)blockedUntil {
    @synchronized (_stateLock) { return _blockUntil > [NSDate date].timeIntervalSince1970 ? _blockUntil : 0; }
}

- (NSInteger)requestCount {
    @synchronized (_stateLock) { return _requests; }
}

- (void)log:(NSString *)line {
    void (^l)(NSString *) = self.logger;
    if (l) l(line);
}

- (void)noteRateLimit:(NSHTTPURLResponse *)resp {
    NSString *ra = [resp valueForHTTPHeaderField:@"Retry-After"];
    const long secs = spmatch::parseRetryAfter(ra.UTF8String ?: "", kDefaultBlockSeconds);
    const NSTimeInterval until = [NSDate date].timeIntervalSince1970 + secs;
    @synchronized (_stateLock) { _blockUntil = until; }
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"until": @(until)} options:0 error:nil];
    [data writeToURL:ArtistsCacheFile(@"soundcloud-block.json") atomically:YES];
    [self log:[NSString stringWithFormat:@"soundcloud HTTP 429: Retry-After=%@, all SoundCloud work stopped for %ld s", ra ?: @"(none)", secs]];
}

#pragma mark - Transport (worker only)

// Paced synchronous GET. Returns nil data on transport error. A 429 is recorded here (block persisted).
- (NSData *)fetch:(NSURL *)url accept:(NSString *)accept response:(NSHTTPURLResponse **)outResp {
    if (_lastRequestStart) {
        const NSTimeInterval wait = kMinSpacing + [_lastRequestStart timeIntervalSinceNow];  // negative interval
        if (wait > 0) [NSThread sleepForTimeInterval:wait];
    }
    _lastRequestStart = [NSDate date];
    @synchronized (_stateLock) { _requests++; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    [req setValue:accept forHTTPHeaderField:@"Accept"];
    __block NSData *result = nil;
    __block NSHTTPURLResponse *resp = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSURLSessionDataTask *task = [_session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *r, NSError *error) {
        if (!error && [r isKindOfClass:[NSHTTPURLResponse class]]) { result = data ?: [NSData data]; resp = (NSHTTPURLResponse *)r; }
        dispatch_semaphore_signal(sem);
    }];
    [task resume];
    if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)((kRequestTimeout + 5) * NSEC_PER_SEC))) != 0) {
        [task cancel];
        dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)));
        result = nil; resp = nil;
    }
    if (resp.statusCode == 429) [self noteRateLimit:resp];
    if (outResp) *outResp = resp;
    return result;
}

#pragma mark - client_id

static NSURL *ClientIdFile(void) { return [CacheRoot() URLByAppendingPathComponent:@"soundcloud-client.json"]; }

static NSString *DecodeText(NSData *data) {
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
        ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] ?: @"";
}

// The client_id works when a trivial search is not rejected with 401/403.
- (BOOL)probeClientId:(NSString *)cid {
    NSURLComponents *c = [NSURLComponents componentsWithString:[kApiBase stringByAppendingString:@"/search/users"]];
    c.queryItems = @[[NSURLQueryItem queryItemWithName:@"q" value:@"test"], [NSURLQueryItem queryItemWithName:@"limit" value:@"1"],
                     [NSURLQueryItem queryItemWithName:@"client_id" value:cid]];
    NSHTTPURLResponse *resp = nil;
    NSData *data = [self fetch:c.URL accept:@"application/json" response:&resp];
    if (!data || resp.statusCode == 429) return NO;
    return resp.statusCode != 401 && resp.statusCode != 403;
}

// Home page -> a-v2.sndcdn.com bundles (last first) -> client_id regex -> validated by a probe.
- (NSString *)harvestClientId {
    [self log:@"soundcloud: harvesting client_id from soundcloud.com"];
    NSHTTPURLResponse *resp = nil;
    NSData *page = [self fetch:[NSURL URLWithString:kWebHome] accept:@"text/html" response:&resp];
    if (!page || resp.statusCode != 200) return nil;
    NSString *html = DecodeText(page);
    NSRegularExpression *scriptRe = [NSRegularExpression regularExpressionWithPattern:@"<script[^>]+src=\"(https://a-v2\\.sndcdn\\.com/[^\"]+\\.js)\""
                                                                              options:0 error:nil];
    NSRegularExpression *cidRe = [NSRegularExpression regularExpressionWithPattern:@"\\b(?:client_id|clientId)\\b\\s*[:=]\\s*[\"']([A-Za-z0-9]{20,40})[\"']"
                                                                           options:0 error:nil];
    NSMutableArray<NSString *> *bundles = [NSMutableArray array];
    for (NSTextCheckingResult *m in [scriptRe matchesInString:html options:0 range:NSMakeRange(0, html.length)])
        [bundles addObject:[html substringWithRange:[m rangeAtIndex:1]]];
    for (NSString *bundle in [bundles reverseObjectEnumerator]) {
        if (self.isBlocked) return nil;
        NSURL *url = [NSURL URLWithString:bundle];
        NSData *js = url ? [self fetch:url accept:@"*/*" response:&resp] : nil;
        if (!js || resp.statusCode != 200) continue;
        NSString *text = DecodeText(js);
        NSMutableOrderedSet<NSString *> *seen = [NSMutableOrderedSet orderedSet];
        for (NSTextCheckingResult *m in [cidRe matchesInString:text options:0 range:NSMakeRange(0, text.length)])
            [seen addObject:[text substringWithRange:[m rangeAtIndex:1]]];
        for (NSString *cid in seen) {
            if (self.isBlocked) return nil;
            if (![self probeClientId:cid]) continue;
            NSData *out = [NSJSONSerialization dataWithJSONObject:@{@"client_id": cid, @"harvested": @((long long)[NSDate date].timeIntervalSince1970)}
                                                          options:0 error:nil];
            [out writeToURL:ClientIdFile() atomically:YES];
            return cid;
        }
    }
    [self log:@"soundcloud: client_id harvest found nothing usable"];
    return nil;
}

- (NSString *)clientIdRefresh:(BOOL)refresh {
    if (!refresh && _clientId) return _clientId;
    if (!refresh) {
        NSData *data = [NSData dataWithContentsOfURL:ClientIdFile()];
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if ([json isKindOfClass:[NSDictionary class]] && [json[@"client_id"] isKindOfClass:[NSString class]] && [json[@"client_id"] length]) {
            _clientId = json[@"client_id"];
            return _clientId;
        }
    }
    _clientId = [self harvestClientId];
    return _clientId;
}

#pragma mark - API (worker only)

// GET returning parsed JSON. `fullURL` (next_href) wins over path/query. 401/403: harvest once, retry once.
- (SVSoundCloudStatus)getPath:(nullable NSString *)path query:(NSArray<NSURLQueryItem *> *)items fullURL:(nullable NSString *)fullURL
                         json:(id *)outJson {
    if (self.isBlocked) return SVSoundCloudStatusBlocked;
    for (int attempt = 0; attempt < 2; attempt++) {
        NSString *cid = [self clientIdRefresh:attempt == 1];
        if (self.isBlocked) return SVSoundCloudStatusBlocked;
        if (cid.length == 0) return SVSoundCloudStatusFailed;
        NSURLComponents *c = [NSURLComponents componentsWithString:fullURL ? NS(scmatch::stripClientId(fullURL.UTF8String ?: "")) : [kApiBase stringByAppendingString:path]];
        if (!c) return SVSoundCloudStatusFailed;
        NSMutableArray<NSURLQueryItem *> *q = [(fullURL ? c.queryItems : items) mutableCopy] ?: [NSMutableArray array];
        [q addObject:[NSURLQueryItem queryItemWithName:@"client_id" value:cid]];
        c.queryItems = q;
        if (!c.URL) return SVSoundCloudStatusFailed;
        NSHTTPURLResponse *resp = nil;
        NSData *data = [self fetch:c.URL accept:@"application/json" response:&resp];
        if (!data) return SVSoundCloudStatusFailed;
        if (resp.statusCode == 429) return SVSoundCloudStatusBlocked;
        if ((resp.statusCode == 401 || resp.statusCode == 403) && attempt == 0) continue;
        if (resp.statusCode == 404) return SVSoundCloudStatusNotFound;
        if (resp.statusCode != 200) return SVSoundCloudStatusFailed;
        id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (!json) return SVSoundCloudStatusFailed;
        *outJson = json;
        return SVSoundCloudStatusOK;
    }
    return SVSoundCloudStatusFailed;
}

static NSURLQueryItem *Q(NSString *n, NSString *v) { return [NSURLQueryItem queryItemWithName:n value:v]; }

#pragma mark - Public

- (void)searchUsers:(NSString *)name completion:(void (^)(std::vector<scmatch::Profile>, SVSoundCloudStatus))completion {
    if (name.length == 0) { completion({}, SVSoundCloudStatusOK); return; }
    dispatch_async(_queue, ^{
        id json = nil;
        SVSoundCloudStatus st = [self getPath:@"/search/users" query:@[Q(@"q", name), Q(@"limit", @"10")] fullURL:nil json:&json];
        if (st != SVSoundCloudStatusOK) { completion({}, st); return; }
        NSArray *items = [json isKindOfClass:[NSDictionary class]] ? json[@"collection"] : nil;
        if (![items isKindOfClass:[NSArray class]]) { completion({}, SVSoundCloudStatusFailed); return; }
        std::vector<scmatch::Profile> out;
        for (id u in items)
            if ([u isKindOfClass:[NSDictionary class]]) {
                scmatch::Profile p = ProfileFromJSON(u);
                if (p.id > 0) out.push_back(std::move(p));
            }
        completion(std::move(out), SVSoundCloudStatusOK);
    });
}

- (void)userWithId:(long long)userId completion:(void (^)(scmatch::Profile, SVSoundCloudStatus))completion {
    if (userId <= 0) { completion(scmatch::Profile(), SVSoundCloudStatusFailed); return; }
    dispatch_async(_queue, ^{
        id json = nil;
        SVSoundCloudStatus st = [self getPath:[NSString stringWithFormat:@"/users/%lld", userId] query:@[] fullURL:nil json:&json];
        if (st != SVSoundCloudStatusOK) { completion(scmatch::Profile(), st); return; }
        scmatch::Profile p = [json isKindOfClass:[NSDictionary class]] ? ProfileFromJSON(json) : scmatch::Profile();
        if (p.id <= 0) { completion(scmatch::Profile(), SVSoundCloudStatusFailed); return; }
        completion(std::move(p), SVSoundCloudStatusOK);
    });
}

- (void)tracksOfUserId:(long long)userId completion:(void (^)(NSArray<NSString *> *, SVSoundCloudStatus))completion {
    if (userId <= 0) { completion(nil, SVSoundCloudStatusFailed); return; }
    dispatch_async(_queue, ^{
        id json = nil;
        SVSoundCloudStatus st = [self getPath:[NSString stringWithFormat:@"/users/%lld/tracks", userId] query:@[Q(@"limit", @"50")]
                                      fullURL:nil json:&json];
        if (st == SVSoundCloudStatusNotFound) { completion(@[], SVSoundCloudStatusOK); return; }
        if (st != SVSoundCloudStatusOK) { completion(nil, st); return; }
        NSArray *items = [json isKindOfClass:[NSDictionary class]] ? json[@"collection"] : nil;
        NSMutableArray<NSString *> *titles = [NSMutableArray array];
        for (id t in ([items isKindOfClass:[NSArray class]] ? items : @[]))
            if ([t isKindOfClass:[NSDictionary class]] && [t[@"title"] isKindOfClass:[NSString class]]) [titles addObject:t[@"title"]];
        completion(titles, SVSoundCloudStatusOK);
    });
}

- (std::vector<scmatch::Profile>)cachedFollowingsForProfileURL:(NSString *)profileURL {
    std::vector<scmatch::Profile> out;
    NSData *data = [NSData dataWithContentsOfURL:self.followsCacheURL];
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![json isKindOfClass:[NSDictionary class]] || ![json[@"v"] isEqual:@(kFollowsCacheVersion)] || ![json[@"profile"] isEqual:profileURL] || ![json[@"users"] isKindOfClass:[NSArray class]]) return out;
    for (id u in json[@"users"]) if ([u isKindOfClass:[NSDictionary class]]) out.push_back(ProfileFromCache(u));
    return out;
}

- (void)followingsForProfileURL:(NSString *)profileURL
                     completion:(void (^)(std::vector<scmatch::Profile>, BOOL, SVSoundCloudStatus))completion {
    dispatch_async(_queue, ^{
        NSData *cached = [NSData dataWithContentsOfURL:self.followsCacheURL];
        id cj = cached ? [NSJSONSerialization JSONObjectWithData:cached options:0 error:nil] : nil;
        if ([cj isKindOfClass:[NSDictionary class]] && [cj[@"v"] isEqual:@(kFollowsCacheVersion)] && [cj[@"profile"] isEqual:profileURL] && [cj[@"fetched"] isKindOfClass:[NSNumber class]] &&
            [NSDate date].timeIntervalSince1970 - [cj[@"fetched"] doubleValue] < kFollowsMaxAge && [cj[@"users"] isKindOfClass:[NSArray class]]) {
            completion([self cachedFollowingsForProfileURL:profileURL], NO, SVSoundCloudStatusOK);
            return;
        }
        id json = nil;
        SVSoundCloudStatus st = [self getPath:@"/resolve" query:@[Q(@"url", profileURL)] fullURL:nil json:&json];
        const long long uid = (st == SVSoundCloudStatusOK && [json isKindOfClass:[NSDictionary class]] &&
                               [json[@"id"] respondsToSelector:@selector(longLongValue)]) ? [json[@"id"] longLongValue] : 0;
        if (uid <= 0) { completion({}, YES, st == SVSoundCloudStatusOK ? SVSoundCloudStatusFailed : st); return; }
        std::vector<scmatch::Profile> all;
        NSString *next = nil;
        for (int page = 0; page < kMaxFollowingPages; page++) {
            id pj = nil;
            st = next ? [self getPath:nil query:@[] fullURL:next json:&pj]
                      : [self getPath:[NSString stringWithFormat:@"/users/%lld/followings", uid]
                                query:@[Q(@"limit", @"200"), Q(@"linked_partitioning", @"1")] fullURL:nil json:&pj];
            if (st != SVSoundCloudStatusOK || ![pj isKindOfClass:[NSDictionary class]]) {
                completion({}, YES, st == SVSoundCloudStatusOK ? SVSoundCloudStatusFailed : st);  // partial lists are never stored
                return;
            }
            for (id u in ([pj[@"collection"] isKindOfClass:[NSArray class]] ? pj[@"collection"] : @[]))
                if ([u isKindOfClass:[NSDictionary class]]) {
                    scmatch::Profile p = ProfileFromJSON(u);
                    if (p.id > 0) all.push_back(std::move(p));
                }
            next = [pj[@"next_href"] isKindOfClass:[NSString class]] ? pj[@"next_href"] : nil;
            if (next.length == 0) break;
        }
        NSMutableArray *users = [NSMutableArray array];
        for (const auto &p : all) [users addObject:JSONFromProfile(p)];
        NSData *out = [NSJSONSerialization dataWithJSONObject:@{@"v": @(kFollowsCacheVersion), @"profile": profileURL, @"userId": @(uid),
                                                                @"fetched": @((long long)[NSDate date].timeIntervalSince1970), @"users": users}
                                                      options:0 error:nil];
        [out writeToURL:self.followsCacheURL atomically:YES];
        completion(std::move(all), YES, SVSoundCloudStatusOK);
    });
}

- (void)downloadImageAtURL:(NSURL *)url completion:(void (^)(NSData *_Nullable))completion {
    static NSArray<NSString *> *hosts;
    static SVRedirectGuard *guard;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        hosts = @[@"sndcdn.com"];
        guard = [SVRedirectGuard guardWithHosts:hosts];
    });
    if (![SVRedirectGuard url:url isAllowedForHosts:hosts]) { completion(nil); return; }
    NSURLSessionDataTask *task = [_cdnSession dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *r, NSError *error) {
        const NSInteger status = [r isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)r).statusCode : 0;
        completion((error || status != 200) ? nil : data);
    }];
    task.delegate = guard;
    [task resume];
}

@end
