//
//  SeekbarServices.h
//  foo_wave_seekbar_mac
//

#pragma once

#include "common/Services.h"

JL_COMPONENT_BEGIN(wave_seekbar)

// The platform's clock, threads, files, settings and console, made on the first call. The platform
// defines it, and never destroys it: background work may still use it while
// foobar2000 exits.
const Services& services();
inline SettingsStore& settingsStore() { return *services().settings; }

// Told by whoever writes a setting that shows. Main thread.
inline SettingsChanged& settingsChanged() {
    static SettingsChanged told;
    return told;
}

// The same for a GPU design's own params: nothing else depends on them
inline SettingsChanged& designParamsChanged() {
    static SettingsChanged told;
    return told;
}

// What only the platform does when foobar2000 starts, after the cache is open. The platform defines it.
void afterStart();

// Where the cache goes when foobar2000 names no profile. The platform defines it.
std::string temporaryFolder();

JL_COMPONENT_END
