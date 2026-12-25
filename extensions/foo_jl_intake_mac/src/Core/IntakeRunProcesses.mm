//
//  IntakeRunProcesses.mm
//  foo_jl_intake
//

#include "IntakeRunProcesses.h"

#include <algorithm>
#include <cerrno>
#include <dispatch/dispatch.h>
#include <libproc.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#include <utility>
#include <vector>

namespace intake JL_HIDDEN {

bool processIsLive(std::int64_t pid, const ProcessStartTime &start) {
    ProcessStartTime now;
    return pid > 0 && pid <= INT32_MAX && readProcessStartTime(static_cast<pid_t>(pid), now) && now == start;
}

namespace {

// `pid`'s stdout is the file `target` (same device and inode).
bool stdoutIs(pid_t pid, const struct stat &target) {
    struct vnode_fdinfowithpath info;
    const int n = proc_pidfdinfo(pid, STDOUT_FILENO, PROC_PIDFDVNODEPATHINFO, &info, sizeof info);
    if (n < (int)sizeof info) return false;
    return (dev_t)info.pvip.vip_vi.vi_stat.vst_dev == target.st_dev &&
           (ino_t)info.pvip.vip_vi.vi_stat.vst_ino == target.st_ino;
}

} // anonymous namespace

bool findOutputWriter(const std::string &path, std::int64_t &pidOut, ProcessStartTime &startOut) {
    struct stat target;
    if (stat(path.c_str(), &target) != 0) return false;
    std::vector<int> pids(1024);
    const int bytes = proc_listpidspath(PROC_UID_ONLY, getuid(), path.c_str(), PROC_LISTPIDSPATH_EXCLUDE_EVTONLY,
                                        pids.data(), (int)(pids.size() * sizeof(int)));
    if (bytes <= 0) return false;
    pids.resize(std::min(pids.size(), (size_t)bytes / sizeof(int)));
    std::sort(pids.begin(), pids.end());
    // The spawned CLI has the output as its stdout and leads its own
    // process group (IntakeProcess): rank those first, then any process
    // that has it open (a reader keeps the lane held, the safe side).
    int bestRank = 4;
    for (int pid : pids) {
        if (pid <= 1 || pid == getpid()) continue;
        ProcessStartTime start;
        if (!readProcessStartTime(pid, start)) continue;
        const int rank = (stdoutIs(pid, target) ? 0 : 2) + (getpgid(pid) == pid ? 0 : 1);
        if (rank >= bestRank) continue;
        bestRank = rank;
        pidOut = pid;
        startOut = start;
    }
    return bestRank < 4;
}

// NOTE_EXIT works for any pid, a child or not.
const WatchExit &watchExitOnMac() {
    static const auto *watch = new WatchExit([](std::int64_t pid, const ProcessStartTime &start,
                                                std::shared_ptr<jl::Lane> lane, jl::Task onExit) {
        ExitWatchSystem system;
        system.arm = [](std::int64_t p, jl::Task seen) -> std::shared_ptr<void> {
            dispatch_source_t source =
                dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)p, DISPATCH_PROC_EXIT,
                                       dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
            dispatch_source_set_event_handler(source, ^{
                seen();
            });
            dispatch_resume(source);
            return std::shared_ptr<void>(nullptr, [source](void *) { dispatch_source_cancel(source); });
        };
        system.live = processIsLive;
        // Reaps a child of ours (tests); an adopted run is none, and waitpid
        // says ECHILD. Once the source has seen the exit, the child is a
        // zombie or about to be one, and waitpid may block for it. Otherwise
        // the pid may be a live process with another start time: never wait.
        system.ended = [](std::int64_t p, bool exitSeen) {
            int status = 0;
            while (waitpid((pid_t)p, &status, exitSeen ? 0 : WNOHANG) < 0 && errno == EINTR) {
            }
        };
        return watchExit(system, pid, start, std::move(lane), std::move(onExit));
    });
    return *watch;
}

} // namespace intake
