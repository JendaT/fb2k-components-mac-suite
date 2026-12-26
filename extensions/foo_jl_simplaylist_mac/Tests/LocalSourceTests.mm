//
//  LocalSourceTests.mm
//  foo_simplaylist_mac
//
//  The Local search source (Integration/LocalSearch.h and its jl_source_provider) with real queues over a made-up host: what
//  it reads and when it reads it again, each engine's search, the album and artist rows, the scopes, what it resolves, a
//  tag edit, cancelling, its states and the quit. Each case runs in a process of its own.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkHost
// TEST_DEPS: src/Integration/HostServices.mm src/Integration/LocalSourceProvider.mm
// TEST_DEPS: ../../core/simplaylist/fb2k/ConfigStore.cpp ../../core/simplaylist/fb2k/SDKGuard.cpp ../../core/simplaylist/fb2k/TagRead.cpp ../../core/simplaylist/fb2k/TitleFormatHelper.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/LocalCorpus.cpp ../../core/simplaylist/fb2k/LocalJobs.cpp ../../core/simplaylist/fb2k/LocalSource.cpp ../../core/simplaylist/fb2k/SearchTracksSdk.cpp
// TEST_FRAMEWORKS: AppKit

#include "../src/Integration/LocalSearch.h"
#include "../src/Integration/PlayRouterService.h"
#include "../src/Core/ShutdownGate.h"
#include "simplaylist/ConfigKeys.h"
#include "simplaylist/LocalGroups.h"
#include "simplaylist/LocalQuery.h"
#include "HostFakes.h"

#include <condition_variable>
#include <set>

using namespace simplaylist;
using namespace simplaylist::search;
using namespace host_fakes;

