//
//  GroupBuilder.h
//  foo_simplaylist_mac
//
//  The group/subgroup detection loop. Scan in DetectionCore.mm runs every
//  detection through it, a range at a time. SDK-free (callback-fed) so it is
//  unit-testable standalone.
//

#pragma once

#import <Foundation/Foundation.h>

#include <functional>
#include <string>

#include "SubgroupDetector.h"

namespace simplaylist {

struct GroupBuildCallbacks {
    // Return the formatted header / subgroup for track i. Returned pointers only
    // need to stay valid until the next callback invocation (callers typically
    // return .c_str() of one reused buffer).
    std::function<const char *(size_t index)> formatHeader;
    std::function<const char *(size_t index)> formatSubgroup;  // required iff hasSubgroups
};

// Appends groups/subgroups detected for tracks [begin, end) to the output
// arrays. `currentHeader` and `detector` carry state across chunked
// invocations (Scan's, over a detection's ranges). `forceFirstNewGroup`
// reproduces the "index 0 always starts a group" rule of from-scratch scans —
// even when its header equals the seeded currentHeader — and must be false
// for every range after a scan's first.
inline void buildGroups(size_t begin, size_t end,
                        bool hasSubgroups,
                        bool forceFirstNewGroup,
                        std::string &currentHeader,
                        SubgroupDetector &detector,
                        const GroupBuildCallbacks &cb,
                        NSMutableArray<NSNumber *> *groupStarts,
                        NSMutableArray<NSString *> *groupHeaders,
                        NSMutableArray<NSNumber *> *subgroupStarts,
                        NSMutableArray<NSString *> *subgroupHeaders) {
    for (size_t i = begin; i < end; i++) { @autoreleasepool {
        const char *header = cb.formatHeader(i);
        bool isNewGroup = (forceFirstNewGroup && i == begin) || (currentHeader != header);

        if (isNewGroup) {
            // stringWithUTF8String: returns nil on invalid UTF-8 in tags;
            // addObject:nil would throw on a background thread.
            [groupStarts addObject:@(i)];
            [groupHeaders addObject:([NSString stringWithUTF8String:header] ?: @"")];
            currentHeader = header;
            detector.enterNewGroup();
        }

        if (hasSubgroups) {
            detector.shouldAddSubgroup(cb.formatSubgroup(i), isNewGroup,
                                       subgroupStarts, subgroupHeaders, i);
        }
    }}
}

}  // namespace simplaylist
