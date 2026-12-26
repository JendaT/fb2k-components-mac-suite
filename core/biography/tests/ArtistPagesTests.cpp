#define _CRT_SECURE_NO_WARNINGS                                    // getenv
#include "FakePages.h"
using namespace jl;
using namespace jl::biography;

namespace {
const std::string kA = "a0000000-0000-0000-0000-000000000000", kB = "b0000000-0000-0000-0000-000000000000";
const std::string kLong(400, 'w');

struct Panel {
    TimerToken interest;
    ArtistPage page;
    int told = 0;
    Panel(const std::shared_ptr<ArtistPages>& pages, const ArtistQuery& query) {
        interest = pages->show(query, [this](const ArtistPage& p) { CHECK(!(told && p == page)); page = p; ++told; });
        CHECK_EQ(told, 0);
    }
    // "Last.fm Slow songs. [name only] | http://f http://g [name only] | Busy | pending"
    std::string line() const {
        std::string out;
        for (const ArtistText& t : page.texts) {
            out += (out.empty() ? "" : " + ") + std::string(sourceName(t.source)) + " " + (t.text == kLong ? "long" : t.text);
            if (t.severalArtists) out += " [several]";
            if (t.nameOnly) out += " [name only]";
        }
        out += " |";
        for (const ArtistImage& i : page.images) out += " " + i.url;
        if (page.imagesNameOnly) out += " [name only]";
        if (page.trouble == ArtistPage::Trouble::Busy) out += " | busy";
        if (page.trouble == ArtistPage::Trouble::Offline) out += " | offline";
        if (page.savedAt) out += " | saved";
        if (page.textPending) out += " | text pending";
        if (page.imagesPending) out += " | images pending";
        return out;
    }
};

struct World : PagesWorld {
    std::shared_ptr<ArtistPages> pages = makePages();
    using PagesWorld::PagesWorld;
    Panel show(const std::string& name, int ms = 12000) { return show(ArtistQuery{.artists = {{.name = name}}}, ms); }
    Panel show(const ArtistQuery& query, int ms) { forgetAsked(); Panel p(pages, query); pass(ms); return p; }
    // An artist that everybody knows.
    void famous(const std::string& name) {
        namesakes(name, {kA});
        lastFm(name, "Slow songs.");
        fanartTv();
        deezer(name);
        wikipedia(kLong);
    }
};
}

