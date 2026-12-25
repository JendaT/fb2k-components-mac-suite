//
//  TagTextsTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for TagTexts: which of a field's values a track's links and Local's table go by. Run by Scripts/build.sh.
//

#include "simplaylist/TagTexts.h"
#include "TestHarness.h"

using namespace jl::simplaylist;
using Values = std::vector<std::string>;

int main() {
    g_context = "the texts";
    const TagTexts none = tagTextsFrom({}, {}, {});
    CHECK(none.date.empty() && none.bpm.empty() && none.genres.empty(), "no fields");
    CHECK(tagTextsFrom({"2001-02-03"}, {}, {}).date == "2001-02-03", "one date");
    CHECK(tagTextsFrom({"unknown", "1999", "2001"}, {}, {}).date == "1999", "the first with a year");
    CHECK(tagTextsFrom({"unknown", "?"}, {}, {}).date == "unknown", "none with a year: the first");
    CHECK(tagTextsFrom({"", "?"}, {}, {}).date.empty(), "the first, though it's empty");
    CHECK(tagTextsFrom({"", "2001"}, {}, {}).date == "2001", "a year after an empty one");
    CHECK(tagTextsFrom({}, {"128", "64"}, {}).bpm == "128", "the first BPM");
    CHECK(tagTextsFrom({}, {"", "64"}, {}).bpm.empty(), "even an empty one");
    CHECK((tagTextsFrom({}, {}, {"House; Techno", "", "Dub"}).genres == Values{"House; Techno", "", "Dub"}), "every genre value, as stored");

    g_context = "the facts";
    const auto key = [](const std::string &genre) { return "<" + genre + ">"; };
    const TagFacts empty = tagFactsOf(none, key);
    CHECK(empty.year == 0 && empty.bpm == 0 && empty.genreKeys.empty(), "of no texts");
    const TagFacts facts = tagFactsOf(tagTextsFrom({"3.2.2001"}, {"127.98"}, {"House", "Dub"}), key);
    CHECK_EQ(facts.year, 2001, "the date's year");
    CHECK_EQ(facts.bpm, 128, "the whole BPM");
    CHECK((facts.genreKeys == Values{"<House>", "<Dub>"}), "a key for each genre, in their order");
    TEST_MAIN_END();
}
