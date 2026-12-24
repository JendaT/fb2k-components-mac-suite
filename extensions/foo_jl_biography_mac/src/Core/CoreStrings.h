//
//  CoreStrings.h
//  foo_jl_biography_mac
//
//  Strings between Objective-C and core.
//

#pragma once

#import <Foundation/Foundation.h>
#include <string>
#include <string_view>

/// Text that isn't UTF-8 gives an empty string.
static inline NSString * _Nonnull toNSString(std::string_view s) {
    return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding] ?: @"";
}

/// nil gives an empty string, half a surrogate pair a replacement character.
static inline std::string toUtf8(NSString * _Nullable s) {
    NSData *data = [s dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
    return data.length > 0 ? std::string(static_cast<const char *>(data.bytes), data.length) : std::string();
}
