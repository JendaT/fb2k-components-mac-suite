//
//  SVCoverMosaic.mm
//  foo_jl_shellvanced_mac
//

#import "SVCoverMosaic.h"
#import <ImageIO/ImageIO.h>
#include <string>
#include <vector>
#include "../Core/PlaylistPageCore.h"
#include "../Integration/ShellPlaylists.h"

static const size_t kMaxScanItems = 2000;

static NSImage *SVDecodeThumbnail(NSData *data, CGFloat maxPixels) {
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, nullptr);
    if (!src) return nil;
    NSDictionary *opts = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @(maxPixels),
    };
    CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
    CFRelease(src);
    if (!cg) return nil;
    NSImage *img = [[NSImage alloc] initWithCGImage:cg size:NSZeroSize];
    CGImageRelease(cg);
    return img;
}

// Background-safe: front cover of one handle, decoded to at most maxPixels.
static NSImage *SVLoadCover(const metadb_handle_ptr& handle, CGFloat maxPixels) {
    if (handle.is_empty()) return nil;
    NSImage *image = nil;
    try {
        abort_callback_dummy abort;
        auto manager = album_art_manager_v2::get();
        metadb_handle_list items;
        items.add_item(handle);
        pfc::list_t<GUID> ids;
        ids.add_item(album_art_ids::cover_front);
        auto extractor = manager->open(items, ids, abort);
        album_art_data_ptr art;
        if (extractor->query(album_art_ids::cover_front, art, abort) && art.is_valid() && art->size() > 0) {
            NSData *data = [NSData dataWithBytes:art->data() length:art->size()];
            image = SVDecodeThumbnail(data, maxPixels);
        }
    } catch (...) {}
    return image;
}

static void SVDrawFill(NSImage *img, NSRect dest) {
    NSSize s = img.size;
    if (s.width <= 0 || s.height <= 0) return;
    CGFloat side = MIN(s.width, s.height);
    NSRect src = NSMakeRect((s.width - side) / 2, (s.height - side) / 2, side, side);
    [img drawInRect:dest fromRect:src operation:NSCompositingOperationSourceOver fraction:1.0
     respectFlipped:YES hints:@{NSImageHintInterpolation: @(NSImageInterpolationHigh)}];
}

// Square image of `points`, 2x backing pixels. 1 cover = full square, else 2x2 repeating in order.
static NSImage *SVComposeMosaic(NSArray<NSImage *> *covers, CGFloat points) {
    if (covers.count == 0) return nil;
    const NSInteger px = (NSInteger)lround(points * 2);
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:px pixelsHigh:px bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
        colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    if (!rep) return nil;
    rep.size = NSMakeSize(points, points);
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    if (!ctx) return nil;
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:ctx];
    const CGFloat half = points / 2;
    if (covers.count == 1) {
        SVDrawFill(covers[0], NSMakeRect(0, 0, points, points));
    } else {
        for (NSUInteger i = 0; i < 4; ++i) {
            NSRect r = NSMakeRect((i % 2) * half, (1 - (CGFloat)(i / 2)) * half, half, half);   // tile 0 = top-left
            SVDrawFill(covers[i % covers.count], r);
        }
    }
    [NSGraphicsContext restoreGraphicsState];
    NSImage *out = [[NSImage alloc] initWithSize:NSMakeSize(points, points)];
    [out addRepresentation:rep];
    return out;
}

@implementation SVCoverMosaic {
    NSCache<NSString *, NSImage *> *_mosaicCache;
    NSCache<NSString *, NSImage *> *_thumbCache;
    NSMutableDictionary<NSString *, NSMutableArray *> *_pending;   // key -> completions (main thread)
    NSMutableDictionary<NSString *, NSMutableSet<NSString *> *> *_keysByPlaylist;
    NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, id> *> *_shortcuts;   // name -> (count|size -> full key, or NSNull = no art)
    titleformat_object::ptr _albumScript;
}

+ (instancetype)shared {
    static SVCoverMosaic *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[SVCoverMosaic alloc] init]; });
    return inst;
}

