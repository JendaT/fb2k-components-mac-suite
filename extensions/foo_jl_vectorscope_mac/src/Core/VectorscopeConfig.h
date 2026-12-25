//
//  VectorscopeConfig.h
//  foo_jl_vectorscope_mac
//
//  Preferences page GUID and fb2k::configStore accessors.
//  Config is persisted via fb2k::configStore (cfg_var does not persist on macOS v2).
//

#pragma once

#include "../fb2k_sdk.h"
#include "vectorscope/ScopeSettings.h"
#include "vectorscope/ScopeThemes.h"

namespace vectorscope_config {
using namespace jl::vectorscope;

// Preferences page GUID (shared by page registration and "open preferences" actions)
static const GUID guid_preferences_page = {
    0x24282F1C, 0xE338, 0x43FA,
    {0xBC, 0xAA, 0x31, 0x0D, 0xCB, 0xC5, 0xDD, 0xA4}
};

// Notification posted when preferences change so live views can reload.
// Guarded so this header stays includable from pure C++ translation units.
#ifdef __OBJC__
static NSString* const kSettingsChangedNotification = @"VectorscopeSettingsChanged";
#endif

// --- configStore accessors ---
inline int64_t getConfigInt(const char* key, int64_t defaultVal) {
    try {
        auto store = fb2k::configStore::get();
        pfc::string8 fullKey;
        fullKey << kConfigPrefix << key;
        return store->getConfigInt(fullKey.c_str(), defaultVal);
    } catch (...) {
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
    }
}

inline bool getConfigBool(const char* key, bool defaultVal) {
    return getConfigInt(key, defaultVal ? 1 : 0) != 0;
}

inline void setConfigBool(const char* key, bool value) {
    setConfigInt(key, value ? 1 : 0);
}

// Stored values are user-editable; keep them inside the range the controls offer.
inline int getConfigIntClamped(const char* key, int defaultVal, int lo, int hi) {
    const int64_t v = getConfigInt(key, defaultVal);
    return (int)(v < lo ? lo : (v > hi ? hi : v));
}

// Write a preset's colors into config. No-op for index 0 (Custom) or invalid.
inline void applyThemeToConfig(int index) {
    if (index <= 0 || index >= kThemeCount) return;
    const Theme& t = kThemes[index];
    setConfigInt(kKeyTraceColorLight, t.traceLight);
    setConfigInt(kKeyBgColorLight,    t.bgLight);
    setConfigInt(kKeyGridColorLight,  t.gridLight);
    setConfigInt(kKeyTraceColorDark,  t.traceDark);
    setConfigInt(kKeyBgColorDark,     t.bgDark);
    setConfigInt(kKeyGridColorDark,   t.gridDark);
    for (int b = 0; b < kBandCount; ++b) {
        setConfigInt(kKeyBandColorLight[b], t.bandLight[b]);
        setConfigInt(kKeyBandColorDark[b],  t.bandDark[b]);
    }
}

// The preset whose colors all match config, or 0 (Custom) if none does.
inline int themeMatchingConfig() {
    const auto is = [](const char* key, uint32_t def, uint32_t want) {
        return (uint32_t)getConfigInt(key, def) == want;
    };
    for (int i = 1; i < kThemeCount; ++i) {
        const Theme& t = kThemes[i];
        bool match = is(kKeyTraceColorLight, kDefaultTraceColorLight, t.traceLight) &&
                     is(kKeyBgColorLight,    kDefaultBgColorLight,    t.bgLight) &&
                     is(kKeyGridColorLight,  kDefaultGridColorLight,  t.gridLight) &&
                     is(kKeyTraceColorDark,  kDefaultTraceColorDark,  t.traceDark) &&
                     is(kKeyBgColorDark,     kDefaultBgColorDark,     t.bgDark) &&
                     is(kKeyGridColorDark,   kDefaultGridColorDark,   t.gridDark);
        for (int b = 0; match && b < kBandCount; ++b) {
            match = is(kKeyBandColorLight[b], kDefaultBandColorLight[b], t.bandLight[b]) &&
                    is(kKeyBandColorDark[b],  kDefaultBandColorDark[b],  t.bandDark[b]);
        }
        if (match) return i;
    }
    return 0;
}

} // namespace vectorscope_config
