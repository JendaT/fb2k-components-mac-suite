//
//  IntakePreferencesControllerTests.mm
//  foo_jl_intake_mac
//
//  The Tools > Intake page's controller, in a world of invented settings,
//  files and answers: everything its views show and everything it does in
//  each scenario of PrefsPageRecord.h, as fixtures/prefs-page.txt has it;
//  when it reads its settings again; and answers that come after the page is gone.
//
//  No window on the screen, no open panel, no Finder.
//
// TEST_DEPS: src/UI/IntakePreferencesController.mm src/UI/IntakePrefsPage.mm
// TEST_DEPS: src/UI/IntakePrefsCards.mm src/UI/IntakePrefsSetup.mm
// TEST_DEPS: ../../shared/mac/MacBridge.mm
// TEST_FRAMEWORKS: AppKit
//

#import <AppKit/AppKit.h>

#import "../src/UI/IntakePreferencesController.h"
#include "PrefsPageRecord.h"
#include "TestHarness.h"
#include "common/tests/Fakes.h"
#include "intake/tests/RecordedCases.h"

#include <algorithm>
#include <chrono>
#include <cstdlib>
#include <memory>
#include <string>

using namespace prefs_record;

// The suite's button beside "?" is the component's own object.
extern "C" __attribute__((visibility("hidden"))) void JLSuiteAddButton(NSView *, NSButton *) {}
extern "C" __attribute__((visibility("hidden"))) NSButton *JLSuiteGuideButton(NSButton *) { return [[NSButton alloc] init]; }

namespace {

NSNotificationName const kSettings = @"IntakePrefsTestSettings";
NSNotificationName const kStatus = @"IntakePrefsTestStatus";
NSObject *const g_flow = [[NSObject alloc] init];

NSViewController *pageIn(World &w) {
    auto executor = std::make_shared<jl::ManualExecutor>();
    w.settle = [executor] {
        executor->runAll();
        // AppKit's own work, such as the height of a long list.
        while (CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, true) == kCFRunLoopRunHandledSource) {}
    };
    w.wait = [executor, settle = w.settle](double seconds) {
        executor->advance(jl::Millis(static_cast<std::int64_t>(seconds * 1000)));
        settle();
    };
    intake::PrefsPageServices s;
    intake::PrefsHost &h = s.host;
    h.settings = &watchedSettings();
    h.resetSetting = [](const char *key) { watchedSettings().erase(config::storedKey(key)); };
    h.settingsChanged = [] { [[NSNotificationCenter defaultCenter] postNotificationName:kSettings object:nil]; };
    h.defaultLogLevel = 1;
    h.executor = executor;
    h.disk.files.isExecutable = [](const std::string &p) { return g_world->ok(p); };
    h.disk.files.isReadable = h.disk.files.isExecutable;
    h.disk.checkReadable = [](const std::string &p) { return g_world->check(p); };
    h.disk.checkExecutable = h.disk.checkFolder = h.disk.checkReadable;
    h.disk.exists = [](const std::string &p) { return g_world->entries.count(p) > 0; };
    h.disk.mounts = [] { return g_world->mounts; };
    h.disk.readLink = [](const std::string &p, std::string &target) { return g_world->readLink(p, target); };
    h.home = kHome;
    h.environment = [] { return g_world->environment; };
    h.bundledCli = [] { return g_world->bundled; };
    h.status = [] { return g_world->status; };
    h.setupBusy = [] { return g_world->busy; };
    h.setupBusyText = [] { return g_world->busyText; };
    h.testCli = [](auto done) {
        g_world->did("test the CLI");
        g_world->tests.push_back(done);
    };
    h.reload = [](auto done) {
        g_world->did("reload with version");
        g_world->reloads.push_back(done);
    };
    h.doctor = [](auto done) {
        g_world->did("doctor");
        g_world->doctors.push_back([done](const DoctorAnswer &a) { done({a.findings, a.error, a.notRun}); });
    };
    s.openSetup = [](NSWindow *, SetupMode mode, const SetupDefaults &defaults, std::string *why) {
        return g_world->openSetup(mode, defaults, why);
    };
    s.beep = [] { g_world->did("beep"); };
    s.settingsChangedName = kSettings;
    s.setupFlow = g_flow;
    s.statusChangedName = kStatus;
    return [[IntakePreferencesController alloc] initWithServices:s];
}

