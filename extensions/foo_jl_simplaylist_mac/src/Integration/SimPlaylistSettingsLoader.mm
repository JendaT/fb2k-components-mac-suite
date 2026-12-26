//
//  SimPlaylistSettingsLoader.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistSettingsLoader.h"
#include "HostServices.h"
#include "simplaylist/SettingsReader.h"
#include "../Core/CoreNames.h"
#import "../Core/GroupPreset.h"
#import "../Core/GroupPresetStore.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../../../../shared/UIStyles.h"

namespace simplaylist {

namespace {

void postSettingsChanged() {
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
}

}  // namespace

void storeDisplayStyleKeyWrite(const DisplayStyleKeyWrite &write) {
    jl::simplaylist::storeDisplayStyleKeyWrite(hostSettings(), write);
}

int64_t loadKindStyle(PlaylistKind kind) {
    return readKindStyle(hostSettings(), kind);
}

DisplayStyle loadDisplayStyle() {
    return readDisplayStyle(hostSettings());
}

SearchMode loadSearchMode() {
    return readSearchMode(hostSettings());
}

void storeSearchMode(SearchMode mode) {
    if (jl::simplaylist::storeSearchMode(hostSettings(), mode)) postSettingsChanged();
}

bool loadSearchSplitLocal() {
    return readSearchSplitLocal(hostSettings());
}

void storeSearchSplitLocal(bool split) {
    if (jl::simplaylist::storeSearchSplitLocal(hostSettings(), split)) postSettingsChanged();
}

double loadGroupColumnWidth() {
    return readGroupColumnWidth(hostSettings());
}

void saveAlbumArtSize(long size, double baseColumnWidth) {
    storeAlbumArtSize(hostSettings(), size, baseColumnWidth);
}

GroupingPatterns activeGroupingPatterns() {
    // The list and the index go through the Store, and the index is clamped here rather
    // than trusted: an out-of-range value would otherwise mean no preset and no grouping.
    NSArray<GroupPreset *> *presets = [GroupPreset defaultPresets];
    NSInteger index = [GroupPreset defaultActivePresetIndex];
    if (index < 0 || index >= (NSInteger)presets.count) index = 0;
    GroupPreset *active = index < (NSInteger)presets.count ? presets[index] : nil;
    GroupingPatterns patterns;
    patterns.header = active.headerPattern.UTF8String ?: "";
    patterns.subgroup = active.subgroupPattern.UTF8String ?: "";
    patterns.group = active.effectiveGroupingPattern.UTF8String ?: "";
    return patterns;
}

SimPlaylistSettings loadSettings() {
    return readSettings(hostSettings(), activeGroupingPatterns(), [](int64_t displaySize) {
        return (double)fb2k_ui::rowHeight(static_cast<fb2k_ui::SizeVariant>(displaySize));
    });
}

void storeAlbumColors(bool on) {
    jl::simplaylist::storeAlbumColors(hostSettings(), on);
}

}  // namespace simplaylist
