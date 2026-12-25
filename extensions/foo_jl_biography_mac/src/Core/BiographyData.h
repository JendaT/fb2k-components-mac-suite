//
//  BiographyData.h
//  foo_jl_biography_mac
//
//  core's biography as an object
//

#pragma once

#import <Foundation/Foundation.h>
#include "biography/Biography.h"

NS_ASSUME_NONNULL_BEGIN

/// Doesn't change, so any thread may read it.
@interface BiographyData : NSObject

@property (nonatomic, readonly) NSString *artistName;
@property (nonatomic, readonly, nullable) NSString *musicBrainzId;
@property (nonatomic, readonly, nullable) NSURL *artistImageURL;
@property (nonatomic, readonly) BOOL hasBiography;
@property (nonatomic, readonly) BOOL isStale;  // TTL expired but still usable

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithCore:(jl::biography::Biography)biography NS_DESIGNATED_INITIALIZER;
- (const jl::biography::Biography &)core;

@end

NS_ASSUME_NONNULL_END
