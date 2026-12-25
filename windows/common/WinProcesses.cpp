#include "Services.h"
#include "WinSupport.h"
#include "common/Codec.h"
#include "common/Text.h"
#include <algorithm>
#include <atomic>
#include <cwchar>
#include <map>
#include <mutex>
#include <system_error>
#include <thread>
JL_BEGIN
namespace {
using win::Handle;
constexpr std::uint64_t kNever = UINT64_MAX, kMs = 10'000;          // in the 100 ns of the clock below
constexpr std::uint64_t kLeftoverWait = 2000 * kMs;                // for output that a child of the ended program still holds open
constexpr std::uint64_t kLongest = 100ULL * 365 * 86400 * 1000;     // of a limit, in ms: longer ones would overflow
constexpr std::size_t kMaxLine = 16 << 20;

std::uint64_t awakeNow() { ULONGLONG t = 0; QueryUnbiasedInterruptTime(&t); return t; }   // stands still in sleep
std::uint64_t after(Millis time) { return awakeNow() + std::min(static_cast<std::uint64_t>(time.count()), kLongest) * kMs; }

std::uint64_t startTime(HANDLE process) {
    FILETIME created{}, exited{}, kernel{}, user{};
    if (!GetProcessTimes(process, &created, &exited, &kernel, &user)) return 0;
    return static_cast<std::uint64_t>(created.dwHighDateTime) << 32 | created.dwLowDateTime;
}

struct ByName {                                                    // as Windows compares and sorts variables
    bool operator()(const std::wstring& a, const std::wstring& b) const { return CompareStringOrdinal(a.c_str(), -1, b.c_str(), -1, TRUE) == CSTR_LESS_THAN; }
};
std::wstring environmentWith(const std::vector<std::pair<std::string, std::string>>& added) {
    std::map<std::wstring, std::wstring, ByName> all;
    if (wchar_t* own = GetEnvironmentStringsW()) {
        for (const wchar_t* e = own; *e; e += std::wcslen(e) + 1) {
            const std::wstring_view entry(e);
            const std::size_t end = entry.find(L'=', 1);           // the current folders of drives are kept as "=C:=C:\x"
            if (end != std::wstring_view::npos) all.insert_or_assign(std::wstring(entry.substr(0, end)), std::wstring(entry.substr(end + 1)));
        }
        FreeEnvironmentStringsW(own);
    }
    for (const auto& [name, value] : added) {
        const std::wstring key = win::wide(name).value_or(L"");
        all.erase(key);                                            // the name is spelled as we were given it
        all.emplace(key, win::wide(value).value_or(L""));
    }
    std::wstring out;
    for (const auto& [name, value] : all) out.append(name).append(1, L'=').append(value).append(1, L'\0');
    out.append(out.empty() ? 2 : 1, L'\0');
    return out;
}

// The write end is for the child, the read end can wait for output without a thread, which an ordinary pipe can't.
class Pipe {
public:
    Pipe() : ready_(CreateEventW(nullptr, TRUE, FALSE, nullptr)), buffer_(65536) {
        const std::wstring name = L"\\\\.\\pipe\\jl-" + win::wide(Uuid::random().text(false)).value_or(L"");
        win::PrivateAccess onlyUser;
        if (!ready_ || !onlyUser) return;
        read_ = Handle(CreateNamedPipeW(name.c_str(), PIPE_ACCESS_INBOUND | FILE_FLAG_OVERLAPPED | FILE_FLAG_FIRST_PIPE_INSTANCE, PIPE_TYPE_BYTE | PIPE_REJECT_REMOTE_CLIENTS, 1, 0, 65536, 0, onlyUser.get()));
        if (!read_) return;
        SECURITY_ATTRIBUTES inheritable{sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
        write_ = Handle(CreateFileW(name.c_str(), GENERIC_WRITE, 0, &inheritable, OPEN_EXISTING, 0, nullptr));
    }
    Pipe(const Pipe&) = delete;
    Pipe& operator=(const Pipe&) = delete;
    ~Pipe() { close(); }
    explicit operator bool() const { return read_ && write_; }
    HANDLE writeEnd() const { return write_.get(); }
    void closeWriteEnd() { write_.reset(); }

    bool isOpen() const { return static_cast<bool>(read_); }
    HANDLE ready() const { return ready_.get(); }
    void ask() {
        if (!read_) return;
        overlapped_ = {};
        overlapped_.hEvent = ready_.get();
        pending_ = true;
        if (!ReadFile(read_.get(), buffer_.data(), static_cast<DWORD>(buffer_.size()), nullptr, &overlapped_) && GetLastError() != ERROR_IO_PENDING) { pending_ = false; read_.reset(); }
    }
    std::string_view take() {                                      // empty: that was the end
        DWORD n = 0;
        const bool ok = GetOverlappedResult(read_.get(), &overlapped_, &n, FALSE) != 0;
        pending_ = false;
        if (!ok) { read_.reset(); return {}; }
        return {buffer_.data(), n};
    }
    void close() {
        if (pending_) { DWORD n; CancelIoEx(read_.get(), &overlapped_); GetOverlappedResult(read_.get(), &overlapped_, &n, TRUE); pending_ = false; }   // the system writes into the buffer until then
        read_.reset();
    }
private:
    Handle ready_, read_, write_;
    OVERLAPPED overlapped_{};
    bool pending_ = false;
    std::vector<char> buffer_;
};

// Only a process with the same console can send Ctrl+Break, and a process has one console at a time.
bool askToEnd(DWORD pid) {
    static std::mutex mutex;
    const std::lock_guard l(mutex);
    constexpr DWORD kStandard[] = {STD_INPUT_HANDLE, STD_OUTPUT_HANDLE, STD_ERROR_HANDLE};
    HANDLE own[3];
    for (int i = 0; i < 3; ++i) own[i] = GetStdHandle(kStandard[i]);
    if (!AttachConsole(pid)) return false;
    const bool sent = GenerateConsoleCtrlEvent(CTRL_BREAK_EVENT, pid) != 0;   // to the child's group alone
    FreeConsole();
    for (int i = 0; i < 3; ++i) SetStdHandle(kStandard[i], own[i]);
    return sent;
}

class Run final : public RunningProcess {
public:
    Run(ProcessId id, Handle process, Handle job) : id_(id), process_(std::move(process)), job_(std::move(job)), stop_(CreateEventW(nullptr, FALSE, FALSE, nullptr)) {}
    ProcessId id() const override { return id_; }
    void terminateTree() override { SetEvent(stop_.get()); }
    void killNow() {
        abandoned_ = true;
        SetEvent(stop_.get());                                     // first, so that the end that follows is known as ours
        TerminateJobObject(job_.get(), 1);
    }

