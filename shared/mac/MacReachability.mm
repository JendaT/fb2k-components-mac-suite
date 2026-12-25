#include "MacSystem.h"
#include "Services.h"
#include "common/Observers.h"
#include <atomic>
#include <mutex>
// The components' projects don't link it.
__asm__(".linker_option \"-framework\", \"Network\"");
JL_BEGIN
namespace {
TimerToken watchNetwork(std::function<void(bool)> changed) {
    const nw_path_monitor_t monitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(monitor, dispatch_queue_create("jl.reachability", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0)));
    nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
        changed(isOnline(nw_path_get_status(path)));
    });
    nw_path_monitor_start(monitor);
    return TimerToken([monitor] { nw_path_monitor_cancel(monitor); });
}

// Nothing is watched before the first question. Until the system has answered, and if it never does, the network counts as there.
class MacReachability final : public Reachability {
public:
    MacReachability(std::shared_ptr<Executor> executor, NetworkWatch watch) : watch_(std::move(watch)), state_(std::make_shared<State>()) { state_->executor = std::move(executor); }
    bool online() const override { start(); return state_->online; }
    TimerToken onChange(Task onMain) override {
        auto token = std::make_shared<ObserverList<>::Token>(state_->observers.add(std::move(onMain)));
        start();
        return TimerToken([token] { token->reset(); });
    }
private:
    struct State {
        std::shared_ptr<Executor> executor;
        std::atomic<bool> online = true;
        bool told = true;                                          // main thread, as are the observers
        ObserverList<> observers;
    };
    void start() const {
        std::call_once(started_, [this] {
            running_ = watch_([weak = std::weak_ptr(state_)](bool online) {
                const auto state = weak.lock();
                if (!state || state->online.exchange(online) == online) return;
                state->executor->postMain([weak] {
                    const auto s = weak.lock();
                    if (!s) return;
                    const bool now = s->online;
                    if (std::exchange(s->told, now) != now) s->observers.notify();   // back again in the meantime: nothing to tell
                });
            });
        });
    }
    const NetworkWatch watch_;
    const std::shared_ptr<State> state_;
    mutable std::once_flag started_;
    mutable TimerToken running_;
};
}
// satisfiable: a VPN or a modem that a request brings up
bool isOnline(nw_path_status_t status) { return status == nw_path_status_satisfied || status == nw_path_status_satisfiable; }
std::shared_ptr<Reachability> makeReachability(std::shared_ptr<Executor> executor, NetworkWatch watch) {
    return std::make_shared<MacReachability>(std::move(executor), watch ? std::move(watch) : NetworkWatch(watchNetwork));
}
JL_END
