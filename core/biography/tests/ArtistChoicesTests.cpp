#include "biography/ArtistChoices.h"
#include "biography/BiographySettings.h"
#include "common/tests/Check.h"
using namespace jl;
using namespace jl::biography;

namespace {
using Choice = ArtistChoices::Choice;
using Kind = Choice::Kind;
const std::string kA = "a0000000-0000-0000-0000-000000000000", kB = "b0000000-0000-0000-0000-000000000000";
const Choice kNobody{.kind = Kind::NameOnly, .artist = {.mbid = {}, .name = "Echo"}};
Choice artist(const std::string& mbid, const std::string& note = {}) { return {.kind = Kind::Artist, .artist = {.mbid = mbid, .name = "Echo", .note = note}}; }
ArtistIdentity known(const std::string& mbid, Certainty certainty = Certainty::OnlyOne) { return {.name = "Echo", .mbid = mbid, .certainty = certainty}; }
const ArtistIdentity kByName{.name = "Echo", .mbid = {}};

struct World {
    std::unique_ptr<SettingsStore> store = makeMemorySettings();
    ArtistChoices choices{*store};
    std::string stored() const { return store->getString(kKeyChoices, ""); }
    // As after the next start.
    ArtistChoices again() const { return ArtistChoices(*store); }
    // "main*: a b, hidden"
    std::string shown(const ArtistIdentity& who, std::vector<ArtistImage> images) const {
        const auto got = again().applied(who, std::move(images));
        std::string out = got.hasMain ? "main:" : "";
        for (const ArtistImage& i : got.images) out += (out.empty() ? "" : " ") + i.url.substr(i.url.rfind('/') + 1);
        return out + (got.hasHidden ? ", hidden" : "");
    }
};
ArtistImage picture(const std::string& url) { return {.url = url, .source = BiographySource::FanartTv}; }
const std::vector<ArtistImage> kThree = {picture("https://f/1"), picture("https://f/2"), picture("https://f/3")};
ArtistImage commons(const std::string& width, const std::string& title = "Echo_live_%C3%A9.jpg") {
    return {.url = "https://upload.example/thumb/a/ab/" + title + "/" + width + "-" + title, .source = BiographySource::WikimediaCommons,
            .credit = {.pageUrl = "https://commons.wikimedia.org/wiki/File:" + title}};
}
}

TEST(who_it_is) {
    World w;
    CHECK(w.choices.chosen("echo", "floods") == Choice());
    CHECK(w.choices.choose("echo", std::nullopt, artist(kA, "UK band")));
    CHECK(w.choices.choose("echo", "floods", artist(kB)));
    const ArtistChoices again = w.again();
    CHECK(again.chosen("echo", "floods") == artist(kB));           // the album's goes first
    CHECK(again.chosen("echo", "tides") == artist(kA, "UK band") && again.chosen("echo", "") == artist(kA, "UK band"));
    CHECK(again.chosen("other", "floods") == Choice());
    CHECK(again.hasForAlbum("echo", "floods") && !again.hasForAlbum("echo", "tides") && !again.hasForAlbum("echo", ""));
    CHECK(w.choices.choose("echo", "floods", {}));                 // taken back
    CHECK(w.again().chosen("echo", "floods") == artist(kA, "UK band"));
    CHECK(w.choices.choose("echo", std::nullopt, {}));
    CHECK_EQ(w.stored(), "");                                      // nothing empty stays behind
}

TEST(none_of_these_is_no_missing_choice) {
    World w;
    CHECK(w.choices.choose("echo", std::nullopt, artist(kA)));
    CHECK(w.choices.choose("echo", "floods", kNobody));
    CHECK(w.again().chosen("echo", "floods") == kNobody);          // and doesn't fall back to the general one
    CHECK(w.choices.choose("echo", std::nullopt, kNobody));
    CHECK(w.again().chosen("echo", "") == kNobody);
}

