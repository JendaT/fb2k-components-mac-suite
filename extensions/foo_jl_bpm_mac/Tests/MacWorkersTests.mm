//
//  MacWorkersTests.mm
//  foo_jl_bpm_mac
//
// TEST_DEPS: src/Integration/MacWorkers.mm
//

#include "../src/Integration/MacWorkers.h"
#include "bpm/tests/TestHarness.h"

#include <dispatch/dispatch.h>
#include <pthread.h>
#include <thread>

using namespace jl;
using namespace jl::bpm;

namespace {

// Far more tasks than the system gives threads to, all waiting
class FullUtilityPool {
public:
    FullUtilityPool() {
        for (int i = 0; i < kTasks; i++) {
            dispatch_group_async(group_, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ dispatch_semaphore_wait(gate_, DISPATCH_TIME_FOREVER); });
        }
    }
    ~FullUtilityPool() {
        for (int i = 0; i < kTasks; i++) dispatch_semaphore_signal(gate_);
        dispatch_group_wait(group_, DISPATCH_TIME_FOREVER);
    }

private:
    static constexpr int kTasks = 600;
    const dispatch_group_t group_ = dispatch_group_create();
    const dispatch_semaphore_t gate_ = dispatch_semaphore_create(0);
};

// Every worker waits for all the others, so none may be held back
void testAllRunAtOnceWhateverOthersDo() {
    g_context = "full pool";
    constexpr unsigned kCount = 8;
    std::optional<FullUtilityPool> pool(std::in_place);
    std::mutex mutex;
    std::condition_variable wake;
    unsigned begun = 0, together = 0, utility = 0;
    std::vector<int> times(kCount);
    {
        const auto workers = startMacWorkers(kCount, [&](unsigned worker) {
            std::unique_lock<std::mutex> lock(mutex);
            times[worker]++;
            utility += qos_class_self() == QOS_CLASS_UTILITY;
            begun++;
            wake.notify_all();
            together += wake.wait_for(lock, std::chrono::seconds(20), [&] { return begun == kCount; });
        });
        CHECK(workers->waitDone(std::chrono::seconds(30)), "not held back");
        pool.reset();                   // so that a failure ends too
    }
    CHECK_EQ(together, kCount, "all at once");
    CHECK_EQ(utility, kCount, "at Utility priority");
    CHECK(times == std::vector<int>(kCount, 1), "each number once");
}

void testWaiting() {
    g_context = "waiting";
    std::atomic<bool> go{ false }, ended{ false };
    {
        const auto workers = startMacWorkers(1, [&](unsigned) {
            go.wait(false);
            std::this_thread::sleep_for(std::chrono::milliseconds(50));
            ended = true;
        });
        CHECK(!workers->waitDone(Millis(20)), "still running");
        go = true;
        go.notify_all();
    }
    CHECK(ended, "destroyed only after the last worker");
}

} // namespace

int main() {
    testAllRunAtOnceWhateverOthersDo();
    testWaiting();
    TEST_MAIN_END();
}
