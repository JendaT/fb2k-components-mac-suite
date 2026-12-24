//
//  AlbumArtHeroView.mm
//  foo_jl_album_art_mac
//
//  See AlbumArtHeroView.h. Back to front:
//  1. backgroundView, layer-backed and clipped to its bounds, holding only
//     layers: the base colour, the backdrop (its fade baked into the image),
//     the cover's shadow (a shadow path, no content), the cover (fitted frame,
//     rounded, a one-pixel hairline) and the placeholder for no image.
//  2. Title, artist and album labels.
//  3. The dots and the two arrow buttons.
//

#import "AlbumArtHeroView.h"

#import <QuartzCore/QuartzCore.h>

#include "album_art/HeroLayout.h"
#include "album_art/SlideshowGate.h"

#include <algorithm>
#include <cmath>

using namespace jl::album_art;
namespace pal = albumart::palette;

static const NSTimeInterval kTrackFade = 0.30;
static const NSTimeInterval kStepFade = 0.25;
static const NSTimeInterval kSlideshowFade = 0.60;
static const NSTimeInterval kArrowFade = 0.15;
static const double kWheelStepInterval = 0.4;
static const CGFloat kSwipeThreshold = 40.0;
static const CGFloat kPlaceholderSymbolFraction = 0.36;

static BOOL ReduceMotion(void) {
    return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
}

static BOOL IncreaseContrast(void) {
    return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast;
}

static NSRect RectOf(const HeroRect &r) {
    return NSMakeRect(r.x, r.y, r.w, r.h);
}

static NSFontWeight WeightOf(HeroWeight w) {
    switch (w) {
        case HeroWeight::Regular: return NSFontWeightRegular;
        case HeroWeight::Medium: return NSFontWeightMedium;
        case HeroWeight::Semibold: return NSFontWeightSemibold;
        case HeroWeight::Bold: return NSFontWeightBold;
    }
    return NSFontWeightRegular;
}

static NSFont *FontOf(const HeroFont &f) {
    return [NSFont systemFontOfSize:f.size weight:WeightOf(f.weight)];
}

static NSColor *ColorOf(const pal::RGB &c, CGFloat alpha = 1.0) {
    return [NSColor colorWithSRGBRed:c.r green:c.g blue:c.b alpha:alpha];
}

#pragma mark - Data objects

@implementation AlbumArtHeroImage

- (instancetype)initWithImage:(CGImageRef)image {
    self = [super init];
    if (self) {
        _image = image ? CGImageRetain(image) : NULL;
        const size_t w = image ? CGImageGetWidth(image) : 0, h = image ? CGImageGetHeight(image) : 0;
        _aspect = (w > 0 && h > 0) ? (CGFloat)w / (CGFloat)h : 1.0;
    }
    return self;
}

- (void)dealloc {
    if (_image) CGImageRelease(_image);
}

@end

@implementation AlbumArtHeroArt {
    pal::Palette _palette;
}

- (instancetype)initWithPalette:(const pal::Palette &)palette
                   backdropDark:(CGImageRef)dark
                  backdropLight:(CGImageRef)light {
    self = [super init];
    if (self) {
        _palette = palette;
        _backdropDark = dark ? CGImageRetain(dark) : NULL;
        _backdropLight = light ? CGImageRetain(light) : NULL;
    }
    return self;
}

- (const pal::Palette &)palette {
    return _palette;
}

- (void)dealloc {
    if (_backdropDark) CGImageRelease(_backdropDark);
    if (_backdropLight) CGImageRelease(_backdropLight);
}

@end

#pragma mark - Pieces

// Holds the background layers. Flipped, like the hero, so the layers share its
// y-down frames.
@interface AlbumArtHeroBackgroundView : NSView
@end

@implementation AlbumArtHeroBackgroundView

- (BOOL)isFlipped {
    return YES;
}

- (NSView *)hitTest:(NSPoint)point {
    return nil;  // clicks belong to the hero
}

- (BOOL)isAccessibilityElement {
    return NO;
}

@end

// A 28 pt round button with a chevron. Black at 0.40, 0.55 while hovered or
// pressed, the symbol white.
@interface AlbumArtHeroArrowButton : NSButton
@property (nonatomic) NSInteger direction;
@property (nonatomic) BOOL hovered;
@end

@implementation AlbumArtHeroArrowButton {
    NSTrackingArea *_tracking;
}

- (instancetype)initWithDirection:(NSInteger)direction {
    self = [super initWithFrame:NSMakeRect(0, 0, 28, 28)];
    if (self) {
        _direction = direction;
        self.bordered = NO;
        self.title = @"";
        self.buttonType = NSButtonTypeMomentaryChange;
        self.refusesFirstResponder = YES;
        self.accessibilityLabel = direction < 0 ? @"Previous Image" : @"Next Image";
    }
    return self;
}

