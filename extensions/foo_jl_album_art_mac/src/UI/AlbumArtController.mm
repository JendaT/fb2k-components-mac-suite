//
//  AlbumArtController.mm
//  foo_jl_album_art_mac
//
//  A panel's views, and its search, lightbox and save. Which view and track it
//  shows, its fetches, its steps and its menu are album_art/PanelModel.h's; the
//  classes in front give that what it needs of this Mac.
//
//  Two views share AlbumArtView, the root: Classic is the image in it, and Hero
//  (the default, album_art/HeroSettings.h says which a panel shows) lies over
//  its art area. Remote search, the lightbox and save/embed work the same in
//  both; in Hero AlbumArtView's footer opens under the hero, which lays out
//  into the rest.
//

#import "AlbumArtController.h"
#import "../Core/TrackMetadata.h"
#import "../Core/TrackMetadata+FB2K.h"
#import "../Core/ArtworkResult.h"
#import "../Core/ArtworkEmbedController.h"
#import "../Core/RemoteArtworkTypes.h"
#include "../Core/HeroBackdropImage.h"
#include "../Core/HeroImage.h"
#import "../Integration/OnlineSearch.h"
#include "album_art/ThumbnailStrip.h"
#include "album_art/fb2k/HostExecutor.h"
#include "album_art/fb2k/HostPanel.h"
#include "Bridge.h"
#include "MacImages.h"

#include <memory>

using jl::album_art::HeroText;
using jl::album_art::HeroTransition;
using jl::album_art::PanelConnection;
using jl::album_art::PanelModel;
using jl::album_art::PanelOptions;
using jl::album_art::AnyPicture;
using jl::album_art::Slideshow;
using jl::album_art::ThumbnailStrip;

static const NSTimeInterval kErrorAutoHideDelay = 3.0;

@interface AlbumArtController ()
@property (nonatomic, strong) AlbumArtView *artView;
@property (nonatomic, strong, nullable) AlbumArtHeroView *heroView;  // nil: Classic

- (void)installHeroView:(Slideshow)slideshow;
- (void)removeHeroView;
- (void)clearSearchState;
- (void)showThumbnails:(NSArray<NSImage *> *)thumbnails ofResults:(NSIndexSet *)places;
+ (NSImage *)placeholderThumbnailImage;
@end

namespace {

// An AnyPicture is an NSImage in Classic and the footer, in Hero an AlbumArtHeroImage or an AlbumArtHeroArt.
AnyPicture held(id object) { return object ? AnyPicture((__bridge_retained void *)object, CFRelease) : nullptr; }
template <class T> T *shown(const AnyPicture &picture) { return (__bridge T *)picture.get(); }

struct Pictures final : jl::album_art::PanelPictures {
    AnyPicture whole(jl::SharedBytes bytes) override { return held([[NSImage alloc] initWithData:jl::data(std::move(bytes))]); }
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

// The model's and the thumbnails' way to the controller, which they don't keep alive.
class Views final : public jl::album_art::PanelView, public ThumbnailStrip::Client {
public:
    explicit Views(AlbumArtController *controller) : _controller(controller) {}

    void installHero(Slideshow slideshow) override { [_controller installHeroView:slideshow]; }
    void removeHero() override { [_controller removeHeroView]; }
    void clearSearch() override { [_controller clearSearchState]; }
    void fetchMissing() override { [_controller fetchMissingArtwork]; }
    void resetSaveOptions() override { [ArtworkSaveController resetToShowConfirmation]; }

    void setSlideshow(Slideshow slideshow) override {
        hero().slideshowEnabled = slideshow.on;
        hero().slideshowInterval = slideshow.seconds;
    }
    void restartSlideshow() override { [hero() restartSlideshow]; }
    void stopSlideshow() override { [hero() stopSlideshow]; }
    bool slideshowMayStep() const override { return [hero() slideshowGateOpen]; }
    bool heroShowable() const override { return hero().showable; }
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

