#pragma once
#include "common/Base.h"

// What lies in core/cloud_streamer, under the component's own name. A class whose functions take these types has to be
// JL_HIDDEN itself, or the loader sees jl:: in the names it exports.
JL_COMPONENT_BEGIN(cloud_streamer)
JL_COMPONENT_END
namespace cloud_streamer { using namespace jl::cloud_streamer; }
