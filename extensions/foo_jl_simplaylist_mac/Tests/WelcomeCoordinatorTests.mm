//
//  WelcomeCoordinatorTests.mm
//  foo_simplaylist_mac
//
//  When the welcome sheet shows, on which window, and what its answer writes (Integration/WelcomeCoordinator.h), with the
//  real delays and notifications, against made-up windows, panels, a sheet and a config. It runs once a process, so each
//  case runs in a process of its own.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkHost
// TEST_DEPS: src/Core/SimPlaylistNotifications.mm src/Integration/HostServices.mm src/Integration/WelcomeCoordinator.mm ../../core/simplaylist/fb2k/OpenPanels.cpp
// TEST_DEPS: ../../core/simplaylist/fb2k/SDKGuard.cpp ../../core/simplaylist/fb2k/WelcomeTransaction.cpp
// TEST_FRAMEWORKS: AppKit

#include "../src/Core/ConfigHelper.h"
#include "../src/Core/ShutdownGate.h"
#import "../src/Core/SimPlaylistNotifications.h"
#import "../src/Integration/PlaylistCallbacks.h"
#import "../src/Integration/WelcomeCoordinator.h"
#import "../src/UI/SimPlaylistController.h"
#import "../src/UI/SimPlaylistView.h"
#import "../src/UI/SimPlaylistWelcomeSheet.h"
#include "HostFakes.h"

using namespace simplaylist;
using namespace host_fakes;

namespace {

using Log = std::vector<std::string>;
Log g_log;  // the sheets, the panels and the notifications, in order
void expect(const Log &want, const char *what) {
    CHECK(g_log == want, what);
    if (g_log != want) for (const std::string &line : g_log) printf("  %s\n", line.c_str());
    g_log.clear();
}
void expectHost(const Log &want, const char *what) {
    CHECK(fake_host::state().log == want, what);
    fake_host::state().log.clear();
}

std::string textOf(const WelcomeValues &v) {
    return std::to_string(v.style) + "/" + std::to_string(v.rowSize) + "/" + std::to_string(v.tileSize);
}
int64_t stored(const char *key) { return simplaylist_config::getConfigInt(key, -1); }
void store(const char *key, int64_t value) { fake_host::state().numbers[simplaylist_config::getFullKey(key)] = value; }

bool g_attachThrows = false;
NSMutableArray<SimPlaylistWelcomeSheet *> *g_sheets = [NSMutableArray array];  // every one begun
size_t sheets() { return g_sheets.count; }

}  // namespace

// --- A window, a panel's view, a panel and the sheet ---

@interface FakeWindow : NSWindow
@property (nonatomic, copy) NSString *name;
@property (nonatomic) BOOL shown, key, docked;
@property (nonatomic, strong) NSWindow *itsSheet;
@end
@implementation FakeWindow
- (BOOL)isVisible { return self.shown; }
- (BOOL)isKeyWindow { return self.key; }
- (BOOL)isMiniaturized { return self.docked; }
- (NSWindow *)attachedSheet { return self.itsSheet; }
- (void)deminiaturize:(id)sender { g_log.push_back(std::string(self.name.UTF8String) + " out of the Dock"); }
- (void)makeKeyAndOrderFront:(id)sender { g_log.push_back(std::string(self.name.UTF8String) + " to the front"); }
@end

@interface FakeView : NSObject
@property (nonatomic, strong) FakeWindow *window;
@property (nonatomic, getter=isHiddenOrHasHiddenAncestor) BOOL hiddenOrHasHiddenAncestor;
@end
@implementation FakeView
@end

@interface FakeSheetWindow : NSObject
@property (nonatomic, weak) NSWindow *sheetParent;
@end
@implementation FakeSheetWindow
@end

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wprotocol"
#pragma clang diagnostic ignored "-Wobjc-protocol-property-synthesis"
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
#pragma clang diagnostic ignored "-Wobjc-property-implementation"
@implementation SimPlaylistController
- (void)welcomePreviewShow:(const PreviewLook &)look {
    g_log.push_back("preview " + (look.displayStyle ? std::to_string(*look.displayStyle) : "-") + "/" +
                    (look.displaySize ? std::to_string(*look.displaySize) + "@" + std::to_string((int)look.rowHeight) : "-") + "/" +
                    (look.gridTileSize ? std::to_string(*look.gridTileSize) : "-"));
}
- (void)welcomePreviewEndKeeping:(BOOL)keep { g_log.push_back(keep ? "preview kept" : "preview taken back"); }
@end

