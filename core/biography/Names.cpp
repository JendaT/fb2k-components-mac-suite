#include "biography/Names.h"
#include "common/Text.h"
#include <algorithm>
#include <array>
JL_COMPONENT_BEGIN(biography)
namespace {
// Unicode's punctuation in the scripts that names are written in, the signs that stand in for an apostrophe, and what can't be
// seen. Not the signs that are said, such as "$" and "+". No character above U+FFFF is among them.
bool isPunctuation(char16_t c) {
    if (c < 0x80) return std::u16string_view(u"!\"#%&'()*,-./:;?@[\\]_`{}").find(c) != std::u16string_view::npos;
    constexpr std::pair<char16_t, char16_t> ranges[] = {
        {0x00A1, 0x00A1}, {0x00A7, 0x00A7}, {0x00AB, 0x00AB}, {0x00AD, 0x00AD}, {0x00B4, 0x00B4}, {0x00B6, 0x00B7}, {0x00BB, 0x00BB}, {0x00BF, 0x00BF},
        {0x02B9, 0x02BF}, {0x02C8, 0x02C8}, {0x037E, 0x037E}, {0x0387, 0x0387}, {0x055A, 0x055F}, {0x0589, 0x058A}, {0x05BE, 0x05BE}, {0x05F3, 0x05F4},
        {0x060C, 0x060D}, {0x061B, 0x061F}, {0x066A, 0x066D}, {0x06D4, 0x06D4}, {0x0964, 0x0965}, {0x2000, 0x2043}, {0x2045, 0x2051}, {0x2053, 0x206F},
        {0x2212, 0x2212}, {0x3000, 0x3003}, {0x3008, 0x3011}, {0x3014, 0x301F}, {0x3030, 0x3030}, {0x303D, 0x303D}, {0x30A0, 0x30A0}, {0x30FB, 0x30FB},
        {0xFE00, 0xFE0F}, {0xFE10, 0xFE19}, {0xFE30, 0xFE61}, {0xFEFF, 0xFEFF}};
    return std::ranges::any_of(ranges, [c](const auto& r) { return c >= r.first && c <= r.second; });
}

// Only in Latin, Greek, Cyrillic, Hebrew and Arabic. Elsewhere they tell letters apart: "\u30CF" and "\u30D0" are ha and ba.
bool marksAreLeftOut(std::string_view character) {
    const auto units = text::toUtf16(character);
    return units && !units->empty() && ((*units)[0] < 0x0900 || ((*units)[0] >= 0x1E00 && (*units)[0] < 0x2000));
}

std::string folded(std::string_view name) {
    const std::string level = text::normalize(text::fold(name, text::FoldCase | text::FoldWidth), text::Form::Composed);
    std::string out;
    for (std::size_t i = 0; i < level.size();) {
        const std::size_t next = text::nextCharacter(level, i);
        const std::string_view character = std::string_view(level).substr(i, next - i);
        out += marksAreLeftOut(character) ? text::fold(character, text::FoldDiacritics) : std::string(character);
        i = next;
    }
    return out;
}

std::string keyOfFolded(std::string_view name) {
    std::u16string spoken, signs;
    bool said = false;
    for (const char16_t c : text::toUtf16(text::replaceAll(name, "&", " and ")).value_or(std::u16string())) {
        if (text::isWhitespace(c, text::TrimSet::WhitespaceAndNewlines) || isPunctuation(c)) continue;
        spoken += c;
        said = said || c >= 0x80 || (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z');
    }
    if (said) return text::fromUtf16(spoken);
    for (const char16_t c : text::toUtf16(name).value_or(std::u16string()))
        if (!text::isWhitespace(c, text::TrimSet::WhitespaceAndNewlines)) signs += c;
    return signs.empty() ? std::string(name) : text::fromUtf16(signs);
}

std::string_view withoutArticle(std::string_view name) {
    name = text::trim(name);
    for (const std::string_view article : {"the ", "a ", "an "})
        if (name.starts_with(article)) return name.substr(article.size());
    return name;
}

bool isBlank(char c) { return c == ' ' || c == '\t'; }
bool isBracket(char c) { return c == '(' || c == ')' || c == '[' || c == ']'; }

// Cuts at these words, which stand alone and have something before them.
std::vector<std::string> cutAt(std::string_view credit, std::span<const std::string_view> words, std::string_view signs) {
    std::vector<std::string> parts;
    std::string part;
    const auto end = [&] {
        std::string_view rest = part;
        while (!rest.empty() && (isBlank(rest.front()) || rest.front() == '(' || rest.front() == '[')) rest.remove_prefix(1);
        while (!rest.empty() && isBlank(rest.back())) rest.remove_suffix(1);
        // The bracket that was opened before the word.
        while (!rest.empty() && ((rest.back() == ')' && rest.find('(') == rest.npos) || (rest.back() == ']' && rest.find('[') == rest.npos)
                                 || rest.back() == '(' || rest.back() == '[' || isBlank(rest.back()))) rest.remove_suffix(1);
        if (const std::string_view name = text::trim(rest); !name.empty()) parts.emplace_back(name);
        part.clear();
    };
    for (std::size_t i = 0; i < credit.size();) {
        if (signs.find(credit[i]) != signs.npos) { end(); ++i; continue; }
        if (i > 0 && (isBlank(credit[i - 1]) || isBracket(credit[i - 1])) && !(parts.empty() && text::trim(part).empty())) {
            const auto word = std::ranges::find_if(words, [&](std::string_view w) {
                return text::startsWithAsciiCase(credit.substr(i), w) && i + w.size() < credit.size() && isBlank(credit[i + w.size()]);
            });
            if (word != words.end()) { end(); i += word->size(); continue; }
        }
        part += credit[i++];
    }
    end();
    return parts;
}
}

std::string nameKey(std::string_view name) { return keyOfFolded(folded(name)); }

NameMatch matchNames(std::string_view returned, std::string_view asked) {
    const auto spelling = [](std::string_view s) { return text::normalize(text::trim(s), text::Form::Composed); };
    const std::string a = spelling(returned), b = spelling(asked);
    if (a.empty() || b.empty()) return NameMatch::None;
    if (a == b) return NameMatch::Exact;
    const std::string left = folded(a), right = folded(b);
    if (keyOfFolded(left) == keyOfFolded(right)) return NameMatch::Folded;
    return keyOfFolded(withoutArticle(left)) == keyOfFolded(withoutArticle(right)) ? NameMatch::WithoutArticle : NameMatch::None;
}

std::vector<std::string> creditParts(std::string_view credit) {
    constexpr std::string_view guests[] = {"feat.", "feat", "ft.", "ft", "featuring", "with"};
    constexpr std::string_view equals[] = {"&", "x", "vs.", "vs", "presents"};
    auto parts = cutAt(credit, guests, {});
    return parts.size() > 1 ? parts : cutAt(credit, equals, ",/;");
}

bool isNobody(std::string_view name) {
    const std::string key = nameKey(name);
    constexpr std::array<std::string_view, 4> keys = {"variousartists", "va", "various", "unknownartist"};
    return text::trim(name).empty() || std::ranges::find(keys, key) != keys.end() || (key == "unknown" && text::trim(name).starts_with('['));
}
JL_COMPONENT_END
