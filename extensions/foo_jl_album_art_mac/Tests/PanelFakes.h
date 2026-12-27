//
//  PanelFakes.h
//  foo_jl_album_art_mac
//
//  What surrounds AlbumArtController in AlbumArtControllerTests: foobar2000's
//  side, the two views, the search, the lightbox and the save. Each writes down
//  what the panel does to it. Art fetches wait inside the host call until the
//  test says what the host answers.
//

#pragma once

#import "TestHarness.h"
#import <AppKit/AppKit.h>
#import "../src/UI/AlbumArtController.h"
#import "../src/UI/ArtworkLightboxController.h"
#import "../src/UI/SaveDialogs.h"
#import "../src/Integration/OnlineSearch.h"
#include "Bridge.h"
#include "Services.h"
#include "album_art/HostGate.h"
#include "album_art/PanelSearch.h"
#include "album_art/fb2k/ArtFetch.h"
#include "album_art/fb2k/ArtPanels.h"
#include "album_art/fb2k/HostAlbum.h"
#include "album_art/fb2k/HostArt.h"
#include "album_art/fb2k/HostCover.h"
#include "album_art/fb2k/HostCovers.h"
#include "album_art/fb2k/HostExecutor.h"
#include "album_art/fb2k/TrackInfoReader.h"
#include "common/Numbers.h"
#include "common/tests/Fakes.h"

#include <condition_variable>
#include <deque>
#include <map>
#include <mutex>

#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wprotocol"
#pragma clang diagnostic ignored "-Wobjc-property-implementation"
#pragma clang diagnostic ignored "-Wunused-property-ivar"
#pragma clang diagnostic ignored "-Wnullability-completeness"

namespace fakes {

inline std::vector<std::string> story;
inline void note(const std::string &line) { story.push_back("  " + line); }
inline void section(const char *name) { story.push_back(std::string("== ") + name); }
inline void act(const std::string &what) { story.push_back("- " + what); }   // what the test does; its results follow

// A picture is told by its width, and its palette by its colour.
inline jl::SharedBytes picture(int width) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:width pixelsHigh:20 bitsPerSample:8 samplesPerPixel:4
                                                                      hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [[NSColor colorWithDeviceHue:(width * 37 % 100) / 100.0 saturation:0.9 brightness:0.8 alpha:1] setFill];
    NSRectFill(NSMakeRect(0, 0, width, 20));
    [NSGraphicsContext restoreGraphicsState];
    return std::make_shared<const jl::Bytes>(jl::bytes([rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]));
}
inline jl::SharedBytes rubbish() { return std::make_shared<const jl::Bytes>(jl::Bytes{'n', 'o', 'n', 'e'}); }

inline std::string shown(NSImage *image) {
    if (!image) return "none";
    NSImageRep *rep = image.representations.firstObject;
    return [rep isKindOfClass:NSBitmapImageRep.class] ? std::to_string(rep.pixelsWide) : "placeholder";
}
inline std::string joined(NSArray<NSString *> *names) { return jl::str([names componentsJoinedByString:@", "]); }

// A worker inside a host call. The test runs steps on it, and in the end lets it return.
class Fetch {
public:
    std::string what;
    abort_callback *abort = nullptr;
    const jl::album_art::OnHeroImage *onImage = nullptr;
    std::vector<int> types;                                        // Classic's answer
    jl::SharedBytes bytes;

    void serve() {                                                 // the worker
        std::unique_lock lock(_mutex);
        for (;;) {
            wait(lock, [this] { return _step || _over; });
            if (!_step) return;
            const auto step = _step;
            step();
            _step = nullptr;
            _changed.notify_all();
        }
    }
    void run(std::function<void()> step) {                         // the test
        std::unique_lock lock(_mutex);
        _step = std::move(step);
        _changed.notify_all();
        wait(lock, [this] { return !_step; });
    }
    void finish() {
        std::lock_guard lock(_mutex);
        _over = true;
        _changed.notify_all();
    }

private:
    void wait(std::unique_lock<std::mutex> &lock, const std::function<bool()> &done) {
        if (_changed.wait_for(lock, std::chrono::seconds(60), done)) return;
        printf("FAIL a fetch waited for ever\n");
        exit(1);
    }
    std::mutex _mutex;
    std::condition_variable _changed;
    std::function<void()> _step;
    bool _over = false;
};

inline std::mutex fetchMutex;
inline std::vector<std::shared_ptr<Fetch>> inside;                 // the workers in a host call, in order of arrival
inline std::vector<std::string> arrived;                           // not yet written down

