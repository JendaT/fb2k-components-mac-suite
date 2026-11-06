//
//  GroupLayout.h
//  foo_simplaylist_mac
//
//  A playlist's groups as detection produced them (GroupLayout), and what the view shows
//  of them under the current settings (DisplayLayout). Raw is what gets merged, compared
//  and cached; display is derived from it, so a display setting never needs detection.
//  No SDK here. Tested by Tests/GroupLayoutTests.mm.
//

#pragma once

#import <Foundation/Foundation.h>

#include <cstddef>
#include <memory>
#include <string>

namespace simplaylist {

// What decides the groups. No worker takes it yet: they copy the patterns one by one, and S14
// to S16 hand it to them by value.
struct GroupSpec {
    std::string headerPattern;
    std::string subgroupPattern;
    bool showFirstSubgroup = true;

    bool grouped() const { return !headerPattern.empty(); }
};

// What decides the rows, given the groups. Row height and art size matter because padding
// rows are counted in row heights.
struct DisplayPolicy {
    bool hideSingleSubgroup = false;
    double albumArtSize = 0;
    double rowHeight = 0;
    long headerStyle = 0;
    long inlineSpacingRows = 0;
};

// Immutable once shared. Nothing here depends on a DisplayPolicy: the subgroup arrays hold
// single subgroups too, whatever hideSingle says. The arrays are never nil and meet the
// model's preconditions (PlaylistLayoutModel.h).
struct GroupLayout {
    size_t itemCount = 0;
    // Detection covered [0, detectedEnd). A sync prefix stops short of itemCount: the rows
    // past it still belong to the last group, but its padding counts only what's detected.
    size_t detectedEnd = 0;
    NSArray<NSNumber *> *groupStarts = @[];
    NSArray<NSString *> *groupHeaders = @[];
    NSArray<NSNumber *> *subgroupStarts = @[];
    NSArray<NSString *> *subgroupHeaders = @[];
};
using GroupLayoutPtr = std::shared_ptr<const GroupLayout>;

// What detection's arrays make. It keeps immutable copies, and nil subgroup arrays, as an old
// cache entry can have, come out empty.
GroupLayout makeGroupLayout(size_t itemCount, size_t detectedEnd, NSArray<NSNumber *> *groupStarts,
                            NSArray<NSString *> *groupHeaders, NSArray<NSNumber *> *subgroupStarts,
                            NSArray<NSString *> *subgroupHeaders);

// No groups: every row is a track. For a list with no grouping, and until detection has run.
GroupLayout flatLayout(size_t itemCount);

// What the view takes. Arrays the policy doesn't shape are the raw layout's own objects.
struct DisplayLayout {
    size_t itemCount = 0;
    NSArray<NSNumber *> *groupStarts = @[];
    NSArray<NSString *> *groupHeaders = @[];
    NSArray<NSNumber *> *groupPaddingRows = @[];
    NSArray<NSNumber *> *subgroupStarts = @[];
    NSArray<NSString *> *subgroupHeaders = @[];
    NSArray<NSNumber *> *subgroupCountPerGroup = @[];
};

DisplayLayout deriveDisplayLayout(const GroupLayout &raw, const DisplayPolicy &policy);

// A prefix followed by the detection that continued it. Raw on both sides, so a group
// straddling the seam keeps its subgroups whatever hideSingle says.
GroupLayout continueLayout(const GroupLayout &prefix, const GroupLayout &rest);

bool equalRaw(const GroupLayout &a, const GroupLayout &b);

}  // namespace simplaylist
