#include "common/Collections.h"
#include <algorithm>
#include <cassert>
#include <cmath>
JL_BEGIN
namespace {
// The first range that ends after i: the one that holds i, or the next.
auto rangeAt(const std::vector<IndexSet::Range>& ranges, std::int64_t i) {
    return std::ranges::upper_bound(ranges, i, {}, &IndexSet::Range::end);
}
}

void IndexSet::add(Range r) {
    if (r.begin >= r.end) return;
    // Everything that overlaps or touches r becomes one range with it.
    const auto first = std::ranges::lower_bound(ranges_, r.begin, {}, &Range::end);
    const auto last = std::upper_bound(first, ranges_.end(), r.end, [](std::int64_t e, const Range& x) { return e < x.begin; });
    if (first == last) { ranges_.insert(first, r); return; }
    first->begin = std::min(first->begin, r.begin);
    first->end = std::max(std::prev(last)->end, r.end);
    ranges_.erase(std::next(first), last);
}

void IndexSet::remove(Range r) {
    if (r.begin >= r.end) return;
    const auto first = std::ranges::upper_bound(ranges_, r.begin, {}, &Range::end);
    const auto last = std::lower_bound(first, ranges_.end(), r.end, [](const Range& x, std::int64_t e) { return x.begin < e; });
    if (first == last) return;
    const Range left{first->begin, r.begin}, right{r.end, std::prev(last)->end};
    auto at = ranges_.erase(first, last);
    if (right.begin < right.end) at = ranges_.insert(at, right);
    if (left.begin < left.end) ranges_.insert(at, left);
}

void IndexSet::clear() { ranges_.clear(); }

bool IndexSet::contains(std::int64_t i) const {
    const auto it = rangeAt(ranges_, i);
    return it != ranges_.end() && it->begin <= i;
}

bool IndexSet::contains(Range r) const {
    if (r.begin >= r.end) return false;
    const auto it = rangeAt(ranges_, r.begin);
    return it != ranges_.end() && it->begin <= r.begin && r.end <= it->end;
}

bool IndexSet::intersects(Range r) const {
    if (r.begin >= r.end) return false;
    const auto it = rangeAt(ranges_, r.begin);
    return it != ranges_.end() && it->begin < r.end;
}

bool IndexSet::empty() const { return ranges_.empty(); }

std::int64_t IndexSet::count() const {
    std::int64_t n = 0;
    for (const Range& r : ranges_) n += r.end - r.begin;
    return n;
}

std::optional<std::int64_t> IndexSet::first() const {
    if (ranges_.empty()) return std::nullopt;
    return ranges_.front().begin;
}

std::optional<std::int64_t> IndexSet::last() const {
    if (ranges_.empty()) return std::nullopt;
    return ranges_.back().end - 1;
}

std::optional<std::int64_t> IndexSet::after(std::int64_t i) const {
    if (i == INT64_MAX) return std::nullopt;
    const auto it = rangeAt(ranges_, i + 1);
    if (it == ranges_.end()) return std::nullopt;
    return std::max(it->begin, i + 1);
}

std::optional<std::int64_t> IndexSet::before(std::int64_t i) const {
    const auto it = std::ranges::lower_bound(ranges_, i, {}, &Range::begin);
    if (it == ranges_.begin()) return std::nullopt;
    return std::min(std::prev(it)->end, i) - 1;
}

void IndexSet::shift(std::int64_t from, std::int64_t by) {
    if (by == 0) return;
    if (by < 0) remove({from + by, from});
    std::vector<Range> old = std::exchange(ranges_, {});
    ranges_.reserve(old.size() + 1);
    const auto append = [this](Range r) {
        if (!ranges_.empty() && ranges_.back().end == r.begin) ranges_.back().end = r.end;
        else ranges_.push_back(r);
    };
    for (const Range& r : old) {
        if (r.begin < from) append({r.begin, std::min(r.end, from)});
        if (r.end > from) append({std::max(r.begin, from) + by, r.end + by});
    }
}

std::span<const IndexSet::Range> IndexSet::ranges() const { return ranges_; }

TokenBucket::TokenBucket(double perSecond, double burst, WallTime now)
    : perSecond_(perSecond), burst_(burst), tokens_(burst), last_(now) {}

double TokenBucket::tokens(WallTime now) const {
    if (now <= last_) return tokens_;
    return std::min(burst_, tokens_ + std::chrono::duration<double>(now - last_).count() * perSecond_);
}

bool TokenBucket::tryTake(WallTime now) {
    tokens_ = tokens(now);
    last_ = std::max(last_, now);
    if (tokens_ < 1) return false;
    tokens_ -= 1;
    return true;
}

Millis TokenBucket::waitFor(WallTime now) const {
    const double have = tokens(now);
    if (have >= 1) return Millis(0);
    const double ms = std::ceil((1 - have) / perSecond_ * 1000);
    constexpr double kMost = 1e15;                                 // a rate of 0 never gives one
    return Millis(ms >= 0 && ms < kMost ? static_cast<std::int64_t>(ms) : static_cast<std::int64_t>(kMost));
}

namespace {
constexpr Millis kAbortPoll{50};
bool isAborted(const std::function<bool()>& aborted) { return aborted && aborted(); }
}

ByteQueue::ByteQueue(std::size_t capacity) : ring_(capacity) { assert(capacity > 0); }

// `aborted` is called without the lock, so it may look at the queue.
bool ByteQueue::push(ByteView data, const std::function<bool()>& aborted) {
    while (!data.empty()) {
        if (isAborted(aborted)) return false;
        std::unique_lock lock(mutex_);
        changed_.wait_for(lock, kAbortPoll, [this] { return finished_ || size_ < ring_.size(); });
        if (finished_) return false;
        while (!data.empty() && size_ < ring_.size()) {
            const std::size_t at = (start_ + size_) % ring_.size();
            const std::size_t n = std::min({data.size(), ring_.size() - size_, ring_.size() - at});
            std::copy_n(data.begin(), n, ring_.begin() + static_cast<std::ptrdiff_t>(at));
            data = data.subspan(n);
            size_ += n;
        }
        changed_.notify_all();
    }
    return true;
}

std::size_t ByteQueue::pop(std::span<std::uint8_t> out, const std::function<bool()>& aborted) {
    if (out.empty()) return 0;
    for (;;) {
        if (isAborted(aborted)) return 0;
        std::unique_lock lock(mutex_);
        if (!changed_.wait_for(lock, kAbortPoll, [this] { return finished_ || size_ > 0; })) continue;
        std::size_t done = 0;
        while (done < out.size() && size_ > 0) {
            const std::size_t n = std::min({out.size() - done, size_, ring_.size() - start_});
            std::copy_n(ring_.begin() + static_cast<std::ptrdiff_t>(start_), n, out.begin() + static_cast<std::ptrdiff_t>(done));
            start_ = (start_ + n) % ring_.size();
            size_ -= n;
            done += n;
        }
        if (done > 0) changed_.notify_all();
        return done;
    }
}

void ByteQueue::finish(Error error) {
    std::lock_guard lock(mutex_);
    if (finished_) return;
    finished_ = true;
    error_ = std::move(error);
    changed_.notify_all();
}

Error ByteQueue::error() const {
    std::lock_guard lock(mutex_);
    return error_;
}
JL_END
