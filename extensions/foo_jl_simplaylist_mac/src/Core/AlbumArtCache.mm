//
//  AlbumArtCache.mm
//  foo_simplaylist_mac
//

#import "AlbumArtCache.h"
#include <sys/stat.h>
#include <atomic>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#import "ArtImage.h"
#import "ArtWashImage.h"
#include "simplaylist/ArtBudget.h"
#include "simplaylist/ArtNegatives.h"
#include "simplaylist/ArtPathPolicy.h"
#include "CoreNames.h"
#import "Bridge.h"
#include "simplaylist/ArtStore.h"
#include "ConfigHelper.h"
#include "OpenPathTimers.h"
#include "ShutdownGate.h"
#import "SimPlaylistNotifications.h"
#include "../Integration/LayoutCache.h"
#import "../UI/AlbumArtPlaceholder.h"

using simplaylist::art::ArtAnswer;
using simplaylist::art::ArtDecision;
using simplaylist::art::ArtEntry;
using simplaylist::art::ArtKind;
using simplaylist::art::ArtLoadSlots;
using simplaylist::art::ArtStore;
using simplaylist::art::ArtStored;
using simplaylist::art::ArtTier;

namespace {

using ArtQueue = simplaylist::art::ArtRequestQueue<metadb_handle_ptr>;

static_assert(simplaylist::art::kArtMaxPixels == (int)simplaylist::art::kArtStorePixels,
              "the largest size in memory is what the store has");

// How many reads are out on the lane at once. A new plan's keys come after these, so it's also how
// far behind a scroll a read can be: each takes a few ms.
constexpr size_t kMaxLaneReads = 8;

// How many rechecks wait at once, the running one included: at the median host call, about 18 s of work.
constexpr int kMaxRechecksQueued = 64;

// A change of tags can go past that by as many again. It's what someone just did, and what's held in memory
// isn't read again, so with no room it would wait for the next launch, however short the backlog.
constexpr int kMaxRechecksQueuedForAChange = 2 * kMaxRechecksQueued;

// The longest change looked at. Over this it's a retag of a library or a rescan, and what's in the store
// waits for the next launch's recheck.
constexpr t_size kMaxChangedTracksWalked = 2000;

// The largest cover file read. It's read whole, and eight workers can do that at once (kArtLoadSlots.total).
constexpr off_t kMaxCoverFileBytes = 128 * 1024 * 1024;

// What a load or a recheck holds for its length, in its place in the shutdown gate: the track, and an
// abort of its own, which goes out at quit or on a clear. The worker's block owns this, so a worker
// stuck in a host call still has the abort it's reading.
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
};

// A recheck's place in the count of those queued, and its cover's among those waiting. The block owns it, so
// one that's cancelled gives them up too, and it never ran to count itself out. A cover stops waiting when its
// recheck starts, as that may read the old bytes, which goes for whatever asks after that.
struct RecheckPlace {
    std::atomic<int> &queued;
    dispatch_block_t stopWaiting;