namespace {

std::vector<std::string> g_log;  // what the host was told, main's
void note(const std::string &line) {
    CHECK([NSThread isMainThread], "an answer comes on main");
    g_log.push_back(line);
}
void expect(const std::vector<std::string> &want, const char *what) {
    CHECK(g_log == want, what);
    if (g_log != want) for (const std::string &line : g_log) printf("  \"%s\",\n", line.c_str());
    g_log.clear();
}

std::map<std::string, std::atomic<int>> g_calls;   // of the calls a case counts; its keys are made before any worker is out
void count(const std::vector<std::string> &calls) {
    for (const std::string &call : calls) g_calls[call] = 0;
    g_onCall = [](const std::string &call) {
        const auto found = g_calls.find(call);
        if (found != g_calls.end()) found->second++;
    };
}

// Holds the first worker that makes this call until let go.
struct Stop {
    std::mutex mutex;
    std::condition_variable changed;
    bool there = false, open = false;
    explicit Stop(const std::string &call) {
        g_onCall = [this, call](const std::string &made) {
            if (made != call || pthread_main_np()) return;
            std::unique_lock<std::mutex> lock(mutex);
            if (there) return;
            there = true;
            changed.notify_all();
            changed.wait(lock, [this] { return open; });
        };
    }
    void wait() {
        CHECK(waitFor([this] {
            std::lock_guard<std::mutex> lock(mutex);
            return there;
        }), "a worker gets there");
    }
    void letGo() {
        std::lock_guard<std::mutex> lock(mutex);
        open = true;
        changed.notify_all();
    }
};

// --- The tracks ---

struct Song {
    const char *title, *artist, *album;
    const char *date = "1999";
    const char *genre = "Jazz";
    const char *bpm = "";
    const char *albumArtist = nullptr;   // the artist's
};
void setTags(const std::string &path, const Song &song) {
    fake_host::Tags &tags = fake_host::tags[path];
    tags.clear();
    const auto put = [&](const char *field, const char *value) {
        if (value && *value) tags[field] = {value};
    };
    put("title", song.title), put("artist", song.artist), put("album", song.album), put("date", song.date), put("genre", song.genre), put("bpm", song.bpm);
}
metadb_handle_ptr track(const std::string &path, const Song &song, uint32_t subsong = 0) {
    setTags(path, song);
    const std::string who = song.albumArtist ? song.albumArtist : song.artist;
    fake_host::Track made{path, subsong, 60, {}};
    made.texts = {{"%title%", song.title}, {"%artist%", song.artist}, {"%album%", song.album},
                  {LocalGroups::kScript, who + "\x1f" + song.album + "\x1f" + song.artist + "\x1f" + song.date},
                  {"%sort%", song.title}};
    return std::make_shared<metadb_handle>(made);
}
void addPlaylist(const std::vector<metadb_handle_ptr> &items) {
    fake_host::Playlist playlist;
    playlist.items = items;
    playlist.selected.resize(items.size());
    fake_host::state().playlists.push_back(playlist);
}
void setEngine(int engine) {
    fake_host::state().numbers[std::string(simplaylist_config::kPrefix) + simplaylist_config::kSearchEngine] = engine;
}
void setSort(const std::string &pattern) {
    fake_host::state().config[std::string(simplaylist_config::kPrefix) + simplaylist_config::kLibrarySelectionSortPattern] = pattern;
}

// Three in the library, one of them in a playlist too, and one in a playlist alone.
void demoLibrary() {
    setSort("%sort%");
    const auto a = track("/a", {"Blue Train", "Coltrane", "Blue Train", "1957", "Jazz", "120"});
    const auto b = track("/b", {"Locomotion", "Coltrane", "Blue Train", "1957", "Jazz", "140"});
    const auto c = track("/c", {"Blue Monday", "New Order", "Single", "1983", "Electronic", "130"});
    const auto d = track("/d", {"A Blue Guitar", "Someone", "", "1983-04-01", "Pop"});
    fake_host::library.items = {b, a, c};
    addPlaylist({a, d});
}

// --- The host's side ---

std::set<size_t> g_roles;
bool g_browsing = true;
jl_source_provider &local() { return *fake_host::services<jl_source_provider>.at(0); }

struct Sink : jl_search_sink {
    std::string name;
    bool throws = false;
    int dones = 0;
    explicit Sink(std::string n) : name(std::move(n)) {}
    void on_page(jl_entity_kind kind, const jl_entity_view *items, size_t count, uint32_t total) override {
        std::string line = name + " " + jl_kind_name(kind) + "s " + (total == jl_total_unknown ? "?" : std::to_string(total));
        for (size_t i = 0; i < count; i++) {
            const jl_entity_view &view = items[i];
            CHECK(view.kind == kind && (view.handle != nullptr) == (kind == jl_kind_track) && view.flags == 0 && !*view.badge && !*view.badge_note &&
                      !*view.isrc && !*view.artwork, "a row's other fields");
            line += std::string(" ") + view.id + "|" + view.title + "|" + view.subtitle + "|" + view.detail;
            if (kind == jl_kind_track) CHECK(view.duration == 60 && std::string(view.location) == view.handle->get_path(), "a track's place");
        }
        note(line);
        if (throws) throw std::runtime_error("a sink that throws");
    }
    void on_done(jl_source_status status, const char *message) override {
        dones++;
        note(name + " done " + std::to_string(status) + (*message ? std::string(" ") + message : ""));
    }
};
struct Notify : jl_resolve_notify {
    std::string name;
    int answers = 0;
    uint64_t corpus = 0;
    std::optional<TrackSet> set;
    metadb_handle_list tracks;
    explicit Notify(std::string n) : name(std::move(n)) {}
    void on_resolved(jl_source_status status, metadb_handle_list_cref found, const char *message) override {
        answers++;
        std::string line = name + " " + std::to_string(status);
        for (size_t i = 0; i < found.get_count(); i++) line += std::string(" ") + found[i]->get_path();
        note(line + (*message ? std::string(" '") + message + "'" : ""));
        corpus = localResolvedCorpus();
        if (const TrackSet *resolved = localResolvedSet()) set = *resolved;
        tracks = found;
    }
};
struct Search {
    std::shared_ptr<Sink> sink;
    jl_source_task::ptr task;
    bool done() const { return sink->dones > 0; }
};
constexpr uint32_t kAll = (1u << jl_kind_track) | (1u << jl_kind_album) | (1u << jl_kind_artist);
Search start(const std::string &typed, uint32_t kinds = 1u << jl_kind_track, LocalScope scope = LocalScope::All, uint32_t limit = 10) {
    Search out;
    out.sink = std::make_shared<Sink>(typed);
    const jl_search_query query{typed.c_str(), kinds, limit, 0};
    const jl_search_sink::ptr sink{std::shared_ptr<jl_search_sink>(out.sink)};
    out.task = scope == LocalScope::All ? local().search(query, sink) : localSearch(query, sink, scope);
    CHECK(out.sink->dones == 0, "no answer inside the call");
    return out;
}
void search(const std::string &typed, uint32_t kinds = 1u << jl_kind_track, LocalScope scope = LocalScope::All, uint32_t limit = 10) {
    const Search run = start(typed, kinds, scope, limit);
    CHECK(waitFor([&] { return run.done(); }), "a search ends");
}
struct Resolve {
    std::shared_ptr<Notify> notify;
    jl_source_task::ptr task;
    bool done() const { return notify->answers > 0; }
};
jl_entity_ref ref(jl_entity_kind kind, const char *id) { return {kind, id, "", 0}; }
Resolve startResolve(const std::string &name, const std::vector<jl_entity_ref> &refs, LocalScope scope = LocalScope::All, bool rebuilt = false) {
    Resolve out;
    out.notify = std::make_shared<Notify>(name);
    const jl_resolve_notify::ptr notify{std::shared_ptr<jl_resolve_notify>(out.notify)};
    out.task = rebuilt ? localResolveRebuilt(refs.data(), refs.size(), notify, scope)
               : scope == LocalScope::All ? local().resolve(refs.data(), refs.size(), notify)
                                          : localResolve(refs.data(), refs.size(), notify, scope);
    CHECK(out.notify->answers == 0, "no answer inside the call");
    return out;
}
std::shared_ptr<Notify> resolve(const std::string &name, const std::vector<jl_entity_ref> &refs, LocalScope scope = LocalScope::All,
                                bool rebuilt = false) {
    const Resolve run = startResolve(name, refs, scope, rebuilt);
    CHECK(waitFor([&] { return run.done(); }), "a resolve ends");
    return run.notify;
}
std::shared_ptr<Notify> resolveTag(TagValues::Kind kind, const std::string &key, LocalScope scope = LocalScope::All, bool rebuilt = false) {
    const auto notify = std::make_shared<Notify>(key);
    localResolveTag({kind, key}, std::shared_ptr<jl_resolve_notify>(notify), scope, rebuilt);
    CHECK(waitFor([&] { return notify->answers > 0; }), "a tag's resolve ends");
    return notify;
}
void hop() {
    static bool done;
    done = false;
    dispatch_async(dispatch_get_main_queue(), ^{ done = true; });
    CHECK(waitFor([] { return done; }), "main turns");
}
// What the host tells its callbacks.
void itemsAdded(size_t playlist) {
    fake_host::tell<playlist_callback>(playlist_callback::flag_on_items_added,
                                       [&](playlist_callback &callback) { callback.on_items_added(playlist, 0, metadb_handle_list(), pfc::bit_array_true()); });
}
void libraryAdded() {
    fake_host::tell<library_callback_v2_dynamic>(~0u, [](library_callback_v2_dynamic &callback) { callback.on_items_added(metadb_handle_list()); });
}
void tagsChanged(const metadb_handle_ptr &track, bool fromHook = false) {
    metadb_handle_list list;
    list.add_item(track);
    fake_host::tell<metadb_io_callback_dynamic>(~0u, [&](metadb_io_callback_dynamic &callback) { callback.on_changed_sorted(list, fromHook); });
}
std::string stateText() {
    pfc::string8 reason;
    const jl_source_state state = local().get_state(reason);
    return std::to_string(state) + " " + reason.c_str();
}

}  // namespace

