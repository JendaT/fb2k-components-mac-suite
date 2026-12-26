//
//  ArtistGalleryView.mm
//  foo_jl_biography_mac
//
//  Horizontal scrolling gallery view for artist images
//

#import "ArtistGalleryView.h"
#import "Bridge.h"
#import "../Core/ArtistImage.h"
#import "../Core/ArtistImageCache.h"
#import <QuartzCore/QuartzCore.h>
#include "biography/BiographyText.h"
#include "biography/CreditText.h"
#include "biography/GalleryStrip.h"

#pragma mark - Gallery Item View

@interface ArtistGalleryItemView : NSView

@property (nonatomic, strong, nullable) NSImage *image;
@property (nonatomic, copy, nullable) NSString *caption;           // whose the image is, at its lower edge
@property (nonatomic) CGFloat captionSize;
@property (nonatomic) BOOL hasFocus;                               // of the keyboard
@property (nonatomic, copy, nullable) void (^onFocus)(NSUInteger index);   // VoiceOver wants to give it that
@property (nonatomic, assign) BOOL isLogo;                         // shown whole, on a ground that it stands out from
@property (nonatomic, assign) BOOL isLoading;
@property (nonatomic, assign) NSUInteger index;
@property (nonatomic, copy, nullable) NSURL *address;              // of the thumbnail; nil for a placeholder
@property (nonatomic, copy, nullable) void (^onTap)(NSUInteger index);
@property (nonatomic, copy, nullable) NSMenu * _Nullable (^onMenu)(NSUInteger index);

@end

@implementation ArtistGalleryItemView {
    CAGradientLayer *_shimmerLayer;
    BOOL _isHovered;
    NSPoint _mouseDownLocation;
    BOOL _isTracking;
    BOOL _isOnLight;                                               // a logo that is dark itself
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        self.layer.cornerRadius = 6.0;
        self.layer.masksToBounds = YES;
        _captionSize = jl::biography::captionSize(jl::biography::kNormalTextSize);
        [self updateColours];

        // QUAL-12: Accessibility
        [self setAccessibilityRole:NSAccessibilityButtonRole];
        [self setAccessibilityLabel:@"Artist image"];

        // Tracking area for hover
        NSTrackingArea *trackingArea = [[NSTrackingArea alloc]
                                        initWithRect:self.bounds
                                        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
                                        owner:self
                                        userInfo:nil];
        [self addTrackingArea:trackingArea];
    }
    return self;
}

// The layer keeps the colour of the appearance it was made in.
- (void)updateColours {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        self.layer.backgroundColor = NSColor.quaternaryLabelColor.CGColor;
    }];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self updateColours];
}

- (void)setHasFocus:(BOOL)hasFocus {
    if (hasFocus == _hasFocus) return;
    _hasFocus = hasFocus;
    self.needsDisplay = YES;
    if (hasFocus) NSAccessibilityPostNotification(self, NSAccessibilityFocusedUIElementChangedNotification);
}

- (void)setCaptionSize:(CGFloat)captionSize {
    _captionSize = captionSize;
    self.needsDisplay = YES;
}

- (void)setImage:(NSImage *)image {
    _image = image;
    _isOnLight = self.isLogo && image && BiographyNeedsLightGround(image);
    [self setNeedsDisplay:YES];

    if (image) {
        [self stopShimmer];
    }
}

- (void)setIsLoading:(BOOL)isLoading {
    _isLoading = isLoading;
    if (isLoading) {
        [self startShimmer];
    } else {
        [self stopShimmer];
    }
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];

    NSRect bounds = self.bounds;

    if (self.image) {
        // Draw image with aspect fill
        [self drawImage:self.image inRect:bounds];

        // Hover overlay
        if (_isHovered) {
            [[NSColor colorWithWhite:1.0 alpha:0.1] setFill];
            NSRectFillUsingOperation(bounds, NSCompositingOperationSourceOver);
        }
        [self drawCaption];
    } else if (!self.isLoading) {
        // Empty placeholder
        [[NSColor tertiaryLabelColor] setFill];
        NSRectFill(bounds);

        // Draw icon
        NSImage *icon = [NSImage imageWithSystemSymbolName:@"photo" accessibilityDescription:nil];
        if (icon) {
            [icon drawInRect:jl::cg(jl::biography::placeholderIcon(jl::size(bounds.size)))];
        }
    }
    if (self.hasFocus) {
        NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 1.5, 1.5) xRadius:5 yRadius:5];
        ring.lineWidth = 3;
        [NSColor.keyboardFocusIndicatorColor setStroke];
        [ring stroke];
    }
}

