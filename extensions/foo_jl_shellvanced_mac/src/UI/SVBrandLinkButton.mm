//
//  SVBrandLinkButton.mm
//  foo_jl_shellvanced_mac
//

#import "SVBrandLinkButton.h"
#include <string>
#include "../Core/BrandLinkCore.h"

// Brand glyphs from simple-icons (CC0), 24 x 24 grid, y down, flattened to absolute M / L / C / Z.
static const char *const kSoundCloudPath =
    "M23.999 14.165C23.947 15.961 22.387 17.334 20.599 17.334L12.419 17.334C12.044 17.331 11.742 17.026 11.744 16.651L11.744 7.862C11.728 7.55 11.909 7.261 12.196 7.138C12.196 7.138 12.946 6.625 14.529 6.625C15.501 6.622 16.456 6.883 17.292 7.38C18.607 8.148 19.539 9.432 19.862 10.92C20.144 10.84 20.436 10.799 20.73 10.8C21.614 10.8 22.46 11.158 23.077 11.792C23.694 12.426 24.025 13.282 23.999 14.165Z"
    "M10.721 8.421C10.968 11.401 11.148 14.118 10.721 17.093C10.721 17.239 10.602 17.358 10.456 17.358C10.31 17.358 10.191 17.239 10.191 17.093C9.796 14.147 9.971 11.375 10.191 8.421C10.191 8.275 10.31 8.156 10.456 8.156C10.602 8.156 10.721 8.275 10.721 8.421Z"
    "M9.072 9.448C9.357 12.107 9.442 14.434 9.066 17.103C9.049 17.242 8.931 17.347 8.791 17.347C8.651 17.347 8.533 17.242 8.516 17.103C8.185 14.473 8.26 12.083 8.516 9.448C8.516 9.294 8.64 9.17 8.794 9.17C8.948 9.17 9.072 9.294 9.072 9.448Z"
    "M7.409 9.191C7.679 11.917 7.799 14.362 7.409 17.095C7.409 17.242 7.29 17.361 7.143 17.361C6.996 17.361 6.877 17.242 6.877 17.095C6.497 14.405 6.62 11.885 6.877 9.191C6.877 9.044 6.996 8.925 7.143 8.925C7.29 8.925 7.409 9.044 7.409 9.191Z"
    "M5.762 9.961C6.087 12.332 6.084 14.737 5.754 17.108C5.742 17.249 5.624 17.357 5.483 17.357C5.342 17.357 5.224 17.249 5.212 17.108C4.906 14.735 4.906 12.334 5.212 9.961C5.212 9.809 5.335 9.686 5.487 9.686C5.639 9.686 5.762 9.809 5.762 9.961Z"
    "M4.092 11.73C4.513 13.595 4.32 15.23 4.063 17.118C4.063 17.26 3.948 17.375 3.806 17.375C3.664 17.375 3.549 17.26 3.549 17.118C3.339 15.26 3.151 13.569 3.549 11.729C3.558 11.585 3.677 11.473 3.82 11.473C3.964 11.473 4.083 11.585 4.092 11.729Z"
    "M2.437 11.457C2.825 13.354 2.697 14.965 2.427 16.869C2.401 17.149 1.913 17.152 1.887 16.869C1.643 14.991 1.54 13.329 1.877 11.457C1.897 11.318 2.017 11.215 2.157 11.215C2.297 11.215 2.417 11.318 2.437 11.457Z"
    "M0.769 12.368C1.169 13.636 1.026 14.66 0.743 15.94C0.743 16.082 0.628 16.197 0.486 16.197C0.344 16.197 0.229 16.082 0.229 15.94C-0.012 14.678 -0.125 13.628 0.206 12.368C0.221 12.224 0.342 12.114 0.487 12.114C0.633 12.114 0.754 12.224 0.769 12.368Z";
static const char *const kBandcampPath = "M0 18.75L7.437 5.25L24 5.25L16.562 18.75L0 18.75Z";

static const CGFloat kButtonSize = 30.0;
static const CGFloat kGlyphWidth = 23.0;

// Parses the flattened path into `path` (SVG units).
static NSBezierPath *PathFromSVG(const char *s) {
    NSBezierPath *path = [NSBezierPath bezierPath];
    char *p = const_cast<char *>(s);
    auto num = [&]() { return strtod(p, &p); };
    while (*p) {
        const char c = *p++;
        if (c == 'M') { double x = num(), y = num(); [path moveToPoint:NSMakePoint(x, y)]; }
        else if (c == 'L') { double x = num(), y = num(); [path lineToPoint:NSMakePoint(x, y)]; }
        else if (c == 'C') {
            double x1 = num(), y1 = num(), x2 = num(), y2 = num(), x = num(), y = num();
            [path curveToPoint:NSMakePoint(x, y) controlPoint1:NSMakePoint(x1, y1) controlPoint2:NSMakePoint(x2, y2)];
        }
        else if (c == 'Z') [path closePath];
    }
    path.windingRule = NSWindingRuleNonZero;
    return path;
}

