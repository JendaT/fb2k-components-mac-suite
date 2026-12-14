//
//  SimPlaylistSettings.mm
//  foo_simplaylist_mac
//

#include "SimPlaylistSettings.h"

#import "GroupLayout.h"

namespace simplaylist {

GroupSpec groupSpec(const SimPlaylistSettings &settings) {
    GroupSpec spec;
    spec.headerPattern = settings.headerPattern;
    spec.subgroupPattern = settings.subgroupPattern;
    spec.showFirstSubgroup = settings.showFirstSubgroup;
    spec.groupPattern = settings.groupPattern;
    return spec;
}

DisplayPolicy displayPolicy(const SimPlaylistSettings &settings) {
    DisplayPolicy policy;
    policy.hideSingleSubgroup = settings.hideSingleSubgroup;
    policy.albumArtSize = settings.albumArtSize;
    policy.rowHeight = settings.rowHeight;
    policy.headerStyle = settings.headerStyle;
    policy.inlineSpacingRows = settings.inlineSpacingRows;
    policy.displayStyle = settings.displayStyle;
    return policy;
}

unsigned diffSettings(const SimPlaylistSettings &a, const SimPlaylistSettings &b) {
    // Fails on a new field, whose diff line would otherwise be easy to forget: give it a
    // class here and a row in Tests/SimPlaylistSettingsTests.mm, then update the number.
    static_assert(sizeof(SimPlaylistSettings) == 192 + sizeof(AppearanceOverrides),
                  "A settings field changed: see the comment above");

    unsigned classes = 0;
    if (a.headerPattern != b.headerPattern ||
        a.subgroupPattern != b.subgroupPattern ||
        a.groupPattern != b.groupPattern ||
        a.showFirstSubgroup != b.showFirstSubgroup) {
        classes |= kGrouping;
    }
    if (a.hideSingleSubgroup != b.hideSingleSubgroup ||
        a.rowHeight != b.rowHeight ||
        a.albumArtSize != b.albumArtSize ||
        a.headerHeight != b.headerHeight ||
        a.headerStyle != b.headerStyle ||
        a.inlineSpacingRows != b.inlineSpacingRows ||
        a.displayStyle != b.displayStyle ||
        a.rowsGroupHeaders != b.rowsGroupHeaders ||
        a.gridTileSize != b.gridTileSize) {
        classes |= kLayout;
    }
    if (a.nowPlayingShading != b.nowPlayingShading ||
        a.dimParentheses != b.dimParentheses ||
        a.showGroupDuration != b.showGroupDuration ||
        a.glass != b.glass ||
        a.debugRendering != b.debugRendering ||
        a.dragToFinderMove != b.dragToFinderMove ||
        a.albumColors != b.albumColors ||
        a.rowsShowRating != b.rowsShowRating ||
        a.queueStyle != b.queueStyle ||
        a.displaySize != b.displaySize ||
        a.groupHeaderSpacing != b.groupHeaderSpacing ||
        a.headerBarSize != b.headerBarSize ||
        a.accentMode != b.accentMode ||
        a.appearance != b.appearance) {
        classes |= kAppearance;
    }
    return classes;
}

}  // namespace simplaylist
