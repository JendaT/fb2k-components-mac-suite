//
//  AlbumArtCache.mm
//  foo_simplaylist_mac
//

#import "AlbumArtCache.h"

#import "ArtPlatform.h"
#import "Services.h"
#include "ConfigHelper.h"
#include "OpenPathTimers.h"
#include "ShutdownGate.h"
#import "SimPlaylistNotifications.h"
#include "../Integration/LayoutCache.h"
#import "../UI/AlbumArtPlaceholder.h"
#include "fb2k/SdkServices.h"
#include "simplaylist/ArtCacheEngine.h"
#include "simplaylist/ArtImageRules.h"
#include "simplaylist/ArtWash.h"
#include "simplaylist/fb2k/ArtHostTracks.h"

#include <atomic>
#include <memory>
#include <optional>
#include <string>
#include <utility>

namespace {

bool albumColorsWanted() {
    return simplaylist_config::getConfigBool(simplaylist_config::kAlbumColors, simplaylist_config::kDefaultAlbumColors);
}

void postArtChanged(const std::string *cover) {
    NSString *announced = cover ? [NSString stringWithUTF8String:cover->c_str()] : nil;
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistArtChangedNotification
                                                        object:nil
                                                      userInfo:announced ? @{SimPlaylistArtChangedKey: announced} : nil];
}

std::vector<art::ArtCacheEngine::Want> engineWants(const std::vector<ArtWant> &wants) {
    std::vector<art::ArtCacheEngine::Want> out;
    out.reserve(wants.size());
    for (const ArtWant &want : wants) out.push_back({want.key, art::makeArtJob(want.payload, simplaylist::hostQuitGate())});
    return out;
}

// A plan's art_slots, or the build's. Main thread.
art::ArtLoadSlots g_artSlots = art::kArtLoadSlots;

#if SIMPLAYLIST_PROBE
// A plan's art_fault: what a slow or absent volume would do to a fetch, at the start of every fetch.
struct ArtFault {
    enum Answer { Real, Io, NoArt, Hang };
    int64_t delayMs = 0;
    Answer answer = Real;
    bool recheck = true;
};
ArtFault g_artFault;
// A plan's end: see probeStopRechecks.
std::atomic<bool> g_probeRechecksStopped{false};

// Not a host call and it cuts nothing off: the abort and the flag are polled, as a host call polls them.
void artFaultWait(const art::ArtTrack &track) {
    const uint64_t until = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + (uint64_t)g_artFault.delayMs * NSEC_PER_MSEC;
    while (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < until) {
        if (simplaylist::hostIsShuttingDown() || track.isAborting()) return;
        usleep(2000);
    }
}

// As a kernel wait does: nothing ends it, and the flag gets it only a second later.
void artFaultHang() {
    while (!simplaylist::hostIsShuttingDown()) usleep(2000);
    usleep(1000 * 1000);
}

std::optional<art::ArtAnswer> artFaultAnswer(const art::ArtTrack &track) {
    artFaultWait(track);
    if (g_artFault.answer == ArtFault::Hang) artFaultHang();
    if (g_artFault.answer == ArtFault::Io) return art::ArtAnswer::Failed;
    if (g_artFault.answer == ArtFault::NoArt) return art::ArtAnswer::NotFound;
    return std::nullopt;
}

struct ProbeTrace final : art::ArtTrace {
    void mark(art::ArtMark what, int32_t a, int32_t b, int32_t c) override {
        switch (what) {
            case art::ArtMark::Request: SPL_MARK(art_req); break;
            case art::ArtMark::RequestOver: SPL_MARK(art_req_over); break;
            case art::ArtMark::LoadStart: SPL_MARK(art_op); break;
            case art::ArtMark::LoadBegin: SPL_BEGIN(art_mgr); break;
            case art::ArtMark::LoadEnd: SPL_END(art_mgr, a); break;
            case art::ArtMark::LoadOverBegin: SPL_BEGIN(art_mgr_over); break;
            case art::ArtMark::LoadOverEnd: SPL_END(art_mgr_over, a); break;
            case art::ArtMark::HostBegin: SPL_BEGIN(art_host); break;
            case art::ArtMark::HostEnd: SPL_END(art_host, a); break;
            case art::ArtMark::RecheckBegin: SPL_BEGIN(art_recheck); break;
            case art::ArtMark::RecheckEnd: SPL_END(art_recheck, a, b); break;
            case art::ArtMark::ReadBegin: SPL_BEGIN(art_store); break;
            case art::ArtMark::ReadEnd: SPL_END(art_store, a, b); break;
            case art::ArtMark::SweepBegin: SPL_BEGIN(art_sweep); break;
            case art::ArtMark::SweepEnd: SPL_END(art_sweep); break;
            case art::ArtMark::Done: SPL_MARK(art_done, a); break;
            case art::ArtMark::DoneOver: SPL_MARK(art_done_over, a); break;
            case art::ArtMark::Stale: SPL_MARK(art_stale, a, b, c); break;
        }
    }
};
#endif  // SIMPLAYLIST_PROBE

