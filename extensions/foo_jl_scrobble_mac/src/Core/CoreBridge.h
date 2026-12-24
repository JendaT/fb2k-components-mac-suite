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
#include "common/Text.h"

static inline NSRect ScrobbleNSRect(const jl::Rect &r) {
    return NSMakeRect(r.x, r.y, r.w, r.h);
}

static inline jl::Size ScrobbleSize(NSSize s) {
    return {s.width, s.height};
}

/// UTF-8 of `s`; "" for nil. A lone surrogate becomes U+FFFD; Foundation's own
/// conversion gives nothing at all for such a string.
static inline std::string ScrobbleString(NSString *_Nullable s) {
    std::u16string units(s.length, u'\0');
    [s getCharacters:reinterpret_cast<unichar *>(units.data()) range:NSMakeRange(0, units.size())];
    return jl::text::fromUtf16(units);
}

/// "" if `s` isn't valid UTF-8. Keeps a leading U+FEFF, which Foundation would drop.
static inline NSString *_Nonnull ScrobbleNSString(const std::string &s) {
    const std::u16string units = jl::text::toUtf16(s).value_or(std::u16string());
    return [NSString stringWithCharacters:reinterpret_cast<const unichar *>(units.data())
                                   length:units.size()];
}

static inline std::optional<jl::WallTime> ScrobbleWallTime(NSDate *_Nullable date) {
    if (!date) return std::nullopt;
    return jl::fromUnixSeconds(date.timeIntervalSince1970);
}
