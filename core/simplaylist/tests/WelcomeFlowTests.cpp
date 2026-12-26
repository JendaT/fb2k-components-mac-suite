//
//  WelcomeFlowTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for WelcomeFlow on a clock of the test's.
//

#include "simplaylist/WelcomeFlow.h"
#include "TestHarness.h"
#include "common/tests/Fakes.h"
#include "simplaylist/ConfigKeys.h"

using namespace jl::simplaylist;
using Log = std::vector<std::string>;

namespace {

struct Host final : WelcomeFlow::Host {
    std::vector<WelcomePanel> all{WelcomePanel{}};
    Log log, notes;
    bool modal = false, refuses = false;

    std::vector<WelcomePanel> panels() override { return all; }
    bool appModal() override { return modal; }
    void beginOnPanel(size_t panel, const WelcomeValues &v) override {
        if (refuses) throw 1;
        log.push_back("sheet on " + std::to_string(panel) + " with " + std::to_string(v.style) + std::to_string(v.rowSize) +
                      std::to_string(v.tileSize));
    }
    void sheetGone() override { log.push_back("gone"); }
    void bringSheetToFront() override { log.push_back("front"); }
    void preview(const PreviewLook &) override { log.push_back("preview"); }
    void endPreviews(bool keep) override { log.push_back(keep ? "keep" : "revert"); }
    void watch() override { log.push_back("watch"); }
    void stopWatching() override { log.push_back("stop watching"); }
    void transaction(const std::function<void()> &body) override {
        log.push_back("in");
        body();
        log.push_back("out");
    }
    void settingsChanged() override { log.push_back("changed"); }
    void say(const std::string &line) override { log.push_back("say " + line); }
    bool guarded(const char *, const std::function<void()> &body) override {
        try {
            body();
            return true;
        } catch (int) {
            log.push_back("threw");
            return false;
        }
    }
    void note(const char *tag, const std::string &line) override { notes.push_back(std::string(tag) + " " + line); }
    std::string panelNote(size_t) override { return "host=x"; }
};

struct Rig {
    Host host;
    std::shared_ptr<jl::SettingsStore> store = jl::makeMemorySettings();
    jl::ManualExecutor executor;
    jl::ShutdownGate gate;
    QuitGateOf<jl::ShutdownGate> quitGate{gate};
    WelcomeFlow flow{host, executor, quitGate, *store};

