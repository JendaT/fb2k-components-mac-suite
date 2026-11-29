//
//  SVNowPlayingViewController.mm
//  foo_jl_shellvanced_mac
//

#import "SVNowPlayingViewController.h"
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#include <atomic>
#include <cmath>
#include <vector>
#include "../fb2k_sdk.h"
#include "../Core/NowPlayingCore.h"
#include "../Integration/ShellPlaylists.h"

using nowplaying::RGB;

static const CGFloat kPad = 24.0;                 // header padding (matches the album / playlist pages)
static const CGFloat kTitleHeight = 30.0;
static const CGFloat kExpandReserve = 56.0;       // kept free at the header's top right (full screen button)
static const CGFloat kExpandButtonSide = 28.0;
static const CGFloat kCoverMarginX = 48.0;
static const CGFloat kCoverMarginBottom = 48.0;
static const CGFloat kCoverGapBelowHeader = 12.0;
static const CGFloat kMaxCoverSide = 1200.0;      // big screens / full screen: the cover stops growing here
static const CGFloat kMinCoverSide = 72.0;        // smaller than this: cover hidden, title only
static const CGFloat kCoverRadius = 10.0;
static const CFTimeInterval kFade = 0.32;
static const int kSampleSide = 16;                // cover downsample for the tint colour
static const RGB kDefaultTint = {0.14, 0.14, 0.15};   // no art / nothing played: neutral charcoal
static const char *kTitleScript = "$if2(%album%,%title%)";

static CGColorRef SVCreateColor(RGB c) {
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    const CGFloat comps[4] = {(CGFloat)c.r, (CGFloat)c.g, (CGFloat)c.b, 1.0};
    CGColorRef color = CGColorCreate(space, comps);
    CGColorSpaceRelease(space);
    return color;
}

static NSArray *SVGradientColors(RGB tint) {
    CGColorRef top = SVCreateColor(tint);
    CGColorRef bottom = SVCreateColor(nowplaying::gradientBottom(tint));
    NSArray *colors = @[(__bridge_transfer id)top, (__bridge_transfer id)bottom];
    return colors;
}

// Representative cover colour from a small sRGB downsample.
static RGB SVCoverColour(CGImageRef image) {
    std::vector<unsigned char> px((size_t)kSampleSide * kSampleSide * 4, 0);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(px.data(), kSampleSide, kSampleSide, 8, kSampleSide * 4, space,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!ctx) return kDefaultTint;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
    CGContextDrawImage(ctx, CGRectMake(0, 0, kSampleSide, kSampleSide), image);
    CGContextRelease(ctx);
    return nowplaying::coverColour(px.data(), (size_t)kSampleSide * kSampleSide);
}

static CGImageRef SVCreateDecodedCover(NSData *data, CGFloat maxPixels) CF_RETURNS_RETAINED;
static CGImageRef SVCreateDecodedCover(NSData *data, CGFloat maxPixels) {
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, nullptr);
    if (!src) return nullptr;
    NSDictionary *opts = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (id)kCGImageSourceShouldCacheImmediately: @YES,   // decode here, not on the main thread at first draw
        (id)kCGImageSourceThumbnailMaxPixelSize: @(maxPixels),
    };
    CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
    CFRelease(src);
    return cg;
}

#pragma mark - Views

// Root view backed by the tint gradient; lays the page out on every resize.
@interface SVNowPlayingRootView : NSView
@property (nonatomic, copy, nullable) void (^onLayout)(void);
@end

@implementation SVNowPlayingRootView
- (CALayer *)makeBackingLayer {
    CAGradientLayer *g = [CAGradientLayer layer];
    g.startPoint = CGPointMake(0.5, 1.0);   // unflipped, y is up: tint at the top, darker at the bottom
    g.endPoint = CGPointMake(0.5, 0.0);
    g.locations = @[@0.0, @1.0];
    return g;
}
- (BOOL)wantsUpdateLayer { return YES; }
- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    self.needsLayout = YES;
}
- (void)layout {
    [super layout];
    if (self.onLayout) self.onLayout();
}
@end

