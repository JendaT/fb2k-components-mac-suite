//
//  StatusFlowTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for StatusFlow on a clock of the test's. Tests/StatusHostTests.mm of the component runs the same with real
//  queues, providers and panels.
//

#include "simplaylist/StatusFlow.h"
#include "TestHarness.h"
#include "common/tests/Fakes.h"

using namespace jl::simplaylist;
using Log = std::vector<std::string>;

namespace {

Log g_log;

struct Providers final : StatusProviders {
    std::vector<std::string> lines;  // one a provider; empty for nothing to show
    int reads = 0, taken = 0;
    std::function<void()> changed;

    size_t find(std::function<void()> told) override {
        changed = std::move(told);
        return lines.size();
    }
    bool line(size_t index, status::Line &out) override {
        reads++;
        out.text = lines.at(index);
        return !out.text.empty();
    }
    std::vector<status::Item> items(size_t index) override { return std::vector<status::Item>(index + 1); }
    void takeBack() override { taken++; }
    void forget() override { takeBack(); }
    bool guarded(const char *what, const std::function<void()> &body) override {
        g_log.push_back(what);
        body();
        return true;
    }
};

struct Panels final : StatusPanels {
    std::vector<status::PanelFacts> all;
    status::PanelId pill = status::kNoPanel;
    int64_t interval = status::Coalescer::kIntervalMs;

    std::vector<status::PanelFacts> facts() override { return all; }
    bool anyDrawn() override {
        for (const auto &panel : all) if (panel.drawOrder) return true;
        return false;
    }
    bool has(status::PanelId panel) override {
        for (const auto &one : all) if (one.drawOrder == panel) return true;
        return false;
    }
    status::PanelId pillPanel() override { return pill; }
    void closePopover() override { g_log.push_back("close"); }
    void hidePill() override { g_log.push_back("hide " + std::to_string(pill)); }
    void showLine(status::PanelId panel, const status::Line &line, bool stale) override {
        g_log.push_back("show " + std::to_string(panel) + " " + line.text + (stale ? " stale" : ""));
    }
    bool setPillPanel(status::PanelId panel, bool) override { return (pill = panel) != status::kNoPanel; }
    void setItems(const std::vector<status::Item> &items) override { g_log.push_back("items " + std::to_string(items.size())); }
    void found(size_t providers) override { g_log.push_back("found " + std::to_string(providers)); }
    int64_t readIntervalMs() override { return interval; }
    void stop() override { g_log.push_back("stop"); }
};

struct Rig {
    Providers providers;
    Panels panels;
    std::shared_ptr<jl::ManualClock> clock = std::make_shared<jl::ManualClock>();
    jl::ManualExecutor executor{clock};
    jl::ShutdownGate gate;
    QuitGateOf<jl::ShutdownGate> quitGate{gate};
    StatusFlow flow{providers, panels, executor, *clock, quitGate};

