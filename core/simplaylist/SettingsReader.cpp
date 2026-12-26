//
//  SettingsReader.cpp
//  foo_simplaylist_mac
//

#include "SettingsReader.h"

#include "ConfigDefaults.h"
#include "ConfigValues.h"

#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

using namespace simplaylist_config;

SimPlaylistSettings readSettings(SettingsStore &store, GroupingPatterns patterns,
                                 const std::function<double(int64_t displaySize)> &rowHeightOf) {
    SimPlaylistSettings s;
    s.headerPattern = std::move(patterns.header);
    s.subgroupPattern = std::move(patterns.subgroup);
    s.groupPattern = std::move(patterns.group);
    s.showFirstSubgroup = readBool(store, kShowFirstSubgroupHeader, kDefaultShowFirstSubgroupHeader);

    s.displaySize = readInt(store, kDisplaySize, kDefaultDisplaySize);
    s.groupHeaderSpacing = readInt(store, kGroupHeaderSpacing, kDefaultGroupHeaderSpacing);
    s.headerStyle = readInt(store, kHeaderDisplayStyle, kDefaultHeaderDisplayStyle);
    s.rowHeight = rowHeightOf(s.displaySize);
    s.headerHeight = groupHeaderHeight(s.rowHeight, s.headerStyle, s.groupHeaderSpacing);
    s.albumArtSize = readInt(store, kAlbumArtSize, kDefaultAlbumArtSize);
    s.inlineSpacing = readInt(store, kInlineAlbumSpacing, kDefaultInlineAlbumSpacing);
    if (s.inlineSpacing < 0 || s.inlineSpacing > kInlineSpacingInset) s.inlineSpacing = kDefaultInlineAlbumSpacing;
    s.hideSingleSubgroup = readBool(store, kHideSingleSubgroup, kDefaultHideSingleSubgroup);
    // A style this build can't draw reads as List, and the options clamp (DisplayStyle.h).
    s.displayStyle = acceptedDisplayStyle(readInt(store, kDisplayStyle, kDefaultDisplayStyle));
    s.rowsGroupHeaders = acceptedRowsGroupHeaders(readInt(store, kRowsGroupHeaders, kDefaultRowsGroupHeaders));
    s.gridTileSize = acceptedGridTileSize(readInt(store, kGridTileSize, kDefaultGridTileSize));

    s.queueStyle = readInt(store, kQueueDisplayStyle, kDefaultQueueDisplayStyle);
    s.headerBarSize = readInt(store, kColumnHeaderSize, kDefaultColumnHeaderSize);
    s.accentMode = readInt(store, kHeaderAccentColor, kDefaultHeaderAccentColor);
    s.nowPlayingShading = readBool(store, kNowPlayingShading, kDefaultNowPlayingShading);
    s.dimParentheses = readBool(store, kDimParentheses, kDefaultDimParentheses);
    s.showGroupDuration = readBool(store, kShowGroupDuration, kDefaultShowGroupDuration);
    s.glass = readBool(store, kGlassBackground, kDefaultGlassBackground);
    s.debugRendering = readBool(store, kDebugRendering, kDefaultDebugRendering);
    s.dragToFinderMove = readBool(store, kDragToFinderMove, kDefaultDragToFinderMove);
    s.linkClick = acceptedLinkClick(readInt(store, kLinkClick, kDefaultLinkClick));
    s.albumColors = readBool(store, kAlbumColors, kDefaultAlbumColors);
    return s;
}

const char *configKeyOf(DisplayStyleKey key) {
    switch (key) {
        case DisplayStyleKey::DisplayStyle:
            return kDisplayStyle;
        case DisplayStyleKey::HeaderStyle:
            return kHeaderDisplayStyle;
        case DisplayStyleKey::RowsGroupHeaders:
            return kRowsGroupHeaders;
        case DisplayStyleKey::GridTileSize:
            return kGridTileSize;
        case DisplayStyleKey::LinkedDisplayStyle:
            return kLinkedDisplayStyle;
        case DisplayStyleKey::SearchDisplayStyle:
            return kSearchDisplayStyle;
        case DisplayStyleKey::RadioDisplayStyle:
            return kRadioDisplayStyle;
    }
    return kDisplayStyle;
}

void storeDisplayStyleKeyWrite(SettingsStore &store, const DisplayStyleKeyWrite &write) {
    writeInt(store, configKeyOf(write.key), write.value);
}

DisplayStyle readDisplayStyle(SettingsStore &store) {
    return acceptedDisplayStyle(readInt(store, kDisplayStyle, kDefaultDisplayStyle));
}

int64_t readKindStyle(SettingsStore &store, PlaylistKind kind) {
    const auto read = [&store](const char *key, int64_t fallback) {
        return acceptedKindStyle(readInt(store, key, fallback), fallback);
    };
    switch (kind) {
        case PlaylistKind::Search: return read(kSearchDisplayStyle, kDefaultSearchDisplayStyle);
        case PlaylistKind::Radio: return read(kRadioDisplayStyle, kDefaultRadioDisplayStyle);
        case PlaylistKind::Linked:
        case PlaylistKind::Main: break;
    }
    return read(kLinkedDisplayStyle, kDefaultLinkedDisplayStyle);
}

SearchMode readSearchMode(SettingsStore &store) {
    return searchModeOf(readInt(store, kSearchMode, kDefaultSearchMode));
}

bool storeSearchMode(SettingsStore &store, SearchMode mode) {
    if (mode == readSearchMode(store)) return false;
    writeInt(store, kSearchMode, (int64_t)mode);
    return true;
}

bool readSearchSplitLocal(SettingsStore &store) {
    return readBool(store, kSearchSplitLocal, kDefaultSearchSplitLocal != 0);
}

bool storeSearchSplitLocal(SettingsStore &store, bool split) {
    if (split == readSearchSplitLocal(store)) return false;
    writeBool(store, kSearchSplitLocal, split);
    return true;
}

double readGroupColumnWidth(SettingsStore &store) {
    return (double)readInt(store, kGroupColumnWidth, kDefaultGroupColumnWidth);
}

void storeGroupColumnWidth(SettingsStore &store, double width) {
    writeInt(store, kGroupColumnWidth, (int64_t)width);
}

void storeAlbumArtSize(SettingsStore &store, int64_t size, double baseColumnWidth) {
    writeInt(store, kAlbumArtSize, size);
    const double width = groupColumnWidthFittingArt(baseColumnWidth, (double)size);
    if (width != readGroupColumnWidth(store)) writeInt(store, kGroupColumnWidth, (int64_t)width);
}

void storeAlbumColors(SettingsStore &store, bool on) {
    writeBool(store, kAlbumColors, on);
}

bool readKeepPlayingPlaylist(SettingsStore &store) {
    return readBool(store, kKeepPlayingPlaylist, kDefaultKeepPlayingPlaylist);
}

bool readSortLibrarySelection(SettingsStore &store) {
    return readBool(store, kSortLibrarySelection, kDefaultSortLibrarySelection);
}

std::string readLibrarySelectionSortPattern(SettingsStore &store) {
    return readString(store, kLibrarySelectionSortPattern, kDefaultLibrarySelectionSortPattern);
}

int64_t readFinderOpenBehavior(SettingsStore &store) {
    return readInt(store, kFinderOpenBehavior, kDefaultFinderOpenBehavior);
}

std::string readFinderOpenTarget(SettingsStore &store) {
    return readString(store, kFinderOpenTargetPlaylist, kDefaultFinderOpenTargetPlaylist);
}

JL_COMPONENT_END
