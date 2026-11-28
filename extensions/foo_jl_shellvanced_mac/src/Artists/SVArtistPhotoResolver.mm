//
//  SVArtistPhotoResolver.mm
//  foo_jl_shellvanced_mac
//
//  Decision rule (never show a stranger's photo):
//    Deezer:  exactly one exact-name artist with a real picture -> use it; several exact-name artists ->
//             only one whose album titles overlap the user's titles; a picture that equals one of the
//             artist's album covers (dHash) is "cover-like" (a weaker fallback).
//    Spotify: exact-name candidates (<= 4, any image), mandatory title/co-artist/compilation evidence.
//  No SDK dependency: runs inside the plug-in and inside Tools/photo-check.
//

#import "SVArtistPhotoResolver.h"
#import "SVDeezerClient.h"
#import "SVSpotifyClient.h"
#import "SVSoundCloudClient.h"
#include "ImageHashCore.h"
#include "SoundCloudMatchCore.h"
#include "SpotifyMatchCore.h"
#include "DeezerMatchCore.h"
#include "../../../../shared/ArtistNames.h"

#import <CommonCrypto/CommonDigest.h>
#include <algorithm>

#pragma mark - Evidence / outcome

@implementation SVArtistEvidence

static NSArray<NSString *> *Strings(id v) {
    if (![v isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (id s in (NSArray *)v) if ([s isKindOfClass:[NSString class]]) [out addObject:s];
    return out;
}

+ (instancetype)evidenceFromDictionary:(NSDictionary *)d {
    if (![d isKindOfClass:[NSDictionary class]] || ![d[@"name"] isKindOfClass:[NSString class]]) return nil;
    SVArtistEvidence *e = [[SVArtistEvidence alloc] init];
    e.name = d[@"name"];
    e.albumTitles = Strings(d[@"albumTitles"]);
    e.userTitles = Strings(d[@"userTitles"]);
    e.coArtistKeys = Strings(d[@"coArtistKeys"]);
    e.collabStrings = Strings(d[@"collabStrings"]);
    return e;
}

- (NSDictionary *)dictionary {
    return @{@"name": _name ?: @"", @"albumTitles": _albumTitles ?: @[], @"userTitles": _userTitles ?: @[],
             @"coArtistKeys": _coArtistKeys ?: @[], @"collabStrings": _collabStrings ?: @[]};
}

@end

@implementation SVPhotoOutcome
- (instancetype)init {
    if ((self = [super init])) { _trace = [NSMutableArray array]; _source = @""; }
    return self;
}
@end

#pragma mark - Images

static const CGFloat kMaxSourcePixels = 512.0;

NSImage *SVDownscaledImage(NSImage *img) {
    NSImageRep *best = nil;
    for (NSImageRep *r in img.representations)
        if (!best || r.pixelsWide > best.pixelsWide) best = r;
    CGFloat w = best ? best.pixelsWide : img.size.width, h = best ? best.pixelsHigh : img.size.height;
    CGFloat longSide = MAX(w, h);
    if (longSide <= kMaxSourcePixels || longSide <= 0) return img;
    CGFloat f = kMaxSourcePixels / longSide;
    NSInteger pw = MAX(1, (NSInteger)round(w * f)), ph = MAX(1, (NSInteger)round(h * f));
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:pw pixelsHigh:ph bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
        colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep.size = NSMakeSize(pw, ph);
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:ctx];
    ctx.imageInterpolation = NSImageInterpolationHigh;
    [img drawInRect:NSMakeRect(0, 0, pw, ph) fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];
    NSImage *out = [[NSImage alloc] initWithSize:rep.size];
    [out addRepresentation:rep];
    return out;
}

NSData *SVBannerJPEGData(NSData *data) {
    if (data.length == 0) return nil;
    NSBitmapImageRep *src = [NSBitmapImageRep imageRepWithData:data];
    if (!src || src.pixelsWide <= 0 || src.pixelsHigh <= 0) return nil;
    static const CGFloat kMaxBannerPixels = 2000.0;
    const CGFloat w = src.pixelsWide, h = src.pixelsHigh;
    const CGFloat f = MAX(w, h) > kMaxBannerPixels ? kMaxBannerPixels / MAX(w, h) : 1.0;
    const NSInteger pw = MAX(1, (NSInteger)round(w * f)), ph = MAX(1, (NSInteger)round(h * f));
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:pw pixelsHigh:ph bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
        colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:ctx];
    ctx.imageInterpolation = NSImageInterpolationHigh;
    [[NSColor blackColor] setFill];
    NSRectFill(NSMakeRect(0, 0, pw, ph));
    [src drawInRect:NSMakeRect(0, 0, pw, ph) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
           fraction:1.0 respectFlipped:NO hints:nil];
    [NSGraphicsContext restoreGraphicsState];
    return [rep representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor: @0.85}];
}

NSImage *SVDecodeImage(NSData *data) {
    if (data.length == 0) return nil;
    NSImage *img = [[NSImage alloc] initWithData:data];
    return (img && img.size.width > 0 && img.size.height > 0) ? SVDownscaledImage(img) : nil;
}

