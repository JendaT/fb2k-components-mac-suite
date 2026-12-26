//
//  ArtistImage.h
//  foo_jl_biography_mac
//
//  core's image of an artist as an object, for arrays
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "biography/ArtistImage.h"

NS_ASSUME_NONNULL_BEGIN

@interface ArtistImage : NSObject

/// Full-size image URL
@property (nonatomic, readonly) NSURL *url;

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithCore:(jl::biography::ArtistImage)image NS_DESIGNATED_INITIALIZER;
- (const jl::biography::ArtistImage &)core;

/// Best URL to use for gallery thumbnails
- (NSURL *)bestThumbnailURL;

@end

/// Whether this logo is lost on a dark ground.
BOOL BiographyNeedsLightGround(NSImage *logo);

NS_ASSUME_NONNULL_END
