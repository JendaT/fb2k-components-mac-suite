//
//  BiographyEmptyMessage.h
//  foo_jl_biography_mac
//
//  The text of the panel's empty state.
//  Contains NO foobar2000 SDK dependency and NO I/O.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface BiographyEmptyMessage : NSObject

/// With an artist, the panel has a track whose artist has no biography text;
/// without one, nothing is playing or selected.
+ (NSString *)messageForArtist:(nullable NSString *)artistName;

@end

NS_ASSUME_NONNULL_END
