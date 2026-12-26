#define _CRT_SECURE_NO_WARNINGS                                    // getenv
#include "FakePages.h"
using namespace jl;
using namespace jl::biography;

namespace {
const std::string kA = "a0000000-0000-0000-0000-000000000000", kB = "b0000000-0000-0000-0000-000000000000";

struct World : PagesWorld {
    std::shared_ptr<ArtistFinder> finder = std::make_shared<ArtistFinder>(sources, store, executor, clock, log);
    std::chrono::hours keepFor{7 * 24};

    // What is told, as "name ID certainty shared"; "!" after the last one.
    std::string find(ArtistQuery query, int ms = 8000, const ArtistChoices::Choice& choice = {}) {
        std::string out;
        forgetAsked();
        finder->find(query, keepFor, {}, [&](const Result<ArtistIdentity>& who, bool last) { out += (out.empty() ? "" : "; ") + (who ? line(who.value()) : "error") + (last ? "!" : ""); }, choice);
        CHECK_EQ(out, "");                                         // never inside the call
        pass(ms);
        return out;
    }
    static std::string line(const ArtistIdentity& who) {
        const char* certainty[] = {"NameOnly", "Guess", "OnlyOne", "Release", "Tag", "Chosen"};
        const char* shared[] = {"?", "alone", "shared"};
        return who.name + " " + (who.mbid ? who.mbid->substr(0, 1) : "-") + " " + certainty[static_cast<int>(who.certainty)] + " " + shared[static_cast<int>(who.shared)];
    }
    void release(const std::string& service, const std::string& name, const std::string& id) {
        const std::string credit = R"("title": "Floods", "artist-credit": [{"name": ")" + name + R"(", "artist": {"id": ")" + id + R"(", "name": ")" + name + R"("}}])";
        services.says(service, service == "release" ? "{" + credit + "}" : "{\"releases\": [{" + credit + "}]}");
    }
};
ArtistQuery named(std::string name) { return {.artists = {{.name = std::move(name)}}}; }
ArtistQuery onAlbum(std::string name) { return {.artists = {{.name = std::move(name)}}, .album = "Floods"}; }
}

TEST(the_id_in_the_tags) {
    World w;
    w.namesakes("James Murray", {kA, kB});
    const ArtistQuery query{.artists = {{.name = "James Murray", .mbid = "B0000000-0000-0000-0000-000000000000"}}};
    CHECK_EQ(w.find(query), "James Murray b Tag ?; James Murray b Tag shared!");
    CHECK_EQ(w.asked(), "id");
    CHECK_EQ(w.find(query), "James Murray b Tag ?; James Murray b Tag shared!");
    CHECK_EQ(w.asked(), "");
    // The only one MusicBrainz knows is another than the tag's.
    w.namesakes("Echo", {kA});
    CHECK_EQ(w.find({.artists = {{.name = "Echo", .mbid = kB}}}), "Echo b Tag ?; Echo b Tag shared!");
    CHECK_EQ(w.find({.artists = {{.name = "Echo", .mbid = kA}}}), "Echo a Tag ?; Echo a Tag alone!");
    CHECK_EQ(w.find({.artists = {{.name = "Echo", .mbid = "nonsense"}}}), "Echo a OnlyOne alone!");
}

TEST(the_user_s_choice) {
    using Kind = ArtistChoices::Choice::Kind;
    World w;
    w.namesakes("James Murray", {kA, kB});
    const auto chosen = [](const std::string& name) { return ArtistChoices::Choice{.kind = Kind::Artist, .artist = {.mbid = kB, .name = name}}; };
    const ArtistQuery tagged{.artists = {{.name = "James Murray", .mbid = kA}}, .album = "Floods"};
    CHECK_EQ(w.find(tagged, 8000, chosen("James Murray")), "James Murray b Chosen ?; James Murray b Chosen shared!");   // before the tag
    CHECK_EQ(w.asked(), "id");
    CHECK_EQ(w.find(named("James Murray")), "James Murray a Guess shared!");   // it isn't kept with what was found
    // One of a longer credit has a name of its own, an alias stays as it is.
    CHECK_EQ(w.find(named("James Murray feat. Nobody"), 8000, chosen("James Murray")), "James Murray b Chosen ?; James Murray b Chosen shared!");
    CHECK_EQ(w.find(named("J. M."), 0, chosen("James Murray")), "J. M. b Chosen ?; J. M. b Chosen alone!");

    const ArtistChoices::Choice nobody{.kind = Kind::NameOnly, .artist = {.mbid = {}, .name = "James Murray"}};
    CHECK_EQ(w.find(tagged, 8000, nobody), "James Murray - NameOnly alone!");
    CHECK_EQ(w.find(named("James Murray feat. Nobody"), 8000, nobody), "James Murray - NameOnly alone!");
    CHECK_EQ(w.asked(), "");
}

