//
//  DisplayStyleOptions.h
//  foo_simplaylist_mac
//
//  The Display Style menu's options (p6-design 2.7, D180): one table, three sections, List, Rows (Experimental) and Grid
//  (Prototype), each with its own options, and only kLayout settings in it, so no choice can detect again. A choice sets
//  the style and that style's one option: List's header style (Preferences' Header Display, the same four titles and
//  values), Rows' group headers, or Grid's tile size. The other styles' options stay as they are.
//
//  A panel whose layout line fixes its style (jl_style, D221) stores only the option of that style (panelChoiceKeyWrites).
//
//  What a choice does to the settings, applyChoice, is what the loader reads after its key writes, choiceKeyWrites:
//  Integration/SimPlaylistSettingsLoader.mm recomputes headerHeight from the header style the same way. choiceMatches is
//  the check mark. UI/SimPlaylistStyleMenu.mm builds the menu from this table; the controller stores a choice's writes
//  (SimPlaylistController+Styles.mm) through the loader's storeDisplayStyleKeyWrite.
//
//  Preferences' Display Style box (Y15) shows the same options as three pop-ups, one key each: the prefs* functions at the
//  end, from this table, with the menu's titles and values. UI/SimPlaylistPreferences.mm builds the box from them and
//  stores an item's write through storeDisplayStyleKeyWrite too. Since P10-1 the card also holds List's group header
//  settings, enabled only under List (prefsListHeaderSettingsEnabled). Since A2b (display-profiles design A.5) an option is
//  enabled while any panel can show its style: Main's, the linked playlists' or the search view's (StylesInUse, M1).
//
//  Header-only, no SDK and no Foundation. Tested by Tests/DisplayStyleOptionsTests.mm.
//

#pragma once

#include "DisplayStyle.h"
#include "SimPlaylistSettings.h"
#include "common/Base.h"

