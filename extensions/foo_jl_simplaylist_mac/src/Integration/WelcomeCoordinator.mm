//
//  WelcomeCoordinator.mm
//  foo_simplaylist_mac
//
//  See WelcomeCoordinator.h.
//

#import "WelcomeCoordinator.h"

#import "../UI/SimPlaylistController.h"
#import "../UI/SimPlaylistView.h"
#import "../UI/SimPlaylistWelcomeSheet.h"
#include "../Core/ConfigHelper.h"
#include "simplaylist/DisplayStyleOptions.h"
#include "../Core/ShutdownGate.h"
#import "../Core/SimPlaylistNotifications.h"
#include "simplaylist/WelcomeSheetPolicy.h"
#include "../Core/CoreNames.h"
#import "PlaylistCallbacks.h"
#include "SDKGuard.h"
#include "SimPlaylistSettingsLoader.h"
#import "../../../../shared/UIStyles.h"
#if SIMPLAYLIST_PROBE
#import "OpenPathProbe.h"
#endif

#include <algorithm>
#include <optional>
#include <string>
#include <vector>

#if SIMPLAYLIST_PROBE
#define WELCOME_NOTE(tag, text) spl_probe::noteWelcome(tag, text)
#else
#define WELCOME_NOTE(tag, text) ((void)0)
#endif

namespace {

using namespace simplaylist;

constexpr double kFirstCheckDelay = 1.0;  // after the first landed() (P8-7), and after a Closed for its window
constexpr double kRecheckDelay = 0.3;     // after a trigger while waiting (4.1)
constexpr double kTransitionLapse = 5.0;  // a full-screen transition with no did-notification by then counts as over

enum class Phase {
    Unchecked,  // no panel has landed yet
    Waiting,    // unanswered: a check is due, or waits for a trigger
    Showing,    // the sheet is up
    Finished,   // answered, quitting, or answered with a write that didn't read back: nothing more this process
};

// What the coordinator holds while the sheet is unanswered, and while a sheet is up. Made at the first landed() that finds
// it unanswered or at Preferences' first sheet (Z7), never freed (nothing of it runs at exit), and emptied of the watch
// once Finished.
struct Coordinator {
    std::vector<__weak SimPlaylistView *> panels;  // in the order they first landed
    // Entering or leaving full screen, each window with when its will-notification came.
    NSMapTable<NSWindow *, NSNumber *> *inTransition = [NSMapTable weakToStrongObjectsMapTable];
    NSMutableArray<id> *observers = [NSMutableArray array];
    uint64_t checkSerial = 0;  // a check queued under another serial does nothing
    bool checkPending = false;
    SimPlaylistWelcomeSheet *sheet = nil;  // while Showing, or while Preferences' sheet is up (Z7)
    bool fromPreferences = false;          // sheet is Preferences' (Z7)
    id parentObserver = nil;               // its window's NSWindowWillCloseNotification, while sheet is up
    WelcomeStored snapshot;                // read when it showed (L8)
    int64_t snapshotWelcomeSeen = 0;
    WelcomePreview preview;                // the look the panels were last given while sheet is up (D310)
    // Preferences' completions (Z7), run at sheet's end: its own, and one from each press of the button while it was up.
    NSMutableArray<dispatch_block_t> *doneBlocks = [NSMutableArray array];
};

// Main thread, both.
Phase g_phase = Phase::Unchecked;
Coordinator *g_coordinator = nullptr;

Coordinator &coordinator() {
    if (!g_coordinator) g_coordinator = new Coordinator();
    return *g_coordinator;
}

// The config key a write goes to, as the census and the probe's notes name it.
const char *configKeyOf(WelcomeKey key) {
    switch (key) {
        case WelcomeKey::DisplayStyle:
            return simplaylist_config::kDisplayStyle;
        case WelcomeKey::DisplaySize:
            return simplaylist_config::kDisplaySize;
        case WelcomeKey::GridTileSize:
            return simplaylist_config::kGridTileSize;
        case WelcomeKey::WelcomeSeen:
            return simplaylist_config::kWelcomeSeen;
    }
    return "-";
}

#if SIMPLAYLIST_PROBE
// The panel's host for the welcome_shown note: shell when its layout line says jl_host=shell.
const char *hostOf(SimPlaylistView *view) {
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        if (controller.playlistView != view) continue;
        return [[controller probeHostParams] containsString:@"shell=1"] ? "shell" : "classic";
    }
    return "classic";
}

