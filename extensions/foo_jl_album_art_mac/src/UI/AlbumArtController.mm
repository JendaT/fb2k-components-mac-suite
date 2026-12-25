//
//  AlbumArtController.mm
//  foo_jl_album_art_mac
//
//  Main controller implementation
//
//  Two views share this controller and AlbumArtView, its root:
//  - Classic, the panel as it has always been: the image fitted to the panel,
//    hover arrows that change this panel's artwork type, one fetch per call.
//  - Hero (the default, album_art/HeroSettings.h says which a panel shows): an
//    AlbumArtHeroView over AlbumArtView's art area. One extractor session per
//    track fetches every image the track has; the start image is decoded off
//    main with its palette and backdrops; the others are decoded on demand,
//    at most two kept. Steps (arrows, dots, keys, swipe, type items, the
//    slideshow) only change which image is shown: they never write a setting
//    or refetch. A track change while the view is hidden waits until it is
//    shown. The same track again returns early.
//  Remote search, the lightbox and save/embed work the same in both; in Hero
//  AlbumArtView's footer opens under the hero, which lays out into the rest.
//

#import "AlbumArtController.h"
#import "../Core/TrackMetadata.h"
#import "../Core/TrackMetadata+FB2K.h"
#import "../Core/ArtworkResult.h"
#import "../Core/ArtworkEmbedController.h"
#import "../Core/RemoteArtworkTypes.h"
#import "../../../../shared/NetworkReachability.h"
#include "album_art/ArtSettings.h"
#include "album_art/HeroArtSet.h"
#include "album_art/HeroImageSizes.h"
#include "../Core/ArtPaletteImage.h"
#include "../Core/HeroBackdropImage.h"
#include "../Core/HeroImage.h"
#include "album_art/HeroSettings.h"
#include "album_art/HostGate.h"
#include "album_art/fb2k/ArtFetch.h"
#include "album_art/fb2k/ArtPanels.h"
#include "fb2k/SdkServices.h"
#include "Bridge.h"

#include <atomic>
#include <memory>
#include <optional>
#include <string>

using jl::album_art::ArtFetchWork;
using jl::album_art::ArtPanels;
using jl::album_art::ArtTickets;
using jl::album_art::artTickets;
using jl::album_art::ArtworkType;
using jl::album_art::artworkTypeName;
using jl::album_art::ViewChoice;

NSNotificationName const JLAlbumArtSettingsChangedNotification = @"JLAlbumArtSettingsChangedNotification";

static const NSTimeInterval kErrorAutoHideDelay = 3.0;

// Art fetches run side by side, as before the shutdown gate: a slow read (music
// on a network mount) must not hold up the next track's fetch. Each fetch
// still holds its place in the gate, a newer one aborts the one before it, and
// the generation drops a result that comes back out of order.
static dispatch_queue_t AlbumArtFetchQueue() {
    return dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
}

static jl::SettingsStore &Settings() {
    static auto *const store = new std::shared_ptr<jl::SettingsStore>(jl::fb2kx::makeSettingsStore());
    return **store;
}

static NSData *_Nullable DataOrNil(const jl::SharedBytes &bytes) { return bytes ? jl::data(bytes) : nil; }

static NSArray<NSNumber *> *TypeNumbers(const std::vector<int> &types) {
    NSMutableArray<NSNumber *> *numbers = [NSMutableArray arrayWithCapacity:types.size()];
    for (int type : types) [numbers addObject:@(type)];
    return numbers;
}

// Between the callbacks and the panel, which it doesn't keep alive.
namespace {
class PanelLink : public jl::album_art::ArtPanel {
public:
    explicit PanelLink(AlbumArtController *controller) : _controller(controller) {}
    void trackSourceChanged() override { [_controller trackSourceChanged]; }
    void playingTrackInfoChanged() override { [_controller playingTrackInfoChanged]; }
    void tracksChanged(metadb_handle_list_cref tracks) override {
        AlbumArtController *controller = _controller;  // a message to nil would still make the reference
        if (controller) [controller tracksDidChange:tracks];
    }
    void releaseTracksForQuit() override { [_controller releaseTracksForQuit]; }

private:
    __weak AlbumArtController *_controller;
};
}  // namespace

// What one Hero fetch has delivered so far, on main. The start image comes
// through the decode queue, so the other types' bytes usually arrive first;
// they wait here, and the start image adopts them.
@interface AlbumArtHeroFetch : NSObject
@property (nonatomic, assign) uint64_t generation;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSData *> *bytes;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *failed;
@property (nonatomic, copy, nullable) NSArray<NSNumber *> *available;  // the latest list the fetch sent
@property (nonatomic, assign) BOOL firstApplied;
@end

@implementation AlbumArtHeroFetch
@end

// The Hero's text for a track, on main: title (the file name when untagged),
// artist and album. The playing track is formatted through playback control,
// so a radio stream's title shows. The scripts are compiled once.
static void HeroFormatText(const metadb_handle_ptr &track, NSString **title, NSString **artist, NSString **album) {
    static titleformat_object::ptr s_title, s_artist, s_album;
    static bool compiled = false;
    *title = @"";
    *artist = @"";
    *album = @"";
    if (!track.is_valid()) return;
    try {
        if (!compiled) {
            auto compiler = titleformat_compiler::get();
            compiler->compile_safe(s_title, "%title%");
            compiler->compile_safe(s_artist, "[%artist%]");
            compiler->compile_safe(s_album, "[%album%]");
            compiled = true;
        }
        auto pc = playback_control::get();
        auto format = [&](const titleformat_object::ptr &script) -> NSString * {
            pfc::string8 out;
            if (!script.is_valid()) return @"";
            pc->playback_format_title_ex(track, nullptr, out, script, nullptr, playback_control::display_level_all);
            return [NSString stringWithUTF8String:out.c_str()] ?: @"";
        };
        *title = format(s_title);
        *artist = format(s_artist);
        *album = format(s_album);
    } catch (...) {
        // Leave whatever was formatted; an empty line collapses
    }
}

@interface AlbumArtController () {
    // Where a host put this panel (JL Shell's jl_host and jl_slot), parsed
    // once at init. Classic outside the shell.
    jl::HostSlot _hostSlot;
    // Bumped by every fetch started and by a stop, on main: a result whose
    // generation is no longer current came back out of order and is dropped.
    uint64_t _generation;
    // The same number for the worker and decode queues, so they can skip work
    // that is already stale.
    std::shared_ptr<std::atomic<uint64_t>> _latestGeneration;
    // The latest fetch out for this panel, for its abort when a newer one
    // starts (each fetch aborts the one before it). Weak: only the fetch's
    // block owns its ticket.
    ArtTickets::Ticket::weak_type _runningJob;
    std::shared_ptr<PanelLink> _panelLink;
    // Hero decodes: no host calls, so no place in the gate.
    dispatch_queue_t _decodeQueue;

    // Which view, and why
    ViewChoice _viewChoice;
    std::optional<std::string> _viewParam;  // the layout's view=, as given
    BOOL _typeGiven;                        // the layout gave type= (Classic unless view= says)
    BOOL _sessionView;                      // a menu choice made while the layout decides

    // Hero, main thread
    AlbumArtHeroView *_heroView;
    AlbumArtHeroFetch *_heroFetch;          // the current generation's deliveries
    AlbumArtHeroArt *_heroArt;              // palette and backdrops; nil: no art shown
    NSArray<NSNumber *> *_heroTypes;        // the images, in enum order
    NSMutableDictionary<NSNumber *, NSData *> *_heroBytes;
    NSMutableDictionary<NSNumber *, AlbumArtHeroImage *> *_heroDecoded;  // at most current and next
    NSMutableSet<NSNumber *> *_heroDecoding;
    NSInteger _heroShownType;               // -1: none
    // Bumped when a start image lands and when the state is cleared: a decode
    // lands only in the art set whose bytes it read (HeroArtSet.h).
    uint64_t _heroArtSet;
    NSInteger _heroWantedType;              // a step waiting for its decode; -1: none
    BOOL _heroWantedBySlideshow;
    BOOL _heroPending;                      // a fetch waits for the view to be shown
    BOOL _heroPendingKeepType;
    BOOL _slideshowOn;
    int _slideshowSeconds;
}
@property (nonatomic, strong) AlbumArtView *artView;
@property (nonatomic, assign) ArtworkType currentType;
@property (nonatomic, assign) ArtworkType defaultType;  // From layout params
@property (nonatomic, assign) BOOL isSquare;
@property (nonatomic, assign) BOOL isZoomable;
@property (nonatomic, strong) NSArray<NSNumber*> *availableTypes;
@property (nonatomic, assign) metadb_handle_ptr currentTrack;