- (instancetype)init {
    if ((self = [super init])) {
        _mosaicCache = [[NSCache alloc] init];
        _mosaicCache.countLimit = 64;
        _thumbCache = [[NSCache alloc] init];
        _thumbCache.countLimit = 400;
        _pending = [NSMutableDictionary dictionary];
        _keysByPlaylist = [NSMutableDictionary dictionary];
        _shortcuts = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)invalidatePlaylistNamed:(NSString *)name {
    NSMutableSet *keys = _keysByPlaylist[name];
    for (NSString *k in keys) [_mosaicCache removeObjectForKey:k];
    [_keysByPlaylist removeObjectForKey:name];
    [_shortcuts removeObjectForKey:name];
}

- (void)rememberShortcut:(NSString *)shortcutKey fullKey:(nullable NSString *)fullKey name:(NSString *)name {
    if (!shortcutKey) return;
    NSMutableDictionary *d = _shortcuts[name];
    if (!d) { d = [NSMutableDictionary dictionary]; _shortcuts[name] = d; }
    d[shortcutKey] = fullKey ? (id)[fullKey copy] : (id)[NSNull null];
}

- (void)mosaicForPlaylistNamed:(NSString *)name size:(CGFloat)points
                    completion:(void (^)(NSImage * _Nullable))completion {
    metadb_handle_list items;
    std::vector<size_t> picks;
    NSString *shortcutKey = nil;
    try {
        const t_size idx = SVFindPlaylistExact(SVToStd(name));
        if (idx == pfc_infinite) { completion(nil); return; }
        shortcutKey = [NSString stringWithFormat:@"%u|%g", (unsigned)SVPlaylistItemCount(idx), points];
        id full = _shortcuts[name][shortcutKey];
        // Known to have no art at this count: skip the scan (invalidatePlaylistNamed: clears this).
        if (full == [NSNull null]) { completion(nil); return; }
        if (full) {
            NSImage *hit = [_mosaicCache objectForKey:full];
            if (hit) { completion(hit); return; }
        }
        playlist_manager::get()->playlist_get_all_items(idx, items);
        if (items.get_count() == 0) { completion(nil); return; }
        if (_albumScript.is_empty()) {
            titleformat_compiler::get()->compile_safe_ex(_albumScript, "%album artist%|%album%");
        }
        const size_t n = std::min<size_t>(items.get_count(), kMaxScanItems);
        std::vector<std::string> keys;
        keys.reserve(n);
        pfc::string8 out;
        for (size_t i = 0; i < n; ++i) {
            out.reset();
            items[i]->format_title(nullptr, out, _albumScript, nullptr);
            keys.emplace_back(out.c_str());
        }
        picks = playlistpage::mosaicPicks(keys);
    } catch (...) { completion(nil); return; }
    if (picks.empty()) {
        [self rememberShortcut:shortcutKey fullKey:nil name:name];   // non-empty playlist without art keys
        completion(nil);
        return;
    }

    NSMutableString *cacheKey = [NSMutableString stringWithFormat:@"m:%@|%u|%g", name, (unsigned)items.get_count(), points];
    std::vector<metadb_handle_ptr> handles;
    for (size_t p : picks) {
        handles.push_back(items[p]);
        [cacheKey appendFormat:@"|%s#%u", items[p]->get_path(), (unsigned)items[p]->get_subsong_index()];
    }

    NSImage *cached = [_mosaicCache objectForKey:cacheKey];
    if (cached) {
        [self rememberShortcut:shortcutKey fullKey:cacheKey name:name];
        completion(cached);
        return;
    }

    NSMutableArray *waiters = _pending[cacheKey];
    if (waiters) { [waiters addObject:[completion copy]]; return; }
    _pending[cacheKey] = [NSMutableArray arrayWithObject:[completion copy]];
    NSMutableSet *set = _keysByPlaylist[name];
    if (!set) { set = [NSMutableSet set]; _keysByPlaylist[name] = set; }
    [set addObject:cacheKey];

    NSString *key = [cacheKey copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<NSImage *> *covers = [NSMutableArray array];
        for (const auto &h : handles) {
            NSImage *img = SVLoadCover(h, points * 2);
            if (img) [covers addObject:img];
        }
        NSImage *mosaic = SVComposeMosaic(covers, points);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (mosaic) {
                [self->_mosaicCache setObject:mosaic forKey:key];
                [self rememberShortcut:shortcutKey fullKey:key name:name];
            } else {
                [self rememberShortcut:shortcutKey fullKey:nil name:name];   // no cover art found
            }
            NSArray *cbs = self->_pending[key];
            [self->_pending removeObjectForKey:key];
            for (void (^cb)(NSImage *) in cbs) cb(mosaic);
        });
    });
}

- (void)thumbnailForHandle:(metadb_handle_ptr)handle size:(CGFloat)points
                completion:(void (^)(NSImage * _Nullable))completion {
    if (handle.is_empty()) { completion(nil); return; }
    NSString *key = [NSString stringWithFormat:@"t:%s#%u|%g", handle->get_path(),
                     (unsigned)handle->get_subsong_index(), points];
    NSImage *cached = [_thumbCache objectForKey:key];
    if (cached) { completion(cached); return; }

    NSMutableArray *waiters = _pending[key];
    if (waiters) { [waiters addObject:[completion copy]]; return; }
    _pending[key] = [NSMutableArray arrayWithObject:[completion copy]];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSImage *img = SVLoadCover(handle, points * 2);
        NSImage *out = img ? SVComposeMosaic(@[img], points) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (out) [self->_thumbCache setObject:out forKey:key];
            NSArray *cbs = self->_pending[key];
            [self->_pending removeObjectForKey:key];
            for (void (^cb)(NSImage *) in cbs) cb(out);
        });
    });
}

@end
