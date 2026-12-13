//
//  RowsRatingTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for RowsRating.h: the rating a %rating% text says, what a click on a star sets, which star a click hits,
//  the stars as text, and which command of the host's Rating menu stands for a rating.
//  Compiled standalone (no SDK, no Foundation); gating phase of Scripts/build.sh.
//

#include "../src/Core/RowsRating.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace simplaylist;

int main() {
    {
        g_context = "parseRating";
        CHECK_EQ(parseRating(""), 0, "no rating");
        CHECK_EQ(parseRating("0"), 0, "zero");
        CHECK_EQ(parseRating("abc"), 0, "not a number");
        CHECK_EQ(parseRating("-3"), 0, "a sign isn't a digit");
        for (int stars = 1; stars <= 5; stars++) CHECK_EQ(parseRating(std::to_string(stars)), stars, "1 to 5 as they stand");
        CHECK_EQ(parseRating(" 4 "), 4, "spaces around");
        CHECK_EQ(parseRating("4/5"), 4, "the leading number");
        CHECK_EQ(parseRating("6"), 1, "above 5 reads as a 0-100 scale: 6 is a fifth of a star, kept at one");
        CHECK_EQ(parseRating("20"), 1, "20 is one star");
        CHECK_EQ(parseRating("50"), 3, "50 rounds to 3");
        CHECK_EQ(parseRating("80"), 4, "80 is four");
        CHECK_EQ(parseRating("100"), 5, "100 is five");
        CHECK_EQ(parseRating("255"), 5, "past 100 stays at five");
        CHECK_EQ(parseRating("99999999999999999999"), 5, "a huge number stays at five");
    }

    {
        g_context = "ratingAfterClick";
        CHECK_EQ(ratingAfterClick(0, 3), 3, "a click on a star rates it");
        CHECK_EQ(ratingAfterClick(5, 2), 2, "lowers it");
        CHECK_EQ(ratingAfterClick(2, 5), 5, "raises it");
        CHECK_EQ(ratingAfterClick(3, 3), 0, "the rating's own star clears it");
        CHECK_EQ(ratingAfterClick(0, 0), 0, "no star hit leaves it");
        CHECK_EQ(ratingAfterClick(4, 6), 4, "a star out of range leaves it");
    }

    {
        g_context = "starAtX";
        // Five cells of 10, from x 100.
        CHECK_EQ(starAtX(99.9, 100, 10), 0, "left of the stars");
        CHECK_EQ(starAtX(100, 100, 10), 1, "the first star's left edge");
        CHECK_EQ(starAtX(109.9, 100, 10), 1, "its right end");
        CHECK_EQ(starAtX(110, 100, 10), 2, "the second");
        CHECK_EQ(starAtX(145, 100, 10), 5, "the fifth");
        CHECK_EQ(starAtX(149.9, 100, 10), 5, "its right end");
        CHECK_EQ(starAtX(150, 100, 10), 0, "right of the stars");
        CHECK_EQ(starAtX(120, 100, 0), 0, "no cell width");
    }

    {
        g_context = "starsText";
        const std::string solid = "\xE2\x98\x85", hollow = "\xE2\x98\x86";
        CHECK(starsText(0) == hollow + hollow + hollow + hollow + hollow, "none: five hollow");
        CHECK(starsText(3) == solid + solid + solid + hollow + hollow, "three filled");
        CHECK(starsText(5) == solid + solid + solid + solid + solid, "five filled");
        CHECK(starsText(9) == starsText(5) && starsText(-2) == starsText(0), "clamped");
    }

    {
        g_context = "ratingMenuItem";
        const std::vector<std::string> numbers = {"<not set>", "1", "2", "3", "4", "5"};
        CHECK(ratingMenuItem(numbers, 0) == 0u, "none: <not set>");
        for (int r = 1; r <= 5; r++) {
            const auto item = ratingMenuItem(numbers, r);
            CHECK(item && *item == (std::size_t)r, "a number names its item");
        }
        CHECK(!ratingMenuItem(numbers, 6) && !ratingMenuItem(numbers, -1), "a rating out of range has none");

        const std::vector<std::string> words = {"Clear rating", "1 star", "2 stars", "3 stars", "4 stars", "5 stars"};
        CHECK(ratingMenuItem(words, 0) == 0u, "none: clear");
        CHECK(ratingMenuItem(words, 1) == 1u && ratingMenuItem(words, 4) == 4u, "N star(s)");

        const std::string solid = "\xE2\x98\x85", hollow = "\xE2\x98\x86";
        const std::vector<std::string> stars = {"No rating", solid, solid + solid, solid + solid + solid,
                                                solid + solid + solid + solid, solid + solid + solid + solid + solid};
        CHECK(ratingMenuItem(stars, 0) == 0u, "none: no rating");
        CHECK(ratingMenuItem(stars, 2) == 2u && ratingMenuItem(stars, 5) == 5u, "stars name theirs");

        const std::vector<std::string> mixed = {hollow + hollow + hollow + hollow + hollow, solid + hollow + hollow + hollow + hollow,
                                                solid + solid + hollow + hollow + hollow};
        CHECK(ratingMenuItem(mixed, 0) == 0u, "five hollow stars is none");
        CHECK(ratingMenuItem(mixed, 1) == 1u && ratingMenuItem(mixed, 2) == 2u, "filled stars with hollow ones after");

        const std::vector<std::string> mnemonics = {"&Clear", "&1", "&2"};
        CHECK(ratingMenuItem(mnemonics, 2) == 2u && ratingMenuItem(mnemonics, 0) == 0u, "a mnemonic's & is ignored");
        const std::vector<std::string> unrelated = {"Something", "Else"};
        CHECK(!ratingMenuItem(unrelated, 3) && !ratingMenuItem(unrelated, 0), "nothing matches: none");
        CHECK(!ratingMenuItem({}, 1), "no items");
        const std::vector<std::string> tens = {"10", "1"};
        CHECK(ratingMenuItem(tens, 1) == 1u, "10 isn't 1");

        // Ultimate Playcount's commands: set 1 to 5, clear, one up, one down.
        const std::vector<std::string> ultimate = {"Set 1", "Set 2", "Set 3", "Set 4", "Set 5", "Clear", "One up", "One down"};
        for (int r = 1; r <= 5; r++) {
            const auto item = ratingMenuItem(ultimate, r);
            CHECK(item && *item == (std::size_t)(r - 1), "Set N");
        }
        CHECK(ratingMenuItem(ultimate, 0) == 5u, "Clear");
        const std::vector<std::string> phrased = {"Rating: 3 of 5", "Rate 4 stars"};
        CHECK(!ratingMenuItem(phrased, 3), "two numbers name nothing");
        CHECK(ratingMenuItem(phrased, 4) == 1u, "one number does");
    }

    {
        g_context = "lovedMenuItem";
        const std::vector<std::string> ultimate = {"Rating", "Love", "Unlove", "Love (this computer only)",
                                                   "Unlove (this computer only)", "Update from Last.fm", "Forget Last.fm numbers"};
        CHECK(lovedMenuItem(ultimate, true) == 1u, "Love");
        CHECK(lovedMenuItem(ultimate, false) == 2u, "Unlove");
        CHECK(lovedMenuItem({"&Love", "&Unlove"}, true) == 0u && lovedMenuItem({"&Love", "&Unlove"}, false) == 1u, "mnemonics");
        CHECK(!lovedMenuItem({"Love (this computer only)", "Unlove (this computer only)"}, true), "the local-only variants are not it");
        CHECK(!lovedMenuItem({}, true) && !lovedMenuItem({"Rating"}, false), "none");
    }

    {
        g_context = "isRatingColumn";
        CHECK(isRatingColumn("Rating", "$if(%rating%,x)"), "the field, and the name");
        CHECK(isRatingColumn("Stars", "$repeat(\xE2\x98\x85,%RATING%)"), "the field in capitals");
        CHECK(isRatingColumn("Stars", "$repeat(x,%upc_rating%)") && isRatingColumn("x", "%2003_rating%"), "either component's");
        CHECK(isRatingColumn(" Rating ", "") && isRatingColumn("&rating", "something"), "the name alone");
        CHECK(!isRatingColumn("Title", "%title%") && !isRatingColumn("Play count", "%play_count%"), "other columns");
        CHECK(!isRatingColumn("Rated by", "%rated_by%") && !isRatingColumn("", ""), "near misses and none");
    }

    {
        g_context = "starsLeft";
        CHECK(starsLeft(100, 80, 50, 0) == 100.0, "left");
        CHECK(starsLeft(100, 80, 50, 1) == 115.0, "centered");
        CHECK(starsLeft(100, 80, 50, 2) == 130.0, "right");
        CHECK(starsLeft(100, 30, 50, 1) == 100.0 && starsLeft(100, 30, 50, 2) == 100.0, "never left of the cell");
    }

    {
        g_context = "isRatingMenuName";
        CHECK(isRatingMenuName("Rating") && isRatingMenuName("&rating") && isRatingMenuName(" RATING "), "Rating");
        CHECK(isRatingMenuName("Rating (1-5)"), "Rating and a note");
        CHECK(!isRatingMenuName("Playback Statistics") && !isRatingMenuName("Ratings") && !isRatingMenuName(""), "others");
    }

    {
        g_context = "ratingProviderOfGroup";
        CHECK(ratingProviderOfGroup("Playback Statistics") == RatingProvider::Playcount, "foo_playcount's group");
        CHECK(ratingProviderOfGroup("&Playback Statistics") == RatingProvider::Playcount, "with a mnemonic");
        CHECK(ratingProviderOfGroup("ultimate playcount") == RatingProvider::UltimatePlaycount, "foo_ultimate_playcount's group");
        CHECK(ratingProviderOfGroup("Ultimate Playcount (foo_ultimate_playcount)") == RatingProvider::UltimatePlaycount, "reworded");
        CHECK(ratingProviderOfGroup("Foo Ultimate  Playcount") == RatingProvider::UltimatePlaycount, "reworded again");
        CHECK(ratingProviderOfGroup("Playback Statistics (foo_playcount)") == RatingProvider::Playcount, "with a note");
        CHECK(ratingProviderOfGroup("Playcount 2003") == RatingProvider::None, "another component's");
        CHECK(ratingProviderOfGroup("Rating") == RatingProvider::None, "a Rating submenu isn't a group");
        CHECK(ratingProviderOfGroup("") == RatingProvider::None, "no group");
    }

    {
        g_context = "ratingTargets";
        CHECK(ratingTargets({}).empty(), "no Rating menus");
        CHECK(ratingTargets({"Playback Statistics"}) == std::vector<std::size_t>({0}), "foo_playcount alone");
        CHECK(ratingTargets({"Ultimate Playcount"}) == std::vector<std::size_t>({0}), "foo_ultimate_playcount alone");
        CHECK(ratingTargets({"Playback Statistics", "Ultimate Playcount"}) == std::vector<std::size_t>({0, 1}), "both, each");
        CHECK(ratingTargets({"Ultimate Playcount", "Playback Statistics"}) == std::vector<std::size_t>({0, 1}), "in the order found");
        CHECK(ratingTargets({"Playback Statistics", "Playback Statistics"}) == std::vector<std::size_t>({0}), "one each");
        CHECK(ratingTargets({"", "Foo Rating", "Playback Statistics"}) == std::vector<std::size_t>({2}), "others are left alone");
        CHECK(ratingTargets({"", "Foo Rating"}).empty(), "a Rating menu out of its group is nobody's");
    }

    TEST_MAIN_END();
}
