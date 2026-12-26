//
//  AlbumArtView.h
//  foo_jl_album_art_mac
//
//  Custom NSView for displaying album artwork with navigation arrows, and
//  under it the results bar (AlbumArtResultsBar.h), here called the footer.
//  What it decides lives in album_art/ArtViewModel.h; the drawing and the
//  system's events are here.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "album_art/FooterModel.h"

NS_ASSUME_NONNULL_BEGIN

@class AlbumArtView;

/// Footer display state
typedef NS_ENUM(NSInteger, AlbumArtFooterState) {
    AlbumArtFooterStateIdle = 0,
    AlbumArtFooterStateSearching,
    AlbumArtFooterStateThumbnails,
    AlbumArtFooterStateError
};

@protocol AlbumArtViewDelegate <NSObject>
@optional
- (nullable NSMenu*)albumArtViewMenu:(AlbumArtView*)view;
- (void)albumArtViewNavigatePrevious:(AlbumArtView*)view;
- (void)albumArtViewNavigateNext:(AlbumArtView*)view;

/// Called when user clicks a thumbnail in the footer
- (void)albumArtView:(AlbumArtView*)view didSelectThumbnailAtIndex:(NSInteger)index;

/// Cancel, the footer's close button, or Escape: the search ends and the footer goes
- (void)albumArtViewDidRequestCancelSearch:(AlbumArtView*)view;

/// Called when the footer's state changes (search, thumbnails, error, idle)
- (void)albumArtViewFooterStateDidChange:(AlbumArtView*)view;

/// The view reached or left a window, or was hidden or shown.
- (void)albumArtViewVisibilityDidChange:(AlbumArtView*)view;
@end

@interface AlbumArtView : NSView

// Delegate for handling interactions
@property (nonatomic, weak, nullable) id<AlbumArtViewDelegate> delegate;

// The artwork image to display
@property (nonatomic, strong, nullable) NSImage *image;

// Display options
@property (nonatomic, assign) BOOL isSquare;      // Force square aspect ratio
@property (nonatomic, assign) BOOL isZoomable;    // Allow scroll/zoom (not implemented yet)

// Navigation arrows
@property (nonatomic, assign) BOOL canNavigatePrevious;  // Show left arrow
@property (nonatomic, assign) BOOL canNavigateNext;      // Show right arrow

// Current artwork type name (displayed when no image)
@property (nonatomic, copy, nullable) NSString *artworkTypeName;

// In a JL Shell slot the view has no background of its own: the shell's shows
@property (nonatomic) BOOL inShellSlot;

// "Drive not available" instead of it
@property (nonatomic) BOOL driveMissing;

// In a window and neither hidden nor under a hidden ancestor
@property (nonatomic, readonly) BOOL showable;

#pragma mark - Hero

/// YES while the Hero view shows the art: this view then draws nothing, no art,
/// placeholder, arrows or fill, ignores the arrow
/// zones and keeps canNavigatePrevious and canNavigateNext at NO. With NO every
/// path is Classic's.
@property (nonatomic, assign) BOOL heroMode;

/// The Hero view, a subview framed to the art area (the bounds less the
/// footer) and framed again whenever the footer's height changes.
@property (nonatomic, strong, nullable) NSView *heroView;

#pragma mark - Footer (Search UI)

// The rules, texts and layout are in album_art/FooterModel.h, its controls in
// AlbumArtResultsBar.h.

@property (nonatomic, readonly) AlbumArtFooterState footerState;
@property (nonatomic, readonly, copy, nullable) NSString *footerMessage;
@property (nonatomic, readonly) NSUInteger footerThumbnailCount;

/// 0 when hidden
@property (nonatomic, readonly) CGFloat footerHeight;

/// Lives as long as the view
@property (nonatomic, readonly) jl::album_art::PanelFooter &footer;

// Refresh the display
- (void)refreshDisplay;

@end

NS_ASSUME_NONNULL_END