TEST(what_was_found_before) {
    World w;
    w.namesakes("Quiet Harbour", {kA});
    CHECK_EQ(w.find(named("quiet harbour")), "Quiet Harbour a OnlyOne alone!");
    CHECK_EQ(w.find(named("Quiet Harbour")), "Quiet Harbour a OnlyOne alone!");
    CHECK_EQ(w.asked(), "");
    CHECK_EQ(w.find(onAlbum("Quiet Harbour")), "Quiet Harbour a OnlyOne alone!");   // whatever the album
    CHECK_EQ(w.asked(), "");
    w.clock->sleep(std::chrono::days(40));                         // what is sure stays
    CHECK_EQ(w.find(named("Quiet Harbour")), "Quiet Harbour a OnlyOne alone!");
    CHECK_EQ(w.asked(), "");
    w.keepFor = {};
    w.namesakes("Quiet Harbour", {kA, kB});
    CHECK_EQ(w.find(named("Quiet Harbour")), "Quiet Harbour a OnlyOne alone; Quiet Harbour a Guess shared!");
    CHECK_EQ(w.asked(), "id");
}

TEST(a_guess_is_looked_at_again) {
    World w;
    w.namesakes("James Murray", {kA, kB});
    CHECK_EQ(w.find(named("James Murray")), "James Murray a Guess shared!");
    CHECK_EQ(w.find(named("James Murray")), "James Murray a Guess shared!");
    CHECK_EQ(w.asked(), "");
    w.clock->sleep(std::chrono::days(8));
    w.namesakes("James Murray", {kB});
    CHECK_EQ(w.find(named("James Murray")), "James Murray a Guess shared; James Murray b OnlyOne alone!");
    CHECK_EQ(w.asked(), "id");
    w.namesakes("Nobody Yet", {});
    CHECK_EQ(w.find(named("Nobody Yet")), "Nobody Yet - NameOnly alone!");
    CHECK_EQ(w.find(named("Nobody Yet")), "Nobody Yet - NameOnly alone!");
    CHECK_EQ(w.asked(), "");
    w.clock->sleep(std::chrono::days(8));
    CHECK_EQ(w.find(named("Nobody Yet")), "Nobody Yet - NameOnly alone; Nobody Yet - NameOnly alone!");
    CHECK_EQ(w.asked(), "id");
}

TEST(the_release_in_the_tags) {
    World w;
    w.release("release", "James Murray", kB);
    w.namesakes("James Murray", {kA, kB});
    ArtistQuery query = onAlbum("James Murray");
    query.releaseId = kA;
    CHECK_EQ(w.find(query), "James Murray b Release ?; James Murray b Release shared!");
    CHECK_EQ(w.asked(), "id release");
    CHECK_EQ(w.find(query), "James Murray b Release shared!");
    CHECK_EQ(w.asked(), "");
    // It is another's, or isn't there: the name is asked for.
    w.release("release", "Somebody", kA);
    w.namesakes("Echo", {kA});
    query.artists[0].name = "Echo";
    CHECK_EQ(w.find(query), "Echo a OnlyOne alone!");
    CHECK_EQ(w.asked(), "id release");
    w.services.replies.erase("release");
    w.namesakes("Muse", {kA});
    query.artists[0].name = "Muse";
    CHECK_EQ(w.find(query), "Muse a OnlyOne alone!");
}

TEST(the_album_decides) {
    World w;
    w.namesakes("James Murray", {kA, kB});
    w.release("album", "James Murray", kB);
    CHECK_EQ(w.find(onAlbum("James Murray")), "James Murray b Release shared!");
    CHECK_EQ(w.asked(), "album id");
    CHECK_EQ(w.find(onAlbum("James Murray")), "James Murray b Release shared!");
    CHECK_EQ(w.asked(), "");
    CHECK_EQ(w.find(named("James Murray")), "James Murray a Guess shared!");   // without it, the best one
    ArtistQuery other = onAlbum("James Murray");
    other.album = "Other";
    w.services.says("album", R"({"releases": []})");
    CHECK_EQ(w.find(other), "James Murray a Guess shared!");
    CHECK_EQ(w.find(other), "James Murray a Guess shared!");
    CHECK_EQ(w.asked(), "");
}

TEST(namesakes_on_one_album) {
    World w;
    w.namesakes("James Murray", {kA, kB});
    const auto by = [](const std::string& id) { return R"({"title": "Floods", "artist-credit": [{"name": "James Murray", "artist": {"id": ")" + id + R"(", "name": "James Murray"}}]})"; };
    w.services.says("album", "{\"releases\": [" + by(kB) + ", " + by(kA) + "]}");
    CHECK_EQ(w.find(onAlbum("James Murray")), "James Murray a Guess shared!");
}

