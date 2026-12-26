//
//  ArtworkLightboxController.mm
//  foo_jl_album_art_mac
//

#import "ArtworkLightboxController.h"
#import "AlbumArtRowView.h"
#include "Bridge.h"
#include "album_art/HeroLook.h"

using jl::album_art::AnyPicture;
using jl::album_art::ChosenPicture;
using jl::album_art::LightboxModel;

// Behind the picture. Its colour is made anew for each drawing, and so follows the system's appearance
@interface AlbumArtLightboxGround : NSView
@end
@implementation AlbumArtLightboxGround
- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor.labelColor colorWithAlphaComponent:LightboxModel::kPictureShade] setFill];
    NSRectFillUsingOperation(self.bounds, NSCompositingOperationSourceOver);
}
@end

@interface ArtworkLightboxController () <NSWindowDelegate>

@property (nonatomic, strong) NSWindow *lightboxWindow;
@property (nonatomic, weak) NSWindow *parentWindow;

@property (nonatomic, strong) NSStackView *typeFilterStack;
@property (nonatomic, strong) AlbumArtRowView *typeFilterRow;
@property (nonatomic, strong) NSImageView *imageView;
@property (nonatomic, strong) NSProgressIndicator *loadingSpinner;
@property (nonatomic, strong) NSTextField *infoLabel;
@property (nonatomic, strong) NSTextField *reasonLabel;
@property (nonatomic, strong) NSTextField *errorLabel;
@property (nonatomic, strong) NSButton *retryButton;
@property (nonatomic, strong) NSButton *prevButton;
@property (nonatomic, strong) NSButton *nextButton;
@property (nonatomic, strong) NSButton *selectCheckbox;
@property (nonatomic, strong) NSButton *confirmButton;
@property (nonatomic, strong) NSButton *cancelButton;
@property (nonatomic, strong) NSButton *othersButton;

- (void)updateDisplay;
- (void)updateTypeFilterButtons;
- (void)closeWindow;

@end

namespace {

// The decoded pixels in bytes, by which the pictures that are kept are counted
std::size_t DecodedBytes(NSImage *image) {
    NSInteger widest = 0, tallest = 0;
    for (NSImageRep *rep in image.representations) {
        widest = MAX(widest, rep.pixelsWide);
        tallest = MAX(tallest, rep.pixelsHigh);
    }
    if (widest <= 0 || tallest <= 0) {
        widest = (NSInteger)image.size.width;
        tallest = (NSInteger)image.size.height;
    }
    return widest > 0 && tallest > 0 ? (std::size_t)(widest * tallest * 4) : 0;
}

// The model may outlive the controller, for the end of a download.
struct LightboxClient final : LightboxModel::Client {
    LightboxModel::Decoded decode(jl::SharedBytes bytes) override {
        NSImage *image = [[NSImage alloc] initWithData:jl::data(std::move(bytes))];
        if (!image) return {};
        return {AnyPicture((__bridge_retained void *)image, CFRelease), DecodedBytes(image)};
    }
    void changed() override { [controller updateDisplay]; }
    void filtersChanged() override { [controller updateTypeFilterButtons]; }
    void close() override { [controller closeWindow]; }
    void cancelled() override { end.cancelled(); }
    void chosen(std::vector<ChosenPicture> pictures) override { end.chosen(std::move(pictures)); }

    __weak ArtworkLightboxController *controller = nil;
    AlbumArtLightboxEnd end;
};

}  // namespace

@implementation ArtworkLightboxController {
    std::shared_ptr<LightboxModel> _model;
}

- (instancetype)initWithResults:(std::vector<jl::album_art::RemoteArtwork>)results
                          first:(std::size_t)first
                         loader:(std::shared_ptr<jl::album_art::PictureLoader>)loader
                            end:(AlbumArtLightboxEnd)end {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        const auto client = std::make_shared<LightboxClient>();
        client->controller = self;
        client->end = std::move(end);
        _model = LightboxModel::create(std::move(results), first, std::move(loader), client);
    }
    return self;
}

#pragma mark - View

