//
//  SearchHostTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for SearchHost on a clock of the test's: the deadlines, the polling and the turns. Tests/SourceHostTests.mm of
//  the component runs what typing, Return, the verbs and a navigation do with real queues and the services around it.
//

#include "simplaylist/SearchHost.h"
#include "simplaylist/ConfigKeys.h"
#include "TestHarness.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::simplaylist;
using namespace jl::simplaylist::search;

namespace {

using Lines = std::vector<std::string>;
Lines g_log;
void expect(const Lines &want, const char *what) {
    CHECK(g_log == want, what);
    if (g_log != want) for (const std::string &line : g_log) printf("  \"%s\",\n", line.c_str());
    g_log.clear();
}

// Tracks by their paths.
struct Paths final : SearchTracks {
    std::vector<std::string> all;
    explicit Paths(std::vector<std::string> paths) : all(std::move(paths)) {}
    size_t count() const override { return all.size(); }
    const char *path(size_t i) const override { return all[i].c_str(); }
    uint32_t subsong(size_t) const override { return 0; }
    bool is(size_t, const TrackHandle &) const override { return false; }
    std::shared_ptr<const SearchTracks> kept() const override { return std::make_shared<Paths>(all); }
    // An empty path is no track.
    std::shared_ptr<const SearchTracks> withoutGaps(size_t &place) const override {
        auto there = std::make_shared<Paths>(all);
        if (std::erase(there->all, "") == 0) return nullptr;
        place -= static_cast<size_t>(std::count(all.begin(), all.begin() + static_cast<std::ptrdiff_t>(std::min(place, all.size())), ""));
        return there;
    }
};

struct Task final : SearchTask {
    std::string name;
    explicit Task(std::string n) : name(std::move(n)) {}
    void cancel() override { g_log.push_back(name + " cancelled"); }
};

struct Source final : SearchProvider {
    Facts facts;
    jl_source_state now = jl_state_ready;
    std::string reason;
    int states = 0;
    std::vector<std::shared_ptr<SearchSink>> sinks;
    std::vector<std::shared_ptr<ResolveSink>> resolves;

    void read(Facts &out) override { out = facts; }
    jl_source_state state(std::string &out) override { return states++, out = reason, now; }
    uint32_t debounceMs() override { return 0; }
    jl_context naturalContext(jl_entity_kind) override { return jl_context_single; }
    void openSettings() override {}
    std::shared_ptr<SearchTask> search(const jl_search_query &query, LocalScope, size_t source, std::shared_ptr<SearchSink> sink) override {
        g_log.push_back(facts.name + " search " + query.text + " for " + std::to_string(source));
        sinks.push_back(std::move(sink));
        return std::make_shared<Task>(facts.name + " search");
    }
    std::shared_ptr<SearchTask> resolve(const jl_entity_ref *refs, size_t count, const ResolveHow &how, std::shared_ptr<ResolveSink> sink) override {
        g_log.push_back(facts.name + " resolve " + (count ? refs[0].id : "") + (how.rebuilt ? " rebuilt" : ""));
        resolves.push_back(std::move(sink));
        return std::make_shared<Task>(facts.name + " resolve");
    }
    bool related(const std::string &, uint32_t, jl_relation, jl_entity_kind &, std::string &) override { return false; }

    void resolved(std::vector<std::string> paths, uint64_t corpus = 0) {
        resolves.back()->resolved(jl_source_ok, Paths(std::move(paths)), nullptr, {nullptr, corpus});
    }
};

struct Around final : SearchSurroundings, SearchRouter {
    std::vector<std::shared_ptr<Source>> sources;
    bool throwsAfter = false, stale = false;
    TrackHandle track;   // that every path has
    int turns = 0;
    uint64_t shows = 0;                  // the generation of the last one
    std::optional<ShowHold> inBrowser;

