//
//  WidgetModelTests.cpp
//  foo_jl_scrobble_mac
//
//  fixtures/widget_model.txt with the core alone, and what that file has no
//  words for
//

#include "WidgetWorld.h"
#include "scrobble/WidgetColour.h"
#include "scrobble/WidgetLinks.h"
#include "scrobble/WidgetModel.h"

using namespace widgetworld;

namespace {

/// The size tells them apart
WidgetPicturePtr decoded(const Bytes& file) {
    if (file.size() < 3 || file[0] != 'G') return nullptr;
    return std::make_shared<WidgetPicture>(Size{static_cast<double>(file.size()), 1});
}

class CoreRig final : public Rig {
public:
    CoreRig() {
        begin();
        made->pictures = std::make_shared<WidgetPictures>(w.network, w.executor, decoded);
    }
    ~CoreRig() override { widgets.clear(); }

    struct Widget {
        std::shared_ptr<WidgetViewModel> view;
        std::unique_ptr<WidgetModel> model;
        bool glass = false;                                             // as the platform was told
        std::optional<Colour> background;
    };
    std::map<int, Widget> widgets;

    void settle() override { w.executor->advance(Millis(0)); w.executor->runAll(); }
    void open(int n) override {
        Widget& one = widgets[n];
        one.view = std::make_shared<WidgetViewModel>(nullptr, w.clock, nullptr);
        WidgetModel::Host host;
        host.redraw = [this, n] { redrawn(n); };
        host.changeStyle = [this, n, &one](DisplayStyle style) {
            note(std::string("animated to ") + kStyles[static_cast<std::size_t>(style)]);
            one.view->setStyle(style, {}, false);
            redrawAtTheEnd(n);
        };
        host.changeBackground = [&one] { lookAtBackground(one); };
        host.openUrl = [this](const std::string& url) { note("browser " + url); };
        host.isSeen = [this] { return seen; };
        one.model = std::make_unique<WidgetModel>(*made, one.view, std::move(host));
        lookAtBackground(one);
    }
    void close(int n) override { widgets.erase(n); }
    void show(int n) override { widgets.at(n).model->show(); }
    void hide(int n) override { widgets.at(n).model->hide(); }
    void perform(int n, const WidgetAction& action) override { widgets.at(n).model->perform(action); }
    std::vector<MenuItem> contextMenu(int n) override { return widgets.at(n).model->menuItems(WidgetMenu::Context); }
    void choose(int n, const std::string& path) override {
        std::vector<MenuItem> items = contextMenu(n);
        const MenuItem* chosen = nullptr;
        for (const std::string_view part : text::split(path, "/")) {
            const std::vector<MenuItem>& among = chosen ? chosen->children : items;
            const auto found = std::ranges::find(among, part, &MenuItem::title);
            if (found == among.end()) { note("no such item"); return; }
            chosen = &*found;
        }
        perform(n, actionFor(WidgetMenu::Context, chosen->id));
    }
    Values values(int n) override {
        const Widget& one = widgets.at(n);
        return valuesOf(*one.view, *one.model, one.glass, one.background ? std::to_string(settingOfColour(one.background->value)) : "system");
    }

private:
    static void lookAtBackground(Widget& one) {
        one.glass = one.model->glassBackground();
        one.background = one.model->background();
    }
};

} // namespace

TEST(scenarios) {
    widgetworld::runAll([] { return std::make_unique<CoreRig>(); });
}

namespace {

/// One widget, signed in unless told otherwise. Requests are found by a part of their address or body.
struct Fixture {
    explicit Fixture(bool account = true) {
        if (account) rig.w.secrets->held = {{"lastfm_session", "k1"}, {"lastfm_username", "quietfox"}};
        rig.made->accounts.start();
        rig.w.settings->setInt("foo_scrobble.widget_refresh_interval", 0);
    }
    CoreRig rig;
    fake::World& w = rig.w;