const char *viaWord(SimPlaylistWelcomeVia via) {
    switch (via) {
        case SimPlaylistWelcomeViaKey:
            return "key";
        case SimPlaylistWelcomeViaButton:
            return "button";
        case SimPlaylistWelcomeViaQuit:
            return "quit";
        case SimPlaylistWelcomeViaWindow:
            return "window";
    }
    return "-";
}
#endif

void noteCheck(const char *reason) {
    WELCOME_NOTE("welcome_check", std::string("reason=") + reason);
    (void)reason;
}

// Nothing more this process: no check, no trigger, no panel kept.
void finishForGood() {
    g_phase = Phase::Finished;
    if (!g_coordinator) return;
    Coordinator &c = *g_coordinator;
    c.checkSerial++;
    c.checkPending = false;
    for (id token in c.observers) [[NSNotificationCenter defaultCenter] removeObserver:token];
    [c.observers removeAllObjects];
    c.panels.clear();
    [c.inTransition removeAllObjects];
}

bool windowRemembered(NSWindow *window) {
    if (!window || !g_coordinator) return false;
    for (SimPlaylistView *view : g_coordinator->panels) {
        if (view && view.window == window) return true;
    }
    return false;
}

bool viewRemembered(id object) {
    if (!object || !g_coordinator) return false;
    for (SimPlaylistView *view : g_coordinator->panels) {
        if (view && view == object) return true;
    }
    return false;
}

void remember(SimPlaylistView *view) {
    Coordinator &c = coordinator();
    for (SimPlaylistView *known : c.panels) {
        if (known == view) return;
    }
    c.panels.push_back(view);
}

void check();

// One check due at a time, while waiting.
void scheduleCheck(double delay) {
    if (g_phase != Phase::Waiting) return;
    Coordinator &c = coordinator();
    if (c.checkPending) return;
    c.checkPending = true;
    const uint64_t serial = ++c.checkSerial;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!g_coordinator || g_coordinator->checkSerial != serial) return;
        g_coordinator->checkPending = false;
        runGuarded("The welcome sheet's check", ^{
            check();
        });
    });
}

