//
//  AlbumArtController.mm
//  foo_jl_album_art_mac
//
//  A panel's views, and what holds its parts together. Which view and track it
//  shows, its fetches, its steps and its menu are album_art/PanelModel.h's, the
//  search is PanelSearch.h's and the save PanelSave.h's; the classes in front
//  give them what they need of this Mac.
//
//  Two views share AlbumArtView, the root: Classic is the image in it, and Hero
//  (the default, album_art/HeroSettings.h says which a panel shows) lies over
//  its art area. Remote search, the lightbox and save/embed work the same in
//  both; in Hero AlbumArtView's footer opens under the hero, which lays out
//  into the rest.
//

#import "AlbumArtController.h"
#import "AlbumArtPreferences.h"
#import "ArtworkLightboxController.h"
#import "SaveDialogs.h"
#include "../Core/HeroBackdropImage.h"
#include "../Core/HeroImage.h"
#import "../Integration/OnlineSearch.h"
#include "album_art/PanelSearch.h"
#include "album_art/fb2k/ArtPanels.h"
#include "album_art/fb2k/HostAlbum.h"
#include "album_art/fb2k/HostPanel.h"
#include "album_art/fb2k/TrackInfoReader.h"
#include "Bridge.h"
#include "MacImages.h"
#include "Services.h"

#include <memory>

using jl::album_art::ChosenPicture;
using jl::album_art::FooterThumbnail;
using jl::album_art::HeroText;
using jl::album_art::HeroTransition;
using jl::album_art::PanelConnection;
using jl::album_art::PanelModel;
using jl::album_art::PanelOptions;
using jl::album_art::PanelSearch;
using jl::album_art::AnyPicture;
using jl::album_art::Slideshow;
using jl::album_art::TrackInfo;

@interface AlbumArtController ()
@property (nonatomic, strong) AlbumArtView *artView;
@property (nonatomic, strong, nullable) AlbumArtHeroView *heroView;  // nil: Classic

- (void)installHeroView:(Slideshow)slideshow;
- (void)removeHeroView;
- (nullable PanelModel *)model;
- (nullable PanelSearch *)search;
@end

namespace {

// An AnyPicture is an NSImage in Classic and the footer, in Hero an AlbumArtHeroImage or an AlbumArtHeroArt.
AnyPicture held(id object) { return object ? AnyPicture((__bridge_retained void *)object, CFRelease) : nullptr; }
template <class T> T *shown(const AnyPicture &picture) { return (__bridge T *)picture.get(); }

// An NSImage decodes when it is first drawn, and keeps the result.
void Decode(NSImage *image) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef pixel = CGBitmapContextCreate(nullptr, 1, 1, 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    if (pixel) CGContextDrawImage(pixel, CGRectMake(0, 0, 1, 1), [image CGImageForProposedRect:nil context:nil hints:nil]);
    CGContextRelease(pixel);
    CGColorSpaceRelease(space);
}

struct Pictures final : jl::album_art::PanelPictures {
    AnyPicture whole(jl::SharedBytes bytes) override {
        NSImage *image = [[NSImage alloc] initWithData:jl::data(std::move(bytes))];
        if (image) Decode(image);
        return held(image);
    }
    AnyPicture decode(jl::SharedBytes bytes, int most) override {
        CGImageRef image = albumart_hero::createHeroImage((__bridge CFDataRef)jl::data(std::move(bytes)), most);
        if (!image) return nullptr;
        const AnyPicture picture = held([[AlbumArtHeroImage alloc] initWithImage:image]);
        CGImageRelease(image);
        return picture;
    }
    AnyPicture art(const AnyPicture &sample) override {
        CGImageRef image = shown<AlbumArtHeroImage>(sample).image;
        const jl::palette::Palette palette = jl::paletteFromImage(image);
        CGImageRef dark = albumart_hero::createHeroBackdrop(image, palette.dark);
        CGImageRef light = albumart_hero::createHeroBackdrop(image, palette.light);
        const AnyPicture art = held([[AlbumArtHeroArt alloc] initWithPalette:palette backdropDark:dark backdropLight:light]);
        CGImageRelease(dark);
        CGImageRelease(light);
        return art;
    }
};

static_assert((NSInteger)HeroTransition::Slideshow == AlbumArtHeroTransitionSlideshow && (NSInteger)HeroTransition::Track == AlbumArtHeroTransitionTrack);

// The parts' way to the controller, which they don't keep alive.
class Views final : public jl::album_art::PanelView, public jl::album_art::SavePanel {
public:
    explicit Views(AlbumArtController *controller) : _controller(controller) {}

    void installHero(Slideshow slideshow) override { [_controller installHeroView:slideshow]; }
    void removeHero() override { [_controller removeHeroView]; }
    void clearSearch() override { if (auto *search = [_controller search]) search->clear(); }
    void fetchMissing() override { [_controller fetchMissingArtwork]; }
    void openPreferences() override { AlbumArtOpenPreferences(); }

