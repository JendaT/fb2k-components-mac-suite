//
//  AlbumArtCache.mm
//  foo_simplaylist_mac
//

#import "AlbumArtCache.h"
#include <memory>
#include <string>
#include <unordered_map>
#include "ArtBudget.h"
#include "ArtNegatives.h"
#include "ArtPathPolicy.h"
#include "OpenPathTimers.h"
#include "ShutdownGate.h"
#import "SimPlaylistNotifications.h"

using simplaylist::art::ArtAnswer;
using simplaylist::art::ArtTier;

namespace {

using ArtQueue = simplaylist::art::ArtRequestQueue<metadb_handle_ptr>;

// How many covers load at once.
constexpr NSInteger kMaxRunningLoads = 4;

// The longest change walked, on main, at about 1 ms for this many. Over this it's a retag of a library
// or a rescan, and what's in memory can wait for the next launch.
constexpr t_size kMaxChangedTracksWalked = 2000;

// What a load holds for its length, in its place in the shutdown gate: the track, and an abort of its
// own. That goes out when no panel wants the art any more, and at quit. The worker's block owns this,
// so a worker stuck in a host call still has the abort it's reading.
struct ArtLoad {
    metadb_handle_ptr handle;
    abort_callback_impl abort;

    explicit ArtLoad(const metadb_handle_ptr &track) : handle(track) {}
};
using ArtTicket = simplaylist::GateHeld<ArtLoad>;

// A load that's out, as main knows it. Weak: only the block owns the ticket, and a hop back to main
// never holds one.
struct RunningLoad {
    uint64_t id;
    std::weak_ptr<ArtTicket> ticket;
    // Its track changed after it started, so what it read can't land. It comes back as an aborted load
    // does, and whoever still wants the key gets a new one.
    bool trackChanged = false;
};

// abort() runs the on_abort notifications of whoever registered, synchronously and under the object's
// mutex, and who that is can't be read from here. On main, one that blocked would hold the panel up,
// and at quit hang it ahead of the timed wait. Off main, the wait bounds it and covers it, through the
// places this block owns. on_quit needs nothing from the call before the wait starts: its saves and
// callback removals don't use art, and a load that comes back early is exactly what the wait is there
// to see.
void sendAborts(std::vector<std::shared_ptr<ArtTicket>> tickets) {
    if (tickets.empty()) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        for (const std::shared_ptr<ArtTicket> &ticket : tickets) {
            // A libdispatch block is not exception-transparent.
            try {
                ticket->value().abort.abort();
            } catch (...) {
            }
        }
    });
}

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
            abort.check();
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
@property (nonatomic, strong) NSOperationQueue *loadQueue;
@end

@implementation AlbumArtCache {
    // Strong, and by the budget: no surprise evictions, unlike NSCache, which could blank art that's
    // on screen. The two always hold the same keys.
    std::unordered_map<std::string, NSImage *> _imageStore;
    simplaylist::art::ArtBudget _budget;

    ArtQueue _queue;
    std::unordered_map<std::string, RunningLoad> _loads;
    uint64_t _nextLoadId;
    uint64_t _nextPanel;

    // Tracks with no image to draw, and those waiting to try again. The generation moves on when
    // they're cleared: a load begun before that knows what it knows from before the mount, so it
    // doesn't get to put its key straight back.
    simplaylist::art::ArtNegatives _negatives;
    uint64_t _generation;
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

    // cancelAllOperations autoreleases its list of the operations, and that keeps
    // their blocks, and so their tickets, alive. on_quit's wait runs in this thread's
    // pool, so without this one it would run out every time a load was queued.
    // Tests/ShutdownGateTests.mm shows it.
    @autoreleasepool {
        [cache->_loadQueue cancelAllOperations];
    }
    sendAborts([cache takeRunningTickets]);
    cache->_queue.clear();
}

