#include "Services.h"
#include "WinSupport.h"
#include "common/tests/FilesChecks.h"
#include <winioctl.h>
#include <aclapi.h>
#include <cstring>
#include <thread>

const bool changesCase = GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "wine_get_version") == nullptr;
std::shared_ptr<jl::Files> newFiles() { return jl::makeFiles(); }
std::string testFolder() {
    struct Folder {
        std::string path;
        Folder() {
            wchar_t temporary[MAX_PATH + 1];
            GetTempPathW(MAX_PATH + 1, temporary);
            path = jl::path::join(jl::win::narrow(temporary), "jl-files-" + std::to_string(GetCurrentProcessId()));
            jl::makeFiles()->makeFolder(path, true);
        }
        ~Folder() { jl::makeFiles()->remove(path); }
    };
    static const Folder folder;
    return folder.path;
}

namespace {
bool makeJunction(const std::wstring& path, const std::wstring& target) {
    if (!CreateDirectoryW(path.c_str(), nullptr)) return false;
    const std::wstring real = L"\\??\\" + target;
    std::vector<std::uint8_t> b(20 + (real.size() + target.size() + 2) * 2);   // tag, length, two names with their places
    const DWORD tag = IO_REPARSE_TAG_MOUNT_POINT;
    const WORD parts[6] = {static_cast<WORD>(b.size() - 8), 0, 0, static_cast<WORD>(real.size() * 2), static_cast<WORD>(real.size() * 2 + 2), static_cast<WORD>(target.size() * 2)};
    std::memcpy(b.data(), &tag, 4);
    std::memcpy(b.data() + 4, parts, 12);
    std::memcpy(b.data() + 16, real.c_str(), real.size() * 2 + 2);
    std::memcpy(b.data() + 18 + real.size() * 2, target.c_str(), target.size() * 2 + 2);
    DWORD n = 0;
    const jl::win::Handle h(CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT | FILE_FLAG_BACKUP_SEMANTICS, nullptr));
    if (h && DeviceIoControl(h.get(), FSCTL_SET_REPARSE_POINT, b.data(), static_cast<DWORD>(8 + parts[0]), nullptr, 0, &n, nullptr)) return true;
    std::printf("junction: error %u\n", static_cast<unsigned>(GetLastError()));
    RemoveDirectoryW(path.c_str());
    return false;
}
}
bool makeLink(const std::string& path, const std::string& target) {
    const auto p = jl::win::wide(path), t = jl::win::wide(target);
    const DWORD attributes = GetFileAttributesW(t->c_str());
    const bool folder = attributes != INVALID_FILE_ATTRIBUTES && (attributes & FILE_ATTRIBUTE_DIRECTORY);
    if (CreateSymbolicLinkW(p->c_str(), t->c_str(), (folder ? SYMBOLIC_LINK_FLAG_DIRECTORY : 0) | SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE)
        && (GetFileAttributesW(p->c_str()) & FILE_ATTRIBUTE_REPARSE_POINT)) return true;
    return folder && makeJunction(*p, *t);
}
void makeReadOnly(const std::string& path) { SetFileAttributesW(jl::win::wide(path)->c_str(), FILE_ATTRIBUTE_READONLY); }

TEST(pathsThatArentAbsolute) {
    checkBadPaths();
    const Place p("badwin");
    for (const std::string& bad : {std::string("C:relative"), std::string("\\rooted"), std::string("\\\\.\\pipe\\x"), std::string("\\\\?\\GLOBALROOT\\Device\\x"), std::string("\\\\.\\C:"),
             p.at("file") + ":stream", p.at("bad\xFF")}) {
        CHECK_EQ(kindOf(p.files->read(bad)), ErrorKind::Malformed);
        CHECK_EQ(kindOf(p.files->write(bad, {})), ErrorKind::Malformed);
        CHECK_EQ(kindOf(p.files->removeTree(bad)), ErrorKind::Malformed);
    }
    for (const char* name : {"CON", "nul.txt", "ends.", "ends ", "COM1", "a?b", "a*"}) {
        CHECK_EQ(p.put(name, "x"), ErrorKind::Malformed);
        CHECK_EQ(kindOf(p.files->makeFolder(p.at(name), true)), ErrorKind::Malformed);
        CHECK_EQ(kindOf(p.files->append(p.at(name), {})), ErrorKind::Malformed);
    }
    CHECK(p.names().empty());
}

TEST(otherSpellingsOfAPath) {
    const Place p("spelling");
    p.put("a", "1");
    CHECK_EQ(p.text("x/../a"), "1");
    std::string forward = p.at("a");
    std::ranges::replace(forward, '\\', '/');
    CHECK_EQ(kindOf(p.files->read(forward)), ErrorKind::None);
    CHECK_EQ(kindOf(p.files->read("\\\\?\\" + p.at("a"))), ErrorKind::None);
}