+ (NSImage *)chevronForDirection:(NSInteger)direction {
    static NSImage *left = nil, *right = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:13
                                                                                              weight:NSFontWeightSemibold];
        NSImage *(^tinted)(NSString *) = ^NSImage *(NSString *name) {
            NSImage *symbol = [[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil]
                imageWithSymbolConfiguration:config];
            if (!symbol) return nil;
            const NSSize size = symbol.size;
            return [NSImage imageWithSize:size
                                  flipped:NO
                           drawingHandler:^BOOL(NSRect rect) {
                               [symbol drawInRect:rect];
                               [[NSColor whiteColor] set];
                               NSRectFillUsingOperation(rect, NSCompositingOperationSourceIn);
                               return YES;
                           }];
        };
        left = tinted(@"chevron.left");
        right = tinted(@"chevron.right");
    });
    return direction < 0 ? left : right;
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:self.bounds
                                             options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp |
                                                     NSTrackingInVisibleRect
                                               owner:self
                                            userInfo:nil];
    [self addTrackingArea:_tracking];
}

- (void)mouseEntered:(NSEvent *)event {
    self.hovered = YES;
    [self setNeedsDisplay:YES];
}

- (void)mouseExited:(NSEvent *)event {
    self.hovered = NO;
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    const NSRect b = self.bounds;
    const BOOL active = self.hovered || self.cell.isHighlighted;
    [[[NSColor blackColor] colorWithAlphaComponent:active ? 0.55 : 0.40] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:b] fill];
    NSImage *chevron = [AlbumArtHeroArrowButton chevronForDirection:self.direction];
    if (chevron) {
        const NSSize s = chevron.size;
        const NSRect r = NSMakeRect(NSMidX(b) - s.width / 2, NSMidY(b) - s.height / 2, s.width, s.height);
        [chevron drawInRect:NSIntegralRect(r)];
    }
}

@end

// One dot: a 6 pt circle in a 14x14 target. The shown image's dot is nearly
// opaque, the others faint.
@interface AlbumArtHeroDotButton : NSButton
@property (nonatomic) BOOL current;
@property (nonatomic, strong) NSColor *dotColor;
@end

@implementation AlbumArtHeroDotButton

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.bordered = NO;
        self.title = @"";
        self.buttonType = NSButtonTypeMomentaryChange;
        self.refusesFirstResponder = YES;
        _dotColor = [NSColor whiteColor];
    }
    return self;
}

- (void)drawRect:(NSRect)dirtyRect {
    const NSRect b = self.bounds;
    const CGFloat d = kHeroDotSize;
    const NSRect dot = NSMakeRect(NSMidX(b) - d / 2, NSMidY(b) - d / 2, d, d);
    [[self.dotColor colorWithAlphaComponent:self.current ? 0.95 : 0.35] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:dot] fill];
}

@end

#pragma mark - Hero view

@interface AlbumArtHeroView ()
@end

@implementation AlbumArtHeroView {
    AlbumArtHeroBackgroundView *_background;
    CALayer *_baseLayer;
    CALayer *_backdropLayer;
    CALayer *_shadowLayer;
    CALayer *_coverLayer;
    CALayer *_placeholderLayer;
    CALayer *_symbolLayer;

    NSTextField *_titleLabel;
    NSTextField *_artistLabel;
    NSTextField *_albumLabel;

    NSView *_dotsView;
    NSMutableArray<AlbumArtHeroDotButton *> *_dots;
    AlbumArtHeroArrowButton *_previousButton;
    AlbumArtHeroArrowButton *_nextButton;
    BOOL _arrowsShown;

    HeroLayout _layout;

    AlbumArtHeroArt *_art;
    AlbumArtHeroImage *_cover;
    BOOL _hasTrack;
    NSString *_title, *_artist, *_album;
    NSArray<NSString *> *_pageNames;
    NSUInteger _currentPage;

    NSTrackingArea *_coverTracking;
    BOOL _pointerOverCover;
    BOOL _reviewPointerOver;
    BOOL _menuOpen;
    NSTimer *_timer;
    __weak NSWindow *_observedWindow;

    int _symbolAppearance;  // -1 none yet, 0 light, 1 dark

    CGFloat _scrollX, _scrollY;
    BOOL _scrollStepped;
    BOOL _scrollVertical;
    NSTimeInterval _lastWheelStep;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        [self buildViews];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super initWithCoder:coder];
    if (self) {
        [self buildViews];
    }
    return self;
}

