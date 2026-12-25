//
//  PlorgPathCodec.h
//  foo_plorg_mac
//
//  core/plorg/PathCodec.h for Objective-C.
//

#pragma once

#import <Foundation/Foundation.h>

#include "common/Base.h"

#include <string_view>

NS_ASSUME_NONNULL_BEGIN

// Separator between path components: space, right guillemet (U+00BB), space.
extern NSString * const PlorgPathSeparator;

@interface PlorgPathCodec : NSObject

// Split an encoded name on PlorgPathSeparator and unescape each component.
// Always returns at least one component; components may be empty strings.
+ (NSArray<NSString *> *)splitEncodedName:(NSString *)encodedName;

@end

// A name from the tree. Keeps a byte order mark at its start, which ns() drops.
JL_HIDDEN NSString *PlorgNameText(std::string_view name);

NS_ASSUME_NONNULL_END
