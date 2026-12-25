#include "queue_manager/PanelReload.h"
JL_COMPONENT_BEGIN(queue_manager)

void PanelReload::queueChanged() {
    if (rebuilding_) return;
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
    reload_();
}

JL_COMPONENT_END
