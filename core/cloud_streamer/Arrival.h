#pragma once
#include "common/DateTime.h"
#include <condition_variable>
#include <mutex>
JL_COMPONENT_BEGIN(cloud_streamer)
// A value that one thread brings, once, and another waits for. Both hold it in a shared_ptr: the one that waits may give up.
template <class T> class Arrival {
public:
    void bring(T value) {
        {
            const std::lock_guard lock(mutex_);
            value_ = std::move(value);
        }
        arrived_.notify_all();
    }
    bool wait(Millis limit) {                                      // whether it is there
        std::unique_lock lock(mutex_);
        return arrived_.wait_for(lock, limit, [this] { return value_.has_value(); });
    }
    T take() {                                                     // once wait() has said so
        const std::lock_guard lock(mutex_);
        return std::move(*value_);
    }
private:
    std::mutex mutex_;
    std::condition_variable arrived_;
    std::optional<T> value_;
};
JL_COMPONENT_END
