//
//  SeekbarServices.mm
//  foo_wave_seekbar_mac
//
//  What core's SDK layer asks of the Mac.
//

#include "wave_seekbar/fb2k/SeekbarServices.h"
#include "Services.h"
#include "../Core/WaveformCache.h"
#import "BpmDependency.h"

const jl::Services& jl::wave_seekbar::services() {
    static const std::shared_ptr<Services> made = makeServices({ .logPrefix = "[WaveSeek]" });
    return *made;
}

jl::wave_seekbar::WaveformStore& jl::wave_seekbar::waveformStore() {
    return getWaveformCache();
}

// After BPM Analyzer was installed from the preferences: say how it went
void jl::wave_seekbar::afterStart() {
    [waveseekBpmDependency() resumeAfterLaunch];
}
