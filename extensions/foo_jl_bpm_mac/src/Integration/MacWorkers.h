//
//  MacWorkers.h
//  foo_jl_bpm_mac
//
//  The analysis's workers as threads of their own.
//

#pragma once

#include "bpm/AnalysisRun.h"

JL_COMPONENT_BEGIN(bpm)

std::unique_ptr<Workers> startMacWorkers(unsigned count, std::function<void(unsigned worker)> body);

JL_COMPONENT_END
