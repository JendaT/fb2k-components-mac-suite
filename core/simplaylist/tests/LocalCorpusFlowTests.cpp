//
//  LocalCorpusFlowTests.cpp
//  foo_simplaylist_mac
//
//  Local's corpus life (LocalCorpusFlow.h) over work that a case finishes by hand: when a Build is made and with which
//  engines, which one a job gets, what waits, a rebuild's take-over, failures, an engine change, the release and the quit.
//

#include "simplaylist/LocalCorpusFlow.h"

#include "TestHarness.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::simplaylist;
using namespace jl::simplaylist::search;

namespace {

struct FakeBuild final : LocalBuild {
    bool stopped = false;
    size_t tracks = 3;
    void abort() override { stopped = true; }
    bool aborted() const override { return stopped; }
    size_t trackCount() const override { return tracks; }
};
struct FakeJob final : LocalJob {
    std::string name;
    bool cancelled = false;
    bool aborted() const override { return cancelled; }
};

struct Work final : LocalCorpusWork {
    std::vector<std::string> log;
    std::vector<std::shared_ptr<LocalBuild>> builds;
    std::optional<std::string> refuse;   // buildIndex's answer
    bool facets = true;
    uint64_t lastId = 0;
    bool browsing = true;

    static std::string nameOf(LocalEngine engine) { return engine == LocalEngine::Own ? "own" : "core"; }
    void listen(bool on) override { log.push_back(on ? "listen" : "deaf"); }
    bool browsingOn() override { return browsing; }
    std::shared_ptr<LocalBuild> makeBuild() override {
        auto build = std::make_shared<FakeBuild>();
        build->id = ++lastId;
        builds.push_back(build);
        return build;
    }
    void takeSnapshot(std::shared_ptr<LocalBuild> build) override { log.push_back("take " + std::to_string(build->id)); }
    std::optional<std::string> buildIndex(std::shared_ptr<LocalBuild> build, LocalEngine engine) override {
        log.push_back(nameOf(engine) + " " + std::to_string(build->id));
        return refuse;
    }
    bool buildFacets(std::shared_ptr<LocalBuild> build) override {
        log.push_back("facets " + std::to_string(build->id));
        return facets;
    }
    void run(std::shared_ptr<LocalJob> job) override {
        log.push_back("run " + static_cast<FakeJob &>(*job).name + " on " + std::to_string(job->build->id));
    }
    void end(std::shared_ptr<LocalJob> job) override {
        log.push_back("end " + static_cast<FakeJob &>(*job).name + " " + std::to_string(static_cast<int>(job->status)) + " " + job->message);
    }
    void say(const std::string &line) override { log.push_back("say " + line); }
};

struct Bench {
    ManualClock clock;
    Work work;
    LocalCorpusFlow flow{work, clock};

