//
//  IntakeWatcherTests.cpp
//  foo_jl_intake
//
//  IntakeWatcher with streams and a time of the test's own: which events make
//  a batch and when, how one stream replaces another, a stream that doesn't
//  start, the sink, and stop(). The Mac's IntakeWatcherTests runs it with
//  real FSEvents.
//

#include "intake/IntakeWatcher.h"

#include "common/tests/Fakes.h"
#include "intake/IntakeLog.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;
using Texts = std::vector<std::string>;

namespace {

const std::string kLane = "com.foobar2000.intake.watch";
Texts g_log;

struct Streams final : WatchStreams {
    struct Started {
        Texts paths;
        WatchEventId since;
        double latency;
        std::function<void(std::vector<WatchEvent>)> onEvents;
        int flushes = 0;
        bool alive = true;
    };
    struct Stream final : WatchStream {
        Streams &all;
        size_t index;
        Stream(Streams &a, size_t i) : all(a), index(i) {}
        ~Stream() override { all.started[index].alive = false; all.steps.push_back("end " + std::to_string(index)); }
        void flush() override { all.started[index].flushes++; all.steps.push_back("flush " + std::to_string(index)); }
    };
    std::vector<Started> started;
    Texts steps;
    std::string failure;

    std::unique_ptr<WatchStream> start(const Texts &paths, WatchEventId since, double latencySeconds,
                                       std::function<void(std::vector<WatchEvent>)> onEvents, std::string &error) override {
        error = failure;
        if (!failure.empty()) return nullptr;
        steps.push_back("start " + std::to_string(started.size()));
        started.push_back({paths, since, latencySeconds, std::move(onEvents)});
        return std::make_unique<Stream>(*this, started.size() - 1);
    }
    int alive() const { return static_cast<int>(std::ranges::count_if(started, [](const Started &s) { return s.alive; })); }
};

struct Watch {
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    std::shared_ptr<Streams> streams = std::make_shared<Streams>();
    std::vector<WatchBatch> batches;
    std::vector<std::vector<std::string>> sunk;
    std::unique_ptr<IntakeWatcher> w;

    explicit Watch(jl::path::Style style = kPosix, bool sink = false, IntakeWatcher::Handler handler = {}) {
        g_log.clear();
        setLogBackend([](LogLevel, const char *line) { g_log.push_back(std::string(line).substr(9)); });
        setLogLevel(LogLevel::Debug);
        WatchHost host;
        host.executor = executor;
        host.streams = streams;
        host.now = [e = executor.get()] {
            return DebounceWindow::TimePoint(std::chrono::duration_cast<DebounceWindow::Duration>(e->clock().awake()));
        };
        host.style = style;
        if (!handler) handler = [this](WatchBatch b) { batches.push_back(std::move(b)); };
        IntakeWatcher::EventSink sunkEvents;
        if (sink) {
            sunkEvents = [this](const std::vector<AutoScanEvent> &events) {
                sunk.emplace_back();
                for (const AutoScanEvent &e : events) {
                    sunk.back().push_back(std::string(e.path) + " " + std::to_string(e.flags) + " " + std::to_string(e.id));
                }
            };
        }
        w = std::make_unique<IntakeWatcher>(host, std::move(handler), WatcherOptions(), std::move(sunkEvents));
    }
    ~Watch() {
        w.reset();
        executor->runAll();
        setLogBackend(nullptr);
        setLogLevel(LogLevel::Info);
    }
    void run() { executor->runAll(); }
    void after(int ms) {
        executor->advance(jl::Millis(ms));
        run();
    }
    void set(Texts paths, WatchEventId since = kWatchSinceNow) {
        w->setPaths(std::move(paths), since);
        run();
    }
    void send(std::vector<WatchEvent> events, size_t stream = SIZE_MAX) {
        streams->started.at(stream == SIZE_MAX ? streams->started.size() - 1 : stream).onEvents(std::move(events));
        run();
    }
    void touch(const std::string &path) { send({{path, fsevent::kItemModified | fsevent::kItemIsFile, 1}}); }
};

bool logged(const std::string &line) { return std::ranges::find(g_log, line) != g_log.end(); }

} // anonymous namespace

TEST(whenABatchGoesOut) {
    g_context = "quiet";
    Watch t;
    t.set({"/m/income"});
    t.touch("/m/income/A/.intake.json");
    t.after(999);
    CHECK_EQ(t.batches.size(), 0u, "not before a second has passed");
    t.after(1);
    CHECK_EQ(t.batches.size(), 1u, "then at once");
    CHECK(t.batches.at(0).directories == Texts{"/m/income/A"} && !t.batches[0].rescan, "the folder");
    t.after(10000);
    CHECK_EQ(t.batches.size(), 1u, "nothing polls");

    g_context = "extended";
    t.touch("/m/income/A/.intake.json");
    for (int i = 0; i < 3; i++) {
        t.after(900);
        t.touch("/m/income/B/.intake.b1.json");
    }
    CHECK_EQ(t.batches.size(), 1u, "each event puts it off");
    t.after(299);
    CHECK_EQ(t.batches.size(), 1u, "until 3 s after the first");
    t.after(1);
    CHECK_EQ(t.batches.size(), 2u, "then it goes out all the same");
    CHECK(t.batches.back().directories == (Texts{"/m/income/A", "/m/income/B"}), "each folder once");
    CHECK_EQ(t.w->stats().batchesDelivered, 2u, "counted");
}

