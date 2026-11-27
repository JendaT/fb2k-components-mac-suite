//
//  SVCoverMosaic.mm
//  foo_jl_shellvanced_mac
//

#import "SVCoverMosaic.h"
#import <ImageIO/ImageIO.h>
#include <atomic>
#include <memory>
#include <string>
#include <vector>
#include "../Core/PlaylistPageCore.h"
#include "../Integration/ShellPlaylists.h"

static const size_t kMaxScanItems = 2000;
static const NSUInteger kMaxThumbLoads = 3;   // thumbnail loads in flight

NSNotificationName const SVPlaylistMosaicDidChangeNotification = @"SVPlaylistMosaicDidChangeNotification";

// Set by -shutdown (foobar2000's on_quit): background loads stop touching foobar.
static std::atomic<bool> g_coverShutDown{false};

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
    if (handle.is_empty() || g_coverShutDown.load()) return nil;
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

// One thumbnail key's request: waiters by request token (main thread).
@interface SVThumbnailRequest : NSObject {
@public
    metadb_handle_ptr handle;
    CGFloat points;
    BOOL started;
    NSMutableDictionary<NSNumber *, void (^)(NSImage *)> *waiters;
}
@end
@implementation SVThumbnailRequest
@end

@interface SVCoverMosaic ()
- (void)playlistItemsChanged:(t_size)playlist;
@end

namespace {
// Structural changes of any playlist invalidate its mosaics (runs on the main thread).
class SVMosaicPlaylistObserver : public playlist_callback_impl_base {
public:
    explicit SVMosaicPlaylistObserver(SVCoverMosaic *owner)
        : playlist_callback_impl_base(flag_on_items_added | flag_on_items_removed |
                                      flag_on_items_reordered | flag_on_items_replaced),
          m_owner(owner) {}
    void on_items_added(t_size p, t_size, metadb_handle_list_cref, const bit_array&) override { [m_owner playlistItemsChanged:p]; }
    void on_items_removed(t_size p, const bit_array&, t_size, t_size) override { [m_owner playlistItemsChanged:p]; }
    void on_items_reordered(t_size p, const t_size*, t_size) override { [m_owner playlistItemsChanged:p]; }
    void on_items_replaced(t_size p, const bit_array&, const pfc::list_base_const_t<t_on_items_replaced_entry>&) override { [m_owner playlistItemsChanged:p]; }
private:
    __weak SVCoverMosaic *m_owner;
};
} // namespace

@implementation SVCoverMosaic {
    NSCache<NSString *, NSImage *> *_mosaicCache;
    NSCache<NSString *, NSImage *> *_thumbCache;
    NSMutableDictionary<NSString *, NSMutableArray *> *_pending;   // key -> completions (main thread)
    NSMutableDictionary<NSString *, NSMutableSet<NSString *> *> *_keysByPlaylist;
    NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, id> *> *_shortcuts;   // name -> (count|size -> full key, or NSNull = no art)
    titleformat_object::ptr _albumScript;
    NSCache<NSString *, id> *_thumbMisses;   // negative cache (NSNull)
    NSMutableDictionary<NSString *, NSNumber *> *_generations;   // per-playlist invalidation counter
    NSOperationQueue *_mosaicQueue;

    // Thumbnails: newest request first, at most kMaxThumbLoads in flight, unwanted keys never load.
    NSMutableDictionary<NSString *, SVThumbnailRequest *> *_thumbRequests;   // key -> pending or in-flight request
    NSMutableArray<NSString *> *_thumbStack;                               // keys not started yet (last = newest)
    NSMutableDictionary<NSNumber *, NSString *> *_thumbTokenKeys;          // request token -> key
    NSUInteger _thumbToken;
    NSUInteger _thumbsInFlight;

    SVMosaicPlaylistObserver *_observer;              // registered on first use, dropped by -shutdown
    NSMutableOrderedSet<NSString *> *_changedNames;   // coalesced SVPlaylistMosaicDidChangeNotification
    BOOL _shutDown;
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
        _generations = [NSMutableDictionary dictionary];
        _thumbMisses = [[NSCache alloc] init];
        _thumbMisses.countLimit = 2000;
        _thumbRequests = [NSMutableDictionary dictionary];
        _thumbStack = [NSMutableArray array];
        _thumbTokenKeys = [NSMutableDictionary dictionary];
        _changedNames = [NSMutableOrderedSet orderedSet];
        _mosaicQueue = [[NSOperationQueue alloc] init];
        _mosaicQueue.maxConcurrentOperationCount = 2;
        _mosaicQueue.qualityOfService = NSQualityOfServiceUserInitiated;
        _mosaicQueue.name = @"shellvanced.mosaics";
    }
    return self;
}

#pragma mark Lifecycle

- (void)ensureObserver {
    if (_observer || _shutDown) return;
    try {
        _observer = new SVMosaicPlaylistObserver(self);
    } catch (...) {
        console::info("[ShellVanced] failed to register the cover playlist callback");
    }
}

