#include "biography/ShownTrack.h"
#include "common/Text.h"
JL_COMPONENT_BEGIN(biography)
std::optional<std::size_t> shownItem(std::size_t count, std::optional<std::size_t> focus, const std::function<bool(std::size_t)>& selected) {
    if (!focus) return std::nullopt;
    if (*focus < count && selected(*focus)) return focus;
    for (std::size_t i = 0; i < count; ++i) if (selected(i)) return i;
    return std::nullopt;
}

std::string artistOf(const std::function<const char*(const char* name)>& tag) {
    for (const char* name : {"ARTIST", "ALBUM ARTIST", "ALBUMARTIST", "PERFORMER"})
        if (const char* value = tag(name); value && *value) return text::decodeLikeNSString(value).value_or("");
    return {};
}
JL_COMPONENT_END
