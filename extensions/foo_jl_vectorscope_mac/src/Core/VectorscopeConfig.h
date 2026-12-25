//
//  VectorscopeConfig.h
//  foo_jl_vectorscope_mac
//
//  Preferences page GUID and shorthands for the stored settings.
//

#pragma once

#include "../fb2k_sdk.h"
#include "vectorscope/ScopeSettings.h"
#include "vectorscope/ScopeThemes.h"
#include "vectorscope/fb2k/ScopeHost.h"

namespace vectorscope_config {
using namespace jl::vectorscope;

// Preferences page GUID (shared by page registration and "open preferences" actions)
static const GUID guid_preferences_page = {
    0x24282F1C, 0xE338, 0x43FA,
    {0xBC, 0xAA, 0x31, 0x0D, 0xCB, 0xC5, 0xDD, 0xA4}
};

inline int64_t getConfigInt(const char* key, int64_t defaultVal) { return ScopeHost::shared().settings().getInt(key, defaultVal); }
inline void setConfigInt(const char* key, int64_t value) { ScopeHost::shared().settings().setInt(key, value); }
inline bool getConfigBool(const char* key, bool defaultVal) { return ScopeHost::shared().settings().getBool(key, defaultVal); }
inline void setConfigBool(const char* key, bool value) { ScopeHost::shared().settings().setBool(key, value); }

// Stored values are user-editable; keep them inside the range the controls offer.
inline int getConfigIntClamped(const char* key, int defaultVal, int lo, int hi) {
    const int64_t v = getConfigInt(key, defaultVal);
    return (int)(v < lo ? lo : (v > hi ? hi : v));
}

} // namespace vectorscope_config
