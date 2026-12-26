#pragma once
//
//  BrowserScenarios.h
//
//  The browser panel as its user sees it: what is typed, clicked and chosen,
//  what TIDAL is asked and answers, and what the panel then shows. One thread;
//  an answer comes when the scenario says so. The same scenarios run on the
//  Mac's panel and on the core's model with a table made of text. For tests on
//  both platforms; include it once in a program.
//
//  The API client and what it remembers live through all scenarios, as they do
//  in foobar2000, so their order counts.
//

#include "FakeSync.h"
#include "tidal/BrowserState.h"
#include "tidal/Session.h"
#include "tidal/fb2k/TidalConfig.h"

JL_COMPONENT_BEGIN(tidal)
namespace browsing {

using player::world;
using syncing::executor;
using syncing::inQuotes;
using syncing::jsonText;
using syncing::line;
using syncing::local;

// MARK: TIDAL

/// Lists by path, as JSON entries. A search is "search <kind> <query>".
struct Catalogue {
    std::map<std::string, std::vector<std::string>> lists;
    std::map<std::string, std::string> objects;
    std::map<std::string, std::deque<syncing::Answer>> instead;  // by path, used up one by one
    std::deque<syncing::Waiting> waiting;
};
inline Catalogue &catalogue() {
    static Catalogue &c = *new Catalogue;
    return c;
}

inline std::string queryField(const std::string &query, std::string_view wanted) {
    for (const auto &[name, value] : url::parseQuery(query)) {
        if (name == wanted) return value.value_or("");
    }
    return "";
}

struct BrowserServer final : HttpClient {
    static std::string keyOf(const std::string &shown) {
        const std::size_t mark = shown.find('?');
        const std::string path = shown.substr(0, mark), query = mark == std::string::npos ? "" : shown.substr(mark + 1);
        if (path != "/v1/search") return path;
        return "search " + queryField(query, "types") + " " + queryField(query, "query");
    }
    static syncing::Answer answerTo(const HttpRequest &request) {
        Catalogue &c = catalogue();
        const std::string shown = syncing::shownUrl(request.url), key = keyOf(shown);
        if (const auto found = c.instead.find(key); found != c.instead.end() && !found->second.empty()) {
            const syncing::Answer answer = found->second.front();
            found->second.pop_front();
            return answer;
        }
        const std::string query = shown.find('?') == std::string::npos ? "" : shown.substr(shown.find('?') + 1);
        if (const auto found = c.objects.find(key); found != c.objects.end()) return {.body = found->second};
        if (const auto found = c.lists.find(key); found != c.lists.end()) {
            const std::string page = syncing::pageJson(found->second, query);
            if (!key.starts_with("search ")) return {.body = page};
            return {.body = "{\"" + text::lower(queryField(query, "types")) + "\":" + page + "}"};
        }
        if (request.method != "GET") return {.body = "{}"};
        return {.status = 404};
    }

    void send(HttpRequest request, CancelToken cancel, HttpDone done) override {
        const std::string shown = syncing::shownUrl(request.url);
        line(request.method + " " + shown + (request.body.empty() ? "" : " " + std::string(request.body.begin(), request.body.end())));
        catalogue().waiting.push_back({keyOf(shown), std::move(request), std::move(cancel), std::move(done)});
    }
    Result<HttpResponse> sendAndWait(HttpRequest, const std::function<bool()> &) override { return Error{ErrorKind::Failed, 0, "not asked for"}; }

