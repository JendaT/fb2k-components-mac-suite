//
//  AlbumArtCache.mm
//  foo_simplaylist_mac
//

#import "AlbumArtCache.h"
#include "ArtNegatives.h"
#include "ArtPathPolicy.h"
#include "OpenPathTimers.h"
#include "ShutdownGate.h"

using simplaylist::art::ArtAnswer;

namespace {

// For the manager calls, whose catches already take the same way out as an abort.
inline void throwIfHostShuttingDown() {
    if (simplaylist::hostIsShuttingDown()) throw foobar2000_io::exception_aborted();
}

// What the host said, and the source's own bytes if it had an image.
struct ArtFetch {
    ArtAnswer answer;
    NSData *bytes;
};

ArtFetch artFetchAnswer(ArtAnswer answer) {
    return ArtFetch{answer, nil};
}

// Seconds for ArtNegatives, which only go forward.
inline double artClockNow() {
    return [NSProcessInfo processInfo].systemUptime;
}

// Keys come from stringWithUTF8String:, so they always have a UTF-8 form.
inline std::string artNegativeKey(NSString *key) {
    const char *utf8 = key.UTF8String;
    return utf8 ? utf8 : "";
}

// album_art_manager_v2, which handles all fb2k path schemes natively, including mac-volume://UUID
// for external volumes, and searches both embedded art and companion files (cover.jpg etc.).
//
// Bleed-through guard: the manager can fall back to library-wide stubs that return art from
// unrelated tracks. We prevent this by checking that query_paths() reports a source in the same
// directory as the track. Embedded art (no external path) is always accepted.
//
// Which exception came back is the answer. Only a real no-art answer may end up as a negative: an
// unreachable volume or a read error says nothing about the art, and plain exception_io_not_found
// isn't one of the album art exceptions.
ArtFetch fetchArtFromHost(const metadb_handle_ptr &handle, abort_callback &abort) {
    @try {
        if (!handle.is_valid() || simplaylist::hostIsShuttingDown()) return artFetchAnswer(ArtAnswer::Failed);
        const char *rawPath = handle->get_path();
        if (!rawPath) return artFetchAnswer(ArtAnswer::Failed);
        try {
            throwIfHostShuttingDown();
            auto mgr = album_art_manager_v2::get();
            metadb_handle_list handleList;
            handleList.add_item(handle);
            pfc::list_t<GUID> artIds;
            artIds.add_item(album_art_ids::cover_front);

            throwIfHostShuttingDown();
            album_art_extractor_instance_v2::ptr instance = mgr->open(handleList, artIds, abort);

            bool accepted = true;
            try {
                throwIfHostShuttingDown();
                album_art_path_list::ptr paths = instance->query_paths(album_art_ids::cover_front, abort);
                // Empty path list: embedded art, no bleed-through risk.
                if (paths.is_valid() && paths->get_count() > 0) {
                    accepted = false;
                    for (t_size i = 0; i < paths->get_count(); i++) {
                        if (simplaylist::art::isInsideDirectory(paths->get_path(i), rawPath)) {
                            accepted = true;
                            break;
                        }
                    }
                }
            } catch (const foobar2000_io::exception_aborted &) {
                throw;
            } catch (...) {
                accepted = true;  // query_paths unavailable: be permissive
            }
            if (!accepted) return artFetchAnswer(ArtAnswer::NotFound);

            throwIfHostShuttingDown();
            album_art_data::ptr data = instance->query(album_art_ids::cover_front, abort);
            if (!data.is_valid() || data->size() == 0) return artFetchAnswer(ArtAnswer::NotFound);
            return ArtFetch{ArtAnswer::Image, [NSData dataWithBytes:data->data() length:data->size()]};
        } catch (const foobar2000_io::exception_aborted &) {
            return artFetchAnswer(ArtAnswer::Aborted);
        } catch (const exception_album_art_not_found &) {
            return artFetchAnswer(ArtAnswer::NotFound);
        } catch (const exception_album_art_unsupported_entry &) {
            return artFetchAnswer(ArtAnswer::NotFound);
        } catch (const exception_album_art_unsupported_format &) {
            return artFetchAnswer(ArtAnswer::NotFound);
        } catch (...) {
            return artFetchAnswer(ArtAnswer::Failed);
        }
    } @catch (NSException *exception) {
        if (!simplaylist::hostIsShuttingDown()) {
            FB2K_console_formatter() << "[SimPlaylist] Album art SDK error: " << (exception.reason.UTF8String ?: "unknown");
        }
        return artFetchAnswer(ArtAnswer::Failed);
    }
}

// Whether a not-found can be believed. A throw means no, as a volume that's away may answer in any
// number of ways. The one exception is no filesystem for the scheme at all, as with tidal:// or
// mixcloud://: there's no volume there to come back, so the answer stands.
bool trackIsReachable(const metadb_handle_ptr &handle, abort_callback &abort) {
    try {
        return foobar2000_io::filesystem::g_exists(handle->get_path(), abort);
    } catch (const foobar2000_io::exception_io_no_handler_for_path &) {
        return true;
    } catch (...) {
        return false;
    }
}

}  // namespace