inline std::shared_ptr<Fetch> enter(std::string what, abort_callback &abort, const jl::album_art::OnHeroImage *onImage) {
    auto fetch = std::make_shared<Fetch>();
    fetch->what = what;
    fetch->abort = &abort;
    fetch->onImage = onImage;
    std::lock_guard lock(fetchMutex);
    inside.push_back(fetch);
    arrived.push_back(std::move(what));
    return fetch;
}

// The real one, with the lanes remembered and the tasks counted.
class HostExecutorFake final : public jl::Executor {
public:
    bool onMain() const override { return _real->onMain(); }
    void postMain(jl::Task t) override { _real->postMain(std::move(t)); }
    void post(jl::Priority p, jl::Task t) override {
        ++posted;
        _real->post(p, [this, t = std::move(t)] {
            t();
            --posted;
        });
    }
    std::shared_ptr<jl::Lane> makeLane(std::string name, jl::Priority p, int width) override { return lanes.emplace_back(_real->makeLane(std::move(name), p, width)); }
    // The panel's wait for a slow drive never ends: a busy machine must not change the story. PanelModelTests has it.
    jl::TimerToken after(jl::Millis delay, jl::Task t, jl::WhileTracking w) override {
        return delay == jl::album_art::PanelModel::kSlowAnswer ? _real->after(std::chrono::hours(1), std::move(t), w) : _real->after(delay, std::move(t), w);
    }
    jl::TimerToken every(jl::Millis i, jl::Millis tolerance, jl::Task t, jl::WhileTracking w) override { return _real->every(i, tolerance, std::move(t), w); }
    jl::TimerToken atWall(jl::WallTime when, jl::Task t) override { return _real->atWall(when, std::move(t)); }
    void parallelFor(std::size_t n, const std::function<void(std::size_t)> &body) override { _real->parallelFor(n, body); }
    std::vector<std::shared_ptr<jl::Lane>> lanes;
    std::atomic<int> posted{0};                                    // not yet done

private:
    const std::shared_ptr<jl::Executor> _real = jl::makeExecutor();
};
inline HostExecutorFake &executor() {
    static auto *const one = new HostExecutorFake;
    return *one;
}

inline std::shared_ptr<jl::SettingsStore> settings = jl::makeMemorySettings();
inline metadb_handle_ptr playing, selected;
inline std::vector<std::weak_ptr<jl::album_art::ArtPanel>> panels;
inline NSHashTable<AlbumArtController *> *controllers() {
    static NSHashTable *const all = [NSHashTable weakObjectsHashTable];
    return all;
}
inline bool online = true;
inline jl::album_art::AlbumNote albumNote;
inline bool searchable = true;
inline bool driveThere = true;
inline bool showable = true, gateOpen = true;                      // the views' answers

inline metadb_handle_ptr track(const char *name) {
    metadb_handle_ptr t = new metadb_handle;
    t->title = name;
    t->artist = std::string(name) + " artist";
    t->album = std::string(name) + " album";
    return t;
}

}  // namespace fakes

JL_COMPONENT_BEGIN(album_art)

Executor &hostExecutor() { return fakes::executor(); }

ArtTickets &artTickets() {
    static auto *const tickets = new ArtTickets(hostShutdownGate(), hostExecutor());
    return *tickets;
}

ClassicArt fetchClassicArt(const metadb_handle_ptr &track, ArtworkType type, abort_callback &abort) {
    const auto fetch = fakes::enter("classic fetch of " + track->title, abort, nullptr);
    fetch->serve();
    if (abort.is_aborting()) return {};
    std::lock_guard lock(fakes::fetchMutex);
    fakes::arrived.push_back(std::string("  its ") + artworkTypeName(type));
    return {fetch->types, fetch->bytes};
}

bool driveThere(const metadb_handle_ptr &, abort_callback &) { return fakes::driveThere; }

void fetchHeroArt(const metadb_handle_ptr &track, ArtworkType layoutType, int keepType, bool includeOthers, abort_callback &abort,
                  const OnHeroImage &onImage) {
    fakes::enter("hero fetch of " + track->title + ", start " + artworkTypeName(layoutType) + ", keep " + std::to_string(keepType) + (includeOthers ? "" : ", alone"),
                 abort, &onImage)->serve();
}

