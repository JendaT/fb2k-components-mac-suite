//
//  IntakeTagChoicesFiles.h
//  foo_jl_intake
//
//  The choices files of tag-apply on the disk; IntakeTagFlowRules names
//  them.
//
//  Thread-safety: reentrant. They wait for the disk.
//

#pragma once

#include <cstddef>
#include <string>

#include "IntakeNames.h"

namespace intake JL_HIDDEN {

// Writes `json` to <dir>/<name> with mode 0600 (dir created 0700 when
// missing). False with `error`.
bool writeTagChoicesFile(const std::string &dir, const std::string &name, const std::string &json, std::string &error);
// Deletes every tagchoices-*.json in `dir` (regular files only); the count.
size_t sweepTagChoicesFiles(const std::string &dir);

} // namespace intake