@implementation SVBrandLinkButton {
    SVBrandLinkKind _kind;
    NSBezierPath *_glyph;      // moved and scaled to the glyph box, button coordinates (flipped)
    NSTrackingArea *_tracking;
    BOOL _hover;
}

- (void)syncHidden {
    const BOOL has = _urlString.length > 0;
    self.hidden = !has || _suppressed;
    if (self.hidden) { _hover = NO; [self setNeedsDisplay:YES]; }
}

- (void)setSuppressed:(BOOL)suppressed {
    if (_suppressed == suppressed) return;
    _suppressed = suppressed;
    [self syncHidden];
}

- (instancetype)initWithKind:(SVBrandLinkKind)kind {
    if ((self = [super initWithFrame:NSMakeRect(0, 0, kButtonSize, kButtonSize)])) {
        _kind = kind;
        self.title = @"";
        self.bordered = NO;
        self.buttonType = NSButtonTypeMomentaryChange;
        self.focusRingType = NSFocusRingTypeDefault;
        self.translatesAutoresizingMaskIntoConstraints = NO;
        NSString *service = kind == SVBrandLinkKindSoundCloud ? @"SoundCloud" : @"Bandcamp";
        NSString *tip = [@"Open on " stringByAppendingString:service];
        self.toolTip = tip;
        self.accessibilityLabel = tip;
        self.accessibilityRole = NSAccessibilityButtonRole;
        self.target = self;
        self.action = @selector(openLink:);
        [self setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

        NSBezierPath *raw = PathFromSVG(kind == SVBrandLinkKindSoundCloud ? kSoundCloudPath : kBandcampPath);
        const NSRect b = raw.bounds;
        const CGFloat scale = kGlyphWidth / b.size.width;
        NSAffineTransform *t = [NSAffineTransform transform];
        // Centre the glyph box in the button: translate to the origin first, then scale, then centre.
        [t translateXBy:(kButtonSize - b.size.width * scale) / 2 yBy:(kButtonSize - b.size.height * scale) / 2];
        [t scaleBy:scale];
        [t translateXBy:-b.origin.x yBy:-b.origin.y];
        _glyph = [t transformBezierPath:raw];
        self.hidden = YES;
    }
    return self;
}

- (instancetype)initWithFrame:(NSRect)frameRect { return [self initWithKind:SVBrandLinkKindSoundCloud]; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [self initWithKind:SVBrandLinkKindSoundCloud]; }

- (BOOL)isFlipped { return YES; }
- (NSSize)intrinsicContentSize { return NSMakeSize(kButtonSize, kButtonSize); }
- (BOOL)acceptsFirstResponder { return !self.hidden; }

- (void)setUrlString:(NSString *)urlString {
    NSString *clean = [urlString isKindOfClass:[NSString class]] ? urlString : nil;
    const BOOL ok = clean.length && brandlink::isOpenableHttps(std::string(clean.UTF8String ?: ""));
    _urlString = ok ? [clean copy] : nil;
    [self syncHidden];
}

- (void)setOnDarkBackdrop:(BOOL)onDarkBackdrop {
    if (_onDarkBackdrop == onDarkBackdrop) return;
    _onDarkBackdrop = onDarkBackdrop;
    [self setNeedsDisplay:YES];
}

- (void)openLink:(id)sender {
    if (!_urlString.length) return;
    NSURL *url = [NSURL URLWithString:_urlString];
    if (url && [url.scheme isEqualToString:@"https"]) [[NSWorkspace sharedWorkspace] openURL:url];
}

#pragma mark - Hover

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:self.bounds
                                             options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
                                               owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}

- (void)mouseEntered:(NSEvent *)event { _hover = YES; [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent *)event { _hover = NO; [self setNeedsDisplay:YES]; }
- (void)viewDidChangeEffectiveAppearance { [self setNeedsDisplay:YES]; }

#pragma mark - Drawing

- (void)drawRect:(NSRect)dirtyRect {
    const BOOL pressed = self.isHighlighted;
    NSColor *base = _onDarkBackdrop ? NSColor.whiteColor : NSColor.labelColor;
    NSColor *brand = _kind == SVBrandLinkKindSoundCloud
        ? [NSColor colorWithSRGBRed:1.0 green:0x55 / 255.0 blue:0 alpha:1]                       // #FF5500
        : [NSColor colorWithSRGBRed:0x1D / 255.0 green:0xA0 / 255.0 blue:0xC3 / 255.0 alpha:1];  // #1DA0C3
    if (_hover || pressed) {
        NSRect pill = NSInsetRect(self.bounds, 1, 1);
        [[base colorWithAlphaComponent:pressed ? 0.22 : 0.12] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:pill xRadius:8 yRadius:8] fill];
    }
    [brand setFill];
    [_glyph fill];
}