    void providers(const std::function<void(std::shared_ptr<SearchProvider>)> &each) override {
        for (const auto &source : sources) each(source);
        if (throwsAfter) throw std::runtime_error("no more");
    }
    void say(const std::string &line) override { g_log.push_back("console: " + line); }
    TrackHandle keep(metadb_handle *track) override { return track ? TrackHandle(track, [](metadb_handle *) {}) : nullptr; }
    TrackHandle trackAt(const std::string &, uint32_t) override { return track; }
    std::shared_ptr<const SearchTracks> tracksOf(const std::vector<TrackHandle> &tracks) override { return std::make_shared<Paths>(Lines(tracks.size(), "/row")); }
    HostFileStats fileStats(const TrackHandle &) override { return {}; }
    std::string localGuid() override { return "{local}"; }
    uint64_t localCorpus() override { return 1; }
    bool localStale() override { return stale; }
    std::string localSortPattern() override { return "%title%"; }
    void releaseLocal() override { g_log.push_back("let go"); }
    void stopLocal() override { g_log.push_back("stopped"); }
    void turn(const std::function<void()> &body) override { turns++, body(); }

    bool browsingOn() override { return true; }
    bool show(const SearchTracks &tracks, const FoundShow &show, const TrackSet *set, ShowBy by,
              std::optional<ShowHold> &hold) override {
        g_log.push_back("show " + std::to_string(tracks.count()) + " " + show.label + (set ? " hashed" : "") +
                        (by == ShowBy::Typing ? " as typed" : ""));
        hold = inBrowser = ShowHold{++shows, tracks.count(), std::nullopt, 0, std::nullopt};
        return true;
    }
    bool play(const SearchTracks &, size_t, const FoundShow &, bool) override {
        g_log.push_back("play");
        return true;
    }
    bool queue(const SearchTracks &) override { return true; }
    bool holds(ShowHold &hold) override { return inBrowser && hold.generation == inBrowser->generation; }
    std::optional<ShowHold> browserHold() override { return inBrowser; }
    std::optional<size_t> placeInBrowser(const SearchTracks &, size_t) override { return std::nullopt; }
};

struct Rig {
    Around around;
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    ManualExecutor executor{clock};
    std::shared_ptr<SettingsStore> settings = makeMemorySettings();
    SearchHost host{around, around, executor, *clock, *settings};