// Remote artwork search
@property (nonatomic, strong) RemoteArtworkSearchController *searchController;
@property (nonatomic, strong) NSArray<ArtworkResult *> *searchResults;
// Thumbnails keyed by thumbnail URL string: the results array is re-sorted
// as sources respond, so index-based keys would attach images to the wrong
// results
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSImage *> *thumbnailCache;
// In-flight thumbnail downloads, so the same URL is not requested twice and
// pending downloads can be cancelled when the search state is cleared
@property (nonatomic, strong) NSMutableArray<NSURLSessionDataTask *> *thumbnailTasks;
@property (nonatomic, strong) NSMutableSet<NSString *> *inFlightThumbnailKeys;
// Results currently shown in the footer (subset of searchResults with
// loaded thumbnails, in display order) - used to resolve thumbnail clicks
@property (nonatomic, strong) NSArray<ArtworkResult *> *displayedResults;

// Lightbox
@property (nonatomic, strong) ArtworkLightboxController *lightboxController;

// Save
@property (nonatomic, strong) ArtworkSaveController *saveController;

// Footer state generation counter for race-safe auto-hide
@property (nonatomic, assign) NSUInteger footerStateGeneration;
@end

@implementation AlbumArtController

- (instancetype)init {
    return [self initWithParameters:nil];
}

- (instancetype)initWithParameters:(NSDictionary<NSString*, NSString*>*)params {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        // Parse layout parameters
        _defaultType = ArtworkType::Front;
        _isSquare = NO;
        _isZoomable = NO;

        _hostSlot = jl::hostSlot(jl::hostParameters(params));
        _generation = 0;
        _latestGeneration = std::make_shared<std::atomic<uint64_t>>(0);
        _decodeQueue = dispatch_queue_create("albumart.decode",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
        _heroShownType = -1;
        _heroWantedType = -1;
        _heroTypes = @[];

        if (params) {
            // Parse type parameter (only a string: the host builds this dictionary)
            id typeStr = params[@"type"];
            if ([typeStr isKindOfClass:[NSString class]]) {
                _defaultType = jl::album_art::parseArtworkType(jl::str((NSString *)typeStr));
                _typeGiven = [(NSString *)typeStr length] > 0;
            }

            // Parse square parameter
            if (params[@"square"]) {
                _isSquare = YES;
            }

            // Parse zoomable parameter
            if (params[@"zoomable"]) {
                _isZoomable = YES;
            }

            // view=hero or view=classic decides this panel's view
            id viewStr = params[@"view"];
            if ([viewStr isKindOfClass:[NSString class]]) {
                const char *v = [(NSString *)viewStr UTF8String];
                if (v) _viewParam = std::string(v);
            }
        }

        // A type picked from the menu lasts for the panel's session. Panels
        // have no identity that survives a restart, so nothing is stored per
        // panel (the old per-instance key was written under a GUID made fresh
        // each time and never read back).
        _currentType = _defaultType;

        _availableTypes = @[];

        _viewChoice = jl::album_art::resolveView(_viewParam, _typeGiven, [self storedView]);
        [self readSlideshowSettings];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(settingsChanged:)
                                                     name:JLAlbumArtSettingsChangedNotification
                                                   object:nil];

        // Initialize search controller
        _searchController = [[RemoteArtworkSearchController alloc] init];
        _searchController.delegate = self;
        _thumbnailCache = [NSMutableDictionary dictionary];
        _thumbnailTasks = [NSMutableArray array];
        _inFlightThumbnailKeys = [NSMutableSet set];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    ArtPanels::instance().remove(_panelLink.get());
    [_heroView stopSlideshow];
    [self abortRunningJob];
}

- (void)loadView {
    self.artView = [[AlbumArtView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    self.artView.delegate = self;
    self.artView.isSquare = self.isSquare;
    self.artView.isZoomable = self.isZoomable;
    self.artView.artworkTypeName = [NSString stringWithUTF8String:artworkTypeName(self.currentType)];
    self.view = self.artView;
    if (_viewChoice == ViewChoice::Hero) {
        [self installHeroView];
    }
}

- (void)viewDidLoad {
    [super viewDidLoad];

    // Register for playback callbacks
    if (!_panelLink) _panelLink = std::make_shared<PanelLink>(self);
    ArtPanels::instance().add(_panelLink);

    // Check if there's a currently playing track
    metadb_handle_ptr currentTrack = [self trackToShow];
    if (currentTrack.is_valid()) {
        if (_heroView) {
            [self heroShowTrack:currentTrack forced:NO keepType:NO];
        } else {
            [self handleNewTrack:currentTrack];
        }
    }
}

#pragma mark - Settings

- (std::optional<std::string>)storedView {
    return jl::album_art::storedView(Settings(), _hostSlot);
}

- (void)readSlideshowSettings {
    const jl::album_art::Slideshow slideshow = jl::album_art::storedSlideshow(Settings());
    _slideshowOn = slideshow.on;
    _slideshowSeconds = slideshow.seconds;
}

- (void)postSettingsChanged {
    [[NSNotificationCenter defaultCenter] postNotificationName:JLAlbumArtSettingsChangedNotification object:nil];
}

- (void)settingsChanged:(NSNotification *)note {
    [self readSlideshowSettings];
    if (_heroView) {
        _heroView.slideshowEnabled = _slideshowOn;
        _heroView.slideshowInterval = _slideshowSeconds;
    }
    if (!_sessionView && !jl::album_art::viewParamDecides(_viewParam, _typeGiven)) {
        [self requestView:jl::album_art::resolveView(std::nullopt, false, [self storedView])];
    }
}

// A turn later: the choice usually comes from a menu the Hero view is still
// unwinding, and switching removes that view.
- (void)requestView:(ViewChoice)view {
    __weak AlbumArtController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        AlbumArtController *strongSelf = weakSelf;
        if (!strongSelf || jl::album_art::hostIsShuttingDown()) return;
        [strongSelf switchToView:view];
    });
}

#pragma mark - View switching

- (void)installHeroView {
    if (_heroView) return;
    _heroView = [[AlbumArtHeroView alloc] initWithFrame:self.artView.bounds];
    _heroView.delegate = self;
    _heroView.inShellSlot = jl::inShell(_hostSlot);
    _heroView.slideshowEnabled = _slideshowOn;
    _heroView.slideshowInterval = _slideshowSeconds;
    _heroView.footerIdle = self.artView.footerState == AlbumArtFooterStateIdle;
    self.artView.heroMode = YES;
    self.artView.heroView = _heroView;
    self.artView.image = nil;  // Classic's image isn't drawn in Hero
}

- (void)removeHeroView {
    if (!_heroView) return;
    [_heroView stopSlideshow];
    _heroView.delegate = nil;
    self.artView.heroView = nil;
    self.artView.heroMode = NO;
    _heroView = nil;
    [self heroClearTrackState];
    _heroPending = NO;
}

// The view changes at runtime: the panel shows its track again in the new one.
- (void)switchToView:(ViewChoice)view {
    if (view == _viewChoice) return;
    _viewChoice = view;
    if (!self.isViewLoaded) return;  // loadView sets it up
    [self abortRunningJob];
    [self bumpGeneration];

    if (view == ViewChoice::Hero) {
        [self installHeroView];
    } else {
        [self removeHeroView];
    }
    metadb_handle_ptr track = [self trackToShow];
    if (!track.is_valid()) {
        [self handlePlaybackStop];
    } else if (_heroView) {
        [self heroShowTrack:track forced:YES keepType:NO];
    } else {
        [self handleNewTrack:track];
    }
}

#pragma mark - Playback Callbacks

- (metadb_handle_ptr)trackToShow {
    return ArtPanels::instance().trackFor(jl::album_art::trackSourceFor(_hostSlot, _viewChoice));
}

- (void)trackSourceChanged {
    metadb_handle_ptr track = [self trackToShow];
    if (!track.is_valid()) {
        [self handlePlaybackStop];
    } else if (_heroView) {
        [self heroShowTrack:track forced:NO keepType:NO];
    } else {
        [self handleNewTrack:track];
    }
}

- (void)releaseTracksForQuit {
    _currentTrack.release();
    [self bumpGeneration];
    [_heroView stopSlideshow];
    [self heroClearTrackState];
    _heroPending = NO;
}

- (void)playingTrackInfoChanged {
    if ([self heroShowsCurrentTrack]) [self heroUpdateText];
}

- (void)tracksDidChange:(metadb_handle_list_cref)items {
    if (![self heroShowsCurrentTrack]) return;
    if (metadb_handle_list_helper::bsearch_by_pointer(items, self.currentTrack) < items.get_count()) {
        [self heroUpdateText];
    }
}