// Classifies a decoded image on a 24x24 downscale; also rejects the known placeholder bytes.
static BOOL IsPlaceholderPhoto(NSData *data, NSImage *img) {
    unsigned char md[CC_SHA1_DIGEST_LENGTH];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CC_SHA1(data.bytes, (CC_LONG)data.length, md);
#pragma clang diagnostic pop
    NSString *hex = @"";
    for (int i = 0; i < CC_SHA1_DIGEST_LENGTH; i++) hex = [hex stringByAppendingFormat:@"%02x", md[i]];
    if ([hex isEqualToString:@"b92c0575e728b71f120618a25c1c52716007ed96"]) return YES;
    CGImageRef cg = [img CGImageForProposedRect:NULL context:nil hints:nil];
    if (!cg) return NO;
    const int N = 24;
    uint8_t buf[N * N * 4] = {0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, N, N, 8, N * 4, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return NO;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
    CGContextDrawImage(ctx, CGRectMake(0, 0, N, N), cg);
    CGContextRelease(ctx);
    return deezermatch::looksLikePlaceholderPhoto(buf, N, N);
}

// 9x8 grayscale-ready render for the dHash.
static BOOL DHashOfImage(NSImage *img, uint64_t *out) {
    CGImageRef cg = [img CGImageForProposedRect:NULL context:nil hints:nil];
    if (!cg) return NO;
    uint8_t buf[9 * 8 * 4] = {0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, 9, 8, 8, 9 * 4, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return NO;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(0, 0, 9, 8), cg);
    CGContextRelease(ctx);
    *out = imagehash::dHash9x8(buf);
    return YES;
}

#pragma mark - Title helpers

static std::vector<std::string> CollabsOf(SVArtistEvidence *ev) {
    std::vector<std::string> out;
    for (NSString *c in ev.collabStrings) out.push_back(c.UTF8String ?: "");
    return out;
}

// Cleaned + normalized (both sides of every comparison).
static std::vector<std::string> NormalizedTitles(NSArray<NSString *> *titles, const std::string &artist,
                                                 const std::vector<std::string> &collabs) {
    std::vector<std::string> out;
    for (NSString *t in titles) out.push_back(deezermatch::cleanNormalizedTitle(t.UTF8String ?: "", artist, collabs));
    return out;
}

static NSString *S(const std::string &s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; }

// "a", "b", ... (first `max`, then "+N more")
static NSString *Sample(const std::vector<std::string> &v, size_t max = 6) {
    NSMutableArray *parts = [NSMutableArray array];
    for (size_t i = 0; i < v.size() && i < max; i++) [parts addObject:[NSString stringWithFormat:@"\"%@\"", S(v[i])]];
    NSString *s = [parts componentsJoinedByString:@", "];
    return v.size() > max ? [s stringByAppendingFormat:@" +%zu more", v.size() - max] : s;
}

static std::vector<std::string> MatchedUserTitles(const std::vector<std::string> &user, const std::vector<std::string> &remote) {
    std::vector<std::string> out;
    for (const std::string &u : user) {
        if (u.empty() || std::find(out.begin(), out.end(), u) != out.end()) continue;
        for (const std::string &r : remote)
            if (deezermatch::titlesOverlap({u}, {r})) { out.push_back(u); break; }
    }
    return out;
}

static void Trace(SVPhotoOutcome *o, NSString *fmt, ...) NS_FORMAT_FUNCTION(2, 3);
static void Trace(SVPhotoOutcome *o, NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *line = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    [o.trace addObject:line];
}

#pragma mark - Spotify

@interface SVSpotifyRun : NSObject
- (instancetype)initWithEvidence:(SVArtistEvidence *)ev urgent:(BOOL)urgent completion:(void (^)(SVPhotoOutcome *))completion;
- (void)start;
@end

@implementation SVSpotifyRun {
    SVArtistEvidence *_ev;
    BOOL _urgent;
    void (^_completion)(SVPhotoOutcome *);
    SVPhotoOutcome *_out;
    std::string _artist;
    std::vector<std::string> _collabs, _userAlbums, _userAll, _userCo;
    std::vector<spmatch::Candidate> _cands;
    std::vector<spmatch::RemoteTitles> _remote;
    NSMutableArray<NSArray<NSDictionary<NSString *, NSString *> *> *> *_others;
    std::vector<int> _stage, _page;   // per candidate: 0 album/single, 1 appears_on/compilation, 2 done; page index
    std::vector<bool> _confirmed;
}

- (instancetype)initWithEvidence:(SVArtistEvidence *)ev urgent:(BOOL)urgent completion:(void (^)(SVPhotoOutcome *))completion {
    if ((self = [super init])) {
        _ev = ev;
        _urgent = urgent;
        _completion = [completion copy];
        _out = [[SVPhotoOutcome alloc] init];
        _out.status = SVSpotifyStatusOK;
        _out.source = @"spotify";
        _artist = ev.name.UTF8String ?: "";
        _collabs = CollabsOf(ev);
        _userAll = NormalizedTitles(ev.userTitles, _artist, _collabs);
        _userAlbums = NormalizedTitles(ev.albumTitles, _artist, _collabs);
        for (NSString *k in ev.coArtistKeys) _userCo.push_back(k.UTF8String ?: "");
        _others = [NSMutableArray array];
    }
    return self;
}

- (void)finish {
    void (^c)(SVPhotoOutcome *) = _completion;
    _completion = nil;
    SVPhotoOutcome *o = _out;
    dispatch_async(dispatch_get_main_queue(), ^{ c(o); });
}

// No photo and no verdict: transient/blocked/rejected. Nothing may be cached.
- (void)failWithStatus:(SVSpotifyStatus)st note:(NSString *)note {
    _out.status = st;
    _out.verifiedMiss = NO;
    Trace(_out, @"result: no photo, not cached (%@)", note);
    [self finish];
}

- (void)verifiedMiss:(NSString *)why {
    _out.status = SVSpotifyStatusOK;
    _out.verifiedMiss = YES;
    Trace(_out, @"result: verified miss (%@)", why);
    [self finish];
}

static NSString *StatusName(SVSpotifyStatus st) {
    switch (st) {
        case SVSpotifyStatusOK: return @"ok";
        case SVSpotifyStatusFailed: return @"failed (network/server/parse)";
        case SVSpotifyStatusBlocked: return @"blocked (rate limit)";
        case SVSpotifyStatusAuthFailed: return @"credentials rejected";
        case SVSpotifyStatusUnavailable: return @"unavailable";
        case SVSpotifyStatusBudget: return @"request budget exhausted";
    }
    return @"?";
}

- (void)start {
    SVSpotifyClient *sp = [SVSpotifyClient shared];
    if (!sp.isAvailable) {
        _out.status = SVSpotifyStatusUnavailable;
        Trace(_out, @"spotify skipped: %@", sp.isBlocked ? @"rate-limit block active"
                                                          : @"no credentials stored, or they were rejected, or too many failures this session");
        [self finish];
        return;
    }
    Trace(_out, @"user evidence: %lu albums, %lu titles, %lu co-artists, %lu collab strings",
          (unsigned long)_ev.albumTitles.count, (unsigned long)_ev.userTitles.count,
          (unsigned long)_ev.coArtistKeys.count, (unsigned long)_ev.collabStrings.count);
    Trace(_out, @"spotify search \"%@\" (urgent=%@)", _ev.name, _urgent ? @"yes" : @"no");
    [sp searchArtist:_ev.name urgent:_urgent completion:^(std::vector<spmatch::Candidate> cands, SVSpotifyStatus st) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st != SVSpotifyStatusOK) { [self failWithStatus:st note:[@"search: " stringByAppendingString:StatusName(st)]]; return; }
            Trace(self->_out, @"search returned %zu candidates", cands.size());
            for (const auto &c : cands)
                Trace(self->_out, @"  candidate \"%@\" id=%@ image=%@", S(c.name), S(c.id), c.imageUrl.empty() ? @"no" : @"yes");
            const std::vector<size_t> exact = spmatch::exactCandidates(self->_artist, cands);
            Trace(self->_out, @"exact-name candidates: %zu", exact.size());
            if (exact.empty()) { [self verifiedMiss:@"no exact-name candidate"]; return; }
            if (exact.size() > 4) { [self verifiedMiss:@"too many exact-name candidates (> 4), ambiguous"]; return; }
            std::vector<spmatch::Candidate> use;
            for (size_t i : spmatch::withImage(exact, cands)) use.push_back(cands[i]);
            if (use.size() < exact.size())
                Trace(self->_out, @"dropped %zu image-less candidates", exact.size() - use.size());
            if (use.empty()) { [self verifiedMiss:@"no exact-name candidate has an image"]; return; }
            self->_cands = use;
            [self confirmFrom:0];
        });
    }];
}

