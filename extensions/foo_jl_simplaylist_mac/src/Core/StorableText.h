//
//  StorableText.h
//  foo_simplaylist_mac
//
//  An NSString as the stored documents can have it.
//

#pragma once

#include "Bridge.h"

#include <optional>
#include <string>

namespace simplaylist {

// UTF-8, or nothing for a text with a lone surrogate, which UTF-8 can't have: a document with it isn't written, rather than
// written with another text. Not by canBeConvertedToEncoding:, which says yes to those. nil gives "".
inline std::optional<std::string> storableText(NSString *_Nullable text) {
    std::string out = jl::str(text);
    // str puts U+FFFD for a lone surrogate, so only a text with one in it needs the slower look.
    if (out.find("\xEF\xBF\xBD") != std::string::npos && ![text dataUsingEncoding:NSUTF8StringEncoding]) return std::nullopt;
    return out;
}

}  // namespace simplaylist