- (void)handleNewTrack:(metadb_handle_ptr)track {
    if (jl::album_art::hostIsShuttingDown()) return;

    // Refresh and saves land here too: the Hero refetches, keeping its image
    if (_heroView) {
        [self heroShowTrack:track forced:YES keepType:YES];
        return;
    }

    BOOL isTrackChange = !self.currentTrack.is_valid() || self.currentTrack != track;
    self.currentTrack = track;

    // A stale search or its results belong to the previous track
    if (isTrackChange) {
        [self clearSearchState];
    }

    [self startFetchForTrack:track];
}

- (void)bumpGeneration {
    ++_generation;
    _latestGeneration->store(_generation);
}

// Fetches the available types and the current type's image off main, in a
// place in the shutdown gate, and shows them unless a newer fetch or a stop
// came first. No block here captures a track handle of its own: the handle
// lives only in the ticket, which the worker's block owns, so it is released
// before the place is given up. The hop back to main captures plain data.
- (void)startFetchForTrack:(const metadb_handle_ptr&)track {
    if (jl::album_art::hostIsShuttingDown()) return;
    const ArtTickets::Ticket ticket = artTickets().make(track);
    if (!*ticket) return;

    [self abortRunningJob];
    _runningJob = ticket;
    [self bumpGeneration];
    const uint64_t generation = _generation;
    const ArtworkType type = self.currentType;
    __weak AlbumArtController *weakSelf = self;

    dispatch_async(AlbumArtFetchQueue(), ^{
        ArtFetchWork &work = ticket->value();
        // Queued work that a newer fetch or the quit overtook makes no host call
        if (work.abort.is_aborting() || jl::album_art::hostIsShuttingDown()) return;

        NSArray<NSNumber *> *available = TypeNumbers(jl::album_art::availableTypes(work.track, work.abort));
        if (work.abort.is_aborting() || jl::album_art::hostIsShuttingDown()) return;

        NSImage *image = nil;
        @autoreleasepool {
            NSData *bytes = DataOrNil(jl::album_art::fetchArtwork(work.track, type, work.abort));
            if (bytes) image = [[NSImage alloc] initWithData:bytes];
        }
        if (work.abort.is_aborting() || jl::album_art::hostIsShuttingDown()) return;

        dispatch_async(dispatch_get_main_queue(), ^{
            AlbumArtController *strongSelf = weakSelf;
            if (!strongSelf || jl::album_art::hostIsShuttingDown() || generation != strongSelf->_generation) return;
            strongSelf.availableTypes = available;
            [strongSelf updateNavigationArrows];
            strongSelf.artView.image = image;
            strongSelf.artView.artworkTypeName = [NSString stringWithUTF8String:artworkTypeName(strongSelf.currentType)];
        });
    });
    // Freeing the block frees the ticket: the track goes, then the place.
}

- (void)abortRunningJob {
    ArtTickets::Ticket running = _runningJob.lock();
    _runningJob.reset();
    if (running) artTickets().stop({std::move(running)});
}

- (void)handlePlaybackStop {
    // A fetch still out belongs to the track that stopped
    [self abortRunningJob];
    [self bumpGeneration];

    // The ivar: the property's getter returns a copy
    _currentTrack.release();
    [self clearSearchState];
    self.availableTypes = @[];

    if (_heroView) {
        _heroPending = NO;
        [self heroClearTrackState];
        [_heroView showNoTrackWithTransition:AlbumArtHeroTransitionTrack];
        return;
    }

    self.artView.image = nil;
    self.artView.canNavigatePrevious = NO;
    self.artView.canNavigateNext = NO;
    [self.artView refreshDisplay];
}

#pragma mark - Hero: fetch and decode

- (BOOL)heroShowsCurrentTrack {
    return _heroView && self.currentTrack.is_valid() && _heroFetch && _heroFetch.firstApplied &&
           _heroFetch.generation == _generation;
}

- (void)heroClearTrackState {
    ++_heroArtSet;
    _heroFetch = nil;
    _heroArt = nil;
    _heroTypes = @[];
    _heroBytes = nil;
    _heroDecoded = nil;
    _heroDecoding = nil;
    _heroShownType = -1;
    _heroWantedType = -1;
    _heroWantedBySlideshow = NO;
}

// The Hero shows a track: the same one again returns early unless forced
// (refresh, saves, a view switch); keepType keeps the shown image's type when
// the track is the same. Hidden or windowless, the fetch waits (no I/O) and
// what's on screen stays until the new image lands. From "Not Playing" (a new
// Hero, or after a stop) the track's text shows at once over the placeholder,
// and the cover follows when its image lands; from another track, text and
// cover change together.
- (void)heroShowTrack:(const metadb_handle_ptr &)track forced:(BOOL)forced keepType:(BOOL)keepType {
    if (jl::album_art::hostIsShuttingDown()) return;
    const BOOL isChange = !self.currentTrack.is_valid() || self.currentTrack != track;
    if (!isChange && !forced) return;
    if (isChange) {
        self.currentTrack = track;
        [self clearSearchState];
    }
    if (!_heroView.showsTrack) {
        [self heroUpdateText];
        [_heroView showArt:nil cover:nil transition:AlbumArtHeroTransitionNone];
    }
    const BOOL keep = keepType && !isChange;
    if (!_heroView.showable) {
        [self abortRunningJob];
        [self bumpGeneration];
        if (isChange) {
            _heroPendingKeepType = NO;
        } else if (!_heroPending) {
            _heroPendingKeepType = keep;
        }
        _heroPending = YES;
        return;
    }
    [self heroStartFetchKeepingType:keep];
}

- (void)heroStartFetchKeepingType:(BOOL)keep {
    if (jl::album_art::hostIsShuttingDown() || !self.currentTrack.is_valid()) return;
    const ArtTickets::Ticket ticket = artTickets().make(self.currentTrack);
    if (!*ticket) return;

    [self abortRunningJob];
    _runningJob = ticket;
    [self bumpGeneration];
    _heroPending = NO;
    const uint64_t generation = _generation;
    AlbumArtHeroFetch *fetch = [[AlbumArtHeroFetch alloc] init];
    fetch.generation = generation;
    fetch.bytes = [NSMutableDictionary dictionary];
    fetch.failed = [NSMutableSet set];
    _heroFetch = fetch;

    // The palette and backdrops always come from the track's start image (the
    // layout's type, else Front); a refetch that keeps the shown image (Refresh,
    // a save, an embed) shows that one first.
    const ArtworkType startType = self.defaultType;
    const NSInteger keepType = (keep && _heroShownType >= 0) ? _heroShownType : -1;
    std::shared_ptr<std::atomic<uint64_t>> latest = _latestGeneration;
    dispatch_queue_t decodeQueue = _decodeQueue;
    __weak AlbumArtController *weakSelf = self;

    dispatch_async(AlbumArtFetchQueue(), ^{
        ArtFetchWork &work = ticket->value();
        // Queued work that a newer fetch or the quit overtook makes no host call
        if (work.abort.is_aborting() || jl::album_art::hostIsShuttingDown() || latest->load() != generation) return;

        // Captures the generation, the latest one, the decode queue and a weak
        // self: never the ticket or a track handle.
        const jl::album_art::OnHeroImage onImage = [=](const std::vector<int> &availableTypes, int typeValue,
                                                       jl::SharedBytes imageBytes, bool first,
                                                       jl::SharedBytes sampleBytes) {
            if (jl::album_art::hostIsShuttingDown() || latest->load() != generation) return;
            NSArray<NSNumber *> *available = TypeNumbers(availableTypes);
            NSData *bytes = DataOrNil(imageBytes);
            NSData *paletteBytes = DataOrNil(sampleBytes);
            if (!first) {
                // The other images' bytes go to main as they are; decoded on demand.
                dispatch_async(dispatch_get_main_queue(), ^{
                    AlbumArtController *strongSelf = weakSelf;
                    if (!strongSelf || jl::album_art::hostIsShuttingDown() || generation != strongSelf->_generation) return;
                    [strongSelf heroReceivedBytes:bytes type:typeValue available:available];
                });
                return;
            }
            dispatch_async(decodeQueue, ^{
                if (jl::album_art::hostIsShuttingDown() || latest->load() != generation) return;
                AlbumArtHeroArt *art = nil;
                AlbumArtHeroImage *image = nil;
                if (bytes) {
                    CFDataRef data = (__bridge CFDataRef)bytes;
                    CGImageRef display = albumart_hero::createHeroImage(data, jl::album_art::kHeroDisplayPixels);
                    if (display) {
                        // The palette's sample: the start image when another
                        // one is shown first, else (or if it won't decode)
                        // the shown one.
                        CGImageRef thumb = paletteBytes ? albumart_hero::createHeroImage(
                                                              (__bridge CFDataRef)paletteBytes,
                                                              jl::album_art::kHeroThumbPixels)
                                                        : NULL;
                        if (!thumb) thumb = albumart_hero::createHeroImage(data, jl::album_art::kHeroThumbPixels);
                        CGImageRef sample = thumb ? thumb : display;
                        const jl::palette::Palette palette = albumart::paletteFromImage(sample);
                        CGImageRef dark = albumart_hero::createHeroBackdrop(sample, palette.dark);
                        CGImageRef light = albumart_hero::createHeroBackdrop(sample, palette.light);
                        art = [[AlbumArtHeroArt alloc] initWithPalette:palette backdropDark:dark backdropLight:light];
                        image = [[AlbumArtHeroImage alloc] initWithImage:display];
                        if (dark) CGImageRelease(dark);
                        if (light) CGImageRelease(light);
                        if (thumb) CGImageRelease(thumb);
                        CGImageRelease(display);
                    }
                }
                dispatch_async(dispatch_get_main_queue(), ^{
                    AlbumArtController *strongSelf = weakSelf;
                    if (!strongSelf || jl::album_art::hostIsShuttingDown() || generation != strongSelf->_generation) return;
                    [strongSelf heroApplyArt:art image:image bytes:bytes type:typeValue available:available];
                });
            });
        };
        @autoreleasepool {
            jl::album_art::fetchHeroArt(work.track, startType, static_cast<int>(keepType), true, work.abort, onImage);
        }
    });
    // Freeing the block frees the ticket: the track goes, then the place.
}

