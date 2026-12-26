//
//  IntakeEnvironment.mm
//  foo_jl_intake
//

#include "IntakeEnvironment.h"

extern char **environ;

namespace intake JL_HIDDEN {

std::vector<std::string> processEnvironmentSnapshot() {
    std::vector<std::string> env;
    for (char **e = environ; e && *e; e++) env.emplace_back(*e);
    return env;
}

} // namespace intake
