//
//  CharacterSets.cpp
//

#include "tidal/CharacterSets.h"

#include "tidal/CharacterSetTables.h"
#include "tidal/TextRules.h"
#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

static bool contains(std::span<const CharacterRange> ranges, char32_t c) {
    const auto after = std::upper_bound(ranges.begin(), ranges.end(), c,
                                        [](char32_t value, const CharacterRange &range) { return value < range.first; });
    return after != ranges.begin() && c <= std::prev(after)->last;
}

bool isControl(char32_t c) {
    return c < 0x7F ? c < 0x20 : contains(kControl, c);
}

bool isAlphanumeric(char32_t c) {
    return contains(kAlphanumeric, c);
}

static bool isInWord(char32_t c) {
    return contains(kWordOnly, c) || (contains(kAlphanumeric, c) && !contains(kNotInWords, c));
}

bool isWordBoundary(std::string_view s, std::size_t at) {
    bool after = false;
    if (at < s.size()) {
        std::size_t next = at;
        const char32_t c = readCharacter(s, next);
        if (contains(kAttached, c)) return false;
        after = isInWord(c);
    }
    bool before = false;
    while (at > 0) {
        do { --at; } while (at > 0 && (s[at] & 0xC0) == 0x80);
        std::size_t next = at;
        const char32_t c = readCharacter(s, next);
        if (contains(kAttached, c)) continue;
        before = isInWord(c);
        break;
    }
    return before != after;
}

JL_COMPONENT_END