// The start image landed (or there is none): the track's art, text and dots.
- (void)heroApplyArt:(AlbumArtHeroArt *)art
               image:(AlbumArtHeroImage *)image
               bytes:(NSData *)bytes
                type:(NSInteger)type
           available:(NSArray<NSNumber *> *)available {
    AlbumArtHeroFetch *fetch = _heroFetch;
    if (!fetch || fetch.generation != _generation || !_heroView) return;
    fetch.firstApplied = YES;

    if (!image) {
        // No art, or the start image didn't decode: the placeholder.
        [self heroClearTrackState];
        _heroFetch = fetch;
        self.availableTypes = @[];
        [self heroUpdateText];
        [_heroView showArt:nil cover:nil transition:AlbumArtHeroTransitionTrack];
        return;
    }

    NSMutableArray<NSNumber *> *types = [(fetch.available ?: available) mutableCopy];
    [types removeObjectsInArray:fetch.failed.allObjects];
    if (![types containsObject:@(type)]) {
        [types addObject:@(type)];
        [types sortUsingSelector:@selector(compare:)];
    }
    // A new art set: a decode asked for before now read the previous one's bytes
    ++_heroArtSet;
    _heroArt = art;
    _heroTypes = [types copy];
    _heroBytes = fetch.bytes;
    _heroBytes[@(type)] = bytes;
    _heroDecoded = [NSMutableDictionary dictionaryWithObject:image forKey:@(type)];
    _heroDecoding = [NSMutableSet set];
    _heroShownType = type;
    _heroWantedType = -1;
    _heroWantedBySlideshow = NO;
    self.availableTypes = _heroTypes;

    [self heroUpdateText];
    [_heroView setPageNames:[self heroPageNames] current:[self heroIndexOfType:type]];
    [_heroView showArt:art cover:image transition:AlbumArtHeroTransitionTrack];
    [_heroView restartSlideshow];
    [self heroDecodeAhead];
}

// Another type's bytes, or nil when its query failed.
- (void)heroReceivedBytes:(NSData *)bytes type:(NSInteger)type available:(NSArray<NSNumber *> *)available {
    AlbumArtHeroFetch *fetch = _heroFetch;
    if (!fetch || fetch.generation != _generation) return;
    fetch.available = available;
    if (bytes) {
        fetch.bytes[@(type)] = bytes;
    } else {
        [fetch.failed addObject:@(type)];
    }
    if (!fetch.firstApplied || !_heroArt) return;
    if (!bytes) {
        [self heroRemoveType:type];
        return;
    }
    if (type == _heroWantedType || type == [self heroNextType]) {
        [self heroRequestDecodeOfType:type];
    }
}

- (void)heroRemoveType:(NSInteger)type {
    NSNumber *key = @(type);
    if (![_heroTypes containsObject:key] || type == _heroShownType) return;
    NSMutableArray<NSNumber *> *types = [_heroTypes mutableCopy];
    [types removeObject:key];
    _heroTypes = [types copy];
    [_heroBytes removeObjectForKey:key];
    [_heroDecoded removeObjectForKey:key];
    if (_heroWantedType == type) _heroWantedType = -1;
    self.availableTypes = _heroTypes;
    [_heroView setPageNames:[self heroPageNames] current:[self heroIndexOfType:_heroShownType]];
    [self heroDecodeAhead];
}

- (NSUInteger)heroIndexOfType:(NSInteger)type {
    const NSUInteger index = [_heroTypes indexOfObject:@(type)];
    return index == NSNotFound ? 0 : index;
}

- (NSArray<NSString *> *)heroPageNames {
    NSMutableArray<NSString *> *names = [NSMutableArray arrayWithCapacity:_heroTypes.count];
    for (NSNumber *type in _heroTypes) {
        [names addObject:[NSString stringWithUTF8String:artworkTypeName(static_cast<ArtworkType>(type.intValue))]];
    }
    return names;
}

// The image after the shown one in slideshow order; -1 with fewer than two.
- (NSInteger)heroNextType {
    if (_heroTypes.count < 2 || _heroShownType < 0) return -1;
    const size_t next = jl::album_art::heroStep([self heroIndexOfType:_heroShownType], _heroTypes.count, 1);
    return _heroTypes[next].integerValue;
}

- (void)heroDecodeAhead {
    const NSInteger next = [self heroNextType];
    if (next >= 0) [self heroRequestDecodeOfType:next];
}

// Keeps the shown image, the next one and one a step waits for.
- (void)heroPruneDecoded {
    if (!_heroDecoded || _heroTypes.count == 0) return;
    NSMutableSet<NSNumber *> *keep = [NSMutableSet set];
    for (size_t index : jl::album_art::heroKeepDecoded([self heroIndexOfType:_heroShownType], _heroTypes.count)) {
        [keep addObject:_heroTypes[index]];
    }
    if (_heroWantedType >= 0) [keep addObject:@(_heroWantedType)];
    for (NSNumber *key in _heroDecoded.allKeys) {
        if (![keep containsObject:key]) [_heroDecoded removeObjectForKey:key];
    }
}

- (void)heroRequestDecodeOfType:(NSInteger)type {
    NSNumber *key = @(type);
    if (!_heroDecoded || _heroDecoded[key] || [_heroDecoding containsObject:key]) return;
    NSData *bytes = _heroBytes[key];
    if (!bytes) return;  // its bytes haven't arrived; their arrival asks again
    [_heroDecoding addObject:key];
    // The bytes belong to the art set shown now, which may still be the
    // previous track's while a new fetch is out: the result lands only there.
    const jl::album_art::HeroDecodeTicket asked{_generation, _heroArtSet};
    std::shared_ptr<std::atomic<uint64_t>> latest = _latestGeneration;
    __weak AlbumArtController *weakSelf = self;
    dispatch_async(_decodeQueue, ^{
        if (jl::album_art::hostIsShuttingDown() || latest->load() != asked.generation) return;
        CGImageRef decoded =
            albumart_hero::createHeroImage((__bridge CFDataRef)bytes, jl::album_art::kHeroDisplayPixels);
        AlbumArtHeroImage *image = decoded ? [[AlbumArtHeroImage alloc] initWithImage:decoded] : nil;
        if (decoded) CGImageRelease(decoded);
        dispatch_async(dispatch_get_main_queue(), ^{
            AlbumArtController *strongSelf = weakSelf;
            if (!strongSelf || jl::album_art::hostIsShuttingDown() ||
                !jl::album_art::heroDecodeLands(asked, strongSelf->_generation, strongSelf->_heroArtSet)) {
                return;
            }
            [strongSelf heroDecoded:image type:type];
        });
    });
}

- (void)heroDecoded:(AlbumArtHeroImage *)image type:(NSInteger)type {
    NSNumber *key = @(type);
    [_heroDecoding removeObject:key];
    if (!_heroArt || ![_heroTypes containsObject:key]) return;
    if (!image) {
        // Bytes that don't decode take their type out of the set
        [self heroRemoveType:type];
        return;
    }
    _heroDecoded[key] = image;
    if (type == _heroWantedType) {
        const BOOL bySlideshow = _heroWantedBySlideshow;
        if (bySlideshow && ![_heroView slideshowGateOpen]) {
            _heroWantedType = -1;
            [self heroPruneDecoded];
            return;
        }
        [self heroShowType:type
                     image:image
                transition:bySlideshow ? AlbumArtHeroTransitionSlideshow : AlbumArtHeroTransitionStep];
        return;
    }
    [self heroPruneDecoded];
}

#pragma mark - Hero: stepping

