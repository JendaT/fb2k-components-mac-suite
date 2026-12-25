#include "Services.h"
#include "common/Text.h"
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <crt_externs.h>
#include <csignal>
#include <cstring>
#include <ctime>
#include <fcntl.h>
#include <mutex>
#include <spawn.h>
#include <sys/event.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <system_error>
#include <thread>
#include <unistd.h>
JL_BEGIN
namespace {
constexpr std::int64_t kNever = INT64_MAX, kMs = 1'000'000;
constexpr std::int64_t kLongest = 100LL * 365 * 86400 * 1000;      // of a limit, in ms: longer ones would overflow
constexpr std::size_t kMaxLine = 16 << 20;
constexpr std::int64_t kLeftoverWait = 2000 * kMs;                 // for output that a child of the ended program still holds open

std::int64_t awakeNow() { return static_cast<std::int64_t>(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)); }   // stands still in sleep
std::int64_t after(Millis time) { return awakeNow() + std::min<std::int64_t>(time.count(), kLongest) * kMs; }

Error failure(const std::string& what, int code) {
    ErrorKind kind = ErrorKind::Failed;
    if (code == ENOENT || code == ENOTDIR) kind = ErrorKind::NotFound;
    if (code == EACCES || code == EPERM) kind = ErrorKind::Denied;
    if (code == E2BIG) kind = ErrorKind::TooLarge;
    return {kind, code, what + ": " + std::strerror(code)};
}

std::optional<ProcessId> idOf(pid_t pid) {
    int name[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, pid};
    kinfo_proc info{};
    std::size_t size = sizeof info;
    if (sysctl(name, 4, &info, &size, nullptr, 0) != 0 || size == 0 || info.kp_proc.p_stat == SZOMB) return std::nullopt;
    const timeval& t = info.kp_proc.p_starttime;
    return ProcessId{static_cast<std::uint64_t>(pid), static_cast<std::uint64_t>(t.tv_sec) * 1'000'000 + static_cast<std::uint64_t>(t.tv_usec)};
}

class Descriptor {
public:
    Descriptor() = default;
    explicit Descriptor(int fd) : fd_(fd) {}
    Descriptor(Descriptor&& o) noexcept : fd_(std::exchange(o.fd_, -1)) {}
    Descriptor& operator=(Descriptor&& o) noexcept { if (this != &o) { reset(); fd_ = std::exchange(o.fd_, -1); } return *this; }
    ~Descriptor() { reset(); }
    int get() const { return fd_; }
    void reset() { if (const int fd = std::exchange(fd_, -1); fd >= 0) ::close(fd); }
    explicit operator bool() const { return fd_ >= 0; }
private:
    int fd_ = -1;
};
struct Pipe { Descriptor read, write; };
std::optional<Pipe> makePipe() {
    int ends[2];
    if (::pipe(ends) != 0) return std::nullopt;
    const Descriptor a(ends[0]), b(ends[1]);
    // Above 2, so that none is one of the numbers which the child's own three get.
    Pipe p{Descriptor(::fcntl(a.get(), F_DUPFD_CLOEXEC, 3)), Descriptor(::fcntl(b.get(), F_DUPFD_CLOEXEC, 3))};
    if (!p.read || !p.write || ::fcntl(p.read.get(), F_SETFL, O_NONBLOCK) != 0) return std::nullopt;
    return p;
}

std::vector<std::string> environmentWith(const std::vector<std::pair<std::string, std::string>>& added) {
    std::vector<std::string> out;
    for (char** e = *_NSGetEnviron(); e && *e; ++e) {
        const std::string_view entry(*e), name = entry.substr(0, entry.find('='));
        if (std::ranges::none_of(added, [&](const auto& a) { return a.first == name; })) out.emplace_back(entry);
    }
    for (auto a = added.begin(); a != added.end(); ++a)
        if (std::none_of(a + 1, added.end(), [&](const auto& later) { return later.first == a->first; })) out.push_back(a->first + '=' + a->second);
    return out;
}
std::vector<char*> pointers(std::vector<std::string>& strings) {
    std::vector<char*> out;
    for (std::string& s : strings) out.push_back(s.data());
    out.push_back(nullptr);
    return out;
}

class Run final : public RunningProcess {
public:
    Run(ProcessId id, Descriptor queue) : id_(id), queue_(std::move(queue)) {}
    ProcessId id() const override { return id_; }
    void terminateTree() override {
        struct ::kevent wake{};
        EV_SET(&wake, 0, EVFILT_USER, 0, NOTE_TRIGGER, 0, nullptr);
        ::kevent(queue_.get(), &wake, 1, nullptr, 0, nullptr);
    }
    // Not left to the process's thread, which may never run again if foobar2000 is quitting.
    void killNow() {
        {
            const std::lock_guard l(mutex_);
            if (reaped_) return;
            abandoned_ = true;
            killpg(static_cast<pid_t>(id_.pid), SIGKILL);
        }
        terminateTree();
    }