TEST(whichEventsCount) {
    Watch t;
    t.set({"/m"}, 77);
    CHECK_EQ(t.streams->started.at(0).since, 77u, "from the id given");
    CHECK_EQ(t.streams->started.at(0).latency, 0.5, "the latency");
    CHECK(logged("watching 1 folder(s) for sidecar changes") && logged("watch: /m (replaying since event 77)"), "said");
    const auto batchOf = [&](std::vector<WatchEvent> events) {
        t.batches.clear();
        t.send(std::move(events));
        t.after(3000);
        return t.batches.empty() ? WatchBatch() : t.batches.front();
    };
    using namespace fsevent;
    g_context = "none";
    CHECK(batchOf({{"/m/A/01.flac", kItemCreated | kItemIsFile, 1}, {"/m/A/.intake-hint.json", kItemModified, 2},
                   {"/m/A", kItemCreated | kItemIsDir, 3}, {"", kItemModified, 4}, {"", kItemRenamed | kItemIsDir, 5}}).empty(),
          "audio, other files, a new folder, no path");
    g_context = "history";
    CHECK(batchOf({{"/m/.intake.json", kHistoryDone, 1}}).empty(), "the end of a replay is no change");
    CHECK_EQ(t.w->stats().historyDone, 1u, "but counted");
    CHECK(logged("watch: replay done"), "and said");
    g_context = "folders";
    CHECK(batchOf({{"/m/A/", kItemRenamed | kItemIsDir, 1}, {"/m/B", kItemRemoved | kItemIsDir, 2}}).directories ==
              (Texts{"/m/A", "/m/B"}),
          "moved and removed folders themselves");
    CHECK(batchOf({{"/m/A/01.flac", kItemRenamed | kItemIsFile, 1}}).empty(), "a renamed file is not one");
    g_context = "rescan";
    for (const uint32_t flag : {kMustScanSubDirs, kUserDropped, kKernelDropped, kMount, kUnmount}) {
        const WatchBatch b = batchOf({{"/m/A/.intake.json", flag, 1}});
        CHECK(b.rescan && b.directories.empty(), "all of it");
    }
}

TEST(oneStreamReplacesAnother) {
    g_context = "replace";
    Watch t;
    t.set({"/m/b", "/m/a", "/m/b"}, 5);
    CHECK(t.streams->started.at(0).paths == (Texts{"/m/a", "/m/b"}), "sorted, each once");
    t.set({"/m/a", "/m/b"}, 9);
    CHECK_EQ(t.streams->started.size(), 1u, "the same set keeps its stream");
    t.set({"/m/a"}, 9);
    CHECK(t.streams->steps == (Texts{"start 0", "start 1", "flush 0"}), "the new one runs before the old one lets go");
    CHECK(t.w->stats().sinceEventId == 9 && t.w->stats().paths == Texts{"/m/a"} && t.w->stats().streamStarts == 2, "stats");
    t.send({{"/m/b/A/.intake.json", fsevent::kItemModified, 1}}, 0);
    t.after(999);
    CHECK_EQ(t.streams->alive(), 2, "the old one has latency + 0.5 s");
    t.after(1);
    CHECK_EQ(t.streams->alive(), 1, "then it ends");
    CHECK(t.batches.size() == 1 && t.batches[0].directories == Texts{"/m/b/A"}, "what it still sent counts");

    g_context = "restart";
    t.w->restart(12);
    t.run();
    CHECK(t.streams->started.size() == 3 && t.streams->started[2].paths == Texts{"/m/a"} && t.streams->started[2].since == 12,
          "the same folders");
    t.set({});
    CHECK(logged("watch: no folders, no stream") && !t.w->stats().streamRunning, "none");
    t.after(1000);
    CHECK_EQ(t.streams->alive(), 0, "no stream for no folders");
    t.w->restart();
    t.run();
    CHECK_EQ(t.streams->started.size(), 3u, "nor by a restart");
}

TEST(aStreamThatDoesNotStart) {
    g_context = "failure";
    Watch t;
    t.streams->failure = "could not create the FSEvents stream";
    t.set({"/m/a", "/m/b"});
    CHECK_EQ(g_log.back(), "could not create the FSEvents stream for 2 folder(s); sidecar changes need Refresh until "
                           "the next watch change", "said");
    CHECK(t.w->stats().streamStartFailures == 1 && t.w->stats().streamStarts == 0 && !t.w->stats().streamRunning, "stats");
    t.streams->failure.clear();
    t.set({"/m/a", "/m/b"});
    CHECK(t.w->stats().streamRunning && t.streams->alive() == 1, "the same set tries again");
}