ArtPanels &ArtPanels::instance() {
    static ArtPanels one;
    return one;
}
void ArtPanels::add(const std::shared_ptr<ArtPanel> &panel) { fakes::panels.push_back(panel); }
void ArtPanels::remove(const ArtPanel *panel) {
    std::erase_if(fakes::panels, [&](const auto &weak) { return weak.expired() || weak.lock().get() == panel; });
}
void ArtPanels::drivesChanged() {
    for (const auto &weak : std::vector(fakes::panels)) if (const auto panel = weak.lock()) panel->drivesChanged();
}
void ArtPanels::artChanged(metadb_handle_list_cref tracks) {
    for (const auto &weak : std::vector(fakes::panels)) if (const auto panel = weak.lock()) panel->artChanged(tracks);
}
metadb_handle_ptr ArtPanels::trackFor(TrackSource source) const {
    const bool playingFirst = source == TrackSource::PlayingFirst;
    const metadb_handle_ptr &first = playingFirst ? fakes::playing : fakes::selected, &second = playingFirst ? fakes::selected : fakes::playing;
    return first.is_valid() ? first : second;
}

std::optional<TrackInfo> trackInfoOf(const metadb_handle_ptr &track) {
    if (!track.is_valid()) return std::nullopt;
    TrackInfo info;
    info.artist = track->artist;
    info.album = fakes::searchable ? track->album : "";
    info.title = track->title;
    return completed(std::move(info), track->path, jl::path::kNative, track->native.empty() ? std::nullopt : std::optional(track->native));
}

// foobar2000 shows what was saved. The tracks it knows are the two that a panel can show.
struct ArtHostFake final : ArtHost {
    void artSaved(const TrackInfo &track, std::vector<SavedFile>, std::function<void(std::vector<ShownInstead>)> answered) override {
        metadb_handle_list tracks;
        for (const metadb_handle_ptr &t : {fakes::playing, fakes::selected}) if (t.is_valid() && t->path == track.location) tracks.add_item(t);
        ArtPanels::instance().artChanged(tracks);
        answered({});
    }
};

struct AlbumReaderFake final : AlbumReader {
    void read(const TrackInfo &, std::function<void(std::optional<AlbumFacts>)>) override {}
    void stop() override {}
};
std::shared_ptr<AlbumReader> makeAlbumReader(std::shared_ptr<Files>) { return std::make_shared<AlbumReaderFake>(); }

std::shared_ptr<ArtHost> makeArtHost(std::shared_ptr<Files>) { return std::make_shared<ArtHostFake>(); }

std::shared_ptr<CoverLog> coverLog() {
    static auto *const log = new auto(std::make_shared<CoverLog>(std::make_shared<MemoryFiles>(), "/covers.json", std::shared_ptr<Executor>(std::shared_ptr<void>(), &hostExecutor())));
    return *log;
}
std::shared_ptr<CoverCache> coverCache() {
    static auto *const cache = new auto(std::make_shared<CoverCache>(std::make_shared<MemoryFiles>(), "/covers", std::make_shared<ManualClock>()));
    return *cache;
}
void clearShownCovers() { fakes::note("clears the covers that are only shown"); }
AlbumNote albumNote(const metadb_handle_ptr &) { return fakes::albumNote; }
// For the preferences, which only ask it how it stands.
AutoCovers &autoCovers() {
    static std::shared_ptr<AutoCovers> one;
    static auto *const gate = new WriteGate(nullptr);
    one = std::make_shared<AutoCovers>(AutoParts{.covers = coverLog(), .shown = coverCache(), .settings = fakes::settings, .calendar = std::make_shared<FixedCalendar>(), .gate = *gate});
    return *one;
}
void undoSavedCover(const std::string &id) { fakes::note("undo of " + id); }
std::optional<std::string> fileOf(const SavedCover &) { return std::nullopt; }
std::string hostFolderOf(const std::string &native) { return native; }
std::string nativeFolderOf(const std::string &host) { return host; }
void undoSavedCover(const metadb_handle_ptr &track) { fakes::note("undo for " + track->title); }

JL_COMPONENT_END

JL_BEGIN
namespace fb2kx {
std::shared_ptr<SettingsStore> makeSettingsStore() { return fakes::settings; }
}
JL_END

#pragma mark - Views

@implementation AlbumArtHeroImage
- (instancetype)initWithImage:(CGImageRef)image {
    self = [super init];
    _image = CGImageRetain(image);
    return self;
}
- (void)dealloc { CGImageRelease(_image); }
@end

@implementation AlbumArtHeroArt {
    jl::palette::Palette _palette;
}
- (instancetype)initWithPalette:(const jl::palette::Palette &)palette backdropDark:(CGImageRef)dark backdropLight:(CGImageRef)light {
    self = [super init];
    _palette = palette;
    _backdropDark = CGImageRetain(dark);
    _backdropLight = CGImageRetain(light);
    return self;
}
- (const jl::palette::Palette &)palette { return _palette; }
- (void)dealloc {
    CGImageRelease(_backdropDark);
    CGImageRelease(_backdropLight);
}
@end

