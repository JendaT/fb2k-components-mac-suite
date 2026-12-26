//
//  PanelRig.h
//  foo_simplaylist_mac
//
//  A whole panel controller on a FakeWindow, with the component's other parts made as its Main makes them, over the
//  foobar2000 that was included before this: PanelWorldHere.h's on Windows, the Mac's in Tests/PanelControllerTests.mm.
//

#pragma once

#include "FakeWindow.h"
#include "common/ShutdownGate.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "simplaylist/ConfigKeys.h"
#include "simplaylist/LocalGroups.h"
#include "simplaylist/SortJobs.h"
#include "simplaylist/fb2k/OpenPanels.h"
#include "simplaylist/fb2k/PanelController.h"
#include "simplaylist/fb2k/PanelParts.h"
#include "simplaylist/fb2k/SDKGuard.h"

namespace world {

using namespace jl;
using namespace jl::simplaylist;
using jl::Point;   // the Mac has its own
using jl::Rect;
using jl::Size;

// Albums of this many tracks, "<name> 0" first, each track /m/<name>/<n>.flac with "<name> track <n>" as its title.
inline size_t addAlbums(const std::string &name, size_t tracks, size_t album = 3) {
    Playlist list;
    list.guid.Data1 = (uint32_t)playlists().size() + 1;
    list.name = name;
    for (size_t i = 0; i < tracks; i++) {
        const std::string n = std::to_string(i), group = name + " " + std::to_string(i / album);
        Song song;
        song.path = "/m/" + name + "/" + n + ".flac";
        song.titles = {{"%title%", name + " track " + n}, {"%artist%", name}, {"[%artist%]", name}, {"%tracknumber%", n}, {"%length%", "1:00"},
                       {"", ""}, {"album", group}, {"disc", ""}, {LocalGroups::kScript, name + "\x1f" + group + "\x1f" + name + "\x1f" "2001"}};
        song.tags = {{"TITLE", {name + " track " + n}}, {"ARTIST", {name}}, {"ALBUM", {group}}};
        list.items.push_back(makeTrack(song));
    }
    list.selected.assign(tracks, false);
    playlists().push_back(std::move(list));
    if (active() == SIZE_MAX) active() = 0;
    return playlists().size() - 1;
}
// Which tracks a playlist has, by the numbers in their names.
inline std::string order(size_t list) {
    std::string all;
    for (const metadb_handle_ptr &track : playlists().at(list).items) {
        const std::string path = pathOf(track);
        const size_t name = path.rfind('/') + 1;
        all += (all.empty() ? "" : " ") + path.substr(name, path.rfind('.') - name);
    }
    return all;
}
inline std::string selected(size_t list) {
    std::string all;
    for (const bool on : playlists().at(list).selected) all += on ? '1' : '0';
    return all;
}
// What changed something since the last time. The holders and the console's transactions have tests of their own.
inline Lines said() {
    Lines all = std::exchange(log(), {});
    std::erase_if(all, [](const std::string &line) {
        return line.starts_with("holder ") || line.starts_with("transaction") || line.starts_with("erase ");
    });
    return all;
}

struct Parts final : PanelCallbackParts {
    void artMayHaveChanged(metadb_handle_list_cref) override {}
    void browserMayHaveChanged() override {}
    void panelsMoved() override {}
    void playbackActivity() override {}
    void startPlayingGuard() override {}
    void startLibrarySort() override {}
    void startFinderOpen() override {}
    void startRouter() override {}
    void startKinds() override {}
    void stopRouter() override {}
    void stopKinds() override {}
    void closeGate() override {}
    void stopSorts() override {}
    void stopSearch() override {}
    void stopWelcome() override {}
    void stopStatus() override {}
    void stopArt() override {}
    void stopBuilder() override {}
    void flushLayouts() override {}
    void stopPlayingGuard() override {}
    void stopLibrarySort() override {}
    void stopFinderOpen() override {}
    size_t waitForWorkers(Millis) override { return 0; }
};

struct Router final : BrowsingRouter {
    std::optional<size_t> browser, nowPlaying;
    std::map<size_t, router::Origin> origins;
    Lines asked;
    bool writes = false;                     // a Show and a Back put their tracks into the Browser, as the real one's do
    bool locked = false;
    uint64_t generation = 100;
    std::optional<size_t> &at(router::Role role) { return role == router::Role::Browser ? browser : nowPlaying; }
    void start() override {}
    void stop() override {}
    void browsingChanged() override {}
    std::optional<size_t> find(router::Role role) override { return at(role); }
    std::optional<size_t> ensure(router::Role role, router::CreateWhy why) override {
        asked.push_back(std::string("ensure ") + (role == router::Role::Browser ? "browser" : "now playing") +
                        (why == router::CreateWhy::UserAsked ? ", asked for" : ""));
        if (!at(role)) at(role) = addAlbums(role == router::Role::Browser ? "Browser" : "NowPlaying", 0);
        return at(role);
    }
    router::Role roleOf(size_t playlist) override {
        return browser == playlist ? router::Role::Browser : nowPlaying == playlist ? router::Role::NowPlaying : router::Role::None;
    }
    std::optional<router::Origin> origin(size_t playlist) override {
        const auto found = origins.find(playlist);
        return found == origins.end() ? std::nullopt : std::optional(found->second);
    }
    router::Result show(const metadb_handle_list &tracks, const router::Origin &origin) override {
        asked.push_back("show " + std::to_string(tracks.get_count()));
        router::Origin written = origin;
        written.gen = ++generation;
        return write(tracks, std::move(written));
    }
    router::Result restore(const metadb_handle_list &tracks, const router::Origin &origin) override {
        asked.push_back("restore " + std::to_string(tracks.get_count()));
        return write(tracks, origin);
    }
    router::Result write(const metadb_handle_list &tracks, router::Origin origin) {
        if (locked) return router::Result::Locked;
        if (!writes) return router::Result::Done;
        Playlist &list = playlists().at(browser.value());
        for (const size_t count : {size_t(0), (size_t)tracks.get_count()}) {   // cleared first: each is told
            list.items.clear();
            for (size_t i = 0; i < count; i++) list.items.push_back(tracks[i]);
            list.selected.assign(count, false);
            list.focus = SIZE_MAX;
            if (changed()) changed()();
        }
        origins[*browser] = std::move(origin);
        return router::Result::Done;
    }
    router::Result play(const metadb_handle_list &, size_t, const router::Origin &, router::Context) override { return router::Result::Refused; }
    router::Result forkFromBrowser(const metadb_handle_list &tracks, size_t item, const router::Origin &) override {
        asked.push_back("fork " + std::to_string(tracks.get_count()) + " at " + std::to_string(item));
        return router::Result::Done;
    }
    router::Result addToQueue(const metadb_handle_list &tracks) override {
        asked.push_back("to the queue " + std::to_string(tracks.get_count()));
        return router::Result::Done;
    }
    std::optional<size_t> save(size_t playlist, const std::string &name) override {
        asked.push_back("save " + std::to_string(playlist) + " as " + name);
        return playlist;
    }
};
struct NoTrace final : BrowsingTrace {
    void playBegins(size_t, bool) override {}
    void playEnded(router::Result, size_t, bool) override {}
    void showBegins(bool) override {}
    void showEnded(router::Result, bool) override {}
    void foundQueued(router::Result) override {}
    void hashBegins(bool) override {}
    void hashEnded(size_t, bool) override {}
    void ownerRead() override {}
};

struct Covers final : art::CoverSource {
    struct Picture final : art::ArtPicture {
        size_t bytes() const override { return 1; }
    };
    std::map<std::string, art::ArtPicturePtr> in;            // by key: cover and size
    Lines wanted;
    int panels = 0;
    static void add(Lines &to, const std::vector<Want> &wants) { for (const Want &want : wants) to.push_back(want.key); }
    uint64_t newPanel() override { return (uint64_t)++panels; }
    void setWanted(uint64_t, std::vector<Want> visible, std::vector<Want> overscan) override { wanted.clear(), add(wanted, visible), add(wanted, overscan); }
    void removePanel(uint64_t) override { panels--; }
    bool isWanted(uint64_t, const std::string &key) const override { return std::ranges::count(wanted, key) > 0; }
    art::ArtPicturePtr cached(const std::string &key) override { return in.count(key) ? in[key] : nullptr; }
    bool isOutOfDate(const std::string &) const override { return false; }
    art::ArtPicturePtr standIn(const std::string &, int) override { return nullptr; }
    bool hasNoImage(const std::string &) const override { return false; }
    bool hasConfirmedNoArt(const std::string &) const override { return false; }
    uint64_t generation() const override { return 1; }
};

struct Statuses final : StatusProviders {
    std::function<void()> changed;
    std::optional<status::Line> now;
    std::vector<status::Item> all;
    size_t find(std::function<void()> f) override { return changed = std::move(f), 1; }
    bool line(size_t, status::Line &out) override { return now ? (out = *now, true) : false; }
    std::vector<status::Item> items(size_t) override { return all; }
    void takeBack() override {}
    void forget() override {}
    bool guarded(const char *, const std::function<void()> &body) override { return body(), true; }
};

struct Settings final : SettingsStore {
    const std::unique_ptr<SettingsStore> held = makeMemorySettings();
    bool broken = false;                   // each write throws
    void write() const { if (broken) throw std::runtime_error("the disk is full"); }
    std::int64_t getInt(const std::string &key, std::int64_t fallback) override { return held->getInt(key, fallback); }
    double getFloat(const std::string &key, double fallback) override { return held->getFloat(key, fallback); }
    bool getBool(const std::string &key, bool fallback) override { return held->getBool(key, fallback); }
    std::string getString(const std::string &key, const std::string &fallback) override { return held->getString(key, fallback); }
    Bytes getBlob(const std::string &key) override { return held->getBlob(key); }
    void setInt(const std::string &key, std::int64_t v) override { write(), held->setInt(key, v); }
    void setFloat(const std::string &key, double v) override { write(), held->setFloat(key, v); }
    void setBool(const std::string &key, bool v) override { write(), held->setBool(key, v); }
    void setString(const std::string &key, const std::string &v) override { write(), held->setString(key, v); }
    void setBlob(const std::string &key, ByteView v) override { write(), held->setBlob(key, v); }
    void erase(const std::string &key) override { write(), held->erase(key); }
    std::vector<std::string> keys(const std::string &prefix) override { return held->keys(prefix); }
    void transaction(const std::function<void()> &body) override { held->transaction(body); }
    void flush() override {}
    Presence presence(const std::string &key) override { return held->presence(key); }
};

// As one with a clock of twelve hours has them, which only the system can know.
struct ShortTimes final : LocalCalendar {
    explicit ShortTimes(bool date) : dated(date) {}
    const bool dated;
    FixedCalendar at;
    CivilTime local(WallTime t) const override { return at.local(t); }
    WallTime startOfDay(Date d) const override { return at.startOfDay(d); }
    std::string displayDate(WallTime t) const override {
        const CivilTime time = local(t);
        const std::string clock = std::to_string(time.hour % 12) + "." + std::to_string(time.minute) + (time.hour < 12 ? " am" : " pm");
        return dated ? at.displayDate(t) + ", " + clock : clock;
    }
};

struct LogLines final : Log {
    Lines lines;
    void line(std::string_view text) override { lines.emplace_back(text); }
};

// Each question waits for the test's answer, unless it is one that whileOpen gives before the call returns.
struct NoteWindows final : NoteDialogs {
    std::vector<NoteForm> forms;
    std::function<void(std::optional<NoteForm>)> written;
    std::function<void()> whileOpen;
    std::vector<Prompt> prompts;
    std::vector<bool> destroying;
    std::function<void(int)> answered;
    Lines copied;
    void write(NoteForm form, std::function<void(std::optional<NoteForm>)> onMain) override {
        forms.push_back(std::move(form));
        written = std::move(onMain);
        if (const auto now = std::exchange(whileOpen, nullptr)) now();
    }
    void ask(Prompt prompt, bool destroys, std::function<void(int)> onMain) override {
        prompts.push_back(std::move(prompt));
        destroying.push_back(destroys);
        answered = std::move(onMain);
    }
    void copy(const std::string &words) override { copied.push_back(words); }

