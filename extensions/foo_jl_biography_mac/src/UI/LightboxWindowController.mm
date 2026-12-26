//
//  LightboxWindowController.mm
//  foo_jl_biography_mac
//
//  Full-screen lightbox for viewing artist images
//

#import "LightboxWindowController.h"
#import "Bridge.h"
#import "../Core/ArtistImage.h"
#import "BiographyCreditView.h"
#import "../Core/ArtistImageCache.h"
#import <Carbon/Carbon.h>  // QUAL-4: For named key codes (kVK_*)
#include "biography/CreditText.h"
#include "biography/GalleryStrip.h"
#include "biography/Lightbox.h"

using jl::biography::LightboxAction;

// UI Constants
static const CGFloat kBackgroundAlpha = 0.85;
static const CGFloat kCounterFontSize = 14.0;
static const CGFloat kCreditFontSize = 12.0;

/// A borderless window doesn't become key by itself, and then no key would arrive.
@interface BiographyLightboxPanel : NSPanel
@end

@implementation BiographyLightboxPanel
- (BOOL)canBecomeKeyWindow {
    return YES;
}
@end

#pragma mark - LightboxView

@interface LightboxView : NSView

@property (nonatomic, strong, nullable) NSImage *image;
@property (nonatomic, assign) BOOL isLogo;                         // set before the image
@property (nonatomic, assign) BOOL isLoading;
@property (nonatomic, assign) BOOL hasFailed;
@property (nonatomic, assign) BOOL showLeftArrow;
@property (nonatomic, assign) BOOL showRightArrow;
@property (nonatomic, copy, nullable) NSString *counterText;

@property (nonatomic, copy, nullable) NSString *spokenText;        // which picture it is and whose
@property (nonatomic, strong, readonly) BiographyCreditView *creditView;

- (void)setCredit:(const std::vector<jl::biography::LinkRun> &)credit;

@property (nonatomic, copy, nullable) void (^onLeftClick)(void);
@property (nonatomic, copy, nullable) void (^onRightClick)(void);
@property (nonatomic, copy, nullable) void (^onBackgroundClick)(void);

@end

@implementation LightboxView {
    jl::biography::LightboxLayout _layout;
    BOOL _isHoveringLeft;
    BOOL _isHoveringRight;
    BOOL _isOnLight;                                               // a logo that would be lost on black
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _creditView = [[BiographyCreditView alloc] initWithFrame:NSZeroRect];
        [_creditView setTextColor:[NSColor colorWithWhite:0.8 alpha:1.0] linkColor:NSColor.whiteColor size:kCreditFontSize alignment:NSTextAlignmentCenter];
        _creditView.hidden = YES;
        [self addSubview:_creditView];

        NSTrackingArea *trackingArea = [[NSTrackingArea alloc]
                                        initWithRect:self.bounds
                                        options:NSTrackingMouseMoved | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
                                        owner:self
                                        userInfo:nil];
        [self addTrackingArea:trackingArea];
    }
    return self;
}

- (BOOL)acceptsFirstResponder {
    return YES;
}

// QUAL-12: Accessibility
- (BOOL)isAccessibilityElement {
    return YES;
}

- (NSAccessibilityRole)accessibilityRole {
    return NSAccessibilityGroupRole;
}

- (NSString *)accessibilityLabel {
    return [NSString stringWithFormat:@"Lightbox image viewer. %@", self.spokenText ?: self.counterText ?: @""];
}

- (NSArray<NSAccessibilityCustomAction *> *)accessibilityCustomActions {
    NSMutableArray *all = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    const auto add = [weakSelf, all](NSString *name, LightboxAction action) {
        [all addObject:[[NSAccessibilityCustomAction alloc] initWithName:name handler:^BOOL { [weakSelf carryOut:action]; return YES; }]];
    };
    if (self.showLeftArrow) add(@"Previous Picture", LightboxAction::Previous);
    if (self.showRightArrow) add(@"Next Picture", LightboxAction::Next);
    add(@"Close", LightboxAction::Close);
    return all;
}

- (void)setImage:(NSImage *)image {
    _image = image;
    _isOnLight = self.isLogo && image && BiographyNeedsLightGround(image);
    self.needsLayout = YES;
}