// The triggers of a check while waiting (4.1, L8). Registered once, when the first landed() finds the sheet unanswered;
// removed when Finished.
void startObserving() {
    Coordinator &c = coordinator();
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    NSOperationQueue *main = [NSOperationQueue mainQueue];
    void (^onRememberedWindow)(NSNotification *) = ^(NSNotification *note) {
        NSWindow *window = [note.object isKindOfClass:[NSWindow class]] ? (NSWindow *)note.object : nil;
        if (windowRemembered(window)) scheduleCheck(kRecheckDelay);
    };
    for (NSNotificationName name in @[
             NSWindowDidBecomeKeyNotification, NSWindowDidDeminiaturizeNotification, NSWindowDidEndSheetNotification
         ]) {
        [c.observers addObject:[center addObserverForName:name object:nil queue:main usingBlock:onRememberedWindow]];
    }
    [c.observers addObject:[center addObserverForName:NSApplicationDidBecomeActiveNotification
                                               object:nil
                                                queue:main
                                           usingBlock:^(NSNotification *) {
                                               scheduleCheck(kRecheckDelay);
                                           }]];
    // A remembered panel shown again (L8): a hidden page selected or a tab put back. Neither opens a playlist, so neither
    // lands, and nothing above fires for it in a window that's already key.
    [c.observers addObject:[center addObserverForName:SimPlaylistViewRevealedNotification
                                               object:nil
                                                queue:main
                                           usingBlock:^(NSNotification *note) {
                                               if (viewRemembered(note.object)) scheduleCheck(kRecheckDelay);
                                           }]];
    // A full-screen transition, from its will to its did: busy meanwhile (L8), and a check at its end. A failed transition
    // has no notification (only a delegate method), so a will with no did lapses after kTransitionLapse, with a check.
    for (NSNotificationName name in @[ NSWindowWillEnterFullScreenNotification, NSWindowWillExitFullScreenNotification ]) {
        [c.observers addObject:[center addObserverForName:name
                                                   object:nil
                                                    queue:main
                                               usingBlock:^(NSNotification *note) {
                                                   if (!g_coordinator) return;
                                                   if (![note.object isKindOfClass:[NSWindow class]]) return;
                                                   NSWindow *window = (NSWindow *)note.object;
                                                   NSNumber *began = @([NSProcessInfo processInfo].systemUptime);
                                                   [g_coordinator->inTransition setObject:began forKey:window];
                                                   __weak NSWindow *weakWindow = window;
                                                   dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                                                                (int64_t)(kTransitionLapse * NSEC_PER_SEC)),
                                                                  dispatch_get_main_queue(), ^{
                                                                      NSWindow *strong = weakWindow;
                                                                      if (!g_coordinator || !strong) return;
                                                                      NSMapTable *table = g_coordinator->inTransition;
                                                                      if (![[table objectForKey:strong] isEqual:began]) return;
                                                                      [table removeObjectForKey:strong];
                                                                      if (windowRemembered(strong)) {
                                                                          scheduleCheck(kRecheckDelay);
                                                                      }
                                                                  });
                                               }]];
    }
    for (NSNotificationName name in @[ NSWindowDidEnterFullScreenNotification, NSWindowDidExitFullScreenNotification ]) {
        [c.observers addObject:[center addObserverForName:name
                                                   object:nil
                                                    queue:main
                                               usingBlock:^(NSNotification *note) {
                                                   if (!g_coordinator) return;
                                                   if ([note.object isKindOfClass:[NSWindow class]]) {
                                                       [g_coordinator->inTransition removeObjectForKey:note.object];
                                                   }
                                                   onRememberedWindow(note);
                                               }]];
    }
}

// What the writes did: each one written and read back, in order, and the one that didn't read back, after which nothing
// was written.
struct WriteRun {
    std::vector<WelcomeWrite> made;
    std::optional<WelcomeWrite> unconfirmed;
    bool displayWritten = false;  // a display key was written, read back or not
};

// The plan's writes in one configStore transaction (L8), each read back through the same pin-aware read, stopping at the
// first that doesn't read back. Then one SettingsChanged post if a display key was written. No playlist call.
WriteRun runWrites(const WelcomeWritePlan &plan) {
    WriteRun run;
    {
        fb2k::objRef scope;
        try {
            auto store = fb2k::configStore::get();
            if (store.is_valid()) scope = store->acquireTransactionScope();
        } catch (const std::exception &e) {
            FB2K_console_formatter() << "[SimPlaylist] Welcome: no config transaction: " << e.what();
        } catch (...) {
            FB2K_console_formatter() << "[SimPlaylist] Welcome: no config transaction";
        }
        for (const WelcomeWrite &write : plan.writes) {
            bool confirmed = false;
            switch (write.key) {
                case WelcomeKey::DisplayStyle:
                case WelcomeKey::GridTileSize: {
                    const std::optional<DisplayStyleKey> key = welcomeDisplayStyleKey(write.key);
                    if (!key) break;
                    storeDisplayStyleKeyWrite({*key, (long)write.value});
                    run.displayWritten = true;
                    confirmed = simplaylist_config::getConfigInt(configKeyOf(write.key), write.value ^ 1) == write.value;
                    break;
                }
                case WelcomeKey::DisplaySize:
                    run.displayWritten = true;
                    confirmed = simplaylist_config::setConfigIntConfirmed(simplaylist_config::kDisplaySize, write.value);
                    break;
                case WelcomeKey::WelcomeSeen:
                    confirmed = simplaylist_config::setConfigIntConfirmed(simplaylist_config::kWelcomeSeen, write.value);
                    break;
            }
            if (!confirmed) {
                run.unconfirmed = write;
                break;
            }
            run.made.push_back(write);
        }
    }
    if (plan.postSettingsChanged && run.displayWritten) {
        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    }
    return run;
}