- (NSString *)imageUrlForChosen:(int)chosen {
    return (chosen >= 0 && (size_t)chosen < _cands.size() && !_cands[(size_t)chosen].imageUrl.empty())
        ? S(_cands[(size_t)chosen].imageUrl) : nil;
}

// Lazy album reading, per candidate: album/single pages (<= 3) first, each followed by a confirmation check;
// only an unconfirmed candidate goes on to the appears_on/compilation pages (<= 2), again checked after each.
// A confirmed candidate stops reading (confirmation only ever grows with more titles). With several candidates
// every one is finished before choosing, so the ambiguity rule is unchanged.
static const int kPrimaryPages = 3, kOtherPages = 2;

- (void)confirmFrom:(size_t)i {
    if (_remote.size() < _cands.size()) {  // first visit of every candidate
        _remote.resize(_cands.size());
        _others = [NSMutableArray array];
        for (size_t k = 0; k < _cands.size(); k++) [_others addObject:@[]];
        _stage.assign(_cands.size(), 0);
        _page.assign(_cands.size(), 0);
        _confirmed.assign(_cands.size(), false);
    }
    if (i >= _cands.size()) {
        size_t confirmedCount = 0;
        for (bool c : _confirmed) if (c) confirmedCount++;
        if (confirmedCount == 0) {  // titles alone prove nothing: try the compilations the user shares with a candidate
            Trace(_out, @"no candidate confirmed by titles/co-artists; trying compilation evidence");
            [self compilationCheck];
            return;
        }
        const int chosen = spmatch::chooseConfirmed(_userAlbums, _userAll, _remote, _userCo);
        if (chosen < 0) { [self verifiedMiss:[NSString stringWithFormat:@"%zu candidates confirmed, ambiguous", confirmedCount]]; return; }
        Trace(_out, @"confirmed: candidate \"%@\" id=%@", S(_cands[(size_t)chosen].name), S(_cands[(size_t)chosen].id));
        [self downloadURL:[self imageUrlForChosen:chosen]];
        return;
    }
    if (_confirmed[i] || _stage[i] >= 2) { [self confirmFrom:i + 1]; return; }
    NSString *cid = S(_cands[i].id);
    const BOOL primaryStage = _stage[i] == 0;
    NSString *groups = primaryStage ? @"album,single" : @"appears_on,compilation";
    const int page = _page[i];
    Trace(_out, @"fetching %@ page %d of \"%@\" id=%@", groups, page + 1, S(_cands[i].name), cid);
    [[SVSpotifyClient shared] albumsPageForArtistId:cid groups:groups page:page urgent:_urgent
        completion:^(NSArray<NSDictionary *> *items, BOOL hasNext, SVSpotifyStatus st) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st != SVSpotifyStatusOK || !items) {
                SVSpotifyStatus s = st == SVSpotifyStatusOK ? SVSpotifyStatusFailed : st;
                [self failWithStatus:s note:[@"albums: " stringByAppendingString:StatusName(s)]];
                return;
            }
            spmatch::RemoteTitles &rt = self->_remote[i];
            NSMutableArray<NSString *> *titles = [NSMutableArray array];
            NSMutableArray<NSDictionary<NSString *, NSString *> *> *other = [self->_others[i] mutableCopy];
            const std::string ownKey = artistnames::artistKey(self->_cands[i].name);
            for (NSDictionary *it in items) {
                [titles addObject:it[@"name"]];
                if (!primaryStage) { if ([it[@"id"] length]) [other addObject:@{@"id": it[@"id"], @"name": it[@"name"]}]; continue; }
                for (NSString *a in it[@"artists"]) {  // local comparison only; nothing is sent
                    const std::string k = artistnames::artistKey(a.UTF8String ?: "");
                    if (!k.empty() && k != ownKey && std::find(rt.coArtistKeys.begin(), rt.coArtistKeys.end(), k) == rt.coArtistKeys.end())
                        rt.coArtistKeys.push_back(k);
                }
            }
            self->_others[i] = other;
            const auto norm = NormalizedTitles(titles, self->_artist, self->_collabs);
            rt.all.insert(rt.all.end(), norm.begin(), norm.end());
            if (primaryStage) rt.primary.insert(rt.primary.end(), norm.begin(), norm.end());
            // Advance: next page of this group, else the next group, else done.
            const int maxPages = primaryStage ? kPrimaryPages : kOtherPages;
            if (hasNext && page + 1 < maxPages) self->_page[i] = page + 1;
            else { self->_stage[i]++; self->_page[i] = 0; }
            const bool ok = spmatch::confirmed(self->_userAlbums, self->_userAll, rt, self->_userCo);
            self->_confirmed[i] = ok;
            const auto matched = MatchedUserTitles(self->_userAll, rt.all);
            const auto sc = deezermatch::scoreOverlap(self->_userAlbums, rt.primary);
            Trace(self->_out, @"  so far %zu titles (%zu album/single), %lu appears-on/compilation entries, %zu credited co-artists, shared with yours: %d",
                  rt.all.size(), rt.primary.size(), (unsigned long)other.count, rt.coArtistKeys.size(),
                  spmatch::sharedCoArtists(self->_userCo, rt.coArtistKeys));
            Trace(self->_out, @"  your titles matched: %zu %@; album overlap distinct=%d strongSingle=%@ -> %@",
                  matched.size(), Sample(matched), sc.distinct, sc.strongSingle ? @"yes" : @"no",
                  ok ? @"CONFIRMED (no more pages read)" : @"not confirmed yet");
            [self confirmFrom:i];  // same candidate: next page, or on to the next one
        });
    }];
}

