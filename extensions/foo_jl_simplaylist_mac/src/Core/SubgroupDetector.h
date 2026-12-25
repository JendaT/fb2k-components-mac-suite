//
//  SubgroupDetector.h
//  foo_simplaylist_mac
//
//  Subgroup (disc-header) detection state machine, which buildGroups runs for
//  every detection. Moved out of SimPlaylistController and switched from
//  pfc::string8 to std::string so it compiles without the foobar2000 SDK and is
//  unit-testable standalone.
//
//  Semantics (unchanged from the original):
//  - Empty formatted values are skipped and do NOT update the tracking state.
//  - The first non-empty subgroup of a group is emitted only when it appears
//    on the group's first track AND showFirstSubgroup is enabled.
//  - A change of non-empty value (disc change) is always emitted.
//  - Non-empty values always update the tracking state, emitted or not.
//

#pragma once

#include "simplaylist/HostText.h"
#include "CoreNames.h"

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace simplaylist {

struct SubgroupDetector {
    std::string currentSubgroup;   // Tracks the current subgroup value
    bool showFirstSubgroup;        // Config setting

    explicit SubgroupDetector(bool showFirst) : showFirstSubgroup(showFirst) {}

    // Call when entering a new group - clears subgroup tracking
    void enterNewGroup() {
        currentSubgroup.clear();
    }

    // Check if a subgroup header should be added for this track
    // Returns: true if subgroup header should be added
    // Updates: currentSubgroup tracking state
    // Takes const char* so hot detection loops can pass reused buffers without
    // constructing a std::string per track.
    bool shouldAddSubgroup(const char* formattedSubgroup, bool isNewGroup,
                           std::vector<int64_t>& subgroupStarts,
                           std::vector<std::string>& subgroupHeaders,
                           size_t playlistIndex) {

        // Only consider non-empty subgroup values (ignore tracks with missing disc tags)
        if (!formattedSubgroup || formattedSubgroup[0] == '\0') {
            return false;
        }

        bool isFirstSubgroupInGroup = currentSubgroup.empty();
        bool isDifferentSubgroup = (currentSubgroup != formattedSubgroup);

        bool shouldAdd = false;

        if (isFirstSubgroupInGroup) {
            // First non-empty subgroup in this group
            // Only add if: (1) this is the start of a new group, AND (2) showFirstSubgroup is enabled
            shouldAdd = isNewGroup && showFirstSubgroup;
        } else if (isDifferentSubgroup) {
            // Real disc change (e.g., Disc 1 -> Disc 2) - always show
            shouldAdd = true;
        }

        if (shouldAdd) {
            subgroupStarts.push_back((int64_t)playlistIndex);
            // Text that isn't UTF-8 gives a header with no text.
            subgroupHeaders.push_back(readHostText(formattedSubgroup).value_or(std::string()));
        }

        // Track the latest non-empty subgroup value; when unchanged the copy
        // would be a no-op, so skip the strlen+memcpy in this hot loop.
        if (isDifferentSubgroup) {
            currentSubgroup = formattedSubgroup;
        }

        return shouldAdd;
    }
};

}  // namespace simplaylist