- (void)heroGoToType:(NSInteger)type bySlideshow:(BOOL)bySlideshow {
    if (!_heroArt || ![_heroTypes containsObject:@(type)]) return;
    if (type == _heroShownType) {
        _heroWantedType = -1;
        return;
    }
    AlbumArtHeroImage *image = _heroDecoded[@(type)];
    if (image) {
        [self heroShowType:type
                     image:image
                transition:bySlideshow ? AlbumArtHeroTransitionSlideshow : AlbumArtHeroTransitionStep];
        return;
    }
    _heroWantedType = type;
    _heroWantedBySlideshow = bySlideshow;
    [self heroRequestDecodeOfType:type];
}

// Only the cover changes: no setting is written and nothing is fetched, so a
// search in the footer survives.
- (void)heroShowType:(NSInteger)type image:(AlbumArtHeroImage *)image transition:(AlbumArtHeroTransition)transition {
    _heroShownType = type;
    _heroWantedType = -1;
    _heroWantedBySlideshow = NO;
    [_heroView setPageNames:[self heroPageNames] current:[self heroIndexOfType:type]];
    [_heroView showCover:image transition:transition];
    [self heroPruneDecoded];
    [self heroDecodeAhead];
}

// A manual step goes from the image a pending step waits for, so quick
// presses add up.
- (void)heroManualStep:(NSInteger)delta {
    if (!_heroArt || _heroTypes.count < 2) return;
    const NSInteger base = (_heroWantedType >= 0 && !_heroWantedBySlideshow) ? _heroWantedType : _heroShownType;
    const size_t index = jl::album_art::heroStep([self heroIndexOfType:base], _heroTypes.count, (int)delta);
    [_heroView restartSlideshow];
    [self heroGoToType:_heroTypes[index].integerValue bySlideshow:NO];
}

- (void)heroUpdateText {
    if (!_heroView || !self.currentTrack.is_valid()) return;
    NSString *title = nil, *artist = nil, *album = nil;
    HeroFormatText(self.currentTrack, &title, &artist, &album);
    [_heroView setTitle:title artist:artist album:album];
}

#pragma mark - AlbumArtHeroViewDelegate

- (NSMenu *)heroViewMenu {
    return [self contextMenu];
}

- (void)heroViewStep:(NSInteger)delta {
    [self heroManualStep:delta];
}

- (void)heroViewShowIndex:(NSUInteger)index {
    if (!_heroArt || index >= _heroTypes.count) return;
    [_heroView restartSlideshow];
    [self heroGoToType:_heroTypes[index].integerValue bySlideshow:NO];
}

- (void)heroViewSlideshowTick {
    if (!_heroArt || _heroTypes.count < 2 || _heroWantedType >= 0) return;
    const size_t index = jl::album_art::heroStep([self heroIndexOfType:_heroShownType], _heroTypes.count, 1);
    [self heroGoToType:_heroTypes[index].integerValue bySlideshow:YES];
}

- (void)heroViewVisibilityChanged {
    if (!_heroPending || !_heroView.showable || !self.currentTrack.is_valid()) return;
    if (jl::album_art::hostIsShuttingDown()) return;
    [self heroStartFetchKeepingType:_heroPendingKeepType];
}

#pragma mark - Navigation

// Index of self.currentType within availableTypes, or -1 if not present.
- (NSInteger)indexOfCurrentType {
    for (NSUInteger i = 0; i < self.availableTypes.count; i++) {
        if (self.availableTypes[i].integerValue == static_cast<NSInteger>(self.currentType)) {
            return (NSInteger)i;
        }
    }
    return -1;
}

- (void)updateNavigationArrows {
    // Navigation wraps around, so with 2+ available types both directions are
    // always possible; with 0 or 1, neither is.
    BOOL canNavigate = self.availableTypes.count > 1;
    self.artView.canNavigatePrevious = canNavigate;
    self.artView.canNavigateNext = canNavigate;
}

- (void)navigateToPreviousType {
    if (self.availableTypes.count == 0) return;

    NSInteger currentIndex = [self indexOfCurrentType];

    // Move to previous (wrap around)
    NSInteger newIndex;
    if (currentIndex <= 0) {
        newIndex = self.availableTypes.count - 1;
    } else {
        newIndex = currentIndex - 1;
    }

    ArtworkType newType = static_cast<ArtworkType>(self.availableTypes[newIndex].integerValue);
    [self changeToType:newType];
}

- (void)navigateToNextType {
    if (self.availableTypes.count == 0) return;

    NSInteger currentIndex = [self indexOfCurrentType];

    // Move to next (wrap around)
    NSInteger newIndex;
    if (currentIndex < 0 || currentIndex >= (NSInteger)self.availableTypes.count - 1) {
        newIndex = 0;
    } else {
        newIndex = currentIndex + 1;
    }

    ArtworkType newType = static_cast<ArtworkType>(self.availableTypes[newIndex].integerValue);
    [self changeToType:newType];
}

- (void)changeToType:(ArtworkType)type {
    self.currentType = type;

    // Update UI
    self.artView.artworkTypeName = [NSString stringWithUTF8String:artworkTypeName(type)];
    [self updateNavigationArrows];

    // Fetch new artwork
    [self refreshArtwork];
}

- (void)refreshArtwork {
    if (jl::album_art::hostIsShuttingDown()) return;
    if (!self.currentTrack.is_valid()) {
        if (!_heroView) self.artView.image = nil;
        return;
    }

    // The Hero refetches, keeping the shown image's type
    if (_heroView) {
        metadb_handle_ptr track = self.currentTrack;
        [self heroShowTrack:track forced:YES keepType:YES];
        return;
    }

    // The same fetch as a track change: it may overtake one still out, whose
    // types would then never arrive
    metadb_handle_ptr track = self.currentTrack;
    [self startFetchForTrack:track];
}

#pragma mark - Context menu

- (void)addViewItemsToMenu:(NSMenu *)menu {
    const BOOL hero = _heroView != nil;
    NSMenuItem *heroItem = [[NSMenuItem alloc] initWithTitle:@"Hero View"
                                                      action:@selector(menuSelectView:)
                                               keyEquivalent:@""];
    heroItem.target = self;
    heroItem.tag = 0;
    heroItem.state = hero ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:heroItem];
    NSMenuItem *classicItem = [[NSMenuItem alloc] initWithTitle:@"Classic View"
                                                         action:@selector(menuSelectView:)
                                                  keyEquivalent:@""];
    classicItem.target = self;
    classicItem.tag = 1;
    classicItem.state = hero ? NSControlStateValueOff : NSControlStateValueOn;
    [menu addItem:classicItem];
}

// "Fetch Missing..." and "Reset Artwork Save Options", as they have always been.
- (void)addFetchItemsToMenu:(NSMenu *)menu {
    // Add "Fetch Missing..." menu item
    NSMenuItem *fetchItem = [[NSMenuItem alloc] initWithTitle:@"Fetch Missing..."
                                                       action:@selector(menuFetchMissing:)
                                                keyEquivalent:@""];
    fetchItem.target = self;

    // Disable if offline or no track
    BOOL canFetch = self.currentTrack.is_valid() &&
                    [[JLNetworkReachability sharedInstance] isReachable];
    fetchItem.enabled = canFetch;

    if (![[JLNetworkReachability sharedInstance] isReachable]) {
        fetchItem.title = @"Fetch Missing... (Offline)";
    }

    [menu addItem:fetchItem];

    // Reset remembered save options (only shown once a choice was remembered)
    if (![ArtworkSaveController shouldShowConfirmation]) {
        NSMenuItem *resetItem = [[NSMenuItem alloc] initWithTitle:@"Reset Artwork Save Options"
                                                           action:@selector(menuResetSaveOptions:)
                                                    keyEquivalent:@""];
        resetItem.target = self;
        [menu addItem:resetItem];
    }
}

- (void)addRefreshItemToMenu:(NSMenu *)menu {
    NSMenuItem *refreshItem = [[NSMenuItem alloc] initWithTitle:@"Refresh"
                                                         action:@selector(menuRefresh:)
                                                  keyEquivalent:@""];
    refreshItem.target = self;
    [menu addItem:refreshItem];
}

