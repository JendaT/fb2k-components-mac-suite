//
//  StatusHost.mm
//  foo_simplaylist_mac
//
//  See StatusHost.h. Everything here but the adapter's on_status_changed and the two queueing checks runs on main, as
//  every provider call does (the header's threading contract).
//

#import "StatusHost.h"

#include "HostServices.h"
#import "PlaylistCallbacks.h"
#import "../UI/SimPlaylistController+Status.h"
#import "../UI/SimPlaylistStatusPill.h"
#import "../Core/SimPlaylistNotifications.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/PlaylistRef.h"
#include "../Core/ShutdownGate.h"
#include "simplaylist/StatusFlow.h"
#include "simplaylist/fb2k/StatusProvidersSdk.h"
#include "Services.h"
#include "../Core/CoreNames.h"
#include "SDKGuard.h"
#include "SdkPlaylistHost.h"
#if SIMPLAYLIST_PROBE
#include "OpenPathProbe.h"
#endif

#include <optional>
#include <vector>

namespace status = simplaylist::status;

namespace {

// --- The panels ---

// Those that core's controller runs, which are told first, and the others.
class Panels final : public StatusPanels {
public:
    // With the active playlist read once (section 3, "Facts").
    std::vector<status::PanelFacts> facts() override {
        const std::optional<simplaylist::PlaylistRef> active = simplaylist::SdkPlaylistHost().activePlaylist();
        std::vector<status::PanelFacts> facts = m_open.facts();
        for (SimPlaylistController *controller in SimPlaylistCallbackManager_controllers()) {
            facts.push_back([controller statusFactsWithActive:active]);
        }
        return facts;
    }
    bool anyDrawn() override {
        if (m_open.anyDrawn()) return true;
        for (SimPlaylistController *controller in SimPlaylistCallbackManager_controllers()) {
            if (controller.statusDrawOrder != status::kNoPanel) return true;
        }
        return false;
    }
    bool has(status::PanelId panel) override { return m_open.has(panel) || withId(panel) != nil; }
    status::PanelId pillPanel() override {
        SimPlaylistController *panel = m_pillPanel;
        return panel ? panel.statusDrawOrder : m_open.pillPanel();
    }

    void closePopover() override {
        m_open.closePopover();
        [m_pill closePopover];
    }
    void hidePill() override {
        m_open.hidePill();
        if (SimPlaylistController *panel = m_pillPanel) {
            [panel statusHidePill];
        } else {
            [m_pill hidePill];  // its panel is gone, and the pill may not be yet
        }
    }
    void showLine(status::PanelId panel, const status::Line &line, bool stale) override {
        m_open.showLine(panel, line, stale);
        [withId(panel) statusShowLine:line stale:stale];
    }
    bool setPillPanel(status::PanelId panel, bool shownNow) override {
        SimPlaylistController *target = withId(panel);
        if (shownNow || target != m_pillPanel) {
            SPL_MARK(status_pill, target ? 1 : 0, (int32_t)panel, shownNow ? 1 : 0);
        }
        m_pillPanel = target;
        m_pill = [target statusPillView];
        const bool open = m_open.setPillPanel(target ? status::kNoPanel : panel, shownNow);
        return open || m_pill != nil;
    }
    void setItems(const std::vector<status::Item> &items) override {
        m_open.setItems(items);
        [m_pill setPopoverItems:items];
    }

