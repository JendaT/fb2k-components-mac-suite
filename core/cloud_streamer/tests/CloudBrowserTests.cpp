#include "cloud_streamer/CloudBrowser.h"
#include "FakeCloud.h"

using namespace jl;
using namespace jl::cloud_streamer;

namespace {
using Texts = std::vector<std::string>;

struct Host final : BrowserHost {
    std::string field, search;
    std::int64_t site = 0;
    Texts told;                                                    // what the panel was asked to do, in order
    std::shared_ptr<int> held = std::make_shared<int>();
    std::string searchText() override { return field; }
    void setSearchText(const std::string& text) override { field = text; told.push_back("field " + text); }
    void rowsChanged() override { told.push_back("rows"); }
    void stateChanged() override { told.push_back("state"); }
    void siteChanged() override { told.push_back("site"); }
    void addToPlaylist(const std::string& location, bool play) override { told.push_back((play ? "play " : "add ") + location); }
    std::int64_t savedSite() override { return site; }
    void saveSite(std::int64_t s) override { site = s; }
    std::string savedSearch() override { return search; }
    void saveSearch(const std::string& query) override { search = query; }
    std::shared_ptr<void> untilTyped() override { return held; }
    Texts take() { return std::exchange(told, {}); }
};

struct Panel {
    FakeCloud own;
    FakeCloud& world;
    Host host;
    std::unique_ptr<CloudBrowser> browser;
    explicit Panel(std::int64_t site = 0) : world(own) { start(site); }
    Panel(FakeCloud& shared, std::int64_t site) : world(shared) { start(site); }
    void start(std::int64_t site) {
        world.ytDlp.answer = FakeCloud::kTwoTracks;
        host.site = site;
        browser = std::make_unique<CloudBrowser>(world.cloud, host);
    }
    void run() { world.executor->runAll(); }
    void type(const std::string& text) { host.field = text; browser->typed(); }
    void find(const std::string& text) { host.field = text; browser->submit(); run(); }
    std::string shows() const { return browser->statusText() + " / " + browser->buttonTitle(); }
    std::size_t rows() const { return browser->rows().size(); }
};
KeyInput pressed(Key key, unsigned modifiers = 0) { return {.key = key, .text = {}, .modifiers = modifiers}; }
}

TEST(sites) {
    const Texts names = {"SoundCloud", "Mixcloud", "YouTube"};
    for (std::int64_t i = 0; i < 3; ++i) {
        Panel p(i);
        CHECK_EQ(static_cast<std::int64_t>(p.browser->site()), i);
        CHECK_EQ(p.browser->placeholder(), "Search " + names.at(static_cast<std::size_t>(i)) + "...");
    }
    for (const std::int64_t unknown : {std::int64_t{3}, std::int64_t{-1}, std::int64_t{1} << 32}) CHECK(Panel(unknown).browser->site() == SearchSite::SoundCloud);
}

TEST(open) {
    Panel p;
    p.browser->open();
    CHECK(p.host.take() == (Texts{"site", "state"}));
    CHECK_EQ(p.shows(), "Enter a search term / Search");

    Panel again(2);
    again.host.search = " a ";                                     // not trimmed
    again.browser->open();
    CHECK(again.host.take() == (Texts{"site", "state", "field  a ", "state"}));
    CHECK_EQ(again.shows(), "Searching... / Cancel");
    CHECK(again.browser->searching());
    again.run();
    CHECK(again.world.ytDlp.searches() == Texts{"ytsearch50: a "});
    CHECK(again.world.ytDlp.specs.back().timeLimit == std::chrono::seconds(30));
    CHECK(again.host.take() == (Texts{"state", "rows"}));
    CHECK_EQ(again.shows(), "2 results / Search");
    CHECK(!again.browser->searching());
}

TEST(statusCounts) {
    Panel p;
    p.world.ytDlp.answer = R"({"entries": [{"id": "1", "title": "A", "url": "https://soundcloud.com/a/b"}]})";
    p.find("a");
    CHECK_EQ(p.browser->statusText(), "1 result");
    p.browser->cancel();                                           // nothing is running
    CHECK_EQ(p.browser->statusText(), "1 result");
}

