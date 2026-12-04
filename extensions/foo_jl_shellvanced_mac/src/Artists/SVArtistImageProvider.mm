//
//  SVArtistImageProvider.mm
//  foo_jl_shellvanced_mac
//
//  Cache + orchestration. The photo decisions live in SVArtistPhotoResolver (SDK-free, also run by
//  Tools/photo-check). Sources, best first:
//    1. SoundCloud photo (<h>.sc.jpg) of a Followed / Confirmed profile
//    2. Spotify photo (<h>.sp.jpg): the Web API search (optional setting) or the oEmbed thumbnail of the
//       Spotify id found in a confirmed SoundCloud bio
//    3. Deezer real photo (<h>.jpg)
//    4. SoundCloud photo of a Probable profile (<h>.sc.jpg)
//    5. Deezer cover-like picture (<h>.cl, 30 days)
//    6. newest album's cover, else initials
//  The per-artist SoundCloud result is kept for good in ~/Library/Application Support/foo_jl_shellvanced/
//  soundcloud-map.json (it is the only non-purgeable store; photos and negatives stay in Caches). A mapped
//  artist is never searched again: a missing/old .sc.jpg or a missing banner is re-fetched through GET /users/{id}.
//  Banners (<h>.banner.jpg) come from the same profile (Followed / Confirmed / Probable). SoundCloud misses live in
//  negative.json under sc: keys (30 days). The best cached source is shown at once; SoundCloud and Spotify
//  are looked up independently and swapped in when they land.
//  Every decision trace is appended to photo-log.txt; the library evidence is exported to
//  library-evidence.json for the photo-check tool.
//

#import "SVArtistImageProvider.h"
#import "SVArtistLibrary.h"
#import "SVArtistPhotoResolver.h"
#import "SVSpotifyClient.h"
#import "SVSoundCloudClient.h"
#include "../Integration/SVRemoteAlbums.h"
#include "SoundCloudMatchCore.h"
#include "../Core/BrandLinkCore.h"
#include "../Integration/ShellConfig.h"
#include "../../../../shared/ArtistNames.h"

#import <CommonCrypto/CommonDigest.h>

NSNotificationName const SVArtistImagesDidChangeNotification = @"SVArtistImagesDidChangeNotification";

static const NSTimeInterval kNegativeTTL = 30.0 * 24 * 60 * 60;
// Bump when the matching rules change so stored negatives (Deezer and sp:) are re-checked once.
// v4: title cleanup + co-artist evidence. v5: Spotify album lookups fixed (limit 10) + compilation track evidence.
// v6: Spotify is a preferred, independent source (own .sp.jpg), so earlier sp: misses are re-checked.
// v7: SoundCloud-first (sc: keys); Spotify Web API search is off by default.
static const int kNegativeRuleVersion = 7;

@interface SVPendingRequest : NSObject
@property CGFloat size;
@property (copy) void (^completion)(NSImage *);
@end
@implementation SVPendingRequest
@end

#pragma mark - Drawing

static NSString *Initials(NSString *name) {
    NSMutableString *s = [NSMutableString string];
    for (NSString *w in [name componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet]) {
        if (w.length == 0) continue;
        unichar c = [w characterAtIndex:0];
        if (![[NSCharacterSet alphanumericCharacterSet] characterIsMember:c]) continue;
        [s appendString:[[w substringToIndex:[w rangeOfComposedCharacterSequenceAtIndex:0].length] uppercaseString]];
        if (s.length >= 2) break;
    }
    return s.length ? s : @"?";
}

// Round crop at `points`. `source` nil draws a placeholder with initials.
static NSImage *RoundImage(NSImage *source, NSString *name, CGFloat points) {
    NSSize size = NSMakeSize(points, points);
    NSString *initials = source ? nil : Initials(name);
    BOOL (^draw)(NSRect) = ^BOOL(NSRect rect) {
        NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:rect];
        [NSGraphicsContext saveGraphicsState];
        [circle addClip];
        if (source) {
            NSSize s = source.size;
            if (s.width > 0 && s.height > 0) {
                CGFloat side = MIN(s.width, s.height);
                NSRect from = NSMakeRect((s.width - side) / 2, (s.height - side) / 2, side, side);  // center square
                [source drawInRect:rect fromRect:from operation:NSCompositingOperationSourceOver
                          fraction:1.0 respectFlipped:YES
                             hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
            }
        } else {
            [[NSColor colorWithWhite:0.5 alpha:0.35] setFill];
            NSRectFill(rect);
            NSDictionary *attrs = @{
                NSFontAttributeName: [NSFont systemFontOfSize:rect.size.height * 0.38 weight:NSFontWeightSemibold],
                NSForegroundColorAttributeName: [NSColor colorWithWhite:1.0 alpha:0.85]};
            NSSize t = [initials sizeWithAttributes:attrs];
            [initials drawAtPoint:NSMakePoint(NSMidX(rect) - t.width / 2, NSMidY(rect) - t.height / 2)
                   withAttributes:attrs];
        }
        [NSGraphicsContext restoreGraphicsState];
        return YES;
    };

    // Render once into a bitmap at points x backing scale (2x when unknown): no lazy
    // re-decode/re-scale of the full-size source on every redraw.
    CGFloat scale = NSScreen.mainScreen.backingScaleFactor;
    if (scale < 1) scale = 2;
    NSInteger px = (NSInteger)ceil(points * scale);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:px pixelsHigh:px bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
        colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep.size = size;
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:ctx];
    ctx.imageInterpolation = NSImageInterpolationHigh;
    draw(NSMakeRect(0, 0, points, points));
    [NSGraphicsContext restoreGraphicsState];
    NSImage *img = [[NSImage alloc] initWithSize:size];
    [img addRepresentation:rep];
    return img;
}


static NSUInteger CostOf(NSImage *img) {
    NSImageRep *r = img.representations.firstObject;
    return (NSUInteger)(r ? r.pixelsWide * r.pixelsHigh : img.size.width * img.size.height) * 4;
}


static const NSTimeInterval kRetryDelay = 60.0;
static const NSUInteger kMaxTransientEntries = 2000;

// In-memory short-circuit for transient failures (60 s) and "no photo, no cover" (this session).
@interface SVTransientResult : NSObject
@property BOOL hasCover;  // the cover itself lives in the cost-limited _transientCovers cache
@property (strong) NSDate *until;
@end
@implementation SVTransientResult
@end


#pragma mark - Provider

