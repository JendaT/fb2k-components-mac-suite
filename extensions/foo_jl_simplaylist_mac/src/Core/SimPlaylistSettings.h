//
//  SimPlaylistSettings.h
//  foo_simplaylist_mac
//
//  One value holding the panel settings, and what a change to each of them costs.
//  Integration/SimPlaylistSettingsLoader.mm fills it from config. No SDK here, so the
//  diff is tested standalone. Columns and the group column width aren't in it:
//  SimPlaylistColumnsController owns those, and it knows when a gesture is under way.
//

#pragma once

#include "AppearanceOverrides.h"
#include "ConfigDefaults.h"

#include <string>

namespace simplaylist {

// What a settings change costs. A change can be several of these.
enum SettingsClass : unsigned {
    kAppearance = 1,  // Redraw.
    kLayout = 2,      // Row heights change, so derive again and re-anchor. No detection.
    kGrouping = 4,    // Other groups, so detect again.
};

// Height of a group header row. The Inline header is a plain row: the space between
// albums comes from Album Spacing instead (GroupPadding.h).
constexpr double groupHeaderHeight(double rowHeight, long headerStyle, long spacing) {
    if (headerStyle == 2) return rowHeight;
    if (spacing == 0) return rowHeight;
    if (spacing == 2) return rowHeight + 12;
    return rowHeight + 6;
}

// The group column has to fit the album art, with 6 px of padding on each side.
constexpr double groupColumnWidthFittingArt(double width, double albumArtSize) {
    return width < albumArtSize + 12 ? albumArtSize + 12 : width;
}

// Field order is for the sizeof check in SimPlaylistSettings.mm and its test, 192 bytes + AppearanceOverrides since
// the Appearance page (192 since album colors (184 since the group pattern, 160 before it)): the bools come last. With 8 of them
// one more couldn't hide in padding; the ninth, albumColors, took the struct to 192 and left 7
// bytes of padding after it. The tenth, rowsShowRating, used 1 of them and left the size as it is,
// so the check passes for a new bool: it needs its diff line and its rows in the tests without
// the check's help.
//
// rowHeight and headerHeight are computed from displaySize, groupHeaderSpacing and
// headerStyle by the loader. So a change of displaySize or groupHeaderSpacing reports
// kLayout too, through the value it changes, when it changes one.
struct SimPlaylistSettings {
    // kGrouping
    std::string headerPattern;
    std::string subgroupPattern;
    // The group pattern while it's in effect, otherwise empty (GroupPreset's effectiveGroupingPattern).
    std::string groupPattern;

    // kLayout
    double rowHeight = simplaylist_config::kDefaultRowHeight;
    double albumArtSize = simplaylist_config::kDefaultAlbumArtSize;
    double headerHeight = groupHeaderHeight(simplaylist_config::kDefaultRowHeight,
                                            simplaylist_config::kDefaultHeaderDisplayStyle,
                                            simplaylist_config::kDefaultGroupHeaderSpacing);
    long headerStyle = simplaylist_config::kDefaultHeaderDisplayStyle;
    long inlineSpacingRows = simplaylist_config::kDefaultInlineAlbumSpacing;
    // DisplayStyle.h. kLayout whether or not their style is showing, and never in groupSpec(): a switch derives again and
    // never detects. The loader accepts the style and clamps the two options.
    long displayStyle = simplaylist_config::kDefaultDisplayStyle;
    long rowsGroupHeaders = simplaylist_config::kDefaultRowsGroupHeaders;
    long gridTileSize = simplaylist_config::kDefaultGridTileSize;

    // kAppearance
    long queueStyle = simplaylist_config::kDefaultQueueDisplayStyle;
    long displaySize = simplaylist_config::kDefaultDisplaySize;
    long groupHeaderSpacing = simplaylist_config::kDefaultGroupHeaderSpacing;
    long headerBarSize = simplaylist_config::kDefaultColumnHeaderSize;
    long accentMode = simplaylist_config::kDefaultHeaderAccentColor;
    // The Appearance page's colours and font sizes. kAppearance, whatever they are. The track font also moves
    // rowHeight, which the loader derives: that is the kLayout (rowHeight's own diff).
    AppearanceOverrides appearance;

    // Classes as marked.
    bool showFirstSubgroup = simplaylist_config::kDefaultShowFirstSubgroupHeader;  // kGrouping
    bool hideSingleSubgroup = simplaylist_config::kDefaultHideSingleSubgroup;      // kLayout
    bool nowPlayingShading = simplaylist_config::kDefaultNowPlayingShading;        // kAppearance from here on
    bool dimParentheses = simplaylist_config::kDefaultDimParentheses;
    bool showGroupDuration = simplaylist_config::kDefaultShowGroupDuration;
    bool glass = simplaylist_config::kDefaultGlassBackground;
    bool debugRendering = simplaylist_config::kDefaultDebugRendering;
    bool dragToFinderMove = simplaylist_config::kDefaultDragToFinderMove;  // Nothing to redraw, but the view holds it.
    bool albumColors = simplaylist_config::kDefaultAlbumColors;  // A wash per album group from its cover (ArtWash.h)
    bool rowsShowRating = simplaylist_config::kDefaultRowsShowRating;  // Rows' Three Lines: the rating stars (RowsRating.h)
};

// The classes of the fields that differ, 0 if none does.
unsigned diffSettings(const SimPlaylistSettings &a, const SimPlaylistSettings &b);

// The parts GroupLayout.h works from. Include that to use these.
struct GroupSpec;
struct DisplayPolicy;
GroupSpec groupSpec(const SimPlaylistSettings &settings);
DisplayPolicy displayPolicy(const SimPlaylistSettings &settings);

}  // namespace simplaylist