- (void)setCredit:(const std::vector<jl::biography::LinkRun> &)credit {
    [self.creditView showRuns:credit];
    self.needsLayout = YES;
}

- (void)layout {
    [super layout];
    [self updateLayout];
    self.creditView.hidden = _layout.credit().empty();
    self.creditView.frame = jl::cg(_layout.credit());
}

- (void)updateLayout {
    const jl::Size area = jl::size(self.bounds.size);
    std::optional<jl::Size> image, credit;
    if (self.image) image = jl::size(self.image.size);
    if (self.creditView.string.length > 0) credit = jl::size([self.creditView sizeForWidth:jl::biography::LightboxLayout::creditWidth(area)]);
    _layout.update(area, image, credit);
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];

    NSRect bounds = self.bounds;

    // Dark background
    [[NSColor colorWithWhite:0.0 alpha:kBackgroundAlpha] setFill];
    NSRectFill(bounds);

    [self updateLayout];

    if (self.image) {
        if (_isOnLight) {
            [[NSColor colorWithWhite:jl::biography::kLightGround alpha:1.0] setFill];
            NSRectFill(jl::cg(_layout.image()));
        }
        [self.image drawInRect:jl::cg(_layout.image())
                      fromRect:NSZeroRect
                     operation:NSCompositingOperationSourceOver
                      fraction:1.0];
    } else if (self.isLoading || self.hasFailed) {
        NSString *message = self.isLoading ? @"Loading..." : @"This picture can't be loaded.";
        NSDictionary *attrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:16],
            NSForegroundColorAttributeName: [NSColor whiteColor]
        };
        NSSize textSize = [message sizeWithAttributes:attrs];
        NSPoint textPoint = jl::cg(jl::biography::messageAt(jl::size(bounds.size), jl::size(textSize)));
        [message drawAtPoint:textPoint withAttributes:attrs];
    }

    // Draw arrows
    if (self.showLeftArrow) {
        [self drawArrowInRect:jl::cg(_layout.leftArrow()) pointingLeft:YES hovered:_isHoveringLeft];
    }
    if (self.showRightArrow) {
        [self drawArrowInRect:jl::cg(_layout.rightArrow()) pointingLeft:NO hovered:_isHoveringRight];
    }

    // Counter text (e.g., "3 / 12")
    if (self.counterText.length > 0) {
        NSDictionary *attrs = @{
            NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:kCounterFontSize weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: [NSColor colorWithWhite:1.0 alpha:0.7]
        };
        NSSize textSize = [self.counterText sizeWithAttributes:attrs];
        NSPoint textPoint = jl::cg(jl::biography::counterAt(jl::size(bounds.size), jl::size(textSize)));
        [self.counterText drawAtPoint:textPoint withAttributes:attrs];
    }
}

- (void)drawArrowInRect:(NSRect)rect pointingLeft:(BOOL)left hovered:(BOOL)hovered {
    // Background circle
    NSColor *bgColor = hovered ? [NSColor colorWithWhite:1.0 alpha:0.3] : [NSColor colorWithWhite:1.0 alpha:0.15];
    [bgColor setFill];
    [[NSBezierPath bezierPathWithOvalInRect:rect] fill];

    // Arrow
    NSBezierPath *arrow = [NSBezierPath bezierPath];
    const auto points = jl::biography::arrowPoints(jl::rect(rect), left);
    [arrow moveToPoint:jl::cg(points[0])];
    [arrow lineToPoint:jl::cg(points[1])];
    [arrow lineToPoint:jl::cg(points[2])];

    arrow.lineWidth = 2.5;
    arrow.lineCapStyle = NSLineCapStyleRound;
    arrow.lineJoinStyle = NSLineJoinStyleRound;
    [[NSColor whiteColor] setStroke];
    [arrow stroke];
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];

    BOOL wasHoveringLeft = _isHoveringLeft;
    BOOL wasHoveringRight = _isHoveringRight;

    const LightboxAction arrow = _layout.arrowAt(jl::point(location), self.showLeftArrow, self.showRightArrow);
    _isHoveringLeft = arrow == LightboxAction::Previous;
    _isHoveringRight = arrow == LightboxAction::Next;

    if (_isHoveringLeft != wasHoveringLeft || _isHoveringRight != wasHoveringRight) {
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint location = [self convertPoint:event.locationInWindow fromView:nil];
    const jl::Rect &image = _layout.image();
    NSLog(@"[Lightbox] mouseDown at (%.0f, %.0f), imageRect: (%.0f,%.0f,%.0f,%.0f)",
          location.x, location.y,
          image.x, image.y, image.w, image.h);

    const LightboxAction action = _layout.click(jl::point(location), self.showLeftArrow, self.showRightArrow);
    switch (action) {
        case LightboxAction::Previous:
            NSLog(@"[Lightbox] Left arrow clicked");
            break;
        case LightboxAction::Next:
            NSLog(@"[Lightbox] Right arrow clicked");
            break;
        case LightboxAction::Close:
            NSLog(@"[Lightbox] Background clicked - closing");
            break;
        case LightboxAction::Credit:
        case LightboxAction::None:
            NSLog(@"[Lightbox] Image clicked - no action");
            break;
    }
    [self carryOut:action];
}

