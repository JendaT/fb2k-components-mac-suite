#include "Services.h"
#include "common/tests/ProcessChecks.h"
#include <cerrno>
#include <csignal>
#include <crt_externs.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <spawn.h>
#include <sys/stat.h>
#include <unistd.h>

const bool canAsk = true, canRefuse = true;
std::shared_ptr<jl::Processes> newProcesses() { return jl::makeProcesses(); }
std::vector<std::string> ownArguments() { return {*_NSGetArgv(), *_NSGetArgv() + *_NSGetArgc()}; }
std::string ownProgram() {
    char name[4096];
    std::uint32_t size = sizeof name;
    return _NSGetExecutablePath(name, &size) == 0 ? name : "";
}
void setUpChild() {}
void endChild(int code) { ::_exit(code); }
std::optional<std::string> variable(const std::string& name) { const char* v = ::getenv(name.c_str()); return v ? std::optional<std::string>(v) : std::nullopt; }
std::string currentFolder() { char name[4096]; return ::getcwd(name, sizeof name) ? name : ""; }
std::string otherFolder() { return "/usr/share"; }
void ignoreAsking() { ::signal(SIGTERM, SIG_IGN); }
std::uint64_t startInSameTree(const std::vector<std::string>& arguments) {
    std::vector<std::string> words = arguments;
    words.insert(words.begin(), ownProgram());
    std::vector<char*> pointers;
    for (std::string& w : words) pointers.push_back(w.data());
    pointers.push_back(nullptr);
    pid_t pid = 0;
    return ::posix_spawn(&pid, words.front().c_str(), nullptr, nullptr, pointers.data(), *_NSGetEnviron()) == 0 ? static_cast<std::uint64_t>(pid) : 0;
}
bool runs(std::uint64_t pid) { return ::kill(static_cast<pid_t>(pid), 0) == 0; }
std::string leaveOneOpen() { return std::to_string(::fcntl(::open("/dev/null", O_RDONLY), F_DUPFD, 50)); }
bool isOpen(const std::string& name) {
    // Any other than the standard three would be one too many as well.
    for (int fd = 3; fd < 256; ++fd) if (::fcntl(fd, F_GETFD) >= 0) return true;
    return ::fcntl(static_cast<int>(jl::num::parseInt(name).value_or(-1)), F_GETFD) >= 0;
}

TEST(aSignalIsTold) {
    const auto p = newProcesses();
    const auto r = start(*p, {"wait"}, {}, true);
    r->firstLine();
    ::kill(static_cast<pid_t>(r->process->id().pid), SIGINT);
    const auto result = r->wait();
    CHECK(result.signalled && !result.cancelled);
    CHECK_EQ(result.exitCode, SIGINT);
}

TEST(ignoredSignalsArentInherited) {
    ::signal(SIGTERM, SIG_IGN);
    const auto p = newProcesses();
    const auto r = start(*p, {"wait"}, {.killAfter = 100s}, true);
    ::signal(SIGTERM, SIG_DFL);
    r->firstLine();
    r->process->terminateTree();
    CHECK_EQ(r->wait().exitCode, SIGTERM);
}

TEST(programsAreFoundInFoldersOfPath) {
    const auto p = newProcesses();
    const std::string before = ::getenv("PATH");
    ::setenv("PATH", "relative:.:/bin:/usr/bin", 1);
    CHECK_EQ(p->findProgram("ls").value_or(""), "/bin/ls");
    CHECK(!p->findProgram("/bin/ls"));
    CHECK(!p->findProgram("../bin/ls"));
    CHECK(!p->findProgram(""));
    CHECK(!p->findProgram("jl-no-such-program"));
    char folder[] = "/private/tmp/jl-find-XXXXXX";
    ::mkdtemp(folder);
    ::close(::open((std::string(folder) + "/jl-tool").c_str(), O_CREAT | O_WRONLY, 0644));
    ::setenv("PATH", folder, 1);
    CHECK(!p->findProgram("jl-tool"));                             // not executable
    ::chmod((std::string(folder) + "/jl-tool").c_str(), 0755);
    CHECK_EQ(p->findProgram("jl-tool").value_or(""), std::string(folder) + "/jl-tool");
    ::unlink((std::string(folder) + "/jl-tool").c_str());
    ::rmdir(folder);
    ::setenv("PATH", before.c_str(), 1);
}
