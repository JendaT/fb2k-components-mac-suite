//
//  PatternWarnings.h
//  foo_simplaylist_mac
//
//  The line under a pattern field in Preferences (p9-design P9-3, P9-Q): field names people commonly mistype, which
//  format to nothing, each with the name foobar2000 knows; and, apart from those, a note on a field that reads a tag of
//  its own name. Only these known typos are flagged, never "unknown" fields, as custom tags are valid in foobar2000.
//  The 9 typos sit in a fixed array, so several hits come out in its order (before P9-3 they followed NSDictionary
//  order).
//
//  The notes (P9-Q, D306): %albumartist%, %albumartists% and %year% were typos until P9-Q, called "Unknown field", but
//  each reads a tag of that name that taggers and players use: ALBUMARTIST is what many taggers write for the album
//  artist, ALBUMARTISTS a list of the album's artists that Picard can write and Kodi reads, and YEAR a year some write
//  instead of DATE. So each gets a note saying what it reads and what foobar2000's own field does: %album artist% falls
//  back to the artist when a track has no album artist tag, and foobar2000 keeps a track's date in %date%. A note is
//  informational: the page shows it in the hint colour, where a typo warning shows in orange and wins. The other typos
//  stay: underscored or shortened spellings of foobar2000's names that no common tagger writes. Whether foobar2000 on
//  the Mac shows a file's ALBUMARTIST tag as ALBUMARTIST or as ALBUM ARTIST (it remaps some fields on reading) is
//  unverified; each note holds either way, since it says which name the field reads.
//
//  Matching ignores ASCII case: the pattern is lowercased byte by byte (A-Z only), which matches what NSString's
//  lowercaseString found for every typo, all ASCII, except through letters outside ASCII that lowercase into ASCII (the
//  Kelvin sign, say).
//
//  Pure C++: no SDK, no Foundation. Tested by Tests/PatternWarningsTests.cpp; Tests/SimPlaylistPrefsPageTests.mm checks
//  each note shows whole in every pattern line of the page.
//

#pragma once

#include <string>
#include <string_view>

namespace simplaylist {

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
    const char *note;   // what it reads, and what foobar2000's own field does
};

// In the order the first match is looked for. Each is short enough for two lines of the page's narrowest pattern line
// (UI/SimPlaylistPrefsPage.mm reserves a third if a font needs it).
inline constexpr PatternNote kPatternNotes[] = {
    {"%albumartist%", "%albumartist% reads only an ALBUMARTIST tag; %album artist% falls back to the artist."},
    {"%albumartists%", "%albumartists% reads only an ALBUMARTISTS tag; %album artist% falls back to the artist."},
    {"%year%", "%year% reads only a YEAR tag; foobar2000 keeps a track's date in %date%."},
};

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

// The note of the first field in kPatternNotes' order that the pattern holds; empty when it holds none. Only one: each
// note fills the two lines the page gives a pattern's line, and a second would be cut.
inline std::string patternFieldNote(std::string_view pattern) {
    if (pattern.empty()) return {};
    const std::string lower = patternLowercasedAscii(pattern);
    for (const PatternNote &entry : kPatternNotes) {
        if (lower.find(entry.field) != std::string::npos) return entry.note;
    }
    return {};
}

}  // namespace simplaylist
