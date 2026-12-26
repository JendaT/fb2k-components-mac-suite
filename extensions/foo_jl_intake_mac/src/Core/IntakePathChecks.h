//
//  IntakePathChecks.h
//  foo_jl_intake
//
//  What the disk says about the CLI path, the bun path and the rules folder
//  (stat, access), for the preferences page and IntakeCommandArgs. Never call these on
//  the decorate path or, for a path that may lie on a network share, on the
//  main thread.
//
//  Thread-safety: reentrant.
//

#pragma once

#include <string>
#include <vector>

#include "IntakeNames.h"
#include "intake/IntakeCommandArgs.h"
#include "intake/IntakeSettingsParse.h"

namespace intake JL_HIDDEN {

// stat() says a regular file (symlinks followed) and access(X_OK) passes.
bool isExecutableFile(const std::string &path);
// stat() says a regular file and access(R_OK) passes.
bool isReadableFile(const std::string &path);

PathCheck checkExecutable(const std::string &path);
PathCheck checkReadableFile(const std::string &path);
PathCheck checkDirectory(const std::string &path);

// The CLI path: a .ts script must be a readable file, anything else an
// executable one.
PathCheck checkCliPath(const std::string &path);

// isExecutableFile and isReadableFile, for buildInvocation and findBun.
const CliFiles &cliFilesOnDisk();

} // namespace intake