@implementation SVArtistImageProvider {
    NSCache<NSString *, NSImage *> *_sourceCache;   // key -> square source (photo or cover)
    NSCache<NSString *, NSImage *> *_roundCache;    // key|size -> rounded
    NSMutableDictionary<NSString *, NSMutableArray<SVPendingRequest *> *> *_pending;  // main thread only
    NSOperationQueue *_workQueue;
    dispatch_queue_t _diskQueue;                    // serial: writes + negative store
    NSURL *_cacheDir;
    NSMutableDictionary<NSString *, NSNumber *> *_negative;  // key -> epoch; _diskQueue only
    BOOL _negativeSavePending;                               // _diskQueue only
    BOOL _exportPending;                            // main thread only
    NSMutableSet<NSString *> *_spotifyInFlight;     // main thread only: keys with a background Spotify lookup
    NSMutableSet<NSString *> *_scInFlight;          // main thread only: keys with a background SoundCloud lookup
    NSMutableSet<NSString *> *_oembedInFlight;      // main thread only
    NSCache<NSString *, NSImage *> *_bannerCache;   // main thread only: key -> banner
    NSMutableSet<NSString *> *_bannerAbsent;        // main thread only: keys with no banner file (until one lands)
    NSMutableArray<NSArray<NSString *> *> *_scRefreshQueue;  // main thread only: [name, key] id refreshes, run one at a time
    BOOL _scRefreshRunning;                         // main thread only
    NSURL *_supportDir;                             // ~/Library/Application Support/foo_jl_shellvanced
    NSMutableDictionary<NSString *, NSDictionary *> *_scMap;  // main thread only: key -> {id, slug, status, followers, spotifyId, checked}
    std::vector<scmatch::Profile> _follows;         // main thread only: the user's SoundCloud followings
    NSString *_followsProfile;                      // main thread only: profile URL _follows belongs to
    BOOL _followsChecked;                           // main thread only: refresh attempted this session
    NSString *_headerKey;                           // main thread: artist page header's key (Spotify priority)
    NSMutableSet<NSString *> *_upgraded;            // main thread: keys whose better photo landed after the first fallback
    NSMutableDictionary<NSString *, SVTransientResult *> *_transient;  // main thread only; no images
    NSCache<NSString *, NSImage *> *_transientCovers;   // 60 s covers, cost-limited
    NSCache<NSString *, NSImage *> *_transientRounds;   // rounded images for transient hits, cost-limited
}

+ (instancetype)shared {
    static SVArtistImageProvider *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [[SVArtistImageProvider alloc] init]; });
    return instance;
}

- (instancetype)init {
    if ((self = [super init])) {
        _sourceCache = [[NSCache alloc] init];
        _sourceCache.totalCostLimit = 64 * 1024 * 1024;
        _roundCache = [[NSCache alloc] init];
        _roundCache.totalCostLimit = 32 * 1024 * 1024;
        _transient = [NSMutableDictionary dictionary];
        _spotifyInFlight = [NSMutableSet set];
        _scInFlight = [NSMutableSet set];
        _oembedInFlight = [NSMutableSet set];
        _bannerCache = [[NSCache alloc] init];
        _bannerCache.totalCostLimit = 32 * 1024 * 1024;
        _bannerAbsent = [NSMutableSet set];
        _scRefreshQueue = [NSMutableArray array];
        _upgraded = [NSMutableSet set];
        _transientCovers = [[NSCache alloc] init];
        _transientCovers.totalCostLimit = 16 * 1024 * 1024;
        _transientRounds = [[NSCache alloc] init];
        _transientRounds.totalCostLimit = 8 * 1024 * 1024;
        // A new library snapshot may know artists/albums the old one did not: forget session/transient results.
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(clearTransient)
            name:SVArtistLibraryDidChangeNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(scheduleLibraryExport)
            name:SVArtistLibraryDidChangeNotification object:nil];
        __weak SVArtistImageProvider *weakSelf = self;
        [SVSpotifyClient shared].rateLimitLogger = ^(NSString *line) {  // worker thread
            NSISO8601DateFormatter *f = [[NSISO8601DateFormatter alloc] init];
            [weakSelf appendLogText:[NSString stringWithFormat:@"%@ %@\n", [f stringFromDate:[NSDate date]], line]];
        };
        [SVSoundCloudClient shared].logger = ^(NSString *line) {  // worker thread
            NSISO8601DateFormatter *f = [[NSISO8601DateFormatter alloc] init];
            [weakSelf appendLogText:[NSString stringWithFormat:@"%@ %@\n", [f stringFromDate:[NSDate date]], line]];
        };
        _pending = [NSMutableDictionary dictionary];
        _workQueue = [[NSOperationQueue alloc] init];
        _workQueue.maxConcurrentOperationCount = 3;
        _workQueue.qualityOfService = NSQualityOfServiceUtility;
        _diskQueue = dispatch_queue_create("foo_jl_shellvanced.artistimages.disk", DISPATCH_QUEUE_SERIAL);
        NSURL *caches = [[NSFileManager defaultManager] URLsForDirectory:NSCachesDirectory
                                                               inDomains:NSUserDomainMask].firstObject;
        _cacheDir = [[caches URLByAppendingPathComponent:@"foo_jl_shellvanced" isDirectory:YES]
                        URLByAppendingPathComponent:@"artists" isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:_cacheDir withIntermediateDirectories:YES
                                                  attributes:nil error:nil];
        NSURL *support = [[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory
                                                                inDomains:NSUserDomainMask].firstObject;
        _supportDir = [support URLByAppendingPathComponent:@"foo_jl_shellvanced" isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:_supportDir withIntermediateDirectories:YES
                                                  attributes:nil error:nil];
        [self migrateCacheIfNeeded];
        [self migrateSoundCloudMapIfNeeded];
        [self loadSoundCloudMap];
        [self mirrorSoundCloudProfile];
    }
    return self;
}

#pragma mark - Keys and disk

static NSString *const kCacheFormat = @"4";

// v4: earlier caches may hold wrong-artist photos, Deezer placeholders and cover-like pictures; wipe once.
- (void)migrateCacheIfNeeded {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSURL *marker = [_cacheDir URLByAppendingPathComponent:@"format"];
    NSString *cur = [NSString stringWithContentsOfURL:marker encoding:NSUTF8StringEncoding error:nil];
    if ([cur isEqualToString:kCacheFormat]) return;
    for (NSURL *u in [fm contentsOfDirectoryAtURL:_cacheDir includingPropertiesForKeys:nil options:0 error:nil])
        if ([u.pathExtension isEqualToString:@"jpg"] || [u.pathExtension isEqualToString:@"cl"] ||
            [u.lastPathComponent isEqualToString:@"negative.json"])
            [fm removeItemAtURL:u error:nil];
    [kCacheFormat writeToURL:marker atomically:YES encoding:NSUTF8StringEncoding error:nil];
}


static NSString *SHA1Hex(NSString *s) {
    const char *utf8 = s.UTF8String;
    unsigned char md[CC_SHA1_DIGEST_LENGTH];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CC_SHA1(utf8, (CC_LONG)strlen(utf8), md);
#pragma clang diagnostic pop
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA1_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA1_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", md[i]];
    return hex;
}

- (NSURL *)photoURLForKey:(NSString *)key {
    return [_cacheDir URLByAppendingPathComponent:[SHA1Hex(key) stringByAppendingString:@".jpg"]];
}

// Spotify photo (preferred source).
- (NSURL *)spotifyPhotoURLForKey:(NSString *)key {
    return [_cacheDir URLByAppendingPathComponent:[SHA1Hex(key) stringByAppendingString:@".sp.jpg"]];
}

