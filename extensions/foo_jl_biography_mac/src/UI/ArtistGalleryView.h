//
//  ArtistGalleryView.h
//  foo_jl_biography_mac
//
//  Horizontal scrolling gallery view for artist images
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class ArtistImage;
@class ArtistGalleryView;

#pragma mark - Delegate

@protocol ArtistGalleryViewDelegate <NSObject>

/// Called when user clicks an image
- (void)galleryView:(ArtistGalleryView *)view didSelectImageAtIndex:(NSUInteger)index;

@optional
/// The context menu of an image
- (nullable NSMenu *)galleryView:(ArtistGalleryView *)view menuForImageAtIndex:(NSUInteger)index;

@end

#pragma mark - ArtistGalleryView

/// Horizontal scrolling gallery for artist images
/// - Fixed height (120px)
/// - Single row with horizontal scrolling
/// - Loading skeleton placeholders
/// - Click to select image, or Space and Return on the one that the arrow keys lead to
@interface ArtistGalleryView : NSView

@property (nonatomic, weak, nullable) id<ArtistGalleryViewDelegate> delegate;

/// Array of artist images to display. One whose thumbnail doesn't exist has no place in the strip; the others keep their index.
@property (nonatomic, copy, nullable) NSArray<ArtistImage *> *images;

/// Whether the view is in loading state (shows skeleton placeholders)
@property (nonatomic, assign) BOOL isLoading;

/// Height of the gallery (default 120px, 0 when there is nothing to show)
@property (nonatomic, assign, readonly) CGFloat galleryHeight;

/// Of the text on the thumbnails, in points
@property (nonatomic) CGFloat captionSize;

/// Scroll to show image at index
- (void)scrollToIndex:(NSUInteger)index animated:(BOOL)animated;

/// Clear all images and reset state
- (void)clear;

@end

NS_ASSUME_NONNULL_END