- (void)shutdown {
    _shutDown = YES;
    g_coverShutDown.store(true);
    delete _observer;   // while foobar's services still exist
    _observer = nullptr;
    [_mosaicQueue cancelAllOperations];
    [_thumbStack removeAllObjects];
    [_thumbRequests removeAllObjects];
    [_thumbTokenKeys removeAllObjects];
    [_pending removeAllObjects];
    [_changedNames removeAllObjects];
}

- (void)playlistItemsChanged:(t_size)playlist {
    if (_shutDown) return;
    NSString *name = nil;
    try {
        pfc::string8 n;
        if (playlist_manager::get()->playlist_get_name(playlist, n)) name = SVToNS(n.c_str());
    } catch (...) {}
    if (name.length == 0) return;
    [self invalidatePlaylistNamed:name];
    const BOOL schedule = _changedNames.count == 0;
    [_changedNames addObject:name];
    if (!schedule) return;
    dispatch_async(dispatch_get_main_queue(), ^{   // once per runloop turn
        NSArray<NSString *> *names = self->_changedNames.array;
        [self->_changedNames removeAllObjects];
        if (self->_shutDown) return;
        for (NSString *n in names)
            [[NSNotificationCenter defaultCenter] postNotificationName:SVPlaylistMosaicDidChangeNotification
                                                                object:self userInfo:@{@"name": n}];
    });
}

#pragma mark Mosaics

- (void)invalidatePlaylistNamed:(NSString *)name {
    NSMutableSet *keys = _keysByPlaylist[name];
    for (NSString *k in keys) [_mosaicCache removeObjectForKey:k];
    [_keysByPlaylist removeObjectForKey:name];
    [_shortcuts removeObjectForKey:name];
    _generations[name] = @([_generations[name] unsignedIntegerValue] + 1);
}

- (void)rememberShortcut:(NSString *)shortcutKey fullKey:(nullable NSString *)fullKey name:(NSString *)name {
    if (!shortcutKey) return;
    NSMutableDictionary *d = _shortcuts[name];
    if (!d) { d = [NSMutableDictionary dictionary]; _shortcuts[name] = d; }
    d[shortcutKey] = fullKey ? (id)[fullKey copy] : (id)[NSNull null];
}

- (void)mosaicForPlaylistNamed:(NSString *)name size:(CGFloat)points
                    completion:(void (^)(NSImage * _Nullable))completion {
    // Main thread: only cheap work (resolve, shortcut check, item snapshot).
    if (_shutDown) { completion(nil); return; }
    [self ensureObserver];
    metadb_handle_list items;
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
        // Generation in the key: a request made after an invalidation never joins an older scan.
        NSString *pendingKey = [NSString stringWithFormat:@"ms:%@|%@|g%lu", name, shortcutKey,
                                (unsigned long)[_generations[name] unsignedIntegerValue]];
        NSMutableArray *waiters = _pending[pendingKey];
        if (waiters) { [waiters addObject:[completion copy]]; return; }
        playlist_manager::get()->playlist_get_all_items(idx, items);
        if (items.get_count() == 0) { completion(nil); return; }
        if (_albumScript.is_empty()) {
            titleformat_compiler::get()->compile_safe_ex(_albumScript, "%album artist%|%album%");
        }
        _pending[pendingKey] = [NSMutableArray arrayWithObject:[completion copy]];
    } catch (...) { completion(nil); return; }

    const NSUInteger gen = [_generations[name] unsignedIntegerValue];
    NSString *pendingKey = [NSString stringWithFormat:@"ms:%@|%@|g%lu", name, shortcutKey, (unsigned long)gen];
    titleformat_object::ptr script = _albumScript;
    const size_t total = items.get_count();
    const size_t n = std::min<size_t>(total, kMaxScanItems);
    auto snapshot = std::make_shared<std::vector<metadb_handle_ptr>>();
    snapshot->reserve(n);
    for (size_t i = 0; i < n; ++i) snapshot->push_back(items[i]);

    NSCache<NSString *, NSImage *> *mosaicCache = _mosaicCache;
    [_mosaicQueue addOperationWithBlock:^{
        if (g_coverShutDown.load()) return;   // after on_quit: never touch foobar (-shutdown cleared _pending)
        NSImage *mosaic = nil;
        NSString *fullKey = nil;
        try {
            std::vector<std::string> keys;
            keys.reserve(n);
            pfc::string8 out;
            for (size_t i = 0; i < n; ++i) {
                out.reset();
                (*snapshot)[i]->format_title(nullptr, out, script, nullptr);
                keys.emplace_back(out.c_str());
            }
            std::vector<size_t> picks = playlistpage::mosaicPicks(keys);
            if (!picks.empty()) {
                NSMutableString *cacheKey = [NSMutableString stringWithFormat:@"m:%@|%u|%g", name, (unsigned)total, points];
                std::vector<metadb_handle_ptr> handles;
                for (size_t p : picks) {
                    const metadb_handle_ptr &h = (*snapshot)[p];
                    handles.push_back(h);
                    [cacheKey appendFormat:@"|%s#%u", h->get_path(), (unsigned)h->get_subsong_index()];
                }
                fullKey = [cacheKey copy];
                mosaic = [mosaicCache objectForKey:fullKey];
                if (!mosaic) {
                    NSMutableArray<NSImage *> *covers = [NSMutableArray array];
                    for (const auto &h : handles) {
                        NSImage *img = SVLoadCover(h, points * 2);
                        if (img) [covers addObject:img];
                    }
                    mosaic = SVComposeMosaic(covers, points);
                }
            }
        } catch (...) { mosaic = nil; }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (mosaic && fullKey) {
                [self->_mosaicCache setObject:mosaic forKey:fullKey];
                NSMutableSet *set = self->_keysByPlaylist[name];
                if (!set) { set = [NSMutableSet set]; self->_keysByPlaylist[name] = set; }
                [set addObject:fullKey];
            }
            if ([self->_generations[name] unsignedIntegerValue] == gen) {
                [self rememberShortcut:shortcutKey fullKey:(mosaic ? fullKey : nil) name:name];
            }
            NSArray *cbs = self->_pending[pendingKey];
            [self->_pending removeObjectForKey:pendingKey];
            for (void (^cb)(NSImage *) in cbs) cb(mosaic);
        });
    }];
}