// SoundCloud avatar (Followed / Confirmed / Probable per soundcloud-map.json).
- (NSURL *)soundCloudPhotoURLForKey:(NSString *)key {
    return [_cacheDir URLByAppendingPathComponent:[SHA1Hex(key) stringByAppendingString:@".sc.jpg"]];
}

// Profile banner (long side <= 2000 px JPEG) of a Followed / Confirmed / Probable SoundCloud profile.
- (NSURL *)bannerURLForKey:(NSString *)key {
    return [_cacheDir URLByAppendingPathComponent:[SHA1Hex(key) stringByAppendingString:@".banner.jpg"]];
}

// Permanent: Application Support, not Caches (macOS may purge Caches).
- (NSURL *)soundCloudMapURL { return [_supportDir URLByAppendingPathComponent:@"soundcloud-map.json"]; }

// One-time: the map used to live in the artist cache folder.
- (void)migrateSoundCloudMapIfNeeded {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSURL *dest = [self soundCloudMapURL];
    NSURL *old = [_cacheDir URLByAppendingPathComponent:@"soundcloud-map.json"];
    if ([fm fileExistsAtPath:dest.path] || ![fm fileExistsAtPath:old.path]) return;
    [fm moveItemAtURL:old toURL:dest error:nil];
}

// Cover-like Deezer picture kept as a weaker fallback (30-day TTL by mtime).
- (NSURL *)coverLikeURLForKey:(NSString *)key {
    return [_cacheDir URLByAppendingPathComponent:[SHA1Hex(key) stringByAppendingString:@".cl"]];
}

- (NSURL *)negativeURL { return [_cacheDir URLByAppendingPathComponent:@"negative.json"]; }

// Must be called on _diskQueue.
- (NSMutableDictionary<NSString *, NSNumber *> *)negativeStoreLocked {
    if (!_negative) {
        _negative = [NSMutableDictionary dictionary];
        NSData *data = [NSData dataWithContentsOfURL:[self negativeURL]];
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        // Format {"v":kNegativeRuleVersion,"e":{key:epoch}}. Files written under an older matching rule
        // (including unversioned ones) are ignored so the current rule re-checks those artists once.
        NSDictionary *entries = nil;
        if ([json isKindOfClass:[NSDictionary class]] && [json[@"v"] isEqual:@(kNegativeRuleVersion)] &&
            [json[@"e"] isKindOfClass:[NSDictionary class]])
            entries = json[@"e"];
        if (entries) {
            NSTimeInterval now = [NSDate date].timeIntervalSince1970;
            [entries enumerateKeysAndObjectsUsingBlock:^(id k, id v, BOOL *stop) {
                if ([k isKindOfClass:[NSString class]] && [v isKindOfClass:[NSNumber class]] &&
                    now - [v doubleValue] < kNegativeTTL)
                    self->_negative[k] = v;
            }];
        }
    }
    return _negative;
}

- (void)isNegativeKey:(NSString *)key completion:(void (^)(BOOL negative))completion {
    dispatch_async(_diskQueue, ^{
        NSNumber *when = [self negativeStoreLocked][key];
        BOOL neg = when && [NSDate date].timeIntervalSince1970 - when.doubleValue < kNegativeTTL;
        dispatch_async(dispatch_get_main_queue(), ^{ completion(neg); });
    });
}

- (void)recordNegativeKey:(NSString *)key {
    dispatch_async(_diskQueue, ^{
        NSMutableDictionary *store = [self negativeStoreLocked];
        store[key] = @([NSDate date].timeIntervalSince1970);
        if (self->_negativeSavePending) return;  // a coalesced write is already scheduled
        self->_negativeSavePending = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), self->_diskQueue, ^{
            self->_negativeSavePending = NO;
            NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"v": @(kNegativeRuleVersion), @"e": [self negativeStoreLocked]} options:0 error:nil];
            [data writeToURL:[self negativeURL] atomically:YES];
        });
    });
}

#pragma mark - Public

- (void)imageForArtist:(NSString *)name size:(CGFloat)points completion:(void (^)(NSImage *))completion {
    [self imageForArtist:name size:points priority:NO completion:completion];
}

- (void)imageForArtist:(NSString *)name size:(CGFloat)points priority:(BOOL)priority
            completion:(void (^)(NSImage *))completion {
    NSAssert([NSThread isMainThread], @"main thread only");
    if (points < 1) points = 1;
    std::string stdName = name.UTF8String ? name.UTF8String : "";
    NSString *key = [NSString stringWithUTF8String:artistnames::artistKey(stdName).c_str()] ?: @"";
    if (key.length == 0) { completion(RoundImage(nil, name, points)); return; }
    if (priority) _headerKey = key;

    NSString *roundKey = [NSString stringWithFormat:@"%@|%g", key, points];
    NSImage *cached = [_roundCache objectForKey:roundKey];
    if (cached) { completion(cached); return; }

    NSImage *source = [_sourceCache objectForKey:key];
    if (source) {
        NSImage *round = RoundImage(source, name, points);
        [_roundCache setObject:round forKey:roundKey cost:CostOf(round)];
        completion(round);
        return;
    }

    SVTransientResult *t = _transient[key];
    if (t) {
        if ([t.until timeIntervalSinceNow] > 0) {
            NSString *tKey = [self transientRoundKeyForKey:key size:points entry:t];
            NSImage *tRound = [_transientRounds objectForKey:tKey];
            if (tRound) { completion(tRound); return; }
            NSImage *cover = t.hasCover ? [_transientCovers objectForKey:key] : nil;
            if (!t.hasCover || cover) {  // (cover evicted under memory pressure -> rerun below)
                NSImage *round = RoundImage(cover, name, points);
                [_transientRounds setObject:round forKey:tKey cost:CostOf(round)];
                completion(round);
                return;
            }
        }
        [_transient removeObjectForKey:key];  // expired or cover evicted: run the pipeline again
    }

    SVPendingRequest *req = [[SVPendingRequest alloc] init];
    req.size = points;
    req.completion = completion;
    NSMutableArray *list = _pending[key];
    if (list) { [list addObject:req]; return; }  // load already in flight
    _pending[key] = [NSMutableArray arrayWithObject:req];
    [self loadForName:name key:key];
}