static std::string TransitionName(AlbumArtHeroTransition t) {
    switch (t) {
        case AlbumArtHeroTransitionNone: return "at once";
        case AlbumArtHeroTransitionTrack: return "as a track";
        case AlbumArtHeroTransitionStep: return "as a step";
        case AlbumArtHeroTransitionSlideshow: return "as the slideshow";
    }
    return "?";
}

@implementation AlbumArtHeroView {
    BOOL _hasTrack;
}
@synthesize showsTrack = _unused;
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    fakes::note("hero: made");
    return self;
}
- (void)setInShellSlot:(BOOL)on { fakes::note(on ? "hero: in the shell" : "hero: outside the shell"); }
- (void)setSlideshowEnabled:(BOOL)on { fakes::note(on ? "hero: slideshow on" : "hero: slideshow off"); }
- (void)setSlideshowInterval:(NSTimeInterval)s { fakes::note("hero: every " + jl::num::fixed(s, 1) + " s"); }
- (void)setFooterIdle:(BOOL)idle { fakes::note(idle ? "hero: footer idle" : "hero: footer busy"); }
- (void)setTitle:(NSString *)title artist:(NSString *)artist album:(NSString *)album {
    fakes::note("hero: text " + jl::str(title) + " / " + jl::str(artist) + " / " + jl::str(album));
}
- (void)setPageNames:(NSArray<NSString *> *)names current:(NSUInteger)current {
    fakes::note("hero: pages [" + fakes::joined(names) + "] at " + std::to_string(current));
}
- (void)showArt:(AlbumArtHeroArt *)art cover:(AlbumArtHeroImage *)cover transition:(AlbumArtHeroTransition)transition {
    _hasTrack = YES;
    std::string line = "hero: ";
    if (cover) {
        line += "cover " + std::to_string(CGImageGetWidth(cover.image)) + ", colours";
        const jl::Rgba base = art.palette.dark.base;
        for (double v : {base.r, base.g, base.b}) line += " " + jl::num::fixed(v, 2);
        line += art.backdropDark && art.backdropLight ? ", backdrops" : ", no backdrops";
    } else {
        line += art ? "art without a cover" : "no art";
    }
    fakes::note(line + ", " + TransitionName(transition));
}
- (void)showCover:(AlbumArtHeroImage *)cover transition:(AlbumArtHeroTransition)transition {
    fakes::note("hero: cover " + std::to_string(CGImageGetWidth(cover.image)) + ", " + TransitionName(transition));
}
- (void)showNoTrackWithTransition:(AlbumArtHeroTransition)transition {
    _hasTrack = NO;
    fakes::note("hero: no track, " + TransitionName(transition));
}
- (BOOL)showsTrack { return _hasTrack; }
- (void)setDriveMissing:(BOOL)on { fakes::note(on ? "hero: drive missing" : "hero: drive there"); }
- (BOOL)showable { return fakes::showable; }
- (BOOL)slideshowGateOpen { return fakes::gateOpen; }
- (void)restartSlideshow { fakes::note("hero: slideshow starts again"); }
- (void)stopSlideshow { fakes::note("hero: slideshow stopped"); }
@end

@interface AlbumArtController (Search)
- (jl::album_art::PanelSearch *)search;
@end

namespace fakes {

struct Footer final : jl::album_art::PanelFooter {
    void searchStarted() override { searching("Starting search..."); }                             // what the footer says by itself
    void searching(std::optional<std::string> message) override { note("footer: progress " + message.value_or("")); }
    void setNote(std::string text) override { note("footer: note " + text); }
    void showThumbnails(std::vector<jl::album_art::FooterThumbnail> thumbnails) override {
        std::string line = "footer: thumbnails";
        jl::album_art::PanelSearch &search = *[(AlbumArtController *)view.delegate search];
        for (size_t i = 0; i < thumbnails.size(); i++) {
            const jl::album_art::RemoteArtwork result = search.results()[*search.resultAt((ptrdiff_t)i)];
            NSImage *image = (__bridge NSImage *)thumbnails[i].picture.get();
            line += " " + shown(image) + " of " + (result.fullUrl ? jl::str([NSURL URLWithString:jl::ns(*result.fullUrl)].lastPathComponent) : "");
            CHECK_STR_EQ(jl::ns(thumbnails[i].label.value_or("none")), @(jl::album_art::remoteTypeName(result.type)), "its label");
            CHECK_TRUE(thumbnails[i].size == jl::size(image.size), "its size");
        }
        note(line);
    }
    void showError(std::optional<std::string> message) override { note("footer: error " + message.value_or("")); }
    void showPassingError(std::optional<std::string> message) override { showError(std::move(message)); }
    void hide() override { note("footer: hidden"); }
    __weak AlbumArtView *view;
};

}  // namespace fakes

