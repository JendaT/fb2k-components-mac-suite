//
//  IntakeRunFiles.h
//  foo_jl_intake
//
//  The Mac's disk for the run files (IntakeExecuteTracker.h RunFileAccess),
//  and the functions of the tracker on it.
//
//  Thread-safety: the access is stateless, the functions are reentrant.
//

#pragma once

#include <chrono>
#include <string>

#include "IntakeNames.h"
#include "intake/IntakeExecuteTracker.h"
#include "IntakeRunProcesses.h"

namespace intake JL_HIDDEN {

// lstat, O_NOFOLLOW and O_EXCL: no link is followed. A new folder is 0700, a
// run file 0600.
RunFileAccess &posixRunFileAccess();

// The names in the system's local time.
std::string uniqueRunStem(const std::string &dir, std::chrono::system_clock::time_point now,
                          const char *prefix = kRunFilePrefix);
bool writeRunFile(const std::string &dir, const std::string &stem, const RunFile &file, std::string &error);
bool readRunOutput(const std::string &dir, const std::string &name, std::string &text, std::string &error);
size_t deleteRunFiles(const std::string &dir, const std::string &stem);
LeftoverScan scanLeftoverRuns(const std::string &dir, const LivenessCheck &live,
                              const OutputWriterLookup &writer = findOutputWriter);
RunFileStore runFilesOnDisk();

} // namespace intake
