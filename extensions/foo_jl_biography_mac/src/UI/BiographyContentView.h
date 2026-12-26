//
//  BiographyContentView.h
//  foo_jl_biography_mac
//
//  Main content view displaying biography and artist image
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "biography/ArtistPage.h"

NS_ASSUME_NONNULL_BEGIN

@class ArtistGalleryView;
@class BiographyContentView;

#pragma mark - Delegate

@protocol BiographyContentViewDelegate <NSObject>
@optional

/// Called when user clicks an image in the gallery
- (void)contentView:(BiographyContentView *)contentView didSelectGalleryImageAtIndex:(NSUInteger)index;

/// Called when the user picks another source's text
- (void)contentView:(BiographyContentView *)contentView didPickTextOf:(jl::biography::BiographySource)source;

/// Called when the user wants to say who the artist is
- (void)contentViewWantsChooser:(BiographyContentView *)contentView;

/// Called when the user clicks a similar artist
- (void)contentView:(BiographyContentView *)contentView didPickSimilarAtIndex:(NSUInteger)index;

/// The context menus of the text and of an image
- (nullable NSMenu *)menuOfContentView:(BiographyContentView *)contentView;
- (nullable NSMenu *)contentView:(BiographyContentView *)contentView menuForImageAtIndex:(NSUInteger)index;

@end

#pragma mark - BiographyContentView

@interface BiographyContentView : NSView

@property (nonatomic, weak, nullable) id<BiographyContentViewDelegate> delegate;

/// The gallery view (for external access if needed)
@property (nonatomic, strong, readonly) ArtistGalleryView *galleryView;

/// Of the text, in points; the rest keeps its proportion to it. Counts from the next page on.
@property (nonatomic) CGFloat textSize;

/// Shows this page. The same text keeps its place, the same pictures their thumbnails.
- (void)updateWithPage:(const jl::biography::ArtistPage &)page calendar:(const jl::LocalCalendar &)calendar;

@end

NS_ASSUME_NONNULL_END
