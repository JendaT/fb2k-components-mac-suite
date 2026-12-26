//
//  TraktorWatch.cpp
//  foo_plorg
//

#include "plorg/TraktorWatch.h"

#include <utility>

JL_COMPONENT_BEGIN(plorg)

void TraktorWatch::start(Changed changed) {
    if (started_) return;
    started_ = true;
    changed_ = std::move(changed);
    running_ = find();
}

void TraktorWatch::stop() {
    started_ = false;
    changed_ = nullptr;
    next_.reset();
}

// Also remembers since when.
bool TraktorWatch::find() {
    const std::optional<int64_t> openedAt = host_->traktorOpenedAt();
    if (openedAt) openedAt_ = *openedAt;
    return openedAt.has_value();
}

void TraktorWatch::applicationChanged() {
    checksLeft_ = 30;
    checkSoon();
}

// The news that it quit can come while its process is still leaving.
void TraktorWatch::checkSoon() {
    if (!started_) return;
    check();
    if (!running_ || --checksLeft_ <= 0 || next_) return;
    next_ = executor_->after(Millis(1000), [this] {
        next_.reset();
        checkSoon();
    });
}

void TraktorWatch::check() {
    if (!started_) return;
    const bool now = find();
    if (now == running_) return;
    running_ = now;
    if (const Changed changed = changed_) changed(now, openedAt_);
}

JL_COMPONENT_END
