//
//  WidgetWorld.h
//  foo_jl_scrobble_mac
//
//  Runs fixtures/widget_model.txt: what the stats widget asks Last.fm for, what
//  it shows and when, and what its menus and clicks do. The format is that of
//  scenarios.txt. Of a widget's values only those that changed are written;
//  "not drawn yet" names those that changed after the last redraw.
//  The file was recorded once from the running code. It is never changed to
//  make a test pass.
//

#pragma once

#include "FakeWorld.h"
#include "scrobble/WidgetModel.h"

namespace widgetworld {

using namespace jl;
using namespace jl::scrobble;
using scenarios::Arguments;
using Values = std::map<std::string, std::string>;

inline constexpr const char* kStates[] = {"loading", "signed out", "empty", "ready", "error"};
inline constexpr const char* kModes[] = {"charts", "tracks"};
inline constexpr const char* kPeriods[] = {"weekly", "monthly", "overall"};
inline constexpr const char* kKinds[] = {"albums", "artists", "tracks"};
inline constexpr const char* kStyles[] = {"grid", "bubbles"};

inline std::string onOff(bool on) { return on ? "on" : "off"; }
/// Seconds since the start of the scenario
inline std::string shownTime(double unixTime) { return std::to_string(std::llround(unixTime) - scenarios::kStart); }

/// One line of a list
inline std::string shownItem(std::int64_t rank, const std::string& artist, const std::string& name, std::int64_t plays, const std::string& album,
                             const std::string& image) {
    return std::to_string(rank) + " " + artist + " - " + name + " x" + std::to_string(plays) + (album.empty() ? "" : " on " + album) + (image.empty() ? "" : " " + image);
}
inline std::string shownPlay(const std::string& artist, const std::string& name, bool now, std::optional<double> at, const std::string& image) {
    return artist + " - " + name + (now ? " now" : "") + (at ? " at " + shownTime(*at) : "") + (image.empty() ? "" : " " + image);
}
/// A widget with the settings of a new profile, before it is shown
inline Values fresh() {
    return {{"state", "loading"}, {"message", ""}, {"refreshing", "off"}, {"user", ""}, {"mode", "charts"}, {"period", "weekly"}, {"kind", "albums"},
            {"track count", "10"}, {"chart", ""}, {"plays", ""}, {"pictures", ""}, {"today", "0"}, {"queued", "0"}, {"updated", ""}, {"streak", "on, 0"},
            {"slideshow", "off, 30 s, screens 15"}, {"style", "grid"}, {"glass", "off"}, {"background", "system"}};
}

/// The last two as the platform shows them
inline Values valuesOf(const WidgetViewModel& v, const WidgetModel& model, bool glass, const std::string& background) {
    const WidgetInfo& i = v.info;
    std::vector<std::string> chart, plays, urls;
    for (const ChartItem& a : model.chart())
        chart.push_back(shownItem(a.rank, a.artist, a.name, a.playcount, a.albumName.value_or(""), a.imageUrl));
    for (const RecentPlay& p : model.plays())
        plays.push_back(shownPlay(p.artist, p.name, p.isNowPlaying, p.playedAt ? std::optional(unixSeconds(*p.playedAt)) : std::nullopt, p.imageUrl));
    for (const auto& [url, picture] : model.pictures()) urls.push_back(url);
    return {
        {"state", kStates[static_cast<std::size_t>(i.state)]},
        {"message", i.message.value_or("")},
        {"refreshing", onOff(i.refreshing)},
        {"user", i.username + (i.hasProfilePicture ? ", picture" : "")},
        {"mode", kModes[static_cast<std::size_t>(v.mode())]},
        {"period", kPeriods[static_cast<std::size_t>(v.period())]},
        {"kind", kKinds[static_cast<std::size_t>(v.kind())]},
        {"track count", std::to_string(i.trackCount)},
        {"chart", joined(chart, "; ")},
        {"plays", joined(plays, "; ")},
        {"pictures", joined(urls, " ")},
        {"today", std::to_string(i.scrobbledToday)},
        {"queued", std::to_string(i.queued)},
        {"updated", i.updated ? shownTime(unixSeconds(*i.updated)) : ""},
        {"streak", onOff(i.streakEnabled) + ", " + std::to_string(i.streakDays) + (i.streakNeedsContinuation ? ", to be continued" : "") +
                       (i.streakDiscoveryInProgress ? ", looking" : "")},
        {"slideshow", onOff(i.slideshowActive) + ", " + std::to_string(i.slideshowInterval) + " s, screens " + std::to_string(i.slideshowScreens)},
        {"style", kStyles[static_cast<std::size_t>(v.style())]},
        {"glass", onOff(glass)},
        {"background", background},
    };
}

struct Rig {
    std::vector<std::string> notes;
    void note(std::string line) { notes.push_back(std::move(line)); }