// Compilation evidence for artists the user only has on VA releases: for each candidate, the appears_on /
// compilation entries whose title pairs with one of the user's albums (at most 2 per candidate) have their
// track list read (only the album id is sent). A track credited to the candidate with one of the user's
// titles confirms it. Exactly one confirmed candidate wins; none or several -> no photo.
- (void)compilationCheck {
    NSMutableArray<NSDictionary *> *checks = [NSMutableArray array];  // {cand: index, album: id}
    for (NSUInteger c = 0; c < _others.count && c < _cands.size(); c++) {
        NSUInteger perCandidate = 0;
        for (NSDictionary<NSString *, NSString *> *album in _others[c]) {
            if (perCandidate >= 2) break;
            const std::string remote = NormalizedTitles(@[album[@"name"] ?: @""], _artist, _collabs)[0];
            BOOL pairs = NO;
            for (const std::string &u : _userAlbums) if (spmatch::compilationTitlesPair(u, remote)) { pairs = YES; break; }
            if (!pairs) continue;
            Trace(_out, @"  compilation \"%@\" (id=%@) pairs with one of your albums, candidate \"%@\"",
                  album[@"name"], album[@"id"], S(_cands[c].name));
            [checks addObject:@{@"cand": @(c), @"album": album[@"id"]}];
            perCandidate++;
        }
    }
    if (checks.count == 0) Trace(_out, @"  no compilation pairs with your albums");
    [self runChecks:checks index:0 confirmed:[NSIndexSet indexSet]];
}

- (void)runChecks:(NSArray<NSDictionary *> *)checks index:(NSUInteger)i confirmed:(NSIndexSet *)confirmedSet {
    if (i >= checks.count) {
        if (confirmedSet.count == 1) {
            const NSUInteger c = confirmedSet.firstIndex;
            Trace(_out, @"confirmed by compilation: candidate \"%@\" id=%@", S(_cands[c].name), S(_cands[c].id));
            [self downloadURL:[self imageUrlForChosen:(int)c]];
        } else {
            [self verifiedMiss:confirmedSet.count == 0 ? @"nothing confirmed any candidate"
                                                       : @"several candidates confirmed by compilations, ambiguous"];
        }
        return;
    }
    const NSUInteger c = [checks[i][@"cand"] unsignedIntegerValue];
    if ([confirmedSet containsIndex:c]) {  // already proven by an earlier compilation
        [self runChecks:checks index:i + 1 confirmed:confirmedSet];
        return;
    }
    NSString *cid = S(_cands[c].id);
    [[SVSpotifyClient shared] tracksForAlbumId:checks[i][@"album"] creditedTo:cid urgent:_urgent
                                    completion:^(NSArray<NSString *> *titles, SVSpotifyStatus st) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st != SVSpotifyStatusOK || !titles) {
                SVSpotifyStatus s = st == SVSpotifyStatusOK ? SVSpotifyStatusFailed : st;
                [self failWithStatus:s note:[@"compilation tracks: " stringByAppendingString:StatusName(s)]];
                return;
            }
            const std::vector<std::string> credited = NormalizedTitles(titles, self->_artist, self->_collabs);
            NSMutableIndexSet *next = [confirmedSet mutableCopy];
            const bool ok = spmatch::compilationTrackConfirms(self->_userAll, credited);
            if (ok) [next addIndex:c];
            Trace(self->_out, @"  compilation %@: %zu tracks credited to \"%@\" -> %@", checks[i][@"album"], credited.size(),
                  S(self->_cands[c].name), ok ? @"matches one of your titles, CONFIRMED" : @"no match");
            [self runChecks:checks index:i + 1 confirmed:next];
        });
    }];
}

- (void)downloadURL:(NSString *)urlString {
    NSURL *url = urlString ? [NSURL URLWithString:urlString] : nil;
    if (!url) { [self failWithStatus:SVSpotifyStatusFailed note:@"bad image URL"]; return; }
    Trace(_out, @"downloading image %@", urlString);
    [[SVSpotifyClient shared] downloadImageAtURL:url completion:^(NSData *data) {
        NSImage *img = SVDecodeImage(data);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!img) { [self failWithStatus:SVSpotifyStatusFailed note:@"image download/decoding failed"]; return; }
            self->_out.kind = SVPhotoReal;
            self->_out.data = data;
            self->_out.image = img;
            self->_out.status = SVSpotifyStatusOK;
            Trace(self->_out, @"result: real photo (%lu bytes)", (unsigned long)data.length);
            [self finish];
        });
    }];
}

@end

#pragma mark - Deezer

@interface SVDeezerRun : NSObject
- (instancetype)initWithEvidence:(SVArtistEvidence *)ev completion:(void (^)(SVPhotoOutcome *))completion;
- (void)start;
@end

@implementation SVDeezerRun {
    SVArtistEvidence *_ev;
    void (^_completion)(SVPhotoOutcome *);
    SVPhotoOutcome *_out;
    std::string _artist;
    std::vector<std::string> _collabs, _user;
}

- (instancetype)initWithEvidence:(SVArtistEvidence *)ev completion:(void (^)(SVPhotoOutcome *))completion {
    if ((self = [super init])) {
        _ev = ev;
        _completion = [completion copy];
        _out = [[SVPhotoOutcome alloc] init];
        _out.status = SVSpotifyStatusOK;
        _out.source = @"deezer";
        _artist = ev.name.UTF8String ?: "";
        _collabs = CollabsOf(ev);
        _user = NormalizedTitles(ev.userTitles, _artist, _collabs);
    }
    return self;
}

- (void)finish {
    void (^c)(SVPhotoOutcome *) = _completion;
    _completion = nil;
    SVPhotoOutcome *o = _out;
    dispatch_async(dispatch_get_main_queue(), ^{ c(o); });
}

- (void)transient:(NSString *)why {
    _out.status = SVSpotifyStatusFailed;
    _out.verifiedMiss = NO;
    Trace(_out, @"result: no photo, not cached (%@)", why);
    [self finish];
}

- (void)miss:(NSString *)why {
    _out.verifiedMiss = YES;
    Trace(_out, @"result: verified miss (%@)", why);
    [self finish];
}

