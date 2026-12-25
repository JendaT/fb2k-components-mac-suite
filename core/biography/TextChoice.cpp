#include "biography/TextChoice.h"
#include "common/Text.h"
#include <algorithm>
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr std::size_t kLongIntroduction = 300;
constexpr std::string_view kLastResort = "en";

bool has(const std::vector<std::string>& all, std::string_view one) { return std::ranges::find(all, one) != all.end(); }

int rank(const ArtistText& t, const TextRules& rules) {
    using enum BiographySource;
    constexpr int kFirst = 0, kPoor = 4, kForeign = 5, kSeveral = 6;
    if (t.severalArtists) return kSeveral;
    const bool isFirst = t.source == (rules.first == Rules::TextFirst::LastFm ? LastFm : rules.first == Rules::TextFirst::AudioDb ? AudioDb : Wikipedia);
    if (t.source == LastFm) return isFirst ? kFirst : 2;           // always in English, and still before the short ones
    if (!has(rules.languages, t.language)) return kForeign;
    if (t.source == Wikipedia) return !rules.certain || !isLong(t.text) ? kPoor : isFirst ? kFirst : 1;
    return isFirst ? kFirst : 3;
}
}

bool isLong(std::string_view introduction) { return text::utf16Length(introduction) >= kLongIntroduction; }

std::vector<ArtistText> ordered(std::vector<ArtistText> texts, const TextRules& rules) {
    std::ranges::stable_sort(texts, {}, [&](const ArtistText& t) { return rank(t, rules); });
    return texts;
}

std::vector<std::string> readable(const std::vector<std::string>& there, const std::vector<std::string>& languages) {
    std::vector<std::string> out;
    for (const std::string& language : languages) if (has(there, language)) out.push_back(language);
    if (out.empty() && has(there, kLastResort)) out.emplace_back(kLastResort);
    return out;
}

std::vector<std::string> wikipediaLanguages(std::span<const std::string> system) {
    std::vector<std::string> out;
    for (const std::string& tag : system) {
        std::string language = text::lowerAscii(std::string_view(tag).substr(0, tag.find_first_of("-_")));
        if (language == "nb") language = "no";
        if (!language.empty() && !has(out, language)) out.push_back(std::move(language));
    }
    if (out.empty()) out.emplace_back(kLastResort);
    return out;
}
JL_COMPONENT_END