- (void)dealloc {
    [_timer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
}

- (CALayer *)plainLayer {
    CALayer *layer = [CALayer layer];
    // Every change here is set directly, never animated implicitly.
    layer.actions = @{
        @"bounds" : [NSNull null], @"position" : [NSNull null], @"frame" : [NSNull null],
        @"contents" : [NSNull null], @"hidden" : [NSNull null], @"backgroundColor" : [NSNull null],
        @"cornerRadius" : [NSNull null], @"shadowPath" : [NSNull null], @"shadowRadius" : [NSNull null],
        @"shadowOffset" : [NSNull null], @"shadowOpacity" : [NSNull null], @"borderColor" : [NSNull null],
        @"borderWidth" : [NSNull null], @"contentsScale" : [NSNull null],
    };
    return layer;
}

- (void)buildViews {
    self.wantsLayer = YES;
    _footerIdle = YES;
    _slideshowInterval = 10;
    _pageNames = @[];
    _title = @"";
    _artist = @"";
    _album = @"";
    _dots = [NSMutableArray array];
    _symbolAppearance = -1;

    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = @"Album Art";

    [self setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [self setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationVertical];

    _background = [[AlbumArtHeroBackgroundView alloc] initWithFrame:self.bounds];
    _background.wantsLayer = YES;
    // The backdrop is larger than the view, so the background view clips it.
    // AppKit owns masksToBounds on a backing layer and syncs it from the view's
    // own clipping, which is off by default from macOS 14; before 14 views clip
    // anyway.
    if (@available(macOS 14.0, *)) {
        _background.clipsToBounds = YES;
    } else {
        _background.layer.masksToBounds = YES;
    }
    [self addSubview:_background];

    _baseLayer = [self plainLayer];
    _backdropLayer = [self plainLayer];
    _backdropLayer.contentsGravity = kCAGravityResizeAspectFill;
    _backdropLayer.magnificationFilter = kCAFilterLinear;
    _backdropLayer.minificationFilter = kCAFilterLinear;
    _shadowLayer = [self plainLayer];
    _shadowLayer.shadowColor = CGColorGetConstantColor(kCGColorBlack);
    _coverLayer = [self plainLayer];
    _coverLayer.contentsGravity = kCAGravityResize;
    _coverLayer.masksToBounds = YES;
    _coverLayer.minificationFilter = kCAFilterTrilinear;
    _coverLayer.magnificationFilter = kCAFilterLinear;
    _placeholderLayer = [self plainLayer];
    _symbolLayer = [self plainLayer];
    _symbolLayer.contentsGravity = kCAGravityResizeAspect;
    [_placeholderLayer addSublayer:_symbolLayer];

    CALayer *host = _background.layer;
    [host addSublayer:_baseLayer];
    [host addSublayer:_backdropLayer];
    [host addSublayer:_shadowLayer];
    [host addSublayer:_coverLayer];
    [host addSublayer:_placeholderLayer];

    _titleLabel = [self makeLabel];
    _artistLabel = [self makeLabel];
    _albumLabel = [self makeLabel];

    _dotsView = [[NSView alloc] initWithFrame:NSZeroRect];
    [self addSubview:_dotsView];

    _previousButton = [[AlbumArtHeroArrowButton alloc] initWithDirection:-1];
    _previousButton.target = self;
    _previousButton.action = @selector(previousClicked:);
    _nextButton = [[AlbumArtHeroArrowButton alloc] initWithDirection:1];
    _nextButton.target = self;
    _nextButton.action = @selector(nextClicked:);
    for (NSButton *b in @[ _previousButton, _nextButton ]) {
        b.hidden = YES;
        b.alphaValue = 0;
        [self addSubview:b];
    }

    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self
                                                       selector:@selector(accessibilityDisplayOptionsChanged:)
                                                           name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification
                                                         object:nil];
    [self showNoTrackWithTransition:AlbumArtHeroTransitionNone];
}

- (NSTextField *)makeLabel {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.maximumNumberOfLines = 1;
    label.drawsBackground = NO;
    label.selectable = NO;
    [self addSubview:label];
    return label;
}

- (BOOL)isFlipped {
    return YES;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
}

#pragma mark Appearance

- (BOOL)isDark {
    NSAppearanceName name =
        [self.effectiveAppearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]];
    return [name isEqualToString:NSAppearanceNameDarkAqua];
}

// A dynamic system colour as this view's appearance resolves it.
- (CGColorRef)resolved:(NSColor *)color {
    __block CGColorRef cg = NULL;
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        cg = color.CGColor;
    }];
    return cg;
}

- (NSColor *)resolvedColor:(NSColor *)color {
    __block NSColor *out = color;
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        out = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: color;
    }];
    return out;
}

// The music note, tinted for this appearance, drawn once per appearance.
- (CGImageRef)placeholderSymbolImage {
    NSImage *symbol = [NSImage imageWithSystemSymbolName:@"music.note" accessibilityDescription:nil];
    if (!symbol) return NULL;
    NSColor *tint = [self resolvedColor:[NSColor tertiaryLabelColor]];
    const CGFloat side = 256;
    NSImage *image = [NSImage imageWithSize:NSMakeSize(side, side)
                                    flipped:NO
                             drawingHandler:^BOOL(NSRect rect) {
                                 const NSSize s = symbol.size;
                                 const CGFloat k = std::min(rect.size.width / s.width, rect.size.height / s.height);
                                 const NSRect r = NSMakeRect((rect.size.width - s.width * k) / 2,
                                                             (rect.size.height - s.height * k) / 2, s.width * k,
                                                             s.height * k);
                                 [symbol drawInRect:r];
                                 // SourceIn takes the tint's colour and alpha where the symbol is.
                                 [tint set];
                                 NSRectFillUsingOperation(rect, NSCompositingOperationSourceIn);
                                 return YES;
                             }];
    NSRect proposed = NSMakeRect(0, 0, side, side);
    return [image CGImageForProposedRect:&proposed context:nil hints:nil];
}

