//
//  GroupLayout.h
//  foo_simplaylist_mac
//
//  A playlist's groups as detection produced them (GroupLayout), and what the view shows
//  of them under the current settings (DisplayLayout). Raw is what's compared and cached, and
//  a correction replaces it whole; display is derived from it, so a display setting never needs detection.
//  No SDK here. Tested by Tests/GroupLayoutTests.mm.
//

#pragma once

#include "simplaylist/PlaylistHost.h"
#include "simplaylist/SharedList.h"
#include "simplaylist/SimPlaylistSettings.h"
#include "CoreNames.h"

#include <cstddef>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>

namespace simplaylist {

// What decides the groups.
struct GroupSpec {
    std::string headerPattern;
    std::string subgroupPattern;
    bool showFirstSubgroup = true;
    // The group pattern (P9-D10): set only while the preset's option is in effect
    // (GroupPreset's effectiveGroupingPattern). Then a group starts where its text changes, and the
    // header pattern only names the group, from its first track.
    std::string groupPattern;

    bool grouped() const { return !headerPattern.empty(); }
    bool hasGroupPattern() const { return !groupPattern.empty(); }

    // What a cached layout was detected under, literally, so there are no collisions and a file
    // can be read by eye. Patterns can't hold a NUL, so this can't be two specs at once. Nothing
    // of the display policy is in it: padding and hideSingle come from the raw layout, so
    // changing those never invalidates a cache. The group pattern adds '\0' 'g' '\0' and itself,
    // only when there is one: without it the key is byte for byte what it was before, so every
    // layout file still hits, and with it the key has four NULs where an old one has two.
    std::string key() const;
};

// What decides the rows, given the groups. Row height and art size matter because padding
// rows are counted in row heights.
struct DisplayPolicy {
    bool hideSingleSubgroup = false;
    double albumArtSize = 0;
    double rowHeight = 0;
    int64_t headerStyle = 0;
    int64_t inlineSpacingRows = 0;
    // DisplayStyle.h. Anything but List derives the styled way, below, whatever the fields above say.
    int64_t displayStyle = 0;
};

// The panel settings' parts that this file works from.
GroupSpec groupSpec(const SimPlaylistSettings &settings);
DisplayPolicy displayPolicy(const SimPlaylistSettings &settings);

// Immutable once shared. Nothing here depends on a DisplayPolicy: the subgroup arrays hold
// single subgroups too, whatever hideSingle says. A full layout meets the
// model's preconditions (PlaylistLayoutModel.h), and for one that isn't, deriveDisplayLayout makes up
// what the rows need.
struct GroupLayout {
    size_t itemCount = 0;
    // Detection covered [detectedBegin, detectedEnd). A window (DetectionCore.h) has only the groups
    // in its range, and estimated groups around it once it's shown.
    size_t detectedBegin = 0;
    size_t detectedEnd = 0;
    SharedList<int64_t> groupStarts;
    SharedList<std::string> groupHeaders;
    SharedList<int64_t> subgroupStarts;
    SharedList<std::string> subgroupHeaders;

    // Durations are in keptGroupDuration's form, one per group. A group a window cut has 0, which
    // shows as no time. The other two are what a layout carries once it can be cached, unset until
    // then, as on a window.
    SharedList<double> groupDurations;
    std::string specKey;     // GroupSpec::key
    uint64_t fingerprint = 0;  // DetectionCore.h

    // Detection covered the whole list and found groups.
    bool isFull() const {
        return itemCount > 0 && detectedBegin == 0 && detectedEnd == itemCount && !groupStarts.empty();
    }
};
using GroupLayoutPtr = std::shared_ptr<const GroupLayout>;

// A group's total length as it's kept, cut to 0.1 s. Cut, not rounded: the header rounds to whole
// seconds at .5, a multiple of 0.1, so this can't move the time it shows. Anything above 0 stays
// above 0, since the header shows no time for 0.
double keptGroupDuration(double totalSeconds);

// What detection's lists make.
GroupLayout makeGroupLayout(size_t itemCount, size_t detectedEnd, SharedList<int64_t> groupStarts,
                            SharedList<std::string> groupHeaders, SharedList<int64_t> subgroupStarts = {},
                            SharedList<std::string> subgroupHeaders = {});

// No groups: every row is a track. For a list with no grouping, or no items.
GroupLayout flatLayout(size_t itemCount);

// How many tracks to an estimated group, which is how tall what isn't detected reads until it is.
// The group size of the list's last layout if there is one, whatever spec it was for and even if it
// no longer fits: that's staleAverage (GroupCacheStore::staleAverageGroupSize). Otherwise the
// window's own if it has enough groups to go by. Otherwise 8, about what an album holds, on the side
// of too few headers. Always within [2, 64].
inline constexpr size_t kMinEstimatedGroupSize = 2;
inline constexpr size_t kMaxEstimatedGroupSize = 64;
inline constexpr size_t kDefaultEstimatedGroupSize = 8;
inline constexpr size_t kMinGroupsForWindowAverage = 8;
size_t estimateGroupSize(std::optional<double> staleAverage, const GroupLayout &window);

// What the view takes. Lists the policy doesn't shape are the raw layout's own (SharedList::same), unless
// there are estimated groups to add.
struct DisplayLayout {
    size_t itemCount = 0;
    SharedList<int64_t> groupStarts;
    SharedList<std::string> groupHeaders;
    SharedList<int64_t> groupPaddingRows;
    SharedList<int64_t> subgroupStarts;
    SharedList<std::string> subgroupHeaders;
    SharedList<int64_t> subgroupCountPerGroup;
    // Which of these groups are the raw layout's, in its order. The rest are estimated.
    IndexRange detectedGroups;
};

// What's outside [detectedBegin, detectedEnd) is a group every K tracks, K clamped to [2, 64], and with no
// K kDefaultEstimatedGroupSize: a header with no text, no subgroups, and padding for K tracks
// from the real function. Row mapping over the result is exact, and the real groups come out as
// they do in the full layout, with the same rows and pixels between them, so a correction only moves
// what's above and below them.
//
// A flat layout stays flat and a full one has nothing to estimate, whatever K says.
//
// Rows and Grid (policy.displayStyle not List, D170) have no padding rows and no subgroup rows: the groups' starts and
// headers are the raw layout's own lists, the subgroup lists are empty, and padding and subgroup counts are a 0 for each
// group. Estimated groups come every K tracks as above, with no padding either, and the detected range is as List has it.
//
// watch, if there is one, is told when each step begins and when it has ended, for a host that times them.
enum class DeriveStep { Filter, Padding };
using DeriveWatch = void (*)(DeriveStep step, bool ended);
DisplayLayout deriveDisplayLayout(const GroupLayout &raw, const DisplayPolicy &policy, size_t estimatedK = 0,
                                  DeriveWatch watch = nullptr);

// Durations as the view numbers its groups, so a window's come after its estimated groups, which
// have 0: the header shows no time for that. The same list when nothing is estimated. None if there
// isn't one per detected group, as they'd land on the wrong headers.
std::optional<SharedList<double>> displayGroupDurations(const SharedList<double> &durations, IndexRange detectedGroups,
                                                        size_t groupCount);

// The groups themselves, which is what the view has to change for. Not the durations or the
// fingerprint.
bool equalRaw(const GroupLayout &a, const GroupLayout &b);

}  // namespace simplaylist