    RecheckPlace(std::atomic<int> &count, dispatch_block_t stop) : queued(count), stopWaiting(stop) {
        queued.fetch_add(1, std::memory_order_relaxed);
    }
    ~RecheckPlace() {
        started();
        queued.fetch_sub(1, std::memory_order_relaxed);
    }
    void started() {
        if (stopWaiting) stopWaiting();
        stopWaiting = nil;
    }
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

// What the host said, and the source's own bytes if it had an image. Sized is those bytes rendered for the
// store, if finding them took that. Bytes that turn out to be no image are the same as none from that source,
// and ifNotAnImage is what the fetch comes to then.
struct ArtFetch {
    ArtAnswer answer;
    NSData *bytes;
    NSImage *sized;
    ArtAnswer ifNotAnImage = ArtAnswer::NotFound;
};

#if SIMPLAYLIST_PROBE
// A plan's art_fault: what a slow or absent volume would do to a fetch, at the start of every fetch.
struct ArtFault {
    enum Answer { Real, Io, NoArt, Hang };
    int64_t delayMs = 0;
    Answer answer = Real;
    bool recheck = true;
};
ArtFault g_artFault;
// A plan's art_slots, or the build's. Main thread.
ArtLoadSlots g_artSlots = simplaylist::art::kArtLoadSlots;
// A plan's end: see probeStopRechecks.
std::atomic<bool> g_probeRechecksStopped{false};

// Not a host call and it cuts nothing off: the abort and the flag are polled, as a host call polls them.
void artFaultWait(abort_callback &abort) {
    const uint64_t until = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + (uint64_t)g_artFault.delayMs * NSEC_PER_MSEC;
    while (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < until) {
        if (simplaylist::hostIsShuttingDown() || abort.is_aborting()) return;
        usleep(2000);
    }
}

// As a kernel wait does: nothing ends it, and the flag gets it only a second later.
void artFaultHang() {
    while (!simplaylist::hostIsShuttingDown()) usleep(2000);
    usleep(1000 * 1000);
}
#endif  // SIMPLAYLIST_PROBE

ArtFetch artFetchAnswer(ArtAnswer answer) {
    return ArtFetch{answer, nil, nil};
}

// Seconds for ArtNegatives, which only go forward.
inline double artClockNow() {
    return [NSProcessInfo processInfo].systemUptime;
}

// True the first time for a file. A cover that fails is asked about once a minute while it's drawn. It goes by the file
// and not its path, as a name is tried in two cases, and most volumes take those for one file. Never destroyed, as a
// worker can still be in here while the image's static destructors run.
bool isFirstMentionOfCoverFile(const struct stat &file) {
    static std::mutex *mutex = new std::mutex;
    static std::set<std::pair<dev_t, ino_t>> *mentioned = new std::set<std::pair<dev_t, ino_t>>;
    std::lock_guard<std::mutex> lock(*mutex);
    return mentioned->insert({file.st_dev, file.st_ino}).second;
}

// The first cover file beside the track that renders. Only for paths macOS can open itself: a mac-volume://
// path has no POSIX form here. NSImage reads a file lazily, and one cut short passes that, so each name is
// rendered here, as otherwise it would end the search with no image, ahead of the next name and the manager.
// Bytes that are what skipIfHash says rendered when they were stored, and a recheck has no use for the pixels.
//
// Not found if there's no such file, or none that's an image. Failed if one is there that couldn't be read or
// rendered, or that's too large to read: that says nothing about the art, so it mustn't end up as a no-art row.
ArtFetch fetchCoverFileBesideTrack(const metadb_handle_ptr &handle, abort_callback &abort, std::optional<uint64_t> skipIfHash) {
    ArtAnswer answer = ArtAnswer::NotFound;
    @try {
        if (!handle.is_valid() || abort.is_aborting()) return artFetchAnswer(answer);
        const char *path = handle->get_path();
        if (!path) return artFetchAnswer(answer);

        NSFileManager *fm = [NSFileManager defaultManager];
        // nil on invalid UTF-8, and that expands a ~.
        const auto resolved = [](const std::string &posixPath) {
            return [[NSString stringWithUTF8String:posixPath.c_str()] stringByResolvingSymlinksInPath];
        };
        const std::string posixDirectory = simplaylist::art::trackDirectory(path, [&](const std::string &candidate) {
            BOOL isDirectory = NO;
            NSString *there = resolved(candidate);
            return there.length > 0 && [fm fileExistsAtPath:there isDirectory:&isDirectory] && isDirectory;
        });
        if (posixDirectory.empty()) return artFetchAnswer(answer);
        NSString *directory = resolved(posixDirectory);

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
            // A subfolder named like one isn't a cover at all, damaged or not.
            struct stat info;
            if (stat(coverPath.fileSystemRepresentation, &info) != 0 || S_ISDIR(info.st_mode)) continue;
            if (info.st_size > kMaxCoverFileBytes) {
                answer = ArtAnswer::Failed;
                if (isFirstMentionOfCoverFile(info) && !simplaylist::hostIsShuttingDown()) {
                    FB2K_console_formatter() << "[SimPlaylist] Cover file over 128 MiB, not read: " << coverPath.UTF8String;
                }
                continue;
            }
            NSData *bytes = [NSData dataWithContentsOfFile:coverPath];
            if (!bytes) {
                answer = ArtAnswer::Failed;
                continue;
            }
            if (skipIfHash && *skipIfHash == simplaylist::art::artSourceHash(bytes.bytes, bytes.length)) {
                return ArtFetch{ArtAnswer::Image, bytes, nil};
            }
            NSImage *source = simplaylist::art::artFromBytes(bytes);
            if (!source) continue;
            NSImage *sized = simplaylist::art::artForStore(source);
            if (sized) return ArtFetch{ArtAnswer::Image, bytes, sized};
            answer = ArtAnswer::Failed;
        }
    } @catch (NSException *exception) {
        answer = ArtAnswer::Failed;
        if (!simplaylist::hostIsShuttingDown()) {
            FB2K_console_formatter() << "[SimPlaylist] Album art file load error: " << (exception.reason.UTF8String ?: "unknown");
        }
    }
    return artFetchAnswer(answer);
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
ArtFetch fetchArtFromManager(const metadb_handle_ptr &handle, abort_callback &abort) {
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

// What a fetch is: a cover file beside the track, then the manager. The same for a load and a recheck. The
// manager's not-found doesn't outweigh a cover file that's there and couldn't be used, and neither do bytes of
// its that aren't an image, which only the render finds out.
ArtFetch fetchArtFromHost(const metadb_handle_ptr &handle, abort_callback &abort, std::optional<uint64_t> skipIfHash) {
#if SIMPLAYLIST_PROBE
    artFaultWait(abort);
    if (g_artFault.answer == ArtFault::Hang) artFaultHang();
    if (g_artFault.answer == ArtFault::Io) return artFetchAnswer(ArtAnswer::Failed);
    if (g_artFault.answer == ArtFault::NoArt) return artFetchAnswer(ArtAnswer::NotFound);
#endif
    const ArtFetch file = fetchCoverFileBesideTrack(handle, abort, skipIfHash);
    if (file.answer == ArtAnswer::Image) return file;
    ArtFetch manager = fetchArtFromManager(handle, abort);
    if (manager.answer == ArtAnswer::NotFound) return file;
    manager.ifNotAnImage = file.answer;
    return manager;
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

// What a worker takes to the lane. No ticket in this: a load's lane block that outlives the worker holds no
// host object, and only a recheck's, which may have to ask again, keeps its own.
struct ArtAsked {
    ArtAnswer answer = ArtAnswer::Failed;
    bool reachable = true;
    uint64_t hash = 0;
    ArtKind kind = ArtKind::NoArt;
    NSData *payload = nil;
};

// Asks the host, and encodes what it gave, unless skipIfHash is what it gave. Off main, on a worker. Bytes
// that aren't an image are the same as none from that source. An image that won't render or can't be encoded
// says nothing about the art.
ArtAsked askHostForArt(const metadb_handle_ptr &handle, abort_callback &abort, std::optional<uint64_t> skipIfHash) {
    ArtAsked asked;
    SPL_BEGIN(art_host);
    const ArtFetch fetch = fetchArtFromHost(handle, abort, skipIfHash);
    SPL_END(art_host, 0);
    asked.answer = fetch.answer;
    if (fetch.bytes) {
        asked.hash = simplaylist::art::artSourceHash(fetch.bytes.bytes, fetch.bytes.length);
        if (!skipIfHash || *skipIfHash != asked.hash) {
            NSImage *source = fetch.sized ? nil : simplaylist::art::artFromBytes(fetch.bytes);
            NSImage *sized = fetch.sized ?: (source ? simplaylist::art::artForStore(source) : nil);
            if (sized) {
                asked.payload = simplaylist::art::artEncode(sized, &asked.kind);
                if (!asked.payload) asked.answer = ArtAnswer::Failed;
            } else {
                asked.answer = source ? ArtAnswer::Failed : fetch.ifNotAnImage;
            }
        }
    }
    if (simplaylist::hostIsShuttingDown()) {
        asked.answer = ArtAnswer::Aborted;
        return asked;
    }
    if (asked.answer == ArtAnswer::NotFound) {
        SPL_BEGIN(art_host);
        asked.reachable = trackIsReachable(handle, abort);
        SPL_END(art_host, 1);
    }
    // Last, as the check of the track can be what the abort cuts short.
    asked.answer = simplaylist::art::answerGivenAbort(asked.answer, abort.is_aborting());
    return asked;
}

// What pumpLoads keeps to: the build's, or in a probe build a plan's art_slots.
const ArtLoadSlots &artLoadSlots() {
#if SIMPLAYLIST_PROBE
    return g_artSlots;
#else
    return simplaylist::art::kArtLoadSlots;
#endif
}

}  // namespace

@interface AlbumArtCache ()
@property (nonatomic, strong) NSOperationQueue *loadQueue;
@property (nonatomic, strong) NSOperationQueue *recheckQueue;
@end

@implementation AlbumArtCache {
    // Strong, and by the budget: no surprise evictions, unlike NSCache, which could blank art that's
    // on screen. The two always hold the same keys.
    std::unordered_map<std::string, NSImage *> _imageStore;
    simplaylist::art::ArtBudget _budget;
    // Every size in those, smallest first, and how to reach a cover at any size. See artAddSize.
    std::vector<int> _sizes;

    ArtQueue _queue;
    std::unordered_map<std::string, RunningLoad> _loads;
    uint64_t _nextLoadId;
    uint64_t _nextPanel;
    size_t _readsOut;

    // Tracks with no image to draw, and those waiting to try again. The generation moves on when
    // they're cleared: a load begun before that knows what it knows from before the mount, so it
    // doesn't get to put its key straight back, or write it. Written on main, and read on the lane and
    // on workers too.
    simplaylist::art::ArtNegatives _negatives;
    std::atomic<uint64_t> _generation;
    // How many clears there have been. A read and a change of tags take it when they're asked for, and hand it to any
    // recheck they queue. From an earlier one they're dropped, whatever they were doing and whether or not an abort
    // reached them: a clear stays gone. A recheck can't go by the generation for this, as it takes that when it starts,
    // so that it lives through a mount. A load carries none: it goes by the generation for what it writes and by _loads
    // for what it delivers, and a clear moves the one and empties the other.
    std::atomic<uint64_t> _clearEpoch;

    // The store's lane, serial. Every call to the store is on it, and it never asks the host for art, so
    // no volume can hold it up. Hops from it to main hold no ticket.
    dispatch_queue_t _lane;
    ArtStore *_store;
    // On the lane. Covers rechecked this session, or fetched as they weren't in the store.
    std::unordered_set<std::string> _checked;
    // On the lane. Every cover read this session, checked or not, whatever has happened since: a mount
    // empties _checked, a read with the queue full never gets in it, and a cover that's held isn't read
    // again to get there. So this, and not that, is what a change of tags goes by.
    std::unordered_set<std::string> _coversRead;
    // On the lane. Covers whose noArtSeen was set in this launch: it takes a not-found in another
    // launch to lose an image.
    std::unordered_set<std::string> _seenThisSession;
    // On the lane. Covers with a recheck that hasn't started. Whatever asks now gets its answer from that one.
    std::unordered_set<std::string> _rechecksWaiting;

    std::atomic<int> _rechecksQueued;
    // The running recheck's ticket, for an abort at quit. One runs at a time.
    std::mutex _recheckMutex;
    std::weak_ptr<ArtTicket> _recheckRunning;
}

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

    [cache cancelQueuedWork];
    sendAborts([cache takeRunningTickets]);
    cache->_queue.clear();
}

+ (void)tracksDidChange:(metadb_handle_list_cref)tracks {
    // Nil if nothing has asked for art, and then nothing's held.
    AlbumArtCache *cache = g_sharedCache;
    if (!cache || tracks.get_count() == 0 || tracks.get_count() > kMaxChangedTracksWalked) return;
    const uint64_t epoch = cache->_clearEpoch.load(std::memory_order_acquire);
    auto changed = std::make_shared<simplaylist::GateHeld<metadb_handle_list>>(simplaylist::hostShutdownGate(), tracks);
    dispatch_async(cache->_lane, ^{
        @autoreleasepool {
            if (simplaylist::hostIsShuttingDown() || [cache isFromBeforeAClear:epoch]) return;
            [cache laneTracksDidChange:changed->value() epoch:epoch];
        }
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
    cache->_queue.removePanel(panel);
    [cache pumpLoads];
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _loadQueue = [[NSOperationQueue alloc] init];
        _loadQueue.maxConcurrentOperationCount = (NSInteger)artLoadSlots().total;
        _loadQueue.qualityOfService = NSQualityOfServiceUserInitiated;

        // Rechecks only while no load runs: loads share a wait, and what's on screen goes first.
        _recheckQueue = [[NSOperationQueue alloc] init];
        _recheckQueue.maxConcurrentOperationCount = 1;
        _recheckQueue.qualityOfService = NSQualityOfServiceUtility;

        _lane = dispatch_queue_create("simplaylist.artstore", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
        _store = &simplaylist::artStore();

        // Album colors (ArtWash.h): with the option already on at launch, the first decodes carry their washes and
        // nothing is cleared. On main, as the cache is made there. From then on the cache follows the stored option on
        // each settings change itself: it can exist with no panel (Preferences' size readout makes it), and a panel
        // made after a change sees no change.
        simplaylist::art::setWashWanted(simplaylist_config::getConfigBool(simplaylist_config::kAlbumColors,
                                                                          simplaylist_config::kDefaultAlbumColors));
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(settingsDidChange:)
                                                     name:SimPlaylistSettingsChangedNotification
                                                   object:nil];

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
    // The view's own instance, so the probe can count placeholders by identity.
    return [AlbumArtPlaceholder placeholderImage];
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

- (nullable NSImage *)standInImageForCover:(const std::string &)cover pixels:(int)pixels {
    for (const int other : simplaylist::art::artStandInSizes(_sizes, pixels)) {
        NSImage *image = [self cachedImageForKey:simplaylist::art::artSizeKey(cover, other)];
        if (image) return image;
    }
    return nil;
}

- (BOOL)hasNoImageForCover:(const std::string &)cover {
    dispatch_assert_queue(dispatch_get_main_queue());
    return _negatives.hasNoImage(cover, artClockNow());
}

- (BOOL)hasConfirmedNoArtForCover:(const std::string &)cover {
    dispatch_assert_queue(dispatch_get_main_queue());
    return _negatives.isConfirmed(cover);
}

- (uint64_t)generation {
    return _generation.load(std::memory_order_acquire);
}

- (BOOL)isFromBeforeAClear:(uint64_t)epoch {
    return epoch != _clearEpoch.load(std::memory_order_acquire);
}

- (uint64_t)newPanel {
    dispatch_assert_queue(dispatch_get_main_queue());
    return ++_nextPanel;
}

- (BOOL)isKey:(const std::string &)key wantedByPanel:(uint64_t)panel {
    dispatch_assert_queue(dispatch_get_main_queue());
    return _queue.isWanted(panel, key);
}

- (BOOL)isWaitingForArtInView {
    dispatch_assert_queue(dispatch_get_main_queue());
    return _queue.pendingVisible() > 0;
}

- (void)setWantedVisible:(std::vector<ArtWant>)visible
                overscan:(std::vector<ArtWant>)overscan
                forPanel:(uint64_t)panel {
    dispatch_assert_queue(dispatch_get_main_queue());
    if (simplaylist::hostIsShuttingDown()) return;
    _queue.setWanted(panel, std::move(visible), std::move(overscan));
    [self pumpLoads];
}

// Main forgets the loads that are out, and hands over what it takes to abort them.
- (std::vector<std::shared_ptr<ArtTicket>>)takeRunningTickets {
    std::vector<std::shared_ptr<ArtTicket>> tickets;
    for (const auto &load : _loads) {
        if (std::shared_ptr<ArtTicket> ticket = load.second.ticket.lock()) tickets.push_back(std::move(ticket));
    }
    _loads.clear();
    {
        std::lock_guard<std::mutex> lock(_recheckMutex);
        if (std::shared_ptr<ArtTicket> ticket = _recheckRunning.lock()) tickets.push_back(std::move(ticket));
        _recheckRunning.reset();
    }
    return tickets;
}

- (void)pumpLoads {
    while (_readsOut < kMaxLaneReads) {
        const std::optional<ArtQueue::Start> next = _queue.popNextRead();
        if (!next) break;
        [self startRead:*next];
    }
    while (const std::optional<ArtQueue::Start> next = _queue.popNext(artLoadSlots())) [self startLoad:*next];
}

- (void)postArtChangedForCover:(const std::string *)cover {
    NSString *announced = cover ? [NSString stringWithUTF8String:cover->c_str()] : nil;
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistArtChangedNotification
                                                        object:nil
                                                      userInfo:announced ? @{SimPlaylistArtChangedKey: announced} : nil];
}

// Decoded footprint of an image: 4 bytes per pixel at its largest
// representation. Art is downscaled to what it's drawn at on load, so this is
// 64 KB at the default size and about 1 MB at the largest.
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
    simplaylist::art::artAddSize(_sizes, simplaylist::art::artKeyPixels(key));
    return YES;
}

#pragma mark - The store's read path

// Main marks it and hands over the ticket, which never comes back: the lane's block moves it to a
// recheck, or lets it go. A read holds a place in the gate only until the lane gets to it.
- (void)startRead:(const ArtQueue::Start &)start {
    _readsOut++;
    const std::string key = start.key;
    const bool overscan = start.tier == ArtTier::Overscan;
    const uint64_t generation = self.generation;
    const uint64_t epoch = _clearEpoch.load(std::memory_order_acquire);
    auto ticket = std::make_shared<ArtTicket>(simplaylist::hostShutdownGate(), start.payload);
    dispatch_async(_lane, ^{
        @autoreleasepool {
            if (simplaylist::hostIsShuttingDown()) return;
            [self laneReadKey:key overscan:overscan generation:generation epoch:epoch ticket:ticket];
        }
    });
}

- (void)laneReadKey:(const std::string &)key
           overscan:(bool)overscan
         generation:(uint64_t)generation
              epoch:(uint64_t)epoch
             ticket:(const std::shared_ptr<ArtTicket> &)ticket {
    // Queued ahead of the clear's own block, so it would find what that's about to delete, and queue a recheck
    // that the clear's cancel has already gone past. Main still has to hear of it.
    if ([self isFromBeforeAClear:epoch]) {
        const std::string dropped = key;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (simplaylist::hostIsShuttingDown()) return;
            [self readOfKey:dropped cameBackWith:nil found:false generation:generation];
        });
        return;
    }