- (void)applyAppearance {
    const BOOL dark = [self isDark];
    const BOOL contrast = IncreaseContrast();
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (_art) {
        const pal::Scheme &s = dark ? _art.palette.dark : _art.palette.light;
        NSColor *base = ColorOf(s.base);
        _baseLayer.backgroundColor = base.CGColor;
        _backdropLayer.contents = (__bridge id)(dark ? _art.backdropDark : _art.backdropLight);
        _backdropLayer.hidden = NO;
        _titleLabel.textColor = ColorOf(s.text);
        NSColor *secondary = contrast ? ColorOf(s.text) : ColorOf(s.secondaryText);
        _artistLabel.textColor = secondary;
        _albumLabel.textColor = secondary;
        for (AlbumArtHeroDotButton *dot in _dots) {
            dot.dotColor = ColorOf(s.text);
            [dot setNeedsDisplay:YES];
        }
    } else {
        _baseLayer.backgroundColor =
            self.inShellSlot ? CGColorGetConstantColor(kCGColorClear) : [self resolved:[NSColor controlBackgroundColor]];
        _backdropLayer.contents = nil;
        _backdropLayer.hidden = YES;
        _titleLabel.textColor = _hasTrack ? [NSColor labelColor] : [NSColor secondaryLabelColor];
        _artistLabel.textColor = [NSColor secondaryLabelColor];
        _albumLabel.textColor = [NSColor secondaryLabelColor];
    }
    _shadowLayer.shadowOpacity = dark ? 0.45f : 0.22f;
    const CGFloat hairlineAlpha = contrast ? 0.25 : 0.10;
    _coverLayer.borderColor =
        (dark ? [NSColor colorWithWhite:1 alpha:hairlineAlpha] : [NSColor colorWithWhite:0 alpha:hairlineAlpha]).CGColor;
    const CGFloat scale = self.window ? self.window.backingScaleFactor : 2.0;
    _coverLayer.borderWidth = 1.0 / scale;
    for (CALayer *layer in @[ _baseLayer, _backdropLayer, _shadowLayer, _coverLayer, _placeholderLayer, _symbolLayer ]) {
        layer.contentsScale = scale;
    }
    _placeholderLayer.backgroundColor = [self resolved:[NSColor quaternaryLabelColor]];
    if (_symbolAppearance != (dark ? 1 : 0)) {
        _symbolAppearance = dark ? 1 : 0;
        _symbolLayer.contents = (__bridge id)[self placeholderSymbolImage];
    }
    [CATransaction commit];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self applyAppearance];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self applyAppearance];
}

- (void)accessibilityDisplayOptionsChanged:(NSNotification *)note {
    _symbolAppearance = -1;
    [self applyAppearance];
}

- (void)setInShellSlot:(BOOL)inShellSlot {
    _inShellSlot = inShellSlot;
    [self applyAppearance];
}

#pragma mark Content

static NSString *NonEmpty(NSString *s) {
    return s.length > 0 ? s : @"";
}

- (void)setTitle:(NSString *)title artist:(NSString *)artist album:(NSString *)album {
    NSString *t = NonEmpty(title), *a = NonEmpty(artist), *b = NonEmpty(album);
    if ([t isEqualToString:_title] && [a isEqualToString:_artist] && [b isEqualToString:_album]) return;
    _title = t;
    _artist = a;
    _album = b;
    _titleLabel.stringValue = t;
    _artistLabel.stringValue = a;
    _albumLabel.stringValue = b;
    self.needsLayout = YES;
}

- (void)setPageNames:(NSArray<NSString *> *)names current:(NSUInteger)current {
    _pageNames = [names copy] ?: @[];
    _currentPage = current;
    while (_dots.count > _pageNames.count) {
        [_dots.lastObject removeFromSuperview];
        [_dots removeLastObject];
    }
    while (_dots.count < _pageNames.count) {
        AlbumArtHeroDotButton *dot = [[AlbumArtHeroDotButton alloc] initWithFrame:NSMakeRect(0, 0, 14, 14)];
        dot.target = self;
        dot.action = @selector(dotClicked:);
        dot.tag = (NSInteger)_dots.count;
        [_dotsView addSubview:dot];
        [_dots addObject:dot];
    }
    for (NSUInteger i = 0; i < _dots.count; i++) {
        AlbumArtHeroDotButton *dot = _dots[i];
        dot.current = i == current;
        dot.accessibilityLabel = _pageNames[i];
        dot.accessibilityValue = i == current ? @"Shown" : nil;
        if (_art) dot.dotColor = ColorOf(([self isDark] ? _art.palette.dark : _art.palette.light).text);
        [dot setNeedsDisplay:YES];
    }
    self.needsLayout = YES;
    [self evaluateSlideshow];
}

- (BOOL)hasArt {
    return _art != nil;
}

