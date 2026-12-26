#include "queue_manager/PanelReload.h"
JL_COMPONENT_BEGIN(queue_manager)

void PanelReload::queueChanged() {
    if (rebuilding_ || stopped_) return;
    timer_ = executor_->after(kDelay, [this] { reload_(); }, WhileTracking::Wait);
}

void PanelReload::rebuild(const std::function<void()>& change, const std::function<void()>& failed) {
    rebuilding_ = true;
    try {
        change();
    } catch (...) {
        failed();
    }
    rebuilding_ = false;
    if (!stopped_) reload_();
}

void PanelReload::stop() {
    stopped_ = true;
    timer_.reset();
}

JL_COMPONENT_END