- (void)start {
    Trace(_out, @"user evidence: %lu titles", (unsigned long)_ev.userTitles.count);
    Trace(_out, @"deezer search \"%@\"", _ev.name);
    [[SVDeezerClient shared] searchArtist:_ev.name completion:^(std::vector<deezermatch::Candidate> cands, BOOL ok) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!ok) { [self transient:@"search failed"]; return; }
            Trace(self->_out, @"search returned %zu candidates", cands.size());
            for (const auto &c : cands)
                Trace(self->_out, @"  candidate \"%@\" id=%@ fans=%ld albums=%ld picture=%@", S(c.name), S(c.id), c.fans, c.nbAlbum,
                      deezermatch::hasRealPicture(c.pictureUrl) ? @"yes" : @"no");
            std::vector<size_t> exact = deezermatch::narrowByExactName(
                self->_artist, cands, deezermatch::exactCandidates(self->_artist, cands));
            std::vector<deezermatch::Candidate> usable;
            for (size_t i : exact)
                if (deezermatch::hasRealPicture(cands[i].pictureUrl)) usable.push_back(cands[i]);
            Trace(self->_out, @"exact-name candidates: %zu, with a real picture: %zu", exact.size(), usable.size());
            if (usable.empty()) { [self miss:@"no exact-name candidate with a picture"]; return; }
            if (exact.size() == 1) [self confirmLone:usable[0]];
            else [self confirmCandidates:usable index:0 remote:{} coverLists:@[]];
        });
    }];
}

// Lone exact-name candidate. Accept on title overlap, else only a small discography (nb_album <= 15) and a
// distinctive name (>= 5 chars); a big catalogue is probably someone else.
- (void)confirmLone:(deezermatch::Candidate)cand {
    NSString *cid = S(cand.id);
    Trace(_out, @"lone candidate \"%@\" id=%@: fetching albums", S(cand.name), cid);
    [[SVDeezerClient shared] albumsForArtistId:cid completion:^(NSArray<NSString *> *titles, NSArray<NSString *> *covers) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!titles) { [self transient:@"albums fetch failed"]; return; }
            const auto remote = NormalizedTitles(titles, self->_artist, self->_collabs);
            const auto matched = MatchedUserTitles(self->_user, remote);
            const auto sc = deezermatch::scoreOverlap(self->_user, remote);
            Trace(self->_out, @"  %zu album titles; your titles matched: %zu %@ (distinct=%d strongSingle=%@)",
                  remote.size(), matched.size(), Sample(matched), sc.distinct, sc.strongSingle ? @"yes" : @"no");
            if (deezermatch::chooseCandidate(self->_user, {remote}) == 0) {
                Trace(self->_out, @"  accepted by title overlap");
                [self acceptPicture:S(cand.pictureUrl) covers:covers];
                return;
            }
            void (^decide)(long) = ^(long nb) {
                if (nb < 0) { [self transient:@"album count fetch failed"]; return; }
                const bool ok = deezermatch::acceptLoneWithoutOverlap(self->_artist, nb);
                Trace(self->_out, @"  no usable overlap; nb_album=%ld, small-discography rule -> %@", nb, ok ? @"accepted" : @"rejected");
                if (ok) [self acceptPicture:S(cand.pictureUrl) covers:covers];
                else [self miss:@"lone candidate without title overlap and a large discography or short name"];
            };
            if (cand.nbAlbum >= 0) { decide(cand.nbAlbum); return; }
            [[SVDeezerClient shared] albumCountForArtistId:cid completion:^(long nb) {
                dispatch_async(dispatch_get_main_queue(), ^{ decide(nb); });
            }];
        });
    }];
}

// Several same-name artists: fetch every usable candidate's albums sequentially, then let the pure rule pick.
- (void)confirmCandidates:(std::vector<deezermatch::Candidate>)cands
                    index:(size_t)i
                   remote:(std::vector<std::vector<std::string>>)remote
               coverLists:(NSArray<NSArray<NSString *> *> *)coverLists {
    if (i >= cands.size()) {
        int chosen = deezermatch::chooseCandidate(_user, remote);
        if (chosen < 0) { [self miss:@"no single same-name candidate overlaps your titles"]; return; }
        Trace(_out, @"chosen candidate \"%@\" id=%@", S(cands[(size_t)chosen].name), S(cands[(size_t)chosen].id));
        [self acceptPicture:S(cands[(size_t)chosen].pictureUrl) covers:coverLists[(NSUInteger)chosen]];
        return;
    }
    NSString *cid = S(cands[i].id);
    Trace(_out, @"fetching albums of \"%@\" id=%@", S(cands[i].name), cid);
    [[SVDeezerClient shared] albumsForArtistId:cid completion:^(NSArray<NSString *> *titles, NSArray<NSString *> *covers) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!titles) { [self transient:@"albums fetch failed"]; return; }
            auto all = remote;
            all.push_back(NormalizedTitles(titles, self->_artist, self->_collabs));
            const auto matched = MatchedUserTitles(self->_user, all.back());
            const auto sc = deezermatch::scoreOverlap(self->_user, all.back());
            Trace(self->_out, @"  %zu album titles; your titles matched: %zu %@ (distinct=%d strongSingle=%@)",
                  all.back().size(), matched.size(), Sample(matched), sc.distinct, sc.strongSingle ? @"yes" : @"no");
            [self confirmCandidates:cands index:i + 1 remote:std::move(all)
                         coverLists:[coverLists arrayByAddingObject:covers]];
        });
    }];
}

// Download the confirmed picture. Placeholder -> miss. A picture that is really one of the artist's album
// covers (dHash) is cover-like.
- (void)acceptPicture:(NSString *)urlString covers:(NSArray<NSString *> *)covers {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) { [self transient:@"bad picture URL"]; return; }
    Trace(_out, @"downloading picture %@", urlString);
    [[SVDeezerClient shared] downloadImageAtURL:url completion:^(NSData *data) {
        NSImage *img = SVDecodeImage(data);
        if (!img) { dispatch_async(dispatch_get_main_queue(), ^{ [self transient:@"picture download/decoding failed"]; }); return; }
        if (IsPlaceholderPhoto(data, img)) {  // Deezer's generic silhouette = no real picture
            dispatch_async(dispatch_get_main_queue(), ^{ Trace(self->_out, @"picture is Deezer's placeholder silhouette"); [self miss:@"placeholder picture"]; });
            return;
        }
        uint64_t photoHash = 0;
        BOOL hashed = DHashOfImage(img, &photoHash);  // cannot hash the photo: skip the comparison
        NSArray<NSString *> *toCompare = hashed ? covers : @[];
        [self checkCoverLikeHash:photoHash covers:toCompare index:0 done:^(NSInteger matchIndex) {
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_out.data = data;
                self->_out.image = img;
                if (matchIndex < 0) {
                    Trace(self->_out, @"cover-like check: picture differs from %lu album covers%@", (unsigned long)MIN(toCompare.count, (NSUInteger)10),
                          hashed ? @"" : @" (could not hash)");
                    self->_out.kind = SVPhotoReal;
                    Trace(self->_out, @"result: real photo (%lu bytes)", (unsigned long)data.length);
                } else {
                    Trace(self->_out, @"cover-like check: picture equals album cover #%ld (dHash)", (long)matchIndex);
                    self->_out.kind = SVPhotoCoverLike;
                    Trace(self->_out, @"result: cover-like picture (weaker fallback)");
                }
                [self finish];
            });
        }];
    }];
}

