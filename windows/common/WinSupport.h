#pragma once
#include "common/Base.h"
#include <windows.h>
// For the .cpp files of this folder.
JL_BEGIN
namespace win {
class Handle {                                                     // both "none" values of Windows count as none
public:
    Handle() = default;
    explicit Handle(HANDLE h) : h_(h == INVALID_HANDLE_VALUE ? nullptr : h) {}
    Handle(Handle&& o) noexcept : h_(std::exchange(o.h_, nullptr)) {}
    Handle& operator=(Handle&& o) noexcept { if (this != &o) { reset(); h_ = std::exchange(o.h_, nullptr); } return *this; }
    ~Handle() { reset(); }
    HANDLE get() const { return h_; }
    void reset() { if (const HANDLE h = std::exchange(h_, nullptr)) CloseHandle(h); }
    explicit operator bool() const { return h_ != nullptr; }
private:
    HANDLE h_ = nullptr;
};

std::optional<std::wstring> wide(std::string_view s);              // nullopt: not UTF-8, or a NUL in it
std::string narrow(std::wstring_view s);                           // a lone surrogate becomes U+FFFD
// An absolute path for the ...W functions, with "\\?\" so that its length and its names are taken as they are. Malformed
// for a relative one, a device, or a name with ":" in it, which would be a stream of another file.
Result<std::wstring> longPath(const std::string& path);
std::string plainPath(std::wstring_view path);                     // without "\\?\" or "\??\"
Error error(const std::string& what, DWORD code = GetLastError());

// Lets in this user and the system, whatever the folder above allows. For CreateFileW and CreateDirectoryW; the latter passes it on to what is made inside.
class PrivateAccess {
public:
    PrivateAccess();
    ~PrivateAccess() { LocalFree(attributes_.lpSecurityDescriptor); }
    PrivateAccess(const PrivateAccess&) = delete;
    PrivateAccess& operator=(const PrivateAccess&) = delete;
    explicit operator bool() const { return attributes_.lpSecurityDescriptor != nullptr; }
    SECURITY_ATTRIBUTES* get() { return &attributes_; }
private:
    SECURITY_ATTRIBUTES attributes_{sizeof(SECURITY_ATTRIBUTES), nullptr, FALSE};
};
}
JL_END
