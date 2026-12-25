//
//  GroupLayout.mm
//  foo_simplaylist_mac
//

#include "GroupLayout.h"

#include "simplaylist/DisplayStyle.h"
#include "simplaylist/GroupPadding.h"
#include "CoreNames.h"

#include <algorithm>
#include <cmath>
#include <utility>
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

// One walk over both, since both are sorted.
std::vector<int64_t> subgroupCounts(const SharedList<int64_t> &groupStarts, const SharedList<int64_t> &subgroupStarts) {
    std::vector<int64_t> counts(groupStarts.size(), 0);
    if (groupStarts.empty()) return counts;
    size_t group = 0;
    for (int64_t subgroupStart : subgroupStarts) {
        while (group + 1 < groupStarts.size() && groupStarts[group + 1] <= subgroupStart) group++;
        counts[group]++;
    }
    return counts;
}

template <class T>
std::vector<T> withFiller(size_t before, const SharedList<T> &real, size_t after, const T &filler) {
    std::vector<T> all;
    all.reserve(before + real.size() + after);
    all.resize(before, filler);
    all.insert(all.end(), real.begin(), real.end());
    all.resize(all.size() + after, filler);
    return all;
}

// The groups outside what's detected, around the real ones already in display. Past the last start
// as well as past detectedEnd, so a layout that says otherwise still can't break the model's order.
// With no K, the default.
void addEstimatedGroups(DisplayLayout &display, const GroupLayout &raw, const DisplayPolicy &policy, size_t estimatedK) {
    const size_t k = std::clamp(estimatedK > 0 ? estimatedK : kDefaultEstimatedGroupSize, kMinEstimatedGroupSize,
                                kMaxEstimatedGroupSize);
    const SharedList<int64_t> &realStarts = raw.groupStarts;
    std::vector<int64_t> starts;
    for (size_t start = 0; start < (size_t)realStarts.front(); start += k) starts.push_back((int64_t)start);
    const size_t before = starts.size();
    starts.insert(starts.end(), realStarts.begin(), realStarts.end());
    const size_t tail = std::max(raw.detectedEnd, (size_t)realStarts.back() + 1);
    for (size_t start = tail; start < raw.itemCount; start += k) starts.push_back((int64_t)start);
    const size_t after = starts.size() - before - realStarts.size();

    display.detectedGroups = {before, before + realStarts.size()};
    if (before == 0 && after == 0) return;

    const int64_t padding = paddingRowsForGroup((int64_t)k, 0, policy.albumArtSize, policy.rowHeight, policy.headerStyle,
                                             policy.inlineSpacingRows);
    display.groupStarts = std::move(starts);
    display.groupHeaders = withFiller(before, display.groupHeaders, after, std::string());
    display.groupPaddingRows = withFiller(before, display.groupPaddingRows, after, padding);
    display.subgroupCountPerGroup = withFiller(before, display.subgroupCountPerGroup, after, int64_t{0});
}

// Rows and Grid (DisplayStyle.h): the groups as detection found them, with no padding rows and no subgroup rows, so every
// row is a track or a group's header. Timed as the padding step, as there's no filter.
DisplayLayout deriveStyledDisplayLayout(const GroupLayout &raw, const DisplayPolicy &policy, size_t estimatedK,
                                        DeriveWatch watch) {
    if (watch) watch(DeriveStep::Padding, false);
    DisplayLayout display;
    display.itemCount = raw.itemCount;
    display.groupStarts = raw.groupStarts;
    display.groupHeaders = raw.groupHeaders;
    const size_t groups = raw.groupStarts.size();
    // One list of zeros for both: the model wants as many of each as there are groups.
    display.subgroupCountPerGroup = std::vector<int64_t>(groups, 0);
    display.groupPaddingRows = display.subgroupCountPerGroup;
    display.detectedGroups = {0, groups};
    if (groups > 0 && !raw.isFull()) {
        addEstimatedGroups(display, raw, policy, estimatedK);
        // The estimated groups came with List's padding. Their counts are 0, so the counts are zeros still.
        display.groupPaddingRows = display.subgroupCountPerGroup;
    }
    if (watch) watch(DeriveStep::Padding, true);
    return display;
}

}  // namespace

size_t estimateGroupSize(std::optional<double> staleAverage, const GroupLayout &window) {
    double average = (double)kDefaultEstimatedGroupSize;
    if (staleAverage && *staleAverage > 0 && std::isfinite(*staleAverage)) {
        average = *staleAverage;
    } else if (window.groupStarts.size() >= kMinGroupsForWindowAverage && window.detectedEnd > window.detectedBegin) {
        average = (double)(window.detectedEnd - window.detectedBegin) / (double)window.groupStarts.size();
    }
    return (size_t)std::lround(std::clamp(average, (double)kMinEstimatedGroupSize, (double)kMaxEstimatedGroupSize));
}