    AnyPicture thumbnail(jl::SharedBytes bytes) override {
        NSImage *image = bytes ? [[NSImage alloc] initWithData:jl::data(std::move(bytes))] : nil;
        return held(image ?: [AlbumArtController placeholderThumbnailImage]);
    }
    void showThumbnails(const std::vector<ThumbnailStrip::Item> &items) override {
        NSMutableArray<NSImage *> *thumbnails = [NSMutableArray array];
        NSMutableIndexSet *places = [NSMutableIndexSet indexSet];
        for (const auto &item : items) {
            [thumbnails addObject:shown<NSImage>(item.picture)];
            [places addIndex:item.result];
        }
        [_controller showThumbnails:thumbnails ofResults:places];
    }

private:
    AlbumArtHeroView *hero() const { return _controller.heroView; }
    __weak AlbumArtController *_controller;
};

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
    std::unique_ptr<ThumbnailStrip> _thumbnails;
}

// Remote artwork search
@property (nonatomic, strong) RemoteArtworkSearchController *searchController;
@property (nonatomic, strong) NSArray<ArtworkResult *> *searchResults;  // the same as _thumbnails has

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
        _options = Options(params);
        _views = std::make_shared<Views>(self);
        _model = jl::album_art::makePanel(_options, _views, std::make_shared<Pictures>());

        // Initialize search controller
        _searchController = AlbumArtNewOnlineSearch();
        _searchController.delegate = self;
        _thumbnails = std::make_unique<ThumbnailStrip>(AlbumArtOnlineHttp(), AlbumArtSharedExecutor(), *_views);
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
    self.view = self.artView;
    _model->viewMade();
}

- (void)viewDidLoad {
    [super viewDidLoad];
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
    return jl::menu(_model->menu(AlbumArtOnline(), ![ArtworkSaveController shouldShowConfirmation]), [weakSelf](int item) {
        if (AlbumArtController *strongSelf = weakSelf) strongSelf->_model->choose(item);
    });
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

#pragma mark - Remote Artwork Search

// Of the panel's track as it is now; nil without one
- (nullable TrackMetadata *)trackMetadata {
    const metadb_handle_ptr track = trackOf(*_model);
    return track.is_valid() ? [TrackMetadata metadataFromTrack:track] : nil;
}

- (void)fetchMissingArtwork {
    if (!_model->track()) {
        return;
    }

    TrackMetadata *metadata = [self trackMetadata];
    if (!metadata || !metadata.isSearchable) {
        [self.artView showError:@"Insufficient metadata for search"];
        return;
    }

    [self forgetResults];

    // Start search
    [self.searchController searchForArtworkWithMetadata:metadata];
}

- (void)forgetResults {
    self.searchResults = nil;
    _thumbnails->forget();
}

- (void)cancelSearch {
    [self.searchController cancel];
    _thumbnails->cancel();
    [self.artView hideFooter];
}

- (void)clearSearchState {
    [self.searchController cancel];
    _thumbnails->cancel();
    [self forgetResults];
    [self.artView hideFooter];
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
    std::vector<jl::album_art::RemoteArtwork> artwork;
    for (ArtworkResult *result in results) artwork.push_back(result.artwork);
    _thumbnails->setResults(std::move(artwork));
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

#pragma mark - Thumbnails

- (void)showThumbnails:(NSArray<NSImage *> *)thumbnails ofResults:(NSIndexSet *)places {
    [self.artView showThumbnails:thumbnails results:[self.searchResults objectsAtIndexes:places]];
}

/// The same image every time, so it is built once rather than per failed
/// download (the fallback path draws into a bitmap, which is not cheap).
+ (NSImage *)placeholderThumbnailImage {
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
    if (const auto place = _thumbnails->resultAt(index)) [self openLightboxAtIndex:(NSInteger)*place];
}

- (void)openLightboxAtIndex:(NSInteger)index {
    if (self.searchResults.count == 0) {
        return;
    }

    // Create metadata snapshot
    TrackMetadata *metadata = [self trackMetadata];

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
    TrackMetadata *metadata = [self trackMetadata];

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
    TrackMetadata *metadata = [self trackMetadata];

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

        if (embeddedCount > 0 && _model->track()) {
            [self refreshArtwork];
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
    if (savedFiles.count > 0 && _model->track()) {
        [self refreshArtwork];
    }

    [self.artView hideFooter];
}

- (void)saveFailedResults:(NSDictionary<NSNumber *, ArtworkResult *> *)failedResults
                   images:(NSDictionary<NSNumber *, NSImage *> *)failedImages
               savedFiles:(NSMutableArray<NSString *> *)savedFiles {

    // The metadata is needed for every write below, so resolve it before
    // asking for a folder - otherwise the user picks a directory and then
    // every image is skipped with no explanation
    TrackMetadata *meta = [self trackMetadata];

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
    [self forgetResults];

    switch (result) {
        case ArtworkSaveResultSuccess: {
            // Update display with saved artwork (Classic; the Hero shows it
            // once the refetch below lands)
            if (!_model->isHero()) self.artView.image = controller.image;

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
