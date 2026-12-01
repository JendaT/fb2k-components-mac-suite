//
//  PresetCycleCore.h
//  foo_jl_milkvanced_mac
//
//  Pure preset ordering / cycling logic (no SDK, no AppKit).
//

#pragma once

#include <algorithm>
#include <cctype>
#include <cstddef>
#include <cstdint>
#include <random>
#include <string>
#include <vector>

namespace milk {

namespace detail {
inline std::string lowerCopy(const std::string &s) {
    std::string r = s;
    for (auto &ch : r) ch = (char)std::tolower((unsigned char)ch);
    return r;
}
inline bool hasPresetExt(const std::string &p) {
    std::string l = lowerCopy(p);
    auto ends = [&](const char *e) {
        size_t n = std::char_traits<char>::length(e);
        return l.size() >= n && l.compare(l.size() - n, n, e) == 0;
    };
    return ends(".milk") || ends(".prjm");
}
}

inline std::vector<std::string> sortPresetPaths(std::vector<std::string> paths) {
    paths.erase(std::remove_if(paths.begin(), paths.end(),
                               [](const std::string &p) { return !detail::hasPresetExt(p); }),
                paths.end());
    std::stable_sort(paths.begin(), paths.end(), [](const std::string &a, const std::string &b) {
        return detail::lowerCopy(a) < detail::lowerCopy(b);
    });
    return paths;
}

struct PresetCycle {
    explicit PresetCycle(std::vector<std::string> sortedPaths, uint32_t seed)
        : paths_(std::move(sortedPaths)), failed_(paths_.size(), false), rng_(seed) {
        current_ = paths_.empty() ? -1 : 0;
    }

    bool empty() const { return paths_.empty(); }
    size_t size() const { return paths_.size(); }
    int current() const { return current_; }
    const std::string &pathAt(int idx) const { static const std::string none; return (idx >= 0 && idx < (int)paths_.size()) ? paths_[idx] : none; }
    // Jumps to idx (e.g. restoring the last preset); false if out of range or failed.
    bool setCurrent(int idx) {
        if (idx < 0 || idx >= (int)paths_.size() || failed_[idx]) return false;
        current_ = idx;
        history_.clear();
        return true;
    }
    void setShuffle(bool on) { shuffle_ = on; history_.clear(); }
    void setLocked(bool on) { locked_ = on; }
    bool locked() const { return locked_; }

    int next() {
        if (paths_.empty()) return -1;
        if (shuffle_) return pickRandom(true);
        return step(+1, true);
    }

    int previous() {
        if (paths_.empty()) return -1;
        if (shuffle_) {
            while (!history_.empty()) {
                int idx = history_.back();
                history_.pop_back();
                if (idx >= 0 && idx < (int)paths_.size() && !failed_[idx] && idx != current_) {
                    current_ = idx;
                    return current_;
                }
            }
        }
        return step(-1, false);
    }

    int random() {
        if (paths_.empty()) return -1;
        return pickRandom(true);
    }

    // Marks failedIndex as failed and moves to the next non-failed index after it.
    int skipFailed(int failedIndex) {
        if (failedIndex >= 0 && failedIndex < (int)paths_.size()) failed_[failedIndex] = true;
        if (paths_.empty()) return -1;
        int n = (int)paths_.size();
        int start = (failedIndex >= 0 && failedIndex < n) ? failedIndex : (current_ < 0 ? 0 : current_);
        for (int i = 1; i <= n; i++) {
            int idx = (((start + i) % n) + n) % n;
            if (!failed_[idx]) {
                current_ = idx;
                return current_;
            }
        }
        return -1;
    }

    bool shouldAutoAdvance(double secondsOnPreset, double intervalSeconds) const {
        if (locked_ || paths_.empty() || intervalSeconds <= 0) return false;
        return secondsOnPreset >= intervalSeconds;
    }

    int indexOf(const std::string &path) const {
        for (size_t i = 0; i < paths_.size(); i++)
            if (paths_[i] == path) return (int)i;
        return -1;
    }

private:
    int step(int dir, bool recordHistory) {
        int n = (int)paths_.size();
        int start = current_ < 0 ? 0 : current_;
        for (int i = 1; i <= n; i++) {
            int idx = (((start + dir * i) % n) + n) % n;
            if (!failed_[idx]) {
                if (recordHistory && shuffle_) history_.push_back(current_);
                current_ = idx;
                return current_;
            }
        }
        return -1;
    }

    int pickRandom(bool recordHistory) {
        std::vector<int> cands;
        for (int i = 0; i < (int)paths_.size(); i++)
            if (!failed_[i] && i != current_) cands.push_back(i);
        if (cands.empty()) {
            // Only the current (or nothing) is usable.
            if (current_ >= 0 && !failed_[current_]) return current_;
            return -1;
        }
        std::uniform_int_distribution<size_t> d(0, cands.size() - 1);
        int idx = cands[d(rng_)];
        if (recordHistory && current_ >= 0) history_.push_back(current_);
        current_ = idx;
        return current_;
    }

    std::vector<std::string> paths_;
    std::vector<bool> failed_;
    std::vector<int> history_;
    std::mt19937 rng_;
    int current_ = -1;
    bool shuffle_ = false;
    bool locked_ = false;
};

} // namespace milk
