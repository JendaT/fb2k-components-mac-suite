#include "simplaylist/SearchKeys.h"
#include "common/tests/Check.h"
using namespace jl;
using namespace jl::simplaylist;

namespace {
KeyInput letter(const char* text, unsigned modifiers) { return {.key = Key::Character, .text = text, .modifiers = modifiers}; }
}

TEST(toTheSearch) {
    CHECK(searchPageStep(true, false) == SearchPageStep::FocusField && searchPageStep(true, true) == SearchPageStep::FocusField);
    CHECK(searchPageStep(false, false) == SearchPageStep::RequestPage);
    CHECK(searchPageStep(false, true) == SearchPageStep::CoreSearch);
}

TEST(back) {
    for (const bool asked : {false, true}) {
        CHECK(backStep(true, true, asked) == BackStep::Back);
        CHECK(backStep(false, false, asked) == BackStep::Nothing);
        CHECK(backStep(true, false, asked) == (asked ? BackStep::Nothing : BackStep::RequestPage));
    }
}

TEST(reachable) {
    CHECK(!searchReachable({}, true));
    CHECK(searchReachable({.inVisibleWindow = true}, true) && !searchReachable({.inVisibleWindow = true}, false));
    CHECK(searchReachable({.inVisibleWindow = true, .hidden = true}, false));
    CHECK(!searchReachable({.inVisibleWindow = true, .hidden = true, .pageUnanswered = true}, false));
    CHECK(searchReachable({.inVisibleWindow = true, .hidden = true, .pageUnanswered = true}, true));
    CHECK(!searchReachable({.hidden = true}, false));
    for (int i = 0; i < 8; ++i) {                                  // the page's answer changes nothing where it isn't asked for
        SearchPlace place{.inVisibleWindow = (i & 1) != 0, .hidden = (i & 2) != 0};
        const bool browser = (i & 4) != 0, without = searchReachable(place, browser);
        place.pageUnanswered = true;
        CHECK_EQ(asksForPageAnswer(place, browser), i == 3);
        CHECK_EQ(searchReachable(place, browser) != without, i == 3);
    }
}

TEST(theKeys) {
    const KeyInput backspace{.key = Key::Backspace, .modifiers = ModShift}, repeated{.key = Key::Backspace, .repeat = true}, forward{.key = Key::Delete};
    CHECK(isBackToResultsKey(backspace) && !isBackToResultsKey(repeated) && !isBackToResultsKey(forward) && !isBackToResultsKey(letter("a", 0)));
    CHECK(isDeleteKey(repeated, true) && isDeleteKey(forward, true) && !isDeleteKey(forward, false) && !isDeleteKey({}, true));

    for (const char* f : {"f", "F"}) CHECK(isSearchFieldKey(letter(f, ModPrimary)) && isSearchPageKey(letter(f, ModPrimary | ModShift)));
    for (const unsigned m : {0u, unsigned(ModShift), unsigned(ModPrimary | ModAlt), unsigned(ModPrimary | ModMacControl), unsigned(ModPrimary | ModShift | ModAlt)}) CHECK(!isSearchFieldKey(letter("f", m)) && !isSearchPageKey(letter("f", m)));
    CHECK(!isSearchFieldKey(letter("f", ModPrimary | ModShift)) && !isSearchPageKey(letter("f", ModPrimary)));
    CHECK(!isSearchFieldKey(letter("g", ModPrimary)) && !isSearchFieldKey(letter("", ModPrimary)));
}