- (void)addHeroItemsToMenu:(NSMenu *)menu {
    // The track's images: the shown one checked, missing ones disabled
    for (int i = 0; i < static_cast<int>(ArtworkType::Count); i++) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[NSString stringWithUTF8String:artworkTypeName(static_cast<ArtworkType>(i))]
                                                      action:@selector(heroMenuSelectType:)
                                               keyEquivalent:@""];
        item.target = self;
        item.tag = i;
        const BOOL has = _heroArt != nil && [_heroTypes containsObject:@(i)];
        item.enabled = has;
        item.state = (has && i == _heroShownType) ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:item];
    }

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *slideshow = [[NSMenuItem alloc] initWithTitle:@"Slideshow"
                                                       action:@selector(menuToggleSlideshow:)
                                                keyEquivalent:@""];
    slideshow.target = self;
    slideshow.state = _slideshowOn ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:slideshow];

    NSMenuItem *interval = [[NSMenuItem alloc] initWithTitle:@"Slideshow Interval" action:nil keyEquivalent:@""];
    NSMenu *intervals = [[NSMenu alloc] initWithTitle:@"Slideshow Interval"];
    intervals.autoenablesItems = NO;
    for (int seconds : jl::album_art::kSlideshowSecondsChoices) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"%d Seconds", seconds]
                                                      action:@selector(menuSlideshowInterval:)
                                               keyEquivalent:@""];
        item.target = self;
        item.tag = seconds;
        item.enabled = _slideshowOn;
        item.state = seconds == _slideshowSeconds ? NSControlStateValueOn : NSControlStateValueOff;
        [intervals addItem:item];
    }
    interval.submenu = intervals;
    [menu addItem:interval];
}

- (NSMenu *)contextMenu {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Album Art"];
    // Respect explicit enabled flags (e.g. "Fetch Missing..." when offline)
    menu.autoenablesItems = NO;

    [self addViewItemsToMenu:menu];
    [menu addItem:[NSMenuItem separatorItem]];

    if (_heroView) {
        [self addHeroItemsToMenu:menu];
        [menu addItem:[NSMenuItem separatorItem]];
        [self addFetchItemsToMenu:menu];
        [menu addItem:[NSMenuItem separatorItem]];
        [self addRefreshItemToMenu:menu];
        return menu;
    }

    // Classic, as it has always been below the view items
    // Add artwork type items
    for (int i = 0; i < static_cast<int>(ArtworkType::Count); i++) {
        ArtworkType type = static_cast<ArtworkType>(i);
        const char* name = artworkTypeName(type);

        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[NSString stringWithUTF8String:name]
                                                      action:@selector(menuSelectType:)
                                               keyEquivalent:@""];
        item.target = self;
        item.tag = i;

        // Add checkmark for current type
        if (type == self.currentType) {
            item.state = NSControlStateValueOn;
        }

        [menu addItem:item];
    }

    // Add separator
    [menu addItem:[NSMenuItem separatorItem]];

    [self addFetchItemsToMenu:menu];

    // Add separator and refresh
    [menu addItem:[NSMenuItem separatorItem]];

    [self addRefreshItemToMenu:menu];
    return menu;
}

#pragma mark - AlbumArtViewDelegate

- (void)albumArtViewRequestsContextMenu:(AlbumArtView*)view atPoint:(NSPoint)point {
    NSMenu *menu = [self contextMenu];

    // Show menu (it runs until closed; the slideshow waits meanwhile)
    _heroView.externalMenuOpen = YES;
    [menu popUpMenuPositioningItem:nil atLocation:point inView:view];
    _heroView.externalMenuOpen = NO;
}

- (void)albumArtViewNavigatePrevious:(AlbumArtView*)view {
    [self navigateToPreviousType];
}

- (void)albumArtViewNavigateNext:(AlbumArtView*)view {
    [self navigateToNextType];
}

- (void)albumArtViewDidRequestCancelSearch:(AlbumArtView*)view {
    [self cancelSearch];
}

- (void)albumArtViewFooterStateDidChange:(AlbumArtView*)view {
    _heroView.footerIdle = view.footerState == AlbumArtFooterStateIdle;
}

#pragma mark - Menu Actions

- (void)menuSelectType:(NSMenuItem*)sender {
    ArtworkType type = static_cast<ArtworkType>(sender.tag);
    [self changeToType:type];
}

// Hero: jumps to that image for now (nothing is saved).
- (void)heroMenuSelectType:(NSMenuItem*)sender {
    [_heroView restartSlideshow];
    [self heroGoToType:sender.tag bySlideshow:NO];
}

// With view= or type= set, the choice lasts for this panel's session;
// otherwise it is saved for every panel of its kind.
- (void)menuSelectView:(NSMenuItem*)sender {
    const ViewChoice view = sender.tag == 0 ? ViewChoice::Hero : ViewChoice::Classic;
    if (jl::album_art::viewParamDecides(_viewParam, _typeGiven)) {
        _sessionView = YES;
        [self requestView:view];
        return;
    }
    jl::album_art::storeView(Settings(), _hostSlot, view);
    [self postSettingsChanged];
}

- (void)menuToggleSlideshow:(NSMenuItem*)sender {
    jl::album_art::storeSlideshowOn(Settings(), !_slideshowOn);
    [self postSettingsChanged];
}

- (void)menuSlideshowInterval:(NSMenuItem*)sender {
    jl::album_art::storeSlideshowSeconds(Settings(), static_cast<int>(sender.tag));
    [self postSettingsChanged];
}

- (void)menuRefresh:(NSMenuItem*)sender {
    // Re-fetch available types and current artwork
    if (self.currentTrack.is_valid()) {
        [self handleNewTrack:self.currentTrack];
    }
}

- (void)menuFetchMissing:(NSMenuItem*)sender {
    [self fetchMissingArtwork];
}

- (void)menuResetSaveOptions:(NSMenuItem*)sender {
    [ArtworkSaveController resetToShowConfirmation];
}

#pragma mark - Remote Artwork Search

- (void)fetchMissingArtwork {
    if (!self.currentTrack.is_valid()) {
        return;
    }

    // Create metadata from current track
    TrackMetadata *metadata = [TrackMetadata metadataFromTrack:self.currentTrack];
    if (!metadata || !metadata.isSearchable) {
        [self.artView showError:@"Insufficient metadata for search"];
        return;
    }

    // Clear previous results
    self.searchResults = nil;
    self.displayedResults = nil;
    [self.thumbnailCache removeAllObjects];

    // Start search
    [self.searchController searchForArtworkWithMetadata:metadata];
}

- (void)cancelSearch {
    [self.searchController cancel];
    [self cancelThumbnailDownloads];
    [self.artView hideFooter];
}

- (void)clearSearchState {
    [self.searchController cancel];
    [self cancelThumbnailDownloads];
    self.searchResults = nil;
    self.displayedResults = nil;
    [self.thumbnailCache removeAllObjects];
    [self.artView hideFooter];
}

/// Thumbnail downloads outlive a cancelled search otherwise: they keep
/// running for their full timeout, decode, and are then discarded.
- (void)cancelThumbnailDownloads {
    for (NSURLSessionDataTask *task in self.thumbnailTasks) {
        [task cancel];
    }
    [self.thumbnailTasks removeAllObjects];
    [self.inFlightThumbnailKeys removeAllObjects];
}

#pragma mark - RemoteArtworkSearchDelegate

- (void)searchDidStart {
    self.footerStateGeneration++;  // Invalidate any pending auto-hide
    [self.artView showSearchProgress:@"Starting search..."];
}

- (void)searchDidUpdateProgress:(NSString *)message {
    [self.artView showSearchProgress:message];
}

- (void)searchDidFindResults:(NSArray<ArtworkResult *> *)results {
    self.searchResults = results;

    // Download thumbnails asynchronously
    [self downloadThumbnailsForResults:results];
}

- (void)searchDidFailWithError:(NSError *)error {
    NSString *message = error.localizedDescription ?: @"Search failed";
    [self.artView showError:message];
    [self scheduleErrorAutoHide];
}

- (void)searchDidComplete {
    // Search complete - thumbnails may still be loading
    if (self.searchResults.count == 0) {
        [self.artView showError:@"No artwork found"];
        [self scheduleErrorAutoHide];
    }
}

static const NSUInteger kMaxThumbnails = 10;
static const NSTimeInterval kThumbnailTimeout = 15.0;

#pragma mark - Thumbnail Loading

+ (NSURLSession *)thumbnailSession {
    static NSURLSession *session = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
        config.timeoutIntervalForRequest = kThumbnailTimeout;
        session = [NSURLSession sessionWithConfiguration:config];
    });
    return session;
}

- (nullable NSString *)thumbnailKeyForResult:(ArtworkResult *)result {
    NSString *key = result.thumbnailURL.absoluteString;
    return key.length > 0 ? key : result.fullResolutionURL.absoluteString;
}

