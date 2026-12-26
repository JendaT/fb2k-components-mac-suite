#include "album_art/WriteGate.h"

JL_COMPONENT_BEGIN(album_art)

void WriteGate::post(Job job) {
    lane_->post([this, job = std::move(job)]() mutable {
        const auto place = gate_.enter();
        const Job mine = std::move(job);                           // what it holds goes before the place does
        if (!place) return;
        Turn turn(*this);
        mine(turn);
    });
}

void WriteGate::close() {
    {
        std::lock_guard lock(mutex_);
        gate_.beginShutdown();
        if (abort_) std::exchange(abort_, nullptr)();
    }
    lane_->dropPending();
    while (gate_.waitForDrain(std::chrono::hours(1)) > 0) {}
}

void WriteGate::setAbort(std::function<void()> abort) {
    std::lock_guard lock(mutex_);
    if (abort && gate_.isShuttingDown()) abort();
    else abort_ = std::move(abort);
}

bool WriteGate::begin() {
    std::lock_guard lock(mutex_);
    if (gate_.isShuttingDown()) return false;
    abort_ = nullptr;
    return true;
}

JL_COMPONENT_END