- (void)loadView {
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, LightboxModel::kSize.w, LightboxModel::kSize.h)];
    container.wantsLayer = YES;
    self.view = container;

    [self buildUI];
    _model->start();
}

- (void)buildUI {
    NSView *container = self.view;

    self.typeFilterStack = [[NSStackView alloc] init];
    self.typeFilterStack.translatesAutoresizingMaskIntoConstraints = NO;
    self.typeFilterStack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    self.typeFilterStack.spacing = LightboxModel::kFiltersGap;
    self.typeFilterStack.alignment = NSLayoutAttributeCenterY;
    self.typeFilterStack.distribution = NSStackViewDistributionFill;

    self.typeFilterRow = [[AlbumArtRowView alloc] init];
    self.typeFilterRow.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *filters = [[NSView alloc] init];
    filters.translatesAutoresizingMaskIntoConstraints = NO;
    [filters addSubview:self.typeFilterStack];
    self.typeFilterRow.documentView = filters;
    [container addSubview:self.typeFilterRow];

    AlbumArtLightboxGround *ground = [[AlbumArtLightboxGround alloc] init];
    ground.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:ground];

    self.imageView = [[NSImageView alloc] init];
    self.imageView.translatesAutoresizingMaskIntoConstraints = NO;
    self.imageView.imageScaling = NSImageScaleProportionallyUpOrDown;
    // A large picture doesn't make the window large
    for (const auto orientation : {NSLayoutConstraintOrientationHorizontal, NSLayoutConstraintOrientationVertical}) {
        [self.imageView setContentHuggingPriority:1 forOrientation:orientation];
        [self.imageView setContentCompressionResistancePriority:1 forOrientation:orientation];
    }
    [container addSubview:self.imageView];

    self.loadingSpinner = [[NSProgressIndicator alloc] init];
    self.loadingSpinner.translatesAutoresizingMaskIntoConstraints = NO;
    self.loadingSpinner.style = NSProgressIndicatorStyleSpinning;
    self.loadingSpinner.controlSize = NSControlSizeLarge;
    self.loadingSpinner.hidden = YES;
    [container addSubview:self.loadingSpinner];

    self.prevButton = [self createNavButtonWithSymbol:@"chevron.left" name:jl::album_art::kHeroPreviousName action:@selector(navigateToPrevious)];
    self.nextButton = [self createNavButtonWithSymbol:@"chevron.right" name:jl::album_art::kHeroNextName action:@selector(navigateToNext)];
    [container addSubview:self.prevButton];
    [container addSubview:self.nextButton];

    self.infoLabel = [self createLabelWithSize:LightboxModel::kInfoSize color:[NSColor secondaryLabelColor]];
    [container addSubview:self.infoLabel];

    self.reasonLabel = [self createLabelWithSize:LightboxModel::kReasonSize color:[NSColor secondaryLabelColor]];
    [container addSubview:self.reasonLabel];

    self.errorLabel = [self createLabelWithSize:LightboxModel::kErrorSize color:[NSColor systemRedColor]];
    self.errorLabel.hidden = YES;
    [container addSubview:self.errorLabel];

    self.retryButton = [self createButtonWithTitle:LightboxModel::kRetry action:@selector(retryLoadImage) key:@""];
    self.retryButton.hidden = YES;
    [container addSubview:self.retryButton];

    self.selectCheckbox = [NSButton checkboxWithTitle:@(LightboxModel::kTick) target:self action:@selector(toggleSelection:)];
    self.selectCheckbox.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:self.selectCheckbox];

    NSView *bottomBar = [[NSView alloc] init];
    bottomBar.translatesAutoresizingMaskIntoConstraints = NO;
    [container addSubview:bottomBar];

    self.cancelButton = [self createButtonWithTitle:LightboxModel::kCancel action:@selector(dismiss) key:@"\e"];
    [bottomBar addSubview:self.cancelButton];

    self.othersButton = [self createButtonWithTitle:"" action:@selector(showOtherAlbums) key:@""];
    self.othersButton.hidden = YES;
    [bottomBar addSubview:self.othersButton];

    self.confirmButton = [self createButtonWithTitle:LightboxModel::kConfirm action:@selector(confirmSelection) key:@"\r"];
    [self.confirmButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [bottomBar addSubview:self.confirmButton];

    NSLayoutConstraint *fitting = [filters.widthAnchor constraintEqualToAnchor:self.typeFilterRow.widthAnchor];
    fitting.priority = NSLayoutPriorityDefaultLow;                 // unless the filters are wider: then they scroll
    [NSLayoutConstraint activateConstraints:@[
        [self.typeFilterRow.topAnchor constraintEqualToAnchor:container.topAnchor constant:LightboxModel::kFiltersTop],
        [self.typeFilterRow.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
        [self.typeFilterRow.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [self.typeFilterRow.heightAnchor constraintEqualToConstant:LightboxModel::kFiltersHeight],
        [filters.topAnchor constraintEqualToAnchor:self.typeFilterRow.contentView.topAnchor],
        [filters.leadingAnchor constraintEqualToAnchor:self.typeFilterRow.contentView.leadingAnchor],
        [filters.heightAnchor constraintEqualToConstant:LightboxModel::kFiltersHeight],
        [filters.widthAnchor constraintGreaterThanOrEqualToAnchor:self.typeFilterRow.widthAnchor],
        [filters.widthAnchor constraintGreaterThanOrEqualToAnchor:self.typeFilterStack.widthAnchor constant:2 * LightboxModel::kInfoSide],
        fitting,
        [self.typeFilterStack.centerXAnchor constraintEqualToAnchor:filters.centerXAnchor],
        [self.typeFilterStack.topAnchor constraintEqualToAnchor:filters.topAnchor],
        [self.typeFilterStack.heightAnchor constraintEqualToConstant:LightboxModel::kFiltersHeight],

        [ground.topAnchor constraintEqualToAnchor:self.imageView.topAnchor],
        [ground.bottomAnchor constraintEqualToAnchor:self.imageView.bottomAnchor],
        [ground.leadingAnchor constraintEqualToAnchor:self.imageView.leadingAnchor],
        [ground.trailingAnchor constraintEqualToAnchor:self.imageView.trailingAnchor],

        [self.imageView.topAnchor constraintEqualToAnchor:self.typeFilterRow.bottomAnchor constant:LightboxModel::kPictureTop],
        [self.imageView.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:LightboxModel::kPictureSide],
        [self.imageView.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-LightboxModel::kPictureSide],
        [self.imageView.bottomAnchor constraintEqualToAnchor:self.infoLabel.topAnchor constant:-LightboxModel::kPictureBottom],

        [self.loadingSpinner.centerXAnchor constraintEqualToAnchor:self.imageView.centerXAnchor],
        [self.loadingSpinner.centerYAnchor constraintEqualToAnchor:self.imageView.centerYAnchor],

        [self.errorLabel.centerXAnchor constraintEqualToAnchor:self.imageView.centerXAnchor],
        [self.errorLabel.centerYAnchor constraintEqualToAnchor:self.imageView.centerYAnchor constant:-LightboxModel::kErrorUp],
        [self.errorLabel.widthAnchor constraintLessThanOrEqualToAnchor:self.imageView.widthAnchor constant:-LightboxModel::kErrorNarrower],

        [self.retryButton.centerXAnchor constraintEqualToAnchor:self.imageView.centerXAnchor],
        [self.retryButton.topAnchor constraintEqualToAnchor:self.errorLabel.bottomAnchor constant:LightboxModel::kRetryTop],

        [self.prevButton.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:LightboxModel::kArrowSide],
        [self.prevButton.centerYAnchor constraintEqualToAnchor:self.imageView.centerYAnchor],
        [self.prevButton.widthAnchor constraintEqualToConstant:LightboxModel::kArrowSize],
        [self.prevButton.heightAnchor constraintEqualToConstant:LightboxModel::kArrowSize],

        [self.nextButton.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-LightboxModel::kArrowSide],
        [self.nextButton.centerYAnchor constraintEqualToAnchor:self.imageView.centerYAnchor],
        [self.nextButton.widthAnchor constraintEqualToConstant:LightboxModel::kArrowSize],
        [self.nextButton.heightAnchor constraintEqualToConstant:LightboxModel::kArrowSize],

        [self.infoLabel.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:LightboxModel::kInfoSide],
        [self.infoLabel.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-LightboxModel::kInfoSide],
        [self.infoLabel.bottomAnchor constraintEqualToAnchor:self.reasonLabel.topAnchor],
        [self.infoLabel.heightAnchor constraintEqualToConstant:LightboxModel::kInfoHeight],

        [self.reasonLabel.leadingAnchor constraintEqualToAnchor:self.infoLabel.leadingAnchor],
        [self.reasonLabel.trailingAnchor constraintEqualToAnchor:self.infoLabel.trailingAnchor],
        [self.reasonLabel.bottomAnchor constraintEqualToAnchor:self.selectCheckbox.topAnchor constant:-LightboxModel::kReasonBottom],
        [self.reasonLabel.heightAnchor constraintEqualToConstant:LightboxModel::kReasonHeight],

        [self.selectCheckbox.centerXAnchor constraintEqualToAnchor:container.centerXAnchor],
        [self.selectCheckbox.bottomAnchor constraintEqualToAnchor:bottomBar.topAnchor constant:-LightboxModel::kTickBottom],

        [bottomBar.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
        [bottomBar.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [bottomBar.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
        [bottomBar.heightAnchor constraintEqualToConstant:LightboxModel::kBarHeight],

        [self.cancelButton.leadingAnchor constraintEqualToAnchor:bottomBar.leadingAnchor constant:LightboxModel::kBarSide],
        [self.cancelButton.centerYAnchor constraintEqualToAnchor:bottomBar.centerYAnchor],

        [self.othersButton.centerXAnchor constraintEqualToAnchor:bottomBar.centerXAnchor],
        [self.othersButton.centerYAnchor constraintEqualToAnchor:bottomBar.centerYAnchor],

        [self.confirmButton.trailingAnchor constraintEqualToAnchor:bottomBar.trailingAnchor constant:-LightboxModel::kBarSide],
        [self.confirmButton.centerYAnchor constraintEqualToAnchor:bottomBar.centerYAnchor],
    ]];
}

- (NSTextField *)createLabelWithSize:(CGFloat)size color:(NSColor *)color {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.alignment = NSTextAlignmentCenter;
    label.font = [NSFont systemFontOfSize:size];
    label.textColor = color;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    return label;
}

- (NSButton *)createButtonWithTitle:(const char *)title action:(SEL)action key:(NSString *)key {
    NSButton *button = [NSButton buttonWithTitle:@(title) target:self action:action];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.bezelStyle = NSBezelStyleRounded;
    button.keyEquivalent = key;
    return button;
}

- (NSButton *)createNavButtonWithSymbol:(NSString *)symbolName name:(const char *)name action:(SEL)action {
    NSButton *button = [[NSButton alloc] init];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.bezelStyle = NSBezelStyleCircular;
    button.bordered = YES;
    button.target = self;
    button.action = action;

    button.title = @"";
    button.image = [NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:nil];
    button.accessibilityLabel = @(name);
    button.toolTip = button.accessibilityLabel;
    return button;
}

#pragma mark - From the model

- (void)updateDisplay {
    const LightboxModel::View &v = _model->view();
    self.imageView.image = (__bridge NSImage *)v.picture.get();
    if (self.loadingSpinner.hidden == v.loading) {
        self.loadingSpinner.hidden = !v.loading;
        if (v.loading) [self.loadingSpinner startAnimation:nil];
        else [self.loadingSpinner stopAnimation:nil];
    }
    if (v.error) self.errorLabel.stringValue = jl::ns(*v.error);
    self.errorLabel.hidden = !v.error;
    self.retryButton.hidden = !v.error;
    self.infoLabel.stringValue = jl::ns(v.info);
    self.reasonLabel.stringValue = jl::ns(v.reason);
    self.othersButton.title = jl::ns(v.others);
    self.othersButton.hidden = v.others.empty();
    self.prevButton.enabled = v.canStep;
    self.nextButton.enabled = v.canStep;
    self.selectCheckbox.state = v.ticked ? NSControlStateValueOn : NSControlStateValueOff;
    self.selectCheckbox.enabled = v.canTick;
    self.confirmButton.title = jl::ns(v.confirm);
    self.confirmButton.enabled = v.canConfirm;
}

- (void)updateTypeFilterButtons {
    for (NSView *view in [self.typeFilterStack.arrangedSubviews copy]) {
        [self.typeFilterStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    NSInteger place = 0;
    NSButton *chosen = nil;
    for (const auto &filter : _model->filters()) {
        NSButton *button = [NSButton buttonWithTitle:jl::ns(filter.label) target:self action:@selector(typeFilterButtonClicked:)];
        button.bezelStyle = NSBezelStyleRounded;
        button.tag = place++;
        button.buttonType = NSButtonTypePushOnPushOff;  // or the chosen one looks like the others
        button.state = filter.selected ? NSControlStateValueOn : NSControlStateValueOff;
        [self.typeFilterStack addArrangedSubview:button];
        if (filter.selected) chosen = button;
    }
    [self.view layoutSubtreeIfNeeded];
    [chosen scrollRectToVisible:chosen.bounds];
}

- (void)closeWindow {
    [[self endPresentation] close];
}

/// Ends the sheet or the modal session. The window without a parent is left to close
- (nullable NSWindow *)endPresentation {
    NSWindow *window = self.lightboxWindow;
    self.lightboxWindow = nil;
    if (!window) return nil;
    if (self.parentWindow) {
        [self.parentWindow endSheet:window];
        return nil;
    }
    [NSApp stopModal];
    return window;
}

#pragma mark - To the model

- (void)typeFilterButtonClicked:(NSButton *)sender { _model->showFilter((std::size_t)sender.tag); }
- (void)toggleSelection:(NSButton *)sender { _model->setTicked(sender.state == NSControlStateValueOn); }
- (void)navigateToPrevious { _model->step(-1); }
- (void)navigateToNext { _model->step(1); }
- (void)showOtherAlbums { _model->showOthers(); }
- (void)retryLoadImage { _model->retry(); }
- (void)dismiss { _model->cancel(); }
- (void)confirmSelection { _model->confirm(); }

- (void)keyDown:(NSEvent *)event {
    auto key = jl::key(event);
    // A digit is one with Option held too, which types another sign or none.
    NSString *plain = event.charactersIgnoringModifiers;
    const unichar c = plain.length > 0 ? [plain characterAtIndex:0] : 0;
    if (c >= '0' && c <= '9') key = jl::KeyInput{.key = jl::Key::Character, .text = std::string(1, (char)c)};
    if (!key || !_model->key(*key)) [super keyDown:event];
}

- (void)windowWillClose:(NSNotification *)notification {
    if (notification.object != self.lightboxWindow) return;
    [self endPresentation];
    _model->windowClosed();
}

#pragma mark - Presentation

- (NSWindow *)makeLightboxWindow {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, LightboxModel::kSize.w, LightboxModel::kSize.h)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    // ARC owns the window through our strong property; the default
    // releasedWhenClosed=YES would over-release it on close
    window.releasedWhenClosed = NO;
    window.title = @(LightboxModel::kTitle);
    window.contentViewController = self;
    window.contentMinSize = NSMakeSize(LightboxModel::kSmallest.w, LightboxModel::kSmallest.h);
    window.delegate = self;
    return window;
}

- (void)presentAsSheetOnWindow:(NSWindow *)parentWindow {
    self.parentWindow = parentWindow;
    self.lightboxWindow = [self makeLightboxWindow];

    NSWindow *sheetWindow = self.lightboxWindow;
    [parentWindow beginSheet:sheetWindow completionHandler:^(NSModalResponse returnCode) {
        // endSheet: only detaches the sheet; without an explicit orderOut
        // AppKit keeps the window (and this controller) alive forever
        [sheetWindow orderOut:nil];
    }];
}

- (void)presentAsModalWindow {
    self.lightboxWindow = [self makeLightboxWindow];
    [self.lightboxWindow center];
    [self.lightboxWindow makeKeyAndOrderFront:nil];
    [NSApp runModalForWindow:self.lightboxWindow];
}

@end
