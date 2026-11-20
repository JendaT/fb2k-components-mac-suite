//
//  PatternWarningsTests.cpp
//  foo_simplaylist_mac
//
//  The line under a pattern field (Core/PatternWarnings.h, p9-design P9-3, P9-Q): each of the 9 typos gives its
//  correction; matching ignores case; several hits come out in the table's fixed order whatever their order in the
//  pattern; empty and clean patterns give no warning; near misses that aren't typos give none. The notes (P9-Q, D306):
//  %albumartist%, %albumartists% and %year% read tags of their own names, so they give no "Unknown field" warning but a
//  note naming the tag each reads and what foobar2000's own field does; one note, the first in the table's order, also
//  next to a typo. D306's pattern gives the note. Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../src/Core/PatternWarnings.h"
#include "TestHarness.h"

#include <cstring>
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

bool lowercaseField(const std::string &field) {
    if (field.size() <= 2 || field.front() != '%' || field.back() != '%' || upper(field) == field) return false;
    for (char c : field) {
        if (c >= 'A' && c <= 'Z') return false;
    }
    return true;
}

const PatternNote &noteFor(const char *field) {
    for (const PatternNote &entry : kPatternNotes) {
        if (std::strcmp(entry.field, field) == 0) return entry;
    }
    return kPatternNotes[0];
}

}  // namespace

