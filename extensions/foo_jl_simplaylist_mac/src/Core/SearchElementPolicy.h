//
//  SearchElementPolicy.h
//  foo_simplaylist_mac
//
//  The jl_search element's pure rules:
//  - The layout name it answers to (unified-search design 2.1, U1-2). An exact, case-sensitive compare with jl_search,
//    the compare JLMatchesLayoutName makes for SimPlaylist's own names, and no aliases: an alias could never be dropped
//    later.
//  - When the results show, covering the Browser (U3-1 D6, D8): resultsShown, and the dismissed text it reads.
//
//  Header-only, no SDK and no Foundation. Tested by Tests/SearchElementPolicyTests.cpp; compiled as plain C++ by
//  Scripts/check_sdk_free.sh.
//

#pragma once

#include <cstring>
#include <string>
#include <string_view>

inline constexpr const char *kSearchElementName = "jl_search";

inline bool searchElementMatches(const char *name) {
    return name != nullptr && std::strcmp(name, kSearchElementName) == 0;
}

// Whether the results show, and with an embedded Browser cover it (U3-1 D6, D8): the field holds text (normalized, as
// the sources get it), not the text whose results were dismissed, the focus is in the field or the results, and there is
// something to show (SearchSession's hasSomethingToShow: a row, a placeholder, or Show all with its count). Return
// dismisses its text at every outcome (shown, no matches, failed; Browsing's prompt isn't one), so the Browser shows
// what the Show put there; the next edit that changes the text brings the results back.
inline bool resultsShown(bool focusInFieldOrResults, std::string_view normalizedText, std::string_view dismissedText,
                         bool hasSomethingToShow) {
    return !normalizedText.empty() && normalizedText != dismissedText && focusInFieldOrResults && hasSomethingToShow;
}

// The dismissed text after an edit: kept while the text is still it (a trailing space), cleared once it differs, so
// typing the same text again later shows its results.
inline std::string dismissedAfterEdit(const std::string &dismissed, std::string_view normalizedText) {
    return normalizedText == dismissed ? dismissed : std::string();
}
