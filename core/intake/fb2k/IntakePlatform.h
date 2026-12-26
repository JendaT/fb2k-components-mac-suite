//
//  IntakePlatform.h
//  foo_jl_intake
//
//  What the component's code for each system supplies to the files here.
//

#pragma once

#include <chrono>

#include "common/Base.h"

JL_COMPONENT_BEGIN(intake)

// Any thread, and on every row of a share: cheap.
std::chrono::steady_clock::time_point steadyNow();

JL_COMPONENT_END
