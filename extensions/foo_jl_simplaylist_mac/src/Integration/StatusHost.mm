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
#import "../Core/SimPlaylistNotifications.h"
#include "../Core/OpenPathTimers.h"
#include "../Core/ShutdownGate.h"
#include "simplaylist/StatusFlow.h"
#include "simplaylist/fb2k/StatusProvidersSdk.h"
#include "Services.h"
#include "../Core/CoreNames.h"
#include "SDKGuard.h"
#if SIMPLAYLIST_PROBE
#include "OpenPathProbe.h"
#endif

#include <optional>
#include <vector>

namespace status = simplaylist::status;

namespace {

// --- The panels ---

class Panels final : public StatusPanels {
public:
    std::vector<status::PanelFacts> facts() override { return m_open.facts(); }
    bool anyDrawn() override { return m_open.anyDrawn(); }
    bool has(status::PanelId panel) override { return m_open.has(panel); }
    status::PanelId pillPanel() override { return m_open.pillPanel(); }

    void closePopover() override { m_open.closePopover(); }
    void hidePill() override { m_open.hidePill(); }
    void showLine(status::PanelId panel, const status::Line &line, bool stale) override { m_open.showLine(panel, line, stale); }
    bool setPillPanel(status::PanelId panel, bool shownNow) override {
        if (shownNow || panel != m_open.pillPanel()) {
            SPL_MARK(status_pill, m_open.has(panel) ? 1 : 0, (int32_t)panel, shownNow ? 1 : 0);
        }
        return m_open.setPillPanel(panel, shownNow);
    }
    void setItems(const std::vector<status::Item> &items) override { m_open.setItems(items); }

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
    OpenPanels &m_open = simplaylist::openPanels();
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

}  // namespace

StatusFlow *simplaylist::statusFlow() { return &host().flow; }

void simplaylistStatusQueuePanelsChanged() { host().flow.queuePanelsChanged(); }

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
