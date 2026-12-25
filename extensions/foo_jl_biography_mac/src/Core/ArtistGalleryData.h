//
//  ArtistGalleryData.h
//  foo_jl_biography_mac
//
//  core's gallery as an object. The files of saved galleries are archives of this class: its name and coding keys are
//  part of their format.
//

#pragma once

#import "ArtistImage.h"
#include "biography/ArtistGallery.h"

NS_ASSUME_NONNULL_BEGIN

@interface ArtistGalleryData : NSObject <NSSecureCoding>

@property (nonatomic, readonly) NSString *artistName;
@property (nonatomic, copy, readonly) NSArray<ArtistImage *> *images;
@property (nonatomic, readonly) BOOL isEmpty;
@property (nonatomic, readonly) NSUInteger imageCount;

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithCore:(jl::biography::ArtistGallery)gallery NS_DESIGNATED_INITIALIZER;
- (const jl::biography::ArtistGallery &)core;

@end

NS_ASSUME_NONNULL_END