    const std::string cover(simplaylist::art::artKeyCover(key));
    _coversRead.insert(cover);

    SPL_BEGIN(art_store);
    bool corrupt = false;
    std::optional<ArtEntry> entry = _store->read(cover, &corrupt);
    NSImage *image = nil;
    if (entry && entry->kind != ArtKind::NoArt) {
        image = simplaylist::art::artDecode(jl::data(entry->payload), simplaylist::art::artKeyPixels(key));
        if (!image) {
            // It hashed right and doesn't decode, so what wrote it was wrong. A fetch writes a new one.
            _store->remove(cover);
            entry.reset();
            corrupt = true;
        }
    }
    SPL_END(art_store, image ? 1 : (entry ? 2 : (corrupt ? 3 : 0)), overscan ? 1 : 0);

    const bool found = entry.has_value();
    // A copy: a block would capture the reference. No ticket in this: see ShutdownGate.h.
    const std::string keyCopy = key;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (simplaylist::hostIsShuttingDown()) return;
        [self readOfKey:keyCopy cameBackWith:image found:found generation:generation];
    });

    // The fetch that follows a miss is its check.
    if (!entry) {
        _checked.insert(cover);
        return;
    }
    if (_checked.count(cover) > 0) return;
    ArtStored stored;
    stored.present = true;
    stored.kind = entry->kind;
    stored.noArtSeen = entry->noArtSeen;
    stored.sourceHash = entry->sourceHash;
    // With the queue full it's left unchecked, for a later read or the next launch.
    if ([self laneQueueRecheckOfCover:cover ticket:ticket stored:stored limit:kMaxRechecksQueued epoch:epoch]) {
        _checked.insert(cover);
    }
}

