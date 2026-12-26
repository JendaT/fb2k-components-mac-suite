#pragma once
//
//  SyncScenarios.h
//
//  Pulls and pushes from the command to the result, with everything they do on
//  the way: requests, changes of the playlists, imports, the file of the sync
//  map, questions and messages. The text is compared with
//  ../../tests/fixtures/sync_scenarios.txt, recorded from the Mac code before
//  it came to core. A sync can delete playlists and create them on TIDAL, so
//  what isn't done matters as much as what is.
//
//  Requests and imports are answered one at a time, in the order they came
//  unless a scenario says otherwise.
//

#include "FakeSync.h"
#include "tidal/MenuText.h"
#include "tidal/Session.h"
#include "tidal/SyncMap.h"
#include "tidal/fb2k/TidalConfig.h"

JL_COMPONENT_BEGIN(tidal)
namespace syncing {

/// What each platform's test gives.
struct Rig {
    virtual ~Rig() = default;
    /// A program that has just started, with the file of the sync map as it is.
    virtual void restart() = 0;
    /// `panel` 0 is the menu.
    virtual std::optional<std::string> start(SyncDirection direction, int panel) = 0;
    virtual void closePanel(int panel) = 0;
    virtual bool isRunning() = 0;
    /// Nobody without a session.
    virtual void setSession(std::optional<Session> session) = 0;
    virtual void removeMap() = 0;
    virtual void writeMap(const SyncMap &map) = 0;
    /// Something that is no sync map.
    virtual void damageMap() = 0;
    /// The content, if the file was written since the last call.
    virtual std::optional<Json> mapIfWritten() = 0;
    /// Whether files can be made and renamed beside the map.
    virtual void setWritable(bool isWritable) = 0;
    /// As when the program quits.
    virtual void closeClient() = 0;
};

/// The conversation of one scenario with the user.
struct User {
    std::deque<bool> applies;                // what is answered to each question; Apply when there is nothing here
    std::function<void()> whileAsked;        // once, while the question is open
};
inline User &user() {
    static User &u = *new User;
    return u;
}

// MARK: Called by the rigs

inline bool confirm(const std::string &title, const std::string &details) {
    if (!executor()->onMain()) line("!! asked off the main thread");
    line("? " + title);
    line("  | " + text::replaceAll(details, "\n", "\n  | "));
    if (user().whileAsked) std::exchange(user().whileAsked, nullptr)();
    bool applies = true;
    if (!user().applies.empty()) {
        applies = user().applies.front();
        user().applies.pop_front();
    }
    line(applies ? "? Apply" : "? Cancel");
    return applies;
}
inline void tell(const std::string &title, const std::string &message) {
    if (!executor()->onMain()) line("!! told off the main thread");
    line("message " + title + ": " + message);
}
inline std::string shownPanel(int panel) { return panel == 0 ? "" : " (panel " + std::to_string(panel) + ")"; }
inline void started(int panel) { line("started" + shownPanel(panel)); }
inline void status(int panel, const std::string &message, bool isBusy) { line("status " + inQuotes(message) + (isBusy ? " busy" : "") + shownPanel(panel)); }
inline void finished(int panel, const std::string &message, bool isRunning) {
    line("finished " + inQuotes(message) + shownPanel(panel) + (isRunning ? ", still running" : ""));
}
inline void seeded(const std::vector<std::string> &ids) { line("known tracks" + joined(ids)); }

// MARK: What a scenario says

class Sync {
public:
    explicit Sync(Rig &r) : rig(r) {
        beforeLine() = nullptr;
        world().stored.clear();
        for (LocalList &list : local().lists) {
            if (list.lock.is_valid()) list.lock->on_playlist_remove();  // the component remembers its locks
        }
        local() = LocalState();
        account() = Account();
        user() = User();
        debugLoggingCacheRef() = false;
        executor()->advance(std::chrono::minutes(10));  // what TIDAL refused before is forgotten
        rig.setWritable(true);
        rig.removeMap();
        rig.restart();
        signIn("1");
        (void)rig.mapIfWritten();
        world().written.clear();
        beforeLine() = [this] { look(); };
    }
    ~Sync() { beforeLine() = nullptr; }
    Sync(const Sync &) = delete;
    Sync &operator=(const Sync &) = delete;

    Rig &rig;
    Account &tidal = account();

    void say(const std::string &s) {
        look();
        world().written += "> " + s + "\n";
    }

    // MARK: The account

    void signIn(const std::string &userId) {
        Session session;
        session.accessToken = "test-access";
        session.refreshToken = "test-refresh";
        session.expiry = executor()->clock().wall() + std::chrono::days(30);
        session.userId = userId;
        session.countryCode = "US";
        rig.setSession(session);
    }
    void quit() {
        say("quit");
        tidal.isClosed = true;
        rig.closeClient();
    }
    void signOut() { rig.setSession(std::nullopt); }
    void remote(const std::string &uuid, const std::string &title, std::vector<std::string> tracks) { tidal.lists.push_back({uuid, title, std::move(tracks)}); }
    void removeRemote(const std::string &uuid) {
        std::erase_if(tidal.lists, [&](const RemoteList &l) { return l.uuid == uuid; });
        for (RemoteFolder &f : tidal.folders) std::erase(f.uuids, uuid);
    }
    void instead(const std::string &key, Answer answer, int times = 1) {
        for (int i = 0; i < times; ++i) tidal.instead[key].push_back(answer);
    }
    void always(const std::string &key, Answer answer) {
        instead(key, std::move(answer));
        tidal.always.insert(key);
    }
    void usualAgain() {
        tidal.instead.clear();
        tidal.always.clear();
        tidal.late.clear();
        tidal.newestFirst = tidal.answersTwice = false;
    }
    static std::string tracksOf(const std::string &uuid) { return "GET /v1/playlists/" + uuid + "/tracks"; }

