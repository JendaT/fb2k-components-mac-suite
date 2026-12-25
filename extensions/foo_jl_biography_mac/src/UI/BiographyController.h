//
//  BiographyController.h
//  foo_jl_biography_mac
//
//  The panel's views, which core's BiographyPanel tells what to show
//

#pragma once

#import <Cocoa/Cocoa.h>
#import "../Core/BiographyCallbackManager.h"

NS_ASSUME_NONNULL_BEGIN

@interface BiographyController : NSViewController <BiographyArtistObserver>

/// Initialize with layout parameters
- (instancetype)initWithParameters:(nullable NSDictionary<NSString*, NSString*>*)params;

@end

NS_ASSUME_NONNULL_END
