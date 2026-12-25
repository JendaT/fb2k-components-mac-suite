//
//  GroupBuilder.h
//  foo_simplaylist_mac
//
//  The group/subgroup detection loop. Scan in DetectionCore.mm runs every
//  detection through it, a range at a time. SDK-free (callback-fed) so it is
//  unit-testable standalone.
//

#pragma once

#include "SubgroupDetector.h"
#include "simplaylist/HostText.h"
#include "CoreNames.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace simplaylist {

struct GroupBuildCallbacks {
    // Return the formatted header / subgroup for track i. Returned pointers only
    // need to stay valid until the next callback invocation (callers typically
    // return .c_str() of one reused buffer).
    std::function<const char *(size_t index)> formatHeader;
    std::function<const char *(size_t index)> formatSubgroup;  // required iff hasSubgroups
    // Optional, set only with a group pattern in effect (P9-D10): a group starts where this key
    // changes instead of the header text, and formatHeader is asked only for a group's first track,
    // whose header names the group (after PR #26 by Scannou). Its pointer, too, only needs to stay
    // valid until the next callback.
    std::function<const char *(size_t index)> formatGroupKey;
};

// Appends groups/subgroups detected for tracks [begin, end) to the output
// lists. `currentKey` and `detector` carry state across chunked
// invocations (Scan's, over a detection's ranges). `currentKey` holds the
// last group's boundary key: its header text, or its group key when
// formatGroupKey is set. `forceFirstNewGroup` reproduces the "index 0 always
// starts a group" rule of from-scratch scans — even when its key equals the
// seeded currentKey — and must be false for every range after a scan's first.
inline void buildGroups(size_t begin, size_t end,
                        bool hasSubgroups,
                        bool forceFirstNewGroup,
                        std::string &currentKey,
                        SubgroupDetector &detector,
                        const GroupBuildCallbacks &cb,
                        std::vector<int64_t> &groupStarts,
                        std::vector<std::string> &groupHeaders,
                        std::vector<int64_t> &subgroupStarts,
                        std::vector<std::string> &subgroupHeaders) {
    if (cb.formatGroupKey) {
        for (size_t i = begin; i < end; i++) {
            const char *key = cb.formatGroupKey(i);
            const bool isNewGroup = (forceFirstNewGroup && i == begin) || (currentKey != key);

            if (isNewGroup) {
                currentKey = key;  // copied before formatHeader may reuse the key's buffer
                const char *header = cb.formatHeader(i);
                groupStarts.push_back((int64_t)i);
                groupHeaders.push_back(readHostText(header).value_or(std::string()));
                detector.enterNewGroup();
            }

            if (hasSubgroups) {
                detector.shouldAddSubgroup(cb.formatSubgroup(i), isNewGroup,
                                           subgroupStarts, subgroupHeaders, i);
            }
        }
        return;
    }
    for (size_t i = begin; i < end; i++) {
        const char *header = cb.formatHeader(i);
        bool isNewGroup = (forceFirstNewGroup && i == begin) || (currentKey != header);

        if (isNewGroup) {
            // A tag that isn't UTF-8 gives a header with no text.
            groupStarts.push_back((int64_t)i);
            groupHeaders.push_back(readHostText(header).value_or(std::string()));
            currentKey = header;
            detector.enterNewGroup();
        }

        if (hasSubgroups) {
            detector.shouldAddSubgroup(cb.formatSubgroup(i), isNewGroup,
                                       subgroupStarts, subgroupHeaders, i);
        }
    }
}

}  // namespace simplaylist
