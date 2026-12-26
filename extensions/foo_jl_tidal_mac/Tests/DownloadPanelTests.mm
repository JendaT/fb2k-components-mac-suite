//
//  DownloadPanelTests.mm
//  foo_jl_tidal_mac
//
//  The scenarios of core/tidal/tests/DownloadScenarios.h on the window of
//  downloads. No window opens.
//

#import "../src/UI/TidalDownloadPanel.h"
#include "../../../core/tidal/tests/DownloadScenarios.h"
#include "../../../shared/mac/Bridge.h"
#include "tidal/fb2k/TidalSaver.h"
#include "TestHarness.h"
#include <fstream>
#include <map>
#import <objc/runtime.h>

using namespace jl::tidal::downloads;
using jl::ns;
using jl::str;

static bool g_isThere = false;
static int g_cancelled = 0;

// Only the component's own window follows the saver.
jl::tidal::LibrarySaver &jl::tidal::librarySaver() { std::abort(); }

struct MacRig final : Rig {
    JLTidalDownloadPanel *panel;
    using Kind = jl::tidal::SaveEvent::Kind;

    void restart() override {
        panel = [[JLTidalDownloadPanel alloc] init];
        panel.cancelAll = ^{ ++g_cancelled; };
        g_isThere = false;
        g_cancelled = 0;
    }
    void queued(std::size_t tracks) override { [panel follow:{.kind = Kind::Queued, .count = tracks}]; }
    void started(const std::string &destination) override { [panel follow:{.kind = Kind::BatchStarted, .name = destination}]; }
    void track(const std::string &name) override { [panel follow:{.kind = Kind::TrackStarted, .name = name}]; }
    void trackEnded(const std::string &name, Outcome outcome, const std::optional<std::string> &reason) override {
        [panel follow:{.kind = Kind::TrackEnded, .name = name, .outcome = static_cast<jl::tidal::SaveOutcome>(outcome), .reason = reason}];
    }
    void ended(std::size_t unprocessed, Outcome outcome, const std::optional<std::string> &reason) override {
        [panel follow:{.kind = Kind::BatchEnded, .count = unprocessed, .outcome = static_cast<jl::tidal::SaveOutcome>(outcome), .reason = reason}];
    }
    void press(const char *name) {
        NSButton *const button = name ? [panel valueForKey:@(name)] : [[[panel valueForKey:@"endButtons"] views] lastObject];
        [button sendAction:button.action to:button.target];
    }
    void pressCancel() override {
        const int before = g_cancelled;
        press("cancelButton");
        if (g_cancelled != before + 1) note("!! the saver isn't told");
    }
    void pressClose() override { press(nullptr); }
    void closeWindow() override {
        NSPanel *const window = [panel valueForKey:@"panel"];
        if ([window.delegate windowShouldClose:window]) note("!! closes by itself");
    }
    Shown shown() override {
        NSTextField *const count = [panel valueForKey:@"countLabel"], *const summary = [panel valueForKey:@"summaryLabel"];
        NSProgressIndicator *const bar = [panel valueForKey:@"bar"];
        for (NSString *name in @[@"currentLabel", @"bar", @"progressButtons"]) {
            if ([[panel valueForKey:name] isHidden] != count.isHidden) note("!! other parts are hidden");
        }
        if (summary.isHidden == count.isHidden || [[panel valueForKey:@"endButtons"] isHidden] != summary.isHidden) note("!! other parts are hidden");
        return {.isThere = g_isThere,
                .isRunning = !count.isHidden,
                .destination = str([[panel valueForKey:@"destinationLabel"] stringValue]),
                .count = str(count.stringValue),
                .current = str([[panel valueForKey:@"currentLabel"] stringValue]),
                .summary = str(summary.stringValue),
                .problems = str([[panel valueForKey:@"listView"] string]),
                .done = bar.doubleValue,
                .total = bar.maxValue,
                .canCancel = (bool)[[panel valueForKey:@"cancelButton"] isEnabled],
                .canShowFolder = (bool)[[panel valueForKey:@"finderButton"] isEnabled],
                .hasList = !(bool)[[panel valueForKey:@"listScroll"] isHidden]};
    }
};

static std::map<std::string, std::string> readRecorded(const char *path) {
    std::map<std::string, std::string> out;
    std::ifstream in(path, std::ios::binary);
    for (std::string line, name; std::getline(in, line);) {
        if (line.starts_with("== ")) name = line.substr(3);
        else if (!line.starts_with("#")) out[name] += line + "\n";
    }
    return out;
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        class_replaceMethod(NSPanel.class, @selector(orderFront:), imp_implementationWithBlock(^(id, id) { g_isThere = true; }), "v@:@");
        class_replaceMethod(NSPanel.class, @selector(orderOut:), imp_implementationWithBlock(^(id, id) { g_isThere = false; }), "v@:@");
        class_replaceMethod(NSPanel.class, @selector(isVisible), imp_implementationWithBlock(^BOOL(id) { return g_isThere; }), "B@:");
        const auto recorded = readRecorded(JL_FIXTURES "/download_scenarios.txt");
        for (const Scenario &scenario : scenarios()) {
            MacRig rig;
            rig.restart();
            scenario.run(rig);
            const auto found = recorded.find(scenario.name);
            CHECK(found != recorded.end() && found->second == rig.written, "%s:\n%s\nnot\n%s", scenario.name, rig.written.c_str(),
                  found == recorded.end() ? "" : found->second.c_str());
        }
        CHECK_EQ(recorded.size(), scenarios().size(), "every scenario recorded");
    }
    return testHarnessFinish("DownloadPanel");
}
