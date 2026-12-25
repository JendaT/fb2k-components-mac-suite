//
//  LimitedCalls.h
//
//  Calls that answer on any thread, a few of them at a time
//

#pragma once

#include "common/Executor.h"
#include <mutex>

JL_COMPONENT_BEGIN(tidal)

/// Makes `count` calls in their order, at most `limit` open at once, and runs
/// `last` after the last answer. `call(i, answered)` starts call i, on the
/// caller's thread or on that of an answer; `answered` may come before it
/// returns and must come once. What was written before an answer can be read in
/// `last`.
inline void makeLimitedCalls(std::size_t count, std::size_t limit, std::function<void(std::size_t i, Task answered)> call, Task last) {
    struct Calls : std::enable_shared_from_this<Calls> {
        std::mutex mutex;
        std::size_t next = 0, open = 0, count = 0, limit = 0;
        bool isStarting = false;  // one thread at a time, so that they start in order and an answer at once doesn't nest
        std::function<void(std::size_t, Task)> call;
        Task last;

        void answered() {
            {
                const std::lock_guard lock(mutex);
                --open;
            }
            start();
        }
        void start() {
            std::unique_lock lock(mutex);
            if (isStarting) return;
            isStarting = true;
            while (next < count && open < limit) {
                const std::size_t i = next++;
                ++open;
                lock.unlock();
                call(i, [self = shared_from_this()] { self->answered(); });
                lock.lock();
            }
            isStarting = false;
            const Task ended = next == count && open == 0 ? std::exchange(last, nullptr) : nullptr;
            lock.unlock();
            if (ended) ended();
        }
    };
    const auto calls = std::make_shared<Calls>();
    calls->count = count;
    calls->limit = limit;
    calls->call = std::move(call);
    calls->last = std::move(last);
    calls->start();
}

JL_COMPONENT_END
