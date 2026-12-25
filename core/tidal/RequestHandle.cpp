#include "tidal/RequestHandle.h"

// Tasks, children and handlers are called and destroyed outside the locks:
// each of them may come back into its handle.

JL_COMPONENT_BEGIN(tidal)

RequestState RequestHandle::state() const {
    const std::lock_guard lock(mutex_);
    return state_;
}

bool RequestHandle::isCancelled() const {
    const std::lock_guard lock(mutex_);
    return cancelled_;
}

void RequestHandle::cancel() {
    std::shared_ptr<CancellableTask> task;
    {
        const std::lock_guard lock(mutex_);
        if (state_ != RequestState::Queued && state_ != RequestState::Running) return;
        cancelled_ = true;
        state_ = RequestState::Cancelled;
        task = std::exchange(task_, nullptr);
    }
    // No attempt can register a new task in between, because beginAttempt()
    // refuses once the state is Cancelled.
    if (task) task->cancel();
}

bool RequestHandle::slotAcquired() {
    const std::lock_guard lock(mutex_);
    slotHeld_ = true;
    if (state_ != RequestState::Queued) return false;
    state_ = RequestState::Running;
    return true;
}

bool RequestHandle::beginAttempt(std::shared_ptr<CancellableTask> task) {
    const std::lock_guard lock(mutex_);
    if (state_ != RequestState::Running) return false;
    task_.swap(task);
    return true;
}

RequestEnding RequestHandle::finish() {
    std::shared_ptr<CancellableTask> task;
    const std::lock_guard lock(mutex_);
    RequestEnding ending;
    // The slot goes back on every path, even a late one after the ending.
    ending.releaseSlot = std::exchange(slotHeld_, false);
    if (state_ != RequestState::Done) {
        ending.deliver = true;
        ending.asCancelled = cancelled_;
        state_ = RequestState::Done;
    }
    task.swap(task_);
    return ending;
}

OperationHandle::OperationHandle(std::function<void()> cancelHandler) : cancelHandler_(std::move(cancelHandler)) {}

bool OperationHandle::isCancelled() const {
    const std::lock_guard lock(mutex_);
    return cancelled_;
}

bool OperationHandle::isFinished() const {
    const std::lock_guard lock(mutex_);
    return finished_;
}

void OperationHandle::cancel() {
    std::vector<std::shared_ptr<Cancellable>> children;
    std::function<void()> handler;
    {
        const std::lock_guard lock(mutex_);
        if (cancelled_ || finished_) return;
        cancelled_ = true;
        children.swap(children_);
        if (cancelHandler_) {
            handler.swap(cancelHandler_);
            finished_ = true;
        }
    }
    for (const auto& child : children) child->cancel();
    if (handler) handler();
}

bool OperationHandle::addChild(std::shared_ptr<Cancellable> child) {
    if (!child) return true;
    {
        const std::lock_guard lock(mutex_);
        if (!cancelled_) {
            if (!finished_) children_.push_back(std::move(child));
            return true;
        }
    }
    child->cancel();
    return false;
}

OperationEnding OperationHandle::finish() {
    // Children and handler hold closures that capture this handle; drop them
    // so nothing outlives the ending.
    std::vector<std::shared_ptr<Cancellable>> children;
    std::function<void()> handler;
    const std::lock_guard lock(mutex_);
    OperationEnding ending;
    ending.first = !std::exchange(finished_, true);
    ending.asCancelled = ending.first && cancelled_;
    children.swap(children_);
    handler.swap(cancelHandler_);
    return ending;
}

JL_COMPONENT_END