- (void)downloadThumbnailsForResults:(NSArray<ArtworkResult *> *)results {
    NSUInteger count = MIN(results.count, kMaxThumbnails);
    if (count == 0) return;

    for (NSUInteger i = 0; i < count; i++) {
        ArtworkResult *result = results[i];
        NSString *key = [self thumbnailKeyForResult:result];
        if (!key || self.thumbnailCache[key] || [self.inFlightThumbnailKeys containsObject:key]) {
            continue;  // No URL, already loaded, or already downloading
        }

        // thumbnailURL can be nil when the provider's URL parse failed while
        // fullResolutionURL survived; dataTaskWithURL:nil would throw.
        NSURL *thumbURL = result.thumbnailURL ?: result.fullResolutionURL;
        if (!thumbURL) {
            continue;
        }

        [self.inFlightThumbnailKeys addObject:key];

        __block NSURLSessionDataTask *task = nil;
        task = [[AlbumArtController thumbnailSession]
            dataTaskWithURL:thumbURL
            completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {

            dispatch_async(dispatch_get_main_queue(), ^{
                [self.inFlightThumbnailKeys removeObject:key];
                [self.thumbnailTasks removeObject:task];

                // Ignore downloads that finished after the search state changed
                if (![self.searchResults containsObject:result]) return;

                NSImage *image = nil;
                if (data && !error) {
                    image = [[NSImage alloc] initWithData:data];
                }

                if (!image) {
                    // Create placeholder for failed downloads
                    image = [self placeholderThumbnailImage];
                }

                self.thumbnailCache[key] = image;
                [self updateThumbnailDisplay];
            });
        }];

        [self.thumbnailTasks addObject:task];
        [task resume];
    }

    [self updateThumbnailDisplay];
}

- (void)updateThumbnailDisplay {
    // Show whichever of the current results already have thumbnails,
    // preserving the sorted order of searchResults
    NSMutableArray<NSImage *> *thumbnails = [NSMutableArray array];
    NSMutableArray<ArtworkResult *> *displayResults = [NSMutableArray array];

    NSUInteger count = MIN(self.searchResults.count, kMaxThumbnails);
    for (NSUInteger i = 0; i < count; i++) {
        ArtworkResult *result = self.searchResults[i];
        NSString *key = [self thumbnailKeyForResult:result];
        NSImage *thumb = key ? self.thumbnailCache[key] : nil;
        if (thumb) {
            [thumbnails addObject:thumb];
            [displayResults addObject:result];
        }
    }

    if (thumbnails.count > 0) {
        self.displayedResults = displayResults;
        [self.artView showThumbnails:thumbnails results:displayResults];
    }
}

/// The same image every time, so it is built once rather than per failed
/// download (the fallback path draws into a bitmap, which is not cheap).
- (NSImage *)placeholderThumbnailImage {
    static NSImage *placeholder = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (@available(macOS 11.0, *)) {
            placeholder = [NSImage imageWithSystemSymbolName:@"photo.fill"
                                    accessibilityDescription:@"Failed to load"];
        }

        if (placeholder) {
            return;
        }

        // Fallback: draw a simple placeholder
        NSSize size = NSMakeSize(48, 48);
        placeholder = [[NSImage alloc] initWithSize:size];
        [placeholder lockFocus];
        [[NSColor tertiaryLabelColor] setFill];
        NSRectFill(NSMakeRect(0, 0, size.width, size.height));
        // Draw an X
        NSBezierPath *path = [NSBezierPath bezierPath];
        path.lineWidth = 1.5;
        [path moveToPoint:NSMakePoint(16, 16)];
        [path lineToPoint:NSMakePoint(32, 32)];
        [path moveToPoint:NSMakePoint(32, 16)];
        [path lineToPoint:NSMakePoint(16, 32)];
        [[NSColor secondaryLabelColor] setStroke];
        [path stroke];
        [placeholder unlockFocus];
    });

    return placeholder;
}

#pragma mark - Thumbnail Selection

- (void)albumArtView:(AlbumArtView*)view didSelectThumbnailAtIndex:(NSInteger)index {
    // The footer shows displayedResults (loaded thumbnails only), so the
    // clicked index must be resolved against that array, not searchResults
    if (index < 0 || index >= (NSInteger)self.displayedResults.count) {
        return;
    }

    ArtworkResult *clicked = self.displayedResults[index];
    NSUInteger resultIndex = [self.searchResults indexOfObject:clicked];
    if (resultIndex == NSNotFound) {
        return;
    }

    [self openLightboxAtIndex:(NSInteger)resultIndex];
}

- (void)openLightboxAtIndex:(NSInteger)index {
    if (self.searchResults.count == 0) {
        return;
    }

    // Create metadata snapshot
    TrackMetadata *metadata = nil;
    if (self.currentTrack.is_valid()) {
        metadata = [TrackMetadata metadataFromTrack:self.currentTrack];
    }

    // Create lightbox controller
    self.lightboxController = [[ArtworkLightboxController alloc] initWithResults:self.searchResults
                                                                         metadata:metadata
                                                                    initialIndex:index];
    self.lightboxController.delegate = self;

    // Present as sheet
    NSWindow *parentWindow = self.view.window;
    if (parentWindow) {
        [self.lightboxController presentAsSheetOnWindow:parentWindow];
    } else {
        [self.lightboxController presentAsModalWindow];
    }
}

#pragma mark - ArtworkLightboxDelegate

- (void)lightbox:(ArtworkLightboxController *)controller
    didSelectResult:(ArtworkResult *)result
          withImage:(NSImage *)image {

    // Clear lightbox reference
    self.lightboxController = nil;

    // Create metadata for save
    TrackMetadata *metadata = nil;
    if (self.currentTrack.is_valid()) {
        metadata = [TrackMetadata metadataFromTrack:self.currentTrack];
    }

    if (!metadata) {
        [self.artView showError:@"Cannot save: no track metadata"];
        return;
    }

    // Create save controller
    self.saveController = [[ArtworkSaveController alloc] initWithResult:result
                                                                  image:image
                                                               metadata:metadata];
    self.saveController.delegate = self;

    // Show save dialog
    [self.saveController saveWithOptions:ArtworkSaveOptionSaveToFolder
                            parentWindow:self.view.window];
}

- (void)lightbox:(ArtworkLightboxController *)controller
    didSelectResults:(NSDictionary<NSNumber *, ArtworkResult *> *)resultsByType
          withImages:(NSDictionary<NSNumber *, NSImage *> *)imagesByType {

    // Clear lightbox reference
    self.lightboxController = nil;

    // Create metadata for save
    TrackMetadata *metadata = nil;
    if (self.currentTrack.is_valid()) {
        metadata = [TrackMetadata metadataFromTrack:self.currentTrack];
    }

    if (!metadata) {
        [self.artView showError:@"Cannot save: no track metadata"];
        return;
    }

    // If only one image, use single-image flow
    if (resultsByType.count == 1) {
        NSNumber *typeKey = resultsByType.allKeys.firstObject;
        ArtworkResult *result = resultsByType[typeKey];
        NSImage *image = imagesByType[typeKey];

        self.saveController = [[ArtworkSaveController alloc] initWithResult:result
                                                                      image:image
                                                                   metadata:metadata];
        self.saveController.delegate = self;
        [self.saveController saveWithOptions:ArtworkSaveOptionSaveToFolder
                                parentWindow:self.view.window];
        return;
    }

    // Multiple images - save each one
    [self saveMultipleResults:resultsByType images:imagesByType metadata:metadata];
}

