//
//  CoreBridge.h
//  foo_jl_scrobble_mac
//
//  Conversions between Foundation types and those of the shared core.
//

#pragma once

#import <Foundation/Foundation.h>

#include "common/DateTime.h"
#include "common/Geometry.h"

static inline NSRect ScrobbleNSRect(const jl::Rect &r) {
    return NSMakeRect(r.x, r.y, r.w, r.h);
}

static inline jl::Size ScrobbleSize(NSSize s) {
    return {s.width, s.height};
}

/// UTF-8 of `s`; "" for nil. A lone surrogate becomes "?".
static inline std::string ScrobbleString(NSString *_Nullable s) {
    NSData *data = [s dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
    return data ? std::string(static_cast<const char *>(data.bytes), data.length) : std::string();
}

/// "" if `s` isn't valid UTF-8
static inline NSString *_Nonnull ScrobbleNSString(const std::string &s) {
    return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding] ?: @"";
}

static inline std::optional<jl::WallTime> ScrobbleWallTime(NSDate *_Nullable date) {
    if (!date) return std::nullopt;
    return jl::fromUnixSeconds(date.timeIntervalSince1970);
}