@interface AlbumArtCache ()
// Strong image storage — no surprise evictions unlike NSCache
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSImage *> *imageStore;
@property (nonatomic, strong) NSMutableArray<NSString *> *imageKeyOrder;  // Insertion order, oldest first (FIFO eviction; hits do not refresh recency)
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *imageBytes;  // Per-key decoded size, for the byte budget
@property (nonatomic, assign) NSUInteger imageStoreBytes;  // Running sum of imageBytes

@property (nonatomic, strong) NSOperationQueue *loadQueue;
@property (nonatomic, strong) NSMutableSet<NSString *> *pendingLoads;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray *> *pendingCompletions;
@property (nonatomic, strong) NSLock *pendingLock;

// Passed to the album art manager and aborted at shutdown, so a load held up on a
// network mount comes back early. Never deleted: a worker that outlasts on_quit's
// wait can still be inside a host call that reads it.
@property (nonatomic, assign) abort_callback_impl *artAbort;
@end

@implementation AlbumArtCache {
    // The abort's place in the shutdown gate. Taken with the cache, as the gate has
    // closed by the time the abort is sent, and given up once the abort has returned.
    std::shared_ptr<simplaylist::ShutdownGate::Entry> _abortPlace;

    // Both under pendingLock. Tracks with no image to draw, and those waiting to try again. The
    // generation moves on when they're cleared: a load begun before that knows what it knows from
    // before the mount, so it doesn't get to put its key straight back.
    simplaylist::art::ArtNegatives _negatives;
    uint64_t _negativesGeneration;
}

static NSImage *_placeholderImage = nil;
static AlbumArtCache *g_sharedCache = nil;

+ (instancetype)sharedCache {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        g_sharedCache = [[AlbumArtCache alloc] init];
    });
    return g_sharedCache;
}

