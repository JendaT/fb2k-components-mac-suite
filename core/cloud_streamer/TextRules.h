#pragma once
#include "common/Text.h"
JL_COMPONENT_BEGIN(cloud_streamer)
// Texts as NSString takes them. Saved addresses, entries and file names were made that way, so every platform does it.

// A text ends at a NUL.
inline std::string untilNul(std::string_view text) { return std::string(text.substr(0, text.find('\0'))); }

// A byte order mark in front is no part of it.
inline std::string_view withoutMark(std::string_view text) { return text.starts_with("\xEF\xBB\xBF") ? text.substr(3) : text; }

// Both; nullopt if what is left isn't UTF-8.
inline std::optional<std::string> textOf(std::string_view text) {
    std::string out = untilNul(withoutMark(text));
    if (!text::isValidUtf8(out)) return std::nullopt;
    return out;
}
JL_COMPONENT_END
