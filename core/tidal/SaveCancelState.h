//
//  SaveCancelState.h
//
//  Which download batches a Cancel applies to. Every batch gets a sequence
//  number when it is queued; Cancel covers every batch queued so far (the
//  running one and all waiting behind it on the serial saver queue), and a
//  batch queued after the Cancel runs normally. That is what "reset when a
//  new batch is queued" has to mean on a serial queue: a plain flag cleared
//  at queue time would let the batches that were waiting at the Cancel run
//  after all.
//
//  Quitting is a separate flag in the saver and never resets.
//
//  Header-only, no SDK, no Foundation: unit-tested standalone
//  (tests/SaveCancelStateTests.cpp). Safe to call from any thread.
//

#pragma once

#include "common/Base.h"
#include <atomic>
#include <cstdint>

JL_COMPONENT_BEGIN(tidal)

class SaveCancelState {
public:
    /// Sequence number for a batch being queued now (1, 2, 3...).
    uint64_t enqueue() { return m_lastIssued.fetch_add(1) + 1; }

    /// Cancels every batch queued so far, including the running one.
    void cancelAll() {
        const uint64_t issued = m_lastIssued.load();
        uint64_t current = m_cancelledThrough.load();
        // Never move backwards if two cancels race.
        while (current < issued && !m_cancelledThrough.compare_exchange_weak(current, issued)) {}
    }

    /// Whether the batch with this sequence number was cancelled.
    bool isCancelled(uint64_t seq) const { return seq != 0 && seq <= m_cancelledThrough.load(); }

private:
    std::atomic<uint64_t> m_lastIssued{0};
    std::atomic<uint64_t> m_cancelledThrough{0};
};

JL_COMPONENT_END