- (BOOL)showsTrack {
    return _hasTrack;
}

- (void)showArt:(AlbumArtHeroArt *)art cover:(AlbumArtHeroImage *)cover transition:(AlbumArtHeroTransition)transition {
    _art = cover ? art : nil;
    _cover = cover;
    _hasTrack = YES;
    if (!_cover) _pageNames = @[];
    [self commitContentWithTransition:transition];
}

- (void)showCover:(AlbumArtHeroImage *)cover transition:(AlbumArtHeroTransition)transition {
    if (!_art || !cover) return;
    _cover = cover;
    [self commitContentWithTransition:transition];
}

- (void)showNoTrackWithTransition:(AlbumArtHeroTransition)transition {
    _art = nil;
    _cover = nil;
    _hasTrack = NO;
    _pageNames = @[];
    [self setTitle:@"Not Playing" artist:nil album:nil];
    [self commitContentWithTransition:transition];
}

// Content, colours and frames in one transaction, with the fade over it.
- (void)commitContentWithTransition:(AlbumArtHeroTransition)transition {
    if (_pageNames.count == 0) [self setPageNames:@[] current:0];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _coverLayer.contents = _cover ? (__bridge id)_cover.image : nil;
    _coverLayer.hidden = _cover == nil;
    _shadowLayer.hidden = _cover == nil;
    _placeholderLayer.hidden = _cover != nil;
    [self applyAppearance];
    [self applyLayout];
    [self addTransition:transition];
    [CATransaction commit];
    [self evaluateSlideshow];
}

- (void)addTransition:(AlbumArtHeroTransition)transition {
    if (transition == AlbumArtHeroTransitionNone || ReduceMotion()) return;
    CATransition *fade = [CATransition animation];
    fade.type = kCATransitionFade;
    fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    switch (transition) {
        case AlbumArtHeroTransitionTrack:
            // The whole background, so the base colour and the shadow fade with
            // the cover and the backdrop rather than snapping under them.
            fade.duration = kTrackFade;
            [_background.layer addAnimation:fade forKey:@"heroFade"];
            break;
        case AlbumArtHeroTransitionStep:
        case AlbumArtHeroTransitionSlideshow:
            fade.duration = transition == AlbumArtHeroTransitionStep ? kStepFade : kSlideshowFade;
            [_coverLayer addAnimation:fade forKey:@"heroFade"];
            [_shadowLayer addAnimation:[fade copy] forKey:@"heroFade"];
            break;
        case AlbumArtHeroTransitionNone:
            break;
    }
}

#pragma mark Layout

- (void)layout {
    [super layout];
    [self applyLayout];
}

// The host frames this view directly (AlbumArtView's art area), so a size
// change lays it out at once: frames only, no image is made again.
- (void)setFrameSize:(NSSize)newSize {
    const BOOL changed = !NSEqualSizes(newSize, self.frame.size);
    [super setFrameSize:newSize];
    if (changed) [self applyLayout];
}