+ (void)tracksDidChange:(metadb_handle_list_cref)tracks {
    // Nil if nothing has asked for art, and then nothing's held.
    AlbumArtCache *cache = g_sharedCache;
    if (!cache || tracks.get_count() == 0 || tracks.get_count() > kMaxChangedTracksWalked) return;
    auto changed = std::make_shared<metadb_handle_list>(tracks);
    dispatch_async(dispatch_get_main_queue(), ^{
        // A hop queued before on_quit runs after it, and nothing is announced then.
        if (simplaylist::hostIsShuttingDown()) return;
        [cache artIsOutOfDateForTracks:*changed];
    });
}

+ (void)removePanel:(uint64_t)panel {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self removePanel:panel];
        });
        return;
    }
    AlbumArtCache *cache = g_sharedCache;
    if (!cache || simplaylist::hostIsShuttingDown()) return;
    [cache abortLoadsOfKeys:cache->_queue.removePanel(panel)];
    [cache pumpLoads];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _loadQueue = [[NSOperationQueue alloc] init];
        _loadQueue.maxConcurrentOperationCount = kMaxRunningLoads;
        _loadQueue.qualityOfService = NSQualityOfServiceUserInitiated;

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

- (nullable NSImage *)cachedImageForKey:(const std::string &)key {
    // dispatch_assert_queue, not NSAssert: assertions are compiled out in
    // Release, and the image store has no lock behind the convention.
    dispatch_assert_queue(dispatch_get_main_queue());
    const auto found = _imageStore.find(key);
    if (found == _imageStore.end()) return nil;
    _budget.touch(key);
    return found->second;
}

- (BOOL)isKeyOutOfDate:(const std::string &)key {
    dispatch_assert_queue(dispatch_get_main_queue());
    return _budget.isOutOfDate(key);
}

- (nullable NSImage *)standInImageForPath:(const std::string &)path bucket:(int)bucket {
    for (const int other : simplaylist::art::artStandInBuckets(bucket)) {
        NSImage *image = [self cachedImageForKey:simplaylist::art::artBucketKey(path, other)];
        if (image) return image;
    }
    return nil;
}

- (BOOL)hasNoImageForPath:(const std::string &)path {
    dispatch_assert_queue(dispatch_get_main_queue());
    return _negatives.hasNoImage(path, artClockNow());
}

- (uint64_t)newPanel {
    dispatch_assert_queue(dispatch_get_main_queue());
    return ++_nextPanel;
}

- (BOOL)isKey:(const std::string &)key wantedByPanel:(uint64_t)panel {
    dispatch_assert_queue(dispatch_get_main_queue());
    return _queue.isWanted(panel, key);
}

- (void)setWantedVisible:(std::vector<ArtWant>)visible
                overscan:(std::vector<ArtWant>)overscan
                forPanel:(uint64_t)panel {
    dispatch_assert_queue(dispatch_get_main_queue());
    if (simplaylist::hostIsShuttingDown()) return;
    [self abortLoadsOfKeys:_queue.setWanted(panel, std::move(visible), std::move(overscan))];
    [self pumpLoads];
}

// Their loads have left every panel's lists. A load in a queue slot that hasn't run yet sees the
// abort when it does. One that has answered by now has no ticket left to lock.
- (void)abortLoadsOfKeys:(const std::vector<std::string> &)keys {
    std::vector<std::shared_ptr<ArtTicket>> tickets;
    for (const std::string &key : keys) {
        SPL_MARK(art_abort);
        const auto load = _loads.find(key);
        if (load == _loads.end()) continue;
        if (std::shared_ptr<ArtTicket> ticket = load->second.ticket.lock()) tickets.push_back(std::move(ticket));
    }
    sendAborts(std::move(tickets));
}