    void follow(ProcessSpec spec, bool hasEnded, Descriptor output, Descriptor errors, const std::function<void(ProcessResult)>& done) {
        const pid_t pid = static_cast<pid_t>(id_.pid);
        ProcessResult result;
        LineReader lines(spec.onLine, kMaxLine);
        std::int64_t limitAt = spec.timeLimit.count() > 0 ? after(spec.timeLimit) : kNever, killAt = kNever, giveUpAt = kNever;
        bool ended = false, killed = false;
        const auto killNow = [&] { killpg(pid, SIGKILL); killed = true; killAt = kNever; giveUpAt = awakeNow() + kLeftoverWait; };
        const auto stop = [&](bool& why) {
            if (ended || result.timedOut || result.cancelled) { if (ended && !killed) killNow(); return; }
            why = true;
            limitAt = kNever;
            if (spec.killAfter.count() <= 0 || abandoned_) { killNow(); return; }
            killpg(pid, SIGTERM);
            killAt = after(spec.killAfter);
        };
        const auto exited = [&] { if (ended) return; ended = true; if (abandoned_ && !result.timedOut) result.cancelled = true; limitAt = kNever; if (!killed) killAt = awakeNow() + kLeftoverWait; };
        const auto read = [&](Descriptor& from, std::string& into, bool isOutput) {
            char buffer[65536];
            const ssize_t n = ::read(from.get(), buffer, sizeof buffer);
            if (n < 0 && (errno == EINTR || errno == EAGAIN)) return false;
            if (n <= 0) { from.reset(); return false; }
            const std::string_view piece(buffer, static_cast<std::size_t>(n));
            const std::size_t room = spec.maxOutput - std::min(spec.maxOutput, into.size());
            into += piece.substr(0, room);
            if (piece.size() > room) result.truncated = true;
            if (isOutput && spec.onLine) lines.add(piece);
            return true;
        };
        if (hasEnded) exited();

        while (!ended || output || errors) {
            const std::int64_t now = awakeNow();
            if (now >= limitAt) stop(result.timedOut);
            if (now >= killAt) killNow();
            // Something that left the group may keep the output open for ever.
            if (now >= giveUpAt && ended) break;
            std::int64_t next = std::min(limitAt, killAt);
            if (ended) next = std::min(next, giveUpAt);
            timespec wait{};
            if (next != kNever) { const std::int64_t left = std::clamp<std::int64_t>(next - awakeNow(), 0, 3'600'000 * kMs); wait = {static_cast<time_t>(left / 1'000'000'000), static_cast<long>(left % 1'000'000'000)}; }
            struct ::kevent events[4];
            const int n = ::kevent(queue_.get(), nullptr, 0, events, 4, next == kNever ? nullptr : &wait);
            for (int i = 0; i < n; ++i) {
                const struct ::kevent& e = events[i];
                if (e.filter == EVFILT_USER) stop(result.cancelled);
                else if (e.filter == EVFILT_PROC) exited();
                else if (output && e.ident == static_cast<uintptr_t>(output.get())) read(output, result.output, true);
                else if (errors && e.ident == static_cast<uintptr_t>(errors.get())) read(errors, result.errors, false);
            }
        }
        if (output) while (read(output, result.output, true)) {}
        if (errors) while (read(errors, result.errors, false)) {}
        int status = 0;
        pid_t got;
        {
            // Until waitpid the number can't go to another process, nor can the group's. It has ended, so this doesn't wait.
            const std::lock_guard l(mutex_);
            killpg(pid, SIGKILL);
            do got = ::waitpid(pid, &status, 0); while (got < 0 && errno == EINTR);
            reaped_ = true;
        }
        if (got == pid) {
            result.signalled = WIFSIGNALED(status);
            result.exitCode = result.signalled ? WTERMSIG(status) : WEXITSTATUS(status);
        } else {
            result.exitCode = -1;                                  // somebody else in the process waited for all children
        }
        lines.finish();
        if (done) done(std::move(result));
    }

private:
    const ProcessId id_;
    const Descriptor queue_;
    std::mutex mutex_;
    bool reaped_ = false;                                          // under the mutex: from here on the number may be somebody else's
    std::atomic<bool> abandoned_ = false;
};

class MacProcesses final : public Processes {
public:
    ~MacProcesses() override {
        for (const std::weak_ptr<Run>& r : runs_)
            if (const auto run = r.lock()) run->killNow();
    }

