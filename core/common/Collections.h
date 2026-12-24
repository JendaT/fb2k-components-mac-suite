#pragma once
#include "common/DateTime.h"
#include <condition_variable>
#include <list>
#include <mutex>
#include <unordered_map>
JL_BEGIN
class IndexSet {                                                   // sorted ranges, as NSIndexSet
public:
    struct Range { std::int64_t begin, end; bool operator==(const Range&) const = default; };
    void add(Range r); void remove(Range r); void clear();
    bool contains(std::int64_t i) const; bool contains(Range r) const; bool intersects(Range r) const;
    bool empty() const; std::int64_t count() const;
    std::optional<std::int64_t> first() const, last() const;
    std::optional<std::int64_t> after(std::int64_t i) const, before(std::int64_t i) const;
    void shift(std::int64_t from, std::int64_t by);                // shiftIndexesStartingAtIndex:by: a negative `by` first removes the indexes it moves over
    std::span<const Range> ranges() const;
    bool operator==(const IndexSet&) const = default;
private:
    std::vector<Range> ranges_;
};
template <class Key, class Value, class Hash = std::hash<Key>> class BoundedCache {   // least recently used goes first; not thread-safe
public:
    BoundedCache(std::size_t maxCount, std::size_t maxCost) : maxCount_(maxCount), maxCost_(maxCost) {}   // 0: no limit
    BoundedCache(const BoundedCache&) = delete;
    BoundedCache& operator=(const BoundedCache&) = delete;
    void put(const Key& k, Value v, std::size_t cost = 0) {        // a value that costs more than the whole cache may hold isn't kept, and pushes nothing out
        const Key key = k;                                         // k may lie in the entry that goes
        erase(key);
        if (maxCost_ != 0 && cost > maxCost_) return;
        items_.push_front({key, std::move(v), cost});
        index_.emplace(key, items_.begin());
        cost_ += cost;
        while ((maxCount_ != 0 && items_.size() > maxCount_) || (maxCost_ != 0 && cost_ > maxCost_)) drop(std::prev(items_.end()));
    }
    const Value* get(const Key& k) {                               // counts as a use. The pointer holds until the next put, erase or clear
        const auto it = index_.find(k);
        if (it == index_.end()) return nullptr;
        items_.splice(items_.begin(), items_, it->second);
        return &it->second->value;
    }
    const Value* peek(const Key& k) const { const auto it = index_.find(k); return it == index_.end() ? nullptr : &it->second->value; }
    void erase(const Key& k) { if (const auto it = index_.find(k); it != index_.end()) drop(it->second); }
    void clear() { index_.clear(); items_.clear(); cost_ = 0; }
    std::size_t count() const { return items_.size(); }
    std::size_t cost() const { return cost_; }
private:
    struct Item { Key key; Value value; std::size_t cost; };
    using Items = std::list<Item>;
    void drop(typename Items::iterator i) { cost_ -= i->cost; index_.erase(index_.find(i->key)); items_.erase(i); }
    std::size_t maxCount_, maxCost_, cost_ = 0;
    Items items_;                                                  // last used first
    std::unordered_map<Key, typename Items::iterator, Hash> index_;
};
class TokenBucket {                                                // one implementation for the three RateLimiter copies; not thread-safe, they locked
public:
    TokenBucket(double perSecond, double burst, WallTime now);     // full at first. Wall time, as all copies use: set back, it refills nothing until the clock has caught up
    bool tryTake(WallTime now);
    Millis waitFor(WallTime now) const;                            // until a token is there, rounded up
    double tokens(WallTime now) const;
private:
    double perSecond_, burst_, tokens_; WallTime last_;
};
class ByteQueue {                                                  // bounded buffer between a download and a decoder: one writer, one reader, any threads
public:
    explicit ByteQueue(std::size_t capacity);                      // above 0
    bool push(ByteView data, const std::function<bool()>& aborted);   // waits for room. False: aborted or finished, a part may be in
    std::size_t pop(std::span<std::uint8_t> out, const std::function<bool()>& aborted);   // waits for the first byte, gives what is there. 0: the end, or aborted
    void finish(Error error = {});                                 // from either side; what is in can still be read. The first call counts
    Error error() const;                                           // what finish was given: after the end, tells a full download from a broken one
private:
    mutable std::mutex mutex_; std::condition_variable changed_;
    Bytes ring_; std::size_t start_ = 0, size_ = 0; bool finished_ = false; Error error_;
};
JL_END