GroupLayout makeGroupLayout(size_t itemCount, size_t detectedEnd, SharedList<int64_t> groupStarts,
                            SharedList<std::string> groupHeaders, SharedList<int64_t> subgroupStarts,
                            SharedList<std::string> subgroupHeaders) {
    GroupLayout layout;
    layout.itemCount = itemCount;
    layout.detectedEnd = detectedEnd;
    layout.groupStarts = std::move(groupStarts);
    layout.groupHeaders = std::move(groupHeaders);
    layout.subgroupStarts = std::move(subgroupStarts);
    layout.subgroupHeaders = std::move(subgroupHeaders);
    return layout;
}

GroupLayout flatLayout(size_t itemCount) {
    GroupLayout layout;
    layout.itemCount = itemCount;
    return layout;
}

DisplayLayout deriveDisplayLayout(const GroupLayout &raw, const DisplayPolicy &policy, size_t estimatedK,
                                  DeriveWatch watch) {
    if (policy.displayStyle != kDisplayStyleList) return deriveStyledDisplayLayout(raw, policy, estimatedK, watch);
    if (watch) watch(DeriveStep::Filter, false);
    DisplayLayout display;
    display.itemCount = raw.itemCount;
    display.groupStarts = raw.groupStarts;
    display.groupHeaders = raw.groupHeaders;
    display.subgroupStarts = raw.subgroupStarts;
    display.subgroupHeaders = raw.subgroupHeaders;

    const SharedList<int64_t> &groupStarts = raw.groupStarts;
    const SharedList<int64_t> &subgroupStarts = raw.subgroupStarts;
    std::vector<int64_t> counts = subgroupCounts(groupStarts, subgroupStarts);

    // Starts and headers are 1:1. If they ever aren't, filtering would drop the pairs
    // unevenly and leave subgroup rows with no header text, so they stay as they are.
    if (policy.hideSingleSubgroup && !groupStarts.empty() && !subgroupStarts.empty() &&
        raw.subgroupHeaders.size() == raw.subgroupStarts.size()) {
        std::vector<int64_t> keptStarts;
        std::vector<std::string> keptHeaders;
        size_t group = 0;
        for (size_t i = 0; i < subgroupStarts.size(); i++) {
            while (group + 1 < groupStarts.size() && groupStarts[group + 1] <= subgroupStarts[i]) group++;
            if (counts[group] > 1) {
                keptStarts.push_back(subgroupStarts[i]);
                keptHeaders.push_back(raw.subgroupHeaders[i]);
            }
        }
        if (keptStarts.size() != subgroupStarts.size()) {
            display.subgroupStarts = std::move(keptStarts);
            display.subgroupHeaders = std::move(keptHeaders);
            counts = subgroupCounts(groupStarts, display.subgroupStarts);
        }
    }

    if (watch) watch(DeriveStep::Filter, true);

    if (watch) watch(DeriveStep::Padding, false);
    std::vector<int64_t> padding(groupStarts.size());
    for (size_t g = 0; g < groupStarts.size(); g++) {
        const int64_t end = (g + 1 < groupStarts.size()) ? groupStarts[g + 1] : (int64_t)raw.detectedEnd;
        padding[g] = paddingRowsForGroup(end - groupStarts[g], counts[g], policy.albumArtSize, policy.rowHeight,
                                         policy.headerStyle, policy.inlineSpacingRows);
    }
    display.groupPaddingRows = std::move(padding);
    display.subgroupCountPerGroup = std::move(counts);
    display.detectedGroups = {0, groupStarts.size()};
    if (!groupStarts.empty() && !raw.isFull()) addEstimatedGroups(display, raw, policy, estimatedK);
    if (watch) watch(DeriveStep::Padding, true);
    return display;
}

std::optional<SharedList<double>> displayGroupDurations(const SharedList<double> &durations, IndexRange detectedGroups,
                                                        size_t groupCount) {
    const size_t detected = detectedGroups.end - detectedGroups.begin;
    if (durations.size() != detected || detectedGroups.end > groupCount) return std::nullopt;
    if (detected == groupCount) return durations;
    return withFiller(detectedGroups.begin, durations, groupCount - detectedGroups.end, 0.0);
}

bool equalRaw(const GroupLayout &a, const GroupLayout &b) {
    return a.itemCount == b.itemCount && a.detectedBegin == b.detectedBegin && a.detectedEnd == b.detectedEnd &&
           a.groupStarts == b.groupStarts && a.groupHeaders == b.groupHeaders && a.subgroupStarts == b.subgroupStarts &&
           a.subgroupHeaders == b.subgroupHeaders;
}

}  // namespace simplaylist
