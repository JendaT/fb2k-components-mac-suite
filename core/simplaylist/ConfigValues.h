//
//  ConfigValues.h
//  foo_simplaylist_mac
//
//  The config through a SettingsStore, by the keys as ConfigKeys.h has them, without their prefix.
//

#pragma once

#include "ConfigKeys.h"
#include "common/Settings.h"

JL_COMPONENT_BEGIN(simplaylist)
namespace simplaylist_config {

inline int64_t readInt(SettingsStore &store, const char *key, int64_t fallback) {
    return store.getInt(getFullKey(key), fallback);
}

inline bool readBool(SettingsStore &store, const char *key, bool fallback) {
    return store.getBool(getFullKey(key), fallback);
}

// A stored empty string reads as a missing one.
inline std::string readString(SettingsStore &store, const char *key, const char *fallback) {
    std::string value = store.getString(getFullKey(key), "");
    return value.empty() ? std::string(fallback) : value;
}

inline void writeInt(SettingsStore &store, const char *key, int64_t value) { store.setInt(getFullKey(key), value); }
inline void writeBool(SettingsStore &store, const char *key, bool value) { store.setBool(getFullKey(key), value); }

}  // namespace simplaylist_config
JL_COMPONENT_END
