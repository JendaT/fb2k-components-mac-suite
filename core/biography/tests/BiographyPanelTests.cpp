#define _CRT_SECURE_NO_WARNINGS                                    // getenv
#include "biography/BiographyPanel.h"
#include "FakePages.h"
using namespace jl;
using namespace jl::biography;

namespace {
const std::string kId = "0a1b2c3d-1111-2222-3333-444455556666";
std::optional<ArtistQuery> by(const std::string& artist, const std::string& album = {}) { return ArtistQuery{.artists = {{.name = artist}}, .album = album}; }
constexpr Millis kSettle{300}, kNoSpinner{200};

// The panel, as lines of what it was told. Of the pages that follow each other only the last one.
struct View final : PanelView {
    std::vector<std::string> told;
    std::function<void()> whileOpening;                            // what a modal lightbox lets happen before it reads its pictures
    std::string take() {                                           // what came since the last time
        std::string all;
        for (const std::string& s : told) all += (all.empty() ? "" : "; ") + s;
        told.clear();
        return all;
    }
    void showPage(const ArtistPage& page) override {
        if (!told.empty() && told.back().starts_with("PAGE")) told.pop_back();
        told.push_back("PAGE " + page.who.name + ": " + (page.texts.empty() ? "-" : page.texts[0].text) + list(page.images) + (page.pending() ? " ..." : ""));
    }
    void showMessage(const std::string& text, bool retry) override { told.push_back(text + (retry ? " [Try Again]" : "")); }
    void showLoading(const std::string& text) override { told.push_back(text); }
    void openLightbox(const std::vector<ArtistImage>& images, std::size_t index) override {
        if (whileOpening) whileOpening();
        told.push_back("lightbox" + list(images) + " at " + std::to_string(index));
    }
    // "chooser: message [Try Again] | a row (its note)* | only: the album*"; "*": it is on.
    void showChooser(const ChooserPage& page) override {
        std::string line = "chooser: " + page.message + (page.loading ? " (busy)" : "") + (page.retry ? " [Try Again]" : "");
        for (const ChooserRow& r : page.rows) line += " | " + r.title + (r.note.empty() ? "" : " (" + r.note + ")") + (r.checked ? "*" : "");
        if (!page.onlyAlbum.empty()) line += " | " + page.onlyAlbum + (page.isOnlyAlbum ? "*" : "");
        told.push_back(line);
    }
    void closeChooser() override { told.push_back("chooser closed"); }
    static std::string list(const std::vector<ArtistImage>& images) {
        std::string all;
        for (const ArtistImage& i : images) all += " " + i.url;
        return all;
    }
};

struct World : PagesWorld {
    std::shared_ptr<ArtistPages> pages = makePages();
    View view;
    std::unique_ptr<BiographyPanel> panel = open(view);

    World() {
        view.take();
        knows("Quiet Harbour", "Slow songs.");
    }
    std::unique_ptr<BiographyPanel> open(View& v) {
        auto made = std::make_unique<BiographyPanel>(v, pages, executor);
        made->open();
        return made;
    }
    // Last.fm has this, and Fanart.tv two pictures.
    void knows(const std::string& name, const std::string& text) {
        namesakes(name, {kId});
        lastFm(name, text);
        fanartTv();
    }
    void nobodyKnows() {
        services.replies.clear();
        services.says("id", "{}");
        services.says("lastfm", R"({"error": 6, "message": "no"})");
        services.says("audiodb", R"({"artists": null})");
        services.says("deezer", R"({"data": []})");
    }
    std::string after(const std::string& artist, int ms = 9000) {
        panel->setTrack(artist.empty() ? std::nullopt : by(artist));
        pass(ms);
        return view.take();
    }
};
const std::string kWhole = "PAGE Quiet Harbour: Slow songs. http://f http://g";
}

TEST(from_the_start_to_the_page) {
    World w;
    View view;
    const auto panel = w.open(view);
    CHECK_EQ(view.take(), "No track playing");
    w.executor->runAll();
    CHECK_EQ(view.take(), "");
    CHECK_EQ(w.asked(), "");
    CHECK_EQ(w.after("Quiet Harbour"), kWhole);                    // no spinner: all of it was there within its time
    CHECK_EQ(w.after("Quiet Harbour"), "");                        // the next track
    CHECK_EQ(w.after(""), "No track playing");
    CHECK_EQ(w.after(""), "");
    w.forgetAsked();
    CHECK_EQ(w.after("Quiet Harbour"), kWhole);                    // from what is kept
    CHECK_EQ(w.asked(), "");
}

