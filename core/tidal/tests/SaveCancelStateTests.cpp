//
//  SaveCancelStateTests.cpp
//
//  Unit tests for which download batches a Cancel applies to.
//

#include "tidal/SaveCancelState.h"
#include "common/tests/Check.h"
#include <thread>
#include <vector>

using jl::tidal::SaveCancelState;

TEST(nothingCancelledByDefault) {
    SaveCancelState s;
    uint64_t a = s.enqueue();
    uint64_t b = s.enqueue();
    CHECK_EQ(a, 1u);  // first batch is 1
    CHECK_EQ(b, 2u);  // second batch is 2
    CHECK(!s.isCancelled(a));  // fresh batch runs
    CHECK(!s.isCancelled(b));  // fresh batch runs
    CHECK(!s.isCancelled(0));  // sequence 0 is never cancelled
}

TEST(cancelCoversRunningAndQueued) {
    SaveCancelState s;
    uint64_t running = s.enqueue();
    uint64_t waiting = s.enqueue();
    s.cancelAll();
    CHECK(s.isCancelled(running));  // running batch stops
    CHECK(s.isCancelled(waiting));  // batch waiting at the Cancel is dropped
}

TEST(batchAfterCancelRuns) {
    SaveCancelState s;
    uint64_t old = s.enqueue();
    s.cancelAll();
    uint64_t fresh = s.enqueue();
    CHECK(s.isCancelled(old));  // old batch stays cancelled
    CHECK(!s.isCancelled(fresh));  // batch queued after the Cancel runs
}

TEST(cancelWithNothingQueued) {
    SaveCancelState s;
    s.cancelAll();
    uint64_t fresh = s.enqueue();
    CHECK(!s.isCancelled(fresh));  // a Cancel with nothing queued does not poison the next batch
}

TEST(repeatedCancels) {
    SaveCancelState s;
    uint64_t a = s.enqueue();
    s.cancelAll();
    s.cancelAll();
    uint64_t b = s.enqueue();
    uint64_t c = s.enqueue();
    CHECK(s.isCancelled(a));  // first stays cancelled
    CHECK(!s.isCancelled(b) && !s.isCancelled(c));  // later batches run
    s.cancelAll();
    CHECK(s.isCancelled(b) && s.isCancelled(c));  // second Cancel covers them
    uint64_t d = s.enqueue();
    CHECK(!s.isCancelled(d));  // and the next one runs again
}

TEST(concurrentEnqueueAndCancel) {
    // Sequence numbers stay unique and a Cancel never un-cancels anything.
    SaveCancelState s;
    std::vector<uint64_t> seqs[4];
    std::vector<std::thread> threads;
    for (int t = 0; t < 4; t++) {
        threads.emplace_back([&s, &seqs, t]() {
            for (int i = 0; i < 1000; i++) {
                seqs[t].push_back(s.enqueue());
                if (i % 97 == 0) s.cancelAll();
            }
        });
    }
    for (auto &th : threads) th.join();
    std::vector<bool> seen(4001, false);
    bool unique = true;
    for (auto &v : seqs) {
        for (uint64_t q : v) {
            if (q == 0 || q > 4000 || seen[q]) unique = false;
            else seen[q] = true;
        }
    }
    CHECK(unique);  // 4000 enqueues give 4000 distinct sequence numbers
    s.cancelAll();
    bool allCancelled = true;
    for (uint64_t q = 1; q <= 4000; q++) if (!s.isCancelled(q)) allCancelled = false;
    CHECK(allCancelled);  // a final Cancel covers every batch
    CHECK(!s.isCancelled(s.enqueue()));  // the next batch runs
}
