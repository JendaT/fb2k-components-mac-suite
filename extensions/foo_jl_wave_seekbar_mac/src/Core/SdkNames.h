//
//  SdkNames.h
//  foo_wave_seekbar_mac
//
//  The names of core's SDK layer (core/wave_seekbar/fb2k) as the Mac code uses them.
//

#pragma once

#include "../fb2k_sdk.h"
#include "CoreNames.h"
#include "wave_seekbar/fb2k/BeatLoop.h"
#include "wave_seekbar/fb2k/PlaybackEvents.h"
#include "wave_seekbar/fb2k/WaveformService.h"

namespace beatloop = jl::wave_seekbar::beatloop;
using jl::wave_seekbar::extractBpmFromInfo;
using jl::wave_seekbar::getWaveformService;
using jl::wave_seekbar::InvalidListenerId;
using jl::wave_seekbar::ListenerId;
using jl::wave_seekbar::WaveformReadyCallback;
using jl::wave_seekbar::WaveformService;
using jl::wave_seekbar::WaveformStore;
