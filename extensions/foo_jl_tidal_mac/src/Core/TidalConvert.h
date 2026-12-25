//
//  TidalConvert.h
//  foo_jl_tidal_mac
//
//  What shared/mac/Bridge.h doesn't have between Foundation and core/tidal
//

#pragma once

#import "../../../../shared/mac/Bridge.h"
#include "TidalNamespace.h"
#include "common/DateTime.h"

JL_COMPONENT_BEGIN(tidal)

inline WallTime wallTime(NSDate *_Nonnull date) { return fromUnixSeconds(date.timeIntervalSince1970); }

inline std::optional<WallTime> optWallTime(NSDate *_Nullable date) {
    return date ? std::optional(wallTime(date)) : std::nullopt;
}

inline NSDate *_Nullable nsDate(std::optional<WallTime> time) {
    return time ? [NSDate dateWithTimeIntervalSince1970:unixSeconds(*time)] : nil;
}

inline NSString *_Nullable nsOrNil(const std::optional<std::string> &s) { return s ? ns(*s) : nil; }

inline std::optional<std::vector<std::string>> optStrs(NSArray<NSString *> *_Nullable a) {
    return a ? std::optional(strs(a)) : std::nullopt;
}

/// The order of names in the user's language.
inline bool comesBefore(const std::string &a, const std::string &b) {
    return [ns(a) localizedCaseInsensitiveCompare:ns(b)] == NSOrderedAscending;
}

JL_COMPONENT_END