    fake::World w;
    std::unique_ptr<Scrobbler> made;
    std::map<int, Values> shown, drawn;             // of each widget: as last written here, as last drawn
    std::set<int> asked;
    int current = 1;

    virtual ~Rig() = default;
    void begin() {
        w.network->told = [this](const HttpRequest& r) {
            const std::string line = scenarios::shortRequest(r.method, url::cleanLikeNSURL(r.url).value_or(r.url), std::string(r.body.begin(), r.body.end()));
            note(std::to_string(w.network->sent.size()) + " " + line);
        };
        w.opened = [this](const std::string& url) { note("browser " + url); };
        made = w.scrobbler();
    }
    virtual void settle() = 0;

    // The widget
    virtual void open(int widget) = 0;
    virtual void close(int widget) = 0;
    virtual void show(int widget) = 0;
    virtual void hide(int widget) = 0;
    virtual void perform(int widget, const WidgetAction& action) = 0;
    virtual std::vector<MenuItem> contextMenu(int widget) = 0;
    virtual void choose(int widget, const std::string& path) = 0;   // in the context menu: "Display Style/Grid (Default)"
    virtual Values values(int widget) = 0;
    /// The preferences page has stored something
    void settingChanged(const std::string& what) {
        const std::map<std::string, const char*> keys = {{"displayStyle", Settings::kDisplayStyle.key}, {"streakDisplay", Settings::kStreakDisplay.key},
                                                         {"glassBackground", Settings::kGlassBackground.key}, {"backgroundColor", Settings::kBackgroundColor.key}};
        made->settingChanged.notify(keys.at(what));
    }