- (void)drawCaption {
    if (self.caption.length == 0) return;
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attributes = @{NSFontAttributeName: [NSFont systemFontOfSize:self.captionSize], NSForegroundColorAttributeName: NSColor.whiteColor,
                                 NSParagraphStyleAttributeName: style};
    const jl::Size size = jl::size(self.bounds.size);
    [[NSColor colorWithWhite:0.0 alpha:0.6] setFill];
    NSRectFillUsingOperation(jl::cg(jl::biography::captionBand(size)), NSCompositingOperationSourceOver);
    [self.caption drawInRect:jl::cg(jl::biography::captionText(size, [self.caption sizeWithAttributes:attributes].height)) withAttributes:attributes];
}

- (void)drawImage:(NSImage *)image inRect:(NSRect)rect {
    NSSize imageSize = image.size;
    if (imageSize.width == 0 || imageSize.height == 0) return;

    if (self.isLogo) {
        [[NSColor colorWithWhite:_isOnLight ? jl::biography::kLightGround : jl::biography::kDarkGround alpha:1.0] setFill];
        NSRectFill(rect);
        [image drawInRect:jl::cg(jl::biography::fittedImage(jl::size(imageSize), jl::size(rect.size)))
                 fromRect:NSZeroRect
                operation:NSCompositingOperationSourceOver
                 fraction:1.0];
        return;
    }

    NSRect sourceRect = jl::cg(jl::biography::thumbnailCrop(jl::size(imageSize), jl::size(rect.size)));

    [image drawInRect:rect
             fromRect:sourceRect
            operation:NSCompositingOperationSourceOver
             fraction:1.0];
}

- (BOOL)accessibilityPerformPress {
    if (!self.onTap) return NO;
    self.onTap(self.index);
    return YES;
}

- (BOOL)isAccessibilityFocused {
    return self.hasFocus;
}

- (void)setAccessibilityFocused:(BOOL)focused {
    if (focused && self.onFocus) self.onFocus(self.index);
}

- (void)startShimmer {
    if (_shimmerLayer) return;

    _shimmerLayer = [CAGradientLayer layer];
    _shimmerLayer.frame = self.layer.bounds;
    _shimmerLayer.colors = @[
        (__bridge id)[[NSColor colorWithWhite:0.5 alpha:0.1] CGColor],
        (__bridge id)[[NSColor colorWithWhite:0.5 alpha:0.3] CGColor],
        (__bridge id)[[NSColor colorWithWhite:0.5 alpha:0.1] CGColor]
    ];
    _shimmerLayer.locations = @[@0.0, @0.5, @1.0];
    _shimmerLayer.startPoint = CGPointMake(0, 0.5);
    _shimmerLayer.endPoint = CGPointMake(1, 0.5);
    [self.layer addSublayer:_shimmerLayer];

    CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:@"locations"];
    animation.fromValue = @[@(-1.0), @(-0.5), @0.0];
    animation.toValue   = @[@1.0, @1.5, @2.0];
    animation.duration = 1.5;
    animation.repeatCount = HUGE_VALF;
    [_shimmerLayer addAnimation:animation forKey:@"shimmer"];
}

- (void)stopShimmer {
    [_shimmerLayer removeFromSuperlayer];
    _shimmerLayer = nil;
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    return self.onMenu ? self.onMenu(self.index) : nil;
}

- (void)mouseEntered:(NSEvent *)event {
    _isHovered = YES;
    [self setNeedsDisplay:YES];
}

