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

#include "Bridge.h"
#include "Services.h"
#include "album_art/HeroGestures.h"
#include "album_art/HeroLook.h"
#include "album_art/HeroViewModel.h"

#include <algorithm>

using namespace jl::album_art;

static BOOL ReduceMotion(void) {
    return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
}

static BOOL IncreaseContrast(void) {
    return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast;
}

static NSRect RectOf(const HeroRect &r) {
    return NSMakeRect(r.x, r.y, r.w, r.h);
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
    jl::palette::Palette _palette;
}

- (instancetype)initWithPalette:(const jl::palette::Palette &)palette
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

- (const jl::palette::Palette &)palette {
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

// A round button with a chevron.
@interface AlbumArtHeroArrowButton : NSButton
@property (nonatomic) NSInteger direction;
@property (nonatomic) BOOL hovered;
@end

@implementation AlbumArtHeroArrowButton {
    NSTrackingArea *_tracking;
}

- (instancetype)initWithDirection:(NSInteger)direction {
    self = [super initWithFrame:NSMakeRect(0, 0, kHeroArrowSize, kHeroArrowSize)];
    if (self) {
        _direction = direction;
        self.bordered = NO;
        self.title = @"";
        self.buttonType = NSButtonTypeMomentaryChange;
        self.refusesFirstResponder = YES;
        self.accessibilityLabel = jl::ns(direction < 0 ? kHeroPreviousName : kHeroNextName);
    }
    return self;
}

+ (NSImage *)chevronForDirection:(NSInteger)direction {
    static NSImage *left = nil, *right = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:kHeroChevronSize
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
    [[[NSColor blackColor] colorWithAlphaComponent:active ? kHeroArrowLitOpacity : kHeroArrowOpacity] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:b] fill];
    NSImage *chevron = [AlbumArtHeroArrowButton chevronForDirection:self.direction];
    if (chevron) {
        const NSSize s = chevron.size;
        const NSRect r = NSMakeRect(NSMidX(b) - s.width / 2, NSMidY(b) - s.height / 2, s.width, s.height);
        [chevron drawInRect:NSIntegralRect(r)];
    }
}

@end

// One dot: a small circle in a larger target. The shown image's dot is nearly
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
    [[self.dotColor colorWithAlphaComponent:self.current ? kHeroDotShownOpacity : kHeroDotOpacity] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:dot] fill];
}

@end

#pragma mark - Hero view

@interface AlbumArtHeroView ()
- (HeroViewModel::Surroundings)surroundings;
@end

namespace {
struct HeroClient final : HeroViewModel::Client {
    __weak AlbumArtHeroView *view = nil;
    HeroViewModel::Surroundings surroundings() const override {
        AlbumArtHeroView *v = view;
        return v ? [v surroundings] : HeroViewModel::Surroundings{};
    }
    void slideshowTick() override {
        AlbumArtHeroView *v = view;  // it may go away inside
        [v.delegate heroViewSlideshowTick];
    }
};
}  // namespace