    void setSlideshow(Slideshow slideshow) override {
        hero().slideshowEnabled = slideshow.on;
        hero().slideshowInterval = slideshow.seconds;
    }
    void restartSlideshow() override { [hero() restartSlideshow]; }
    void stopSlideshow() override { [hero() stopSlideshow]; }
    bool slideshowMayStep() const override { return [hero() slideshowGateOpen]; }
    bool showable() const override { return hero() ? hero().showable : _controller.artView.showable; }
    void setDriveMissing(bool on) override {
        _controller.artView.driveMissing = on;
        hero().driveMissing = on;
    }
    bool heroShowsTrack() const override { return hero().showsTrack; }
    void setHeroText(const HeroText &text) override {
        [hero() setTitle:jl::nsWhole(text.title) artist:jl::nsWhole(text.artist) album:jl::nsWhole(text.album)];
    }
    void setHeroPages(const std::vector<std::string> &names, std::size_t current) override { [hero() setPageNames:jl::ns(names) current:current]; }
    void showHeroArt(const AnyPicture &art, const AnyPicture &cover, HeroTransition transition) override {
        [hero() showArt:shown<AlbumArtHeroArt>(art) cover:shown<AlbumArtHeroImage>(cover) transition:(AlbumArtHeroTransition)transition];
    }
    void showHeroCover(const AnyPicture &cover, HeroTransition transition) override {
        [hero() showCover:shown<AlbumArtHeroImage>(cover) transition:(AlbumArtHeroTransition)transition];
    }
    void showNoTrack(HeroTransition transition) override { [hero() showNoTrackWithTransition:(AlbumArtHeroTransition)transition]; }

    void showImage(const AnyPicture &picture) override { _controller.artView.image = shown<NSImage>(picture); }
    void setTypeName(const char *name) override { _controller.artView.artworkTypeName = jl::ns(name); }
    void setArrows(bool on) override {
        _controller.artView.canNavigatePrevious = on;
        _controller.artView.canNavigateNext = on;
    }
    void redraw() override { [_controller.artView refreshDisplay]; }

    std::optional<TrackInfo> track() override {
        AlbumArtController *controller = _controller;
        return controller ? jl::album_art::trackInfoOf(trackOf(*[controller model])) : std::nullopt;
    }
    void closeSearch(std::uint64_t search, bool forget) override { if (auto *mine = [_controller search]) mine->close(search, forget); }
    void showSaved(const AnyPicture &picture) override { if (AlbumArtController *controller = _controller) [controller model]->showSaved(picture); }

private:
    AlbumArtHeroView *hero() const { return _controller.heroView; }
    __weak AlbumArtController *_controller;
};

// Built once: drawing it isn't cheap.
NSImage *FailedThumbnail() {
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

struct Thumbnails final : PanelSearch::Client {
    FooterThumbnail thumbnail(jl::SharedBytes bytes) override {
        NSImage *image = bytes ? [[NSImage alloc] initWithData:jl::data(std::move(bytes))] : nil;
        if (!image) image = FailedThumbnail();
        return {.picture = held(image), .size = jl::size(image.size), .label = {}};
    }
};

// For all panels, once
void WatchDrives() {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        for (NSNotificationName name in @[ NSWorkspaceDidMountNotification, NSWorkspaceDidWakeNotification ]) {
            [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *) {
                jl::album_art::ArtPanels::instance().drivesChanged();
            }];
        }
    });
}

PanelOptions Options(NSDictionary *parameters) {
    jl::HostParameters given = jl::hostParameters(parameters);
    for (NSString *key in @[ @"square", @"zoomable" ]) {
        if (parameters[key]) given.try_emplace(jl::str(key));       // whatever it is
    }
    return jl::album_art::panelOptions(given);
}

}  // namespace

@interface AlbumArtController () {
    PanelOptions _options;
    std::shared_ptr<Views> _views;
    std::shared_ptr<PanelModel> _model;
    std::unique_ptr<PanelConnection> _connection;  // foobar2000's callbacks, once the view is loaded
    std::unique_ptr<PanelSearch> _search;          // with the view, whose footer it writes in
}

@property (nonatomic, strong, nullable) ArtworkLightboxController *lightboxController;
@end

@implementation AlbumArtController

- (instancetype)init {
    return [self initWithParameters:nil];
}

- (instancetype)initWithParameters:(NSDictionary<NSString*, NSString*>*)params {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _options = Options(params);
        _views = std::make_shared<Views>(self);
        _model = jl::album_art::makePanel(_options, _views, std::make_shared<Pictures>());
    }
    return self;
}

