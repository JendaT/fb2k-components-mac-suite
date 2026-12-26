#pragma once
#include "common/Geometry.h"
#include "playback_controls/Arrangement.h"

// Where the items of an arrangement go in a panel of some size, and what goes away when it is too small. Points, y up.
//
// First the height: the gaps between rows shrink to 2, then the margins shrink, then all sizes go down one step, then
// whole rows go, the one whose most important item matters least first and of equal ones the lower. Then the width: a block
// takes what its items need, with texts and seek sliders at their shortest, and each row does with the rest, in this order:
// texts and the seek slider shrink; times shrink, then hide, but not those that are Always; volumes shrink, then become a
// button; the same with the times and volumes of the blocks; then items go by Keep. Of equal ones a block's go first, then
// those nearest the right end. Times and volumes get back what room that leaves, volumes first.
JL_COMPONENT_BEGIN(playback_controls)

constexpr double kMarginX = 8, kMarginY = 4;                   // of an arrangement with margins
constexpr double kZoneGap = 12;                                // between zones, and beside a block. At least
constexpr double kLeastRowGap = 2;
constexpr double kOverflowSize = 28;                           // of the "..." button; lower in a low row
constexpr double kGroupPaddingX = 4, kGroupPaddingY = 2;       // with a background
constexpr double kLeastTargetWidth = 24, kRowTargetHeight = 8;   // of an empty zone and an empty row, for a drop
constexpr double kBlockTargetWidth = 4;                        // of an empty block without margins. With them it is the margin
constexpr double kLeastBesideTarget = 6;                       // between a block and the middle of a row's first or last item
constexpr double kDropLineWidth = 3;
constexpr double kMostGroupTarget = 24;                       // of an item's middle, which is half of it or this

struct Measure {
    double minimum = 0, natural = 0, height = 0;               // widths. Only times and volumes shrink from natural to minimum
    bool stretches = false;                                    // from the minimum on it takes the free width
    double collapsed = 0;                                      // a volume's width as a button; 0 if it has none
};
// The usual one. `text` is the size of the label, for a time and what has a face with text.
Measure measureOf(const Item& item, Size text = {});

// In the arrangement's order, a group before its items.
struct Placed { ItemId id; Rect frame; ItemSize size; bool collapsed = false; };
struct Solved {
    std::vector<Placed> items;
    std::vector<ItemId> overflow;                              // for the "..." menu: no room, but one can operate them
    std::vector<ItemId> hidden;                                // the rest without room, and those that are unknown
    // One for the whole panel, at the end of the lowest row that items had to leave. Nothing if it would push out an item
    // that is always shown.
    std::optional<Rect> overflowButton;
    // Drop targets. Of each row, empty if the row has no room; an empty zone lies over what fills its place. The blocks'
    // are strips at the panel's edges if they are empty.
    std::vector<std::array<Rect, 3>> zones;
    Rect lead, trail;
};
// `measure` isn't asked for spaces, groups and unknown items. It gets a smaller item than the arrangement's if the sizes
// have to go down. An art in a block is a square as high as all rows, 28 to 160.
Solved solve(const Arrangement& a, const std::function<Measure(const Item&)>& measure, Size view, double scale);

// Before which item of a zone, or of a group in it, and where to draw the line. The row means nothing for Lead and Trail.
struct DropPlace { std::size_t row = 0; Zone zone = Zone::Left; std::size_t index = 0; std::optional<ItemId> group; Rect line; };
// The nearest place, also for a point outside the panel. Nothing if no row is shown. For a group say no to intoGroups: they
// don't nest, and it goes beside the group that is there.
std::optional<DropPlace> dropAt(const Arrangement& a, const Solved& solved, Point p, bool intoGroups = true);
// The item whose middle the point is in, for a drop that makes a group of both. Not one that is in a group, which has places
// of its own, and no group, space or divider.
std::optional<ItemId> groupAt(const Arrangement& a, const Solved& solved, Point p);

JL_COMPONENT_END
