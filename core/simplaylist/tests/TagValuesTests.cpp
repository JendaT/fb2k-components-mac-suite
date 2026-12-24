//
//  TagValuesTests.cpp
//  foo_simplaylist_mac
//
//  core/simplaylist/TagValues.h (S48): which year a date is, which whole number a BPM is, what a typed bpm: finds, which genres a
//  tag's values are, and where each is in the drawn text.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/TagValues.h"
#include "TestHarness.h"

using namespace jl::simplaylist;

using namespace TagValues;

namespace {

using Values = std::vector<std::string>;

void testYear() {
    g_context = "yearOf";
    for (const char *date : {"2001", "2001-02", "2001-02-03", "2001-02-03T10:00", "20010203", "03.02.2001", "c. 2001", "2001?",
                             " 2001 ", "\xC2\xA9 2001", "\xFF" "2001"}) {
        CHECK_EQ(yearOf(date), 2001, date);
    }
    CHECK_EQ(yearOf("1999-2001"), 1999, "the first of two");
    CHECK_EQ(yearOf("0000 1987"), 1987, "one past a number that is none");
    CHECK_EQ(yearOf("20000229"), 2000, "a leap day");
    CHECK_EQ(yearOf("1000"), 1000, "the first year");
    CHECK_EQ(yearOf("2999"), 2999, "the last year");
    for (const char *date : {"", "0", "0000", "?", "98", "02-03", "0999", "3000", "20011", "200", "20011303", "20010230", "20010229",
                             "20010200", "200102030405", "unknown"}) {
        CHECK_EQ(yearOf(date), 0, date);
    }
}

void testBpm() {
    g_context = "bpmOf";
    for (const char *bpm : {"127.98", "128", "127,5", "128 BPM", "128bpm", " 128\t", "128.0", "128.49", "0128", "128."}) {
        CHECK_EQ(bpmOf(bpm), 128, bpm);
    }
    CHECK_EQ(bpmOf("127.49"), 127, "under a half");
    CHECK_EQ(bpmOf("0.5"), 1, "the least");
    CHECK_EQ(bpmOf("999.4"), 999, "the most");
    for (const char *bpm : {"", "0", "0.3", "?", "120/125", "999.5", "1000", "99999999999999999999", "-128", "BPM", "128 x", "12 8",
                            "1.2.3", ".5", "128 beats", "1e2", "\xFF"}) {
        CHECK_EQ(bpmOf(bpm), 0, bpm);
    }
}

void testRange() {
    g_context = "bpmRange";
    const auto is = [](const char *typed, int from, int to) {
        const BpmRange range = bpmRange(typed);
        CHECK(range.from == from && range.to == to, typed);
    };
    is("128", 128, 128);
    is("127.98", 128, 128);
    is("125-130", 125, 130);
    is("130-125", 125, 130);
    is("125\xE2\x80\x93" "130", 125, 130);
    is("124.6-130.4", 125, 130);
    is("125 - 130", 125, 130);
    is("125-", 125, 125);
    is("125\xE2\x80\x93", 125, 125);
    for (const char *typed : {"", "-", "-130", "x", "125-x", "125-130-135", "0", "0-130"}) {
        const BpmRange range = bpmRange(typed);
        CHECK(!range.holds(0) && !range.holds(1) && !range.holds(125) && !range.holds(130), typed);
    }
    CHECK(!BpmRange().holds(0) && !BpmRange().holds(1), "the default holds nothing");
    CHECK(bpmRange("125-130").holds(125) && bpmRange("125-130").holds(130), "both ends");
    CHECK(!bpmRange("125-130").holds(124) && !bpmRange("125-130").holds(131), "no more");
}

void testTrimmed() {
    g_context = "trimmed";
    CHECK(trimmed("  Deep \t\n House ") == "Deep House", "runs and ends");
    CHECK(trimmed("Deep\xC2\xA0House\xC2\xA0") == "Deep House", "a no-break space");
    CHECK(trimmed("House") == "House", "nothing to do");
    CHECK(trimmed(" \t ").empty(), "white space alone");
    CHECK(trimmed("\xC3\xA9\xC2") == "\xC3\xA9\xC2", "bytes that aren't UTF-8 kept");
}

void testGenres() {
    g_context = "genresOf";
    CHECK(genresOf({"House", "", " ", "Techno", "House"}) == Values({"House", "Techno", "House"}), "blank ones left out, repeats kept");
    CHECK(genresOf({"House; Techno", "Drum & Bass/Jungle"}) == Values({"House; Techno", "Drum & Bass/Jungle"}), "a value is one genre");
    CHECK(genresOf({" House "}) == Values({" House "}), "as stored");
}

void checkParts(const Values &values, const char *drawn, const std::vector<std::string> &expected, const char *what) {
    const std::vector<Part> found = parts(values, drawn);
    const Values genres = genresOf(values);
    CHECK_EQ(found.size(), expected.size(), what);
    for (size_t i = 0; i < found.size() && i < expected.size(); i++) {
        CHECK(std::string(drawn).substr(found[i].begin, found[i].length) == expected[i], what);
        CHECK_EQ(found[i].value, i, what);
        CHECK(genres[found[i].value] == expected[i], what);
    }
}

void testParts() {
    g_context = "parts";
    checkParts({"House"}, "House", {"House"}, "one");
    checkParts({"House", "Techno", "Dub"}, "House, Techno, Dub", {"House", "Techno", "Dub"}, "three");
    checkParts({"House", "House"}, "House, House", {"House", "House"}, "a repeat");
    checkParts({"Folk, World", "Country"}, "Folk, World, Country", {"Folk, World", "Country"}, "a value with the comma in it");
    checkParts({"House", "", "Dub"}, "House, , Dub", {"House", "Dub"}, "a blank one takes no part");
    checkParts({"\xC3\x89lectro", "Dub"}, "\xC3\x89lectro, Dub", {"\xC3\x89lectro", "Dub"}, "bytes past ASCII");
    checkParts({"\xFF", "Dub"}, "\xFF, Dub", {"\xFF", "Dub"}, "bytes that aren't UTF-8");
    const Values two = {"House", "Techno"};
    for (const char *other : {"", "?", "House", "House, ", "House; Techno", "House,Techno", "house, techno", "House, Techno ",
                              "House, Techno, Dub", "Techno, House"}) {
        CHECK(parts(two, other).empty(), other);
    }
    CHECK(parts({}, "").empty() && parts({}, "?").empty(), "no values");
    CHECK(parts({""}, "").empty(), "an empty value");
}

void testKindName() {
    g_context = "kindName";
    CHECK(std::string(kindName(Kind::Year)) == "year", "year");
    CHECK(std::string(kindName(Kind::Genre)) == "genre", "genre");
    CHECK(std::string(kindName(Kind::Bpm)) == "bpm", "bpm");
}

}  // namespace

int main() {
    testYear();
    testBpm();
    testRange();
    testTrimmed();
    testGenres();
    testParts();
    testKindName();
    TEST_MAIN_END();
}