    void found(size_t providers) override {
        SPL_MARK(status_enum, (int32_t)providers);
        if (providers == 0) return;
        // A panel shown again (a hidden shell page selected, a tab put back) may take the pill: one hop later, once AppKit
        // has finished with the views.
        m_revealObserver = [[NSNotificationCenter defaultCenter] addObserverForName:SimPlaylistViewRevealedNotification
                                                                             object:nil
                                                                              queue:nil
                                                                         usingBlock:^(NSNotification *) {
                                                                             simplaylistStatusQueuePanelsChanged();
                                                                         }];
    }
#if SIMPLAYLIST_PROBE
    void didRead(const status::HostState &state) override {
        SPL_MARK(status_read, state.shown ? 1 : 0, state.stale ? 1 : 0, state.popoverOpen ? 1 : 0);
    }
    // The status trial's negative control (the plan's status_fault "nocoalesce"): every change read at once.
    int64_t readIntervalMs() override { return spl_probe::statusNocoalesce() ? 0 : StatusPanels::readIntervalMs(); }
#endif
    void stop() override {
        if (m_revealObserver) [[NSNotificationCenter defaultCenter] removeObserver:m_revealObserver];
        m_revealObserver = nil;
        closePopover();
    }

private:
    // The registered panel with this draw order, the pill's own first.
    SimPlaylistController *withId(status::PanelId panel) {
        if (panel == status::kNoPanel) return nil;
        SimPlaylistController *current = m_pillPanel;
        if (current && current.statusDrawOrder == panel) return current;
        for (SimPlaylistController *controller in SimPlaylistCallbackManager_controllers()) {
            if (controller.statusDrawOrder == panel) return controller;
        }
        return nil;
    }

    OpenPanels &m_open = simplaylist::openPanels();
    // Weak (C3), so a panel let go of goes, its dealloc's hook with it.
    __weak SimPlaylistController *m_pillPanel = nil;
    __weak SimPlaylistStatusPill *m_pill = nil;
    id m_revealObserver = nil;
};

struct StatusHost {
    jl::simplaylist::StatusProvidersSdk providers;
    Panels panels;
    const std::shared_ptr<jl::Clock> clock = jl::makeClock();
    StatusFlow flow{providers, panels, simplaylist::hostExecutor(), *clock, simplaylist::hostQuitGate()};
};

StatusHost &host() {
    static StatusHost *instance = new StatusHost();  // never destroyed (D2)
    return *instance;
}

bool registered(SimPlaylistController *controller) {
    if (!controller) return false;
    for (SimPlaylistController *c in SimPlaylistCallbackManager_controllers()) {
        if (c == controller) return true;
    }
    return false;
}

}  // namespace

StatusFlow *simplaylist::statusFlow() { return &host().flow; }

bool simplaylistStatusWantsFirstDraw() { return host().flow.wantsFirstDraw(); }

void simplaylistStatusPanelDrew(SimPlaylistController *controller) {
    host().flow.panelDrew(registered(controller));
}

void simplaylistStatusQueuePanelsChanged() { host().flow.queuePanelsChanged(); }
void simplaylistStatusPanelsChanged() { host().flow.panelsChanged(); }

void simplaylistStatusPillWillOpen(SimPlaylistController *controller) {
    host().flow.pillWillOpen(controller.statusDrawOrder);
}
void simplaylistStatusPillDidClose(SimPlaylistController *) { host().flow.pillDidClose(); }
void simplaylistStatusPillPanelGone(SimPlaylistController *controller) {
    host().flow.pillPanelGone(controller.statusDrawOrder);
}

void simplaylistStopStatusForQuit() { host().flow.stopForQuit(); }

#if SIMPLAYLIST_PROBE

SimPlaylistProbeStatusCounts simplaylistProbeStatusCounts() {
    const StatusFlow::Counts flow = host().flow.counts();
    SimPlaylistProbeStatusCounts counts;
    counts.enumerated = flow.looked;
    counts.providers = (unsigned)flow.providers;
    counts.quitting = flow.stopped;
    counts.reads = flow.reads;
    counts.itemReads = flow.itemReads;
    counts.panelHops = flow.panelHops;
    counts.firstDrawHops = flow.firstDrawHops;
    counts.pillPanel = host().panels.pillPanel();
    counts.stops = flow.stops;
    return counts;
}

void simplaylistProbeStatusStop(bool skipGuard) {
    if (!skipGuard) {
        simplaylistStopStatusForQuit();
        return;
    }
    // The negative control: the stop's unregister, with nothing set that guards a late callback.
    host().providers.takeBack();
}

#endif