    explicit Rig(std::vector<std::string> lines) { providers.lines = std::move(lines), g_log.clear(); }
    void addPanel(status::PanelId id) { panels.all.push_back({.drawOrder = id, .visible = true, .followsActive = true}); }
    void expect(const Log &want, const char *what) {
        CHECK(g_log == want, what);
        if (g_log != want) for (const std::string &line : g_log) printf("  %s\n", line.c_str());
        g_log.clear();
    }
    void wait(int ms) { executor.advance(jl::Millis(ms)); }
};

void testFirstDraw() {
    g_context = "the first draw";
    Rig none({});
    CHECK(none.flow.wantsFirstDraw() && !none.flow.wantsFirstDraw(), "one hop at a time");
    none.flow.panelDrew(true);
    CHECK(none.flow.wantsFirstDraw(), "no panel drawn: the next one's turn");
    none.addPanel(1);
    none.flow.panelDrew(true);
    none.expect({"found 0"}, "none there");
    none.flow.queuePanelsChanged();
    none.flow.panelsChanged();
    none.providers.changed();
    none.wait(1000);
    none.expect({"Status change"}, "nothing more is done");
    const StatusFlow::Counts counts = none.flow.counts();
    CHECK(counts.looked && counts.providers == 0 && counts.panelHops == 0 && counts.firstDrawHops == 2 && counts.reads == 0,
          "and the counts say so");
    CHECK(!none.flow.wantsFirstDraw(), "no draw is heard again");

    Rig some({"", "b"});
    some.addPanel(1);
    CHECK(some.flow.wantsFirstDraw(), "a hop");
    some.flow.panelDrew(false);
    some.expect({"found 2", "hide 0", "hide 0", "show 1 b"}, "the first look reads whichever panel's hop it was");
    some.flow.panelDrew(false);
    some.wait(1000);
    some.expect({}, "later one that isn't registered changes nothing");
}

void testInterval() {
    g_context = "the interval";
    Rig rig({"a"});
    rig.addPanel(1);
    rig.flow.panelDrew(true);
    CHECK_EQ(rig.providers.reads, 1, "read at once");
    g_log.clear();
    rig.wait(100);
    for (int i = 0; i < 5; i++) rig.providers.changed();
    rig.executor.runMain();
    rig.expect({"Status change"}, "one turn for five calls");
    rig.providers.changed();
    rig.wait(149);
    CHECK_EQ(rig.providers.reads, 1, "not before the interval is over");
    rig.wait(1);
    CHECK_EQ(rig.providers.reads, 2, "then once");
    rig.wait(1000);
    CHECK_EQ(rig.providers.reads, 2, "and no more");
    rig.providers.changed();
    rig.executor.runMain();
    CHECK_EQ(rig.providers.reads, 3, "after a quiet one at once");
    // The clock that says when the interval is over goes on in sleep.
    rig.clock->sleep(std::chrono::milliseconds(250));
    rig.providers.changed();
    rig.executor.runMain();
    CHECK_EQ(rig.providers.reads, 4, "asleep counts");

    Rig every({"a"});
    every.panels.interval = 0;
    every.addPanel(1);
    every.flow.panelDrew(true);
    for (int i = 0; i < 3; i++) every.providers.changed(), every.executor.runMain();
    CHECK_EQ(every.providers.reads, 4, "with no interval each change is read");
}

void testPopover() {
    g_context = "the popover";
    Rig rig({"a", "b"});
    rig.addPanel(1);
    rig.flow.panelDrew(true);
    g_log.clear();
    rig.flow.pillWillOpen(2);
    rig.flow.pillWillOpen(status::kNoPanel);
    rig.expect({}, "only the pill's own");
    rig.flow.pillWillOpen(1);
    rig.expect({"items 1"}, "the first provider's");
    rig.wait(300);
    rig.providers.lines[0] = "";
    rig.providers.changed();
    rig.executor.runMain();
    rig.expect({"Status change", "show 1 a stale", "items 1"}, "it stays with that provider");
    rig.panels.all[0].visible = false;
    rig.flow.pillPanelGone(1);
    rig.expect({"close", "hide 1"}, "its panel goes");
    CHECK_EQ(rig.flow.counts().panelHops, 1, "the rule waits a hop");
    rig.panels.all[0].visible = true;
    rig.wait(300);
    rig.expect({"Status panels changed", "hide 0", "show 1 a stale", "Status read", "show 1 b"}, "and is read again");
    const uint64_t reads = rig.flow.counts().reads;
    rig.flow.pillDidClose();
    CHECK_EQ(rig.flow.counts().reads, reads, "a popover that wasn't open closes nothing");
    CHECK_EQ(rig.flow.counts().itemReads, 2, "items are read while it's open alone");
}

void testStop() {
    g_context = "the stop";
    Rig rig({"a"});
    rig.addPanel(1);
    rig.flow.panelDrew(true);
    rig.providers.changed();
    rig.executor.runMain();
    rig.providers.changed();
    rig.flow.queuePanelsChanged();
    g_log.clear();
    rig.flow.stopForQuit();
    rig.expect({"stop"}, "the panels' part");
    CHECK_EQ(rig.providers.taken, 1, "and the providers'");
    rig.providers.changed();
    rig.flow.panelDrew(true);
    rig.flow.pillWillOpen(1);
    rig.flow.pillPanelGone(1);
    rig.wait(1000);
    rig.expect({"Status panels changed"}, "what was queued finds it stopped");
    CHECK(rig.providers.reads == 1 && !rig.flow.wantsFirstDraw(), "no read, no draw");
    const StatusFlow::Counts counts = rig.flow.counts();
    CHECK(counts.stopped && counts.stops == 1 && counts.providers == 0, "the counts");

    Rig gate({"a"});
    gate.addPanel(1);
    gate.flow.panelDrew(true);
    gate.providers.changed();
    gate.gate.beginShutdown();
    gate.wait(1000);
    CHECK_EQ(gate.providers.reads, 1, "the gate alone does it too");
}

}  // namespace

int main() {
    testFirstDraw();
    testInterval();
    testPopover();
    testStop();
    TEST_MAIN_END();
}