    Rig() { g_log.clear(); }
    std::shared_ptr<Source> add(const std::string &name, const std::string &guid) {
        auto made = std::make_shared<Source>();
        made->facts = {name, guid, jl_cap_resolve, jl_kind_bit(jl_kind_track) | jl_kind_bit(jl_kind_query), 0, 0};
        around.sources.push_back(made);
        return made;
    }
    std::shared_ptr<HostSession> open() {
        return host.open([] { g_log.push_back("changed"); });
    }
    void wait(int ms) { executor.advance(Millis(ms)); }
};
std::function<void(ShowOutcome, std::string)> outcome() {
    return [](ShowOutcome how, const std::string &said) { g_log.push_back("outcome " + std::to_string((int)how) + " " + said); };
}

void testListing() {
    Rig rig;
    rig.add("B", "{b}");
    rig.add("Local", "{local}");
    rig.around.throwsAfter = true;
    CHECK(!rig.host.listed(), "not before it is asked for");
    const auto session = rig.open();
    expect({"console: the search sources couldn't be listed"}, "a listing that breaks off");
    CHECK(rig.host.listed() && session->sourceCount() == 2, "keeps what it had");
    CHECK(rig.host.providers()[0].facts.name == "Local", "in order");
    CHECK_EQ(rig.host.providers()[0].facts.kinds, jl_kind_bit(jl_kind_track), "no source searches queries");
    CHECK(session->providerOf(1) == 1 && session->providerOf(2) == SIZE_MAX, "a session's sources are the host's");
    CHECK(rig.host.playsSingly(0) && !rig.host.playsSingly(5), "its context, asked now");
}

void testSearchDeadline() {
    Rig rig;
    const auto source = rig.add("A", "{a}");
    const auto session = rig.open();
    session->setText("x");
    g_log.clear();
    rig.wait(14999);
    CHECK(session->line(0).text == "A \u2014 searching\u2026 \u21b5", "just under 15 seconds");
    rig.wait(2);
    expect({"A search cancelled", "changed"}, "the default deadline");
    CHECK(session->line(0).text == "A isn't answering \u21b5", "past it");
    CHECK(!source->sinks.back()->page(jl_kind_track, nullptr, 0, 3) && !source->sinks.back()->done(jl_source_ok, nullptr), "nothing taken after it");
    rig.wait(100000);
    expect({}, "no timer goes on");
}

void testLongSearch() {
    Rig rig;
    rig.add("A", "{a}")->facts.searchDeadline = 90000;
    const auto session = rig.open();
    session->setText("x");
    g_log.clear();
    rig.wait(15000);
    expect({"changed"}, "the element hears that it takes long");
    CHECK(session->line(0).text == "A \u2014 still searching\u2026 \u21b5", "and says so");
    rig.wait(45000);
    expect({}, "nothing till its cap");
    rig.wait(1);
    expect({"A search cancelled", "changed"}, "a minute, whatever it declared");
}

void testPolling() {
    Rig rig;
    const auto source = rig.add("A", "{a}");
    source->now = jl_state_offline;
    const auto session = rig.open();
    session->setText("x");
    CHECK_EQ(source->states, 1, "read when typed");
    rig.wait(999);
    CHECK_EQ(source->states, 1, "not within the second");
    rig.wait(1);
    CHECK_EQ(source->states, 2, "after it");
    rig.wait(3000);
    CHECK_EQ(source->states, 5, "and each after");
    expect({}, "a state that stays as it was is told to nobody");
    source->reason = "No network";
    rig.wait(1000);
    expect({"changed"}, "another reason is");
    source->now = jl_state_ready;
    rig.wait(1000);
    expect({"A search x for 0", "changed"}, "until it is ready");
    source->sinks.back()->done(jl_source_ok, "");
    rig.wait(5000);
    CHECK_EQ(source->states, 7, "then no more");
    source->now = jl_state_offline;
    session->setText("y");
    session->setText("");
    const int before = source->states;
    rig.wait(5000);
    CHECK_EQ(source->states, before, "nor with no text");
}

void testResolveDeadline() {
    Rig rig;
    const auto source = rig.add("A", "{a}");
    const auto session = rig.open();
    session->setText("x");
    source->sinks.back()->done(jl_source_ok, "");
    source->sinks.clear();
    session->setText("xy");
    source->sinks.back()->page(jl_kind_track, nullptr, 0, 3);
    source->sinks.back()->done(jl_source_ok, "");
    g_log.clear();
    session->returnPressed(outcome());
    rig.wait(30000);
    session->returnPressed(outcome());
    expect({"A resolve xy", "A resolve cancelled", "A resolve xy"}, "again, halfway; the ended search's timer has nothing to tell");
    rig.wait(59999);
    expect({}, "the second has a minute of its own");
    rig.wait(1);
    expect({"A resolve cancelled", "outcome 3 A isn't answering"}, "and not more");
    session->returnPressed(outcome());
    source->resolved({"/a"});
    g_log.clear();
    rig.wait(100000);
    expect({}, "one that answered has none");
    CHECK(rig.around.turns > 0, "each in the host's own turn");
}

// What makes a running Show give way, and that its late answer is nobody's.
void testOneShow() {
    Rig rig;
    const auto source = rig.add("A", "{a}");
    const auto session = rig.open();
    session->setText("x");
    int made = 0;  // the host never looks into a track
    jl_entity_view row{};
    row.kind = jl_kind_track;
    row.id = row.location = "/row";
    row.title = "Row";
    row.subtitle = row.badge = "";
    row.handle = reinterpret_cast<metadb_handle *>(&made);
    source->sinks.back()->page(jl_kind_track, &row, 1, 1);
    source->sinks.back()->done(jl_source_ok, "");
    g_log.clear();

    session->returnPressed(outcome());
    session->returnPressed(outcome());
    expect({"A resolve x", "A resolve cancelled", "A resolve x"}, "another Return");
    source->resolves[0]->resolved(jl_source_ok, Paths({"/late"}), nullptr, {});
    expect({}, "the first one's answer doesn't pass for the second's");
    source->resolved({"/a"});
    expect({"show 1 x", "outcome 0 "}, "which has its own");

    rig.settings->setInt("foo_simplaylist_mac.search_engine", 0);  // else the Browser holds it
    session->returnPressed(outcome());
    g_log.clear();
    std::optional<SearchSession::LayoutItem> item;
    for (const SearchSession::LayoutItem &each : session->layout()) {
        if (!item && each.type == SearchSession::ItemType::Row && SearchSession::usable(each)) item = each;
    }
    CHECK(item.has_value(), "the row");
    if (item) session->rowVerb(*item, SearchRowVerbs::Verb::Return, outcome());
    expect({"A resolve cancelled", "play"}, "a verb on a row, though it resolves nothing itself");
    source->resolved({"/late"});
    rig.wait(0);
    expect({"outcome 6 "}, "only the verb's outcome");

    session->returnPressed(outcome());
    session->setText("x ");
    expect({"A resolve x"}, "the same words let it run");
    session->setText("xy");
    expect({"A resolve cancelled", "A search xy for 0"}, "others don't");
    source->resolved({"/late"});
    rig.wait(0);
    expect({}, "and nothing is shown or said");
}

void testSettleCeiling() {
    Rig rig;
    const auto local = rig.add("Local", "{local}");
    const auto session = rig.open();
    session->setText("x");
    local->sinks.back()->page(jl_kind_track, nullptr, 0, kInstantMaxHits);
    local->sinks.back()->done(jl_source_ok, "");
    g_log.clear();
    const auto may = [] { return true; };
    session->settle(may, outcome());
    local->resolved(Lines(kInstantMaxHits + 1, "/a"));
    expect({"Local resolve x", "outcome 5 "}, "more than was counted: nothing is written");
    session->settle(may, outcome());
    local->resolved(Lines(kInstantMaxHits, "/a"));
    expect({"Local resolve x", "show 15000 x as typed", "outcome 0 "}, "as many as the ceiling are");
    rig.settings->setInt("foo_simplaylist_mac.search_engine", 0);  // else the Browser holds it
    session->settle(may, outcome());
    session->returnPressed(outcome());
    local->resolved({"/a"});
    expect({"Local resolve x", "show 1 x", "outcome 0 "}, "one that a Return took over was asked for");
}

// Back in the Browser (S52): what would write the Browser is dropped, a Play isn't; and a Show of the session's that is back.
void testBrowserWentBack() {
    Rig rig;
    const auto source = rig.add("A", "{a}");
    const auto session = rig.open();
    session->setText("x");
    CHECK(session->heldGeneration() == 0 && session->browserGeneration() == 0, "nothing shown");
    session->returnPressed(outcome());
    source->resolved({"/a"});
    const std::optional<ShowHold> first = rig.around.inBrowser;
    CHECK(session->heldGeneration() == 1 && session->browserGeneration() == 1, "a Show");
    rig.settings->setInt("foo_simplaylist_mac.search_engine", 0);
    session->returnPressed(outcome());
    source->resolved({"/b"});
    CHECK(session->heldGeneration() == 2, "another");
    rig.settings->setInt("foo_simplaylist_mac.search_engine", 1);
    session->returnPressed(outcome());
    g_log.clear();
    session->dropShow();
    expect({"A resolve cancelled"}, "a running Return");
    CHECK(!session->showing(), "is over");
    source->resolved({"/late"});
    rig.wait(0);
    expect({}, "and never heard of");
    session->dropShow();
    expect({}, "nothing runs");
    rig.around.inBrowser = first;
    CHECK(!session->browserHoldsShow() && session->browserGeneration() == 1, "the first is back, but not held");
    session->takeBrowserHold();
    CHECK(session->browserHoldsShow() && session->heldGeneration() == 1, "until its hold is taken");
    session->returnPressed(outcome());
    source->resolved({"/a"});
    expect({"A resolve x", "show 1 x", "outcome 0 "}, "asked for again it is written");

    jl_entity_view row{};
    row.kind = jl_kind_track;
    row.id = row.location = "/row";
    row.title = "Row";
    row.subtitle = row.badge = "";
    source->sinks.back()->page(jl_kind_track, &row, 1, 1);
    source->sinks.back()->done(jl_source_ok, "");
    std::optional<SearchSession::LayoutItem> item;
    for (const SearchSession::LayoutItem &each : session->layout()) {
        if (!item && each.type == SearchSession::ItemType::Row && SearchSession::usable(each)) item = each;
    }
    CHECK(item.has_value(), "the row");
    if (!item) return;
    session->rowVerb(*item, SearchRowVerbs::Verb::Queue, outcome());
    session->dropShow();
    CHECK(session->showing(), "a Queue goes on");
    g_log.clear();
    session->rowVerb(*item, SearchRowVerbs::Verb::Show, outcome());
    session->dropShow();
    CHECK(!session->showing(), "the row's Show doesn't");
}

// A source's empty handles are skipped, and its set goes with them.
void testGaps() {
    Rig rig;
    const auto local = rig.add("Local", "{local}");
    const auto session = rig.open();
    session->setText("x");
    local->sinks.back()->page(jl_kind_track, nullptr, 0, 3);
    local->sinks.back()->done(jl_source_ok, "");
    g_log.clear();
    const TrackSet set;
    session->returnPressed(outcome());
    local->resolves.back()->resolved(jl_source_ok, Paths({"/a", "", "/b"}), nullptr, {&set, 1});
    expect({"Local resolve x", "show 2 x", "outcome 0 "}, "the ones there are");
    rig.settings->setInt("foo_simplaylist_mac.search_engine", 0);  // else the Browser holds it
    session->returnPressed(outcome());
    local->resolves.back()->resolved(jl_source_ok, Paths({"/a", "/b"}), nullptr, {&set, 1});
    expect({"Local resolve x", "show 2 x hashed", "outcome 0 "}, "a list with none missing keeps its set");
}

HostNavigation album(bool &visible) {
    HostNavigation ask;
    ask.key = "k";
    ask.label = "Album";
    ask.location = "/a";
    ask.browserVisible = [&visible] { return visible; };
    ask.askForPage = [] { g_log.push_back("page"); };
    return ask;
}
void testNavigation() {
    Rig rig;
    const auto local = rig.add("Local", "{local}");
    local->facts.resolveDeadline = 1000;
    rig.around.stale = true;
    const auto session = rig.open();
    bool visible = false;
    const auto landed = [](ShowOutcome how, std::optional<size_t>, const std::string &said) { outcome()(how, said); };
    session->navigate(album(visible), landed);
    rig.wait(600);
    local->resolved({});
    rig.wait(399);
    expect({"Local resolve k", "Local resolve k rebuilt"}, "asked again on a new corpus");
    rig.wait(1);
    expect({"Local resolve cancelled", "outcome 3 "}, "within the first one's deadline");

    rig.around.stale = false;
    local->reason = "Slow";
    session->navigate(album(visible), landed);
    expect({"changed", "Local resolve k"}, "a state read anew is told");
    rig.wait(999);
    local->resolved({"/a"});
    expect({"page"}, "the page is asked for");
    visible = true;
    rig.wait(1);
    expect({"show 1 Album", "outcome 0 "}, "and waited for, the deadline or not");

    visible = false;
    int made = 0;  // the host never looks into a track
    rig.around.track = TrackHandle(reinterpret_cast<metadb_handle *>(&made), [](metadb_handle *) {});
    const std::weak_ptr<metadb_handle> track = rig.around.track;
    session->navigate(album(visible), landed);
    rig.around.track.reset();
    CHECK(!track.expired(), "a navigation holds the track it comes from");
    local->resolved({"/a"});
    rig.host.stopForQuit();
    CHECK(track.expired(), "till the quit, though its session goes on");
    expect({"Local resolve k", "page", "stopped"}, "the quit comes first");
    rig.wait(2000);
    expect({}, "and nothing is shown");
    rig.around.sources.clear();
    const std::weak_ptr<Source> source = local;
    CHECK(source.use_count() == 1, "the source is let go of");
    CHECK(rig.host.providers().size() == 1 && !rig.host.playsSingly(0), "and not asked again");
}

// The settings by their stored keys.
void testSettings() {
    Rig rig;
    const auto local = rig.add("Local", "{local}");
    rig.settings->setInt("foo_simplaylist_mac.search_split_local", 1);
    auto session = rig.open();
    CHECK(session->splitLocal() && session->sourceCount() == 2, "the split");
    session->setText("x");
    session->returnPressed(outcome());
    local->resolved({"/a"}, 1);
    g_log.clear();
    session->returnPressed(outcome());
    rig.wait(0);
    expect({"outcome 1 "}, "held");
    rig.settings->setInt("foo_simplaylist_mac.search_engine", 0);
    session->returnPressed(outcome());
    expect({"Local resolve x"}, "another engine's result is another Show");
    session.reset();
    expect({"Local resolve cancelled", "Local search cancelled", "Local search cancelled", "let go"}, "the last session's end");
}

}  // namespace

int main() {
    testListing();
    testSearchDeadline();
    testLongSearch();
    testPolling();
    testResolveDeadline();
    testOneShow();
    testSettleCeiling();
    testBrowserWentBack();
    testGaps();
    testNavigation();
    testSettings();
    TEST_MAIN_END();
}
