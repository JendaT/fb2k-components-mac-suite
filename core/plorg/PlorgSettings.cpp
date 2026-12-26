//
//  PlorgSettings.cpp
//  foo_plorg
//

#include "plorg/PlorgSettings.h"

#include "common/PlaylistKinds.h"
#include "common/Text.h"

#include <utility>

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

void logLostMarks(SettingsStore &store, std::shared_ptr<Log> log) {
    store.onFailedWrite([log = std::move(log)](const std::string &key, std::string_view) {
        if (key == kinds::kKindsKey) log->line(kMarksNotWritten);
    });
}

JL_COMPONENT_END
