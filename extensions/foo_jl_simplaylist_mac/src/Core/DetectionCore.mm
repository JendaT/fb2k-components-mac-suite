//
//  DetectionCore.mm
//  foo_simplaylist_mac
//
//  See DetectionCore.h.
//

#import "DetectionCore.h"

#include "GroupBuilder.h"

#include <algorithm>
#include <deque>
#include <string>
#include <utility>
#include <vector>

namespace simplaylist {

namespace {

const uint64_t kFnvOffset = 0xcbf29ce484222325ULL;
const uint64_t kFnvPrime = 0x100000001b3ULL;
const size_t kMaxSampledGroups = 4096;
// Most groups are well under this, so most windows find both ends in their one read. A walk that
// runs out goes on in steps that double, on its own side, up to kWindowWalkCap.
const size_t kWindowMargin = 64;

// Low byte first, so the value doesn't depend on the machine.
inline uint64_t mixWord(uint64_t hash, uint64_t word) {
    for (int shift = 0; shift < 64; shift += 8) {
        hash ^= (uint8_t)(word >> shift);
        hash *= kFnvPrime;
    }
    return hash;
}

GroupLayoutPtr flatResult(size_t itemCount) {
    return std::make_shared<const GroupLayout>(flatLayout(itemCount));
}

// In a rising array, the first that's at index or past it.
NSUInteger firstAtOrAfter(NSArray<NSNumber *> *starts, size_t index) {
    NSUInteger low = 0;
    NSUInteger high = starts.count;
    while (low < high) {
        const NSUInteger middle = low + (high - low) / 2;
        if ((size_t)starts[middle].integerValue < index) low = middle + 1;
        else high = middle;
    }
    return low;
}

NSRange rangeBetween(NSArray<NSNumber *> *starts, size_t begin, size_t end) {
    const NSUInteger first = firstAtOrAfter(starts, begin);
    return NSMakeRange(first, firstAtOrAfter(starts, end) - first);
}

// whole with replaced in it replaced, as an immutable array. whole itself when what replaces it is the same, object for
// object by isEqual: a one-track edit's span gives back the headers it read again, and building the array anew retains
// each of its objects, a cache miss apiece on a long list (E1). Otherwise one pass, into an immutable array, so the
// copies after it are retains.
NSArray *spliced(NSArray *whole, NSRange replaced, NSArray *replacement) {
    if (replacement.count == replaced.length) {
        bool same = true;
        for (NSUInteger i = 0; same && i < replaced.length; i++) {
            same = [whole[replaced.location + i] isEqual:replacement[i]];
        }
        if (same) return whole;
    }
    const NSUInteger rest = NSMaxRange(replaced);
    std::vector<__unsafe_unretained id> objects(whole.count - replaced.length + replacement.count);
    [whole getObjects:objects.data() range:NSMakeRange(0, replaced.location)];
    [replacement getObjects:objects.data() + replaced.location range:NSMakeRange(0, replacement.count)];
    [whole getObjects:objects.data() + replaced.location + replacement.count range:NSMakeRange(rest, whole.count - rest)];
    return [[NSArray alloc] initWithObjects:objects.data() count:objects.size()];
}

// One detection over ranges that follow each other, with what has to carry across them. Each is
// the already-tested chunked path through buildGroups, and only the first forces a group.
class Scan {
public:
    Scan(TrackSource &source, const GroupSpec &spec)
        : m_source(source),
          m_spec(spec),
          m_hasSubgroups(!spec.subgroupPattern.empty()),
          m_detector(spec.showFirstSubgroup) {
        m_callbacks.formatHeader = [&source](size_t i) { return source.header(i); };
        if (m_hasSubgroups) m_callbacks.formatSubgroup = [&source](size_t i) { return source.subgroup(i); };
        if (spec.hasGroupPattern()) m_callbacks.formatGroupKey = [&source](size_t i) { return source.key(i); };
    }

    // [begin, end) has to be prepared.
    void add(size_t begin, size_t end) {
        const bool first = m_totals.empty();
        buildGroups(begin, end, m_hasSubgroups, first, m_currentKey, m_detector, m_callbacks, m_groupStarts,
                    m_groupHeaders, m_subgroupStarts, m_subgroupHeaders);

        // A running total per group, in doubles and in list order, as the walk that made these
        // before did. The sum then cuts to the same 0.1 s, which a sum of floats wouldn't.
        const NSUInteger groups = m_groupStarts.count;
        NSUInteger next = m_totals.size();
        for (size_t i = begin; i < end; i++) {
            if (next < groups && (size_t)m_groupStarts[next].integerValue == i) {
                m_totals.push_back(0);
                next++;
            }
            const double length = m_source.length(i);
            if (length > 0) m_totals.back() += length;
        }
    }

