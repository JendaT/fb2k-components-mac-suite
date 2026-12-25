//
//  LayoutJobsTests.cpp
//  foo_simplaylist_mac
//
//  Detection's jobs and lookups with their lanes and main run by hand: the order of what the callbacks noted and an answer,
//  which job still counts at each point, who holds the tracks and a place in the gate then, and a quit in between.
//

#include "TestHarness.h"
#include "common/tests/Fakes.h"
#include "simplaylist/LayoutJobs.h"

#include <stdexcept>

using namespace jl::simplaylist;

namespace {

constexpr char kLane[] = "foo_simplaylist.detection";
constexpr char kFindLane[] = "foo_simplaylist.changed_tracks";

struct Tracks final : TrackList {
    size_t count() const override { return 10; }
    uint64_t locationHash(size_t) const override { return 0; }
    uint64_t identity(size_t) const override { return 0; }
};
struct Changed final : ChangedTracks {
    bool throws = false;
    size_t count() const override { return 1; }
    std::vector<IndexRange> positionsIn(const TrackList &) const override {
        if (throws) throw std::runtime_error("no");
        return {{3, 5}};
    }
};

struct Box {
    jl::ManualExecutor executor;
    jl::ShutdownGate gate;
    QuitGateOf<jl::ShutdownGate> quit{gate};
    BuildActivity activity;
    std::vector<std::string> events;
    int readsAlive = 0;
    std::function<void()> beforeRead, whileReading, whileFlushing;
    bool readsThrow = false;
    std::unique_ptr<LayoutJobs> jobs;

    struct Reading final : LayoutJobs::Read {
        Box &box;
        std::string name;
        Reading(Box &b, std::string n) : box(b), name(std::move(n)) { box.readsAlive++; }
        ~Reading() override { box.readsAlive--; }
        GroupLayoutPtr run(const Cancelled &cancelled) override {
            box.events.push_back("read " + name);
            if (box.whileReading) box.whileReading();
            if (box.readsThrow) throw std::runtime_error("no");
            if (cancelled()) return nullptr;
            auto layout = std::make_shared<GroupLayout>();
            layout->specKey = name;
            return layout;
        }
    };

    Box() {
        LayoutJobs::Host host{executor, quit, activity,
                              [this] { return std::chrono::duration<double>(executor.clock().awake()).count(); },
                              [this](LayoutDetector::Job job) -> std::unique_ptr<LayoutJobs::Read> {
                                  return std::make_unique<Reading>(*this, job.spec.headerPattern);
                              },
                              [this](const char *what, const std::function<void()> &body) {
                                  try {
                                      body();
                                      return true;
                                  } catch (const std::exception &) {
                                      events.push_back(std::string("threw: ") + what);
                                      return false;
                                  }
                              },
                              [this] {
                                  events.push_back("flush");
                                  if (whileFlushing) whileFlushing();
                              },
                              [this](const Cancelled &cancelled) {
                                  if (!beforeRead) return;
                                  events.push_back(cancelled() ? "before, cancelled" : "before");
                                  beforeRead();
                              }};
        jobs = std::make_unique<LayoutJobs>(std::move(host));
    }
    void ask(const std::string &name, LayoutDetector::Path path = LayoutDetector::Path::Continuation) {
        LayoutDetector::Job job;
        job.path = path;
        job.spec.headerPattern = name;
        jobs->detectAsync(std::move(job), [this](GroupLayoutPtr layout) { events.push_back("done " + layout->specKey); },
                          [this, name] { events.push_back("failed " + name); });
    }
    void find(bool throws = false) {
        auto changed = std::make_shared<Changed>();
        changed->throws = throws;
        jobs->findTracksAsync(std::make_shared<Tracks>(), std::move(changed),
                              [this](std::vector<IndexRange> positions) {
                                  events.push_back(positions == std::vector<IndexRange>{{3, 5}} ? "found" : "found wrong");
                              },
                              [this] { events.push_back("not found"); });
    }
    size_t inside() { return gate.waitForDrain(jl::Millis(0)); }
    void expect(const std::vector<std::string> &want, const char *what) {
        CHECK(events == want, what);
        if (events != want) for (const std::string &event : events) printf("  %s\n", event.c_str());
        events.clear();
    }
};

}  // namespace