- (void)applyLayout {
    const NSRect bounds = self.bounds;
    HeroLayoutInput in;
    in.width = NSWidth(bounds);
    in.height = NSHeight(bounds);
    in.imageAspect = _cover ? _cover.aspect : 1.0;
    in.hasTitle = _title.length > 0;
    in.hasArtist = _artist.length > 0;
    in.hasAlbum = _album.length > 0;
    in.pageCount = _art ? (int)std::max<NSUInteger>(1, _pageNames.count) : 1;
    HeroLayout L = heroLayout(in);
    if (L.sizeClass == HeroClass::Large && !L.title.empty() &&
        (L.mode == HeroMode::Stacked || L.mode == HeroMode::SideBySide)) {
        const CGFloat width = [_title sizeWithAttributes:@{NSFontAttributeName : FontOf(L.titleFont)}].width;
        if (width > L.textWidth) {
            in.titleLines = 2;
            L = heroLayout(in);
        }
    }
    _layout = L;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _background.frame = bounds;
    _baseLayer.frame = _background.bounds;
    _backdropLayer.frame = RectOf(L.backdrop);

    const NSRect cover = RectOf(L.cover);
    _shadowLayer.frame = cover;
    CGPathRef path = CGPathCreateWithRoundedRect(CGRectMake(0, 0, cover.size.width, cover.size.height),
                                                 std::min<CGFloat>(L.coverRadius, cover.size.width / 2),
                                                 std::min<CGFloat>(L.coverRadius, cover.size.height / 2), NULL);
    _shadowLayer.shadowPath = path;
    CGPathRelease(path);
    _shadowLayer.shadowRadius = L.shadowRadius;
    // shadowOffset is in the layer's own geometry: down is +y when the tree is flipped.
    const CGFloat down = _shadowLayer.contentsAreFlipped ? 1.0 : -1.0;
    _shadowLayer.shadowOffset = CGSizeMake(0, down * L.shadowOffsetY);
    _coverLayer.frame = cover;
    _coverLayer.cornerRadius = L.coverRadius;
    _placeholderLayer.frame = cover;
    _placeholderLayer.cornerRadius = L.coverRadius;
    const CGFloat symbol = std::round(std::min(cover.size.width, cover.size.height) * kPlaceholderSymbolFraction);
    _symbolLayer.frame =
        CGRectMake(std::round((cover.size.width - symbol) / 2), std::round((cover.size.height - symbol) / 2), symbol, symbol);
    [CATransaction commit];
    [self noteFocusRingMaskChanged];  // the ring follows the cover

    const NSTextAlignment align = L.align == HeroAlign::Left ? NSTextAlignmentLeft : NSTextAlignmentCenter;
    struct Line {
        NSTextField *label;
        const HeroRect *rect;
        const HeroFont *font;
        int lines;
    };
    const Line lines[] = {{_titleLabel, &L.title, &L.titleFont, L.titleLines},
                          {_artistLabel, &L.artist, &L.artistFont, 1},
                          {_albumLabel, &L.album, &L.albumFont, 1}};
    for (const Line &line : lines) {
        NSTextField *label = line.label;
        const BOOL shown = !line.rect->empty() && !L.textHidden;
        label.hidden = !shown;
        if (!shown) continue;
        label.font = FontOf(*line.font);
        label.alignment = align;
        if (line.lines > 1) {
            label.maximumNumberOfLines = line.lines;
            label.cell.wraps = YES;
            label.cell.truncatesLastVisibleLine = YES;
            label.lineBreakMode = NSLineBreakByWordWrapping;
        } else {
            label.maximumNumberOfLines = 1;
            label.cell.wraps = NO;
            label.lineBreakMode = NSLineBreakByTruncatingTail;
        }
        label.frame = RectOf(*line.rect);
    }

    _dotsView.hidden = !L.showDots || !_art;
    _dotsView.frame = RectOf(L.dots);
    for (NSUInteger i = 0; i < _dots.count; i++) {
        const HeroRect r = heroDotRect(L, (int)i);
        _dots[i].frame = NSMakeRect(r.x - L.dots.x, r.y - L.dots.y, r.w, r.h);
    }
    _previousButton.frame = RectOf(L.arrowPrevious);
    _nextButton.frame = RectOf(L.arrowNext);

    [self updateCoverTracking];
    [self updateArrowsAnimated:NO];
}

#pragma mark Hover and arrows

- (void)updateCoverTracking {
    if (_coverTracking) [self removeTrackingArea:_coverTracking];
    _coverTracking = nil;
    const NSRect cover = RectOf(_layout.cover);
    if (NSIsEmptyRect(cover)) {
        [self setPointerOver:NO];
        return;
    }
    _coverTracking = [[NSTrackingArea alloc] initWithRect:cover
                                                  options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp
                                                    owner:self
                                                 userInfo:nil];
    [self addTrackingArea:_coverTracking];
    // The pointer may already be inside the new rect, where no entry fires.
    if (_reviewPointerOver) {
        [self setPointerOver:YES];
    } else if (self.window) {
        const NSPoint p = [self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil];
        [self setPointerOver:NSPointInRect(p, cover) && NSApp.isActive];
    }
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    [self updateCoverTracking];
}

- (void)mouseEntered:(NSEvent *)event {
    if (event.trackingArea == _coverTracking) [self setPointerOver:YES];
}

- (void)mouseExited:(NSEvent *)event {
    if (event.trackingArea == _coverTracking) [self setPointerOver:NO];
}

- (void)setPointerOver:(BOOL)over {
    if (_pointerOverCover == over) return;
    _pointerOverCover = over;
    [self updateArrowsAnimated:YES];
    [self evaluateSlideshow];
}

- (void)setPointerOverCoverForReview:(BOOL)over {
    _reviewPointerOver = over;
    _pointerOverCover = over;
    [self updateArrowsAnimated:NO];
}

- (void)updateArrowsAnimated:(BOOL)animated {
    const BOOL show = _art != nil && _layout.showArrows && _pointerOverCover;
    if (show == _arrowsShown && (show ? !_previousButton.hidden : _previousButton.hidden)) return;
    _arrowsShown = show;
    NSArray<NSButton *> *buttons = @[ _previousButton, _nextButton ];
    if (!animated || ReduceMotion()) {
        for (NSButton *b in buttons) {
            b.alphaValue = show ? 1 : 0;
            b.hidden = !show;
        }
        return;
    }
    if (show) {
        for (NSButton *b in buttons) b.hidden = NO;
    }
    __weak AlbumArtHeroView *weakSelf = self;
    [NSAnimationContext
        runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = kArrowFade;
            for (NSButton *b in buttons) b.animator.alphaValue = show ? 1 : 0;
        }
        completionHandler:^{
            AlbumArtHeroView *strongSelf = weakSelf;
            if (!strongSelf || strongSelf->_arrowsShown) return;
            for (NSButton *b in buttons) b.hidden = YES;
        }];
}

#pragma mark Clicks, keys, gestures

- (void)previousClicked:(id)sender {
    [self.delegate heroViewStep:-1];
}

