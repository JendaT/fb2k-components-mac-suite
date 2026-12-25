//
//  QuitState.h
//  foo_jl_shell
//
//  Whether foobar2000 is quitting, and what the shell does then, in order.
//  Once it has begun, nothing looks up a service any more.
//

#pragma once

#include "common/Observers.h"

#include <array>
#include <atomic>

JL_COMPONENT_BEGIN(shell)

/// Windows first: a toolbar the shell hid has to show again before
/// foobar2000 saves its window state. Then whoever holds an SDK callback of
/// its own (Panels), then the callbacks the shells share.
enum class QuitStage { Windows, Panels, Callbacks };

class QuitState {
public:
    /// Any thread.
    bool quitting() const { return quitting_.load(); }

    /// The rest: main thread.
    [[nodiscard]] ObserverList<>::Token onQuit(QuitStage stage, std::function<void()> callback) {
        return stages_[static_cast<std::size_t>(stage)].add(std::move(callback));
    }
    /// Sets the flag, then runs each stage in the order of registration.
    void begin() {
        quitting_.store(true);
        for (auto& stage : stages_) stage.notify();
    }

private:
    std::atomic<bool> quitting_{false};
    std::array<ObserverList<>, 3> stages_;
};

JL_COMPONENT_END