    void save(const std::string &words, const std::string &style = "plain") {
        NoteForm form = forms.back();
        form.words = words;
        form.style = style;
        std::exchange(written, nullptr)(form);
    }
    void cancel() { std::exchange(written, nullptr)(std::nullopt); }
};

class RigPlaylists final : public SdkPlaylists {
public:
    RigPlaylists(const Services &services, BrowsingVerbs &verbs) : SdkPlaylists(services), m_verbs(verbs) {}
    bool browsingOn() override { return m_verbs.browsingOn(); }

private:
    PlaylistRole roleAt(t_size index) override {
        const router::Role role = m_verbs.roleOf(index);
        return role == router::Role::Browser ? PlaylistRole::Browser : role == router::Role::NowPlaying ? PlaylistRole::NowPlaying : PlaylistRole::None;
    }
    bool playFromBrowserAt(t_size index, size_t item) override { return m_verbs.playFromBrowser(index, item); }
    void queueTracksAt(t_size index, const std::vector<size_t> &positions) override { m_verbs.queueTracks(index, positions); }
    bool showAt(t_size index, const std::vector<size_t> &positions) override { return m_verbs.showTracks(index, positions); }
    BrowsingVerbs &m_verbs;
};

// The component of one test.
struct Rig {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>(clock);
    ShutdownGate closing;
    QuitGateOf<ShutdownGate> gate{closing};
    Notices notices;
    std::shared_ptr<LogLines> lines = std::make_shared<LogLines>();
    std::shared_ptr<Settings> settings = std::make_shared<Settings>();
    ProfileLayouts layouts{{gate, std::make_shared<MemoryFiles>(), executor, clock, [](const PlaylistRef &) {}, [] {}}};
    columns::Store columnStore{{columnConfig(), [] { return columns::Provided{}; }, runGuarded, [] { return std::string("NEW"); }}};
    Router router;
    NoTrace trace;
    BrowsingVerbs browsing{{router, layouts, "test", [] { return int64_t(0); }, [](const PlaylistRef &, std::string_view) {}, trace,
                            clock, [this] { notices.post({.kind = Notice::Kind::BrowserBack}); }}};
    SortJobs sorts{*executor, gate, runGuarded};
    OpenPanels panels{[] { return playlistRefAt(active()); }};
    Parts callbackParts;
    PanelCallbacksTrace callbackTrace;
    PlaylistNotesService notes{*executor, [this](const PlaylistRef &ref) { return RigPlaylists(hosts, browsing).roleOf(ref); }};
    std::unique_ptr<PanelCallbacks> callbacks =
        std::make_unique<PanelCallbacks>(PanelCallbacks::Host{*executor, gate, panels, callbackParts, callbackTrace, layouts, notes});
    SdkPlaylists::Services hosts{gate, sorts, [this] { return callbacks->events().pending(); },
                                 [](const std::vector<std::optional<std::string>> &names) {
                                     std::vector<size_t> order(names.size());
                                     for (size_t i = 0; i < order.size(); i++) order[i] = i;
                                     return order;
                                 },
                                 [](const std::string &) { return std::nullopt; }};
    Statuses statuses;
    StatusFlow flow{statuses, panels, *executor, *clock, gate};
    BuildActivity activity;
    Covers covers;
    NoteWindows noteWindows;
    std::shared_ptr<PanelParts> parts = std::make_shared<PanelParts>();
    std::vector<Playlist> told;            // as the callbacks heard of it last
    size_t toldActive = SIZE_MAX;
    std::vector<std::unique_ptr<FakeWindow>> windows;

