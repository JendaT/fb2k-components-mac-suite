//
//  ConfigHelper.h
//  foo_plorg_mac
//
//  The settings of core/plorg/PlorgSettings.h in foobar2000's store, and the
//  file with the tree.
//

#pragma once

#include "../fb2k_sdk.h"
#include "fb2k/SdkServices.h"
#include "plorg/PlorgSettings.h"
#import <Foundation/Foundation.h>

namespace plorg_config {

// The stored names and the defaults.
using namespace jl::plorg::settings;

// Never destroyed: read from background queues, also while foobar2000 quits.
JL_HIDDEN inline const std::shared_ptr<jl::SettingsStore> &sharedSettings() {
    static const auto &store = *new std::shared_ptr<jl::SettingsStore>(jl::fb2kx::makeSettingsStore());
    return store;
}
JL_HIDDEN inline jl::SettingsStore &settingsStore() {
    return *sharedSettings();
}

// Integer config
inline int64_t getConfigInt(const char* key, int64_t defaultVal) {
    return settingsStore().getInt(key, defaultVal);
}

inline void setConfigInt(const char* key, int64_t value) {
    settingsStore().setInt(key, value);
}

// Boolean config
inline bool getConfigBool(const char* key, bool defaultVal) {
    return settingsStore().getBool(key, defaultVal);
}

inline void setConfigBool(const char* key, bool value) {
    settingsStore().setBool(key, value);
}

// String config; an empty one counts as not stored
inline NSString* getConfigString(const char* key, const char* defaultVal) {
    return @(jl::plorg::textSetting(settingsStore(), key, defaultVal ? defaultVal : "").c_str()) ?: @"";
}

inline void setConfigString(const char* key, NSString* value) {
    settingsStore().setString(key, value.UTF8String ?: "");
}

// The Mirror SSD checkbox, see core/plorg/PlorgSettings.h.
inline bool mirrorEnabled() {
    return jl::plorg::mirrorEnabled(settingsStore());
}

// Tree structure file
static const char* const kTreeFileName = "foo_plorg.yaml";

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