TEST(a_track_without_an_artist) {
    World w;
    w.after("Quiet Harbour");
    w.panel->setTrack(ArtistQuery{.title = "Untitled"});
    CHECK_EQ(w.view.take(), "This track has no artist tag.");
    w.panel->setTrack(ArtistQuery{.title = "Untitled 2"});
    CHECK_EQ(w.view.take(), "");
    w.panel->setTrack(std::nullopt);
    CHECK_EQ(w.view.take(), "No track playing");
}

// Another title asks for the same page, another album may have another artist of that name.
TEST(what_makes_another_lookup) {
    World w;
    w.after("Quiet Harbour");
    ArtistQuery query = *by("Quiet Harbour");
    query.title = "Second song";
    query.artists.push_back({.name = "Guest"});
    w.namesakes("Quiet Harbour", {kId, "b0000000-0000-0000-0000-000000000000"});
    w.store->clear();
    w.forgetAsked();
    w.panel->setTrack(query);
    w.pass(9000);
    CHECK_EQ(w.view.take() + w.asked(), "");
    query.album = "Floods";
    w.panel->setTrack(query);
    w.pass(9000);
    CHECK(w.asked().starts_with("album "));
}

TEST(the_spinner_comes_late) {
    World w;
    w.panel->setTrack(by("Quiet Harbour"));
    w.executor->advance(kSettle + kNoSpinner - Millis(1));
    CHECK_EQ(w.view.take(), "");
    w.executor->advance(Millis(1));
    CHECK_EQ(w.view.take(), "Loading biography for Quiet Harbour...");
    w.pass(5000);
    CHECK_EQ(w.view.take(), kWhole);
}

TEST(a_moment_passes_before_the_lookup) {
    World w;
    w.panel->setTrack(by("First"));
    w.executor->advance(kSettle - Millis(1));
    w.panel->setTrack(by("Second"));                                  // the time begins anew
    w.executor->advance(kSettle - Millis(1));
    w.executor->runAll();
    CHECK_EQ(w.asked(), "");
    w.executor->advance(kNoSpinner + Millis(1));
    CHECK_EQ(w.view.take(), "Loading biography for Second...");
    w.panel->setTrack(by("Third"));
    w.panel->setTrack(std::nullopt);
    w.executor->advance(Millis(1000));
    CHECK_EQ(w.view.take(), "No track playing");
}

TEST(not_while_a_menu_is_open) {
    World w;
    w.executor->setTracking(true);
    w.panel->setTrack(by("Quiet Harbour"));
    w.pass(5000);
    CHECK_EQ(w.view.take(), "");
    CHECK_EQ(w.asked(), "");
    w.executor->setTracking(false);
    w.pass(5000);
    CHECK_EQ(w.view.take(), kWhole);
}

TEST(there_and_back) {
    World w;
    w.after("Quiet Harbour");
    w.panel->setTrack(by("Other"));
    w.executor->advance(kSettle - Millis(1));
    w.panel->setTrack(by("Quiet Harbour"));
    w.pass(1000);
    CHECK_EQ(w.view.take(), "");
    CHECK(!w.after("Other").empty());
}

TEST(nothing_found) {
    World w;
    w.nobodyKnows();
    CHECK_EQ(w.after("quiet harbour"), "Nothing found for quiet harbour");
    // Pictures are something.
    w.namesakes("Seen", {kId});
    w.fanartTv();
    CHECK_EQ(w.after("Seen"), "PAGE Seen: - http://f http://g");
}

TEST(nothing_is_said_too_early) {
    World w;
    w.nobodyKnows();
    w.panel->setTrack(by("Quiet Harbour"));
    w.executor->advance(kSettle);
    w.executor->runAll();
    while (w.services.http->waiting() > 1) { w.services.http->deliver(); w.executor->runAll(); }
    w.executor->advance(Millis(1000));
    CHECK_EQ(w.view.take(), "Loading biography for Quiet Harbour...");   // one is still out
    w.pass(3000);
    CHECK_EQ(w.view.take(), "Nothing found for Quiet Harbour");
}

