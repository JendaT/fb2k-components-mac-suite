//
//  PatternWarningsTests.cpp
//  foo_simplaylist_mac
//
//  The typo line under a pattern field (Core/PatternWarnings.h, p9-design P9-3): each of the 12 typos gives its
//  correction; matching ignores case; several hits come out in the table's fixed order whatever their order in the
//  pattern; empty and clean patterns give no warning; near misses that aren't typos give none. Pure C++, compiled
//  standalone; run by Scripts/build.sh.
//

#include "../src/Core/PatternWarnings.h"
#include "TestHarness.h"

#include <iterator>
#include <string>

using namespace simplaylist;

namespace {

const std::string kLead = "Unknown field \xE2\x80\x94 did you mean: ";
const std::string kArrow = " \xE2\x86\x92 ";

std::string hit(const PatternTypo &entry) {
    return std::string(entry.typo) + kArrow + entry.correction;
}

std::string upper(std::string text) {
    for (char &c : text) {
        if (c >= 'a' && c <= 'z') c = static_cast<char>(c - 'a' + 'A');
    }
    return text;
}

}  // namespace

int main() {
    g_context = "the table";
    CHECK_EQ(std::size(kPatternTypos), 12, "12 typos");
    for (const PatternTypo &entry : kPatternTypos) {
        const std::string typo = entry.typo;
        CHECK(typo.size() > 2 && typo.front() == '%' && typo.back() == '%', "each typo is a %field%");
        CHECK(upper(typo) != typo, "each typo has letters");
        bool lowercase = true;
        for (char c : typo) lowercase = lowercase && !(c >= 'A' && c <= 'Z');
        CHECK(lowercase, "each typo is written in lowercase, as matched");
    }

    g_context = "each typo";
    for (const PatternTypo &entry : kPatternTypos) {
        CHECK(patternTypoWarning(entry.typo) == kLead + hit(entry), entry.typo);
        CHECK(patternTypoWarning(std::string("[") + entry.typo + " - ][%album%]") == kLead + hit(entry),
              "inside a longer pattern");
    }
    CHECK(patternTypoWarning("%year%") == "Unknown field \xE2\x80\x94 did you mean: %year% \xE2\x86\x92 %date%",
          "the exact text, as the page showed it");

    g_context = "case";
    for (const PatternTypo &entry : kPatternTypos) {
        CHECK(patternTypoWarning(upper(entry.typo)) == kLead + hit(entry), "upper case matches, named in lowercase");
    }
    CHECK(patternTypoWarning("%AlbumArtist%") == kLead + hit(kPatternTypos[0]), "mixed case");
    CHECK(patternTypoWarning("Caf\xC3\xA9 %YEAR%") == kLead + "%year%" + kArrow + "%date%",
          "text outside ASCII is left as it is");

    g_context = "several hits";
    {
        const std::string both = kLead + hit(kPatternTypos[0]) + ", " + hit(kPatternTypos[9]);
        CHECK(patternTypoWarning("%year% %albumartist%") == both, "in the table's order, not the pattern's");
        CHECK(patternTypoWarning("%albumartist% %year%") == both, "the same either way round");
        std::string all;
        std::string expected;
        for (auto it = std::rbegin(kPatternTypos); it != std::rend(kPatternTypos); ++it) all += it->typo;
        for (const PatternTypo &entry : kPatternTypos) {
            if (!expected.empty()) expected += ", ";
            expected += hit(entry);
        }
        CHECK(patternTypoWarning(all) == kLead + expected, "all 12, back to front in the pattern, in table order");
        CHECK(patternTypoWarning("%year%%year%") == kLead + "%year%" + kArrow + "%date%", "a typo twice is named once");
    }

    g_context = "no warning";
    CHECK(patternTypoWarning("").empty(), "empty pattern");
    for (const char *clean : {"[%album artist% - ][%album%]", "[Disc %discnumber%]", "%tracknumber%", "%date%",
                              "%totaltracks%", "%totaldiscs%", "$if2(%album artist%,%artist%)",
                              "['['%date%']' ][%album%]", "%album artist% - %date% - %album% - %discnumber% - %tracknumber%",
                              "year", "%years%", "%my_year%", "albumartist"}) {
        CHECK(patternTypoWarning(clean).empty(), clean);
    }

    g_context = "near misses name only themselves";
    CHECK(patternTypoWarning("%albumartists%") == kLead + hit(kPatternTypos[2]), "%albumartists% isn't %albumartist%");
    CHECK(patternTypoWarning("%trackno.%") == kLead + hit(kPatternTypos[5]), "%trackno.% isn't %trackno%");
    CHECK(patternTypoWarning("%discno.%") == kLead + hit(kPatternTypos[8]), "%discno.% isn't %discno%");

    TEST_MAIN_END();
}
