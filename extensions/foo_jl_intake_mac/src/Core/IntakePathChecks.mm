//
//  IntakePathChecks.mm
//  foo_jl_intake
//

#include "IntakePathChecks.h"

#include <sys/stat.h>
#include <unistd.h>

namespace intake JL_HIDDEN {

namespace {

// The common start of every check: Empty, NotAbsolute, Missing, or Ok with
// `st` filled.
PathCheck statPath(const std::string &path, struct stat &st) {
    if (path.empty()) return PathCheck::Empty;
    if (path[0] != '/') return PathCheck::NotAbsolute;
    if (path.find('\0') != std::string::npos) return PathCheck::Missing;
    if (stat(path.c_str(), &st) != 0) return PathCheck::Missing;
    return PathCheck::Ok;
}

} // anonymous namespace

bool isExecutableFile(const std::string &path) {
    return checkExecutable(path) == PathCheck::Ok;
}

bool isReadableFile(const std::string &path) {
    return checkReadableFile(path) == PathCheck::Ok;
}

PathCheck checkExecutable(const std::string &path) {
    struct stat st;
    const PathCheck base = statPath(path, st);
    if (base != PathCheck::Ok) return base;
    if (!S_ISREG(st.st_mode)) return PathCheck::NotFile;
    if (access(path.c_str(), X_OK) != 0) return PathCheck::NotExecutable;
    return PathCheck::Ok;
}

PathCheck checkReadableFile(const std::string &path) {
    struct stat st;
    const PathCheck base = statPath(path, st);
    if (base != PathCheck::Ok) return base;
    if (!S_ISREG(st.st_mode)) return PathCheck::NotFile;
    if (access(path.c_str(), R_OK) != 0) return PathCheck::NotReadable;
    return PathCheck::Ok;
}

PathCheck checkDirectory(const std::string &path) {
    struct stat st;
    const PathCheck base = statPath(path, st);
    if (base != PathCheck::Ok) return base;
    if (!S_ISDIR(st.st_mode)) return PathCheck::NotDirectory;
    return PathCheck::Ok;
}

PathCheck checkCliPath(const std::string &path) {
    return isScriptCliPath(path) ? checkReadableFile(path) : checkExecutable(path);
}

std::string findBun(const std::vector<std::string> &searchDirs) {
    for (const std::string &candidate : bunCandidates(searchDirs)) {
        if (isExecutableFile(candidate)) return candidate;
    }
    return std::string();
}

} // namespace intake
