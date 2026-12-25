//
//  GridQueue.h
//  core/bpm
//
//  The tracks waiting for a beat grid, one analysed at a time, the playing
//  track first. Any thread.
//

#pragma once

#include "common/Base.h"

#include <algorithm>
#include <cstdint>
#include <deque>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(bpm)

// As jl_beatgrid::status_t
enum class GridStatus : std::uint32_t { NotAnalysed = 0, Queued, Analysing, Ready, Unavailable };

// A track is known by its path and subsong
inline std::string gridKey(std::string_view path, std::uint32_t subsong) {
    return std::string(path) + "|" + std::to_string(subsong);
}

template <class Item> class GridQueue {
public:
    struct Entry {
        std::string key;
        Item item;
    };

    // Nothing: neither waiting, in work nor failed, so what is stored decides
    std::optional<GridStatus> status(const std::string &key) const {
        std::lock_guard<std::mutex> lock(mutex_);
        if (current_ == key) return GridStatus::Analysing;
        if (find(key) != queue_.end()) return GridStatus::Queued;
        if (failed_.contains(key)) return GridStatus::Unavailable;
        return std::nullopt;
    }

    // True when the track was added: then next() has one more to give.
    // Duplicates collapse; an urgent one moves to the front.
    bool request(std::string key, Item item, bool urgent) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (stopping_ || current_ == key || failed_.contains(key)) return false;
        const auto waiting = find(key);
        if (waiting != queue_.end()) {
            if (urgent && waiting != queue_.begin()) {
                queue_.erase(waiting);
                queue_.push_front({ std::move(key), std::move(item) });
            }
            return false;
        }
        Entry entry{ std::move(key), std::move(item) };
        if (urgent) queue_.push_front(std::move(entry));
        else queue_.push_back(std::move(entry));
        return true;
    }

    // The track to analyse now, in work until finished()
    std::optional<Item> next() {
        std::lock_guard<std::mutex> lock(mutex_);
        if (stopping_ || queue_.empty()) return std::nullopt;
        Entry entry = std::move(queue_.front());
        queue_.pop_front();
        current_ = std::move(entry.key);
        return std::move(entry.item);
    }
    void finished() {
        std::lock_guard<std::mutex> lock(mutex_);
        current_.clear();
    }

    // Failures are not stored (the file may come back), but not retried
    // until the next start either
    void failed(std::string key) {
        std::lock_guard<std::mutex> lock(mutex_);
        failed_.insert(std::move(key));
    }

    // Forgets what waits and takes nothing more
    void stop() {
        std::lock_guard<std::mutex> lock(mutex_);
        stopping_ = true;
        queue_.clear();
    }

private:
    auto find(const std::string &key) const {
        return std::find_if(queue_.begin(), queue_.end(), [&](const Entry &entry) { return entry.key == key; });
    }

    mutable std::mutex mutex_;
    std::deque<Entry> queue_;
    std::string current_;
    std::set<std::string> failed_;
    bool stopping_ = false;
};

JL_COMPONENT_END
