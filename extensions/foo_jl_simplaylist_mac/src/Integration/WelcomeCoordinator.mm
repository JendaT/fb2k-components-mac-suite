//
//  WelcomeCoordinator.mm
//  foo_simplaylist_mac
//
//  See WelcomeCoordinator.h. When the sheet shows and what its answer does is core/simplaylist/WelcomeFlow.h's; this side
//  has the panels' views and windows, the notifications and the sheet.
//

#import "WelcomeCoordinator.h"

#import "../UI/SimPlaylistController.h"
#import "../UI/SimPlaylistView.h"
#import "../UI/SimPlaylistWelcomeSheet.h"
#include "../Core/ShutdownGate.h"
#import "../Core/SimPlaylistNotifications.h"
#include "simplaylist/WelcomeFlow.h"
#include "../Core/CoreNames.h"
#include "HostServices.h"
#import "PlaylistCallbacks.h"
#include "SDKGuard.h"
#include "simplaylist/fb2k/WelcomeTransaction.h"
#if SIMPLAYLIST_PROBE
#import "OpenPathProbe.h"
#endif

#include <algorithm>
#include <vector>

namespace {

using namespace simplaylist;

#if SIMPLAYLIST_PROBE
// The panel's host for the welcome_shown note: shell when its layout line says jl_host=shell.
const char *hostOf(NSView *view) {
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_probeControllers()) {
        if (controller.playlistView != view) continue;
        return [[controller probeHostParams] containsString:@"shell=1"] ? "shell" : "classic";
    }
    return "classic";
}
#endif

class Windows final : public WelcomeFlow::Host {
public:
    // Set once, right after the flow is made with this.
    WelcomeFlow *flow = nullptr;

    void remember(NSView *view) {
        if (!remembered(view)) m_panels.push_back(view);
    }
    SimPlaylistWelcomeSheet *sheet() const { return m_sheet; }

    void begin(NSWindow *parent, const WelcomeValues &preselected) {
        SimPlaylistWelcomeSheet *sheet = [[SimPlaylistWelcomeSheet alloc] initWithValues:preselected];
        m_sheet = sheet;
        __weak SimPlaylistWelcomeSheet *weakSheet = sheet;
        // Each change of its controls previewed on the panels (D310).
        sheet.changeHandler = ^(WelcomeValues values) {
            if (!isUp(weakSheet)) return;
            runGuarded("The welcome sheet's preview", ^{
                flow->changed(values);
            });
        };
        m_parentObserver = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowWillCloseNotification
                                                                             object:parent
                                                                              queue:[NSOperationQueue mainQueue]
                                                                         usingBlock:^(NSNotification *) {
                                                                             [weakSheet endClosedVia:SimPlaylistWelcomeViaWindow];
                                                                         }];
        [sheet beginOnWindow:parent
                  completion:^(WelcomeOutcome outcome, WelcomeValues values, SimPlaylistWelcomeVia via) {
                      if (!isUp(weakSheet)) return;
                      runGuarded("The welcome sheet's answer", ^{
                          flow->ended(outcome, values, static_cast<WelcomeVia>(via));
                      });
                  }];
    }

    // --- WelcomeFlow::Host ---

    std::vector<WelcomePanel> panels() override {
        std::vector<WelcomePanel> panels;
        std::vector<__weak NSView *> alive;
        m_checked.clear();
        for (NSView *view : m_panels) {
            if (!view) continue;
            alive.push_back(view);
            m_checked.push_back(view);
            NSWindow *window = view.window;
            WelcomePanel panel;
            panel.viewHidden = view.isHiddenOrHasHiddenAncestor;
            panel.windowVisible = window != nil && window.isVisible;
            panel.windowMiniaturized = window != nil && window.isMiniaturized;
            panel.keyWindow = window != nil && window.isKeyWindow;
            panel.windowHasSheet = window != nil && window.attachedSheet != nil;
            panel.windowInFullScreenTransition = window != nil && [m_inTransition objectForKey:window] != nil;
            panels.push_back(panel);
        }
        m_panels = alive;
        return panels;
    }
    bool appModal() override { return NSApp.modalWindow != nil; }
    void beginOnPanel(size_t panel, const WelcomeValues &preselected) override {
        NSView *view = m_checked.at(panel);
        begin(view.window, preselected);
    }
    void sheetGone() override {
        if (m_parentObserver) [[NSNotificationCenter defaultCenter] removeObserver:m_parentObserver];
        m_parentObserver = nil;
        // The answer came from inside the sheet's own window (a key event, a button's action): the sheet and its window
        // outlive that event, and go a turn later.
        SimPlaylistWelcomeSheet *sheet = m_sheet;
        m_sheet = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            (void)sheet;
        });
    }
    void bringSheetToFront() override {
        NSWindow *host = m_sheet.window.sheetParent;
        if (host.isMiniaturized) [host deminiaturize:nil];
        [host makeKeyAndOrderFront:nil];
    }

    // Each panel guarded on its own. A panel previewing already shows it; a visible one that follows the global style begins
    // its preview (SimPlaylistController's welcomePreviewShow:); one with no preview has nothing to end.
    void preview(const PreviewLook &look) override {
        for (SimPlaylistController *controller in SimPlaylistCallbackManager_controllers()) {
            guarded("The welcome sheet's preview", [&] { [controller welcomePreviewShow:look]; });
        }
        for (const auto &panel : openPanels().alive()) {
            guarded("The welcome sheet's preview", [&] { panel->previewLook(look); });
        }
    }
    void endPreviews(bool keep) override {
        for (SimPlaylistController *controller in SimPlaylistCallbackManager_controllers()) {
            guarded("Ending the welcome sheet's preview", [&] { [controller welcomePreviewEndKeeping:keep]; });
        }
        for (const auto &panel : openPanels().alive()) {
            guarded("Ending the welcome sheet's preview", [&] { panel->endLook(keep); });
        }
    }

    void watch() override;
    void stopWatching() override {
        for (id token in m_observers) [[NSNotificationCenter defaultCenter] removeObserver:token];
        [m_observers removeAllObjects];
        m_panels.clear();
        m_checked.clear();
        [m_inTransition removeAllObjects];
    }

    void transaction(const std::function<void()> &body) override { inWelcomeTransaction(body); }
    void settingsChanged() override {
        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    }
    void say(const std::string &line) override { FB2K_console_formatter() << "[SimPlaylist] Welcome: " << line.c_str(); }
    bool guarded(const char *what, const std::function<void()> &body) override {
        return jl::simplaylist::runGuarded(what, body);
    }

