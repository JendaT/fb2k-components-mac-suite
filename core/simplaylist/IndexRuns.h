//
//  IndexRuns.h
//  foo_simplaylist_mac
//
//  Places in a playlist as runs, for the masks and orders its host takes and gives.
//

#pragma once

#include "PlaylistHost.h"

#include <algorithm>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// Whether a place is in the runs, and the next one that is or isn't, without a look at every place: a mask of the host's is
// walked with find.
class IndexRuns {
public:
    // Sorted and apart.
    explicit IndexRuns(std::vector<IndexRange> runs) : m_runs(std::move(runs)) {}

    bool contains(size_t place) const {
        const auto run = firstEndingAfter(place);
        return run != m_runs.end() && run->begin <= place;
    }

    // The first place from start on, before end, that is in the runs (or isn't, with in false); end if there is none.
    size_t find(bool in, size_t start, size_t end) const {
        const auto run = firstEndingAfter(start);
        size_t at = start;
        if (in) {
            if (run == m_runs.end()) return end;
            at = std::max(start, run->begin);
        } else if (run != m_runs.end() && run->begin <= start) {
            at = run->end;  // runs are apart, so the one after it starts past its end
        }
        return std::min(at, end);
    }

private:
    std::vector<IndexRange>::const_iterator firstEndingAfter(size_t place) const {
        return std::upper_bound(m_runs.begin(), m_runs.end(), place,
                                [](size_t value, const IndexRange &run) { return value < run.end; });
    }

    const std::vector<IndexRange> m_runs;
};

// The places in order as runs, one more at the end.
inline void appendToRuns(std::vector<IndexRange> &runs, size_t place) {
    if (!runs.empty() && runs.back().end == place) {
        runs.back().end = place + 1;
    } else {
        runs.push_back({place, place + 1});
    }
}

// order[i] names each of count places once.
inline bool isPermutation(const std::vector<size_t> &order, size_t count) {
    if (order.size() != count) return false;
    std::vector<bool> seen(count, false);
    for (const size_t from : order) {
        if (from >= count || seen[from]) return false;
        seen[from] = true;
    }
    return true;
}

JL_COMPONENT_END