#pragma mark Thumbnails

- (NSUInteger)thumbnailForHandle:(metadb_handle_ptr)handle albumKey:(nullable NSString *)albumKey size:(CGFloat)points
                      completion:(void (^)(NSImage * _Nullable))completion {
    if (handle.is_empty() || _shutDown) { completion(nil); return 0; }
    NSString *key = albumKey.length
        ? [NSString stringWithFormat:@"t:%@|%g", albumKey, points]
        : [NSString stringWithFormat:@"t:%s#%u|%g", handle->get_path(), (unsigned)handle->get_subsong_index(), points];
    NSImage *cached = [_thumbCache objectForKey:key];
    if (cached) { completion(cached); return 0; }
    if ([_thumbMisses objectForKey:key]) { completion(nil); return 0; }

    const NSUInteger token = ++_thumbToken;
    SVThumbnailRequest *req = _thumbRequests[key];
    if (!req) {
        req = [[SVThumbnailRequest alloc] init];
        req->handle = handle;
        req->points = points;
        req->waiters = [NSMutableDictionary dictionary];
        _thumbRequests[key] = req;
    }
    req->waiters[@(token)] = [completion copy];
    _thumbTokenKeys[@(token)] = key;
    if (!req->started) {   // newest wanted first
        [_thumbStack removeObject:key];
        [_thumbStack addObject:key];
        [self pumpThumbnails];
    }
    return token;
}

- (void)cancelThumbnailRequest:(NSUInteger)token {
    if (token == 0) return;
    NSString *key = _thumbTokenKeys[@(token)];
    if (!key) return;
    [_thumbTokenKeys removeObjectForKey:@(token)];
    SVThumbnailRequest *req = _thumbRequests[key];
    if (!req) return;
    [req->waiters removeObjectForKey:@(token)];
    // Nobody wants a key that has not started: never load it. A started load still fills the cache.
    if (req->waiters.count == 0 && !req->started) {
        [_thumbRequests removeObjectForKey:key];
        [_thumbStack removeObject:key];
    }
}

- (void)pumpThumbnails {
    while (_thumbsInFlight < kMaxThumbLoads && _thumbStack.count > 0 && !_shutDown) {
        NSString *key = _thumbStack.lastObject;
        [_thumbStack removeLastObject];
        SVThumbnailRequest *req = _thumbRequests[key];
        if (!req || req->started) continue;
        if (req->waiters.count == 0) { [_thumbRequests removeObjectForKey:key]; continue; }
        req->started = YES;
        _thumbsInFlight++;
        const metadb_handle_ptr handle = req->handle;
        const CGFloat points = req->points;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSImage *img = SVLoadCover(handle, points * 2);
            NSImage *out = img ? SVComposeMosaic(@[img], points) : nil;
            dispatch_async(dispatch_get_main_queue(), ^{ [self finishThumbnail:key image:out]; });
        });
    }
}

- (void)finishThumbnail:(NSString *)key image:(nullable NSImage *)image {
    if (_thumbsInFlight > 0) _thumbsInFlight--;
    if (_shutDown) return;
    if (image) [_thumbCache setObject:image forKey:key];
    else [_thumbMisses setObject:[NSNull null] forKey:key];
    SVThumbnailRequest *req = _thumbRequests[key];
    [_thumbRequests removeObjectForKey:key];
    NSDictionary<NSNumber *, void (^)(NSImage *)> *waiters = req ? [req->waiters copy] : nil;
    for (NSNumber *token in waiters) [_thumbTokenKeys removeObjectForKey:token];
    for (NSNumber *token in waiters) waiters[token](image);
    [self pumpThumbnails];
}

@end