#include <array>
#include <cstddef>
#include <cstdint>
#include <iterator>
#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// One option of the menu. The style's own option is set, the other two are -1.
struct DisplayStyleChoice {
    DisplayStyle style;
    int64_t headerStyle;       // List: header_display_style, 0-3
    int64_t rowsGroupHeaders;  // Rows: rows_group_headers, 1 light, 0 none
    int64_t gridTileSize;      // Grid: grid_tile_size, 0 small, 1 medium, 2 large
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

// "Same as Playlists" in the menu of a panel showing a linked playlist or the search view (display-profiles design A.5,
// answer 4): no row of the table, so its index is the one past the table's last. It sets that kind to follow
// display_style (Core/KindStyle.h's panelChoiceKeyWrites); a highlight previews the ordinary style (StylePreview.h).
inline constexpr int64_t kStyleChoiceSameAsPlaylists = (int64_t)kDisplayStyleChoiceCount;

// A section's title, for the style its options set.
constexpr const char *displayStyleSectionTitle(int64_t style) {
    switch (style) {
        case kDisplayStyleRows:
            return "Rows (Experimental)";
        case kDisplayStyleGrid:
            return "Grid (Prototype)";
        default:
            return "List (Classic SimPlaylist)";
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

// What a right-click in the list pops (D180, the controller's -playlistView:contextMenuForIndices:clickedIndex:atPoint:).
enum class RightClickMenu {
    None,          // nothing
    Tracks,        // the track menu, its Display Style submenu included
    DisplayStyle,  // the Display Style menu on its own
};

// The track menu for the tracks the click names, read from the panel's playlist while it's the active one. With none
// (empty space with nothing selected, no playlist on screen, or one that isn't the active one): in Rows and Grid the
// Display Style menu on its own, as they have no column header to right-click, so they stay switchable whatever the
// panel shows; in List nothing, as before.
constexpr RightClickMenu rightClickMenu(int64_t displayStyle, bool playlistIsActive, std::size_t tracks) {
    if (playlistIsActive && tracks > 0) return RightClickMenu::Tracks;
    return displayStyle == kDisplayStyleList ? RightClickMenu::None : RightClickMenu::DisplayStyle;
}

// The key of a write, which the loader maps to its config key (storeDisplayStyleKeyWrite; Core/ConfigHelper.h needs the
// SDK).
enum class DisplayStyleKey {
    DisplayStyle,      // display_style
    HeaderStyle,       // header_display_style, the key Preferences' Header Display writes
    RowsGroupHeaders,  // rows_group_headers
    GridTileSize,      // grid_tile_size
    // A kind's own style (display-profiles design A.2): -1 "Same as Playlists", or 0-2. Core/KindStyle.h writes them.
    LinkedDisplayStyle,  // linked_display_style
    SearchDisplayStyle,  // search_display_style
    RadioDisplayStyle,   // radio_display_style (S50)
};

struct DisplayStyleKeyWrite {
    DisplayStyleKey key;
    int64_t value;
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

// What choosing it stores from a panel, by the style its layout line fixes (jl_style, p7-design D221): none, both of
// choiceKeyWrites. A panel with one has only that style's options enabled (UI/SimPlaylistStyleMenu.mm): such a choice
// stores its option alone, as Preferences' option pop-ups do, so the stored display_style, which the other panels show,
// stays as it is, and the option, global, reaches every panel. A choice of another style stores nothing.
inline std::vector<DisplayStyleKeyWrite> panelChoiceKeyWrites(const DisplayStyleChoice &choice,
                                                              std::optional<DisplayStyle> layoutStyle) {
    const std::array<DisplayStyleKeyWrite, 2> writes = choiceKeyWrites(choice);
    if (!layoutStyle) return {writes.begin(), writes.end()};
    if (choice.style != *layoutStyle) return {};
    return {writes[1]};
}

// Preferences' Display Style box (Y15): three pop-ups, each storing one key. The Style pop-up's items are the three styles,
// titled as the menu's sections; the Rows and Grid pop-ups' items are that style's options from the table, in menu order,
// with the menu's titles. An item's write is the matching menu choice's own key write, so the box and the menu store the
// same values: a style item, the style write every choice of that style starts with; an option item, its choice's option
// write, which leaves the stored style as it is. An option's pop-up is enabled only while its style is the one selected,
// and a choice there is the menu's choice of the same option. The page reads the keys when it opens and doesn't refresh
// while open: it shows what the panels draw until a panel's menu stores another choice.
enum class DisplayStylePrefsControl {
    Style,             // display_style: List (Classic SimPlaylist), Rows (Experimental), Grid (Prototype)
    RowsGroupHeaders,  // rows_group_headers: Rows' options
    GridTileSize,      // grid_tile_size: Grid's options
};

// The Style pop-up's items, in order.
inline constexpr DisplayStyle kDisplayStylePrefsStyles[] = {kDisplayStyleList, kDisplayStyleRows, kDisplayStyleGrid};
inline constexpr std::size_t kDisplayStylePrefsStyleCount = std::size(kDisplayStylePrefsStyles);

namespace display_style_prefs_detail {

// The style an option pop-up's items belong to.
constexpr DisplayStyle optionStyle(DisplayStylePrefsControl control) {
    return control == DisplayStylePrefsControl::RowsGroupHeaders ? kDisplayStyleRows : kDisplayStyleGrid;
}

// The table's first choice of a style: its key writes start with the style's.
constexpr const DisplayStyleChoice *firstChoiceOf(DisplayStyle style) {
    for (const DisplayStyleChoice &choice : kDisplayStyleChoices) {
        if (choice.style == style) return &choice;
    }
    return nullptr;
}

// An option pop-up's item: the item-th choice of its style, in table order. Null for the Style pop-up, whose items are no
// choices, and for an item outside the options.
constexpr const DisplayStyleChoice *optionChoice(DisplayStylePrefsControl control, int64_t item) {
    if (control == DisplayStylePrefsControl::Style || item < 0) return nullptr;
    const DisplayStyle style = optionStyle(control);
    for (const DisplayStyleChoice &choice : kDisplayStyleChoices) {
        if (choice.style != style) continue;
        if (item == 0) return &choice;
        item--;
    }
    return nullptr;
}

// The value of an option pop-up's own option, in a choice or in the settings.
constexpr int64_t optionValue(DisplayStylePrefsControl control, const DisplayStyleChoice &choice) {
    return control == DisplayStylePrefsControl::RowsGroupHeaders ? choice.rowsGroupHeaders : choice.gridTileSize;
}
constexpr int64_t optionValue(DisplayStylePrefsControl control, const SimPlaylistSettings &settings) {
    return control == DisplayStylePrefsControl::RowsGroupHeaders ? settings.rowsGroupHeaders : settings.gridTileSize;
}

}  // namespace display_style_prefs_detail

// How many items a pop-up has.
constexpr std::size_t prefsItemCount(DisplayStylePrefsControl control) {
    if (control == DisplayStylePrefsControl::Style) return kDisplayStylePrefsStyleCount;
    std::size_t count = 0;
    while (display_style_prefs_detail::optionChoice(control, (int64_t)count)) count++;
    return count;
}

// An item's title; null outside the pop-up's items.
constexpr const char *prefsItemTitle(DisplayStylePrefsControl control, int64_t item) {
    if (control == DisplayStylePrefsControl::Style) {
        if (item < 0 || item >= (int64_t)kDisplayStylePrefsStyleCount) return nullptr;
        return displayStyleSectionTitle(kDisplayStylePrefsStyles[item]);
    }
    const DisplayStyleChoice *choice = display_style_prefs_detail::optionChoice(control, item);
    return choice ? choice->title : nullptr;
}

// What choosing an item stores: one key write, the menu choice's (see above). None outside the pop-up's items.
constexpr std::optional<DisplayStyleKeyWrite> prefsItemKeyWrite(DisplayStylePrefsControl control, int64_t item) {
    if (control == DisplayStylePrefsControl::Style) {
        if (item < 0 || item >= (int64_t)kDisplayStylePrefsStyleCount) return std::nullopt;
        const DisplayStyleChoice *first = display_style_prefs_detail::firstChoiceOf(kDisplayStylePrefsStyles[item]);
        if (!first) return std::nullopt;
        return choiceKeyWrites(*first)[0];
    }
    const DisplayStyleChoice *choice = display_style_prefs_detail::optionChoice(control, item);
    if (!choice) return std::nullopt;
    return choiceKeyWrites(*choice)[1];
}

// The item the settings select: the style, or the style's option, whichever style is showing. -1 for a value no item has,
// which the loader never gives (it accepts the style and clamps the options, DisplayStyle.h).
constexpr int64_t prefsSelectedItem(DisplayStylePrefsControl control, const SimPlaylistSettings &settings) {
    if (control == DisplayStylePrefsControl::Style) {
        for (std::size_t item = 0; item < kDisplayStylePrefsStyleCount; item++) {
            if (settings.displayStyle == kDisplayStylePrefsStyles[item]) return (int64_t)item;
        }
        return -1;
    }
    const int64_t value = display_style_prefs_detail::optionValue(control, settings);
    for (int64_t item = 0; const DisplayStyleChoice *choice = display_style_prefs_detail::optionChoice(control, item); item++) {
        if (display_style_prefs_detail::optionValue(control, *choice) == value) return item;
    }
    return -1;
}

// The display styles panels can show (display-profiles design A.5, M1): Main's display_style, and each kind's style as it
// resolves (Core/KindStyle.h's kindStylesInUse). One bit per style; a value that is no style adds nothing.
struct StylesInUse {
    unsigned bits = 0;

    constexpr void add(int64_t style) {
        if (style >= kDisplayStyleList && style <= kDisplayStyleGrid) bits |= 1u << style;
    }
    constexpr bool has(int64_t style) const {
        return style >= kDisplayStyleList && style <= kDisplayStyleGrid && (bits & (1u << style)) != 0;
    }
    static constexpr StylesInUse only(int64_t style) {
        StylesInUse in;
        in.add(style);
        return in;
    }
};

// Whether a pop-up is enabled with these styles in use: the Style pop-up always, an option's while its own style is one
// of them (M1). So with Main in List and linked playlists in Rows, Rows' option stays editable.
constexpr bool prefsControlEnabled(DisplayStylePrefsControl control, StylesInUse styles) {
    if (control == DisplayStylePrefsControl::Style) return true;
    return styles.has(display_style_prefs_detail::optionStyle(control));
}

// Whether a pop-up is enabled with this style selected and no other in use.
constexpr bool prefsControlEnabled(DisplayStylePrefsControl control, int64_t displayStyle) {
    return prefsControlEnabled(control, StylesInUse::only(displayStyle));
}

// Whether List's own settings in Preferences' Display Style card (P10-1, D339) are enabled with this style selected: Header
// display and both spacing controls, only under List, as an option pop-up only under its
// own style. Rows and Grid never read them: styledViewSettings (DisplayStyle.h) gives Rows its own header style and header
// height and Grid header style 3, which has no header row, so neither the header style nor the height group_header_spacing
// gives reaches them, and the styled derive (GroupLayout.mm) pads no group, so Album spacing doesn't either. The card's
// other settings are read in every style and stay enabled: Show album duration (Rows' light headers and Grid's captions
// draw it), the column header's Size and Accent (a bound panel's band takes them in every style) and Glass background.
constexpr bool prefsListHeaderSettingsEnabled(StylesInUse styles) {
    return styles.has(kDisplayStyleList);
}

// The same with this style selected and no other in use.
constexpr bool prefsListHeaderSettingsEnabled(int64_t displayStyle) {
    return prefsListHeaderSettingsEnabled(StylesInUse::only(displayStyle));
}

JL_COMPONENT_END
