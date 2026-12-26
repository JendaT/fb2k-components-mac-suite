//
//  AlbumArtHeroView.h
//  foo_jl_album_art_mac
//
//  The Hero view: the track's cover fitted (never stretched or cropped) with
//  rounded corners and a shadow, on a background made from the cover (the
//  scheme's base and the blurred backdrop glowing from behind the cover), with
//  the title, artist and album beside or under it. Arrows and dots step
//  through the track's other images; the arrow keys, a trackpad swipe and the
//  type menu items do the same through the controller. The view takes
//  keyboard focus only from the keyboard (Tab), never from a click, so a
//  click leaves the playlist's keys working. A Slideshow timer steps by
//  itself while the gate in album_art/SlideshowGate.h allows it.
//
//  SDK-free, so the offscreen renders build it standalone (Tests/Render). The
//  controller owns the data: it hands over decoded images, the palette and
//  backdrops, the text and the page names, and the view tells it about steps,
//  ticks and visibility. What it decides lives in album_art/HeroViewModel.h,
//  HeroLook.h and HeroGestures.h; the layers and controls are here.
//
//  Geometry comes from album_art/HeroLayout.h and is set in -layout with implicit
//  animations off, so a live resize never animates and never recomputes an
//  image. Appearance changes swap the base, the backdrop and the text colours
//  from the palette already made.
//

#pragma once

#import <Cocoa/Cocoa.h>

#ifdef __cplusplus
#include "common/ArtPalette.h"
#endif

NS_ASSUME_NONNULL_BEGIN

// One decoded image. Immutable; releases its CGImage in dealloc.
@interface AlbumArtHeroImage : NSObject
- (instancetype)initWithImage:(CGImageRef)image NS_DESIGNATED_INITIALIZER;  // retains it
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) CGImageRef image;
@property (nonatomic, readonly) CGFloat aspect;  // width / height
@end

// What a track's start image gives the Hero for the whole track: its palette
// and the two backdrops (dark and light). Immutable; releases them in dealloc.
@interface AlbumArtHeroArt : NSObject
#ifdef __cplusplus
- (instancetype)initWithPalette:(const jl::palette::Palette &)palette
                   backdropDark:(nullable CGImageRef)dark
                  backdropLight:(nullable CGImageRef)light NS_DESIGNATED_INITIALIZER;  // retains them
- (const jl::palette::Palette &)palette;
#endif
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly, nullable) CGImageRef backdropDark;
@property (nonatomic, readonly, nullable) CGImageRef backdropLight;
@end

typedef NS_ENUM(NSInteger, AlbumArtHeroTransition) {
    AlbumArtHeroTransitionNone = 0,
    AlbumArtHeroTransitionTrack,      // a new track: 0.30 s over the cover and its background
    AlbumArtHeroTransitionStep,       // a manual step: 0.25 s over the cover
    AlbumArtHeroTransitionSlideshow,  // a slideshow step: 0.60 s over the cover
};

@protocol AlbumArtHeroViewDelegate <NSObject>
// The right-click (and control-click) menu.
- (nullable NSMenu *)heroViewMenu;
// Arrows, arrow keys, a swipe or the scroll gesture: -1 or +1.
- (void)heroViewStep:(NSInteger)delta;
// A dot.
- (void)heroViewShowIndex:(NSUInteger)index;
// The slideshow timer fired.
- (void)heroViewSlideshowTick;
// The view reached or left a window, or was hidden or shown.
- (void)heroViewVisibilityChanged;
@end

@interface AlbumArtHeroView : NSView <NSMenuDelegate>

@property (nonatomic, weak, nullable) id<AlbumArtHeroViewDelegate> delegate;

// In a JL Shell slot the view draws nothing without art (KB 15 G1); outside
// it, controlBackgroundColor, as Classic.
@property (nonatomic) BOOL inShellSlot;

#pragma mark Content

// Empty or nil lines collapse. Takes effect at the next layout (no fade).
- (void)setTitle:(nullable NSString *)title artist:(nullable NSString *)artist album:(nullable NSString *)album;

// The dots, one per image the track has, and the one shown.
- (void)setPageNames:(NSArray<NSString *> *)names current:(NSUInteger)current;

// A track with its start image (art and cover), or with no image (both nil).
- (void)showArt:(nullable AlbumArtHeroArt *)art
          cover:(nullable AlbumArtHeroImage *)cover
     transition:(AlbumArtHeroTransition)transition;

// Another image of the same track: only the cover changes.
- (void)showCover:(AlbumArtHeroImage *)cover transition:(AlbumArtHeroTransition)transition;

// No track: the placeholder and "Not Playing".
- (void)showNoTrackWithTransition:(AlbumArtHeroTransition)transition;

// The placeholder says "Drive not available" under its symbol.
@property (nonatomic) BOOL driveMissing;

@property (nonatomic, readonly) BOOL hasArt;
// NO while "Not Playing" shows (no track shown yet, or after a stop).
@property (nonatomic, readonly) BOOL showsTrack;

#pragma mark Slideshow

@property (nonatomic) BOOL slideshowEnabled;
@property (nonatomic) NSTimeInterval slideshowInterval;
@property (nonatomic) BOOL footerIdle;        // the controller's footer has nothing on screen
@property (nonatomic) BOOL externalMenuOpen;  // a menu the controller popped up is open

// The gate's answer now (album_art/SlideshowGate.h).
- (BOOL)slideshowGateOpen;
// Starts the full interval again (a manual step, a new track).
- (void)restartSlideshow;
// Stops the timer for good until the next restart (quit, teardown).
- (void)stopSlideshow;

#pragma mark Visibility

// In a window and neither hidden nor under a hidden ancestor.
@property (nonatomic, readonly) BOOL showable;

#pragma mark Review renders

// Shows the arrows as if the pointer were over the cover, without animation.
- (void)setPointerOverCoverForReview:(BOOL)over;

@end

NS_ASSUME_NONNULL_END
