//
//  AlbumArtResultsBar.h
//  foo_jl_album_art_mac
//
//  The bar under the picture, in both views: what a search says, and the small
//  pictures it has found. What is where is album_art/FooterModel.h's; the
//  controls are here. Their keyboard focus comes only from the keyboard.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "album_art/FooterModel.h"

NS_ASSUME_NONNULL_BEGIN

@interface AlbumArtResultsBar : NSView

@property (nonatomic, copy, nullable) void (^onClose)(void);       // "Cancel" too
@property (nonatomic, copy, nullable) void (^onPick)(NSInteger thumbnail);

/// One with a height, made for this view's width.
- (void)show:(const jl::album_art::FooterPlan &)plan;

@property (nonatomic, readonly) BOOL hasFocus;                     // one of its buttons has the keyboard's

@end

NS_ASSUME_NONNULL_END