// Downloads the artist's album covers one by one (<= 10) and stops at the first whose hash is close to the
// photo's. Failed covers are skipped. `done` gets the matching cover index or -1; runs on a background queue.
- (void)checkCoverLikeHash:(uint64_t)photoHash covers:(NSArray<NSString *> *)covers index:(NSUInteger)i
                      done:(void (^)(NSInteger matchIndex))done {
    if (i >= covers.count || i >= 10) { done(-1); return; }
    NSURL *u = [NSURL URLWithString:covers[i]];
    if (!u) { [self checkCoverLikeHash:photoHash covers:covers index:i + 1 done:done]; return; }
    [[SVDeezerClient shared] downloadImageAtURL:u completion:^(NSData *d) {
        NSImage *im = d.length ? [[NSImage alloc] initWithData:d] : nil;
        uint64_t h = 0;
        if (im && DHashOfImage(im, &h) && imagehash::isCoverLike(photoHash, {h})) { done((NSInteger)i); return; }
        [self checkCoverLikeHash:photoHash covers:covers index:i + 1 done:done];
    }];
}

@end

#pragma mark - SoundCloud

// Downloads and re-encodes a banner (sndcdn.com only). `done` runs on the main queue; nil data = absent/failed.
static void SVFetchSoundCloudBanner(NSString *urlString, SVPhotoOutcome *out, void (^done)(NSData *_Nullable jpeg)) {
    NSURL *url = urlString.length ? [NSURL URLWithString:urlString] : nil;
    if (!url) { dispatch_async(dispatch_get_main_queue(), ^{ done(nil); }); return; }
    Trace(out, @"downloading banner %@", urlString);
    [[SVSoundCloudClient shared] downloadImageAtURL:url completion:^(NSData *data) {
        NSData *jpeg = SVBannerJPEGData(data);
        dispatch_async(dispatch_get_main_queue(), ^{
            Trace(out, jpeg ? @"  banner saved (%lu bytes)" : @"  banner download/decoding failed", (unsigned long)jpeg.length);
            done(jpeg);
        });
    }];
}

// Avatar download for an id refresh: fills out.data / out.image / out.kind. `done` runs on the main queue.
static void SVFetchSoundCloudAvatar(NSString *urlString, NSString *_Nullable fallback, SVPhotoOutcome *out, void (^done)(BOOL ok)) {
    NSURL *url = [NSURL URLWithString:urlString];
    Trace(out, @"  downloading avatar %@", urlString);
    [[SVSoundCloudClient shared] downloadImageAtURL:url ?: [NSURL URLWithString:@"about:blank"] completion:^(NSData *data) {
        NSImage *img = url ? SVDecodeImage(data) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!img && fallback) { SVFetchSoundCloudAvatar(fallback, nil, out, done); return; }
            if (!img) { Trace(out, @"  avatar download/decoding failed"); done(NO); return; }
            out.kind = SVPhotoReal;
            out.data = data;
            out.image = img;
            done(YES);
        });
    }];
}

@interface SVSoundCloudRun : NSObject
- (instancetype)initWithEvidence:(SVArtistEvidence *)ev profileURL:(nullable NSString *)url completion:(void (^)(SVPhotoOutcome *))completion;
- (void)start;
@end

@implementation SVSoundCloudRun {
    SVArtistEvidence *_ev;
    NSString *_profileURL;
    void (^_completion)(SVPhotoOutcome *);
    SVPhotoOutcome *_out;
    std::string _artist;
    std::vector<std::string> _userTitles, _coKeys;
    std::vector<scmatch::Profile> _cands;
    std::vector<scmatch::Evidence> _evs;
}

- (instancetype)initWithEvidence:(SVArtistEvidence *)ev profileURL:(NSString *)url completion:(void (^)(SVPhotoOutcome *))completion {
    if ((self = [super init])) {
        _ev = ev;
        _profileURL = [url stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
        _completion = [completion copy];
        _out = [[SVPhotoOutcome alloc] init];
        _out.status = SVSpotifyStatusOK;
        _out.source = @"soundcloud";
        _artist = ev.name.UTF8String ?: "";
        for (NSString *t in ev.userTitles) _userTitles.push_back(t.UTF8String ?: "");
        for (NSString *k in ev.coArtistKeys) _coKeys.push_back(k.UTF8String ?: "");
    }
    return self;
}

- (void)finish {
    void (^c)(SVPhotoOutcome *) = _completion;
    _completion = nil;
    SVPhotoOutcome *o = _out;
    dispatch_async(dispatch_get_main_queue(), ^{ c(o); });
}

static SVSpotifyStatus MapStatus(SVSoundCloudStatus st) {
    switch (st) {
        case SVSoundCloudStatusOK: return SVSpotifyStatusOK;
        case SVSoundCloudStatusBlocked: return SVSpotifyStatusBlocked;
        default: return SVSpotifyStatusFailed;
    }
}

static NSString *SCStatusText(SVSoundCloudStatus st) {
    switch (st) {
        case SVSoundCloudStatusOK: return @"ok";
        case SVSoundCloudStatusBlocked: return @"blocked (rate limit)";
        case SVSoundCloudStatusNotFound: return @"not found";
        case SVSoundCloudStatusFailed: return @"failed (network/server/parse/client_id)";
    }
    return @"?";
}

// No photo and no verdict: transient/blocked. Nothing may be cached.
- (void)failWith:(SVSoundCloudStatus)st note:(NSString *)note {
    _out.status = MapStatus(st);
    _out.verifiedMiss = NO;
    _out.scStatus = nil;
    Trace(_out, @"result: no photo, not cached (%@: %@)", note, SCStatusText(st));
    [self finish];
}

- (void)missWithStatus:(scmatch::Status)s why:(NSString *)why {
    _out.scStatus = S(scmatch::statusName(s));
    _out.verifiedMiss = YES;
    Trace(_out, @"result: %@, verified miss (%@)", _out.scStatus, why);
    [self finish];
}

- (void)start {
    SVSoundCloudClient *sc = [SVSoundCloudClient shared];
    if (sc.isBlocked) {
        _out.status = SVSpotifyStatusUnavailable;
        Trace(_out, @"soundcloud skipped: rate-limit block active");
        [self finish];
        return;
    }
    Trace(_out, @"user evidence: %lu titles, %lu co-artists", (unsigned long)_ev.userTitles.count, (unsigned long)_ev.coArtistKeys.count);
    if (_profileURL.length == 0) {
        Trace(_out, @"no SoundCloud profile set: followed-accounts step skipped");
        [self search];
        return;
    }
    [sc followingsForProfileURL:_profileURL completion:^(std::vector<scmatch::Profile> follows, BOOL refreshed, SVSoundCloudStatus st) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st != SVSoundCloudStatusOK) { [self failWith:st note:@"followings"]; return; }
            Trace(self->_out, @"followings: %zu accounts (%@)", follows.size(), refreshed ? @"fetched" : @"cached");
            const int idx = scmatch::pickFollowed(self->_artist, follows);
            if (idx < 0) { [self search]; return; }
            self->_cands = {follows[(size_t)idx]};
            const scmatch::Profile &f = self->_cands[0];
            Trace(self->_out, @"followed account \"%@\" slug=%@ id=%lld followers=%ld", S(f.username), S(f.slug), f.id, f.followers);
            [self readTracksAndDecide:YES];
        });
    }];
}

