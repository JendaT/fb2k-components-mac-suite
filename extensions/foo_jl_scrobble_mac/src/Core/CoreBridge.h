//
//  CoreBridge.h
//  foo_jl_scrobble_mac
//
//  Conversions between Foundation types and those of the shared core, beside
//  the ones in shared/mac/Bridge.h.
//

#pragma once

#import <Foundation/Foundation.h>

#include "Bridge.h"
#include "common/DateTime.h"

static inline std::optional<jl::WallTime> ScrobbleWallTime(NSDate *_Nullable date) {
    if (!date) return std::nullopt;
    return jl::fromUnixSeconds(date.timeIntervalSince1970);
}

static inline NSDate *_Nullable ScrobbleDate(std::optional<jl::WallTime> time) {
    return time ? [NSDate dateWithTimeIntervalSince1970:jl::unixSeconds(*time)] : nil;
}

/// nil for "", which is the core's "no link", and for what NSURL refuses
static inline NSURL *_Nullable ScrobbleURL(const std::string &url) {
    return url.empty() ? nil : [NSURL URLWithString:jl::ns(url)];
}