// Back on main. Found with no image is a row that says there's no art. Through a stale generation, what
// it found isn't for keeping: a key still wanted is read again.
- (void)readOfKey:(const std::string &)key
     cameBackWith:(nullable NSImage *)image
            found:(bool)found
       generation:(uint64_t)generation {
    _readsOut--;
    if (generation != self.generation) {
        _queue.readDropped(key);
        [self pumpLoads];
        return;
    }
    _queue.readFinished(key, found);
    const std::string cover(simplaylist::art::artKeyCover(key));
    if (found && (!image || ![self storeImage:image forKey:key])) {
        _negatives.record(cover, ArtAnswer::NotFound, true, artClockNow());
    }
    [self pumpLoads];
    if (found) [self postArtChangedForCover:&cover];
}

#pragma mark - The fetch

- (void)startLoad:(const ArtQueue::Start &)start {
    const bool overscan = start.tier == ArtTier::Overscan;
    if (overscan) {
        SPL_MARK(art_req_over);
    } else {
        SPL_MARK(art_req);
    }
    const uint64_t loadId = ++_nextLoadId;
    const uint64_t generation = self.generation;
    const std::string key = start.key;
    const std::string cover(simplaylist::art::artKeyCover(key));
    const CGFloat maxSize = simplaylist::art::artKeyPixels(key);

    // Holds the track and the abort for the block, and the load's place in the shutdown gate
    auto ticket = std::make_shared<ArtTicket>(simplaylist::hostShutdownGate(), start.payload);
    _loads[key] = RunningLoad{loadId, ticket};
    _recheckQueue.suspended = YES;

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

        if (overscan) {
            SPL_BEGIN(art_mgr_over);
        } else {
            SPL_BEGIN(art_mgr);
        }
        ArtAsked asked = askHostForArt(load.handle, load.abort, std::nullopt);
        // What's shown is the decode of what's stored, so a miss and a hit come out the same.
        NSImage *image = asked.payload ? simplaylist::art::artDecode(asked.payload, maxSize) : nil;
        if (asked.answer == ArtAnswer::Image && !image) {
            asked.answer = ArtAnswer::Failed;
            asked.payload = nil;
        }
        if (overscan) {
            SPL_END(art_mgr_over, simplaylist::art::artAnswerCode(asked.answer));
        } else {
            SPL_END(art_mgr, simplaylist::art::artAnswerCode(asked.answer));
        }

        if (simplaylist::hostIsShuttingDown()) return;

        const ArtAsked answer = asked;
        // No ticket in this: see ShutdownGate.h. Through the lane, so a read that comes later sees the
        // write. A write that fails still delivers.
        dispatch_async(self->_lane, ^{
            @autoreleasepool {
                if (simplaylist::hostIsShuttingDown()) return;
                const ArtDecision decision = [self laneApplyAnswer:answer cover:cover generation:generation];
                dispatch_async(dispatch_get_main_queue(), ^{
                    // A hop queued before on_quit runs after it. The panels are on their way out, and
                    // nothing is announced to them.
                    if (simplaylist::hostIsShuttingDown()) return;
                    [self loadOfKey:key id:loadId cameBackWith:image decision:decision generation:generation];
                });
            }
        });
        } // @autoreleasepool
    }];
    } // @autoreleasepool
}

