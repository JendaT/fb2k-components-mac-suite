//
//  TagValues.h
//  foo_simplaylist_mac
//
//  How a track's date, genres and BPM are read (S48), for the links in the list, the search's table of them
//  (TrackFacets.h) and the typed bpm: prefix. Every rule about what these tags mean is here, so a change of one is a
//  change of this file:
//  - what counts as a year (yearOf);
//  - which genres a track's values are (genresOf), and where each is in the text a column draws (parts);
//  - which whole number a BPM is (bpmOf), and what a typed bpm: finds (bpmRange).
//  Two genres are the same when their keys are, which SearchFold.h's tagKey makes from trimmed().
//
//  Header-only, no SDK and no Foundation. Any thread. Tested by tests/TagValuesTests.cpp; compiled as plain C++ by
//  Scripts/check_sdk_free.sh.
//

#pragma once

#include "common/Base.h"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace TagValues {

enum class Kind { Year, Genre, Bpm };

// Where a link leads: the kind, and "2001", tagKey("House") or "128".
struct Ref {
    Kind kind = Kind::Year;
    std::string key;
};

// The origin's container kind, and the probe's word.
inline const char *kindName(Kind kind) {
    switch (kind) {
        case Kind::Year: return "year";
        case Kind::Genre: return "genre";
        case Kind::Bpm: return "bpm";
    }
    return "";
}

namespace detail {

inline bool isDigit(char c) { return c >= '0' && c <= '9'; }

// How many bytes of white space are at i: ASCII's one, a no-break space's two, else none.
inline size_t spaceAt(std::string_view text, size_t i) {
    const char c = text[i];
    if (c == ' ' || (c >= '\t' && c <= '\r')) return 1;
    return text.substr(i, 2) == "\xC2\xA0" ? 2 : 0;
}

inline int number(std::string_view digits) {
    int out = 0;
    for (char c : digits) out = out * 10 + (c - '0');
    return out;
}

inline bool isYear(int year) { return year >= 1000 && year <= 2999; }

inline bool isDate(int year, int month, int day) {
    if (!isYear(year) || month < 1 || month > 12 || day < 1) return false;
    constexpr int kDays[] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    const bool leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
    return day <= kDays[month - 1] + (month == 2 && leap ? 1 : 0);
}

}  // namespace detail

// White space off both ends, each run of it inside made one space.
inline std::string trimmed(std::string_view value) {
    std::string out;
    out.reserve(value.size());
    bool pending = false;
    for (size_t i = 0; i < value.size();) {
        if (const size_t space = detail::spaceAt(value, i)) {
            pending = !out.empty();
            i += space;
            continue;
        }
        if (pending) out += ' ';
        pending = false;
        out += value[i++];
    }
    return out;
}

// --- Year ---

// The first run of exactly four digits from 1000 to 2999, or of eight that is a date written YYYYMMDD. 0: none.
inline uint16_t yearOf(std::string_view date) {
    for (size_t i = 0; i < date.size();) {
        if (!detail::isDigit(date[i])) {
            i++;
            continue;
        }
        size_t end = i;
        while (end < date.size() && detail::isDigit(date[end])) end++;
        const std::string_view run = date.substr(i, end - i);
        if (run.size() == 4 || run.size() == 8) {
            const int year = detail::number(run.substr(0, 4));
            if (run.size() == 4 ? detail::isYear(year)
                                : detail::isDate(year, detail::number(run.substr(4, 2)), detail::number(run.substr(6, 2)))) {
                return (uint16_t)year;
            }
        }
        i = end;
    }
    return 0;
}

// --- BPM ---

// The whole number nearest to a plain number, a half rounded up, 1 to 999, with "BPM" after it or not. 0: none. Not
// strtod, whose decimal mark follows the locale.
inline uint16_t bpmOf(std::string_view bpm) {
    std::string text = trimmed(bpm);
    if (text.size() >= 3) {
        const auto is = [&](size_t fromEnd, char lower) { return (text[text.size() - fromEnd] | 0x20) == lower; };
        if (is(3, 'b') && is(2, 'p') && is(1, 'm')) text = trimmed(std::string_view(text).substr(0, text.size() - 3));
    }
    size_t i = 0;
    uint32_t whole = 0;
    for (; i < text.size() && detail::isDigit(text[i]); i++) whole = std::min<uint32_t>(whole * 10 + (uint32_t)(text[i] - '0'), 1000);
    if (i == 0) return 0;
    if (i < text.size()) {
        if (text[i] != '.' && text[i] != ',') return 0;
        const size_t fraction = ++i;
        for (; i < text.size(); i++) {
            if (!detail::isDigit(text[i])) return 0;
        }
        if (fraction < text.size() && text[fraction] >= '5') whole++;
    }
    return whole >= 1 && whole <= 999 ? (uint16_t)whole : 0;
}

// Whole BPMs, both ends in. The default holds nothing.
struct BpmRange {
    uint16_t from = 1, to = 0;
    bool holds(uint16_t bpm) const { return bpm != 0 && bpm >= from && bpm <= to; }
};

// What a typed bpm: finds: one BPM, or a range written with a hyphen or an en dash, its ends in either order. A range with
// no end yet (still being typed) is its start alone. Anything else finds nothing.
inline BpmRange bpmRange(std::string_view typed) {
    constexpr std::string_view kEnDash = "\xE2\x80\x93";
    size_t at = typed.find('-'), length = 1;
    if (const size_t dash = typed.find(kEnDash); dash < at) {
        at = dash;
        length = kEnDash.size();
    }
    const uint16_t from = bpmOf(typed.substr(0, at));
    if (from == 0) return {};
    if (at == std::string_view::npos) return {from, from};
    const std::string_view rest = typed.substr(at + length);
    if (trimmed(rest).empty()) return {from, from};
    const uint16_t to = bpmOf(rest);
    if (to == 0) return {};
    return {std::min(from, to), std::max(from, to)};
}

// --- Genres ---

// A track's genres, from its tag's values in their order: each value is one, as stored; one of white space alone is none.
inline std::vector<std::string> genresOf(const std::vector<std::string> &values) {
    std::vector<std::string> out;
    for (const std::string &value : values) {
        if (!trimmed(value).empty()) out.push_back(value);
    }
    return out;
}

// Where a genre is in the drawn text.
struct Part {
    size_t value = 0;             // its place in genresOf(values)
    size_t begin = 0, length = 0;  // UTF-8 bytes
};

// foobar2000 draws a field of several values with ", " between them. A drawn text that isn't that, byte for byte, has no
// parts: a column that shows something else gets no links rather than wrong ones.
inline std::vector<Part> parts(const std::vector<std::string> &values, std::string_view drawn) {
    constexpr std::string_view kBetween = ", ";
    std::vector<Part> out;
    size_t at = 0, genre = 0;
    for (size_t i = 0; i < values.size(); i++) {
        if (i > 0) {
            if (drawn.substr(at, kBetween.size()) != kBetween) return {};
            at += kBetween.size();
        }
        if (drawn.substr(at, values[i].size()) != values[i]) return {};
        if (!trimmed(values[i]).empty()) out.push_back(Part{genre++, at, values[i].size()});
        at += values[i].size();
    }
    if (at != drawn.size()) return {};
    return out;
}

}  // namespace TagValues
JL_COMPONENT_END
