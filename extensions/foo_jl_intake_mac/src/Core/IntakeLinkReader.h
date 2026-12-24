//
//  IntakeLinkReader.h
//  foo_jl_intake
//
//  The LinkReader (IntakeWatchSet) that asks the disk: one lstat, and one
//  readlink for a symlink.
//

#pragma once

#include <string>

#include "IntakeNames.h"
#include "intake/IntakeWatchSet.h"

namespace intake JL_HIDDEN {

LinkCheck posixLinkReader(const std::string &path, std::string &target);

} // namespace intake