TEST(offline_and_try_again) {
    World w;
    w.allFail();
    w.network->on = false;
    const std::string offline = "You're offline. Nothing is saved for Quiet Harbour yet. [Try Again]", loading = "Loading biography for Quiet Harbour...";
    CHECK_EQ(w.after("Quiet Harbour"), loading + "; " + offline);
    CHECK_EQ(w.after("Quiet Harbour"), "");                        // the artist didn't change
    w.panel->retry();
    CHECK_EQ(w.view.take(), loading);
    w.pass(9000);
    CHECK_EQ(w.view.take(), offline);
    w.knows("Quiet Harbour", "Slow songs.");
    w.panel->retry();
    w.pass(9000);
    CHECK_EQ(w.view.take(), loading + "; " + kWhole);

    // Without an artist there is nothing to retry.
    w.after("");
    w.forgetAsked();
    w.panel->retry();
    w.pass(3000);
    CHECK_EQ(w.view.take(), "");
    CHECK_EQ(w.asked(), "");
}

TEST(offline_and_the_network_returns) {
    World w;
    w.allFail();
    w.network->on = false;
    w.after("Quiet Harbour");
    w.nobodyKnows();
    w.knows("Quiet Harbour", "Slow songs.");
    w.network->set(true);
    CHECK_EQ(w.view.take(), "");                                   // the message stays until there is something
    w.pass(5000);
    CHECK_EQ(w.view.take(), kWhole);
}

