// IntakeDecorStats: what each note changes, the log line letter for letter, and notes from several threads.
#include "intake/IntakeDecorStats.h"
#include "common/tests/Check.h"
#include <thread>

using jl::intake::DecorStats;
using jl::intake::DecorStatsFigures;

TEST(unused) {
    CHECK_EQ(DecorStats::formatLine(DecorStats().figures()),
             "decor_stats: batch 0 items 0 us; since invalidation 0 items; totals 0 batches, 0 items, avg 0 us, max 0 us; "
             "loads 0, invalidations 0");
}

TEST(notes) {
    DecorStats stats;
    stats.noteLoad();
    stats.noteBatch(64, 120);
    stats.noteBatch(10, 501);
    DecorStatsFigures f = stats.figures();
    CHECK_EQ(f.loads, 1);
    CHECK_EQ(f.batches, 2);
    CHECK_EQ(f.items, 74);
    CHECK_EQ(f.itemsSinceInvalidation, 74);
    CHECK_EQ(f.batchMicrosTotal, 621);
    CHECK_EQ(f.batchMicrosMax, 501);
    CHECK_EQ(f.lastBatchItems, 10);
    CHECK_EQ(f.lastBatchMicros, 501);
    stats.noteInvalidation();
    CHECK_EQ(stats.figures().itemsSinceInvalidation, 0);
    CHECK_EQ(stats.figures().items, 74);
    stats.noteBatch(1, 0);
    f = stats.figures();
    CHECK_EQ(f.batchMicrosMax, 501);
    CHECK_EQ(DecorStats::formatLine(f),
             "decor_stats: batch 1 items 0 us; since invalidation 1 items; totals 3 batches, 75 items, avg 207 us, "
             "max 501 us; loads 1, invalidations 1");
}

TEST(threads) {
    DecorStats stats;
    std::vector<std::thread> all;
    for (unsigned t = 0; t < 4; ++t) all.emplace_back([&stats, t] {
        for (unsigned i = 0; i < 5000; ++i) stats.noteBatch(2, t * 5000 + i);
    });
    for (std::thread& t : all) t.join();
    const DecorStatsFigures f = stats.figures();
    CHECK_EQ(f.batches, 20000);
    CHECK_EQ(f.items, 40000);
    CHECK_EQ(f.batchMicrosMax, 19999);
    CHECK_EQ(f.batchMicrosTotal, 199990000);
}
