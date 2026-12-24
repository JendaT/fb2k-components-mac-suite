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

#include "ConfigDefaults.h"

#include <string>

namespace simplaylist {

// What a settings change costs. A change can be several of these.
enum SettingsClass : unsigned {
    kAppearance = 1,  // Redraw.
    kLayout = 2,      // Row heights change, so derive again and re-anchor. No detection.
    kGrouping = 4,    // Other groups, so detect again.
};

// Height of the heading itself. Inline uses the track height. The view adds
// the optional top inset independently of Group Header Spacing.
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

// link_click as stored, for the view and the Preferences pop-up's item: 1 edits the tag, anything else opens the link.
constexpr long acceptedLinkClick(int64_t stored) {
    return stored == 1 ? 1 : 0;
}

// Field order is for the sizeof check in SimPlaylistSettings.mm and its test, 200 bytes since
// linkClick (192 since album colors, 184 since the group pattern, 160 before it): the bools come last. With 8 of them
// one more couldn't hide in padding; the ninth, albumColors, took the struct to 192 and left 7
// bytes of padding after it. So a tenth bool would leave the size as it is and pass the check:
// a new bool needs its diff line and its rows in the tests without the check's help.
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
    long inlineSpacing = simplaylist_config::kDefaultInlineAlbumSpacing;
    // Inset reuses the final spacing row for a short, non-selectable bottom margin.
    bool usesAlbumInset() const { return inlineSpacing == simplaylist_config::kInlineSpacingInset; }
    long albumPaddingRows() const { return inlineSpacing == simplaylist_config::kInlineSpacingInset ? 1 : inlineSpacing; }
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
    // acceptedLinkClick's. Nothing to redraw, but the view holds it.
    long linkClick = simplaylist_config::kDefaultLinkClick;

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
};

// The classes of the fields that differ, 0 if none does.
unsigned diffSettings(const SimPlaylistSettings &a, const SimPlaylistSettings &b);

// The parts GroupLayout.h works from. Include that to use these.
struct GroupSpec;
struct DisplayPolicy;
GroupSpec groupSpec(const SimPlaylistSettings &settings);
DisplayPolicy displayPolicy(const SimPlaylistSettings &settings);

}  // namespace simplaylist