@implementation SimPlaylistWelcomeSheet {
    WelcomeValues _now;
    SimPlaylistWelcomeCompletion _completion;
    FakeSheetWindow *_window;
}
@dynamic titleLabel, introLabel, lookHeading, styleLabel, stylePopup, sizeLabel, sizePopup, footerLabel, skipButton, doneButton;
- (instancetype)initWithValues:(WelcomeValues)values {
    self = [super initWithWindow:nil];
    _now = values;
    _window = [[FakeSheetWindow alloc] init];
    return self;
}
- (NSWindow *)window { return (id)_window; }
- (WelcomeValues)values { return _now; }
- (void)beginOnWindow:(NSWindow *)parent completion:(SimPlaylistWelcomeCompletion)completion {
    if (g_attachThrows) @throw [NSException exceptionWithName:@"X" reason:@"no sheet today" userInfo:nil];
    _window.sheetParent = parent;
    _completion = completion;
    [g_sheets addObject:self];
    g_log.push_back("sheet on " + std::string(((FakeWindow *)parent).name.UTF8String) + " " + textOf(_now));
}
- (void)choose:(WelcomeValues)values {
    _now = values;
    self.changeHandler(values);
}
- (void)end:(WelcomeOutcome)outcome via:(SimPlaylistWelcomeVia)via {
    if (!_completion) return;
    SimPlaylistWelcomeCompletion completion = _completion;
    _completion = nil;
    completion(outcome, _now, via);
}
- (void)endClosedVia:(SimPlaylistWelcomeVia)via {
    g_log.push_back(via == SimPlaylistWelcomeViaQuit ? "closed at the quit" : "closed with its window");
    [self end:WelcomeOutcome::Closed via:via];
}
- (IBAction)done:(id)sender { [self end:WelcomeOutcome::Done via:SimPlaylistWelcomeViaButton]; }
- (IBAction)skip:(id)sender { [self end:WelcomeOutcome::Skip via:SimPlaylistWelcomeViaKey]; }
@end
@interface SimPlaylistWelcomeSheet (Test)
- (void)choose:(WelcomeValues)values;
@end
#pragma clang diagnostic pop

OpenPanels &simplaylist::openPanels() {
    static auto *const none = new OpenPanels([] { return std::optional<PlaylistRef>(); });
    return *none;
}
NSArray<SimPlaylistController *> *SimPlaylistCallbackManager_controllers() {
    static NSArray *panels = @[[SimPlaylistController alloc]];
    return panels;
}