TEST(whatMayRun) {
    const Place p("run");
    for (const char* name : {"tool.exe", "Tool2.EXE", "old.com", "text.txt", "exe"}) p.put(name, "x");
    CHECK(p.files->isExecutable(p.at("tool.exe")) && p.files->isExecutable(p.at("Tool2.EXE")) && p.files->isExecutable(p.at("old.com")));
    CHECK(!p.files->isExecutable(p.at("text.txt")) && !p.files->isExecutable(p.at("exe")));
}

TEST(marks) {
    const Place p("marks");
    p.put("hidden", "1");
    p.put("locked", "1");
    p.put(".dot", "1");
    SetFileAttributesW(jl::win::wide(p.at("hidden"))->c_str(), FILE_ATTRIBUTE_HIDDEN);
    SetFileAttributesW(jl::win::wide(p.at("locked"))->c_str(), FILE_ATTRIBUTE_READONLY);
    const auto l = p.files->list(p.root);
    if (l) for (const auto& e : l.value()) {
        CHECK_EQ(e.info.hidden, e.name != "locked");
        CHECK_EQ(e.info.readOnly, e.name == "locked");
        const auto s = p.files->stat(p.at(e.name));
        CHECK(s && s.value().hidden == e.info.hidden && s.value().readOnly == e.info.readOnly && s.value().id == e.info.id && s.value().volume == e.info.volume);
    }
    for (const bool atomic : {true, false}) {
        CHECK_EQ(p.put("locked", "2", {.atomic = atomic}), ErrorKind::Denied);
        CHECK_EQ(p.put("hidden", "2", {.atomic = atomic}), ErrorKind::None);
        const auto s = p.files->stat(p.at("hidden"));
        CHECK(s && s.value().hidden);
    }
    CHECK_EQ(kindOf(p.files->remove(p.at("locked"))), ErrorKind::None);
}

TEST(whoMayRead) {
    const Place p("access");
    p.put("a", "1", {.privateToUser = true});
    p.put("b", "1");
    p.put("b", "2", {.atomic = false, .privateToUser = true});
    p.files->makeFolder(p.at("d"), false, true);
    p.put("a", "2");                                               // stays private
    for (const char* name : {"a", "b", "d"}) {
        PACL list = nullptr;
        PSECURITY_DESCRIPTOR d = nullptr;
        const DWORD code = GetNamedSecurityInfoW(jl::win::wide(p.at(name))->c_str(), SE_FILE_OBJECT, DACL_SECURITY_INFORMATION, nullptr, nullptr, &list, nullptr, &d);
        CHECK_EQ(code, static_cast<DWORD>(ERROR_SUCCESS));
        // Not readable by everybody.
        std::uint8_t sid[SECURITY_MAX_SID_SIZE];
        DWORD size = sizeof sid;
        CreateWellKnownSid(WinWorldSid, nullptr, sid, &size);
        for (DWORD i = 0; list && i < list->AceCount; ++i) {
            void* e = nullptr;
            if (GetAce(list, i, &e) && static_cast<ACE_HEADER*>(e)->AceType == ACCESS_ALLOWED_ACE_TYPE) {
                auto* allowed = static_cast<ACCESS_ALLOWED_ACE*>(e);
                CHECK(!EqualSid(&allowed->SidStart, sid) || (allowed->Mask & FILE_READ_DATA) == 0);
            }
        }
        LocalFree(d);
    }
    CHECK_EQ(p.text("a"), "2");
    CHECK_EQ(p.text("b"), "2");
}

TEST(aDiskThatHasGone) {
    const auto files = newFiles();
    char letter = 'B';                                             // the first one that isn't there
    while (letter <= 'Y' && GetDriveTypeA((std::string(1, letter) + ":\\").c_str()) != DRIVE_NO_ROOT_DIR) ++letter;
    const std::string gone = std::string(1, letter) + ":\\a\\b";
    CHECK_EQ(kindOf(files->read(gone)), ErrorKind::Unreachable);
    CHECK_EQ(kindOf(files->write(gone, {})), ErrorKind::Unreachable);
    CHECK_EQ(kindOf(files->list(gone)), ErrorKind::Unreachable);
}

TEST(replacingWhileSomebodyReads) {
    const Place p("open");
    p.put("f", "old");
    const jl::win::Handle reader(CreateFileW(jl::win::wide(p.at("f"))->c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, 0, nullptr));
    CHECK_EQ(p.put("f", "new"), ErrorKind::None);
    CHECK_EQ(p.text("f"), "new");
}

TEST(oneOfManyMakesTheFile) {
    const Place p("race");
    std::atomic<int> made = 0;
    std::vector<std::thread> threads;
    for (int i = 0; i < 6; ++i) threads.emplace_back([&, i] {
        for (int n = 0; n < 20; ++n) made += p.put(std::to_string(n), std::to_string(i), {.createNew = true}) == ErrorKind::None;
    });
    for (std::thread& t : threads) t.join();
    CHECK_EQ(made.load(), 20);
    CHECK_EQ(p.names().size(), 20u);
}
