#include "MacPrompts.h"
#include "common/tests/Check.h"
#include <thread>
using namespace jl;

// Nothing here shows a window: the presenter is the test's own.
namespace {
struct Shown { NSAlert* alert; NSWindow* window; std::function<void(NSModalResponse)> ended; };
std::vector<Shown> shown;
void keep(NSAlert* a, NSWindow* w, std::function<void(NSModalResponse)> ended) { shown.push_back({a, w, std::move(ended)}); }

bool runUntil(const std::function<bool()>& done, double seconds = 20) {
    const CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + seconds;
    while (!done() && CFAbsoluteTimeGetCurrent() < end) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, true);
    return done();
}
// Says it is visible, but is never put on the screen.
}
@interface JL_OBJC_NAME(TestWindow) : NSWindow
@property (nonatomic) BOOL pretends;
@end
@implementation JL_OBJC_NAME(TestWindow)
- (BOOL)isVisible { return self.pretends; }
@end
namespace {
JL_OBJC_NAME(TestWindow)* window() { return [[JL_OBJC_NAME(TestWindow) alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES]; }
const Prompt kDelete{.title = "Delete 3 files?", .message = "They go to the Trash.", .buttons = {"Delete", "Keep", "More"}, .cancel = 1, .warning = true};
}

TEST(alerts) {
    [NSApplication sharedApplication];
    NSAlert* a = alertFor(kDelete);
    CHECK_EQ(str(a.messageText), kDelete.title);
    CHECK_EQ(str(a.informativeText), kDelete.message);
    CHECK_EQ(a.alertStyle, NSAlertStyleWarning);
    CHECK_EQ(a.buttons.count, 3u);
    CHECK_EQ(str(a.buttons[0].title), "Delete");
    CHECK([a.buttons[0].keyEquivalent isEqualToString:@"\r"]);
    CHECK([a.buttons[1].keyEquivalent isEqualToString:@"\e"]);
    NSAlert* plain = alertFor({.title = "Done"});
    CHECK(plain.buttons.count == 1 && [plain.buttons[0].title isEqualToString:@"OK"]);
    CHECK_EQ(plain.alertStyle, NSAlertStyleInformational);
    CHECK([alertFor({.buttons = {"No", "Yes"}, .cancel = 0}).buttons[0].keyEquivalent isEqualToString:@"\r"]);

    CHECK_EQ(answerOf(kDelete, NSAlertFirstButtonReturn), 0);
    CHECK_EQ(answerOf(kDelete, NSAlertThirdButtonReturn), 2);
    for (const NSModalResponse r : {NSModalResponseStop, NSModalResponseAbort, NSModalResponseCancel, NSAlertThirdButtonReturn + 1}) CHECK_EQ(answerOf(kDelete, r), 1);
    CHECK_EQ(answerOf({}, NSAlertFirstButtonReturn), 0);
    CHECK_EQ(answerOf({}, NSModalResponseAbort), -1);
}

TEST(sheetModalOrNothing) {
    shown.clear();
    JL_OBJC_NAME(TestWindow)* host = window();
    host.pretends = YES;
    using Place = PromptOptions::Place;
    struct Case { Place place; NSWindow* window; bool visible, asked, sheet; };
    for (const Case& c : {Case{Place::SheetOrModal, host, true, true, true}, Case{Place::SheetOrModal, nil, true, true, false}, Case{Place::SheetOrModal, host, false, true, false},
                          Case{Place::Sheet, host, true, true, true}, Case{Place::Sheet, nil, true, false, false}, Case{Place::Modal, host, true, true, false}}) {
        shown.clear();
        host.pretends = c.visible;
        std::vector<int> answers;
        const auto prompts = makePrompts({.place = c.place, .window = [w = c.window] { CHECK(NSThread.isMainThread); return (__bridge void*)w; }}, keep);
        prompts->ask(kDelete, [&](int b) { CHECK(NSThread.isMainThread); answers.push_back(b); });
        CHECK(shown.empty() && answers.empty());                   // never inside ask
        CHECK(runUntil([&] { return !shown.empty() || !answers.empty(); }));
        CHECK_EQ(shown.size(), c.asked ? 1u : 0u);
        if (c.asked) {
            CHECK((shown[0].window != nil) == c.sheet);
            shown[0].ended(NSAlertThirdButtonReturn);
        }
        CHECK((answers == std::vector<int>{c.asked ? 2 : 1}));
    }
}

// A modal alert runs its own loop. What is posted to the main thread goes on in the meantime.
TEST(theMainThreadGoesOnBehindAModalAlert) {
    const auto executor = makeExecutor();
    bool wentOn = false;
    int answer = -5;
    const auto prompts = makePrompts({.place = PromptOptions::Place::Modal}, [&](NSAlert*, NSWindow*, std::function<void(NSModalResponse)> ended) {
        executor->postMain([&] { wentOn = true; });
        CHECK(runUntil([&] { return wentOn; }));
        ended(NSAlertFirstButtonReturn);
    });
    executor->postMain([&] { prompts->ask(kDelete, [&](int b) { answer = b; }); });
    CHECK(runUntil([&] { return answer != -5; }));
    CHECK(wentOn);
    CHECK_EQ(answer, 0);
}

TEST(anyThreadAndNobodyLeft) {
    shown.clear();
    int answer = -5;
    std::thread([&] { makePrompts({.place = PromptOptions::Place::Modal}, keep)->ask(kDelete, [&](int b) { answer = b; }); }).join();
    CHECK(runUntil([] { return !shown.empty(); }));                // the Prompts itself has gone by now
    shown[0].ended(NSModalResponseAbort);
    CHECK_EQ(answer, 1);
    makePrompts({}, keep)->ask(kDelete, nullptr);
    CHECK(runUntil([] { return shown.size() == 2; }));
    shown[1].ended(NSAlertFirstButtonReturn);
}