void testRecorded() {
    g_context = "recorded";
    Recorder recorder{{kSettings, kStatus, g_flow}, pageIn};
    std::string frames;
    const char *framesFile = std::getenv("INTAKE_PREFS_FRAMES");
    const std::string now = recorder.all(framesFile ? &frames : nullptr);
    if (framesFile) recorded::writeFile(framesFile, frames);
    const std::string here = __FILE__;
    recorded::compare(here.substr(0, here.rfind('/')) + "/../../../core/intake/tests/fixtures/prefs-page.txt", now,
                      [](const std::string &what, bool same) { CHECK(same, what.c_str()); });
}

// The page reads its fields again for the setup sheet's changes only: at once
// while shown, once when shown again after changes while hidden.
void testSettingsOfTheSheet() {
    g_context = "settings of the sheet";
    World world;
    g_world = &world;
    setLogBackend([](LogLevel, const char *line) { g_world->did(line); });
    const auto rereads = [&] {
        return std::count(world.events.begin(), world.events.end(),
                          "[intake] prefs: settings changed by the setup flow; fields read again");
    };
    @autoreleasepool {
        NSViewController *controller = pageIn(world);
        Page page{world, controller};
        (void)controller.view;
        world.settle();
        page.post(kSettings, g_flow);
        CHECK_EQ(rereads(), 0, "not shown yet: not now");
        page.appear();
        CHECK_EQ(rereads(), 1, "but when it is");
        page.post(kSettings, nil);
        CHECK_EQ(rereads(), 1, "the page's own post (no object): nothing");
        page.post(kSettings, [[NSObject alloc] init]);
        CHECK_EQ(rereads(), 1, "another object: nothing");
        world.setString(config::kRulesDir, "/one");
        page.post(kSettings, g_flow);
        CHECK_EQ(rereads(), 2, "the sheet's: at once while shown");
        CHECK([page.get<NSTextField>(@"Rules folder").stringValue isEqualToString:@"/one"], "with its folder");
        page.disappear();
        world.setString(config::kRulesDir, "/two");
        page.post(kSettings, g_flow);
        page.post(kSettings, g_flow);
        CHECK_EQ(rereads(), 2, "hidden: not yet");
        CHECK([page.get<NSTextField>(@"Rules folder").stringValue isEqualToString:@"/one"], "the field as it was");
        page.appear();
        CHECK_EQ(rereads(), 3, "shown again: once");
        CHECK([page.get<NSTextField>(@"Rules folder").stringValue isEqualToString:@"/two"], "with the last folder");
        page.disappear();
        page.appear();
        CHECK_EQ(rereads(), 3, "shown again without a change: nothing");
    }
    setLogBackend(nullptr);
    g_world = nullptr;
}

// What was asked is answered when nobody is there any more.
void testAnswersToNobody() {
    g_context = "answers to nobody";
    World world;
    g_world = &world;
    configure(world);
    __weak NSViewController *gone = nil;
    @autoreleasepool {
        NSViewController *page = pageIn(world);
        gone = page;
        (void)page.view;
        Page shown{world, page};
        shown.click(@"Test CLI: run intake version");
        shown.click(@"Reload now");
        shown.colour(@"New", NSColor.redColor);
        shown.type(@"Rules folder", @"/typed");
        [page viewWillDisappear];  // the checks of the new folder are under way
    }
    CHECK(gone == nil, "nothing keeps the page");
    CHECK(world.doctors.size() == 1 && world.tests.size() == 1 && world.reloads.size() == 1, "all were asked");
    const std::size_t before = world.events.size();
    world.doctors[0]({{}, "too late", ""});
    world.tests[0](true, "too late");
    world.reloads[0](world.status);
    world.settle();
    world.wait(1);
    [[NSNotificationCenter defaultCenter] postNotificationName:kSettings object:g_flow];
    [[NSNotificationCenter defaultCenter] postNotificationName:kStatus object:nil];
    CHECK(world.events.size() == before, "and nothing happens");
    g_world = nullptr;
}

}  // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        takeOverTheScreen();
        // Whoever else reads the settings: told of every change but the
        // setup sheet's.
        [[NSNotificationCenter defaultCenter] addObserverForName:kSettings
                                                          object:nil
                                                           queue:nil
                                                      usingBlock:^(NSNotification *note) {
                                                          if (g_world && !note.object) g_world->did("settings changed");
                                                      }];
        testRecorded();
        testSettingsOfTheSheet();
        testAnswersToNobody();
    }
    TEST_MAIN_END();
}