- (void)dealloc {
    _connection = nullptr;
    [_heroView stopSlideshow];
}

- (void)loadView {
    self.artView = [[AlbumArtView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    self.artView.delegate = self;
    self.artView.isSquare = _options.square;
    self.artView.isZoomable = _options.zoomable;
    self.artView.inShellSlot = jl::inShell(_options.slot);
    self.view = self.artView;
    _search = std::make_unique<PanelSearch>(AlbumArtNewOnlineSearch, AlbumArtPictureLoader(), self.artView.footer, std::make_shared<Thumbnails>(),
                                            jl::album_art::makeAlbumReader(jl::decomposing(jl::makeFiles())));
    _model->viewMade();
}

- (void)viewDidLoad {
    [super viewDidLoad];
    WatchDrives();
    _connection = std::make_unique<PanelConnection>(_model);
    _model->showFirstTrack();
}

#pragma mark - View switching

- (void)installHeroView:(Slideshow)slideshow {
    if (_heroView) return;
    _heroView = [[AlbumArtHeroView alloc] initWithFrame:self.artView.bounds];
    _heroView.delegate = self;
    _heroView.inShellSlot = jl::inShell(_options.slot);
    _heroView.slideshowEnabled = slideshow.on;
    _heroView.slideshowInterval = slideshow.seconds;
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
}

#pragma mark - AlbumArtHeroViewDelegate

- (NSMenu *)heroViewMenu {
    return [self contextMenu];
}

- (void)heroViewStep:(NSInteger)delta {
    _model->step((int)delta);
}

- (void)heroViewShowIndex:(NSUInteger)index {
    _model->showPage(index);
}

- (void)heroViewSlideshowTick {
    _model->slideshowTick();
}

- (void)heroViewVisibilityChanged {
    _model->visibilityChanged();
}

#pragma mark - Context menu

- (void)refreshArtwork {
    _model->refresh();
}

- (NSMenu *)contextMenu {
    __weak AlbumArtController *weakSelf = self;
    return jl::menu(_model->menu(AlbumArtOnline()), [weakSelf](int item) {
        if (AlbumArtController *strongSelf = weakSelf) strongSelf->_model->choose(item);
    });
}

#pragma mark - AlbumArtViewDelegate

- (NSMenu *)albumArtViewMenu:(AlbumArtView*)view {
    NSMenu *menu = [self contextMenu];
    menu.delegate = self;
    return menu;
}

// The slideshow waits meanwhile
- (void)menuWillOpen:(NSMenu *)menu {
    _heroView.externalMenuOpen = YES;
}

- (void)menuDidClose:(NSMenu *)menu {
    _heroView.externalMenuOpen = NO;
}

- (void)albumArtViewNavigatePrevious:(AlbumArtView*)view {
    _model->stepType(-1);
}

- (void)albumArtViewNavigateNext:(AlbumArtView*)view {
    _model->stepType(1);
}

- (void)albumArtViewDidRequestCancelSearch:(AlbumArtView*)view {
    [self cancelSearch];
}

- (void)albumArtViewFooterStateDidChange:(AlbumArtView*)view {
    _heroView.footerIdle = view.footerState == AlbumArtFooterStateIdle;
}

- (void)albumArtViewVisibilityDidChange:(AlbumArtView*)view {
    _model->visibilityChanged();
}

#pragma mark - Remote Artwork Search

- (PanelModel *)model { return _model.get(); }
- (PanelSearch *)search { return _search.get(); }

- (void)fetchMissingArtwork {
    if (_search) _search->start(_views->track());
}

- (void)cancelSearch {
    if (_search) _search->cancel();
}

- (void)albumArtView:(AlbumArtView*)view didSelectThumbnailAtIndex:(NSInteger)index {
    const auto place = _search->resultAt(index);
    if (!place) return;

    __weak AlbumArtController *weakSelf = self;
    self.lightboxController = [[ArtworkLightboxController alloc] initWithResults:_search->results()
                                                                           first:*place
                                                                          loader:AlbumArtPictureLoader()
                                                                             end:{
        .cancelled = [weakSelf] { weakSelf.lightboxController = nil; },
        .chosen = [weakSelf, track = _search->track(), search = _search->id()](std::vector<ChosenPicture> pictures) { [weakSelf save:std::move(pictures) forTrack:track search:search]; }}];

    NSWindow *parentWindow = self.view.window;
    if (parentWindow) {
        [self.lightboxController presentAsSheetOnWindow:parentWindow];
    } else {
        [self.lightboxController presentAsModalWindow];
    }
}

- (void)save:(std::vector<ChosenPicture>)pictures forTrack:(const TrackInfo &)track search:(PanelSearch::Id)search {
    self.lightboxController = nil;
    AlbumArtSave(std::move(pictures), track, search, _views, self.view.window);
}

@end