TEST(names_that_nearly_fit) {
    World w;
    w.namesakes("The Field", {kA});
    CHECK_EQ(w.find(named("Field")), "Field a Guess alone!");      // the others are asked for Field
    CHECK(w.store->identity("field", "")->isNearMiss());
    w.namesakes("The Muse", {kA, kB});
    CHECK_EQ(w.find(named("Muse")), "Muse a Guess shared!");
    CHECK(w.store->identity("muse", "")->isNearMiss());
    w.release("album", "The Muse", kB);
    CHECK_EQ(w.find(onAlbum("Muse")), "The Muse b Release shared!");
    CHECK(!w.store->identity("muse", "floods")->isNearMiss());
    // An alias fits as well as a name.
    w.services.says("id", R"({"artists": [{"id": ")" + kA + R"(", "name": "The Owls", "aliases": [{"name": "Owls"}]}]})");
    CHECK_EQ(w.find(named("Owls")), "The Owls a OnlyOne alone!");
    w.namesakes("Echo", {kA, kB});
    w.find(named("Echo"));
    CHECK(!w.store->identity("echo", "")->isNearMiss());
    // The first of several artists in one tag.
    w.namesakes("Echo", {kA});
    w.services.says("id", R"({"artists": [{"id": ")" + kA + R"(", "name": "Echo", "score": 100}]})");
    CHECK_EQ(w.find(named("Echo feat. Nobody")), "Echo a OnlyOne alone!");
    CHECK_EQ(w.asked(), "id*2");
    CHECK_EQ(w.find(named("Echo feat. Nobody")), "Echo a OnlyOne alone!");
    CHECK_EQ(w.asked(), "");
}

TEST(nobodys_name) {
    World w;
    for (const char* name : {"", " ", "Various Artists", "VA", "[unknown]"}) CHECK_EQ(w.find(named(name)), "error!");
    CHECK_EQ(w.find({}), "error!");
    CHECK_EQ(w.asked(), "");
}

// ---- 503 at each question

TEST(busy_at_the_name) {
    World w;
    w.services.says("id", "", 503);
    CHECK_EQ(w.find(named("Quiet Harbour")), "error!");
    CHECK_EQ(w.asked(), "id*3");
    CHECK(!w.store->identity("quietharbour", ""));
    CHECK_EQ(w.find(named("Quiet Harbour")), "error!");            // for ten minutes nobody is asked
    CHECK_EQ(w.asked(), "");
    w.namesakes("Quiet Harbour", {kA});
    w.finder->forgetFailures();
    CHECK_EQ(w.find(named("Quiet Harbour")), "Quiet Harbour a OnlyOne alone!");
    w.services.says("id", "", 503);
    CHECK_EQ(w.find(named("Echo")), "error!");
    w.namesakes("Echo", {kA});
    w.clock->sleep(std::chrono::minutes(11));
    CHECK_EQ(w.find(named("Echo")), "Echo a OnlyOne alone!");
}

TEST(busy_with_the_id_in_the_tags) {
    World w;
    w.services.says("id", "", 503);
    const ArtistQuery query{.artists = {{.name = "Echo", .mbid = kB}}};
    CHECK_EQ(w.find(query), "Echo b Tag ?; error!");
    CHECK_EQ(w.find(query), "Echo b Tag ?; error!");
    CHECK_EQ(w.asked(), "");
}

TEST(busy_at_the_release) {
    World w;
    w.services.says("release", "", 503);
    w.namesakes("Echo", {kA});
    ArtistQuery query = onAlbum("Echo");
    query.releaseId = kB;
    CHECK_EQ(w.find(query), "error!");
    CHECK_EQ(w.asked(), "release*3");
    w.release("release", "Echo", kB);
    w.finder->forgetFailures();
    CHECK_EQ(w.find(query), "Echo b Release ?; Echo b Release shared!");
}

// An old guess for the name is no answer to who is on the release.
TEST(busy_after_the_release) {
    World w;
    w.namesakes("Echo", {kA, kB});
    CHECK_EQ(w.find(named("Echo")), "Echo a Guess shared!");
    w.clock->sleep(std::chrono::days(8));
    w.release("release", "Echo", kB);
    w.services.says("id", "", 503);
    ArtistQuery query = onAlbum("Echo");
    query.releaseId = kB;
    CHECK_EQ(w.find(query), "Echo b Release ?; error!");
    CHECK_EQ(w.find(query), "Echo b Release ?; error!");
    CHECK_EQ(w.asked(), "");
    CHECK_EQ(w.find(named("Echo")), "Echo a Guess shared; error!");   // told already
}

TEST(busy_at_the_album) {
    World w;
    w.services.says("album", "", 503);
    w.namesakes("Echo", {kA, kB});
    CHECK_EQ(w.find(onAlbum("Echo")), "Echo a Guess shared!");
    CHECK(!w.store->identity("echo", "floods"));
    CHECK_EQ(w.find(onAlbum("Echo")), "Echo a Guess shared!");
    CHECK_EQ(w.asked(), "");
    w.release("album", "Echo", kB);
    w.clock->sleep(std::chrono::minutes(11));
    CHECK_EQ(w.find(onAlbum("Echo")), "Echo b Release shared!");
}

TEST(cancelled_or_gone) {
    World w;
    w.namesakes("Echo", {kA});
    int told = 0;
    const CancelToken cancel;
    w.finder->find(named("Echo"), w.keepFor, cancel, [&](const auto&, bool) { ++told; });
    cancel.cancel();
    w.pass(2000);
    CHECK_EQ(told, 0);
    CHECK_EQ(w.asked(), "");
    w.finder->find(named("Echo"), w.keepFor, {}, [&](const auto&, bool) { ++told; });
    w.executor->runAll();
    w.finder.reset();
    w.pass(2000);
    CHECK_EQ(told, 0);
}