    /// The oldest request's answer, on a thread that isn't the main one.
    static void answerOne() {
        const syncing::Waiting next = std::move(catalogue().waiting.front());
        catalogue().waiting.pop_front();
        const syncing::Answer answer = answerTo(next.request);
        HttpResponse response = FakeHttp::text(answer.status, answer.body);
        executor()->post(Priority::Utility, [response, done = next.done] { done(response); });
    }
};

// MARK: Its records, with invented names

struct Song {
    int id;
    std::string title;
    std::string artist = "Ada";
    int number = 1;
    int seconds = 185;
    std::string more = {};  // JSON members
    std::string album = "{\"id\":70,\"title\":\"Lamps\",\"cover\":\"c-70\"}";
};
inline std::string songJson(const Song &s) {
    return "{\"id\":" + std::to_string(s.id) + ",\"title\":" + jsonText(s.title) + ",\"artist\":{\"id\":9,\"name\":" + jsonText(s.artist) +
           "},\"trackNumber\":" + std::to_string(s.number) + ",\"duration\":" + std::to_string(s.seconds) + ",\"audioQuality\":\"LOSSLESS\"" +
           (s.album.empty() ? "" : ",\"album\":" + s.album) + (s.more.empty() ? "" : "," + s.more) + "}";
}
/// `count` songs with ids from `first`.
inline std::vector<std::string> songs(int first, int count, const std::string &name = "Song") {
    std::vector<std::string> out;
    for (int i = 0; i < count; ++i) out.push_back(songJson({first + i, name + " " + std::to_string(i + 1), "Ada", i + 1}));
    return out;
}
inline std::string albumJson(int id, const std::string &title, const std::string &artist = "Ada", const std::string &more = "\"numberOfTracks\":2") {
    return "{\"id\":" + std::to_string(id) + ",\"title\":" + jsonText(title) + ",\"cover\":\"c-" + std::to_string(id) + "\"" +
           (artist.empty() ? "" : ",\"artist\":{\"id\":9,\"name\":" + jsonText(artist) + "}") + (more.empty() ? "" : "," + more) + "}";
}
inline std::vector<std::string> albums(int first, int count) {
    std::vector<std::string> out;
    for (int i = 0; i < count; ++i) out.push_back(albumJson(first + i, "Album " + std::to_string(i + 1)));
    return out;
}
inline std::string artistJson(int id, const std::string &name) {
    return "{\"id\":" + std::to_string(id) + ",\"name\":" + jsonText(name) + ",\"picture\":\"p-" + std::to_string(id) + "\"}";
}
inline std::string playlistJson(const std::string &uuid, const std::string &title, int count) {
    return "{\"uuid\":" + jsonText(uuid) + ",\"title\":" + jsonText(title) + ",\"numberOfTracks\":" + std::to_string(count) + ",\"squareImage\":\"s-" + uuid + "\"}";
}
/// As favorites and playlists carry their entries.
inline std::vector<std::string> asItems(const std::vector<std::string> &all) {
    std::vector<std::string> out;
    for (const std::string &one : all) out.push_back("{\"item\":" + one + "}");
    return out;
}

// MARK: foobar2000's playlists

/// With all that adding tracks to one asks for.
struct BrowserPlaylists : syncing::SyncPlaylistsService {
    static t_uint32 filterOf(t_size i) {
        const auto &lock = at(i).lock;
        return lock.is_valid() ? lock->get_filter_mask() : 0;
    }
    void set_active_playlist(t_size i) override {
        note("active: " + inQuotes(at(i).name));
        local().active = i;
    }
    t_uint32 playlist_lock_get_filter_mask(t_size i) override { return filterOf(i); }
    t_size playlist_insert_items(t_size i, t_size base, const pfc::list_base_const_t<metadb_handle_ptr> &items, const bit_array &selection) override {
        syncing::LocalList &list = at(i);
        std::vector<std::string> paths;
        bool selectsAll = true;
        for (t_size n = 0; n < items.get_count(); ++n) {
            paths.push_back(items[n]->get_path());
            selectsAll = selectsAll && selection.get(n);
        }
        const bool isRefused = filterOf(i) & playlist_lock::filter_add;
        note("insert into " + inQuotes(list.name) + " at " + std::to_string(base) + ":" + syncing::joined(paths) + (selectsAll ? ", selected" : "") +
             (isRefused ? ": refused" : ""));
        if (isRefused) return SIZE_MAX;
        base = std::min<t_size>(base, list.rows.size());
        list.rows.insert(list.rows.begin() + static_cast<std::ptrdiff_t>(base), paths.begin(), paths.end());
        return base;
    }
    bool playlist_execute_default_action(t_size i, t_size row) override {
        note("play row " + std::to_string(row) + " of " + inQuotes(at(i).name));
        return true;
    }
    void queue_add_item_playlist(t_size i, t_size row) override { note("queue row " + std::to_string(row) + " of " + inQuotes(at(i).name)); }
};

// MARK: The panel

/// What it shows. An empty text of a control: hidden.
struct Look {
    std::string columns;  // with the widths they start with
    std::vector<std::string> rows;
    std::string controls;  // those shown, and their choices
    std::string trail;     // of the navigation bar, with the tooltips
    std::string status;
    bool isBusy = false;
    bool canSync = true;
    std::string selection;
    int topRow = 0;
};

/// A drag of rows, as a drop target reads it.
struct DragRead {
    std::vector<std::string> items;  // for each: its formats, in one line
};

struct Rig {
    virtual ~Rig() = default;
    virtual void open() = 0;
    virtual void close() = 0;

    // What the user does.
    virtual void choosePanel(PanelMode mode) = 0;
    virtual void chooseType(SearchType type) = 0;
    virtual void chooseSection(LibrarySection section) = 0;
    /// The search field gets the keyboard, and its text changes to this.
    virtual void type(const std::string &text) = 0;
    /// The field's X while the keyboard is elsewhere: no change is reported.
    virtual void clearField() = 0;
    /// Enter, or the keyboard goes elsewhere.
    virtual void endTyping(bool isEnter) = 0;
    virtual bool isTyping() = 0;
    virtual void select(const std::vector<int> &rows) = 0;
    virtual void doubleClick(int row) = 0;
    virtual void back() = 0;
    virtual void parent() = 0;
    virtual void sync(bool isPull) = 0;
    /// So that this row is at the top; -1: to the end.
    virtual void scrollTo(int row) = 0;
    /// The menu over a row (-1: beside them), an item in each line.
    virtual std::vector<std::string> menu(int row) = 0;
    /// By its title, of a submenu's too.
    virtual void choose(int row, const std::string &title) = 0;
    virtual DragRead drag(const std::vector<int> &rows) = 0;

    // What happens to it.
    /// The sign-in has changed, or the way it is shown.
    virtual void signInChanged() = 0;
    virtual void pass(Millis time) = 0;
    /// Everything posted.
    virtual void run() = 0;

    virtual Look look() = 0;
    /// Cells with their colours and fonts.
    virtual std::vector<std::string> styledRows() = 0;
    /// Texts of the controls that never change.
    virtual std::vector<std::string> texts() = 0;

