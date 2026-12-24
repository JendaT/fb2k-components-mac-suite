//
//  IntakeCliChoice.mm
//  foo_jl_intake
//

#include "IntakeCliChoice.h"

#include "intake/IntakeLog.h"
#include "IntakeProcess.h"
#include "IntakeSettingsParse.h"

#include <cerrno>
#include <csignal>
#include <cstdio>
#include <sys/stat.h>
#include <sys/xattr.h>

namespace intake JL_HIDDEN {

namespace {

constexpr size_t kMaxVersionLength = 40;

// The first line of `path`, when it can be a version: one word of printable
// ASCII.
std::string versionInFile(const std::string &path) {
    FILE *f = fopen(path.c_str(), "re");
    if (f == nullptr) return std::string();
    char buffer[kMaxVersionLength + 2] = {0};
    const size_t n = fread(buffer, 1, sizeof buffer - 1, f);
    fclose(f);
    std::string out;
    for (size_t i = 0; i < n && buffer[i] != '\n'; i++) {
        if (buffer[i] <= ' ' || buffer[i] > '~') return std::string();
        out += buffer[i];
    }
    return out.size() <= kMaxVersionLength ? out : std::string();
}

// checkExecutable, after trying to give the file its execute bit back.
PathCheck makeExecutable(const std::string &path) {
    const PathCheck before = checkExecutable(path);
    if (before != PathCheck::NotExecutable) return before;
    struct stat st;
    if (stat(path.c_str(), &st) != 0 || chmod(path.c_str(), (st.st_mode & 07777) | S_IXUSR) != 0) return before;
    const PathCheck after = checkExecutable(path);
    if (after == PathCheck::Ok) logInfo("the bundled CLI was installed without its execute bit; set it");
    return after;
}

bool isQuarantined(const std::string &path) {
    return getxattr(path.c_str(), "com.apple.quarantine", nullptr, 0, 0, 0) >= 0;
}

} // anonymous namespace

BundledCli bundledCliIn(const std::string &bundleDir) {
    BundledCli out;
    if (bundleDir.empty()) return out;
    out.path = bundleDir + "/Contents/Helpers/intake";
    out.version = versionInFile(bundleDir + "/Contents/Resources/intake/cli-version");
    return out;
}

CliChoice chooseCli(const std::string &cliPath, bool useBundled, const std::string &bundledPath) {
    CliChoice out;
    if (!cliPath.empty()) {
        out.path = cliPath;
        out.source = CliSource::Override;
        return out;
    }
    if (!useBundled) {
        out.reason = kNotSetUpText;
        return out;
    }
    const PathCheck check = makeExecutable(bundledPath);
    if (check != PathCheck::Ok) {
        out.reason = std::string("The bundled CLI cannot run (") +
                     pathCheckText(check == PathCheck::Empty ? PathCheck::Missing : check) +
                     "): reinstall Intake, or set your own CLI under \"" + kOwnCliTitle + "\"";
        return out;
    }
    out.path = bundledPath;
    out.source = CliSource::Bundled;
    return out;
}

std::string bundledFailureText(const ProcessResult &result, const std::string &path) {
    if (result.cancelled || result.killedForTimeout) return std::string();
    const bool spawnFailed = result.end == ProcessEnd::SpawnFailed && result.spawnStage == "spawn";
    if (spawnFailed && result.spawnErrno == EBADARCH) {
        return std::string("The bundled CLI needs an Apple silicon Mac; set your own CLI under \"") + kOwnCliTitle + "\"";
    }
    const bool stopped = (spawnFailed && (result.spawnErrno == EPERM || result.spawnErrno == EACCES)) ||
                         (result.end == ProcessEnd::Signaled && result.termSignal == SIGKILL);
    if (stopped && isQuarantined(path)) {
        return "macOS blocked the bundled CLI (quarantine); allow it in System Settings › Privacy & Security, then "
               "click Reload now";
    }
    return std::string();
}

} // namespace intake