TEST(whatStaysOnShow) {
    Panel p;
    p.find("a");
    p.host.field = "\xE3\x80\x80 b\t\n";
    p.browser->buttonPressed();
    CHECK_EQ(p.host.search, "b");
    CHECK_EQ(p.shows(), "Searching... / Cancel");
    CHECK_EQ(p.rows(), 2);
    p.browser->buttonPressed();                                    // cancels
    CHECK_EQ(p.shows(), "Enter a search term / Search");
    p.run();
    CHECK(p.world.ytDlp.searches() == Texts{"scsearch50:a"});
    CHECK_EQ(p.shows(), "Enter a search term / Search");           // not that it was cancelled
    CHECK_EQ(p.rows(), 2);

    // yt-dlp says that it found nothing as an error, which keeps the rows; Mixcloud with an empty list, which doesn't.
    p.world.ytDlp.answer = R"({"entries": []})";
    p.find("b");
    CHECK(p.browser->state() == CloudBrowser::State::Error);
    CHECK_EQ(p.shows(), "No results found / Search");
    CHECK_EQ(p.rows(), 2);
    p.world.ytDlp.failure = "ERROR: it broke";
    p.find("b");
    CHECK(p.browser->state() == CloudBrowser::State::Error);
    CHECK_EQ(p.browser->statusText(), "ERROR: it broke");
    p.host.site = 1;
    CloudBrowser mixcloud(p.world.cloud, p.host);
    mixcloud.search("b");
    p.run();
    CHECK(mixcloud.state() == CloudBrowser::State::NoResults);
    CHECK_EQ(mixcloud.statusText(), "No results found");

    p.host.field = " ";
    p.browser->submit();
    CHECK_EQ(p.shows(), "Enter a search term / Search");
    CHECK_EQ(p.rows(), 0);
    CHECK_EQ(p.host.search, "b");                                  // for the next panel
}

TEST(anotherSite) {
    Panel p;
    p.find("a");
    p.host.take();
    p.host.field = " b ";
    p.browser->setSite(SearchSite::YouTube);
    CHECK_EQ(p.host.site, 2);
    CHECK_EQ(p.browser->placeholder(), "Search YouTube...");
    CHECK_EQ(p.rows(), 0);
    CHECK(p.host.take() == (Texts{"site", "rows", "state", "state"}));
    p.run();
    CHECK(p.world.ytDlp.searches() == (Texts{"scsearch50:a", "ytsearch50:b"}));
}

TEST(clearingDoesNotCancel) {
    Panel p;
    p.host.field = "a";
    p.browser->submit();
    p.type("");
    CHECK_EQ(p.shows(), "Enter a search term / Search");
    p.run();
    CHECK_EQ(p.shows(), "2 results / Search");                     // under an empty field
    CHECK_EQ(p.rows(), 2);

    p.host.field = "a";
    p.browser->submit();
    p.host.field = "";
    p.browser->setSite(SearchSite::Mixcloud);
    p.run();
    CHECK_EQ(p.shows(), "2 results / Search");                     // SoundCloud's, under Mixcloud
}

TEST(typing) {
    Panel p;
    p.type("a");
    p.world.executor->advance(Millis(499));
    p.type("ab");
    p.world.executor->advance(Millis(499));
    CHECK_EQ(p.shows(), "Enter a search term / Search");
    CHECK_EQ(p.host.held.use_count(), 2);
    p.host.field = " abc ";                                        // the field as it is when the time is up
    p.world.executor->advance(Millis(1));
    CHECK_EQ(p.shows(), "Searching... / Cancel");
    CHECK_EQ(p.host.search, "abc");
    CHECK_EQ(p.host.held.use_count(), 1);
    p.run();
    CHECK(p.world.ytDlp.searches() == Texts{"scsearch50:abc"});

    p.type("d");
    p.world.executor->setTracking(true);                           // not while a menu is open
    p.world.executor->advance(Millis(5000));
    CHECK(!p.browser->searching());
    p.world.executor->setTracking(false);
    p.world.executor->advance(Millis(0));
    CHECK(p.browser->searching());
    p.run();

    p.type("e");
    p.type(" \n");
    CHECK_EQ(p.rows(), 0);
    CHECK_EQ(p.host.held.use_count(), 1);                          // no delay is left
    p.world.executor->advance(Millis(5000));
    CHECK_EQ(p.shows(), "Enter a search term / Search");
    CHECK_EQ(p.host.search, "d");
    p.type("f");
    p.browser->submit();                                           // Return doesn't wait, and the delay is over
    p.run();
    p.world.executor->advance(Millis(5000));
    CHECK(!p.browser->searching());
    CHECK_EQ(p.world.ytDlp.searches().size(), 3);
}

TEST(typingUndoesCancel) {
    Panel p;
    p.host.field = "a";
    p.browser->submit();
    p.type("b");
    CHECK(p.browser->keyPressed(pressed(Key::Escape), {}));
    CHECK(!p.browser->searching());
    p.world.executor->advance(Millis(500));
    CHECK(p.browser->searching());
}

