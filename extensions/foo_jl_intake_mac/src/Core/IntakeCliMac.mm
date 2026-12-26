//
//  IntakeCliMac.mm
//  foo_jl_intake
//

#include "IntakeCliMac.h"

#include "IntakePathChecks.h"
#include "intake/IntakeLog.h"

#import <Foundation/Foundation.h>

#include <cassert>
#include <cerrno>
#include <csignal>
#include <cstdio>
#include <sys/stat.h>
#include <sys/xattr.h>

namespace intake JL_HIDDEN {

namespace {

std::string startOfFile(const std::string &path) {
    FILE *f = fopen(path.c_str(), "re");
    if (f == nullptr) return std::string();
    char buffer[kBundledVersionBytes];
    const size_t n = fread(buffer, 1, sizeof buffer, f);
    fclose(f);
    return std::string(buffer, n);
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

class QueueLane final : public jl::Lane {
public:
    explicit QueueLane(dispatch_queue_t queue) : queue_(queue) {}
    void post(jl::Task t) override {
        dispatch_async(queue_, ^{
            t();
        });
    }
    void runAndWait(jl::Task) override { refuse(); }
    jl::TimerToken after(jl::Millis, jl::Task) override { refuse(); return {}; }
    void dropPending() override { refuse(); }
    void suspend() override { refuse(); }
    void resume() override { refuse(); }
    bool waitIdle(jl::Millis) override { refuse(); return false; }

private:
    static void refuse() { assert(!"laneOn() only posts"); }
    dispatch_queue_t queue_;
};

} // anonymous namespace

BundledCli bundledCliIn(const std::string &bundleDir) {
    BundledCli out;
    if (bundleDir.empty()) return out;
    out.path = bundleDir + "/Contents/Helpers/intake";
    out.version = bundledCliVersion(startOfFile(bundleDir + "/Contents/Resources/intake/cli-version"));
    return out;
}

CliChoice chooseCli(const std::string &cliPath, bool useBundled, const std::string &bundledPath) {
    return jl::intake::chooseCli(cliPath, useBundled, bundledPath, makeExecutable);
}

BundledFailure bundledFailure(const ProcessResult &result, const std::string &path) {
    const bool spawnFailed = result.end == ProcessEnd::SpawnFailed && result.spawnStage == "spawn";
    if (spawnFailed && result.spawnErrno == EBADARCH) return BundledFailure::WrongProcessor;
    const bool stopped = (spawnFailed && (result.spawnErrno == EPERM || result.spawnErrno == EACCES)) ||
                         (result.end == ProcessEnd::Signaled && result.termSignal == SIGKILL);
    return stopped && isQuarantined(path) ? BundledFailure::Quarantined : BundledFailure::None;
}

std::string bundledFailureText(const ProcessResult &result, const std::string &path) {
    return jl::intake::bundledFailureText(result, [&](const ProcessResult &r) { return bundledFailure(r, path); });
}

std::string defaultCliOutputDirectory() {
    @autoreleasepool {
        NSString *caches =
            NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
        if (caches.length == 0) return std::string();
        const char *path = [caches stringByAppendingPathComponent:@"foo_jl_intake"].fileSystemRepresentation;
        return path ? std::string(path) : std::string();
    }
}

const CliHost &cliHostOnMac() {
    static const CliHost host = [] {
        CliHost h;
        h.files = cliFilesOnDisk();
        h.bundledFailure = bundledFailure;
        return h;
    }();
    return host;
}

std::shared_ptr<jl::Lane> laneOn(dispatch_queue_t queue) {
    return std::make_shared<QueueLane>(queue);
}

bool startCliCommand(ProcessRunner &runner, const CliConfig &config, const CliRequest &request,
                     const CliRunOptions &options, dispatch_queue_t queue,
                     CliBudgetHandler onBudget, CliCompletion completion, std::string *refusal) {
    return jl::intake::startCliCommand(runner, cliHostOnMac(), config, request, options,
                                       laneOn(queue ? queue : dispatch_get_main_queue()), std::move(onBudget),
                                       std::move(completion), refusal);
}

} // namespace intake
