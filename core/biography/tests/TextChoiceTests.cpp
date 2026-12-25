#include "biography/TextChoice.h"
#include "common/tests/Check.h"
#include <algorithm>
using namespace jl::biography;

namespace {
using First = Rules::TextFirst;
const std::string kLong(300, 'w'), kShort(299, 'w');

ArtistText wikipedia(const std::string& text, const std::string& language = "en") { return {.source = BiographySource::Wikipedia, .language = language, .text = text}; }
ArtistText lastFm(bool several = false) { return {.source = BiographySource::LastFm, .language = "en", .text = "x", .severalArtists = several}; }
ArtistText audioDb(const std::string& language = "en") { return {.source = BiographySource::AudioDb, .language = language, .text = "x"}; }

// The first letters of the sources in order, whatever the order they came in.
std::string order(std::vector<ArtistText> texts, const TextRules& rules) {
    std::string out;
    for (int turn = 0; turn < 2; ++turn) {
        std::string now;
        for (const ArtistText& t : ordered(texts, rules)) now += t.source == BiographySource::Wikipedia ? 'W' : t.source == BiographySource::LastFm ? 'L' : 'A';
        CHECK(turn == 0 || now == out);
        out = now;
        std::reverse(texts.begin(), texts.end());
    }
    return out;
}
}

TEST(the_order) {
    CHECK_EQ(order({wikipedia(kLong), lastFm(), audioDb()}, {.certain = true}), "WLA");
    CHECK_EQ(order({wikipedia(kShort), lastFm(), audioDb()}, {.certain = true}), "LAW");
    CHECK_EQ(order({wikipedia(kLong), lastFm(), audioDb()}, {.certain = false}), "LAW");
    CHECK_EQ(order({wikipedia(kLong), lastFm(), audioDb()}, {.first = First::LastFm, .certain = true}), "LWA");
    CHECK_EQ(order({wikipedia(kLong), lastFm(), audioDb()}, {.first = First::AudioDb, .certain = true}), "AWL");
    CHECK_EQ(order({wikipedia(kLong), lastFm(true), audioDb()}, {.first = First::LastFm, .certain = true}), "WAL");
    CHECK_EQ(order({wikipedia(kShort), lastFm(true)}, {.certain = true}), "WL");
}

TEST(english_as_the_last_resort) {
    const std::vector<std::string> german{"de"};
    CHECK_EQ(order({wikipedia(kLong, "en"), lastFm(), audioDb("de")}, {.languages = german, .certain = true}), "LAW");
    CHECK_EQ(order({wikipedia(kShort, "de"), audioDb("en")}, {.first = First::AudioDb, .languages = german, .certain = true}), "WA");
    CHECK_EQ(order({wikipedia(kLong, "en"), lastFm(true)}, {.languages = german, .certain = true}), "WL");
}

TEST(languages_that_can_be_read) {
    using All = std::vector<std::string>;
    CHECK(readable({"de", "en", "hu"}, {"cs", "hu", "de"}) == All({"hu", "de"}));
    CHECK(readable({"de", "en"}, {"cs"}) == All({"en"}));
    CHECK(readable({"de", "hu"}, {"cs", "en"}).empty());
    CHECK(wikipediaLanguages(All{"en-US", "en-GB", "cs-IE", "zh-Hant-TW", "nb_NO"}) == All({"en", "cs", "zh", "no"}));
    CHECK(wikipediaLanguages({}) == All({"en"}));
}
