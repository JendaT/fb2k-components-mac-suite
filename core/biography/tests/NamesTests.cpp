#include "biography/Names.h"
#include "biography/ImageReplies.h"
#include "common/Text.h"
#include "Recorded.h"
using namespace jl;
using namespace jl::biography;
using enum NameMatch;
using Parts = std::vector<std::string>;

static const char* shown(NameMatch m) {
    const char* names[] = {"None", "WithoutArticle", "Folded", "Exact"};
    return names[static_cast<int>(m)];
}

TEST(recorded_names) {
    int compared = 0;
    for (const Json& c : recorded("names.json")) {
        const std::string what = c.stringOr("what");
        const Json& in = *c.find("in");
        Json got;
        if (what == "match") {
            got = Json::string(shown(matchNames(in.stringOr("returned"), in.stringOr("requested"))));
            CHECK(got == Json::string(shown(matchNames(in.stringOr("requested"), in.stringOr("returned")))));
        } else if (what == "best") {
            Json results = Json::array();
            for (const Json& name : *in.find("names")->asArray()) {
                Json one = Json::object();
                one.set("name", name);
                results.push(name.isNull() ? Json() : one);
            }
            const Json* best = deezerNamesake(results, in.stringOr("requested"));
            if (best) got = Json::integer(best - results.asArray()->data());
        } else continue;
        ++compared;
        same(got, *c.find("out"), what + " " + writeJson(in), __LINE__);
    }
    CHECK_EQ(compared, 49);
}

TEST(names_that_match) {
    const struct { const char *returned, *asked; NameMatch match; } cases[] = {
        {"Muse", "Muse", Exact}, {"Muse", " Muse ", Exact}, {"Bj\u00F6rk", "Bjo\u0308rk", Exact},
        {"MUSE", "muse", Folded}, {"Bj\u00F6rk", "Bjork", Folded}, {"Sigur R\u00F3s", "Sigur Ros", Folded},
        {"Jay\u2010Z", "Jay-Z", Folded}, {"Sync24", "Sync 24", Folded}, {"Guns N\u2019 Roses", "Guns N' Roses", Folded},
        {"Simon & Garfunkel", "Simon and Garfunkel", Folded}, {"AC/DC", "ACDC", Folded}, {"R.E.M.", "REM", Folded},
        {"\uFF2D\uFF35\uFF33\uFF25", "Muse", Folded},
        {"The Field", "Field", WithoutArticle}, {"A Perfect Circle", "Perfect Circle", WithoutArticle}, {"the beatles", "Beatles", WithoutArticle},
        {"The The", "The", WithoutArticle}, {"The", "The", Exact}, {"Theatre", "atre", None}, {"An Cafe", "Ancafe", Folded},
        // One within the other.
        {"Echo & the Bunnymen", "Echo", None}, {"Rise of Asura", "Asura", None}, {"The Beatles (Remastered)", "The Beatles", None},
        {"Metallica", "Megadeth", None}, {"", "Muse", None}, {"Muse", "", None}, {"", "", None}, {" ", " ", None},
        // Of signs alone, and signs that are said.
        {"!!!", "!!!", Exact}, {"! ! !", "!!!", Folded}, {"!!!", "???", None}, {"!!!", "Muse", None}, {"+/-", "+", None}, {"\u2020\u2020\u2020", "\u2020", None},
        {"A$AP Rocky", "AAP Rocky", None},
        // Other scripts.
        {"\u041A\u0438\u043D\u043E", "\u043A\u0438\u043D\u043E", Folded}, {"\u0401\u043B\u043A\u0430", "\u0435\u043B\u043A\u0430", Folded}, {"\u041A\u0438\u043D\u043E", "Kino", None},
        {"\u30D0\u30F3\u30C9", "\uFF8A\uFF9E\uFF9D\uFF84\uFF9E", Folded}, {"\u30D0\u30F3\u30C9", "\u30CF\u30F3\u30C9", None},
        {"\u5742\u672C \u9F8D\u4E00", "\u5742\u672C\u9F8D\u4E00", Folded}, {"\u304D\u3083\u308A\u30FC", "\u304D\u3083\u308A", None}};
    for (const auto& c : cases) {
        jl::test::report(matchNames(c.returned, c.asked) == c.match, "", __LINE__, std::string(c.returned) + " | " + c.asked + ": " + shown(matchNames(c.returned, c.asked)));
        CHECK(matchNames(c.asked, c.returned) == c.match);
    }
}

TEST(keys) {
    CHECK_EQ(nameKey("Echo & the Bunnymen"), "echoandthebunnymen");
    CHECK_EQ(nameKey("  Sigur  R\u00F3s "), "sigurros");
    CHECK_EQ(nameKey("!!!"), "!!!");
    CHECK_EQ(nameKey("\u30D0\u30F3\u30C9"), "\u30D0\u30F3\u30C9");
    CHECK_EQ(nameKey(" "), " ");
    CHECK_EQ(nameKey(""), "");
}

TEST(parts_of_a_credit) {
    const std::pair<const char*, Parts> cases[] = {
        {"Carbon Based Lifeforms feat. Karin My", {"Carbon Based Lifeforms", "Karin My"}},
        {"Above & Beyond (feat. Zoe Johnston)", {"Above & Beyond", "Zoe Johnston"}},   // the first part may be a real duo
        {"Above & Beyond", {"Above", "Beyond"}}, {"A FT B", {"A", "B"}}, {"A [ft. B]", {"A", "B"}}, {"A featuring B with C", {"A", "B", "C"}},
        {"Aes Dana & Solar Fields", {"Aes Dana", "Solar Fields"}}, {"A x B X C", {"A", "B", "C"}}, {"A vs. B vs C", {"A", "B", "C"}},
        {"A, B;C/D", {"A", "B", "C", "D"}}, {"A presents B", {"A", "B"}},
        {"Muse", {"Muse"}}, {" Muse ", {"Muse"}}, {"Within Temptation", {"Within Temptation"}}, {"With Confidence", {"With Confidence"}},
        {"X Ambassadors", {"X Ambassadors"}}, {"Malcolm X", {"Malcolm X"}}, {"Little Feat", {"Little Feat"}}, {"Simon&Garfunkel", {"Simon&Garfunkel"}},
        {"Low (Live)", {"Low (Live)"}}, {"A &", {"A &"}}, {", A,,", {"A"}}, {"", {}}, {" ", {}}};
    for (const auto& [credit, parts] : cases) {
        const Parts got = creditParts(credit);
        jl::test::report(got == parts, "", __LINE__, std::string(credit) + " -> " + text::join(got, "|"));
    }
}

TEST(names_of_nobody) {
    for (const char* name : {"Various Artists", "various artists", "VA", "V.A.", "V/A", "Various", "Unknown Artist", "[unknown]", "[Unknown]", "", " "}) CHECK(isNobody(name));
    for (const char* name : {"Muse", "Unknown", "Various Cruelties", "Val", "!!!"}) CHECK(!isNobody(name));
}