    void follow(const ProcessSpec& spec, Pipe& output, Pipe& errors, const std::function<void(ProcessResult)>& done) {
        ProcessResult result;
        LineReader lines(spec.onLine, kMaxLine);
        std::uint64_t limitAt = spec.timeLimit.count() > 0 ? after(spec.timeLimit) : kNever, killAt = kNever, giveUpAt = kNever;
        bool ended = false, killed = false;
        const auto killNow = [&] {
            result.signalled = !ended;
            TerminateJobObject(job_.get(), 1);
            killed = true;
            killAt = kNever;
            giveUpAt = awakeNow() + kLeftoverWait;
        };
        const auto stop = [&](bool& why) {
            if (ended || result.timedOut || result.cancelled) { if (ended && !killed) killNow(); return; }
            why = true;
            limitAt = kNever;
            if (spec.killAfter.count() <= 0 || abandoned_ || !askToEnd(static_cast<DWORD>(id_.pid))) killNow();
            else killAt = after(spec.killAfter);
        };
        const auto take = [&](Pipe& from, std::string& into, bool isOutput) {
            const std::string_view piece = from.take();
            const std::size_t room = spec.maxOutput - std::min(spec.maxOutput, into.size());
            into += piece.substr(0, room);
            if (piece.size() > room) result.truncated = true;
            if (isOutput && spec.onLine) lines.add(piece);
            from.ask();
        };

        output.ask();
        errors.ask();
        while (!ended || output.isOpen() || errors.isOpen()) {
            const std::uint64_t now = awakeNow();
            if (now >= limitAt) stop(result.timedOut);
            if (now >= killAt) killNow();
            if (ended && now >= giveUpAt) break;
            std::uint64_t next = std::min(limitAt, killAt);
            if (ended) next = std::min(next, giveUpAt);
            HANDLE waits[4] = {stop_.get()};
            DWORD count = 1;
            if (!ended) waits[count++] = process_.get();
            if (output.isOpen()) waits[count++] = output.ready();
            if (errors.isOpen()) waits[count++] = errors.ready();
            const std::uint64_t then = awakeNow();
            const DWORD wait = next == kNever ? INFINITE : static_cast<DWORD>(std::min<std::uint64_t>((next - std::min(next, then)) / kMs + 1, 1'000'000));
            const DWORD i = WaitForMultipleObjects(count, waits, FALSE, wait) - WAIT_OBJECT_0;
            if (i >= count) continue;
            if (waits[i] == stop_.get()) stop(result.cancelled);
            else if (waits[i] == process_.get()) { ended = true; limitAt = kNever; if (!killed) killAt = awakeNow() + kLeftoverWait; }
            else if (output.isOpen() && waits[i] == output.ready()) take(output, result.output, true);
            else take(errors, result.errors, false);
        }
        output.close();
        errors.close();
        TerminateJobObject(job_.get(), 1);
        DWORD code = 0;
        GetExitCodeProcess(process_.get(), &code);
        result.exitCode = static_cast<int>(code);
        lines.finish();
        if (done) done(std::move(result));
    }

private:
    const ProcessId id_;
    const Handle process_, job_, stop_;                            // the job's handle closes with foobar2000 at the latest, and all in it ends
    std::atomic<bool> abandoned_ = false;
};

class WinProcesses final : public Processes {
public:
    ~WinProcesses() override {
        for (const std::weak_ptr<Run>& r : runs_)
            if (const auto run = r.lock()) run->killNow();
    }