// The panels' row height for a row size, as the loader gives it (SimPlaylistSettingsLoader.mm's loadSettings).
double previewRowHeight(long size) {
    return (double)fb2k_ui::rowHeight(static_cast<fb2k_ui::SizeVariant>(size));
}

// A control of the sheet changed (D310): the look it gives against the snapshot, to every panel when it differs from the
// last one given, each panel guarded on its own. A panel previewing already shows it; a visible one that follows the
// global style begins its preview (SimPlaylistController's welcomePreviewShow:). Nothing is written. Nothing once
// quitting, or for a sheet that isn't the one up.
void previewChanged(SimPlaylistWelcomeSheet *sheet, const WelcomeValues &values) {
    if (!g_coordinator || !sheet || g_coordinator->sheet != sheet || hostIsShuttingDown()) return;
    Coordinator &c = *g_coordinator;
    const PreviewLook look = welcomePreviewLook(values, c.snapshot, previewRowHeight);
    if (!c.preview.change(look)) return;
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_controllers()) {
        runGuarded("The welcome sheet's preview", ^{
            [controller welcomePreviewShow:look];
        });
    }
}

// The sheet ended (D310): each panel's preview kept, after Done's writes, or reverted, each panel guarded on its own; a
// panel with no preview does nothing, so one that came while the sheet was up and never previewed, or went, leaves nothing.
// Nothing when nothing was previewed.
void endPreviews(const std::optional<WelcomePreviewEnd> &end) {
    if (!end) return;
    const BOOL keep = *end == WelcomePreviewEnd::Keep;
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_controllers()) {
        runGuarded("Ending the welcome sheet's preview", ^{
            [controller welcomePreviewEndKeeping:keep];
        });
    }
}

// Preferences' completions (Z7), each guarded: the page's reload of its controls.
void runDone(NSArray<dispatch_block_t> *blocks) {
    for (dispatch_block_t block in blocks) {
        runGuarded("Preferences after the welcome sheet", ^{
            block();
        });
    }
}

