//
//  TrackMatcher.cpp
//

#include "tidal/TrackMatcher.h"

#include "common/Text.h"
#include "tidal/CharacterSets.h"
#include "tidal/TextRules.h"
#include <algorithm>
#include <cmath>
#include <limits>

JL_COMPONENT_BEGIN(tidal)

// Case, diacritics and width folded, typographic quotes and square brackets
// unified, whitespace collapsed: tags and catalogue spell the same words with
// different bytes often enough that a literal compare misses real matches.
static std::string normalized(std::string_view s) {
    std::string folded = text::fold(s, text::FoldCase | text::FoldDiacritics | text::FoldWidth);
    static constexpr std::pair<std::string_view, std::string_view> unify[] = {
        {"\xE2\x80\x98", "'"}, {"\xE2\x80\x99", "'"}, {"\xE2\x80\x9C", "\""}, {"\xE2\x80\x9D", "\""}, {"[", "("}, {"]", ")"},
    };
    for (const auto &[from, to] : unify) {
        if (folded.find(from) != std::string::npos) folded = replaceText(folded, from, to);
    }
    return collapseSpaces(folded);
}

std::optional<std::string> normalizedIsrc(std::string_view isrc) {
    std::string kept;
    for (std::size_t at = 0; at < isrc.size();) {
        const std::size_t start = at;
        const char32_t c = readCharacter(isrc, at);
        if (c < 0x10000 && isAlphanumeric(c)) kept += isrc.substr(start, at - start);
    }
    const std::string code = text::upper(kept);
    // CC-XXX-YY-NNNNN: country, registrant, year, designation.
    if (code.size() != 12) return std::nullopt;
    for (std::size_t i = 0; i < code.size(); ++i) {
        const bool isLetter = code[i] >= 'A' && code[i] <= 'Z', isDigit = code[i] >= '0' && code[i] <= '9';
        if (!(i < 5 && isLetter) && !(i >= 2 && isDigit)) return std::nullopt;
    }
    return code;
}

// The length of the separator between two artists that begins at `at`, or 0. U+0001 is one too.
static std::size_t separatorLength(std::string_view s, std::size_t at) {
    if (at < s.size() && std::string_view(";,/&\x01").find(s[at]) != std::string_view::npos) return 1;
    for (const std::string_view word : {"feat", "featuring", "ft", "vs", "x"}) {
        const std::size_t end = at + word.size();
        if (!s.substr(at).starts_with(word) || !isWordBoundary(s, at) || !isWordBoundary(s, end)) continue;
        const bool isAbbreviation = word != "featuring" && word != "x";
        return word.size() + (isAbbreviation && s.substr(end).starts_with('.') ? 1 : 0);
    }
    return 0;
}

std::vector<std::string> artistNames(std::span<const std::string> tagValues) {
    std::vector<std::string> names;
    const auto add = [&](std::string name) {
        if (!name.empty() && std::ranges::find(names, name) == names.end()) names.push_back(std::move(name));
    };
    for (const std::string &value : tagValues) {
        const std::string whole = normalized(value);
        add(whole);
        std::size_t start = 0;
        for (std::size_t at = 0; at < whole.size();) {
            const std::size_t length = separatorLength(whole, at);
            if (length == 0) {
                ++at;
                continue;
            }
            add(normalized(std::string_view(whole).substr(start, at - start)));
            start = at += length;
        }
        add(normalized(std::string_view(whole).substr(start)));
    }
    return names;
}

static std::string_view trimPatternSpace(std::string_view s) {
    // \s has no U+200B, which Foundation's whitespace has.
    while (!s.empty()) {
        std::size_t last = s.size() - 1;
        while (last > 0 && (s[last] & 0xC0) == 0x80) --last;
        std::size_t next = last;
        const char32_t c = readCharacter(s, next);
        if (c == 0x200B || !text::isWhitespace(c, text::TrimSet::WhitespaceAndNewlines)) break;
        s = s.substr(0, last);
    }
    return s;
}

// The title without a "(...)" or "[...]" at its end, or as it is.
static std::string_view withoutTrailingGroup(std::string_view title) {
    const std::string_view s = trimPatternSpace(title);
    if (s.empty() || (s.back() != ')' && s.back() != ']')) return title;
    const std::size_t open = s.find_last_of("()[]", s.size() - 2);
    if (s.size() < 2 || open == std::string_view::npos || (s[open] != '(' && s[open] != '[')) return title;
    return trimPatternSpace(s.substr(0, open));
}

std::string searchQuery(std::string_view artist, std::string_view title) {
    std::string_view bare = title;
    for (;;) {
        const std::string_view next = withoutTrailingGroup(bare);
        if (next.size() == bare.size()) break;
        bare = next;
    }
    if (bare.empty()) bare = title;
    const std::string query = std::string(artist) + " " + std::string(bare);
    return std::string(text::trim(query, text::TrimSet::Whitespace));
}

std::optional<std::size_t> bestMatch(std::span<const Track *const> candidates, std::span<const std::string> artists,
                                     std::string_view title, double seconds) {
    if (!(seconds > 0) || title.empty() || artists.empty()) return std::nullopt;
    const std::string wanted = normalized(title);
    const auto isLocalArtist = [&](const std::string &name) {
        return std::ranges::find(artists, normalized(name)) != artists.end();
    };

    std::optional<std::size_t> best;
    double bestDifference = std::numeric_limits<double>::infinity();
    for (std::size_t i = 0; i < candidates.size(); ++i) {
        const Track &track = *candidates[i];
        const double difference = std::fabs(static_cast<double>(track.duration) - seconds);
        if (track.duration <= 0 || difference > kMatchLengthTolerance || difference >= bestDifference) continue;

        const bool isShared = track.allArtists.empty() ? track.artist && isLocalArtist(*track.artist)
                                                       : std::ranges::any_of(track.allArtists, isLocalArtist);
        if (!isShared) continue;

        bool isSameTitle = normalized(track.title) == wanted;
        if (!isSameTitle && track.version && !track.version->empty()) {
            isSameTitle = normalized(track.title + " (" + *track.version + ")") == wanted;
        }
        if (!isSameTitle) continue;
        best = i;
        bestDifference = difference;
    }
    return best;
}

std::optional<std::string> cacheKey(std::string_view trackId, std::string_view isrc, std::span<const std::string> artists,
                                    std::string_view title, double seconds) {
    if (!trackId.empty()) return "id:" + std::string(trackId);
    if (const auto code = normalizedIsrc(isrc)) return "isrc:" + *code;
    const std::string name = normalized(title);
    if (artists.empty() || name.empty() || !(seconds > 0)) return std::nullopt;
    return "search:" + text::join(artists, ";") + "\t" + name + "\t" + std::to_string(std::llround(seconds));
}

std::string keyName(std::string_view key, std::string_view scale) {
    if (key.empty() || key == "UNKNOWN") return {};
    std::string tonic(key);
    if (tonic.ends_with("Sharp")) tonic.replace(tonic.size() - 5, 5, "#");
    else if (tonic.ends_with("Flat")) tonic.replace(tonic.size() - 4, 4, "b");
    if (scale.empty() || scale == "UNKNOWN" || scale == "MAJOR") return tonic;
    if (scale == "MINOR") return tonic + "m";
    return tonic + " " + capitalized(text::replaceAll(scale, "_", " "));
}

JL_COMPONENT_END
