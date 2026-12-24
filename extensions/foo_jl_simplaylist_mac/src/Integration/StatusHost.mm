//
//  StatusHost.mm
//  foo_simplaylist_mac
//
//  See StatusHost.h. Everything here but the adapter's on_status_changed and the two queueing checks runs on main, as
//  every provider call does (the header's threading contract).
//

#import "StatusHost.h"

#import "../../../../shared/jl_status_api.h"

#import "PlaylistCallbacks.h"
#import "../UI/SimPlaylistController+Status.h"
#import "../UI/SimPlaylistStatusPill.h"
#import "../Core/SimPlaylistNotifications.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/PlaylistRef.h"
#include "../Core/ShutdownGate.h"
#include "simplaylist/StatusLineModel.h"
#include "../Core/CoreNames.h"
#include "SDKGuard.h"
#include "SdkPlaylistHost.h"
#if SIMPLAYLIST_PROBE
#include "OpenPathProbe.h"
#endif

#include <algorithm>
#include <atomic>
#include <chrono>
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

// --- What any thread reads ---

// A first draw's hop has been queued, or the providers enumerated: no other first draw queues one until there are
// providers (simplaylistStatusWantsFirstDraw).
std::atomic<bool> g_firstDrawClaimed{false};
// Enumerated, with at least one provider, and not stopped: the hooks' one check before any dispatch_async (C7).
std::atomic<bool> g_hasProviders{false};
// simplaylistStopStatusForQuit has begun.
std::atomic<bool> g_quitting{false};

#if SIMPLAYLIST_PROBE
// What the probe's status trial counts (simplaylistProbeStatusCounts, S6): the hops from any thread, the reads on main.
std::atomic<uint64_t> g_probeStatusPanelHops{0};
std::atomic<uint64_t> g_probeStatusFirstDrawHops{0};
uint64_t g_probeStatusReads = 0;
uint64_t g_probeStatusItemReads = 0;
uint64_t g_probeStatusStops = 0;  // simplaylistStopStatusForQuit's calls, on main
#endif

bool stopped() {
    return g_quitting.load(std::memory_order_acquire) || simplaylist::hostIsShuttingDown();
}

int64_t nowMs() {
    using namespace std::chrono;
    return duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count();
}

void noteChange();

// The one callback every provider is given (D2). Made at enumeration and never freed: unregister_status_callback doesn't
// synchronize with a call in flight, so a provider may call it after the host has unregistered it (the header's contract,
// as with shared/jl_decorator_api.h's invalidate callback). A flood of calls queues one main hop at a time (D4).
class StatusCallbackAdapter final : public jl_status_callback {
public:
    void on_status_changed() override {
        if (stopped()) return;
        if (m_hopPending.exchange(true, std::memory_order_acq_rel)) return;
        std::atomic<bool> *pending = &m_hopPending;
        dispatch_async(dispatch_get_main_queue(), ^{
            pending->store(false, std::memory_order_release);
            if (stopped()) return;
            simplaylist::runGuarded("Status change", ^{
                noteChange();
            });
        });
    }

private:
    std::atomic<bool> m_hopPending{false};
};

// --- The host: main thread only ---

struct StatusHost {
    bool enumerated = false;
    // In enumeration order, the order the line is chosen in (C2); state.provider indexes it. Dropped at quit.
    std::vector<jl_status_provider::ptr> providers;
    StatusCallbackAdapter *adapter = nullptr;  // never freed
    status::Coalescer coalescer;
    // The armed timer's: a timer that finds another number (the quit's) does nothing.
    uint64_t timerGeneration = 0;
    status::HostState state;
    // The panel the pill shows on now, and its pill: weak (C3), so a panel let go of goes, its dealloc's hook with it.
    __weak SimPlaylistController *pillPanel = nil;
    __weak SimPlaylistStatusPill *pill = nil;
    // SimPlaylistViewRevealedNotification's, added with the providers (section 3, "Hooks").
    id revealObserver = nil;
    // Inside apply: what the pill tells its delegate meanwhile is what apply did, and the model has it already.
    bool applying = false;
};

StatusHost &host() {
    static StatusHost *instance = new StatusHost();  // never destroyed (D2)
    return *instance;
}

