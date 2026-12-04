#include "../../../shared/Tests/TestHarness.h"
#include "../src/Artists/SoundCloudMatchCore.h"

using namespace scmatch;

static Profile P(long long id, const char* slug, const char* user, long followers, bool verified = false,
                 std::vector<std::string> tracks = {}, const char* bio = "") {
    Profile p;
    p.id = id; p.slug = slug; p.username = user; p.followers = followers; p.verified = verified;
    p.tracks = std::move(tracks); p.bio = bio;
    return p;
}

static Decision run(const std::string& artist, const std::vector<Profile>& results, const std::vector<std::string>& userTitles = {},
                    const std::vector<std::string>& co = {}, std::vector<Profile>* outCands = nullptr) {
    std::vector<Profile> cands = searchCandidates(artist, results);
    std::vector<Evidence> evs;
    for (size_t i = 0; i < cands.size() && i < 3; i++) evs.push_back(evidence(artist, userTitles, co, cands[i]));
    if (outCands) *outCands = cands;
    return decide(artist, cands, evs);
}

int main() {
    g_context = "nameMatches";
    CHECK(nameMatches("Nasgul", "Nasgul", "nasgul"), "exact");
    CHECK(nameMatches("Alps Core", "ALPSCORE", "x"), "folded equal");
    CHECK(nameMatches("Nasgul", "Nasgulpsy", "nasgulpsy"), "contained in username");
    CHECK(nameMatches("Razael", "Kiro Raza El Fuerte", "kiro-razael-fuerte"), "contained in slug");
    CHECK(!nameMatches("Nas", "Nasgul", "nasgul"), "short artist: no containment");
    CHECK(nameMatches("Nas", "NAS", "nas"), "short artist: equality");
    CHECK(!nameMatches("", "x", "y"), "empty");
    CHECK(nameMatches("Bj\xC3\xB6rk", "Bjork", "bjork"), "accent folded");

    g_context = "normTitle";
    CHECK(normTitle("AlpsCore ft. Narkotika - Addictive Pictures", {"Alpscore"}) == "addictive pictures", "artist prefix + ft");
    CHECK(normTitle("Time Manipulation [193]") == "time manipulation", "bracket bpm");
    CHECK(normTitle("01 - Some Track (Original Mix)") == "some track", "track number + mix");
    CHECK(normTitle("07. Deep Space") == "deep space", "leading number dot");
    CHECK(normTitle("2000 Light Years") == "2000 light years", "4 digits kept");
    CHECK(normTitle("Foo feat. Bar") == "foo", "feat cut");
    CHECK(normTitle("Soft Touch") == "soft touch", "ft inside word kept");
    CHECK(normTitle("Night Drive Extended Mix") == "night drive", "extended mix");
    CHECK(normTitle("Night Drive Radio Edit") == "night drive", "radio edit");
    CHECK(normTitle("Night Drive Remastered") == "night drive", "remastered");
    CHECK(normTitle("A &amp; B") == "a b", "html unescape");
    CHECK(normTitle("Other - Title", {"Alpscore"}) == "other title", "unrelated prefix kept");
    CHECK(normTitle("X & Y - Title") == "title", "several artists prefix stripped");
    CHECK(normTitle("Caf\xC3\xA9 Del Mar") == "cafe del mar", "accent fold");

    g_context = "evidence";
    {
        Profile p = P(1, "a", "Alpscore", 100, false, {"Addictive Pictures (Original Mix)", "Time Manipulation", "Intro"}, "With Narkotika and friends");
        Evidence e = evidence("Alpscore", {"Addictive Pictures", "Intro", "ab", "Unrelated Song"}, {"narkotika", "friends", "alpscoreandco", "va"}, p);
        CHECK(e.titles == (std::vector<std::string>{"addictive pictures"}), "title hit; generic/short ignored");
        CHECK(e.coartists == (std::vector<std::string>{"narkotika"}), "co-artist whole word; junk and own-name excluded");
    }
    {
        Profile p = P(1, "a", "X", 1, false, {"Night Drive Extended"});
        Evidence e = evidence("X", {"Night Drive"}, {}, p);
        CHECK(e.titles.size() == 1, "containment both >= 6 (extended mix stripped anyway)");
        Profile q = P(1, "a", "X", 1, false, {"Nightmare Fuel Deluxe"});
        CHECK(evidence("X", {"Nightmare Fuel"}, {}, q).titles.size() == 1, "containment >= 6");
        Profile r = P(1, "a", "X", 1, false, {"Abcde"});
        CHECK(evidence("X", {"Abcd"}, {}, r).titles.empty(), "containment needs >= 6");
    }
    {
        Profile p = P(1, "a", "X", 1, false, {}, "collab with Alps Core crew");
        CHECK(evidence("X", {}, {"alpscore"}, p).coartists.size() == 1, "multi-word co-artist across words");
        Profile q = P(1, "a", "X", 1, false, {}, "collab with Narkotikaz");
        CHECK(evidence("X", {}, {"narkotika"}, q).coartists.empty(), "whole words only");
    }

    g_context = "pickFollowed";
    {
        CHECK_EQ(pickFollowed("Nasgul", {P(1, "other", "Other", 5)}), -1, "no match");
        std::vector<Profile> pn = {P(1, "pnx-snk", "Pneumatix", 3000, true), P(2, "x", "Another", 5)};
        CHECK_EQ(pickFollowed("Pneumatix", pn), 0, "single followed match");
        std::vector<Profile> alice = {P(1, "alice-d-records", "Alice D Records", 500), P(2, "alice-d-music", "Alice D Music", 2000)};
        CHECK_EQ(pickFollowed("Alice D", alice), 1, "two label accounts: the bigger");
        std::vector<Profile> ex = {P(1, "a", "Alice D Records", 9000), P(2, "alice-d", "Alice D", 10)};
        CHECK_EQ(pickFollowed("Alice D", ex), 1, "one exact-name wins over bigger");
        std::vector<Profile> ex2 = {P(1, "a", "Alice D", 10), P(2, "b", "ALICE D", 50), P(3, "c", "Alice D Rec", 7)};
        CHECK_EQ(pickFollowed("Alice D", ex2), 1, "two exact: most followed of all");
        CHECK(isFollowed(2, ex2) && !isFollowed(9, ex2) && !isFollowed(0, {P(0, "", "", 0)}), "followed by id");
    }

    g_context = "decide";
    {
        std::vector<Profile> c;
        Decision d = run("Nasgul", {P(1, "nasgul", "Nasgul", 9), P(2, "nasgulpsy", "Nasgulpsy", 6128)}, {"Some Track"}, {}, &c);
        CHECK(d.status == Status::Probable, "Nasgul: probable");
        CHECK(d.pick >= 0 && c[(size_t)d.pick].slug == "nasgulpsy", "Nasgul: nasgulpsy");
    }
    {
        Decision d = run("Razael", {P(1, "kiro", "Kiro Raza El Fuerte", 2604), P(2, "razael", "Razael", 622)});
        CHECK(d.status == Status::Unconfirmed, "Razael: unconfirmed");
        CHECK(d.pick == -1, "Razael: no pick");
    }
    {
        Decision d = run("Nobody", {P(1, "x", "Somebody", 5)});
        CHECK(d.status == Status::None, "no name match -> None");
    }
    {
        std::vector<Profile> c;
        Decision d = run("Moldetek", {P(1, "a", "Moldetek", 40, false, {"Deep Hole"}), P(2, "b", "Moldetek Official", 30)}, {"Deep Hole"}, {}, &c);
        CHECK(d.status == Status::Confirmed && c[(size_t)d.pick].slug == "a", "single evidence -> Confirmed");
    }
    {
        std::vector<Profile> c;
        Decision d = run("Dup", {P(1, "a", "Dup", 100, false, {"Alpha Song", "Beta Song"}), P(2, "b", "Dup", 90, false, {"Alpha Song"})},
                         {"Alpha Song", "Beta Song"}, {}, &c);
        CHECK(d.status == Status::Confirmed && c[(size_t)d.pick].slug == "a", "more title hits wins");
        Decision e = run("Dup", {P(1, "a", "Dup", 100, false, {"Alpha Song"}), P(2, "b", "Dup", 90, false, {"Alpha Song"})}, {"Alpha Song"});
        CHECK(e.status == Status::Ambiguous, "equal hits -> Ambiguous");
    }
    {
        Decision d = run("Bigname", {P(1, "a", "Bigname", 5000, true), P(2, "b", "Bigname", 100)});
        CHECK(d.status == Status::Confirmed && d.why == "verified and dominant", "verified dominant");
        Decision e = run("Bigname", {P(1, "a", "Bigname", 5000), P(2, "b", "Bigname", 600)});
        CHECK(e.status == Status::Unconfirmed, "rival above 10%");
        Decision f = run("Bigname", {P(1, "a", "Bigname", 5000), P(2, "b", "Bigname", 500)});
        CHECK(f.status == Status::Probable, "rival at exactly 10%");
        Decision g = run("Smallname", {P(1, "a", "Smallname", 999)});
        CHECK(g.status == Status::Unconfirmed, "under 1000 followers");
    }
    {
        // Pneumatix: the followed, verified account joins the candidates and beats tiny same-name accounts.
        std::vector<Profile> results = {P(2, "pneumatix-1", "Pneumatix", 3), P(3, "pneumatix-2", "Pneumatix", 7)};
        std::vector<Profile> followed = {P(1, "pnx-snk", "Pneumatix", 3000, true, {"Some Song"})};
        std::vector<Profile> cands = searchCandidates("Pneumatix", results, followed);
        CHECK(cands.size() == 3 && cands[0].slug == "pnx-snk", "followed joins and sorts first");
        std::vector<Evidence> evs;
        for (size_t i = 0; i < 3; i++) evs.push_back(evidence("Pneumatix", {"Some Song"}, {}, cands[i]));
        Decision d = decide("Pneumatix", cands, evs);
        CHECK(d.status == Status::Confirmed && cands[(size_t)d.pick].slug == "pnx-snk", "followed verified wins");
    }
    {
        std::vector<Profile> many;
        for (int i = 0; i < 6; i++) many.push_back(P(i, "x", "Name Here", 10 + i));
        CHECK_EQ(searchCandidates("Name Here", many).size(), 4, "top 4 only");
    }

    g_context = "misc";
    CHECK(bigAvatar("https://i1.sndcdn.com/avatars-abc-large.jpg") == "https://i1.sndcdn.com/avatars-abc-t500x500.jpg", "large");
    CHECK(bigAvatar("https://i1.sndcdn.com/avatars-abc-t120x120.png") == "https://i1.sndcdn.com/avatars-abc-t500x500.png", "tNNxNN");
    CHECK(bigAvatar("https://i1.sndcdn.com/avatars-abc-original.jpg") == "https://i1.sndcdn.com/avatars-abc-original.jpg", "other kept");
    CHECK(bigAvatar("") == "", "empty");
    CHECK(isDefaultAvatar("https://a1.sndcdn.com/images/default_avatar_large.png"), "default avatar");
    CHECK(isDefaultAvatar(""), "empty avatar");
    CHECK(!isDefaultAvatar("https://i1.sndcdn.com/avatars-abc-large.jpg"), "real avatar");
    CHECK(spotifyArtistId("see https://open.spotify.com/artist/0TnOYISbd1XYRBk9myaseg?si=x") == "0TnOYISbd1XYRBk9myaseg", "spotify id");
    CHECK(spotifyArtistId("open.spotify.com/artist/short").empty(), "short id rejected");
    CHECK(spotifyArtistId("nothing here").empty(), "no id");
    CHECK(stripClientId("https://api-v2.soundcloud.com/users/1/followings?client_id=abc&limit=200&offset=5") ==
          "https://api-v2.soundcloud.com/users/1/followings?limit=200&offset=5", "strip client_id middle");
    CHECK(stripClientId("https://x/y?limit=1&client_id=abc") == "https://x/y?limit=1", "strip client_id last");
    CHECK(stripClientId("https://x/y?client_id=abc") == "https://x/y", "strip only param");
    CHECK(stripClientId("https://x/y") == "https://x/y", "no query");
    {
        const double day = 24 * 60 * 60;
        CHECK(needsIdRefresh(false, true, 0, 0), "no banner key refreshes once");
        CHECK(!needsIdRefresh(true, true, 5 * day, 5 * day), "fresh photo and banner key: no refresh");
        CHECK(needsIdRefresh(true, true, 31 * day, 31 * day), "photo older than 30 days");
        CHECK(needsIdRefresh(true, false, 0, 2 * day), "missing photo");
        CHECK(!needsIdRefresh(true, false, 0, 0.5 * day), "missing photo but just checked (default avatar)");
    }

    TEST_MAIN_END();
}