TEST(everything_there_is) {
    World w;
    w.famous("Quiet Harbour");
    {
        const Panel p = w.show("quiet harbour");
        CHECK_EQ(p.line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
        CHECK_EQ(p.page.who.name, "Quiet Harbour");
        CHECK(p.page.tags == std::vector<std::string>{"ambient"});
        CHECK(p.page.texts[0].credit.shortened);
        CHECK(p.page.texts[1].credit.pageUrl == "https://www.last.fm/music/Quiet%20Harbour" && p.page.lastFmUrl == p.page.texts[1].credit.pageUrl);   // Last.fm didn't say it
        CHECK_EQ(w.asked(), "audiodb*2 deezer fanarttv id lastfm links wikidata wikipedia");
    }
    // Again, from what is kept, at once.
    const Panel again = w.show("quiet harbour", 0);
    CHECK_EQ(again.line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
    CHECK_EQ(w.asked(), "");
}

TEST(a_short_article_comes_after_last_fm) {
    World w;
    w.famous("Quiet Harbour");
    w.wikipedia("Short.");
    CHECK_EQ(w.show("Quiet Harbour").line(), "Last.fm Slow songs. + Wikipedia Short. | http://f http://g http://d");
}

TEST(pictures_without_a_text) {
    World w;
    w.famous("Quiet Harbour");
    w.lastFm("Quiet Harbour", "");
    w.services.says("links", R"({"relations": []})");
    CHECK_EQ(w.show("Quiet Harbour").line(), " | http://f http://g http://d");
    // Last.fm has never heard of it.
    World u;
    u.famous("Quiet Harbour");
    u.services.says("lastfm", R"({"error": 6, "message": "The artist you supplied could not be found"})");
    CHECK_EQ(u.show("Quiet Harbour").line(), "Wikipedia long | http://f http://g http://d");
}

TEST(nothing_anywhere) {
    World w;
    w.namesakes("x", {});
    w.services.says("lastfm", R"({"error": 6, "message": "no"})");
    w.services.says("audiodb", R"({"artists": null})");
    w.services.says("deezer", R"({"data": []})");
    const std::string asked = "audiodb deezer id lastfm";
    CHECK_EQ(w.show("Nobody").line(), " |");
    CHECK_EQ(w.asked(), asked);
    CHECK_EQ(w.show("Nobody").line(), " |");
    CHECK_EQ(w.asked(), "");                                       // that there is nothing is kept too
    CHECK_EQ(w.show("Various Artists").line(), " |");
    CHECK_EQ(w.show("").line(), " |");
    CHECK_EQ(w.asked(), "");
}

TEST(only_the_summary) {
    World w;
    w.namesakes("Quiet Harbour", {});
    w.services.says("lastfm", R"({"artist": {"name": "Quiet Harbour", "bio": {"content": "<b></b>", "summary": "Slow."}}})");
    CHECK_EQ(w.show("Quiet Harbour").page.texts.at(0).text, "Slow.");
}

TEST(cancelled_halfway) {
    World w;
    w.famous("Quiet Harbour");
    {
        Panel p(w.pages, {.artists = {{.name = "Quiet Harbour"}}});
        w.executor->runAll();
        CHECK(w.services.http->waiting() > 0);
    }
    w.pass(5000);
    CHECK_EQ(w.services.answered, 0);
    // What didn't come isn't kept as nothing.
    CHECK_EQ(w.show("Quiet Harbour").line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
}

TEST(two_panels_share_a_lookup) {
    World w;
    w.famous("Quiet Harbour");
    Panel first(w.pages, {.artists = {{.name = "Quiet Harbour"}}});
    auto second = std::make_unique<Panel>(w.pages, ArtistQuery{.artists = {{.name = "Quiet Harbour"}}});
    w.executor->runAll();
    second.reset();                                                // one closes
    w.pass(6000);
    CHECK_EQ(w.asked(), "audiodb*2 deezer fanarttv id lastfm links wikidata wikipedia");
    CHECK_EQ(first.line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
    // One that comes later has all of it at once.
    Panel third(w.pages, {.artists = {{.name = "Quiet Harbour"}}});
    w.executor->runMain();
    CHECK_EQ(third.line(), first.line());
}

TEST(a_panel_that_goes_when_it_is_told) {
    World w;
    w.famous("Quiet Harbour");
    TimerToken a, b;
    int told = 0;
    a = w.pages->show({.artists = {{.name = "Quiet Harbour"}}}, [&](const ArtistPage&) { ++told; a.reset(); b.reset(); });
    b = w.pages->show({.artists = {{.name = "Quiet Harbour"}}}, [&](const ArtistPage&) { ++told; a.reset(); b.reset(); });
    w.pass(5000);
    CHECK_EQ(told, 1);
    // And the pages, before the panel.
    Panel last(w.pages, {.artists = {{.name = "Quiet Harbour"}}});
    w.pages.reset();
    w.pass(5000);
    CHECK_EQ(last.told, 0);
}

TEST(offline_with_old_data) {
    World w;
    w.famous("Quiet Harbour");
    w.show("Quiet Harbour");
    w.clock->sleep(std::chrono::days(8));
    w.allFail();
    w.network->on = false;
    {
        Panel p(w.pages, {.artists = {{.name = "Quiet Harbour"}}});
        w.executor->runAll();
        CHECK_EQ(p.line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d | text pending | images pending");   // shows while it is renewed
        w.pass(12000);
        CHECK_EQ(p.line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d | offline | saved");
        CHECK(p.page.savedAt && w.clock->wall() - *p.page.savedAt > std::chrono::days(8));
    }
    // Last.fm's text ends after thirty days, Wikipedia's doesn't.
    w.clock->sleep(std::chrono::days(23));
    CHECK_EQ(w.show("Quiet Harbour").line(), "Wikipedia long | http://f http://g http://d | offline | saved");
    CHECK_EQ(w.show("Unheard").line(), " | | offline");
}

TEST(the_network_returns) {
    World w;
    w.famous("Quiet Harbour");
    w.services.fails("deezer");
    w.services.fails("links");
    w.network->on = false;
    Panel p = w.show("Quiet Harbour");
    CHECK_EQ(p.line(), "Last.fm Slow songs. | http://f http://g | offline");
    w.forgetAsked();
    w.pass(30 * 60 * 1000);
    CHECK_EQ(w.asked(), "");                                       // nobody is asked in vain
    w.famous("Quiet Harbour");
    w.network->set(true);
    w.pass(5000);
    CHECK_EQ(w.asked(), "deezer links wikidata wikipedia");        // only what failed
    CHECK_EQ(p.line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
}

TEST(a_busy_service_is_asked_now_and_then) {
    World w;
    w.famous("Quiet Harbour");
    w.services.says("lastfm", "", 503);
    Panel p = w.show("Quiet Harbour", 8000);
    CHECK_EQ(p.line(), "Wikipedia long | http://f http://g http://d | busy");
    w.forgetAsked();
    w.pass(50'000);
    CHECK_EQ(w.asked(), "");
    w.pass(20'000);
    CHECK_EQ(w.asked(), "lastfm*3");
    w.lastFm("Quiet Harbour", "Slow songs.");
    w.pass(130'000);
    CHECK_EQ(p.line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
}

TEST(whether_a_text_failed) {
    const auto failed = [](std::initializer_list<const char*> busy, const std::string& text = "") {
        World w;
        w.famous("Echo");
        w.lastFm("Echo", text);
        w.services.says("links", R"({"relations": []})");
        for (const char* service : busy) w.services.says(service, "", 503);
        const Panel p = w.show("Echo", 9000);
        CHECK_EQ(p.page.trouble == ArtistPage::Trouble::Busy, busy.size() > 0);
        CHECK(!p.page.images.empty() && !p.page.textPending);
        return p.page.textFailed;
    };
    CHECK(!failed({}));
    CHECK(!failed({"deezer"}));
    CHECK(failed({"lastfm"}));
    CHECK(failed({"links"}));
    CHECK(failed({"id"}));                                         // Wikipedia couldn't be asked
}

// A failure isn't kept, but for ten minutes nobody is asked again at another visit.
TEST(after_a_failure) {
    World w;
    w.famous("Quiet Harbour");
    w.services.fails("lastfm");
    w.show("Quiet Harbour", 8000);
    w.lastFm("Quiet Harbour", "Slow songs.");
    CHECK_EQ(w.show("Quiet Harbour", 1000).line(), "Wikipedia long | http://f http://g http://d | busy");
    CHECK_EQ(w.asked(), "");
    w.clock->sleep(std::chrono::minutes(11));
    CHECK_EQ(w.show("Quiet Harbour", 1000).line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
    CHECK_EQ(w.asked(), "lastfm");
}

// As many of them say it: with status 200.
TEST(an_error_in_a_reply_is_not_kept) {
    World w;
    w.famous("Quiet Harbour");
    w.show("Quiet Harbour");
    w.clock->sleep(std::chrono::days(8));
    w.services.says("deezer", R"({"error": {"type": "Exception", "message": "Quota limit exceeded", "code": 4}})");
    w.services.says("wikidata", R"({"error": {"code": "readonly", "info": "The wiki is currently in read-only mode."}})");
    CHECK_EQ(w.show("Quiet Harbour", 40'000).line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d | busy | saved");
    w.clock->sleep(std::chrono::minutes(11));
    w.famous("Quiet Harbour");
    CHECK_EQ(w.show("Quiet Harbour").line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
    CHECK_EQ(w.asked(), "deezer wikidata wikipedia");
}

TEST(one_source_is_slow) {
    World w;
    w.pages = w.makePages({.textFromAudioDb = false, .picturesFromAudioDb = false});
    w.famous("Quiet Harbour");
    Panel p(w.pages, {.artists = {{.name = "Quiet Harbour"}}});
    for (int i = 0; i < 100; ++i) {
        w.executor->runAll();
        // Everybody but Fanart.tv, the one that waits longest.
        const std::size_t first = w.asked().find("fanarttv") == std::string::npos ? 0 : 1;
        if (w.services.http->waiting() > first) w.services.http->deliver(first);
        w.executor->advance(Millis(100));
    }
    w.executor->runAll();
    CHECK_EQ(w.services.http->waiting(), 1);
    CHECK(p.page.imagesPending != p.page.textPending);             // the others are there
    CHECK(p.page.hasContent());
    w.pass(3000);
    CHECK_EQ(p.line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
}

TEST(musicbrainz_is_down) {
    World w;
    w.famous("Quiet Harbour");
    w.services.says("id", "", 503);
    Panel p(w.pages, {.artists = {{.name = "Quiet Harbour"}}});
    w.pass(2800);
    CHECK_EQ(p.line(), " | | text pending | images pending");      // held back
    w.pass(300);
    CHECK_EQ(p.line(), "Last.fm Slow songs. [name only] | http://d [name only] | text pending | images pending");
    w.pass(5000);
    CHECK_EQ(p.line(), "Last.fm Slow songs. [name only] | http://d [name only] | busy");
    CHECK(!w.store->identity("quietharbour", ""));
    // A late answer puts it right.
    w.famous("Quiet Harbour");
    w.pass(70'000);
    CHECK_EQ(p.line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
}

TEST(a_name_that_only_nearly_fits_does_not_count_alone) {
    World w;
    w.services.says("id", "", 503);
    w.lastFm("The Quiet Harbour", "Another one.");
    w.deezer("The Quiet Harbour");
    CHECK_EQ(w.show("Quiet Harbour", 9000).line(), " | | busy");
}

// MusicBrainz has only The Field: the others are asked for Field, and what comes by the ID is marked.
TEST(a_near_miss_at_musicbrainz) {
    World w;
    w.famous("Field");
    w.namesakes("The Field", {kA});
    const Panel p = w.show("Field", 9000);
    CHECK_EQ(p.line(), "Last.fm Slow songs. + Wikipedia long [name only] | http://f http://g http://d [name only]");
    CHECK_EQ(p.page.who.name, "Field");
    for (const auto& r : w.services.http->requests()) if (const auto name = FakeServices::nameOf(r); name == "lastfm" || name == "deezer" || name == "audiodb") CHECK(r.url.find("The") == r.url.npos);
    // Nobody but the guess has anything.
    World g;
    g.namesakes("The Field", {kA});
    g.wikipedia(kLong);
    g.fanartTv();
    CHECK_EQ(g.show("Field", 9000).line(), "Wikipedia long [name only] | http://f http://g [name only]");
}

TEST(james_murray) {
    World w;
    w.famous("James Murray");
    w.namesakes("James Murray", {kB, kA});
    w.services.says("links", R"({"relations": []})");
    w.services.replies.erase("fanarttv");
    const std::string expected = "Last.fm Slow songs. [several] |";
    {
        const Panel tag = w.show({.artists = {{.name = "James Murray", .mbid = kA}}}, 9000);
        CHECK_EQ(tag.line(), expected);
        CHECK_EQ(tag.page.who.certainty, Certainty::Tag);
        CHECK(tag.page.tags == std::vector<std::string>{"ambient"});
    }
    const Panel guess = w.show("James Murray", 9000);
    CHECK_EQ(guess.line(), expected);
    CHECK_EQ(guess.page.who.certainty, Certainty::Guess);
    // With Wikipedia's text, Last.fm's tags would be about somebody else.
    w.wikipedia("Short.");
    w.clock->sleep(std::chrono::days(8));
    Panel both = w.show({.artists = {{.name = "James Murray", .mbid = kA}}}, 9000);
    CHECK_EQ(both.line(), "Wikipedia Short. + Last.fm Slow songs. [several] |");
    CHECK(both.page.tags.empty());
}

TEST(last_fm_says_that_it_mixes) {
    World w;
    w.famous("Asura");
    w.lastFm("Asura", "There are 8 artists with the name Asura: 1) a trio");
    w.services.says("links", R"({"relations": []})");
    CHECK_EQ(w.show("Asura").line(), "Last.fm There are 8 artists with the name Asura: 1) a trio [several] | http://f http://g");
}

TEST(last_fm_says_that_it_mixes_while_musicbrainz_is_down) {
    const std::string text = "There are 8 artists with the name Asura: 1) a trio";
    World w;
    w.famous("Asura");
    w.lastFm("Asura", text);
    w.services.says("id", "", 503);
    CHECK_EQ(w.show("Asura", 9000).line(), "Last.fm " + text + " [several] | | busy");
    // Another name's page says nothing about this one.
    World other;
    other.famous("Asura");
    other.lastFm("The Asura", text);
    other.services.says("id", "", 503);
    CHECK_EQ(other.show("Asura", 9000).line(), " | http://d [name only] | busy");
}

// Else they would come and go.
TEST(pictures_by_name_wait_for_last_fm) {
    for (const bool down : {false, true}) {
        World w;
        w.famous("Asura");
        w.services.replies.erase("fanarttv");
        w.services.says("links", R"({"relations": []})");
        if (down) { w.services.says("id", "", 503); w.show("Asura", 9000); w.store->clear(); w.executor->runAll(); }   // it fails at once now
        Panel p(w.pages, {.artists = {{.name = "Asura"}}});
        w.executor->runAll();
        // Everybody but Last.fm, which is among the first that are asked.
        const auto asked = w.services.http->requests();
        std::size_t lastFm = 0;
        while (lastFm < w.services.http->waiting() && FakeServices::nameOf(asked[asked.size() - w.services.http->waiting() + lastFm]) != "lastfm") ++lastFm;
        CHECK(lastFm < w.services.http->waiting());
        while (lastFm > 0) { w.services.http->deliver(0); --lastFm; }
        const auto pass = [&](int tenths) {
            for (int i = 0; i < tenths; ++i) {
                w.executor->runAll();
                while (w.services.http->waiting() > 1) w.services.http->deliver(1);
                w.executor->runAll();
                w.executor->advance(Millis(100));
            }
        };
        pass(25);
        CHECK_EQ(p.line(), std::string(" |") + (down ? " | busy" : "") + " | text pending | images pending");
        pass(10);
        CHECK_EQ(p.line(), std::string(" | http://d") + (down ? " [name only] | busy" : "") + " | text pending");
    }
}

TEST(images_of_another_artist) {
    World w;
    w.famous("Echo");
    const auto adb = [](const std::string& id) { return R"({"artists": [{"strArtist": "Echo", "strMusicBrainzID": ")" + id + R"(", "strArtistThumb": "http://a"}]})"; };
    w.services.says("audiodb", adb(kB));
    CHECK_EQ(w.show("Echo").line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
    World same;
    same.famous("Echo");
    same.services.says("audiodb", adb(kA));
    CHECK_EQ(same.show("Echo").line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://a http://d");
}

// MusicBrainz knows the credit's first artist, whom the others are then asked about.
TEST(the_name_turns_out_to_be_another) {
    World w;
    w.famous("Echo");
    const Panel p = w.show("Echo feat. Nobody");
    CHECK_EQ(p.line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
    CHECK_EQ(p.page.who.name, "Echo");
    CHECK_EQ(w.show("Echo").line(), p.line());
    CHECK_EQ(w.asked(), "id");
}

// The answer about the whole credit comes when the first artist is asked for already.
TEST(an_answer_that_comes_too_late) {
    World w;
    w.famous("Echo");
    w.lastFm("Echo feat. Nobody", "About both.");
    Panel p(w.pages, {.artists = {{.name = "Echo feat. Nobody"}}});
    std::size_t held = 0;
    for (int i = 0; i < 20; ++i) {
        w.executor->runAll();
        const auto all = w.services.http->requests();
        if (i == 0) { CHECK_EQ(w.services.http->waiting(), all.size()); while (held < all.size() && FakeServices::nameOf(all[held]) != "lastfm") ++held; }
        if (i == 0) for (std::size_t n = all.size(); n-- > 0;) if (n != held) w.services.http->deliver(n);
        if (i > 0) while (w.services.http->waiting() > 1 && p.page.who.name != "Echo") w.services.http->deliver(1);
        w.executor->advance(Millis(100));
    }
    CHECK_EQ(p.page.who.name, "Echo");
    w.services.http->deliver(0);
    w.executor->runAll();
    w.lastFm("Echo", "Slow songs.");
    w.executor->runAll();
    CHECK(p.line().find("About both.") == std::string::npos);
    w.pass(5000);
    CHECK_EQ(p.line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
}

TEST(refresh) {
    World w;
    w.famous("Quiet Harbour");
    Panel p = w.show("Quiet Harbour");
    w.lastFm("Quiet Harbour", "New songs.");
    w.forgetAsked();
    w.pages->refresh("somebody else");
    w.pass(100);
    CHECK_EQ(w.asked(), "");
    w.pages->refresh(p.page.who.key());
    w.executor->runMain();
    CHECK_EQ(p.line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d | text pending | images pending");
    w.pass(6000);
    CHECK_EQ(w.asked(), "audiodb*2 deezer fanarttv id lastfm links wikidata wikipedia");
    CHECK_EQ(p.line(), "Wikipedia long + Last.fm New songs. | http://f http://g http://d");
}

// ---- The user's corrections

namespace {
ArtistChoices::Choice chosen(const std::string& id) { return {.kind = ArtistChoices::Choice::Kind::Artist, .artist = {.mbid = id, .name = "Echo"}}; }
}

TEST(a_choice_reloads_all_panels_with_that_name) {
    World w;
    w.famous("Echo");
    w.namesakes("Echo", {kA, kB});
    Panel one = w.show("Echo"), album = w.show(ArtistQuery{.artists = {{.name = "ECHO"}}, .album = "Floods"}, 12000), other = w.show("Quiet Harbour");
    CHECK_EQ(one.line(), "Wikipedia long + Last.fm Slow songs. [several] | http://f http://g");
    CHECK(one.page.who.certainty == Certainty::Guess && one.page.who.mbid == kA && one.page.canCorrect);
    const int before = one.told, others = other.told;
    CHECK(w.choices->choose("echo", std::nullopt, chosen(kB)));
    w.forgetAsked();
    w.pages->choicesChanged();
    CHECK_EQ(one.told, before);                                    // never inside the call
    w.pass(9000);
    for (const Panel* p : {&one, &album}) CHECK(p->page.who.certainty == Certainty::Chosen && p->page.who.mbid == kB && !p->page.pending());
    CHECK_EQ(other.told, others);
    CHECK_EQ(w.asked(), "audiodb*2 fanarttv*2 links*2 wikidata*2 wikipedia*2");   // each its own lookup

    // None of these: as if nobody shared the name.
    CHECK(w.choices->choose("echo", "floods", {.kind = ArtistChoices::Choice::Kind::NameOnly, .artist = {.mbid = {}, .name = "Echo"}}));
    w.pages->choicesChanged();
    w.pass(9000);
    CHECK_EQ(album.line(), "Last.fm Slow songs. | http://d");
    CHECK(one.page.who.mbid == kB);

    // Taken back.
    CHECK(w.choices->forgetAll());
    w.pages->choicesChanged();
    w.pass(9000);
    CHECK(one.page.who.certainty == Certainty::Guess && one.page.who.mbid == kA && album.page.who.mbid == kA);
}

// What was still being looked for doesn't take the place of the choice.
TEST(a_choice_while_it_is_looked_up) {
    World w;
    w.famous("Echo");
    w.namesakes("Echo", {kA, kB});
    Panel p(w.pages, {.artists = {{.name = "Echo"}}, .album = "Floods"});
    w.executor->runAll();
    CHECK(w.choices->choose("echo", std::nullopt, chosen(kB)));
    w.pages->choicesChanged();
    w.pass(15000);
    CHECK(p.page.who.certainty == Certainty::Chosen && p.page.who.mbid == kB && p.page.who.shared == ArtistIdentity::Shared::Yes);
}

TEST(hidden_pictures) {
    World w;
    w.famous("Echo");
    Panel p = w.show("Echo");
    CHECK_EQ(p.line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
    CHECK(!p.page.hasHidden && !p.page.hasMain);
    CHECK(w.choices->hide(p.page.who.key(), pictureId(p.page.images.at(0)), true) && w.choices->makeMain(p.page.who.key(), pictureId(p.page.images.at(2))));
    w.forgetAsked();
    w.pages->choicesChanged();
    w.pass(100);
    CHECK_EQ(p.line(), "Wikipedia long + Last.fm Slow songs. | http://d http://g");
    CHECK(p.page.hasHidden && p.page.hasMain);
    CHECK_EQ(w.asked(), "");
}

TEST(hidden_while_musicbrainz_is_down) {
    World w;
    w.famous("Echo");
    w.services.says("id", "", 503);
    Panel p = w.show("Echo", 9000);
    CHECK_EQ(p.line(), "Last.fm Slow songs. [name only] | http://d [name only] | busy");
    CHECK(w.choices->hide(p.page.who.key(), pictureId(p.page.images.at(0)), true));
    w.pages->choicesChanged();
    w.pass(100);
    CHECK_EQ(p.line(), "Last.fm Slow songs. [name only] | | busy");
    w.namesakes("Echo", {kA});
    w.pass(100'000);
    CHECK(p.page.who.mbid == kA);
    CHECK_EQ(p.line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g");
    CHECK(w.settings->getString("foo_jl_biography.choices", "").find(kA) != std::string::npos);   // moved to the ID
}

TEST(a_guess_moves_no_corrections) {
    World w;
    w.famous("Echo");
    w.namesakes("Echo", {kA, kB});
    CHECK(w.choices->hide("name:echo", "http://f", true));
    const std::string before = w.settings->getString("foo_jl_biography.choices", "");
    CHECK_EQ(w.show("Echo").line(), "Wikipedia long + Last.fm Slow songs. [several] | http://g");
    CHECK_EQ(w.settings->getString("foo_jl_biography.choices", ""), before);
}

TEST(none_of_these_on_one_album_keeps_its_corrections) {
    World w;
    w.famous("Echo");
    CHECK(w.choices->choose("echo", "floods", {.kind = ArtistChoices::Choice::Kind::NameOnly, .artist = {.mbid = {}, .name = "Echo"}}));
    const auto on = [&](const std::string& album) { return w.show(ArtistQuery{.artists = {{.name = "Echo"}}, .album = album}, 12000); };
    {
        const Panel p = on("Floods");
        CHECK_EQ(p.line(), "Last.fm Slow songs. | http://d");
        CHECK(w.choices->hide(p.page.who.key(), pictureId(p.page.images.at(0)), true));
    }
    const Panel other = on("Tides");
    CHECK(other.page.who.mbid == kA && other.page.who.certainty == Certainty::OnlyOne && !other.page.hasHidden);
    CHECK_EQ(other.line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
    const Panel again = on("Floods");
    CHECK(again.page.images.empty() && again.page.hasHidden);
    CHECK(w.settings->getString("foo_jl_biography.choices", "").find(kA) == std::string::npos);
}

TEST(who_has_the_name) {
    World w;
    w.namesakes("Echo", {kA, kB});
    std::string got;
    const auto ask = [&](const std::string& name) {
        got.clear();
        const TimerToken token = w.pages->namesakes(name, [&](const Result<std::vector<Namesake>>& all) { got += all ? std::to_string(all.value().size()) : "error"; });
        CHECK_EQ(got, "");
        w.pass(30'000);
        return got;
    };
    CHECK_EQ(ask("Echo"), "2");
    CHECK_EQ(ask("Echo feat. Nobody"), "2");                       // by its first part
    CHECK_EQ(ask("Nobody"), "0");
    w.services.fails("id");
    CHECK_EQ(ask("Echo"), "error");
    w.namesakes("Echo", {kA});
    (void)w.pages->namesakes("Echo", [&](const auto&) { got = "told"; });
    w.pass(5000);
    CHECK_EQ(got, "error");
}

// ---- From one source to the next

namespace {
std::string titles(const ArtistPage& page) {
    std::string out;
    for (const ArtistLink& l : page.links) out += (out.empty() ? "" : ", ") + l.title;
    return out;
}
std::string wikidata(const std::string& sitelinks, const std::string& claims = {}) { return R"({"entities": {"Q1": {"sitelinks": {)" + sitelinks + R"(}, "claims": {)" + claims + "}}}}"; }
bool wasAsked(const World& w, std::string_view part) { return std::ranges::any_of(w.services.http->requests(), [&](const HttpRequest& r) { return r.url.find(part) != r.url.npos; }); }
}

TEST(links_and_photos) {
    World w;
    w.famous("Biosphere");
    w.links(R"(, {"type": "bandcamp", "url": {"resource": "https://b"}})");
    w.services.says("wikidata", wikidata(R"("huwiki": {"title": "Az"})", R"("P18": [{"rank": "normal", "mainsnak": {"datavalue": {"value": "A.jpg"}}}])"));
    w.services.says("commons", R"({"query": {"pages": [{"title": "File:A.jpg", "imageinfo": [{"url": "https://c/A.jpg", "width": 600, "height": 600, "mime": "image/jpeg",
        "extmetadata": {"LicenseShortName": {"value": "CC0"}}}]}]}})");
    const Panel p = w.show("Biosphere");
    CHECK_EQ(p.line(), "Last.fm Slow songs. | http://f http://g https://c/A.jpg http://d");
    CHECK_EQ(titles(p.page), "Wikipedia (hu), MusicBrainz, Bandcamp");
    CHECK_EQ(p.page.links.at(0).url, "https://hu.wikipedia.org/wiki/Az");
    CHECK_EQ(p.page.images.at(2).credit.licence, "CC0");
    CHECK_EQ(w.asked(), "audiodb*2 commons deezer fanarttv id lastfm links wikidata");
    CHECK_EQ(w.show("Biosphere", 0).page.links.size(), 3);         // from what is kept
}

TEST(the_languages_of_wikipedia) {
    World w;
    w.famous("Aes Dana");
    w.services.says("wikidata", wikidata(R"("dewiki": {"title": "D"}, "enwiki": {"title": "E"}, "huwiki": {"title": "H"})"));
    const auto shown = [&](std::vector<std::string> languages, int asked) {
        const auto pages = w.makePages({.languages = std::move(languages)});
        w.forgetAsked();
        const Panel p(pages, {.artists = {{.name = "Aes Dana"}}});
        w.pass(12000);
        const auto all = w.services.http->requests();
        CHECK_EQ(std::count_if(all.begin() + static_cast<std::ptrdiff_t>(w.seen), all.end(), [](const HttpRequest& r) { return FakeServices::nameOf(r) == "wikipedia"; }), asked);
        std::string out;
        for (const ArtistText& t : p.page.texts) out += t.language + " ";
        return out + p.page.links.at(0).url;
    };
    CHECK_EQ(shown({"cs", "hu", "de"}, 1), "hu en https://hu.wikipedia.org/wiki/H");
    CHECK_EQ(shown({"cs"}, 1), "en en https://en.wikipedia.org/wiki/E");
    w.wikipedia("Short.");
    w.services.says("wikidata", wikidata(R"("dewiki": {"title": "D"}, "huwiki": {"title": "H"})"));
    w.store->clear();
    CHECK_EQ(shown({"hu", "de"}, 2), "en hu https://hu.wikipedia.org/wiki/H");   // both are short: the first one
}

TEST(the_next_language_fails) {
    World w;
    w.famous("Aes Dana");
    w.lastFm("Aes Dana", "");
    w.wikipedia("Short.");
    w.services.says("wikidata", wikidata(R"("dewiki": {"title": "D"}, "huwiki": {"title": "H"})"));
    bool busy = true;
    w.services.http->setAnswer([&](const HttpRequest& r) -> Result<HttpResponse> {
        if (r.url.find("de.wikipedia") != r.url.npos) return busy ? FakeHttp::text(503, "") : FakeHttp::text(200, PagesWorld::article(kLong));
        const auto found = w.services.replies.find(FakeServices::nameOf(r));
        return found == w.services.replies.end() ? Result<HttpResponse>(HttpResponse{.status = 404}) : found->second;
    });
    const auto pages = w.makePages({.languages = {"hu", "de"}});
    {
        const Panel p(pages, {.artists = {{.name = "Aes Dana"}}});
        w.pass(40'000);
        CHECK_EQ(p.line(), "Wikipedia Short. | http://f http://g http://d | busy");
        for (const auto& [key, fact] : w.store->facts(kA)) CHECK(key.source != BiographySource::Wikipedia || key.kind != FactKind::Text);
        busy = false;
        w.pass(70'000);
        CHECK_EQ(p.line(), "Wikipedia long | http://f http://g http://d");
    }
    // A long one that is kept is better than the short one.
    busy = true;
    w.clock->sleep(std::chrono::days(8));
    const Panel p(pages, {.artists = {{.name = "Aes Dana"}}});
    w.pass(40'000);
    CHECK_EQ(p.line(), "Wikipedia long | http://f http://g http://d | busy | saved");
}

TEST(audiodb_s_text) {
    World w;
    w.famous("Echo");
    w.wikipedia("Short.");
    w.services.says("audiodb", R"({"artists": [{"strArtist": "Echo", "strBiographyEN": "From there.", "strBiographyDE": "Von dort."}]})");
    CHECK_EQ(w.show("Echo").line(), "Last.fm Slow songs. + TheAudioDB From there. + Wikipedia Short. | http://f http://g http://d");
    CHECK_EQ(w.asked(), "audiodb deezer fanarttv id lastfm links wikidata wikipedia");
    // By the name alone it isn't used.
    World none;
    none.famous("Echo");
    none.namesakes("Echo", {});
    none.services.says("audiodb", R"({"artists": [{"strArtist": "Echo", "strBiographyEN": "From there.", "strArtistThumb": "http://a"}]})");
    CHECK_EQ(none.show("Echo").line(), "Last.fm Slow songs. | http://a http://d");
}

TEST(deezer_s_right_one) {
    const std::string linked = R"(, {"type": "free streaming", "url": {"resource": "https://www.deezer.com/artist/7"}})";
    const auto shown = [&](const std::string& byName, std::initializer_list<std::string> ids) {
        World w;
        w.famous("Echo");
        w.namesakes("Echo", ids);
        w.links(linked);
        // The answer to the ID is the entry itself, to a search a list.
        w.services.says("deezer", R"({"id": 7, "picture_xl": "http://seven", "data": [{"id": )" + byName + R"(, "name": "Echo", "picture_xl": "http://d"}]})");
        const Panel p = w.show("Echo");
        return p.line().substr(p.line().find('|')) + (wasAsked(w, "deezer.com/artist/7") ? " by ID" : "");
    };
    CHECK_EQ(shown("8", {kA}), "| http://f http://g http://seven by ID");
    CHECK_EQ(shown("7", {kA}), "| http://f http://g http://d");    // it was the right one
    CHECK_EQ(shown("8", {kA, kB}), "| http://f http://g");         // a shared name: never
}

TEST(last_fm_s_linked_page) {
    World w;
    w.famous("Biosphere");
    w.lastFm("Geir Jenssen", "Slow songs.");
    w.links(R"(, {"type": "last.fm", "url": {"resource": "https://www.last.fm/music/Geir+Jenssen"}})");
    CHECK_EQ(w.show("Biosphere").line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
    CHECK(wasAsked(w, "&artist=Geir%20Jenssen&"));
}

TEST(last_fm_corrects_the_name) {
    const auto shown = [](const std::string& corrected, const std::string& alias) {
        World w;
        w.famous("Biosphere");
        w.lastFm(corrected, "Slow songs.");
        w.services.says("links", R"({"name": "Biosphere", "aliases": [{"name": ")" + alias + R"("}], "relations": []})");
        const Panel p = w.show("Biosphere");
        CHECK(!p.page.textPending);
        return p.line();
    };
    CHECK_EQ(shown("Novelty Waves", "Novelty Waves"), "Last.fm Slow songs. | http://f http://g http://d");
    CHECK_EQ(shown("Somebody Else", "Novelty Waves"), " | http://f http://g http://d");
}

TEST(old_links_will_do) {
    World w;
    w.famous("Echo");
    w.services.fails("wikidata");
    w.show("Echo");
    w.clock->sleep(std::chrono::days(8));
    w.wikipedia(kLong);
    w.services.fails("links");
    CHECK_EQ(w.show("Echo", 20000).line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d | busy");
}

TEST(a_link_that_is_gone) {
    World w;
    w.famous("Echo");
    w.show("Echo");
    w.clock->sleep(std::chrono::days(8));
    w.services.says("links", R"({"relations": []})");
    const Panel p = w.show("Echo");
    CHECK_EQ(p.line(), "Last.fm Slow songs. | http://f http://g http://d");
    CHECK_EQ(titles(p.page), "MusicBrainz");
}

TEST(logos) {
    const auto shown = [](Rules rules) {
        PagesWorld w;
        w.namesakes("Quiet Harbour", {kA});
        w.services.says("fanarttv", R"({"hdmusiclogo": [{"url": "http://logo"}], "musicbanner": [{"url": "http://banner"}], "artistthumb": [{"url": "http://photo"}]})");
        const auto pages = w.makePages(rules);
        Panel p(pages, {.artists = {{.name = "Quiet Harbour"}}});
        w.pass(9000);
        return p.line();
    };
    CHECK_EQ(shown({}), " | http://photo");
    CHECK_EQ(shown({.logos = true}), " | http://photo http://logo http://banner");
}

TEST(rules) {
    PagesWorld w;
    w.namesakes("Echo", {kA});
    w.lastFm("Echo", "Slow songs.");
    w.wikipedia(kLong);
    w.fanartTv();
    const auto shown = [&](const Rules& rules) {
        const auto pages = w.makePages(rules);
        Panel p(pages, {.artists = {{.name = "Echo"}}});
        w.pass(6000);
        return p.line() + (p.page.tags.empty() ? "" : " | tags");
    };
    CHECK_EQ(shown({.textFirst = Rules::TextFirst::LastFm}), "Last.fm Slow songs. + Wikipedia long | http://f http://g | tags");
    CHECK_EQ(shown({.textFromLastFm = false}), "Wikipedia long | http://f http://g");
    CHECK_EQ(shown({.textFromWikipedia = false, .pictures = false, .tags = false}), "Last.fm Slow songs. |");
    CHECK_EQ(shown({.picturesFromFanartTv = false}), "Wikipedia long + Last.fm Slow songs. | | tags");
}

TEST(rules_that_change) {
    World w;
    w.famous("Echo");
    w.services.says("wikidata", R"({"entities": {"Q1": {"sitelinks": {"enwiki": {"title": "It"}, "cswiki": {"title": "To"}}}}})");
    const std::string both = "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d";
    Panel p = w.show("Echo");
    CHECK_EQ(p.line(), both);
    const auto now = [&](const Rules& rules) {
        w.forgetAsked();
        const int before = p.told;
        w.pages->setRules(rules);
        CHECK_EQ(p.told, before);                                  // never inside the call
        w.pass(6000);
        return p.line() + (p.page.tags.empty() ? "" : " | tags");
    };
    CHECK_EQ(now({.textFirst = Rules::TextFirst::LastFm}), "Last.fm Slow songs. + Wikipedia long | http://f http://g http://d | tags");
    CHECK_EQ(now({.textFromLastFm = false}), "Wikipedia long | http://f http://g http://d");
    CHECK_EQ(now({.textFromLastFm = false, .pictures = false}), "Wikipedia long |");
    CHECK_EQ(now({.textFromWikipedia = false, .textFromLastFm = false, .textFromAudioDb = false, .pictures = false}), " |");
    CHECK_EQ(now({.tags = false}), both);
    CHECK_EQ(w.asked(), "");                                       // all of it is kept
    const int before = p.told;
    CHECK_EQ(now({.tags = false}), both);
    CHECK_EQ(p.told, before);                                      // nothing has changed

    // Another language is another question.
    CHECK_EQ(now({.languages = {"cs"}}), both + " | tags");
    CHECK_EQ(w.asked(), "wikipedia");
    CHECK_EQ(p.page.texts.front().language, "cs");

    // What was new enough isn't any more.
    w.clock->sleep(std::chrono::days(2));
    now({.languages = {"cs"}, .tags = false});
    CHECK_EQ(w.asked(), "");
    now({.languages = {"cs"}, .keepFor = std::chrono::hours(24)});
    CHECK_EQ(w.asked(), "audiodb*2 deezer fanarttv lastfm links wikidata wikipedia");
}

TEST(a_source_that_was_off) {
    World w;
    w.famous("Echo");
    const auto pages = w.makePages({.textFromWikipedia = false, .textFromLastFm = false, .pictures = false});
    Panel p(pages, {.artists = {{.name = "Echo"}}});
    w.pass(6000);
    CHECK_EQ(p.line(), " |");
    CHECK_EQ(w.asked(), "audiodb id links");
    w.forgetAsked();
    pages->setRules({});
    w.pass(6000);
    CHECK_EQ(p.line(), "Wikipedia long + Last.fm Slow songs. | http://f http://g http://d");
    CHECK_EQ(w.asked(), "audiodb deezer fanarttv lastfm wikidata wikipedia");
}

// ---- Whose it is

TEST(last_fm_s_page) {
    World w;
    w.famous("Quiet Harbour");
    w.services.says("lastfm", R"({"artist": {"name": "Quiet Harbour", "url": "https://www.last.fm/music/Quiet+Harbour", "tags": {"tag": [{"name": "ambient"}]}}})");
    const Panel p = w.show("Quiet Harbour");
    CHECK(p.page.texts.size() == 1 && p.page.tags.size() == 1);    // its tags alone
    CHECK_EQ(p.page.lastFmUrl, "https://www.last.fm/music/Quiet+Harbour");

    World none;
    none.services.says("lastfm", R"({"error": 6, "message": "no"})");
    CHECK_EQ(none.show("Quiet Harbour").page.lastFmUrl, "");
}

TEST(another_text_first) {
    const WallTime then = fromUnixSeconds(1000);
    const ArtistPage page{.texts = {{.source = BiographySource::Wikipedia, .text = "w"}, {.source = BiographySource::LastFm, .text = "l"},
                                    {.source = BiographySource::AudioDb, .text = "a", .savedAt = then}}};
    const ArtistPage other = withTextOf(page, BiographySource::AudioDb);
    CHECK(other.texts[0].text == "a" && other.texts[1].text == "w" && other.texts[2].text == "l");
    CHECK(other.savedAt == then);
    CHECK(!withTextOf(other, BiographySource::Wikipedia).savedAt);
    CHECK(withTextOf(page, BiographySource::Unknown) == page && withTextOf({}, BiographySource::LastFm) == ArtistPage());
}

// ---- What version 1.1.0 kept

TEST(the_old_text) {
    const auto shown = [](BiographySource source, bool works) {
        PagesWorld w;
        w.executor->runAll();
        {
            const auto db = Database::open(w.file.path, Database::Mode::ReadWrite);
            CHECK(db && db.value()->execute("INSERT INTO artists (artist_name, display_name, mbid, biography, biography_source, cached_at, last_accessed) VALUES ('echo', 'Echo', '" + kB +
                                            "', 'Old text.', " + std::to_string(static_cast<int>(source)) + ", " +
                                            std::to_string(static_cast<std::int64_t>(unixSeconds(w.clock->wall() - std::chrono::days(20)))) + ", 0)"));
        }
        w.allFail();
        if (works) { w.namesakes("Echo", {kA}); w.services.says("lastfm", R"({"error": 6, "message": "no"})"); w.services.says("links", R"({"relations": []})"); }
        const auto pages = w.makePages();
        Panel p(pages, {.artists = {{.name = "Echo"}}});
        w.pass(9000);
        CHECK(p.page.texts.empty() == !p.page.savedAt);
        if (!p.page.texts.empty()) CHECK(source == BiographySource::LastFm ? p.page.texts[0].credit.pageUrl == "https://www.last.fm/music/Echo" : p.page.texts[0].credit.licence == "CC BY-SA 4.0");
        return p.line();
    };
    CHECK_EQ(shown(BiographySource::LastFm, false), "Last.fm Old text. [name only] | | busy | saved");
    CHECK_EQ(shown(BiographySource::Wikipedia, false), "Wikipedia Old text. [name only] | | busy | saved");
    CHECK_EQ(shown(BiographySource::LastFm, true), "Last.fm Old text. | | busy | saved");
    CHECK_EQ(shown(BiographySource::Wikipedia, true), " | | busy");   // it was another artist's
}

TEST(last_fm_s_old_text_is_deleted_at_the_start) {
    PagesWorld w;
    w.executor->runAll();
    const auto left = [&] {
        const auto db = Database::open(w.file.path, Database::Mode::ReadWrite);
        CHECK(db);
        auto rows = db.value()->prepare("SELECT count(*) FROM artists");
        CHECK(rows && rows.value()->step());
        return rows.value()->text(0);
    };
    {
        const auto db = Database::open(w.file.path, Database::Mode::ReadWrite);
        CHECK(db && db.value()->execute("INSERT INTO artists (artist_name, display_name, biography, biography_source, cached_at, last_accessed) VALUES ('echo', 'Echo', 'Old.', 1, 1000, 0)"));
    }
    CHECK_EQ(left(), "1");
    const auto pages = w.makePages();
    w.executor->runAll();
    CHECK_EQ(left(), "0");
}