bool running() {
    return !stopped() && g_hasProviders.load(std::memory_order_acquire);
}

// --- Reading the providers ---

// Provider index's status_line as the model reads it (lineFrom); false when it answered false or threw.
bool readLine(size_t index, status::Line &out) {
    jl_status_provider *provider = host().providers[index].get_ptr();
    __block jl_status_line raw;
    __block bool answered = false;
    const bool ran = simplaylist::runGuarded("Status provider status_line", ^{
        answered = provider->status_line(raw);
    });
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

// The shown provider's status_items, for the popover (D9, D10); none when it threw.
std::vector<status::Item> readItems(size_t index) {
#if SIMPLAYLIST_PROBE
    g_probeStatusItemReads++;
#endif
    std::vector<status::Item> items;
    jl_status_provider *provider = host().providers[index].get_ptr();
    __block pfc::list_t<jl_status_item> raw;
    const bool ran = simplaylist::runGuarded("Status provider status_items", ^{
        provider->status_items(raw);
    });
    if (!ran) return items;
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

// --- The panels ---

// The registered panel with this draw order, the pill's own first.
SimPlaylistController *panelWithId(status::PanelId panel) {
    if (panel == status::kNoPanel) return nil;
    SimPlaylistController *current = host().pillPanel;
    if (current && current.statusDrawOrder == panel) return current;
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_controllers()) {
        if (controller.statusDrawOrder == panel) return controller;
    }
    return nil;
}

// The registered panels' facts, with the active playlist read once (section 3, "Facts").
std::vector<status::PanelFacts> panelFacts() {
    const std::optional<simplaylist::PlaylistRef> active = simplaylist::SdkPlaylistHost().activePlaylist();
    std::vector<status::PanelFacts> facts;
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_controllers()) {
        facts.push_back([controller statusFactsWithActive:active]);
    }
    return facts;
}

// --- Doing what the model says ---

// A step, in the model's order (StatusLineModel.h's Step): the popover closes; the pill hides, or moves and shows the
// state's line; the popover's rows are read. The caller does the reread.
void apply(const status::Step &step) {
    StatusHost &h = host();
    h.applying = true;
    if (step.closePopover) [h.pill closePopover];
    SimPlaylistController *previous = h.pillPanel;
    SimPlaylistController *target = step.show ? panelWithId(step.panel) : nil;
    if (target != previous || !target) {
        if (previous) {
            [previous statusHidePill];
        } else {
            [h.pill hidePill];  // its panel is gone, and the pill may not be yet
        }
    }
    const bool showAgain = target && h.state.shown && (step.redraw || target != previous);
    if (showAgain) {
        [target statusShowLine:*h.state.shown stale:h.state.stale];
    }
    if (target != previous || showAgain) {
        SPL_MARK(status_pill, target ? 1 : 0, target ? (int32_t)target.statusDrawOrder : 0, showAgain ? 1 : 0);
    }
    h.pillPanel = target;
    h.pill = [target statusPillView];
    if (step.readItems && h.pill && h.state.provider && *h.state.provider < h.providers.size()) {
        [h.pill setPopoverItems:readItems(*h.state.provider)];
    }
    h.applying = false;
}

// The panel rule (D6, D8): the pill goes to the chosen panel, or stays frozen while the popover is open (D9). A popover
// closed because its panel no longer qualifies reads again, through the coalescer; whether it did.
bool choose() {
    StatusHost &h = host();
    const status::Step step = status::afterChoice(h.state, panelFacts());
    apply(step);
    if (step.reread) noteChange();
    return step.reread;
}

// A read: the first provider whose status_line is true (C2), then the panel rule, as on every read tick (D8).
void readAndApply() {
    StatusHost &h = host();
#if SIMPLAYLIST_PROBE
    g_probeStatusReads++;
#endif
    const std::optional<status::Shown> read =
        status::firstShownLine(h.providers.size(), [](size_t index, status::Line &out) {
            return readLine(index, out);
        });
    apply(status::afterRead(h.state, read));
    SPL_MARK(status_read, h.state.shown ? 1 : 0, h.state.stale ? 1 : 0, h.state.popoverOpen ? 1 : 0);
    choose();
}

