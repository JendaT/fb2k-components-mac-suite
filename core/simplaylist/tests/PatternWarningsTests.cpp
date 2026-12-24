//
//  PatternWarningsTests.cpp
//  foo_simplaylist_mac
//
//  The line under a pattern field and the row under it (core/simplaylist/PatternWarnings.h, p9-design P9-3, P9-Q, P11-2): each of
//  the 9 typos gives its correction; matching ignores case; several hits come out in the table's fixed order whatever
//  their order in the pattern; empty and clean patterns give no warning; near misses that aren't typos give none. The
//  notes (P9-Q, D306, D356): %albumartist%, %albumartists% and %year% read tags of their own names, so they give no
//  "Unknown field" warning but a note naming the tag each reads and foobar2000's own field, stating the trade-off and
//  recommending neither (the album artist notes: no artist but the album whole, or the artist but such an album split
//  unless the group pattern groups by album); one note, the first in the table's order, also next to a typo; a sort
//  pattern gets only %year%'s. D306's pattern gives the note. The typo fix (P11-2): the first typo in table order,
//  replaced wherever it stands in any case, the rest of the pattern byte for byte, the other typos kept for the next
//  click, so fixing until no button is left clears every warning; the button's title names the correction. Pure C++,
//  compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/ConfigDefaults.h"
#include "simplaylist/PatternWarnings.h"
#include "TestHarness.h"

#include <cstring>
#include <iterator>
#include <string>

