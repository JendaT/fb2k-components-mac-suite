//
//  ConfigHelper.h
//  foo_plorg_mac
//
//  Helper for accessing fb2k::configStore API for persistent configuration
//

#pragma once

#include "../fb2k_sdk.h"
#import <Foundation/Foundation.h>

namespace plorg_config {

// Config key prefix for our component
static const char* const kConfigPrefix = "foo_plorg.";

// Config keys (stored in configStore)
static const char* const kExpandedFolders = "expanded_folders";      // JSON array of paths
static const char* const kNodeFormat = "node_format";                // Title format pattern

// File-based config
static const char* const kTreeFileName = "foo_plorg.yaml";           // Tree structure file
static const char* const kSingleClickActivate = "single_click_activate";
static const char* const kDoubleClickPlay = "double_click_play";
static const char* const kAutoRevealPlaying = "auto_reveal_playing";
static const char* const kShowIcons = "show_icons";
static const char* const kShowTreeLines = "show_tree_lines";           // Show tree connection lines
static const char* const kTransparentBackground = "transparent_background"; // Glass effect background
static const char* const kPathEncodedNames = "path_encoded_names";     // Encode folder path in foobar2000 playlist names
static const char* const kCheckCorruptedOnStartup = "check_corrupted_on_startup"; // Check for corrupted playlists on startup
static const char* const kAutoVolumeSync = "auto_volume_sync";                   // Auto-repair volume UUIDs on startup (network drives)
static const char* const kAutoRestartAfterVolumeSync = "auto_restart_after_volume_sync"; // Prompt for restart after a UUID repair (opt-in)
static const char* const kVolumeSelfHeal = "volume_self_heal";                   // Self-register mounted volumes that have no working bookmark

// Mirror SSD (%plorg_mirror_status%). Setup, not taste: "Reset to Defaults"
// leaves these alone. The strings default to "" (feature off).
static const char* const kMirrorEnabled = "mirror_enabled";            // int: 1 on, 0 off; absent: see mirrorEnabled()
static const char* const kMirrorVolumeUUID = "mirror_volume_uuid";     // DiskArbitration volume UUID, uppercase
static const char* const kMirrorVolumeName = "mirror_volume_name";     // last seen volume name, for display
static const char* const kMirrorSubfolder = "mirror_subfolder";        // folder on the SSD, relative; "" = disk root
static const char* const kMirrorShareFolder = "mirror_share_folder";   // folder foobar2000's share paths start with

// Playlist links with Traktor. Setup, not taste, like Mirror SSD.
static const char* const kTraktorEnabled = "traktor_enabled";          // off: nothing runs, nothing is read
static const char* const kTraktorCollection = "traktor_collection";    // path of collection.nml; "" = found automatically
static const char* const kTraktorWrite = "traktor_write";              // plorg may change the collection
static const char* const kTraktorSuggest = "traktor_suggest";          // open the review when Traktor was closed
static const char* const kTraktorRules = "traktor_rules";              // JSON, see rulesToJSON(); "" = suggested ones

// SimPlaylist's Browser and Now Playing (PlorgPlaylistRoles): GUIDs, space-separated, of the playlists plorg has put
// at the top of the tree once. A playlist on the list stays where the user puts it.
static const char* const kRolesPlaced = "roles_placed";

// Default values.
//
// The Network Volumes group defaults to OFF: automatic volume-UUID repair
// rewrites playlist files and migrates foobar2000's metadata cache, which is
// the right trade for someone whose library lives on an SMB share that
// remounts, and unnecessary machinery for everyone else. Opt in from
// Preferences > Playlist Organizer > Network Volumes.
static const char* const kDefaultNodeFormat = "%node_name%";
static const bool kDefaultSingleClickActivate = false;
static const bool kDefaultDoubleClickPlay = true;
static const bool kDefaultAutoRevealPlaying = true;
static const bool kDefaultShowIcons = false;
static const bool kDefaultShowTreeLines = false;
static const bool kDefaultTransparentBackground = true;
static const bool kDefaultPathEncodedNames = true;
static const bool kDefaultCheckCorruptedOnStartup = false;
static const bool kDefaultAutoVolumeSync = false;
static const bool kDefaultAutoRestartAfterVolumeSync = false;
static const bool kDefaultVolumeSelfHeal = false;
static const bool kDefaultTraktorEnabled = false;
static const bool kDefaultTraktorWrite = false;
static const bool kDefaultTraktorSuggest = true;

// Integer config
inline int64_t getConfigInt(const char* key, int64_t defaultVal) {
    try {
        auto store = fb2k::configStore::get();
        pfc::string8 fullKey;
        fullKey << kConfigPrefix << key;
        return store->getConfigInt(fullKey.c_str(), defaultVal);
    } catch (...) {
        FB2K_console_formatter() << "[Plorg] getConfigInt exception for key: " << key;
        return defaultVal;
    }
}

inline void setConfigInt(const char* key, int64_t value) {
    try {
        auto store = fb2k::configStore::get();
        pfc::string8 fullKey;
        fullKey << kConfigPrefix << key;
        store->setConfigInt(fullKey.c_str(), value);
    } catch (...) {
        FB2K_console_formatter() << "[Plorg] setConfigInt exception for key: " << key;
    }
}

// Boolean config
inline bool getConfigBool(const char* key, bool defaultVal) {
    return getConfigInt(key, defaultVal ? 1 : 0) != 0;
}

inline void setConfigBool(const char* key, bool value) {
    setConfigInt(key, value ? 1 : 0);
}

// String config
inline NSString* getConfigString(const char* key, const char* defaultVal) {
    try {
        auto store = fb2k::configStore::get();
        pfc::string8 fullKey;
        fullKey << kConfigPrefix << key;

        fb2k::stringRef value = store->getConfigString(fullKey.c_str());
        if (value.is_valid() && value->length() > 0) {
            NSString *result = [NSString stringWithUTF8String:value->c_str()];
            if (result) {
                return result;
            }
        }
        return defaultVal ? [NSString stringWithUTF8String:defaultVal] : @"";
    } catch (...) {
        FB2K_console_formatter() << "[Plorg] getConfigString exception for key: " << key;
        return defaultVal ? [NSString stringWithUTF8String:defaultVal] : @"";
    }
}

inline void setConfigString(const char* key, NSString* value) {
    try {
        auto store = fb2k::configStore::get();
        pfc::string8 fullKey;
        fullKey << kConfigPrefix << key;
        store->setConfigString(fullKey.c_str(), value ? [value UTF8String] : "");
    } catch (...) {
        FB2K_console_formatter() << "[Plorg] setConfigString exception for key: " << key;
    }
}

// The Mirror SSD checkbox. Unset (a setup from before the checkbox) counts
// as on when an SSD is saved; the service's start writes that value once,
// so later picking "None" in the SSD popup does not untick it.
inline bool mirrorEnabled() {
    const int64_t stored = getConfigInt(kMirrorEnabled, -1);
    if (stored < 0) return getConfigString(kMirrorVolumeUUID, "").length > 0;
    return stored != 0;
}

// File-based config helpers
inline NSString* getConfigFilePath() {
    // Store in ~/Library/foobar2000-v2/foo_plorg.yaml
    NSString *homeDir = NSHomeDirectory();
    NSString *configDir = [homeDir stringByAppendingPathComponent:@"Library/foobar2000-v2"];

    // Ensure directory exists
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:configDir]) {
        [fm createDirectoryAtPath:configDir withIntermediateDirectories:YES attributes:nil error:nil];
    }

    return [configDir stringByAppendingPathComponent:@(kTreeFileName)];
}

inline NSString* loadTreeFromFile() {
    return [NSString stringWithContentsOfFile:getConfigFilePath()
                                     encoding:NSUTF8StringEncoding
                                        error:NULL];
}

inline BOOL saveTreeToFile(NSString* yaml) {
    NSString *path = getConfigFilePath();
    NSError *error = nil;
    BOOL success = [yaml writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error];
    if (!success) {
        FB2K_console_formatter() << "[Plorg] Failed to save tree file: " << [[error localizedDescription] UTF8String];
    }
    return success;
}

} // namespace plorg_config