    WidgetModel& model(int n = 1) { return *rig.widgets.at(n).model; }
    WidgetViewModel& view(int n = 1) { return *rig.widgets.at(n).view; }
    void open(int n = 1) {
        rig.open(n);
        rig.show(n);
        rig.settle();
    }
    void run(const std::string& command, const Arguments& a = {}) { widgetworld::run(rig, command, a); }
    std::size_t sent(const std::string& part) const {
        return static_cast<std::size_t>(std::ranges::count_if(w.network->sent, [&](const auto& s) { return s.request.url.find(part) != std::string::npos; }));
    }
    /// The oldest that waits
    bool finish(const std::string& part, const std::string& body) {
        for (std::size_t i = 0; i < w.network->sent.size(); ++i) {
            if (!w.network->sent[i].done || w.network->sent[i].request.url.find(part) == std::string::npos) continue;
            w.network->finish(i, FakeHttp::text(200, body));
            rig.settle();
            return true;
        }
        return false;
    }
    std::vector<std::string> drawnPictures() {
        std::vector<std::string> urls;
        const WidgetPlan plan = view().draw({300, 400}, [&](const std::string& url) -> std::optional<Size> {
            const WidgetPicturePtr p = model().pictureAt(url);
            return p ? std::optional(p->size) : std::nullopt;
        });
        for (const Plan::Step& step : plan) if (const auto* p = std::get_if<Plan::Picture>(&step)) urls.push_back(p->url);
        return urls;
    }
};

const std::string kGif = "GIF89a";

} // namespace