// A change to read: now, or with the armed timer (D4).
void noteChange() {
    if (!running()) return;
    StatusHost &h = host();
    const int64_t now = nowMs();
    const status::Coalescer::Decision decision = h.coalescer.noteChange(now);
    switch (decision.action) {
        case status::Coalescer::Action::ReadNow:
            readAndApply();
            break;
        case status::Coalescer::Action::ArmAt: {
            const uint64_t generation = ++h.timerGeneration;
            const int64_t delay = std::max<int64_t>(decision.atMs - now, 0);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay * (int64_t)NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                if (!running() || generation != host().timerGeneration) return;
                simplaylist::runGuarded("Status read", ^{
                    host().coalescer.timerFired(nowMs());
                    readAndApply();
                });
            });
            break;
        }
        case status::Coalescer::Action::Wait:
            break;
    }
}

// --- Enumeration (D2) ---

void enumerateProviders() {
    StatusHost &h = host();
    h.enumerated = true;
    simplaylist::runGuarded("Status provider enumeration", ^{
        for (auto provider : jl_status_provider::enumerate()) host().providers.push_back(provider);
    });
    SPL_MARK(status_enum, (int32_t)h.providers.size());
    if (h.providers.empty()) return;  // none: from here on every hook returns after its check
#if SIMPLAYLIST_PROBE
    // The status trial's negative control (the plan's status_fault "nocoalesce"): every change read at once.
    if (spl_probe::statusNocoalesce()) h.coalescer = status::Coalescer(0);
#endif

    h.adapter = new StatusCallbackAdapter();
    for (const jl_status_provider::ptr &provider : h.providers) {
        jl_status_provider *p = provider.get_ptr();
        StatusCallbackAdapter *adapter = h.adapter;
        simplaylist::runGuarded("Status provider register", ^{
            p->register_status_callback(adapter);
        });
    }
    FB2K_console_formatter() << "[SimPlaylist] " << (unsigned)h.providers.size() << " status provider(s) registered";
    // A panel shown again (a hidden shell page selected, a tab put back) may take the pill: one hop later, once AppKit has
    // finished with the views.
    h.revealObserver = [[NSNotificationCenter defaultCenter] addObserverForName:SimPlaylistViewRevealedNotification
                                                                         object:nil
                                                                          queue:nil
                                                                     usingBlock:^(NSNotification *) {
                                                                         simplaylistStatusQueuePanelsChanged();
                                                                     }];
    g_hasProviders.store(true, std::memory_order_release);
}

// Whether a registered panel has drawn: only then does a first draw's hop enumerate.
bool registeredPanelDrew() {
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_controllers()) {
        if (controller.statusDrawOrder != status::kNoPanel) return true;
    }
    return false;
}

bool registered(SimPlaylistController *controller) {
    if (!controller) return false;
    for (SimPlaylistController *c in SimPlaylistCallbackManager_controllers()) {
        if (c == controller) return true;
    }
    return false;
}

}  // namespace

bool simplaylistStatusWantsFirstDraw() {
    if (stopped()) return false;
    const bool wants = g_hasProviders.load(std::memory_order_acquire) ||
                       !g_firstDrawClaimed.exchange(true, std::memory_order_acq_rel);
#if SIMPLAYLIST_PROBE
    if (wants) g_probeStatusFirstDrawHops.fetch_add(1, std::memory_order_relaxed);
#endif
    return wants;
}

void simplaylistStatusPanelDrew(SimPlaylistController *controller) {
    if (stopped()) return;
    StatusHost &h = host();
    bool first = false;
    if (!h.enumerated) {
        // The first registered panel's first draw enumerates (D2). A hop for a panel the registry doesn't have (the probe's
        // detached ones), or one let go of meanwhile, with no registered panel drawn yet, hands the turn to the next first
        // draw.
        if (!registeredPanelDrew()) {
            g_firstDrawClaimed.store(false, std::memory_order_release);
            return;
        }
        enumerateProviders();
        first = true;
    }
    if (!running()) return;
    // After the enumeration, the first read whichever panel's hop it was; later, a panel the registry doesn't have
    // changes nothing.
    if (!first && !registered(controller)) return;
    simplaylistStatusPanelsChanged();
}