int main() {
    g_context = "the table";
    CHECK_EQ(std::size(kPatternTypos), 9, "9 typos");
    for (const PatternTypo &entry : kPatternTypos) {
        CHECK(lowercaseField(entry.typo), "each typo is a %field% with letters, written in lowercase, as matched");
    }

    g_context = "each typo";
    for (const PatternTypo &entry : kPatternTypos) {
        CHECK(patternTypoWarning(entry.typo) == kLead + hit(entry), entry.typo);
        CHECK(patternTypoWarning(std::string("[") + entry.typo + " - ][%album%]") == kLead + hit(entry),
              "inside a longer pattern");
        CHECK(patternFieldNote(entry.typo).empty(), "a typo has no note");
    }
    CHECK(patternTypoWarning("%trackno%") ==
              "Unknown field \xE2\x80\x94 did you mean: %trackno% \xE2\x86\x92 %tracknumber%",
          "the exact text, as the page shows it");

    g_context = "case";
    for (const PatternTypo &entry : kPatternTypos) {
        CHECK(patternTypoWarning(upper(entry.typo)) == kLead + hit(entry), "upper case matches, named in lowercase");
    }
    CHECK(patternTypoWarning("%Album_Artist%") == kLead + hit(kPatternTypos[0]), "mixed case");
    CHECK(patternTypoWarning("Caf\xC3\xA9 %DISCNO%") == kLead + "%discno%" + kArrow + "%discnumber%",
          "text outside ASCII is left as it is");

    g_context = "several hits";
    {
        const std::string both = kLead + hit(kPatternTypos[0]) + ", " + hit(kPatternTypos[7]);
        CHECK(patternTypoWarning("%total_tracks% %album_artist%") == both, "in the table's order, not the pattern's");
        CHECK(patternTypoWarning("%album_artist% %total_tracks%") == both, "the same either way round");
        std::string all;
        std::string expected;
        for (auto it = std::rbegin(kPatternTypos); it != std::rend(kPatternTypos); ++it) all += it->typo;
        for (const PatternTypo &entry : kPatternTypos) {
            if (!expected.empty()) expected += ", ";
            expected += hit(entry);
        }
        CHECK(patternTypoWarning(all) == kLead + expected, "all 9, back to front in the pattern, in table order");
        CHECK(patternTypoWarning("%discno%%discno%") == kLead + "%discno%" + kArrow + "%discnumber%",
              "a typo twice is named once");
    }

    g_context = "no warning";
    CHECK(patternTypoWarning("").empty(), "empty pattern");
    for (const char *clean : {"[%album artist% - ][%album%]", "[Disc %discnumber%]", "%tracknumber%", "%date%",
                              "%totaltracks%", "%totaldiscs%", "$if2(%album artist%,%artist%)",
                              "['['%date%']' ][%album%]", "%album artist% - %date% - %album% - %discnumber% - %tracknumber%",
                              "year", "%years%", "%my_year%", "albumartist"}) {
        CHECK(patternTypoWarning(clean).empty(), clean);
        CHECK(patternFieldNote(clean).empty(), "and no note");
    }

    g_context = "near misses name only themselves";
    CHECK(patternTypoWarning("%trackno.%") == kLead + hit(kPatternTypos[3]), "%trackno.% isn't %trackno%");
    CHECK(patternTypoWarning("%discno.%") == kLead + hit(kPatternTypos[6]), "%discno.% isn't %discno%");
    CHECK(patternFieldNote("%albumartists%") == noteFor("%albumartists%").note, "%albumartists% isn't %albumartist%");

    g_context = "the notes (P9-Q)";
    CHECK_EQ(std::size(kPatternNotes), 3, "3 notes");
    const char *const noted[] = {"%albumartist%", "%albumartists%", "%year%"};
    for (size_t i = 0; i < std::size(noted) && i < std::size(kPatternNotes); i++) {
        CHECK(std::strcmp(kPatternNotes[i].field, noted[i]) == 0, noted[i]);
    }
    for (const PatternNote &entry : kPatternNotes) {
        const std::string field = entry.field;
        const std::string note = entry.note;
        CHECK(lowercaseField(field), "each field is a %field% with letters, written in lowercase, as matched");
        for (const PatternTypo &typo : kPatternTypos) CHECK(field != typo.typo, "a field is a note or a typo, not both");
        CHECK(patternTypoWarning(field).empty(), "a noted field is no unknown field");
        CHECK(patternFieldNote(field) == note, entry.field);
        CHECK(patternFieldNote(upper(field)) == note, "upper case matches");
        CHECK(patternFieldNote("[" + field + " - ][%album%]") == note, "inside a longer pattern");
        CHECK(note.find(field) == 0, "the note starts with the field it is about");
        const std::string tag = upper(field.substr(1, field.size() - 2));
        CHECK(note.find(" " + tag + " tag") != std::string::npos, "it names the tag the field reads");
        CHECK(note.find("%album artist%") != std::string::npos || note.find("%date%") != std::string::npos,
              "and foobar2000's own field");
        CHECK(note.find("Unknown") == std::string::npos && note.find("unknown") == std::string::npos, "never unknown");
        bool ascii = true;
        for (unsigned char c : note) ascii = ascii && c >= 0x20 && c < 0x7F;
        CHECK(ascii, "plain ASCII, no emoji");
        CHECK(note.size() <= 90, "short: two lines of a pattern's line");
    }
    CHECK(patternFieldNote("%albumartist%") ==
              "%albumartist% reads only an ALBUMARTIST tag; %album artist% falls back to the artist.",
          "the album artist note, in full");
    CHECK(patternFieldNote("%year%") == "%year% reads only a YEAR tag; foobar2000 keeps a track's date in %date%.",
          "the year note, in full");
    CHECK(patternFieldNote("").empty(), "empty pattern");

    g_context = "D306's pattern";
    CHECK(patternTypoWarning("[%albumartist% - ] [%album%]").empty(), "no Unknown field warning");
    CHECK(patternFieldNote("[%albumartist% - ] [%album%]") == noteFor("%albumartist%").note, "the album artist note");

    g_context = "one note, the table's first";
    CHECK(patternFieldNote("%year% %albumartist%") == noteFor("%albumartist%").note, "in the table's order");
    CHECK(patternFieldNote("%albumartists% %year%") == noteFor("%albumartists%").note, "the first that matches");
    CHECK(patternFieldNote("%year%%year%") == noteFor("%year%").note, "a field twice gives its note once");
    CHECK(patternFieldNote("%album_artist% %year%") == noteFor("%year%").note, "beside a typo");
    CHECK(patternTypoWarning("%album_artist% %year%") == kLead + hit(kPatternTypos[0]), "whose warning names it alone");

    TEST_MAIN_END();
}