    virtual void setSession(std::optional<Session> session) = 0;
    /// What the panel remembers of its searches.
    virtual void setSaved(std::optional<int> type, std::optional<std::string> query) = 0;
    virtual std::string saved() = 0;
    /// Text on the clipboard since the last call.
    virtual std::optional<std::string> takeClipboard() = 0;
};

inline Session usualSession() {
    Session s;
    s.accessToken = "test-access";
    s.refreshToken = "test-refresh";
    s.expiry = executor()->clock().wall() + std::chrono::days(30);
    s.userId = "1";
    s.username = "ada";
    s.email = "ada@example.com";
    s.countryCode = "US";
    return s;
}

/// Does what a scenario says and writes down what comes of it.
class Panel {
public:
    explicit Panel(Rig &rig) : rig_(rig) {
        world().written.clear();
        local() = {};
        catalogue() = {};
        rig_.setSession(usualSession());
        rig_.setSaved(std::nullopt, std::nullopt);
        TidalConfig::setSignInDisplay(kDefaultSignInDisplay);
    }
    ~Panel() {
        shown_.reset();
        rig_.close();
    }

    Rig &rig() { return rig_; }

    void does(const std::string &what, const std::function<void()> &body) {
        line("> " + what);
        body();
        show();
    }
    void open() {
        does("open", [&] { rig_.open(); });
    }
    void close() {
        line("> close");
        shown_.reset();
        rig_.close();
        rig_.run();
    }
    /// All answers, and those to what is asked because of them.
    void answers() {
        does("answers", [&] {
            for (rig_.run(); !catalogue().waiting.empty(); rig_.run()) BrowserServer::answerOne();
        });
    }
    void answer() {
        does("answer", [&] {
            BrowserServer::answerOne();
            rig_.run();
        });
    }
    void type(const std::string &what) {
        does("type " + inQuotes(what), [&] { rig_.type(what); });
    }
    void pass(int milliseconds) {
        does(std::to_string(milliseconds) + " ms", [&] { rig_.pass(Millis(milliseconds)); });
    }
    void endTyping(bool isEnter) {
        does(isEnter ? "Enter" : "click elsewhere", [&] { rig_.endTyping(isEnter); });
    }
    void clearField() {
        does("X of the search field", [&] { rig_.clearField(); });
    }
    void search(const std::string &what) {
        type(what);
        endTyping(true);
        answers();
    }
    void panel(PanelMode mode) {
        does(mode == PanelMode::Search ? "Search" : "Library", [&] { rig_.choosePanel(mode); });
    }
    void kind(SearchType type) {
        static constexpr const char *kNames[] = {"Tracks", "Albums", "Artists"};
        does(kNames[static_cast<int>(type)], [&] { rig_.chooseType(type); });
    }
    void section(LibrarySection section) {
        static constexpr const char *kNames[] = {"Favorites", "Albums of the library", "Playlists"};
        does(kNames[static_cast<int>(section)], [&] { rig_.chooseSection(section); });
    }
    void select(const std::vector<int> &rows) {
        does("select " + numbers(rows), [&] { rig_.select(rows); });
    }
    void doubleClick(int row) {
        does("double click " + std::to_string(row), [&] { rig_.doubleClick(row); });
    }
    void back() {
        does("back", [&] { rig_.back(); });
    }
    void parent() {
        does("the level above", [&] { rig_.parent(); });
    }
    void sync(bool isPull) {
        does(isPull ? "Pull" : "Push", [&] { rig_.sync(isPull); });
    }
    void scrollTo(int row) {
        does(row < 0 ? "scroll to the end" : "scroll to " + std::to_string(row), [&] { rig_.scrollTo(row); });
    }
    void menu(int row) {
        line("> menu over " + std::to_string(row));
        for (const std::string &item : rig_.menu(row)) line("| " + item);
    }
    void choose(int row, const std::string &title) {
        does(inQuotes(title) + " over " + std::to_string(row), [&] { rig_.choose(row, title); });
    }
    void drag(const std::vector<int> &rows) {
        does("drag " + numbers(rows), [&] {
            for (const std::string &item : rig_.drag(rows).items) line("* " + item);
        });
    }
    void signInChanged() {
        does("the sign-in has changed", [&] {
            rig_.signInChanged();
            rig_.run();
        });
    }
    void styles() {
        const std::vector<std::string> rows = rig_.styledRows();
        for (std::size_t i = 0; i < std::min<std::size_t>(rows.size(), 6); ++i) line("| " + rows[i]);
    }

    /// The oldest import ends.
    void imported(syncing::ImportEnd::Kind how = syncing::ImportEnd::All) {
        does(how == syncing::ImportEnd::All ? "imported" : "imported nothing", [&] {
            const syncing::Import import = std::move(local().imports.front());
            local().imports.pop_front();
            if (how == syncing::ImportEnd::Aborted) return import.notify->on_aborted();
            metadb_handle_list items;
            for (const std::string &path : import.paths) {
                if (how == syncing::ImportEnd::All) items.add_item(player::handleOf(path));
            }
            import.notify->on_completion(items);
        });
    }
    /// A playlist of foobar2000's.
    void has(const std::string &name, std::vector<std::string> rows, bool isActive = true, t_uint32 filter = 0) {
        syncing::LocalList list{++local().lastNumber, name, std::move(rows)};
        if (filter) {
            const service_ptr_t<service_impl_t<syncing::ForeignLock>> lock = new service_impl_t<syncing::ForeignLock>();
            lock->mask = filter;
            list.lock = lock;
        }
        local().lists.push_back(list);
        if (isActive) local().active = local().lists.size() - 1;
    }
    void loses(std::size_t index) {
        local().lists.erase(local().lists.begin() + static_cast<std::ptrdiff_t>(index));
        if (local().active != SIZE_MAX && local().active > index) --local().active;
        else if (local().active == index) local().active = SIZE_MAX;
    }

