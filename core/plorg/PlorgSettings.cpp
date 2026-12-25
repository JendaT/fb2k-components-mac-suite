//
//  PlorgSettings.cpp
//  foo_plorg
//

#include "plorg/PlorgSettings.h"

#include "common/Text.h"

JL_COMPONENT_BEGIN(plorg)

std::string textSetting(SettingsStore &store, const std::string &key, const std::string &fallback) {
    std::string stored = store.getString(key, "");
    return stored.empty() || !text::decodeLikeNSString(stored) ? fallback : stored;
}

bool mirrorEnabled(SettingsStore &store) {
    const int64_t stored = store.getInt(settings::kMirrorEnabled, -1);
    if (stored < 0) return !textSetting(store, settings::kMirrorVolumeUUID).empty();
    return stored != 0;
}

JL_COMPONENT_END
