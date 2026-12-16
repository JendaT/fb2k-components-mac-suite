//
//  SearchFoldTests.mm
//  foo_simplaylist_mac
//
//  src/Core/SearchFold (unified-search design S30): ASCII lowered; diacritics removed in Latin scripts; full width made
//  half width; other scripts kept; a newline kept, so TextIndex's field boundary survives; invalid UTF-8 lowered as
//  ASCII with its other bytes kept; the empty text.
//

#include "../src/Core/SearchFold.h"
#include "TestHarness.h"

#include <string>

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
    TEST_MAIN_END();
}
