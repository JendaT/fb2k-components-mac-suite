//
//  RequestHandle.h
//
//  Cancel handles for TIDAL requests. Free of the request gate and of the
//  transport: the API applies the decisions.
//
//  A request ends exactly once. Its completion runs once, the request slot it
//  took is given back once, and a cancel that returns before the request has
//  ended turns the result into ErrorCode::Cancelled, even when data had
//  already arrived.
//

#pragma once

#include "common/Base.h"
#include <mutex>

JL_COMPONENT_BEGIN(tidal)

/// One request or an operation of several. Both calls are safe from any thread.
struct Cancellable {
    virtual ~Cancellable() = default;
    /// Idempotent. A no-op once the request has ended.
    virtual void cancel() = 0;
    /// True when a cancel came before the request ended.
    virtual bool isCancelled() const = 0;
};

/// What an attempt hands the handle so a cancel can abort it.
struct CancellableTask {
    virtual ~CancellableTask() = default;
    virtual void cancel() = 0;
};

enum class RequestState : int {
    Queued = 0,  ///< waiting for one of the API's request slots
    Running,     ///< holds a slot; an attempt may be on the wire
    Cancelled,   ///< cancelled; the cancelled completion has not run yet
    Done,        ///< ended: the completion has run or is running
};

/// What finish() tells the API to do.
struct RequestEnding {
    bool deliver = false;      ///< run the caller's completion: true for the first finish() only
    bool releaseSlot = false;  ///< give the request slot back: true at most once, and only if one was taken
    bool asCancelled = false;  ///< deliver ErrorCode::Cancelled in place of the result
};

/// One API request.
class RequestHandle final : public Cancellable {
public:
    RequestState state() const;
    bool isCancelled() const override;

    /// Queued: the request will give its slot back as soon as it gets one and
    /// never send anything. Running: the attempt on the wire is aborted, and a
    /// retry or a replay after a token refresh does not start.
    void cancel() override;

    // For the request's own pipeline:

    /// The request now holds a slot. True: send it (Queued -> Running). False:
    /// it was cancelled while queued; call finish() at once.
    bool slotAcquired();

    /// Registers the task of an attempt, before it is resumed. False when the
    /// request was cancelled: do not resume the task; call finish().
    bool beginAttempt(std::shared_ptr<CancellableTask> task);

    /// The request has ended, however it ended. Call it on every ending path.
    RequestEnding finish();

private:
    mutable std::mutex mutex_;
    RequestState state_ = RequestState::Queued;
    bool cancelled_ = false;
    bool slotHeld_ = false;
    std::shared_ptr<CancellableTask> task_;
};

struct OperationEnding {
    bool first = false;        ///< true for the first caller only, and never after a cancel handler has claimed the ending
    bool asCancelled = false;  ///< a cancel came first
};

/// Several requests behind one handle: a paged fetch, a per-kind search, a
/// resolve of several refs. Cancelling it cancels every request added to it,
/// including ones added later.
class OperationHandle final : public Cancellable {
public:
    /// Without a cancel handler, a cancelled operation ends through its own
    /// pipeline: the request in flight comes back cancelled, and finish()
    /// reports asCancelled.
    ///
    /// With one, cancel() ends the operation at once: it calls the handler
    /// once, outside any lock, on the cancelling thread, and no later finish()
    /// is the first.
    explicit OperationHandle(std::function<void()> cancelHandler = nullptr);

    bool isCancelled() const override;
    /// True once the operation has ended (finished or claimed by a cancel).
    bool isFinished() const;
    void cancel() override;

    // For the operation's owner:

    /// Cancelled with this operation. When the operation is already cancelled,
    /// `child` is cancelled at once and false is returned. Null is ignored.
    bool addChild(std::shared_ptr<Cancellable> child);

    /// The operation has ended.
    OperationEnding finish();

private:
    mutable std::mutex mutex_;
    bool cancelled_ = false;
    bool finished_ = false;
    std::vector<std::shared_ptr<Cancellable>> children_;
    std::function<void()> cancelHandler_;
};

JL_COMPONENT_END