+ (void)stopLoadsForHostShutdown {
    // Nil if nothing has asked for art, and then there's nothing to stop.
    AlbumArtCache *cache = g_sharedCache;
    if (!cache) return;

    [cache->_pendingLock lock];
    // cancelAllOperations autoreleases its list of the operations, and that keeps
    // their blocks, and so their tickets, alive. on_quit's wait runs in this thread's
    // pool, so without this one it would run out every time a load was queued.
    // Tests/ShutdownGateTests.mm shows it.
    @autoreleasepool {
        [cache->_loadQueue cancelAllOperations];
    }
    [cache->_pendingLoads removeAllObjects];
    [cache->_pendingCompletions removeAllObjects];
    [cache->_pendingLock unlock];

    // abort() runs the on_abort notifications of whoever registered, synchronously and
    // under the object's mutex, and who that is can't be read from here. On main, one
    // that blocked would hang quit ahead of the timed wait. Off main, the wait bounds it
    // and covers it, through the place this block owns. on_quit needs nothing from the
    // call before the wait starts: its saves and callback removals don't use art, and
    // a load that comes back early is exactly what the wait is there to see.
    abort_callback_impl *artAbort = cache->_artAbort;
    auto place = std::move(cache->_abortPlace);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        (void)place;
        // A libdispatch block is not exception-transparent.
        try {
            artAbort->abort();
        } catch (...) {
        }
    });
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _imageStore = [NSMutableDictionary dictionary];
        _imageKeyOrder = [NSMutableArray array];
        _imageBytes = [NSMutableDictionary dictionary];
        _imageStoreBytes = 0;
        _maxImageCount = 1000;
        _maxImageBytes = 256 * 1024 * 1024;

        _loadQueue = [[NSOperationQueue alloc] init];
        _loadQueue.maxConcurrentOperationCount = 4;
        _loadQueue.qualityOfService = NSQualityOfServiceUserInitiated;

        _pendingLoads = [NSMutableSet set];
        _pendingCompletions = [NSMutableDictionary dictionary];
        _pendingLock = [[NSLock alloc] init];

        _artAbort = new abort_callback_impl();
        _abortPlace = std::make_shared<simplaylist::ShutdownGate::Entry>(simplaylist::hostShutdownGate());

        // When a volume mounts, forget what's known about missing art, so that cover
        // art that was missed because the drive wasn't ready (e.g. at startup) is
        // retried on the next draw cycle.
        [[[NSWorkspace sharedWorkspace] notificationCenter]
            addObserver:self
               selector:@selector(volumeDidMount:)
                   name:NSWorkspaceDidMountNotification
                 object:nil];
    }
    return self;
}

+ (NSImage *)placeholderImage {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // Create a simple placeholder with music note icon
        NSSize size = NSMakeSize(128, 128);
        _placeholderImage = [NSImage imageWithSize:size flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
            // Background
            [[NSColor colorWithWhite:0.2 alpha:1.0] setFill];
            NSRectFill(dstRect);

            // Draw music note symbol
            NSString *musicNote = @"\u266B";
            NSDictionary *attrs = @{
                NSFontAttributeName: [NSFont systemFontOfSize:48 weight:NSFontWeightLight],
                NSForegroundColorAttributeName: [NSColor colorWithWhite:0.5 alpha:1.0]
            };
            NSSize textSize = [musicNote sizeWithAttributes:attrs];
            NSPoint point = NSMakePoint((dstRect.size.width - textSize.width) / 2,
                                        (dstRect.size.height - textSize.height) / 2);
            [musicNote drawAtPoint:point withAttributes:attrs];
            return YES;
        }];
    });
    return _placeholderImage;
}

- (nullable NSImage *)cachedImageForKey:(NSString *)key {
    // dispatch_assert_queue, not NSAssert: assertions are compiled out in
    // Release, and the image store has no lock behind the convention.
    dispatch_assert_queue(dispatch_get_main_queue());
    return _imageStore[key];
}

- (BOOL)isLoadingKey:(NSString *)key {
    [_pendingLock lock];
    BOOL loading = [_pendingLoads containsObject:key];
    [_pendingLock unlock];
    return loading;
}

- (BOOL)hasNoImageForKey:(NSString *)key {
    const std::string negativeKey = artNegativeKey(key);
    const double now = artClockNow();
    [_pendingLock lock];
    BOOL noImage = _negatives.hasNoImage(negativeKey, now);
    [_pendingLock unlock];
    return noImage;
}

