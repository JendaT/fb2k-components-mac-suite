//
//  MacWorkers.mm
//  foo_jl_bpm_mac
//

#include "MacWorkers.h"

#include <pthread.h>
#include <thread>

JL_COMPONENT_BEGIN(bpm)

namespace {

class ThreadWorkers final : public Workers {
public:
    ThreadWorkers(unsigned count, std::function<void(unsigned)> body) : body_(std::move(body)), running_(count) {
        threads_.reserve(count);
        for (unsigned worker = 0; worker < count; worker++) threads_.emplace_back([this, worker] { run(worker); });
    }
    ~ThreadWorkers() override {
        for (std::thread &thread : threads_) thread.join();
    }

    bool waitDone(Millis limit) override {
        std::unique_lock<std::mutex> lock(mutex_);
        return wake_.wait_for(lock, limit, [this] { return running_ == 0; });
    }

private:
    void run(unsigned worker) {
        pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
        body_(worker);
        std::lock_guard<std::mutex> lock(mutex_);
        running_--;
        wake_.notify_all();
    }

    const std::function<void(unsigned)> body_;
    std::mutex mutex_;
    std::condition_variable wake_;
    unsigned running_;
    std::vector<std::thread> threads_;
};

} // namespace

std::unique_ptr<Workers> startMacWorkers(unsigned count, std::function<void(unsigned worker)> body) {
    return std::make_unique<ThreadWorkers>(count, std::move(body));
}

JL_COMPONENT_END
