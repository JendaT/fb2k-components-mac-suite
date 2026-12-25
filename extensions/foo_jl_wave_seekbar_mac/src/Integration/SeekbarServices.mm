//
//  SeekbarServices.mm
//  foo_wave_seekbar_mac
//
//  The Mac's services for core's SDK layer.
//

#include "wave_seekbar/fb2k/SeekbarServices.h"
#include "Services.h"

const jl::Services& jl::wave_seekbar::services() {
    static const std::shared_ptr<Services> made = makeServices({ .logPrefix = "[WaveSeek]" });
    return *made;
}
