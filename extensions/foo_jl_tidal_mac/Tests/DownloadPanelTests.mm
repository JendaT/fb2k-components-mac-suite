//
//  DownloadPanelTests.mm
//  foo_jl_tidal_mac
//
//  The scenarios of core/tidal/tests/DownloadScenarios.h on the window of
//  downloads. No window opens. With a path the program writes the recorded text
//  there instead of comparing with it.
//

#import "../src/UI/TidalDownloadPanel.h"
#include "../../../core/tidal/tests/DownloadScenarios.h"
#include "../../../shared/mac/Bridge.h"
#include "TestHarness.h"
#include <fstream>
#include <map>
#import <objc/runtime.h>

using namespace jl::tidal::downloads;
using jl::ns;
using jl::str;

static bool g_isThere = false;
static int g_cancelled = 0;

@implementation JLTidalLibrarySaver
+ (instancetype)shared {
    static JLTidalLibrarySaver *const saver = [[JLTidalLibrarySaver alloc] init];
    return saver;
}
- (void)cancelAll { ++g_cancelled; }
- (void)addObserver:(id<JLTidalSaverObserver>)observer {}
- (void)removeObserver:(id<JLTidalSaverObserver>)observer {}
- (void)saveTrackIDs:(NSArray<NSString *> *)trackIDs toFolder:(NSString *)folder options:(JLTidalSaveOptions *)options {}
- (void)saveTrackIDs:(NSArray<NSString *> *)trackIDs {}
- (void)saveTrackIDs:(NSArray<NSString *> *)trackIDs toFolder:(NSString *)folder {}
- (void)shutdown {}
@end

struct MacRig final : Rig {
    JLTidalDownloadPanel *panel;
    NSUInteger batch = 0;

    void restart() override {
        panel = [[JLTidalDownloadPanel alloc] init];
        g_isThere = false;
        g_cancelled = 0;
    }
    void queued(std::size_t tracks) override { [panel saverDidQueueBatch:++batch trackCount:tracks]; }
    void started(const std::string &destination) override { [panel saverDidStartBatch:batch destination:ns(destination)]; }
    void track(const std::string &name) override { [panel saverBatch:batch didStartTrack:0 name:ns(name)]; }
    void trackEnded(const std::string &name, Outcome outcome, const std::optional<std::string> &reason) override {
        [panel saverBatch:batch didEndTrack:0 name:ns(name) outcome:(JLTidalSaveOutcome)outcome reason:reason ? ns(*reason) : nil];
    }
    void ended(std::size_t unprocessed, Outcome outcome, const std::optional<std::string> &reason) override {
        [panel saverDidEndBatch:batch unprocessed:unprocessed outcome:(JLTidalSaveOutcome)outcome reason:reason ? ns(*reason) : nil];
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

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        class_replaceMethod(NSPanel.class, @selector(orderFront:), imp_implementationWithBlock(^(id, id) { g_isThere = true; }), "v@:@");
        class_replaceMethod(NSPanel.class, @selector(orderOut:), imp_implementationWithBlock(^(id, id) { g_isThere = false; }), "v@:@");
        class_replaceMethod(NSPanel.class, @selector(isVisible), imp_implementationWithBlock(^BOOL(id) { return g_isThere; }), "B@:");
        std::ofstream record;
        if (argc > 1) {
            record.open(argv[1], std::ios::binary);
            record << "# What the window of downloads shows, scenario by scenario. See ../DownloadScenarios.h. Recorded, never edited.\n";
        }
        const auto recorded = readRecorded(JL_FIXTURES "/download_scenarios.txt");
        for (const Scenario &scenario : scenarios()) {
            MacRig rig;
            rig.restart();
            scenario.run(rig);
            if (argc > 1) {
                record << "== " << scenario.name << "\n" << rig.written;
                continue;
            }
            const auto found = recorded.find(scenario.name);
            CHECK(found != recorded.end() && found->second == rig.written, "%s:\n%s\nnot\n%s", scenario.name, rig.written.c_str(),
                  found == recorded.end() ? "" : found->second.c_str());
        }
        if (argc == 1) CHECK_EQ(recorded.size(), scenarios().size(), "every scenario recorded");
    }
    return testHarnessFinish("DownloadPanel");
}
