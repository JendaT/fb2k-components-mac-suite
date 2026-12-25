//
//  DecodedText.h
//  foo_jl_scrobble_mac
//
//  Bytes from tags and pages as text. Last.fm has the plays of earlier releases under what NSString made of them.
//

#pragma once

#include "common/Text.h"

JL_COMPONENT_BEGIN(scrobble)

/// Nothing if it isn't UTF-8. As NSString does it, a byte order mark in front is no part of the text, and a lone byte
/// A9, the Latin-1 copyright sign, becomes U+FFFD.
inline std::optional<std::string> decodedText(std::string_view bytes) {
    constexpr std::string_view kMark = "\xEF\xBB\xBF", kReplacement = "\xEF\xBF\xBD";
    std::string out;
    if (text::isValidUtf8(bytes)) {
        out = bytes;
    } else {
        for (std::size_t i = 0; i < bytes.size();) {
            const auto lead = static_cast<unsigned char>(bytes[i]);
            const bool sign = lead == 0xA9;
            const std::size_t length = sign || lead < 0x80 ? 1 : lead < 0xE0 ? 2 : lead < 0xF0 ? 3 : 4;
            out += sign ? kReplacement : bytes.substr(i, length);
            i += length;
        }
        if (!text::isValidUtf8(out)) return std::nullopt;
    }
    if (out.starts_with(kMark)) out.erase(0, kMark.size());
    return out;
}

JL_COMPONENT_END