    // Whether track i, the one after those added and prepared, would start a group: buildGroups'
    // own test, as it can't be the first. Its key is the header without a group pattern.
    bool startsGroupAt(size_t i) { return m_currentKey != m_source.key(i); }

    // cutFirst and cutLast: that group goes on past what's read. Its time would be for only part of
    // it, so it has none, which is what a header shows as no time.
    GroupLayoutPtr finish(size_t detectedBegin, size_t detectedEnd, bool cutFirst = false, bool cutLast = false) const {
        GroupLayout layout = makeGroupLayout(m_source.count(), detectedEnd, m_groupStarts, m_groupHeaders,
                                             m_subgroupStarts, m_subgroupHeaders);
        layout.detectedBegin = detectedBegin;
        NSArray<NSNumber *> *totals = durations();
        if ((cutFirst || cutLast) && totals.count > 0) {
            NSMutableArray<NSNumber *> *known = [totals mutableCopy];
            if (cutFirst) known[0] = @0;
            if (cutLast) known[known.count - 1] = @0;
            totals = [known copy];
        }
        layout.groupDurations = totals;
        layout.specKey = m_spec.key();
        return std::make_shared<const GroupLayout>(std::move(layout));
    }

    // This scan in place of what a layout has from scanBegin up to stop.
    GroupLayoutPtr finishInto(const GroupLayout &shifted, size_t scanBegin, size_t stop) const {
        const NSRange groups = rangeBetween(shifted.groupStarts, scanBegin, stop);
        const NSRange subgroups = rangeBetween(shifted.subgroupStarts, scanBegin, stop);
        GroupLayout layout = makeGroupLayout(m_source.count(), m_source.count(),
                                             spliced(shifted.groupStarts, groups, m_groupStarts),
                                             spliced(shifted.groupHeaders, groups, m_groupHeaders),
                                             spliced(shifted.subgroupStarts, subgroups, m_subgroupStarts),
                                             spliced(shifted.subgroupHeaders, subgroups, m_subgroupHeaders));
        layout.groupDurations = spliced(shifted.groupDurations, groups, durations());
        layout.specKey = m_spec.key();
        return std::make_shared<const GroupLayout>(std::move(layout));
    }

private:
    NSArray<NSNumber *> *durations() const {
        NSMutableArray<NSNumber *> *durations = [NSMutableArray arrayWithCapacity:m_totals.size()];
        for (double total : m_totals) [durations addObject:@(keptGroupDuration(total))];
        return [durations copy];
    }

    TrackSource &m_source;
    const GroupSpec &m_spec;
    const bool m_hasSubgroups;
    GroupBuildCallbacks m_callbacks;
    std::string m_currentKey;  // the last group's key: its header, or its group pattern's text
    SubgroupDetector m_detector;
    std::vector<double> m_totals;
    NSMutableArray<NSNumber *> *m_groupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *m_groupHeaders = [NSMutableArray array];
    NSMutableArray<NSNumber *> *m_subgroupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *m_subgroupHeaders = [NSMutableArray array];
};

// A window's tracks as they come in. What the source hands out only holds until its next prepare, so
// this keeps it: a walk can ask for more on its own side with nothing read twice, and the scan then
// goes over all of it.
class WindowReads final : public TrackSource {
public:
    WindowReads(TrackSource &source, bool hasSubgroups, bool hasGroupKey)
        : m_source(source), m_hasSubgroups(hasSubgroups), m_hasGroupKey(hasGroupKey) {}

    size_t count() const override { return m_source.count(); }

    // Reads what [begin, end) has outside what's held, which it has to reach.
    void prepare(size_t begin, size_t end) override {
        if (m_tracks.empty()) {
            m_begin = begin;
            read(begin, end, false);
            return;
        }
        if (begin < m_begin) {
            read(begin, m_begin, true);
            m_begin = begin;
        }
        const size_t held = m_begin + m_tracks.size();
        if (end > held) read(held, end, false);
    }

