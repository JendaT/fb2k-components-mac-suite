//
//  SourceHostTests.mm
//  foo_simplaylist_mac
//
//  The host of the search sources (Integration/SourceHost.h) with real queues, against made-up sources, a made-up router
//  and made-up answers of Local's (LocalSearch.h): which sources there are, what typing asks of them and does with their
//  answers, Return, the settle, the verbs on a row, a drag, a navigation, and the quit. What the sources, the router and
//  the element were told is one log, in order. The host is one a process, so each case runs in a process of its own.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkHost
// TEST_DEPS: src/Integration/HostServices.mm src/Integration/SourceHost.mm
// TEST_DEPS: ../../core/simplaylist/fb2k/ConfigStore.cpp ../../core/simplaylist/fb2k/SearchTracksSdk.cpp
// TEST_FRAMEWORKS: AppKit

#include "../src/Integration/LocalSearch.h"
#include "../src/Integration/PlayRouterService.h"
#include "../src/Integration/SourceHost.h"
#include "../../../shared/jl_source_api_v2.h"
#include "simplaylist/ConfigKeys.h"
#include "HostFakes.h"

using namespace simplaylist;
using namespace simplaylist::search;
using namespace host_fakes;
using SearchRowVerbs::Verb;
using SearchSession::EntityKind;
using SourceRelations::Relation;

namespace {

std::vector<std::string> g_log;
void note(const std::string &line) { g_log.push_back(line); }
void expect(const std::vector<std::string> &want, const char *what) {
    CHECK(g_log == want, what);
    if (g_log != want) for (const std::string &line : g_log) printf("  \"%s\",\n", line.c_str());
    g_log.clear();
}
void expectText(const std::string &got, const std::string &want, const char *what) {
    CHECK(got == want, what);
    if (got != want) printf("  \"%s\"\n", got.c_str());
}

// What is on the main queue now has run.
void hop() {
    static bool done;
    done = false;
    dispatch_async(dispatch_get_main_queue(), ^{ done = true; });
    CHECK(waitFor([] { return done; }), "main turns");
}

using Track = metadb_handle_ptr;
Track track(const std::string &path, uint32_t subsong = 0) {
    return std::make_shared<metadb_handle>(fake_host::Track{path, subsong, 0, {}});
}
metadb_handle_list listOf(const std::vector<Track> &tracks) {
    metadb_handle_list out;
    for (const Track &t : tracks) out.add_item(t);
    return out;
}
std::string names(metadb_handle_list_cref tracks) {
    std::string out;
    for (size_t i = 0; i < tracks.get_count(); i++) {
        out += (i ? "," : "") + std::string(tracks[i]->get_path());
        if (tracks[i]->get_subsong_index()) out += "#" + std::to_string(tracks[i]->get_subsong_index());
    }
    return "[" + out + "]";
}

// Another kind of list than metadb_handle_list, as a source may give; it counts what is read of it.
struct CountedList : pfc::list_base_const_t<Track> {
    std::vector<Track> tracks;
    mutable size_t reads = 0;
    explicit CountedList(std::vector<Track> all) : tracks(std::move(all)) {}
    size_t get_count() const override { return tracks.size(); }
    const Track &operator[](size_t i) const override { return reads++, tracks[i]; }
};

// --- The sources ---

struct Task : jl_source_task {
    std::string name;
    bool throws = false;
    explicit Task(std::string n) : name(std::move(n)) {}
    void cancel() override {
        note(name + " cancelled");
        if (throws) throw std::runtime_error("no cancel");
    }
};

enum class Mood { Fine, Throws, ThrowsObjC };
void act(Mood mood) {
    if (mood == Mood::Throws) throw std::runtime_error("out of order");
    if (mood == Mood::ThrowsObjC) @throw [NSException exceptionWithName:@"X" reason:@"an Objective-C one" userInfo:nil];
}

std::string refsText(const jl_entity_ref *refs, size_t count) {
    std::string out;
    for (size_t i = 0; i < count; i++) {
        out += std::string(" ") + jl_kind_name(refs[i].kind) + ":" + refs[i].id + "@" + refs[i].location;
        if (refs[i].subsong) out += "#" + std::to_string(refs[i].subsong);
    }
    return out;
}

struct Source : jl_source_provider_v2 {
    GUID guid{};
    std::string name;
    uint32_t caps = jl_cap_resolve;
    uint32_t kinds = jl_kind_bit(jl_kind_track);
    uint32_t debounce = 0, searchDeadline = 0, resolveDeadline = 0;
    jl_source_state state = jl_state_ready;
    std::string reason;
    std::map<std::string, Mood> moods;  // by call
    std::map<jl_relation, std::pair<jl_entity_kind, std::string>> relations;  // of a location that begins with its name
    bool noTasks = false, cancelThrows = false;
    int listed = 0, states = 0;
    std::vector<jl_search_sink::ptr> sinks;
    std::vector<jl_resolve_notify::ptr> notifies;

    void enter(const char *what) {
        CHECK([NSThread isMainThread], "a source is asked on main");
        const auto found = moods.find(what);
        if (found != moods.end()) act(found->second);
    }
    GUID get_guid() override { return guid; }
    void get_name(pfc::string_base &out) override {
        listed++;
        enter("get_name");
        out.set_string(name);
    }
    uint32_t get_capabilities() override { return caps; }
    uint32_t get_kinds() override { return kinds; }
    jl_context natural_context(jl_entity_kind kind) override {
        enter("natural_context");
        return kind == jl_kind_mix ? jl_context_single : jl_context_list;
    }
    uint32_t debounce_ms() override { return debounce; }
    uint32_t search_deadline_ms() override { return searchDeadline; }
    uint32_t resolve_deadline_ms() override { return resolveDeadline; }
    jl_source_state get_state(pfc::string_base &out) override {
        states++;
        enter("get_state");
        out.set_string(reason);
        return state;
    }
    void open_settings() override {
        note(name + " settings");
        enter("open_settings");
    }
    jl_source_task::ptr task(const std::string &what) {
        if (noTasks) return {};
        auto made = std::make_shared<Task>(name + " " + what);
        made->throws = cancelThrows;
        return jl_source_task::ptr(std::shared_ptr<jl_source_task>(made));
    }
    jl_source_task::ptr search(const jl_search_query &query, jl_search_sink::ptr sink) override {
        note(name + " search '" + query.text + "' kinds " + std::to_string(query.kinds) + " limit " + std::to_string(query.limit) +
             (query.flags & jl_query_enter ? " Return" : ""));
        enter("search");
        sinks.push_back(sink);
        return task("search");
    }
    jl_source_task::ptr resolve(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify) override {
        note(name + " resolve" + refsText(refs, count));
        enter("resolve");
        notifies.push_back(notify);
        return task("resolve");
    }
    bool related(const char *location, uint32_t subsong, jl_relation relation, jl_entity_kind &kind, pfc::string_base &id) override {
        note(name + " related " + location + "#" + std::to_string(subsong) + " " + std::to_string((int)relation));
        enter("related");
        const auto found = relations.find(relation);
        if (std::string(location).compare(0, name.size(), name) != 0 || found == relations.end()) return false;
        kind = found->second.first;
        id.set_string(found->second.second);
        return true;
    }