// Main forgets the loads that are out, and hands over what it takes to abort them.
- (std::vector<std::shared_ptr<ArtTicket>>)takeRunningTickets {
    std::vector<std::shared_ptr<ArtTicket>> tickets;
    for (const auto &load : _loads) {
        if (std::shared_ptr<ArtTicket> ticket = load.second.ticket.lock()) tickets.push_back(std::move(ticket));
    }
    _loads.clear();
    return tickets;
}

- (void)pumpLoads {
    while (_queue.startedCount() < (size_t)kMaxRunningLoads) {
        const std::optional<ArtQueue::Start> next = _queue.popNext();
        if (!next) return;
        [self startLoad:*next];
    }
}

// Nothing asks for a load here. Each panel's next draw finds a key out of date and not wanted, and makes
// a plan, as for an image that has been evicted: so only what's in view goes back to the host, and nothing
// at all with no panel to show it. Keys only near the view wait for the next plan.
- (void)artIsOutOfDateForTracks:(const metadb_handle_list &)tracks {
    std::vector<std::shared_ptr<ArtTicket>> tickets;
    int32_t known = 0;
    for (t_size i = 0; i < tracks.get_count(); i++) {
        const char *path = tracks[i]->get_path();
        if (path && [self artIsOutOfDateForPath:path tickets:tickets]) known++;
    }
    if (known == 0) return;
    SPL_MARK(art_stale, (int32_t)tracks.get_count(), known, (int32_t)tickets.size());
    sendAborts(std::move(tickets));
    [self postArtChangedForPath:nil];
}

// One track's art, at every size, from whatever made it out of date. True if there was anything to go out
// of date. What's held stays on screen until a new image lands.
- (BOOL)artIsOutOfDateForPath:(const std::string &)path
                      tickets:(std::vector<std::shared_ptr<ArtTicket>> &)tickets {
    bool known = _negatives.forget(path);
    for (const int bucket : simplaylist::art::kArtBuckets) {
        const std::string key = simplaylist::art::artBucketKey(path, bucket);
        if (_budget.markOutOfDate(key)) known = true;
        const auto load = _loads.find(key);
        if (load == _loads.end()) continue;
        known = true;
        load->second.trackChanged = true;
        // An abort so its slot frees sooner. One whose block has ended has its hop on the way.
        if (std::shared_ptr<ArtTicket> ticket = load->second.ticket.lock()) tickets.push_back(std::move(ticket));
    }
    return known;
}

- (void)postArtChangedForPath:(nullable NSString *)path {
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistArtChangedNotification
                                                        object:nil
                                                      userInfo:path ? @{SimPlaylistArtChangedKey: path} : nil];
}

// Decoded footprint of an image: 4 bytes per pixel at its largest
// representation. Art is downscaled to its bucket on load, so this is 64 KB at
// the default size and about 4 MB at the largest.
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

// Returns NO when the image was rejected: the caller must then record the track as having
// none, or the next draw pass finds it neither cached nor known-bad and decodes it again.
- (BOOL)storeImage:(NSImage *)image forKey:(const std::string &)key {
    std::vector<std::string> evicted;
    if (!_budget.admit(key, EstimatedImageBytes(image), evicted)) return NO;
    for (const std::string &gone : evicted) _imageStore.erase(gone);
    _imageStore[key] = image;
    return YES;
}

