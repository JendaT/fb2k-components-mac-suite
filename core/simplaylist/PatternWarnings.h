//
//  PatternWarnings.h
//  foo_simplaylist_mac
//
//  The line under a pattern field in Preferences and the row under it (p9-design P9-3, P9-Q, P11-2): field names people
//  commonly mistype, which format to nothing, each with the name foobar2000 knows and a fix that replaces it; and,
//  apart from those, a note on a field that reads a tag of its own name. Only these known typos are flagged, never
//  "unknown" fields, as custom tags are valid in foobar2000. The 9 typos sit in a fixed array, so several hits come out
//  in its order (before P9-3 they followed NSDictionary order).
//
//  The notes (P9-Q, D306, D356): %albumartist%, %albumartists% and %year% were typos until P9-Q, called "Unknown
//  field", but each reads a tag of that name that taggers and players use: ALBUMARTIST is what many taggers write for
//  the album artist, ALBUMARTISTS a list of the album's artists that Picard can write and Kodi reads, and YEAR a year
//  some write instead of DATE. Each note states a trade-off and recommends nothing (D356): the user's album with no
//  ALBUMARTIST tags and guest artists on some tracks stays one group under [%albumartist% - ][%album%] and splits into
//  a group per artist credit under [%album artist% - ][%album%], since %album artist% falls back to each track's own
//  artist. So the album artist notes say both sides: no artist shown but the album whole, or the artist shown but such
//  an album split unless the group pattern groups by album. The page shows a note in a row of its own under the
//  preview, after an info symbol (P11-2); a typo warning shows in the line in orange instead of the preview, with a
//  button that replaces the typo (patternTypoFix). The album artist notes speak of what a pattern shows and groups, so
//  only a note marked for sorting (%year%'s) shows under the library sort field. The other typos stay: underscored or
//  shortened spellings of foobar2000's names that no common tagger writes. Whether foobar2000 on the Mac shows a file's
//  ALBUMARTIST tag as ALBUMARTIST or as ALBUM ARTIST (it remaps some fields on reading) is unverified; each note holds
//  either way, since it says which name the field reads.
//
//  Matching ignores ASCII case: the pattern is lowercased byte by byte (A-Z only), which matches what NSString's
//  lowercaseString found for every typo, all ASCII, except through letters outside ASCII that lowercase into ASCII (the
//  Kelvin sign, say).
//
//  Pure C++: no SDK, no Foundation. Tested by tests/PatternWarningsTests.cpp; Tests/SimPlaylistPrefsPageTests.mm checks
//  each note shows whole in the row under every pattern field, and each typo warning in every pattern line.
//

#pragma once

#include "common/Base.h"

#include <string>
#include <string_view>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

struct PatternTypo {
    const char *typo;        // lowercase, as matched
    const char *correction;  // the field foobar2000 knows
};

// In the order a warning lists them.
inline constexpr PatternTypo kPatternTypos[] = {
    {"%album_artist%", "%album artist%"},
    {"%trackno%", "%tracknumber%"},
    {"%track_number%", "%tracknumber%"},
    {"%trackno.%", "%tracknumber%"},
    {"%discno%", "%discnumber%"},
    {"%disc_number%", "%discnumber%"},
    {"%discno.%", "%discnumber%"},
    {"%total_tracks%", "%totaltracks%"},
    {"%total_discs%", "%totaldiscs%"},
};

struct PatternNote {
    const char *field;  // lowercase, as matched: a field that reads a tag of its own name
    const char *note;   // the trade-off between it and foobar2000's own field, recommending neither
    bool sorting;       // true when the note also holds for a sort pattern (the library sort field shows only these)
};