namespace simplaylist {
std::optional<size_t> findRole(PanelRole role) {
    const size_t at = role == PanelRole::Browser ? 0 : 1;
    if (g_roles.size() <= at) return std::nullopt;
    return *std::next(g_roles.begin(), (ptrdiff_t)at);
}
bool browsingOn() { return g_browsing; }
PlaylistRole playlistRoleOfIndex(size_t playlist) { return g_roles.count(playlist) ? PlaylistRole::Browser : PlaylistRole::None; }
}  // namespace simplaylist

JL_COMPONENT_BEGIN(simplaylist)
TrackSet trackSetOf(metadb_handle_list_cref tracks) {
    TrackSet out;
    for (size_t i = 0; i < tracks.get_count(); i++) out.add(std::hash<std::string>()(tracks[i]->get_path()));
    return out;
}
JL_COMPONENT_END

namespace {

// The own engine: the corpus and its search.
void testOwn() {
    demoLibrary();
    count({"playlist_get_items", "get_all_items", "get_info_ref", "create_index"});
    CHECK(std::string(localSourceGuidText()) == "{0732080C-3AC9-4082-8CA7-0A7C7109481F}", "its GUID, forever");
    pfc::string8 name;
    local().get_name(name);
    CHECK(std::string(name.c_str()) == "Local" && local().get_capabilities() == (jl_cap_resolve | jl_cap_query_syntax | jl_cap_settings) &&
              local().get_kinds() == kAll && local().natural_context(jl_kind_track) == jl_context_list && local().debounce_ms() == 0 &&
              local().search_deadline_ms() == 0 && local().resolve_deadline_ms() == 0, "what it says it is");
    CHECK(fake_host::callbacks<playlist_callback>.empty() && localCorpusId() == 0, "nothing before a search");
    search("blue", kAll);
    expect({"blue tracks 4 /b|Locomotion|Coltrane|Blue Train /a|Blue Train|Coltrane|Blue Train /c|Blue Monday|New Order|Single /d|A Blue Guitar|Someone|",
            "blue albums 2 Coltrane|Blue Train|Blue Train|Coltrane|1957 New Order|Single|Single|New Order|1983",
            "blue artists 3 Coltrane|Coltrane|| New Order|New Order|| Someone|Someone||", "blue done 0"}, "the library first, then the playlists'");
    CHECK_EQ(g_calls["get_all_items"], 1, "the library is read once");
    CHECK_EQ(g_calls["get_info_ref"], 4, "a track in both once");
    CHECK_EQ(g_calls["create_index"], 0, "and the core's index isn't made");
    CHECK(fake_host::callbacks<playlist_callback>.size() == 1 && fake_host::callbacks<library_callback_v2_dynamic>.size() == 1 &&
              fake_host::callbacks<metadb_io_callback_dynamic>.size() == 1, "it listens from now on");
    CHECK(localCorpusId() != 0 && !localCorpusStale(), "there is a corpus");
    search("BLUE m");
    search("blue tr", 1u << jl_kind_album);
    search("nothing", kAll);
    search("blue", kAll, LocalScope::All, 1);
    expect({"BLUE m tracks 3 /b|Locomotion|Coltrane|Blue Train /c|Blue Monday|New Order|Single /d|A Blue Guitar|Someone|", "BLUE m done 0",
            "blue tr albums 2 Coltrane|Blue Train|Blue Train|Coltrane|1957 New Order|Single|Single|New Order|1983", "blue tr done 0", "nothing tracks 0", "nothing done 0",
            "blue tracks 4 /b|Locomotion|Coltrane|Blue Train", "blue albums 2 Coltrane|Blue Train|Blue Train|Coltrane|1957",
            "blue artists 3 Coltrane|Coltrane||", "blue done 0"}, "narrowed, albums alone, none, one row");
    search("!!");
    search("", kAll);
    search("  ", 1u << jl_kind_playlist);
    search("blue", 1u << jl_kind_playlist);
    expect({"!! tracks 0", "!! done 0", " tracks 0", " done 0", "   done 0", "blue done 0"}, "nothing to search");
    CHECK_EQ(g_calls["get_info_ref"], 4, "no track is read again");
}

void testCore() {
    demoLibrary();
    setEngine(0);
    CHECK_EQ(local().debounce_ms(), 150, "it waits for the typing to stop");
    static std::mutex mutex;
    static std::vector<std::string> queries;
    fake_host::search.answer = [](const std::string &query, const std::vector<metadb_handle_ptr> &all, bool sorted) {
        std::lock_guard<std::mutex> lock(mutex);
        queries.push_back(query + (sorted ? " sorted" : "") + " " + std::to_string(all.size()));
        return std::vector<metadb_handle_ptr>{all.at(2), all.at(0)};
    };
    const auto asked = [] {
        std::lock_guard<std::mutex> lock(mutex);
        std::string out;
        for (const std::string &query : std::exchange(queries, {})) out += query + ";";
        return out;
    };
    search("blue m");
    expect({"blue m tracks 2 /c|Blue Monday|New Order|Single /b|Locomotion|Coltrane|Blue Train", "blue m done 0"}, "the index's own order");
    const std::string built = asked();
    CHECK(built == LocalQuery::build(LocalQuery::parse("blue m")) + " 4;", "asked by its query, over the four");
    if (built != LocalQuery::build(LocalQuery::parse("blue m")) + " 4;") printf("  %s\n", built.c_str());
    resolve("again", {ref(jl_kind_query, "blue m")});
    CHECK(asked().empty(), "the same text isn't asked again");
    expect({"again 0 /c /b"}, "sorted by the setting");
    search("artist HAS x SORT BY %date%");
    asked();
    resolve("sorted", {ref(jl_kind_query, "artist HAS x SORT BY %date%")});
    resolve("sorted", {ref(jl_kind_query, "artist HAS x SORT BY %date%")});
    CHECK(asked() == "artist HAS x SORT BY %date% sorted 4;", "a query's own order is asked for once more, then kept");
    g_log.clear();
    fake_host::search.filterThrows = "Bad query";
    search("title IS");
    fake_host::search.filterThrows.clear();
    fake_host::search.filters = false;
    search("title IS y");
    fake_host::search.answer = [](const std::string &, const std::vector<metadb_handle_ptr> &, bool) -> std::vector<metadb_handle_ptr> { throw std::runtime_error("The index broke"); };
    fake_host::search.filters = true;
    search("title IS z");
    fake_host::search.answer = [](const std::string &, const std::vector<metadb_handle_ptr> &, bool) -> std::vector<metadb_handle_ptr> { throw 7; };
    search("title IS w");
    expect({"title IS done 3 Bad query", "title IS y done 2 foobar2000's search isn't available", "title IS z done 2 The index broke",
            "title IS w done 2 Local search failed"}, "its failures");
}
void testCoreMissing() {
    demoLibrary();
    setEngine(0);
    fake_host::search.index = false;
    CHECK(stateText() == "3 foobar2000's search index isn't available", "its state says so");
    search("blue");
    expect({"blue done 2 foobar2000's search index isn't available"}, "and so does a search");
    setEngine(1);
    CHECK(stateText() == "0 ", "the own index needs none");
    search("blue");
    search("title IS x");
    expect({"blue tracks 4 /b|Locomotion|Coltrane|Blue Train /a|Blue Train|Coltrane|Blue Train /c|Blue Monday|New Order|Single /d|A Blue Guitar|Someone|",
            "blue done 0", "title IS x done 2 foobar2000's search index isn't available"}, "but syntax does");
    releaseLocalCorpus();
    fake_host::search.index = true;
    fake_host::search.indexThrows = "No room";
    search("title IS x");
    expect({"title IS x done 2 No room"}, "in its words");
}

void testResolve() {
    demoLibrary();
    CHECK(localSortPattern() == "%sort%", "the setting's order");
    auto all = resolve("blue", {ref(jl_kind_query, "blue")});
    CHECK(all->corpus != 0 && all->corpus == localCorpusId(), "the corpus it read");
    CHECK(all->set && all->set->count == 4 && *all->set == trackSetOf(all->tracks), "hashed");
    CHECK(!localResolvedSet() && localResolvedCorpus() == 0, "for the answer's time alone");
    const auto album = resolve("album", {ref(jl_kind_album, "Coltrane|Blue Train")});
    resolve("artist", {ref(jl_kind_artist, "Someone"), ref(jl_kind_album, "New Order|Single")});
    resolve("none", {ref(jl_kind_album, "Nobody|None")});
    resolve("both", {ref(jl_kind_album, "New Order|Single"), ref(jl_kind_query, "guitar")});
    CHECK(album->set && album->set->count == 2, "an album's too");
    const auto tracks = resolve("tracks", {{jl_kind_track, "x", "/z", 3}, {jl_kind_track, "x", "", 0}, {jl_kind_playlist, "x", "", 0}, {jl_kind_track, "x", "/y", 0}});
    CHECK(!tracks->set && tracks->corpus == 0 && tracks->tracks[0]->get_subsong_index() == 3, "track refs are taken as they are");
    resolve("one", {{jl_kind_track, "x", "", 0}});
    resolve("empty", {});
    expect({"blue 0 /d /c /a /b", "album 0 /a /b", "artist 0 /d", "none 0", "both 0 /d", "tracks 0 /z /y '2 tracks couldn't be found'",
            "one 0 '1 track couldn't be found'", "empty 0"}, "each");
}
void testTags() {
    demoLibrary();
    resolveTag(TagValues::Kind::Year, "1983");
    resolveTag(TagValues::Kind::Genre, "jazz");
    resolveTag(TagValues::Kind::Bpm, "130");
    resolveTag(TagValues::Kind::Year, "1983", LocalScope::Elsewhere);
    resolveTag(TagValues::Kind::Year, "2001");
    expect({"1983 0 /d /c", "jazz 0 /a /b", "130 0 /c", "1983 0 /d", "2001 0"}, "a year's, a genre's and a BPM's");
    search("bpm:120-130");
    search("blue bpm:125-150");
    expect({"bpm:120-130 tracks 2 /a|Blue Train|Coltrane|Blue Train /c|Blue Monday|New Order|Single", "bpm:120-130 done 0",
            "blue bpm:125-150 tracks 2 /b|Locomotion|Coltrane|Blue Train /c|Blue Monday|New Order|Single", "blue bpm:125-150 done 0"}, "typed");
    // Edited since.
    const auto a = fake_host::library.items[1];
    setTags("/a", {"Red Train", "Coltrane", "Red", "1983", "Pop", "90"});
    tagsChanged(a, true);
    search("red");
    expect({"red tracks 0", "red done 0"}, "a display hook's change isn't one");
    tagsChanged(a);
    search("red");
    resolveTag(TagValues::Kind::Year, "1983");
    resolveTag(TagValues::Kind::Genre, "jazz");
    expect({"red tracks 1 /a|Blue Train|Coltrane|Blue Train", "red done 0", "1983 0 /d /c /a", "jazz 0 /b"}, "an edit is read before the next use");
}
void testTagsOnCore() {
    demoLibrary();
    setEngine(0);
    fake_host::search.answer = [](const std::string &, const std::vector<metadb_handle_ptr> &all, bool) { return all; };
    search("blue bpm:125-150");
    search("bpm:120");
    expect({"blue bpm:125-150 tracks 2 /b|Locomotion|Coltrane|Blue Train /c|Blue Monday|New Order|Single", "blue bpm:125-150 done 0",
            "bpm:120 tracks 1 /a|Blue Train|Coltrane|Blue Train", "bpm:120 done 0"}, "typed");
    setTags("/a", {"x", "x", "x", "2001"});
    tagsChanged(fake_host::library.items[1]);
    resolveTag(TagValues::Kind::Year, "2001");
    expect({"2001 0 /a"}, "an edit");
}

void testScopes() {
    demoLibrary();
    search("blue", kAll, LocalScope::Library);
    search("blue", kAll, LocalScope::Elsewhere);
    resolve("query", {ref(jl_kind_query, "blue")}, LocalScope::Elsewhere);
    resolve("album", {ref(jl_kind_album, "Coltrane|Blue Train")}, LocalScope::Elsewhere);
    expect({"blue tracks 3 /b|Locomotion|Coltrane|Blue Train /a|Blue Train|Coltrane|Blue Train /c|Blue Monday|New Order|Single",
            "blue albums 2 Coltrane|Blue Train|Blue Train|Coltrane|1957 New Order|Single|Single|New Order|1983",
            "blue artists 2 Coltrane|Coltrane|| New Order|New Order||", "blue done 0", "blue tracks 1 /d|A Blue Guitar|Someone|", "blue albums 0",
            "blue artists 1 Someone|Someone||", "blue done 0", "query 0 /d", "album 0"}, "the library's, and the playlists' alone");
    setEngine(0);
    fake_host::search.answer = [](const std::string &, const std::vector<metadb_handle_ptr> &all, bool) {
        return std::vector<metadb_handle_ptr>{all[3], all[1], track("/stranger", {"x", "x", "x"})};
    };
    search("blue", 1, LocalScope::Library);
    search("blue", 1, LocalScope::Elsewhere);
    expect({"blue tracks 1 /a|Blue Train|Coltrane|Blue Train", "blue done 0", "blue tracks 1 /d|A Blue Guitar|Someone|", "blue done 0"}, "on the core");
}

// Which tracks the corpus has: a second form of a path, the role playlists', long playlists.
void testCorpus() {
    fake_host::library.items = {track("/Bjo\u0308rk", {"Blue", "x", "x"})};
    addPlaylist({track("/Bj\u00f6rk", {"Blue", "x", "x"}), metadb_handle_ptr(), track("/sub", {"Blue", "x", "x"}, 2)});
    addPlaylist({track("/role", {"Blue", "x", "x"})});
    std::vector<metadb_handle_ptr> many;
    for (int i = 0; i < 9000; i++) many.push_back(track("/many" + std::to_string(i), {"More", "x", "x"}));
    addPlaylist(many);
    g_roles = {1};
    count({"playlist_get_items"});
    search("blue");
    search("more", 1, LocalScope::All, 0);
    expect({"blue tracks 2 /Bjo\u0308rk|Blue|x|x /sub#2|Blue|x|x", "blue done 0", "more tracks 9000", "more done 0"}, "each file once, and no role playlist's");
    CHECK_EQ(g_calls["playlist_get_items"], 3, "at most 8,192 a turn");
    fake_host::library.initialized = false;
    CHECK(stateText() == "4 Library is loading\u2026", "a library that loads");
}

void testRebuild() {
    demoLibrary();
    count({"get_all_items"});
    search("blue");
    const uint64_t first = localCorpusId();
    g_log.clear();
    fake_host::library.items.push_back(track("/e", {"Deep Blue", "Else", "Else"}));
    g_roles = {0};
    itemsAdded(0);
    hop();
    hop();
    CHECK(!localCorpusStale(), "a role playlist's tracks change nothing");
    libraryAdded();
    CHECK(localCorpusStale(), "the library's do");
    search("deep");
    expect({"deep tracks 0", "deep done 0"}, "the old one serves");
    CHECK(localCorpusId() == first && g_calls["get_all_items"] == 1, "within two seconds of the last");
    // A resolve that needs the changes doesn't wait for that.
    resolve("now", {ref(jl_kind_query, "deep")}, LocalScope::All, true);
    expect({"now 0 /e"}, "read again at once");
    CHECK(localCorpusId() != first && !localCorpusStale() && g_calls["get_all_items"] == 2, "a new corpus");
    resolve("again", {ref(jl_kind_query, "deep")}, LocalScope::All, true);
    CHECK_EQ(g_calls["get_all_items"], 2, "nothing changed since");
    resolveTag(TagValues::Kind::Year, "1957");
    libraryAdded();
    resolveTag(TagValues::Kind::Year, "1957", LocalScope::All, true);
    CHECK_EQ(g_calls["get_all_items"], 3, "a tag's too");
    g_log.clear();
    settle(2.1);
    g_roles.clear();
    itemsAdded(0);
    hop();
    hop();
    CHECK(localCorpusStale(), "a playlist's change");
    const uint64_t before = localCorpusId();
    search("deep");
    CHECK(waitFor([&] { return localCorpusId() != before; }), "two seconds later a search reads it again, for the next");
    expect({"deep tracks 1 /e|Deep Blue|Else|Else", "deep done 0"}, "and is served by the old one");
}

// Browsing turned off: the role playlists are ordinary ones, with no playlist event to say so.
void testBrowsingOff() {
    addPlaylist({track("/role", {"Blue", "x", "x"})});
    g_roles = {0};
    search("blue");
    expect({"blue tracks 0", "blue done 0"}, "left out");
    CHECK(stateText() == "3 No Media Library folders", "so there is nothing");
    g_browsing = false;
    g_roles.clear();
    CHECK(stateText() == "0 " && localCorpusStale(), "that may have changed");
    resolve("now", {ref(jl_kind_query, "blue")}, LocalScope::All, true);
    expect({"now 0 /role"}, "it is read again");
    CHECK(!localCorpusStale(), "once");
}

// Edits that go on with no search between keep each track once.
void testManyEdits() {
    std::vector<metadb_handle_ptr> many;
    for (int i = 0; i < 3000; i++) many.push_back(track("/many" + std::to_string(i), {"More", "x", "x"}));
    fake_host::library.items = many;
    search("more", 1, LocalScope::All, 0);
    metadb_handle_list all;
    for (const metadb_handle_ptr &one : many) all.add_item(one);
    for (int pass = 0; pass < 4; pass++) {
        fake_host::tell<metadb_io_callback_dynamic>(~0u, [&](metadb_io_callback_dynamic &callback) { callback.on_changed_sorted(all, false); });
    }
    count({"get_info_ref"});
    search("more", 1, LocalScope::All, 0);
    CHECK_EQ(g_calls["get_info_ref"], 3000, "each is read again once");
    expect({"more tracks 3000", "more done 0", "more tracks 3000", "more done 0"}, "and the search is the same");
}

void testEngineChange() {
    demoLibrary();
    fake_host::search.answer = [](const std::string &, const std::vector<metadb_handle_ptr> &all, bool) { return std::vector<metadb_handle_ptr>{all[0]}; };
    search("blue");
    const uint64_t first = localCorpusId();
    g_log.clear();
    search("title IS x");
    CHECK(localCorpusId() == first, "syntax runs on the core over the same corpus");
    Stop stop("get_info_ref");
    fake_host::library.items.clear();
    libraryAdded();
    const Resolve waiting = startResolve("waiting", {ref(jl_kind_query, "guitar")}, LocalScope::All, true);
    stop.wait();
    setEngine(0);
    const Search run = start("blue");
    stop.letGo();
    CHECK(waitFor([&] { return run.done() && waiting.done(); }), "both end");
    CHECK(localCorpusId() > first, "a changed setting starts a corpus afresh");
    std::sort(g_log.begin(), g_log.end());
    expect({"blue done 0", "blue tracks 1 /a|Blue Train|Coltrane|Blue Train", "title IS x done 0", "title IS x tracks 1 /b|Locomotion|Coltrane|Blue Train",
            "waiting 0 /d"}, "and what waited is served by it");
}

void testCancel() {
    demoLibrary();
    const Search early = start("blue");
    early.task->cancel();
    CHECK(waitFor([&] { return early.done(); }), "before there is a corpus");
    expect({"blue done 1"}, "it ends, cancelled");
    {
        Stop stop("format_title");
        const Search running = start("blue", kAll);
        stop.wait();
        running.task->cancel();
        stop.letGo();
        CHECK(waitFor([&] { return running.done(); }), "while it runs");
    }
    expect({"blue done 1"}, "with no page");
    {
        // In the grouping, after the track page.
        static std::atomic<int> formats;
        formats = 0;
        static std::atomic<bool> held;
        held = false;
        static std::atomic<bool> go;
        go = false;
        g_onCall = [](const std::string &call) {
            if (call != "format_title" || formats++ != 12) return;
            held = true;
            while (!go) usleep(1000);
        };
        const Search running = start("blue", kAll);
        CHECK(waitFor([&] { return held && !g_log.empty(); }), "the track page is there");
        running.task->cancel();
        go = true;
        CHECK(waitFor([&] { return running.done(); }), "it ends");
        g_onCall = nullptr;
        settle(0.05);
        CHECK_EQ(running.sink->dones, 1, "once");
        g_log.erase(g_log.begin());
    }
    expect({"blue done 1"}, "with no album");
    const Resolve resolved = startResolve("resolve", {ref(jl_kind_query, "blue")});
    resolved.task->cancel();
    CHECK(waitFor([&] { return resolved.done(); }), "a resolve");
    expect({"resolve 1"}, "with no track");
    Search throwing = start("train");
    throwing.sink->throws = true;
    CHECK(waitFor([] { return said("[SimPlaylist] Local search: a sink that throws") == 1; }), "a sink that throws is said");
}

void testStates() {
    CHECK(stateText() == "0 ", "ready before it knows");
    search("blue");
    expect({"blue tracks 0", "blue done 0"}, "nothing there");
    CHECK(stateText() == "3 No Media Library folders", "then it says so");
    libraryAdded();
    CHECK(stateText() == "0 ", "until something changes");
    local().open_settings();
    CHECK(fake_host::state().log.back() == "library preferences", "its settings");
}

void testRelease() {
    demoLibrary();
    search("blue");
    const size_t alive = (size_t)fake_host::tracksAlive;
    CHECK(alive == 4, "four tracks");
    g_log.clear();
    Stop stop("get_info_ref");
    libraryAdded();
    const Resolve waiting = startResolve("waiting", {ref(jl_kind_query, "blue")}, LocalScope::All, true);
    stop.wait();
    releaseLocalCorpus();
    CHECK(localCorpusId() == 0 && !localCorpusStale(), "nothing is left");
    CHECK(fake_host::callbacks<playlist_callback>.empty() && fake_host::callbacks<metadb_io_callback_dynamic>.empty(), "nor listens");
    stop.letGo();
    CHECK(waitFor([&] { return waiting.done(); }), "what waited ends");
    expect({"waiting 2 'Local search couldn't read the library and playlists'"}, "failed");
    g_onCall = nullptr;
    search("train", 1, LocalScope::All, 0);
    expect({"train tracks 2", "train done 0"}, "and the next search reads it all again");
}

void testQuit() {
    demoLibrary();
    search("blue");
    CHECK(titleformat_object::alive > 0, "compiled patterns are kept");
    g_log.clear();
    Stop stop("format_title");
    const Search running = start("train", kAll);
    stop.wait();
    const Search waiting = start("monday", kAll);
    hostShutdownGate().beginShutdown();
    stopLocalSearchForQuit();
    CHECK(localCorpusId() == 0 && fake_host::callbacks<library_callback_v2_dynamic>.empty(), "all let go of");
    stop.letGo();
    CHECK(hostShutdownGate().waitForDrain(jl::Millis(20000)) == 0, "the workers leave");
    start("after", kAll);
    startResolve("after", {ref(jl_kind_query, "blue")});
    settle(0.1);
    expect({}, "nothing is said after it");
    CHECK(titleformat_object::alive == 0, "no compiled pattern is kept");
}

const Cases kCases = {{"own", testOwn}, {"core", testCore}, {"core missing", testCoreMissing}, {"resolve", testResolve}, {"tags", testTags},
                      {"tags on core", testTagsOnCore}, {"scopes", testScopes}, {"corpus", testCorpus}, {"rebuild", testRebuild}, {"browsing off", testBrowsingOff}, {"many edits", testManyEdits},
                      {"engine change", testEngineChange}, {"cancel", testCancel}, {"states", testStates}, {"release", testRelease}, {"quit", testQuit}};

}  // namespace

int main(int argc, char **argv) { return runCases(argc, argv, kCases); }
