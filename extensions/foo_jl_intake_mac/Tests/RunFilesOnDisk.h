// The functions of the run tracker (IntakeExecuteTracker) on the Mac's disk, with names in the system's local time.
#pragma once
#include <chrono>
#include <string>

#include "../src/Core/IntakeRunFiles.h"
#include "../src/Core/IntakeRunProcesses.h"
#include "Services.h"

namespace intake JL_HIDDEN {

inline std::string uniqueRunStem(const std::string &dir, std::chrono::system_clock::time_point now,
                                 const char *prefix = kRunFilePrefix) {
    return uniqueRunStem(posixRunFileAccess(), dir, std::chrono::floor<std::chrono::microseconds>(now),
                         *jl::makeCalendar(), prefix);
}
inline bool writeRunFile(const std::string &dir, const std::string &stem, const RunFile &file, std::string &error) {
    return writeRunFile(posixRunFileAccess(), dir, stem, file, error);
}
inline bool readRunOutput(const std::string &dir, const std::string &name, std::string &text, std::string &error) {
    return readRunOutput(posixRunFileAccess(), dir, name, text, error);
}
inline size_t deleteRunFiles(const std::string &dir, const std::string &stem) {
    return deleteRunFiles(posixRunFileAccess(), dir, stem);
}
inline LeftoverScan scanLeftoverRuns(const std::string &dir, const LivenessCheck &live,
                                     const OutputWriterLookup &writer = findOutputWriter) {
    return scanLeftoverRuns(posixRunFileAccess(), dir, live, writer);
}
inline RunFileStore runFilesOnDisk() { return runFileStore(posixRunFileAccess()); }

} // namespace intake