// The sheet ended. Closed (or anything once quitting) writes nothing; Done and Skip write what welcomeWrites says against
// the snapshot. Then Preferences' completions, but at the quit.
void sheetEnded(SimPlaylistWelcomeSheet *sheet, WelcomeOutcome outcome, const WelcomeValues &values,
                SimPlaylistWelcomeVia via) {
    if (!g_coordinator || !sheet || g_coordinator->sheet != sheet) return;
    Coordinator &c = *g_coordinator;
    if (c.parentObserver) [[NSNotificationCenter defaultCenter] removeObserver:c.parentObserver];
    c.parentObserver = nil;
    c.sheet = nil;
    const bool fromPreferences = c.fromPreferences;
    c.fromPreferences = false;
    NSArray<dispatch_block_t> *done = [c.doneBlocks copy];
    [c.doneBlocks removeAllObjects];
    // The answer came from inside the sheet's own window (a key event, a button's action): the sheet and its window
    // outlive that event, and go a turn later.
    dispatch_async(dispatch_get_main_queue(), ^{
        (void)sheet;
    });

    const bool quitting = hostIsShuttingDown();
    // How the panels' previews end (D310): kept after Done's writes, reverted otherwise.
    const std::optional<WelcomePreviewEnd> previewEnd = c.preview.end(outcome, quitting);
    if (outcome == WelcomeOutcome::Closed || quitting) {
        const SimPlaylistWelcomeVia closedVia = quitting ? SimPlaylistWelcomeViaQuit : via;
        // Nothing written: each panel back on the stored settings, at the quit before the panels save their positions.
        endPreviews(previewEnd);
        WELCOME_NOTE("welcome_end", std::string("outcome=closed via=") + viaWord(closedVia) + " writes=- readback=-");
        if (closedVia == SimPlaylistWelcomeViaQuit) {
            finishForGood();
            return;
        }
        if (fromPreferences) {
            // The Preferences window went (Z7): the automatic sheet's watch goes on as it was, and if it was waiting for
            // this sheet to end, it checks again.
            if (g_phase == Phase::Waiting) scheduleCheck(kFirstCheckDelay);
        } else {
            // Its window went (L8): unanswered, and it may show again this session, on a window that's left.
            g_phase = Phase::Waiting;
            scheduleCheck(kFirstCheckDelay);
        }
        runDone(done);
        return;
    }

#if SIMPLAYLIST_PROBE
    WelcomeWritePlan plan = welcomeWrites(outcome, values, c.snapshot, c.snapshotWelcomeSeen);
    // Z6's negative control (p8-design L5), only with the plan's welcome_fault: Skip writes display_size too, a size other
    // than the snapshot's, before welcome_seen. The welcome trial's verdict must fail on it.
    if (outcome == WelcomeOutcome::Skip && spl_probe::welcomeFaultExtraWrite()) {
        const WelcomeWrite extra{WelcomeKey::DisplaySize, (welcomeRowSize(c.snapshot.displaySize) + 1) % 3};
        const auto seen = std::find_if(plan.writes.begin(), plan.writes.end(),
                                       [](const WelcomeWrite &write) { return write.key == WelcomeKey::WelcomeSeen; });
        plan.writes.insert(seen, extra);
    }
#else
    const WelcomeWritePlan plan = welcomeWrites(outcome, values, c.snapshot, c.snapshotWelcomeSeen);
#endif
    const WriteRun run = runWrites(plan);
    // Done: the SettingsChanged inside the writes found each panel showing the look, which its load kept over what's now
    // stored, so the keep applies nothing where the writes took. Skip: back on the stored settings.
    endPreviews(previewEnd);
    // Answered, here or in Preferences (Z7): no automatic sheet for the rest of the process.
    finishForGood();

    if (outcome == WelcomeOutcome::Done) {
        FB2K_console_formatter() << "[SimPlaylist] Welcome: " << welcomeDoneSummary(run.made).c_str();
    }
    if (run.unconfirmed) {
        FB2K_console_formatter() << "[SimPlaylist] Welcome: " << configKeyOf(run.unconfirmed->key)
                                 << " didn't read back as written; the sheet shows again next launch";
    }
#if SIMPLAYLIST_PROBE
    std::string written;
    for (const WelcomeWrite &write : run.made) written += (written.empty() ? "" : ",") + std::string(configKeyOf(write.key));
    if (run.unconfirmed) written += (written.empty() ? "" : ",") + std::string(configKeyOf(run.unconfirmed->key));
    WELCOME_NOTE("welcome_end", std::string("outcome=") + (outcome == WelcomeOutcome::Done ? "done" : "skip") +
                                    " via=" + viaWord(via) + " writes=" + (written.empty() ? "-" : written) +
                                    " readback=" + (run.unconfirmed ? configKeyOf(run.unconfirmed->key) : "ok"));
#endif
    runDone(done);
}

// The values the sheet preselects from and its writes go by (L8), read now, pin-aware, as the panels read them. No
// Browsing switch (P9-2).
WelcomeStored readStored() {
    WelcomeStored stored;
    stored.displayStyle =
        simplaylist_config::getConfigInt(simplaylist_config::kDisplayStyle, simplaylist_config::kDefaultDisplayStyle);
    stored.displaySize =
        simplaylist_config::getConfigInt(simplaylist_config::kDisplaySize, simplaylist_config::kDefaultDisplaySize);
    stored.gridTileSize =
        simplaylist_config::getConfigInt(simplaylist_config::kGridTileSize, simplaylist_config::kDefaultGridTileSize);
    return stored;
}

