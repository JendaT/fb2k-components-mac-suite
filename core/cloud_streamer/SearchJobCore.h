//
//  SearchJobCore.h
//  cloud_streamer
//
//  Pure per-job search state: one abort flag and one delivery claim per job,
//  plus the main-thread registry that cancels every live job at quit.
//  C++17, header-only, no Foundation or SDK, so the unit tests compile it
//  standalone.
//

#pragma once

#include "common/Base.h"
#include <atomic>
#include <cstdint>
#include <memory>
#include <unordered_map>

JL_COMPONENT_BEGIN(cloud_streamer)

// Held only through SearchJobPtr: blocks capture the pointer by value, since
// the atomics can't be copied and the worker needs them alive while it runs.
struct SearchJobState {
    std::atomic<bool> abort{false};
    std::atomic<bool> delivered{false};
    uint64_t id = 0;
};

using SearchJobPtr = std::shared_ptr<SearchJobState>;

// True exactly once per job.
inline bool claimDelivery(const SearchJobPtr& job) {
    return job && !job->delivered.exchange(true);
}

enum class DeliveryOutcome {
    Results,    // deliver what the backend returned
    Cancelled,  // deliver "cancelled", never results
    Drop        // deliver nothing
};

// Called in the main-thread hop after the worker finished. Abort is read here,
// not on the worker, so a cancel that lands after the backend returned still
// yields Cancelled.
inline DeliveryOutcome deliveryOutcome(const SearchJobPtr& job, bool quitting) {
    if (!job || quitting) return DeliveryOutcome::Drop;
    if (!claimDelivery(job)) return DeliveryOutcome::Drop;
    if (job->abort.load()) return DeliveryOutcome::Cancelled;
    return DeliveryOutcome::Results;
}

// Main thread only.
class JobRegistry {
public:
    // Returns nullptr once quitting.
    SearchJobPtr start() {
        if (m_quitting) return nullptr;
        auto job = std::make_shared<SearchJobState>();
        job->id = ++m_nextId;
        m_live[job->id] = job;
        return job;
    }

    // Quit: sets quitting and aborts every live job.
    void cancelAll() {
        m_quitting = true;
        for (auto& entry : m_live) {
            entry.second->abort.store(true);
        }
    }

    void finish(uint64_t id) { m_live.erase(id); }

    bool quitting() const { return m_quitting; }
    size_t liveCount() const { return m_live.size(); }

private:
    std::unordered_map<uint64_t, SearchJobPtr> m_live;
    uint64_t m_nextId = 0;
    bool m_quitting = false;
};

JL_COMPONENT_END
