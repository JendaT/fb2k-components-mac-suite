//
//  IntakeRunProcesses.mm
//  foo_jl_intake
//

#include "IntakeRunProcesses.h"

#include <algorithm>
#include <atomic>
#include <cerrno>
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

// --- ProcessExitWatch ---

struct ProcessExitWatch::State {
    std::atomic<bool> done{false};
    dispatch_source_t source = nil;  // set once in the constructor
    std::function<void()> onExit;
    pid_t pid = 0;

    // On the watch's queue. Exactly once, unless cancelled first.
    // `exitSeen`: the source reported the exit, so a child of ours is a
    // zombie now (or about to be) and waitpid may block for it; after the
    // liveness check only WNOHANG, since a live process that merely failed
    // the start-time comparison must never be waited for. A pid that is not
    // our child fails with ECHILD at once either way.
    void fire(bool exitSeen) {
        if (done.exchange(true)) return;
        dispatch_source_cancel(source);
        int status = 0;
        while (waitpid(pid, &status, exitSeen ? 0 : WNOHANG) < 0 && errno == EINTR) {
        }
        std::function<void()> handler = std::move(onExit);
        onExit = nullptr;
        if (handler) handler();
    }
};

ProcessExitWatch::ProcessExitWatch(pid_t pid, const ProcessStartTime &start, dispatch_queue_t queue,
                                   std::function<void()> onExit, LivenessCheck live)
    : pid_(pid), state_(std::make_shared<State>()) {
    if (!queue) queue = dispatch_get_main_queue();
    std::shared_ptr<State> state = state_;
    state->pid = pid;
    state->onExit = std::move(onExit);
    state->source = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)pid, DISPATCH_PROC_EXIT, queue);
    dispatch_source_set_event_handler(state->source, ^{
        state->fire(true);
    });
    dispatch_resume(state->source);
    // A process that ended before the source was armed, or whose pid now
    // belongs to another process, is reported now.
    const ProcessStartTime expected = start;
    LivenessCheck check = live ? live : LivenessCheck(processIsLive);
    dispatch_async(queue, ^{
        if (state->done.load()) return;
        if (!check(state->pid, expected)) state->fire(false);
    });
}

ProcessExitWatch::~ProcessExitWatch() {
    cancel();
}

void ProcessExitWatch::cancel() {
    if (state_->done.exchange(true)) return;
    dispatch_source_cancel(state_->source);
    // The handler is released on the queue; dropping it here is enough to
    // keep it from running (done is set).
}

} // namespace intake