// Attaches a sheet to parent (not nil: a nil object would watch every window's close), preselected from stored, the
// snapshot its writes go by with welcomeSeen (L8), and notes welcome_shown, shownFields first (probe builds). false, with
// nothing kept up and welcome_end noted, when attaching threw: nothing written.
bool attach(NSWindow *parent, const WelcomeStored &stored, int64_t welcomeSeen, bool fromPreferences,
            const std::string &shownFields) {
    Coordinator &c = coordinator();
    const WelcomeValues preselected = welcomePreselection(stored);

    SimPlaylistWelcomeSheet *sheet = [[SimPlaylistWelcomeSheet alloc] initWithValues:preselected];
    c.sheet = sheet;
    c.fromPreferences = fromPreferences;
    c.snapshot = stored;
    c.snapshotWelcomeSeen = welcomeSeen;
    c.preview = WelcomePreview{};
    __weak SimPlaylistWelcomeSheet *weakSheet = sheet;
    // Each change of its controls previewed on the panels (D310).
    sheet.changeHandler = ^(WelcomeValues values) {
        SimPlaylistWelcomeSheet *strong = weakSheet;
        runGuarded("The welcome sheet's preview", ^{
            previewChanged(strong, values);
        });
    };
    c.parentObserver = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowWillCloseNotification
                                                                         object:parent
                                                                          queue:[NSOperationQueue mainQueue]
                                                                     usingBlock:^(NSNotification *) {
                                                                         SimPlaylistWelcomeSheet *strong = weakSheet;
                                                                         if (!strong) return;
                                                                         [strong endClosedVia:SimPlaylistWelcomeViaWindow];
                                                                     }];
#if SIMPLAYLIST_PROBE
    const WelcomeSizeControl size = welcomeSizeControl(preselected.style);
    WELCOME_NOTE("welcome_shown", shownFields + " pre_style=" + std::to_string(preselected.style) +
                                      " pre_size=" + std::to_string(welcomeSizeValue(preselected)) +
                                      " size_key=" + configKeyOf(size.key));
#endif
    (void)shownFields;

    const bool begun = runGuarded("Showing the welcome sheet", ^{
        [sheet beginOnWindow:parent
                  completion:^(WelcomeOutcome outcome, WelcomeValues values, SimPlaylistWelcomeVia via) {
                      SimPlaylistWelcomeSheet *strong = weakSheet;
                      runGuarded("The welcome sheet's answer", ^{
                          sheetEnded(strong, outcome, values, via);
                      });
                  }];
    });
    if (!begun && c.sheet == sheet) {
        if (c.parentObserver) [[NSNotificationCenter defaultCenter] removeObserver:c.parentObserver];
        c.parentObserver = nil;
        c.sheet = nil;
        c.fromPreferences = false;
        WELCOME_NOTE("welcome_end", std::string("outcome=closed via=exception writes=- readback=-"));
        return false;
    }
    return true;
}

// Shows the sheet on view's window, preselected from the stored values read now: the snapshot its writes go by (L8).
void show(SimPlaylistView *view, size_t chosen, size_t panelCount, int64_t welcomeSeen) {
    NSWindow *parent = view.window;
    if (!parent) return;
    const WelcomeStored stored = readStored();
    g_phase = Phase::Showing;
    std::string shownFields;
#if SIMPLAYLIST_PROBE
    shownFields = std::string("kind=auto host=") + hostOf(view) + " panels=" + std::to_string(panelCount) +
                  " chosen=" + std::to_string(chosen);
#endif
    (void)chosen;
    (void)panelCount;
    // Nothing written when attaching threw; it tries again next launch (2.6).
    if (!attach(parent, stored, welcomeSeen, false, shownFields)) finishForGood();
}

