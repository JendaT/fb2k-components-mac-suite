#pragma once
#include "common/Input.h"
JL_COMPONENT_BEGIN(simplaylist)

// The keys that lead to the search and back, and what they do step by step. A page that isn't selected is asked for from
// the shell (shared/jl_search_page.h), and its element looked for again a turn later.

// "Go to the search field" (unified-search design S37): what to do next, by whether the user can see a search in the
// window, and whether the shell has been asked for its page this time.
enum class SearchPageStep {
    FocusField,                                                    // the field, its text selected
    RequestPage,
    CoreSearch,                                                    // foobar2000's own search
};
constexpr SearchPageStep searchPageStep(bool hasSearchInWindow, bool pageRequested) {
    if (hasSearchInWindow) return SearchPageStep::FocusField;
    return pageRequested ? SearchPageStep::CoreSearch : SearchPageStep::RequestPage;
}

// Back to the results (S43), by whether a search in the window has its Show in the Browser and the user can see it.
enum class BackStep { Back, RequestPage, Nothing };
constexpr BackStep backStep(bool hasOwner, bool ownerShows, bool pageRequested) {
    if (!hasOwner) return BackStep::Nothing;
    if (ownerShows) return BackStep::Back;
    return pageRequested ? BackStep::Nothing : BackStep::RequestPage;
}

// Whether a navigation may go through a search (S43, K6): the user can see a Browser, or the search is on a hidden page,
// which the shell can bring up. One whose page was asked for in vain counts again once the user has seen it.
struct SearchPlace { bool inVisibleWindow = false, hidden = false, pageUnanswered = false; };
// Whether pageUnanswered counts at all. Ask the search for it only then: one the user sees forgets it as it answers.
constexpr bool asksForPageAnswer(const SearchPlace& place, bool browserVisible) { return place.inVisibleWindow && !browserVisible && place.hidden; }
constexpr bool searchReachable(const SearchPlace& place, bool browserVisible) {
    return asksForPageAnswer(place, browserVisible) ? !place.pageUnanswered : place.inVisibleWindow && browserVisible;
}

// ---- The keys, all as they are without their modifiers

inline bool isDeleteKey(const KeyInput& k, bool forward) { return k.key == Key::Backspace || (forward && k.key == Key::Delete); }   // with any modifiers
inline bool isBackToResultsKey(const KeyInput& k) { return isDeleteKey(k, false) && !k.repeat; }
inline bool isFKeyWith(const KeyInput& k, unsigned modifiers) { return k.key == Key::Character && k.modifiers == modifiers && (k.text == "f" || k.text == "F"); }
inline bool isSearchFieldKey(const KeyInput& k) { return isFKeyWith(k, ModPrimary); }              // selects the field's text
inline bool isSearchPageKey(const KeyInput& k) { return isFKeyWith(k, ModPrimary | ModShift); }
JL_COMPONENT_END