#if SIMPLAYLIST_PROBE
    void note(const char *tag, const std::string &line) override { spl_probe::noteWelcome(tag, line); }
    std::string panelNote(size_t panel) override {
        NSView *view = m_checked.at(panel);
        return std::string("host=") + hostOf(view);
    }
    // Z6's negative control (p8-design L5), only with the plan's welcome_fault: Skip writes display_size too, a size other
    // than the snapshot's, before welcome_seen. The welcome trial's verdict must fail on it.
    void amend(WelcomeWritePlan &plan, WelcomeOutcome outcome, const WelcomeStored &stored) override {
        if (outcome != WelcomeOutcome::Skip || !spl_probe::welcomeFaultExtraWrite()) return;
        const WelcomeWrite extra{WelcomeKey::DisplaySize, (welcomeRowSize(stored.displaySize) + 1) % 3};
        const auto seen = std::find_if(plan.writes.begin(), plan.writes.end(),
                                       [](const WelcomeWrite &write) { return write.key == WelcomeKey::WelcomeSeen; });
        plan.writes.insert(seen, extra);
    }
#endif

private:
    bool isUp(SimPlaylistWelcomeSheet *sheet) const { return sheet && sheet == m_sheet; }
    bool remembered(id view) const {
        if (!view) return false;
        for (NSView *known : m_panels) {
            if (known == view) return true;
        }
        return false;
    }
    bool windowRemembered(NSWindow *window) const {
        if (!window) return false;
        for (NSView *view : m_panels) {
            if (view && view.window == window) return true;
        }
        return false;
    }
    void windowMayShow(id window) {
        if ([window isKindOfClass:[NSWindow class]] && windowRemembered(window)) flow->recheck();
    }
    void transitionBegan(id object);
    void observe(NSNotificationName name, void (^block)(id object)) {
        [m_observers addObject:[[NSNotificationCenter defaultCenter] addObserverForName:name
                                                                                 object:nil
                                                                                  queue:[NSOperationQueue mainQueue]
                                                                             usingBlock:^(NSNotification *note) {
                                                                                 block(note.object);
                                                                             }]];
    }

    std::vector<__weak NSView *> m_panels;  // in the order they first landed
    std::vector<__weak NSView *> m_checked; // those panels() last told of
    // Entering or leaving full screen, each window with when its will-notification came.
    NSMapTable<NSWindow *, NSNumber *> *m_inTransition = [NSMapTable weakToStrongObjectsMapTable];
    NSMutableArray<id> *m_observers = [NSMutableArray array];
    SimPlaylistWelcomeSheet *m_sheet = nil;  // while it's up, the automatic one or Preferences' (Z7)
    id m_parentObserver = nil;               // its window's NSWindowWillCloseNotification
};