    // Its answers to the last search and resolve.
    struct Row {
        std::string title, location;
        Track handle;
        uint32_t subsong = 0;
        std::string id;
    };
    void page(jl_entity_kind kind, const std::vector<Row> &rows, uint32_t total = jl_total_unknown, size_t of = SIZE_MAX) {
        std::vector<jl_entity_view> views;
        for (const Row &row : rows) {
            jl_entity_view view{};
            view.kind = kind;
            view.id = row.id.empty() ? row.title.c_str() : row.id.c_str();
            view.location = row.location.c_str();
            view.subsong = row.subsong;
            view.title = row.title.c_str();
            view.subtitle = "Demo Artist";
            view.duration = 61.5;
            view.badge = "MAX";
            view.handle = row.handle.get();
            views.push_back(view);
        }
        sinks.at(of == SIZE_MAX ? sinks.size() - 1 : of)->on_page(kind, views.data(), views.size(), total);
    }
    void done(jl_source_status status = jl_source_ok, const char *message = "", size_t of = SIZE_MAX) {
        sinks.at(of == SIZE_MAX ? sinks.size() - 1 : of)->on_done(status, message);
    }
    void resolved(const std::vector<Track> &tracks, jl_source_status status = jl_source_ok, const char *message = "",
                  size_t of = SIZE_MAX) {
        notifies.at(of == SIZE_MAX ? notifies.size() - 1 : of)->on_resolved(status, listOf(tracks), message);
    }
};

const GUID kLocal = {0x0732080c, 0x3ac9, 0x4082, {0x8c, 0xa7, 0x0a, 0x7c, 0x71, 0x09, 0x48, 0x1f}};
const GUID kTidal = {0x2c702f34, 0x34c1, 0x4e83, {0x83, 0x91, 0x43, 0x5b, 0xc7, 0xe8, 0xf8, 0x23}};
const GUID kOther = {0x11111111, 0x2222, 0x3333, {0x44, 0x44, 0x55, 0x55, 0x55, 0x55, 0x55, 0xab}};
constexpr const char *kLocalText = "{0732080C-3AC9-4082-8CA7-0A7C7109481F}";
constexpr const char *kTidalText = "{2C702F34-34C1-4E83-8391-435BC7E8F823}";

std::shared_ptr<Source> add(const std::string &name, const GUID &guid) {
    auto made = std::make_shared<Source>();
    made->name = name;
    made->guid = guid;
    fake_host::services<jl_source_provider>.push_back(std::shared_ptr<jl_source_provider>(made));
    return made;
}
std::shared_ptr<Source> addLocal() {
    auto local = add("Local", kLocal);
    local->caps = jl_cap_resolve | jl_cap_query_syntax;
    local->kinds = jl_kind_bit(jl_kind_track) | jl_kind_bit(jl_kind_album);
    return local;
}

// --- Local's hooks, the router and the element ---

std::shared_ptr<Source> g_local;
uint64_t g_corpus = 7;          // localCorpusId's
uint64_t g_resolvedCorpus = 0;  // localResolvedCorpus's
std::optional<TrackSet> g_resolvedSet;
bool g_stale = false;
bool g_browsing = true;
bool g_routerRefuses = false;
bool g_holds = true;            // browserHoldsShow's, for a hold there is
std::optional<size_t> g_browser;
const void *g_shownList = nullptr;  // showFound's

std::string scopeText(LocalScope scope) { return scope == LocalScope::All ? "all" : scope == LocalScope::Library ? "library" : "elsewhere"; }
std::string showText(const FoundShow &show) {
    std::string entity = show.entity == kLocalText ? "Local" : show.entity == kTidalText ? "TIDAL" : show.entity;
    if (!show.containerKind.empty()) entity += "/" + show.containerKind + "/" + show.containerId;
    return "'" + show.label + "' of '" + show.query + "' " + entity;
}

std::function<void(ShowOutcome, std::string)> outcome(const std::string &who) {
    return [who](ShowOutcome outcome, const std::string &said) {
        const char *const kNames[] = {"Shown", "Held", "NoMatches", "Failed", "Refused", "Nothing", "Played", "Queued", "NoPanel"};
        CHECK([NSThread isMainThread], "an outcome is said on main");
        note(who + ": " + kNames[(int)outcome] + (said.empty() ? "" : " '" + said + "'"));
    };
}
std::shared_ptr<HostSession> open() {
    return openSearchSession([] { note("changed"); });
}
std::string lineText(const HostSession &session, size_t source, bool toShow = false) {
    const HostLine line = session.line(source, toShow);
    return line.visible ? line.text + (line.action.empty() ? "" : " [" + line.action + "]") + (line.marked ? " *" : "") : "hidden";
}
std::string layoutText(const HostSession &session) {
    std::string out;
    for (const SearchSession::LayoutItem &item : session.layout()) {
        if (!out.empty()) out += " / ";
        const auto row = session.rowAt(item);
        if (item.type == SearchSession::ItemType::Row) {
            out += item.state == SearchSession::RowState::Placeholder ? "..." : item.state == SearchSession::RowState::Blank ? "_"
                   : (item.state == SearchSession::RowState::Stale ? "stale " : "") + (row ? row->title : std::string("?"));
        } else {
            out += item.text.empty() ? "Show all..." : item.text;
        }
    }
    return out;
}
SearchSession::LayoutItem rowItem(const HostSession &session, size_t source, SearchSession::Section section, uint32_t slot) {
    for (const auto &item : session.layout()) {
        if (item.type == SearchSession::ItemType::Row && item.source == source && item.section == section && item.slot == slot) return item;
    }
    CHECK(false, "a row there");
    return {};
}
SearchSession::LayoutItem showAllItem(const HostSession &session, size_t source) {
    for (const auto &item : session.layout()) {
        if (item.type == SearchSession::ItemType::ShowAll && item.source == source) return item;
    }
    CHECK(false, "a Show all there");
    return {};
}
constexpr auto kTracks = SearchSession::Section::Tracks;
constexpr auto kAlbums = SearchSession::Section::Albums;

}  // namespace

namespace simplaylist::search {
const char *localSourceGuidText() { return kLocalText; }
jl_source_task::ptr localSearch(const jl_search_query &query, jl_search_sink::ptr sink, LocalScope scope) {
    note("in " + scopeText(scope));
    return g_local->search(query, sink);
}
jl_source_task::ptr localResolve(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify, LocalScope scope) {
    note("in " + scopeText(scope));
    return g_local->resolve(refs, count, notify);
}
jl_source_task::ptr localResolveRebuilt(const jl_entity_ref *refs, size_t count, jl_resolve_notify::ptr notify, LocalScope scope) {
    note("rebuilt, in " + scopeText(scope));
    return g_local->resolve(refs, count, notify);
}
jl_source_task::ptr localResolveTag(const TagValues::Ref &tag, jl_resolve_notify::ptr notify, LocalScope scope, bool rebuilt) {
    note(std::string("tag ") + TagValues::kindName(tag.kind) + " " + tag.key + (rebuilt ? ", rebuilt" : "") + ", in " + scopeText(scope));
    return g_local->resolve(nullptr, 0, notify);
}
bool localCorpusStale() { return g_stale; }
const TrackSet *localResolvedSet() { return g_resolvedSet ? &*g_resolvedSet : nullptr; }
uint64_t localResolvedCorpus() { return g_resolvedCorpus; }
uint64_t localCorpusId() { return g_corpus; }
std::string localSortPattern() { return "%artist%"; }
void releaseLocalCorpus() { note("corpus let go of"); }
void stopLocalSearchForQuit() { note("Local stopped"); }
}  // namespace simplaylist::search

namespace simplaylist {
bool browsingOn() { return g_browsing; }
bool showFound(metadb_handle_list_cref tracks, const FoundShow &show, const TrackSet *set, ShowBy, std::optional<ShowHold> &hold) {
    g_shownList = &tracks;
    note("Browser gets " + names(tracks) + " " + showText(show) + (set ? " hashed" : ""));
    if (g_routerRefuses) return false;
    hold = ShowHold{};
    hold->generation = 1;
    hold->count = tracks.get_count();
    if (set) hold->setHash = set->hash;
    return true;
}
bool browserHoldsShow(ShowHold &) { return g_holds; }
std::optional<ShowHold> browserHold() { return std::nullopt; }
bool playFound(metadb_handle_list_cref tracks, size_t start, const FoundShow &show, bool single) {
    note("Now Playing gets " + names(tracks) + " from " + std::to_string(start) + (single ? " single " : " ") + showText(show));
    return !g_routerRefuses;
}
bool queueFound(metadb_handle_list_cref tracks) {
    note("queued " + names(tracks));
    return !g_routerRefuses;
}
std::optional<size_t> findRole(PanelRole role) {
    CHECK(role == PanelRole::Browser, "the Browser alone is asked for");
    return g_browser;
}
}  // namespace simplaylist