// Rounded cover with a soft shadow. The shadow sits on this view's layer, the
// clipped art on a sublayer (a clipping layer cannot cast its own shadow).
@interface SVNowPlayingCoverView : NSView
@property (nonatomic, readonly) CALayer *artLayer;
@property (nonatomic, readonly) NSImageView *noteIcon;   // shown on the empty tile (track without art)
@end

@implementation SVNowPlayingCoverView
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.wantsLayer = YES;
        CALayer *layer = self.layer;
        layer.masksToBounds = NO;
        layer.shadowColor = NSColor.blackColor.CGColor;
        layer.shadowOpacity = 0.5f;
        layer.shadowRadius = 28.0;
        layer.shadowOffset = CGSizeMake(0, -10);

        _artLayer = [CALayer layer];
        _artLayer.cornerRadius = kCoverRadius;
        _artLayer.cornerCurve = kCACornerCurveContinuous;
        _artLayer.masksToBounds = YES;
        _artLayer.contentsGravity = kCAGravityResizeAspectFill;
        _artLayer.backgroundColor = [NSColor colorWithWhite:1.0 alpha:0.07].CGColor;
        [layer addSublayer:_artLayer];

        NSImage *note = [NSImage imageWithSystemSymbolName:@"music.note" accessibilityDescription:@"No artwork"];
        _noteIcon = [NSImageView imageViewWithImage:note];
        _noteIcon.contentTintColor = [NSColor colorWithWhite:1.0 alpha:0.35];
        _noteIcon.imageScaling = NSImageScaleProportionallyUpOrDown;
        _noteIcon.hidden = YES;
        [self addSubview:_noteIcon];
    }
    return self;
}
- (void)layout {
    [super layout];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _artLayer.frame = self.layer.bounds;
    CGPathRef path = CGPathCreateWithRoundedRect(self.layer.bounds, kCoverRadius, kCoverRadius, nullptr);
    self.layer.shadowPath = path;
    CGPathRelease(path);
    [CATransaction commit];
    CGFloat icon = std::round(NSWidth(self.bounds) * 0.28);
    _noteIcon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:icon weight:NSFontWeightLight];
    _noteIcon.frame = NSMakeRect(std::round((NSWidth(self.bounds) - icon) / 2), std::round((NSHeight(self.bounds) - icon) / 2), icon, icon);
}
- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    self.needsLayout = YES;
}
@end

#pragma mark - Controller

@interface SVNowPlayingViewController ()
- (void)sv_trackChanged:(metadb_handle_ptr)track;
- (void)sv_dropObserver;
@end

namespace {

std::atomic<bool> g_nowPlayingShutDown{false};   // also read by the background art loads
NSHashTable<SVNowPlayingViewController *> *g_livePages = nil;   // weak; for on_quit

class SVNowPlayingObserver : public play_callback_impl_base {
public:
    explicit SVNowPlayingObserver(SVNowPlayingViewController *owner)
        : play_callback_impl_base(flag_on_playback_new_track), m_owner(owner) {}
    // Stopping keeps the last track on screen, so only new tracks matter.
    void on_playback_new_track(metadb_handle_ptr track) override { [m_owner sv_trackChanged:track]; }
private:
    __weak SVNowPlayingViewController *m_owner;
};

class sv_now_playing_initquit : public initquit {
public:
    void on_quit() override {
        g_nowPlayingShutDown.store(true);
        for (SVNowPlayingViewController *page in g_livePages.allObjects) [page sv_dropObserver];
    }
};
FB2K_SERVICE_FACTORY(sv_now_playing_initquit);

} // namespace

@implementation SVNowPlayingViewController {
    SVNowPlayingObserver *_observer;
    metadb_handle_ptr _lastTrack;     // last track seen by the observer (kept after stop)
    titleformat_object::ptr _titleScript;

    NSTextField *_titleLabel;
    SVNowPlayingCoverView *_cover;
    NSView *_emptyNote;               // "Nothing playing yet"
    NSButton *_fullScreenButton;
    BOOL _fullScreenActive;

    BOOL _shown;
    BOOL _dirty;                      // track changed while hidden
    BOOL _hasContent;                 // something has been applied (first apply never animates)
    NSUInteger _token;
    NSData *_artData;                 // art currently shown (same bytes: no reload / no fade)
    id _artImage;                     // CGImageRef currently in the art layer
    size_t _artPixels;                // its smaller pixel dimension (caps the upscale); 0 without art
    NSString *_title;
    RGB _tint;
}

