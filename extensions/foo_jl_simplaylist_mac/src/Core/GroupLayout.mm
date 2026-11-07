//
//  GroupLayout.mm
//  foo_simplaylist_mac
//

#import "GroupLayout.h"

#include "GroupPadding.h"
#include "OpenPathTimers.h"

#include <cmath>
#include <vector>

namespace simplaylist {

std::string GroupSpec::key() const {
    std::string key = headerPattern;
    key += '\0';
    key += subgroupPattern;
    key += '\0';
    key += showFirstSubgroup ? '1' : '0';
    return key;
}

double keptGroupDuration(double totalSeconds) {
    if (!(totalSeconds > 0) || !std::isfinite(totalSeconds)) return 0;
    const double tenths = std::floor(totalSeconds * 10) / 10;
    return tenths > 0 ? tenths : 0.1;
}

namespace {

std::vector<NSInteger> integersOf(NSArray<NSNumber *> *numbers) {
    std::vector<NSInteger> values;
    values.reserve(numbers.count);
    for (NSNumber *number in numbers) values.push_back(number.integerValue);
    return values;
}

NSArray<NSNumber *> *boxed(const std::vector<NSInteger> &values) {
    NSMutableArray<NSNumber *> *numbers = [NSMutableArray arrayWithCapacity:values.size()];
    for (NSInteger value : values) [numbers addObject:@(value)];
    return [numbers copy];
}

// One walk over both, since both are sorted.
std::vector<NSInteger> subgroupCounts(const std::vector<NSInteger> &groupStarts, const std::vector<NSInteger> &subgroupStarts) {
    std::vector<NSInteger> counts(groupStarts.size(), 0);
    if (groupStarts.empty()) return counts;
    size_t group = 0;
    for (NSInteger subgroupStart : subgroupStarts) {
        while (group + 1 < groupStarts.size() && groupStarts[group + 1] <= subgroupStart) group++;
        counts[group]++;
    }
    return counts;
}

}  // namespace

GroupLayout makeGroupLayout(size_t itemCount, size_t detectedEnd, NSArray<NSNumber *> *groupStarts,
                            NSArray<NSString *> *groupHeaders, NSArray<NSNumber *> *subgroupStarts,
                            NSArray<NSString *> *subgroupHeaders) {
    GroupLayout layout;
    layout.itemCount = itemCount;
    layout.detectedEnd = detectedEnd;
    layout.groupStarts = [groupStarts copy];
    layout.groupHeaders = [groupHeaders copy];
    layout.subgroupStarts = [subgroupStarts copy] ?: @[];
    layout.subgroupHeaders = [subgroupHeaders copy] ?: @[];
    return layout;
}

GroupLayout flatLayout(size_t itemCount) {
    GroupLayout layout;
    layout.itemCount = itemCount;
    return layout;
}

DisplayLayout deriveDisplayLayout(const GroupLayout &raw, const DisplayPolicy &policy) {
    SPL_BEGIN(apply_filter);
    DisplayLayout display;
    display.itemCount = raw.itemCount;
    display.groupStarts = raw.groupStarts;
    display.groupHeaders = raw.groupHeaders;
    display.subgroupStarts = raw.subgroupStarts;
    display.subgroupHeaders = raw.subgroupHeaders;

    const std::vector<NSInteger> groupStarts = integersOf(raw.groupStarts);
    std::vector<NSInteger> subgroupStarts = integersOf(raw.subgroupStarts);
    std::vector<NSInteger> counts = subgroupCounts(groupStarts, subgroupStarts);

    // Starts and headers are 1:1. If they ever aren't, filtering would drop the pairs
    // unevenly and leave subgroup rows with no header text, so they stay as they are.
    if (policy.hideSingleSubgroup && !groupStarts.empty() && !subgroupStarts.empty() &&
        raw.subgroupHeaders.count == raw.subgroupStarts.count) {
        std::vector<NSInteger> keptStarts;
        NSMutableArray<NSString *> *keptHeaders = [NSMutableArray array];
        size_t group = 0;
        for (size_t i = 0; i < subgroupStarts.size(); i++) {
            while (group + 1 < groupStarts.size() && groupStarts[group + 1] <= subgroupStarts[i]) group++;
            if (counts[group] > 1) {
                keptStarts.push_back(subgroupStarts[i]);
                [keptHeaders addObject:raw.subgroupHeaders[i]];
            }
        }
        if (keptStarts.size() != subgroupStarts.size()) {
            display.subgroupStarts = boxed(keptStarts);
            display.subgroupHeaders = [keptHeaders copy];
            counts = subgroupCounts(groupStarts, keptStarts);
        }
    }

    SPL_END(apply_filter);

    SPL_BEGIN(apply_pad);
    std::vector<NSInteger> padding(groupStarts.size());
    for (size_t g = 0; g < groupStarts.size(); g++) {
        const NSInteger end = (g + 1 < groupStarts.size()) ? groupStarts[g + 1] : (NSInteger)raw.detectedEnd;
        padding[g] = paddingRowsForGroup(end - groupStarts[g], counts[g], policy.albumArtSize, policy.rowHeight,
                                         policy.headerStyle, policy.inlineSpacingRows);
    }
    display.groupPaddingRows = boxed(padding);
    display.subgroupCountPerGroup = boxed(counts);
    SPL_END(apply_pad);
    return display;
}

GroupLayout continueLayout(const GroupLayout &prefix, const GroupLayout &rest) {
    GroupLayout merged;
    merged.itemCount = rest.itemCount;
    merged.detectedBegin = prefix.detectedBegin;
    merged.detectedEnd = rest.detectedEnd;
    merged.groupStarts = [prefix.groupStarts arrayByAddingObjectsFromArray:rest.groupStarts];
    merged.groupHeaders = [prefix.groupHeaders arrayByAddingObjectsFromArray:rest.groupHeaders];
    merged.subgroupStarts = [prefix.subgroupStarts arrayByAddingObjectsFromArray:rest.subgroupStarts];
    merged.subgroupHeaders = [prefix.subgroupHeaders arrayByAddingObjectsFromArray:rest.subgroupHeaders];
    return merged;
}

bool equalRaw(const GroupLayout &a, const GroupLayout &b) {
    return a.itemCount == b.itemCount &&
           a.detectedBegin == b.detectedBegin &&
           a.detectedEnd == b.detectedEnd &&
           [a.groupStarts isEqualToArray:b.groupStarts] &&
           [a.groupHeaders isEqualToArray:b.groupHeaders] &&
           [a.subgroupStarts isEqualToArray:b.subgroupStarts] &&
           [a.subgroupHeaders isEqualToArray:b.subgroupHeaders];
}

}  // namespace simplaylist
