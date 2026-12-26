//
//  SortJobs.h
//  foo_simplaylist_mac
//
//  A column header's sorts while their order is worked out off main: which are out, how one is cancelled and what a quit does
//  with them. What sorts is given to it.
//

#pragma once

#include "PlaylistEditHost.h"
#include "QuitGate.h"
#include "common/Executor.h"

#include <functional>
#include <memory>
#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// What one sort holds for its length, in its place in the shutdown gate: the tracks, the compiled script and an abort of its
// own. The lane's task owns it, so a worker inside the host's format still has the abort it reads, and the handles and the
// script go before the place does.
class SortWork {
public:
    using Order = std::shared_ptr<std::vector<size_t>>;
    virtual ~SortWork() = default;
    virtual Order order() = 0;  // on the lane. Null if it was aborted or failed; never throws
    virtual void abort() = 0;   // any thread but main: whoever listens for it runs inside the call
    virtual bool isAborted() const = 0;
};

// The process's. Main thread, and it outlives every sort.
class SortJobs {
public:
    using Done = std::function<void(std::optional<std::vector<size_t>>)>;
    using Guarded = std::function<bool(const char *what, const std::function<void()> &body)>;

    SortJobs(Executor &executor, QuitGate &gate, Guarded guarded);
    SortJobs(const SortJobs &) = delete;
    SortJobs &operator=(const SortJobs &) = delete;

    // Null once the gate is closing. done stays on main, never in the work, and is called there with the order, or with
    // nullopt for a cancel, an abort or a failure; at quit, not at all.
    SortJobPtr start(std::unique_ptr<SortWork> work, Done done);

    // on_quit, right after the gate closes: every sort whose order is out is aborted, off main. Each holds a place in the
    // gate, so the quit's wait covers it and its abort ends it within a track's formatting, not at the wait's timeout. No
    // answer reaches a panel from then on.
    void stopForQuit();

private:
    class Job;
    struct State;
    const std::shared_ptr<State> m_state;
};

JL_COMPONENT_END
