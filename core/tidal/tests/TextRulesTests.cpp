#include "tidal/TextRules.h"
#include "tidal/CharacterSets.h"
#include "common/tests/Check.h"

using namespace jl::tidal;
using Parts = std::vector<std::string_view>;

TEST(search) {
    CHECK(containsText("a/b", "/"));
    CHECK(!containsText("a/\xCC\x81" "b", "/"));  // a composed character isn't its first half
    CHECK(beginsWith("[Releases]", "["));
    CHECK(splitText("a//b", "/") == (Parts{"a", "", "b"}));
    CHECK(splitText("", "/") == Parts{""});
    CHECK_EQ(replaceText("a[b[", "[", "("), "a(b(");
}

TEST(shorten) {
    CHECK_EQ(cutUtf16("abc", 2), "ab");
    CHECK_EQ(cutUtf16("abc", 3), "abc");
    CHECK_EQ(cutUtf16("a\xF0\x9F\x8E\xB5", 2), "a\xEF\xBF\xBD");  // half a pair
    CHECK_EQ(cutUtf16("a\xF0\x9F\x8E\xB5", 3), "a\xF0\x9F\x8E\xB5");
    CHECK_EQ(collapseSpaces(" a \n\t b  "), "a b");
    CHECK_EQ(withoutByteOrderMark("\xEF\xBB\xBF" "a"), "a");
    CHECK_EQ(withoutByteOrderMark("a\xEF\xBB\xBF"), "a\xEF\xBB\xBF");
}

TEST(capitals) {
    CHECK_EQ(capitalized("HARMONIC MINOR"), "Harmonic Minor");
    CHECK_EQ(capitalized("o'neil x-y"), "O'neil X-Y");
    CHECK_EQ(capitalized("ab.cd"), "Ab.Cd");
    CHECK_EQ(capitalized("\xC3\x9F"), "Ss");
}

TEST(characterSets) {
    CHECK(isControl(0x1F));
    CHECK(isControl(0x7F));
    CHECK(isControl(0x200D));  // a format character counts
    CHECK(!isControl('a'));
    CHECK(isAlphanumeric('9'));
    CHECK(isAlphanumeric(0xE9));
    CHECK(!isAlphanumeric('-'));
    CHECK(isWordBoundary("a b", 1));
    CHECK(!isWordBoundary("ab", 1));
    CHECK(isWordBoundary("ab", 0));
}

TEST(order) {
    CHECK(compareText("TIDAL » A", "TIDAL » B") < 0);
    CHECK(compareText("a", "Z") > 0);
    CHECK(compareText("caf\u00E9", "cafe\u0301") == 0);
    CHECK(compareText("\u00E9", "f") < 0);
    CHECK(compareText("a", "ab") < 0);
    CHECK(compareText("\u1EC7", "e\u0302\u0323") == 0);   // in any order of the accents
    CHECK(compareText("e\u00EB", "\u00E9") < 0);   // compare: says greater
}