// Decoded footprint of an image: 4 bytes per pixel at its largest
// representation. Art is downscaled to 512 px on load, so this is ~1 MB at
// worst — but the count cap alone would still allow ~1 GB resident.
static NSUInteger EstimatedImageBytes(NSImage *image) {
    NSUInteger widest = 0;
    NSUInteger tallest = 0;
    for (NSImageRep *rep in image.representations) {
        widest = MAX(widest, (NSUInteger)MAX(rep.pixelsWide, 0));
        tallest = MAX(tallest, (NSUInteger)MAX(rep.pixelsHigh, 0));
    }
    if (widest == 0 || tallest == 0) {
        // Vector or size-only representation: fall back to the logical size.
        widest = (NSUInteger)MAX(image.size.width, 1.0);
        tallest = (NSUInteger)MAX(image.size.height, 1.0);
    }
    return widest * tallest * 4;
}

// Insert image into store with FIFO eviction, bounded by BOTH maxImageCount and
// maxImageBytes. Eviction happens only here, on insert — never behind a
// caller's back, which is why this is a plain dictionary and not an NSCache
// (a surprise eviction would blank art that is currently on screen).
// Must be called on main thread (imageStore/imageKeyOrder are main-thread-only).
// Returns NO when the image was rejected: the caller must then record the key as having
// none, or the next draw pass finds it neither cached nor known-bad and decodes it again.
- (BOOL)storeImage:(NSImage *)image forKey:(NSString *)key {
    dispatch_assert_queue(dispatch_get_main_queue());
    if (_imageStore[key]) {
        // Already stored — a re-store counts as a fresh insertion, so move the
        // key to the end of the eviction order (plain cache hits do not).
        [_imageKeyOrder removeObject:key];
        [_imageKeyOrder addObject:key];
        return YES;
    }

    NSUInteger bytes = EstimatedImageBytes(image);

    // One image big enough to need a quarter of the budget would evict most of
    // the cache to make room for itself. Unreachable while loads are downscaled
    // to 512 px (~1 MB); this keeps that an assumption, not a load-bearing one.
    if (bytes > _maxImageBytes / 4) return NO;

    // Work out how many of the oldest entries have to go for both budgets to
    // fit, then remove them in one pass so the order array is compacted once.
    NSUInteger evictCount = 0;
    NSUInteger reclaimed = 0;
    if (_imageKeyOrder.count >= _maxImageCount) {
        evictCount = MAX((NSUInteger)1, _maxImageCount / 10);
        evictCount = MIN(evictCount, _imageKeyOrder.count);
        for (NSUInteger i = 0; i < evictCount; i++) {
            reclaimed += [_imageBytes[_imageKeyOrder[i]] unsignedIntegerValue];
        }
    }
    while (evictCount < _imageKeyOrder.count &&
           (_imageStoreBytes - reclaimed) + bytes > _maxImageBytes) {
        reclaimed += [_imageBytes[_imageKeyOrder[evictCount]] unsignedIntegerValue];
        evictCount++;
    }

    if (evictCount > 0) {
        for (NSUInteger i = 0; i < evictCount; i++) {
            NSString *evictKey = _imageKeyOrder[i];
            [_imageStore removeObjectForKey:evictKey];
            [_imageBytes removeObjectForKey:evictKey];
        }
        [_imageKeyOrder removeObjectsInRange:NSMakeRange(0, evictCount)];
        _imageStoreBytes -= reclaimed;
    }

    _imageStore[key] = image;
    _imageBytes[key] = @(bytes);
    [_imageKeyOrder addObject:key];
    _imageStoreBytes += bytes;
    return YES;
}

