//
//  PlaylistPageCore.h
//  foo_jl_shellvanced_mac
//
//  Pure logic for the Spotify-style playlist page: cover mosaic picks,
//  duration/song labels, drag-reorder planning, row filtering and
//  playing-row lookup. Header-only, no SDK / Foundation dependencies.
//

#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <set>
#include <string>
#include <vector>

namespace playlistpage {

// `%rating%` text -> 0-5 (empty / junk -> 0, clamped).
inline int parseRating(const std::string& s) {
    const long v = std::strtol(s.c_str(), nullptr, 10);
    return v < 0 ? 0 : (v > 5 ? 5 : (int)v);
}

// Indices of the first item of each of the first maxTiles distinct non-empty keys.
inline std::vector<size_t> mosaicPicks(const std::vector<std::string>& albumKeys, size_t maxTiles = 4) {
    std::vector<size_t> out;
    std::set<std::string> seen;
    for (size_t i = 0; i < albumKeys.size() && out.size() < maxTiles; ++i) {
        if (albumKeys[i].empty()) continue;
        if (seen.insert(albumKeys[i]).second) out.push_back(i);
    }
    return out;
}

inline std::string formatTotalDuration(double seconds) {
    long long total = seconds > 0 ? (long long)std::llround(seconds) : 0;
    if (total <= 0) return "0 sec";
    long long h = total / 3600;
    long long m = (total % 3600) / 60;
    long long s = total % 60;
    if (h >= 1) return std::to_string(h) + " h " + std::to_string(m) + " min";
    if (m == 0) return std::to_string(s) + " sec";
    return std::to_string(m) + " min " + std::to_string(s) + " sec";
}

inline std::string songsLabel(size_t n) {
    return std::to_string(n) + (n == 1 ? " song" : " songs");
}

struct ReorderPlan {
    std::vector<size_t> order;
    size_t firstMoved = 0;
};

inline ReorderPlan planMove(size_t count, const std::vector<size_t>& selected, size_t dropRow) {
    std::vector<size_t> sel;
    for (size_t s : selected)
        if (s < count) sel.push_back(s);
    std::sort(sel.begin(), sel.end());
    sel.erase(std::unique(sel.begin(), sel.end()), sel.end());

    if (dropRow > count) dropRow = count;

    ReorderPlan plan;
    if (sel.empty()) {
        plan.order.resize(count);
        for (size_t i = 0; i < count; ++i) plan.order[i] = i;
        plan.firstMoved = dropRow;
        return plan;
    }

    std::vector<size_t> remaining;
    size_t pos = 0;
    for (size_t i = 0; i < count; ++i) {
        if (std::binary_search(sel.begin(), sel.end(), i)) continue;
        if (i < dropRow) ++pos;
        remaining.push_back(i);
    }
    plan.order.reserve(count);
    plan.order.insert(plan.order.end(), remaining.begin(), remaining.begin() + pos);
    plan.order.insert(plan.order.end(), sel.begin(), sel.end());
    plan.order.insert(plan.order.end(), remaining.begin() + pos, remaining.end());
    plan.firstMoved = pos;
    return plan;
}

// Inputs are pre-folded (lowercase, diacritics removed) by the caller.
inline std::vector<size_t> filterRows(const std::vector<std::string>& foldedHaystacks,
                                      const std::string& foldedNeedle) {
    std::vector<std::string> words;
    std::string cur;
    for (char c : foldedNeedle) {
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f' || c == '\v') {
            if (!cur.empty()) { words.push_back(cur); cur.clear(); }
        } else {
            cur.push_back(c);
        }
    }
    if (!cur.empty()) words.push_back(cur);

    std::vector<size_t> out;
    for (size_t i = 0; i < foldedHaystacks.size(); ++i) {
        bool ok = true;
        for (const auto& w : words) {
            if (foldedHaystacks[i].find(w) == std::string::npos) { ok = false; break; }
        }
        if (ok) out.push_back(i);
    }
    return out;
}

inline long playingRow(const std::vector<uintptr_t>& handles, uintptr_t playing, bool sourceMatches) {
    if (!sourceMatches) return -1;
    for (size_t i = 0; i < handles.size(); ++i)
        if (handles[i] == playing) return (long)i;
    return -1;
}

} // namespace playlistpage