namespace {

// The sources, in order, and what a session takes from them.
void testSources() {
    const auto zeta = add("zeta", GUID{1, 0, 0, {}});
    const auto alpha = add("Alpha", GUID{2, 0, 0, {}});
    const auto tidal = add("TIDAL", kTidal);
    const auto local = addLocal();
    const auto nameless = add("", GUID{3, 0, 0, {}});
    const auto kindless = add("Nothing", GUID{4, 0, 0, {}});
    kindless->kinds = jl_kind_bit(jl_kind_query);
    const auto broken = add("Broken", GUID{5, 0, 0, {}});
    broken->moods["get_name"] = Mood::Throws;
    const auto objc = add("Broken too", GUID{6, 0, 0, {}});
    objc->moods["get_name"] = Mood::ThrowsObjC;
    tidal->caps |= jl_cap_settings;
    const auto session = open();
    CHECK_EQ(session->sourceCount(), 4, "nameless, kindless and broken ones left out");
    CHECK_EQ(said("[SimPlaylist] Search: ? get_name threw: out of order; hidden until foobar2000 restarts"), 1, "an exception said");
    CHECK_EQ(said("[SimPlaylist] Search: ? get_name threw; hidden until foobar2000 restarts"), 1, "an Objective-C one too");
    session->setText("abc");
    expect({"Local search 'abc' kinds 3 limit 10", "TIDAL search 'abc' kinds 1 limit 10", "Alpha search 'abc' kinds 1 limit 10",
            "zeta search 'abc' kinds 1 limit 10"}, "Local, the known ones, then by name");
    expectText(session->sourceNote(0), "Your Media Library and all your playlists.", "Local's note");
    expectText(session->sourceNote(1), "", "another has none");
    expectText(session->sourceNote(9), "", "nor has none");
    CHECK(!session->splitLocal(), "Local is one");
    session->openSettings(0);
    session->openSettings(1);
    session->openSettings(9);
    expect({"TIDAL settings"}, "settings, where the source has them");
    tidal->moods["open_settings"] = Mood::Throws;
    session->openSettings(1);
    expectText(lineText(*session, 1), "hidden", "one that threw is hidden");
    session->openSettings(1);
    expect({"TIDAL settings"}, "and not asked again");
    const auto second = open();
    CHECK_EQ(second->sourceCount(), 3, "nor in the next session");
    CHECK_EQ(local->listed, 1, "the sources are listed once");
}

void testSplit() {
    g_local = addLocal();
    fake_host::state().numbers[std::string(simplaylist_config::kPrefix) + simplaylist_config::kSearchSplitLocal] = 1;
    const auto session = open();
    CHECK_EQ(session->sourceCount(), 2, "Local as two");
    CHECK(session->splitLocal(), "split");
    session->setText("abc");
    expect({"in library", "Local search 'abc' kinds 3 limit 10", "in elsewhere", "Local search 'abc' kinds 3 limit 10"}, "each in its scope");
    expectText(lineText(*session, 0) + "|" + lineText(*session, 1), "Library \u2014 searching\u2026 \u21b5 *|Only in Playlists \u2014 searching\u2026", "their lines");
    expectText(session->sourceNote(0) + "|" + session->sourceNote(1),
               "Tracks in your Media Library.|Tracks your playlists hold that aren't in your Media Library.", "their notes");
    CHECK(session->localMarked(), "Library is Local's");
    session->markSource(1);
    session->returnPressed(outcome("Return"));
    g_local->resolved({track("/a")});
    expect({"in elsewhere", "Local resolve query:abc@", "Browser gets [/a] 'abc' of 'abc' Local", "Return: Shown"}, "Return in Elsewhere");
}

// Typing: the search, its pages and end, and the next text.
void testTyping() {
    const auto local = addLocal();
    const auto session = open();
    CHECK(!session->markedSource() && !session->localMarked() && !session->markedReady(), "nothing marked with no text");
    CHECK(session->markedHits() == InstantHits::Pending, "nor counted");
    session->setText("  Blue   Train ");
    expect({"Local search 'Blue Train' kinds 3 limit 10"}, "the text as the sources get it");
    expectText(lineText(*session, 0), "Local \u2014 searching\u2026 \u21b5 *", "searching");
    expectText(layoutText(*session), "Tracks / ... / ... / ... / ... / Albums / ... / ... / ... / Show all...", "placeholders");
    CHECK(session->localMarked() && session->markedReady(), "Local is marked");
    std::vector<Source::Row> twelve;
    for (int i = 0; i < 12; i++) twelve.push_back({"T" + std::to_string(i), "/t" + std::to_string(i), track("/t" + std::to_string(i))});
    local->page(jl_kind_track, twelve, 1204);
    expect({"changed"}, "a page says so");
    CHECK_EQ(session->heldRows(0, EntityKind::Track), 10, "ten rows of a kind");
    local->page(jl_kind_track, twelve, 1204);
    expect({}, "a page that adds nothing doesn't");
    CHECK(session->markedHits() == InstantHits::Under, "counted");
    expectText(layoutText(*session), "Tracks / T0 / T1 / T2 / T3 / Albums / ... / ... / ... / Show all (1,204)", "rows");
    local->page(jl_kind_album, {{"A0", "", {}}}, jl_total_unknown);
    local->done();
    expect({"changed", "changed"}, "the end says so");
    expectText(lineText(*session, 0) + "|" + lineText(*session, 0, true),
               "Local \u2014 1,204 tracks, 1+ albums \u21b5 *|Local \u2014 1,204 tracks, 1+ albums \u00b7 \u21b5 to show *", "counts");
    local->done();
    local->page(jl_kind_track, twelve, 5);
    expect({}, "nothing after the end");
    const auto row = session->rowAt(rowItem(*session, 0, kTracks, 1));
    CHECK(row && row->id == "T1" && row->location == "/t1" && row->subtitle == "Demo Artist" && row->badge == "MAX" && row->duration == 61.5 &&
              row->detail.empty(), "a row's fields");
    const auto item = rowItem(*session, 0, kTracks, 1);
    CHECK(session->stillUsable(item), "usable");

    session->setText("Blue");
    expect({"Local search 'Blue' kinds 3 limit 10"}, "the next text; the ended search isn't cancelled");
    expectText(layoutText(*session), "Tracks / stale T0 / stale T1 / stale T2 / stale T3 / Albums / stale A0 / ... / ... / Show all...", "the old rows wait");
    CHECK(!session->stillUsable(item) && !session->rowAt(item), "but aren't usable");
    session->setText("Blu");
    expect({"Local search cancelled", "Local search 'Blu' kinds 3 limit 10"}, "a running one is");
    local->page(jl_kind_track, {{"Old", "/old", {}}}, 1, 1);
    local->done(jl_source_ok, "", 1);
    expect({}, "and its answers don't count");
    session->setText("Blu ");
    expect({}, "the same text");
    local->done(jl_source_failed, "The index broke");
    expect({"changed"}, "a failure");
    expectText(lineText(*session, 0), "Local \u2014 The index broke \u21b5 *", "in its words");
    session->setText("x");
    local->done((jl_source_status)99, nullptr);
    expectText(lineText(*session, 0), "Local \u2014 couldn't search \u21b5 *", "a status from the future is a failure");
    session->setText("");
    expectText(lineText(*session, 0) + "|" + layoutText(*session), "hidden|", "nothing with no text");
    CHECK(!session->hasSomethingToShow(), "nothing to show");
    g_log.clear();
    session->setText("y");
    local->page((jl_entity_kind)40, {{"New", "", {}}}, 1);
    local->page(jl_kind_track, {}, 0);
    expect({"Local search 'y' kinds 3 limit 10"}, "a kind from the future isn't taken, and nothing is no change");
}

// When a source is asked: its debounce, syntax, Return, its state.
void testWhen() {
    const auto local = addLocal();
    const auto tidal = add("TIDAL", kTidal);
    tidal->debounce = 60;
    const auto cloud = add("Cloud", kOther);
    cloud->caps |= jl_cap_enter_only;
    const auto session = open();
    session->setText("a");
    session->setText("ab");
    expect({"Local search 'a' kinds 3 limit 10", "Local search cancelled", "Local search 'ab' kinds 3 limit 10"}, "at once with no debounce");
    CHECK(waitFor([] { return g_log.size() >= 2; }), "the debounce passes");
    expect({"TIDAL search 'ab' kinds 1 limit 10", "changed"}, "one search after it");
    expectText(lineText(*session, 2), "Press Return to search Cloud", "one asked on Return alone");
    local->done();
    tidal->done();
    g_log.clear();
    session->markSource(1);
    session->setText("abc");
    session->returnPressed(outcome("Return"));
    expect({"Local search 'abc' kinds 3 limit 10", "TIDAL search 'abc' kinds 1 limit 10 Return", "Cloud search 'abc' kinds 1 limit 10 Return",
            "TIDAL resolve query:abc@"}, "Return ends the wait and asks the rest");
    settle(0.15);  // the wait's timer has nothing left to start
    g_log.clear();
    session->setText("artist HAS blue");
    CHECK(waitFor([&] { return local->sinks.size() == 4; }), "Local's syntax waits");
    expect({"TIDAL resolve cancelled", "Local search cancelled", "TIDAL search cancelled", "Cloud search cancelled", "Local search 'artist HAS blue' kinds 3 limit 10",
            "changed"}, "syntax is Local's alone");
    expectText(lineText(*session, 1), "Query syntax searches Local only", "and said so");
}
void testStates() {
    const auto local = addLocal();
    const auto tidal = add("TIDAL", kTidal);
    tidal->caps |= jl_cap_settings;
    tidal->state = jl_state_signed_out;
    local->state = jl_state_loading;
    local->reason = "Library is loading\u2026";
    const auto session = open();
    session->setText("abc");
    expect({}, "neither is asked");
    CHECK(!session->markedReady(), "the marked one can't search");
    expectText(lineText(*session, 0) + "|" + lineText(*session, 1), "Library is loading\u2026 \u21b5 *|Sign in to search TIDAL [Sign In\u2026]", "why");
    session->returnPressed(outcome("Return"));
    hop();
    expect({"Return: Nothing"}, "nor shown from");
    const int before = tidal->states;
    tidal->state = jl_state_ready;
    CHECK(waitFor([&] { return tidal->sinks.size() == 1; }), "asked again a second later");
    CHECK(tidal->states == before + 1, "once");
    expect({"TIDAL search 'abc' kinds 1 limit 10", "changed"}, "and searched once ready");
    local->state = jl_state_ready;
    CHECK(waitFor([&] { return local->sinks.size() == 1; }), "Local too");
    g_log.clear();
    // Signed out since: the states are read again a turn later.
    tidal->state = jl_state_signed_out;
    tidal->done(jl_source_signed_out);
    expect({"changed"}, "said");
    CHECK(waitFor([] { return !g_log.empty(); }), "read again");
    expect({"changed"}, "and said again");
    tidal->state = jl_state_ready;
    CHECK(waitFor([&] { return tidal->sinks.size() == 2; }), "polled until it's signed in");
    tidal->state = (jl_source_state)77;
    session->setText("abcd");
    CHECK_EQ(tidal->sinks.size(), 3, "a state from the future is ready");
}

// Deadlines and sources that throw.
void testDeadline() {
    const auto tidal = add("TIDAL", kTidal);
    tidal->searchDeadline = 50;
    tidal->resolveDeadline = 60;
    const auto session = open();
    session->setText("abc");
    g_log.clear();
    CHECK(waitFor([] { return !g_log.empty(); }), "a search has its deadline");
    expect({"TIDAL search cancelled", "changed"}, "past it, cancelled");
    expectText(lineText(*session, 0), "TIDAL isn't answering \u21b5 *", "and said");
    tidal->page(jl_kind_track, {{"Late", "/late", {}}});
    expect({}, "a late page is dropped");
    session->returnPressed(outcome("Return"));
    g_log.clear();
    CHECK(waitFor([] { return g_log.size() == 2; }), "a resolve has its own");
    expect({"TIDAL resolve cancelled", "Return: Failed 'TIDAL isn't answering'"}, "past it, cancelled and said");
    tidal->resolved({track("/late")});
    expect({}, "a late answer is dropped");
    CHECK(!session->showing(), "nothing runs");
}
// A source's list may hold the whole library: it goes on as it is.
void testNoCopy() {
    const auto tidal = add("TIDAL", kTidal);
    const auto session = open();
    session->setText("abc");
    session->returnPressed(outcome("Return"));
    session->returnPressed(outcome("Return"));
    g_log.clear();
    const CountedList list({track("/a"), track("/b")});
    tidal->notifies.at(0)->on_resolved(jl_source_ok, list, "");
    expect({}, "a cancelled resolve's answer is dropped");
    CHECK_EQ(list.reads, 0, "unread");
    tidal->notifies.at(1)->on_resolved(jl_source_ok, list, "");
    expect({"Browser gets [/a,/b] 'abc' of 'abc' TIDAL", "Return: Shown"}, "the other's is shown");
    CHECK(g_shownList == &list, "the same list, not a copy");
}
void testThrows() {
    const auto a = add("A", GUID{1, 0, 0, {}}), b = add("B", GUID{2, 0, 0, {}}), c = add("C", GUID{3, 0, 0, {}}), d = add("D", GUID{4, 0, 0, {}});
    const auto session = open();
    a->moods["search"] = Mood::Throws;
    b->moods["get_state"] = Mood::ThrowsObjC;
    c->cancelThrows = true;
    session->setText("abc");
    expect({"A search 'abc' kinds 1 limit 10", "C search 'abc' kinds 1 limit 10", "D search 'abc' kinds 1 limit 10"}, "the others are asked");
    expectText(lineText(*session, 0) + "|" + lineText(*session, 1) + "|" + lineText(*session, 2),
               "hidden|hidden|C \u2014 searching\u2026 \u21b5 *", "those that threw are hidden");
    session->setText("abcd");
    expect({"C search cancelled", "D search cancelled", "D search 'abcd' kinds 1 limit 10"}, "one that threw at its cancel isn't asked again");
    expectText(lineText(*session, 2), "hidden", "but hidden");
    session->setText("abcde");
    expect({"D search cancelled", "D search 'abcde' kinds 1 limit 10"}, "nor later");
    d->moods["resolve"] = Mood::Throws;
    session->returnPressed(outcome("Return"));
    expect({"D resolve query:abcde@"}, "a resolve that throws");
    hop();
    expect({"Return: Failed 'D couldn't show its results'"}, "fails a turn later");
    session->returnPressed(outcome("Return"));
    hop();
    expect({"Return: Nothing"}, "none left");
    CHECK_EQ(said("[SimPlaylist] Search: A search threw: out of order; hidden until foobar2000 restarts"), 1, "A said");
    CHECK_EQ(said("[SimPlaylist] Search: B get_state threw; hidden until foobar2000 restarts"), 1, "B said");
    CHECK_EQ(said("[SimPlaylist] Search: C cancel threw: no cancel; hidden until foobar2000 restarts"), 1, "C said");
    CHECK_EQ(said("[SimPlaylist] Search: D resolve threw: out of order; hidden until foobar2000 restarts"), 1, "D said");
    CHECK_EQ(open()->sourceCount(), 0, "a new session has none of them");
}

// Return in the field.
void testReturn() {
    const auto local = addLocal();
    const auto session = open();
    session->returnPressed(outcome("Return"));
    expect({}, "never inside the call");
    hop();
    expect({"Return: Nothing"}, "no text");
    session->setText("  Blue   Train ");
    g_log.clear();
    session->returnPressed(outcome("Return"));
    CHECK(session->showing(), "a resolve runs");
    TrackSet set;
    set.add(5);
    g_resolvedSet = set;
    local->resolved({track("/a"), track("/b", 2)});
    expect({"Local resolve query:Blue Train@", "Browser gets [/a,/b#2] 'Blue Train' of 'Blue Train' Local hashed", "Return: Shown"}, "shown");
    CHECK(!session->showing(), "and done");
    CHECK(session->browserHoldsShow(), "held");
    session->returnPressed(outcome("Return"));
    hop();
    expect({"Return: Held"}, "again: nothing written");
    g_corpus = 8;
    session->returnPressed(outcome("Return"));
    g_resolvedCorpus = 9;
    local->resolved({track("/a")});
    g_log.clear();
    g_corpus = 9;
    session->returnPressed(outcome("Return"));
    hop();
    expect({"Return: Held"}, "the corpus the resolve read is the key's");
    g_holds = false;
    CHECK(!session->browserHoldsShow(), "no longer held");
    session->returnPressed(outcome("Return"));
    local->resolved({});
    expect({"Local resolve query:Blue Train@", "Return: NoMatches 'No matches in Local'"}, "nothing found");
    session->returnPressed(outcome("one"));
    session->returnPressed(outcome("two"));
    local->resolved({track("/a")}, jl_source_ok, "", local->notifies.size() - 2);
    local->resolved({track("/b")}, jl_source_ok, "2 tracks left out");
    expect({"Local resolve query:Blue Train@", "Local resolve cancelled", "Local resolve query:Blue Train@",
            "Browser gets [/b] 'Blue Train' of 'Blue Train' Local hashed", "two: Shown '2 tracks left out'"}, "one at a time");
    g_holds = true;
    session->returnPressed(outcome("Return"));
    expect({"Local resolve query:Blue Train@"}, "a Show that left some out is asked for again");
    session->setText("Blue");
    local->resolved({track("/a")});
    expect({"Local resolve cancelled", "Local search cancelled", "Local search 'Blue' kinds 3 limit 10"}, "a new text drops it");
    session->returnPressed(outcome("Return"));
    local->resolved({}, jl_source_failed);
    session->returnPressed(outcome("Return"));
    local->resolved({}, jl_source_rate_limited, "Too fast");
    session->returnPressed(outcome("Return"));
    local->resolved({}, jl_source_timeout);
    g_routerRefuses = true;
    session->returnPressed(outcome("Return"));
    local->resolved({track("/a")});
    expect({"Local resolve query:Blue@", "Return: Failed 'Local couldn't show its results'", "Local resolve query:Blue@", "Return: Failed 'Too fast'",
            "Local resolve query:Blue@", "Return: Failed 'Local isn't answering'", "Local resolve query:Blue@",
            "Browser gets [/a] 'Blue' of 'Blue' Local hashed", "Return: Refused"}, "failures");
    local->page(jl_kind_track, {}, 0);
    local->done();
    session->returnPressed(outcome("Return"));
    hop();
    expect({"changed", "Return: NoMatches 'No matches in Local'"}, "known to be empty: nothing is asked");
}
void testReturnElsewhere() {
    const auto tidal = add("TIDAL", kTidal), mute = add("Zed", kOther);
    mute->caps = 0;
    const auto session = open();
    session->setText("abc");
    g_log.clear();
    CHECK(session->moveMark(1) && !session->moveMark(1), "the mark moves to the end");
    CHECK(!session->localMarked() && session->markedSource() == size_t{1}, "there");
    const auto mark = session->mark();
    session->returnPressed(outcome("Return"));
    hop();
    expect({"Return: Nothing"}, "a source that can't resolve");
    CHECK(session->moveMark(-1), "back");
    session->putBackMark(mark);
    CHECK(session->markedSource() == size_t{1}, "put back");
    session->markSource(0);
    session->returnPressed(outcome("Return"));
    tidal->state = jl_state_signed_out;
    tidal->resolved({}, jl_source_signed_out);
    expect({"TIDAL resolve query:abc@", "Return: Failed 'TIDAL couldn't show its results'"}, "signed out meanwhile");
    CHECK(waitFor([] { return !g_log.empty(); }), "the states are read again");
    expectText(lineText(*session, 0), "Sign in to search TIDAL \u21b5 *", "and the line says so, with no button without settings");
}

void testSettle() {
    const auto local = addLocal();
    const auto tidal = add("TIDAL", kTidal);
    const auto session = open();
    bool may = true;
    int asked = 0;
    const auto mayWrite = [&] { return asked++, may; };
    session->settle(mayWrite, outcome("settle"));
    session->setText("abc");
    session->settle(mayWrite, outcome("settle"));
    hop();
    expect({"Local search 'abc' kinds 3 limit 10", "TIDAL search 'abc' kinds 1 limit 10", "settle: Nothing", "settle: Nothing"}, "not before the count");
    local->page(jl_kind_track, {{"T", "/t", {}}}, 15000);
    g_log.clear();
    session->settle(mayWrite, outcome("settle"));
    local->resolved({track("/a")});
    expect({"Local resolve query:abc@", "Browser gets [/a] 'abc' of 'abc' Local", "settle: Shown"}, "as Return shows it");
    CHECK_EQ(asked, 1, "asked once, before the write");
    g_holds = false;
    may = false;
    session->settle(mayWrite, outcome("settle"));
    local->resolved({track("/a")});
    expect({"Local resolve query:abc@", "settle: Nothing"}, "its moment passed");
    may = true;
    session->settle(mayWrite, outcome("settle"));
    local->resolved(std::vector<Track>(15001, track("/a")));
    expect({"Local resolve query:abc@", "settle: Nothing"}, "more than the ceiling");
    session->settle(mayWrite, outcome("settle"));
    session->cancelSettle();
    session->cancelSettle();
    expect({"Local resolve query:abc@", "Local resolve cancelled"}, "cancelled in silence");
    may = false;
    session->settle(mayWrite, outcome("settle"));
    session->returnPressed(outcome("Return"));
    session->cancelSettle();
    session->settle(mayWrite, outcome("second"));
    local->resolved({track("/a")});
    hop();
    expect({"Local resolve query:abc@", "Browser gets [/a] 'abc' of 'abc' Local", "Return: Shown", "second: Nothing"},
           "Return takes the running one, and writes");
    session->settle(mayWrite, outcome("settle"));
    session->markSource(1);
    session->returnPressed(outcome("Return"));
    expect({"Local resolve query:abc@", "Local resolve cancelled", "TIDAL resolve query:abc@"}, "Return elsewhere cancels it");
    session->setText("abcd");
    tidal->page(jl_kind_track, {{"T", "/t", {}}}, 2);
    session->markSource(1);
    g_log.clear();
    session->settle(mayWrite, outcome("settle"));
    hop();
    expect({"settle: Nothing"}, "Local's alone");
    session->markSource(0);
    local->page(jl_kind_track, {{"T", "/t", {}}}, 15001);
    CHECK(session->markedHits() == InstantHits::Over, "over");
    session->settle(mayWrite, outcome("settle"));
    hop();
    expect({"changed", "settle: Nothing"}, "nor over the ceiling");
}

// The verbs on a row.
void testVerbs() {
    const auto local = addLocal();
    const auto session = open();
    session->setText("abc");
    const Track a = track("/a"), b = track("/b", 3);
    local->page(jl_kind_track, {{"A", "/a", a}, {"B", "/b", b, 3}}, 2);
    local->page(jl_kind_album, {{"Demo Album", "", {}, 0, "album-1"}}, 1);
    local->done();
    g_log.clear();
    const auto second = rowItem(*session, 0, kTracks, 1);
    const auto album = rowItem(*session, 0, kAlbums, 0);
    const auto plan = session->verbPlan(second, Verb::Return);
    CHECK(plan.action == SearchRowVerbs::Action::PlayList && plan.start == 1 && plan.resolve == SearchRowVerbs::Resolve::None, "the plan");
    session->rowVerb(second, Verb::Return, outcome("play"));
    expect({"Now Playing gets [/a,/b#3] from 1 'abc' of 'abc' Local"}, "handles need no resolve");
    hop();
    expect({"play: Played"}, "said a turn later");
    session->rowVerb(second, Verb::Queue, outcome("queue"));
    session->rowVerb(second, Verb::Show, outcome("show"));
    session->rowVerb(second, Verb::Show, outcome("again"));
    hop();
    expect({"queued [/b#3]", "Browser gets [/a,/b#3] 'abc' of 'abc' Local", "queue: Queued", "show: Shown", "again: Held"}, "Queue and Show");
    session->rowVerb(album, Verb::Return, outcome("album"));
    local->resolved({a, b});
    session->rowVerb(album, Verb::Show, outcome("again"));
    hop();
    expect({"Local resolve album:album-1@", "Browser gets [/a,/b#3] 'Demo Album' of 'abc' Local/album/album-1", "album: Shown", "again: Held"}, "an album");
    session->rowVerb(album, Verb::Queue, outcome("queue"));
    local->resolved({a});
    session->rowVerb(album, Verb::Queue, outcome("queue"));
    local->resolved({});
    g_holds = false;
    session->rowVerb(album, Verb::Show, outcome("show"));
    local->resolved({});
    expect({"Local resolve album:album-1@", "queued [/a]", "queue: Queued", "Local resolve album:album-1@", "queue: Failed 'Local couldn't queue this album'",
            "Local resolve album:album-1@", "show: Failed 'Local couldn't show this album'"}, "its queue, and one with no tracks");
    session->rowVerb(showAllItem(*session, 0), Verb::Return, outcome("all"));
    local->resolved({a});
    session->rowVerb(showAllItem(*session, 0), Verb::Queue, outcome("all"));
    hop();
    expect({"Local resolve query:abc@", "Browser gets [/a] 'abc' of 'abc' Local", "all: Shown", "all: Nothing"}, "Show all");
    g_routerRefuses = true;
    session->rowVerb(second, Verb::Return, outcome("play"));
    session->rowVerb(second, Verb::Queue, outcome("queue"));
    session->rowVerb(second, Verb::Show, outcome("show"));
    hop();
    g_log.erase(g_log.begin(), g_log.end() - 3);
    expect({"play: Refused 'Now Playing couldn't take the tracks'", "queue: Refused 'The tracks couldn't be queued'", "show: Refused"}, "the router says no");
    g_browsing = false;
    session->rowVerb(second, Verb::Return, outcome("play"));
    hop();
    expect({"play: Refused"}, "Browsing is off");
    g_browsing = true;
    local->state = jl_state_offline;
    session->setText("abcd");
    session->rowVerb(second, Verb::Return, outcome("stale"));
    hop();
    expect({"stale: Nothing"}, "a row that's gone");
    CHECK(session->verbPlan(SearchSession::LayoutItem{.source = 9}, Verb::Return) == SearchRowVerbs::Plan{}, "no such source");
}
void testVerbsResolved() {
    const auto tidal = add("TIDAL", kTidal);
    tidal->kinds |= jl_kind_bit(jl_kind_mix);
    const auto session = open();
    session->setText("abc");
    tidal->page(jl_kind_track, {{"A", "tidal://a"}, {"B", "tidal://b", {}, 1}, {"C", "tidal://c"}}, 3);
    tidal->page(jl_kind_mix, {{"Radio", "", {}, 0, "mix-1"}}, 1);
    g_log.clear();
    const auto last = rowItem(*session, 0, kTracks, 2), mix = rowItem(*session, 0, kTracks, 3);
    const std::string refs = "TIDAL resolve track:A@tidal://a track:B@tidal://b#1 track:C@tidal://c";
    session->rowVerb(last, Verb::Return, outcome("play"));
    tidal->resolved({track("tidal://a"), track("tidal://c")}, jl_source_ok, "1 track left out");
    expect({refs, "Now Playing gets [tidal://a,tidal://c] from 1 'abc' of 'abc' TIDAL", "play: Played '1 track left out'"}, "from where the row came back");
    session->rowVerb(last, Verb::Return, outcome("play"));
    tidal->resolved({track("x"), track("y"), track("z")});
    session->rowVerb(last, Verb::Return, outcome("play"));
    tidal->resolved({track("x"), track("y")});
    session->rowVerb(last, Verb::Return, outcome("play"));
    tidal->resolved({track("x")}, jl_source_ok, "Not in your country");
    expect({refs, "Now Playing gets [x,y,z] from 2 'abc' of 'abc' TIDAL", "play: Played", refs, "play: Failed 'TIDAL couldn't play this track'", refs,
            "play: Failed 'Not in your country'"}, "or from its place, when none was skipped");
    session->rowVerb(last, Verb::Return, outcome("play"));
    tidal->resolved({track("x"), {}, track("tidal://c")});
    expect({refs, "Now Playing gets [x,tidal://c] from 1 'abc' of 'abc' TIDAL", "play: Played"}, "an empty handle in a track's place is skipped");
    session->rowVerb(last, Verb::Queue, outcome("queue"));
    tidal->resolved({track("tidal://c")});
    session->rowVerb(last, Verb::Show, outcome("show"));
    session->rowVerb(mix, Verb::Return, outcome("mix"));
    tidal->resolved({track("m")});
    expect({"TIDAL resolve track:C@tidal://c", "queued [tidal://c]", "queue: Queued", refs, "TIDAL resolve cancelled", "TIDAL resolve mix:mix-1@",
            "Browser gets [m] 'Radio' of 'abc' TIDAL/mix/mix-1", "mix: Shown"}, "the next verb cancels the last");
    tidal->moods["natural_context"] = Mood::Throws;
    session->rowVerb(last, Verb::Return, outcome("play"));
    hop();
    expect({"play: Nothing"}, "a source that throws at its context");
    expectText(lineText(*session, 0), "hidden", "is hidden");
}
void testPlayableMix() {
    const auto cloud = add("Cloud", kOther);
    cloud->kinds = jl_kind_bit(jl_kind_mix);
    const auto mute = add("Mute", GUID{9, 0, 0, {}});
    mute->caps = 0;
    const auto session = open();
    session->setText("abc");
    cloud->page(jl_kind_mix, {{"One", "cloud://1"}, {"Two", "cloud://2"}}, 2);
    mute->page(jl_kind_track, {{"T", "mute://t"}}, 1);
    g_log.clear();
    session->rowVerb(rowItem(*session, 0, kTracks, 1), Verb::Return, outcome("mix"));
    cloud->resolved({track("cloud://2")});
    session->rowVerb(rowItem(*session, 1, kTracks, 0), Verb::Queue, outcome("mute"));
    hop();
    expect({"Cloud resolve mix:Two@cloud://2", "Now Playing gets [cloud://2] from 0 single 'abc' of 'abc' {11111111-2222-3333-4444-5555555555AB}",
            "mix: Played", "mute: Failed 'Mute couldn't queue this track'"}, "a mix that is one track, alone");
}

void testDrags() {
    const auto local = addLocal();
    const auto session = open();
    session->setText("abc");
    fake_host::stats["/a"] = t_filestats{1234, 5678};
    local->page(jl_kind_track, {{"A", "/a", track("/a"), 2}, {"B", "/b"}, {"C", ""}}, 3);
    local->page(jl_kind_album, {{"D", ""}}, 1);
    auto drag = session->dragTrack(rowItem(*session, 0, kTracks, 0));
    CHECK(drag && drag->location == "/a" && drag->subsong == 2 && drag->id == "A" && drag->kind == "track" && drag->providerGuid == kLocalText &&
              drag->stats.size == 1234 && drag->stats.timestamp == 5678, "a track's drag");
    drag = session->dragTrack(rowItem(*session, 0, kTracks, 1));
    CHECK(drag && drag->stats.size == HostFileStats().size && drag->stats.timestamp == HostFileStats().timestamp, "with no handle, no file's facts");
    CHECK(!session->dragTrack(rowItem(*session, 0, kTracks, 2)), "none with no location");
    CHECK(!session->dragTrack(rowItem(*session, 0, kAlbums, 0)), "nor an album's");
    CHECK(!session->dragTrack(showAllItem(*session, 0)), "nor Show all's");
    const auto item = rowItem(*session, 0, kTracks, 0);
    session->setText("abcd");
    CHECK(!session->dragTrack(item) && !session->dragTrack(rowItem(*session, 0, kTracks, 0)), "nor a row's of the last text");
}

// Go to the album, on Local.
std::function<void(ShowOutcome, std::optional<size_t>, std::string)> landing(const std::string &who) {
    return [who](ShowOutcome how, std::optional<size_t> place, std::string said) {
        outcome(who + (place ? " at " + std::to_string(*place) : ""))(how, std::move(said));
    };
}
HostNavigation toAlbum(const std::string &from) {
    HostNavigation ask;
    ask.key = "album-1";
    ask.label = "Demo Album";
    ask.location = from;
    ask.wanted = [] { return true; };
    ask.browserVisible = [] { return true; };
    ask.askForPage = [] { note("page asked for"); };
    return ask;
}
void testNavigation() {
    const auto local = g_local = addLocal();
    const auto session = open();
    g_browser = 0;
    fake_host::state().playlists.push_back({});
    session->navigate(toAlbum("/b"), landing("go"));
    const Track a = track("/a"), b = track("/b");
    // The track the navigation came from is found as a handle: the host's metadb gives one a path.
    TrackSet set;
    set.add(1);
    g_resolvedSet = set;
    local->resolved({a, b});
    expect({"Local resolve album:album-1@", "Browser gets [/a,/b] 'Demo Album' of '' Local/album/album-1 hashed", "go: Shown"}, "shown");
    g_resolvedSet = TrackSet{2, set.hash};
    session->navigate(toAlbum("/b"), landing("go"));
    local->resolved({a, b});
    expect({"Local resolve album:album-1@", "go: Held"}, "the same tracks aren't written again");
    g_resolvedSet = std::nullopt;

    HostNavigation umlaut = toAlbum("/Bj\u00f6rk");
    session->navigate(umlaut, landing("go"));
    local->resolved({a, track("/Bjo\u0308rk"), track("/Bjo\u0308rk", 1)});
    expect({"Local resolve album:album-1@", "Browser gets [/a,/Bjo\u0308rk,/Bjo\u0308rk#1] 'Demo Album' of '' Local/album/album-1", "go at 1: Shown"},
           "its track found by its path's other form");

    session->navigate(toAlbum("/b"), landing("go"));
    local->resolved({});
    session->navigate(toAlbum("/b"), landing("go"));
    local->resolved({}, jl_source_failed, "Broken");
    expect({"Local resolve album:album-1@", "go: Failed", "Local resolve album:album-1@", "go: Failed"}, "failures have no words");

    g_stale = true;
    session->navigate(toAlbum("/b"), landing("go"));
    local->resolved({a});
    CHECK(session->showing(), "asked again");
    local->resolved({a}, jl_source_ok, "", local->notifies.size() - 1);
    expect({"Local resolve album:album-1@", "rebuilt, in all", "Local resolve album:album-1@", "Browser gets [/a] 'Demo Album' of '' Local/album/album-1",
            "go: Shown"}, "an old corpus without the track is rebuilt once");
    g_stale = false;

    HostNavigation tag = toAlbum("/a");
    tag.tag = TagValues::Ref{TagValues::Kind::Year, "1959"};
    session->navigate(tag, landing("go"));
    local->resolved({a});
    expect({"tag year 1959, in all", "Local resolve", "Browser gets [/a] 'Demo Album' of '' Local/year/1959", "go: Shown"}, "a year");
    g_stale = true;
    session->navigate(tag, landing("go"));
    local->resolved({});
    local->resolved({});
    expect({"tag year 1959, in all", "Local resolve", "tag year 1959, rebuilt, in all", "Local resolve", "go: Failed"}, "rebuilt too");
    g_stale = false;

    HostNavigation keyless = toAlbum("/a");
    keyless.key.clear();
    session->navigate(keyless, landing("go"));
    hop();
    expect({"go: Failed"}, "no key");
    session->navigate(toAlbum("/a"), landing("go"));
    session->cancelSettle();
    session->cancelNavigation();
    session->cancelNavigation();
    expect({"Local resolve album:album-1@", "Local resolve cancelled"}, "cancelled in silence");
    g_routerRefuses = true;
    session->navigate(toAlbum("/a"), landing("go"));
    local->resolved({a});
    expect({"Local resolve album:album-1@", "Browser gets [/a] 'Demo Album' of '' Local/album/album-1", "go: Refused"}, "refused");
}
void testNavigationPage() {
    const auto local = g_local = addLocal();
    const auto session = open();
    const Track a = track("/\u00e5");
    bool visible = false, wanted = true;
    HostNavigation ask = toAlbum("/\u00e5");
    ask.browserVisible = [&] { return visible; };
    ask.wanted = [&] { return wanted; };
    session->navigate(ask, landing("go"));
    local->resolved({a});
    expect({"Local resolve album:album-1@", "page asked for"}, "no Browser on screen: its page is asked for");
    CHECK(session->showing(), "and waited for");
    visible = true;
    hop();
    expect({"Browser gets [/\u00e5] 'Demo Album' of '' Local/album/album-1", "go at 0: Shown"}, "it came");
    visible = false;
    session->navigate(ask, landing("go"));
    local->resolved({a});
    hop();
    expect({"Local resolve album:album-1@", "page asked for", "go: NoPanel"}, "it didn't");
    session->navigate(ask, landing("go"));
    local->resolved({a});
    wanted = false;
    hop();
    expect({"Local resolve album:album-1@", "page asked for", "go: Nothing"}, "not wanted any more");
    wanted = true;
    session->navigate(ask, landing("go"));
    local->resolved({a});
    session->setText("new");
    hop();
    expect({"Local resolve album:album-1@", "page asked for", "Local search 'new' kinds 3 limit 10"}, "a new text drops it");
    // Held, with the track's place as it is in the Browser now.
    g_browser = 0;
    fake_host::Playlist browser;
    browser.items = {track("/x"), track("/y"), a};
    fake_host::state().playlists.push_back(browser);
    visible = true;
    g_resolvedSet = TrackSet{1, 5};
    session->navigate(ask, landing("go"));
    local->resolved({a});
    session->navigate(ask, landing("go"));
    local->resolved({a});
    expect({"Local resolve album:album-1@", "Browser gets [/\u00e5] 'Demo Album' of 'new' Local/album/album-1 hashed", "go at 0: Shown",
            "Local resolve album:album-1@", "go at 2: Held"}, "the place in the Browser");
}

// To another source's radio, album or artist.
void testRelated() {
    const auto local = g_local = addLocal();
    const auto tidal = add("TIDAL", kTidal);
    tidal->relations = {{jl_relation_radio, {jl_kind_mix, "radio-9"}}, {jl_relation_album, {jl_kind_album, "9"}}};
    const auto off = add("Off", kOther);
    off->caps = 0;
    const std::vector<Relation> all = {Relation::Radio, Relation::Album, Relation::Artist};
    const auto found = sourceOfTrack("TIDAL/1", 2, all);
    CHECK(found && found->provider == kTidalText && found->name == "TIDAL" && found->ready() && found->answers(Relation::Radio) &&
              found->answers(Relation::Album) && !found->answers(Relation::Artist), "whose track it is");
    expect({"Local related TIDAL/1#2 0", "Local related TIDAL/1#2 1", "Local related TIDAL/1#2 2", "TIDAL related TIDAL/1#2 0", "TIDAL related TIDAL/1#2 1",
            "TIDAL related TIDAL/1#2 2"}, "each asked in order, but one that can't resolve");
    CHECK(!sourceOfTrack("/file", 0, {Relation::Radio}), "a file is nobody's");
    tidal->state = jl_state_offline;
    CHECK(sourceOfTrack("TIDAL/1", 0, {Relation::Radio})->state == SearchSession::SourceState::Offline, "with its state");
    g_log.clear();

    const auto session = open();
    HostNavigation radio = toAlbum("TIDAL/1");
    radio.provider = kTidalText;
    radio.key.clear();
    radio.label = "Radio: One";
    session->navigate(radio, landing("radio"));
    hop();
    expect({"changed", "radio: Failed 'TIDAL is offline'"}, "why it can't, and its line says so too");
    tidal->state = jl_state_ready;
    session->navigate(radio, landing("radio"));
    tidal->resolved({track("TIDAL/1"), track("TIDAL/2")}, jl_source_ok, "2 left out");
    expect({"changed", "TIDAL related TIDAL/1#0 0", "TIDAL resolve mix:radio-9@", "Browser gets [TIDAL/1,TIDAL/2] 'Radio: One' of '' TIDAL/radio/TIDAL/1",
            "radio: Shown '2 left out'"}, "a radio");
    g_holds = true;
    session->navigate(radio, landing("radio"));
    tidal->resolved({}, jl_source_ok, "No radio for this track");
    session->navigate(radio, landing("radio"));
    tidal->resolved({});
    session->navigate(radio, landing("radio"));
    tidal->resolved({}, jl_source_offline);
    bool wanted = false;
    radio.wanted = [&] { return wanted; };
    session->navigate(radio, landing("radio"));
    tidal->resolved({}, jl_source_failed, "Broken");
    g_log.erase(std::remove_if(g_log.begin(), g_log.end(), [](const std::string &line) { return line.compare(0, 6, "TIDAL ") == 0; }), g_log.end());
    expect({"radio: Failed 'No radio for this track'", "radio: Failed 'TIDAL couldn't show this radio'", "radio: Failed 'TIDAL couldn't show this radio'",
            "radio: Nothing"}, "its failures");
    wanted = true;
    HostNavigation artist = radio;
    artist.relation = Relation::Artist;
    session->navigate(artist, landing("artist"));
    artist.provider = "{unknown}";
    session->navigate(artist, landing("unknown"));
    hop();
    expect({"TIDAL related TIDAL/1#0 2", "artist: Failed 'TIDAL couldn't show this artist'", "unknown: Failed"}, "what it doesn't have");

    // A link goes on to Local when the source couldn't be reached.
    HostNavigation album = toAlbum("TIDAL/1");
    album.provider = kTidalText;
    album.relation = Relation::Album;
    session->navigate(album, landing("album"));
    tidal->resolved({}, jl_source_offline, "No network");
    CHECK(session->showing(), "it goes on");
    local->resolved({track("/a")});
    expect({"TIDAL related TIDAL/1#0 1", "TIDAL resolve album:9@", "Local resolve album:album-1@",
            "Browser gets [/a] 'Demo Album' of '' Local/album/album-1", "album: Shown"}, "on Local");
    tidal->moods["related"] = Mood::Throws;
    session->navigate(album, landing("album"));
    hop();
    expect({"TIDAL related TIDAL/1#0 1", "album: Failed 'TIDAL couldn't show this album'"}, "one that throws");
    CHECK(!sourceOfTrack("TIDAL/1", 0, {Relation::Radio}), "is nobody's from now on");
}
void testRelatedDeadline() {
    const auto local = g_local = addLocal();
    const auto tidal = add("TIDAL", kTidal);
    tidal->relations = {{jl_relation_album, {jl_kind_album, "9"}}};
    tidal->resolveDeadline = 30;
    const auto session = open();
    HostNavigation album = toAlbum("TIDAL/1");
    album.provider = kTidalText;
    album.relation = Relation::Album;
    session->navigate(album, landing("album"));
    CHECK(waitFor([&] { return local->notifies.size() == 1; }), "its deadline passes");
    expect({"TIDAL related TIDAL/1#0 1", "TIDAL resolve album:9@", "TIDAL resolve cancelled", "Local resolve album:album-1@"}, "and it goes on to Local");
}

// The end of a session, and of the process.
void testSessions() {
    const auto local = addLocal();
    auto first = open(), second = open();
    first->setText("abc");
    first->returnPressed(outcome("Return"));
    local->resolved({track("/a")});
    CHECK(first->browserHoldsShow() && !second->browserHoldsShow(), "the first's");
    second->takeHold(*first);
    CHECK(!first->browserHoldsShow() && second->browserHoldsShow(), "taken over");
    g_holds = false;
    first->returnPressed(outcome("Return"));
    g_log.clear();
    first.reset();
    expect({"Local resolve cancelled", "Local search cancelled"}, "its tasks are cancelled");
    local->resolved({track("/a")});
    local->page(jl_kind_track, {{"T", "/t"}});
    local->done();
    expect({}, "and nothing is said to it");
    second->returnPressed(outcome("Return"));
    second.reset();
    hop();
    expect({"corpus let go of"}, "the last lets go of the corpus, and what it still had to say isn't said");
}
void testQuit() {
    const auto local = addLocal();
    auto session = open();
    session->setText("abc");
    std::weak_ptr<metadb_handle> row;
    {
        const Track held = track("/t");
        row = held;
        local->page(jl_kind_track, {{"T", "/t", held}}, 1);
    }
    const auto item = rowItem(*session, 0, kTracks, 0);
    session->returnPressed(outcome("Return"));
    g_log.clear();
    const auto holders = local.use_count();
    CHECK(!row.expired(), "a row's track is held");
    stopSearchForQuit();
    stopSearchForQuit();
    expect({"Local resolve cancelled", "Local search cancelled", "Local stopped"}, "every task is cancelled, once");
    CHECK(local.use_count() < holders && row.expired(), "neither the source nor a row's track is held");
    local->page(jl_kind_track, {{"U", "/u"}}, 1);
    local->done();
    local->resolved({track("/a")});
    session->setText("abcd");
    session->returnPressed(outcome("Return"));
    session->settle([] { return true; }, outcome("settle"));
    session->rowVerb(item, Verb::Return, outcome("play"));
    session->navigate(toAlbum("/a"), landing("go"));
    session->openSettings(0);
    CHECK(!session->browserHoldsShow(), "nothing is held");
    CHECK(session->verbPlan(item, Verb::Return) == SearchRowVerbs::Plan{}, "no verb does anything");
    CHECK(!sourceOfTrack("/a", 0, {Relation::Radio}), "nobody's asked whose track it is");
    session.reset();
    hop();
    expect({}, "nothing after it");
}

const Cases kCases = {{"sources", testSources}, {"split", testSplit}, {"typing", testTyping}, {"when", testWhen}, {"states", testStates},
                      {"deadline", testDeadline}, {"no copy", testNoCopy}, {"throws", testThrows}, {"return", testReturn}, {"return elsewhere", testReturnElsewhere},
                      {"settle", testSettle}, {"verbs", testVerbs}, {"verbs resolved", testVerbsResolved}, {"playable mix", testPlayableMix},
                      {"drags", testDrags}, {"navigation", testNavigation}, {"navigation page", testNavigationPage}, {"related", testRelated},
                      {"related deadline", testRelatedDeadline}, {"sessions", testSessions}, {"quit", testQuit}};

}  // namespace

int main(int argc, char **argv) { return runCases(argc, argv, kCases); }
