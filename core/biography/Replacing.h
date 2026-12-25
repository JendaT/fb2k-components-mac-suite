#pragma once
#include "common/Text.h"
JL_COMPONENT_BEGIN(biography)
// The length of the needle's match right here, 0 if there is none. As NSString finds it: a quote isn't there if a mark sits
// on it. Only a little of the text is looked at, since the whole one would be gone through again each time.
inline std::size_t matchAt(std::string_view s, std::size_t at, std::string_view needle, unsigned flags) {
    const auto match = text::find(text::prefixUtf16(s.substr(at), needle.size() + 16), needle, flags);
    return match && match->at == 0 ? match->length : 0;
}

// What stringByReplacingOccurrencesOfString: makes of it. From begins with an ASCII character.
inline std::string replaced(std::string_view s, std::string_view from, std::string_view to) {
    std::string out;
    std::size_t start = 0, at = 0;
    while ((at = s.find(from.front(), at)) != s.npos) {
        const std::size_t length = matchAt(s, at, from, 0);
        if (length == 0) { ++at; continue; }
        out.append(s, start, at - start);
        out += to;
        start = at += length;
    }
    return out.append(s, start);
}
JL_COMPONENT_END
