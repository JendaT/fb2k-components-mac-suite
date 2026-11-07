//
//  DetectionCore.mm
//  foo_simplaylist_mac
//
//  See DetectionCore.h.
//

#import "DetectionCore.h"

#include "GroupBuilder.h"

#include <algorithm>
#include <string>
#include <utility>
#include <vector>

namespace simplaylist {

namespace {

const uint64_t kFnvOffset = 0xcbf29ce484222325ULL;
const uint64_t kFnvPrime = 0x100000001b3ULL;
const size_t kMaxSampledGroups = 4096;
// Most groups are well under this, so most windows find both ends in their one prepare.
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

NSArray *spliced(NSArray *whole, NSRange replaced, NSArray *replacement) {
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:whole.count - replaced.length + replacement.count];
    [result addObjectsFromArray:[whole subarrayWithRange:NSMakeRange(0, replaced.location)]];
    [result addObjectsFromArray:replacement];
    const NSUInteger rest = NSMaxRange(replaced);
    [result addObjectsFromArray:[whole subarrayWithRange:NSMakeRange(rest, whole.count - rest)]];
    return result;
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
    }

    // [begin, end) has to be prepared.
    void add(size_t begin, size_t end) {
        const bool first = m_totals.empty();
        buildGroups(begin, end, m_hasSubgroups, first, m_currentHeader, m_detector, m_callbacks, m_groupStarts,
                    m_groupHeaders, nil, m_subgroupStarts, m_subgroupHeaders);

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
    // own test, as it can't be the first.
    bool startsGroupAt(size_t i) { return m_currentHeader != m_source.header(i); }

    GroupLayoutPtr finish(size_t detectedBegin, size_t detectedEnd) const {
        GroupLayout layout = makeGroupLayout(m_source.count(), detectedEnd, m_groupStarts, m_groupHeaders,
                                             m_subgroupStarts, m_subgroupHeaders);
        layout.detectedBegin = detectedBegin;
        layout.groupDurations = durations();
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
        layout.groupDurations = [spliced(shifted.groupDurations, groups, durations()) copy];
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
    std::string m_currentHeader;
    SubgroupDetector m_detector;
    std::vector<double> m_totals;
    NSMutableArray<NSNumber *> *m_groupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *m_groupHeaders = [NSMutableArray array];
    NSMutableArray<NSNumber *> *m_subgroupStarts = [NSMutableArray array];
    NSMutableArray<NSString *> *m_subgroupHeaders = [NSMutableArray array];
};

// Out from [from, to) to where the header changes, inside the prepared range. A walk that reaches
// the edge of that range hasn't found the change, unless the edge is where it may stop anyway.
IndexRange walkToGroupEdges(TrackSource &source, size_t from, size_t to, IndexRange prepared) {
    IndexRange edges{from, to};
    const std::string firstHeader = source.header(from);
    while (edges.begin > prepared.begin && firstHeader == source.header(edges.begin - 1)) edges.begin--;
    const std::string lastHeader = source.header(to - 1);
    while (edges.end < prepared.end && lastHeader == source.header(edges.end)) edges.end++;
    return edges;
}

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
    const IndexRange first{from - std::min(kWindowMargin, from), to + std::min(kWindowMargin, count - to)};

    source.prepare(first.begin, first.end);
    IndexRange edges = walkToGroupEdges(source, from, to, first);
    if ((edges.begin == first.begin && first.begin > limit.begin) || (edges.end == first.end && first.end < limit.end)) {
        source.prepare(limit.begin, limit.end);
        edges = walkToGroupEdges(source, from, to, limit);
    }

    Scan scan(source, spec);
    scan.add(edges.begin, edges.end);
    return scan.finish(edges.begin, edges.end);
}

GroupLayoutPtr detectPrefix(TrackSource &source, const GroupSpec &spec, size_t upTo) {
    const size_t count = source.count();
    if (count == 0 || !spec.grouped()) return flatResult(count);

    const size_t end = std::min(upTo, count);
    source.prepare(0, end);
    Scan scan(source, spec);
    scan.add(0, end);
    return scan.finish(0, end);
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