@implementation AlbumArtHeroView {
    HeroClient _client;
    std::unique_ptr<HeroViewModel> _model;
    std::shared_ptr<jl::TextMeasurer> _measurer;
    HeroScrolling _scrolling;

    AlbumArtHeroBackgroundView *_background;
    CALayer *_baseLayer;
    CALayer *_backdropLayer;
    CALayer *_shadowLayer;
    CALayer *_coverLayer;
    CALayer *_placeholderLayer;
    CALayer *_symbolLayer;
    NSTextField *_noticeLabel;  // under the symbol

    NSTextField *_titleLabel;
    NSTextField *_artistLabel;
    NSTextField *_albumLabel;

    NSView *_dotsView;
    NSMutableArray<AlbumArtHeroDotButton *> *_dots;
    AlbumArtHeroArrowButton *_previousButton;
    AlbumArtHeroArrowButton *_nextButton;
    BOOL _arrowsShown;

    AlbumArtHeroArt *_art;
    AlbumArtHeroImage *_cover;

    NSTrackingArea *_coverTracking;
    BOOL _reviewPointerOver;
    __weak NSWindow *_observedWindow;

    int _symbolAppearance;  // -1 none yet, 0 light, 1 dark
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
    _client.view = self;
    _model = std::make_unique<HeroViewModel>(jl::makeExecutor(), _client);
    _measurer = jl::makeTextMeasurer();
    _dots = [NSMutableArray array];
    _symbolAppearance = -1;

    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = jl::ns(kHeroViewName);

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
    _noticeLabel = [self makeLabel];
    _noticeLabel.stringValue = jl::ns(kDriveNotAvailable);
    _noticeLabel.font = [NSFont systemFontOfSize:kHeroNoticeSize];
    _noticeLabel.textColor = NSColor.secondaryLabelColor;
    _noticeLabel.alignment = NSTextAlignmentCenter;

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
    const HeroColours colours = heroColours(_model->hasArt() ? &_art.palette : nullptr, _model->hasTrack(), self.inShellSlot, dark, contrast);
    _baseLayer.backgroundColor =
        colours.base ? jl::colour(*colours.base, self.effectiveAppearance).CGColor : CGColorGetConstantColor(kCGColorClear);
    _backdropLayer.contents = _model->hasArt() ? (__bridge id)(dark ? _art.backdropDark : _art.backdropLight) : nil;
    _backdropLayer.hidden = !_model->hasArt();
    _titleLabel.textColor = jl::colour(colours.title, nil);
    _artistLabel.textColor = jl::colour(colours.secondary, nil);
    _albumLabel.textColor = jl::colour(colours.secondary, nil);
    [self colourDots:colours];
    _shadowLayer.shadowOpacity = (float)colours.shadow;
    _coverLayer.borderColor = [NSColor colorWithWhite:dark ? 1 : 0 alpha:colours.hairline].CGColor;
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

- (void)colourDots:(const HeroColours &)colours {
    if (!colours.dots) return;
    for (AlbumArtHeroDotButton *dot in _dots) {
        dot.dotColor = jl::colour(*colours.dots, nil);
        [dot setNeedsDisplay:YES];
    }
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

- (void)setTitle:(NSString *)title artist:(NSString *)artist album:(NSString *)album {
    if (_model->setText({jl::str(title), jl::str(artist), jl::str(album)})) [self showText];
}

- (void)showText {
    const HeroText &text = _model->text();
    _titleLabel.stringValue = jl::ns(text.title);
    _artistLabel.stringValue = jl::ns(text.artist);
    _albumLabel.stringValue = jl::ns(text.album);
    self.needsLayout = YES;
}

- (void)setPageNames:(NSArray<NSString *> *)names current:(NSUInteger)current {
    _model->setPages(jl::strs(names), current);
    [self showPages];
}

- (void)showPages {
    const std::vector<std::string> &names = _model->pages();
    while (_dots.count > names.size()) {
        [_dots.lastObject removeFromSuperview];
        [_dots removeLastObject];
    }
    while (_dots.count < names.size()) {
        AlbumArtHeroDotButton *dot =
            [[AlbumArtHeroDotButton alloc] initWithFrame:NSMakeRect(0, 0, kHeroDotPitch, kHeroDotRow)];
        dot.target = self;
        dot.action = @selector(dotClicked:);
        dot.tag = (NSInteger)_dots.count;
        [_dotsView addSubview:dot];
        [_dots addObject:dot];
    }
    for (NSUInteger i = 0; i < _dots.count; i++) {
        AlbumArtHeroDotButton *dot = _dots[i];
        dot.current = i == _model->currentPage();
        dot.accessibilityLabel = jl::ns(names[i]);
        dot.accessibilityValue = dot.current ? jl::ns(kHeroDotShownValue) : nil;
        [dot setNeedsDisplay:YES];
    }
    [self colourDots:heroColours(_model->hasArt() ? &_art.palette : nullptr, _model->hasTrack(), self.inShellSlot, [self isDark],
                                 IncreaseContrast())];
    self.needsLayout = YES;
}

- (BOOL)hasArt {
    return _model->hasArt();
}

- (BOOL)showsTrack {
    return _model->hasTrack();
}

- (void)showArt:(AlbumArtHeroArt *)art cover:(AlbumArtHeroImage *)cover transition:(AlbumArtHeroTransition)transition {
    _art = art;
    _cover = cover;
    _model->showArt(art != nil, cover ? std::optional<double>(cover.aspect) : std::nullopt);
    [self commitContentWithTransition:transition];
}

- (void)showCover:(AlbumArtHeroImage *)cover transition:(AlbumArtHeroTransition)transition {
    if (!cover || !_model->showCover(cover.aspect)) return;
    _cover = cover;
    [self commitContentWithTransition:transition];
}

- (void)showNoTrackWithTransition:(AlbumArtHeroTransition)transition {
    _art = nil;
    _cover = nil;
    _model->showNoTrack();
    [self showText];
    [self commitContentWithTransition:transition];
}

// Content, colours and frames in one transaction, with the fade over it.
- (void)commitContentWithTransition:(AlbumArtHeroTransition)transition {
    if (_model->pages().empty()) [self showPages];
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
}

- (void)setDriveMissing:(BOOL)driveMissing {
    _driveMissing = driveMissing;
    [self applyLayout];
}

- (void)addTransition:(AlbumArtHeroTransition)transition {
    const HeroFade wanted = heroFade(static_cast<HeroTransition>(transition), ReduceMotion());
    if (wanted.seconds <= 0) return;
    CATransition *fade = [CATransition animation];
    fade.type = kCATransitionFade;
    fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    fade.duration = wanted.seconds;
    if (wanted.everything) {
        [_background.layer addAnimation:fade forKey:@"heroFade"];
    } else {
        [_coverLayer addAnimation:fade forKey:@"heroFade"];
        [_shadowLayer addAnimation:[fade copy] forKey:@"heroFade"];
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
    const HeroLayout &L = _model->layOut(NSWidth(bounds), NSHeight(bounds), *_measurer);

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
    _symbolLayer.frame = RectOf(heroSymbolRect(L.cover));
    [CATransaction commit];
    const HeroRect notice = heroNoticeRect(L.cover);
    _noticeLabel.hidden = !_driveMissing || _cover || notice.empty();
    if (!_noticeLabel.hidden) _noticeLabel.frame = NSOffsetRect(RectOf(notice), NSMinX(cover), NSMinY(cover));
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
        label.font = jl::font(heroFont(*line.font));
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

    _dotsView.hidden = !L.showDots || !_model->hasArt();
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
    const NSRect cover = RectOf(_model->layout().cover);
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
    if (_model->setPointerOverCover(over)) [self updateArrowsAnimated:YES];
}

- (void)setPointerOverCoverForReview:(BOOL)over {
    _reviewPointerOver = over;
    _model->setPointerOverCover(over);
    [self updateArrowsAnimated:NO];
}

- (void)updateArrowsAnimated:(BOOL)animated {
    const BOOL show = _model->arrowsShown();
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
            context.duration = kHeroArrowFade;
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
// cover, or the placeholder, with the cover's rounded corners.
- (NSRect)focusRingMaskBounds {
    return RectOf(heroFocusRing(_model->layout(), NSWidth(self.bounds), NSHeight(self.bounds)).rect);
}

- (void)drawFocusRingMask {
    const HeroRing ring = heroFocusRing(_model->layout(), NSWidth(self.bounds), NSHeight(self.bounds));
    if (ring.rect.empty()) return;
    [[NSBezierPath bezierPathWithRoundedRect:RectOf(ring.rect) xRadius:ring.radius yRadius:ring.radius] fill];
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
    _model->setMenuOpen(true);
}

- (void)menuDidClose:(NSMenu *)menu {
    _model->setMenuOpen(false);
}

// NO: the event is for whoever is behind the view.
- (BOOL)take:(HeroInput)input {
    if (input.step != 0) [self.delegate heroViewStep:input.step];
    return !input.passOn;
}

- (void)keyDown:(NSEvent *)event {
    if (![self take:heroKey(jl::key(event))]) [super keyDown:event];
}

- (void)scrollWheel:(NSEvent *)event {
    HeroScroll scroll;
    scroll.dx = event.scrollingDeltaX;
    scroll.dy = event.scrollingDeltaY;
    scroll.precise = event.hasPreciseScrollingDeltas;
    scroll.momentum = event.momentumPhase != NSEventPhaseNone;
    scroll.begins = (event.phase & (NSEventPhaseBegan | NSEventPhaseMayBegin)) != 0;
    scroll.ends = (event.phase & (NSEventPhaseEnded | NSEventPhaseCancelled)) != 0;
    scroll.seconds = event.timestamp;
    if (![self take:_scrolling.scroll(scroll)]) [super scrollWheel:event];
}

- (void)swipeWithEvent:(NSEvent *)event {
    if (![self take:heroSwipe(event.deltaX)]) [super swipeWithEvent:event];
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

- (HeroViewModel::Surroundings)surroundings {
    NSWindow *window = self.window;
    HeroViewModel::Surroundings around;
    around.inWindow = window != nil;
    around.hidden = self.hiddenOrHasHiddenAncestor;
    around.windowVisible = window && (window.occlusionState & NSWindowOcclusionStateVisible);
    around.sheetAttached = window.attachedSheet != nil;
    return around;
}

- (void)evaluateSlideshow {
    _model->evaluateSlideshow();
}

- (BOOL)slideshowEnabled {
    return _model->slideshowOn();
}

- (void)setSlideshowEnabled:(BOOL)slideshowEnabled {
    _model->setSlideshowOn(slideshowEnabled);
}

- (NSTimeInterval)slideshowInterval {
    return _model->slideshowInterval();
}

- (void)setSlideshowInterval:(NSTimeInterval)slideshowInterval {
    _model->setSlideshowInterval(slideshowInterval);
}

- (BOOL)footerIdle {
    return _model->footerIdle();
}

- (void)setFooterIdle:(BOOL)footerIdle {
    _model->setFooterIdle(footerIdle);
}

- (BOOL)externalMenuOpen {
    return _model->otherMenuOpen();
}

- (void)setExternalMenuOpen:(BOOL)externalMenuOpen {
    _model->setOtherMenuOpen(externalMenuOpen);
}

- (BOOL)slideshowGateOpen {
    return _model->slideshowMayRun();
}

- (void)restartSlideshow {
    _model->restartSlideshow();
}

- (void)stopSlideshow {
    _model->stopSlideshow();
}

@end
