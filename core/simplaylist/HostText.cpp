//
//  HostText.cpp
//  foo_simplaylist_mac
//

#include "HostText.h"

#include "common/Text.h"

#include <algorithm>
#include <cstddef>

JL_COMPONENT_BEGIN(simplaylist)

bool isAsciiText(std::string_view bytes) {
    return std::all_of(bytes.begin(), bytes.end(), [](char c) { return static_cast<unsigned char>(c) < 0x80; });
}

std::optional<std::string> readHostText(std::string_view bytes) {
    if (isAsciiText(bytes)) return std::string(bytes);
    std::string out(bytes);
    if (!text::isValidUtf8(out)) {
        if (bytes.find('\xA9') == std::string_view::npos) return std::nullopt;
        out.clear();
        for (size_t i = 0; i < bytes.size();) {
            const unsigned char lead = static_cast<unsigned char>(bytes[i]);
            if (lead == 0xA9) {
                out += "\xEF\xBF\xBD";
                i++;
                continue;
            }
            const size_t length = lead < 0x80 ? 1 : lead < 0xE0 ? 2 : lead < 0xF0 ? 3 : 4;
            out += bytes.substr(i, length);
            i += length;
        }
        if (!text::isValidUtf8(out)) return std::nullopt;
    }
    if (out.starts_with("\xEF\xBB\xBF")) out.erase(0, 3);
    return out;
}

JL_COMPONENT_END