- (void)mouseExited:(NSEvent *)event {
    _isHovered = NO;
    [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent *)event {
    _mouseDownLocation = [self convertPoint:event.locationInWindow fromView:nil];
    _isTracking = YES;
    // Don't consume the event - let it propagate for potential drag operations
    [super mouseDown:event];
}

- (void)mouseUp:(NSEvent *)event {
    if (_isTracking) {
        NSPoint mouseUpLocation = [self convertPoint:event.locationInWindow fromView:nil];
        // Only trigger tap if mouse didn't move much (click, not drag)
        if (jl::biography::isClick(jl::point(_mouseDownLocation), jl::point(mouseUpLocation))) {
            NSLog(@"[Gallery/ItemView] click on item %lu", (unsigned long)self.index);
            if (self.onTap) {
                self.onTap(self.index);
            }
        }
        _isTracking = NO;
    }
    [super mouseUp:event];
}

@end

#pragma mark - Scroll view

/// An ordinary mouse wheel scrolls it sideways.
@interface ArtistGalleryScrollView : NSScrollView
@end

@implementation ArtistGalleryScrollView
- (void)scrollWheel:(NSEvent *)event {
    const jl::WheelInput wheel{.dx = event.scrollingDeltaX, .dy = event.scrollingDeltaY, .precise = event.hasPreciseScrollingDeltas != NO};
    NSClipView *clip = self.contentView;
    const auto x = jl::biography::wheelScroll(clip.bounds.origin.x, wheel, clip.bounds.size.width, self.documentView.frame.size.width);
    if (!x) { [super scrollWheel:event]; return; }
    [clip scrollToPoint:NSMakePoint(*x, clip.bounds.origin.y)];
    [self reflectScrolledClipView:clip];
}
@end

#pragma mark - ArtistGalleryView

@interface ArtistGalleryView ()

@property (nonatomic, strong) NSScrollView *scrollView;
@property (nonatomic, strong) NSView *galleryContentView;
@property (nonatomic, strong) NSMutableArray<ArtistGalleryItemView *> *itemViews;
@property (nonatomic, strong) NSMutableDictionary<NSURL *, NSImage *> *loadedImages;    // thumbnails by address
@property (nonatomic, strong) NSMutableSet<NSURL *> *missingImages;                     // addresses without a picture

@end

static jl::MonoTime now() { return std::chrono::nanoseconds(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)); }

@implementation ArtistGalleryView {
    jl::biography::ThumbnailLoads _loads;
    CAGradientLayer *_fade;                                        // the strip's mask while there is more behind an edge
    NSUInteger _focus;                                             // the index of the image that has the keyboard, or gets it
    NSTimer *_retry;                                               // for the thumbnails in sight that failed
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _itemViews = [NSMutableArray array];
        _loadedImages = [NSMutableDictionary dictionary];
        _missingImages = [NSMutableSet set];
        _captionSize = jl::biography::captionSize(jl::biography::kNormalTextSize);
        self.wantsLayer = YES;

        [self setupScrollView];
    }
    return self;
}

- (void)setupScrollView {
    // Scroll view
    self.scrollView = [[ArtistGalleryScrollView alloc] initWithFrame:self.bounds];
    self.scrollView.hasHorizontalScroller = NO;
    self.scrollView.hasVerticalScroller = NO;
    self.scrollView.horizontalScrollElasticity = NSScrollElasticityAllowed;
    self.scrollView.verticalScrollElasticity = NSScrollElasticityNone;
    self.scrollView.drawsBackground = NO;
    self.scrollView.backgroundColor = [NSColor clearColor];
    self.scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    // Content view
    self.galleryContentView = [[NSView alloc] initWithFrame:NSZeroRect];
    self.scrollView.documentView = self.galleryContentView;

    [self addSubview:self.scrollView];

    self.scrollView.contentView.postsBoundsChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(didScroll:)
                                               name:NSViewBoundsDidChangeNotification object:self.scrollView.contentView];
}

- (void)dealloc {
    [_retry invalidate];
}

- (void)viewDidUnhide {
    [super viewDidUnhide];
    [self loadVisibleImages];                                      // nothing is tried again while the strip is hidden
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.window) [self loadVisibleImages];                     // nor while it is in no window
}

- (void)didScroll:(NSNotification *)notification {
    [self updateFade];
    [self loadVisibleImages];
}