- (void)startLoad:(const ArtQueue::Start &)start {
    const bool overscan = start.tier == ArtTier::Overscan;
    if (overscan) {
        SPL_MARK(art_req_over);
    } else {
        SPL_MARK(art_req);
    }
    const uint64_t loadId = ++_nextLoadId;
    const uint64_t generation = _generation;
    const std::string key = start.key;
    const CGFloat maxSize = simplaylist::art::artKeyBucket(key);

    // Holds the track and the abort for the block, and the load's place in the shutdown gate
    auto ticket = std::make_shared<ArtTicket>(simplaylist::hostShutdownGate(), start.payload);
    _loads[key] = RunningLoad{loadId, ticket};

    // Add to load queue - process entirely on background thread
    // addOperationWithBlock: autoreleases the operation on this thread, which keeps
    // the block and its ticket alive until the pool ends, however soon it finishes.
    // The pool here ends it now, so a load can't hold up on_quit's wait that way.
    @autoreleasepool {
    [_loadQueue addOperationWithBlock:^{
        @autoreleasepool {
        SPL_MARK(art_op);
        if (simplaylist::hostIsShuttingDown()) return;
        ArtLoad &load = ticket->value();
        const metadb_handle_ptr &handleCopy = load.handle;

        // First try: look for cover image files in the same directory (fast, no SDK needed)
        NSImage *image = [self imageFromCoverFileBesideTrack:handleCopy abort:load.abort maxSize:maxSize];
        ArtAnswer answer = ArtAnswer::Image;

        // Second try: album_art_manager_v2
        if (!image) {
            if (overscan) {
                SPL_BEGIN(art_mgr_over);
            } else {
                SPL_BEGIN(art_mgr);
            }
            const ArtFetch fetch = fetchArtFromHost(handleCopy, load.abort);
            answer = fetch.answer;
            if (fetch.bytes) {
                image = [self renderArtData:fetch.bytes maxSize:maxSize];
                // An image nothing can decode is the same as none.
                if (!image) answer = ArtAnswer::NotFound;
            }
            if (overscan) {
                SPL_END(art_mgr_over, image ? 1 : 0);
            } else {
                SPL_END(art_mgr, image ? 1 : 0);
            }
        }

        if (simplaylist::hostIsShuttingDown()) return;

        const bool reachable = answer != ArtAnswer::NotFound || trackIsReachable(handleCopy, load.abort);
        // Last, as the check of the track can be what the abort cuts short.
        answer = simplaylist::art::answerGivenAbort(answer, load.abort.is_aborting());

        if (simplaylist::hostIsShuttingDown()) return;

        const ArtAnswer finalAnswer = answer;
        // No ticket in this: see ShutdownGate.h.
        dispatch_async(dispatch_get_main_queue(), ^{
            // A hop queued before on_quit runs after it. The panels are on their way out, and nothing
            // is announced to them.
            if (simplaylist::hostIsShuttingDown()) return;
            [self loadOfKey:key id:loadId cameBackWith:image answer:finalAnswer reachable:reachable generation:generation];
        });
        } // @autoreleasepool
    }];
    } // @autoreleasepool
}

// Back on main. A rejected image (too large for the byte budget) must be remembered like a missing
// one, or every redraw re-decodes it. An image replaces one that's out of date. Any other answer leaves
// it up, a not-found too: see "When a track changes" in docs/ART_LOADING.md.
- (void)loadOfKey:(const std::string &)key
               id:(uint64_t)loadId
     cameBackWith:(nullable NSImage *)image
           answer:(ArtAnswer)answer
        reachable:(bool)reachable
       generation:(uint64_t)generation {
    const auto load = _loads.find(key);
    // Started before a clear, and nobody's waiting for it.
    if (load == _loads.end() || load->second.id != loadId) return;
    if (load->second.trackChanged) {
        image = nil;
        answer = ArtAnswer::Aborted;
    }
    _loads.erase(load);

    const bool aborted = answer == ArtAnswer::Aborted;
    if (aborted) {
        SPL_MARK(art_aborted);
    } else if (_queue.isWantedVisible(key)) {
        SPL_MARK(art_done, image ? 1 : 0);
    } else {
        SPL_MARK(art_done_over, image ? 1 : 0);
    }

    const double doneAt = artClockNow();
    const BOOL stored = image && [self storeImage:image forKey:key];
    const std::string path(simplaylist::art::artKeyPath(key));
    if (generation == _generation) {
        const bool rejected = image && !stored;
        // A believed not-found for an image held out of date ends the reload, and that's all. A negative
        // goes by the path and would outlast this image: once it's evicted nothing would ask again, and
        // no other size would load.
        const bool reloadOver = answer == ArtAnswer::NotFound && reachable && _budget.clearOutOfDate(key);
        if (!reloadOver) {
            _negatives.record(path, rejected ? ArtAnswer::NotFound : answer, rejected || reachable, doneAt);
        }
    }

    // An aborted load's key stays with whoever wants it again by now, and it starts over.
    _queue.finished(key, !aborted);
    [self pumpLoads];
    if (!aborted) [self postArtChangedForPath:[NSString stringWithUTF8String:path.c_str()]];
}