// On the lane: what the file has for a decision.
- (ArtStored)laneStoredForCover:(const std::string &)cover {
    ArtStored stored;
    if (const std::optional<ArtStore::Header> header = _store->header(cover)) {
        stored.present = true;
        stored.kind = header->kind;
        stored.noArtSeen = header->noArtSeen;
        stored.sourceHash = header->sourceHash;
    }
    return stored;
}

// On the lane: what the table says an answer does to the store. From before a clear or a mount, what it
// knows isn't for keeping. From before a mount it can still be shown. From before a clear a load gets no further,
// as the clear took it away, and a recheck doesn't get here. Asks the file, not the worker's copy, since another
// answer may have got here first.
- (ArtDecision)laneApplyAnswer:(const ArtAsked &)asked cover:(const std::string &)cover generation:(uint64_t)generation {
    ArtDecision decision = simplaylist::art::decideArtAction(asked.answer, asked.reachable, [self laneStoredForCover:cover], asked.hash,
                                                             _seenThisSession.count(cover) > 0);
    // A worker that was told its hash was the stored one has no image to write. Whoever changed the file
    // since is as new as this.
    if (decision.write == ArtDecision::WriteImage && !asked.payload) {
        return ArtDecision{ArtDecision::None, ArtDecision::Keep};
    }
    if (generation != self.generation) return decision;
    switch (decision.write) {
        case ArtDecision::None:
            break;
        case ArtDecision::WriteImage: {
            ArtEntry entry;
            entry.kind = asked.kind;
            entry.sourceHash = asked.hash;
            entry.payload = std::make_shared<const jl::Bytes>(jl::bytes(asked.payload));
            _store->replace(cover, entry);
            _seenThisSession.erase(cover);
            break;
        }
        case ArtDecision::WriteNoArt:
            _store->replace(cover, ArtEntry{});
            _seenThisSession.erase(cover);
            break;
        case ArtDecision::SetSeen:
            _store->setNoArtSeen(cover, true);
            _seenThisSession.insert(cover);
            break;
        case ArtDecision::ClearSeen:
            _store->setNoArtSeen(cover, false);
            _seenThisSession.erase(cover);
            break;
    }
    return decision;
}