- (void)nextClicked:(id)sender {
    [self.delegate heroViewStep:1];
}

- (void)dotClicked:(NSButton *)sender {
    [self.delegate heroViewShowIndex:(NSUInteger)sender.tag];
}

// Keyboard focus comes only from the keyboard (Tab, the key-view loop), never
// from a click: a click on the cover, an arrow or a dot leaves the view that
// had focus (the playlist) focused, so Space, Up/Down and Return keep working
// there, as with Classic, which never took focus. NSWindow asks this while
// the click is the current event before it moves focus.
- (BOOL)acceptsFirstResponder {
    switch (NSApp.currentEvent.type) {
        case NSEventTypeLeftMouseDown:
        case NSEventTypeLeftMouseUp:
        case NSEventTypeLeftMouseDragged:
        case NSEventTypeRightMouseDown:
        case NSEventTypeRightMouseUp:
        case NSEventTypeRightMouseDragged:
        case NSEventTypeOtherMouseDown:
        case NSEventTypeOtherMouseUp:
        case NSEventTypeOtherMouseDragged:
        case NSEventTypePressure:
            return NO;
        default:
            return YES;
    }
}

// With keyboard focus (after Tab), the system focus ring goes around the
// cover, or the placeholder, with the cover's rounded corners; the whole view
// when the layout has no cover rect.
- (NSRect)heroFocusRingRect {
    const NSRect cover = RectOf(_layout.cover);
    return NSIsEmptyRect(cover) ? NSInsetRect(self.bounds, 2, 2) : cover;
}

- (NSRect)focusRingMaskBounds {
    return [self heroFocusRingRect];
}

- (void)drawFocusRingMask {
    const NSRect ring = [self heroFocusRingRect];
    if (NSIsEmptyRect(ring)) return;
    const CGFloat radius = std::min<CGFloat>(_layout.coverRadius, std::min(NSWidth(ring), NSHeight(ring)) / 2);
    [[NSBezierPath bezierPathWithRoundedRect:ring xRadius:radius yRadius:radius] fill];
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    return NO;
}

- (void)mouseDown:(NSEvent *)event {
    if (event.modifierFlags & NSEventModifierFlagControl) {
        NSMenu *menu = [self menuForEvent:event];
        if (menu) [NSMenu popUpContextMenu:menu withEvent:event forView:self];
    }
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSMenu *menu = [self.delegate heroViewMenu];
    if (menu && !menu.delegate) menu.delegate = self;
    return menu;
}

- (void)menuWillOpen:(NSMenu *)menu {
    _menuOpen = YES;
    [self evaluateSlideshow];
}

- (void)menuDidClose:(NSMenu *)menu {
    _menuOpen = NO;
    [self evaluateSlideshow];
}

- (void)keyDown:(NSEvent *)event {
    const NSEventModifierFlags mods = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                                                            NSEventModifierFlagControl | NSEventModifierFlagShift);
    NSString *chars = event.charactersIgnoringModifiers;
    const unichar c = chars.length > 0 ? [chars characterAtIndex:0] : 0;
    if (mods == 0 && c == NSLeftArrowFunctionKey) {
        [self.delegate heroViewStep:-1];
        return;
    }
    if (mods == 0 && c == NSRightArrowFunctionKey) {
        [self.delegate heroViewStep:1];
        return;
    }
    [super keyDown:event];
}

// Trackpad: one step per horizontal gesture once it has moved 40 pt and is
// mostly sideways; momentum is ignored. A wheel steps at most every 0.4 s on
// its horizontal axis. Vertical scrolling goes on to super.
- (void)scrollWheel:(NSEvent *)event {
    if (!event.hasPreciseScrollingDeltas) {
        if (std::fabs(event.scrollingDeltaX) > std::fabs(event.scrollingDeltaY) && event.scrollingDeltaX != 0) {
            if (event.timestamp - _lastWheelStep >= kWheelStepInterval) {
                _lastWheelStep = event.timestamp;
                [self.delegate heroViewStep:event.scrollingDeltaX < 0 ? 1 : -1];
            }
            return;
        }
        [super scrollWheel:event];
        return;
    }
    if (event.momentumPhase != NSEventPhaseNone) {
        if (_scrollVertical) [super scrollWheel:event];
        return;
    }
    const NSEventPhase phase = event.phase;
    if (phase & (NSEventPhaseBegan | NSEventPhaseMayBegin)) {
        _scrollX = _scrollY = 0;
        _scrollStepped = NO;
        _scrollVertical = NO;
    }
    _scrollX += event.scrollingDeltaX;
    _scrollY += event.scrollingDeltaY;
    if (!_scrollStepped && std::fabs(_scrollY) > std::fabs(_scrollX) && std::fabs(_scrollY) > 2) _scrollVertical = YES;
    if (_scrollVertical) {
        [super scrollWheel:event];
    } else if (!_scrollStepped && std::fabs(_scrollX) >= kSwipeThreshold && std::fabs(_scrollX) >= 1.5 * std::fabs(_scrollY)) {
        _scrollStepped = YES;
        [self.delegate heroViewStep:_scrollX < 0 ? 1 : -1];
    }
    if (phase & (NSEventPhaseEnded | NSEventPhaseCancelled)) {
        _scrollX = _scrollY = 0;
        _scrollStepped = NO;
    }
}

