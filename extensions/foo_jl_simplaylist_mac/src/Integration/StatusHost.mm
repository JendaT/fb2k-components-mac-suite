//
//  StatusHost.mm
//  foo_simplaylist_mac
//
//  See StatusHost.h. Everything here but the adapter's on_status_changed and the two queueing checks runs on main, as
//  every provider call does (the header's threading contract).
//

#import "StatusHost.h"

#import "../../../../shared/jl_status_api.h"

#include "HostServices.h"
#import "PlaylistCallbacks.h"
#import "../UI/SimPlaylistController+Status.h"
#import "../UI/SimPlaylistStatusPill.h"
#import "../Core/SimPlaylistNotifications.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/PlaylistRef.h"
#include "../Core/ShutdownGate.h"
#include "simplaylist/StatusFlow.h"
#include "Services.h"
#include "../Core/CoreNames.h"
#include "SDKGuard.h"
#include "SdkPlaylistHost.h"
#if SIMPLAYLIST_PROBE
#include "OpenPathProbe.h"
#endif

#include <optional>
#include <string_view>
#include <type_traits>
#include <vector>

namespace status = simplaylist::status;

// --- C1: the Core model's mirror types (D1) carry the header's values ---

static_assert(std::is_same_v<std::underlying_type_t<jl_status_state>, uint32_t>, "jl_status_state is a uint32_t");
static_assert(static_cast<uint32_t>(status::State::Queued) == jl_status_queued, "State::Queued");
static_assert(static_cast<uint32_t>(status::State::Running) == jl_status_running, "State::Running");
static_assert(static_cast<uint32_t>(status::State::Succeeded) == jl_status_succeeded, "State::Succeeded");
static_assert(static_cast<uint32_t>(status::State::Failed) == jl_status_failed, "State::Failed");

static_assert(std::is_same_v<std::underlying_type_t<jl_icon_id>, uint32_t>, "jl_icon_id is a uint32_t");
static_assert(static_cast<uint32_t>(status::Icon::None) == jl_icon_none, "Icon::None");
static_assert(static_cast<uint32_t>(status::Icon::CircleOpen) == jl_icon_circle_open, "Icon::CircleOpen");
static_assert(static_cast<uint32_t>(status::Icon::CircleLeftHalf) == jl_icon_circle_left_half, "Icon::CircleLeftHalf");
static_assert(static_cast<uint32_t>(status::Icon::CircleRightHalf) == jl_icon_circle_right_half, "Icon::CircleRightHalf");
static_assert(static_cast<uint32_t>(status::Icon::CircleFilled) == jl_icon_circle_filled, "Icon::CircleFilled");
static_assert(static_cast<uint32_t>(status::Icon::Warning) == jl_icon_warning, "Icon::Warning");
static_assert(static_cast<uint32_t>(status::Icon::Cross) == jl_icon_cross, "Icon::Cross");
static_assert(static_cast<uint32_t>(status::Icon::Check) == jl_icon_check, "Icon::Check");
static_assert(static_cast<uint32_t>(status::Icon::ArrowRight) == jl_icon_arrow_right, "Icon::ArrowRight");
static_assert(status::kKnownIconCount == static_cast<uint32_t>(jl_icon_arrow_right) + 1,
              "kKnownIconCount: the icons the header has, None included");

// The raw values lineFrom and itemFrom take hold the header's fields with nothing lost.
static_assert(std::is_same_v<decltype(jl_status_line::done), uint32_t> &&
                  std::is_same_v<decltype(jl_status_line::total), uint32_t>,
              "jl_status_line's progress");
static_assert(std::is_same_v<decltype(jl_status_item::id), uint64_t> &&
                  std::is_same_v<decltype(jl_status_item::done), uint32_t> &&
                  std::is_same_v<decltype(jl_status_item::total), uint32_t> &&
                  std::is_same_v<decltype(jl_status_item::started_ms), int64_t> &&
                  std::is_same_v<decltype(jl_status_item::ended_ms), int64_t>,
              "jl_status_item's numbers");

namespace {

// --- The providers ---

// The one callback every provider is given (D2). Made when they are found and never freed: unregister_status_callback
// doesn't synchronize with a call in flight, so a provider may call it after the host has unregistered it (the header's
// contract, as with shared/jl_decorator_api.h's invalidate callback).
class StatusCallbackAdapter final : public jl_status_callback {
public:
    explicit StatusCallbackAdapter(std::function<void()> changed) : m_changed(std::move(changed)) {}
    void on_status_changed() override { m_changed(); }

private:
    const std::function<void()> m_changed;
};

class Providers final : public StatusProviders {
public:
    size_t find(std::function<void()> changed) override {
        guarded("Status provider enumeration", [&] {
            for (auto provider : jl_status_provider::enumerate()) m_providers.push_back(provider);
        });
        if (m_providers.empty()) return 0;
        m_adapter = new StatusCallbackAdapter(std::move(changed));
        for (const jl_status_provider::ptr &provider : m_providers) {
            guarded("Status provider register", [&] { provider->register_status_callback(m_adapter); });
        }
        FB2K_console_formatter() << "[SimPlaylist] " << (unsigned)m_providers.size() << " status provider(s) registered";
        return m_providers.size();
    }