- (instancetype)initWithNibName:(NSNibName)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    if ((self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil])) {
        _tint = kDefaultTint;
        _dirty = YES;
        if (!g_livePages) g_livePages = [NSHashTable weakObjectsHashTable];
        [g_livePages addObject:self];
        if (!g_nowPlayingShutDown.load()) {
            try {
                _observer = new SVNowPlayingObserver(self);
                metadb_handle_ptr now;
                if (playback_control::get()->get_now_playing(now)) _lastTrack = now;
                titleformat_compiler::get()->compile_safe_ex(_titleScript, kTitleScript);
            } catch (...) {
                console::info("[ShellVanced] failed to set up the Now Playing page");
            }
        }
    }
    return self;
}

- (void)dealloc {
    [self sv_dropObserver];
}

- (void)sv_dropObserver {
    delete _observer;
    _observer = nullptr;
}

#pragma mark View

- (void)loadView {
    SVNowPlayingRootView *root = [[SVNowPlayingRootView alloc] initWithFrame:NSMakeRect(0, 0, 760, 560)];
    root.wantsLayer = YES;
    root.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];   // always dark: white type on the tint
    ((CAGradientLayer *)root.layer).colors = SVGradientColors(_tint);
    __weak SVNowPlayingViewController *weakSelf = self;
    root.onLayout = ^{ [weakSelf layoutPage]; };

    _titleLabel = [NSTextField labelWithString:@""];
    _titleLabel.font = [NSFont systemFontOfSize:22 weight:NSFontWeightSemibold];
    _titleLabel.textColor = NSColor.whiteColor;
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _titleLabel.maximumNumberOfLines = 1;
    _titleLabel.wantsLayer = YES;

    _cover = [[SVNowPlayingCoverView alloc] initWithFrame:NSZeroRect];

    _fullScreenButton = [NSButton buttonWithImage:[NSImage new] target:self action:@selector(fullScreenClicked:)];
    _fullScreenButton.bordered = NO;
    _fullScreenButton.imageScaling = NSImageScaleNone;
    _fullScreenButton.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:15 weight:NSFontWeightMedium];
    _fullScreenButton.contentTintColor = [NSColor colorWithWhite:1.0 alpha:0.85];
    [self applyFullScreenButtonState];

    _emptyNote = [self buildEmptyNote];

    [root addSubview:_cover];
    [root addSubview:_titleLabel];
    [root addSubview:_emptyNote];
    [root addSubview:_fullScreenButton];
    self.view = root;
    [self layoutPage];   // empty until the first show decides between a track and the note
}

- (void)fullScreenClicked:(id)sender {
    if (_onToggleFullScreen) _onToggleFullScreen();
}

- (void)setFullScreenActive:(BOOL)active {
    _fullScreenActive = active;
    if (_fullScreenButton) [self applyFullScreenButtonState];
}

- (void)applyFullScreenButtonState {
    NSString *label = _fullScreenActive ? @"Exit Full Screen" : @"Full Screen";
    NSString *symbol = _fullScreenActive ? @"arrow.down.right.and.arrow.up.left" : @"arrow.up.left.and.arrow.down.right";
    _fullScreenButton.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:label];
    _fullScreenButton.toolTip = label;
    _fullScreenButton.accessibilityLabel = label;
}

- (NSView *)buildEmptyNote {
    NSImageView *icon = [NSImageView imageViewWithImage:
        [NSImage imageWithSystemSymbolName:@"music.note" accessibilityDescription:nil]];
    icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:34 weight:NSFontWeightLight];
    icon.contentTintColor = [NSColor colorWithWhite:1.0 alpha:0.45];
    NSTextField *label = [NSTextField labelWithString:@"Nothing playing yet"];
    label.font = [NSFont systemFontOfSize:15 weight:NSFontWeightMedium];
    label.textColor = [NSColor colorWithWhite:1.0 alpha:0.7];
    label.alignment = NSTextAlignmentCenter;
    NSStackView *stack = [NSStackView stackViewWithViews:@[icon, label]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.spacing = 10;
    stack.hidden = YES;
    return stack;
}