- (void)swipeWithEvent:(NSEvent *)event {
    if (event.deltaX > 0) {
        [self.delegate heroViewStep:-1];
    } else if (event.deltaX < 0) {
        [self.delegate heroViewStep:1];
    } else {
        [super swipeWithEvent:event];
    }
}

#pragma mark Visibility

- (BOOL)showable {
    return self.window != nil && !self.hiddenOrHasHiddenAncestor;
}

- (void)viewWillMoveToWindow:(NSWindow *)newWindow {
    [super viewWillMoveToWindow:newWindow];
    NSWindow *old = _observedWindow;
    if (old && old != newWindow) {
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc removeObserver:self name:NSWindowDidChangeOcclusionStateNotification object:old];
        [nc removeObserver:self name:NSWindowWillBeginSheetNotification object:old];
        [nc removeObserver:self name:NSWindowDidEndSheetNotification object:old];
        _observedWindow = nil;
    }
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    NSWindow *window = self.window;
    if (window && window != _observedWindow) {
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(windowStateChanged:) name:NSWindowDidChangeOcclusionStateNotification object:window];
        [nc addObserver:self selector:@selector(windowStateChanged:) name:NSWindowWillBeginSheetNotification object:window];
        [nc addObserver:self selector:@selector(windowSheetEnded:) name:NSWindowDidEndSheetNotification object:window];
        _observedWindow = window;
    }
    [self applyAppearance];
    [self evaluateSlideshow];
    [self.delegate heroViewVisibilityChanged];
}

- (void)viewDidHide {
    [super viewDidHide];
    [self evaluateSlideshow];
    [self.delegate heroViewVisibilityChanged];
}

- (void)viewDidUnhide {
    [super viewDidUnhide];
    [self evaluateSlideshow];
    [self.delegate heroViewVisibilityChanged];
}

- (void)windowStateChanged:(NSNotification *)note {
    [self evaluateSlideshow];
}

// The sheet is still attached when this arrives; look again a turn later.
- (void)windowSheetEnded:(NSNotification *)note {
    __weak AlbumArtHeroView *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf evaluateSlideshow];
    });
}

#pragma mark Slideshow

- (void)setSlideshowEnabled:(BOOL)slideshowEnabled {
    _slideshowEnabled = slideshowEnabled;
    [self evaluateSlideshow];
}

- (void)setSlideshowInterval:(NSTimeInterval)slideshowInterval {
    if (_slideshowInterval == slideshowInterval) return;
    _slideshowInterval = slideshowInterval;
    [self restartSlideshow];
}

- (void)setFooterIdle:(BOOL)footerIdle {
    _footerIdle = footerIdle;
    [self evaluateSlideshow];
}

- (void)setExternalMenuOpen:(BOOL)externalMenuOpen {
    _externalMenuOpen = externalMenuOpen;
    [self evaluateSlideshow];
}

- (BOOL)slideshowGateOpen {
    NSWindow *window = self.window;
    SlideshowInputs in;
    in.enabled = self.slideshowEnabled;
    in.imageCount = _art ? _pageNames.count : 0;
    in.inWindow = window != nil;
    in.hidden = self.hiddenOrHasHiddenAncestor;
    in.windowVisible = window && (window.occlusionState & NSWindowOcclusionStateVisible);
    in.pointerOverCover = _pointerOverCover;
    in.footerIdle = self.footerIdle;
    in.menuOpen = _menuOpen || self.externalMenuOpen;
    in.sheetAttached = window.attachedSheet != nil;
    return slideshowShouldRun(in);
}

- (void)evaluateSlideshow {
    const BOOL run = [self slideshowGateOpen];
    if (run && !_timer) {
        [self startTimer];
    } else if (!run && _timer) {
        [_timer invalidate];
        _timer = nil;
    }
}

- (void)startTimer {
    const NSTimeInterval interval = std::max<NSTimeInterval>(1.0, self.slideshowInterval);
    __weak AlbumArtHeroView *weakSelf = self;
    _timer = [NSTimer timerWithTimeInterval:interval
                                    repeats:YES
                                      block:^(NSTimer *timer) {
                                          AlbumArtHeroView *strongSelf = weakSelf;
                                          if (!strongSelf) {
                                              [timer invalidate];
                                              return;
                                          }
                                          if (![strongSelf slideshowGateOpen]) {
                                              [strongSelf evaluateSlideshow];
                                              return;
                                          }
                                          [strongSelf.delegate heroViewSlideshowTick];
                                      }];
    _timer.tolerance = interval * 0.1;
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)restartSlideshow {
    [_timer invalidate];
    _timer = nil;
    [self evaluateSlideshow];
}

- (void)stopSlideshow {
    [_timer invalidate];
    _timer = nil;
    _slideshowEnabled = NO;
}

@end
