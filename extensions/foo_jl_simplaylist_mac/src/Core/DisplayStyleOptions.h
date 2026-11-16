//
//  DisplayStyleOptions.h
//  foo_simplaylist_mac
//
//  The Display Style menu's options (p6-design 2.7, D180): one table, three sections, List, Rows (Experimental) and Grid
//  (Prototype), each with its own options, and only kLayout settings in it, so no choice can detect again. A choice sets
//  the style and that style's one option: List's header style (Preferences' Header Display, the same four titles and
//  values), Rows' group headers, or Grid's tile size. The other styles' options stay as they are.
//
//  What a choice does to the settings, applyChoice, is what the loader reads after its key writes, choiceKeyWrites:
//  Integration/SimPlaylistSettingsLoader.mm recomputes headerHeight from the header style the same way. choiceMatches is
//  the check mark. UI/SimPlaylistStyleMenu.mm builds the menu from this table; the controller writes the keys
//  (SimPlaylistController+Styles.mm).
//
//  Header-only, no SDK and no Foundation. Tested by Tests/DisplayStyleOptionsTests.mm.
//

#pragma once

#include "DisplayStyle.h"
#include "SimPlaylistSettings.h"

#include <array>
#include <cstddef>
#include <iterator>

namespace simplaylist {

// One option of the menu. The style's own option is set, the other two are -1.
struct DisplayStyleChoice {
    DisplayStyle style;
    long headerStyle;       // List: header_display_style, 0-3
    long rowsGroupHeaders;  // Rows: rows_group_headers, 1 light, 0 none
    long gridTileSize;      // Grid: grid_tile_size, 0 small, 1 medium, 2 large
    const char *title;
};

// In menu order: the three sections, each style's options under it. The List titles are Preferences' Header Display
// titles, at the same values.
inline constexpr DisplayStyleChoice kDisplayStyleChoices[] = {
    {kDisplayStyleList, 0, -1, -1, "Above tracks"},
    {kDisplayStyleList, 1, -1, -1, "Album art aligned"},
    {kDisplayStyleList, 2, -1, -1, "Inline (no header row)"},
    {kDisplayStyleList, 3, -1, -1, "Under album art"},
    {kDisplayStyleRows, -1, 1, -1, "With Group Headers"},
    {kDisplayStyleRows, -1, 0, -1, "Without Group Headers"},
    {kDisplayStyleGrid, -1, -1, 0, "Small Tiles"},
    {kDisplayStyleGrid, -1, -1, 1, "Medium Tiles"},
    {kDisplayStyleGrid, -1, -1, 2, "Large Tiles"},
};
inline constexpr std::size_t kDisplayStyleChoiceCount = std::size(kDisplayStyleChoices);

// A section's title, for the style its options set.
constexpr const char *displayStyleSectionTitle(long style) {
    switch (style) {
        case kDisplayStyleRows:
            return "Rows (Experimental)";
        case kDisplayStyleGrid:
            return "Grid (Prototype)";
        default:
            return "List";
    }
}

// The settings with the choice taken: its style, and its option. A List choice's header style gives the header row its
// height as the loader does, from the row height and the spacing the settings have.
inline SimPlaylistSettings applyChoice(const SimPlaylistSettings &settings, const DisplayStyleChoice &choice) {
    SimPlaylistSettings next = settings;
    next.displayStyle = choice.style;
    if (choice.headerStyle >= 0) {
        next.headerStyle = choice.headerStyle;
        next.headerHeight = groupHeaderHeight(next.rowHeight, next.headerStyle, next.groupHeaderSpacing);
    }
    if (choice.rowsGroupHeaders >= 0) next.rowsGroupHeaders = choice.rowsGroupHeaders;
    if (choice.gridTileSize >= 0) next.gridTileSize = choice.gridTileSize;
    return next;
}

// The check mark: the settings show this style, with this option. At most one choice matches, none for a stored header
// style outside List's four.
constexpr bool choiceMatches(const SimPlaylistSettings &settings, const DisplayStyleChoice &choice) {
    if (settings.displayStyle != choice.style) return false;
    switch (choice.style) {
        case kDisplayStyleRows:
            return settings.rowsGroupHeaders == choice.rowsGroupHeaders;
        case kDisplayStyleGrid:
            return settings.gridTileSize == choice.gridTileSize;
        default:
            return settings.headerStyle == choice.headerStyle;
    }
}

// The key of a write, which the controller maps to its config key (Core/ConfigHelper.h needs the SDK).
enum class DisplayStyleKey {
    DisplayStyle,      // display_style
    HeaderStyle,       // header_display_style, the key Preferences' Header Display writes
    RowsGroupHeaders,  // rows_group_headers
    GridTileSize,      // grid_tile_size
};

struct DisplayStyleKeyWrite {
    DisplayStyleKey key;
    long value;
};

// What choosing it stores: the style, then its option.
constexpr std::array<DisplayStyleKeyWrite, 2> choiceKeyWrites(const DisplayStyleChoice &choice) {
    switch (choice.style) {
        case kDisplayStyleRows:
            return {{{DisplayStyleKey::DisplayStyle, choice.style},
                     {DisplayStyleKey::RowsGroupHeaders, choice.rowsGroupHeaders}}};
        case kDisplayStyleGrid:
            return {{{DisplayStyleKey::DisplayStyle, choice.style}, {DisplayStyleKey::GridTileSize, choice.gridTileSize}}};
        default:
            return {{{DisplayStyleKey::DisplayStyle, choice.style}, {DisplayStyleKey::HeaderStyle, choice.headerStyle}}};
    }
}

}  // namespace simplaylist
