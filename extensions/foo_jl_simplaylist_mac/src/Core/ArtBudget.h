//
//  ArtBudget.h
//  foo_simplaylist_mac
//
//  Which covers stay in memory. Bounded by a count and by bytes, and whichever binds first drives
//  eviction, least recently used first. A hit counts as a use, so what's on screen is the last to
//  go. It holds names and sizes: the images are the caller's, and it removes the ones it's told to.
//
//  An entry can be out of date: still held and still drawn, while a new load replaces it.
//
//  Eviction happens only in admit, never behind a caller's back.
//
//  No locking: the caller has one thread. No I/O and no SDK.
//

#pragma once

#include <cstddef>
#include <iterator>
#include <list>
#include <string>
#include <unordered_map>
#include <vector>

namespace simplaylist::art {

class ArtBudget {
public:
    // About what the bytes hold at the default 128 px, 64 KB each. The bytes bind above that size and
    // this below it.
    static constexpr size_t kDefaultCount = 4096;
    static constexpr size_t kDefaultBytes = size_t(256) * 1024 * 1024;

    explicit ArtBudget(size_t maxCount = kDefaultCount, size_t maxBytes = kDefaultBytes)
        : m_maxCount(maxCount), m_maxBytes(maxBytes) {}

    ArtBudget(const ArtBudget &) = delete;
    ArtBudget &operator=(const ArtBudget &) = delete;

    // Room for one more, or a new size for one held, which is then the most recently used. False
    // for one needing over a quarter of the bytes, which would empty most of the budget to fit, and
    // nothing changes. Then the caller has to remember it has none, or the next draw loads it again.
    // evicted gets what has to go, oldest first, and never key itself.
    bool admit(const std::string &key, size_t bytes, std::vector<std::string> &evicted) {
        if (m_maxCount == 0 || bytes > m_maxBytes / 4) return false;

        remove(key);
        while (!m_order.empty() && (m_order.size() >= m_maxCount || m_bytes + bytes > m_maxBytes)) {
            const Entry &oldest = m_order.front();
            evicted.push_back(oldest.key);
            m_bytes -= oldest.bytes;
            m_entries.erase(oldest.key);
            m_order.pop_front();
        }
        m_order.push_back(Entry{key, bytes});
        m_entries[key] = std::prev(m_order.end());
        m_bytes += bytes;
        return true;
    }

    void touch(const std::string &key) {
        const auto found = m_entries.find(key);
        if (found != m_entries.end()) m_order.splice(m_order.end(), m_order, found->second);
    }

    void remove(const std::string &key) {
        const auto found = m_entries.find(key);
        if (found == m_entries.end()) return;
        m_bytes -= found->second->bytes;
        m_order.erase(found->second);
        m_entries.erase(found);
    }

    // What's held stays, in the same place in the order, until admit replaces it or it goes. False
    // if it isn't held.
    bool markOutOfDate(const std::string &key) {
        const auto found = m_entries.find(key);
        if (found == m_entries.end()) return false;
        found->second->outOfDate = true;
        return true;
    }

    bool isOutOfDate(const std::string &key) const {
        const auto found = m_entries.find(key);
        return found != m_entries.end() && found->second->outOfDate;
    }

    // No new image is coming, so what's held counts as up to date, in the same place in the order. False
    // if it wasn't out of date.
    bool clearOutOfDate(const std::string &key) {
        const auto found = m_entries.find(key);
        if (found == m_entries.end() || !found->second->outOfDate) return false;
        found->second->outOfDate = false;
        return true;
    }

    void clear() {
        m_order.clear();
        m_entries.clear();
        m_bytes = 0;
    }

    size_t count() const { return m_order.size(); }
    size_t bytes() const { return m_bytes; }

private:
    struct Entry {
        std::string key;
        size_t bytes;
        bool outOfDate = false;
    };

    size_t m_maxCount;
    size_t m_maxBytes;
    size_t m_bytes = 0;
    std::list<Entry> m_order;  // Oldest first
    std::unordered_map<std::string, std::list<Entry>::iterator> m_entries;
};

}  // namespace simplaylist::art
