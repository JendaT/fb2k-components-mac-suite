//
//  PrefsRules.h
//  foo_simplaylist_mac
//
//  Which Preferences controls show or take input, from what the others hold (p9-design P9-3): the page (UI) asks these
//  instead of deciding itself, so the rules are tested here.
//
//  - All List headers use Album spacing. Only Above tracks and Album art aligned
//    have an independently adjustable header height.
//  - "Use different pattern for the group" (P9-6) can be ticked only while the group header pattern isn't empty, and its
//    field takes input only while the box is ticked (and the header isn't empty). The option is on only with a pattern:
//    what a save stores as its flag, and what the box shows for a preset. Clearing the field turns it off (N5): a save
//    with no pattern takes both keys out, so a reload reads it off, and the page shows that at once.
//  - The library selection's sort pattern takes input only while "Sort library selection by:" is ticked.
//
//  Pure C++: no SDK, no Foundation. Tested by tests/PrefsRulesTests.cpp.
//

#pragma once

#include "common/Base.h"

#include <cstdint>

JL_COMPONENT_BEGIN(simplaylist)

// header_display_style's Inline value (ConfigHelper.h: 0 above tracks, 1 album art aligned, 2 inline, 3 under album art).
inline constexpr int64_t kHeaderDisplayInline = 2;

inline bool groupHeaderSpacingEnabled(int64_t headerDisplayStyle) {
    return headerDisplayStyle == 0 || headerDisplayStyle == 1;
}

inline bool groupPatternCheckboxEnabled(bool headerPatternNonEmpty) {
    return headerPatternNonEmpty;
}

inline bool groupPatternFieldEnabled(bool headerNonEmpty, bool checked) {
    return headerNonEmpty && checked;
}

inline bool groupPatternOn(bool ticked, bool patternNonEmpty) {
    return ticked && patternNonEmpty;
}

inline bool librarySortFieldEnabled(bool checked) {
    return checked;
}

JL_COMPONENT_END