int main() {
    {
        g_context = "an answer";
        Box box;
        box.ask("a");
        CHECK(box.events.empty() && box.readsAlive == 1 && box.inside() == 1 && box.activity.jobs() == 1, "it's asked for, with its place");
        box.executor.runLane(kLane);
        box.expect({"read a"}, "read on the lane");
        CHECK(box.readsAlive == 0 && box.inside() == 0 && box.activity.jobs() == 0, "nothing of it is on its way to main");
        box.executor.runMain();
        box.expect({"flush", "done a"}, "what the callbacks noted goes first");
        box.find();
        CHECK_EQ(box.inside(), 1, "a lookup has a place too");
        box.executor.runLane(kFindLane);
        CHECK_EQ(box.inside(), 0, "until it's read");
        box.jobs->cancelAll();
        box.executor.runMain();
        box.expect({"flush", "found"}, "and no cancel stops it");
    }
    {
        g_context = "which job counts";
        Box box;
        box.ask("a");
        box.ask("b");
        box.executor.runAll();
        box.expect({"read b", "flush", "done b"}, "the last one asked");
        box.ask("a");
        box.whileReading = [&] { box.jobs->cancelAll(); };
        box.executor.runAll();
        box.expect({"read a"}, "cancelled while it read");
        box.whileReading = nullptr;
        box.ask("a");
        box.executor.runLane(kLane);
        box.jobs->cancelAll();
        box.executor.runMain();
        box.expect({"read a"}, "cancelled on its way to main: no flush");
        box.whileFlushing = [&] { box.jobs->cancelAll(); };
        box.ask("a");
        box.executor.runAll();
        box.expect({"read a", "flush"}, "cancelled by the flush");
        CHECK_EQ(box.activity.jobs(), 0, "no job is out");
    }
    {
        g_context = "before a read";
        Box box;
        box.beforeRead = [] {};
        box.ask("a");
        box.executor.runAll();
        box.expect({"before", "read a", "flush", "done a"}, "it's called on the lane");
        box.beforeRead = [&] { box.jobs->cancelAll(); };
        box.ask("a");
        box.executor.runAll();
        box.expect({"before"}, "cancelled there: no read");
        box.ask("a");
        box.jobs->cancelAll();
        box.executor.runAll();
        box.expect({}, "cancelled earlier: not called");
    }
    {
        g_context = "a read that throws";
        Box box;
        box.readsThrow = true;
        box.ask("a", LayoutDetector::Path::Validation);
        box.executor.runAll();
        box.expect({"read a", "threw: Group validation", "flush", "failed a"}, "says so, the flush first");
        box.ask("a", LayoutDetector::Path::Span);
        box.executor.runLane(kLane);
        box.jobs->cancelAll();
        box.executor.runMain();
        box.expect({"read a", "threw: Group detection span"}, "but not once cancelled");
        box.whileFlushing = [&] { box.jobs->cancelAll(); };
        box.ask("a");
        box.executor.runAll();
        box.expect({"read a", "threw: Group detection continuation", "flush"}, "nor when the flush does it");
        box.whileFlushing = nullptr;
        box.find(true);
        box.executor.runAll();
        box.expect({"threw: Changed tracks", "flush", "not found"}, "a lookup as well");
    }
    {
        g_context = "a quit";
        Box box;
        box.ask("queued");
        box.find();
        CHECK_EQ(box.inside(), 2, "a quit's wait covers what's queued");
        box.gate.beginShutdown();
        box.executor.runAll();
        CHECK(box.inside() == 0 && box.readsAlive == 0, "which lets go without a read");
        box.expect({}, "and says nothing");
        box.ask("late");
        box.find();
        box.executor.runAll();
        box.expect({}, "nothing starts any more");
        CHECK_EQ(box.activity.jobs(), 0, "no job is out");
    }
    {
        g_context = "a quit while it reads";
        Box box;
        box.whileReading = [&] { box.gate.beginShutdown(); };
        box.ask("a");
        box.executor.runAll();
        box.expect({"read a"}, "no answer");
    }
    {
        g_context = "a quit with answers on their way to main";
        Box box;
        box.ask("a");
        box.find();
        box.executor.runLane(kLane);
        box.executor.runLane(kFindLane);
        box.gate.beginShutdown();
        box.executor.runAll();
        box.expect({"read a"}, "no answer, no flush");
    }
    {
        g_context = "the panel goes first";
        Box box;
        box.ask("a");
        box.jobs->cancelAll();
        box.jobs.reset();
        box.executor.runAll();
        CHECK(box.events.empty() && box.readsAlive == 0 && box.inside() == 0, "its job ends by itself");
    }
    TEST_MAIN_END();
}
