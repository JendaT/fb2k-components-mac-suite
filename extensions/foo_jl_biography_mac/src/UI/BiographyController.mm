//
//  BiographyController.mm
//  foo_jl_biography_mac
//
//  The panel's views, which core's BiographyPanel tells what to show
//

#import "BiographyController.h"
#import "../Core/ArtistImage.h"
#import "../Core/BiographyServices.h"
#import "ArtistChooser.h"
#import "Bridge.h"
#import "BiographyContentView.h"
#import "BiographyLoadingView.h"
#import "BiographyErrorView.h"
#import "BiographyEmptyView.h"
#import "LightboxWindowController.h"
#import <QuartzCore/QuartzCore.h>
#include "biography/BiographyPanel.h"
#include "biography/BiographySettings.h"
#include "biography/fb2k/ArtistWatch.h"

using jl::biography::BiographyPanel;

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

// Who the artist is (retained while open)
@property (nonatomic, strong, nullable) ArtistChooser *chooser;

- (void)show:(NSView *)view;
- (void)showChooser:(const jl::biography::ChooserPage &)page;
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

    void showPage(const jl::biography::ArtistPage &page) override {
        [owner.contentView updateWithPage:page calendar:*jl::biography::services().calendar];
        [owner show:owner.contentView];
    }
    void showMessage(const std::string &text, bool retry) override {
        if (retry) [owner.errorView setMessage:jl::ns(text)];
        else [owner.emptyView setMessage:jl::ns(text)];
        [owner show:retry ? owner.errorView : owner.emptyView];
    }
    void showLoading(const std::string &text) override {
        [owner.loadingView setMessage:jl::ns(text)];
        [owner show:owner.loadingView];
    }
    void openLightbox(const std::vector<jl::biography::ArtistImage> &images, std::size_t index) override { [owner openLightbox:objects(images) at:index]; }
    void showChooser(const jl::biography::ChooserPage &page) override { [owner showChooser:page]; }
    void closeChooser() override { [owner.chooser close]; }
};
}

@implementation BiographyController {
    Views _views;
    std::unique_ptr<BiographyPanel> _panel;                        // from loadView on
    std::optional<jl::biography::Follow> _follow;                  // what the layout says
    jl::biography::ArtistWatch::Observers::Token _artist;
    jl::SettingsChanged::Token _settings;
}

- (instancetype)init {
    return [self initWithParameters:nil];
}

- (instancetype)initWithParameters:(NSDictionary<NSString*, NSString*>*)params {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _displayMode = params[@"mode"] ?: @"full";
        if ([params[@"follow"] isKindOfClass:NSString.class]) _follow = jl::biography::followNamed(jl::str(params[@"follow"]));
    }
    return self;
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

    _views.owner = self;
    _panel = std::make_unique<BiographyPanel>(_views, jl::biography::artistPages(), jl::biography::services().executor);
    _panel->open();
}

- (void)viewDidLoad {
    [super viewDidLoad];

    // Nothing is looked up now, to avoid layout issues at the start, but with the next turn of the main loop.
    __weak typeof(self) weakSelf = self;
    const auto look = [weakSelf] {
        typeof(self) strongSelf = weakSelf;                        // through the whole call
        if (!strongSelf) return;
        const auto follow = strongSelf->_follow.value_or(jl::biography::readFollow(jl::biography::settings()));
        strongSelf->_panel->setTrack(jl::biography::artistWatch().artist(follow));
    };
    _artist = jl::biography::artistWatch().add(look);
    _settings = jl::biography::settingsChanged().add([look](const jl::SettingsChange &) { look(); });
    jl::biography::services().executor->postMain(look);
}

#pragma mark - What the panel shows

- (void)show:(NSView *)view {
    // Disable implicit animations to prevent UI blinking
    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    for (NSView *one in self.containerView.subviews) one.hidden = one != view;
    if (view == self.loadingView) [self.loadingView startAnimating];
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

- (void)showChooser:(const jl::biography::ChooserPage &)page {
    if (!self.chooser) {
        ArtistChooser *chooser = [[ArtistChooser alloc] init];
        __weak typeof(self) weakSelf = self;
        __weak ArtistChooser *weakChooser = chooser;
        chooser.view.onChoice = ^(NSUInteger row, BOOL onlyAlbum) {
            typeof(self) strongSelf = weakSelf;
            if (strongSelf) strongSelf->_panel->choose(row, onlyAlbum);
        };
        chooser.view.onRetry = ^{
            typeof(self) strongSelf = weakSelf;
            if (strongSelf) strongSelf->_panel->retryChooser();
        };
        chooser.onClose = ^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.chooser != weakChooser) return;
            strongSelf.chooser = nil;
            strongSelf->_panel->chooserClosed();
        };
        self.chooser = chooser;
    }
    [self.chooser showPage:page in:self.view];
}

#pragma mark - BiographyErrorViewDelegate

- (void)errorViewDidTapRetry:(BiographyErrorView *)errorView {
    _panel->retry();
}

#pragma mark - BiographyContentViewDelegate

- (void)contentView:(BiographyContentView *)contentView didSelectGalleryImageAtIndex:(NSUInteger)index {
    _panel->pickImage(index);
}

- (void)contentViewWantsChooser:(BiographyContentView *)contentView {
    _panel->openChooser();
}

- (void)contentView:(BiographyContentView *)contentView didPickTextOf:(jl::biography::BiographySource)source {
    _panel->pickText(source);
}

@end