- (void)loadImageForKey:(NSString *)key
                 handle:(metadb_handle_ptr)handle
             completion:(void (^)(NSImage * _Nullable image))completion {
    dispatch_assert_queue(dispatch_get_main_queue());

    if (simplaylist::hostIsShuttingDown()) return;

    // Check image store first (strong references — no surprise eviction)
    NSImage *cached = _imageStore[key];
    if (cached) {
        if (completion) {
            completion(cached);
        }
        return;
    }

    // Check if we already know there's no image for this key, or are waiting to try again
    const std::string negativeKey = artNegativeKey(key);
    const double now = artClockNow();
    [_pendingLock lock];
    if (_negatives.hasNoImage(negativeKey, now)) {
        [_pendingLock unlock];
        if (completion) {
            completion(nil);
        }
        return;
    }

    // Check if already loading
    if ([_pendingLoads containsObject:key]) {
        // Add completion to pending list
        if (completion) {
            NSMutableArray *completions = _pendingCompletions[key];
            if (!completions) {
                completions = [NSMutableArray array];
                _pendingCompletions[key] = completions;
            }
            [completions addObject:[completion copy]];
        }
        [_pendingLock unlock];
        return;
    }

    // Mark as loading
    SPL_MARK(art_req);
    [_pendingLoads addObject:key];
    if (completion) {
        _pendingCompletions[key] = [NSMutableArray arrayWithObject:[completion copy]];
    }
    const uint64_t generation = _negativesGeneration;

    [_pendingLock unlock];

    // Holds the handle for the block, and the load's place in the shutdown gate
    auto ticket = std::make_shared<simplaylist::GateHeld<metadb_handle_ptr>>(simplaylist::hostShutdownGate(), handle);
    NSString *keyCopy = [key copy];

    // Add to load queue - process entirely on background thread
    // addOperationWithBlock: autoreleases the operation on this thread, which keeps
    // the block and its ticket alive until the pool ends, however soon it finishes.
    // The pool here ends it now, so a load can't hold up on_quit's wait that way.
    @autoreleasepool {
    [_loadQueue addOperationWithBlock:^{
        @autoreleasepool {
        SPL_MARK(art_op);
        if (simplaylist::hostIsShuttingDown()) return;
        const metadb_handle_ptr &handleCopy = ticket->value();
        abort_callback &artAbort = *self->_artAbort;

        // First try: look for cover image files in the same directory (fast, no SDK needed)
        NSImage *image = [self imageFromCoverFileBesideTrack:handleCopy];
        ArtAnswer answer = ArtAnswer::Image;

        // Second try: album_art_manager_v2
        if (!image) {
            SPL_BEGIN(art_mgr);
            const ArtFetch fetch = fetchArtFromHost(handleCopy, artAbort);
            answer = fetch.answer;
            if (fetch.bytes) {
                image = [self renderArtData:fetch.bytes];
                // An image nothing can decode is the same as none.
                if (!image) answer = ArtAnswer::NotFound;
            }
            SPL_END(art_mgr, image ? 1 : 0);
        }

        if (simplaylist::hostIsShuttingDown()) return;

        const bool reachable = answer != ArtAnswer::NotFound || trackIsReachable(handleCopy, artAbort);

        if (simplaylist::hostIsShuttingDown()) return;

        // Update cache and call completions on main thread
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            // A hop queued before on_quit runs after it. The panels are on their
            // way out, and no completion goes to them.
            if (simplaylist::hostIsShuttingDown()) return;

            SPL_MARK(art_done, image ? 1 : 0);
            const double doneAt = artClockNow();
            [strongSelf->_pendingLock lock];
            [strongSelf->_pendingLoads removeObject:keyCopy];
            NSArray *completions = [strongSelf->_pendingCompletions[keyCopy] copy];
            [strongSelf->_pendingCompletions removeObjectForKey:keyCopy];

            BOOL stored = image && [strongSelf storeImage:image forKey:keyCopy];
            if (generation == strongSelf->_negativesGeneration) {
                // A rejected image (too large for the byte budget) must be remembered
                // like a missing one, or every redraw re-decodes it.
                const bool rejected = image && !stored;
                strongSelf->_negatives.record(artNegativeKey(keyCopy), rejected ? ArtAnswer::NotFound : answer,
                                              rejected || reachable, doneAt);
            }
            [strongSelf->_pendingLock unlock];

            for (void (^block)(NSImage *) in completions) {
                block(image);
            }
        });
        } // @autoreleasepool
    }];
    } // @autoreleasepool
}

