#include "Services.h"
#include "WinSupport.h"
#include "common/tests/ProcessChecks.h"
#include <fcntl.h>
#include <io.h>
#include <shellapi.h>

namespace {
std::string fullName() {
    wchar_t name[MAX_PATH + 1];
    return jl::win::narrow({name, GetModuleFileNameW(nullptr, name, MAX_PATH + 1)});
}
// A console of our own would keep us from joining the child's, as foobar2000, which has none, can.
bool leaveConsole() { FreeConsole(); return true; }
}
const bool canAsk = leaveConsole(), canRefuse = GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "wine_get_version") == nullptr;
std::shared_ptr<jl::Processes> newProcesses() { return jl::makeProcesses(); }
std::vector<std::string> ownArguments() {
    int count = 0;
    wchar_t** words = CommandLineToArgvW(GetCommandLineW(), &count);
    std::vector<std::string> out;
    for (int i = 0; i < count; ++i) out.push_back(jl::win::narrow(words[i]));
    LocalFree(words);
    // The runtime cuts the line by itself, and most programs see its words.
    for (int i = 0; i < count && i < __argc; ++i)
        if (__argv && std::ranges::all_of(out[static_cast<std::size_t>(i)], [](char c) { return static_cast<unsigned char>(c) < 0x80; }) && out[static_cast<std::size_t>(i)] != __argv[i]) out[static_cast<std::size_t>(i)] = "the runtime has " + std::string(__argv[i]);
    if (__argv && count != __argc) out.push_back("the runtime has another number");
    return out;
}
std::string ownProgram() { return fullName(); }
void setUpChild() { _setmode(_fileno(stdout), _O_BINARY); _setmode(_fileno(stderr), _O_BINARY); }
void endChild(int code) { TerminateProcess(GetCurrentProcess(), static_cast<UINT>(code)); std::abort(); }
std::optional<std::string> variable(const std::string& name) {
    wchar_t v[32767];
    const DWORD n = GetEnvironmentVariableW(jl::win::wide(name)->c_str(), v, 32767);
    return n ? std::optional(jl::win::narrow({v, n})) : std::nullopt;
}
std::string currentFolder() { wchar_t name[MAX_PATH + 1]; return jl::win::narrow({name, GetCurrentDirectoryW(MAX_PATH + 1, name)}); }
std::string otherFolder() { return "C:\\windows"; }
void ignoreAsking() { SetConsoleCtrlHandler([](DWORD) -> BOOL { return TRUE; }, TRUE); }
std::uint64_t startInSameTree(const std::vector<std::string>& arguments) {
    std::wstring line = *jl::win::wide(jl::windowsCommandLine(fullName(), arguments));
    STARTUPINFOW startup{};
    startup.cb = sizeof startup;
    PROCESS_INFORMATION made{};
    if (!CreateProcessW(nullptr, line.data(), nullptr, nullptr, TRUE, 0, nullptr, nullptr, &startup, &made)) return 0;
    const jl::win::Handle process(made.hProcess), thread(made.hThread);
    return made.dwProcessId;
}
bool runs(std::uint64_t pid) {
    const jl::win::Handle process(OpenProcess(SYNCHRONIZE, FALSE, static_cast<DWORD>(pid)));
    return process && WaitForSingleObject(process.get(), 0) == WAIT_TIMEOUT;
}
std::string leaveOneOpen() {
    SECURITY_ATTRIBUTES inheritable{sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
    // Many, so that the number isn't one that the child has for something else.
    HANDLE last = nullptr;
    for (int i = 0; i < 300; ++i) last = CreateEventW(&inheritable, TRUE, FALSE, nullptr);
    return std::to_string(reinterpret_cast<std::uintptr_t>(last));
}
bool isOpen(const std::string& name) { DWORD flags = 0; return GetHandleInformation(reinterpret_cast<HANDLE>(static_cast<std::uintptr_t>(jl::num::parseUInt(name).value_or(0))), &flags) != 0; }

TEST(variablesDifferByMoreThanCase) {
    const auto p = newProcesses();
    CHECK_EQ(start(*p, {"env", "PATH"}, {.environment = {{"path", "C:\\only"}}})->wait().output, "C:\\only");
}

TEST(batchFilesAreRefused) {
    const auto p = newProcesses();
    const std::string folder = fullName().substr(0, fullName().rfind('\\')) + "\\jl-batch", batch = folder + "\\t.bat";
    const auto files = jl::makeFiles();
    CHECK(files->makeFolder(folder, true));
    const std::string text = "@echo ran\r\n";
    CHECK(files->write(batch, {reinterpret_cast<const std::uint8_t*>(text.data()), text.size()}));
    for (const std::string& end : {"", "\\", "/", "\\.", "\\b\\..", "\\ ", ".", " ", "\\b\\.. "})
        for (const std::string& start_ : {"", "\\\\?\\"}) {
            const auto r = start(*p, {"a\"&echo INJECTED&rem "}, {.program = start_ + batch + end});
            CHECK(r->error == ErrorKind::Denied || r->error == ErrorKind::Malformed);
            if (r->process) { std::printf("started: %s\n", (start_ + batch + end).c_str()); r->wait(); }
        }
    CHECK(files->removeTree(folder));
}

TEST(tooMuchToSay) {
    const auto p = newProcesses();
    CHECK_EQ(start(*p, {"args", std::string(40000, 'x')})->error, ErrorKind::TooLarge);
}

TEST(programsAreFoundInFoldersOfPath) {
    const auto p = newProcesses();
    const std::string own = fullName(), folder = own.substr(0, own.rfind('\\')), name = own.substr(own.rfind('\\') + 1);
    SetEnvironmentVariableW(L"PATH", jl::win::wide(".;relative;\"" + folder + "\"")->c_str());
    CHECK_EQ(p->findProgram(name).value_or(""), own);
    CHECK_EQ(p->findProgram(name.substr(0, name.size() - 4)).value_or(""), own);
    CHECK(!p->findProgram(own));
    CHECK(!p->findProgram("..\\" + name));
    CHECK(!p->findProgram(""));
    CHECK(!p->findProgram("jl-no-such-program"));
    SetEnvironmentVariableW(L"PATH", L".;relative");
    CHECK(!p->findProgram(name));
}