// Main thread. `source` nil = placeholder. `cache` NO for transient failures so a retry can happen.
// With cache NO the result is remembered for kRetryDelay only (transient failure); with cache YES
// and no image (no photo, no cover) it is remembered for the session.
- (void)finishKey:(NSString *)key name:(NSString *)name source:(NSImage *)source cache:(BOOL)cache {
    if ([_upgraded containsObject:key]) {  // a later fallback must not overwrite the landed photo
        NSImage *up = [_sourceCache objectForKey:key];
        if (up) { source = up; cache = YES; }
    }
    if (source && cache) {
        [_sourceCache setObject:source forKey:key cost:CostOf(source)];
        [_transient removeObjectForKey:key];
    } else {
        // Bounded: prune expired entries on write; hard cap as a backstop.
        if (_transient.count >= kMaxTransientEntries) {
            NSDate *now = [NSDate date];
            for (NSString *k in [_transient allKeys])
                if ([_transient[k].until compare:now] != NSOrderedDescending) [_transient removeObjectForKey:k];
            if (_transient.count >= kMaxTransientEntries) [_transient removeAllObjects];
        }
        SVTransientResult *t = [[SVTransientResult alloc] init];
        t.until = cache ? [NSDate distantFuture] : [NSDate dateWithTimeIntervalSinceNow:kRetryDelay];
        t.hasCover = source != nil;
        _transient[key] = t;
        if (source) [_transientCovers setObject:source forKey:key cost:CostOf(source)];
        else [_transientCovers removeObjectForKey:key];
    }
    SVTransientResult *tr = _transient[key];
    NSArray<SVPendingRequest *> *list = _pending[key];
    [_pending removeObjectForKey:key];
    for (SVPendingRequest *req in list) {
        NSImage *round = RoundImage(source, name, req.size);
        if (source && cache)
            [_roundCache setObject:round forKey:[NSString stringWithFormat:@"%@|%g", key, req.size]
                              cost:CostOf(round)];
        else if (tr)
            [_transientRounds setObject:round forKey:[self transientRoundKeyForKey:key size:req.size entry:tr]
                                   cost:CostOf(round)];
        req.completion(round);
    }
}

// Includes the expiry so a round rendered for an earlier transient result is never reused.
- (NSString *)transientRoundKeyForKey:(NSString *)key size:(CGFloat)points entry:(SVTransientResult *)t {
    return [NSString stringWithFormat:@"%@|%g|%.0f", key, points, t.until.timeIntervalSinceReferenceDate];
}

- (void)clearTransient {
    [_transient removeAllObjects];
    [_transientCovers removeAllObjects];
    [_transientRounds removeAllObjects];
}


#pragma mark - Pipeline

static NSString *const kSpotifyNegPrefix = @"sp:";
static NSString *const kSoundCloudNegPrefix = @"sc:";

typedef NS_ENUM(NSInteger, SVCachedSource) { SVCachedNone, SVCachedSoundCloud, SVCachedSpotify, SVCachedDeezer, SVCachedSoundCloudProbable, SVCachedCoverLike };

static NSImage *LoadDownscaled(NSURL *url) {
    NSImage *img = [[NSImage alloc] initWithContentsOfURL:url];
    return (img && img.size.width > 0 && img.size.height > 0) ? SVDownscaledImage(img) : nil;
}

// Evidence for one artist from the library snapshot. Main thread.
static SVArtistEvidence *EvidenceFor(NSString *name) {
    SVArtistLibrary *lib = [SVArtistLibrary shared];
    SVArtistEvidence *e = [[SVArtistEvidence alloc] init];
    e.name = name;
    e.albumTitles = [lib albumTitlesForArtist:name];
    e.userTitles = [lib userTitlesForArtist:name];
    e.coArtistKeys = [lib coArtistKeysForArtist:name];
    e.collabStrings = [lib collabStringsForArtist:name];
    if (e.userTitles.count == 0) {   // known only from the wishlist: its titles tell artists of one name apart
        NSMutableArray<NSString *> *albums = [NSMutableArray array], *titles = [NSMutableArray array];
        for (NSDictionary *a in SVWishlistAlbumsByArtist(name)) {
            if ([a[@"title"] isKindOfClass:[NSString class]]) { [albums addObject:a[@"title"]]; [titles addObject:a[@"title"]]; }
            if (![a[@"tracks"] isKindOfClass:[NSArray class]]) continue;
            for (NSDictionary *t in a[@"tracks"])
                if ([t isKindOfClass:[NSDictionary class]] && [t[@"title"] isKindOfClass:[NSString class]]) [titles addObject:t[@"title"]];
        }
        if (titles.count) { e.albumTitles = albums; e.userTitles = titles; }
    }
    return e;
}

static BOOL IsStrongStatusName(NSString *s) { return [s isEqualToString:@"Followed"] || [s isEqualToString:@"Confirmed"]; }

// Best cached source, in display order: SoundCloud (Followed/Confirmed), Spotify, Deezer, SoundCloud (Probable),
// kept cover-like Deezer picture (< 30 days old). Runs on the work queue; `scStatus` is the map status (or nil).
- (NSImage *)loadBestForKey:(NSString *)key scStatus:(NSString *)scStatus source:(SVCachedSource *)outSource {
    NSURL *sc = [self soundCloudPhotoURLForKey:key];
    NSImage *img = nil;
    SVCachedSource source = SVCachedNone;
    if (IsStrongStatusName(scStatus)) { img = LoadDownscaled(sc); if (img) source = SVCachedSoundCloud; }
    if (!img) { img = LoadDownscaled([self spotifyPhotoURLForKey:key]); if (img) source = SVCachedSpotify; }
    if (!img) { img = LoadDownscaled([self photoURLForKey:key]); if (img) source = SVCachedDeezer; }
    if (!img && [scStatus isEqualToString:@"Probable"]) { img = LoadDownscaled(sc); if (img) source = SVCachedSoundCloudProbable; }
    if (!img) {
        NSURL *coverLike = [self coverLikeURLForKey:key];
        NSDate *mtime = nil;
        [coverLike getResourceValue:&mtime forKey:NSURLContentModificationDateKey error:nil];
        if (mtime && -[mtime timeIntervalSinceNow] < kNegativeTTL) {
            img = LoadDownscaled(coverLike);
            if (img) source = SVCachedCoverLike;
        }
    }
    *outSource = source;
    return img;
}

// Step 1: best cached source.
- (void)loadForName:(NSString *)name key:(NSString *)key {
    NSString *scStatus = _scMap[key][@"status"];
    [_workQueue addOperationWithBlock:^{
        SVCachedSource source = SVCachedNone;
        NSImage *img = [self loadBestForKey:key scStatus:scStatus source:&source];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (img) {
                [self finishKey:key name:name source:img cache:YES];
                if (source != SVCachedSoundCloud) [self maybeResolveSoundCloudForName:name key:key];
                else [self maybeRefreshSoundCloudForName:name key:key];
                if (source != SVCachedSoundCloud && source != SVCachedSpotify) [self maybeResolveSpotifyForName:name key:key];
            } else {
                [self checkNegativeForName:name key:key];
            }
        });
    }];
}

// A new file landed for `key`: show the best source again (never a worse one than what is cached).
- (void)reloadBestForName:(NSString *)name key:(NSString *)key {
    NSString *scStatus = _scMap[key][@"status"];
    [_workQueue addOperationWithBlock:^{
        SVCachedSource source = SVCachedNone;
        NSImage *img = [self loadBestForKey:key scStatus:scStatus source:&source];
        if (!img) return;
        dispatch_async(dispatch_get_main_queue(), ^{ [self upgradeKey:key toImage:img]; });
    }];
}

