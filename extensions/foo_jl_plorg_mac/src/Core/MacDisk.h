//
//  MacDisk.h
//  foo_plorg_mac
//
//  The disk as core/plorg uses it. One for the whole component; any thread.
//

#pragma once

#include "PlorgCore.h"
#include "common/Files.h"

namespace plorg_link JL_HIDDEN {

jl::Files &macFiles();

} // namespace plorg_link
