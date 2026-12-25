//
//  BeatThisModel.h
//  foo_jl_bpm_mac
//
//  The bundled Beat This! network (Resources/BeatThisSmall0.mlpackage,
//  compiled by Xcode into the component's Resources) on Core ML, CPU and
//  GPU.
//

#pragma once

#include "bpm/BeatNetwork.h"

JL_COMPONENT_BEGIN(bpm)

// The process's one network, made on first use, never while the component loads
BeatNetwork &beatNetwork();

JL_COMPONENT_END
