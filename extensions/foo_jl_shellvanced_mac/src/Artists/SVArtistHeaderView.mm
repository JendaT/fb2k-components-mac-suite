//
//  SVArtistHeaderView.mm
//  foo_jl_shellvanced_mac
//

#import "SVArtistHeaderView.h"
#import <QuartzCore/QuartzCore.h>
#import "SVArtistImageProvider.h"
#import "SVArtistLibrary.h"
#import "../UI/SVBrandLinkButton.h"
#include <string>
#include <vector>
#include "../fb2k_sdk.h"
#include "../Core/BrandLinkCore.h"
#include "../Core/WishlistCore.h"
#include "../Integration/SVRemoteAlbums.h"
#include "../../../../shared/ArtistNames.h"
#import "../../../../shared/UIStyles.h"

static const CGFloat kPhotoSize = 128.0;
static const CGFloat kPad = 24.0;

@implementation SVArtistHeaderView {
    NSImageView *_photo;
    NSTextField *_nameLabel;
    NSTextField *_countLabel;
    NSButton *_playButton;
    NSButton *_shuffleButton;
    NSLayoutConstraint *_countAboveButtons;   // count sits above Play / Shuffle ...
    NSLayoutConstraint *_countOnPhotoBottom;  // ... or on the photo's bottom line when they are hidden (no music here)
    SVBrandLinkGroup *_linkGroup;
    NSUInteger _loadToken;
    NSView *_bannerHost;          // layer-backed; holds the banner, scrim and bottom fade mask
    CALayer *_bannerLayer;
    CAGradientLayer *_scrimSide;  // darker toward the left where the text sits
    CAGradientLayer *_scrimBottom;
    CAGradientLayer *_fadeMask;   // banner dissolves into the glass at the bottom edge
    CGSize _bannerPixelSize;
    BOOL _hasBanner;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.wantsLayer = YES;

        // Same glass as the hosted AlbumViewVanced grid below, so the page reads as one surface
        // instead of the plain window color showing through above the albums.
        NSVisualEffectView *backdrop = [[NSVisualEffectView alloc] initWithFrame:self.bounds];
        backdrop.material = NSVisualEffectMaterialSidebar;
        backdrop.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        backdrop.state = NSVisualEffectStateActive;
        backdrop.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:backdrop];

        // Banner sits between the glass and the content. Hidden until a banner exists, so the
        // no-banner look is untouched.
        _bannerHost = [[NSView alloc] initWithFrame:self.bounds];
        _bannerHost.wantsLayer = YES;
        _bannerHost.hidden = YES;
        _bannerHost.layer.masksToBounds = YES;
        _bannerLayer = [CALayer layer];
        _bannerLayer.contentsGravity = kCAGravityResize;   // crop is done via contentsRect (see -layout)
        _bannerLayer.magnificationFilter = kCAFilterLinear;
        _bannerLayer.minificationFilter = kCAFilterTrilinear;
        _scrimSide = [CAGradientLayer layer];
        _scrimSide.startPoint = CGPointMake(0, 0.5);
        _scrimSide.endPoint = CGPointMake(1, 0.5);
        _scrimSide.colors = @[(id)[NSColor colorWithWhite:0 alpha:0.72].CGColor,
                              (id)[NSColor colorWithWhite:0 alpha:0.50].CGColor,
                              (id)[NSColor colorWithWhite:0 alpha:0.12].CGColor];
        _scrimSide.locations = @[@0, @0.45, @1];
        _scrimBottom = [CAGradientLayer layer];
        _scrimBottom.startPoint = CGPointMake(0.5, 0);   // layer is unflipped: y 0 = bottom
        _scrimBottom.endPoint = CGPointMake(0.5, 1);
        _scrimBottom.colors = @[(id)[NSColor colorWithWhite:0 alpha:0.55].CGColor,
                                (id)[NSColor colorWithWhite:0 alpha:0.0].CGColor];
        _fadeMask = [CAGradientLayer layer];
        _fadeMask.startPoint = CGPointMake(0.5, 0);
        _fadeMask.endPoint = CGPointMake(0.5, 1);
        _fadeMask.colors = @[(id)[NSColor colorWithWhite:1 alpha:0].CGColor,
                             (id)[NSColor colorWithWhite:1 alpha:1].CGColor,
                             (id)[NSColor colorWithWhite:1 alpha:1].CGColor];
        [_bannerHost.layer addSublayer:_bannerLayer];
        [_bannerHost.layer addSublayer:_scrimSide];
        [_bannerHost.layer addSublayer:_scrimBottom];
        _bannerHost.layer.mask = _fadeMask;
        [self addSubview:_bannerHost];

        _photo = [[NSImageView alloc] initWithFrame:NSZeroRect];
        _photo.imageScaling = NSImageScaleProportionallyUpOrDown;
        _photo.translatesAutoresizingMaskIntoConstraints = NO;

        _nameLabel = [NSTextField labelWithString:@""];
        _nameLabel.font = [NSFont systemFontOfSize:40 weight:NSFontWeightBold];
        _nameLabel.textColor = fb2k_ui::textColor();
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [_nameLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                             forOrientation:NSLayoutConstraintOrientationHorizontal];

        _countLabel = [NSTextField labelWithString:@""];
        _countLabel.font = [NSFont systemFontOfSize:13];
        _countLabel.textColor = fb2k_ui::secondaryTextColor();
        _countLabel.translatesAutoresizingMaskIntoConstraints = NO;

        _playButton = [NSButton buttonWithTitle:@"Play" target:self action:@selector(playClicked:)];
        _playButton.bezelStyle = NSBezelStyleRounded;
        _playButton.bezelColor = [NSColor controlAccentColor];
        _playButton.keyEquivalent = @"";
        _playButton.translatesAutoresizingMaskIntoConstraints = NO;

        _shuffleButton = [NSButton buttonWithTitle:@"Shuffle" target:self action:@selector(shuffleClicked:)];
        _shuffleButton.bezelStyle = NSBezelStyleRounded;
        _shuffleButton.translatesAutoresizingMaskIntoConstraints = NO;

        // The link icons follow the name on its line. The name truncates first; a group with no
        // links is hidden, so the stack leaves no gap and the name keeps the full width.
        _linkGroup = [[SVBrandLinkGroup alloc] initWithSoundCloud:YES];
        NSStackView *nameLine = [NSStackView stackViewWithViews:@[_nameLabel, _linkGroup]];
        nameLine.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        nameLine.alignment = NSLayoutAttributeCenterY;
        nameLine.spacing = 8;
        nameLine.detachesHiddenViews = YES;
        nameLine.translatesAutoresizingMaskIntoConstraints = NO;

        for (NSView *v in @[_photo, nameLine, _countLabel, _playButton, _shuffleButton]) [self addSubview:v];

        [NSLayoutConstraint activateConstraints:@[
            [_photo.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:kPad],
            [_photo.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_photo.widthAnchor constraintEqualToConstant:kPhotoSize],
            [_photo.heightAnchor constraintEqualToConstant:kPhotoSize],

            [nameLine.leadingAnchor constraintEqualToAnchor:_photo.trailingAnchor constant:kPad],
            [nameLine.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-kPad],
            [nameLine.bottomAnchor constraintEqualToAnchor:_countLabel.topAnchor constant:-4],

            [_countLabel.leadingAnchor constraintEqualToAnchor:nameLine.leadingAnchor],

            [_playButton.leadingAnchor constraintEqualToAnchor:nameLine.leadingAnchor],
            [_playButton.bottomAnchor constraintEqualToAnchor:_photo.bottomAnchor],
            [_playButton.widthAnchor constraintEqualToConstant:90],

            [_shuffleButton.leadingAnchor constraintEqualToAnchor:_playButton.trailingAnchor constant:10],
            [_shuffleButton.centerYAnchor constraintEqualToAnchor:_playButton.centerYAnchor],
            [_shuffleButton.widthAnchor constraintEqualToConstant:90],
        ]];
        _countAboveButtons = [_countLabel.bottomAnchor constraintEqualToAnchor:_playButton.topAnchor constant:-14];
        _countOnPhotoBottom = [_countLabel.bottomAnchor constraintEqualToAnchor:_photo.bottomAnchor];
        _countAboveButtons.active = YES;
    }
    return self;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, kPhotoSize + 2 * kPad);
}

