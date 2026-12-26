//
//  JoinedCalls.h
//
//  Several calls that answer on any thread, and what follows the last answer
//

#pragma once

#include "common/Executor.h"
#include <atomic>

JL_COMPONENT_BEGIN(tidal)

/// It starts with one open call, its maker's own, so that answers that come
/// while calls are still being added don't end it: answer() once all are.
class JoinedCalls {
public:
    /// `last` runs once, on the thread of the last answer. What was written
    /// before any answer() can be read in it.
    explicit JoinedCalls(Task last) : last_(std::move(last)) {}

    void add() { ++open_; }
    void answer() {
        if (--open_ == 0) std::exchange(last_, nullptr)();
    }

private:
    std::atomic<int> open_{1};
    Task last_;
};

JL_COMPONENT_END
