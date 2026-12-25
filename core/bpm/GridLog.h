//
//  GridLog.h
//  core/bpm
//
//  The console's line about a new beat grid, without the component's prefix.
//

#pragma once

#include "bpm/BeatGridStore.h"

#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(bpm)

// `seconds`: what decoding and analysing took
std::string gridLogLine(const StoredGrid &grid, double seconds, std::string_view path);

JL_COMPONENT_END