- (void)updateFade {
    const NSRect visible = self.scrollView.contentView.bounds;
    const CGFloat width = visible.size.width;
    const auto fades = jl::biography::stripFades(visible.origin.x, width, self.galleryContentView.frame.size.width);
    if (fades == jl::biography::StripFades()) {
        self.layer.mask = _fade = nil;
        return;
    }
    if (!_fade) {
        _fade = [CAGradientLayer layer];
        _fade.startPoint = CGPointMake(0, 0.5);
        _fade.endPoint = CGPointMake(1, 0.5);
        self.layer.mask = _fade;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _fade.frame = self.layer.bounds;
    id clear = (__bridge id)NSColor.clearColor.CGColor, opaque = (__bridge id)NSColor.blackColor.CGColor;
    _fade.colors = @[fades.left > 0 ? clear : opaque, opaque, opaque, fades.right > 0 ? clear : opaque];
    _fade.locations = @[@0, @(fades.left / width), @(1 - fades.right / width), @1];
    [CATransaction commit];
}

#pragma mark - Keyboard

// The strip has the keyboard for its thumbnails: it stays while they come and go, and Tab passes all of them at once.

- (BOOL)acceptsFirstResponder {
    const NSEventType now = NSApp.currentEvent.type;
    return !self.isLoading && self.itemViews.count > 0 && now != NSEventTypeLeftMouseDown;   // a click leaves it where it is
}

- (BOOL)becomeFirstResponder {
    if (![super becomeFirstResponder]) return NO;
    [self showFocus:YES];
    return YES;
}

- (BOOL)resignFirstResponder {
    if (![super resignFirstResponder]) return NO;
    [self showFocus:NO];
    return YES;
}

/// The place of the thumbnail that has the keyboard. It may have left the strip.
- (NSUInteger)focusedPlace {
    const NSUInteger place = [self.itemViews indexOfObjectPassingTest:^BOOL(ArtistGalleryItemView *view, NSUInteger, BOOL *) { return view.index >= self->_focus; }];
    return place != NSNotFound ? place : self.itemViews.count > 0 ? self.itemViews.count - 1 : 0;
}

- (void)showFocus:(BOOL)focused {
    if (self.isLoading) return;
    const NSUInteger at = [self focusedPlace];
    for (NSUInteger i = 0; i < self.itemViews.count; i++) self.itemViews[i].hasFocus = focused && i == at;
    if (focused && at < self.itemViews.count) [self scrollToIndex:self.itemViews[at].index animated:NO];
}

- (void)focusIndex:(NSUInteger)index {
    _focus = index;
    if (self.window.firstResponder == self) [self showFocus:YES];
    else [self.window makeFirstResponder:self];
}

- (void)keyDown:(NSEvent *)event {
    const std::optional<jl::KeyInput> key = jl::key(event);
    const NSUInteger at = [self focusedPlace];
    if (!key || key->modifiers != 0 || self.isLoading || at >= self.itemViews.count) { [super keyDown:event]; return; }
    if (key->key == jl::Key::Space || key->key == jl::Key::Return) {
        if (!key->repeat) [self.itemViews[at] accessibilityPerformPress];
    } else if (const auto next = jl::biography::stripFocus(key->key, at, self.itemViews.count)) {
        [self focusIndex:self.itemViews[*next].index];
    } else {
        [super keyDown:event];
    }
}

- (id)accessibilityFocusedUIElement {
    const NSUInteger at = [self focusedPlace];
    return self.window.firstResponder == self && at < self.itemViews.count ? self.itemViews[at] : [super accessibilityFocusedUIElement];
}

#pragma mark - Properties

- (void)setCaptionSize:(CGFloat)captionSize {
    _captionSize = captionSize;
    for (ArtistGalleryItemView *itemView in self.itemViews) itemView.captionSize = captionSize;
}

- (CGFloat)galleryHeight {
    return jl::biography::stripHeight(self.isLoading, self.itemViews.count);
}

- (void)setImages:(NSArray<ArtistImage *> *)images {
    // The keyboard stays on the same picture, else it goes to the first one.
    NSURL *focused = _focus < _images.count ? _images[_focus].url : nil;
    const NSUInteger place = [images indexOfObjectPassingTest:^BOOL(ArtistImage *image, NSUInteger, BOOL *) { return [image.url isEqual:focused]; }];
    _focus = place == NSNotFound ? 0 : place;
    _images = [images copy];
    _isLoading = NO;
    // What is there of the same pictures stays, what failed or was missing gets another chance.
    NSMutableSet<NSURL *> *gone = [NSMutableSet setWithArray:self.loadedImages.allKeys];
    for (ArtistImage *image in _images) [gone removeObject:image.bestThumbnailURL];
    [self.loadedImages removeObjectsForKeys:gone.allObjects];
    [self.missingImages removeAllObjects];
    _loads.clear();
    [self rebuildItemViews];
    [self loadVisibleImages];
}

- (void)setIsLoading:(BOOL)isLoading {
    _isLoading = isLoading;
    if (isLoading) {
        [self showSkeletons];
    } else {
        [self rebuildItemViews];
    }
}

#pragma mark - Layout

- (void)layout {
    [super layout];

    self.scrollView.frame = self.bounds;
    [self layoutItemViews];
    [self loadVisibleImages];
}

- (void)layoutItemViews {
    const jl::Size size = jl::size(self.bounds.size);
    const std::vector<jl::Rect> frames = jl::biography::stripItems(size.h, self.itemViews.count);
    for (NSUInteger i = 0; i < self.itemViews.count; i++) {
        self.itemViews[i].frame = jl::cg(frames[i]);
    }

    // Update content size
    const jl::Size content = jl::biography::stripContentSize(size, frames.size());
    self.galleryContentView.frame = NSMakeRect(0, 0, content.w, content.h);
    [self updateFade];
}

#pragma mark - Item Views

- (void)rebuildItemViews {
    // Remove old views
    for (ArtistGalleryItemView *itemView in self.itemViews) {
        [itemView removeFromSuperview];
    }
    [self.itemViews removeAllObjects];

    // Weak reference for callbacks
    __weak typeof(self) weakSelf = self;

    // Create new views
    for (NSUInteger i = 0; i < self.images.count; i++) {
        NSURL *address = self.images[i].bestThumbnailURL;
        if ([self.missingImages containsObject:address]) continue;
        ArtistGalleryItemView *itemView = [[ArtistGalleryItemView alloc] initWithFrame:NSZeroRect];
        itemView.index = i;
        itemView.address = address;
        itemView.isLoading = NO;
        const jl::biography::ArtistImage &image = self.images[i].core;
        itemView.isLogo = !jl::biography::isPhoto(image.type);
        itemView.captionSize = self.captionSize;
        itemView.caption = jl::ns(jl::biography::tileCredit(image));
        itemView.toolTip = jl::ns(jl::biography::plain(jl::biography::imageCredit(image)));
        itemView.accessibilityElement = YES;
        itemView.accessibilityLabel = jl::ns(jl::biography::spokenCredit(image, i, self.images.count));

        // Set tap handler
        itemView.onTap = ^(NSUInteger index) {
            typeof(self) strongSelf = weakSelf;
            if (strongSelf) {
                NSLog(@"[Gallery/View] onTap callback for index %lu", (unsigned long)index);
                if ([strongSelf.delegate respondsToSelector:@selector(galleryView:didSelectImageAtIndex:)]) {
                    [strongSelf.delegate galleryView:strongSelf didSelectImageAtIndex:index];
                }
            }
        };

        itemView.onFocus = ^(NSUInteger index) { [weakSelf focusIndex:index]; };
        itemView.onMenu = ^NSMenu *(NSUInteger index) {
            typeof(self) strongSelf = weakSelf;
            if (![strongSelf.delegate respondsToSelector:@selector(galleryView:menuForImageAtIndex:)]) return nil;
            return [strongSelf.delegate galleryView:strongSelf menuForImageAtIndex:index];
        };

        // Check if we have a cached image
        NSImage *cached = self.loadedImages[address];
        if (cached) {
            itemView.image = cached;
        }

        [self.galleryContentView addSubview:itemView];
        [self.itemViews addObject:itemView];
    }

    [self layoutItemViews];
    if (self.window && self.window.firstResponder == self) [self showFocus:YES];
    [self setNeedsDisplay:YES];
}

- (void)showSkeletons {
    // Remove old views
    for (ArtistGalleryItemView *itemView in self.itemViews) {
        [itemView removeFromSuperview];
    }
    [self.itemViews removeAllObjects];

    // Create skeleton views
    for (NSUInteger i = 0; i < jl::biography::kSkeletonCount; i++) {
        ArtistGalleryItemView *itemView = [[ArtistGalleryItemView alloc] initWithFrame:NSZeroRect];
        itemView.index = i;
        itemView.isLoading = YES;

        [self.galleryContentView addSubview:itemView];
        [self.itemViews addObject:itemView];
    }

    [self layoutItemViews];
}

#pragma mark - Image Loading

- (void)loadVisibleImages {
    // PERF-13: Only load visible images + 2 ahead
    const jl::Rect visible = jl::rect(self.scrollView.documentVisibleRect);

    __weak typeof(self) weakSelf = self;
    std::optional<jl::MonoTime> next;
    for (ArtistGalleryItemView *itemView in self.itemViews) {
        NSURL *address = itemView.address;
        if (!address || itemView.image) continue;
        if (!jl::biography::loadsThumbnail(jl::rect(itemView.frame), visible)) continue;
        const std::string key = jl::str(address.absoluteString);
        if (!_loads.begin(key, now())) {
            if (const auto at = _loads.retryAt(key)) next = std::min(next.value_or(*at), *at);
            continue;
        }

        [[ArtistImageCache shared] loadImageFromURL:address
                                               size:ArtistImageCacheSizeThumbnail
                                         completion:^(NSImage *image, ArtistImageOutcome outcome) {
            [weakSelf thumbnail:image outcome:outcome from:address];
        }];
    }
    [_retry invalidate];
    _retry = nil;
    if (!next) return;
    const NSTimeInterval wait = std::max(0.0, std::chrono::duration<double>(*next - now()).count());
    _retry = [NSTimer scheduledTimerWithTimeInterval:wait repeats:NO block:^(NSTimer *) {
        if (weakSelf.window && !weakSelf.hiddenOrHasHiddenAncestor) [weakSelf loadVisibleImages];
    }];
}

/// The strip may show other pictures by now, or placeholders.
- (void)thumbnail:(NSImage *)image outcome:(ArtistImageOutcome)outcome from:(NSURL *)address {
    if (![[self.images valueForKey:@"bestThumbnailURL"] containsObject:address]) return;
    switch (outcome) {
        case ArtistImageOutcomeThere:
            self.loadedImages[address] = image;
            for (ArtistGalleryItemView *itemView in self.itemViews) {
                if ([itemView.address isEqual:address]) itemView.image = image;
            }
            break;
        case ArtistImageOutcomeNoPicture:
            [self.missingImages addObject:address];
            if (self.isLoading) break;
            [self rebuildItemViews];
            if (self.itemViews.count == 0) self.superview.needsLayout = YES;   // the strip has no height now
            [self loadVisibleImages];                              // what has moved up
            break;
        case ArtistImageOutcomeFailed:
            _loads.failed(jl::str(address.absoluteString), now());
            [self loadVisibleImages];                              // which plans the next try
            break;
    }
}

#pragma mark - Scrolling

- (void)scrollToIndex:(NSUInteger)index animated:(BOOL)animated {
    const NSUInteger place = [self.itemViews indexOfObjectPassingTest:^BOOL(ArtistGalleryItemView *view, NSUInteger, BOOL *) { return view.index == index; }];
    if (place == NSNotFound) return;

    const NSRect visibleRect = NSInsetRect(self.itemViews[place].frame, -jl::biography::kFadeWidth, 0);   // clear of the fading edges

    if (animated) {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = 0.3;
            [self.galleryContentView scrollRectToVisible:visibleRect];
        }];
    } else {
        [self.galleryContentView scrollRectToVisible:visibleRect];
    }
}

#pragma mark - Clear

- (void)clear {
    _images = nil;
    _isLoading = NO;
    [self.loadedImages removeAllObjects];
    [self.missingImages removeAllObjects];
    _loads.clear();
    [_retry invalidate];
    _retry = nil;

    for (ArtistGalleryItemView *itemView in self.itemViews) {
        [itemView removeFromSuperview];
    }
    [self.itemViews removeAllObjects];

    [self setNeedsDisplay:YES];
}

@end
