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

std::optional<size_t> findIn(std::string_view s, std::string_view what) {
    const auto match = next(s, what, 0);
    return match ? std::optional(match->at) : std::nullopt;
}

std::string_view afterLast(std::string_view s, std::string_view what) {
    for (size_t at = s.rfind(what); at != std::string_view::npos; at = at > 0 ? s.rfind(what, at - 1) : std::string_view::npos) {
        const auto match = text::find(s, what, 0, at);
        if (match && match->at == at) return s.substr(at + match->length);
    }
    return s;
}

std::vector<std::string_view> splitLines(std::string_view s) {
    std::vector<std::string_view> out;
    size_t start = 0;
    for (size_t i = 0; i < s.size();) {
        const std::string_view rest = s.substr(i);
        size_t length = 0;
        if (rest[0] >= '\n' && rest[0] <= '\r') length = 1;
        else if (rest.starts_with("\u0085")) length = 2;
        else if (rest.starts_with("\u2028") || rest.starts_with("\u2029")) length = 3;
        if (length > 0) {
            out.push_back(s.substr(start, i - start));
            start = i + length;
        }
        i += length > 0 ? length : 1;
    }
    out.push_back(s.substr(start));
    return out;
}

std::string replaced(std::string_view s, std::string_view what, std::string_view with) {
    return text::join(splitAt(s, what), with);
}

JL_COMPONENT_END