- (void)mouseDown:(NSEvent *)event {
    // Plain button tracking so the pill shows pressed while the mouse is down.
    [super mouseDown:event];
    [self setNeedsDisplay:YES];
}

@end

#pragma mark - Row

@implementation SVBrandLinkRow {
    NSButton *_play, *_shuffle;
    SVBrandLinkButton *_soundCloud, *_bandcamp;
    NSStackView *_icons;
}

- (instancetype)initWithPlay:(NSButton *)play shuffle:(NSButton *)shuffle wantsSoundCloud:(BOOL)soundCloud {
    if ((self = [super initWithFrame:NSZeroRect])) {
        _play = play;
        _shuffle = shuffle;
        _bandcamp = [[SVBrandLinkButton alloc] initWithKind:SVBrandLinkKindBandcamp];
        NSMutableArray *icons = [NSMutableArray array];
        if (soundCloud) {
            _soundCloud = [[SVBrandLinkButton alloc] initWithKind:SVBrandLinkKindSoundCloud];
            [icons addObject:_soundCloud];
        }
        [icons addObject:_bandcamp];
        _icons = [NSStackView stackViewWithViews:icons];
        _icons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        _icons.spacing = 2;
        _icons.detachesHiddenViews = YES;
        _icons.hidden = YES;

        self.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        self.alignment = NSLayoutAttributeCenterY;
        self.spacing = 10;
        self.detachesHiddenViews = YES;
        self.translatesAutoresizingMaskIntoConstraints = NO;
        _trailingPad = 24;
        [self.heightAnchor constraintGreaterThanOrEqualToConstant:kButtonSize].active = YES;   // no jump when icons appear
        [self addArrangedSubview:play];
        [self addArrangedSubview:shuffle];
        [self addArrangedSubview:_icons];
        [self setCustomSpacing:6 afterView:shuffle];
    }
    return self;
}

- (instancetype)initWithFrame:(NSRect)frameRect { return [self initWithPlay:[NSButton new] shuffle:[NSButton new] wantsSoundCloud:NO]; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [self initWithFrame:NSZeroRect]; }

- (NSString *)soundCloudURL { return _soundCloud.urlString; }
- (NSString *)bandcampURL { return _bandcamp.urlString; }
- (void)setSoundCloudURL:(NSString *)url { _soundCloud.urlString = url; [self refreshIcons]; }
- (void)setBandcampURL:(NSString *)url { _bandcamp.urlString = url; [self refreshIcons]; }

- (void)setOnDarkBackdrop:(BOOL)dark {
    _onDarkBackdrop = dark;
    _soundCloud.onDarkBackdrop = dark;
    _bandcamp.onDarkBackdrop = dark;
}

- (CGFloat)iconsWidth {
    int n = (_soundCloud.urlString.length ? 1 : 0) + (_bandcamp.urlString.length ? 1 : 0);
    return n ? n * kButtonSize + (n - 1) * _icons.spacing : 0;
}

// Icons with a link show unless the page is too narrow for Play, Shuffle and all of them.
- (void)refreshIcons {
    const CGFloat icons = [self iconsWidth];
    BOOL fits = YES;
    NSView *host = self.superview;
    if (host && icons > 0 && _shuffle.frame.size.width > 0) {
        const CGFloat base = NSMaxX(_shuffle.frame) - NSMinX(_play.frame);
        const CGFloat room = host.bounds.size.width - NSMinX(self.frame) - _trailingPad;
        fits = base + 6 + icons <= room;
    }
    const BOOL showIcons = fits && icons > 0;
    _soundCloud.suppressed = !fits;
    _bandcamp.suppressed = !fits;
    if (_icons.hidden == showIcons) {   // changed: lay out again with the new set of icons
        _icons.hidden = !showIcons;
        [self setNeedsLayout:YES];
    }
}

- (void)layout {
    [super layout];
    [self refreshIcons];   // buttons have real frames now
}

- (void)viewDidMoveToSuperview {
    [super viewDidMoveToSuperview];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc removeObserver:self name:NSViewFrameDidChangeNotification object:nil];
    if (self.superview) {
        self.superview.postsFrameChangedNotifications = YES;
        [nc addObserver:self selector:@selector(hostResized:) name:NSViewFrameDidChangeNotification object:self.superview];
    }
}

- (void)hostResized:(NSNotification *)note { [self refreshIcons]; }
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

@end
