//
//  TidalBridge.h
//  foo_jl_tidal_mac
//
//  Text between Foundation and core/tidal
//

#pragma once

#import <Foundation/Foundation.h>
#include "TidalNamespace.h"
#include "common/Text.h"

NS_ASSUME_NONNULL_BEGIN

namespace tidal {

/// Invalid UTF-8 gives an empty string.
inline NSString *ns(std::string_view s) {
    return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding] ?: @"";
}

/// nil gives an empty string, a lone surrogate becomes U+FFFD.
inline std::string str(NSString *_Nullable s) {
    std::u16string units(s.length, u'\0');
    [s getCharacters:reinterpret_cast<unichar *>(units.data()) range:NSMakeRange(0, units.size())];
    return jl::text::fromUtf16(units);
}

} // namespace tidal

NS_ASSUME_NONNULL_END
