//
//  IntakeEnvironment.h
//  foo_jl_intake
//
//  This process's environment, for the CLI's (CliConfig::baseEnvironment).
//

#pragma once

#include <string>
#include <vector>

#include "IntakeNames.h"

namespace intake JL_HIDDEN {

// A copy of the environment, "NAME=value" each. Reads `environ`, which a
// concurrent setenv can reallocate: call it on the main thread (at init),
// never on a worker queue.
std::vector<std::string> processEnvironmentSnapshot();

} // namespace intake
