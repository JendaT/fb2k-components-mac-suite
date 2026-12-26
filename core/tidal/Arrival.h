//
//  Arrival.h
//
//  For threads that have to wait: an answer that another thread brings, and
//  the wait for it that looks up now and then whether it is still wanted
//

#pragma once

#include "common/DateTime.h"
#include <atomic>
#include <condition_variable>
#include <mutex>

JL_COMPONENT_BEGIN(tidal)

/// One value, brought once. Both sides hold it in a shared_ptr: the one that
/// waits may give up.
template <class T> class Arrival {
public:
    void bring(T value) {
        {
            const std::lock_guard lock(mutex_);
            value_ = std::move(value);
        }
        arrived_.notify_all();
    }
    /// Whether it is there.
    bool wait(Millis limit) {
        std::unique_lock lock(mutex_);
        return arrived_.wait_for(lock, limit, [this] { return value_.has_value(); });
    }
    /// Once, after wait() has said so.
    T take() {
        const std::lock_guard lock(mutex_);
        return *std::move(value_);
    }

private:
    std::mutex mutex_;
    std::condition_variable arrived_;
    std::optional<T> value_;
};

/// Between two looks at the abort. Limits are counted in looks, so tests that
/// reach one make this shorter.
inline std::atomic<Millis> lookInterval{Millis(100)};

enum class Waited { Arrived, Aborted, TimedOut };

template <class T> Waited waitFor(Arrival<T> &arrival, int looks, const std::function<bool()> &isAborted) {
    int count = 0;
    while (!arrival.wait(lookInterval.load())) {
        if (isAborted()) return Waited::Aborted;
        if (++count > looks) return Waited::TimedOut;
    }
    return Waited::Arrived;
}

JL_COMPONENT_END