    bool line(size_t index, status::Line &out) override {
        jl_status_line raw;
        bool answered = false;
        const bool ran = guarded("Status provider status_line", [&] { answered = m_providers[index]->status_line(raw); });
        if (!ran || !answered) return false;
        status::RawLine line;
        line.text = std::string_view(raw.text.c_str(), raw.text.length());
        line.done = raw.done;
        line.total = raw.total;
        line.icon = static_cast<uint32_t>(raw.icon);
        line.state = static_cast<uint32_t>(raw.state);
        out = status::lineFrom(line);
        return true;
    }

    std::vector<status::Item> items(size_t index) override {
        std::vector<status::Item> items;
        pfc::list_t<jl_status_item> raw;
        if (!guarded("Status provider status_items", [&] { m_providers[index]->status_items(raw); })) return items;
        items.reserve(raw.get_count());
        for (t_size i = 0; i < raw.get_count(); i++) {
            const jl_status_item &source = raw[i];
            status::RawItem item;
            item.id = source.id;
            item.title = std::string_view(source.title.c_str(), source.title.length());
            item.detail = std::string_view(source.detail.c_str(), source.detail.length());
            item.state = static_cast<uint32_t>(source.state);
            item.done = source.done;
            item.total = source.total;
            item.startedMs = source.started_ms;
            item.endedMs = source.ended_ms;
            items.push_back(status::itemFrom(item));
        }
        return items;
    }

    void takeBack() override {
        if (!m_adapter) return;
        for (const jl_status_provider::ptr &provider : m_providers) {
            guarded("Status provider unregister", [&] { provider->unregister_status_callback(m_adapter); });
        }
    }
    void forget() override {
        takeBack();
        m_providers.clear();
    }
    bool guarded(const char *what, const std::function<void()> &body) override {
        return jl::simplaylist::runGuarded(what, body);
    }

private:
    std::vector<jl_status_provider::ptr> m_providers;  // in enumeration order, the order the line is chosen in (C2)
    StatusCallbackAdapter *m_adapter = nullptr;        // never freed
};

// --- The panels ---

class Panels final : public StatusPanels {
public:
    // With the active playlist read once (section 3, "Facts").
    std::vector<status::PanelFacts> facts() override {
        const std::optional<simplaylist::PlaylistRef> active = simplaylist::SdkPlaylistHost().activePlaylist();
        std::vector<status::PanelFacts> facts;
        for (SimPlaylistController *controller in SimPlaylistCallbackManager_controllers()) {
            facts.push_back([controller statusFactsWithActive:active]);
        }
        return facts;
    }
    bool anyDrawn() override {
        for (SimPlaylistController *controller in SimPlaylistCallbackManager_controllers()) {
            if (controller.statusDrawOrder != status::kNoPanel) return true;
        }
        return false;
    }
    bool has(status::PanelId panel) override { return withId(panel) != nil; }
    status::PanelId pillPanel() override {
        SimPlaylistController *panel = m_pillPanel;
        return panel ? panel.statusDrawOrder : status::kNoPanel;
    }

    void closePopover() override { [m_pill closePopover]; }
    void hidePill() override {
        if (SimPlaylistController *panel = m_pillPanel) {
            [panel statusHidePill];
        } else {
            [m_pill hidePill];  // its panel is gone, and the pill may not be yet
        }
    }
    void showLine(status::PanelId panel, const status::Line &line, bool stale) override {
        [withId(panel) statusShowLine:line stale:stale];
    }
    bool setPillPanel(status::PanelId panel, bool shownNow) override {
        SimPlaylistController *target = withId(panel);
        if (shownNow || target != m_pillPanel) {
            SPL_MARK(status_pill, target ? 1 : 0, (int32_t)panel, shownNow ? 1 : 0);
        }
        m_pillPanel = target;
        m_pill = [target statusPillView];
        return m_pill != nil;
    }
    void setItems(const std::vector<status::Item> &items) override { [m_pill setPopoverItems:items]; }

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
        [m_pill closePopover];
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

    // Weak (C3), so a panel let go of goes, its dealloc's hook with it.
    __weak SimPlaylistController *m_pillPanel = nil;
    __weak SimPlaylistStatusPill *m_pill = nil;
    id m_revealObserver = nil;
};

struct StatusHost {
    Providers providers;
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