// Whether the sheet shows now (core/simplaylist/WelcomeSheetPolicy.h's welcomeStep), from the panels remembered and their windows.
void check() {
    if (g_phase != Phase::Waiting) return;
    Coordinator &c = coordinator();
    WelcomeSituation situation;
    situation.quitting = hostIsShuttingDown();
    situation.welcomeSeen =
        situation.quitting ? 0 : simplaylist_config::getConfigInt(simplaylist_config::kWelcomeSeen, 0);
    situation.sheetUp = c.sheet != nil;
    situation.appModal = NSApp.modalWindow != nil;
    std::vector<SimPlaylistView *> views;  // in step with situation.panels
    std::vector<__weak SimPlaylistView *> alive;
    for (SimPlaylistView *view : c.panels) {
        if (!view) continue;
        alive.push_back(view);
        views.push_back(view);
        NSWindow *window = view.window;
        WelcomePanel panel;
        panel.viewHidden = view.isHiddenOrHasHiddenAncestor;
        panel.windowVisible = window != nil && window.isVisible;
        panel.windowMiniaturized = window != nil && window.isMiniaturized;
        panel.keyWindow = window != nil && window.isKeyWindow;
        panel.windowHasSheet = window != nil && window.attachedSheet != nil;
        panel.windowInFullScreenTransition = window != nil && [c.inTransition objectForKey:window] != nil;
        situation.panels.push_back(panel);
    }
    c.panels = alive;

    const WelcomeStepResult result = welcomeStep(situation);
    switch (result.step) {
        case WelcomeStep::Quitting:
            noteCheck("quitting");
            finishForGood();
            return;
        case WelcomeStep::Answered:
            noteCheck("answered");
            finishForGood();
            return;
        case WelcomeStep::Showing:
            noteCheck("showing");
            return;
        case WelcomeStep::NoPanel:
            noteCheck("no_panel");
            return;
        case WelcomeStep::Hidden:
            noteCheck("hidden");
            return;
        case WelcomeStep::Busy:
            noteCheck("busy");
            return;
        case WelcomeStep::Show:
            if (result.panel && *result.panel < views.size()) {
                show(views[*result.panel], *result.panel, views.size(), situation.welcomeSeen);
            }
            return;
    }
}

void noteLanded(SimPlaylistView *view) {
    switch (g_phase) {
        case Phase::Finished:
            return;
        case Phase::Unchecked: {
            if (hostIsShuttingDown()) {
                noteCheck("quitting");
                finishForGood();
                return;
            }
            // The one read an answered profile pays.
            if (welcomeAnswered(simplaylist_config::getConfigInt(simplaylist_config::kWelcomeSeen, 0))) {
                noteCheck("answered");
                finishForGood();
                return;
            }
            remember(view);
            g_phase = Phase::Waiting;
            startObserving();
            noteCheck("scheduled");
            scheduleCheck(kFirstCheckDelay);
            return;
        }
        case Phase::Waiting:
            remember(view);
            scheduleCheck(kRecheckDelay);
            return;
        case Phase::Showing:
            remember(view);
            return;
    }
}

}  // namespace

namespace simplaylist {

void welcomeNoteLanded(SimPlaylistView *view) {
    if (g_phase == Phase::Finished || !view) return;
    runGuarded("The welcome sheet", ^{
        noteLanded(view);
    });
}

void showWelcomeFromPreferences(NSWindow *parent, dispatch_block_t done) {
    runGuarded("Showing the welcome sheet from Preferences", ^{
        if (hostIsShuttingDown()) return;
        Coordinator &c = coordinator();
        if (c.sheet) {
            // One sheet at a time (4.6): the one up comes to the front, and the page reloads at its end.
            if (done) [c.doneBlocks addObject:[done copy]];
            NSWindow *host = c.sheet.window.sheetParent;
            if (host.isMiniaturized) [host deminiaturize:nil];
            [host makeKeyAndOrderFront:nil];
            return;
        }
        // Someone else's sheet on the Preferences window: AppKit would queue this one behind it.
        if (!parent || parent.attachedSheet) return;
        const WelcomeStored stored = readStored();
        const int64_t welcomeSeen = simplaylist_config::getConfigInt(simplaylist_config::kWelcomeSeen, 0);
        if (done) [c.doneBlocks addObject:[done copy]];
        if (!attach(parent, stored, welcomeSeen, true, "kind=prefs host=- panels=- chosen=-")) {
            [c.doneBlocks removeAllObjects];
        }
    });
}

void stopWelcome() {
    // Preferences' sheet can be up once the automatic one's watch has finished (Z7).
    if (g_phase == Phase::Finished && !(g_coordinator && g_coordinator->sheet)) return;
    runGuarded("Closing the welcome sheet", ^{
        SimPlaylistWelcomeSheet *sheet = g_coordinator ? g_coordinator->sheet : nil;
        if (sheet) [sheet endClosedVia:SimPlaylistWelcomeViaQuit];
    });
    finishForGood();
}

#if SIMPLAYLIST_PROBE
SimPlaylistWelcomeSheet *probeWelcomeSheet() {
    return g_coordinator ? g_coordinator->sheet : nil;
}
#endif

}  // namespace simplaylist