// Measured from the top (the root view is unflipped, so the gradient and art render upright).
- (void)layoutPage {
    NSRect b = self.view.bounds;
    const CGFloat w = NSWidth(b), h = NSHeight(b);
    auto fromTop = [h](CGFloat x, CGFloat top, CGFloat width, CGFloat height) {
        return NSMakeRect(x, h - top - height, width, height);
    };

    CGFloat titleW = MAX(0, w - kPad - MAX(kPad, kExpandReserve));
    _titleLabel.frame = fromTop(kPad, kPad, titleW, kTitleHeight);
    _fullScreenButton.frame = fromTop(w - kPad - kExpandButtonSide, kPad + (kTitleHeight - kExpandButtonSide) / 2,
                                      kExpandButtonSide, kExpandButtonSide);

    // Cover: square, centred in the area under the header, margins on all sides.
    const CGFloat areaTop = kPad + kTitleHeight + kCoverGapBelowHeader;
    const CGFloat areaH = h - areaTop - kCoverMarginBottom;
    CGFloat side = std::floor(MIN(MIN(w - 2 * kCoverMarginX, areaH), kMaxCoverSide));
    BOOL fits = side >= kMinCoverSide;
    // Never blow small art up past 2x its size (the no-art tile keeps the full size).
    if (_artImage && _artPixels > 0) {
        CGFloat scale = self.view.window.backingScaleFactor ?: 2.0;
        side = MIN(side, std::floor(2.0 * (CGFloat)_artPixels / scale));
    }
    _cover.hidden = !fits || !_hasContent;   // no content yet: nothing played, or the first art still loading
    if (fits) {
        _cover.frame = fromTop(std::round((w - side) / 2), std::round(areaTop + (areaH - side) / 2), side, side);
    }

    NSSize note = _emptyNote.fittingSize;
    _emptyNote.frame = NSMakeRect(std::round((w - note.width) / 2), std::round((h - note.height) / 2),
                                  note.width, note.height);
}

#pragma mark Showing

- (void)setShown:(BOOL)shown {
    _shown = shown;
    if (!shown) return;
    [self view];
    if (_dirty) {
        _dirty = NO;
        [self reloadAnimated:_hasContent];   // a track changed while hidden: cross-fade from the old one
    }
}

- (void)sv_trackChanged:(metadb_handle_ptr)track {
    _lastTrack = track;
    if (_shown && self.isViewLoaded) [self reloadAnimated:YES];
    else _dirty = YES;
}

- (metadb_handle_ptr)currentTrack {
    try {
        metadb_handle_ptr now;
        if (playback_control::get()->get_now_playing(now)) return now;
    } catch (...) {}
    return _lastTrack;
}

- (NSString *)titleForTrack:(const metadb_handle_ptr &)track {
    if (_titleScript.is_empty()) return @"";
    pfc::string8 out;
    try { track->format_title(nullptr, out, _titleScript, nullptr); } catch (...) { return @""; }
    return SVToNS(std::string(out.c_str()));
}