TEST(theSink) {
    g_context = "sink";
    Watch t(kPosix, true);
    t.set({"/m"});
    t.send({{"/m/A/01.flac", 256, 10}, {"", 16, 11}});
    CHECK(t.sunk.size() == 1 && t.sunk[0] == (Texts{"/m/A/01.flac 256 10", " 16 11"}), "every event, as it came");
    t.after(3000);
    CHECK(t.batches.empty(), "no batch for them");
}

// A system that keeps no history: the gap before the stream costs one load, and no scan.
TEST(aStreamWithoutHistory) {
    g_context = "no-history";
    Watch t(kPosix, true);
    t.set({"/m"}, 77);
    t.send({{"", kNoHistoryFlags, 78}});
    t.after(1000);
    CHECK(t.batches.size() == 1 && t.batches[0].rescan && t.batches[0].directories.empty(), "everything is read again");
    CHECK(t.sunk.size() == 1, "the auto-scan sees it");
    AutoScanIncome income;
    income.name = "dump";
    income.path = income.fsPath = income.fsKey = "/m/income";
    const AutoScanMute mute{5, {"/m/income/A"}, 70, 77};
    const AutoScanHits hits = autoScanHits({{"", kNoHistoryFlags, 78}}, {income}, {mute}, kPosix);
    CHECK(hits.incomes.empty() && hits.paths.empty(), "as no arrival");
    CHECK(hits.passedMutes == std::vector<uint64_t>{5}, "its id counts all the same");
    CHECK_EQ(autoScanHits({{"", fsevent::kMustScanSubDirs, 78}}, {income}, {}, kPosix).incomes.size(), 1u, "unlike lost events");
}

TEST(stopping) {
    g_context = "stop";
    {
        Watch t(kPosix, true);
        t.set({"/m"});
        t.touch("/m/A/.intake.json");
        const auto late = t.streams->started[0].onEvents;
        t.w->stop();
        CHECK_EQ(t.streams->alive(), 0, "the stream has ended when stop() returns");
        late({{"/m/A/.intake.json", fsevent::kItemModified, 1}});
        t.set({"/m/other"});
        t.w->restart();
        t.after(5000);
        CHECK(t.batches.empty() && t.sunk.size() == 1 && t.streams->started.size() == 1, "nothing happens after it");
        t.w->stop();
        t.w.reset();
        late({{"/m/A/.intake.json", fsevent::kItemModified, 1}});
        t.run();
        CHECK(t.batches.empty(), "nor without the watcher");
    }
    g_context = "stop-stuck";
    {
        Watch t;
        t.set({"/m"});
        t.executor->stallLane(kLane, true);
        const jl::MonoTime before = t.executor->clock().awake();
        t.w->stop();
        CHECK(t.executor->clock().awake() - before == jl::Millis(250), "a quarter of a second");
        CHECK_EQ(g_log.back(), "watch: the stream is still being set up; it is released as soon as that ends", "it doesn't wait for ever");
        CHECK_EQ(t.streams->alive(), 1, "not yet");
        t.executor->stallLane(kLane, false);
        t.run();
        CHECK_EQ(t.streams->alive(), 0, "when the lane is free");
    }
    g_context = "stop-inside";
    {
        IntakeWatcher *self = nullptr;
        int calls = 0;
        bool gone = false;
        Watch t(kPosix, false, [&self, &calls, &gone, own = std::make_shared<int>(2)](WatchBatch) {
            const std::weak_ptr<int> mine = own;
            int *const count = &calls;
            bool *const goneAt = &gone;
            self->stop();
            // Recorded as it is: stop() destroys the handler that calls it, captures and all.
            *goneAt = mine.expired();
            ++*count;
        });
        self = t.w.get();
        t.set({"/m"});
        t.touch("/m/A/.intake.json");
        t.after(1000);
        CHECK(calls == 1 && gone, "the handler may stop its watcher");
        CHECK(!logged("watch: the stream is still being set up; it is released as soon as that ends"), "without a wait");
        CHECK_EQ(t.streams->alive(), 0, "the stream ends right after");
    }
}

TEST(windowsPaths) {
    g_context = "windows";
    Watch t(kWindows);
    t.set({"D:\\Income", "\\\\nas\\music"});
    t.touch("D:\\Income\\A\\.intake.a1.json");
    t.send({{"\\\\nas\\music\\B", fsevent::kItemRemoved | fsevent::kItemIsDir, 2}});
    t.after(1000);
    CHECK(t.batches.size() == 1 && t.batches[0].directories == (Texts{"D:\\Income\\A", "\\\\nas\\music\\B"}), "drive and share");
}