    Rig() {
        parts->services.clock = clock;
        parts->services.calendar = std::make_shared<FixedCalendar>();
        parts->times = std::make_shared<ShortTimes>(false);
        parts->datedTimes = std::make_shared<ShortTimes>(true);
        parts->services.executor = executor;
        parts->services.settings = settings;
        parts->services.log = lines;
        parts->closing = &gate;
        parts->notices = &notices;
        parts->columns = &columnStore;
        parts->covers = &covers;
        parts->callbacks = callbacks.get();
        parts->browsing = &browsing;
        parts->noteDialogs = &noteWindows;
        parts->layouts = &layouts;
        parts->host = [this] { return std::make_shared<RigPlaylists>(hosts, browsing); };
        parts->panels = &panels;
        parts->status = &flow;
        parts->activity = &activity;
        parts->buildClock = [this] { return std::chrono::duration<double>(clock->awake()).count(); };
        parts->grouping = [] { return GroupingPatterns{"album", "", ""}; };
        parts->findText = [](const metadb_handle_ptr &track) {
            const std::string path = pathOf(track);
            return path.substr(path.rfind('/') + 1);
        };
        parts->behaviorPage.Data1 = 0xBE;
        parts->mainPage.Data1 = 0xAA;
        callbacks->start();
        remember();
        changed() = [this] { announce(); };
    }
    ~Rig() {
        changed() = nullptr;
        for (auto &window : windows) {
            for (const std::string &line : window->wrong) std::printf("  wrong: %s\n", line.c_str());
            CHECK(window->wrong.empty());
        }
    }

