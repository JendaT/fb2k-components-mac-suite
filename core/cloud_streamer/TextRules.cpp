#include "cloud_streamer/TextRules.h"
JL_COMPONENT_BEGIN(cloud_streamer)

std::optional<std::string> textOf(std::string_view text) {
    const std::string whole = untilNul(text);
    std::string out = whole;
    if (!text::isValidUtf8(whole)) {
        out.clear();
        for (size_t i = 0; i < whole.size();) {
            const unsigned char lead = static_cast<unsigned char>(whole[i]);
            const bool lone = lead == 0xA9;
            const size_t length = lone || lead < 0x80 ? 1 : lead < 0xE0 ? 2 : lead < 0xF0 ? 3 : 4;
            out += lone ? std::string("\xEF\xBF\xBD") : whole.substr(i, length);
            i += length;
        }
        if (!text::isValidUtf8(out)) return std::nullopt;
    }
    return std::string(withoutMark(out));
}

JL_COMPONENT_END