// In the order the first match is looked for.
inline constexpr PatternNote kPatternNotes[] = {
    {"%albumartist%",
     "%albumartist% reads only an ALBUMARTIST tag: without one, no artist shows but the album stays one group. "
     "%album artist% falls back to each track's artist, which splits an album whose tracks credit different artists "
     "unless the group pattern groups by album.",
     false},
    {"%albumartists%",
     "%albumartists% reads only an ALBUMARTISTS tag: without one, no artist shows but the album stays one group. "
     "%album artist% falls back to each track's artist, which splits an album whose tracks credit different artists "
     "unless the group pattern groups by album.",
     false},
    {"%year%",
     "%year% reads only a YEAR tag, so it's empty on files without one. %date% reads the file's date, which may be a "
     "full date rather than a year.",
     true},
};

// Where a pattern is used: a pattern the page shows and groups by (header, group, subgroup), or a sort pattern.
enum class PatternUse { Grouping, Sorting };

// The pattern with A-Z lowercased, as the tables are matched.
inline std::string patternLowercasedAscii(std::string_view pattern) {
    std::string lower(pattern);
    for (char &c : lower) {
        if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
    }
    return lower;
}

// "Unknown field — did you mean: <typo> → <correction>, ..." for every typo the pattern holds, in kPatternTypos' order;
// empty when it holds none (an empty pattern included).
inline std::string patternTypoWarning(std::string_view pattern) {
    if (pattern.empty()) return {};
    const std::string lower = patternLowercasedAscii(pattern);
    std::string hits;
    for (const PatternTypo &entry : kPatternTypos) {
        if (lower.find(entry.typo) == std::string::npos) continue;
        if (!hits.empty()) hits += ", ";
        hits += entry.typo;
        hits += " \xE2\x86\x92 ";  // →
        hits += entry.correction;
    }
    if (hits.empty()) return {};
    return "Unknown field \xE2\x80\x94 did you mean: " + hits;  // —
}

// The note of the first field in kPatternNotes' order that the pattern holds, of those that hold for its use; empty
// when it holds none. Only one: the page's row under a pattern shows one note.
inline std::string patternFieldNote(std::string_view pattern, PatternUse use = PatternUse::Grouping) {
    if (pattern.empty()) return {};
    const std::string lower = patternLowercasedAscii(pattern);
    for (const PatternNote &entry : kPatternNotes) {
        if (use == PatternUse::Sorting && !entry.sorting) continue;
        if (lower.find(entry.field) != std::string::npos) return entry.note;
    }
    return {};
}

// The replace button under a typo warning (P11-2): the first typo in kPatternTypos' order that the pattern holds, and
// the pattern with every place it holds that typo, in any ASCII case, replaced by the correction, left to right,
// without overlaps. A pattern with more typos keeps the others, so the warning and a button for the next one stay. typo
// is null and fixed empty when the pattern holds none.
struct PatternTypoFix {
    const PatternTypo *typo = nullptr;
    std::string fixed;
};

inline PatternTypoFix patternTypoFix(std::string_view pattern) {
    PatternTypoFix fix;
    if (pattern.empty()) return fix;
    // Lowercasing A-Z keeps every byte where it is, so a place found in the lowercased pattern is the same place in it.
    const std::string lower = patternLowercasedAscii(pattern);
    for (const PatternTypo &entry : kPatternTypos) {
        if (lower.find(entry.typo) == std::string::npos) continue;
        const std::string_view typo(entry.typo);
        std::string fixed;
        size_t from = 0;
        for (size_t at = lower.find(typo); at != std::string::npos; at = lower.find(typo, from)) {
            fixed.append(pattern.substr(from, at - from));
            fixed += entry.correction;
            from = at + typo.size();
        }
        fixed.append(pattern.substr(from));
        fix.typo = &entry;
        fix.fixed = std::move(fixed);
        return fix;
    }
    return fix;
}

// The replace button's title: "Replace with " and the correction.
inline constexpr const char *kPatternTypoFixPrefix = "Replace with ";

inline std::string patternTypoFixTitle(const PatternTypo &typo) {
    return std::string(kPatternTypoFixPrefix) + typo.correction;
}

JL_COMPONENT_END
