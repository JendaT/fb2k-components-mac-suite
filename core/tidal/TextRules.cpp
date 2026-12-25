//
//  TextRules.cpp
//

#include "tidal/TextRules.h"

#include "tidal/CharacterSets.h"

JL_COMPONENT_BEGIN(tidal)

char32_t readCharacter(std::string_view s, std::size_t &at) {
    const auto byte = [&](std::size_t i) { return static_cast<unsigned char>(i < s.size() ? s[i] : 0); };
    const unsigned char lead = byte(at);
    const std::size_t length = lead < 0x80 ? 1 : lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : lead >= 0xC2 ? 2 : 0;
    if (length <= 1) {
        ++at;
        return length ? lead : 0xFFFD;
    }
    char32_t c = lead & (0x7Fu >> length);
    for (std::size_t i = 1; i < length; ++i) {
        if ((byte(at + i) & 0xC0) != 0x80) {
            ++at;
            return 0xFFFD;
        }
        c = (c << 6) | (byte(at + i) & 0x3Fu);
    }
    at += length;
    return c;
}

std::string_view withoutByteOrderMark(std::string_view s) {
    constexpr std::string_view mark = "\xEF\xBB\xBF";
    return s.starts_with(mark) ? s.substr(mark.size()) : s;
}

bool containsText(std::string_view s, std::string_view needle) {
    return text::find(s, needle, 0).has_value();
}

bool beginsWith(std::string_view s, std::string_view prefix, unsigned flags) {
    const auto match = text::find(s, prefix, flags);
    return match && match->at == 0;
}

std::vector<std::string_view> splitText(std::string_view s, std::string_view separator) {
    std::vector<std::string_view> parts;
    std::size_t at = 0;
    while (const auto match = text::find(s, separator, 0, at)) {
        parts.push_back(s.substr(at, match->at - at));
        at = match->at + match->length;
    }
    parts.push_back(s.substr(at));
    return parts;
}

std::string replaceText(std::string_view s, std::string_view from, std::string_view to) {
    std::string out;
    std::size_t at = 0;
    while (const auto match = text::find(s, from, 0, at)) {
        out += s.substr(at, match->at - at);
        out += to;
        at = match->at + match->length;
    }
    return out += s.substr(at);
}

int compareText(std::string_view a, std::string_view b) {
    return text::normalize(a, text::Form::Decomposed).compare(text::normalize(b, text::Form::Decomposed));
}

bool isPatternSpace(char32_t c) { return c != 0x200B && text::isWhitespace(c, text::TrimSet::WhitespaceAndNewlines); }

std::string_view trimPatternSpace(std::string_view s) {
    while (!s.empty()) {
        std::size_t last = s.size() - 1;
        while (last > 0 && (s[last] & 0xC0) == 0x80) --last;
        std::size_t next = last;
        if (!isPatternSpace(readCharacter(s, next))) break;
        s = s.substr(0, last);
    }
    return s;
}

std::string collapseSpaces(std::string_view s) {
    std::string out;
    bool wordEnded = false;
    for (std::size_t at = 0; at < s.size();) {
        const std::size_t start = at;
        if (text::isWhitespace(readCharacter(s, at), text::TrimSet::WhitespaceAndNewlines)) {
            wordEnded = !out.empty();
            continue;
        }
        if (wordEnded) out += ' ';
        wordEnded = false;
        out += s.substr(start, at - start);
    }
    return out;
}

std::string cutUtf16(std::string_view s, std::size_t units) {
    const auto wide = text::toUtf16(s);
    if (!wide || wide->size() <= units) return std::string(s);
    return text::fromUtf16(std::u16string_view(*wide).substr(0, units));
}

std::string capitalized(std::string_view s) {
    std::string out;
    bool inWord = false;
    for (std::size_t at = 0; at < s.size();) {
        const std::size_t start = at;
        const char32_t c = readCharacter(s, at);
        const std::string_view character = s.substr(start, at - start);
        const std::string lower = text::lower(character);
        std::string upper = text::upper(character);
        std::size_t first = 0;
        readCharacter(upper, first);
        upper = upper.substr(0, first) + text::lower(std::string_view(upper).substr(first));   // "Ss" for a sharp s
        out += inWord ? lower : upper;
        // These neither end a word nor begin one.
        const bool isIgnored = c < 0x80 ? std::string_view("':^`").find(static_cast<char>(c)) != std::string_view::npos
                                        : isControl(c) || c == 0x2019;
        if (!isIgnored) inWord = lower != character || upper != character;
    }
    return out;
}

JL_COMPONENT_END
