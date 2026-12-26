//
//  TidalPreferences.h
//
//  Settings of the preferences page that do more than store a value. Main
//  thread.
//

#pragma once

#include "tidal/StreamCache.h"

JL_COMPONENT_BEGIN(tidal)

/// Off: also clears the values foobar2000 has stored for tracks.
void changeReplayGain(bool isOn);

/// Clears the streams, which may be of the other sort, so the next play resolves
/// again.
void changeDash(bool isOn, StreamCache &streams);

JL_COMPONENT_END