// Back on main. An image is what this key was waiting for, whatever the table said about the store.
// Otherwise what's held stays: only a recheck takes an image away.
- (void)loadOfKey:(const std::string &)key
               id:(uint64_t)loadId
     cameBackWith:(nullable NSImage *)image
         decision:(const ArtDecision &)decision
       generation:(uint64_t)generation {
    const auto load = _loads.find(key);
    // Started before a clear, and nobody's waiting for it.
    if (load == _loads.end() || load->second.id != loadId) return;
    _loads.erase(load);
    _recheckQueue.suspended = !_loads.empty();

    if (_queue.isWantedVisible(key)) {
        SPL_MARK(art_done, image ? 1 : 0);
    } else {
        SPL_MARK(art_done_over, image ? 1 : 0);
    }

    const double doneAt = artClockNow();
    const BOOL stored = image && [self storeImage:image forKey:key];
    const std::string cover(simplaylist::art::artKeyCover(key));
    if (generation == self.generation) {
        if (image && !stored) {
            _negatives.record(cover, ArtAnswer::NotFound, true, doneAt);
        } else if (image) {
            _negatives.forget(cover);
        } else if (decision.show == ArtDecision::Negative) {
            _negatives.record(cover, ArtAnswer::NotFound, true, doneAt);
        } else if (decision.show == ArtDecision::RetryLater) {
            _negatives.record(cover, ArtAnswer::Failed, false, doneAt);
        }
    }

    // A size of this cover that was waiting goes back to the store, or with no image it has its answer too.
    if (image) {
        _queue.finished(key);
    } else {
        _queue.finishedWithNoImage(key);
    }
    [self pumpLoads];
    [self postArtChangedForCover:&cover];
}

#pragma mark - The recheck

// On the lane. False with this many queued, unless this cover is one of them, as a cover waits once. Stored is
// what the worker compares with, and the lane asks the file again for what it decides. The epoch is that of what
// asked for it, and with a clear since there's nothing to queue. One that gets past that goes in behind the clear's
// cancel, and stops at its own start.
- (BOOL)laneQueueRecheckOfCover:(const std::string &)cover
                         ticket:(const std::shared_ptr<ArtTicket> &)ticket
                         stored:(const ArtStored &)stored
                          limit:(int)limit
                          epoch:(uint64_t)epoch {
#if SIMPLAYLIST_PROBE
    if (!g_artFault.recheck || g_probeRechecksStopped.load(std::memory_order_relaxed)) return YES;
#endif
    if ([self isFromBeforeAClear:epoch]) return YES;
    if (_rechecksWaiting.count(cover) > 0) return YES;
    if (_rechecksQueued.load(std::memory_order_relaxed) >= limit) return NO;
    _rechecksWaiting.insert(cover);
    std::shared_ptr<ArtTicket> owned = ticket;
    const std::string coverCopy = cover;
    const ArtStored storedCopy = stored;
    // Through the lane, in order, so whatever it does next sees this after what came before the recheck started.
    auto place = std::make_shared<RecheckPlace>(_rechecksQueued, ^{
        dispatch_async(self->_lane, ^{
            self->_rechecksWaiting.erase(coverCopy);
        });
    });
    // Both pools: see the load's and Tests/ShutdownGateTests.mm.
    @autoreleasepool {
    [_recheckQueue addOperationWithBlock:^{
        @autoreleasepool {
            place->started();
            if (simplaylist::hostIsShuttingDown()) return;
            [self recheckCover:coverCopy ticket:owned stored:storedCopy epoch:epoch];
        }
    }];
    }
    return YES;
}

// On the lane: a cover is to be asked about again, whatever the file has now. What doesn't fit waits for the next
// launch, or a later read.
- (BOOL)laneRecheckCoverAgain:(const std::string &)cover ticket:(const std::shared_ptr<ArtTicket> &)ticket epoch:(uint64_t)epoch {
    if ([self laneQueueRecheckOfCover:cover
                               ticket:ticket
                               stored:[self laneStoredForCover:cover]
                                limit:kMaxRechecksQueuedForAChange
                                epoch:epoch]) {
        _checked.insert(cover);
        return YES;
    }
    _checked.erase(cover);
    return NO;
}