art::ArtPlatform artPlatform() {
    art::ArtPlatform platform;
    platform.files = jl::makeFiles();
    platform.executor = jl::makeExecutor();
    platform.clock = jl::makeClock();
    platform.log = jl::fb2kx::makeConsoleLog("[SimPlaylist]");
    platform.pictures = simplaylist::art::makeArtPictures();
    platform.folders = simplaylist::art::makeArtFolders();
#if SIMPLAYLIST_PROBE
    platform.trace = std::make_shared<ProbeTrace>();
    platform.beforeFetch = artFaultAnswer;
    platform.mayRecheck = [] { return g_artFault.recheck && !g_probeRechecksStopped.load(std::memory_order_relaxed); };
#endif
    return platform;
}

}  // namespace

@implementation AlbumArtCache {
    // Never deleted: this object lives as long as the process.
    art::ArtCacheEngine *_engine;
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
    if (AlbumArtCache *cache = g_sharedCache) cache->_engine->stopForShutdown();
}

+ (void)tracksDidChange:(metadb_handle_list_cref)tracks {
    // Nil if nothing has asked for art, and then nothing's held.
    AlbumArtCache *cache = g_sharedCache;
    if (!cache || !art::ArtCacheEngine::isWorthChecking(tracks.get_count())) return;
    cache->_engine->tracksChanged(art::makeArtChange(tracks, simplaylist::hostQuitGate()));
}

+ (void)removePanel:(uint64_t)panel {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self removePanel:panel];
        });
        return;
    }
    if (AlbumArtCache *cache = g_sharedCache) cache->_engine->removePanel(panel);
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _engine = new art::ArtCacheEngine(artPlatform(), simplaylist::artStore(), simplaylist::hostQuitGate(), g_artSlots, postArtChanged);

        // Album colors (ArtWash.h): with the option already on at launch, the first decodes carry their washes and
        // nothing is cleared. On main, as the cache is made there. From then on the cache follows the stored option on
        // each settings change itself: it can exist with no panel (Preferences' size readout makes it), and a panel
        // made after a change sees no change.
        art::setWashWanted(albumColorsWanted());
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

// dispatch_assert_queue, not NSAssert: assertions are compiled out in Release, and the engine has no lock behind the
// convention.
- (art::ArtCacheEngine &)mainEngine {
    dispatch_assert_queue(dispatch_get_main_queue());
    return *_engine;
}

- (nullable NSImage *)cachedImageForKey:(const std::string &)key {
    return simplaylist::art::imageOf(self.mainEngine.cached(key));
}

- (BOOL)isKeyOutOfDate:(const std::string &)key {
    return self.mainEngine.isOutOfDate(key);
}

- (nullable NSImage *)standInImageForCover:(const std::string &)cover pixels:(int)pixels {
    return simplaylist::art::imageOf(self.mainEngine.standIn(cover, pixels));
}

- (BOOL)hasNoImageForCover:(const std::string &)cover {
    return self.mainEngine.hasNoImage(cover);
}

- (BOOL)hasConfirmedNoArtForCover:(const std::string &)cover {
    return self.mainEngine.hasConfirmedNoArt(cover);
}

- (uint64_t)generation {
    return _engine->generation();
}

- (uint64_t)newPanel {
    return self.mainEngine.newPanel();
}

- (BOOL)isKey:(const std::string &)key wantedByPanel:(uint64_t)panel {
    return self.mainEngine.isWanted(panel, key);
}

- (BOOL)isWaitingForArtInView {
    return self.mainEngine.pendingInView() > 0;
}

- (void)setWantedVisible:(std::vector<ArtWant>)visible
                overscan:(std::vector<ArtWant>)overscan
                forPanel:(uint64_t)panel {
    self.mainEngine.setWanted(panel, engineWants(visible), engineWants(overscan));
}

// Called on the main thread by NSWorkspace when a volume finishes mounting.
- (void)volumeDidMount:(NSNotification *)notification {
    // From outside, so in no list operation's lines (SPL_CONSOLE_ASIDE).
    SPL_CONSOLE_ASIDE();
    _engine->volumeMounted();
}

- (void)clearCache {
    self.mainEngine.clear();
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
    self.mainEngine.setAlbumColorsWanted(albumColorsWanted());
}

- (void)clearArtStoreWithCompletion:(nullable dispatch_block_t)completion {
    self.mainEngine.clearStore(completion ? std::function<void()>(completion) : nullptr);
}

- (void)artStoreBytesWithCompletion:(void (^)(uint64_t bytes))completion {
    _engine->storeBytes(completion);
}

+ (void)sweepArtStore {
    [self sharedCache]->_engine->sweepStore();
}

@end

#if SIMPLAYLIST_PROBE
@implementation AlbumArtCache (OpenPathProbe)

- (NSUInteger)probePendingLoadCount {
    return _engine->pendingInView();
}

- (NSUInteger)probeLoadsOutCount {
    return _engine->loadsOut();
}

- (NSUInteger)probeStopRechecks {
    g_probeRechecksStopped.store(true, std::memory_order_relaxed);
    return (NSUInteger)self.mainEngine.stopRechecks();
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
    g_artSlots = art::ArtLoadSlots{total, background};
    // A cache made before the plan was read, if anything has asked for art yet. Nothing loads before the plan's start.
    if (AlbumArtCache *cache = g_sharedCache) cache->_engine->setSlots(g_artSlots);
}

@end
#endif  // SIMPLAYLIST_PROBE

simplaylist::art::ArtCacheEngine &simplaylist::artCacheEngine() { return [AlbumArtCache sharedCache].mainEngine; }