    // MARK: foobar2000

    /// Made by the user, or by an earlier run.
    void list(const std::string &name, std::vector<std::string> rows) {
        for (std::string &row : rows) {
            if (!row.starts_with("/")) row = "tidal://track/" + row;
        }
        local().lists.push_back({++local().lastNumber, name, std::move(rows)});
    }
    LocalList &named(const std::string &name) {
        for (LocalList &l : local().lists) {
            if (l.name == name) return l;
        }
        line("!! no playlist " + inQuotes(name));
        static LocalList none;
        return none;
    }
    /// The user can't rename a locked one, but can take the lock away.
    void userRenames(const std::string &from, const std::string &to) {
        say("the user renames " + inQuotes(from) + " to " + inQuotes(to));
        LocalList &l = named(from);
        if (l.lock.is_valid()) l.lock->on_playlist_remove();
        l.lock.release();
        l.name = to;
    }
    void userRemoves(const std::string &name) {
        say("the user removes " + inQuotes(name));
        for (std::size_t i = 0; i < local().lists.size(); ++i) {
            if (local().lists[i].name != name) continue;
            if (local().lists[i].lock.is_valid()) local().lists[i].lock->on_playlist_remove();
            local().lists.erase(local().lists.begin() + static_cast<std::ptrdiff_t>(i));
            for (std::size_t n = i; n < local().lists.size(); ++n) {
                if (local().lists[n].lock.is_valid()) local().lists[n].lock->on_playlist_index_change(n);
            }
            return;
        }
        line("!! no playlist " + inQuotes(name));
    }
    void lockForeign(const std::string &name, t_uint32 mask) {
        const service_ptr_t<service_impl_t<ForeignLock>> made = new service_impl_t<ForeignLock>();
        made->mask = mask;
        LocalList &l = named(name);
        if (l.lock.is_valid()) l.lock->on_playlist_remove();
        l.lock = made;
    }
    void file(const std::string &path, const std::string &tidalId, const std::string &isrc) {
        file_info_impl info;
        info.meta_set("TITLE", path.c_str());
        if (!tidalId.empty()) info.meta_set("TIDAL_TRACK_ID", tidalId.c_str());
        if (!isrc.empty()) info.meta_set("ISRC", isrc.c_str());
        world().stored[path] = info;
    }

    // MARK: Going on

    /// The next answer or import, or some time. False: nothing is left to wait for.
    bool step() {
        executor()->runAll();
        look();
        if (!deliver()) {
            if (!rig.isRunning() || ++idle_ > 6000) return false;
            executor()->advance(Millis(100));
        } else {
            idle_ = 0;
        }
        executor()->runAll();
        look();
        return true;
    }
    void finish() {
        idle_ = 0;
        while (step()) {}
        if (rig.isRunning()) line("!! never finishes");
        show();
    }
    void run(SyncDirection direction, int panel = 0) {
        begin(direction, panel);
        finish();
    }
    void begin(SyncDirection direction, int panel = 0) {
        say((direction == SyncDirection::Pull ? "pull" : "push") + shownPanel(panel));
        if (const auto refusal = rig.start(direction, panel)) line("refused: " + *refusal);
    }
    void pull(int panel = 0) { run(SyncDirection::Pull, panel); }
    void push(int panel = 0) { run(SyncDirection::Push, panel); }
    /// Without what it did on the way.
    void pullUnseen() {
        const std::size_t before = world().written.size();
        pull();
        world().written.resize(before);
        say("pull, as in \"a first pull\"");
    }

    /// The next imports end like this.
    std::deque<ImportEnd> importEnds;
    std::function<void()> beforeImport;

    void show() {
        for (std::size_t i = 0; i < local().lists.size(); ++i) {
            const LocalList &l = local().lists[i];
            pfc::string8 lock;
            if (l.lock.is_valid()) l.lock->get_lock_name(lock);
            line("[" + std::to_string(i) + "] " + pfc::print_guid(guidOf(l.number)).c_str() + " " + inQuotes(l.name) + (lock.is_empty() ? "" : " locked by " + std::string(lock)) + ":" +
                 joined(l.rows));
        }
    }

private:
    int idle_ = 0;

    void look() {
        if (const auto map = rig.mapIfWritten()) world().line(shortened("saved " + writeJson(*map)));
    }