// The first cover file beside the track that renders, or nil. Only for paths macOS can open itself:
// a mac-volume:// path has no POSIX form here.
- (nullable NSImage *)imageFromCoverFileBesideTrack:(const metadb_handle_ptr &)handle
                                              abort:(abort_callback &)abort
                                            maxSize:(CGFloat)maxSize {
    NSImage *image = nil;
    @try {
        if (!handle.is_valid() || abort.is_aborting()) return nil;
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
            if (simplaylist::hostIsShuttingDown() || abort.is_aborting()) break;
            // nil on invalid UTF-8 in a tag
            NSString *name = [NSString stringWithUTF8String:candidate.c_str()];
            if (!name) continue;
            NSString *coverPath = [directory stringByAppendingPathComponent:name];
            if (![fm fileExistsAtPath:coverPath]) continue;
            NSData *bytes = [NSData dataWithContentsOfFile:coverPath];
            // A file that can't be read or rendered: keep trying the remaining
            // candidate names rather than giving up on the directory because of it.
            image = bytes ? [self renderArtData:bytes maxSize:maxSize] : nil;
            if (image) break;
        }
    } @catch (NSException *exception) {
        if (!simplaylist::hostIsShuttingDown()) {
            FB2K_console_formatter() << "[SimPlaylist] Album art file load error: " << (exception.reason.UTF8String ?: "unknown");
        }
    }
    return image;
}

// The bytes of an image file, decoded and at most maxSize pixels, or nil if they can't be rendered.
- (nullable NSImage *)renderArtData:(NSData *)bytes maxSize:(CGFloat)maxSize {
    @try {
        NSImage *source = [[NSImage alloc] initWithData:bytes];
        return source ? [self resizeImage:source toMaxSize:maxSize] : nil;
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
    //
    // Each side is capped on its own, so a cover that isn't square comes out stretched to the
    // square every draw stretches it to anyway. Kept in shape, a 2:1 cover at 128 px would be 128 x
    // 64, and the draw would blow its short side up. Nothing else reads these images.
    NSSize newSize = NSMakeSize(MAX(1.0, round(MIN(originalSize.width, maxSize))),
                                MAX(1.0, round(MIN(originalSize.height, maxSize))));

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
    const size_t cleared = _negatives.clear();
    _generation++;

    if (cleared > 0) {
        FB2K_console_formatter() << "[SimPlaylist] A volume mounted: cleared " << (int)cleared
            << " missing art key(s); cover art will be retried.";
    }
    [self postArtChangedForPath:nil];
}

- (void)clearCache {
    dispatch_assert_queue(dispatch_get_main_queue());
    _imageStore.clear();
    _budget.clear();

    // As in stopLoadsForHostShutdown: the list this autoreleases holds the tickets.
    @autoreleasepool {
        [_loadQueue cancelAllOperations];
    }
    sendAborts([self takeRunningTickets]);
    _queue.clear();
    _negatives.clear();
    _generation++;
    [self postArtChangedForPath:nil];
}

@end

#if SIMPLAYLIST_PROBE
@implementation AlbumArtCache (OpenPathProbe)

- (NSUInteger)probePendingLoadCount {
    return _queue.pendingVisible();
}

- (NSUInteger)probeLoadsOutCount {
    return _queue.startedCount();
}

@end
#endif  // SIMPLAYLIST_PROBE
