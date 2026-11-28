//
//  SVArtistImageProvider.mm
//  foo_jl_shellvanced_mac
//
//  Cache + orchestration. The photo decisions live in SVArtistPhotoResolver (SDK-free, also run by
//  Tools/photo-check). Sources, best first:
//    1. Spotify photo (<h>.sp.jpg), when credentials are configured
//    2. Deezer real photo (<h>.jpg)
//    3. Deezer cover-like picture (<h>.cl, 30 days)
//    4. newest album's cover, else initials
//  The best cached source is shown at once; Spotify is looked up independently and swapped in when it lands.
//  Every decision trace is appended to photo-log.txt; the library evidence is exported to
//  library-evidence.json for the photo-check tool.
//

#import "SVArtistImageProvider.h"
#import "SVArtistLibrary.h"
#import "SVArtistPhotoResolver.h"
#import "SVSpotifyClient.h"
#include "../../../../shared/ArtistNames.h"

#import <CommonCrypto/CommonDigest.h>

NSNotificationName const SVArtistImagesDidChangeNotification = @"SVArtistImagesDidChangeNotification";

static const NSTimeInterval kNegativeTTL = 30.0 * 24 * 60 * 60;
// Bump when the matching rules change so stored negatives (Deezer and sp:) are re-checked once.
// v4: title cleanup + co-artist evidence. v5: Spotify album lookups fixed (limit 10) + compilation track evidence.
// v6: Spotify is a preferred, independent source (own .sp.jpg), so earlier sp: misses are re-checked.
static const int kNegativeRuleVersion = 6;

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
    NSString *_headerKey;                           // main thread: artist page header's key (Spotify priority)
    NSMutableSet<NSString *> *_upgraded;            // main thread: keys whose Spotify photo has landed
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
        [self migrateCacheIfNeeded];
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
    if ([_upgraded containsObject:key]) {  // a later fallback must not overwrite the landed Spotify photo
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

typedef NS_ENUM(NSInteger, SVCachedSource) { SVCachedNone, SVCachedSpotify, SVCachedDeezer, SVCachedCoverLike };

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
    return e;
}

// Step 1: best cached source: Spotify photo, Deezer photo, then a kept cover-like Deezer picture (< 30 days old).
- (void)loadForName:(NSString *)name key:(NSString *)key {
    NSURL *sp = [self spotifyPhotoURLForKey:key];
    NSURL *photo = [self photoURLForKey:key];
    NSURL *coverLike = [self coverLikeURLForKey:key];
    [_workQueue addOperationWithBlock:^{
        SVCachedSource source = SVCachedNone;
        NSImage *img = LoadDownscaled(sp);
        if (img) source = SVCachedSpotify;
        if (!img) { img = LoadDownscaled(photo); if (img) source = SVCachedDeezer; }
        if (!img) {
            NSDate *mtime = nil;
            [coverLike getResourceValue:&mtime forKey:NSURLContentModificationDateKey error:nil];
            if (mtime && -[mtime timeIntervalSinceNow] < kNegativeTTL) {
                img = LoadDownscaled(coverLike);
                if (img) source = SVCachedCoverLike;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (img) {
                [self finishKey:key name:name source:img cache:YES];
                if (source != SVCachedSpotify) [self maybeResolveSpotifyForName:name key:key];
            } else {
                [self checkNegativeForName:name key:key];
            }
        });
    }];
}

// Step 2: nothing cached. A fresh Deezer miss skips the Deezer lookup (Spotify still gets its own turn).
- (void)checkNegativeForName:(NSString *)name key:(NSString *)key {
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

#pragma mark - Spotify

- (BOOL)isUrgentKey:(NSString *)key {
    return [key isEqualToString:_headerKey];  // only the artist page header jumps the Spotify queue
}

// Independent of Deezer: runs unless a Spotify photo is cached (the caller only gets here without one),
// a fresh sp: miss exists, Spotify is unavailable, or a lookup for this artist is already running.
// The UI is never held up: whatever is cached/fallback is shown, then replaced when the photo lands.
- (void)maybeResolveSpotifyForName:(NSString *)name key:(NSString *)key {
    SVSpotifyClient *sp = [SVSpotifyClient shared];
    if (!sp.isAvailable) return;
    if ([_upgraded containsObject:key]) return;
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
                dispatch_async(self->_diskQueue, ^{ [data writeToURL:dest atomically:YES]; });
                [self upgradeKey:key toImage:o.image];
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

// A verified Spotify photo arrived after the fallback was shown: swap it in and tell observers.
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
            end += text.length;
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
