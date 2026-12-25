#include "biography/NameMatching.h"
#include "biography/ReplyValues.h"
#include "common/Text.h"
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr std::size_t kLongEnough = 4;                             // shorter names are found within too many others

bool isLong(std::string_view name) { return text::utf16Length(name) >= kLongEnough; }
bool holds(std::string_view name, std::string_view part) { return text::find(name, part, 0).has_value(); }

std::string_view withoutArticle(std::string_view name) {
    for (const std::string_view article : {"the ", "a ", "an "})   // one after another: "the a fog" loses both
        if (name.starts_with(article)) name.remove_prefix(article.size());
    return name;
}
}

bool nameMatches(std::string_view returned, std::string_view requested) {
    const std::string a = text::lower(returned), b = text::lower(requested);
    if (a == b) return true;
    if (isLong(a) && isLong(b) && (holds(a, b) || holds(b, a))) return true;
    return withoutArticle(a) == withoutArticle(b);
}

const Json* bestMatch(const Json& results, std::string_view requested, std::string_view nameKey) {
    const Json::Array* all = results.asArray();
    if (!all || all->empty()) return nullptr;
    const std::string wanted = text::lower(requested);
    for (const Json& one : *all)
        if (const std::string* name = textIn(one, nameKey); name && text::lower(*name) == wanted) return &one;
    const std::string* first = textIn(all->front(), nameKey);
    return first && isLong(wanted) && holds(text::lower(*first), wanted) ? &all->front() : nullptr;
}
JL_COMPONENT_END
