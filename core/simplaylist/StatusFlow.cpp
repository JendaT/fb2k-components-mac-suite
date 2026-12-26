//
//  StatusFlow.cpp
//  foo_simplaylist_mac
//

#include "StatusFlow.h"

JL_COMPONENT_BEGIN(simplaylist)

bool StatusFlow::wantsFirstDraw() {
    if (stopped()) return false;
    const bool wants = m_hasProviders.load(std::memory_order_acquire) ||
                       !m_firstDrawClaimed.exchange(true, std::memory_order_acq_rel);
    if (wants) m_firstDrawHops.fetch_add(1, std::memory_order_relaxed);
    return wants;
}

void StatusFlow::panelDrew(bool registered) {
    if (stopped()) return;
    const bool first = !m_looked;
    if (first) {
        // A hop for a panel nobody registered, or one let go of meanwhile, with no registered panel drawn yet: the next
        // first draw has its turn.
        if (!m_panels.anyDrawn()) {
            m_firstDrawClaimed.store(false, std::memory_order_release);
            return;
        }
        look();
    }
    // After the look, the first read whichever panel's hop it was.
    if (first || registered) panelsChanged();
}

void StatusFlow::look() {
    m_looked = true;
    m_count = m_providers.find([this] { providerChanged(); });
    if (m_count) m_coalescer = status::Coalescer(m_panels.readIntervalMs());
    m_panels.found(m_count);
    m_hasProviders.store(m_count > 0, std::memory_order_release);
}

void StatusFlow::providerChanged() {
    if (stopped() || m_changeQueued.exchange(true, std::memory_order_acq_rel)) return;
    m_executor.postMain([this] {
        m_changeQueued.store(false, std::memory_order_release);
        if (stopped()) return;
        m_providers.guarded("Status change", [this] { noteChange(); });
    });
}

void StatusFlow::queuePanelsChanged() {
    if (!running()) return;
    m_panelHops.fetch_add(1, std::memory_order_relaxed);
    m_executor.postMain([this] { m_providers.guarded("Status panels changed", [this] { panelsChanged(); }); });
}

void StatusFlow::panelsChanged() {
    if (!running()) return;
    // On a switch the pill moves at once with its last line, and the line is read again. Once, when the rule's own close of
    // the popover read it already.
    if (!choose()) noteChange();
}

void StatusFlow::noteChange() {
    if (!running()) return;
    const int64_t now = nowMs();
    const status::Coalescer::Decision decision = m_coalescer.noteChange(now);
    switch (decision.action) {
        case status::Coalescer::Action::ReadNow:
            readAndApply();
            break;
        case status::Coalescer::Action::ArmAt:
            m_read = m_executor.after(Millis(decision.atMs - now), [this] {
                if (!running()) return;
                m_providers.guarded("Status read", [this] {
                    m_coalescer.timerFired(nowMs());
                    readAndApply();
                });
            });
            break;
        case status::Coalescer::Action::Wait:
            break;
    }
}

void StatusFlow::readAndApply() {
    m_reads++;
    const std::optional<status::Shown> read =
        status::firstShownLine(m_count, [this](size_t index, status::Line &out) { return m_providers.line(index, out); });
    apply(status::afterRead(m_state, read));
    m_panels.didRead(m_state);
    choose();
}

// Whether the line was read again: a popover closed as its panel no longer qualifies.
bool StatusFlow::choose() {
    const status::Step step = status::afterChoice(m_state, m_panels.facts());
    apply(step);
    if (step.reread) noteChange();
    return step.reread;
}

// In the model's order (status::Step). The caller does the reread.
void StatusFlow::apply(const status::Step &step) {
    m_applying = true;
    if (step.closePopover) m_panels.closePopover();
    const status::PanelId previous = m_panels.pillPanel();
    const status::PanelId target = step.show && m_panels.has(step.panel) ? step.panel : status::kNoPanel;
    const bool moved = target != previous;
    if (moved || target == status::kNoPanel) m_panels.hidePill();
    const bool show = target != status::kNoPanel && m_state.shown && (step.redraw || moved);
    if (show) m_panels.showLine(target, *m_state.shown, m_state.stale);
    const bool pill = m_panels.setPillPanel(target, show);
    if (step.readItems && pill && m_state.provider && *m_state.provider < m_count) {
        m_itemReads++;
        m_panels.setItems(m_providers.items(*m_state.provider));
    }
    m_applying = false;
}

void StatusFlow::pillWillOpen(status::PanelId panel) {
    if (!running() || m_applying || panel == status::kNoPanel || panel != m_panels.pillPanel()) return;
    apply(status::afterPopoverOpened(m_state));
}

void StatusFlow::pillDidClose() {
    if (!running() || m_applying) return;
    const status::Step step = status::afterPopoverClosed(m_state);
    apply(step);
    if (step.reread) panelsChanged();
}

void StatusFlow::pillPanelGone(status::PanelId panel) {
    if (!running() || m_applying) return;
    const status::Step step = status::afterPanelGone(m_state, panel);
    apply(step);
    // A panel leaving its window still reads as visible in this call.
    if (step.reread) queuePanelsChanged();
}

void StatusFlow::stopForQuit() {
    m_stops++;
    m_stopped.store(true, std::memory_order_release);
    m_hasProviders.store(false, std::memory_order_release);
    m_read.reset();
    m_panels.stop();
    m_providers.forget();
    m_count = 0;
}

StatusFlow::Counts StatusFlow::counts() const {
    Counts counts;
    counts.looked = m_looked;
    counts.providers = m_count;
    counts.stopped = m_stopped.load(std::memory_order_acquire);
    counts.reads = m_reads;
    counts.itemReads = m_itemReads;
    counts.panelHops = m_panelHops.load(std::memory_order_relaxed);
    counts.firstDrawHops = m_firstDrawHops.load(std::memory_order_relaxed);
    counts.stops = m_stops;
    return counts;
}

JL_COMPONENT_END