    Result<std::shared_ptr<RunningProcess>> start(ProcessSpec spec, std::function<void(ProcessResult)> done) override {
        // The very path that is started is checked: another spelling may hide what it names.
        const auto program = win::longPath(spec.program);
        if (!program) return program.error();
        const std::string plain = spec.program = win::plainPath(program.value());
        if (const auto bad = checkProcess(spec)) return *bad;
        std::wstring line = win::wide(windowsCommandLine(plain, spec.arguments)).value_or(L"");
        if (line.size() >= 32767) return Error{ErrorKind::TooLarge, 0, "too many arguments"};
        const std::wstring environment = environmentWith(spec.environment);
        const std::optional<std::wstring> folder = spec.workingFolder.empty() ? std::nullopt : win::wide(path::normalize(spec.workingFolder, path::Style::Windows));

        // No program may outlive the job, nor leave it.
        Handle job(CreateJobObjectW(nullptr, nullptr));
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
        limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        if (!job || !SetInformationJobObject(job.get(), JobObjectExtendedLimitInformation, &limits, sizeof limits)) return win::error(spec.program);

        auto output = std::make_unique<Pipe>(), errors = std::make_unique<Pipe>();
        SECURITY_ATTRIBUTES inheritable{sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
        const Handle nothing(CreateFileW(L"NUL", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, &inheritable, OPEN_EXISTING, 0, nullptr));
        if (!*output || !*errors || !nothing) return win::error(spec.program);

        // Without the list the child would get every handle in foobar2000 that can be inherited.
        HANDLE passed[3] = {nothing.get(), output->writeEnd(), errors->writeEnd()};
        SIZE_T size = 0;
        InitializeProcThreadAttributeList(nullptr, 1, 0, &size);
        std::vector<std::uint64_t> buffer(size / 8 + 1);
        const auto list = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(buffer.data());
        if (!InitializeProcThreadAttributeList(list, 1, 0, &size)) return win::error(spec.program);
        const std::unique_ptr<std::remove_pointer_t<LPPROC_THREAD_ATTRIBUTE_LIST>, decltype(&DeleteProcThreadAttributeList)> listEnd(list, &DeleteProcThreadAttributeList);
        if (!UpdateProcThreadAttribute(list, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, passed, sizeof passed, nullptr, nullptr)) return win::error(spec.program);
        STARTUPINFOEXW startup{};
        startup.StartupInfo.cb = sizeof startup;
        startup.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
        startup.StartupInfo.hStdInput = passed[0];
        startup.StartupInfo.hStdOutput = passed[1];
        startup.StartupInfo.hStdError = passed[2];
        startup.lpAttributeList = list;

        // It starts to run only when it is in the job. The program is named by itself, so nothing is searched for or guessed from the line.
        PROCESS_INFORMATION made{};
        constexpr DWORD kFlags = CREATE_SUSPENDED | CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP | CREATE_UNICODE_ENVIRONMENT | EXTENDED_STARTUPINFO_PRESENT;
        const std::wstring name = plain.size() < MAX_PATH ? win::wide(plain).value_or(L"") : program.value();
        if (!CreateProcessW(name.c_str(), line.data(), nullptr, nullptr, TRUE, kFlags, const_cast<wchar_t*>(environment.c_str()), folder ? folder->c_str() : nullptr, &startup.StartupInfo, &made))
            return win::error(spec.program);
        Handle process(made.hProcess);
        const Handle thread(made.hThread);
        if (!AssignProcessToJobObject(job.get(), process.get())) {
            const Error why = win::error(spec.program);
            TerminateProcess(process.get(), 1);
            return why;
        }
        output->closeWriteEnd();
        errors->closeWriteEnd();
        const ProcessId id{made.dwProcessId, startTime(process.get())};
        const auto run = std::make_shared<Run>(id, std::move(process), std::move(job));
        try {
            std::thread([run, spec = std::move(spec), out = std::move(output), err = std::move(errors), done = std::move(done)] { run->follow(spec, *out, *err, done); }).detach();
        } catch (const std::system_error& e) {
            return Error{ErrorKind::Failed, e.code().value(), "no thread"};   // the job closes, and with it the program ends
        }
        ResumeThread(thread.get());
        const std::lock_guard l(mutex_);
        std::erase_if(runs_, [](const auto& r) { return r.expired(); });
        runs_.push_back(run);
        return std::shared_ptr<RunningProcess>(run);
    }

    bool isAlive(ProcessId id) override {
        if (id.pid == 0 || id.pid > UINT32_MAX) return false;
        const Handle process(OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE, FALSE, static_cast<DWORD>(id.pid)));
        return process && startTime(process.get()) == id.startTime && WaitForSingleObject(process.get(), 0) == WAIT_TIMEOUT;
    }
    std::optional<std::string> findProgram(std::string_view name) override {
        if (name.empty() || name.find_first_of(std::string_view("/\\:\"\0", 5)) != std::string_view::npos) return std::nullopt;
        std::string file(name);
        if (!text::equalsAsciiCase(path::extension(file, path::Style::Windows), "exe")) file += ".exe";
        // foobar2000 may have been started before the folder came into PATH.
        const std::string folders = variable(L"PATH") + ';' + variable(L"LOCALAPPDATA") + "\\Microsoft\\WinGet\\Links;" + variable(L"USERPROFILE") + "\\scoop\\shims;" + variable(L"ProgramData") + "\\chocolatey\\bin";
        for (const std::string_view entry : text::split(folders, ";")) {
            std::string folder(entry);
            std::erase(folder, '"');
            if (!path::isAbsolute(folder, path::Style::Windows)) continue;
            const std::string p = path::join(folder, file, path::Style::Windows);
            const auto native = win::longPath(p);
            if (!native) continue;
            const DWORD attributes = GetFileAttributesW(native.value().c_str());
            if (attributes != INVALID_FILE_ATTRIBUTES && !(attributes & FILE_ATTRIBUTE_DIRECTORY)) return p;
        }
        return std::nullopt;
    }

private:
    static std::string variable(const wchar_t* name) {
        std::wstring value(32768, L'\0');
        value.resize(std::min<std::size_t>(GetEnvironmentVariableW(name, value.data(), static_cast<DWORD>(value.size())), value.size()));
        return win::narrow(value);
    }
    std::mutex mutex_;
    std::vector<std::weak_ptr<Run>> runs_;
};
}
std::shared_ptr<Processes> makeProcesses() { return std::make_shared<WinProcesses>(); }
JL_END