// The first cover file beside the track that renders, or nil. Only for paths macOS can open itself:
// a mac-volume:// path has no POSIX form here.
- (nullable NSImage *)imageFromCoverFileBesideTrack:(const metadb_handle_ptr &)handle {
    NSImage *image = nil;
    @try {
        if (!handle.is_valid()) return nil;
        const char *path = handle->get_path();
        if (!path) return nil;

        const std::string posixPath = simplaylist::art::normalizePath(path);
        NSString *filePath = posixPath.empty() ? nil : [NSString stringWithUTF8String:posixPath.c_str()];
        NSString *directory = [[filePath stringByDeletingLastPathComponent] stringByResolvingSymlinksInPath];
        NSFileManager *fm = [NSFileManager defaultManager];
        if (directory.length == 0 || ![fm fileExistsAtPath:directory]) return nil;

        pfc::string8 albumStr, artistStr;
        try {
            throwIfHostShuttingDown();
            metadb_info_container::ptr infoContainer;
            if (handle->get_info_ref(infoContainer) && infoContainer.is_valid()) {
                const file_info &fi = infoContainer->info();
                const char *album = fi.meta_get("ALBUM", 0);
                if (album) albumStr = album;
                const char *artist = fi.meta_get("ARTIST", 0);
                if (artist) artistStr = artist;
            }
        } catch (...) {}

        for (const std::string &candidate : simplaylist::art::candidateNames(albumStr.get_ptr(), artistStr.get_ptr())) {
            // Not a host call, but each check can be slow on a
            // network mount, and on_quit is waiting for this.
            if (simplaylist::hostIsShuttingDown()) break;
            // nil on invalid UTF-8 in a tag
            NSString *name = [NSString stringWithUTF8String:candidate.c_str()];
            if (!name) continue;
            NSString *coverPath = [directory stringByAppendingPathComponent:name];
            if (![fm fileExistsAtPath:coverPath]) continue;
            NSData *bytes = [NSData dataWithContentsOfFile:coverPath];
            // A file that can't be read or rendered: keep trying the remaining
            // candidate names rather than giving up on the directory because of it.
            image = bytes ? [self renderArtData:bytes] : nil;
            if (image) break;
        }
    } @catch (NSException *exception) {
        if (!simplaylist::hostIsShuttingDown()) {
            FB2K_console_formatter() << "[SimPlaylist] Album art file load error: " << (exception.reason.UTF8String ?: "unknown");
        }
    }
    return image;
}

// The bytes of an image file, decoded and at most 512 px, or nil if they can't be rendered.
- (nullable NSImage *)renderArtData:(NSData *)bytes {
    @try {
        NSImage *source = [[NSImage alloc] initWithData:bytes];
        return source ? [self resizeImage:source toMaxSize:512] : nil;
    } @catch (NSException *exception) {
        if (!simplaylist::hostIsShuttingDown()) {
            FB2K_console_formatter() << "[SimPlaylist] Album art decode error: " << (exception.reason.UTF8String ?: "unknown");
        }
        return nil;
    }
}

// Pixel dimensions of the largest representation, or NSZeroSize if none of the
// representations report usable pixel counts.
//
// NSImage.size is in *points*: it is the pixel count divided by the DPI recorded
// in the file's metadata. A cover with huge pixel dimensions and an absurd DPI
// therefore reports a sub-pixel size, which used to produce a zero-size resize
// target and send the full-resolution image onward — precisely the case the
// byte budget exists to prevent. Pixels are the quantity that determines both
// the decode cost and the resident bytes, so scale against them.
static NSSize LargestPixelSize(NSImage *image) {
    NSSize best = NSZeroSize;
    for (NSImageRep *rep in image.representations) {
        if (rep.pixelsWide <= 0 || rep.pixelsHigh <= 0) continue;  // vector rep
        if ((CGFloat)rep.pixelsWide * rep.pixelsHigh > best.width * best.height) {
            best = NSMakeSize(rep.pixelsWide, rep.pixelsHigh);
        }
    }
    return best;
}