#ifndef PANEL_WITH_ITS_ROOT_VIEW                                  // PanelFooterTests takes the real one
@implementation AlbumArtView {
    fakes::Footer _footer;
}
@synthesize image = _image, artworkTypeName = _artworkTypeName, heroMode = _heroMode, heroView = _heroView;
@synthesize canNavigatePrevious = _canNavigatePrevious, canNavigateNext = _canNavigateNext, isSquare = _isSquare, isZoomable = _isZoomable;
- (void)setIsSquare:(BOOL)on { if (on) fakes::note("view: square"); }
- (void)setIsZoomable:(BOOL)on { if (on) fakes::note("view: zoomable"); }
- (void)setImage:(NSImage *)image {
    _image = image;
    fakes::note("view: image " + fakes::shown(image));
}
- (void)setArtworkTypeName:(NSString *)name { fakes::note("view: type " + jl::str(name)); }
- (void)setCanNavigatePrevious:(BOOL)on { fakes::note(on ? "view: arrow back" : "view: no arrow back"); }
- (void)setCanNavigateNext:(BOOL)on { fakes::note(on ? "view: arrow on" : "view: no arrow on"); }
- (void)setHeroMode:(BOOL)on { fakes::note(on ? "view: hero mode" : "view: classic mode"); }
// As the real one, which adds and removes a subview: that tells the hero's delegate.
- (void)setHeroView:(NSView *)view {
    AlbumArtHeroView *told = (AlbumArtHeroView *)(view ?: _heroView);
    _heroView = view;
    fakes::note(view ? "view: takes the hero" : "view: drops the hero");
    [told.delegate heroViewVisibilityChanged];
}
- (AlbumArtFooterState)footerState { return AlbumArtFooterStateIdle; }
- (BOOL)showable { return fakes::showable; }
- (void)setDriveMissing:(BOOL)on { fakes::note(on ? "view: drive missing" : "view: drive there"); }
- (jl::album_art::PanelFooter &)footer {
    _footer.view = self;
    return _footer;
}
- (void)refreshDisplay { fakes::note("view: redraws"); }
@end
#endif

#pragma mark - Search, lightbox, save

namespace fakes {
struct Search final : jl::album_art::OnlineSearch {
    void search(const jl::album_art::TrackInfo &track) override { note("search: " + track.artist + ", " + track.album); }
    void setAlbum(std::optional<jl::album_art::AlbumFacts>) override {}
    void cancel() override { note("search: cancelled"); }
};
inline jl::album_art::SearchEvents search;                         // the last panel's
}  // namespace fakes

std::shared_ptr<jl::album_art::OnlineSearch> AlbumArtNewOnlineSearch(jl::album_art::SearchEvents events) {
    fakes::search = std::move(events);
    return std::make_shared<fakes::Search>();
}

#ifndef PANEL_WITH_ITS_SAVE                                       // PanelSaveTests takes the real ones
namespace fakes {

inline AlbumArtLightboxEnd lightbox;                               // the last one's

}  // namespace fakes

@implementation ArtworkLightboxController
- (instancetype)initWithResults:(std::vector<jl::album_art::RemoteArtwork>)results first:(std::size_t)first loader:(std::shared_ptr<jl::album_art::PictureLoader>)loader end:(AlbumArtLightboxEnd)end {
    self = [super initWithNibName:nil bundle:nil];
    fakes::lightbox = std::move(end);
    fakes::note("lightbox: " + std::to_string(results.size()) + " results, from " + results[first].fullUrl->substr(results[first].fullUrl->rfind('/') + 1) + ", for " + fakes::playing->title);
    return self;
}
- (void)presentAsSheetOnWindow:(NSWindow *)window { fakes::note("lightbox: as a sheet"); }
- (void)presentAsModalWindow { fakes::note("lightbox: as a window"); }
@end

// What core does with the panel when nothing is to be saved after all.
void AlbumArtSave(std::vector<jl::album_art::ChosenPicture>, const jl::album_art::TrackInfo &, std::uint64_t search, std::shared_ptr<jl::album_art::SavePanel> panel, NSWindow *) {
    panel->closeSearch(search, true);
}
std::shared_ptr<jl::SettingsStore> AlbumArtSettings(void) { return fakes::settings; }
#endif