TEST(keys) {
    Panel p;
    p.find("a");
    p.host.take();
    CHECK(p.browser->keyPressed(pressed(Key::Return), {}));        // nothing is selected
    CHECK(p.browser->keyPressed(pressed(Key::Return), 2));         // nor is there such a row
    CHECK(p.host.take().empty());
    CHECK(p.browser->keyPressed(pressed(Key::Return), 0));
    CHECK(p.browser->keyPressed(pressed(Key::Return, ModShift | ModAlt | ModMacControl), 0));
    CHECK(p.browser->keyPressed(pressed(Key::Return, ModPrimary), 1));
    CHECK(p.host.take() == (Texts{"add soundcloud://dj-one/alpha", "add soundcloud://dj-one/alpha", "play soundcloud://dj-two/beta"}));
    for (const Key other : {Key::None, Key::Up, Key::Space, Key::Character, Key::Delete}) CHECK(!p.browser->keyPressed(pressed(other), 0));
    CHECK(p.host.take().empty());

    p.browser->submit();
    CHECK(p.browser->keyPressed(pressed(Key::Escape), 0));
    CHECK_EQ(p.rows(), 2);
    CHECK_EQ(p.host.field, "a");
    CHECK(p.browser->keyPressed(pressed(Key::Escape), 0));
    CHECK_EQ(p.rows(), 0);
    CHECK_EQ(p.host.field, "");
    CHECK_EQ(p.host.search, "a");
    CHECK_EQ(p.shows(), "Enter a search term / Search");
}

TEST(doubleClick) {
    Panel p;
    p.find("a");
    p.host.take();
    p.browser->doubleClicked({});                                  // below the rows
    p.browser->doubleClicked(2);
    CHECK(p.host.take().empty());
    p.browser->doubleClicked(1);
    CHECK(p.host.take() == Texts{"play soundcloud://dj-two/beta"});
}

TEST(rowMetrics) {
    CHECK_EQ(BrowserMetrics::kPicture, 40);
    CHECK_EQ(BrowserMetrics::kPictureRadius, 4);
    CHECK_EQ(BrowserMetrics::kTitleColumn, 200);
}

TEST(metadataComesFirst) {
    Panel p;
    p.find("a");
    CHECK_EQ(p.browser->dragged(2), "");
    CHECK(!p.world.cloud.metadata->get("soundcloud://dj-one/alpha"));
    CHECK_EQ(p.browser->dragged(0), "soundcloud://dj-one/alpha");
    const auto info = p.world.cloud.metadata->get("soundcloud://dj-one/alpha");
    CHECK(info && info->title == "Alpha" && info->artist == "DJ One" && info->duration == 225);
    p.run();
    CHECK_EQ(p.world.http->requests().back().url, "https://img.example/alpha.png");
    p.browser->add(1, false);                                      // it has no picture
    CHECK(p.world.cloud.metadata->get("soundcloud://dj-two/beta").has_value());
    p.run();
    CHECK_EQ(p.world.http->requests().size(), 1);
}

TEST(panelsDoNotCancelEachOther) {
    Panel p;
    Panel other(p.world, 0);
    p.host.field = "a";
    p.browser->submit();
    other.host.field = "b";
    other.browser->submit();
    p.browser->submit();                                           // its own earlier one goes
    p.run();
    CHECK(p.world.ytDlp.searches() == (Texts{"scsearch50:b", "scsearch50:a"}));
    CHECK_EQ(other.rows(), 2);
}

TEST(closed) {
    Panel p;
    p.host.field = "a";
    p.browser->submit();
    p.world.executor->runLane(CloudSearchDispatcher::laneName(SearchClient::Browser, SearchSite::SoundCloud));
    p.host.take();
    p.browser = nullptr;                                           // the answer is on its way
    p.run();
    CHECK(p.host.take().empty());
    CHECK_EQ(p.world.ytDlp.searches().size(), 1);

    p.start(0);
    p.host.field = "a";
    p.browser->submit();
    p.browser = nullptr;                                           // before it was asked
    p.run();
    CHECK_EQ(p.world.ytDlp.searches().size(), 1);

    p.start(0);
    p.type("b");
    p.browser = nullptr;
    CHECK_EQ(p.host.held.use_count(), 1);
    p.world.executor->advance(Millis(5000));
    CHECK_EQ(p.host.search, "a");
}

TEST(afterQuit) {
    Panel p;
    p.world.cloud.quit();
    p.find("a");
    CHECK_EQ(p.shows(), "Searching... / Cancel");                  // nobody answers any more
}
