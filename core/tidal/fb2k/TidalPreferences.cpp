//
//  TidalPreferences.cpp
//

#include "tidal/fb2k/TidalPreferences.h"

#include "tidal/fb2k/TidalConfig.h"
#include "tidal/fb2k/TidalTrackInfo.h"

JL_COMPONENT_BEGIN(tidal)

void changeReplayGain(bool isOn) {
    TidalConfig::setReplayGainEnabled(isOn);
    // Stored info can't be restored without re-reading it; playback picks the
    // values up at open, and Reload info brings them back elsewhere.
    if (isOn) return logInfo("TIDAL ReplayGain on: applies from the next track opened");

    // Clear them now rather than waiting for each track to be read again.
    try {
        const std::size_t changed = stripStoredReplayGain();
        logInfo(("TIDAL ReplayGain off: cleared stored values on " + std::to_string(changed) + " track(s)").c_str());
    } catch (const std::exception &e) {
        logError((std::string("TIDAL ReplayGain off: could not clear stored values: ") + e.what()).c_str());
    }
}

void changeDash(bool isOn, StreamCache &streams) {
    TidalConfig::setDASHEnabled(isOn);
    streams.clear();
}

JL_COMPONENT_END
