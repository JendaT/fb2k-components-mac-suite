//
//  SimPlaylistSettingsLoader.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistSettingsLoader.h"
#import "../Core/ConfigHelper.h"
#include "../Core/DisplayStyle.h"
#include "../Core/DisplayStyleOptions.h"
#import "../Core/GroupPreset.h"
#import "../Core/GroupPresetStore.h"
#import "../../../../shared/UIStyles.h"

namespace simplaylist {

namespace {

// The config key of a display style key write.
const char *configKeyFor(DisplayStyleKey key) {
    switch (key) {
        case DisplayStyleKey::DisplayStyle:
            return simplaylist_config::kDisplayStyle;
        case DisplayStyleKey::HeaderStyle:
            return simplaylist_config::kHeaderDisplayStyle;
        case DisplayStyleKey::RowsGroupHeaders:
            return simplaylist_config::kRowsGroupHeaders;
        case DisplayStyleKey::GridTileSize:
            return simplaylist_config::kGridTileSize;
    }
    return simplaylist_config::kDisplayStyle;
}

}  // namespace

void storeDisplayStyleKeyWrite(const DisplayStyleKeyWrite &write) {
    simplaylist_config::setConfigInt(configKeyFor(write.key), write.value);
}

double loadGroupColumnWidth() {
    return simplaylist_config::getConfigInt(simplaylist_config::kGroupColumnWidth,
                                            simplaylist_config::kDefaultGroupColumnWidth);
}

void saveAlbumArtSize(long size, double baseColumnWidth) {
    simplaylist_config::setConfigInt(simplaylist_config::kAlbumArtSize, size);
    const double width = groupColumnWidthFittingArt(baseColumnWidth, (double)size);
    if (width != loadGroupColumnWidth()) {
        simplaylist_config::setConfigInt(simplaylist_config::kGroupColumnWidth, (int64_t)width);
    }
}

AppearanceOverrides loadAppearanceOverrides() {
    using namespace simplaylist_config;
    AppearanceOverrides a;
    for (int i = 0; i < kColorRoleCount; i++) {
        // Stored as a 32-bit pattern in an int64; an alpha of 0 is "not set".
        const uint32_t light = (uint32_t)getConfigInt(kAppearanceColorLight[i], 0);
        const uint32_t dark = (uint32_t)getConfigInt(kAppearanceColorDark[i], 0);
        a.light[i] = colorIsSet(light) ? light : 0;
        a.dark[i] = colorIsSet(dark) ? dark : 0;
    }
    for (int i = 0; i < kFontRoleCount; i++) {
        a.fontSize[i] = clampedFontSize((FontRole)i, getConfigInt(kAppearanceFontSize[i], kFontSizeAutomatic));
    }
    a.colorMode = clampedColorMode(getConfigInt(kAppearanceColorMode, kColorModeSystem));
    return a;
}

SimPlaylistSettings loadSettings() {
    using namespace simplaylist_config;
    SimPlaylistSettings s;

    // The list and the index go through the Store, and the index is clamped here rather
    // than trusted: an out-of-range value would otherwise mean no preset and no grouping.
    NSArray<GroupPreset *> *presets = [GroupPreset defaultPresets];
    NSInteger index = [GroupPreset defaultActivePresetIndex];
    if (index < 0 || index >= (NSInteger)presets.count) index = 0;
    GroupPreset *active = index < (NSInteger)presets.count ? presets[index] : nil;
    s.headerPattern = active.headerPattern.UTF8String ?: "";
    s.subgroupPattern = active.subgroupPattern.UTF8String ?: "";
    s.groupPattern = active.effectiveGroupingPattern.UTF8String ?: "";
    s.showFirstSubgroup = getConfigBool(kShowFirstSubgroupHeader, kDefaultShowFirstSubgroupHeader);

    s.displaySize = getConfigInt(kDisplaySize, kDefaultDisplaySize);
    s.groupHeaderSpacing = getConfigInt(kGroupHeaderSpacing, kDefaultGroupHeaderSpacing);
    s.headerStyle = getConfigInt(kHeaderDisplayStyle, kDefaultHeaderDisplayStyle);
    s.appearance = loadAppearanceOverrides();
    // A font larger than the display size's gives its row more height, so it isn't cut: the track text's, the
    // details' (a track row holds both) and the subgroup header's, whose rows are as tall as a track's.
    s.rowHeight = rowHeightForFont(
        rowHeightForFont(rowHeightForFont(fb2k_ui::rowHeight(static_cast<fb2k_ui::SizeVariant>(s.displaySize)),
                                          s.appearance.font(FontRole::TrackText)),
                         s.appearance.font(FontRole::Details)),
        s.appearance.font(FontRole::SubgroupHeader));
    s.headerHeight = groupHeaderHeight(s.rowHeight, s.headerStyle, s.groupHeaderSpacing);
    // The album header's own font, likewise. The Inline header is a plain row of rowHeight, which its font doesn't change.
    if (s.headerStyle != 2) {
        s.headerHeight = rowHeightForFont(s.headerHeight, s.appearance.font(FontRole::AlbumHeader));
    }
    s.albumArtSize = getConfigInt(kAlbumArtSize, kDefaultAlbumArtSize);
    s.inlineSpacingRows = getConfigInt(kInlineAlbumSpacing, kDefaultInlineAlbumSpacing);
    s.hideSingleSubgroup = getConfigBool(kHideSingleSubgroup, kDefaultHideSingleSubgroup);
    // A style this build can't draw reads as List, and the options clamp (DisplayStyle.h).
    s.displayStyle = acceptedDisplayStyle(getConfigInt(kDisplayStyle, kDefaultDisplayStyle));
    s.rowsGroupHeaders = acceptedRowsGroupHeaders(getConfigInt(kRowsGroupHeaders, kDefaultRowsGroupHeaders));
    s.gridTileSize = acceptedGridTileSize(getConfigInt(kGridTileSize, kDefaultGridTileSize));

    s.queueStyle = getConfigInt(kQueueDisplayStyle, kDefaultQueueDisplayStyle);
    s.headerBarSize = getConfigInt(kColumnHeaderSize, kDefaultColumnHeaderSize);
    s.accentMode = getConfigInt(kHeaderAccentColor, kDefaultHeaderAccentColor);
    s.nowPlayingShading = getConfigBool(kNowPlayingShading, kDefaultNowPlayingShading);
    s.dimParentheses = getConfigBool(kDimParentheses, kDefaultDimParentheses);
    s.showGroupDuration = getConfigBool(kShowGroupDuration, kDefaultShowGroupDuration);
    s.glass = getConfigBool(kGlassBackground, kDefaultGlassBackground);
    s.debugRendering = getConfigBool(kDebugRendering, kDefaultDebugRendering);
    s.dragToFinderMove = getConfigBool(kDragToFinderMove, kDefaultDragToFinderMove);
    s.albumColors = getConfigBool(kAlbumColors, kDefaultAlbumColors);
    s.rowsShowRating = getConfigBool(kRowsShowRating, kDefaultRowsShowRating);
    return s;
}

void storeAlbumColors(bool on) {
    simplaylist_config::setConfigBool(simplaylist_config::kAlbumColors, on);
}

}  // namespace simplaylist
