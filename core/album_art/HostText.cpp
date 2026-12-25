#include "album_art/HostText.h"
#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

std::optional<std::string> hostText(std::string_view s) {
    std::string out(s);
    if (!text::isValidUtf8(out)) {
        out.clear();
        for (std::size_t i = 0; i < s.size();) {
            const auto lead = static_cast<unsigned char>(s[i]);
            const std::size_t length = lead < 0x80 || lead == 0xA9 ? 1 : lead < 0xE0 ? 2 : lead < 0xF0 ? 3 : 4;
            out += lead == 0xA9 ? std::string_view("\xEF\xBF\xBD") : s.substr(i, length);
            i += length;
        }
        if (!text::isValidUtf8(out)) return std::nullopt;
    }
    if (out.starts_with("\xEF\xBB\xBF")) out.erase(0, 3);
    return out;
}

JL_COMPONENT_END