    void redrawn(int widget) { drawn[widget] = values(widget); }
    /// Asked to draw, but not at once: it shows what holds then
    void redrawAtTheEnd(int widget) { asked.insert(widget); }
    void look() {
        for (const int n : std::exchange(asked, {})) if (shown.contains(n)) redrawn(n);
        for (auto& [n, before] : shown) {
            const std::string name = n == 1 ? "" : "widget " + std::to_string(n) + " ";
            const Values now = values(n);
            for (const auto& [key, value] : now)
                if (!before.contains(key) || before[key] != value) note(name + key + ": " + value);
            before = now;
            std::vector<std::string> waiting;
            for (const auto& [key, value] : now)
                if (drawn[n][key] != value) waiting.push_back(key);
            if (!waiting.empty()) note(name + "not drawn yet: " + joined(waiting, ", "));
        }
    }
};

inline void describeMenu(Rig& rig, const std::vector<MenuItem>& items, const std::string& indent) {
    for (const MenuItem& i : items) {
        if (i.kind == MenuItem::Kind::Separator) rig.note(indent + "---");
        else rig.note(indent + (i.checked ? "*" : "") + (i.enabled ? i.title : "(" + i.title + ")"));
        describeMenu(rig, i.children, indent + "  ");
    }
}

// Replies. An item is "Artist/Name/plays/image", an artist of a chart "Name//plays/image", a recent track "Artist/Name/now/image" or without the now.
/// The rest behind the third "/"
inline std::string imageIn(std::string_view item) {
    for (int i = 0; i < 3; ++i) {
        const std::size_t slash = item.find('/');
        if (slash == item.npos) return {};
        item.remove_prefix(slash + 1);
    }
    return std::string(item);
}
inline Json picture(std::string url) {
    Json image = Json::object();
    image.set("size", Json::string("extralarge"));
    image.set("#text", Json::string(std::move(url)));
    Json images = Json::array();
    images.push(std::move(image));
    return images;
}
inline std::string chartReply(const std::string& kind, const std::string& list) {
    Json items = Json::array();
    int rank = 0;
    for (const std::string_view one : text::split(list, ", ")) {
        if (one.empty()) continue;
        std::vector<std::string> f;
        for (const std::string_view part : text::split(one, "/")) f.emplace_back(part);
        f.resize(std::max<std::size_t>(f.size(), 3));
        const bool artists = kind == "artists";
        const std::string name = artists ? f[0] : f[1];
        Json item = Json::object();
        item.set("name", Json::string(name));
        if (!artists) {
            Json artist = Json::object();
            artist.set("name", Json::string(f[0]));
            item.set("artist", std::move(artist));
        }
        item.set("playcount", Json::string(f[2]));
        item.set("image", picture(imageIn(one)));
        Json attr = Json::object();
        attr.set("rank", Json::string(std::to_string(++rank)));
        item.set("@attr", std::move(attr));
        // Capitals: it has no page
        if (name != text::upper(name)) item.set("url", Json::string("https://www.last.fm/" + kind + "/" + std::to_string(rank)));
        items.push(std::move(item));
    }
    Json chart = Json::object();
    chart.set(kind == "artists" ? "artist" : kind == "tracks" ? "track" : "album", std::move(items));
    Json reply = Json::object();
    reply.set("top" + kind, std::move(chart));
    return writeJson(reply);
}
inline std::string recentReply(const std::string& list, WallTime now) {
    Json items = Json::array();
    int number = 0;
    for (const std::string_view one : text::split(list, ", ")) {
        if (one.empty()) continue;
        const std::vector<std::string_view> f = text::split(one, "/");
        Json item = Json::object(), artist = Json::object();
        artist.set("#text", Json::string(std::string(f[0])));
        item.set("artist", std::move(artist));
        item.set("name", Json::string(std::string(f.size() > 1 ? f[1] : "")));
        item.set("image", picture(imageIn(one)));
        item.set("url", Json::string("https://www.last.fm/play/" + std::to_string(++number)));
        Json when = Json::object();
        if (f.size() > 2 && f[2] == "now") {
            when.set("nowplaying", Json::string("true"));
            item.set("@attr", std::move(when));
        } else {
            when.set("uts", Json::string(std::to_string(wholeSeconds(now) - 200 * number)));
            item.set("date", std::move(when));
        }
        items.push(std::move(item));
    }
    Json tracks = Json::object(), reply = Json::object();
    tracks.set("track", std::move(items));
    reply.set("recenttracks", std::move(tracks));
    return writeJson(reply);
}

inline void run(Rig& rig, const std::string& command, const Arguments& a) {
    fake::World& w = rig.w;
    Scrobbler& s = *rig.made;
    const int n = rig.current;
    const auto whole = [&](std::size_t i) { return num::parseInt(a.at(i)).value(); };
    const auto index = [&] { return static_cast<std::size_t>(whole(0) - 1); };
    const auto finish = [&](Result<HttpResponse> result) { if (!w.network->finish(index(), std::move(result))) rig.note("nothing waits for that"); };
    const auto answer = [&](const std::string& body) { finish(FakeHttp::text(200, body)); };
    const auto play = [&] { return fake::track({a.at(0), a.at(1), whole(2), whole(3)}, w.clock->wall()); };
    const auto among = [&](const auto& names, const std::string& name) { return std::ranges::find(names, name) - std::begin(names); };
    using Do = WidgetAction::Do;

    // The world
    if (command == "set") w.settings->setInt("foo_scrobble." + a.at(0), whole(1));
    else if (command == "set-text") w.settings->setString("foo_scrobble." + a.at(0), a.at(1));
    else if (command == "stored") {                         // "-": nothing, as it reads through two fallbacks
        const std::string key = "foo_scrobble." + a.at(0);
        const std::string words = w.settings->getString(key, "-");
        const std::int64_t one = w.settings->getInt(key, -7), other = w.settings->getInt(key, -8);
        rig.note(words != "-" ? words : one == other ? std::to_string(one) : "-");
    }
    else if (command == "account") w.secrets->held = {{"lastfm_session", a.at(0)}, {"lastfm_username", a.at(1)}};
    else if (command == "advance") {
        for (std::int64_t i = 0; i < whole(0) * 10; ++i) {
            w.executor->advance(Millis(100));
            rig.settle();
        }
    }
    else if (command == "asleep") w.executor->sleep(std::chrono::seconds(whole(0)));
    else if (command == "chart") answer(chartReply(a.at(1), a.at(2)));
    else if (command == "recent") answer(recentReply(a.at(1), w.clock->wall()));
    else if (command == "total") answer(R"({"recenttracks":{"track":[],"@attr":{"total":")" + a.at(1) + "\"}}}");
    else if (command == "answer") answer(a.at(1));
    else if (command == "picture") {
        const Bytes gif = decodeBase64(scenarios::kPicture).value();
        answer(std::string(gif.begin(), gif.end()));
    }
    else if (command == "accept") answer(R"({"scrobbles":{"@attr":{"accepted":)" + a.at(1) + R"(,"ignored":0}}})");
    else if (command == "refuse") answer(R"({"error":)" + a.at(1) + R"(,"message":")" + a.at(2) + "\"}");
    else if (command == "fail") finish(fake::failure(w.network->sent.at(index()).request, whole(1), a.at(2)));
    // The scrobbler
    else if (command == "start") s.submitter.start();
    else if (command == "sign-out") s.auth.signOut();
    else if (command == "sign-in") s.auth.start(nullptr);
    else if (command == "queue") s.submitter.submit(play());
    else if (command == "now-playing") s.submitter.sendNowPlaying(play());
    else if (command == "clear-now-playing") s.submitter.clearNowPlaying();
    // The widgets
    else if (command == "widget") rig.current = static_cast<int>(whole(0));
    else if (command == "open") {
        rig.open(n);
        rig.shown[n] = fresh();
        rig.redrawn(n);
    }
    else if (command == "close") {
        rig.shown.erase(n);
        rig.close(n);
    }
    else if (command == "show") rig.show(n);
    else if (command == "hide") rig.hide(n);
    else if (command == "setting-changed") rig.settingChanged(a.at(0));
    else if (command == "refresh") rig.perform(n, {Do::Refresh});
    else if (command == "profile") rig.perform(n, {Do::OpenProfile});
    else if (command == "previous") rig.perform(n, {Do::PreviousMode});
    else if (command == "next") rig.perform(n, {Do::NextMode});
    else if (command == "click") rig.perform(n, {rig.values(n).at("mode") == "charts" ? Do::OpenAlbum : Do::OpenTrack, whole(0)});
    else if (command == "mode") rig.perform(n, {Do::SelectMode, among(kModes, a.at(0))});
    else if (command == "period") rig.perform(n, {Do::SelectPeriod, among(kPeriods, a.at(0))});
    else if (command == "kind") rig.perform(n, {Do::SelectKind, among(kKinds, a.at(0))});
    else if (command == "track-count") rig.perform(n, {Do::SelectTrackCount, whole(0)});
    else if (command == "slideshow") rig.perform(n, {Do::ToggleSlideshow});
    else if (command == "interval") rig.perform(n, {Do::SelectInterval, whole(0)});
    else if (command == "screen") rig.perform(n, {Do::ToggleScreen, whole(0)});
    else if (command == "menu") describeMenu(rig, rig.contextMenu(n), "");
    else if (command == "choose") rig.choose(n, a.at(0));
    else rig.note("unknown command " + command);
    rig.settle();
    rig.look();
}

template <class MakeRig> void runAll(MakeRig makeRig) { scenarios::runFile("widget_model.txt", makeRig, run); }

} // namespace widgetworld