    const char *header(size_t i) override { return m_tracks[i - m_begin].header.c_str(); }
    const char *subgroup(size_t i) override { return m_tracks[i - m_begin].subgroup.c_str(); }
    double length(size_t i) override { return m_tracks[i - m_begin].length; }
    const char *key(size_t i) override {
        const Read &read = m_tracks[i - m_begin];
        return m_hasGroupKey ? read.key.c_str() : read.header.c_str();
    }

private:
    struct Read {
        std::string header;
        std::string subgroup;
        std::string key;  // only with a group pattern
        double length = 0;
    };

    void read(size_t begin, size_t end, bool atFront) {
        if (begin >= end) return;
        m_source.prepare(begin, end);
        std::vector<Read> reads(end - begin);
        for (size_t i = begin; i < end; i++) {
            Read &read = reads[i - begin];
            read.header = m_source.header(i);
            if (m_hasSubgroups) read.subgroup = m_source.subgroup(i);
            if (m_hasGroupKey) read.key = m_source.key(i);
            read.length = m_source.length(i);
        }
        m_tracks.insert(atFront ? m_tracks.begin() : m_tracks.end(), std::make_move_iterator(reads.begin()),
                        std::make_move_iterator(reads.end()));
    }

    TrackSource &m_source;
    const bool m_hasSubgroups;
    const bool m_hasGroupKey;
    size_t m_begin = 0;
    std::deque<Read> m_tracks;
};

}  // namespace

GroupLayoutPtr detectFull(TrackSource &source, const GroupSpec &spec, const Cancelled &cancelled, size_t chunkSize) {
    const size_t count = source.count();
    if (count == 0 || !spec.grouped()) return flatResult(count);

    const size_t chunk = std::max<size_t>(chunkSize, 1);
    Scan scan(source, spec);
    for (size_t begin = 0; begin < count;) {
        if (cancelled && cancelled()) return nullptr;
        const size_t end = begin + std::min(chunk, count - begin);
        source.prepare(begin, end);
        scan.add(begin, end);
        begin = end;
    }
    return scan.finish(0, count);
}

GroupLayoutPtr detectWindow(TrackSource &source, const GroupSpec &spec, size_t target, size_t before, size_t after) {
    const size_t count = source.count();
    if (count == 0 || !spec.grouped()) return flatResult(count);

    target = std::min(target, count - 1);
    const size_t from = target - std::min(before, target);
    const size_t to = target + 1 + std::min(after, count - 1 - target);

    const IndexRange limit{from - std::min(kWindowWalkCap, from), to + std::min(kWindowWalkCap, count - to)};

    WindowReads reads(source, !spec.subgroupPattern.empty(), spec.hasGroupPattern());
    reads.prepare(from - std::min(kWindowMargin, from), to + std::min(kWindowMargin, count - to));

    // Out from [from, to) to where the key changes (the header, or the group pattern's text). A walk
    // that reaches what's read hasn't found the change, unless that's as far as it may go.
    IndexRange edges{from, to};
    const std::string firstKey = reads.key(from);
    for (size_t margin = kWindowMargin;; margin = std::min(margin * 2, kWindowWalkCap)) {
        const size_t reach = from - std::min(margin, from);
        reads.prepare(reach, to);
        while (edges.begin > reach && firstKey == reads.key(edges.begin - 1)) edges.begin--;
        if (edges.begin > reach || reach == limit.begin) break;
    }
    const std::string lastKey = reads.key(to - 1);
    for (size_t margin = kWindowMargin;; margin = std::min(margin * 2, kWindowWalkCap)) {
        const size_t reach = to + std::min(margin, count - to);
        reads.prepare(edges.begin, reach);
        while (edges.end < reach && lastKey == reads.key(edges.end)) edges.end++;
        if (edges.end < reach || reach == limit.end) break;
    }

    Scan scan(reads, spec);
    scan.add(edges.begin, edges.end);
    return scan.finish(edges.begin, edges.end, edges.begin == limit.begin && limit.begin > 0,
                       edges.end == limit.end && limit.end < count);
}

GroupLayoutPtr detectSpan(TrackSource &source, const GroupSpec &spec, const GroupLayout &shifted, IndexRange dirty,
                          const Cancelled &cancelled, size_t chunkSize) {
    const size_t count = source.count();
    if (count == 0 || !spec.grouped()) return flatResult(count);

    NSArray<NSNumber *> *starts = shifted.groupStarts;
    const bool canBuildOn = shifted.isFull() && shifted.itemCount == count && starts[0].integerValue == 0 &&
                            shifted.specKey == spec.key() && shifted.groupHeaders.count == starts.count &&
                            shifted.groupDurations.count == starts.count &&
                            shifted.subgroupHeaders.count == shifted.subgroupStarts.count;
    if (!canBuildOn) return detectFull(source, spec, cancelled, chunkSize);

    const size_t chunk = std::max<size_t>(chunkSize, 1);
    const size_t dirtyBegin = std::min(dirty.begin, count);
    const size_t dirtyEnd = std::clamp(dirty.end, dirtyBegin, count);

    const size_t trackBefore = dirtyBegin > 0 ? dirtyBegin - 1 : 0;
    const size_t scanBegin = (size_t)starts[firstAtOrAfter(starts, trackBefore + 1) - 1].integerValue;

    // The next place this can stop, and its own track has to be read to know. A chunk that ends
    // short of it just goes on, and one that takes it in stops being added to right there.
    NSUInteger stopGroup = firstAtOrAfter(starts, std::max(dirtyEnd, scanBegin + 1));
    Scan scan(source, spec);
    size_t position = scanBegin;
    size_t stop = count;
    while (true) {
        if (cancelled && cancelled()) return nullptr;
        const size_t candidate = stopGroup < starts.count ? (size_t)starts[stopGroup].integerValue : count;
        const size_t limit = candidate < count ? candidate + 1 : count;
        const size_t end = position + std::min(chunk, limit - position);
        source.prepare(position, end);
        if (end <= candidate) {
            scan.add(position, end);
            position = end;
            if (position == count) break;
            continue;
        }
        scan.add(position, candidate);
        position = candidate;
        if (scan.startsGroupAt(candidate)) {
            stop = candidate;
            break;
        }
        stopGroup++;
    }
    return scan.finishInto(shifted, scanBegin, stop);
}

size_t spanReadBound(const GroupLayout &shifted, IndexRange dirty) {
    const size_t count = shifted.itemCount;
    NSArray<NSNumber *> *starts = shifted.groupStarts;
    // What detectSpan calls a layout it can build on, as far as the layout alone says: the rest of its
    // test is about the source and the spec, which a caller asks about the layout it made for them.
    const bool canBuildOn = shifted.isFull() && starts[0].integerValue == 0 && shifted.groupHeaders.count == starts.count &&
                            shifted.groupDurations.count == starts.count &&
                            shifted.subgroupHeaders.count == shifted.subgroupStarts.count;
    if (!canBuildOn) return count;

    const size_t dirtyBegin = std::min(dirty.begin, count);
    const size_t dirtyEnd = std::clamp(dirty.end, dirtyBegin, count);
    const size_t trackBefore = dirtyBegin > 0 ? dirtyBegin - 1 : 0;
    const size_t scanBegin = (size_t)starts[firstAtOrAfter(starts, trackBefore + 1) - 1].integerValue;

    const NSUInteger first = firstAtOrAfter(starts, std::max(dirtyEnd, scanBegin + 1));
    const auto startAt = [&](NSUInteger group) { return group < starts.count ? (size_t)starts[group].integerValue : count; };
    // A start past dirty whose track before it is past dirty too joins two tracks that haven't changed and
    // differed before, so it's a stop. Only the first can have a dirty track before it.
    const size_t candidate = startAt(first);
    const bool firstStops = candidate == count || candidate - 1 >= dirtyEnd;
    const size_t stop = firstStops ? candidate : startAt(first + 1);
    return (stop < count ? stop + 1 : count) - scanBegin + (firstStops ? 0 : 1);
}

uint64_t layoutFingerprint(NSArray<NSNumber *> *groupStarts, size_t itemCount, const TrackList &tracks) {
    uint64_t hash = mixWord(kFnvOffset, (uint64_t)itemCount);
    const size_t groups = groupStarts.count;
    if (groups == 0) return hash;

    const size_t stride = groups <= kMaxSampledGroups ? 1 : (groups + kMaxSampledGroups - 1) / kMaxSampledGroups;
    const size_t trackCount = tracks.count();
    auto mixGroup = [&](size_t group) {
        const NSInteger start = groupStarts[group].integerValue;
        // A list that doesn't hold the layout's start can't match it, so this only has to not crash.
        const uint64_t location = (start >= 0 && (size_t)start < trackCount) ? tracks.locationHash((size_t)start) : 0;
        hash = mixWord(hash, location);
    };
    for (size_t group = 0; group < groups; group += stride) mixGroup(group);
    if ((groups - 1) % stride != 0) mixGroup(groups - 1);
    return hash;
}

}  // namespace simplaylist