    void set(const char *key, int64_t value) { store->setInt(simplaylist_config::getFullKey(key), value); }
    int64_t get(const char *key) { return store->getInt(simplaylist_config::getFullKey(key), -1); }
    void wait(int ms) { executor.advance(jl::Millis(ms)); }
    void expect(const Log &want, const char *what) {
        CHECK(host.log == want, what);
        if (host.log != want) for (const std::string &line : host.log) printf("  %s\n", line.c_str());
        host.log.clear();
    }
    void expectNote(const std::string &want, const char *what) {
        CHECK(!host.notes.empty() && host.notes.back() == want, what);
        if (host.notes.empty() || host.notes.back() != want) printf("  %s\n", host.notes.empty() ? "(none)" : host.notes.back().c_str());
    }
};

void testDelays() {
    g_context = "delays";
    Rig rig;
    CHECK(rig.flow.landed(), "the panel is remembered");
    rig.expect({"watch"}, "the first one starts the watch");
    rig.wait(999);
    CHECK(rig.flow.landed(), "a later one too");
    rig.flow.recheck();
    rig.expect({}, "not yet");
    rig.wait(1);
    rig.expect({"sheet on 0 with 011"}, "a second after the first");
    rig.expectNote("welcome_shown kind=auto host=x panels=1 chosen=0 pre_style=0 pre_size=1 size_key=display_size", "noted");
    rig.flow.recheck();
    rig.wait(5000);
    rig.expect({}, "one sheet");

    Rig busy;
    busy.host.all[0].windowHasSheet = true;
    busy.flow.landed();
    busy.wait(1000);
    busy.expectNote("welcome_check reason=busy", "a window with a sheet");
    busy.wait(60000);
    busy.expect({"watch"}, "it waits for a word");
    busy.host.all[0].windowHasSheet = false;
    busy.flow.recheck();
    busy.wait(299);
    busy.flow.recheck();
    busy.expect({}, "a moment");
    busy.wait(1);
    busy.expect({"sheet on 0 with 011"}, "after the first word, not the last");

    Rig later;
    later.host.all.clear();
    later.flow.landed();
    later.wait(1000);
    later.expectNote("welcome_check reason=no_panel", "the first panel went");
    later.host.all.push_back(WelcomePanel{});
    CHECK(later.flow.landed(), "another comes");
    later.wait(299);
    later.expect({"watch"}, "not at once");
    later.wait(1);
    later.expect({"sheet on 0 with 011"}, "but sooner than the first check");

    for (const auto &[prepare, word] : std::vector<std::pair<void (*)(Rig &), const char *>>{
             {[](Rig &r) { r.host.all.clear(); }, "no_panel"},
             {[](Rig &r) { r.host.all[0].viewHidden = true; }, "hidden"},
             {[](Rig &r) { r.host.modal = true; }, "busy"},
             {[](Rig &r) { r.set("welcome_seen", 1); }, "answered"},
             {[](Rig &r) { r.gate.beginShutdown(); }, "quitting"}}) {
        Rig one;
        one.flow.landed();
        prepare(one);
        one.wait(1000);
        one.expectNote(std::string("welcome_check reason=") + word, word);
        const bool over = one.flow.finished();
        CHECK(over == (std::string(word) == "answered" || std::string(word) == "quitting"), "which ends it for good");
    }

    Rig answered;
    answered.set("welcome_seen", 7);
    CHECK(!answered.flow.landed() && !answered.flow.landed() && answered.flow.finished(), "answered: no panel is kept");
    answered.expect({"stop watching"}, "nothing is watched");
}

void testAnswers() {
    g_context = "answers";
    Rig rig;
    rig.flow.landed();
    rig.wait(1000);
    rig.flow.changed({1, 1, 1});
    rig.flow.changed({1, 1, 1});
    rig.host.log.clear();
    rig.flow.ended(WelcomeOutcome::Done, {1, 0, 1}, WelcomeVia::Key);
    rig.expect({"gone", "in", "out", "changed", "keep", "stop watching", "say set Rows, Compact rows"}, "Done, in order");
    rig.expectNote("welcome_end outcome=done via=key writes=display_style,display_size,welcome_seen readback=ok", "noted");
    CHECK(rig.get("display_style") == 1 && rig.get("display_size") == 0 && rig.get("welcome_seen") == 1, "written");
    rig.flow.ended(WelcomeOutcome::Done, {2, 0, 1}, WelcomeVia::Key);
    rig.expect({}, "one answer a sheet");

    Rig closed;
    closed.flow.landed();
    closed.wait(1000);
    closed.host.log.clear();
    closed.flow.ended(WelcomeOutcome::Closed, {}, WelcomeVia::Window);
    closed.expect({"gone"}, "closed with its window");
    closed.wait(999);
    closed.expect({}, "a second");
    closed.wait(1);
    closed.expect({"sheet on 0 with 011"}, "and again");
    closed.gate.beginShutdown();
    closed.flow.ended(WelcomeOutcome::Skip, {}, WelcomeVia::Button);
    closed.expect({"gone", "stop watching"}, "any answer while quitting is a close at the quit");
    closed.expectNote("welcome_end outcome=closed via=quit writes=- readback=-", "noted so");

    Rig refused;
    refused.host.refuses = true;
    refused.flow.landed();
    refused.wait(1000);
    refused.expect({"watch", "threw", "gone", "stop watching"}, "one that can't begin is the last");
    refused.expectNote("welcome_end outcome=closed via=exception writes=- readback=-", "noted");
}

void testPreferences() {
    g_context = "Preferences";
    Rig rig;
    int told = 0;
    const auto count = [&told] { told++; };
    const auto begin = [&rig](const WelcomeValues &) { rig.host.log.push_back("sheet on Preferences"); };
    rig.flow.showFromPreferences(count, nullptr);
    rig.expect({}, "a window that can't have it");
    rig.flow.showFromPreferences(count, begin);
    rig.flow.showFromPreferences([&] { told += 10; throw 1; }, begin);
    rig.flow.showFromPreferences(nullptr, begin);
    rig.expect({"sheet on Preferences", "front", "front"}, "one sheet");
    rig.flow.landed();
    rig.wait(1000);
    rig.expectNote("welcome_check reason=showing", "the automatic one waits for it");
    rig.host.log.clear();
    rig.flow.ended(WelcomeOutcome::Closed, {}, WelcomeVia::Window);
    rig.expect({"gone", "threw"}, "one that throws doesn't stop the others");
    CHECK_EQ(told, 11, "each is told once, and the one with no window never");
    rig.wait(1000);
    rig.expect({"sheet on 0 with 011"}, "then the automatic one shows");

    Rig before;
    before.flow.showFromPreferences(count, begin);
    before.flow.ended(WelcomeOutcome::Closed, {}, WelcomeVia::Window);
    before.wait(5000);
    before.expect({"gone"}, "with no panel yet nothing is checked after it");
    before.flow.showFromPreferences(count, begin);
    before.flow.ended(WelcomeOutcome::Skip, {}, WelcomeVia::Button);
    CHECK(!before.flow.landed(), "an answer there is the answer");
    before.gate.beginShutdown();
    before.host.log.clear();
    before.flow.showFromPreferences(count, begin);
    before.expect({}, "nothing while quitting");
}

}  // namespace

int main() {
    testDelays();
    testAnswers();
    testPreferences();
    TEST_MAIN_END();
}
