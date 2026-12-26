//
//  StatusFlow.h
//  foo_simplaylist_mac
//
//  The status line host's life: when the providers are looked for, when a change is read, and doing what StatusLineModel.h
//  decides, on the panels and the providers it is given (Integration/StatusHost.h's, on the Mac).
//
//  - Nothing is asked of any provider before a registered panel has drawn. The first such panel's hop finds them, once.
//  - With none found, every entry returns after one atomic look, before it queues anything.
//  - A provider's change, from any thread, queues one turn of main however many come before it; there the changes are read
//    at most once an interval after the first (status::Coalescer).
//  - The panel rule is applied after each read and whenever the panels change.
//  - Once stopped, or once the process's gate has closed, nothing still queued does anything.
//

#pragma once

#include "QuitGate.h"
#include "StatusLineModel.h"
#include "common/DateTime.h"
#include "common/Executor.h"

#include <atomic>

JL_COMPONENT_BEGIN(simplaylist)

// Main thread, but for guarded.
class StatusProviders {
public:
    virtual ~StatusProviders() = default;
    // Every provider there is, in the order the line is chosen in, and how many. Each has changed from now on, which it may
    // call from any thread at any rate, and even after takeBack.
    virtual size_t find(std::function<void()> changed) = 0;
    virtual bool line(size_t index, status::Line &out) = 0;          // false: nothing to show, or it threw
    virtual std::vector<status::Item> items(size_t index) = 0;       // none if it threw
    virtual void takeBack() = 0;                                     // changed, from each
    virtual void forget() = 0;                                       // takeBack, and lets go of them
    virtual bool guarded(const char *what, const std::function<void()> &body) = 0;   // false: it threw
};

// Main thread. The panels are the registered ones; the pill is one, on one panel at a time.
class StatusPanels {
public:
    virtual ~StatusPanels() = default;
    virtual std::vector<status::PanelFacts> facts() = 0;
    virtual bool anyDrawn() = 0;
    virtual bool has(status::PanelId panel) = 0;                     // the pill's own counts, registered or not
    virtual status::PanelId pillPanel() = 0;                         // where the pill is; kNoPanel for nowhere, or if that panel is gone
    virtual void closePopover() = 0;
    virtual void hidePill() = 0;                                     // where it is, or was if its panel is gone
    virtual void showLine(status::PanelId panel, const status::Line &line, bool stale) = 0;
    virtual bool setPillPanel(status::PanelId panel, bool shownNow) = 0;   // it's there from now on. Whether there is a pill
    virtual void setItems(const std::vector<status::Item> &items) = 0;
    // The providers have been looked for. With some, panels shown again are watched for from now on (queuePanelsChanged).
    virtual void found(size_t providers) = 0;
    virtual void didRead(const status::HostState &) {}
    virtual int64_t readIntervalMs() { return status::Coalescer::kIntervalMs; }   // asked once, when some are found
    virtual void stop() = 0;                                         // watches no more, and closes the popover
};

// The process's: never destroyed, as a provider may call it at any time. Main thread, but for what's marked otherwise.
class StatusFlow {
public:
    StatusFlow(StatusProviders &providers, StatusPanels &panels, Executor &executor, const Clock &clock, QuitGate &gate)
        : m_providers(providers), m_panels(panels), m_executor(executor), m_clock(clock), m_gate(gate) {}
    StatusFlow(const StatusFlow &) = delete;
    StatusFlow &operator=(const StatusFlow &) = delete;

    // A panel has drawn for the first time: whether it posts the hop that calls panelDrew. Any thread.
    bool wantsFirstDraw();
    void panelDrew(bool registered);

    // panelsChanged a turn of main from now. Any thread.
    void queuePanelsChanged();
    void panelsChanged();

    // What a panel's pill says.
    void pillWillOpen(status::PanelId panel);
    void pillDidClose();
    void pillPanelGone(status::PanelId panel);

    void stopForQuit();

    // What has happened so far.
    struct Counts {
        bool looked = false;
        size_t providers = 0;       // found, and not let go of
        bool stopped = false;
        uint64_t reads = 0;
        uint64_t itemReads = 0;
        uint64_t panelHops = 0;     // queuePanelsChanged's
        uint64_t firstDrawHops = 0;
        uint64_t stops = 0;
    };
    Counts counts() const;

private:
    bool stopped() const { return m_stopped.load(std::memory_order_acquire) || m_gate.isShuttingDown(); }
    bool running() const { return !stopped() && m_hasProviders.load(std::memory_order_acquire); }
    int64_t nowMs() const { return std::chrono::duration_cast<Millis>(m_clock.continuous()).count(); }
    void providerChanged();   // any thread
    void look();
    void noteChange();
    void readAndApply();
    bool choose();
    void apply(const status::Step &step);

    StatusProviders &m_providers;
    StatusPanels &m_panels;
    Executor &m_executor;
    const Clock &m_clock;
    QuitGate &m_gate;

    // A first draw's hop is out, or the providers have been looked for.
    std::atomic<bool> m_firstDrawClaimed{false};
    std::atomic<bool> m_hasProviders{false};
    std::atomic<bool> m_stopped{false};
    std::atomic<bool> m_changeQueued{false};
    std::atomic<uint64_t> m_panelHops{0};
    std::atomic<uint64_t> m_firstDrawHops{0};

    bool m_looked = false;
    size_t m_count = 0;
    status::Coalescer m_coalescer;
    TimerToken m_read;
    status::HostState m_state;
    // Inside apply: what the pill says meanwhile is what apply did, and m_state has it already.
    bool m_applying = false;
    uint64_t m_reads = 0, m_itemReads = 0, m_stops = 0;
};

JL_COMPONENT_END