// Aspect-fill crop anchored above centre (faces/crowds survive), recomputed on every resize.
- (void)layout {
    [super layout];
    const CGRect b = self.bounds;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _bannerHost.frame = b;
    for (CALayer *l in @[_bannerLayer, _scrimSide, _scrimBottom, _fadeMask]) l.frame = _bannerHost.bounds;
    // Fade only across the bottom padding strip so the buttons stay on the scrimmed banner.
    const CGFloat fade = b.size.height > 0 ? MIN(0.5, kPad / b.size.height) : 0.15;
    _fadeMask.locations = @[@0, @(fade), @1];
    _scrimBottom.frame = CGRectMake(0, 0, b.size.width, b.size.height * 0.6);
    if (_hasBanner && _bannerPixelSize.width > 0 && _bannerPixelSize.height > 0 &&
        b.size.width > 0 && b.size.height > 0) {
        const CGFloat imgAspect = _bannerPixelSize.width / _bannerPixelSize.height;
        const CGFloat viewAspect = b.size.width / b.size.height;
        CGRect r = CGRectMake(0, 0, 1, 1);
        if (viewAspect < imgAspect) {            // narrow window: crop the sides, centred
            r.size.width = viewAspect / imgAspect;
            r.origin.x = (1 - r.size.width) / 2;
        } else {                                 // wide: crop top/bottom, keep focus at ~40% from top
            r.size.height = imgAspect / viewAspect;
            const CGFloat topCut = (1 - r.size.height) * 0.40;
            r.origin.y = 1 - r.size.height - topCut;   // contentsRect y is from the bottom
        }
        _bannerLayer.contentsRect = r;
    }
    [CATransaction commit];
}