// Step 2: nothing cached. SoundCloud and Spotify get their own turn; a fresh Deezer miss skips the Deezer lookup.
- (void)checkNegativeForName:(NSString *)name key:(NSString *)key {
    [self maybeResolveSoundCloudForName:name key:key];
    [self isNegativeKey:key completion:^(BOOL negative) {
        if (negative) {
            [self fallbackForName:name key:key cacheResult:YES];
            [self maybeResolveSpotifyForName:name key:key];
            return;
        }
        [[SVArtistPhotoResolver shared] resolveDeezer:EvidenceFor(name) completion:^(SVPhotoOutcome *o) {
            NSString *result;
            switch (o.kind) {
                case SVPhotoReal: {
                    result = @"real";
                    NSURL *dest = [self photoURLForKey:key];
                    NSData *data = o.data;
                    dispatch_async(self->_diskQueue, ^{ [data writeToURL:dest atomically:YES]; });
                    [self finishKey:key name:name source:o.image cache:YES];
                    break;
                }
                case SVPhotoCoverLike: {
                    result = @"cover-like";
                    NSURL *dest = [self coverLikeURLForKey:key];
                    NSData *data = o.data;
                    dispatch_async(self->_diskQueue, ^{ [data writeToURL:dest atomically:YES]; });
                    [self finishKey:key name:name source:o.image cache:YES];
                    break;
                }
                default:
                    if (o.verifiedMiss) {
                        result = @"miss";
                        [self recordNegativeKey:key];
                        [self fallbackForName:name key:key cacheResult:YES];
                    } else {
                        result = @"failed (transient)";
                        [self fallbackForName:name key:key cacheResult:NO];  // retry later
                    }
            }
            [self logOutcome:o artist:name service:@"deezer" result:result];
            [self maybeResolveSpotifyForName:name key:key];
        }];
    }];
}

#pragma mark - SoundCloud

- (NSString *)soundCloudProfileURL {
    NSString *s = [NSString stringWithUTF8String:shell_config::getString(shell_config::kSoundCloudProfile, "").c_str()] ?: @"";
    return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

// The profile URL is mirrored to a small file so Tools/photo-check can use the saved preference.
- (void)mirrorSoundCloudProfile {
    NSURL *url = [_cacheDir URLByAppendingPathComponent:@"soundcloud-profile.txt"];
    NSString *profile = [self soundCloudProfileURL];
    dispatch_async(_diskQueue, ^{ [profile writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:nil]; });
}

- (void)loadSoundCloudMap {
    _scMap = [NSMutableDictionary dictionary];
    NSData *data = [NSData dataWithContentsOfURL:[self soundCloudMapURL]];
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSDictionary *entries = [json isKindOfClass:[NSDictionary class]] ? json[@"entries"] : nil;
    if ([entries isKindOfClass:[NSDictionary class]])
        [entries enumerateKeysAndObjectsUsingBlock:^(id k, id v, BOOL *stop) {
            if ([k isKindOfClass:[NSString class]] && [v isKindOfClass:[NSDictionary class]] && [v[@"status"] isKindOfClass:[NSString class]])
                self->_scMap[k] = v;
        }];
}

- (void)saveSoundCloudMap {
    NSDictionary *snapshot = [_scMap copy];
    NSURL *url = [self soundCloudMapURL];
    dispatch_async(_diskQueue, ^{
        NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"version": @1, @"entries": snapshot} options:0 error:nil];
        [data writeToURL:url atomically:YES];
    });
}

// The followings are fetched at most once per 7 days (the client enforces that); a refresh re-opens the
// artists whose earlier miss may now be a followed account (see the negative check below).
- (void)ensureSoundCloudFollows {
    NSString *profile = [self soundCloudProfileURL];
    if (![profile isEqualToString:_followsProfile ?: @""]) {
        _followsProfile = profile;
        _followsChecked = NO;
        _follows = profile.length ? [[SVSoundCloudClient shared] cachedFollowingsForProfileURL:profile] : std::vector<scmatch::Profile>();
    }
    if (_followsChecked || profile.length == 0) return;
    _followsChecked = YES;
    [[SVSoundCloudClient shared] followingsForProfileURL:profile completion:^(std::vector<scmatch::Profile> users, BOOL refreshed, SVSoundCloudStatus st) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st != SVSoundCloudStatusOK || ![profile isEqualToString:self->_followsProfile ?: @""]) return;
            self->_follows = users;
            if (refreshed) {
                [self clearTransient];
                [[NSNotificationCenter defaultCenter] postNotificationName:SVArtistImagesDidChangeNotification object:nil];
            }
        });
    }];
}

// Independent of Deezer/Spotify. Skipped when the artist is resolved for good (soundcloud-map.json), a fresh
// sc: miss exists (unless a followed account now matches the name: a local check, no request), SoundCloud is
// blocked, or a lookup is already running. The UI is never held up.
- (void)maybeResolveSoundCloudForName:(NSString *)name key:(NSString *)key {
    SVSoundCloudClient *client = [SVSoundCloudClient shared];
    NSDictionary *entry = _scMap[key];
    if (entry) {  // resolved for good: never searched again; refreshed through its id when stale
        if ([entry[@"status"] isEqualToString:@"Probable"]) {  // may be followed by now (or the list came later)
            [self ensureSoundCloudFollows];
            if (scmatch::isFollowed([entry[@"id"] longLongValue], _follows)) {
                NSMutableDictionary *followed = [entry mutableCopy];
                followed[@"status"] = @"Followed";
                _scMap[key] = entry = followed;
                [self saveSoundCloudMap];
                [self reloadBestForName:name key:key];
            }
        }
        [self maybeRefreshSoundCloudForName:name key:key];
        [self maybeFetchOEmbedForName:name key:key spotifyId:entry[@"spotifyId"]];
        return;
    }
    if (client.isBlocked || [_scInFlight containsObject:key]) return;
    [_scInFlight addObject:key];
    [self ensureSoundCloudFollows];
    NSString *scKey = [kSoundCloudNegPrefix stringByAppendingString:key];
    [self isNegativeKey:scKey completion:^(BOOL negative) {
        if (negative && scmatch::pickFollowed(name.UTF8String ?: "", self->_follows) < 0) { [self->_scInFlight removeObject:key]; return; }
        SVArtistPhotoResolver *resolver = [SVArtistPhotoResolver shared];
        resolver.soundCloudProfileURL = [self soundCloudProfileURL];
        [resolver resolveSoundCloud:EvidenceFor(name) completion:^(SVPhotoOutcome *o) {
            [self->_scInFlight removeObject:key];
            [self handleSoundCloudOutcome:o name:name key:key negativeKey:scKey];
        }];
    }];
}

