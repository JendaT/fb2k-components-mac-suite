#include "common/PlainText.h"

#include "common/Text.h"

JL_BEGIN
namespace text {
namespace {

// With Foundation's search: an entity with a combining mark after its ";" is another character and stays. Before a zero-width
// joiner all are found; Foundation leaves "&#39;" there.
std::string replaceFound(std::string s, std::string_view from, std::string_view to) {
    if (s.find(from) == std::string::npos) return s;
    std::string out;
    std::size_t start = 0;
    while (const std::optional<Match> match = find(s, from, 0, start)) {
        out.append(s, start, match->at - start).append(to);
        start = match->at + match->length;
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