// On the recheck queue: the same fetch as a load, off the visible path. Nothing waits for it, and what's
// on screen stays until the lane says otherwise. A mount counts from here, not from when it was queued, as what
// it asks comes after one that it only waited through.
- (void)recheckCover:(const std::string &)cover
              ticket:(const std::shared_ptr<ArtTicket> &)ticket
              stored:(const ArtStored &)stored
               epoch:(uint64_t)epoch {
    {
        std::lock_guard<std::mutex> lock(_recheckMutex);
        _recheckRunning = ticket;
    }
    // In this order. A clear moves the epoch and then looks for what to abort, so it finds this, or this finds that.
    if ([self isFromBeforeAClear:epoch]) return;
    const uint64_t generation = self.generation;
    ArtLoad &load = ticket->value();
    const bool holdsImage = stored.present && stored.kind != ArtKind::NoArt;

    SPL_BEGIN(art_recheck);
    const ArtAsked asked = askHostForArt(load.handle, load.abort,
                                         holdsImage ? std::optional<uint64_t>(stored.sourceHash) : std::nullopt);
    SPL_END(art_recheck, simplaylist::art::artAnswerCode(asked.answer),
            asked.answer == ArtAnswer::Image && holdsImage && asked.hash == stored.sourceHash ? 1 : 0);

    if (simplaylist::hostIsShuttingDown()) return;

    // The lane's block gives the ticket up at once on the flag. Its hop to main has none: see ShutdownGate.h.
    const std::string coverCopy = cover;
    std::shared_ptr<ArtTicket> owned = ticket;
    dispatch_async(_lane, ^{
        @autoreleasepool {
            if (simplaylist::hostIsShuttingDown()) return;
            // Everything that was on its way at a clear stays gone, and whether its abort got here says nothing:
            // one that had finished and was waiting on this lane wasn't the running one any more.
            if ([self isFromBeforeAClear:epoch]) return;
            // A mount while it was out, so what it found is from before that. A cover held isn't read again, so
            // nothing else would ask, and a change of tags would never reach it.
            if (generation != self.generation) {
                [self laneRecheckCoverAgain:coverCopy ticket:owned epoch:epoch];
                return;
            }
            const ArtDecision decision = [self laneApplyAnswer:asked cover:coverCopy generation:generation];
            if (decision.show != ArtDecision::Image && decision.show != ArtDecision::Negative) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (simplaylist::hostIsShuttingDown() || [self isFromBeforeAClear:epoch]) return;
                [self recheckOfCover:coverCopy decided:decision generation:generation];
            });
        }
    });
}

// Back on main, with what's in the file already changed. An image that's gone goes, after a not-found in
// two launches. Otherwise what's held at every size goes out of date and stays on screen. Each panel's next
// draw finds its key out of date and not wanted, and makes a plan, as for an image that has been evicted, and
// the read that follows gets the row just written. A refused write left no row, so that read misses, and the
// fetch delivers. So only what's in view is decoded at once, and with no panel nothing is.
//
// A mount on the way here: the row is written whatever it was, so what's held still has to go out of date. What's
// known about missing art is for after that, so a not-found waits. A clear on the way doesn't get here: nothing from
// before it is held, and what's held since isn't what this is about.
- (void)recheckOfCover:(const std::string &)cover decided:(const ArtDecision &)decision generation:(uint64_t)generation {
    if (decision.show == ArtDecision::Negative) {
        if (generation != self.generation) return;
        for (const int pixels : _sizes) {
            const std::string key = simplaylist::art::artSizeKey(cover, pixels);
            _budget.remove(key);
            _imageStore.erase(key);
        }
        _negatives.record(cover, ArtAnswer::NotFound, true, artClockNow());
    } else {
        _negatives.forget(cover);
        for (const int pixels : _sizes) {
            _budget.markOutOfDate(simplaylist::art::artSizeKey(cover, pixels));
        }
    }
    [self postArtChangedForCover:&cover];
}

// On the lane. A cover read this session gets asked about again, and one that isn't will be at its first
// read, so this is only for what's been seen. The same bytes change nothing, which is what most of these
// are: the host reports a track's first read just like an edit. What doesn't fit waits for the next launch,
// as a longer change does.
- (void)laneTracksDidChange:(const metadb_handle_list &)tracks epoch:(uint64_t)epoch {
    int32_t known = 0;
    int32_t queued = 0;
    for (t_size i = 0; i < tracks.get_count(); i++) {
        const metadb_handle_ptr &track = tracks[i];
        const char *path = track->get_path();
        if (!path) continue;
        const std::string cover = simplaylist::art::artStoreKey(path, track->get_subsong_index());
        if (_coversRead.count(cover) == 0) continue;
        known++;
        auto ticket = std::make_shared<ArtTicket>(simplaylist::hostShutdownGate(), track);
        if (!*ticket) return;
        if ([self laneRecheckCoverAgain:cover ticket:ticket epoch:epoch]) queued++;
    }
    if (known > 0) {
        SPL_MARK(art_stale, (int32_t)tracks.get_count(), known, queued);
    }
}

// Called on the main thread by NSWorkspace when a volume finishes mounting.
// Forgets every key with no image, whatever volume it's on, so that cover art that
// failed to load at startup (drive not yet ready) is retried on the next draw cycle
// instead of staying missing for the session. There's no telling which keys a mount
// concerns: foobar2000's mac-volume:// UUIDs match nothing macOS reports (see
// docs/VOLUME_UUID_ISSUE.md). Only what's drawn gets asked again, and what the store
// knows comes back with no network.
- (void)volumeDidMount:(NSNotification *)notification {
    // From outside, so in no list operation's lines (SPL_CONSOLE_ASIDE).
    SPL_CONSOLE_ASIDE();
    const size_t cleared = _negatives.clear();
    _generation.fetch_add(1, std::memory_order_acq_rel);
    dispatch_async(_lane, ^{
        self->_checked.clear();
    });

    if (cleared > 0) {
        FB2K_console_formatter() << "[SimPlaylist] A volume mounted: cleared " << (int)cleared
            << " missing art key(s); cover art will be retried.";
    }
    [self postArtChangedForCover:nullptr];
}

// cancelAllOperations autoreleases its list of the operations, and that keeps their blocks, and so their
// tickets, alive. on_quit's wait runs in this thread's pool, so without this one it would run out every
// time a load was queued. Tests/ShutdownGateTests.mm shows it. A suspended queue never gets round to a
// cancelled operation, so its block would stay too.
- (void)cancelQueuedWork {
    @autoreleasepool {
        [_loadQueue cancelAllOperations];
        [_recheckQueue cancelAllOperations];
        _recheckQueue.suspended = NO;
    }
}

