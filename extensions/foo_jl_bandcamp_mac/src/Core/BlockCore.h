//
//  BlockCore.h
//  Pure block arithmetic and a thread-safe LRU block cache for streamed songs
//  (no SDK, no networking).
//
#pragma once

#include <cstddef>
#include <cstdint>
#include <iterator>
#include <list>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

namespace bcblock {

constexpr size_t kBlock = 262144, kTail = 65536, kReadAhead = 4, kTailIndex = SIZE_MAX;
using Data = std::shared_ptr<const std::vector<uint8_t>>;
struct Range { uint64_t first, last; };  // inclusive; first > last means empty

// Byte range of a block. kTailIndex is the last kTail bytes of the file.
inline Range blockRange(size_t index, uint64_t fileSize) {
    if (fileSize == 0) return {1, 0};
    if (index == kTailIndex)
        return {fileSize > kTail ? fileSize - kTail : 0, fileSize - 1};
    const uint64_t first = (uint64_t)index * kBlock;
    if (first >= fileSize) return {1, 0};
    const uint64_t end = first + kBlock < fileSize ? first + kBlock : fileSize;
    return {first, end - 1};
}

// The block holding pos, then up to kReadAhead following blocks.
inline std::vector<size_t> wanted(uint64_t pos, uint64_t fileSize) {
    std::vector<size_t> out;
    if (pos >= fileSize) return out;
    const uint64_t count = (fileSize + kBlock - 1) / kBlock;
    for (uint64_t i = pos / kBlock; i < count && i <= pos / kBlock + kReadAhead; i++)
        out.push_back((size_t)i);
    return out;
}

// Thread-safe LRU keyed by (song, block). Block 0 and the tail are evicted last.
class Cache {
public:
    explicit Cache(size_t capBytes) : cap_(capBytes) {}

    Data get(const std::string& song, size_t index) {
        std::lock_guard<std::mutex> lock(mutex_);
        auto it = map_.find(key(song, index));
        if (it == map_.end()) return nullptr;
        order_.splice(order_.begin(), order_, it->second);
        return it->second->data;
    }

    void put(const std::string& song, size_t index, Data d) {
        if (!d) return;
        std::lock_guard<std::mutex> lock(mutex_);
        const std::string k = key(song, index);
        auto it = map_.find(k);
        if (it != map_.end()) {
            sub(*it->second);
            it->second->data = std::move(d);
            add(*it->second);
            order_.splice(order_.begin(), order_, it->second);
        } else {
            order_.push_front({k, index, std::move(d)});
            map_[k] = order_.begin();
            add(order_.front());
        }
        evict();
    }

    // Forgets every block of one song (its file changed on the server).
    void removeSong(const std::string& song) {
        std::lock_guard<std::mutex> lock(mutex_);
        const std::string prefix = song + '\0';
        for (auto it = order_.begin(); it != order_.end();) {
            if (it->key.compare(0, prefix.size(), prefix) == 0) {
                sub(*it);
                map_.erase(it->key);
                it = order_.erase(it);
            } else {
                ++it;
            }
        }
    }

    size_t bytes() const {
        std::lock_guard<std::mutex> lock(mutex_);
        return bytes_;
    }

private:
    struct Entry { std::string key; size_t index; Data data; };

    static std::string key(const std::string& song, size_t index) {
        return song + '\0' + std::to_string(index);
    }
    static bool isProtected(const Entry& e) { return e.index == 0 || e.index == kTailIndex; }

    void add(const Entry& e) { bytes_ += e.data->size(); if (isProtected(e)) protectedBytes_ += e.data->size(); }
    void sub(const Entry& e) { bytes_ -= e.data->size(); if (isProtected(e)) protectedBytes_ -= e.data->size(); }

    // Drops the least recently used entry (middle blocks first), never the newest. When the
    // protected blocks take more than three quarters of the cap, the oldest of them goes first,
    // so the blocks being played always have room.
    void evict() {
        while (bytes_ > cap_ && order_.size() > 1) {
            auto victim = order_.end();
            const bool crowded = protectedBytes_ > cap_ / 4 * 3;
            for (auto it = std::prev(order_.end()); it != order_.begin(); --it)
                if (isProtected(*it) == crowded) { victim = it; break; }
            if (victim == order_.end()) {
                for (auto it = std::prev(order_.end()); it != order_.begin(); --it)
                    if (!isProtected(*it)) { victim = it; break; }
            }
            if (victim == order_.end()) victim = std::prev(order_.end());
            sub(*victim);
            map_.erase(victim->key);
            order_.erase(victim);
        }
    }

    mutable std::mutex mutex_;
    size_t cap_;
    size_t bytes_ = 0;
    size_t protectedBytes_ = 0;
    std::list<Entry> order_;  // most recent first
    std::unordered_map<std::string, std::list<Entry>::iterator> map_;
};

}  // namespace bcblock