- (void)handleSoundCloudOutcome:(SVPhotoOutcome *)o name:(NSString *)name key:(NSString *)key negativeKey:(NSString *)scKey {
    NSString *result;
    if (o.kind == SVPhotoReal && o.image && o.scStatus.length) {
        result = [NSString stringWithFormat:@"%@ real", o.scStatus];
        NSDictionary *entry = @{@"id": @(o.scId), @"slug": o.scSlug ?: @"", @"status": o.scStatus, @"followers": @(o.scFollowers),
                                @"spotifyId": o.spotifyId ?: @"", @"checked": @((long long)[NSDate date].timeIntervalSince1970)};
        // `banner` is recorded when the profile has none ("") or the banner was saved; a failed banner download
        // leaves the key out so the entry is refreshed through its id later.
        NSMutableDictionary *mutableEntry = [entry mutableCopy];
        if (o.scBannerURL.length == 0) mutableEntry[@"banner"] = @"";
        else if (o.bannerData) mutableEntry[@"banner"] = o.scBannerURL;
        entry = mutableEntry;
        NSURL *dest = [self soundCloudPhotoURLForKey:key];
        NSURL *bannerDest = [self bannerURLForKey:key];
        NSData *data = o.data;
        NSData *banner = o.bannerData;
        dispatch_async(_diskQueue, ^{
            [data writeToURL:dest atomically:YES];
            if (banner) [banner writeToURL:bannerDest atomically:YES];
            dispatch_async(dispatch_get_main_queue(), ^{  // the files exist before the map says they do
                self->_scMap[key] = entry;
                [self saveSoundCloudMap];
                [self reloadBestForName:name key:key];
                if (banner) [self bannerDidChangeForKey:key];
                else [[NSNotificationCenter defaultCenter] postNotificationName:SVArtistImagesDidChangeNotification object:nil];  // the profile link
                [self maybeFetchOEmbedForName:name key:key spotifyId:entry[@"spotifyId"]];
            });
        });
    } else if (o.verifiedMiss) {
        result = [NSString stringWithFormat:@"%@ miss", o.scStatus ?: @"?"];
        [self recordNegativeKey:scKey];  // retried after 30 days (or at once when a followed account matches)
        if (o.spotifyId.length) [self maybeFetchOEmbedForName:name key:key spotifyId:o.spotifyId];
    } else {
        result = o.status == SVSpotifyStatusUnavailable ? @"skipped"
               : o.status == SVSpotifyStatusBlocked ? @"blocked (429)"
               : @"failed (network)";  // nothing recorded: retried next session
    }
    if (o.scStatus.length)
        result = [result stringByAppendingFormat:@" slug=%@ followers=%ld titles=%lu co-artists=%lu", o.scSlug ?: @"-", o.scFollowers,
                  (unsigned long)o.scTitleHits, (unsigned long)o.scCoArtistHits];
    [self logOutcome:o artist:name service:@"soundcloud" result:result];
}

#pragma mark - SoundCloud id refresh and banners

// Main thread. A banner file landed or went away: drop the memory copy and tell observers.
- (void)bannerDidChangeForKey:(NSString *)key {
    [_bannerCache removeObjectForKey:key];
    [_bannerAbsent removeObject:key];
    [[NSNotificationCenter defaultCenter] postNotificationName:SVArtistImagesDidChangeNotification object:nil];
}

- (NSString *)soundCloudPageURLForArtistName:(NSString *)name {
    NSAssert([NSThread isMainThread], @"main thread only");
    std::string stdName = name.UTF8String ? name.UTF8String : "";
    NSString *key = [NSString stringWithUTF8String:artistnames::artistKey(stdName).c_str()] ?: @"";
    NSDictionary *entry = key.length ? _scMap[key] : nil;
    NSString *status = entry[@"status"], *slug = entry[@"slug"];
    if (![status isKindOfClass:[NSString class]] || ![slug isKindOfClass:[NSString class]]) return nil;
    if (!IsStrongStatusName(status) && ![status isEqualToString:@"Probable"]) return nil;
    std::string url = brandlink::soundCloudProfileUrl(slug.UTF8String ?: "");
    return url.empty() ? nil : [NSString stringWithUTF8String:url.c_str()];
}

- (NSImage *)cachedBannerForArtistName:(NSString *)name {
    NSAssert([NSThread isMainThread], @"main thread only");
    std::string stdName = name.UTF8String ? name.UTF8String : "";
    NSString *key = [NSString stringWithUTF8String:artistnames::artistKey(stdName).c_str()] ?: @"";
    if (key.length == 0) return nil;
    NSImage *img = [_bannerCache objectForKey:key];
    if (img) return img;
    if ([_bannerAbsent containsObject:key]) return nil;
    NSURL *url = [self bannerURLForKey:key];
    if ([[NSFileManager defaultManager] fileExistsAtPath:url.path])
        img = [[NSImage alloc] initWithContentsOfURL:url];
    if (img && img.size.width > 0 && img.size.height > 0) {
        [_bannerCache setObject:img forKey:key cost:CostOf(img)];
        return img;
    }
    [_bannerAbsent addObject:key];
    return nil;
}

// A mapped artist is re-fetched through its id (never searched again) when the entry has no `banner` key yet,
// the photo is missing or older than 30 days. Queued and run one at a time with a pause, so a library full of
// old entries is refreshed gradually (only artists that are actually requested are queued).
- (void)maybeRefreshSoundCloudForName:(NSString *)name key:(NSString *)key {
    NSDictionary *entry = _scMap[key];
    if (!entry || [_scInFlight containsObject:key] || [SVSoundCloudClient shared].isBlocked) return;
    if ([entry[@"id"] longLongValue] <= 0) return;
    NSURL *photo = [self soundCloudPhotoURLForKey:key];
    NSDate *mtime = nil;
    BOOL exists = [photo getResourceValue:&mtime forKey:NSURLContentModificationDateKey error:nil] && mtime;
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    NSNumber *checked = [entry[@"checked"] isKindOfClass:[NSNumber class]] ? entry[@"checked"] : @0;
    if (!scmatch::needsIdRefresh(entry[@"banner"] != nil, exists, exists ? -[mtime timeIntervalSinceNow] : 0,
                                 now - checked.doubleValue)) return;
    [_scInFlight addObject:key];
    [_scRefreshQueue addObject:@[name, key]];
    [self pumpSoundCloudRefresh];
}

- (void)pumpSoundCloudRefresh {
    if (_scRefreshRunning || _scRefreshQueue.count == 0) return;
    NSArray<NSString *> *item = _scRefreshQueue.firstObject;
    [_scRefreshQueue removeObjectAtIndex:0];
    NSString *name = item[0], *key = item[1];
    NSDictionary *entry = _scMap[key];
    if (!entry || [SVSoundCloudClient shared].isBlocked) {  // dropped; asked for again on the next request
        [_scInFlight removeObject:key];
        if ([SVSoundCloudClient shared].isBlocked) {
            for (NSArray<NSString *> *q in _scRefreshQueue) [_scInFlight removeObject:q[1]];
            [_scRefreshQueue removeAllObjects];
        }
        [self pumpSoundCloudRefresh];
        return;
    }
    _scRefreshRunning = YES;
    [[SVArtistPhotoResolver shared] refreshSoundCloudId:[entry[@"id"] longLongValue] completion:^(SVPhotoOutcome *o) {
        [self handleSoundCloudRefresh:o name:name key:key];
        [self->_scInFlight removeObject:key];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            self->_scRefreshRunning = NO;
            [self pumpSoundCloudRefresh];
        });
    }];
}

