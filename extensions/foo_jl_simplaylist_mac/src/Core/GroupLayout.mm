//
//  GroupLayout.mm
//  foo_simplaylist_mac
//

#import "GroupLayout.h"

#include "simplaylist/DisplayStyle.h"
#include "simplaylist/GroupPadding.h"
#include "CoreNames.h"
#include "OpenPathTimers.h"

#include <algorithm>
#include <cmath>
#include <vector>

namespace simplaylist {

std::string GroupSpec::key() const {
    std::string key = headerPattern;
    key += '\0';
    key += subgroupPattern;
    key += '\0';
    key += showFirstSubgroup ? '1' : '0';
    if (hasGroupPattern()) {
        key += '\0';
        key += 'g';
        key += '\0';
        key += groupPattern;
    }
    return key;
}

GroupSpec groupSpec(const SimPlaylistSettings &settings) {
    GroupSpec spec;
    spec.headerPattern = settings.headerPattern;
    spec.subgroupPattern = settings.subgroupPattern;
    spec.showFirstSubgroup = settings.showFirstSubgroup;
    spec.groupPattern = settings.groupPattern;
    return spec;
}

DisplayPolicy displayPolicy(const SimPlaylistSettings &settings) {
    DisplayPolicy policy;
    policy.hideSingleSubgroup = settings.hideSingleSubgroup;
    policy.albumArtSize = settings.albumArtSize;
    policy.rowHeight = settings.rowHeight;
    policy.headerStyle = settings.headerStyle;
    policy.inlineSpacingRows = settings.albumPaddingRows();
    policy.displayStyle = settings.displayStyle;
    return policy;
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

// One pass, into an immutable array, so the view's copy of it is a retain (E1).
NSArray<NSNumber *> *boxed(const std::vector<NSInteger> &values) {
    std::vector<NSNumber *> numbers;
    numbers.reserve(values.size());
    for (NSInteger value : values) numbers.push_back(@(value));
    return [[NSArray alloc] initWithObjects:numbers.data() count:numbers.size()];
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

NSArray *withFiller(NSUInteger before, NSArray *real, NSUInteger after, id filler) {
    NSMutableArray *all = [NSMutableArray arrayWithCapacity:before + real.count + after];
    for (NSUInteger i = 0; i < before; i++) [all addObject:filler];
    [all addObjectsFromArray:real];
    for (NSUInteger i = 0; i < after; i++) [all addObject:filler];
    return [all copy];
}

// The groups outside what's detected, around the real ones already in display. Past the last start
// as well as past detectedEnd, so a layout that says otherwise still can't break the model's order.
// With no K, the default.
void addEstimatedGroups(DisplayLayout &display, const GroupLayout &raw, const std::vector<NSInteger> &realStarts,
                        const DisplayPolicy &policy, size_t estimatedK) {
    const size_t k = std::clamp(estimatedK > 0 ? estimatedK : kDefaultEstimatedGroupSize, kMinEstimatedGroupSize,
                                kMaxEstimatedGroupSize);
    std::vector<NSInteger> starts;
    for (size_t start = 0; start < (size_t)realStarts.front(); start += k) starts.push_back((NSInteger)start);
    const NSUInteger before = starts.size();
    starts.insert(starts.end(), realStarts.begin(), realStarts.end());
    const size_t tail = std::max(raw.detectedEnd, (size_t)realStarts.back() + 1);
    for (size_t start = tail; start < raw.itemCount; start += k) starts.push_back((NSInteger)start);
    const NSUInteger after = starts.size() - before - realStarts.size();

    display.detectedGroups = NSMakeRange(before, realStarts.size());
    if (before == 0 && after == 0) return;

    const long padding = paddingRowsForGroup((long)k, 0, policy.albumArtSize, policy.rowHeight, policy.headerStyle,
                                             policy.inlineSpacingRows);
    display.groupStarts = boxed(starts);
    display.groupHeaders = withFiller(before, display.groupHeaders, after, @"");
    display.groupPaddingRows = withFiller(before, display.groupPaddingRows, after, @(padding));
    display.subgroupCountPerGroup = withFiller(before, display.subgroupCountPerGroup, after, @0);
}

// Rows and Grid (DisplayStyle.h): the groups as detection found them, with no padding rows and no subgroup rows, so every
// row is a track or a group's header. Timed as the padding step, as there's no filter.
DisplayLayout deriveStyledDisplayLayout(const GroupLayout &raw, const DisplayPolicy &policy, size_t estimatedK) {
    SPL_BEGIN(apply_pad);
    DisplayLayout display;
    display.itemCount = raw.itemCount;
    display.groupStarts = raw.groupStarts;
    display.groupHeaders = raw.groupHeaders;
    const NSUInteger groups = raw.groupStarts.count;
    // One array of zeros for both: the model wants as many of each as there are groups.
    display.subgroupCountPerGroup = boxed(std::vector<NSInteger>(groups, 0));
    display.groupPaddingRows = display.subgroupCountPerGroup;
    display.detectedGroups = NSMakeRange(0, groups);
    if (groups > 0 && !raw.isFull()) {
        addEstimatedGroups(display, raw, integersOf(raw.groupStarts), policy, estimatedK);
        // The estimated groups came with List's padding. Their counts are 0, so the counts are zeros still.
        display.groupPaddingRows = display.subgroupCountPerGroup;
    }
    SPL_END(apply_pad);
    return display;
}

}  // namespace

size_t estimateGroupSize(std::optional<double> staleAverage, const GroupLayout &window) {
    double average = (double)kDefaultEstimatedGroupSize;
    if (staleAverage && *staleAverage > 0 && std::isfinite(*staleAverage)) {
        average = *staleAverage;
    } else if (window.groupStarts.count >= kMinGroupsForWindowAverage && window.detectedEnd > window.detectedBegin) {
        average = (double)(window.detectedEnd - window.detectedBegin) / (double)window.groupStarts.count;
    }
    return (size_t)std::lround(std::clamp(average, (double)kMinEstimatedGroupSize, (double)kMaxEstimatedGroupSize));
}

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

DisplayLayout deriveDisplayLayout(const GroupLayout &raw, const DisplayPolicy &policy, size_t estimatedK) {
    if (policy.displayStyle != kDisplayStyleList) return deriveStyledDisplayLayout(raw, policy, estimatedK);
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
    display.detectedGroups = NSMakeRange(0, groupStarts.size());
    if (!groupStarts.empty() && !raw.isFull()) addEstimatedGroups(display, raw, groupStarts, policy, estimatedK);
    SPL_END(apply_pad);
    return display;
}

NSArray<NSNumber *> *displayGroupDurations(NSArray<NSNumber *> *durations, NSRange detectedGroups, NSUInteger groupCount) {
    if (durations.count != detectedGroups.length || NSMaxRange(detectedGroups) > groupCount) return nil;
    if (detectedGroups.length == groupCount) return durations;
    return withFiller(detectedGroups.location, durations, groupCount - NSMaxRange(detectedGroups), @0);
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
