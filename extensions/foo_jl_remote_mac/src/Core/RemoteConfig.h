//
//  RemoteConfig.h
//  foo_jl_remote_mac
//
//  Preferences page GUID, and the settings of remote/RemoteSettings.h in fb2k::configStore
//  (cfg_var does not persist on macOS v2).
//

#pragma once

#include "../fb2k_sdk.h"
#include "common/Codec.h"
#include "remote/RemoteSettings.h"

#include <string>

namespace remote_config {

// Preferences page GUID
static const GUID guid_preferences_page = {
    0x5E0C7A41, 0x93B2, 0x4D6F,
    {0xA1, 0x8E, 0x27, 0xC4, 0x5B, 0x90, 0x3D, 0x16}
};

// --- configStore accessors, by full key ---
inline int64_t getConfigInt(const char* key, int64_t defaultVal) {
    try {
        return fb2k::configStore::get()->getConfigInt(key, defaultVal);
    } catch (...) {
        return defaultVal;
    }
}

inline void setConfigInt(const char* key, int64_t value) {
    try {
        fb2k::configStore::get()->setConfigInt(key, value);
    } catch (...) {
    }
}

inline std::string getConfigString(const char* key, const char* defaultVal) {
    try {
        fb2k::stringRef value = fb2k::configStore::get()->getConfigString(key, defaultVal);
        return value.is_valid() ? std::string(value->c_str()) : std::string(defaultVal);
    } catch (...) {
        return defaultVal;
    }
}

inline void setConfigString(const char* key, const std::string& value) {
    try {
        fb2k::configStore::get()->setConfigString(key, value.c_str());
    } catch (...) {
    }
}

inline bool isEnabled() {
    return getConfigInt(jl::remote::kEnabledKey, jl::remote::kDefaultEnabled ? 1 : 0) != 0;
}

inline void setEnabled(bool on) {
    setConfigInt(jl::remote::kEnabledKey, on ? 1 : 0);
}

inline int port() {
    return jl::remote::portFromStored(getConfigInt(jl::remote::kPortKey, jl::remote::kDefaultPort));
}

inline void setPort(int value) {
    setConfigInt(jl::remote::kPortKey, value);
}

// Pairing token every /api/ request must carry (see remote/RemoteApi.h). Created on first use.
inline std::string pairingToken() {
    const std::string stored = getConfigString(jl::remote::kTokenKey, "");
    const std::string token = jl::remote::tokenFromStored(stored, jl::randomBytes);
    if (token != stored) setConfigString(jl::remote::kTokenKey, token);
    return token;
}

// Stores a new random token: every paired phone has to scan the QR code again.
inline std::string newPairingToken() {
    const std::string token = jl::remote::generateToken(jl::randomBytes);
    setConfigString(jl::remote::kTokenKey, token);
    return token;
}

} // namespace remote_config