    /// What has changed since the last time.
    void show() {
        Look now = rig_.look();
        const Look was = shown_.value_or(Look{.topRow = -1});
        const bool isNew = !shown_;
        if (now.columns != was.columns) line("  columns " + now.columns);
        if (now.controls != was.controls) line("  controls " + now.controls);
        if (now.trail != was.trail) line(now.trail.empty() ? "  no trail" : "  trail " + now.trail);
        if (isNew || now.rows != was.rows) writeRows(now.rows);
        if (isNew || now.selection != was.selection) line("  selected " + (now.selection.empty() ? "nothing" : now.selection));
        if (now.topRow != was.topRow) line("  from row " + std::to_string(now.topRow));
        if (isNew || now.status != was.status) line("  status " + inQuotes(now.status));
        if (now.isBusy != was.isBusy) line(now.isBusy ? "  busy" : "  not busy");
        if (now.canSync != was.canSync) line(now.canSync ? "  Pull and Push" : "  no Pull and Push");
        if (const auto copied = rig_.takeClipboard()) line("  copied " + inQuotes(text::replaceAll(*copied, "\n", " ")));
        shown_ = std::move(now);
    }

private:
    static std::string numbers(const std::vector<int> &rows) {
        std::vector<std::string> out;
        for (const int row : rows) out.push_back(std::to_string(row));
        return text::join(out, ",");
    }
    static void writeRows(const std::vector<std::string> &rows) {
        line("  " + std::to_string(rows.size()) + " rows");
        for (std::size_t i = 0; i < rows.size(); ++i) {
            if (rows.size() > 6 && i >= 2 && i + 1 < rows.size()) continue;
            line("  | " + rows[i]);
        }
    }

