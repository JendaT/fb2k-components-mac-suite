#import <Foundation/Foundation.h>
#include <algorithm>
#include <random>
#include "common/Collections.h"
#include "common/tests/Check.h"

// The same random operations on an IndexSet and on an NSMutableIndexSet.

using namespace jl;

namespace {
NSRange ns(IndexSet::Range r) { return NSMakeRange(static_cast<NSUInteger>(r.begin), static_cast<NSUInteger>(r.end - r.begin)); }
std::optional<std::int64_t> value(NSUInteger i) { return i == NSNotFound ? std::nullopt : std::optional(static_cast<std::int64_t>(i)); }
std::vector<IndexSet::Range> rangesOf(NSIndexSet* s) {
    __block std::vector<IndexSet::Range> out;
    [s enumerateRangesUsingBlock:^(NSRange r, BOOL*) { out.push_back({static_cast<std::int64_t>(r.location), static_cast<std::int64_t>(NSMaxRange(r))}); }];
    return out;
}
}

TEST(indexSetIsNSIndexSet) {
    std::mt19937 random(20261224);
    int different = 0;
    for (int round = 0; round < 300; ++round) @autoreleasepool {
        const std::int64_t space = round % 3 == 0 ? 20 : round % 3 == 1 ? 200 : 100000;
        const auto below = [&](std::int64_t n) { return static_cast<std::int64_t>(random() % static_cast<std::uint64_t>(n)); };
        IndexSet mine;
        NSMutableIndexSet* theirs = [NSMutableIndexSet new];
        for (int step = 0; step < 200; ++step) {
            const std::int64_t from = below(space);
            const IndexSet::Range r{from, from + below(space / 5 + 1)};   // some are empty
            switch (below(8)) {
                case 0: case 1: case 2: mine.add(r); [theirs addIndexesInRange:ns(r)]; break;
                case 3: case 4: mine.remove(r); [theirs removeIndexesInRange:ns(r)]; break;
                case 5: { const std::int64_t by = below(space / 4 + 1); mine.shift(from, by); [theirs shiftIndexesStartingAtIndex:static_cast<NSUInteger>(from) by:by]; break; }
                case 6: { const std::int64_t by = -below(std::min(from, space / 4) + 1); mine.shift(from, by); [theirs shiftIndexesStartingAtIndex:static_cast<NSUInteger>(from) by:by]; break; }
                case 7: if (step % 50 == 49) { mine.clear(); [theirs removeAllIndexes]; } break;
            }
            const auto at = static_cast<NSUInteger>(from);
            const bool same = std::ranges::equal(mine.ranges(), rangesOf(theirs)) && mine.count() == static_cast<std::int64_t>(theirs.count) && mine.empty() == (theirs.count == 0)
                && mine.first() == value(theirs.firstIndex) && mine.last() == value(theirs.lastIndex)
                && mine.contains(from) == [theirs containsIndex:at] && mine.contains(r) == [theirs containsIndexesInRange:ns(r)]
                && mine.intersects(r) == [theirs intersectsIndexesInRange:ns(r)]
                && mine.after(from) == value([theirs indexGreaterThanIndex:at]) && mine.before(from) == value([theirs indexLessThanIndex:at]);
            if (!same && ++different <= 5) std::printf("differs in round %d, step %d, at %lld to %lld\n", round, step, from, r.end);
        }
    }
    CHECK_EQ(different, 0);
}
