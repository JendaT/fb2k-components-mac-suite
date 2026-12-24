//
//  SimPlaylistSettingsLoader.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistSettingsLoader.h"
#import "../Core/ConfigHelper.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/DisplayStyleOptions.h"
#include "simplaylist/KindStyle.h"
#include "../Core/CoreNames.h"
#import "../Core/GroupPreset.h"
#import "../Core/GroupPresetStore.h"
#import "../Core/SimPlaylistNotifications.h"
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
        case DisplayStyleKey::LinkedDisplayStyle:
            return simplaylist_config::kLinkedDisplayStyle;
        case DisplayStyleKey::SearchDisplayStyle:
            return simplaylist_config::kSearchDisplayStyle;
        case DisplayStyleKey::RadioDisplayStyle:
            return simplaylist_config::kRadioDisplayStyle;
    }
    return simplaylist_config::kDisplayStyle;
}

}  // namespace

void storeDisplayStyleKeyWrite(const DisplayStyleKeyWrite &write) {
    simplaylist_config::setConfigInt(configKeyFor(write.key), write.value);
}

int64_t loadKindStyle(PlaylistKind kind) {
    const auto read = [](const char *key, int64_t fallback) {
        return acceptedKindStyle(simplaylist_config::getConfigInt(key, fallback), fallback);
    };
    switch (kind) {
        case PlaylistKind::Search:
            return read(simplaylist_config::kSearchDisplayStyle, simplaylist_config::kDefaultSearchDisplayStyle);
        case PlaylistKind::Radio:
            return read(simplaylist_config::kRadioDisplayStyle, simplaylist_config::kDefaultRadioDisplayStyle);
        case PlaylistKind::Linked:
        case PlaylistKind::Main: break;
    }
    return read(simplaylist_config::kLinkedDisplayStyle, simplaylist_config::kDefaultLinkedDisplayStyle);
}

DisplayStyle loadDisplayStyle() {
    return acceptedDisplayStyle(
        simplaylist_config::getConfigInt(simplaylist_config::kDisplayStyle, simplaylist_config::kDefaultDisplayStyle));
}

SearchMode loadSearchMode() {
    return searchModeOf(
        simplaylist_config::getConfigInt(simplaylist_config::kSearchMode, simplaylist_config::kDefaultSearchMode));
}

void storeSearchMode(SearchMode mode) {
    if (mode == loadSearchMode()) return;
    simplaylist_config::setConfigInt(simplaylist_config::kSearchMode, (int64_t)mode);
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
}

bool loadSearchSplitLocal() {
    return simplaylist_config::getConfigBool(simplaylist_config::kSearchSplitLocal,
                                             simplaylist_config::kDefaultSearchSplitLocal != 0);
}

void storeSearchSplitLocal(bool split) {
    if (split == loadSearchSplitLocal()) return;
    simplaylist_config::setConfigBool(simplaylist_config::kSearchSplitLocal, split);
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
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
    s.rowHeight = fb2k_ui::rowHeight(static_cast<fb2k_ui::SizeVariant>(s.displaySize));
    s.headerHeight = groupHeaderHeight(s.rowHeight, s.headerStyle, s.groupHeaderSpacing);
    s.albumArtSize = getConfigInt(kAlbumArtSize, kDefaultAlbumArtSize);
    s.inlineSpacing = getConfigInt(kInlineAlbumSpacing, kDefaultInlineAlbumSpacing);
    if (s.inlineSpacing < 0 || s.inlineSpacing > kInlineSpacingInset) s.inlineSpacing = kDefaultInlineAlbumSpacing;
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
    s.linkClick = acceptedLinkClick(getConfigInt(kLinkClick, kDefaultLinkClick));
    s.albumColors = getConfigBool(kAlbumColors, kDefaultAlbumColors);
    return s;
}

void storeAlbumColors(bool on) {
    simplaylist_config::setConfigBool(simplaylist_config::kAlbumColors, on);
}

}  // namespace simplaylist
