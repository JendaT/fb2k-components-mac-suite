//
//  PlainSearch.cpp
//  foo_plorg
//

#include "plorg/PlainSearch.h"

#include "common/Text.h"

#include <optional>

JL_COMPONENT_BEGIN(plorg)

namespace {

// text::find is slow with letters outside ASCII, so look for the bytes first.
std::optional<text::Match> next(std::string_view s, std::string_view what, size_t from) {
    if (s.find(what, from) == std::string_view::npos) return std::nullopt;
    return text::find(s, what, 0, from);
}

} // namespace

bool contains(std::string_view s, std::string_view what) {
    return next(s, what, 0).has_value();
}

std::vector<std::string> splitAt(std::string_view s, std::string_view separator) {
    std::vector<std::string> out;
    size_t start = 0;
    while (const auto match = next(s, separator, start)) {
        out.emplace_back(s.substr(start, match->at - start));
        start = match->at + match->length;
    }
    out.emplace_back(s.substr(start));
    return out;
}

std::string replaced(std::string_view s, std::string_view what, std::string_view with) {
    return text::join(splitAt(s, what), with);
}

JL_COMPONENT_END