- (void)handleSoundCloudRefresh:(SVPhotoOutcome *)o name:(NSString *)name key:(NSString *)key {
    NSDictionary *old = _scMap[key];
    NSString *result;
    if (o.scNotFound) {
        result = @"deleted account (404): map entry removed";
        if (old) {
            [_scMap removeObjectForKey:key];
            [self saveSoundCloudMap];
        }
        [self recordNegativeKey:[kSoundCloudNegPrefix stringByAppendingString:key]];  // normal resolution after 30 days
        NSURL *photo = [self soundCloudPhotoURLForKey:key], *banner = [self bannerURLForKey:key];
        dispatch_async(_diskQueue, ^{
            [[NSFileManager defaultManager] removeItemAtURL:photo error:nil];
            [[NSFileManager defaultManager] removeItemAtURL:banner error:nil];
            dispatch_async(dispatch_get_main_queue(), ^{ [self bannerDidChangeForKey:key]; });
        });
    } else if (o.status == SVSpotifyStatusOK && old) {
        result = [NSString stringWithFormat:@"refreshed photo=%@ banner=%@", o.kind == SVPhotoReal ? @"yes" : @"kept",
                  o.scBannerURL.length ? (o.bannerData ? @"yes" : @"download failed") : @"none"];
        NSMutableDictionary *entry = [old mutableCopy];
        entry[@"checked"] = @((long long)[NSDate date].timeIntervalSince1970);
        if (o.scFollowers > 0) entry[@"followers"] = @(o.scFollowers);
        if (o.scSlug.length) entry[@"slug"] = o.scSlug;
        const BOOL bannerFailed = o.scBannerURL.length && !o.bannerData;
        if (!bannerFailed) entry[@"banner"] = o.scBannerURL ?: @"";
        NSURL *photo = [self soundCloudPhotoURLForKey:key], *bannerFile = [self bannerURLForKey:key];
        NSData *data = o.kind == SVPhotoReal ? o.data : nil, *banner = o.bannerData;
        const BOOL removeBanner = !bannerFailed && o.scBannerURL.length == 0;
        dispatch_async(_diskQueue, ^{
            if (data) [data writeToURL:photo atomically:YES];
            if (banner) [banner writeToURL:bannerFile atomically:YES];
            else if (removeBanner) [[NSFileManager defaultManager] removeItemAtURL:bannerFile error:nil];
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_scMap[key] = entry;
                [self saveSoundCloudMap];
                if (data) [self reloadBestForName:name key:key];
                if (banner || removeBanner) [self bannerDidChangeForKey:key];
                else if (![old[@"slug"] isEqual:entry[@"slug"]])
                    [[NSNotificationCenter defaultCenter] postNotificationName:SVArtistImagesDidChangeNotification object:nil];
            });
        });
    } else {
        result = o.status == SVSpotifyStatusUnavailable ? @"skipped (blocked)"
               : o.status == SVSpotifyStatusBlocked ? @"blocked (429)" : @"failed (network): nothing changed";
    }
    [self logOutcome:o artist:name service:@"soundcloud-refresh" result:result];
}

// A confirmed SoundCloud bio names the Spotify artist: its public oEmbed thumbnail becomes the .sp.jpg photo.
// No auth, not counted in the Spotify Web API budget.
- (void)maybeFetchOEmbedForName:(NSString *)name key:(NSString *)key spotifyId:(NSString *)spotifyId {
    if (![spotifyId isKindOfClass:[NSString class]] || spotifyId.length != 22) return;
    if ([_oembedInFlight containsObject:key]) return;
    NSURL *dest = [self spotifyPhotoURLForKey:key];
    if ([[NSFileManager defaultManager] fileExistsAtPath:dest.path]) return;
    [_oembedInFlight addObject:key];
    [[SVArtistPhotoResolver shared] resolveSpotifyOEmbed:spotifyId completion:^(SVPhotoOutcome *o) {
        [self->_oembedInFlight removeObject:key];
        NSString *result = o.kind == SVPhotoReal ? @"real" : o.verifiedMiss ? @"miss" : @"failed";
        if (o.kind == SVPhotoReal && o.data) {
            NSData *data = o.data;
            dispatch_async(self->_diskQueue, ^{
                [data writeToURL:dest atomically:YES];
                dispatch_async(dispatch_get_main_queue(), ^{ [self reloadBestForName:name key:key]; });
            });
        }
        [self logOutcome:o artist:name service:@"spotify-oembed" result:result];
    }];
}

- (void)soundCloudSettingsDidChange {
    NSAssert([NSThread isMainThread], @"main thread only");
    [self mirrorSoundCloudProfile];
    _follows.clear();
    _followsProfile = nil;
    _followsChecked = NO;
    dispatch_async(_diskQueue, ^{
        NSMutableDictionary *store = [self negativeStoreLocked];
        for (NSString *k in [store allKeys])
            if ([k hasPrefix:kSoundCloudNegPrefix]) [store removeObjectForKey:k];
        NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"v": @(kNegativeRuleVersion), @"e": store} options:0 error:nil];
        [data writeToURL:[self negativeURL] atomically:YES];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_scInFlight removeAllObjects];
            [self clearTransient];
            [[NSNotificationCenter defaultCenter] postNotificationName:SVArtistImagesDidChangeNotification object:nil];
        });
    });
}

#pragma mark - Spotify

- (BOOL)isUrgentKey:(NSString *)key {
    return [key isEqualToString:_headerKey];  // only the artist page header jumps the Spotify queue
}

// The Web API search is an opt-in (rate-limited) setting, off by default. Independent of Deezer/SoundCloud:
// runs unless a Spotify or strong SoundCloud photo is cached (the callers only get here without one),
// a fresh sp: miss exists, Spotify is unavailable, or a lookup for this artist is already running.
// The UI is never held up: whatever is cached/fallback is shown, then replaced when the photo lands.
- (void)maybeResolveSpotifyForName:(NSString *)name key:(NSString *)key {
    if (!shell_config::getBool(shell_config::kSpotifyWebSearch, false)) return;
    SVSpotifyClient *sp = [SVSpotifyClient shared];
    if (!sp.isAvailable) return;
    if (IsStrongStatusName(_scMap[key][@"status"])) return;
    if ([_spotifyInFlight containsObject:key]) return;
    [_spotifyInFlight addObject:key];
    const NSUInteger gen = sp.generation;
    NSString *spKey = [kSpotifyNegPrefix stringByAppendingString:key];
    [self isNegativeKey:spKey completion:^(BOOL negative) {
        if (negative) { [self->_spotifyInFlight removeObject:key]; return; }
        [[SVArtistPhotoResolver shared] resolveSpotify:EvidenceFor(name) urgent:[self isUrgentKey:key]
                                            completion:^(SVPhotoOutcome *o) {
            [self->_spotifyInFlight removeObject:key];
            NSString *result;
            if (o.kind == SVPhotoReal && o.image) {
                result = @"real";
                NSURL *dest = [self spotifyPhotoURLForKey:key];
                NSData *data = o.data;
                dispatch_async(self->_diskQueue, ^{
                    [data writeToURL:dest atomically:YES];
                    dispatch_async(dispatch_get_main_queue(), ^{ [self reloadBestForName:name key:key]; });
                });
            } else if (o.verifiedMiss) {
                result = @"miss";
                if (gen == [SVSpotifyClient shared].generation) [self recordNegativeKey:spKey];
            } else {
                result = o.status == SVSpotifyStatusUnavailable ? @"skipped"
                       : [NSString stringWithFormat:@"failed (status %ld)", (long)o.status];  // retried next session
            }
            [self logOutcome:o artist:name service:@"spotify" result:result];
        }];
    }];
}