    bool deliver() {
        Account &a = tidal;
        const auto isLate = [&](const Waiting &w) { return a.late.contains(w.key); };
        std::optional<std::size_t> next;
        for (std::size_t i = 0; i < a.waiting.size(); ++i) {
            if (isLate(a.waiting[i])) continue;
            if (!next || a.newestFirst) next = i;
        }
        if (!next && !local().imports.empty()) {
            import();
            return true;
        }
        if (!next && !a.waiting.empty()) next = 0;
        if (!next) return false;
        const Waiting waiting = std::move(a.waiting[*next]);
        a.waiting.erase(a.waiting.begin() + static_cast<std::ptrdiff_t>(*next));
        SyncServer::answer(waiting);
        return true;
    }

    void import() {
        if (beforeImport) std::exchange(beforeImport, nullptr)();
        const Import import = std::move(local().imports.front());
        local().imports.pop_front();
        ImportEnd end;
        if (!importEnds.empty()) {
            end = importEnds.front();
            importEnds.pop_front();
        }
        metadb_handle_list items;
        for (const std::string &path : import.paths) {
            const bool isMissing = std::ranges::count(end.missing, text::replaceAll(path, "tidal://track/", "")) > 0;
            if (!isMissing) items.add_item(player::handleOf(path));
        }
        const metadb_handle_list none;
        line("< import" + joined(import.paths) +
             std::array{"", ", nothing arrives", ", aborted", ", not all", ", twice", ", aborted, then there", ", nothing, twice"}[static_cast<std::size_t>(end.kind)]);
        switch (end.kind) {
            case ImportEnd::Nothing: import.notify->on_completion(none); break;
            case ImportEnd::Aborted: import.notify->on_aborted(); break;
            case ImportEnd::AbortedThenAll:
                import.notify->on_aborted();
                import.notify->on_completion(items);
                break;
            case ImportEnd::NothingTwice:
                import.notify->on_completion(none);
                import.notify->on_completion(none);
                break;
            case ImportEnd::Twice:
                import.notify->on_completion(items);
                [[fallthrough]];
            case ImportEnd::All:
            case ImportEnd::Without: import.notify->on_completion(items); break;
        }
    }
};

/// The one that runs. For what has to wait inside a call.
inline Sync *&current() {
    static Sync *sync = nullptr;
    return sync;
}

struct Scenario {
    const char *name;
    void (*run)(Sync &s);
};

inline void beginLog() {
    setLogBackend([](LogLevel level, const char *message) {
        std::string s = message;
        if (s.starts_with("[Tidal] ")) s.erase(0, 8);
        if (player::isNoise(s) || s.starts_with("Rate limited, retry") || s.starts_with("API session")) return;
        // Its name and what is wrong with it are the platform's.
        if (s.starts_with("PlaylistSync: tidal_sync_map")) s = "PlaylistSync: the sync map can't be read";
        if (s.starts_with("PlaylistSync: failed to write mappings")) s = "PlaylistSync: failed to write mappings";
        line(std::string("log ") + (level == LogLevel::Error ? "E " : "") + s);
    });
}

/// The services that the sync uses. `imports` as the platform's test has it.
inline void beginSync(service_ptr imports) {
    player::Program &p = player::program();
    p.add(playlist_manager::class_guid, new SyncPlaylistsService());
    p.add(playlist_incoming_item_filter::class_guid, std::move(imports));
    p.add(main_thread_callback_manager::class_guid, new service_impl_t<MainThread>());
    p.add(metadb::class_guid, new service_impl_t<player::Library>());
    p.add(fb2k::configStore::class_guid, new service_impl_t<player::Settings>());
    beginLog();
}

/// What it writes down.
inline std::string outcome(Rig &rig, const Scenario &scenario) {
    Sync sync(rig);
    current() = &sync;
    scenario.run(sync);
    executor()->runAll();
    current() = nullptr;
    return world().written;
}

// MARK: The scenarios

/// Two playlists, one in a folder, a favorite track and an album.
inline void usualAccount(Sync &s) {
    s.remote("u1", "Morning", {"101", "102"});
    s.remote("u2", "Evening", {"201"});
    s.tidal.folders = {{"f1", "Moods", {"u2"}}};
    s.tidal.favorites = {"301", "302"};
    s.tidal.albums = {{"71", "Lamps", {"711", "712"}}};
}
inline void afterFirstPull(Sync &s) {
    usualAccount(s);
    s.pullUnseen();
}
inline Answer noConnection() { return {.networkError = "The connection was lost."}; }

inline const std::vector<Scenario> &pullScenarios() {
    static const std::vector<Scenario> all = {
        {"a first pull, and one with nothing to do",
         [](Sync &s) {
             usualAccount(s);
             s.list("Mine", {"/music/a.flac"});
             s.pull();
             s.pull();
         }},
        {"pull: cancelled in the preview",
         [](Sync &s) {
             usualAccount(s);
             user().applies = {false};
             s.pull();
             s.pull(1);
         }},
        {"pull: everything changed on TIDAL",
         [](Sync &s) {
             afterFirstPull(s);
             s.remote("u3", "Noon", {"401"});
             s.tidal.find("u1")->tracks = {"102", "103"};
             s.tidal.find("u2")->title = "Late Evening";
             s.tidal.favorites = {"302"};
             s.tidal.albums = {{"72", "Shades", {"721"}}};
             s.pull();
             s.pull();
             s.removeRemote("u1");
             s.pull();
         }},
        {"pull: moved with other tracks, and out of its folder",
         [](Sync &s) {
             afterFirstPull(s);
             s.tidal.folders = {{"f1", "Moods", {}}, {"f2", "Calm", {"u1"}, "f1"}};
             s.tidal.find("u2")->tracks = {"201", "202"};
             s.pull();
         }},
        {"pull: gone from TIDAL",
         [](Sync &s) {
             afterFirstPull(s);
             s.userRenames("TIDAL » Morning", "My mornings");
             s.tidal.lists.clear();
             s.tidal.favorites.clear();
             s.tidal.albums.clear();
             s.tidal.folders.clear();
             s.pull();
             s.pull();
         }},
        {"pull: the user renamed one that TIDAL still has",
         [](Sync &s) {
             afterFirstPull(s);
             s.userRenames("TIDAL » Morning", "My mornings");
             s.tidal.find("u1")->title = "Dawn";
             s.tidal.find("u1")->tracks = {"101"};
             s.pull();
         }},
        {"pull: the user renames while the preview is open",
         [](Sync &s) {
             afterFirstPull(s);
             s.removeRemote("u1");
             s.tidal.find("u2")->title = "Night";
             user().whileAsked = [&s] {
                 s.userRenames("TIDAL » Morning", "Keep this");
                 s.userRenames("TIDAL » Moods » Evening", "And this");
             };
             s.pull();
             s.pull();
         }},
        {"pull: playlists go while the preview is open",
         [](Sync &s) {
             afterFirstPull(s);
             s.removeRemote("u1");
             s.tidal.find("u2")->title = "Night";
             s.tidal.favorites = {"303"};
             user().whileAsked = [&s] {
                 s.userRemoves("TIDAL » Morning");
                 s.userRemoves("TIDAL » Moods » Evening");
                 s.userRemoves("TIDAL » Favorite Tracks");
             };
             s.pull();
         }},
        {"pull: the new name is taken while the preview is open",
         [](Sync &s) {
             afterFirstPull(s);
             s.tidal.find("u1")->title = "Dawn";
             user().whileAsked = [&s] { s.list("TIDAL » Dawn", {"/music/a.flac"}); };
             s.pull();
             s.pull();
         }},
        {"pull: files in place of TIDAL tracks",
         [](Sync &s) {
             usualAccount(s);
             s.tidal.isrcs = {{"102", "QZAB12400102"}, {"104", "QZAB12400104"}};
             s.pullUnseen();
             s.file("/music/one.flac", "101", "QZAB12400999");
             s.file("/music/two.flac", "", "qz-ab1-24-00102");
             s.file("/music/other.flac", "", "QZAB12400555");
             s.named("TIDAL » Morning").rows = {"/music/two.flac", "/music/one.flac"};
             s.pull();
             s.named("TIDAL » Morning").rows = {"/music/two.flac", "/music/other.flac", "/music/one.flac", "/music/untagged.flac"};
             s.tidal.find("u1")->tracks = {"101", "102", "104", "102"};
             s.pull();
         }},
        {"pull: imports that fail",
         [](Sync &s) {
             usualAccount(s);
             s.importEnds = {{ImportEnd::Aborted}, {ImportEnd::Nothing}, {ImportEnd::Without, {"302"}}, {ImportEnd::All}};
             s.pull();
             s.pull();
         }},
        {"pull: an update whose import fails",
         [](Sync &s) {
             afterFirstPull(s);
             s.tidal.find("u1")->tracks = {"101", "102", "103"};
             s.importEnds = {{ImportEnd::Aborted}, {ImportEnd::Nothing}, {ImportEnd::Without, {"102"}}, {ImportEnd::Without, {"103"}}};
             s.pull();
             s.pull();
             s.pull();
             s.pull();
             s.pull();
         }},
        {"pull: imports that arrive twice",
         [](Sync &s) {
             usualAccount(s);
             s.importEnds = {{ImportEnd::Twice}, {ImportEnd::AbortedThenAll}, {ImportEnd::NothingTwice}};
             s.pull();
             s.tidal.find("u1")->tracks = {"101"};
             s.importEnds = {{ImportEnd::Twice}};
             s.pull();
         }},
        {"pull: playlists shift and go before their imports arrive",
         [](Sync &s) {
             afterFirstPull(s);
             s.removeRemote("u1");
             s.tidal.find("u2")->tracks = {"202"};
             s.remote("u3", "Noon", {"401"});
             s.pull();
             s.tidal.find("u2")->tracks = {"203"};
             s.beforeImport = [&s] { s.userRemoves("TIDAL » Moods » Evening"); };
             s.pull();
         }},
        {"pull: foobar2000 refuses",
         [](Sync &s) {
             afterFirstPull(s);
             s.tidal.find("u1")->title = "Dawn";
             s.removeRemote("u2");
             s.tidal.favorites = {"303"};
             s.remote("u3", "Noon", {"401"});
             s.tidal.albums.push_back({"72", "Shades", {"721"}});
             s.lockForeign("TIDAL » Morning", playlist_lock::filter_rename);
             s.lockForeign("TIDAL » Moods » Evening", playlist_lock::filter_remove_playlist);
             s.lockForeign("TIDAL » Favorite Tracks", playlist_lock::filter_remove);
             local().failsCreate = true;
             s.pull();
             local().failsCreate = false;
             s.pull();
         }},
        {"pull: a host without playlist GUIDs",
         [](Sync &s) {
             local().hasGuids = false;
             usualAccount(s);
             s.pull();
             s.tidal.find("u1")->title = "Dawn";
             s.tidal.find("u1")->tracks = {"103"};
             s.removeRemote("u2");
             s.tidal.albums = {{"72", "Shades", {"721"}}};
             s.pull();
             local().hasGuids = true;
             s.pull();
         }},
        {"pull: empty playlists",
         [](Sync &s) {
             afterFirstPull(s);
             s.tidal.find("u1")->tracks.clear();
             s.tidal.favorites.clear();
             s.remote("u3", "Noon", {});
             s.tidal.albums.push_back({"72", "Shades", {}});
             s.pull();
             s.pull();
         }},
        {"pull: names that several have",
         [](Sync &s) {
             s.remote("u1", "Morning", {"101"});
             s.remote("u2", "Morning", {"102"});
             s.remote("u3", "Noon", {"103"});
             s.list("TIDAL » Morning", {"101"});
             s.list("TIDAL » Noon", {"104"});
             s.list("TIDAL » Noon", {"105"});
             s.pull();
         }},
        {"pull: playlists from before there was a map",
         [](Sync &s) {
             usualAccount(s);
             s.list("TIDAL » Morning", {"101", "102"});
             s.list("TIDAL » Evening", {"201"});
             s.list("TIDAL » Favorite Tracks", {"301"});
             s.list("TIDAL » Old", {"900"});
             s.pull();
             s.pull();
         }},
        {"pull: a map with names alone",
         [](Sync &s) {
             usualAccount(s);
             s.list("TIDAL » Morning", {"101"});
             s.list("TIDAL » Evening", {"201", "202"});
             s.list("TIDAL » Gone", {"900"});
             SyncMap map;
             map.setName("TIDAL » Morning", std::nullopt, "u1");
             map.setName("TIDAL » Evening", std::nullopt, "u2");
             map.setName("TIDAL » Gone", std::nullopt, "u9");
             s.rig.writeMap(map);
             s.rig.restart();
             user().applies = {false};
             s.pull();
             s.pull();
         }},

        // MARK: Answers

        {"pull: the listing fails",
         [](Sync &s) {
             usualAccount(s);
             s.list("TIDAL » Morning", {"101"});
             s.instead("GET /v1/users/1/playlists", {.status = 404});
             s.pull();
             s.always("GET /v1/users/1/playlists", noConnection());
             s.pull(1);
             s.usualAgain();
             s.instead("GET /v1/users/1/playlists", {.status = 503});
             s.pull();
         }},
        {"pull: an incomplete listing",
         [](Sync &s) {
             afterFirstPull(s);
             const std::string one = R"({"totalNumberOfItems":2,"items":[{"uuid":"u1","title":"Morning"}]})";
             s.instead("GET /v1/users/1/playlists", {.body = one});
             s.instead("GET /v1/users/1/playlists", {.body = R"({"totalNumberOfItems":2,"items":[]})"});
             s.pull();
             s.always("GET /v1/users/1/playlists", {.body = R"({"totalNumberOfItems":2,"items":[]})"});
             s.pull();
             s.usualAgain();
             s.always("GET /v1/users/1/playlists", {.body = "{}"});
             s.pull();
             s.usualAgain();
             s.always("GET /v1/users/1/playlists", {.body = R"({"totalNumberOfItems":2,"items":[{"uuid":"u1","title":"Morning"},{"uuid":"u1","title":"Morning"}]})"});
             s.pull();
             s.usualAgain();
             s.instead("GET /v1/users/1/playlists", {.body = "{\"totalNumberOf"});
             s.pull();
         }},
        {"pull: an account that is empty all of a sudden",
         [](Sync &s) {
             afterFirstPull(s);
             s.always("GET /v1/users/1/playlists", {.body = R"({"items":[]})"});
             s.pull();
             s.usualAgain();
             s.always("GET /v1/users/1/playlists", {.body = R"({"totalNumberOfItems":0,"items":[]})"});
             user().applies = {false};
             s.pull();
         }},
        {"pull: the folders fail",
         [](Sync &s) {
             afterFirstPull(s);
             s.instead("GET /v2/my-collection/playlists/folders", {.status = 403});
             s.pull();
             s.instead("GET /v2/my-collection/playlists/folders", {.body = "{}"});
             s.pull();
             s.instead("GET /v2/my-collection/playlists/folders", {.status = 403});
             s.instead("GET /v1/users/1/playlists", {.status = 404});
             s.pull();
         }},
        {"pull: some tracks can't be read",
         [](Sync &s) {
             afterFirstPull(s);
             s.tidal.find("u1")->tracks = {"103"};
             s.tidal.find("u2")->tracks = {"203"};
             s.instead(Sync::tracksOf("u1"), {.status = 404});
             s.pull();
             s.tidal.find("u1")->tracks = {"101", "102", "103"};
             s.instead(Sync::tracksOf("u1"), {.body = R"({"totalNumberOfItems":3,"items":[{"item":{"id":101}},{"item":{"id":103}}]})"});
             s.instead(Sync::tracksOf("u1"), {.body = R"({"totalNumberOfItems":3,"items":[]})"});
             s.instead("GET /v1/users/1/favorites/tracks", {.body = R"({"items":[{"item":{"title":"no id"}}]})"});
             s.instead("GET /v1/users/1/favorites/albums", {.status = 404});
             s.pull();
             s.usualAgain();
             s.instead(Sync::tracksOf("u1"), {.body = R"({"totalNumberOfItems":3})"});
             s.pull();
         }},
        {"pull: nothing can be read",
         [](Sync &s) {
             afterFirstPull(s);
             for (const char *key : {"GET /v1/playlists/u1/tracks", "GET /v1/playlists/u2/tracks", "GET /v1/users/1/favorites/tracks", "GET /v1/users/1/favorites/albums"}) {
                 s.instead(key, {.status = 404});
             }
             s.pull();
             s.usualAgain();
             s.tidal.lists.clear();
             s.tidal.folders.clear();
             s.instead("GET /v1/users/1/favorites/tracks", {.status = 403});
             s.instead("GET /v1/users/1/favorites/albums", {.status = 404});
             s.pull();
         }},
        {"pull: many playlists, some late, some never",
         [](Sync &s) {
             for (int i = 1; i <= 7; ++i) s.remote("m" + std::to_string(i), "Many " + std::to_string(i), {std::to_string(1000 + i)});
             s.tidal.late = {Sync::tracksOf("m1"), Sync::tracksOf("m6")};
             s.instead(Sync::tracksOf("m3"), {.status = 404});
             s.always(Sync::tracksOf("m5"), noConnection());
             s.pull();
         }},
        {"pull: answers in the opposite order",
         [](Sync &s) {
             usualAccount(s);
             s.tidal.newestFirst = true;
             s.pull();
             s.tidal.albums.push_back({"72", "Shades", {"721"}});
             s.tidal.albums.push_back({"73", "Shades", {"731"}});
             s.pull();
         }},
        {"pull: every answer twice",
         [](Sync &s) {
             usualAccount(s);
             s.tidal.answersTwice = true;
             s.pull();
             s.tidal.find("u1")->tracks = {"103"};
             s.pull();
         }},
        {"pull: TIDAL asks to wait",
         [](Sync &s) {
             usualAccount(s);
             s.instead(Sync::tracksOf("u1"), {.status = 429, .headers = {{"Retry-After", "2"}}});
             s.instead("GET /v1/users/1/favorites/tracks", {.status = 500});
             s.pull();
         }},
        {"pull: the tracks of albums",
         [](Sync &s) {
             s.tidal.albums = {{"71", "Lamps", {"711"}}, {"72", "Lamps", {"721"}}, {"73", "Shades", {"731"}}, {"74", "Doors", {"741"}}, {"75", "Bells", {"751"}}, {"76", "Rows", {"761"}}};
             s.instead("GET /v1/albums/73/tracks", {.status = 404});
             s.tidal.before["GET /v1/albums/74/tracks"] = [&s] { s.userRemoves("TIDAL » Favorite Albums » Doors"); };
             s.tidal.before["GET /v1/albums/75/tracks"] = [&s] { s.named("TIDAL » Favorite Albums » Bells").rows = {"/music/a.flac"}; };
             s.tidal.before["GET /v1/albums/76/tracks"] = [&s] { s.userRenames("TIDAL » Favorite Albums » Rows", "Rows"); };
             s.pull();
             s.pull();
         }},
        {"pull: album tracks come after the imports",
         [](Sync &s) {
             usualAccount(s);
             s.tidal.late = {"GET /v1/albums/71/tracks"};
             s.pull();
         }},

        // MARK: Accounts and maps

        {"sync: signed out, and twice at once",
         [](Sync &s) {
             usualAccount(s);
             s.signOut();
             s.pull();
             s.push(1);
             s.signIn("1");
             s.begin(SyncDirection::Pull, 1);
             s.begin(SyncDirection::Push, 2);
             s.begin(SyncDirection::Pull);
             s.finish();
         }},
        {"sync: a panel that closes",
         [](Sync &s) {
             usualAccount(s);
             s.tidal.before[Sync::tracksOf("u1")] = [&s] {
                 s.say("the panel closes");
                 s.rig.closePanel(1);
             };
             s.pull(1);
             user().whileAsked = [&s] {
                 s.say("the panel closes");
                 s.rig.closePanel(2);
             };
             user().applies = {false};
             s.tidal.find("u1")->tracks = {"103"};
             s.pull(2);
         }},
        {"pull: another account in the middle",
         [](Sync &s) {
             usualAccount(s);
             s.tidal.before[Sync::tracksOf("u2")] = [&s] { s.signIn("2"); };
             s.pull();
             s.signIn("1");
             user().whileAsked = [&s] { s.signIn("2"); };
             s.pull();
             s.signIn("1");
             user().whileAsked = [&s] { s.signOut(); };
             s.pull();
         }},
        {"sync: a map of another account",
         [](Sync &s) {
             afterFirstPull(s);
             s.signIn("2");
             s.pull();
             s.push(1);
         }},
        {"sync: a map that can't be read",
         [](Sync &s) {
             afterFirstPull(s);
             s.rig.damageMap();
             s.rig.restart();
             s.push();
             s.instead(Sync::tracksOf("u2"), {.status = 404});
             s.remote("u3", "Noon", {"401"});
             user().applies = {false};
             s.pull();
             s.push();
             s.pull();
             s.push();
         }},
        {"sync: a map that can't be read, and all is there",
         [](Sync &s) {
             afterFirstPull(s);
             s.rig.damageMap();
             s.rig.restart();
             s.pull();
             s.push();
         }},
        {"sync: a map that can neither be read nor moved",
         [](Sync &s) {
             afterFirstPull(s);
             s.rig.damageMap();
             s.rig.setWritable(false);
             s.rig.restart();
             s.push();
             s.remote("u3", "Noon", {"401"});
             s.pull();
             s.rig.setWritable(true);
             s.pull();
             s.push();
         }},
        {"sync: a map that can't be written",
         [](Sync &s) {
             usualAccount(s);
             s.rig.setWritable(false);
             s.pull();
             s.list("TIDAL » New", {"111"});
             s.push();
             s.rig.setWritable(true);
             s.push();
         }},
        {"sync: after a restart",
         [](Sync &s) {
             afterFirstPull(s);
             s.rig.restart();
             s.userRenames("TIDAL » Morning", "My mornings");
             s.removeRemote("u2");
             s.tidal.find("u1")->tracks = {"103"};
             s.pull();
             s.rig.restart();
             s.push();
         }},
        {"pull: the program quits",
         [](Sync &s) {
             afterFirstPull(s);
             s.removeRemote("u1");
             s.tidal.before[Sync::tracksOf("u2")] = [&s] {
                 s.quit();
             };
             s.pull(1);
         }},
    };
    return all;
}

inline const std::vector<Scenario> &pushScenarios() {
    static const std::vector<Scenario> all = {
        {"push: nothing",
         [](Sync &s) {
             s.list("Mine", {"101"});
             s.push();
             s.push(1);
             s.instead("GET /v1/users/1/playlists", {.status = 404});
             s.push(1);
         }},
        {"push: a new playlist",
         [](Sync &s) {
             s.list("Mine", {"101"});
             s.list("TIDAL » Moods » New & old", {"101", "/music/a.flac", "102", "101"});
             s.push();
             s.push();
             s.pull();
         }},
        {"push: cancelled in the preview",
         [](Sync &s) {
             s.list("TIDAL » New", {"101"});
             user().applies = {false};
             s.push();
         }},
        {"push: added tracks",
         [](Sync &s) {
             afterFirstPull(s);
             s.named("TIDAL » Morning").rows = {"tidal://track/103", "tidal://track/101", "https://tidal.com/browse/track/104", "tidal://track/103", "tidal://album/71"};
             s.push();
             s.push();
         }},
        {"push: files",
         [](Sync &s) {
             debugLoggingCacheRef() = true;
             s.tidal.isrcs = {{"501", "QZAB12400501"}, {"502", "QZAB12400502"}, {"503", "QZAB12400503"}, {"504", "QZAB12400504"}, {"505", "QZAB12400505"}, {"506", "QZAB12400506"}};
             s.file("/music/tagged.flac", " 500 ", "QZAB12400501");
             s.file("/music/badtag.flac", "nonsense", "QZAB12400502");
             s.file("/music/plain.flac", "", "");
             s.file("/music/unknown.flac", "", "QZAB12400999");
             s.file("/music/same.flac", "", "QZAB12400502");
             s.file("/music/late.flac", "", "QZAB12400503");
             s.file("/music/refused.flac", "", "QZAB12400504");
             s.file("/music/five.flac", "", "QZAB12400505");
             s.file("/music/six & more.flac", "", "QZAB12400506");
             s.list("TIDAL » Files", {"/music/late.flac", "/music/tagged.flac", "/music/badtag.flac", "/music/plain.flac", "100", "/music/unknown.flac", "/music/same.flac",
                                      "/music/refused.flac", "/music/five.flac", "/music/six & more.flac", "/music/noinfo.flac"});
             s.tidal.late = {"GET /v1/tracks/503"};
             s.always("GET /v1/tracks/504", {.status = 404});
             s.push();
         }},
        {"push: an ISRC that is looked up by search",
         [](Sync &s) {
             s.always("GET https://openapi.tidal.com/v2/tracks", {.status = 403});
             s.instead("GET /v1/search/tracks", {.body = R"({"items":[{"id":601,"title":"A","isrc":"QZAB12400601"},{"id":602,"title":"B","isrc":"QZAB12400600"}]})"});
             s.file("/music/a.flac", "", "QZAB12400600");
             s.list("TIDAL » Files", {"/music/a.flac"});
             s.push();
         }},
        {"push: an empty playlist, and one without a TIDAL track",
         [](Sync &s) {
             s.list("TIDAL » Empty", {});
             s.list("TIDAL » Files", {"/music/a.flac"});
             s.push();
         }},
        {"push: creating fails",
         [](Sync &s) {
             s.list("TIDAL » One", {"101"});
             s.list("TIDAL » Two", {"102"});
             s.list("TIDAL » Three", {"103"});
             s.instead("POST /v1/users/1/playlists", {.status = 500});
             s.instead("POST /v1/users/1/playlists", {.body = "{}"});
             s.push();
             s.push();
         }},
        {"push: no ETag",
         [](Sync &s) {
             s.list("TIDAL » One", {"101"});
             s.instead("GET /v1/playlists/new-1", {.status = 404});
             s.push();
             s.instead("GET /v1/playlists/new-1", {.body = R"({"uuid":"new-1"})"});
             s.push();
             s.instead("GET /v1/playlists/new-1", {.status = 404});
             s.push();
             s.push();
         }},
        {"push: a new playlist whose answer has no ETag",
         [](Sync &s) {
             s.list("TIDAL » One", {"101"});
             s.instead("GET /v1/playlists/new-1", {.body = R"({"uuid":"new-1"})"});
             s.push();
         }},
        {"push: adding fails",
         [](Sync &s) {
             s.list("TIDAL » One", {"101"});
             s.list("TIDAL » Two", {"102"});
             s.instead("POST /v1/playlists/new-1/items", {.status = 412});
             s.always("POST /v1/playlists/new-2/items", noConnection());
             s.push();
             s.usualAgain();
             s.push();
         }},
        {"push: reading before an update fails",
         [](Sync &s) {
             afterFirstPull(s);
             s.named("TIDAL » Morning").rows.push_back("tidal://track/109");
             s.named("TIDAL » Moods » Evening").rows.push_back("tidal://track/209");
             s.instead(Sync::tracksOf("u1"), {.body = R"({"totalNumberOfItems":3,"items":[{"item":{"title":"no id"}}]})"});
             s.push();
         }},
        {"push: answers in the opposite order",
         [](Sync &s) {
             s.list("TIDAL » One", {"101"});
             s.list("TIDAL » Two", {"102"});
             s.list("TIDAL » Three", {"103"});
             s.tidal.newestFirst = true;
             s.push();
         }},
        {"push: every answer twice",
         [](Sync &s) {
             s.list("TIDAL » One", {"101"});
             s.list("TIDAL » Two", {"102"});
             s.tidal.answersTwice = true;
             s.push();
             s.push();
         }},
        {"push: a creation that answers last",
         [](Sync &s) {
             afterFirstPull(s);
             s.list("TIDAL » One", {"111"});
             s.named("TIDAL » Morning").rows.push_back("tidal://track/109");
             s.tidal.late = {"POST /v1/users/1/playlists"};
             s.push();
         }},
        {"push: playlists change while the preview is open",
         [](Sync &s) {
             afterFirstPull(s);
             s.list("TIDAL » One", {"111"});
             s.list("TIDAL » Two", {"112"});
             s.named("TIDAL » Morning").rows.push_back("tidal://track/109");
             user().whileAsked = [&s] {
                 s.userRemoves("TIDAL » One");
                 s.userRenames("TIDAL » Two", "Mine now");
                 s.userRemoves("TIDAL » Morning");
             };
             s.push();
         }},
        {"push: what TIDAL has already",
         [](Sync &s) {
             usualAccount(s);
             s.remote("u3", "Noon", {"401"});
             s.remote("u4", "Unread", {"402"});
             s.list("TIDAL » Morning", {"900"});
             s.list("TIDAL » Same tracks", {"401"});
             s.list("TIDAL » Different", {"901"});
             s.list("TIDAL » Twice", {"902"});
             s.list("TIDAL » Twice", {"903"});
             s.instead(Sync::tracksOf("u4"), {.status = 404});
             s.push();
         }},
        {"push: no longer synced, and gone",
         [](Sync &s) {
             afterFirstPull(s);
             s.userRenames("TIDAL » Morning", "TIDAL » Kept");
             s.removeRemote("u1");
             s.pull();
             s.push();
             s.removeRemote("u2");
             s.push();
         }},
        {"push: a map with names alone",
         [](Sync &s) {
             s.remote("u1", "Morning", {"101"});
             s.list("TIDAL » Morning", {"101", "102"});
             SyncMap map;
             map.setName("TIDAL » Morning", std::nullopt, "u1");
             s.rig.writeMap(map);
             s.rig.restart();
             s.push();
         }},
        {"push: a host without playlist GUIDs",
         [](Sync &s) {
             local().hasGuids = false;
             s.remote("u1", "Morning", {"101"});
             s.list("TIDAL » New", {"111"});
             s.list("TIDAL » Morning", {"101", "102"});
             SyncMap map;
             map.setName("TIDAL » Morning", std::nullopt, "u1");
             s.rig.writeMap(map);
             s.rig.restart();
             s.push();
         }},
        {"push: another account in the middle",
         [](Sync &s) {
             s.list("TIDAL » One", {"101"});
             s.tidal.before["GET /v1/users/1/playlists"] = [&s] { s.signIn("2"); };
             s.push();
             s.signIn("1");
             user().whileAsked = [&s] { s.signIn("2"); };
             s.push();
             s.signIn("1");
             s.push();
         }},
        {"push: the program quits",
         [](Sync &s) {
             s.list("TIDAL » One", {"101"});
             s.tidal.before["GET /v1/playlists/new-1"] = [&s] {
                 s.quit();
             };
             s.push();
         }},
    };
    return all;
}

inline std::vector<Scenario> scenarios() {
    std::vector<Scenario> all = pullScenarios();
    all.insert(all.end(), pushScenarios().begin(), pushScenarios().end());
    return all;
}

}
JL_COMPONENT_END