TEST(the_view_has_what_the_model_has) {
    Fixture f;
    f.rig.open(1);
    // This one draws, so it needs to measure
    f.rig.widgets.at(1).model.reset();
    auto& view = f.rig.widgets.at(1).view;
    view = std::make_shared<WidgetViewModel>(std::make_shared<FixedTextMeasurer>(6), f.w.clock, std::make_shared<FixedCalendar>());
    f.rig.widgets.at(1).model = std::make_unique<WidgetModel>(*f.rig.made, view, WidgetModel::Host{[] {}, nullptr, nullptr, nullptr, nullptr});
    f.rig.show(1);
    f.run("kind", {"artists"});
    CHECK(f.finish("getTopArtists", chartReply("artists", "Vela Norn//12, Ada Rook//3, Sleet//2/http://img.example/s.png")));
    CHECK(f.drawnPictures().empty());
    CHECK(f.finish("music/Vela", R"(<meta property="og:image" content="https://img.example/v.jpg">)"));
    CHECK(f.finish("v.jpg", kGif));
    CHECK(f.finish("s.png", kGif));
    CHECK(f.drawnPictures() == (std::vector<std::string>{"https://img.example/v.jpg", "http://img.example/s.png"}));

    f.run("mode", {"tracks"});
    CHECK(f.finish("page=1&user", recentReply("Vela Norn/Slow Tide//https://img.example/v.jpg", f.w.clock->wall())));
    CHECK(f.drawnPictures() == std::vector<std::string>{"https://img.example/v.jpg"});
    f.run("sign-out");
    f.run("mode", {"charts"});
    CHECK(f.drawnPictures().empty());
}

// As the platform's own timers: nothing changes under an open menu
TEST(timers_wait_for_menus) {
    Fixture f;
    f.w.settings->setInt("foo_scrobble.widget_refresh_interval", 5);
    f.w.settings->setInt("foo_scrobble.widget_slideshow_enabled", 1);
    f.w.settings->setInt("foo_scrobble.widget_slideshow_interval", 5);
    f.open();
    const std::size_t before = f.w.network->sent.size();
    f.w.executor->setTracking(true);
    f.w.advance(20);
    CHECK_EQ(f.w.network->sent.size(), before);
    CHECK(f.view().kind() == ChartKind::Albums);
    f.w.executor->setTracking(false);
    f.w.advance(0.1);
    CHECK_EQ(f.sent("getTopAlbums"), 2);
    CHECK(f.view().kind() == ChartKind::Artists);
}

// Out of sight the slideshow stands still, and its interval starts anew
TEST(slideshow_of_a_hidden_widget) {
    Fixture f;
    f.w.settings->setInt("foo_scrobble.widget_slideshow_enabled", 1);
    f.w.settings->setInt("foo_scrobble.widget_slideshow_interval", 5);
    f.open();
    f.w.advance(3);
    f.rig.hide(1);
    f.rig.show(1);
    f.w.advance(4);
    CHECK(f.view().kind() == ChartKind::Albums);
    f.w.advance(2);
    CHECK(f.view().kind() == ChartKind::Artists);
}

TEST(plays_wait_for_menus) {
    Fixture f;
    f.w.settings->setString("foo_scrobble.widget_view_mode", "tracks");
    f.open();
    f.rig.made->accounts.lastFm().scrobbled.notify({.accepted = 1, .ignored = 0});
    f.rig.settle();
    f.w.executor->setTracking(true);
    f.w.advance(30);
    CHECK_EQ(f.sent("page=1&user"), 1);
    f.w.executor->setTracking(false);
    f.w.advance(0.1);
    CHECK_EQ(f.sent("page=1&user"), 2);
}

TEST(odd_intervals) {
    for (const std::int64_t seconds : {std::int64_t{-1}, std::int64_t{0}, INT64_MAX}) {
        Fixture f;
        f.w.settings->setInt("foo_scrobble.widget_refresh_interval", seconds);
        f.w.settings->setInt("foo_scrobble.widget_cache_duration", seconds);
        f.open();
        f.w.advance(5);
        CHECK_EQ(f.sent("getTopAlbums"), 1);
    }
}

// Replies and timers of a widget that is gone reach nobody
TEST(a_closed_widget) {
    Fixture f;
    f.w.settings->setInt("foo_scrobble.widget_refresh_interval", 5);
    f.w.settings->setInt("foo_scrobble.widget_slideshow_enabled", 1);
    f.open();
    f.rig.close(1);
    CHECK(f.finish("getTopAlbums", chartReply("albums", "Vela Norn/Low Water/12/https://img.example/a.png")));
    f.w.advance(40);
    CHECK_EQ(f.sent("a.png"), 0);
    CHECK_EQ(f.sent("getTopAlbums"), 1);
    f.rig.made->accounts.lastFm().changed.notify();
    f.rig.made->auth.signOut();
    f.rig.settle();
}

TEST(closed_between_an_event_and_its_turn) {
    Fixture f;
    f.open();
    f.rig.made->auth.signOut();
    f.rig.close(1);
    f.rig.settle();
    CHECK(f.rig.widgets.empty());
}

// The same midnight in another zone keeps the streak, as in the releases; another one ends it
TEST(time_zone_change) {
    Fixture f;
    StreakCache& known = f.rig.made->streak;
    known.isDiscoveryComplete = true;
    f.open();
    const auto looked = [&] { return f.sent("from=" + std::to_string(wholeSeconds(f.w.clock->wall()) - 7 * 86400)); };
    CHECK_EQ(looked(), 1);                                  // never worked out
    f.rig.hide(1);
    known = {.streakDays = 12, .scrobbledToday = true, .isDiscoveryComplete = true, .calculatedAt = f.w.clock->wall()};
    known.todayMidnight = f.w.calendar->startOfDay(f.w.calendar->local(f.w.clock->wall()).date);
    known.timezoneName = "Europe/Prague";
    f.rig.settle();
    known.discoveryInProgress = false;
    f.rig.show(1);
    CHECK_EQ(looked(), 1);
    f.rig.hide(1);
    f.w.calendar->offset = std::chrono::hours(9);
    f.rig.show(1);
    CHECK_EQ(looked(), 2);
}

TEST(the_client_for_pictures) {
    const HttpClientOptions options = WidgetPictures::httpOptions();
    CHECK(options.cookies && options.diskCache && options.userAgent.empty());
    CHECK_EQ(options.connectionsPerHost, 4);
}

TEST(downloaded_pictures) {
    auto network = std::make_shared<fake::Network>();
    auto executor = std::make_shared<ManualExecutor>();
    int decodedOnMain = 0;
    WidgetPictures pictures(network, executor, [&](const Bytes& file) { decodedOnMain += executor->onMain(); return decoded(file); });
    int came = 0;
    const auto load = [&](const std::string& url, const std::string& body) {
        pictures.load(url, [&](const WidgetPicturePtr& p) { came += p != nullptr; });
        if (network->sent.empty()) return;
        network->finish(network->sent.size() - 1, FakeHttp::text(404, body));
        executor->runAll();
    };
    load("ftp://img.example/a", kGif);
    load("/a", kGif);
    load("", kGif);
    CHECK(network->sent.empty());
    load("https://img.example/a", "<html>");
    CHECK_EQ(came, 0);
    CHECK(!pictures.cached("https://img.example/a"));
    load("https://img.example/a", kGif);                    // whatever the status says
    CHECK_EQ(came, 1);
    CHECK(pictures.cached("https://img.example/a") != nullptr);
    CHECK_EQ(decodedOnMain, 0);
    CHECK(network->sent[0].request.idleTimeout == Millis(15000));
    for (int i = 0; i < 99; ++i) load("https://img.example/" + std::to_string(i), kGif);
    CHECK(pictures.cached("https://img.example/a") != nullptr);
    load("https://img.example/99", kGif);
    CHECK(pictures.cached("https://img.example/a") != nullptr);
    CHECK(!pictures.cached("https://img.example/0"));       // the one that was used least recently
}

TEST(the_account_picture) {
    Fixture f;
    f.open();
    CHECK(!f.model().profilePicture());
    f.run("answer", {"1", R"({"user":{"name":"quietfox","image":[{"size":"large","#text":"https://img.example/me.png"}]}})"});
    CHECK(f.finish("me.png", kGif));
    CHECK(f.model().profilePicture() == f.rig.made->auth.picture());
    CHECK_EQ(f.model().profilePicture()->size(), kGif.size());
    f.run("sign-out");
    CHECK(!f.model().profilePicture());
}

TEST(library_links) {
    CHECK_EQ(libraryUrl("quietfox", ChartPeriod::Weekly, ChartKind::Tracks), "https://www.last.fm/user/quietfox/library/tracks?date_preset=LAST_7_DAYS");
    CHECK_EQ(libraryUrl("a b", ChartPeriod::Overall, ChartKind::Artists), "https://www.last.fm/user/a%20b/library/artists?date_preset=ALL");
    CHECK(isWebUrl("HTTPS://x"));
    CHECK(!isWebUrl("ftp://x") && !isWebUrl("/x") && !isWebUrl("") && !isWebUrl("http"));
}

// A defect of the releases, kept: the slash of a name leads to another page
TEST(slash_in_a_name) {
    ChartItem item;
    item.artist = "AC/DC";
    item.name = "High/Low";
    CHECK_EQ(pageOf(item), "https://www.last.fm/music/AC/DC/High/Low");
}

TEST(context_menu_actions) {
    using Do = WidgetAction::Do;
    const std::vector<MenuItem> items = itemsOf(WidgetMenu::Context, {});
    CHECK_EQ(items.size(), 7);
    CHECK((actionFor(WidgetMenu::Context, items[0].children[2].id) == WidgetAction{Do::SelectPeriod, 2}));
    CHECK((actionFor(WidgetMenu::Context, items[1].children[1].id) == WidgetAction{Do::SelectKind, 1}));
    CHECK((actionFor(WidgetMenu::Context, items[2].children[0].id) == WidgetAction{Do::SelectStyle, 0}));
    CHECK((actionFor(WidgetMenu::Context, items[2].children[1].id) == WidgetAction{Do::SelectStyle, 1}));
    CHECK((actionFor(WidgetMenu::Context, items[4].id) == WidgetAction{Do::RefreshNow}));
    CHECK((actionFor(WidgetMenu::Context, items[6].id) == WidgetAction{Do::ToggleStats}));
}
