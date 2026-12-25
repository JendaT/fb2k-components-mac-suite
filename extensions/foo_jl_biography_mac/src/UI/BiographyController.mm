//
//  BiographyController.mm
//  foo_jl_biography_mac
//
//  The panel's views, which core's BiographyPanel tells what to show
//

#import "BiographyController.h"
#import "../API/BiographySources.h"
#import "../Core/ArtistImage.h"
#import "../Core/BiographyCallbackManager.h"
#import "../Core/BiographyServices.h"
#import "Bridge.h"
#import "BiographyContentView.h"
#import "BiographyLoadingView.h"
#import "BiographyErrorView.h"
#import "BiographyEmptyView.h"
#import "LightboxWindowController.h"
#import <QuartzCore/QuartzCore.h>
#include "biography/BiographyPanel.h"

using jl::biography::BiographyPanel, jl::biography::PanelState;

@interface BiographyController () <BiographyErrorViewDelegate, BiographyContentViewDelegate>

// State views
@property (nonatomic, strong) NSView *containerView;
@property (nonatomic, strong) BiographyContentView *contentView;
@property (nonatomic, strong) BiographyLoadingView *loadingView;
@property (nonatomic, strong) BiographyErrorView *errorView;
@property (nonatomic, strong) BiographyEmptyView *emptyView;

// Layout parameters
@property (nonatomic, copy, nullable) NSString *displayMode;

// Lightbox (retained while showing)
@property (nonatomic, strong, nullable) LightboxWindowController *lightboxController;

- (void)showState:(PanelState)state;
- (void)openLightbox:(NSArray<ArtistImage *> *)images at:(NSUInteger)index;

@end

namespace {
NSArray<ArtistImage *> *objects(const std::vector<jl::biography::ArtistImage> &images) {
    NSMutableArray<ArtistImage *> *all = [NSMutableArray arrayWithCapacity:images.size()];
    for (const auto &image : images) [all addObject:[[ArtistImage alloc] initWithCore:image]];
    return all;
}

struct Views final : jl::biography::PanelView {
    __weak BiographyController *owner = nil;

    void showState(PanelState state) override { [owner showState:state]; }
    void setEmptyMessage(const std::string &text) override { [owner.emptyView setMessage:jl::ns(text)]; }
    void setLoadingMessage(const std::string &text) override { [owner.loadingView setMessage:jl::ns(text)]; }
    void setError(const std::string &title, const std::string &detail) override {
        BiographyErrorView *view = owner.errorView;
        [view setErrorMessage:jl::ns(title)];
        [view setErrorDetail:jl::ns(detail)];
    }
    void setBiography(const jl::biography::Biography &biography) override { [owner.contentView updateWithBiography:biography]; }
    void setGalleryLoading(bool loading) override { [owner.contentView setGalleryLoading:loading]; }
    void setGallery(const std::vector<jl::biography::ArtistImage> &images) override { [owner.contentView updateGalleryImages:objects(images)]; }
    void openLightbox(const std::vector<jl::biography::ArtistImage> &images, std::size_t index) override { [owner openLightbox:objects(images) at:index]; }
};
}

@implementation BiographyController {
    Views _views;
    std::unique_ptr<BiographyPanel> _panel;                        // from loadView on
}

- (instancetype)init {
    return [self initWithParameters:nil];
}

- (instancetype)initWithParameters:(NSDictionary<NSString*, NSString*>*)params {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _displayMode = params[@"mode"] ?: @"full";
    }
    return self;
}

- (void)dealloc {
    _panel.reset();
    BiographyCallbackManager::instance().unregisterController(self);
}

- (void)loadView {
    // Create container view with zero frame - parent will set the size
    self.containerView = [[NSView alloc] initWithFrame:NSZeroRect];

    // Create state views with zero frame
    self.contentView = [[BiographyContentView alloc] initWithFrame:NSZeroRect];
    self.contentView.delegate = self;
    self.loadingView = [[BiographyLoadingView alloc] initWithFrame:NSZeroRect];
    self.errorView = [[BiographyErrorView alloc] initWithFrame:NSZeroRect];
    self.errorView.delegate = self;
    self.emptyView = [[BiographyEmptyView alloc] initWithFrame:NSZeroRect];

    // Configure autoresizing - views should resize with container
    NSAutoresizingMaskOptions resizing = NSViewWidthSizable | NSViewHeightSizable;
    self.containerView.autoresizingMask = resizing;
    self.contentView.autoresizingMask = resizing;
    self.loadingView.autoresizingMask = resizing;
    self.errorView.autoresizingMask = resizing;
    self.emptyView.autoresizingMask = resizing;

    // Add all views to container (only one visible at a time)
    [self.containerView addSubview:self.contentView];
    [self.containerView addSubview:self.loadingView];
    [self.containerView addSubview:self.errorView];
    [self.containerView addSubview:self.emptyView];

    self.view = self.containerView;

    const jl::Services &s = jl::biography::services();
    _views.owner = self;
    _panel = std::make_unique<BiographyPanel>(_views, jl::biography::biographyLookup(), jl::biography::artistSources(), jl::biography::galleryCache(),
                                              s.executor, s.clock, s.log);
    _panel->open();
}

- (void)viewDidLoad {
    [super viewDidLoad];

    // Nothing is looked up now, to avoid layout issues at the start: the panel waits for the next event.
    BiographyCallbackManager::instance().registerController(self);
}

#pragma mark - What the panel shows

- (void)showState:(PanelState)state {
    // Disable implicit animations to prevent UI blinking
    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    self.emptyView.hidden = state != PanelState::Empty;
    self.loadingView.hidden = state != PanelState::Loading;
    self.contentView.hidden = state != PanelState::Content && state != PanelState::Offline;
    self.errorView.hidden = state != PanelState::Error;
    if (state == PanelState::Loading) [self.loadingView startAnimating];
    else [self.loadingView stopAnimating];

    [CATransaction commit];
}

- (void)openLightbox:(NSArray<ArtistImage *> *)images at:(NSUInteger)index {
    // QUAL-5: Set onDismiss to nil the strong reference
    self.lightboxController = [[LightboxWindowController alloc] initWithImages:images initialIndex:index];
    __weak typeof(self) weakSelf = self;
    self.lightboxController.onDismiss = ^{
        weakSelf.lightboxController = nil;
    };
    [self.lightboxController showRelativeToWindow:self.view.window];
}

#pragma mark - BiographyArtistObserver

- (void)handleArtistChange:(NSString *)artistName {
    _panel->setArtist(jl::str(artistName));
}

- (void)handlePlaybackStop {
    _panel->setArtist({});
}

#pragma mark - BiographyErrorViewDelegate

- (void)errorViewDidTapRetry:(BiographyErrorView *)errorView {
    _panel->retry();
}

#pragma mark - BiographyContentViewDelegate

- (void)contentView:(BiographyContentView *)contentView didSelectGalleryImageAtIndex:(NSUInteger)index {
    _panel->pickImage(index);
}

@end