    std::shared_ptr<FakeJob> place(const std::string &name, LocalEngine engine = LocalEngine::Own, uint64_t needs = 0) {
        auto job = std::make_shared<FakeJob>();
        job->name = name;
        job->engine = engine;
        job->needsChanges = needs;
        flow.place(job);
        return job;
    }
    std::shared_ptr<LocalBuild> last() const { return work.builds.back(); }
    void taken(bool ok = true) { flow.snapshotDone(last(), ok); }
    void built(LocalEngine engine = LocalEngine::Own, bool ok = true, const std::string &error = {}) { flow.indexDone(last(), engine, ok, error); }
    // A corpus with its own index, and an empty log.
    void ready() {
        place("first");
        taken();
        built();
        work.log.clear();
    }
    void expect(const std::vector<std::string> &want, const char *what) {
        CHECK(work.log == want, what);
        if (work.log != want) {
            for (const std::string &line : work.log) std::printf("    \"%s\"\n", line.c_str());
        }
        work.log.clear();
    }
};

void testFirst() {
    Bench b;
    b.flow.changed();
    CHECK(b.flow.changes() == 0 && !b.flow.stale() && !b.flow.knownEmpty(), "no corpus: nothing to change");
    b.place("a");
    b.place("b", LocalEngine::Core);
    b.expect({"listen", "take 1"}, "one snapshot for both");
    CHECK(b.flow.taking(*b.last()) && !b.flow.current(), "it is being taken");
    b.taken();
    b.expect({"core 1", "own 1"}, "with the engines asked for meanwhile");
    b.built(LocalEngine::Core);
    b.expect({"run b on 1"}, "each job once its engine is there");
    b.built();
    b.expect({"run a on 1"}, "the other");
    b.place("c");
    b.expect({"run c on 1"}, "then at once");
    CHECK(b.flow.builds() == 1 && !b.flow.taking(*b.last()), "one build");
}

void testSecondEngine() {
    Bench b;
    b.ready();
    b.place("syntax", LocalEngine::Core);
    b.place("again", LocalEngine::Core);
    b.expect({"core 1"}, "the other engine the first time a job needs it");
    b.built(LocalEngine::Core);
    b.expect({"run syntax on 1", "run again on 1"}, "in their order");
}

void testRebuild() {
    Bench b;
    b.ready();
    b.flow.changed();
    CHECK(b.flow.stale(), "changed since");
    b.clock.advance(Millis(1999));
    b.place("soon");
    b.expect({"run soon on 1"}, "not within the gap");
    b.clock.advance(Millis(1));
    b.place("later", LocalEngine::Core);
    b.expect({"listen", "take 2", "core 1"}, "from the gap on, with the engines there are and the job's");
    CHECK(b.flow.stale() && b.flow.current()->id == 1, "the old one serves");
    b.flow.indexDone(b.work.builds[0], LocalEngine::Core, true, "");
    b.expect({"run later on 1"}, "the job too");
    b.taken();
    b.expect({"core 2", "own 2"}, "both");
    b.place("during");
    b.expect({"run during on 1"}, "still the old one");
    b.built(LocalEngine::Core);
    CHECK(b.flow.current()->id == 1, "half of it");
    b.built();
    CHECK(b.flow.current()->id == 2 && !b.flow.next() && !b.flow.stale(), "it takes over");
}

// An engine the current one got after the rebuild began, and its table.
void testTakeOver() {
    Bench b;
    b.ready();
    b.flow.rebuild();
    b.flow.rebuild();
    b.taken();
    b.place("syntax", LocalEngine::Core);
    b.expect({"listen", "take 2", "own 2", "core 1"}, "one rebuild, with the engine there was");
    b.flow.current()->facetsKept = true;
    b.flow.indexDone(b.work.builds[0], LocalEngine::Core, true, "");
    b.expect({"core 2", "facets 2", "run syntax on 1"}, "what it needs more");
    b.built();
    b.built(LocalEngine::Core, false, "No room");
    CHECK(b.flow.current()->id == 1, "the table isn't made");
    b.flow.facetsDone(b.last());
    CHECK(b.flow.current()->id == 2 && b.flow.current()->facetsKept, "an engine it couldn't build is no reason to wait");
    b.expect({"say No room"}, "but said");
}

void testNeedsChanges() {
    Bench b;
    b.ready();
    b.flow.changed();
    b.place("now", LocalEngine::Own, b.flow.changes());
    b.expect({"listen", "take 2"}, "without the gap");
    b.flow.changed();
    b.place("newer", LocalEngine::Own, b.flow.changes());
    b.taken();
    b.built();
    b.expect({"own 2", "listen", "take 3", "run now on 2"}, "each on one that has its changes");
    b.taken();
    b.built();
    b.expect({"own 3", "run newer on 3"}, "the second");
    b.flow.changed();
    b.place("failed", LocalEngine::Own, b.flow.changes());
    b.taken(false);
    b.expect({"listen", "take 4", "run failed on 3"}, "a rebuild that failed: the current one serves");
}

// Browsing turned on or off: the role playlists come in or go out, and nothing tells of it.
void testBrowsing() {
    Bench b;
    b.flow.noteBrowsing();
    b.ready();
    CHECK(b.last()->rolesLeftOut, "on as it began");
    b.flow.noteBrowsing();
    CHECK(!b.flow.stale(), "the same");
    b.work.browsing = false;
    b.flow.noteBrowsing();
    CHECK(b.flow.stale(), "turned off: the corpus is from before");
    b.clock.advance(Millis(2000));
    b.place("off");
    b.expect({"listen", "take 2", "run off on 1"}, "read again");
    b.flow.noteBrowsing();
    CHECK(!b.last()->rolesLeftOut && b.flow.changes() == b.last()->changes, "the one being taken has it already");
    b.taken();
    b.flow.noteBrowsing();
    b.built();
    CHECK(b.flow.current()->id == 2 && !b.flow.stale(), "so has the one whose engines are built");
    b.work.log.clear();
    b.work.browsing = true;
    b.clock.advance(Millis(2000));
    b.place("on");
    b.expect({"listen", "take 3", "run on on 2"}, "a job sees it by itself");
}

void testFailures() {
    Bench b;
    b.place("a");
    b.taken(false);
    b.expect({"listen", "take 1", "end a 2 Local search couldn't read the library and playlists"}, "no snapshot");
    b.place("b");
    b.taken();
    b.built(LocalEngine::Own, false, "bad");
    b.expect({"listen", "take 2", "own 2", "end b 2 Local search couldn't build its index"}, "the own engine");
    b.place("c");
    b.expect({"end c 2 Local search couldn't build its index"}, "which isn't tried again");
    b.work.refuse = "No index";
    b.place("d", LocalEngine::Core);
    b.expect({"core 2", "end d 2 No index"}, "the core's, in its words, at once");
}

void testCancelled() {
    Bench b;
    const auto a = b.place("a");
    a->cancelled = true;
    b.place("b");
    b.taken();
    b.expect({"listen", "take 1", "own 1", "end a 1 "}, "it doesn't wait on");
    b.built();
    b.expect({"run b on 1"}, "the other does");

    b.flow.changed();
    b.place("now", LocalEngine::Own, b.flow.changes());
    b.flow.changed();
    const auto newer = b.place("newer", LocalEngine::Own, b.flow.changes());
    b.taken();
    newer->cancelled = true;
    b.built();
    b.expect({"listen", "take 2", "own 2", "run now on 2", "end newer 1 "}, "and no rebuild is started for it");
}

void testEngineSetting() {
    Bench b;
    b.flow.setEngine(LocalEngine::Own);
    b.ready();
    b.place("syntax", LocalEngine::Core);
    b.flow.setEngine(LocalEngine::Own);
    CHECK(b.flow.current() != nullptr, "the same again");
    b.flow.setEngine(LocalEngine::Core);
    CHECK(!b.flow.current() && b.last()->aborted(), "the corpus goes");
    b.place("new", LocalEngine::Core);
    b.expect({"core 1", "listen", "take 2"}, "and the next job builds afresh");
    b.flow.indexDone(b.work.builds[0], LocalEngine::Core, false, "aborted");
    b.expect({"end syntax 1 "}, "what waited for the dropped one ends cancelled, and nothing is said");
}

void testRelease() {
    Bench b;
    b.ready();
    b.flow.changed();
    b.place("now", LocalEngine::Own, b.flow.changes());
    b.flow.release();
    b.expect({"listen", "take 2", "deaf", "end now 2 Local search couldn't read the library and playlists"}, "what waited ends");
    CHECK(!b.flow.current() && b.work.builds[0]->aborted() && b.work.builds[1]->aborted() && !b.flow.stale(), "all of it goes");
    b.taken();
    CHECK(!b.flow.current(), "a late snapshot is nobody's");
    b.expect({}, "nothing more");
    b.place("next");
    b.expect({"listen", "take 3"}, "and the next job starts anew");
}

void testQuit() {
    Bench b;
    b.ready();
    b.place("waiting", LocalEngine::Core);
    b.flow.stopForQuit();
    b.expect({"core 1", "deaf"}, "it stops");
    b.flow.indexDone(b.work.builds[0], LocalEngine::Core, true, "");
    b.place("after");
    b.flow.rebuild();
    b.expect({}, "and does nothing from then on");
    CHECK(b.flow.quitting() && !b.flow.current(), "gone");
}

void testState() {
    const auto stateOf = [](bool loading, bool noIndex, bool empty) {
        std::string reason = "old";
        const jl_source_state state = localStateOf({loading, noIndex, empty}, reason);
        return std::to_string(static_cast<int>(state)) + " " + reason;
    };
    CHECK(stateOf(false, false, false) == std::to_string(jl_state_ready) + " ", "ready");
    CHECK(stateOf(true, true, true) == std::to_string(jl_state_loading) + " Library is loading\xE2\x80\xA6", "loading before all");
    CHECK(stateOf(false, true, true) == std::to_string(jl_state_needs_setup) + " foobar2000's search index isn't available", "no index");
    CHECK(stateOf(false, false, true) == std::to_string(jl_state_needs_setup) + " No Media Library folders", "nothing there");
    Bench b;
    b.place("a");
    static_cast<FakeBuild &>(*b.last()).tracks = 0;
    CHECK(!b.flow.knownEmpty(), "not before it is taken");
    b.taken();
    CHECK(b.flow.knownEmpty(), "then known");
    b.flow.changed();
    CHECK(!b.flow.knownEmpty(), "until something changes");
}

}  // namespace

int main() {
    testFirst();
    testSecondEngine();
    testRebuild();
    testTakeOver();
    testNeedsChanges();
    testBrowsing();
    testFailures();
    testCancelled();
    testEngineSetting();
    testRelease();
    testQuit();
    testState();
    TEST_MAIN_END();
}