TEST(what_can_t_be_read_is_never_overwritten) {
    for (const std::string text : {"{\"version\": 2, \"artists\": {}}", "{\"version\": 1", "[]", "{}", "x", R"({"version": 1, "pictures": []})"}) {
        World w;
        w.store->setString(kKeyChoices, text);
        CHECK(!w.choices.writable());
        CHECK(!w.choices.choose("echo", std::nullopt, artist(kA)) && !w.choices.hide(kA, "https://f/1", true) && !w.choices.makeMain(kA, "https://f/1"));
        CHECK(!w.choices.showHidden(known(kA)) && !w.choices.takeBackMain(known(kA)) && !w.choices.adopt("echo", kA));
        CHECK_EQ(w.stored(), text);
        CHECK(w.choices.chosen("echo", "") == Choice());
        CHECK_EQ(w.shown(known(kA), kThree), "1 2 3");
        CHECK(w.choices.forgetAll());                              // unless the user says so
        CHECK(w.choices.writable() && w.stored().empty());
    }
    World w;                                                       // a part that makes no sense is no choice
    w.store->setString(kKeyChoices, R"({"version": 1, "artists": {"echo": {"general": {"mbid": "x", "name": "Echo"}, "albums": 3}}, "pictures": {"name:echo": {"hidden": [1, "https://f/1"]}}})");
    CHECK(w.choices.writable() && w.choices.chosen("echo", "floods") == Choice());
    CHECK_EQ(w.shown(kByName, kThree), "2 3, hidden");
}

TEST(what_somebody_else_stores_counts_at_once) {
    World w;
    CHECK(w.choices.choose("echo", std::nullopt, artist(kA)));
    const std::string before = w.stored();
    w.store->erase(kKeyChoices);
    CHECK(w.choices.chosen("echo", "") == Choice());
    w.store->setString(kKeyChoices, before);
    CHECK(w.choices.chosen("echo", "") == artist(kA));
}

TEST(hidden_and_main_pictures) {
    World w;
    CHECK(w.choices.makeMain(kA, "https://f/3") && w.choices.hide(kA, "https://f/1", true));
    CHECK_EQ(w.shown(known(kA), kThree), "main: 3 2, hidden");
    CHECK_EQ(w.shown(known(kB), kThree), "1 2 3");
    CHECK_EQ(w.shown(known(kA), {kThree[1]}), "2");                // neither is there
    CHECK(w.choices.hide(kA, "https://f/3", true));                // then it is no main picture any more
    CHECK_EQ(w.shown(known(kA), kThree), "2, hidden");
    CHECK(w.choices.hide(kA, "https://f/1", false));
    CHECK_EQ(w.shown(known(kA), kThree), "1 2, hidden");
    CHECK(w.choices.showHidden(known(kA)));
    CHECK_EQ(w.shown(known(kA), kThree), "1 2 3");
    CHECK_EQ(w.stored(), "");
    CHECK(w.choices.makeMain(kA, "https://f/2") && w.choices.takeBackMain(known(kA)));
    CHECK_EQ(w.shown(known(kA), kThree), "1 2 3");
}

TEST(the_same_picture_at_another_width) {
    CHECK_EQ(pictureId(commons("500px")), "commons:Echo live \u00E9.jpg");
    CHECK_EQ(pictureId(commons("500px")), pictureId(commons("1920px")));
    CHECK(pictureId(commons("500px")) != pictureId(commons("500px", "Other.jpg")));
    CHECK_EQ(pictureId(picture("https://f/1?width=5#x")), "https://f/1");
    World w;
    CHECK(w.choices.hide(kA, pictureId(commons("500px")), true));
    CHECK_EQ(w.shown(known(kA), {commons("1920px"), kThree[0]}), "1, hidden");
}

// Hidden while MusicBrainz doesn't answer, and still hidden once the ID is known.
TEST(corrections_move_from_the_name_to_the_id) {
    World w;
    CHECK(w.choices.hide(kByName.key(), "https://f/1", true) && w.choices.makeMain(kByName.key(), "https://f/3"));
    CHECK_EQ(w.shown(kByName, kThree), "main: 3 2, hidden");
    CHECK_EQ(w.shown(known(kA, Certainty::Guess), kThree), "main: 3 2, hidden");   // both are read
    CHECK(w.choices.hide(kA, "https://f/2", true));
    CHECK_EQ(w.shown(known(kA, Certainty::Guess), kThree), "main: 3, hidden");
    CHECK(w.choices.adopt("echo", kA));
    CHECK_EQ(w.shown(known(kA), kThree), "main: 3, hidden");
    CHECK_EQ(w.shown(kByName, kThree), "1 2 3");                   // moved, not copied
    CHECK_EQ(w.shown(known(kB), kThree), "1 2 3");
    const std::string before = w.stored();
    CHECK(w.choices.adopt("echo", kB));
    CHECK_EQ(w.stored(), before);
}

TEST(the_id_s_main_picture_wins) {
    World w;
    CHECK(w.choices.makeMain(kByName.key(), "https://f/3") && w.choices.hide(kByName.key(), "https://f/2", true) && w.choices.makeMain(kA, "https://f/2"));
    CHECK_EQ(w.shown(known(kA, Certainty::Guess), kThree), "main: 2 1 3");
    CHECK(w.choices.adopt("echo", kA));
    CHECK_EQ(w.shown(known(kA), kThree), "main: 2 1 3");
}

TEST(nobody_s_corrections_stay_with_the_name) {
    World w;
    CHECK(w.choices.choose("echo", std::nullopt, kNobody) && w.choices.hide(kByName.key(), "https://f/1", true));
    CHECK(w.choices.adopt("echo", kA));                            // an album whose tags say who it is
    CHECK_EQ(w.shown(kByName, kThree), "2 3, hidden");
}

TEST(nobody_s_corrections_on_one_album) {
    // By the album, and by a longer credit that shows the same name.
    for (const auto& [tagged, album] : {std::pair<std::string, std::optional<std::string>>{"echo", "floods"}, {"echofeatb", std::nullopt}, {"echofeatb", "floods"}}) {
        World w;
        CHECK(w.choices.choose(tagged, album, kNobody) && w.choices.hide(kByName.key(), "https://f/1", true) && w.choices.makeMain(kByName.key(), "https://f/3"));
        const std::string before = w.stored();
        CHECK(w.choices.adopt("echo", kA) && w.choices.adopt(tagged, kA));
        CHECK_EQ(w.stored(), before);
        CHECK_EQ(w.shown(kByName, kThree), "main: 3 2, hidden");
        CHECK_EQ(w.shown(known(kA), kThree), "1 2 3");             // another Echo
        CHECK(w.choices.showHidden(known(kA)) && w.choices.takeBackMain(known(kA)));
        CHECK_EQ(w.stored(), before);
        CHECK(w.choices.choose(tagged, album, {}) && w.choices.adopt("echo", kA));
        CHECK_EQ(w.shown(known(kA), kThree), "main: 3 2, hidden");
    }
    World w;                                                       // somebody else's choice changes nothing
    CHECK(w.choices.choose("other", "floods", {.kind = Kind::NameOnly, .artist = {.mbid = {}, .name = "Other"}}) && w.choices.hide(kByName.key(), "https://f/1", true));
    CHECK(w.choices.adopt("echo", kA));
    CHECK_EQ(w.shown(kByName, kThree), "1 2 3");
}
