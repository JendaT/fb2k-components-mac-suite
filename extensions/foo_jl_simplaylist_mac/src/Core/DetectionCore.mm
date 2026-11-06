//
//  DetectionCore.mm
//  foo_simplaylist_mac
//
//  See DetectionCore.h.
//

#import "DetectionCore.h"

namespace simplaylist {

namespace {

const uint64_t kFnvOffset = 0xcbf29ce484222325ULL;
const uint64_t kFnvPrime = 0x100000001b3ULL;
const size_t kMaxSampledGroups = 4096;

// Low byte first, so the value doesn't depend on the machine.
inline uint64_t mixWord(uint64_t hash, uint64_t word) {
    for (int shift = 0; shift < 64; shift += 8) {
        hash ^= (uint8_t)(word >> shift);
        hash *= kFnvPrime;
    }
    return hash;
}

}  // namespace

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