    simplaylist_config::ConfigIO columnConfig() {
        using namespace simplaylist_config;
        ConfigIO io;
        io.read = [this](const char *key, std::string &out) {
            out = settings->getString(getFullKey(key), "");
            return out.empty() ? ConfigRead::Missing : ConfigRead::Value;
        };
        io.write = [this](const char *key, const std::string &value) { return settings->setString(getFullKey(key), value), true; };
        io.readInt = [this](const char *key, std::int64_t fallback) { return settings->getInt(getFullKey(key), fallback); };
        io.writeIntConfirmed = [this](const char *key, std::int64_t value) { return settings->setInt(getFullKey(key), value), true; };
        io.log = [](const std::string &) {};
        return io;
    }
    void set(const char *key, int64_t value) { settings->setInt(simplaylist_config::getFullKey(key), value); }
    int64_t get(const char *key, int64_t fallback = -1) { return settings->getInt(simplaylist_config::getFullKey(key), fallback); }
    void settingsWritten() { notices.post({.kind = Notice::Kind::Settings}), settle(); }
    void browse(bool on) { browsing.applied(on), notices.post({.kind = Notice::Kind::Browsing}); }

    // A window with its panel, not open yet.
    FakeWindow &make(const HostParameters &words = {}) {
        windows.push_back(std::make_unique<FakeWindow>());
        FakeWindow &window = *windows.back();
        window.input = makePanelController(window, parts, words);
        return window;
    }
    FakeWindow &open(const HostParameters &words = {}) {
        FakeWindow &window = make(words);
        window.begin();
        settle();
        window.did.clear();
        window.areas.clear();
        log().clear();
        return window;
    }
    // Nothing is on its way but what waits for a time.
    void settle() {
        executor->runAll();
        executor->advance(Millis(1));
        executor->runAll();
    }
    // Time passes, and what it leads to is done as it comes.
    void wait(int ms) {
        for (settle(); ms > 0; ms -= 50) executor->advance(Millis(std::min(ms, 50))), settle();
    }
    void remember() {
        told = playlists();
        toldActive = active();
    }
    // Tells the callbacks what has changed since the last time, as foobar2000 does inside each change.
    void announce() {
        for (size_t i = 0; i < told.size() && i < playlists().size(); i++) tellOf(i, told[i], playlists()[i]);
        for (size_t i = told.size(); i < playlists().size(); i++) {
            const Playlist made = playlists()[i];
            eachPlaylist(playlist_callback::flag_on_playlist_created, [&](playlist_callback &c) { c.on_playlist_created(i, made.name.c_str(), made.name.size()); });
        }
        if (active() != toldActive) eachSingle(playlist_callback_single::flag_on_playlist_switch, [](playlist_callback_single &c) { c.on_playlist_switch(); });
        remember();
    }
    // What a test changed itself, with what it leads to.
    void tell() { announce(), settle(); }
    void tellTags(size_t list, size_t item) {
        metadb_handle_list one;
        one.add_item(playlists()[list].items[item]);
        eachTags([&](metadb_io_callback_dynamic &c) { c.on_changed_sorted(one, false); });
        settle();
    }

private:
    void tellOf(size_t list, const Playlist &was, const Playlist &now) {
        using Every = playlist_callback;
        using One = playlist_callback_single;
        const bool shown = list == active();
        const auto both = [&](unsigned every, unsigned single, const auto &callEvery, const auto &callSingle) {
            eachPlaylist(every, callEvery);
            if (shown) eachSingle(single, callSingle);
        };
        const size_t before = was.items.size(), after = now.items.size();
        if (now.items != was.items) {
            if (after > before) {
                size_t base = 0;
                while (base < before && was.items[base] == now.items[base]) base++;
                metadb_handle_list added;
                for (size_t i = base; i < base + after - before; i++) added.add_item(now.items[i]);
                const pfc::bit_array_false none;
                both(Every::flag_on_items_added, One::flag_on_items_added, [&](Every &c) { c.on_items_added(list, base, added, none); },
                     [&](One &c) { c.on_items_added(base, added, none); });
            } else if (after < before) {
                pfc::bit_array_bittable gone(before);
                for (size_t i = 0, kept = 0; i < before; i++) {
                    if (kept < after && was.items[i] == now.items[kept]) kept++;
                    else gone.set(i, true);
                }
                both(Every::flag_on_items_removed, One::flag_on_items_removed, [&](Every &c) { c.on_items_removed(list, gone, before, after); },
                     [&](One &c) { c.on_items_removed(gone, before, after); });
            } else {
                std::vector<size_t> order;
                for (const metadb_handle_ptr &track : now.items) {
                    order.push_back((size_t)(std::find(was.items.begin(), was.items.end(), track) - was.items.begin()));
                }
                both(Every::flag_on_items_reordered, One::flag_on_items_reordered, [&](Every &c) { c.on_items_reordered(list, order.data(), after); },
                     [&](One &c) { c.on_items_reordered(order.data(), after); });
            }
        }
        if (now.selected != was.selected) {
            pfc::bit_array_bittable on(after);
            for (size_t i = 0; i < after; i++) on.set(i, now.selected[i]);
            const pfc::bit_array_true all;
            both(Every::flag_on_items_selection_change, One::flag_on_items_selection_change,
                 [&](Every &c) { c.on_items_selection_change(list, all, on); }, [&](One &c) { c.on_items_selection_change(all, on); });
        }
        if (now.focus != was.focus) {
            both(Every::flag_on_item_focus_change, One::flag_on_item_focus_change, [&](Every &c) { c.on_item_focus_change(list, was.focus, now.focus); },
                 [&](One &c) { c.on_item_focus_change(was.focus, now.focus); });
        }
        if (now.name != was.name) {
            eachPlaylist(Every::flag_on_playlist_renamed, [&](Every &c) { c.on_playlist_renamed(list, now.name.c_str(), now.name.size()); });
        }
    }
};

}  // namespace world
