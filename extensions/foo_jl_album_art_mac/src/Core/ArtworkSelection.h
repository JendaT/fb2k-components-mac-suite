//
//  ArtworkSelection.h
//  foo_jl_album_art_mac
//
//  Which pictures the lightbox saves: at most one per artwork type
//

#pragma once

#import <Foundation/Foundation.h>
#import "ArtworkResult.h"

NS_ASSUME_NONNULL_BEGIN

/// The type opened first starts ticked, and its tick follows the picture on
/// screen until the user ticks or unticks that type by hand. Only pictures
/// that have loaded can be ticked by hand or saved. Pictures are plain objects
/// here (NSImage in the app), which keeps this Foundation-only.
@interface ArtworkSelection : NSObject

@property (nonatomic, readonly, strong, nullable) ArtworkResult *shownResult;

/// The shown result's picture; nil until it has loaded
@property (nonatomic, readonly, strong, nullable) id shownImage;

@property (nonatomic, readonly) BOOL shownIsTicked;

/// The ticked results whose picture has loaded, by artwork type
@property (nonatomic, readonly, copy) NSDictionary<NSNumber *, ArtworkResult *> *chosenResults;
@property (nonatomic, readonly, copy) NSDictionary<NSNumber *, id> *chosenImages;

/// Another result is on screen; its picture isn't loaded yet
- (void)showResult:(nullable ArtworkResult *)result;

/// The shown result's picture has loaded, or failed to (nil)
- (void)setShownImage:(nullable id)image;

/// The user ticks or unticks the shown result; ignored without a picture
- (void)tickShown:(BOOL)ticked;

@end

NS_ASSUME_NONNULL_END