- (void)search {
    Trace(_out, @"soundcloud search \"%@\"", _ev.name);
    [[SVSoundCloudClient shared] searchUsers:_ev.name completion:^(std::vector<scmatch::Profile> users, SVSoundCloudStatus st) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (st != SVSoundCloudStatusOK) { [self failWith:st note:@"search"]; return; }
            Trace(self->_out, @"search returned %zu users", users.size());
            for (const auto &u : users)
                Trace(self->_out, @"  user \"%@\" slug=%@ id=%lld followers=%ld verified=%@ name-match=%@", S(u.username), S(u.slug), u.id, u.followers,
                      u.verified ? @"yes" : @"no", scmatch::nameMatches(self->_artist, u.username, u.slug) ? @"yes" : @"no");
            self->_cands = scmatch::searchCandidates(self->_artist, users);
            if (self->_cands.empty()) { [self missWithStatus:scmatch::Status::None why:@"no name-matching profile"]; return; }
            [self readTracksAndDecide:NO];
        });
    }];
}

// Reads the track titles of the first min(3, n) candidates (one request each; ids only), computes the evidence
// locally, then decides. `followed`: the single followed account, no decision needed.
- (void)readTracksAndDecide:(BOOL)followed {
    [self readTracksFrom:0 followed:followed];
}

- (void)readTracksFrom:(size_t)i followed:(BOOL)followed {
    const size_t n = MIN((size_t)3, _cands.size());
    if (i >= n) {
        if (followed) { [self choose:0 status:scmatch::Status::Followed why:@"followed account with a matching name"]; return; }
        const scmatch::Decision d = scmatch::decide(_artist, _cands, _evs);
        Trace(_out, @"decision: %s (%s)", scmatch::statusName(d.status), d.why.c_str());
        if (d.pick < 0) { [self missWithStatus:d.status why:S(d.why)]; return; }
        [self choose:(size_t)d.pick status:d.status why:S(d.why)];
        return;
    }
    Trace(_out, @"reading tracks of \"%@\" id=%lld", S(_cands[i].username), _cands[i].id);
    [[SVSoundCloudClient shared] tracksOfUserId:_cands[i].id completion:^(NSArray<NSString *> *titles, SVSoundCloudStatus st) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!titles) {
                if (followed && st != SVSoundCloudStatusBlocked) {  // the identity is already known: evidence is only for the log
                    Trace(self->_out, @"  tracks unavailable (%@); followed account needs no evidence", SCStatusText(st));
                    self->_evs.push_back(scmatch::Evidence());
                    [self readTracksFrom:i + 1 followed:followed];
                    return;
                }
                [self failWith:st note:@"tracks"];
                return;
            }
            for (NSString *t in titles) self->_cands[i].tracks.push_back(t.UTF8String ?: "");
            const scmatch::Evidence ev = scmatch::evidence(self->_artist, self->_userTitles, self->_coKeys, self->_cands[i]);
            self->_evs.push_back(ev);
            std::vector<std::string> co = ev.coartists;
            Trace(self->_out, @"  %lu tracks; your titles matched: %zu %@; co-artists: %zu %@", (unsigned long)titles.count, ev.titles.size(),
                  Sample(ev.titles), co.size(), Sample(co));
            [self readTracksFrom:i + 1 followed:followed];
        });
    }];
}

- (void)choose:(size_t)idx status:(scmatch::Status)status why:(NSString *)why {
    const scmatch::Profile &p = _cands[idx];
    _out.scStatus = S(scmatch::statusName(status));
    _out.scSlug = S(p.slug);
    _out.scId = p.id;
    _out.scFollowers = p.followers;
    _out.scBannerURL = S(p.bannerUrl);
    if (idx < _evs.size()) { _out.scTitleHits = _evs[idx].titles.size(); _out.scCoArtistHits = _evs[idx].coartists.size(); }
    if (scmatch::isStrong(status)) {
        const std::string sid = scmatch::spotifyArtistId(p.bio);
        if (!sid.empty()) { _out.spotifyId = S(sid); Trace(_out, @"bio links Spotify artist %@", _out.spotifyId); }
    }
    Trace(_out, @"%@: \"%@\" slug=%@ id=%lld followers=%ld titles=%lu co-artists=%lu", _out.scStatus, S(p.username), S(p.slug), p.id,
          p.followers, (unsigned long)_out.scTitleHits, (unsigned long)_out.scCoArtistHits);
    if (scmatch::isDefaultAvatar(p.avatarUrl)) {
        [self missWithStatus:status why:@"profile found but it only has the default avatar"];
        return;
    }
    const std::string big = scmatch::bigAvatar(p.avatarUrl);
    [self downloadAvatar:S(big) fallback:big == p.avatarUrl ? nil : S(p.avatarUrl)];
}

- (void)downloadAvatar:(NSString *)urlString fallback:(NSString *)fallback {
    NSURL *url = [NSURL URLWithString:urlString];
    Trace(_out, @"downloading avatar %@", urlString);
    [[SVSoundCloudClient shared] downloadImageAtURL:url ?: [NSURL URLWithString:@"about:blank"] completion:^(NSData *data) {
        NSImage *img = url ? SVDecodeImage(data) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!img) {
                if (fallback) { Trace(self->_out, @"  500x500 avatar unavailable, trying the original size"); [self downloadAvatar:fallback fallback:nil]; return; }
                [self failWith:SVSoundCloudStatusFailed note:@"avatar download/decoding"];
                return;
            }
            self->_out.kind = SVPhotoReal;
            self->_out.data = data;
            self->_out.image = img;
            self->_out.status = SVSpotifyStatusOK;
            Trace(self->_out, @"result: %@ real photo (%lu bytes)", self->_out.scStatus, (unsigned long)data.length);
            if (self->_out.scBannerURL.length == 0) { Trace(self->_out, @"no banner on this profile"); [self finish]; return; }
            SVFetchSoundCloudBanner(self->_out.scBannerURL, self->_out, ^(NSData *jpeg) {
                self->_out.bannerData = jpeg;
                [self finish];
            });
        });
    }];
}

