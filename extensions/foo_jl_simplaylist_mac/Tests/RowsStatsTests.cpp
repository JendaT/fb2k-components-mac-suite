//
//  RowsStatsTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for RowsStats.h: which string of a Rows row is which statistic, and how each is read. Compiled standalone
//  (no SDK, no Foundation); gating phase of Scripts/build.sh.
//

#include "../src/Core/RowsStats.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace simplaylist;

int main() {
    {
        g_context = "layout";
        CHECK_EQ(kRowsTextCount, 10, "ten strings");
        CHECK(kRowsTextTitle == 0 && kRowsTextArtist == 1 && kRowsTextLength == 2, "the first three are what they always were");
        CHECK(kRowsTextAlbum == 3 && kRowsTextRating == 4 && kRowsTextLastPlayed == 5, "then the ones Three Lines draws");
        CHECK(kRowsTextPlayCount == 6 && kRowsTextSkipCount == 7 && kRowsTextLoved == 8 && kRowsTextNow == 9, "then the data");
    }

    {
        g_context = "parseCount";
        CHECK_EQ(parseCount(""), 0, "none");
        CHECK_EQ(parseCount("0"), 0, "never played");
        CHECK_EQ(parseCount("17"), 17, "a number");
        CHECK_EQ(parseCount("  42 "), 42, "spaces");
        CHECK_EQ(parseCount("12 plays"), 12, "the leading digits");
        CHECK_EQ(parseCount("abc"), 0, "not a number");
        CHECK_EQ(parseCount("-5"), 0, "a sign isn't a digit");
        CHECK_EQ(parseCount("99999999999999999999"), 1000000000, "a huge number is capped");
    }

    {
        g_context = "parseLoved";
        CHECK(parseLoved("1") && parseLoved(" 1 "), "1 is loved");
        CHECK(!parseLoved("") && !parseLoved("0") && !parseLoved("11") && !parseLoved("yes"), "anything else is not");
    }

    {
        g_context = "parseRowsStats";
        const std::vector<std::string> full = {"Title", "Artist", "3:49", "Album", "4", "2026-09-17", "37", "2", "1", "2026-12-12 10:00:00"};
        const RowsStats s = parseRowsStats(full);
        CHECK_EQ(s.rating, 4, "rating");
        CHECK_EQ(s.playCount, 37, "play count");
        CHECK_EQ(s.skipCount, 2, "skip count");
        CHECK(s.loved, "loved");
        CHECK(s.lastPlayed == "2026-09-17", "last played");
        CHECK(s.now == "2026-12-12 10:00:00", "now");

        const std::vector<std::string> blank(kRowsTextCount, "");
        const RowsStats none = parseRowsStats(blank);
        CHECK(none.rating == 0 && none.playCount == 0 && none.skipCount == 0 && !none.loved && none.lastPlayed.empty() && none.now.empty(),
              "a track with no statistics");

        const std::vector<std::string> old = {"Title", "Artist", "3:49"};
        const RowsStats shortList = parseRowsStats(old);
        CHECK(shortList.rating == 0 && shortList.playCount == 0 && !shortList.loved, "a list of the first three reads the rest as none");
        CHECK(parseRowsStats({}).lastPlayed.empty(), "an empty list");

        std::vector<std::string> hundred = full;
        hundred[kRowsTextRating] = "80";
        CHECK_EQ(parseRowsStats(hundred).rating, 4, "a 0-100 rating reads as stars");
    }

    TEST_MAIN_END();
}
