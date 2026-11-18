//
//  PatternWarnings.h
//  foo_simplaylist_mac
//
//  The typo line under a pattern field in Preferences (p9-design P9-3): field names people commonly mistype, which
//  format to nothing, each with the name foobar2000 knows. Only these known typos are flagged, never "unknown" fields,
//  as custom tags are valid in foobar2000. The 12 typos sit in a fixed array, so several hits come out in its order
//  (before P9-3 they followed NSDictionary order). UI/SimPlaylistPreferences.mm's +warningForPattern: wraps this.
//
//  Matching ignores ASCII case: the pattern is lowercased byte by byte (A-Z only), which matches what NSString's
//  lowercaseString found for every typo, all ASCII, except through letters outside ASCII that lowercase into ASCII (the
//  Kelvin sign, say).
//
//  Pure C++: no SDK, no Foundation. Tested by Tests/PatternWarningsTests.cpp.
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
    {"%albumartist%", "%album artist%"},
    {"%album_artist%", "%album artist%"},
    {"%albumartists%", "%album artist%"},
    {"%trackno%", "%tracknumber%"},
    {"%track_number%", "%tracknumber%"},
    {"%trackno.%", "%tracknumber%"},
    {"%discno%", "%discnumber%"},
    {"%disc_number%", "%discnumber%"},
    {"%discno.%", "%discnumber%"},
    {"%year%", "%date%"},
    {"%total_tracks%", "%totaltracks%"},
    {"%total_discs%", "%totaldiscs%"},
};

// "Unknown field — did you mean: <typo> → <correction>, ..." for every typo the pattern holds, in kPatternTypos' order;
// empty when it holds none (an empty pattern included).
inline std::string patternTypoWarning(std::string_view pattern) {
    if (pattern.empty()) return {};
    std::string lower(pattern);
    for (char &c : lower) {
        if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
    }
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

}  // namespace simplaylist