    Rig &rig_;
    std::optional<Look> shown_;
};

struct Scenario {
    const char *name;
    void (*run)(Panel &);
};

/// Before the first scenario, once.
inline void beginBrowsing(service_ptr imports) {
    player::Program &p = player::program();
    p.add(playlist_manager::class_guid, new BrowserPlaylists());
    p.add(playlist_incoming_item_filter::class_guid, std::move(imports));
    p.add(main_thread_callback_manager::class_guid, new service_impl_t<syncing::MainThread>());
    p.add(metadb::class_guid, new service_impl_t<player::Library>());
    p.add(fb2k::configStore::class_guid, new service_impl_t<player::Settings>());
}
inline void beginLog() {
    setLogBackend([](LogLevel level, const char *message) {
        const std::string said = std::string(message).substr(std::string_view("[Tidal] ").size());
        if (!player::isNoise(said)) line((level == LogLevel::Error ? "log E " : "log ") + said);
    });
    debugLoggingCacheRef() = true;
}

/// What it writes down.
inline std::string outcome(Rig &rig, const Scenario &scenario) {
    {
        Panel panel(rig);
        scenario.run(panel);
        catalogue().waiting.clear();
    }
    rig.run();
    return std::exchange(world().written, {});
}

// MARK: The scenarios

inline void usualTracks(Panel &p, const std::string &query = "lamp", int first = 101) {
    (void)p;
    catalogue().lists["search TRACKS " + query] = {songJson({first, "Ember"}), songJson({first + 1, "Dusk", "Bo", 2, 3725}), songJson({first + 2, "Tide", "Cyr", 3, 59})};
}
inline void usualAlbum(int id, int firstTrack, int count, const std::string &title = "Lamps") {
    const std::string path = "/v1/albums/" + std::to_string(id);
    catalogue().objects[path] = albumJson(id, title);
    catalogue().lists[path + "/tracks"] = songs(firstTrack, count);
}
inline void toLibrary(Panel &p, LibrarySection section) {
    p.panel(PanelMode::Library);
    p.answers();
    if (section == LibrarySection::FavTracks) return;
    p.section(section);
    p.answers();
}
inline constexpr const char *kFavTracks = "/v1/users/1/favorites/tracks", *kFavAlbums = "/v1/users/1/favorites/albums", *kPlaylists = "/v1/users/1/playlists";

inline std::vector<Scenario> scenarios() {
    return {
        {"texts",
         [](Panel &p) {
             p.open();
             for (const std::string &text : p.rig().texts()) line("| " + text);
             p.menu(-1);
             p.back();
             p.parent();
         }},
        {"the last search again",
         [](Panel &p) {
             catalogue().lists["search ALBUMS lamp"] = {albumJson(70, "Lamps")};
             p.rig().setSaved(1, "lamp");
             p.open();
             p.answers();
             p.kind(SearchType::Artists);
             p.answers();
             line(p.rig().saved());
         }},
        {"odd stored values",
         [](Panel &p) {
             usualTracks(p);
             for (const int type : {-1, 3}) {
                 p.rig().setSaved(type, "");
                 p.open();
                 p.close();
             }
             p.rig().setSaved(2, std::nullopt);
             p.open();
         }},
        {"signed out",
         [](Panel &p) {
             usualTracks(p);
             p.rig().setSession(std::nullopt);
             p.rig().setSaved(0, "lamp");
             p.open();
             p.type("lamps");
             p.endTyping(true);
             p.panel(PanelMode::Library);
             p.section(LibrarySection::FavAlbums);
             p.sync(true);
             p.panel(PanelMode::Search);
             line(p.rig().saved());
             p.rig().setSession(usualSession());
             p.signInChanged();
             p.search("lamp");
             p.rig().setSession(std::nullopt);
             p.signInChanged();
         }},
        {"who is signed in",
         [](Panel &p) {
             p.open();
             const std::pair<std::optional<std::string>, std::optional<std::string>> all[] = {
                 {"ada", "ada@example.com"}, {std::nullopt, "ada@example.com"}, {"ada", std::nullopt}, {"", ""}, {std::nullopt, std::nullopt}};
             for (const int display : {SignInDisplayHidden, SignInDisplayEmail, SignInDisplayUsername}) {
                 TidalConfig::setSignInDisplay(display);
                 for (const auto &[name, email] : all) {
                     Session session = usualSession();
                     session.username = name;
                     session.email = email;
                     p.rig().setSession(session);
                     p.signInChanged();
                 }
             }
         }},
        {"typing",
         [](Panel &p) {
             usualTracks(p);
             usualTracks(p, "lamps", 111);
             p.open();
             p.type("lam");
             p.pass(300);
             p.type("  lamp\n");
             p.pass(300);
             p.pass(150);
             p.styles();
             // The answer to what was typed before is dropped.
             p.type("lamps");
             p.pass(400);
             p.answer();
             p.answers();
             line(p.rig().saved());
             p.type("  ");
             p.pass(1000);
             p.type("la");
             p.type("");
             p.pass(1000);
         }},
        {"the end of typing",
         [](Panel &p) {
             usualTracks(p);
             p.open();
             p.type("lamp");
             p.endTyping(false);
             p.answers();
             p.pass(1000);
             p.type("lamp");
             p.pass(400);
             p.answers();
             p.endTyping(false);
             p.type("lamp");
             p.endTyping(true);
             p.answers();
             // Again, although nothing has changed.
             p.type("lamp");
             p.endTyping(true);
             p.answers();
             p.type("");
             p.endTyping(true);
         }},
        {"pages of a search",
         [](Panel &p) {
             catalogue().lists["search TRACKS many"] = songs(1001, 120);
             p.open();
             p.type("many");
             p.endTyping(true);
             p.scrollTo(-1);
             p.answers();
             p.scrollTo(20);
             p.scrollTo(-1);
             p.scrollTo(-1);
             p.answers();
             p.scrollTo(-1);
             p.answers();
             p.scrollTo(-1);
             p.scrollTo(0);
             // Only the first page counts for a list that ends with it.
             catalogue().lists["search TRACKS exact"] = songs(1201, 50);
             p.search("exact");
             p.scrollTo(-1);
             p.answers();
             p.scrollTo(-1);
         }},
        {"a search that fails",
         [](Panel &p) {
             catalogue().lists["search TRACKS many"] = songs(1001, 60);
             p.open();
             p.search("nowhere");
             p.search("many");
             catalogue().instead["search TRACKS many"] = {{.status = 404}};
             p.scrollTo(-1);
             p.answers();
             p.scrollTo(30);
             p.scrollTo(-1);
             p.answers();
         }},
        {"kinds of search",
         [](Panel &p) {
             usualTracks(p);
             catalogue().lists["search ALBUMS lamp"] = {
                 albumJson(71, "Lamps", "Ada", "\"numberOfTracks\":12,\"releaseDate\":\"2021-03-05\",\"audioQuality\":\"HI_RES_LOSSLESS\""),
                 albumJson(72, "Žár ♪", "", "\"numberOfTracks\":0,\"audioQuality\":\"LOW\"")};
             catalogue().lists["search ARTISTS lamp"] = {artistJson(9, "Ada"), "{\"id\":10,\"name\":\"Bo\"}"};
             catalogue().lists["search TRACKS none"] = catalogue().lists["search ALBUMS none"] = catalogue().lists["search ARTISTS none"] = {};
             p.open();
             p.kind(SearchType::Albums);
             p.kind(SearchType::Tracks);
             p.search("lamp");
             p.kind(SearchType::Tracks);
             p.kind(SearchType::Albums);
             p.answers();
             p.styles();
             p.kind(SearchType::Artists);
             p.answers();
             p.styles();
             p.menu(0);
             p.search("none");
             p.kind(SearchType::Albums);
             p.answers();
             p.kind(SearchType::Tracks);
             p.answers();
             line(p.rig().saved());
         }},
        {"qualities",
         [](Panel &p) {
             const auto song = [](int id, const std::string &more) { return songJson({id, "Q", "Ada", 1, 60, more}); };
             catalogue().lists["search TRACKS q"] = {song(1, "\"mediaMetadata\":{\"tags\":[\"LOSSLESS\",\"HIRES_LOSSLESS\"]}"),
                                                     song(2, "\"mediaMetadata\":{\"tags\":[]}"), song(3, "\"version\":\"Live\""),
                                                     "{\"id\":4,\"audioQuality\":\"HI_RES\"}", "{\"id\":5,\"audioQuality\":\"DOLBY_ATMOS\"}", "{\"id\":6}"};
             p.open();
             p.search("q");
             p.styles();
         }},
        {"favorite tracks",
         [](Panel &p) {
             catalogue().lists[kFavTracks] = asItems(songs(2001, 70));
             p.open();
             p.panel(PanelMode::Library);
             p.answers();
             p.section(LibrarySection::FavTracks);
             p.scrollTo(-1);
             p.answers();
             p.scrollTo(-1);
             p.panel(PanelMode::Search);
             p.panel(PanelMode::Library);
             p.answers();
             // A page that fails can be asked for again.
             catalogue().instead[kFavTracks] = {{.status = 404}};
             p.scrollTo(-1);
             p.answers();
             p.scrollTo(3);
             p.scrollTo(-1);
             p.answers();
         }},
        {"favorite albums and playlists",
         [](Panel &p) {
             catalogue().lists[kFavTracks] = {};
             catalogue().lists[kFavAlbums] = asItems(albums(2101, 51));
             catalogue().lists[kPlaylists] = {playlistJson("u-1", "Morning", 2), playlistJson("u-2", "Evening", 0)};
             p.open();
             toLibrary(p, LibrarySection::FavAlbums);
             p.scrollTo(-1);
             p.answers();
             p.section(LibrarySection::Playlists);
             p.answers();
             p.styles();
             p.scrollTo(-1);
             p.menu(0);
             p.panel(PanelMode::Search);
             p.panel(PanelMode::Library);
             p.answers();
         }},
        {"a library that fails",
         [](Panel &p) {
             p.open();
             for (const auto section : {LibrarySection::FavTracks, LibrarySection::FavAlbums, LibrarySection::Playlists}) toLibrary(p, section);
         }},
        {"sections in a hurry",
         [](Panel &p) {
             catalogue().lists[kFavTracks] = asItems(songs(2001, 60));
             catalogue().lists[kFavAlbums] = asItems(albums(2101, 1));
             catalogue().lists[kPlaylists] = {playlistJson("u-1", "Morning", 2)};
             usualTracks(p);
             p.open();
             p.panel(PanelMode::Library);
             p.section(LibrarySection::Playlists);
             p.section(LibrarySection::FavAlbums);
             p.answers();
             p.section(LibrarySection::FavTracks);
             p.answers();
             p.scrollTo(-1);
             p.section(LibrarySection::FavAlbums);
             p.answers();
             // A search leaves the list as it is until its answer.
             p.panel(PanelMode::Search);
             p.type("lamp");
             p.endTyping(true);
             p.panel(PanelMode::Library);
             p.answers();
         }},
        {"an album and back",
         [](Panel &p) {
             catalogue().lists["search ALBUMS lamp"] = albums(300, 50);
             usualAlbum(330, 3001, 7);
             p.rig().setSaved(1, "lamp");
             p.open();
             p.answers();
             p.scrollTo(28);
             p.select({30, 31});
             p.answers();
             p.doubleClick(30);
             p.answers();
             p.styles();
             p.menu(1);
             p.scrollTo(-1);
             p.back();
             p.scrollTo(-1);
             p.answers();
             // Left before it is there, and one that isn't.
             p.doubleClick(31);
             p.back();
             p.answers();
             p.doubleClick(31);
             p.answers();
             p.kind(SearchType::Albums);
             p.answers();
         }},
        {"an artist's albums",
         [](Panel &p) {
             catalogue().lists["search ARTISTS ada"] = {artistJson(9, "Ada"), artistJson(12, "Bo")};
             catalogue().lists["/v1/artists/9/albums"] = {albumJson(400, "Lamps"), albumJson(401, "Harbour")};
             usualAlbum(401, 4001, 2, "Harbour");
             p.rig().setSaved(2, "ada");
             p.open();
             p.answers();
             p.doubleClick(0);
             p.answers();
             p.doubleClick(1);
             p.answers();
             p.parent();
             p.doubleClick(1);
             p.back();
             p.answers();
             p.back();
             p.doubleClick(1);
             p.answers();
             p.back();
             // A new search leaves the artist.
             p.doubleClick(0);
             p.answers();
             p.type("bo");
             p.pass(400);
             p.answers();
         }},
        {"an artist without albums",
         [](Panel &p) {
             catalogue().lists["search ARTISTS bo"] = {artistJson(13, "Bo"), artistJson(14, "Cyr")};
             catalogue().lists["/v1/artists/13/albums"] = catalogue().lists["/v1/artists/14/albums"] = {};
             catalogue().lists["/v1/artists/13/toptracks"] = songs(4101, 2);
             p.rig().setSaved(2, "bo");
             p.open();
             p.answers();
             p.doubleClick(0);
             p.answers();
             p.menu(0);
             p.back();
             p.doubleClick(1);
             p.answers();
             p.panel(PanelMode::Library);
         }},
        {"playlists",
         [](Panel &p) {
             catalogue().lists[kFavTracks] = {};
             catalogue().lists[kPlaylists] = {playlistJson("u-1", "Morning", 2), playlistJson("u-2", "Evening", 0), playlistJson("u-3", "Night", 7), playlistJson("u-4", "Gone", 1)};
             catalogue().lists["/v1/playlists/u-1/tracks"] = asItems(songs(4201, 130));
             catalogue().lists["/v1/playlists/u-2/tracks"] = catalogue().lists["/v1/playlists/u-3/tracks"] = {};
             p.open();
             toLibrary(p, LibrarySection::Playlists);
             for (const int row : {0, 1, 2, 3}) {
                 p.doubleClick(row);
                 p.answers();
                 p.back();
             }
         }},
        {"to the album of a track",
         [](Panel &p) {
             catalogue().lists["search TRACKS lamp"] = {
                 songJson({501, "Ember"}), songJson({502, "Dusk", "Bo", 2, 60, "", "{\"id\":71,\"artist\":{\"name\":\"Various\"}}"}), songJson({503, "Tide", "Cyr", 3, 60, "", ""})};
             usualAlbum(70, 5001, 3);
             usualAlbum(71, 5101, 1);
             p.open();
             p.search("lamp");
             p.select({0});
             p.menu(2);
             p.menu(1);
             p.choose(1, "Go to Album");
             p.answers();
             p.menu(0);
             p.back();
             p.choose(-1, "Go to Album");
             p.answers();
             p.back();
             catalogue().lists[kFavTracks] = asItems(songs(5201, 2));
             toLibrary(p, LibrarySection::FavTracks);
             p.choose(1, "Go to Album");
             p.answers();
         }},
        {"pasted links",
         [](Panel &p) {
             usualAlbum(70, 6001, 20);
             catalogue().objects["/v1/tracks/6015"] = songJson({6015, "Song 15"});
             catalogue().objects["/v1/tracks/6099"] = songJson({6099, "No album", "Ada", 1, 60, "", ""});
             p.open();
             p.type("https://tidal.com/browse/track/6015?u");
             p.pass(400);
             p.answers();
             line(p.rig().isTyping() ? "still typing" : "in the list");
             p.back();
             p.search("https://listen.tidal.com/album/70/track/6002");
             p.search("tidal://album/70");
             line(p.rig().isTyping() ? "still typing" : "in the list");
             p.back();
             p.search("https://listen.tidal.com/album/70/track/1");
             for (const char *link : {"tidal://track/6099", "tidal://track/6098", "tidal://album/79", "https://tidal.com/browse/playlist/abc-1", "https://tidal.com/browse/mix/1"}) p.search(link);
             line(p.rig().saved());
         }},
        {"a pasted link of the last time",
         [](Panel &p) {
             usualAlbum(70, 6001, 3);
             p.rig().setSaved(1, "tidal://album/70");
             p.open();
             p.type("tidal://album/70");
             p.endTyping(false);
             p.answers();
             p.back();
         }},
        {"tracks to a playlist",
         [](Panel &p) {
             usualTracks(p, "lamp", 701);
             p.has("Mine", {"/music/a.flac"});
             p.open();
             p.search("lamp");
             p.doubleClick(1);
             p.imported();
             p.select({0, 2});
             p.menu(0);
             p.choose(0, "Add to Playlist");
             p.choose(1, "Add to Playlist");
             p.choose(-1, "Play");
             while (!local().imports.empty()) p.imported();
             for (const char *quality : {"Hi-Res Lossless", "Lossless", "High (AAC 320)", "Low (AAC 96)"}) p.choose(2, quality);
             local().imports.clear();
             p.choose(0, "Queue");
             p.imported();
             p.choose(1, "Queue");
             p.imported();
         }},
        {"copies and favorites",
         [](Panel &p) {
             usualTracks(p, "lamp", 711);
             p.open();
             p.search("lamp");
             p.select({0, 2});
             p.choose(0, "Copy URL");
             p.choose(1, "Copy URL");
             p.choose(2, "Copy Share Link");
             p.choose(1, "Copy Share Link");
             p.choose(0, "Add to Favorites");
             catalogue().instead["/v1/users/1/favorites/tracks"] = {{.status = 404}};
             p.answers();
             catalogue().instead["/v1/users/1/favorites/tracks/712"] = {{.status = 404}};
             p.choose(1, "Remove from Favorites");
             p.answers();
             p.pass(1000);
             catalogue().lists[kFavTracks] = asItems(songs(714, 3));
             toLibrary(p, LibrarySection::FavTracks);
             p.choose(1, "Remove from Favorites");
             p.answers();
             p.pass(400);
             p.pass(200);
             p.answers();
         }},
        {"albums to a playlist",
         [](Panel &p) {
             catalogue().lists["search ALBUMS lamp"] = {albumJson(80, "Lamps"), albumJson(81, "Harbour", ""), albumJson(82, "Gone"), albumJson(83, "Empty")};
             usualAlbum(80, 8001, 2);
             usualAlbum(81, 8101, 1, "Harbour");
             usualAlbum(83, 8301, 0, "Empty");
             p.has("Mine", {});
             p.rig().setSaved(1, "lamp");
             p.open();
             p.answers();
             p.menu(0);
             for (const char *what : {"Play", "Add to Playlist", "Lossless", "Queue", "Import as New Playlist"}) {
                 for (const int row : {0, 1}) {
                     p.choose(row, what);
                     p.answers();
                     p.imported();
                 }
             }
             for (const char *what : {"Play", "Queue", "Import as New Playlist"}) {
                 for (const int row : {2, 3}) {
                     p.choose(row, what);
                     p.answers();
                 }
             }
             // Without a click it is the one selected last.
             p.select({0, 1});
             p.answers();
             p.choose(-1, "Add to Playlist");
             p.answers();
         }},
        {"playlists to a playlist",
         [](Panel &p) {
             catalogue().lists[kFavTracks] = {};
             catalogue().lists[kPlaylists] = {playlistJson("v-1", "Morning", 2), playlistJson("v-2", "Evening", 0), playlistJson("v-3", "Night", 7), playlistJson("v-4", "Gone", 1)};
             catalogue().lists["/v1/playlists/v-1/tracks"] = asItems(songs(9001, 2));
             catalogue().lists["/v1/playlists/v-2/tracks"] = catalogue().lists["/v1/playlists/v-3/tracks"] = {};
             p.has("Mine", {});
             p.open();
             toLibrary(p, LibrarySection::Playlists);
             for (const char *what : {"Play", "Add to Playlist", "High (AAC 320)", "Queue", "Import as New Playlist"}) {
                 p.choose(0, what);
                 p.answers();
                 p.imported();
             }
             for (const char *what : {"Add to Playlist", "Import as New Playlist"}) {
                 for (const int row : {1, 2, 3}) {
                     p.choose(row, what);
                     p.answers();
                 }
             }
         }},
        {"which playlist",
         [](Panel &p) {
             usualTracks(p, "lamp", 721);
             p.open();
             p.search("lamp");
             p.doubleClick(0);
             p.imported();
             p.has("Auto", {"/a.flac"}, true, playlist_lock::filter_add);
             p.doubleClick(0);
             p.imported();
             local().lists.clear();
             p.has("tidal", {"/b.flac"}, false, playlist_lock::filter_add);
             p.has("Auto", {}, true, playlist_lock::filter_add);
             p.doubleClick(0);
             p.imported();
             // One that only refuses removals is as good as any.
             p.has("Kept", {"/c.flac"}, true, playlist_lock::filter_remove);
             p.doubleClick(0);
             p.imported();
         }},
        {"imports that end otherwise",
         [](Panel &p) {
             usualTracks(p, "lamp", 731);
             p.has("Other", {"/a.flac"}, false);
             p.has("Mine", {"/b.flac"});
             p.open();
             p.search("lamp");
             const auto add = [&p] { p.choose(0, "Add to Playlist"); };
             add();
             p.imported(syncing::ImportEnd::Nothing);
             add();
             p.imported(syncing::ImportEnd::Aborted);
             add();
             p.loses(0);  // the index of the other one changes
             p.imported();
             add();
             local().lists[0].rows.clear();
             p.imported();
             add();
             p.has("New", {});
             p.loses(0);
             p.imported();
             add();
             const service_ptr_t<service_impl_t<syncing::ForeignLock>> lock = new service_impl_t<syncing::ForeignLock>();
             lock->mask = playlist_lock::filter_add;
             local().lists[0].lock = lock;
             p.imported();
             // Before 2.0 a playlist was known by its place.
             local().hasGuids = false;
             local().lists.clear();
             p.has("Old", {});
             add();
             p.has("Older", {});
             p.imported();
             add();
             local().lists.clear();
             p.imported();
         }},
        {"the panel closed meanwhile",
         [](Panel &p) {
             catalogue().lists["search ALBUMS lamp"] = {albumJson(84, "Lamps"), albumJson(85, "Harbour")};
             usualAlbum(84, 8401, 2);
             usualAlbum(85, 8501, 1, "Harbour");
             p.has("Mine", {});
             p.rig().setSaved(1, "lamp");
             p.open();
             p.answers();
             p.choose(0, "Play");
             p.choose(1, "Import as New Playlist");
             p.choose(1, "Queue");
             p.close();
             while (!catalogue().waiting.empty()) {
                 syncing::line("> answer");
                 BrowserServer::answerOne();
                 p.rig().run();
             }
             while (!local().imports.empty()) {
                 const syncing::Import import = std::move(local().imports.front());
                 local().imports.pop_front();
                 metadb_handle_list items;
                 for (const std::string &path : import.paths) items.add_item(player::handleOf(path));
                 import.notify->on_completion(items);
             }
         }},
        {"closed while it loads",
         [](Panel &p) {
             usualTracks(p, "lamp", 741);
             p.open();
             p.type("lamp");
             p.endTyping(true);
             p.close();
             for (; !catalogue().waiting.empty(); p.rig().run()) BrowserServer::answerOne();
             p.rig().setSaved(std::nullopt, std::nullopt);
             p.open();
             p.type("lamp");
             p.close();
             p.rig().pass(Millis(1000));
         }},
        {"dragged tracks",
         [](Panel &p) {
             usualTracks(p, "lamp", 751);
             p.open();
             p.search("lamp");
             p.drag({1});
             p.select({0, 2});
             p.drag({0, 2});
             p.drag({1});
         }},
        {"dragged albums",
         [](Panel &p) {
             catalogue().lists["search ALBUMS lamp"] = albums(860, 30);
             usualAlbum(860, 86001, 2);
             usualAlbum(861, 86101, 1);
             p.rig().setSaved(1, "lamp");
             p.open();
             p.answers();
             p.select({0, 1});
             p.answers();
             p.drag({0, 1});
             p.drag({1});
             // No more than so many at once.
             std::vector<int> all;
             for (int i = 0; i < 30; ++i) all.push_back(i);
             p.select(all);
             p.answers();
         }},
        {"nothing else is dragged",
         [](Panel &p) {
             catalogue().lists["search ARTISTS ada"] = {artistJson(9, "Ada")};
             p.rig().setSaved(2, "ada");
             p.open();
             p.answers();
             p.drag({0});
         }},
        {"sync",
         [](Panel &p) {
             catalogue().lists[kFavTracks] = catalogue().lists[kFavAlbums] = catalogue().lists[kPlaylists] = {};
             catalogue().objects["/v2/my-collection/playlists/folders"] = "{\"items\":[],\"cursor\":null}";
             p.open();
             toLibrary(p, LibrarySection::FavTracks);
             p.sync(false);
             p.sync(true);
             p.answers();
             p.sync(true);
             p.answers();
             // One that is opened meanwhile.
             p.sync(true);
             p.rig().open();
             p.show();
             p.answers();
         }},
        {"cleared without editing",
         [](Panel &p) {
             usualTracks(p);
             usualAlbum(70, 6001, 3);
             catalogue().objects["/v1/tracks/6002"] = songJson({6002, "Song 2"});
             p.open();
             p.search("lamp");
             p.endTyping(false);
             p.clearField();
             p.endTyping(true);
             p.answers();
             // The field is left for the link's track while more is typed.
             p.type("tidal://track/6002");
             p.endTyping(true);
             p.type("lamp");
             p.answers();
             line(p.rig().isTyping() ? "still typing" : "in the list");
             p.clearField();
             p.pass(1000);
             p.answers();
         }},
    };
}

}
JL_COMPONENT_END