- (void)keyDown:(NSEvent *)event {
    // QUAL-4: Use named key constants from Carbon/Events.h
    jl::Key key;
    switch (event.keyCode) {
        case kVK_LeftArrow: key = jl::Key::Left; break;
        case kVK_RightArrow: key = jl::Key::Right; break;
        case kVK_Escape: key = jl::Key::Escape; break;
        default:
            [super keyDown:event];
            return;
    }
    [self carryOut:jl::biography::lightboxKey(key, self.showLeftArrow, self.showRightArrow)];
}

- (void)carryOut:(LightboxAction)action {
    void (^callback)(void) = nil;
    switch (action) {
        case LightboxAction::Previous: callback = self.onLeftClick; break;
        case LightboxAction::Next: callback = self.onRightClick; break;
        case LightboxAction::Close: callback = self.onBackgroundClick; break;
        case LightboxAction::Credit: case LightboxAction::None: break;
    }
    if (callback) callback();
}

@end

#pragma mark - LightboxWindowController

@interface LightboxWindowController ()

@property (nonatomic, copy) NSArray<ArtistImage *> *images;
@property (nonatomic, strong) LightboxView *lightboxView;
@property (nonatomic, strong, nullable) NSImage *currentImage;

@end

@implementation LightboxWindowController {
    jl::biography::LightboxPosition _position;
}

- (instancetype)initWithImages:(NSArray<ArtistImage *> *)images
                  initialIndex:(NSUInteger)index {
    // QUAL-8: Create with zero rect and defer, will be sized in showRelativeToWindow:
    // SEC-12: Use NSNormalWindowLevel instead of NSFloatingWindowLevel
    NSWindow *window = [[BiographyLightboxPanel alloc] initWithContentRect:NSZeroRect
                                                                 styleMask:NSWindowStyleMaskBorderless
                                                                   backing:NSBackingStoreBuffered
                                                                     defer:YES];
    window.level = NSNormalWindowLevel;
    window.backgroundColor = [NSColor clearColor];
    window.opaque = NO;
    window.hasShadow = NO;
    window.releasedWhenClosed = NO;
    window.collectionBehavior = NSWindowCollectionBehaviorTransient;

    self = [super initWithWindow:window];
    if (self) {
        _images = [images copy];
        _position = {index, images.count};

        [self setupUI];
    }
    return self;
}

- (void)setupUI {
    self.lightboxView = [[LightboxView alloc] initWithFrame:self.window.contentView.bounds];
    self.lightboxView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [self.window.contentView addSubview:self.lightboxView];

    __weak typeof(self) weakSelf = self;

    self.lightboxView.onLeftClick = ^{
        [weakSelf showPreviousImage];
    };

    self.lightboxView.onRightClick = ^{
        [weakSelf showNextImage];
    };

    self.lightboxView.onBackgroundClick = ^{
        [weakSelf closeLightbox];
    };

    [self updateDisplay];
    [self loadCurrentImage];
    [self preloadAdjacentImages];
}

- (NSUInteger)imageCount {
    return _position.count();
}

- (NSUInteger)currentIndex {
    return _position.index();
}

#pragma mark - Navigation