// A better photo arrived after the fallback was shown: swap it in and tell observers.
- (void)upgradeKey:(NSString *)key toImage:(NSImage *)img {
    [_upgraded addObject:key];
    [_sourceCache setObject:img forKey:key cost:CostOf(img)];
    [_transient removeObjectForKey:key];
    [_transientCovers removeObjectForKey:key];
    [_roundCache removeAllObjects];       // round renders are rebuilt from the source cache
    [_transientRounds removeAllObjects];
    [[NSNotificationCenter defaultCenter] postNotificationName:SVArtistImagesDidChangeNotification object:nil];
}

#pragma mark - Decision log and library export

static const unsigned long long kLogMaxBytes = 1024 * 1024;
static const unsigned long long kLogKeepBytes = 512 * 1024;

- (void)logOutcome:(SVPhotoOutcome *)o artist:(NSString *)name service:(NSString *)service result:(NSString *)result {
    NSISO8601DateFormatter *f = [[NSISO8601DateFormatter alloc] init];
    NSMutableString *text = [NSMutableString stringWithFormat:@"%@ %@ [%@] -> %@\n",
                             [f stringFromDate:[NSDate date]], name, service, result];
    for (NSString *line in o.trace) [text appendFormat:@"    %@\n", line];
    [self appendLogText:text];
}

// Safe from any thread.
- (void)appendLogText:(NSString *)text {
    NSURL *url = [_cacheDir URLByAppendingPathComponent:@"photo-log.txt"];
    dispatch_async(_diskQueue, ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:url.path]) [fm createFileAtPath:url.path contents:nil attributes:nil];
        NSFileHandle *h = [NSFileHandle fileHandleForUpdatingURL:url error:nil];
        if (!h) return;
        @try {
            unsigned long long end = 0;
            [h seekToEndReturningOffset:&end error:nil];
            [h writeData:[text dataUsingEncoding:NSUTF8StringEncoding] error:nil];
            end += [text lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
            if (end > kLogMaxBytes) {  // keep the last ~512 KB, starting at a line boundary
                [h seekToOffset:end - kLogKeepBytes error:nil];
                NSData *tail = [h readDataToEndOfFileAndReturnError:nil];
                const char *b = (const char *)tail.bytes;
                NSUInteger skip = 0;
                while (skip < tail.length && b[skip] != '\n') skip++;
                if (skip < tail.length) skip++;
                NSData *kept = [tail subdataWithRange:NSMakeRange(skip, tail.length - skip)];
                [h truncateAtOffset:0 error:nil];
                [h seekToOffset:0 error:nil];
                [h writeData:kept error:nil];
            }
        } @catch (...) {}
        [h closeAndReturnError:nil];
    });
}

// Gathers on the main thread (the library is main-thread only), serializes and writes on the disk queue.
// Coalesced: a burst of library changes writes once.
- (void)scheduleLibraryExport {
    if (_exportPending) return;
    _exportPending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self->_exportPending = NO;
        NSMutableArray<NSDictionary *> *artists = [NSMutableArray array];
        for (NSString *name in [SVArtistLibrary shared].artistNames) [artists addObject:[EvidenceFor(name) dictionary]];
        NSURL *url = [self->_cacheDir URLByAppendingPathComponent:@"library-evidence.json"];
        dispatch_async(self->_diskQueue, ^{
            NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"version": @1, @"artists": artists} options:0 error:nil];
            [data writeToURL:url atomically:YES];
        });
    });
}

- (void)spotifyCredentialsDidChange {
    NSAssert([NSThread isMainThread], @"main thread only");
    dispatch_async(_diskQueue, ^{
        NSMutableDictionary *store = [self negativeStoreLocked];
        for (NSString *k in [store allKeys])
            if ([k hasPrefix:kSpotifyNegPrefix]) [store removeObjectForKey:k];
        NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"v": @(kNegativeRuleVersion), @"e": store} options:0 error:nil];
        [data writeToURL:[self negativeURL] atomically:YES];
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSURL *u in [fm contentsOfDirectoryAtURL:self->_cacheDir includingPropertiesForKeys:nil options:0 error:nil])
            if ([u.pathExtension isEqualToString:@"cl"] || [u.lastPathComponent hasSuffix:@".sp.jpg"]) [fm removeItemAtURL:u error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_sourceCache removeAllObjects];
            [self->_roundCache removeAllObjects];
            [self->_spotifyInFlight removeAllObjects];
            [self->_upgraded removeAllObjects];
            [self clearTransient];
            [[NSNotificationCenter defaultCenter] postNotificationName:SVArtistImagesDidChangeNotification object:nil];
        });
    });
}

// Step 5: newest album cover, else placeholder.
- (void)fallbackForName:(NSString *)name key:(NSString *)key cacheResult:(BOOL)cache {
    // Probe several tracks (newest album first, one per album): the newest release often has no art, or an
    // empty album tag leaves no "newest album" at all.
    metadb_handle_list handles = [[SVArtistLibrary shared] coverProbeHandlesForArtist:name];
    if (handles.get_count() == 0) {   // known only from the wishlist: the covers of its albums
        for (NSDictionary *a in SVWishlistAlbumsByArtist(name)) {
            NSArray *tracks = [a[@"tracks"] isKindOfClass:[NSArray class]] ? a[@"tracks"] : @[];
            NSDictionary *first = [tracks.firstObject isKindOfClass:[NSDictionary class]] ? tracks.firstObject : nil;
            NSString *path = [first[@"path"] isKindOfClass:[NSString class]] ? first[@"path"] : nil;
            if (path.length == 0) continue;
            try { handles.add_item(metadb::get()->handle_create(path.UTF8String, 0)); } catch (...) {}
            if (handles.get_count() == 3) break;
        }
    }
    // No handles = snapshot not built yet / artist not indexed: only the 60 s path, never session-long.
    if (handles.get_count() == 0) { [self finishKey:key name:name source:nil cache:NO]; return; }
    [_workQueue addOperationWithBlock:^{
        NSImage *cover = nil;
        for (size_t i = 0; i < handles.get_count() && !cover; i++) {
            try {
                abort_callback_dummy abort;
                auto manager = album_art_manager_v2::get();
                metadb_handle_list items;
                items.add_item(handles[i]);
                pfc::list_t<GUID> ids;
                ids.add_item(album_art_ids::cover_front);
                auto extractor = manager->open(items, ids, abort);
                album_art_data_ptr art;
                if (extractor->query(album_art_ids::cover_front, art, abort) && art.is_valid() && art->size() > 0)
                    cover = SVDecodeImage([NSData dataWithBytes:art->data() length:art->size()]);
            } catch (...) {}
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self finishKey:key name:name source:cover cache:cache];
        });
    }];
}

@end