- (void)saveMultipleResults:(NSDictionary<NSNumber *, ArtworkResult *> *)resultsByType
                     images:(NSDictionary<NSNumber *, NSImage *> *)imagesByType
                   metadata:(TrackMetadata *)metadata {

    // Honor a remembered choice (folder and/or embed); otherwise confirm and
    // save to folder
    ArtworkSaveOptions options = ArtworkSaveOptionSaveToFolder;

    // 4B: Show confirmation dialog (unless "Remember my choice" was set)
    if ([ArtworkSaveController shouldShowConfirmation]) {
        NSMutableArray<NSString *> *fileNames = [NSMutableArray array];
        for (NSNumber *typeKey in resultsByType) {
            ArtworkResult *result = resultsByType[typeKey];
            NSString *filename = [NSString stringWithFormat:@"%@.jpg",
                                  RemoteArtworkTypeFilename(result.artworkType)];
            [fileNames addObject:filename];
        }

        NSAlert *confirm = [[NSAlert alloc] init];
        confirm.messageText = [NSString stringWithFormat:@"Save %lu images?",
                               (unsigned long)resultsByType.count];
        confirm.informativeText = [fileNames componentsJoinedByString:@", "];
        [confirm addButtonWithTitle:@"Save"];
        [confirm addButtonWithTitle:@"Cancel"];

        NSModalResponse response = [confirm runModal];
        if (response != NSAlertFirstButtonReturn) {
            return;
        }
    } else {
        ArtworkSaveOptions remembered = [ArtworkSaveController defaultSaveOptions];
        if (remembered & (ArtworkSaveOptionSaveToFolder | ArtworkSaveOptionEmbedInFile)) {
            options = remembered;
        }
    }

    NSMutableArray<NSString *> *savedFiles = [NSMutableArray array];
    NSMutableDictionary<NSNumber *, ArtworkResult *> *failedResults = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSImage *> *failedImages = [NSMutableDictionary dictionary];
    NSUInteger embeddedCount = 0;
    NSUInteger embedFailedCount = 0;

    for (NSNumber *typeKey in resultsByType) {
        ArtworkResult *result = resultsByType[typeKey];
        NSImage *image = imagesByType[typeKey];

        if (!image) continue;

        if (options & ArtworkSaveOptionEmbedInFile) {
            NSError *embedError = nil;
            if ([ArtworkEmbedController embedImage:image
                                       artworkType:result.artworkType
                                          metadata:metadata
                                             error:&embedError] == ArtworkEmbedResultSuccess) {
                embeddedCount++;
            } else {
                embedFailedCount++;
                NSLog(@"[AlbumArt] Embed failed for %@: %@",
                      RemoteArtworkTypeName(result.artworkType),
                      embedError.localizedDescription);
            }
        }

        if (!(options & ArtworkSaveOptionSaveToFolder)) {
            continue;
        }

        ArtworkSaveController *saver = [[ArtworkSaveController alloc] initWithResult:result
                                                                               image:image
                                                                            metadata:metadata];

        NSURL *targetURL = [saver targetFileURL];
        if (!targetURL) {
            failedResults[typeKey] = result;
            failedImages[typeKey] = image;
            continue;
        }

        // No writability pre-check: it can go stale before the write, and a
        // failed write already routes into the save-panel fallback below
        if ([saver saveImageToFolder]) {
            [savedFiles addObject:[targetURL lastPathComponent]];
        } else {
            failedResults[typeKey] = result;
            failedImages[typeKey] = image;
        }
    }

    // Embed-only flow: report and finish without the folder-save fallbacks
    if (!(options & ArtworkSaveOptionSaveToFolder)) {
        if (embedFailedCount == 0 && embeddedCount > 0) {
            [self showSuccessAlert:[NSString stringWithFormat:@"Embedded %lu images in the current track.",
                                    (unsigned long)embeddedCount]];
        } else if (embeddedCount > 0) {
            [self showPartialSuccessAlert:[NSString stringWithFormat:@"Embedded %lu images, %lu failed.",
                                           (unsigned long)embeddedCount, (unsigned long)embedFailedCount]];
        } else {
            [self.artView showError:@"Failed to embed images"];
        }

        if (embeddedCount > 0 && self.currentTrack.is_valid()) {
            [self handleNewTrack:self.currentTrack];
        }
        [self.artView hideFooter];
        return;
    }

    // 4A: NSSavePanel fallback for failed saves
    if (failedResults.count > 0) {
        [self saveFailedResults:failedResults images:failedImages savedFiles:savedFiles];
    } else {
        [self showMultiSaveResult:savedFiles failedCount:0];
    }

    // 4C: Post-save artwork refresh
    if (savedFiles.count > 0 && self.currentTrack.is_valid()) {
        [self handleNewTrack:self.currentTrack];
    }

    [self.artView hideFooter];
}

- (void)saveFailedResults:(NSDictionary<NSNumber *, ArtworkResult *> *)failedResults
                   images:(NSDictionary<NSNumber *, NSImage *> *)failedImages
               savedFiles:(NSMutableArray<NSString *> *)savedFiles {

    // The metadata is needed for every write below, so resolve it before
    // asking for a folder - otherwise the user picks a directory and then
    // every image is skipped with no explanation
    TrackMetadata *meta = nil;
    if (self.currentTrack.is_valid()) {
        meta = [TrackMetadata metadataFromTrack:self.currentTrack];
    }

    if (!meta) {
        if (savedFiles.count > 0) {
            [self showPartialSuccessAlert:
                [NSString stringWithFormat:
                    @"Saved %lu images. The track is no longer available, so %lu could not be saved.",
                    (unsigned long)savedFiles.count, (unsigned long)failedResults.count]];
        } else {
            [self.artView showError:@"Track is no longer available"];
        }
        return;
    }

    // Use NSOpenPanel to let user pick a writable directory
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.title = [NSString stringWithFormat:@"Choose folder for %lu remaining images",
                   (unsigned long)failedResults.count];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.canCreateDirectories = YES;

    // Try to start in the album folder
    if (meta.folderURL) {
        panel.directoryURL = meta.folderURL;
    }

    NSModalResponse response = [panel runModal];
    if (response != NSModalResponseOK || !panel.URL) {
        [self showMultiSaveResult:savedFiles failedCount:failedResults.count];
        return;
    }

    NSURL *directory = panel.URL;
    NSUInteger additionalFailed = 0;

    for (NSNumber *typeKey in failedResults) {
        ArtworkResult *result = failedResults[typeKey];
        NSImage *image = failedImages[typeKey];

        ArtworkSaveController *saver = [[ArtworkSaveController alloc] initWithResult:result
                                                                               image:image
                                                                            metadata:meta];

        NSString *filename = [NSString stringWithFormat:@"%@.jpg",
                              RemoteArtworkTypeFilename(result.artworkType)];
        NSURL *targetURL = [directory URLByAppendingPathComponent:filename];

        if ([saver saveImageToURL:targetURL]) {
            [savedFiles addObject:filename];
        } else {
            additionalFailed++;
        }
    }

    [self showMultiSaveResult:savedFiles failedCount:additionalFailed];
}

- (void)showMultiSaveResult:(NSArray<NSString *> *)savedFiles failedCount:(NSUInteger)failedCount {
    if (savedFiles.count > 0 && failedCount == 0) {
        NSString *message = [NSString stringWithFormat:@"Saved %lu images: %@",
                            (unsigned long)savedFiles.count,
                            [savedFiles componentsJoinedByString:@", "]];
        [self showSuccessAlert:message];
    } else if (savedFiles.count > 0 && failedCount > 0) {
        NSString *message = [NSString stringWithFormat:@"Saved %lu images, %lu failed.\nSaved: %@",
                            (unsigned long)savedFiles.count,
                            (unsigned long)failedCount,
                            [savedFiles componentsJoinedByString:@", "]];
        [self showPartialSuccessAlert:message];
    } else if (failedCount == 0) {
        // Nothing was attempted - not a failure
        [self.artView showError:@"No images to save"];
    } else {
        [self.artView showError:@"Failed to save images"];
    }
}

- (void)showSuccessAlert:(NSString *)message {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Artwork Saved";
    alert.informativeText = message;
    alert.alertStyle = NSAlertStyleInformational;
    [alert addButtonWithTitle:@"OK"];
    [alert runModal];
}

- (void)showPartialSuccessAlert:(NSString *)message {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Artwork Partially Saved";
    alert.informativeText = message;
    alert.alertStyle = NSAlertStyleWarning;
    [alert addButtonWithTitle:@"OK"];
    [alert runModal];
}

- (void)lightboxDidCancel:(ArtworkLightboxController *)controller {
    // Lightbox dismissed without selection
    self.lightboxController = nil;
}

#pragma mark - ArtworkSaveDelegate

- (void)saveController:(ArtworkSaveController *)controller
      didCompleteWithResult:(ArtworkSaveResult)result
                    message:(nullable NSString *)message {

    // Hide footer
    [self.artView hideFooter];

    // Clear search state
    self.searchResults = nil;
    self.displayedResults = nil;
    [self.thumbnailCache removeAllObjects];

    switch (result) {
        case ArtworkSaveResultSuccess: {
            // Update display with saved artwork (Classic; the Hero shows it
            // once the refetch below lands)
            if (!_heroView) self.artView.image = controller.image;

            // Log success
            // Filename only: full paths end up in the unified system log
            NSLog(@"[AlbumArt] Saved artwork to: %@", controller.targetFileURL.lastPathComponent);

            // Refresh to pick up the new artwork
            [self refreshArtwork];
            break;
        }

        case ArtworkSaveResultCancelled:
            // User cancelled, no action needed
            break;

        case ArtworkSaveResultFolderNotWritable:
        case ArtworkSaveResultFileExists:
        case ArtworkSaveResultWriteFailed:
        case ArtworkSaveResultEmbedNotSupported: {
            // Show error
            NSString *errorMsg = message ?: @"Failed to save artwork";
            [self.artView showError:errorMsg];
            [self scheduleErrorAutoHide];
            break;
        }
    }

    self.saveController = nil;
}

- (void)saveControllerDidCancel:(ArtworkSaveController *)controller {
    self.saveController = nil;
}

#pragma mark - Error Auto-Hide

- (void)scheduleErrorAutoHide {
    self.footerStateGeneration++;
    NSUInteger generation = self.footerStateGeneration;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kErrorAutoHideDelay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        // Only hide if no state change has occurred since we scheduled this
        if (self.footerStateGeneration == generation &&
            self.artView.footerState == AlbumArtFooterStateError) {
            [self.artView hideFooter];
        }
    });
}

@end