- (void)showPreviousImage {
    if (_position.previous()) {
        [self updateDisplay];
        [self loadCurrentImage];
        [self preloadAdjacentImages];
    }
}

- (void)showNextImage {
    if (_position.next()) {
        [self updateDisplay];
        [self loadCurrentImage];
        [self preloadAdjacentImages];
    }
}

- (void)closeLightbox {
    // Clear callbacks first to prevent re-entry
    self.lightboxView.onLeftClick = nil;
    self.lightboxView.onRightClick = nil;
    self.lightboxView.onBackgroundClick = nil;

    NSWindow *parent = self.window.parentWindow;
    const BOOL wasKey = self.window.keyWindow;
    [parent removeChildWindow:self.window];
    [self.window orderOut:self];
    if (wasKey) [parent makeKeyWindow];

    // QUAL-5: Notify owner so they can release us
    if (self.onDismiss) {
        self.onDismiss();
        self.onDismiss = nil;
    }
}

#pragma mark - Display

- (void)updateDisplay {
    self.lightboxView.showLeftArrow = _position.hasPrevious();
    self.lightboxView.showRightArrow = _position.hasNext();
    self.lightboxView.counterText = jl::ns(_position.counter());
    if (self.currentIndex < self.images.count) {
        const jl::biography::ArtistImage &image = self.images[self.currentIndex].core;
        [self.lightboxView setCredit:jl::biography::imageCredit(image)];
        self.lightboxView.spokenText = jl::ns(jl::biography::spokenCredit(image, self.currentIndex, self.imageCount));
    }
    [self.lightboxView setNeedsDisplay:YES];
}

- (void)loadCurrentImage {
    if (self.currentIndex >= self.images.count) return;

    ArtistImage *artistImage = self.images[self.currentIndex];
    NSURL *url = artistImage.url;  // Full size for lightbox
    self.lightboxView.isLogo = !jl::biography::isPhoto(artistImage.core.type);

    // Check cache first
    NSImage *cached = [[ArtistImageCache shared] cachedImageForURL:url size:ArtistImageCacheSizeFull];
    if (cached) {
        self.lightboxView.image = cached;
        self.lightboxView.isLoading = NO;
        self.lightboxView.hasFailed = NO;
        [self.lightboxView setNeedsDisplay:YES];
        return;
    }

    // Show loading state
    self.lightboxView.image = nil;
    self.lightboxView.isLoading = YES;
    self.lightboxView.hasFailed = NO;
    [self.lightboxView setNeedsDisplay:YES];

    // Load async
    NSUInteger loadingIndex = self.currentIndex;
    __weak typeof(self) weakSelf = self;

    [[ArtistImageCache shared] loadImageFromURL:url
                                           size:ArtistImageCacheSizeFull
                                     completion:^(NSImage *image, ArtistImageOutcome outcome) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;

        // Only update if still showing this index
        if (strongSelf.currentIndex == loadingIndex) {
            strongSelf.lightboxView.image = image;
            strongSelf.lightboxView.isLoading = NO;
            strongSelf.lightboxView.hasFailed = outcome != ArtistImageOutcomeThere;
            [strongSelf.lightboxView setNeedsDisplay:YES];
        }
    }];
}

- (void)preloadAdjacentImages {
    // Preload 1 image in each direction
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];

    for (const std::size_t index : _position.neighbours()) {
        [urls addObject:self.images[index].url];
    }

    [[ArtistImageCache shared] prefetchImages:urls size:ArtistImageCacheSizeFull];
}

#pragma mark - Show

- (void)showRelativeToWindow:(NSWindow *)parentWindow {
    // QUAL-8: Use parent window's screen frame, not mainScreen
    NSRect frame;
    if (parentWindow) {
        NSScreen *parentScreen = parentWindow.screen ?: [NSScreen mainScreen];
        frame = parentScreen.frame;
        // SEC-12: Attach as child window instead of floating
        [parentWindow addChildWindow:self.window ordered:NSWindowAbove];
    } else {
        frame = [[NSScreen mainScreen] frame];
    }

    [self.window setFrame:frame display:YES];
    [self.window makeKeyAndOrderFront:nil];
    [self.lightboxView.window makeFirstResponder:self.lightboxView];
}

@end