- (void)reloadAnimated:(BOOL)animated {
    metadb_handle_ptr track = [self currentTrack];
    const NSUInteger token = ++_token;
    if (track.is_empty()) {
        [self applyNothingPlaying];
        return;
    }
    NSString *title = [self titleForTrack:track];
    // Title right away (no "Nothing playing yet" flash, no stale album name while the art loads).
    _emptyNote.hidden = YES;
    if (![title isEqualToString:_title]) {
        if (animated && _hasContent) [_titleLabel.layer addAnimation:[self fadeTransition] forKey:@"fade"];
        _titleLabel.stringValue = title;
        _titleLabel.toolTip = title.length ? title : nil;
        _title = [title copy];
    }
    CGFloat scale = self.view.window.backingScaleFactor ?: NSScreen.mainScreen.backingScaleFactor ?: 2.0;
    const CGFloat maxPixels = kMaxCoverSide * MAX(scale, 1.0);   // ~2x the largest display size on retina
    __weak SVNowPlayingViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (g_nowPlayingShutDown.load()) return;   // after on_quit: never touch foobar
        NSData *data = nil;
        id image = nil;
        RGB tint = kDefaultTint;
        try {
            abort_callback_dummy abort;
            auto manager = album_art_manager_v2::get();
            metadb_handle_list items;
            items.add_item(track);
            pfc::list_t<GUID> ids;
            ids.add_item(album_art_ids::cover_front);
            auto extractor = manager->open(items, ids, abort);
            album_art_data_ptr art;
            if (extractor->query(album_art_ids::cover_front, art, abort) && art.is_valid() && art->size() > 0) {
                data = [NSData dataWithBytes:art->data() length:art->size()];
            }
        } catch (...) {}   // no art (or no extractor) -> empty tile
        if (data) {
            CGImageRef cg = SVCreateDecodedCover(data, maxPixels);
            if (cg) {
                tint = nowplaying::backgroundTint(SVCoverColour(cg));
                image = (__bridge_transfer id)cg;
            } else {
                data = nil;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            SVNowPlayingViewController *s = weakSelf;
            if (!s || token != s->_token || g_nowPlayingShutDown.load()) return;
            [s applyTitle:title artData:data image:image tint:tint animated:animated];
        });
    });
}

#pragma mark Applying

- (void)applyNothingPlaying {
    [self view];
    _artData = nil;
    _artImage = nil;
    _artPixels = 0;
    _title = nil;
    _hasContent = NO;
    _titleLabel.stringValue = @"";
    _titleLabel.toolTip = nil;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _cover.artLayer.contents = nil;
    [self setTint:kDefaultTint animated:NO];
    [CATransaction commit];
    _cover.noteIcon.hidden = YES;
    _emptyNote.hidden = NO;
    [self layoutPage];
}

- (void)applyTitle:(NSString *)title artData:(NSData *)data image:(id)image tint:(RGB)tint animated:(BOOL)animated {
    const BOOL sameArt = _hasContent && (data == _artData || [data isEqualToData:_artData]);
    const BOOL sameTitle = _hasContent && [title isEqualToString:_title];
    if (sameArt && sameTitle) return;   // next track of the same album: nothing to redraw
    animated = animated && _hasContent && !self.view.hiddenOrHasHiddenAncestor;

    _emptyNote.hidden = YES;
    if (!sameTitle) {
        if (animated) [_titleLabel.layer addAnimation:[self fadeTransition] forKey:@"fade"];
        _titleLabel.stringValue = title;
        _titleLabel.toolTip = title.length ? title : nil;
        _title = [title copy];
    }
    if (!sameArt) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (animated) [_cover.artLayer addAnimation:[self fadeTransition] forKey:@"fade"];
        _cover.artLayer.contents = image;
        [self setTint:(image ? tint : kDefaultTint) animated:animated];
        [CATransaction commit];
        _cover.noteIcon.hidden = image != nil;
        _artData = data;
        _artImage = image;
        CGImageRef cg = (__bridge CGImageRef)image;
        _artPixels = cg ? MIN(CGImageGetWidth(cg), CGImageGetHeight(cg)) : 0;
    }
    _hasContent = YES;
    [self layoutPage];
}

- (CATransition *)fadeTransition {
    CATransition *t = [CATransition animation];
    t.type = kCATransitionFade;
    t.duration = kFade;
    t.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    return t;
}

- (void)setTint:(RGB)tint animated:(BOOL)animated {
    _tint = tint;
    CAGradientLayer *g = (CAGradientLayer *)self.view.layer;
    NSArray *colors = SVGradientColors(tint);
    if (animated) {
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"colors"];
        a.fromValue = ((CAGradientLayer *)g.presentationLayer).colors ?: g.colors;
        a.toValue = colors;
        a.duration = kFade * 1.6;   // the colour settles a beat after the cover
        a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [g addAnimation:a forKey:@"tint"];
    } else {
        [g removeAnimationForKey:@"tint"];
    }
    g.colors = colors;
}

@end
