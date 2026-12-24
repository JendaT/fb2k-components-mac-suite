//
//  TrackFacets.h
//  foo_simplaylist_mac
//
//  Local's table of each track's year, BPM and genres (S48), for a click on one of them and for a typed bpm:. A row is
//  eight bytes: the year, the BPM, and the number of its set of genres. Tracks with the same genres share a set, so a
//  genre's search looks at the sets first and then compares a number a row.
//
//  The rows are the corpus' tracks in its order. What the values are is TagValues.h's; a genre is its tagKey.
//
//  Header-only, no SDK and no Foundation. One thread at a time. Tested by tests/TrackFacetsTests.cpp; compiled as plain
//  C++ by Scripts/check_sdk_free.sh.
//

#pragma once

#include "TagValues.h"
#include "common/Base.h"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <map>
#include <string>
#include <unordered_map>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

class TrackFacets {
public:
    static constexpr size_t kAbortStride = 4096;  // rows between two looks at aborted

    void reserve(size_t rows) { m_rows.reserve(rows); }

    // The next row. year and bpm: 0 for none. An empty genre key is none.
    void add(uint16_t year, uint16_t bpm, const std::vector<std::string> &genreKeys) {
        m_rows.push_back(Row{year, bpm, setOf(genreKeys)});
    }

    // A row whose tags have changed; one past the end is left alone. Its old set stays in the list.
    void replace(size_t row, uint16_t year, uint16_t bpm, const std::vector<std::string> &genreKeys) {
        if (row < m_rows.size()) m_rows[row] = Row{year, bpm, setOf(genreKeys)};
    }

    size_t size() const { return m_rows.size(); }
    uint16_t bpm(size_t row) const { return row < m_rows.size() ? m_rows[row].bpm : 0; }

    // The matching rows, ascending, added to out. False when aborted said to stop.
    using Aborted = std::function<bool()>;

    bool year(uint16_t year, std::vector<uint32_t> &out, const Aborted &aborted) const {
        return scan(out, aborted, [year](const Row &row) { return year != 0 && row.year == year; });
    }

    bool bpm(TagValues::BpmRange range, std::vector<uint32_t> &out, const Aborted &aborted) const {
        return scan(out, aborted, [range](const Row &row) { return range.holds(row.bpm); });
    }

    bool genre(const std::string &key, std::vector<uint32_t> &out, const Aborted &aborted) const {
        const auto found = m_keys.find(key);
        if (found == m_keys.end()) return true;
        std::vector<char> holds(m_sets.size(), 0);
        for (size_t i = 0; i < m_sets.size(); i++) {
            holds[i] = std::binary_search(m_sets[i].begin(), m_sets[i].end(), found->second);
        }
        return scan(out, aborted, [&holds](const Row &row) { return holds[row.genreSet] != 0; });
    }

private:
    struct Row {
        uint16_t year = 0, bpm = 0;
        uint32_t genreSet = 0;
    };
    static_assert(sizeof(Row) == 8);

    uint32_t setOf(const std::vector<std::string> &genreKeys) {
        std::vector<uint32_t> set;
        for (const std::string &key : genreKeys) {
            if (!key.empty()) set.push_back(m_keys.try_emplace(key, (uint32_t)m_keys.size()).first->second);
        }
        if (set.empty()) return 0;
        std::sort(set.begin(), set.end());
        set.erase(std::unique(set.begin(), set.end()), set.end());
        const auto known = m_setNumbers.find(set);
        if (known != m_setNumbers.end()) return known->second;
        const uint32_t number = (uint32_t)m_sets.size();
        m_sets.push_back(set);
        m_setNumbers.emplace(std::move(set), number);
        return number;
    }

    template <class Match>
    bool scan(std::vector<uint32_t> &out, const Aborted &aborted, Match &&match) const {
        for (size_t i = 0; i < m_rows.size(); i++) {
            if (i % kAbortStride == 0 && aborted && aborted()) return false;
            if (match(m_rows[i])) out.push_back((uint32_t)i);
        }
        return true;
    }

    std::vector<Row> m_rows;
    std::unordered_map<std::string, uint32_t> m_keys;         // each genre's number
    std::vector<std::vector<uint32_t>> m_sets = std::vector<std::vector<uint32_t>>(1);  // each set's genres, ascending; 0 is no genre
    std::map<std::vector<uint32_t>, uint32_t> m_setNumbers;  // each set's number
};

JL_COMPONENT_END
