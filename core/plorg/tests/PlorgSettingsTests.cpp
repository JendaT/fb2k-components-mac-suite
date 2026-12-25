//
//  PlorgSettingsTests.cpp
//  foo_plorg
//

#include "common/tests/Check.h"
#include "plorg/PlorgSettings.h"

#include <memory>
#include <string>
#include <utility>
#include <vector>

using namespace jl::plorg;
using namespace jl::plorg::settings;

// Users have these stored: neither a name nor a default may change.
TEST(namesAndDefaults) {
    const std::vector<std::pair<std::string, std::string>> names = {
        {kExpandedFolders, "foo_plorg.expanded_folders"},
        {kNodeFormat, "foo_plorg.node_format"},
        {kSingleClickActivate, "foo_plorg.single_click_activate"},
        {kDoubleClickPlay, "foo_plorg.double_click_play"},
        {kAutoRevealPlaying, "foo_plorg.auto_reveal_playing"},
        {kShowIcons, "foo_plorg.show_icons"},
        {kShowTreeLines, "foo_plorg.show_tree_lines"},
        {kTransparentBackground, "foo_plorg.transparent_background"},
        {kPathEncodedNames, "foo_plorg.path_encoded_names"},
        {kCheckCorruptedOnStartup, "foo_plorg.check_corrupted_on_startup"},
        {kAutoVolumeSync, "foo_plorg.auto_volume_sync"},
        {kAutoRestartAfterVolumeSync, "foo_plorg.auto_restart_after_volume_sync"},
        {kVolumeSelfHeal, "foo_plorg.volume_self_heal"},
        {kMirrorEnabled, "foo_plorg.mirror_enabled"},
        {kMirrorVolumeUUID, "foo_plorg.mirror_volume_uuid"},
        {kMirrorVolumeName, "foo_plorg.mirror_volume_name"},
        {kMirrorSubfolder, "foo_plorg.mirror_subfolder"},
        {kMirrorShareFolder, "foo_plorg.mirror_share_folder"},
        {kTraktorEnabled, "foo_plorg.traktor_enabled"},
        {kTraktorCollection, "foo_plorg.traktor_collection"},
        {kTraktorWrite, "foo_plorg.traktor_write"},
        {kTraktorSuggest, "foo_plorg.traktor_suggest"},
        {kTraktorRules, "foo_plorg.traktor_rules"},
        {kRolesPlaced, "foo_plorg.roles_placed"},
        {kNamesRepaired, "foo_plorg.repair_corrupted_names_v1_done"},
        {kOldTree, "foo_plorg.tree_structure"},
    };
    for (const auto &name : names) CHECK_EQ(name.first, name.second);
    CHECK_EQ(std::string(kDefaultNodeFormat), "%node_name%");
    CHECK(kDefaultDoubleClickPlay && kDefaultAutoRevealPlaying && kDefaultTransparentBackground && kDefaultPathEncodedNames && kDefaultTraktorSuggest);
    CHECK(!kDefaultSingleClickActivate && !kDefaultShowIcons && !kDefaultShowTreeLines && !kDefaultCheckCorruptedOnStartup);
    CHECK(!kDefaultAutoVolumeSync && !kDefaultAutoRestartAfterVolumeSync && !kDefaultVolumeSelfHeal && !kDefaultTraktorEnabled && !kDefaultTraktorWrite);
}

TEST(texts) {
    const std::unique_ptr<jl::SettingsStore> store = jl::makeMemorySettings();
    CHECK_EQ(textSetting(*store, kNodeFormat, kDefaultNodeFormat), "%node_name%");
    store->setString(kNodeFormat, "");
    CHECK_EQ(textSetting(*store, kNodeFormat, kDefaultNodeFormat), "%node_name%");
    store->setString(kNodeFormat, "x\xFF");
    CHECK_EQ(textSetting(*store, kNodeFormat, kDefaultNodeFormat), "%node_name%");
    store->setString(kNodeFormat, "%node_name% \xC5\x99");
    CHECK_EQ(textSetting(*store, kNodeFormat, kDefaultNodeFormat), "%node_name% \xC5\x99");
}

TEST(mirror) {
    const std::unique_ptr<jl::SettingsStore> store = jl::makeMemorySettings();
    CHECK(!mirrorEnabled(*store));
    store->setString(kMirrorVolumeUUID, "11111111-2222-3333-4444-555555555555");
    CHECK(mirrorEnabled(*store));
    store->setInt(kMirrorEnabled, 0);
    CHECK(!mirrorEnabled(*store));
    store->setInt(kMirrorEnabled, 1);
    store->setString(kMirrorVolumeUUID, "");
    CHECK(mirrorEnabled(*store));
}