- (void)applyBanner:(nullable NSImage *)banner animated:(BOOL)animated {
    const BOOL had = _hasBanner;
    if (!banner) {
        if (!had) return;
        _hasBanner = NO;
        _bannerLayer.contents = nil;
        _bannerHost.hidden = YES;
        _nameLabel.textColor = fb2k_ui::textColor();
        _countLabel.textColor = fb2k_ui::secondaryTextColor();
        _linkGroup.onDarkBackdrop = NO;
        return;
    }
    // Reuse the provider's already-decoded bitmap; no re-decode, no private copy.
    NSRect rect = NSMakeRect(0, 0, banner.size.width, banner.size.height);
    CGImageRef cg = [banner CGImageForProposedRect:&rect context:nil hints:nil];
    if (!cg) return;
    _bannerPixelSize = CGSizeMake(CGImageGetWidth(cg), CGImageGetHeight(cg));
    _hasBanner = YES;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _bannerLayer.contents = (__bridge id)cg;
    _bannerLayer.contentsScale = self.window.backingScaleFactor ?: 2.0;
    _bannerHost.hidden = NO;
    [CATransaction commit];
    // The banner is always dark-scrimmed, so text is white in light and dark appearance.
    _nameLabel.textColor = NSColor.whiteColor;
    _countLabel.textColor = [NSColor colorWithWhite:1 alpha:0.82];
    _linkGroup.onDarkBackdrop = YES;
    [self setNeedsLayout:YES];
    [self layoutSubtreeIfNeeded];
    if (animated && !had) {
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.fromValue = @0;
        fade.toValue = @1;
        fade.duration = 0.25;
        fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [_bannerHost.layer addAnimation:fade forKey:@"bannerFade"];
    }
}

- (void)refreshBannerAnimated:(BOOL)animated {
    // Synchronous, memory-cached lookup keyed by the current name: a stale artist can't win.
    NSImage *banner = _artistName.length ? [[SVArtistImageProvider shared] cachedBannerForArtistName:_artistName] : nil;
    [self applyBanner:banner animated:animated];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc removeObserver:self name:SVArtistLibraryDidChangeNotification object:nil];  // never double-register
    [nc removeObserver:self name:SVArtistImagesDidChangeNotification object:nil];
    [nc removeObserver:self name:SVRemoteAlbumsDidChangeNotification object:nil];
    [nc removeObserver:self name:SVWishlistDidChangeNotification object:nil];
    if (self.window) {
        [nc addObserver:self selector:@selector(remoteAlbumsChanged:)
                   name:SVWishlistDidChangeNotification object:nil];
        [nc addObserver:self selector:@selector(remoteAlbumsChanged:)
                   name:SVRemoteAlbumsDidChangeNotification object:nil];
        [nc addObserver:self selector:@selector(imagesChanged:)
                   name:SVArtistImagesDidChangeNotification object:nil];
        [nc addObserver:self selector:@selector(libraryChanged:)
                   name:SVArtistLibraryDidChangeNotification object:nil];
        [self updateCounts];
        [self refreshBannerAnimated:NO];
        [self updateLinks];
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)libraryChanged:(NSNotification *)note {
    [self updateCounts];
}