    Result<std::shared_ptr<RunningProcess>> start(ProcessSpec spec, std::function<void(ProcessResult)> done) override {
        if (const auto bad = checkProcess(spec)) return *bad;
        auto output = makePipe(), errors = makePipe();
        Descriptor queue(::kqueue());
        if (!output || !errors || !queue) return failure(spec.program, errno);

        posix_spawn_file_actions_t actions;
        posix_spawnattr_t attributes;
        posix_spawn_file_actions_init(&actions);
        posix_spawnattr_init(&attributes);
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
        posix_spawn_file_actions_adddup2(&actions, output->write.get(), STDOUT_FILENO);
        posix_spawn_file_actions_adddup2(&actions, errors->write.get(), STDERR_FILENO);
        if (!spec.workingFolder.empty()) posix_spawn_file_actions_addchdir_np(&actions, spec.workingFolder.c_str());
        sigset_t none, all;
        sigemptyset(&none);
        sigfillset(&all);
        posix_spawnattr_setsigmask(&attributes, &none);
        posix_spawnattr_setsigdefault(&attributes, &all);
        posix_spawnattr_setpgroup(&attributes, 0);                 // a group of its own, so that its children can be stopped with it
        posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_CLOEXEC_DEFAULT);
        std::vector<std::string> arguments = spec.arguments, environment = environmentWith(spec.environment);
        arguments.insert(arguments.begin(), spec.program);
        pid_t pid = 0;
        const int code = ::posix_spawn(&pid, spec.program.c_str(), &actions, &attributes, pointers(arguments).data(), pointers(environment).data());
        posix_spawn_file_actions_destroy(&actions);
        posix_spawnattr_destroy(&attributes);
        if (code != 0) return failure(spec.program, code);
        output->write.reset();
        errors->write.reset();

        struct ::kevent add[4];
        EV_SET(&add[0], static_cast<uintptr_t>(output->read.get()), EVFILT_READ, EV_ADD, 0, 0, nullptr);
        EV_SET(&add[1], static_cast<uintptr_t>(errors->read.get()), EVFILT_READ, EV_ADD, 0, 0, nullptr);
        EV_SET(&add[2], 0, EVFILT_USER, EV_ADD | EV_CLEAR, 0, 0, nullptr);
        EV_SET(&add[3], static_cast<uintptr_t>(pid), EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, nullptr);
        ::kevent(queue.get(), add, 3, nullptr, 0, nullptr);
        const bool ended = ::kevent(queue.get(), &add[3], 1, nullptr, 0, nullptr) != 0;   // it was faster than we
        const auto id = idOf(pid).value_or(ProcessId{static_cast<std::uint64_t>(pid), 0});
        const auto run = std::make_shared<Run>(id, std::move(queue));
        try {
            std::thread([run, ended, spec = std::move(spec), out = std::move(output->read), err = std::move(errors->read), done = std::move(done)]() mutable {
                run->follow(std::move(spec), ended, std::move(out), std::move(err), done);
            }).detach();
        } catch (const std::system_error& e) {
            killpg(pid, SIGKILL);
            ::waitpid(pid, nullptr, 0);
            return Error{ErrorKind::Failed, e.code().value(), "no thread"};
        }
        const std::lock_guard l(mutex_);
        std::erase_if(runs_, [](const auto& r) { return r.expired(); });
        runs_.push_back(run);
        return std::shared_ptr<RunningProcess>(run);
    }

    bool isAlive(ProcessId id) override {
        const auto now = id.pid > 0 && id.pid <= INT32_MAX ? idOf(static_cast<pid_t>(id.pid)) : std::nullopt;
        return now && *now == id;
    }
    std::optional<std::string> findProgram(std::string_view name) override {
        if (name.empty() || name.find('/') != std::string_view::npos || name.find('\0') != std::string_view::npos) return std::nullopt;
        // An app started from the Finder has only the system's folders in PATH.
        const char* own = ::getenv("PATH");
        const std::string folders = std::string(own ? own : "") + ":/opt/homebrew/bin:/usr/local/bin:/opt/local/bin";
        for (const std::string_view folder : text::split(folders, ":")) {
            if (!folder.starts_with('/')) continue;
            const std::string p = path::join(folder, name);
            struct ::stat s{};
            if (::stat(p.c_str(), &s) == 0 && S_ISREG(s.st_mode) && ::access(p.c_str(), X_OK) == 0) return p;
        }
        return std::nullopt;
    }

private:
    std::mutex mutex_;
    std::vector<std::weak_ptr<Run>> runs_;
};
}
std::shared_ptr<Processes> makeProcesses() { return std::make_shared<MacProcesses>(); }
JL_END