// Returns nil when the image cannot be rendered. Every failure path here fails
// *closed*: returning the source image instead would hand back a
// full-resolution decode that the caller believes is capped at maxSize, which
// defeats the cache's byte budget. The callers already treat nil as "no art".
- (nullable NSImage *)resizeImage:(NSImage *)sourceImage toMaxSize:(CGFloat)maxSize {
    NSSize originalSize = LargestPixelSize(sourceImage);
    if (originalSize.width <= 0 || originalSize.height <= 0) {
        // No bitmap representation reported pixel dimensions. Fall back to the
        // point size so genuine vector art (rare for cover art) still renders.
        originalSize = sourceImage.size;
    }
    if (originalSize.width <= 0 || originalSize.height <= 0) {
        return nil;  // Degenerate metadata — nothing sane to render
    }
    // Always render into a fresh bitmap rep, even when no downscale is needed,
    // so the JPEG/PNG decode cost is paid here on the load queue instead of on
    // the main thread at first draw.
    CGFloat scale = MIN(1.0, MIN(maxSize / originalSize.width, maxSize / originalSize.height));

    NSSize newSize = NSMakeSize(MAX(1.0, round(originalSize.width * scale)),
                                MAX(1.0, round(originalSize.height * scale)));

    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:(NSInteger)newSize.width
                      pixelsHigh:(NSInteger)newSize.height
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace
                     bytesPerRow:0
                    bitsPerPixel:0];
    // Allocation can fail on hostile/huge decoded images; passing nil onward
    // would raise on a background queue thread.
    if (!rep) return nil;
    rep.size = newSize;

    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    if (!ctx) {
        [NSGraphicsContext restoreGraphicsState];
        return nil;
    }
    [NSGraphicsContext setCurrentContext:ctx];
    ctx.imageInterpolation = NSImageInterpolationHigh;
    [sourceImage drawInRect:NSMakeRect(0, 0, newSize.width, newSize.height)
                   fromRect:NSZeroRect
                  operation:NSCompositingOperationSourceOver
                   fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];

    NSImage *resizedImage = [[NSImage alloc] initWithSize:newSize];
    [resizedImage addRepresentation:rep];
    return resizedImage;
}

// Called on the main thread by NSWorkspace when a volume finishes mounting.
// Forgets every key with no image, whatever volume it's on, so that cover art that
// failed to load at startup (drive not yet ready) is retried on the next draw cycle
// instead of staying missing for the session. There's no telling which keys a mount
// concerns: foobar2000's mac-volume:// UUIDs match nothing macOS reports (see
// docs/VOLUME_UUID_ISSUE.md). Only what's drawn gets asked again.
- (void)volumeDidMount:(NSNotification *)notification {
    [_pendingLock lock];
    const size_t cleared = _negatives.clear();
    _negativesGeneration++;
    [_pendingLock unlock];

    if (cleared > 0) {
        FB2K_console_formatter() << "[SimPlaylist] A volume mounted: cleared " << (int)cleared
            << " missing art key(s); cover art will be retried.";
    }
}

- (void)clearCache {
    dispatch_assert_queue(dispatch_get_main_queue());
    [_imageStore removeAllObjects];
    [_imageKeyOrder removeAllObjects];
    [_imageBytes removeAllObjects];
    _imageStoreBytes = 0;

    [_pendingLock lock];
    // As in stopLoadsForHostShutdown: the list this autoreleases holds the tickets.
    @autoreleasepool {
        [_loadQueue cancelAllOperations];
    }
    [_pendingLoads removeAllObjects];
    [_pendingCompletions removeAllObjects];
    _negatives.clear();
    _negativesGeneration++;
    [_pendingLock unlock];
}

@end

#if SIMPLAYLIST_PROBE
@implementation AlbumArtCache (OpenPathProbe)

- (NSUInteger)probePendingLoadCount {
    [self.pendingLock lock];
    const NSUInteger count = self.pendingLoads.count;
    [self.pendingLock unlock];
    return count;
}

@end
#endif  // SIMPLAYLIST_PROBE