namespace {

FakeWindow *makeWindow(NSString *name) {
    FakeWindow *window = [[FakeWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered
                                                           defer:YES];
    window.releasedWhenClosed = NO;
    window.name = name;
    window.shown = YES;
    return window;
}
FakeView *makeView(FakeWindow *window) {
    FakeView *view = [[FakeView alloc] init];
    view.window = window;
    return view;
}
void land(FakeView *view) { welcomeNoteLanded((SimPlaylistView *)(id)view); }
void post(NSString *name, id object) { [NSNotificationCenter.defaultCenter postNotificationName:name object:object]; }

// Counts the posts of a changed setting from now on.
void watchSettings() {
    [NSNotificationCenter.defaultCenter addObserverForName:SimPlaylistSettingsChangedNotification
                                                    object:nil
                                                     queue:nil
                                                usingBlock:^(NSNotification *) { g_log.push_back("settings changed"); }];
}
double waitForSheet(size_t count, double limit = 20) {
    const auto start = std::chrono::steady_clock::now();
    CHECK(waitFor([&] { return sheets() >= count; }, std::chrono::duration<double>(limit)), "a sheet");
    return std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
}
SimPlaylistWelcomeSheet *lastSheet() { return g_sheets.lastObject; }

using simplaylist_config::kDisplaySize;
using simplaylist_config::kDisplayStyle;
using simplaylist_config::kGridTileSize;
using simplaylist_config::kWelcomeSeen;

// --- The cases ---

void answered() {
    store(kWelcomeSeen, 1);
    int reads = 0;
    g_onCall = [&](const std::string &call) { reads += call == "getConfigInt"; };
    FakeWindow *window = makeWindow(@"W");
    FakeView *view = makeView(window);
    land(view);
    land(view);
    post(NSWindowDidBecomeKeyNotification, window);
    settle(1.4);
    CHECK_EQ(reads, 1, "one look at the config, once");
    CHECK_EQ(sheets(), 0, "no sheet");
}

void done() {
    store(kDisplayStyle, 0);
    store(kDisplaySize, 9);
    watchSettings();
    FakeWindow *back = makeWindow(@"Back"), *front = makeWindow(@"Front");
    front.key = YES;
    FakeView *first = makeView(back), *second = makeView(front), *hidden = makeView(front);
    hidden.hiddenOrHasHiddenAncestor = YES;
    land(first);
    settle(0.5);
    land(hidden);
    land(second);
    CHECK_EQ(sheets(), 0, "not at once");
    const double waited = waitForSheet(1);
    CHECK(waited > 0.3, "a second after the first panel, and the later ones don't shorten it");
    expect({"sheet on Front 0/1/1"}, "on the key window's first visible panel, a size nobody offers shown as Normal");

    SimPlaylistWelcomeSheet *sheet = lastSheet();
    [sheet choose:{0, 1, 1}];
    expect({}, "a control that moved nothing shows nothing");
    [sheet choose:{1, 1, 1}];
    [sheet choose:{1, 1, 1}];
    [sheet choose:{2, 1, 2}];
    [sheet choose:{1, 2, 2}];
    expect({"preview 1/-/-", "preview 2/-/2", "preview 1/2@26/-"}, "each new look once");
    expectHost({}, "nothing is written");
    // The window's sheet, a panel and a key window meanwhile: one sheet.
    post(NSWindowDidBecomeKeyNotification, front);
    land(first);
    settle(0.5);
    CHECK_EQ(sheets(), 1, "one sheet at a time");

    store(kGridTileSize, 0);
    [sheet done:nil];
    expect({"settings changed", "preview kept"}, "written, said once, then the preview is over");
    expectHost({"transaction", "transaction ends"}, "in one transaction");
    CHECK(stored(kDisplayStyle) == 1 && stored(kDisplaySize) == 2 && stored(kGridTileSize) == 0 && stored(kWelcomeSeen) == 1,
          "what was moved, and that it's answered; the size under another style isn't");
    CHECK_EQ(said("[SimPlaylist] Welcome: set Rows, Large rows"), 1, "the console says what");
    land(first);
    post(NSApplicationDidBecomeActiveNotification, NSApp);
    settle(1.4);
    CHECK_EQ(sheets(), 1, "never again");
}

void waits() {
    FakeWindow *window = makeWindow(@"W"), *other = makeWindow(@"Other");
    FakeView *view = makeView(window);
    view.hiddenOrHasHiddenAncestor = YES;
    land(view);
    settle(1.2);
    CHECK_EQ(sheets(), 0, "a panel nobody sees has none");
    post(NSWindowDidBecomeKeyNotification, other);
    post(SimPlaylistViewRevealedNotification, [[FakeView alloc] init]);
    view.hiddenOrHasHiddenAncestor = NO;
    settle(0.5);
    CHECK_EQ(sheets(), 0, "another window's key and another view's showing are no reason to look");
    window.itsSheet = other;
    post(SimPlaylistViewRevealedNotification, view);
    settle(0.5);
    CHECK_EQ(sheets(), 0, "not over another sheet");
    window.itsSheet = nil;

    // Full screen: busy from the will to the did.
    post(NSWindowWillEnterFullScreenNotification, window);
    post(NSWindowDidEndSheetNotification, window);
    settle(0.5);
    CHECK_EQ(sheets(), 0, "not while it enters full screen");
    post(NSWindowDidEnterFullScreenNotification, window);
    CHECK(waitForSheet(1) > 0.2, "a moment after it did");
    [lastSheet() skip:nil];
    CHECK(stored(kWelcomeSeen) == 1 && stored(kDisplayStyle) == -1, "Skip writes that it's answered, and nothing else");
    CHECK_EQ(saidLines(), 0, "and says nothing");
}

void failedTransition() {
    FakeWindow *window = makeWindow(@"W");
    FakeView *view = makeView(window);
    land(view);
    settle(0.4);
    post(NSWindowWillExitFullScreenNotification, window);
    settle(1.0);
    CHECK_EQ(sheets(), 0, "busy");
    const double waited = waitForSheet(1);
    CHECK(waited > 3.5 && waited < 15, "one that never ends counts as over after five seconds");
}

void windowCloses() {
    FakeWindow *window = makeWindow(@"W"), *next = makeWindow(@"Next");
    FakeView *view = makeView(window), *left = makeView(next);
    land(view);
    waitForSheet(1);
    land(left);
    [lastSheet() choose:{1, 1, 1}];
    g_log.clear();
    post(NSWindowWillCloseNotification, next);
    expect({}, "another window's close ends nothing");
    window.shown = NO;
    post(NSWindowWillCloseNotification, window);
    settle(0.3);
    expect({"closed with its window", "preview taken back"}, "it goes with its window");
    CHECK_EQ(stored(kWelcomeSeen), -1, "unanswered");
    CHECK(waitForSheet(2) > 0.4, "and shows on a window that's left a second later");
    expect({"sheet on Next 0/1/1"}, "that one");
}

void notReadBack() {
    int writes = 0;
    g_onCall = [&](const std::string &call) {
        if (call == "setConfigInt" && ++writes == 2) throw std::runtime_error("the disk is full");
    };
    watchSettings();
    FakeWindow *window = makeWindow(@"W");
    FakeView *view = makeView(window);
    land(view);
    waitForSheet(1);
    [lastSheet() choose:{2, 1, 0}];
    g_log.clear();
    [lastSheet() done:nil];
    CHECK(stored(kDisplayStyle) == 2 && stored(kGridTileSize) == -1 && stored(kWelcomeSeen) == -1, "it stops at the one that failed");
    expect({"settings changed", "preview kept"}, "what was written shows");
    CHECK_EQ(said("[SimPlaylist] Welcome: set Grid"), 1, "the console says what was set");
    CHECK_EQ(said("[SimPlaylist] Welcome: grid_tile_size didn't read back as written; the sheet shows again next launch"), 1,
             "and what wasn't");
    land(view);
    settle(1.4);
    CHECK_EQ(sheets(), 1, "not again in this run");
}

void attachFails() {
    g_attachThrows = true;
    FakeWindow *window = makeWindow(@"W");
    FakeView *view = makeView(window);
    land(view);
    CHECK(waitFor([] { return saidLines() > 0; }), "it tries");
    CHECK_EQ(said("[SimPlaylist] Showing the welcome sheet failed: no sheet today"), 1, "and says why not");
    g_attachThrows = false;
    land(view);
    settle(1.4);
    CHECK_EQ(sheets(), 0, "not again in this run");
    CHECK_EQ(stored(kWelcomeSeen), -1, "but in the next");
    // Preferences may.
    __block int doneRuns = 0;
    g_attachThrows = true;
    showWelcomeFromPreferences(window, ^{ doneRuns++; });
    g_attachThrows = false;
    showWelcomeFromPreferences(window, ^{ doneRuns += 10; });
    CHECK_EQ(sheets(), 1, "the button works still");
    [lastSheet() skip:nil];
    CHECK_EQ(doneRuns, 10, "the one that never showed isn't told");
}

void preferences() {
    store(kDisplayStyle, 2);
    store(kGridTileSize, 0);
    FakeWindow *window = makeWindow(@"W"), *prefs = makeWindow(@"Prefs");
    FakeView *view = makeView(window);
    land(view);
    __block int doneRuns = 0;
    showWelcomeFromPreferences(nil, ^{ doneRuns += 100; });
    prefs.itsSheet = window;
    showWelcomeFromPreferences(prefs, ^{ doneRuns += 100; });
    prefs.itsSheet = nil;
    expect({}, "no window, or one with a sheet");
    showWelcomeFromPreferences(prefs, ^{
        CHECK_EQ(stored(kWelcomeSeen), 1, "told after the writes");
        doneRuns++;
    });
    expect({"sheet on Prefs 2/1/0"}, "at once, from what is stored now");
    settle(1.4);
    CHECK_EQ(sheets(), 1, "the automatic one waits");
    prefs.docked = YES;
    showWelcomeFromPreferences(prefs, ^{ doneRuns++; });
    expect({"Prefs out of the Dock", "Prefs to the front"}, "one sheet: it comes to the front");
    [lastSheet() done:nil];
    CHECK_EQ(doneRuns, 2, "both presses are told");
    CHECK_EQ(said("[SimPlaylist] Welcome: kept as it was"), 1, "nothing moved");
    expectHost({"transaction", "transaction ends"}, "one write");
    land(view);
    settle(1.4);
    CHECK_EQ(sheets(), 1, "answered there is answered");

    showWelcomeFromPreferences(prefs, ^{ doneRuns++; });
    CHECK_EQ(sheets(), 2, "but the button works still");
    int writes = 0;
    g_onCall = [&](const std::string &call) { writes += call == "setConfigInt"; };
    [lastSheet() skip:nil];
    CHECK_EQ(writes, 0, "an answered one's Skip writes nothing");
    expectHost({"transaction", "transaction ends"}, "in a transaction of nothing");
}

void preferencesCloses() {
    FakeWindow *window = makeWindow(@"W"), *prefs = makeWindow(@"Prefs");
    FakeView *view = makeView(window);
    land(view);
    __block int doneRuns = 0;
    showWelcomeFromPreferences(prefs, ^{ doneRuns++; });
    settle(1.3);
    CHECK_EQ(sheets(), 1, "the automatic one's check finds this one up");
    post(NSWindowWillCloseNotification, prefs);
    settle(0.1);
    CHECK_EQ(doneRuns, 1, "told");
    waitForSheet(2);
    CHECK(g_log.back() == "sheet on W 0/1/1", "the automatic one comes after it");
}

void quits() {
    FakeWindow *window = makeWindow(@"W");
    FakeView *view = makeView(window);
    __block int doneRuns = 0;
    land(view);
    showWelcomeFromPreferences(window, ^{ doneRuns++; });
    [lastSheet() choose:{1, 1, 1}];
    g_log.clear();
    hostShutdownGate().beginShutdown();
    [lastSheet() choose:{2, 1, 1}];
    expect({}, "no preview once quitting");
    stopWelcome();
    expect({"closed at the quit", "preview taken back"}, "closed, and the panels back on what's stored");
    CHECK_EQ(doneRuns, 0, "Preferences isn't told");
    stopWelcome();
    showWelcomeFromPreferences(window, ^{ doneRuns++; });
    land(view);
    post(NSWindowDidBecomeKeyNotification, window);
    settle(1.4);
    CHECK_EQ(sheets(), 1, "nothing after it");
    CHECK_EQ(stored(kWelcomeSeen), -1, "nothing written");
}

void quitBeforeTheFirst() {
    FakeView *view = makeView(makeWindow(@"W"));
    int reads = 0;
    g_onCall = [&](const std::string &call) { reads += call == "getConfigInt"; };
    hostShutdownGate().beginShutdown();
    land(view);
    stopWelcome();
    CHECK_EQ(reads, 0, "no config read");
    settle(1.2);
    CHECK_EQ(sheets(), 0, "no sheet");
}

// An answer that comes while the process quits is a close.
void answerAtTheQuit() {
    FakeWindow *window = makeWindow(@"W");
    land(makeView(window));
    showWelcomeFromPreferences(window, nil);
    [lastSheet() choose:{1, 1, 1}];
    g_log.clear();
    hostShutdownGate().beginShutdown();
    [lastSheet() done:nil];
    expect({"preview taken back"}, "nothing kept");
    expectHost({}, "nothing written");
}

}  // namespace

int main(int argc, char **argv) {
    [NSApplication sharedApplication];
    return runCases(argc, argv, {{"answered", answered}, {"done", done}, {"waits", waits}, {"failed-transition", failedTransition},
                                 {"window-closes", windowCloses}, {"not-read-back", notReadBack}, {"attach-fails", attachFails},
                                 {"preferences", preferences}, {"preferences-closes", preferencesCloses}, {"quits", quits},
                                 {"quit-first", quitBeforeTheFirst}, {"answer-at-quit", answerAtTheQuit}});
}