using namespace jl::simplaylist;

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

    g_context = "the notes (P9-Q, D356)";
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
        CHECK(!patternTypoFix(field).typo, "and has nothing to replace");
        CHECK(patternFieldNote(field) == note, entry.field);
        CHECK(patternFieldNote(upper(field)) == note, "upper case matches");
        CHECK(patternFieldNote("[" + field + " - ][%album%]") == note, "inside a longer pattern");
        CHECK(note.find(field) == 0, "the note starts with the field it is about");
        const std::string tag = upper(field.substr(1, field.size() - 2));
        CHECK(note.find("reads only a" + std::string(tag[0] == 'A' ? "n " : " ") + tag + " tag") != std::string::npos,
              "it names the only tag the field reads");
        CHECK(note.find("%album artist%") != std::string::npos || note.find("%date%") != std::string::npos,
              "and foobar2000's own field");
        CHECK(note.find("Unknown") == std::string::npos && note.find("unknown") == std::string::npos, "never unknown");
        // D356: a trade-off, no advice either way.
        for (const char *advice :
             {"use ", "Use ", "instead", "should", "recommend", "better", "prefer", "try ", "Try "}) {
            CHECK(note.find(advice) == std::string::npos, advice);
        }
        bool ascii = true;
        for (unsigned char c : note) ascii = ascii && c >= 0x20 && c < 0x7F;
        CHECK(ascii, "plain ASCII, no emoji");
        CHECK(note.size() <= 260, "short: the page checks it shows whole in its row");
        CHECK(entry.sorting == (field == "%year%"), "only the year note holds for a sort pattern");
        CHECK((patternFieldNote(field, PatternUse::Sorting) == note) == entry.sorting,
              "a sort pattern gets only those");
    }
    for (const char *field : {"%albumartist%", "%albumartists%"}) {
        g_context = field;
        const std::string note = noteFor(field).note;
        CHECK(note.find("without one, no artist shows but the album stays one group") != std::string::npos,
              "its side: no artist without the tag, but the album whole");
        CHECK(note.find("%album artist% falls back to each track's artist") != std::string::npos,
              "%album artist%'s fallback");
        CHECK(note.find("splits an album whose tracks credit different artists") != std::string::npos,
              "which splits an album whose tracks credit different artists");
        CHECK(note.find("unless the group pattern groups by album") != std::string::npos,
              "unless the group pattern does");
    }
    g_context = "the notes in full";
    CHECK(patternFieldNote("%albumartist%") ==
              "%albumartist% reads only an ALBUMARTIST tag: without one, no artist shows but the album stays one "
              "group. %album artist% falls back to each track's artist, which splits an album whose tracks credit "
              "different artists unless the group pattern groups by album.",
          "the album artist note, in full");
    CHECK(patternFieldNote("%year%") ==
              "%year% reads only a YEAR tag, so it's empty on files without one. %date% reads the file's date, which "
              "may be a full date rather than a year.",
          "the year note, in full");
    CHECK(patternFieldNote("").empty(), "empty pattern");
    CHECK(patternFieldNote("", PatternUse::Sorting).empty(), "empty sort pattern");

    g_context = "D306's pattern";
    CHECK(patternTypoWarning("[%albumartist% - ] [%album%]").empty(), "no Unknown field warning");
    CHECK(patternFieldNote("[%albumartist% - ] [%album%]") == noteFor("%albumartist%").note, "the album artist note");

    g_context = "one note, the table's first";
    CHECK(patternFieldNote("%year% %albumartist%") == noteFor("%albumartist%").note, "in the table's order");
    CHECK(patternFieldNote("%albumartists% %year%") == noteFor("%albumartists%").note, "the first that matches");
    CHECK(patternFieldNote("%year%%year%") == noteFor("%year%").note, "a field twice gives its note once");
    CHECK(patternFieldNote("%album_artist% %year%") == noteFor("%year%").note, "beside a typo");
    CHECK(patternTypoWarning("%album_artist% %year%") == kLead + hit(kPatternTypos[0]), "whose warning names it alone");

    g_context = "a sort pattern's note";
    CHECK(patternFieldNote("%albumartist% - %year% - %album%", PatternUse::Sorting) == noteFor("%year%").note,
          "the album artist note passed over");
    CHECK(patternFieldNote("%albumartist% - %album%", PatternUse::Sorting).empty(), "none without %year%");
    CHECK(patternFieldNote(simplaylist_config::kDefaultLibrarySelectionSortPattern, PatternUse::Sorting).empty(),
          "none for the default");

    g_context = "the typo fix (P11-2)";
    for (const PatternTypo &entry : kPatternTypos) {
        const PatternTypoFix alone = patternTypoFix(entry.typo);
        CHECK(alone.typo == &entry && alone.fixed == entry.correction, entry.typo);
        const PatternTypoFix inside = patternTypoFix(std::string("[") + entry.typo + " - ][%album%]");
        CHECK(inside.typo == &entry && inside.fixed == std::string("[") + entry.correction + " - ][%album%]",
              "inside a longer pattern, the rest kept");
        CHECK(patternTypoWarning(inside.fixed).empty(), "and no warning left");
        const PatternTypoFix upperCase = patternTypoFix("Caf\xC3\xA9 " + upper(entry.typo) + " [%Album%]");
        CHECK(upperCase.typo == &entry &&
                  upperCase.fixed == std::string("Caf\xC3\xA9 ") + entry.correction + " [%Album%]",
              "in upper case, replaced by foobar2000's name; text outside ASCII and other case kept");
        CHECK(patternTypoFixTitle(entry) == std::string("Replace with ") + entry.correction, "its title");
    }
    CHECK(patternTypoFixTitle(kPatternTypos[1]) == "Replace with %tracknumber%", "the title as the brief writes it");
    CHECK(!patternTypoFix("").typo && patternTypoFix("").fixed.empty(), "nothing for an empty pattern");
    CHECK(!patternTypoFix("[%album artist% - ][%album%]").typo, "nothing for a clean one");
    CHECK(!patternTypoFix("%albumartist%").typo, "nothing for a noted field");
    CHECK(patternTypoFix("%TrackNo%. %trackno% / %TRACKNO%").fixed == "%tracknumber%. %tracknumber% / %tracknumber%",
          "every place, any case");
    CHECK(patternTypoFix("%trackno.%").fixed == "%tracknumber%", "a near miss is its own typo");
    {
        const PatternTypoFix first = patternTypoFix("%total_tracks% %album_artist%");
        CHECK(first.typo == &kPatternTypos[0] && first.fixed == "%total_tracks% %album artist%",
              "several: the first in the table's order, the other kept");
        CHECK(patternTypoWarning(first.fixed) == kLead + hit(kPatternTypos[7]), "its warning still shows");
        const PatternTypoFix second = patternTypoFix(first.fixed);
        CHECK(second.typo == &kPatternTypos[7] && second.fixed == "%totaltracks% %album artist%", "the next click");
    }
    {
        // Every typo, back to front: fixing until no button is left clears every warning, one typo a click.
        std::string pattern;
        for (auto it = std::rbegin(kPatternTypos); it != std::rend(kPatternTypos); ++it) pattern += it->typo;
        int clicks = 0;
        for (PatternTypoFix fix = patternTypoFix(pattern); fix.typo && clicks < 20; fix = patternTypoFix(pattern)) {
            pattern = fix.fixed;
            clicks++;
        }
        CHECK_EQ(clicks, 9, "nine clicks");
        CHECK(patternTypoWarning(pattern).empty(), "no warning left");
        CHECK(pattern == "%totaldiscs%%totaltracks%%discnumber%%discnumber%%discnumber%%tracknumber%%tracknumber%"
                         "%tracknumber%%album artist%",
              "each replaced where it stood");
    }
    {
        // Overlapping places: the left one first; the warning then sees the one the replacement leaves, and the next
        // click takes it.
        const PatternTypoFix once = patternTypoFix("%trackno%trackno%");
        CHECK(once.fixed == "%tracknumber%trackno%", "left to right, no overlap");
        CHECK(patternTypoFix(once.fixed).fixed == "%tracknumber%tracknumber%", "and the next");
    }

    TEST_MAIN_END();
}
