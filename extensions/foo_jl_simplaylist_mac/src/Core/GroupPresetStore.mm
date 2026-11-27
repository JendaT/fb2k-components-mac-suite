//
//  GroupPresetStore.mm
//  foo_simplaylist_mac
//

#import "GroupPresetStore.h"
#import "ConfigHelper.h"

// A document that can't be read in full goes aside before anything may replace it, once: the first
// copy stays. True if it's safe to replace now.
static bool copyPresetsAsideIfDamaged(const std::string &stored) {
    if ([GroupPreset isWholePresetsJSON:[NSString stringWithUTF8String:stored.c_str()]]) return true;

    std::string copy;
    const simplaylist_config::ConfigRead read = simplaylist_config::readConfigString(simplaylist_config::kGroupPresetsCorrupt, copy);
    if (read == simplaylist_config::ConfigRead::Value) return true;
    if (read == simplaylist_config::ConfigRead::Unreadable) return false;

    if (!simplaylist_config::setConfigStringChecked(simplaylist_config::kGroupPresetsCorrupt, stored.c_str())) return false;
    if (simplaylist_config::readConfigString(simplaylist_config::kGroupPresetsCorrupt, copy) != simplaylist_config::ConfigRead::Value ||
        copy != stored) {
        return false;
    }
    FB2K_console_formatter() << "[SimPlaylist] Group presets couldn't be read in full. Copied to "
                             << simplaylist_config::kGroupPresetsCorrupt;
    return true;
}

@implementation GroupPreset (Store)

+ (NSArray<GroupPreset *> *)defaultPresets {
    // First try to load from saved config
    std::string savedJSON = simplaylist_config::getConfigString(
        simplaylist_config::kGroupPresets, "");

    if (!savedJSON.empty()) {
        // Once a launch: this runs at every settings load. A save checks again.
        static bool checked = false;
        if (!checked) {
            checked = true;
            copyPresetsAsideIfDamaged(savedJSON);
        }

        NSString *jsonString = [NSString stringWithUTF8String:savedJSON.c_str()];
        NSArray<GroupPreset *> *presets = [self presetsFromJSON:jsonString];
        if (presets.count > 0) {
            return presets;
        }
    }

    // Fall back to hardcoded default JSON
    const char* jsonCStr = simplaylist_config::getDefaultGroupPresetsJSON();
    NSString *jsonString = [NSString stringWithUTF8String:jsonCStr];

    NSArray<GroupPreset *> *presets = [self presetsFromJSON:jsonString];
    if (presets.count > 0) {
        return presets;
    }

    // Final fallback: create basic preset
    GroupPreset *basic = [GroupPreset presetWithName:@"Album"];
    basic.sortingPattern = @"%path_sort%";
    basic.headerPattern = @"[$if2(%album artist%,%artist%) - ]['['%date%']' ][%album%]";
    basic.groupColumnPattern = @"[%album%]";
    basic.groupColumnDisplayType = GroupDisplayTypeFront;
    basic.subgroups = @[
        [SubgroupDefinition subgroupWithPattern:@"[Disc %discnumber%]" displayType:GroupDisplayTypeText]
    ];

    return @[basic];
}

+ (NSInteger)defaultActivePresetIndex {
    std::string savedJSON = simplaylist_config::getConfigString(
        simplaylist_config::kGroupPresets, "");
    if (savedJSON.empty()) return 0;
    // nil on invalid UTF-8 in a corrupt store; activeIndexFromJSON: guards it.
    NSString *jsonString = [NSString stringWithUTF8String:savedJSON.c_str()];
    return [self activeIndexFromJSON:jsonString];
}

+ (BOOL)savePresets:(NSArray<GroupPreset *> *)presets activeIndex:(NSInteger)index {
    std::string stored;
    const simplaylist_config::ConfigRead read = simplaylist_config::readConfigString(simplaylist_config::kGroupPresets, stored);
    if (read == simplaylist_config::ConfigRead::Unreadable) return NO;
    if (read == simplaylist_config::ConfigRead::Value && !copyPresetsAsideIfDamaged(stored)) return NO;

    NSString *storedJSON = read == simplaylist_config::ConfigRead::Value ? [NSString stringWithUTF8String:stored.c_str()] : nil;
    NSString *json = [self presetsToJSON:presets activeIndex:index overJSON:storedJSON];
    // nil on a serialization failure: writing anything here would replace the
    // user's presets, and an empty string is the config store's delete idiom.
    if (!json) return NO;
    return simplaylist_config::setConfigStringChecked(simplaylist_config::kGroupPresets, json.UTF8String);
}

+ (GroupPresetAddition)addAlbumArtistPresetOnce {
    GroupPreset *albumArtist = nil;
    NSString *defaults = [NSString stringWithUTF8String:simplaylist_config::getDefaultGroupPresetsJSON()];
    for (GroupPreset *preset in [self presetsFromJSON:defaults]) {
        if ([preset.name isEqualToString:GroupPresetAlbumArtistName]) albumArtist = preset;
    }
    if (!albumArtist) return GroupPresetAdditionStopped;

    GroupPresetAdditionIO io;
    io.added = [] { return simplaylist_config::getConfigInt(simplaylist_config::kAlbumArtistPresetAdded, 0) != 0; };
    io.readStored = [](std::string &json) {
        return simplaylist_config::readConfigString(simplaylist_config::kGroupPresets, json);
    };
    io.save = [](NSArray<GroupPreset *> *presets, NSInteger index) {
        return (bool)[GroupPreset savePresets:presets activeIndex:index];
    };
    io.markAdded = [] {
        return simplaylist_config::setConfigIntConfirmed(simplaylist_config::kAlbumArtistPresetAdded, 1);
    };
    const GroupPresetAddition outcome = addGroupPresetOnce(albumArtist, io);
    if (outcome == GroupPresetAdditionAppended) {
        FB2K_console_formatter() << "[SimPlaylist] Added the group preset \"" << GroupPresetAlbumArtistName.UTF8String
                                 << "\" to Preferences";
    }
    return outcome;
}

@end
