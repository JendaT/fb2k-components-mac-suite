#include "common/PlainText.h"

#include "common/Text.h"

JL_BEGIN
namespace text {
namespace {

// With Foundation's search: an entity with a combining mark after its ";" is another character and stays, and U+037E,
// which is equivalent to ";", ends one too. Before a zero-width joiner or a spacing mark all are found; Foundation leaves
// "&#39;" there. The character after the entity decides, so each search sees no more than that: over the whole text it
// would measure all of it again for every entity.
std::string replaceFound(std::string s, std::string_view entity, std::string_view to) {
    constexpr std::size_t kLongerEnd = 1, kLongestCharacter = 4;
    const std::string_view stem = entity.substr(0, entity.size() - 1);
    std::size_t at = s.find(stem);
    if (at == std::string::npos) return s;
    std::string out;
    std::size_t start = 0;
    for (; at != std::string::npos; at = s.find(stem, at)) {
        const std::string_view here = std::string_view(s).substr(at, entity.size() + kLongerEnd + kLongestCharacter);
        const std::optional<Match> match = text::find(here, entity, 0);
        if (!match || match->at != 0) {
            at += stem.size();
            continue;
        }
        out.append(s, start, at - start).append(to);
        start = at += match->length;
    }
    return out.append(s, start);
}

} // namespace

std::string decodeEntities(std::string_view s) {
    static constexpr std::pair<std::string_view, std::string_view> kEntities[] = {
        {"&amp;", "&"}, {"&lt;", "<"}, {"&gt;", ">"}, {"&quot;", "\""}, {"&#39;", "'"}, {"&nbsp;", " "}};
    std::string out(s);
    if (out.find('&') == std::string::npos) return out;
    for (const auto& [entity, character] : kEntities) out = replaceFound(std::move(out), entity, character);
    return out;
}

std::string stripTags(std::string_view s) {
    std::string out;
    std::size_t start = 0;
    for (std::size_t from = 0;;) {
        const std::size_t open = s.find('<', from);
        const std::size_t close = open == std::string_view::npos ? open : s.find('>', open + 1);
        if (close == std::string_view::npos) return std::string(out.append(s.substr(start)));
        from = open + 1;
        if (close == from) continue;
        out.append(s.substr(start, open - start));
        start = from = close + 1;
    }
}

std::string plainFromHtml(std::string_view s) { return stripTags(decodeEntities(s)); }

} // namespace text
JL_END