// A Spotify photo arrived / credentials changed: re-request just the photo.
- (void)imagesChanged:(NSNotification *)note {
    if (_artistName.length == 0) return;
    [self updateLinks];   // a SoundCloud profile may have just been found
    [self refreshBannerAnimated:YES];
    const NSUInteger token = ++_loadToken;
    [[SVArtistImageProvider shared] imageForArtist:_artistName size:kPhotoSize priority:YES
                                        completion:^(NSImage *image) {
        if (token == self->_loadToken) self->_photo.image = image;
    }];
}

- (void)setArtistName:(NSString *)artistName {
    _artistName = [artistName copy];
    _nameLabel.stringValue = artistName ?: @"";
    [self updateCounts];

    [self refreshBannerAnimated:NO];   // never leave the previous artist's banner up
    [self updateLinks];
    const NSUInteger token = ++_loadToken;
    if (artistName.length == 0) { _photo.image = nil; return; }
    _photo.image = nil;
    [[SVArtistImageProvider shared] imageForArtist:artistName size:kPhotoSize priority:YES
                                        completion:^(NSImage *image) {
        if (token == self->_loadToken) self->_photo.image = image;  // ignore stale loads
    }];
}

- (void)refreshCounts { [self updateCounts]; }

- (void)updateCounts {
    if (_artistName.length == 0) { _countLabel.stringValue = @""; return; }
    SVArtistLibrary *lib = [SVArtistLibrary shared];
    NSUInteger albums = [lib albumCountForArtist:_artistName];
    NSUInteger tracks = [lib trackCountForArtist:_artistName];
    const NSUInteger wished = SVWishlistCountForArtist(_artistName);   // the wishlist is never part of the counts above
    _countLabel.stringValue = [NSString stringWithUTF8String:wishlistcore::artistSubtitle(albums, tracks, wished).c_str()];
    // Nothing to play (a name known only from the wishlist): no Play / Shuffle, the text sits on the photo's bottom line.
    const BOOL playable = tracks > 0;
    _playButton.hidden = !playable;
    _shuffleButton.hidden = !playable;
    (playable ? _countOnPhotoBottom : _countAboveButtons).active = NO;   // off first: the two contradict each other
    (playable ? _countAboveButtons : _countOnPhotoBottom).active = YES;
}

// The Bandcamp albums or the wishlist arrived or changed while the page is open.
- (void)remoteAlbumsChanged:(NSNotification *)note {
    [self updateLinks];
    [self updateCounts];
}

// SoundCloud: the profile found for this artist. Bandcamp: the seller page of an album this artist or
// label sells there. Each icon stays hidden (no gap) until its link is known.
- (void)updateLinks {
    NSString *name = _artistName;
    NSString *sc = nil, *bc = nil;
    if (name.length) {
        sc = [[SVArtistImageProvider shared] soundCloudPageURLForArtistName:name];
        const std::string want = artistnames::artistKey(name.UTF8String ?: "");
        if (!want.empty() && (SVRemoteAlbumsAvailable() || SVWishlistAvailable())) {
            std::vector<brandlink::SellerEntry> sellers;
            for (NSArray<NSDictionary *> *list in @[SVRemoteAlbumList(), SVWishlistList()])   // purchases, then the wishlist
            for (NSDictionary *album in list) {
                if (![album isKindOfClass:[NSDictionary class]]) continue;
                id seller = album[@"seller"], url = album[@"sellerUrl"];   // absent with an older Bandcamp component
                if (![seller isKindOfClass:[NSString class]] || ![url isKindOfClass:[NSString class]] ||
                    [(NSString *)seller length] == 0 || [(NSString *)url length] == 0) continue;
                sellers.push_back({artistnames::artistKey([(NSString *)seller UTF8String] ?: ""), [(NSString *)url UTF8String] ?: ""});
            }
            const std::string found = brandlink::sellerUrlFor(want, sellers);
            if (!found.empty()) bc = [NSString stringWithUTF8String:found.c_str()];
        }
    }
    _linkGroup.soundCloudURL = sc;
    _linkGroup.bandcampURL = bc;
}

- (void)playClicked:(id)sender { if (self.onPlay) self.onPlay(); }
- (void)shuffleClicked:(id)sender { if (self.onShuffle) self.onShuffle(); }

@end