// The triggers of a check while waiting (4.1, L8).
void Windows::watch() {
    void (^onWindow)(id) = ^(id window) {
        windowMayShow(window);
    };
    observe(NSWindowDidBecomeKeyNotification, onWindow);
    observe(NSWindowDidDeminiaturizeNotification, onWindow);
    observe(NSWindowDidEndSheetNotification, onWindow);
    observe(NSApplicationDidBecomeActiveNotification, ^(id) {
        flow->recheck();
    });
    // A remembered panel shown again (L8): a hidden page selected or a tab put back. Neither opens a playlist, so neither
    // lands, and nothing above fires for it in a window that's already key.
    observe(SimPlaylistViewRevealedNotification, ^(id view) {
        if (remembered(view)) flow->recheck();
    });
    // A full-screen transition, from its will to its did: busy meanwhile (L8), and a check at its end.
    void (^began)(id) = ^(id window) {
        transitionBegan(window);
    };
    observe(NSWindowWillEnterFullScreenNotification, began);
    observe(NSWindowWillExitFullScreenNotification, began);
    void (^over)(id) = ^(id window) {
        if ([window isKindOfClass:[NSWindow class]]) [m_inTransition removeObjectForKey:window];
        windowMayShow(window);
    };
    observe(NSWindowDidEnterFullScreenNotification, over);
    observe(NSWindowDidExitFullScreenNotification, over);
}

// A failed transition has no notification (only a delegate method), so a will with no did lapses, with a check.
void Windows::transitionBegan(id object) {
    if (![object isKindOfClass:[NSWindow class]]) return;
    NSNumber *began = @([NSProcessInfo processInfo].systemUptime);
    [m_inTransition setObject:began forKey:(NSWindow *)object];
    __weak NSWindow *weakWindow = (NSWindow *)object;
    const int64_t lapse = WelcomeFlow::kTransitionLapse.count() * (int64_t)NSEC_PER_MSEC;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, lapse), dispatch_get_main_queue(), ^{
        NSWindow *window = weakWindow;
        if (!window || ![[m_inTransition objectForKey:window] isEqual:began]) return;
        [m_inTransition removeObjectForKey:window];
        windowMayShow(window);
    });
}

struct Welcome {
    Windows windows;
    WelcomeFlow flow{windows, hostExecutor(), hostQuitGate(), hostSettings()};
    Welcome() { windows.flow = &flow; }
};

Welcome &welcome() {
    static auto *made = new Welcome();  // never destroyed: nothing of it runs at exit
    return *made;
}

}  // namespace

namespace simplaylist {

void welcomeNoteLanded(NSView *view) {
    if (!view || welcome().flow.finished()) return;
    runGuarded("The welcome sheet", ^{
        if (welcome().flow.landed()) welcome().windows.remember(view);
    });
}

void showWelcomeFromPreferences(NSWindow *parent, dispatch_block_t done) {
    runGuarded("Showing the welcome sheet from Preferences", ^{
        WelcomeFlow::Told told;
        if (done) told = [block = (dispatch_block_t)[done copy]] { block(); };
        // Someone else's sheet on the Preferences window: AppKit would queue this one behind it.
        WelcomeFlow::Begin begin;
        if (parent && !parent.attachedSheet) {
            begin = [parent](const WelcomeValues &preselected) { welcome().windows.begin(parent, preselected); };
        }
        welcome().flow.showFromPreferences(std::move(told), begin);
    });
}

void stopWelcome() {
    // Preferences' sheet can be up once the automatic one's watch has finished (Z7).
    if (welcome().flow.finished() && !welcome().flow.sheetUp()) return;
    runGuarded("Closing the welcome sheet", ^{
        [welcome().windows.sheet() endClosedVia:SimPlaylistWelcomeViaQuit];
    });
    welcome().flow.stop();
}

#if SIMPLAYLIST_PROBE
SimPlaylistWelcomeSheet *probeWelcomeSheet() { return welcome().windows.sheet(); }
#endif

}  // namespace simplaylist
