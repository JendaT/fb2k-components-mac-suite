//
//  SeekbarServices.mm
//  foo_wave_seekbar_mac
//
//  What core's SDK layer asks of the Mac.
//

#include "wave_seekbar/fb2k/SeekbarServices.h"
#include "Services.h"
#import "BpmDependency.h"

const jl::Services& jl::wave_seekbar::services() {
    // The queues' blocks still use it while the app exits
    static const std::shared_ptr<Services> &made = *new std::shared_ptr<Services>(makeServices({ .logPrefix = "[WaveSeek]" }));
    return *made;
}

std::string jl::wave_seekbar::temporaryFolder() {
    const char* folder = getenv("TMPDIR");
    return folder ? folder : "/tmp";
}

// After BPM Analyzer was installed from the preferences: say how it went
void jl::wave_seekbar::afterStart() {
    [waveseekBpmDependency() resumeAfterLaunch];
}
