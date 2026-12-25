#pragma once

#include "common/Executor.h"
#include "common/ShutdownGate.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

// The art fetches that are out. Each holds a place in the shutdown gate through its ticket, along with its work: the track
// and what stops it. The task that fetches owns the ticket, so the work is released before the place is given up, whether
// the task ran or was dropped.
//
// Work has stop(), which may be called from any thread.
template <class Work> class FetchTickets {
public:
    using Ticket = std::shared_ptr<GateHeld<Work>>;

    FetchTickets(ShutdownGate& gate, Executor& executor) : gate_(gate), executor_(executor) {}

    // Test *ticket: false when the gate refused the place (shutdown has begun), and then nothing may be fetched.
    template <class... Args> Ticket make(Args&&... args) {
        auto ticket = std::make_shared<GateHeld<Work>>(gate_, std::forward<Args>(args)...);
        if (!*ticket) return ticket;
        std::lock_guard lock(mutex_);
        std::erase_if(live_, [](const auto& weak) { return weak.expired(); });
        live_.push_back(ticket);
        return ticket;
    }

    // On a worker, never on main: stopping runs the notifications of whoever registered, at once and under a lock of the
    // host, and one that blocked would hold main up. The task owns the tickets, so their places cover it and the quit's
    // wait bounds it.
    void stop(std::vector<Ticket> tickets) {
        if (tickets.empty()) return;
        executor_.post(Priority::UserInitiated, [tickets = std::move(tickets)] {
            for (const Ticket& ticket : tickets) {
                try { ticket->value().stop(); } catch (...) {}
            }
        });
    }

    // For the quit: every fetch that is running or queued.
    void stopAll() {
        std::vector<Ticket> running;
        {
            std::lock_guard lock(mutex_);
            for (const auto& weak : live_) {
                if (Ticket ticket = weak.lock()) running.push_back(std::move(ticket));
            }
            live_.clear();
        }
        stop(std::move(running));
    }

private:
    ShutdownGate& gate_;
    Executor& executor_;
    std::mutex mutex_;
    std::vector<std::weak_ptr<GateHeld<Work>>> live_;
};

JL_COMPONENT_END