@end

#pragma mark - Resolver

@implementation SVArtistPhotoResolver

+ (instancetype)shared {
    static SVArtistPhotoResolver *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [[SVArtistPhotoResolver alloc] init]; });
    return instance;
}

- (void)resolveSpotify:(SVArtistEvidence *)evidence urgent:(BOOL)urgent completion:(void (^)(SVPhotoOutcome *))completion {
    [[[SVSpotifyRun alloc] initWithEvidence:evidence urgent:urgent completion:completion] start];
}

- (void)resolveDeezer:(SVArtistEvidence *)evidence completion:(void (^)(SVPhotoOutcome *))completion {
    [[[SVDeezerRun alloc] initWithEvidence:evidence completion:completion] start];
}

- (void)resolveSoundCloud:(SVArtistEvidence *)evidence completion:(void (^)(SVPhotoOutcome *))completion {
    [[[SVSoundCloudRun alloc] initWithEvidence:evidence profileURL:self.soundCloudProfileURL completion:completion] start];
}

- (void)refreshSoundCloudId:(long long)userId completion:(void (^)(SVPhotoOutcome *))completion {
    SVPhotoOutcome *out = [[SVPhotoOutcome alloc] init];
    out.source = @"soundcloud";
    out.status = SVSpotifyStatusOK;
    out.scId = userId;
    void (^done)(void) = ^{ dispatch_async(dispatch_get_main_queue(), ^{ completion(out); }); };
    SVSoundCloudClient *sc = [SVSoundCloudClient shared];
    if (sc.isBlocked) { out.status = SVSpotifyStatusUnavailable; Trace(out, @"refresh skipped: rate-limit block active"); done(); return; }
    Trace(out, @"refresh through stored id %lld (GET /users/{id})", userId);
    [sc userWithId:userId completion:^(scmatch::Profile p, SVSoundCloudStatus st) {
        if (st == SVSoundCloudStatusNotFound) {
            out.scNotFound = YES;
            Trace(out, @"  account no longer exists (404)");
            done();
            return;
        }
        if (st != SVSoundCloudStatusOK) {
            out.status = MapStatus(st);
            Trace(out, @"  refresh failed: %@", SCStatusText(st));
            done();
            return;
        }
        out.scSlug = S(p.slug);
        out.scFollowers = p.followers;
        out.scBannerURL = S(p.bannerUrl);
        void (^banner)(void) = ^{
            if (p.bannerUrl.empty()) { Trace(out, @"  no banner on this profile"); done(); return; }
            SVFetchSoundCloudBanner(out.scBannerURL, out, ^(NSData *jpeg) { out.bannerData = jpeg; done(); });
        };
        if (scmatch::isDefaultAvatar(p.avatarUrl)) { Trace(out, @"  only the default avatar: photo kept as is"); banner(); return; }
        const std::string big = scmatch::bigAvatar(p.avatarUrl);
        SVFetchSoundCloudAvatar(S(big), big == p.avatarUrl ? nil : S(p.avatarUrl), out, ^(BOOL ok) {
            if (!ok) { out.status = SVSpotifyStatusFailed; done(); return; }
            banner();
        });
    }];
}

- (void)resolveSpotifyOEmbed:(NSString *)spotifyArtistId completion:(void (^)(SVPhotoOutcome *))completion {
    SVPhotoOutcome *out = [[SVPhotoOutcome alloc] init];
    out.source = @"spotify";
    out.status = SVSpotifyStatusOK;
    void (^done)(void) = ^{ dispatch_async(dispatch_get_main_queue(), ^{ completion(out); }); };
    NSCharacterSet *bad = [[NSCharacterSet alphanumericCharacterSet] invertedSet];
    if (spotifyArtistId.length != 22 || [spotifyArtistId rangeOfCharacterFromSet:bad].location != NSNotFound) {
        out.status = SVSpotifyStatusFailed;
        Trace(out, @"oembed: not a Spotify artist id");
        done();
        return;
    }
    NSURLComponents *c = [NSURLComponents componentsWithString:@"https://open.spotify.com/oembed"];
    c.queryItems = @[[NSURLQueryItem queryItemWithName:@"url"
                                                 value:[@"https://open.spotify.com/artist/" stringByAppendingString:spotifyArtistId]]];
    Trace(out, @"spotify oembed for artist id %@ (public endpoint, no auth, not counted in the Web API budget)", spotifyArtistId);
    static NSURLSession *session;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.timeoutIntervalForRequest = 15;
        cfg.HTTPAdditionalHeaders = @{@"User-Agent": @"foobar2000-component"};
        session = [NSURLSession sessionWithConfiguration:cfg];
    });
    [[session dataTaskWithURL:c.URL completionHandler:^(NSData *data, NSURLResponse *r, NSError *error) {
        const NSInteger code = [r isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)r).statusCode : 0;
        id json = (!error && code == 200 && data) ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSString *thumb = [json isKindOfClass:[NSDictionary class]] && [json[@"thumbnail_url"] isKindOfClass:[NSString class]] ? json[@"thumbnail_url"] : nil;
        NSURL *turl = thumb ? [NSURL URLWithString:thumb] : nil;
        if (!turl) {
            out.status = SVSpotifyStatusFailed;
            out.verifiedMiss = code == 404;
            Trace(out, @"  oembed: no thumbnail (HTTP %ld)", (long)code);
            done();
            return;
        }
        Trace(out, @"  downloading thumbnail %@", thumb);
        [[SVSpotifyClient shared] downloadImageAtURL:turl completion:^(NSData *img) {
            NSImage *image = SVDecodeImage(img);
            if (!image) { out.status = SVSpotifyStatusFailed; Trace(out, @"  thumbnail download/decoding failed"); done(); return; }
            out.kind = SVPhotoReal;
            out.data = img;
            out.image = image;
            Trace(out, @"result: real photo via oembed (%lu bytes)", (unsigned long)img.length);
            done();
        }];
    }] resume];
}

@end