- (void)clearCache {
    dispatch_assert_queue(dispatch_get_main_queue());
    // First, so what the cancel is too late for, or the aborts miss, finds it moved.
    _clearEpoch.fetch_add(1, std::memory_order_acq_rel);
    _imageStore.clear();
    _budget.clear();
    _sizes.clear();

    [self cancelQueuedWork];
    sendAborts([self takeRunningTickets]);
    _queue.clear();
    _negatives.clear();
    _generation.fetch_add(1, std::memory_order_acq_rel);
    [self postArtChangedForCover:nullptr];
}

// Album colors: whoever stored the option (Preferences, a panel's Display Style menu, the welcome sheet, the probe's
// pin) posts this, so the decode flag follows the stored key whether or not a panel is there to see the flip.
- (void)settingsDidChange:(NSNotification *)notification {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self settingsDidChange:notification];
        });
        return;
    }
    if (simplaylist::hostIsShuttingDown()) return;
    [self setAlbumColorsWanted:simplaylist_config::getConfigBool(simplaylist_config::kAlbumColors,
                                                                 simplaylist_config::kDefaultAlbumColors)];
}

- (void)setAlbumColorsWanted:(BOOL)wanted {
    dispatch_assert_queue(dispatch_get_main_queue());
    // Off: what's decoded keeps its wash, and the view draws none. On again: nothing, so of the changes a turn on posts
    // only the first clears. The turn on itself: memory and what's on its way go, the store stays, so covers come back
    // from it decoded with their washes. A decode under way when this runs is from before the clear's epoch and
    // generation, and is dropped.
    if (simplaylist::art::followWashWanted(wanted)) [self clearCache];
}

// Every read and recheck from before this has its epoch out of date by the time this gets to the lane. A load has no
// epoch, but its generation is as old, so a fetch still out doesn't write, and clearCache took its load away, so it
// doesn't deliver either. A read or a recheck ahead of this on the lane drops itself, and what was past that check gets
// deleted here. The redraw clearCache asks for comes later on main, so a read it causes is behind this.
- (void)clearArtStoreWithCompletion:(nullable dispatch_block_t)completion {
    [self clearCache];
    dispatch_async(_lane, ^{
        @autoreleasepool {
            if (simplaylist::hostIsShuttingDown()) return;
            self->_checked.clear();
            self->_coversRead.clear();
            self->_seenThisSession.clear();
            self->_store->clear();
            if (completion) dispatch_async(dispatch_get_main_queue(), completion);
        }
    });
}

- (void)artStoreBytesWithCompletion:(void (^)(uint64_t bytes))completion {
    dispatch_async(_lane, ^{
        @autoreleasepool {
            const uint64_t bytes = self->_store->bytesOnDisk();
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(bytes);
            });
        }
    });
}

+ (void)sweepArtStore {
    AlbumArtCache *cache = [self sharedCache];
    dispatch_async(cache->_lane, ^{
        @autoreleasepool {
            if (simplaylist::hostIsShuttingDown()) return;
            SPL_BEGIN(art_sweep);
            cache->_store->sweep();
            SPL_END(art_sweep);
        }
    });
}

@end

#if SIMPLAYLIST_PROBE
@implementation AlbumArtCache (OpenPathProbe)

- (NSUInteger)probePendingLoadCount {
    return _queue.pendingVisible();
}

- (NSUInteger)probeLoadsOutCount {
    return _queue.startedCount() + _readsOut;
}

- (NSUInteger)probeStopRechecks {
    dispatch_assert_queue(dispatch_get_main_queue());
    g_probeRechecksStopped.store(true, std::memory_order_relaxed);
    @autoreleasepool {
        [_recheckQueue cancelAllOperations];
        _recheckQueue.suspended = NO;
    }
    // One goes out for each recheck, and a recheck that was only just starting gets its own on the next call.
    std::vector<std::shared_ptr<ArtTicket>> running;
    {
        std::lock_guard<std::mutex> lock(_recheckMutex);
        if (std::shared_ptr<ArtTicket> ticket = _recheckRunning.lock()) running.push_back(std::move(ticket));
        _recheckRunning.reset();
    }
    sendAborts(std::move(running));
    return (NSUInteger)_rechecksQueued.load(std::memory_order_relaxed);
}

+ (void)probeSetArtFault:(NSDictionary *)fault {
    ArtFault parsed;
    id delay = fault[@"delay_ms"];
    if ([delay isKindOfClass:[NSNumber class]]) parsed.delayMs = [(NSNumber *)delay longLongValue];
    id answer = fault[@"answer"];
    if ([answer isKindOfClass:[NSString class]]) {
        if ([answer isEqualToString:@"io"]) parsed.answer = ArtFault::Io;
        if ([answer isEqualToString:@"noart"]) parsed.answer = ArtFault::NoArt;
        if ([answer isEqualToString:@"hang"]) parsed.answer = ArtFault::Hang;
    }
    id recheck = fault[@"recheck"];
    if ([recheck isKindOfClass:[NSNumber class]]) parsed.recheck = [(NSNumber *)recheck boolValue];
    g_artFault = parsed;
}

+ (void)probeSetArtSlotsTotal:(NSUInteger)total background:(NSUInteger)background {
    dispatch_assert_queue(dispatch_get_main_queue());
    g_artSlots = ArtLoadSlots{total, background};
    // A cache made before the plan was read, if anything has asked for art yet. Nothing loads before the plan's start.
    AlbumArtCache *cache = g_sharedCache;
    if (cache) cache->_loadQueue.maxConcurrentOperationCount = (NSInteger)total;
}

@end
#endif  // SIMPLAYLIST_PROBE