TEST(busy) {
    World w;
    w.allFail();
    CHECK_EQ(w.after("Quiet Harbour"), "Loading biography for Quiet Harbour...; The services are busy. Trying again soon.");
    w.nobodyKnows();
    w.knows("Quiet Harbour", "Slow songs.");
    w.pass(70'000);
    CHECK_EQ(w.view.take(), kWhole);
}

// The guess by name alone turns out to be about several artists, of whom nothing else is known.
TEST(a_page_that_is_taken_back) {
    World w;
    w.nobodyKnows();
    w.deezer("Echo");
    w.services.replies.erase("id");
    w.services.says("id", "", 503);
    CHECK_EQ(w.after("Echo"), "Loading biography for Echo...; PAGE Echo: - http://d");
    w.namesakes("Echo", {kId, "b0000000-0000-0000-0000-000000000000"});
    w.pass(70'000);
    CHECK_EQ(w.view.take(), "PAGE Echo: - http://d ...; Loading biography for Echo...; Nothing found for Echo");
    w.panel->pickImage(0);
    CHECK_EQ(w.view.take(), "");
}

TEST(a_click_on_a_picture) {
    World w;
    w.panel->pickImage(0);
    CHECK_EQ(w.view.take(), "");
    w.after("Quiet Harbour");
    w.panel->pickImage(1);
    CHECK_EQ(w.view.take(), "lightbox http://f http://g at 1");
    w.panel->pickImage(2);
    CHECK_EQ(w.view.take(), "");
}

TEST(another_source_s_text) {
    World w;
    w.panel->pickText(BiographySource::LastFm);                    // there is no page yet
    CHECK_EQ(w.view.take(), "");
    w.wikipedia(std::string(400, 'w'));
    CHECK(w.after("Quiet Harbour").starts_with("PAGE Quiet Harbour: www"));
    w.panel->pickText(BiographySource::LastFm);
    CHECK_EQ(w.view.take(), kWhole);
    w.panel->pickImage(1);
    CHECK_EQ(w.view.take(), "lightbox http://f http://g at 1");
    w.lastFm("Quiet Harbour", "New songs.");
    w.pages->refresh(kId);                                         // it stays when the page changes
    w.pass(9000);
    CHECK_EQ(w.view.take(), "PAGE Quiet Harbour: New songs. http://f http://g");
    w.after("");
    CHECK(w.after("Quiet Harbour").starts_with("PAGE Quiet Harbour: www"));   // but not for the next artist, or this one later
}

TEST(the_picked_text_stays_with_the_artist) {
    World w;
    w.wikipedia(std::string(400, 'w'));
    const auto show = [&](const std::string& artist, const std::string& album) {
        w.panel->setTrack(by(artist, album));
        w.pass(9000);
        return w.view.take();
    };
    show("Quiet Harbour", "Floods");
    w.panel->pickText(BiographySource::LastFm);
    w.view.take();
    CHECK_EQ(show("Quiet Harbour", "Tides"), kWhole);
    CHECK_EQ(show("quiet harbour", ""), kWhole);
    // Another artist of that name.
    const std::string other = "b0000000-0000-0000-0000-000000000000";
    w.panel->setTrack(ArtistQuery{.artists = {{.name = "Quiet Harbour", .mbid = other}}});
    w.pass(9000);
    CHECK(w.view.take().find("PAGE Quiet Harbour: www") != std::string::npos);
    // Another name.
    w.panel->pickText(BiographySource::LastFm);
    w.knows("Echo", "Loud songs.");
    CHECK(show("Echo", "").find("PAGE Echo: www") != std::string::npos);
}

TEST(the_artist_changes_while_the_lightbox_is_open) {
    World w;
    w.after("Quiet Harbour");
    w.nobodyKnows();
    w.deezer("Other");
    w.view.whileOpening = [&] { CHECK(w.after("Other").ends_with("PAGE Other: - http://d")); };
    w.panel->pickImage(1);
    CHECK_EQ(w.view.take(), "lightbox http://f http://g at 1");
    // Or the panel is closed.
    w.view.whileOpening = [&] { w.panel.reset(); };
    w.panel->pickImage(0);
    CHECK_EQ(w.view.take(), "lightbox http://d at 0");
}

TEST(a_stop_stops_the_requests) {
    World w;
    w.panel->setTrack(by("Quiet Harbour"));
    w.executor->advance(kSettle);
    w.executor->runAll();
    CHECK(w.services.http->waiting() > 0);
    w.panel->setTrack(std::nullopt);
    w.pass(5000);
    CHECK_EQ(w.services.answered, 0);
    CHECK_EQ(w.view.take(), "No track playing");
}

// Until the next one's time has come, the answer to the one before is shown.
TEST(an_answer_while_the_next_one_waits) {
    World w;
    w.panel->setTrack(by("Quiet Harbour"));
    w.executor->advance(kSettle);
    w.executor->runAll();
    w.panel->setTrack(by("Next"));
    w.services.http->deliverAll();
    w.executor->runAll();
    CHECK(w.view.take().starts_with("PAGE Quiet Harbour: Slow songs."));
    w.executor->advance(kSettle);
    w.executor->runAll();
    CHECK_EQ(w.view.take(), "");                                   // the page stays for a moment
    w.panel->pickImage(9);
    w.executor->advance(kNoSpinner);
    CHECK_EQ(w.view.take(), "Loading biography for Next...");
}

TEST(two_panels) {
    World w;
    View second;
    auto other = w.open(second);
    second.take();
    w.panel->setTrack(by("Quiet Harbour"));
    other->setTrack(by("Quiet Harbour"));
    w.pass(5000);
    CHECK_EQ(w.view.take(), kWhole);
    CHECK_EQ(second.take(), kWhole);

    // One that is closed leaves the other's lookup.
    w.knows("Echo", "Loud songs.");
    w.panel->setTrack(by("Echo"));
    other->setTrack(by("Echo"));
    w.executor->advance(kSettle);
    other.reset();
    w.pass(5000);
    CHECK_EQ(w.view.take(), "PAGE Echo: Loud songs. http://f http://g");
}

TEST(gone) {
    for (const int until : {0, 1, 2, 3}) {                         // while it waits, asks, has the answers, has told
        World w;
        w.panel->setTrack(by("Quiet Harbour"));
        if (until > 0) w.executor->advance(kSettle);
        if (until > 1) { w.executor->runAll(); w.services.http->deliverAll(); }
        if (until > 2) w.executor->runAll();
        w.view.take();
        w.panel.reset();
        w.pass(5000);
        CHECK_EQ(w.view.take(), "");
        CHECK(until > 0 || w.asked().empty());
    }
}

// ---- Who the artist is

namespace {
const std::string kOther = "b0000000-0000-0000-0000-000000000000";
void shared(World& w) {
    w.services.says("id", R"({"artists": [{"id": ")" + kId + R"(", "name": "Quiet Harbour", "disambiguation": "UK band"}, {"id": ")" + kOther + R"(", "name": "Quiet Harbour"}]})");
}
const std::string kNone = " | None of these (search by name only)", kBand = " | Quiet Harbour (UK band)", kUnsaid = " | Quiet Harbour (No description at MusicBrainz)",
                  kAuto = " | Find out automatically (Takes your choice back)";
}

TEST(choosing_among_several) {
    World w;
    shared(w);
    w.after("Quiet Harbour");
    w.forgetAsked();
    w.panel->openChooser();
    CHECK_EQ(w.view.take(), "chooser: " + kBand + "*" + kUnsaid + kNone);   // known already
    w.panel->choose(9, false);
    CHECK_EQ(w.view.take(), "");
    w.panel->choose(1, false);
    CHECK_EQ(w.view.take(), "chooser closed");
    w.pass(9000);
    CHECK(w.choices->chosen("quietharbour", "").artist.mbid == kOther);
    CHECK_EQ(w.view.take(), "Loading biography for Quiet Harbour...; PAGE Quiet Harbour: Slow songs. http://f http://g");
    w.panel->choose(0, false);                                     // it is closed
    CHECK(w.choices->chosen("quietharbour", "").artist.mbid == kOther);

    w.panel->openChooser();
    CHECK_EQ(w.view.take(), "chooser: " + kBand + kUnsaid + "*" + kNone + kAuto);
    w.panel->choose(3, false);
    CHECK_EQ(w.settings->getString("foo_jl_biography.choices", ""), "");
}

TEST(choosing_for_an_album) {
    World w;
    shared(w);
    w.panel->setTrack(by("Quiet Harbour", "Floods"));
    w.pass(9000);
    w.view.take();
    const std::string album = " | Only for the album Floods";
    w.panel->openChooser();
    CHECK_EQ(w.view.take(), "chooser: " + kBand + "*" + kUnsaid + kNone + album);
    w.panel->setTrack(by("Echo"));                                 // the choice is still about the one it was opened for
    w.pass(9000);
    w.view.take();
    w.panel->choose(2, true);
    CHECK(w.choices->chosen("quietharbour", "floods").kind == ArtistChoices::Choice::Kind::NameOnly);
    CHECK(w.choices->chosen("quietharbour", "").kind == ArtistChoices::Choice::Kind::NotMade);

    w.panel->setTrack(by("Quiet Harbour", "Floods"));
    w.pass(9000);
    w.view.take();
    w.panel->openChooser();
    w.pass(9000);
    CHECK(w.view.take().ends_with(kNone + "*" + kAuto + album + "*"));
    w.panel->choose(0, false);                                     // for all albums: this one's doesn't stay before it
    CHECK(w.choices->chosen("quietharbour", "floods").artist.mbid == kId && !w.choices->hasForAlbum("quietharbour", "floods"));
}

TEST(choosing_where_nobody_is_known_yet) {
    World w;
    w.panel->openChooser();                                        // no track
    CHECK_EQ(w.view.take(), "");
    w.after("Quiet Harbour");
    const std::string asking = "chooser: Looking for artists called Quiet Harbour... (busy)";
    w.panel->openChooser();
    CHECK_EQ(w.view.take(), asking);
    w.pass(3000);
    CHECK_EQ(w.view.take(), "chooser:  | Quiet Harbour (No description at MusicBrainz)*" + kNone);
    w.services.says("id", "{}");
    w.panel->openChooser();
    w.pass(3000);
    CHECK_EQ(w.view.take(), asking + "; chooser: MusicBrainz knows nobody called Quiet Harbour." + kNone);
    w.services.fails("id");
    w.panel->retryChooser();
    w.pass(30'000);
    CHECK_EQ(w.view.take(), asking + "; chooser: MusicBrainz, which knows who is called Quiet Harbour, doesn't answer. [Try Again]" + kNone);
    w.panel->retryChooser();
    w.panel->chooserClosed();
    w.pass(30'000);
    CHECK_EQ(w.view.take(), asking);                               // the answer comes to nobody
    w.panel->retryChooser();
    CHECK_EQ(w.view.take(), "");

    w.settings->setString("foo_jl_biography.choices", "damaged");
    w.panel->openChooser();
    CHECK_EQ(w.view.take(), "");
}
