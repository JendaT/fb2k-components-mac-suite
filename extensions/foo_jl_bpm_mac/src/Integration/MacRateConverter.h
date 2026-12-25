//
//  MacRateConverter.h
//  foo_jl_bpm_mac
//
//  AVAudioConverter (mastering, high quality) for the decode rates that
//  MonoResampler can't divide down to the beat network's 22.05 kHz.
//

#pragma once

#include "bpm/MonoResampler.h"

JL_COMPONENT_BEGIN(bpm)

// Null when the system has no converter for the rate
std::unique_ptr<RateConverter> makeMacRateConverter(double inputRate);

JL_COMPONENT_END
