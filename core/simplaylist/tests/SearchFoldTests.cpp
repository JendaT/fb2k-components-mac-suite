//
//  SearchFoldTests.cpp
//  foo_simplaylist_mac
//
//  core/simplaylist/SearchFold (unified-search design S30): ASCII lowered; diacritics removed in Latin scripts; full width made
//  half width; other scripts kept; a newline kept, so TextIndex's field boundary survives; invalid UTF-8 lowered as
//  ASCII with its other bytes kept; the empty text.
//  And tagKey (S48), which says when two genres are the same.
//

#include "simplaylist/SearchFold.h"
#include "TestHarness.h"

#include <string>

using namespace jl::simplaylist;

namespace {

#define CHECK_FOLD(input, expected, what)                                                                         \
    do {                                                                                                          \
        const std::string chk_a = searchFold(input), chk_e = (expected);                                          \
        g_checks++;                                                                                               \
        if (chk_a != chk_e) {                                                                                     \
            g_failures++;                                                                                         \
            printf("FAIL %s:%d [%s] %s: got \"%s\", expected \"%s\"\n", __FILE__, __LINE__, g_context.c_str(),   \
                   what, chk_a.c_str(), chk_e.c_str());                                                           \
        }                                                                                                         \
    } while (0)

}  // namespace

int main() {
    g_context = "fold";
    CHECK_FOLD("John Coltrane", "john coltrane", "ASCII lowered");
    CHECK_FOLD("", "", "empty");
    CHECK_FOLD("Bj\xC3\xB6rk", "bjork", "o with diaeresis");
    CHECK_FOLD("Dvo\xC5\x99\xC3\xA1k", "dvorak", "Czech r with caron and a with acute");
    CHECK_FOLD("\xC3\x89T\xC3\x89", "ete", "capital E with acute");
    CHECK_FOLD("\xEF\xBC\xA1\xEF\xBC\xA2\xEF\xBC\xA3", "abc", "full width made half width");
    CHECK_FOLD("\xE5\xB7\x9D\xE4\xBA\x95", "\xE5\xB7\x9D\xE4\xBA\x95", "CJK kept");
    CHECK_FOLD("\xCE\x91\xCE\xB8\xCE\xAE\xCE\xBD\xCE\xB1", "\xCE\xB1\xCE\xB8\xCE\xB7\xCE\xBD\xCE\xB1",
               "Greek lowered, its accent removed");
    CHECK_FOLD("Caf\xC3\xA9\nNo\xC3\xABl", "cafe\nnoel", "a newline kept between fields");
    CHECK_FOLD(std::string("AB\xFF") + "C", std::string("ab\xFF") + "c", "invalid UTF-8 lowered as ASCII");

    g_context = "fold, bytes the host's tags have";
    CHECK_FOLD("\xA9 X", "\xEF\xBF\xBD x", "a copyright sign from Latin-1 reads as U+FFFD");
    CHECK_FOLD("A\xA9", "a\xEF\xBF\xBD", "at the end too");
    CHECK_FOLD("\xC3\x89\xA9", "e\xEF\xBF\xBD", "and after a whole character");
    CHECK_FOLD("\xA9\xFF", "\xA9\xFF", "not beside what's invalid anyway");
    CHECK_FOLD("\xEF\xBB\xBFX", "x", "a byte order mark in front goes");
    CHECK_FOLD("\xEF\xBB\xBF\xEF\xBB\xBFX", "\xEF\xBB\xBFx", "one of two");

    g_context = "tagKey";
    const auto same = [](const char *a, const char *b, const char *what) { CHECK(tagKey(a) == tagKey(b), what); };
    same("House", "hOUSE", "ASCII case");
    same("  Deep \t House ", "deep house", "white space");
    same("\xC3\x89lectro", "\xC3\xA9LECTRO", "case past ASCII");
    same("\xC3\xA9lectro", "e\xCC\x81lectro", "NFC and NFD");
    same("E\xCC\x81lectro", "\xC3\xA9lectro", "both at once");
    same("\xD0\xA0\xD0\xBE\xD0\xBA", "\xD1\x80\xD0\xBE\xD0\xBA", "Cyrillic case");
    CHECK(tagKey("\xC3\xA9lectro") != tagKey("electro"), "a diacritic tells them apart");
    CHECK(tagKey("Hip-Hop") != tagKey("Hip Hop"), "a hyphen does");
    CHECK(tagKey("Deep House") != tagKey("House"), "so does another word");
    CHECK(tagKey("House") == "house", "the key itself");
    CHECK(tagKey("AB\xFF") == "ab\xFF", "invalid UTF-8 lowered as ASCII");
    CHECK(tagKey("\xC3\x89\xA9") == "\xC3\xA9\xEF\xBF\xBD", "a copyright sign from Latin-1 reads as U+FFFD");
    CHECK(tagKey(" \t").empty(), "white space alone has none");
    TEST_MAIN_END();
}
