#pragma once
#include "common/DateTime.h"
JL_BEGIN
class IndexSet {                                                   // sorted ranges, as NSIndexSet
public:
    struct Range { std::int64_t begin, end; bool operator==(const Range&) const = default; };
    void add(Range r); void remove(Range r); void clear();
    bool contains(std::int64_t i) const; bool contains(Range r) const; bool intersects(Range r) const;
    bool empty() const; std::int64_t count() const;
    std::optional<std::int64_t> first() const, last() const;
    std::optional<std::int64_t> after(std::int64_t i) const, before(std::int64_t i) const;
    void shift(std::int64_t from, std::int64_t by);                // shiftIndexesStartingAtIndex:by:
    std::span<const Range> ranges() const;
    bool operator==(const IndexSet&) const = default;
private:
    std::vector<Range> ranges_;
};
template <class Key, class Value, class Hash = std::hash<Key>> class BoundedCache {   // least recently used goes first; not thread-safe
public:
    BoundedCache(std::size_t maxCount, std::size_t maxCost);       // 0: no limit
    void put(const Key& k, Value v, std::size_t cost = 0);
    const Value* get(const Key& k);                                // counts as a use
    const Value* peek(const Key& k) const;
    void erase(const Key& k); void clear();
    std::size_t count() const, cost() const;
};
class TokenBucket {                                                // one implementation for the three RateLimiter copies
public:
    TokenBucket(double perSecond, double burst, WallTime now);     // wall time, as all copies use: set back, it refills nothing until the clock has caught up
    bool tryTake(WallTime now);
    Millis waitFor(WallTime now) const;
};
class ByteQueue {                                                  // bounded buffer between a download and a decoder
public:
    explicit ByteQueue(std::size_t capacity);
    bool push(ByteView data, const std::function<bool()>& aborted);
    std::size_t pop(std::span<std::uint8_t> out, const std::function<bool()>& aborted);
    void finish(Error error = {});
};
JL_END