void simplaylistStatusQueuePanelsChanged() {
    if (!running()) return;
#if SIMPLAYLIST_PROBE
    g_probeStatusPanelHops.fetch_add(1, std::memory_order_relaxed);
#endif
    simplaylist::dispatchAsyncGuarded(dispatch_get_main_queue(), "Status panels changed", ^{
        simplaylistStatusPanelsChanged();
    });
}

void simplaylistStatusPanelsChanged() {
    if (!running()) return;
    // The line read again too, through the coalescer: on a switch the pill moves at once with its last line (section 5).
    // Once, when the rule's own close of the popover read it already.
    if (!choose()) noteChange();
}

void simplaylistStatusPillWillOpen(SimPlaylistController *controller) {
    StatusHost &h = host();
    if (!running() || h.applying || controller != h.pillPanel) return;
    apply(status::afterPopoverOpened(h.state));
}

void simplaylistStatusPillDidClose(SimPlaylistController *controller) {
    StatusHost &h = host();
    if (!running() || h.applying) return;
    const status::Step step = status::afterPopoverClosed(h.state);
    apply(step);
    // D9: on close the rule applies again and the line is read again.
    if (step.reread) simplaylistStatusPanelsChanged();
}

void simplaylistStatusPillPanelGone(SimPlaylistController *controller) {
    StatusHost &h = host();
    if (!running() || h.applying) return;
    const status::Step step = status::afterPanelGone(h.state, controller.statusDrawOrder);
    apply(step);
    // C3: the panel leaving its window still reads as visible in this call, so the rule waits a hop.
    if (step.reread) simplaylistStatusQueuePanelsChanged();
}

void simplaylistStopStatusForQuit() {
#if SIMPLAYLIST_PROBE
    g_probeStatusStops++;
#endif
    g_quitting.store(true, std::memory_order_release);
    g_hasProviders.store(false, std::memory_order_release);
    StatusHost &h = host();
    h.timerGeneration++;  // an armed timer does nothing
    if (h.revealObserver) {
        [[NSNotificationCenter defaultCenter] removeObserver:h.revealObserver];
        h.revealObserver = nil;
    }
    // Its close reaches the host's delegate calls, which find the host stopped.
    [h.pill closePopover];
    if (h.adapter) {
        StatusCallbackAdapter *adapter = h.adapter;
        for (const jl_status_provider::ptr &provider : h.providers) {
            jl_status_provider *p = provider.get_ptr();
            simplaylist::runGuarded("Status provider unregister", ^{
                p->unregister_status_callback(adapter);
            });
        }
    }
    // The adapter stays: a provider may still be calling it, and it finds the host stopped.
    h.providers.clear();
}

#if SIMPLAYLIST_PROBE

SimPlaylistProbeStatusCounts simplaylistProbeStatusCounts() {
    StatusHost &h = host();
    SimPlaylistProbeStatusCounts counts;
    counts.enumerated = h.enumerated;
    counts.providers = (unsigned)h.providers.size();
    counts.quitting = g_quitting.load(std::memory_order_acquire);
    counts.reads = g_probeStatusReads;
    counts.itemReads = g_probeStatusItemReads;
    counts.panelHops = g_probeStatusPanelHops.load(std::memory_order_relaxed);
    counts.firstDrawHops = g_probeStatusFirstDrawHops.load(std::memory_order_relaxed);
    SimPlaylistController *panel = h.pillPanel;
    counts.pillPanel = panel ? panel.statusDrawOrder : status::kNoPanel;
    counts.stops = g_probeStatusStops;
    return counts;
}

void simplaylistProbeStatusStop(bool skipGuard) {
    if (!skipGuard) {
        simplaylistStopStatusForQuit();
        return;
    }
    // The negative control: the stop's unregister, with nothing set that guards a late callback.
    StatusHost &h = host();
    if (!h.adapter) return;
    StatusCallbackAdapter *adapter = h.adapter;
    for (const jl_status_provider::ptr &provider : h.providers) {
        jl_status_provider *p = provider.get_ptr();
        simplaylist::runGuarded("Status provider unregister", ^{
            p->unregister_status_callback(adapter);
        });
    }
}

#endif
